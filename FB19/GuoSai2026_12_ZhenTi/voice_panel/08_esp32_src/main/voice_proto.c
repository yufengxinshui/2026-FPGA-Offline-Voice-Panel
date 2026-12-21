/*
 * WP2：FPGA <-> ESP32 UART 协议 v1（ESP 侧）
 *
 * 帧：AA 55 | VER(1) | TYPE(1) | SEQ(1) | LEN(2,LE) | PAYLOAD(<=64) | CRC16(2,LE)
 * CRC16-CCITT：poly 0x1021，init 0xFFFF，不反射，覆盖 VER..PAYLOAD。
 *
 * 职责：词表事务（INIT_BEGIN/ADD_WORD/COMMIT/START）、结果缓存与
 *       NOTIFY/POLL/READ/ACK、窗口门控、配置、诊断计数。
 * 边界：不做业务仲裁与执行器；窗口超时由 FPGA 负责。
 */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>

#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "freertos/semphr.h"
#include "esp_log.h"
#include "esp_timer.h"
#include "esp_random.h"
#include "esp_vfs_dev.h"
#include "driver/uart.h"
#include "driver/uart_vfs.h"

#include "esp_mn_speech_commands.h"
#include "voice_proto.h"

static const char *TAG = "wp2_proto";

#define PROTO_VER 1

#define T_READY 0x01
#define T_INIT_BEGIN 0x02
#define T_ADD_WORD 0x03
#define T_INIT_COMMIT 0x04
#define T_START 0x05
#define T_SET_CONFIG 0x06
#define T_WINDOW_CTRL 0x07
#define T_POLL_RESULT 0x08
#define T_RESULT_NOTIFY 0x10
#define T_READ_RESULT 0x11
#define T_RESULT_DATA 0x12
#define T_RESULT_ACK 0x13
#define T_EVENT_ERROR 0x14
#define T_ACK 0x7F

#define ST_OK 0
#define ST_ERR 1
#define ST_BUSY 2
#define ST_CRC 3
#define ST_UNSUP 4

#define RES_OK 0
#define RES_UNRECOGNIZED 1
#define RES_WAKE 2

#define MAX_PAYLOAD 64
#define MAX_WORDS 32
#define WORD_STR_MAX 47

/* 无法识别对外最小上报间隔：环境噪声/冲击声下最多 0.8 秒一条，
 * 统一覆盖 no_text 与低置信度 gated 两条路径 */
#define WP5_UNREC_MIN_GAP_MS 800

/* r17.13：确认页数字词窗口本地兜底。FPGA 确认页 10s，ESP 侧留 5s 余量；
 * 即使 CLOSE 帧丢失，窗口最长 15s 后自动失效，数字词完全静默丢弃。 */
#define NUMPAD_WIN_MS 15000

typedef struct {
    uint8_t index;
    uint8_t cmd_id;
    uint8_t kind;
    uint8_t tlen;
    uint8_t elen;
    char text[WORD_STR_MAX + 1];
    char enc[WORD_STR_MAX + 1];
} pend_word_t;

typedef struct {
    bool valid;
    uint32_t boot;
    uint16_t ev;
    uint8_t wgen;
    uint8_t status;
    uint8_t cmd;
    uint8_t param;
    uint16_t crc;
    int64_t last_us;
    uint8_t notify_n;
} result_t;

static esp_mn_iface_t *s_mn = NULL;
static model_iface_data_t *s_mn_data = NULL;

static uint32_t s_boot_id = 0;
static uint8_t s_tx_seq = 0;

static bool s_started = false;
static bool s_paused = true;

static uint8_t s_voice_mode = 1; /* WP5：0=灵敏，1=降噪 */
static uint8_t s_wake_en = 0;
static uint8_t s_cfg_gen = 0;
static uint32_t s_unrec_quiet_count = 0;
static int64_t s_unrec_quiet_log_us = 0;
/* 无法识别节流：最近一次对外上报时刻 + 被丢弃计数（每秒聚合一条日志） */
static int64_t s_last_unrec_us = 0;
static uint32_t s_unrec_gap_drop = 0;
static int64_t s_unrec_gap_log_us = 0;

static bool s_window_open = false;
static uint8_t s_window_gen = 0;

/* 唤醒等待态优化：命中 0x14 后乐观开窗，等待 FPGA WINDOW_CTRL 确认；
 * 800ms 内未确认则回退窗关，避免 FPGA 忽略唤醒词时 ESP 卡在全表+1.0 增益。 */
#define WAKE_OPT_TIMEOUT_MS 800
static volatile bool s_wake_optimistic = false;
static int64_t s_wake_opt_deadline_us = 0;
static volatile uint32_t s_full_grammar_epoch = 0;

static const char *kWakeExtraEncs[] = {
    "xiao ge nin hao",
    "xiao ge ni hao a",
};

/* r17.13：确认页数字词窗口（WINDOW_CTRL action 3/4 控制） */
static bool s_numpad_open = false;
static int64_t s_numpad_open_us = 0;

static pend_word_t s_pending[MAX_WORDS];
static int s_pending_n = 0;
static uint8_t s_expect_count = 0;
static uint16_t s_expect_crc = 0;

static uint8_t s_active_count = 0;
static uint16_t s_active_crc = 0;

static uint16_t s_event_seq = 0;
static result_t s_res;

static SemaphoreHandle_t s_tx_mtx = NULL;

static int64_t s_last_rx_us = 0; /* 最近一次收到 FPGA 帧的时刻，用于静默重同步 */
static uint32_t s_rx_frames = 0;
static uint32_t s_tx_frames = 0;
static uint32_t s_crc_err = 0;
static uint32_t s_len_err = 0;
static uint32_t s_retries = 0;

static uint8_t s_rx_buf[128];
static int s_rx_len = 0;
static int s_rx_total = 0;

static uint16_t crc16_ccitt(const uint8_t *d, int n)
{
    uint16_t c = 0xFFFF;
    while (n-- > 0) {
        c ^= (uint16_t)(*d++) << 8;
        for (int i = 0; i < 8; i++) {
            c = (c & 0x8000) ? (uint16_t)((c << 1) ^ 0x1021) : (uint16_t)(c << 1);
        }
    }
    return c;
}

static void tx_frame(uint8_t type, uint8_t seq, const uint8_t *p, int n)
{
    uint8_t b[80];
    int idx = 0;
    b[idx++] = 0xAA;
    b[idx++] = 0x55;
    b[idx++] = PROTO_VER;
    b[idx++] = type;
    b[idx++] = seq;
    b[idx++] = (uint8_t)(n & 0xFF);
    b[idx++] = (uint8_t)((n >> 8) & 0xFF);
    if (n > 0) {
        memcpy(&b[idx], p, n);
        idx += n;
    }
    uint16_t c = crc16_ccitt(&b[2], idx - 2);
    b[idx++] = (uint8_t)(c & 0xFF);
    b[idx++] = (uint8_t)((c >> 8) & 0xFF);

    xSemaphoreTake(s_tx_mtx, portMAX_DELAY);
    fwrite(b, 1, (size_t)idx, stdout);
    fflush(stdout);
    xSemaphoreGive(s_tx_mtx);
    s_tx_frames++;
}

static void send_ack(uint8_t type, uint8_t seq, uint8_t status, const uint8_t *extra, int en)
{
    uint8_t p[16];
    int n = 0;
    p[n++] = type;
    p[n++] = seq;
    p[n++] = status;
    if (extra != NULL && en > 0) {
        if (en > (int)sizeof(p) - n) {
            en = (int)sizeof(p) - n;
        }
        memcpy(&p[n], extra, (size_t)en);
        n += en;
    }
    tx_frame(T_ACK, s_tx_seq++, p, n);
}

static void send_ready(void)
{
    uint8_t p[16];
    int n = 0;
    memcpy(&p[n], &s_boot_id, 4);
    n += 4;
    p[n++] = PROTO_VER;
    p[n++] = 0; /* fw major */
    p[n++] = 2; /* fw minor */
    p[n++] = 0; /* fw patch */
    uint16_t caps = 0x0007; /* multinet + mn-wake + window */
    memcpy(&p[n], &caps, 2);
    n += 2;
    uint16_t mn_hash = crc16_ccitt((const uint8_t *)"mn7_cn", 6);
    uint16_t wake_hash = crc16_ccitt((const uint8_t *)"xiao ge ni hao", 14);
    memcpy(&p[n], &mn_hash, 2);
    n += 2;
    memcpy(&p[n], &wake_hash, 2);
    n += 2;
    p[n++] = 0; /* afe_config_id */
    tx_frame(T_READY, s_tx_seq++, p, n);
}

static void send_result_data(uint8_t seq)
{
    uint8_t p[12];
    memcpy(&p[0], &s_res.boot, 4);
    memcpy(&p[4], &s_res.ev, 2);
    p[6] = s_res.wgen;
    p[7] = s_res.status;
    p[8] = s_res.cmd;
    p[9] = s_res.param;
    memcpy(&p[10], &s_res.crc, 2);
    tx_frame(T_RESULT_DATA, seq, p, 12);
}

static void send_notify(void)
{
    uint8_t p[12];
    memcpy(&p[0], &s_res.boot, 4);
    memcpy(&p[4], &s_res.ev, 2);
    p[6] = s_res.wgen;
    p[7] = s_res.status;
    p[8] = s_res.cmd;
    p[9] = s_res.param;
    memcpy(&p[10], &s_res.crc, 2);
    tx_frame(T_RESULT_NOTIFY, s_tx_seq++, p, 12);
    s_res.last_us = esp_timer_get_time();
    s_res.notify_n++;
}

static uint16_t pending_word_crc(const pend_word_t *w)
{
    uint8_t b[8 + 2 * (WORD_STR_MAX + 1)];
    int n = 0;
    b[n++] = w->index;
    b[n++] = w->cmd_id;
    b[n++] = w->kind;
    b[n++] = w->tlen;
    memcpy(&b[n], w->text, w->tlen);
    n += w->tlen;
    b[n++] = w->elen;
    memcpy(&b[n], w->enc, w->elen);
    n += w->elen;
    return crc16_ccitt(b, n);
}

static uint16_t pending_list_crc(void)
{
    uint16_t c = 0xFFFF;
    for (int i = 0; i < s_pending_n; i++) {
        uint16_t one = pending_word_crc(&s_pending[i]);
        uint8_t b[2] = {(uint8_t)(one & 0xFF), (uint8_t)(one >> 8)};
        for (int k = 0; k < 2; k++) {
            c ^= (uint16_t)b[k] << 8;
            for (int j = 0; j < 8; j++) {
                c = (c & 0x8000) ? (uint16_t)((c << 1) ^ 0x1021) : (uint16_t)(c << 1);
            }
        }
    }
    return c;
}

static bool apply_word_list(void)
{
    /* 先全量校验，任一失败则不改变旧活动词表（原子提交） */
    for (int i = 0; i < s_pending_n; i++) {
        if (s_pending[i].elen == 0) {
            ESP_LOGE(TAG, "word %d empty encoding", i);
            return false;
        }
        if (s_mn->check_speech_command(s_mn_data, s_pending[i].enc) == 0) {
            ESP_LOGE(TAG, "word %d rejected by model: %s", i, s_pending[i].enc);
            return false;
        }
    }

    esp_mn_commands_free();
    esp_mn_commands_alloc(s_mn, s_mn_data);
    int added = 0;
    for (int i = 0; i < s_pending_n; i++) {
        if (esp_mn_commands_add(s_pending[i].cmd_id, s_pending[i].enc) == ESP_OK) {
            added++;
        }
    }
    esp_mn_error_t *err = esp_mn_commands_update();
    bool ok = (added == s_pending_n) && (err == NULL || err->num == 0);
    if (!ok) {
        ESP_LOGE(TAG, "commit failed added=%d err_num=%d", added,
                 err ? (int)err->num : -1);
    } else {
        s_full_grammar_epoch++;
    }
    return ok;
}

/* 唤醒等待态词表切换（仅 detect_task 调用，避免与 detect 并发访问模型）。
 * wake_only=1：仅保留 s_pending 中 cmd_id=0x14 的条目 + 2 条近音变体；
 * wake_only=0：恢复 s_pending 全表（不改 s_active_count/s_active_crc）。
 * 每次切换后 clean 模型，清除半句上下文。 */
void voice_proto_apply_wake_grammar(bool wake_only)
{
    if (!s_started || s_paused || s_mn == NULL || s_mn_data == NULL) {
        return;
    }
    if (!wake_only) {
        bool ok = apply_word_list();
        s_mn->clean(s_mn_data);
        ESP_LOGI(TAG, "WP5_GR wake_only=0 words=%d ok=%d", s_pending_n, (int)ok);
        return;
    }

    int ids[8];
    char *encs[8];
    int cnt = 0;
    for (int i = 0; i < s_pending_n && cnt < 8; i++) {
        if (s_pending[i].cmd_id == 0x14 && s_pending[i].enc[0] != '\0') {
            ids[cnt] = 0x14;
            encs[cnt] = s_pending[i].enc;
            cnt++;
        }
    }
    int extra_n = (int)(sizeof(kWakeExtraEncs) / sizeof(kWakeExtraEncs[0]));
    for (int i = 0; i < extra_n && cnt < 8; i++) {
        int ok = s_mn->check_speech_command(s_mn_data, kWakeExtraEncs[i]);
        if (ok != 0) {
            ids[cnt] = 0x14;
            encs[cnt] = (char *)kWakeExtraEncs[i];
            cnt++;
        } else {
            ESP_LOGW(TAG, "WP5_GR variant rejected: %s", kWakeExtraEncs[i]);
        }
    }
    if (cnt == 0) {
        ESP_LOGE(TAG, "WP5_GR no 0x14 word, keep current grammar");
        return;
    }

    esp_mn_commands_free();
    esp_mn_commands_alloc(s_mn, s_mn_data);
    int added = 0;
    for (int i = 0; i < cnt; i++) {
        if (esp_mn_commands_add(ids[i], encs[i]) == ESP_OK) {
            added++;
        }
    }
    esp_mn_error_t *err = esp_mn_commands_update();
    s_mn->clean(s_mn_data);
    ESP_LOGI(TAG, "WP5_GR wake_only=1 words=%d/%d err=%d",
             added, cnt, err ? (int)err->num : -1);
}

static void handle_frame(uint8_t type, uint8_t seq, const uint8_t *p, int n)
{
    s_last_rx_us = esp_timer_get_time();
    s_rx_frames++;

    switch (type) {
    case T_INIT_BEGIN: {
        if (n < 4) {
            send_ack(type, seq, ST_ERR, NULL, 0);
            return;
        }
        s_expect_count = p[0];
        memcpy(&s_expect_crc, &p[1], 2);
        s_cfg_gen = p[3];
        s_pending_n = 0;
        s_started = false;
        s_paused = true;
        ESP_LOGI(TAG, "INIT_BEGIN count=%u crc=0x%04X gen=%u",
                 s_expect_count, s_expect_crc, s_cfg_gen);
        send_ack(type, seq, ST_OK, NULL, 0);
        break;
    }
    case T_ADD_WORD: {
        if (n < 5) {
            send_ack(type, seq, ST_ERR, NULL, 0);
            return;
        }
        uint8_t index = p[0];
        uint8_t cmd_id = p[1];
        uint8_t kind = p[2];
        uint8_t tlen = p[3];
        uint8_t elen = p[4];
        if ((int)tlen + (int)elen + 5 > n || tlen > WORD_STR_MAX ||
            elen > WORD_STR_MAX || s_pending_n >= MAX_WORDS) {
            send_ack(type, seq, ST_ERR, NULL, 0);
            return;
        }
        pend_word_t *w = &s_pending[s_pending_n];
        memset(w, 0, sizeof(*w));
        w->index = index;
        w->cmd_id = cmd_id;
        w->kind = kind;
        w->tlen = tlen;
        w->elen = elen;
        memcpy(w->text, &p[5], tlen);
        memcpy(w->enc, &p[5 + tlen], elen);
        uint16_t sum = pending_word_crc(w);
        s_pending_n++;

        uint8_t extra[5];
        extra[0] = index;
        extra[1] = cmd_id;
        extra[2] = 1; /* conversion ok */
        extra[3] = (uint8_t)(sum & 0xFF);
        extra[4] = (uint8_t)(sum >> 8);
        send_ack(type, seq, ST_OK, extra, 5);
        break;
    }
    case T_INIT_COMMIT: {
        if (n < 4) {
            send_ack(type, seq, ST_ERR, NULL, 0);
            return;
        }
        uint8_t count = p[0];
        uint16_t crc = 0;
        memcpy(&crc, &p[1], 2);
        uint8_t gen = p[3];
        uint8_t extra[6];
        bool ok = false;
        if (count != (uint8_t)s_pending_n) {
            ESP_LOGE(TAG, "commit count mismatch %u != %d", count, s_pending_n);
        } else if (crc != pending_list_crc()) {
            ESP_LOGE(TAG, "commit crc mismatch 0x%04X != 0x%04X", crc, pending_list_crc());
            send_ack(type, seq, ST_CRC, NULL, 0);
            return;
        } else {
            ok = apply_word_list();
        }
        if (ok) {
            s_active_count = (uint8_t)s_pending_n;
            s_active_crc = crc;
            ESP_LOGI(TAG, "COMMIT ok active=%u crc=0x%04X", s_active_count, s_active_crc);
        }
        extra[0] = s_active_count;
        extra[1] = (uint8_t)(s_active_crc & 0xFF);
        extra[2] = (uint8_t)(s_active_crc >> 8);
        extra[3] = gen;
        extra[4] = ok ? 1 : 0;
        extra[5] = 0;
        send_ack(type, seq, ok ? ST_OK : ST_ERR, extra, 6);
        break;
    }
    case T_START: {
        s_started = true;
        s_paused = false;
        ESP_LOGI(TAG, "START gen=%u active=%u", n > 0 ? p[0] : 0, s_active_count);
        send_ack(type, seq, ST_OK, NULL, 0);
        break;
    }
    case T_SET_CONFIG: {
        if (n < 4) {
            send_ack(type, seq, ST_ERR, NULL, 0);
            return;
        }
        if (s_res.valid) {
            /* 旧结果未 ACK：按 TDD 返回 BUSY，FPGA 应先 READ/ACK */
            send_ack(type, seq, ST_BUSY, NULL, 0);
            return;
        }
        s_voice_mode = p[0] ? 1 : 0;
        s_wake_en = p[1] ? 1 : 0;
        s_cfg_gen = p[2];
        s_started = false;
        s_paused = true;
        s_window_open = false;
        s_numpad_open = false;
        s_wake_optimistic = false;
        s_wake_opt_deadline_us = 0;
        voice_afe_apply_mode(s_voice_mode);
        ESP_LOGI(TAG, "SET_CONFIG mode=%u wake_en=%u gen=%u",
                 s_voice_mode, s_wake_en, s_cfg_gen);
        uint8_t extra[2] = {0, s_cfg_gen};
        send_ack(type, seq, ST_OK, extra, 2);
        break;
    }
    case T_WINDOW_CTRL: {
        if (n < 2) {
            send_ack(type, seq, ST_ERR, NULL, 0);
            return;
        }
        uint8_t action = p[0];
        uint8_t gen = p[1];
        if (action == 0) {
            s_window_open = false;
            s_wake_optimistic = false;
            s_wake_opt_deadline_us = 0;
        } else if (action == 1) {
            s_window_open = true;
            s_window_gen = gen;
            s_wake_optimistic = false;
            s_wake_opt_deadline_us = 0;
        } else if (action == 2) {
            s_window_open = true;
            s_wake_optimistic = false;
            s_wake_opt_deadline_us = 0;
        } else if (action == 3) {
            /* r17.13：确认页打开 -> 数字词窗口开启 */
            s_numpad_open = true;
            s_numpad_open_us = esp_timer_get_time();
            ESP_LOGI(TAG, "NUMPAD_WIN open gen=%u", gen);
        } else if (action == 4) {
            /* r17.13：确认页关闭 -> 数字词窗口关闭（立即静默） */
            s_numpad_open = false;
            ESP_LOGI(TAG, "NUMPAD_WIN close gen=%u", gen);
        }
        uint8_t extra[2] = {action, s_window_gen};
        send_ack(type, seq, ST_OK, extra, 2);
        break;
    }
    case T_POLL_RESULT: {
        if (s_res.valid) {
            send_result_data(seq);
        } else {
            uint8_t extra = 0;
            send_ack(type, seq, ST_OK, &extra, 1);
        }
        break;
    }
    case T_READ_RESULT: {
        if (n < 6) {
            send_ack(type, seq, ST_ERR, NULL, 0);
            return;
        }
        uint32_t boot = 0;
        uint16_t ev = 0;
        memcpy(&boot, &p[0], 4);
        memcpy(&ev, &p[4], 2);
        if (s_res.valid && boot == s_res.boot && ev == s_res.ev) {
            send_result_data(seq);
        } else {
            uint8_t extra = 0;
            send_ack(type, seq, ST_OK, &extra, 1);
        }
        break;
    }
    case T_RESULT_ACK: {
        if (n >= 6) {
            uint32_t boot = 0;
            uint16_t ev = 0;
            memcpy(&boot, &p[0], 4);
            memcpy(&ev, &p[4], 2);
            if (s_res.valid && boot == s_res.boot && ev == s_res.ev) {
                s_res.valid = false;
                ESP_LOGI(TAG, "RESULT_ACK ev=%u released", ev);
            }
        }
        break;
    }
    default:
        send_ack(type, seq, ST_UNSUP, NULL, 0);
        break;
    }
}

static void rx_push(uint8_t b)
{
    if (s_rx_len == 0) {
        if (b == 0xAA) {
            s_rx_buf[s_rx_len++] = b;
        }
        return;
    }
    if (s_rx_len == 1) {
        if (b == 0x55) {
            s_rx_buf[s_rx_len++] = b;
        } else if (b != 0xAA) {
            s_rx_len = 0;
        }
        return;
    }

    if (s_rx_len >= (int)sizeof(s_rx_buf)) {
        s_rx_len = 0;
        s_len_err++;
        return;
    }
    s_rx_buf[s_rx_len++] = b;

    if (s_rx_len >= 7 && s_rx_total == 0) {
        int len = s_rx_buf[5] | (s_rx_buf[6] << 8);
        if (len > MAX_PAYLOAD) {
            s_len_err++;
            s_rx_len = 0;
            return;
        }
        s_rx_total = 7 + len + 2;
    }
    if (s_rx_total > 0 && s_rx_len == s_rx_total) {
        uint8_t type = s_rx_buf[3];
        uint8_t seq = s_rx_buf[4];
        int len = s_rx_buf[5] | (s_rx_buf[6] << 8);
        uint16_t calc = crc16_ccitt(&s_rx_buf[2], 5 + len);
        uint16_t got = s_rx_buf[7 + len] | (s_rx_buf[8 + len] << 8);
        if (calc == got) {
            handle_frame(type, seq, &s_rx_buf[7], len);
        } else {
            s_crc_err++;
        }
        s_rx_len = 0;
        s_rx_total = 0;
    }
}

bool voice_proto_result_busy(void)
{
    return s_res.valid || !s_started || s_paused;
}

bool voice_proto_mn_ready(void)
{
    return s_started && !s_paused;
}

bool voice_proto_wake_waiting(void)
{
    return s_started && !s_paused && s_wake_en && !s_window_open && !s_wake_optimistic;
}

bool voice_proto_wake_enabled(void)
{
    return s_wake_en != 0;
}

uint32_t voice_proto_grammar_epoch(void)
{
    return s_full_grammar_epoch;
}

void voice_proto_submit_result(int cmd_id, int phrase_id, float prob, const char *text)
{
    (void)phrase_id;
    (void)prob;
    if (!s_started || s_paused || s_res.valid) {
        return;
    }
    /* r17.13：数字词页面级门控——只在确认页窗口内上报；其余时刻完全静默丢弃，
     * 不产生无法识别、不占结果槽。ESP 本地 15s 兜底防止 CLOSE 帧丢失。 */
    if (cmd_id >= 0x31 && cmd_id <= 0x34) {
        int64_t now_us = esp_timer_get_time();
        if (!s_numpad_open ||
            (now_us - s_numpad_open_us) > (int64_t)NUMPAD_WIN_MS * 1000) {
            s_numpad_open = false;
            ESP_LOGI(TAG, "WP1_DROPPED cmd_id=0x%02X reason=numpad_closed", cmd_id);
            return;
        }
    }
    bool is_wake = (cmd_id == 0x14);
    if (s_wake_en && !is_wake && !s_window_open) {
        ESP_LOGI(TAG, "WP1_DROPPED cmd_id=0x%02X reason=window_closed", cmd_id);
        return;
    }
    if (is_wake && s_wake_en && !s_window_open) {
        /* 乐观开窗：立即恢复全表+正常增益，并允许随后命令不被 window_closed 丢弃；
         * 800ms 内未收到 FPGA WINDOW_CTRL OPEN/RENEW 则自动回退窗关。 */
        s_window_open = true;
        s_wake_optimistic = true;
        s_wake_opt_deadline_us = esp_timer_get_time() + (int64_t)WAKE_OPT_TIMEOUT_MS * 1000;
        ESP_LOGI(TAG, "WP5_WOPEN_OPT gen=%u", s_window_gen);
    }

    memset(&s_res, 0, sizeof(s_res));
    s_res.valid = true;
    s_res.boot = s_boot_id;
    s_res.ev = ++s_event_seq;
    s_res.wgen = s_window_gen;
    s_res.status = is_wake ? RES_WAKE : RES_OK;
    s_res.cmd = (uint8_t)cmd_id;
    s_res.param = 0;
    s_res.crc = s_active_crc;
    ESP_LOGI(TAG, "RESULT ev=%u cmd=0x%02X status=%u text=%s", s_res.ev, cmd_id,
             s_res.status, text ? text : "");
    send_notify();
}

void voice_proto_submit_unrecognized(const char *text)
{
    if (!s_started || s_paused || s_res.valid) {
        return;
    }
    if (s_voice_mode == 1 && !s_wake_en) {
        /* 降噪指令模式：环境噪声不上报无法识别，避免 FPGA 弹窗/双鸣/三次计数。
         * 仅保留每秒最多一条的聚合日志，其他模式行为不变。 */
        int64_t now = esp_timer_get_time();
        s_unrec_quiet_count++;
        if (now - s_unrec_quiet_log_us >= 1000 * 1000) {
            ESP_LOGI(TAG, "UNREC_QUIET unknown=%u", (unsigned)s_unrec_quiet_count);
            s_unrec_quiet_count = 0;
            s_unrec_quiet_log_us = now;
        }
        return;
    }
    if (s_wake_en && !s_window_open) {
        return;
    }
    /* 全局限频：任何来源（no_text / 低置信度 gated / 词表外）最多 0.8 秒一条，
     * 避免吹气或常态环境噪声在 FPGA 侧瞬时刷满 3 次无法识别并反复进入静默 */
    int64_t now_us = esp_timer_get_time();
    if (s_last_unrec_us != 0 &&
        (now_us - s_last_unrec_us) < (int64_t)WP5_UNREC_MIN_GAP_MS * 1000) {
        s_unrec_gap_drop++;
        if (now_us - s_unrec_gap_log_us >= 1000 * 1000) {
            ESP_LOGI(TAG, "UNREC_THROTTLE drop=%u gap_ms=%d",
                     (unsigned)s_unrec_gap_drop, WP5_UNREC_MIN_GAP_MS);
            s_unrec_gap_drop = 0;
            s_unrec_gap_log_us = now_us;
        }
        return;
    }
    s_last_unrec_us = now_us;
    memset(&s_res, 0, sizeof(s_res));
    s_res.valid = true;
    s_res.boot = s_boot_id;
    s_res.ev = ++s_event_seq;
    s_res.wgen = s_window_gen;
    s_res.status = RES_UNRECOGNIZED;
    s_res.cmd = 0;
    s_res.param = 0;
    s_res.crc = s_active_crc;
    ESP_LOGI(TAG, "UNRECOGNIZED ev=%u text=%s", s_res.ev, text ? text : "");
    send_notify();
}

static void proto_task(void *arg)
{
    (void)arg;
    int fd = fileno(stdin);
    int flags = fcntl(fd, F_GETFL, 0);
    if (flags >= 0) {
        fcntl(fd, F_SETFL, flags | O_NONBLOCK);
    }

    int64_t ready_us = esp_timer_get_time();
    int64_t diag_us = ready_us;
    uint8_t tmp[64];

    while (1) {
        int n = read(fd, tmp, sizeof(tmp));
        if (n > 0) {
            for (int i = 0; i < n; i++) {
                rx_push(tmp[i]);
            }
        }

        int64_t now = esp_timer_get_time();

        /* 乐观开窗超时回退：800ms 内未收到 FPGA OPEN/RENEW 视为唤醒未被接受 */
        if (s_wake_optimistic && now > s_wake_opt_deadline_us) {
            s_wake_optimistic = false;
            s_window_open = false;
            ESP_LOGW(TAG, "WP5_WOPEN_TIMEOUT");
        }

        /* 词表未配置完成时周期重发 READY：FPGA 仅在 S_LISTEN 收到 READY 才重跑
         * 初始化，若首帧丢失或初始化失败，靠该机制自动恢复，避免双方卡死 */
        if (s_paused && s_active_count == 0 && now - ready_us > 1000 * 1000) {
            send_ready();
            ready_us = now;
        }

        /* 静默重同步：FPGA 卡在等待 READY/错误重试时不再发 POLL，若 3 秒收不到
         * 任何帧则补发 READY。该路径不依赖 EN 复位，作为硬件复位失效时的兜底 */
        if (now - s_last_rx_us > 3 * 1000 * 1000) {
            ESP_LOGW(TAG, "WP5_READY_RESYNC silent_ms=%d",
                     (int)((now - s_last_rx_us) / 1000));
            send_ready();
            s_last_rx_us = now;
        }

        if (s_res.valid && s_res.notify_n < 3 &&
            now - s_res.last_us > 100 * 1000) {
            send_notify();
            s_retries++;
        }

        if (now - diag_us > 15000 * 1000) {
            ESP_LOGI(TAG, "diag rx=%u tx=%u crc_err=%u len_err=%u retry=%u active=%u mode=%u",
                     (unsigned)s_rx_frames, (unsigned)s_tx_frames,
                     (unsigned)s_crc_err, (unsigned)s_len_err,
                     (unsigned)s_retries, s_active_count, s_voice_mode);
            diag_us = now;
        }

        vTaskDelay(1); /* 100 Hz tick：至少让出 1 tick，避免饿死识别任务 */
    }
}

void voice_proto_start(esp_mn_iface_t *mn, model_iface_data_t *mn_data, const char *mn_name)
{
    s_mn = mn;
    s_mn_data = mn_data;
    s_boot_id = esp_random();
    s_last_rx_us = esp_timer_get_time();
    s_numpad_open = false;
    s_numpad_open_us = 0;
    s_tx_mtx = xSemaphoreCreateMutex();

    uart_vfs_dev_port_set_tx_line_endings(UART_NUM_0, ESP_LINE_ENDINGS_LF);
    uart_vfs_dev_port_set_rx_line_endings(UART_NUM_0, ESP_LINE_ENDINGS_LF);

    ESP_LOGI(TAG, "proto v1 boot_id=0x%08X mn=%s", (unsigned)s_boot_id,
             mn_name ? mn_name : "?");
    send_ready();
    xTaskCreatePinnedToCore(&proto_task, "wp2_proto", 6 * 1024, NULL, 4, NULL, 1);
}

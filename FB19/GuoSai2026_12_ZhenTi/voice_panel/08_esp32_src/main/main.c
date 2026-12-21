/*
 * WP1/WP2 语音基线：ESP32-S3-Korvo-2 + AFE + MultiNet7 + UART 协议
 *
 * 词表由 FPGA（或 PC 测试主机）通过 UART 协议逐条下发，ESP 不再内置业务词表。
 * 识别结果统一进入协议结果槽，由 FPGA READ_RESULT 回读并 ACK。
 *
 * WP5：SET_CONFIG.voice_mode 选择两套声学与判决工作点（0=灵敏 / 1=降噪）。
 *   灵敏 = 关闭 SE 走单麦全向 + 2.0x 输出增益，偏角/远场召回优先；
 *   降噪 = 开启 SE 双麦波束 + 1.0x 增益 + 较高置信度门槛。
 * 短歧义词：关闭保持 0.15；打开仅灵敏模态保留 0.005 破例，降噪恢复 0.35。
 * 普通命令保留 800ms 同词冷却，打开使用 1000ms 防连发。
 * AFE 只在启动时创建一次，不销毁重建，避免与 FPGA 的写词事务竞争导致词表丢失。
 */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <inttypes.h>

#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "esp_log.h"
#include "esp_system.h"
#include "esp_heap_caps.h"
#include "esp_timer.h"

#include "esp_board_init.h"
#include "model_path.h"
#include "esp_afe_sr_iface.h"
#include "esp_afe_sr_models.h"
#include "esp_mn_iface.h"
#include "esp_mn_models.h"
#include "esp_mn_speech_commands.h"

#include "voice_proto.h"

static const char *TAG = "wp1_voice";

#define WP1_MN_TIMEOUT_MS 6000

static const esp_afe_sr_iface_t *s_afe_handle = NULL;
static esp_afe_sr_data_t *s_afe_data = NULL;
static srmodel_list_t *s_models = NULL;
static volatile int s_running = 0;

/* WP5 A 轮定板：0=灵敏（关闭 SE 单麦全向，2.0x 增益），
 * 1=降噪（开启 SE 双麦波束，1.0x）；判决由 ESP 侧后置 prob 门控完成。 */
#define WP5_COOLDOWN_US (800 * 1000)
#define WP5_OPEN_COOLDOWN_US (1000 * 1000)

/* set_det_threshold 在 MultiNet7 动态词表上返回 -1/-2，实际不可用（H5 失败），
 * 因此判决门槛全部改由 ESP 侧后置门控完成。
 * 「关闭」(0x10) 用 0.35 专项门槛；「打开」(0x11) 因真实 p0 与误报区间倒挂，
 * 门槛放宽到 0.005，误报交由 FPGA 歧义二次确认页兜底。 */
static const float k_th_det[2]  = {0.0f, 0.0f};   /* 保留调用以便日志确认接口状态 */
/* 实测偏角正样本 p0 低至 0.014（响铃）~0.132（风扇加速），统一门槛无法兼顾召回；
 * 因此普通词条两模态都几乎不过滤。 */
static const float k_th_prob[2] = {0.005f, 0.005f}; /* 普通词条全局门槛 */
static const float k_margin[2]  = {0.0f, 0.0f};   /* 暂不启用 margin 判决 */
static const float k_gain[2]    = {2.0f, 1.0f};
static const float k_wake_wait_gain = 1.2f;    /* 降噪唤醒等待态后置数字增益 */
static const float k_noise_instr_gain = 1.1f;  /* 降噪指令模式后置数字增益（先试 1.1x） */

/* 「关闭」专项门槛：0.35 -> 0.30 -> 0.15（2026-12-15 用户决定 0.15）。
 * 实测真实「关闭」p0 为 0.953~0.985（正常）~0.150（轻音量边界样本），
 * 0.15 用于覆盖轻音量/快语速召回；注意与噪声误触 p0≈0.10 余量很窄，
 * 若确认页出现噪声误弹，需回调到 0.20~0.25。 */
static const float k_th_short[2] = {0.15f, 0.15f};
/* 「开灯/关灯」专项门槛：降噪真词实测 0.800~0.996，灵敏真词实测 0.713~0.975，
 * 两模态统一启用 0.50；噪声误触约 0.1。 */
static const float k_th_light[2] = {0.50f, 0.50f};
/* 「打开/启动」专项门槛：两模态统一 0.35，主动禁用该语音命令入口。
 * 实测真实 p0 仅 0.013~0.019，低于门槛；不再触发，避免歧义页误弹。 */
static const float k_th_open[2] = {0.35f, 0.35f};
/* 确认页数字词专项门槛（2026-12-14 实测标定，只作用于 0x31 一号 / 0x32 二号）：
 *   0x31 一号 p0 = 0.963 / 0.974 / 0.992
 *   0x32 二号 p0 = 0.920 / 0.961 / 0.997
 * 噪声/误触命中这两个词时 p0 约 0.01，二者完全可分，故取 0.35（与 k_th_short 同档）。
 * 注意：0x33 三号 / 0x34 四号 的 p0 实测仅 0.010~0.038（text 识别正确但置信度塌陷，
 * 与噪声同域，不可分），不能套 0.35，另见下方 k_th_num34 的 0.010 兜底门槛。 */
static const float k_th_num[2] = {0.35f, 0.35f};
/* 0x33 三号 / 0x34 四号 兜底门槛 0.010（2026-12-15 用户要求定版）：
 *   实测真词 p0 = 0.010~0.038（四号 0.010~0.014、三号 0.010~0.038），
 *   噪声命中 p0 也落在 0.010~0.048；0.010 与真词最小值重合（p0 == 0.010 不丢弃），
 *   只能拦掉 p0 0.005~0.009 的极低置信抖动，无法解决与噪声同域的问题
 *   （根治仍需改词形/二次确认）。 */
static const float k_th_num34[2] = {0.010f, 0.010f};
/* 0x12 确认执行 / 0x13 取消操作 兜底门槛 0.010（2026-12-15 用户要求，四音节词形）：
 *   四音节实测真词 p0：确认执行 0.014~0.124、取消操作 0.063~0.118；噪声 0.014~0.056，
 *   两者完全重叠、不可分。0.010 仅拦 p0 0.005~0.009 的极低置信抖动，
 *   四音节真词最低 0.014（确认执行 第1次），0.010 有 0.004 余量；噪声 0.014~0.056 仍拦不住。 */
static const float k_th_act[2] = {0.010f, 0.010f};

static volatile uint8_t s_mode_req = 1; /* 协议任务写入的目标模态 */
static volatile uint8_t s_mode_run = 0xFF; /* 0xFF=未应用，确保启动时第一时间下发阈值 */
static int s_last_cmd = -1;
static int64_t s_last_cmd_us = 0;
/* A1：判决段内 AFE VAD 是否出现过语音帧，作为「确有有效语音」的判据 */
static bool s_speech_seen = false;
/* A2：判决段内累计 VAD_SPEECH 时长（ms）。两模态下冲击声（鼠标/键盘/喷嚏）
 * 会让 VAD 判到语音但 MultiNet 无文本，短于门槛时不再上报「无法识别」 */
static int s_speech_ms = 0;
#define WP5_MIN_UNREC_SPEECH_MS 400

/* 模态切换：灵敏关 SE 走单麦全向，降噪开 SE 走双麦波束；
 * MultiNet 阈值由 detect_task 串行应用 */
void voice_afe_apply_mode(uint8_t mode)
{
    mode = mode ? 1 : 0;
    if (s_afe_data == NULL) {
        return;
    }
    if (mode == 0) {
        s_afe_handle->disable_se(s_afe_data);
    } else {
        s_afe_handle->enable_se(s_afe_data);
    }
    s_mode_req = mode;
    s_afe_handle->reset_buffer(s_afe_data);
    ESP_LOGW(TAG, "WP5_AFE_APPLY req=%u se=%d", mode, mode == 1);
}

static afe_config_t *afe_config_make(void)
{
    afe_config_t *cfg = afe_config_init(esp_get_input_format(), s_models,
                                        AFE_TYPE_SR, AFE_MODE_LOW_COST);
    if (cfg == NULL) {
        return NULL;
    }

    /* 唤醒词由 MultiNet 命令词实现，不加载 WakeNet */
    cfg->wakenet_init = false;

    /* A1：显式启用 NS，修复此前 ns_init=false 导致 enable_ns 为空操作的问题。
     * SE 与 NS 能否在双麦下串联由 print_pipeline 与 WP5_AFE_CFG 日志验证 */
    cfg->ns_init = true;

    cfg->vad_mode = VAD_MODE_3;
    cfg->vad_min_speech_ms = 192;
    cfg->vad_min_noise_ms = 1000;
    cfg->vad_delay_ms = 192;
    cfg->afe_linear_gain = 1.0f;
    cfg->agc_compression_gain_db = 9;

    ESP_LOGW(TAG, "WP5_AFE_CFG vad=%d speech=%d noise=%d delay=%d gain=%.2f agc=%d se=%d ns=%d",
             (int)cfg->vad_mode, cfg->vad_min_speech_ms,
             cfg->vad_min_noise_ms, cfg->vad_delay_ms,
             (double)cfg->afe_linear_gain, cfg->agc_compression_gain_db,
             (int)cfg->se_init, (int)cfg->ns_init);
    return cfg;
}

static void feed_task(void *arg)
{
    esp_afe_sr_data_t *afe_data = arg;
    int chunksize = s_afe_handle->get_feed_chunksize(afe_data);
    int nch = s_afe_handle->get_feed_channel_num(afe_data);
    int feed_channel = esp_get_feed_channel();

    if (nch != feed_channel) {
        ESP_LOGE(TAG, "feed channel mismatch: afe=%d board=%d", nch, feed_channel);
        s_running = 0;
        vTaskDelete(NULL);
        return;
    }

    int16_t *i2s_buff = malloc((size_t)chunksize * sizeof(int16_t) * feed_channel);
    if (i2s_buff == NULL) {
        ESP_LOGE(TAG, "feed buffer alloc failed");
        s_running = 0;
        vTaskDelete(NULL);
        return;
    }

    ESP_LOGI(TAG, "WP1_FEED chunksize=%d channels=%d", chunksize, feed_channel);
    while (s_running) {
        esp_get_feed_data(true, i2s_buff, chunksize * sizeof(int16_t) * feed_channel);
        s_afe_handle->feed(afe_data, i2s_buff);
    }

    free(i2s_buff);
    vTaskDelete(NULL);
}

static void detect_task(void *arg)
{
    esp_afe_sr_data_t *afe_data = arg;
    int afe_chunksize = s_afe_handle->get_fetch_chunksize(afe_data);
    int frame_ms = afe_chunksize * 1000 / 16000;
    if (frame_ms <= 0) {
        frame_ms = 32;
    }

    char *mn_name = esp_srmodel_filter(s_models, ESP_MN_PREFIX, ESP_MN_CHINESE);
    if (mn_name == NULL) {
        ESP_LOGE(TAG, "no chinese multinet model");
        s_running = 0;
        vTaskDelete(NULL);
        return;
    }

    esp_mn_iface_t *multinet = esp_mn_handle_from_name(mn_name);
    model_iface_data_t *mn_data = multinet->create(mn_name, WP1_MN_TIMEOUT_MS);
    if (mn_data == NULL) {
        ESP_LOGE(TAG, "multinet create failed: %s", mn_name);
        s_running = 0;
        vTaskDelete(NULL);
        return;
    }

    int mu_chunksize = multinet->get_samp_chunksize(mn_data);
    if (mu_chunksize != afe_chunksize) {
        ESP_LOGE(TAG, "chunk mismatch: afe=%d mn=%d", afe_chunksize, mu_chunksize);
    }

    ESP_LOGI(TAG, "WP1_READY mn=%s timeout_ms=%d words=协议下发",
             mn_name, WP1_MN_TIMEOUT_MS);
    ESP_LOGI(TAG, "WP1_MEM heap_free=%u psram_free=%u psram_total=%u",
             (unsigned)esp_get_free_heap_size(),
             (unsigned)heap_caps_get_free_size(MALLOC_CAP_SPIRAM),
             (unsigned)heap_caps_get_total_size(MALLOC_CAP_SPIRAM));

    voice_proto_start(multinet, mn_data, mn_name);

    bool grammar_wake_only = false;
    uint32_t grammar_epoch = voice_proto_grammar_epoch();
    float gain_applied = -1.0f;

    while (s_running) {
        /* 模态切换：在本任务内串行应用 MultiNet 阈值，避免与 proto_task 并发访问模型 */
        if (s_mode_req != s_mode_run) {
            s_mode_run = s_mode_req;
            s_last_cmd = -1;
            s_last_cmd_us = 0;
            if (multinet->set_det_threshold != NULL) {
                int rc = multinet->set_det_threshold(mn_data, k_th_det[s_mode_run]);
                ESP_LOGW(TAG, "WP5_MN_TH mode=%u th=%.2f rc=%d",
                         s_mode_run, (double)k_th_det[s_mode_run], rc);
            }
        }

        /* 唤醒等待态：窗关时切 0x14+变体专用词表；命中 0x14/开窗后恢复 24 词全表。
         * 仅在 mn_ready（START 后且非暂停）执行，避免与 INIT_COMMIT 并发访问模型。 */
        if (voice_proto_mn_ready()) {
            uint32_t ep = voice_proto_grammar_epoch();
            if (ep != grammar_epoch) {
                grammar_epoch = ep;
                grammar_wake_only = false; /* INIT_COMMIT/全表恢复后实际为全表 */
            }
            bool want_wake_only = voice_proto_wake_waiting();
            if (want_wake_only != grammar_wake_only) {
                voice_proto_apply_wake_grammar(want_wake_only);
                grammar_wake_only = want_wake_only;
                grammar_epoch = voice_proto_grammar_epoch();
                s_speech_seen = false;
                s_speech_ms = 0;
            }
        }

        /* 结果槽被占用时暂停产生新业务结果，但仍要 fetch 释放 AFE 环形缓冲 */
        if (voice_proto_result_busy()) {
            s_afe_handle->fetch(afe_data);
            vTaskDelay(1);
            continue;
        }

        afe_fetch_result_t *res = s_afe_handle->fetch(afe_data);
        if (res == NULL || res->ret_value == ESP_FAIL) {
            ESP_LOGE(TAG, "fetch error");
            break;
        }

        /* A1：只统计送入 MultiNet 的帧，结果槽忙时丢弃的帧不计入语音证据 */
        if (res->vad_state == VAD_SPEECH) {
            s_speech_seen = true;
            s_speech_ms += frame_ms;
        }

        /* WP5：灵敏固定 2.0x；降噪指令模式 1.1x；降噪唤醒等待态 1.2x，开窗回 1.0x（带饱和） */
        float g = k_gain[s_mode_run];
        if (s_mode_run == 1) {
            if (voice_proto_wake_enabled()) {
                g = voice_proto_wake_waiting() ? k_wake_wait_gain : k_gain[1];
            } else {
                g = k_noise_instr_gain;
            }
        }
        if (g != gain_applied) {
            gain_applied = g;
            ESP_LOGW(TAG, "WP5_GAIN gain=%.2f mode=%u wake_en=%d wake_waiting=%d",
                     (double)g, s_mode_run, (int)voice_proto_wake_enabled(),
                     (int)voice_proto_wake_waiting());
        }
        if (g != 1.0f) {
            int n = res->data_size / (int)sizeof(int16_t);
            for (int i = 0; i < n; i++) {
                int32_t v = (int32_t)(res->data[i] * g);
                if (v > 32767) {
                    v = 32767;
                } else if (v < -32768) {
                    v = -32768;
                }
                res->data[i] = (int16_t)v;
            }
        }

        esp_mn_state_t mn_state = multinet->detect(mn_data, res->data);
        if (mn_state == ESP_MN_STATE_DETECTING) {
            continue;
        }

        if (mn_state == ESP_MN_STATE_DETECTED) {
            esp_mn_results_t *r = multinet->get_results(mn_data);
            if (r->num > 0) {
                int cmd = r->command_id[0];
                float p0 = r->prob[0];
                float p1 = (r->num >= 2) ? r->prob[1] : 0.0f;
                uint8_t mode = s_mode_run;

                /* A1：全量记录置信度，用于后续标定 prob/margin 门槛 */
                ESP_LOGW(TAG, "WP5_PROB mode=%u cmd=0x%02X p0=%.3f p1=%.3f text=%s",
                         mode, cmd, (double)p0, (double)p1, r->string);

                /* I2 第1轮：逐项打印同一次 DETECTED 结果内的全部候选
                 * （command_id[i] / phrase_id[i] / prob[i] / r->string），
                 * 仅用于判定「前缀ID + 数字ID」能否落在同一识别结果中；
                 * 不组合参数、不改变判决与提交行为。 */
                for (int i = 0; i < r->num; i++) {
                    ESP_LOGW(TAG, "I2_ITEM i=%d num=%d cmd=0x%02X phrase=%d prob=%.3f text=%s",
                             i, r->num, r->command_id[i], r->phrase_id[i],
                             (double)r->prob[i], r->string);
                }

                bool drop = false;
                bool gated = false; /* 门控丢弃（prob/short/margin）：可上报无法识别 */
                const char *why = "";
                if (k_th_prob[mode] > 0.0f && p0 < k_th_prob[mode]) {
                    drop = true;
                    gated = true;
                    why = "lowprob";
                }
                /* 「开灯/关灯」：降噪模式仅接受高置信度结果 */
                if (!drop && (cmd == 0x01 || cmd == 0x02) && p0 < k_th_light[mode]) {
                    drop = true;
                    gated = true;
                    why = "lightword";
                }
                /* 「关闭」：0.15 门槛（2026-12-15 定版），覆盖轻音量/快语速召回 */
                if (!drop && cmd == 0x10 && p0 < k_th_short[mode]) {
                    drop = true;
                    gated = true;
                    why = "shortword";
                }
                /* 「打开」：灵敏保持历史门槛，降噪恢复高门槛拦截低置信度误报 */
                if (!drop && cmd == 0x11 && p0 < k_th_open[mode]) {
                    drop = true;
                    gated = true;
                    why = "openword";
                }
                /* 确认页数字词：0x31/0x32 可分（真词 0.92~0.99）→ 0.35 门槛拦噪声低 p0 误选；
                 * 0x33/0x34 与噪声同域（真词 0.010~0.038）→ 只设 0.010 兜底极限门槛，
                 * 仅拦 p0 0.005~0.009 的极低置信抖动，真词余量≈0；0x12/0x13 同理设 0.010（actword）。
                 * 该门槛命中时静默丢弃（不置 gated），避免确认页内噪声触发
                 * 「无法识别」双鸣与三次静默计数。 */
                if (!drop && (cmd == 0x31 || cmd == 0x32) && p0 < k_th_num[mode]) {
                    drop = true;
                    why = "numword";
                }
                if (!drop && (cmd == 0x33 || cmd == 0x34) && p0 < k_th_num34[mode]) {
                    drop = true;
                    why = "numword34";
                }
                if (!drop && (cmd == 0x12 || cmd == 0x13) && p0 < k_th_act[mode]) {
                    drop = true;
                    why = "actword";
                }
                if (!drop && k_margin[mode] > 0.0f && r->num >= 2 &&
                    (p0 - p1) < k_margin[mode]) {
                    drop = true;
                    gated = true;
                    why = "margin";
                }
                int64_t now = esp_timer_get_time();
                int64_t cooldown_us = (cmd == 0x11) ? WP5_OPEN_COOLDOWN_US : WP5_COOLDOWN_US;
                if (!drop && cmd == s_last_cmd &&
                    (now - s_last_cmd_us) < cooldown_us) {
                    drop = true;
                    why = "cooldown";
                }

                if (drop) {
                    ESP_LOGW(TAG, "WP5_DROP reason=%s cmd=0x%02X p0=%.3f speech=%d",
                             why, cmd, (double)p0, (int)s_speech_seen);
                    /* A1：门控丢弃且确有有效语音时提交无法识别；冷却去重不提交、不计入三次异常 */
                    if (gated && s_speech_seen) {
                        ESP_LOGI(TAG, "WP5_UNREC reason=%s cmd=0x%02X p0=%.3f text=%s",
                                 why, cmd, (double)p0, r->string);
                        voice_proto_submit_unrecognized(r->string);
                    }
                } else {
                    s_last_cmd = cmd;
                    s_last_cmd_us = now;
                    voice_proto_submit_result(cmd, r->phrase_id[0], p0, r->string);
                }
            } else {
                /* DETECTED 但无候选：非门控丢弃，保持原状仅留证据 */
                ESP_LOGW(TAG, "WP5_DETECTED_EMPTY speech=%d", (int)s_speech_seen);
            }
            multinet->clean(mn_data);
            s_speech_seen = false;
            s_speech_ms = 0;
        } else if (mn_state == ESP_MN_STATE_TIMEOUT) {
            esp_mn_results_t *r = multinet->get_results(mn_data);
            int heard = 0;
            const char *text = "";
            if (r != NULL) {
                text = r->string;
                heard = (r->string[0] != '\0') || (r->raw_string[0] != '\0');
            }
            if (heard) {
                ESP_LOGI(TAG, "WP1_UNRECOGNIZED text=%s speech=%d ms=%d", text,
                         (int)s_speech_seen, s_speech_ms);
                voice_proto_submit_unrecognized(text);
            } else if (s_speech_seen) {
                if (s_speech_ms < WP5_MIN_UNREC_SPEECH_MS) {
                    /* A2：两模态下短促冲击声不提示无法识别，避免鼠标/键盘/喷嚏误提示 */
                    ESP_LOGI(TAG, "WP1_SILENCE reason=short_speech ms=%d", s_speech_ms);
                } else {
                    /* B1：VAD 判到有效语音但 MultiNet 超时无文本（词表外语音），
                     * 按赛题一.3「无法识别时双短鸣并提示原因」上报无法识别 */
                    ESP_LOGI(TAG, "WP1_UNRECOGNIZED reason=no_text speech=1 ms=%d",
                             s_speech_ms);
                    voice_proto_submit_unrecognized("");
                }
            } else {
                ESP_LOGI(TAG, "WP1_SILENCE reason=no_speech speech=%d",
                         (int)s_speech_seen);
            }
            multinet->clean(mn_data);
            s_speech_seen = false;
            s_speech_ms = 0;
        }
    }

    multinet->destroy(mn_data);
    ESP_LOGI(TAG, "WP1_DETECT_EXIT");
    vTaskDelete(NULL);
}

void app_main(void)
{
    s_models = esp_srmodel_init("model");
    ESP_ERROR_CHECK(esp_board_init());

    afe_config_t *cfg = afe_config_make();
    if (cfg == NULL) {
        ESP_LOGE(TAG, "afe_config_init failed");
        return;
    }

    s_afe_handle = esp_afe_handle_from_config(cfg);
    s_afe_data = s_afe_handle->create_from_config(cfg);
    afe_config_free(cfg);
    if (s_afe_data == NULL) {
        ESP_LOGE(TAG, "afe create failed");
        return;
    }

    /* A1：打印实际生效的算法流水线，作为 SE/NS 是否串联的证据 */
    s_afe_handle->print_pipeline(s_afe_data);

    s_running = 1;
    xTaskCreatePinnedToCore(&detect_task, "wp1_detect", 8 * 1024, s_afe_data, 5, NULL, 1);
    xTaskCreatePinnedToCore(&feed_task, "wp1_feed", 8 * 1024, s_afe_data, 5, NULL, 0);
}

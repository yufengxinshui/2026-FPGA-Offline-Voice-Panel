#pragma once

#include <stdbool.h>
#include <stdint.h>

#include "esp_mn_iface.h"
#include "model_path.h"

#ifdef __cplusplus
extern "C" {
#endif

/* 启动协议任务：UART0 115200 8N1，AA55 帧格式（TDD 5.1/5.2） */
void voice_proto_start(esp_mn_iface_t *mn, model_iface_data_t *mn_data, const char *mn_name);

/* WP5：应用声学工作点（0=灵敏，1=降噪），由 main.c 实现，运行时生效 */
void voice_afe_apply_mode(uint8_t mode);

/* 结果槽是否被占用：占用时暂停新的业务识别，避免覆盖未 ACK 结果 */
bool voice_proto_result_busy(void);

/* 唤醒等待态控制（ESP 侧） */
bool voice_proto_mn_ready(void);              /* 词表事务完成且未暂停，可安全切词表 */
bool voice_proto_wake_waiting(void);          /* 增强模式 + 窗关 + 非乐观开窗 */
bool voice_proto_wake_enabled(void);          /* 当前是否处于唤醒模式（wake_en=1） */
void voice_proto_apply_wake_grammar(bool wake_only); /* 仅检测任务调用；wake_only=1 仅0x14+变体 */
uint32_t voice_proto_grammar_epoch(void);     /* 全表重建计数，用于检测任务同步已装词表 */

/* 提交一条识别结果（cmd_id=0x14 为唤醒口令） */
void voice_proto_submit_result(int cmd_id, int phrase_id, float prob, const char *text);

/* 提交一条“听到了但未匹配”的 UNRECOGNIZED 结果 */
void voice_proto_submit_unrecognized(const char *text);

#ifdef __cplusplus
}
#endif

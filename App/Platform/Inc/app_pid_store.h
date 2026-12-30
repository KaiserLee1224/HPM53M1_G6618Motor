/**
 * @file    app_pid_store.h
 * @brief   用户 PID 独立扇区；不占 SPRM / FCUR / 齿槽表
 * @author  Kaiser
 *
 * Copyright (c) 2026 Alliance HardwareGroup
 * SPDX-License-Identifier: BSD-3-Clause
 */
#ifndef APP_PID_STORE_H
#define APP_PID_STORE_H
#include <stdint.h>

/** @brief 单条用户覆盖数据；位序为电流/速度/位置各 P、I、D。 */
typedef struct {
    uint32_t profile; /**< 出厂基线和机型指纹 */
    uint32_t mask;    /**< 仅恢复明确保存的字段 */
    float gains[9];   /**< 连续时间增益 */
    uint32_t model;      /**< PID2：Rs / Ls / PWM，独立于机械参数 */
    uint32_t sources;    /**< PID2：每项 3 bit */
    uint32_t version;    /**< 0=旧 PID1，2=统一 PID2 */
} app_pid_overlay_t;

/** @brief 启动读取；0 有记录，1 空，负数 I/O 或格式错误。 */
int app_pid_store_load(app_pid_overlay_t* out);
/** @brief 仅停机窗口调用；mask=0 表示撤销覆盖。0 成功，-1 I/O，-2 校验失败。 */
int app_pid_store_write(const app_pid_overlay_t* overlay);
#endif

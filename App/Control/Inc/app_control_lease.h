/**
 * @file    app_control_lease.h
 * @brief   控制源互斥和运动指令新鲜度（由 IO 任务串行访问）
 * @author  Kaiser
 *
 * Copyright (c) 2026 Alliance HardwareGroup
 * SPDX-License-Identifier: BSD-3-Clause
 */
#ifndef APP_CONTROL_LEASE_H
#define APP_CONTROL_LEASE_H

#include <stdbool.h>
#include <stdint.h>

typedef enum {
    APP_OWNER_IDLE,  /**< 没有远端持有控制权 */
    APP_OWNER_CAN,   /**< CAN 运动指令 */
    APP_OWNER_USB,   /**< USB Bulk 运动指令 */
    APP_OWNER_LOCAL, /**< 本机停机、辨识或调试 */
} app_control_owner_t;

/** @brief 初始化，CAN 超时为 0 时禁用超时报告，仍保留互斥。 */
void app_control_lease_init(uint16_t timeout_ms);
/** @brief 读取当前所有者。 */
app_control_owner_t app_control_owner(void);
/** @brief 检查运动命令是否允许；失能不做此检查。 */
bool app_control_allowed(app_control_owner_t source);
/** @brief 仅在成功使能或接受给定后调用，重复使能不续期。 */
void app_control_accept(app_control_owner_t source, uint32_t cycle, bool enable);
/** @brief 释放所有权，清除上次等待状态。 */
void app_control_release(void);
/** @brief 每个 IO 周期确认 OFF/故障/超时。 */
void app_control_lease_tick(bool suspend_can);
/** @brief 读取当前租约是否已超时。 */
bool app_control_expired(void);
/** @brief 仅接受当前 USB 会话递增心跳。 */
bool app_control_heartbeat(uint32_t seq);

#endif

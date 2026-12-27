/**
 * @file    app_can_pid.h
 * @brief   离线九参数协议 v1，独立于 DM 运动控制路径
 * @author  Kaiser
 *
 * Copyright (c) 2026 Alliance HardwareGroup
 * SPDX-License-Identifier: BSD-3-Clause
 */
#ifndef APP_CAN_PID_H
#define APP_CAN_PID_H
#include <stdint.h>

#define APP_CAN_PID_REQUEST  0x1A0U
#define APP_CAN_PID_RESPONSE 0x1B0U

/** @brief 初始化或 Bus-Off 时丢弃未提交事务；频率单位 Hz。 */
void app_can_pid_init(uint32_t cpu_hz);
/** @brief 按硬件周期计数维护一秒写事务，32 位无符号差处理回绕。 */
void app_can_pid_tick(uint32_t now);
/** @brief 任务上下文：解析独立的 8 字节请求并构造应答，不刷新通信看门狗。 */
void app_can_pid_request(const uint8_t request[8], uint8_t length, uint32_t now,
                         uint8_t response[8]);
#endif

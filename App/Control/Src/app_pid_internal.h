/**
 * @file    app_pid_internal.h
 * @brief   PID 发布私有接口；调用者持有短临界区，写入只允许 OFF
 * @author  Kaiser
 *
 * Copyright (c) 2026 Alliance HardwareGroup
 * SPDX-License-Identifier: BSD-3-Clause
 */
#ifndef APP_PID_INTERNAL_H
#define APP_PID_INTERNAL_H
#include "app_pid.h"
void app_foc_pid_snapshot(app_pid_values_t* values);
void app_motion_pid_snapshot(app_pid_values_t* values);
void app_foc_pid_publish(const app_pid_values_t* values);
void app_motion_pid_publish(const app_pid_values_t* values);
#endif

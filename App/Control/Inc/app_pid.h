/**
 * @file    app_pid.h
 * @brief   三环用户增益：OFF 窗口整体提交，标定基线与用户覆盖分离
 * @author  Kaiser
 *
 * Copyright (c) 2026 Alliance HardwareGroup
 * SPDX-License-Identifier: BSD-3-Clause
 */
#ifndef APP_PID_H
#define APP_PID_H
#include <stdbool.h>
#include <stdint.h>

#define APP_PID_COUNT 9U
#define APP_PID_MASK 0x1ffU
/** @brief 索引 0..8 依次为电流、速度、位置的 Kp/Ki/Kd。 */
typedef struct { float value[APP_PID_COUNT]; } app_pid_values_t;

typedef enum {
    APP_PID_OK = 0, APP_PID_INVALID = 4, APP_PID_RANGE = 5, APP_PID_LOCKED = 6,
    APP_PID_BUSY = 7, APP_PID_UNSUPPORTED = 8, APP_PID_APPLY_ERROR = 12,
    APP_PID_FLASH = 13, APP_PID_VERIFY = 14, APP_PID_CONFLICT = 15
} app_pid_result_t;

/** @brief FCUR 恢复及两个控制器初始化之后、开放命令前调用。 */
void app_pid_init(void);
/** @brief 从控制对象而非待写参数读出九个增益。 */
bool app_pid_read(app_pid_values_t* out);
/** @brief 返回启动基线（FCUR 优先，其次 SPRM/YAML）。 */
const app_pid_values_t* app_pid_factory(void);
/** @brief 校验连续时间增益；不修改状态。 */
app_pid_result_t app_pid_validate(unsigned index, float value);
/** @brief 整体应用掩码内的字段，不写 Flash。 */
app_pid_result_t app_pid_apply(const app_pid_values_t* next, uint32_t mask);
/** @brief 显式保存已应用的覆盖层。 */
app_pid_result_t app_pid_save(void);
/** @brief 先持久撤销覆盖，成功后恢复本次启动基线。 */
app_pid_result_t app_pid_factory_reset(void);
/** @brief 检查配置窗口是否可用。 */
bool app_pid_off(void);
/** @brief 为 CAN 事务阻止并发使能。 */
void app_pid_set_editing(bool editing);
bool app_pid_editing(void);
/** @brief 返回生效/持久掩码及启动恢复诊断。 */
uint32_t app_pid_status(void);
#endif

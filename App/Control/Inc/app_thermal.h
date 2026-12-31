/**
 * @file    app_thermal.h
 * @brief   热模型运行时（1 kHz 推进；向 FOC/motion 提供电流上限）
 * @author  Kaiser
 *
 * Copyright (c) 2026 Alliance HardwareGroup
 * SPDX-License-Identifier: BSD-3-Clause
 */

#ifndef APP_THERMAL_H
#define APP_THERMAL_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/** @brief 初始化（按 MPRM 保护参数 + SPRM 连续限幅复位到环境温度） */
void app_thermal_init(void);

/**
 * @brief 推进热模型（仅 1 kHz IO 任务调用）。
 * @param dt_s 步长 [s]（通常 0.001）
 */
void app_thermal_step(float dt_s);
/** @brief 热跳闸后须冷却至降额终点以下方可清除。 */
bool app_thermal_clear_allowed(void);
/** @brief NTC0/1 各占一字节：无效、低轨、高轨、温度高、码值停滞、过温。 */
uint16_t app_thermal_diagnostics(void);

/**
 * @brief 当前热降额后的电流上限 [A]。
 * @return 0 = 未初始化/关闭（调用方视为不限制）
 * @note 30 kHz 电流环调用，必须驻留 ILM。
 */
float app_thermal_get_limit_a(void);

/** @brief 当前估计温度 [℃]（0 = 未初始化） */
float app_thermal_get_temp_c(void);

#ifdef __cplusplus
}
#endif

#endif /* APP_THERMAL_H */

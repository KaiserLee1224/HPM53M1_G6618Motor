/**
 * @file    algo_thermal.h
 * @brief   一阶热模型与电流降额（纯算法，无硬件依赖）
 * @author  Kaiser
 *
 * 模型：
 *   dT/dt = [ (I / i_rated)² × ΔT_rated − (T − T_amb) ] / τ
 *
 * 由 G6618 数据手册的三个点（7 A 连续、24.3 A/10 s、48.6 A/2 s）拟合 τ。
 * 输入电流采用与调用方相同的口径（本工程为峰值 q 轴电流），只看比值，不做 RMS 换算。
 *
 * Copyright (c) 2026 Alliance HardwareGroup
 * SPDX-License-Identifier: BSD-3-Clause
 */

#ifndef ALGO_THERMAL_H
#define ALGO_THERMAL_H

#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

/**
 * @brief 热模型配置
 */
typedef struct {
    float t_ambient_c;       /**< 环境温度 [℃] */
    float temp_rated_rise_c; /**< 额定电流下的稳态温升 [K] */
    float i_rated_a;         /**< 额定连续电流 [A]（与 iq 同口径） */
    float tau_s;             /**< 一阶时间常数 [s] */
    float t_lower_c;         /**< 降额起点 [℃] */
    float t_upper_c;         /**< 降额终点 [℃]（保持 i_rated） */
    float i_max_a;           /**< 未降额时的上限 [A]（通常为连续限幅） */
} algo_thermal_cfg_t;

/**
 * @brief 热模型状态
 */
typedef struct {
    float temp_c;    /**< 估计温度 [℃] */
    float limit_a;   /**< 当前热限值 [A] */
    bool initialized; /**< 是否已按环境温度初始化 */
} algo_thermal_state_t;

/**
 * @brief 复位到环境温度，限值为 i_max（配置非法时 limit=0）。
 * @param state 状态（不可为 NULL）
 * @param cfg   配置（可为 NULL → 限值 0）
 */
void algo_thermal_reset(algo_thermal_state_t* state, const algo_thermal_cfg_t* cfg);

/**
 * @brief 推进一步热模型（调用频率 ≤1 kHz）。
 * @param state 状态（不可为 NULL）
 * @param cfg   配置（可为 NULL → 不更新）
 * @param iq_a  当前 q 轴电流 [A]（非有限值按 0 处理）
 * @param dt_s  步长 [s]（≤0 或非有限按 1 ms 处理）
 */
void algo_thermal_step(algo_thermal_state_t* state, const algo_thermal_cfg_t* cfg, float iq_a,
                       float dt_s);

/**
 * @brief 由温度计算热限值（线性降额，端点钳位）。
 * @param cfg    配置（可为 NULL → 返回 0）
 * @param temp_c 温度 [℃]
 * @return 电流限值 [A]
 */
float algo_thermal_limit(const algo_thermal_cfg_t* cfg, float temp_c);

#ifdef __cplusplus
}
#endif

#endif /* ALGO_THERMAL_H */

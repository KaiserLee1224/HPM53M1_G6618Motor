/**
 * @file    algo_stall.h
 * @brief   堵转/失速判据（纯算法，无硬件依赖）
 * @author  Kaiser
 *
 * 三条件同时成立并持续 `time_s` 才触发：
 *   1. 命令速度足够大（确实在下"动"的命令）；
 *   2. 反馈速度接近零（轴没有动）；
 *   3. q 轴电流达到限幅的指定比例（确实在出力）。
 *
 * 这样可区分"重载但仍在慢速转动"与"机械卡死"，TORQUE 模式由调用方排除。
 *
 * Copyright (c) 2026 Alliance HardwareGroup
 * SPDX-License-Identifier: BSD-3-Clause
 */

#ifndef ALGO_STALL_H
#define ALGO_STALL_H

#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

/**
 * @brief 堵转判据配置
 */
typedef struct {
    float vel_rad_s;       /**< 命令速度下限 [rad/s]（轴端） */
    float vel_floor_rad_s; /**< 反馈速度上限 [rad/s]（轴端） */
    float iq_ratio;        /**< |iq| / i_limit 下限 [0,1] */
    float time_s;          /**< 持续时间 [s] */
} algo_stall_cfg_t;

/**
 * @brief 堵转判据状态
 */
typedef struct {
    float elapsed_s; /**< 条件连续成立时长 [s] */
    bool fired;      /**< 本轮条件是否已触发（上升沿只报一次） */
} algo_stall_state_t;

/**
 * @brief 推进一步判据。
 * @param state    状态（不可为 NULL）
 * @param cfg      配置（NULL/非法 → 清零并返回 false）
 * @param active   运动是否处于活动状态
 * @param mode_ok  模式是否参与判据（POSITION/SPEED/MIT；TORQUE 传 false）
 * @param vel_cmd  命令速度 [rad/s]
 * @param vel_fb   反馈速度 [rad/s]
 * @param iq_a     q 轴电流请求 [A]
 * @param i_limit_a 当前动态电流限幅 [A]（≤0 表示未知 → 不判）
 * @param dt_s     步长 [s]
 * @return true = 本次调用跨越触发阈值（上升沿）
 */
bool algo_stall_step(algo_stall_state_t* state, const algo_stall_cfg_t* cfg, bool active,
                     bool mode_ok, float vel_cmd, float vel_fb, float iq_a, float i_limit_a,
                     float dt_s);

#ifdef __cplusplus
}
#endif

#endif /* ALGO_STALL_H */

/**
 * @file    algo_regen.h
 * @brief   再生制动转矩限幅（纯算法，无硬件依赖）
 * @author  Kaiser
 *
 * 结构参考 ODrive 的 `max_regen_current + dc_bus_overvoltage_ramp`：
 * 本机没有制动电阻与母线电流采样，用母线电压反馈把"允许的再生功率"折算成制动转矩上限。
 *
 *   headroom = clamp((vbus_stop − vbus) / (vbus_stop − vbus_start), 0, 1)
 *   p_allow  = vbus × i_max × headroom
 *   t_brake  = p_allow / max(|ω|, ω_min)
 *
 * 仅对制动方向（T×ω < 0）生效；驱动方向原样返回。
 *
 * Copyright (c) 2026 Alliance HardwareGroup
 * SPDX-License-Identifier: BSD-3-Clause
 */

#ifndef ALGO_REGEN_H
#define ALGO_REGEN_H

#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

/**
 * @brief 再生限幅配置
 */
typedef struct {
    float i_max_a;         /**< 母线再生电流上限 [A]（0 = 关闭） */
    float vbus_start_v;    /**< 限幅起点 [V] */
    float vbus_stop_v;     /**< 限幅终点 [V]（转矩→0） */
    float omega_min_rad_s; /**< 功率换算的最小 |ω| [rad/s] */
} algo_regen_cfg_t;

/**
 * @brief 再生限幅结果
 */
typedef struct {
    float torque_nm; /**< 限幅后的转矩 [Nm] */
    float p_allow_w; /**< 本拍允许的再生功率 [W]（0 = 不限/关闭） */
    bool limited;    /**< 是否发生限幅 */
} algo_regen_result_t;

/**
 * @brief 计算再生限幅后的转矩。
 * @param cfg       配置（NULL 或非法 → 原样返回）
 * @param torque_nm 期望转矩 [Nm]
 * @param speed_rad_s 轴端速度 [rad/s]
 * @param vbus_v    母线电压 [V]（非有限 → 原样返回）
 * @param out       输出（不可为 NULL）
 */
void algo_regen_limit(const algo_regen_cfg_t* cfg, float torque_nm, float speed_rad_s,
                      float vbus_v, algo_regen_result_t* out);

#ifdef __cplusplus
}
#endif

#endif /* ALGO_REGEN_H */

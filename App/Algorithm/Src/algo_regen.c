/**
 * @file    algo_regen.c
 * @brief   再生制动转矩限幅实现
 * @author  Kaiser
 *
 * Copyright (c) 2026 Alliance HardwareGroup
 * SPDX-License-Identifier: BSD-3-Clause
 */

#include "algo_regen.h"

#include <stddef.h>
#include <stdint.h>

#include "app_ramfunc.h"

/** @brief 位模式有限性判定（避免 libm） */
APP_ATTR_RAMFUNC
static bool regen_finite(float value) {
    union {
        float f;
        uint32_t u;
    } v;

    v.f = value;
    return (v.u & 0x7F800000UL) != 0x7F800000UL;
}

/** @brief 绝对值（ILM 内不调用 libm） */
APP_ATTR_RAMFUNC
static float regen_abs(float value) { return (value < 0.0f) ? -value : value; }

/** @brief 配置是否可用 */
APP_ATTR_RAMFUNC
static bool regen_cfg_valid(const algo_regen_cfg_t* cfg) {
    return (cfg != NULL) && regen_finite(cfg->i_max_a) && regen_finite(cfg->vbus_start_v)
           && regen_finite(cfg->vbus_stop_v) && regen_finite(cfg->omega_min_rad_s)
           && (cfg->i_max_a > 0.0f) && (cfg->vbus_stop_v > cfg->vbus_start_v)
           && (cfg->omega_min_rad_s > 0.0f);
}

APP_ATTR_RAMFUNC
void algo_regen_limit(const algo_regen_cfg_t* cfg, float torque_nm, float speed_rad_s,
                      float vbus_v, algo_regen_result_t* out) {
    float headroom;
    float p_allow;
    float t_allow;
    float mag;

    if (out == NULL) {
        return;
    }
    out->torque_nm = torque_nm;
    out->p_allow_w = 0.0f;
    out->limited = false;

    if (!regen_cfg_valid(cfg) || !regen_finite(torque_nm) || !regen_finite(speed_rad_s)
        || !regen_finite(vbus_v)) {
        return;
    }
    /* 仅制动方向：转矩与速度异号。速度接近 0 时视为不制动。 */
    if ((torque_nm * speed_rad_s) >= 0.0f) {
        return;
    }

    headroom = (cfg->vbus_stop_v - vbus_v) / (cfg->vbus_stop_v - cfg->vbus_start_v);
    if (!(headroom > 0.0f)) {
        headroom = 0.0f;
    }
    if (headroom > 1.0f) {
        headroom = 1.0f;
    }
    p_allow = vbus_v * cfg->i_max_a * headroom;
    if (!(p_allow > 0.0f) || !regen_finite(p_allow)) {
        p_allow = 0.0f;
    }

    mag = regen_abs(speed_rad_s);
    if (mag < cfg->omega_min_rad_s) {
        mag = cfg->omega_min_rad_s;
    }
    t_allow = p_allow / mag;
    if (!regen_finite(t_allow) || (t_allow < 0.0f)) {
        t_allow = 0.0f;
    }

    out->p_allow_w = p_allow;
    if (regen_abs(torque_nm) > t_allow) {
        out->torque_nm = (torque_nm < 0.0f) ? -t_allow : t_allow;
        out->limited = true;
    }
}

/**
 * @file    algo_stall.c
 * @brief   堵转/失速判据实现
 * @author  Kaiser
 *
 * Copyright (c) 2026 Alliance HardwareGroup
 * SPDX-License-Identifier: BSD-3-Clause
 */

#include "algo_stall.h"

#include <stddef.h>
#include <stdint.h>

#include "app_ramfunc.h"

/** @brief 位模式有限性判定（避免 libm） */
APP_ATTR_RAMFUNC
static bool stall_finite(float value) {
    union {
        float f;
        uint32_t u;
    } v;

    v.f = value;
    return (v.u & 0x7F800000UL) != 0x7F800000UL;
}

/** @brief 绝对值（ILM 内不调用 libm） */
APP_ATTR_RAMFUNC
static float stall_abs(float value) { return (value < 0.0f) ? -value : value; }

/** @brief 配置是否可用 */
APP_ATTR_RAMFUNC
static bool stall_cfg_valid(const algo_stall_cfg_t* cfg) {
    return (cfg != NULL) && stall_finite(cfg->vel_rad_s) && stall_finite(cfg->vel_floor_rad_s)
           && stall_finite(cfg->iq_ratio) && stall_finite(cfg->time_s) && (cfg->vel_rad_s > 0.0f)
           && (cfg->vel_floor_rad_s >= 0.0f) && (cfg->iq_ratio > 0.0f) && (cfg->time_s > 0.0f);
}

APP_ATTR_RAMFUNC
static void stall_clear(algo_stall_state_t* state) {
    state->elapsed_s = 0.0f;
    state->fired = false;
}

APP_ATTR_RAMFUNC
bool algo_stall_step(algo_stall_state_t* state, const algo_stall_cfg_t* cfg, bool active,
                     bool mode_ok, float vel_cmd, float vel_fb, float iq_a, float i_limit_a,
                     float dt_s) {
    bool condition;
    float dt;

    if (state == NULL) {
        return false;
    }
    if (!stall_cfg_valid(cfg) || !active || !mode_ok) {
        stall_clear(state);
        return false;
    }
    if (!stall_finite(dt_s) || (dt_s <= 0.0f)) {
        dt = 0.001f;
    } else if (dt_s > 1.0f) {
        dt = 1.0f;
    } else {
        dt = dt_s;
    }

    condition = stall_finite(vel_cmd) && stall_finite(vel_fb) && stall_finite(iq_a)
                && stall_finite(i_limit_a) && (i_limit_a > 0.0f)
                && (stall_abs(vel_cmd) >= cfg->vel_rad_s)
                && (stall_abs(vel_fb) <= cfg->vel_floor_rad_s)
                && (stall_abs(iq_a) >= cfg->iq_ratio * i_limit_a);
    if (!condition) {
        stall_clear(state);
        return false;
    }

    state->elapsed_s += dt;
    if (!state->fired && (state->elapsed_s >= cfg->time_s)) {
        state->fired = true;
        return true;
    }
    return false;
}

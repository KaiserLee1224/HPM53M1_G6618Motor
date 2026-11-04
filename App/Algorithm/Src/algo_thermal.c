/**
 * @file    algo_thermal.c
 * @brief   一阶热模型与电流降额实现
 * @author  Kaiser
 *
 * Copyright (c) 2026 Alliance HardwareGroup
 * SPDX-License-Identifier: BSD-3-Clause
 */

#include "algo_thermal.h"

#include <stddef.h>
#include <stdint.h>

/** @brief 位模式有限性判定（避免 libm；-ffast-math 下不可用 isnan） */
static bool thermal_finite(float value) {
    union {
        float f;
        uint32_t u;
    } v;

    v.f = value;
    return (v.u & 0x7F800000UL) != 0x7F800000UL;
}

/** @brief 绝对值的显式实现（ILM 内不调用 libm） */
static float thermal_abs(float value) { return (value < 0.0f) ? -value : value; }

/** @brief 配置是否可用于推进模型 */
static bool thermal_cfg_valid(const algo_thermal_cfg_t* cfg) {
    return (cfg != NULL) && thermal_finite(cfg->t_ambient_c) && thermal_finite(cfg->i_rated_a)
           && thermal_finite(cfg->tau_s) && thermal_finite(cfg->temp_rated_rise_c)
           && thermal_finite(cfg->i_max_a) && (cfg->i_rated_a > 0.0f) && (cfg->tau_s > 0.0f)
           && (cfg->temp_rated_rise_c > 0.0f) && (cfg->i_max_a >= 0.0f);
}

float algo_thermal_limit(const algo_thermal_cfg_t* cfg, float temp_c) {
    float span;
    float ratio;
    float limit;

    if (!thermal_cfg_valid(cfg) || !thermal_finite(temp_c)) {
        return 0.0f;
    }
    if (cfg->i_max_a <= cfg->i_rated_a) {
        return cfg->i_max_a; /* 无从降额（配置上限不高于额定） */
    }
    if (temp_c <= cfg->t_lower_c) {
        return cfg->i_max_a;
    }
    if (temp_c >= cfg->t_upper_c) {
        return cfg->i_rated_a;
    }
    span = cfg->t_upper_c - cfg->t_lower_c;
    if (!(span > 0.0f)) {
        return cfg->i_rated_a;
    }
    ratio = (cfg->t_upper_c - temp_c) / span; /* (0,1) */
    limit = cfg->i_rated_a + (cfg->i_max_a - cfg->i_rated_a) * ratio;
    if (limit > cfg->i_max_a) {
        limit = cfg->i_max_a;
    }
    if (limit < cfg->i_rated_a) {
        limit = cfg->i_rated_a;
    }
    return limit;
}

void algo_thermal_reset(algo_thermal_state_t* state, const algo_thermal_cfg_t* cfg) {
    if (state == NULL) {
        return;
    }
    state->initialized = true;
    state->temp_c = thermal_cfg_valid(cfg) ? cfg->t_ambient_c : 0.0f;
    state->limit_a = (cfg != NULL) ? algo_thermal_limit(cfg, state->temp_c) : 0.0f;
}

void algo_thermal_step(algo_thermal_state_t* state, const algo_thermal_cfg_t* cfg, float iq_a,
                       float dt_s) {
    float current;
    float dt;
    float heat;
    float cooling;
    float next;

    if ((state == NULL) || !thermal_cfg_valid(cfg)) {
        return;
    }
    if (!state->initialized) {
        algo_thermal_reset(state, cfg);
    }
    if (!thermal_finite(dt_s) || (dt_s <= 0.0f)) {
        dt = 0.001f;
    } else if (dt_s > 1.0f) {
        dt = 1.0f;
    } else {
        dt = dt_s;
    }
    current = thermal_finite(iq_a) ? thermal_abs(iq_a) : 0.0f;
    if (current > 1.0e6f) {
        current = 1.0e6f;
    }

    heat = (current / cfg->i_rated_a) * (current / cfg->i_rated_a) * cfg->temp_rated_rise_c;
    cooling = state->temp_c - cfg->t_ambient_c;
    if (!thermal_finite(heat) || !thermal_finite(cooling)) {
        return; /* 数值异常：保持上一状态 */
    }
    next = state->temp_c + (heat - cooling) * (dt / cfg->tau_s);
    if (!thermal_finite(next)) {
        return;
    }
    /* 模型不模拟低于环境温度；上限防止数值发散（20 倍额定温升） */
    if (next < cfg->t_ambient_c) {
        next = cfg->t_ambient_c;
    }
    if (next > cfg->t_ambient_c + 20.0f * cfg->temp_rated_rise_c) {
        next = cfg->t_ambient_c + 20.0f * cfg->temp_rated_rise_c;
    }
    state->temp_c = next;
    state->limit_a = algo_thermal_limit(cfg, next);
}

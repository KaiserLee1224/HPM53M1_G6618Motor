/**
 * @file    test_algo_thermal.c
 * @brief   一阶热模型与降额曲线自测
 * @author  Kaiser
 *
 * Copyright (c) 2026 Alliance HardwareGroup
 * SPDX-License-Identifier: BSD-3-Clause
 */

#include "algo_thermal.h"
#include "test_util.h"

#include <stdint.h>

static algo_thermal_cfg_t thermal_cfg(void) {
    algo_thermal_cfg_t cfg = {
        .t_ambient_c = 25.0f,
        .temp_rated_rise_c = 105.0f,
        .i_rated_a = 7.0f,
        .tau_s = 115.0f,
        .t_lower_c = 100.0f,
        .t_upper_c = 130.0f,
        .i_max_a = 24.3f,
    };
    return cfg;
}

static float run_current(const algo_thermal_cfg_t* cfg, float current_a, float seconds,
                         float dt_s) {
    algo_thermal_state_t state;
    uint32_t steps = (uint32_t)(seconds / dt_s);
    uint32_t i;

    algo_thermal_reset(&state, cfg);
    for (i = 0U; i < steps; i++) {
        algo_thermal_step(&state, cfg, current_a, dt_s);
    }
    return state.temp_c;
}

void test_algo_thermal_time_to_derate(void) {
    algo_thermal_cfg_t cfg = thermal_cfg();
    algo_thermal_state_t state;

    algo_thermal_reset(&state, &cfg);
    CHECK_NEAR(state.temp_c, 25.0f, 1e-3f);
    CHECK_NEAR(state.limit_a, 24.3f, 1e-3f);

    /* 24.3 A（10 s 额定）：约 10 s 到 130 ℃ */
    for (uint32_t i = 0U; i < 10000U; i++) {
        algo_thermal_step(&state, &cfg, 24.3f, 0.001f);
    }
    CHECK(state.temp_c >= 129.0f);
    CHECK(state.temp_c <= 132.0f);
    CHECK(state.limit_a <= 8.0f);

    /* 继续 30 s，但按热限值闭环（模拟 FOC 实际限流）：应稳定在 130 ℃ / 7 A */
    for (uint32_t i = 0U; i < 30000U; i++) {
        float applied = (state.limit_a < 24.3f) ? state.limit_a : 24.3f;

        algo_thermal_step(&state, &cfg, applied, 0.001f);
    }
    CHECK(state.temp_c >= 128.0f);
    CHECK(state.temp_c <= 133.0f);
    CHECK(state.limit_a >= 6.9f);
    CHECK(state.limit_a <= 7.1f);
}

void test_algo_thermal_peak_2s(void) {
    algo_thermal_cfg_t cfg = thermal_cfg();
    float temp = run_current(&cfg, 48.6f, 2.5f, 0.001f);

    CHECK(temp >= 129.0f);
    CHECK(temp <= 135.0f);
}

void test_algo_thermal_continuous(void) {
    algo_thermal_cfg_t cfg = thermal_cfg();
    float temp = run_current(&cfg, 7.0f, 2000.0f, 0.1f);

    CHECK(temp >= 129.0f);
    CHECK(temp <= 131.0f);
}

void test_algo_thermal_limit_curve(void) {
    algo_thermal_cfg_t cfg = thermal_cfg();

    CHECK_NEAR(algo_thermal_limit(&cfg, 25.0f), 24.3f, 1e-3f);
    CHECK_NEAR(algo_thermal_limit(&cfg, 100.0f), 24.3f, 1e-3f);
    CHECK_NEAR(algo_thermal_limit(&cfg, 115.0f), 15.65f, 1e-2f);
    CHECK_NEAR(algo_thermal_limit(&cfg, 130.0f), 7.0f, 1e-3f);
    CHECK_NEAR(algo_thermal_limit(&cfg, 150.0f), 7.0f, 1e-3f);

    /* 配置上限不高于额定：不降额 */
    cfg.i_max_a = 5.0f;
    CHECK_NEAR(algo_thermal_limit(&cfg, 150.0f), 5.0f, 1e-3f);
}

void test_algo_thermal_guards(void) {
    algo_thermal_cfg_t cfg = thermal_cfg();
    algo_thermal_state_t state;
    union {
        uint32_t u;
        float f;
    } nan_value = {.u = 0x7FC00000UL};
    float before;

    algo_thermal_reset(&state, &cfg);
    before = state.temp_c;
    algo_thermal_step(&state, &cfg, nan_value.f, 0.001f);
    CHECK_NEAR(state.temp_c, before, 1e-6f);

    algo_thermal_step(&state, &cfg, 24.3f, 0.0f); /* 非法 dt → 1 ms */
    CHECK(state.temp_c > before);

    /* 空配置：复位后限值 0，不崩溃 */
    algo_thermal_reset(&state, NULL);
    CHECK_NEAR(state.limit_a, 0.0f, 1e-6f);
    algo_thermal_step(&state, NULL, 10.0f, 0.001f);
    CHECK_NEAR(state.limit_a, 0.0f, 1e-6f);
}

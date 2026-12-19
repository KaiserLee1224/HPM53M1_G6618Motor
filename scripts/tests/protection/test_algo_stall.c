/**
 * @file    test_algo_stall.c
 * @brief   堵转/失速判据自测
 * @author  Kaiser
 *
 * Copyright (c) 2026 Alliance HardwareGroup
 * SPDX-License-Identifier: BSD-3-Clause
 */

#include "algo_stall.h"
#include "test_util.h"

static algo_stall_cfg_t stall_cfg(void) {
    algo_stall_cfg_t cfg = {
        .vel_rad_s = 1.0f,
        .vel_floor_rad_s = 0.1f,
        .iq_ratio = 0.9f,
        .time_s = 0.3f,
    };
    return cfg;
}

void test_algo_stall_triggers(void) {
    algo_stall_cfg_t cfg = stall_cfg();
    algo_stall_state_t state = {0};
    int triggers = 0;
    float elapsed = 0.0f;
    float first_trigger = -1.0f;

    for (int i = 0; i < 600; i++) {
        if (algo_stall_step(&state, &cfg, true, true, 5.0f, 0.05f, 22.0f, 24.3f, 0.001f)) {
            triggers++;
            if (first_trigger < 0.0f) {
                first_trigger = elapsed;
            }
        }
        elapsed += 0.001f;
    }
    CHECK(triggers == 1);
    CHECK(first_trigger >= 0.298f);
    CHECK(first_trigger <= 0.302f);
    CHECK(state.fired);
}

void test_algo_stall_heavy_moving(void) {
    algo_stall_cfg_t cfg = stall_cfg();
    algo_stall_state_t state = {0};

    /* 重载但仍在转：反馈速度高于 floor → 不触发 */
    for (int i = 0; i < 1000; i++) {
        (void)algo_stall_step(&state, &cfg, true, true, 5.0f, 1.0f, 24.3f, 24.3f, 0.001f);
    }
    CHECK(!state.fired);
    CHECK_NEAR(state.elapsed_s, 0.0f, 1e-6f);
}

void test_algo_stall_torque_mode(void) {
    algo_stall_cfg_t cfg = stall_cfg();
    algo_stall_state_t state = {0};

    for (int i = 0; i < 1000; i++) {
        (void)algo_stall_step(&state, &cfg, true, false, 5.0f, 0.0f, 24.3f, 24.3f, 0.001f);
    }
    CHECK(!state.fired);
}

void test_algo_stall_low_current(void) {
    algo_stall_cfg_t cfg = stall_cfg();
    algo_stall_state_t state = {0};

    for (int i = 0; i < 1000; i++) {
        (void)algo_stall_step(&state, &cfg, true, true, 5.0f, 0.0f, 10.0f, 24.3f, 0.001f);
    }
    CHECK(!state.fired);
}

void test_algo_stall_reset_on_gap(void) {
    algo_stall_cfg_t cfg = stall_cfg();
    algo_stall_state_t state = {0};

    for (int i = 0; i < 200; i++) {
        (void)algo_stall_step(&state, &cfg, true, true, 5.0f, 0.0f, 24.3f, 24.3f, 0.001f);
    }
    CHECK(!state.fired);
    CHECK(state.elapsed_s > 0.19f);

    /* 一拍恢复转动：计时清零 */
    (void)algo_stall_step(&state, &cfg, true, true, 5.0f, 1.0f, 24.3f, 24.3f, 0.001f);
    CHECK_NEAR(state.elapsed_s, 0.0f, 1e-6f);

    for (int i = 0; i < 250; i++) {
        (void)algo_stall_step(&state, &cfg, true, true, 5.0f, 0.0f, 24.3f, 24.3f, 0.001f);
    }
    CHECK(!state.fired);
}

void test_algo_stall_small_command(void) {
    algo_stall_cfg_t cfg = stall_cfg();
    algo_stall_state_t state = {0};

    /* 位置保持/近零命令不算堵转 */
    for (int i = 0; i < 1000; i++) {
        (void)algo_stall_step(&state, &cfg, true, true, 0.5f, 0.0f, 24.3f, 24.3f, 0.001f);
    }
    CHECK(!state.fired);
}

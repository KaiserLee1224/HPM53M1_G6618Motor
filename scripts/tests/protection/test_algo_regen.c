/**
 * @file    test_algo_regen.c
 * @brief   再生制动转矩限幅自测
 * @author  Kaiser
 *
 * Copyright (c) 2026 Alliance HardwareGroup
 * SPDX-License-Identifier: BSD-3-Clause
 */

#include "algo_regen.h"
#include "test_util.h"

#include <stdint.h>

static algo_regen_cfg_t regen_cfg(void) {
    algo_regen_cfg_t cfg = {
        .i_max_a = 4.0f,
        .vbus_start_v = 30.0f,
        .vbus_stop_v = 35.0f,
        .omega_min_rad_s = 1.0f,
    };
    return cfg;
}

void test_algo_regen_below_start(void) {
    algo_regen_cfg_t cfg = regen_cfg();
    algo_regen_result_t out;

    algo_regen_limit(&cfg, -10.0f, 10.0f, 29.0f, &out);
    CHECK_NEAR(out.torque_nm, -10.0f, 1e-4f);
    CHECK(!out.limited);
    CHECK_NEAR(out.p_allow_w, 116.0f, 1e-3f);
}

void test_algo_regen_mid_ramp(void) {
    algo_regen_cfg_t cfg = regen_cfg();
    algo_regen_result_t out;

    /* vbus=32.5 → headroom 0.5 → 65 W → 6.5 Nm @10 rad/s */
    algo_regen_limit(&cfg, -20.0f, 10.0f, 32.5f, &out);
    CHECK(out.limited);
    CHECK_NEAR(out.torque_nm, -6.5f, 1e-3f);
    CHECK_NEAR(out.p_allow_w, 65.0f, 1e-3f);
}

void test_algo_regen_stop(void) {
    algo_regen_cfg_t cfg = regen_cfg();
    algo_regen_result_t out;

    algo_regen_limit(&cfg, -20.0f, 10.0f, 35.0f, &out);
    CHECK(out.limited);
    CHECK_NEAR(out.torque_nm, 0.0f, 1e-4f);

    /* 超过 stop 也不得反号 */
    algo_regen_limit(&cfg, -20.0f, 10.0f, 38.0f, &out);
    CHECK_NEAR(out.torque_nm, 0.0f, 1e-4f);
}

void test_algo_regen_drive_direction(void) {
    algo_regen_cfg_t cfg = regen_cfg();
    algo_regen_result_t out;

    algo_regen_limit(&cfg, 20.0f, 10.0f, 34.0f, &out);
    CHECK_NEAR(out.torque_nm, 20.0f, 1e-4f);
    CHECK(!out.limited);

    /* 反向驱动（负转矩、负速度）同样不限 */
    algo_regen_limit(&cfg, -20.0f, -10.0f, 34.0f, &out);
    CHECK_NEAR(out.torque_nm, -20.0f, 1e-4f);
    CHECK(!out.limited);
}

void test_algo_regen_low_speed(void) {
    algo_regen_cfg_t cfg = regen_cfg();
    algo_regen_result_t out;

    /* |ω| < omega_min → 按 1 rad/s 换算，65 W → 65 Nm，20 Nm 不限 */
    algo_regen_limit(&cfg, -20.0f, 0.1f, 32.5f, &out);
    CHECK_NEAR(out.torque_nm, -20.0f, 1e-4f);
    CHECK(!out.limited);
}

void test_algo_regen_invalid(void) {
    algo_regen_cfg_t cfg = regen_cfg();
    algo_regen_result_t out;
    union {
        uint32_t u;
        float f;
    } nan_value = {.u = 0x7FC00000UL};

    cfg.i_max_a = 0.0f;
    algo_regen_limit(&cfg, -20.0f, 10.0f, 34.0f, &out);
    CHECK_NEAR(out.torque_nm, -20.0f, 1e-4f);
    CHECK(!out.limited);

    cfg = regen_cfg();
    algo_regen_limit(&cfg, -20.0f, 10.0f, nan_value.f, &out);
    CHECK_NEAR(out.torque_nm, -20.0f, 1e-4f);
    CHECK(!out.limited);

    algo_regen_limit(NULL, -20.0f, 10.0f, 34.0f, &out);
    CHECK_NEAR(out.torque_nm, -20.0f, 1e-4f);
    CHECK(!out.limited);
}

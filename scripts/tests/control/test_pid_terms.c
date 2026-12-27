/**
 * @file    test_pid_terms.c
 * @brief   PID 增量路径：给定无微分冲击、反馈阻尼、积分抗饱和
 * @author  Kaiser
 *
 * Copyright (c) 2026 Alliance HardwareGroup
 * SPDX-License-Identifier: BSD-3-Clause
 */
#include "test_util.h"
#include "algo_motion.h"
#include "foc_current.h"

void test_pid_terms(void) {
    foc_current_t current;
    foc_current_ctor(&current);
    foc_current_cfg_t cfg = {.kp=1, .sample_time_s=0.0001f, .aw_decay=0.99f};
    CHECK(current.init(&current, &cfg) == 0);
    current._kd = 0.0001f;
    foc_current_in_t in = {.i_max=10, .v_max=4, .i_q_a=1};
    foc_current_out_t out;
    CHECK(current.step(&current, &in, &out)==0);
    CHECK_NEAR(out.v_q, -1, 1e-5f);
    in.i_q_ref = 1;
    current.step(&current, &in, &out);
    CHECK_NEAR(out.v_q, 0, 1e-5f);
    in.i_q_a = 2;
    in.i_d_a = -1;
    current.step(&current, &in, &out);
    CHECK(out.v_q < -1 && out.v_d > 1);
    current.reset(&current);
    current.step(&current, &in, &out);
    CHECK_NEAR(out.v_q, -1, 1e-5f);
    CHECK_NEAR(out.v_d, 1, 1e-5f);

    algo_motion_pi_t speed = {.kd=0.001f};
    CHECK_NEAR(algo_motion_speed(&speed,0,1,1,0,.0001f,10), -1, 1e-5f);
    CHECK_NEAR(algo_motion_speed(&speed,1,1,1,0,.0001f,10), 0, 1e-5f);
    CHECK(algo_motion_speed(&speed,1,2,1,0,.0001f,10) < -1);
    CHECK_NEAR(algo_motion_speed(&speed,1,9,1,0,.0001f,2), -2, 1e-5f);

    algo_position_trim_t pos = {.ki=10,.kd=.5f};
    CHECK_NEAR(algo_motion_position_trim(&pos,1,1,2,.001f,5,false), 1.51f, 1e-5f);
    CHECK_NEAR(algo_motion_position_trim(&pos,1,0,2,.001f,5,true), 2.01f, 1e-5f);
    CHECK_NEAR(algo_motion_position_trim(&pos,1,0,6,.001f,5,false), 6.01f, 1e-5f);
    CHECK_NEAR(algo_motion_position_trim(&pos,1,0,2,.001f,5,false), 2.02f, 1e-5f);
    for (int i=0;i<5000;i++) (void)algo_motion_position_trim(&pos,1,0,2,.001f,5,false);
    CHECK(pos.integral<=1.0f);
}

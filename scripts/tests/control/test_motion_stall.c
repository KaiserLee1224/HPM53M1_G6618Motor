/**
 * @file    test_motion_stall.c
 * @brief   STALL HOLD 命令拒绝对外契约
 * @author  Kaiser
 *
 * Copyright (c) 2026 Alliance HardwareGroup
 * SPDX-License-Identifier: BSD-3-Clause
 */

#include "app_fault.h"
#include "app_motion.h"
#include "test_util.h"

extern uint32_t g_mock_fault_latched;
extern app_fault_action_t g_mock_fault_stall_policy;
extern void mock_params_reset(void);

void test_motion_stall_hold_cmd(void) {
    mock_params_reset();
    app_motion_init();

    g_mock_fault_latched = 0U;
    g_mock_fault_stall_policy = APP_FLT_ACT_HOLD;
    /* 无锁存时不返回 HOLD（后续可能因未标定返回其它码） */
    CHECK(app_motion_speed(1.0f) != APP_MOTION_CMD_HOLD);

    g_mock_fault_latched = APP_FAULT_STALL;
    CHECK(app_motion_prepare_mode_switch() == APP_MOTION_CMD_HOLD);
    CHECK(app_motion_speed(1.0f) == APP_MOTION_CMD_HOLD);
    CHECK(app_motion_torque(0.1f) == APP_MOTION_CMD_HOLD);
    CHECK(app_motion_position(0.1f, 0.0f, 0.0f) == APP_MOTION_CMD_HOLD);
    CHECK(app_motion_position_limited(0.1f, 1.0f, 0.0f, 0.0f) == APP_MOTION_CMD_HOLD);
    CHECK(app_motion_mit(0.0f, 0.0f, 1.0f, 0.1f, 0.0f) == APP_MOTION_CMD_HOLD);

    /* warn-only：policy=WARN → 不冻结、不返回 HOLD */
    g_mock_fault_stall_policy = APP_FLT_ACT_WARN;
    CHECK(app_motion_prepare_mode_switch() == APP_MOTION_CMD_OK);
    CHECK(app_motion_speed(1.0f) != APP_MOTION_CMD_HOLD);

    g_mock_fault_latched = 0U;
    g_mock_fault_stall_policy = APP_FLT_ACT_HOLD;
}

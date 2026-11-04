/**
 * @file    test_main.c
 * @brief   保护算法主机自测入口（热模型 / 再生限幅 / 堵转判据）
 * @author  Kaiser
 *
 * Copyright (c) 2026 Alliance HardwareGroup
 * SPDX-License-Identifier: BSD-3-Clause
 */

#include "test_util.h"

int g_checks = 0;
int g_fails = 0;

void test_algo_thermal_time_to_derate(void);
void test_algo_thermal_peak_2s(void);
void test_algo_thermal_continuous(void);
void test_algo_thermal_limit_curve(void);
void test_algo_thermal_guards(void);
void test_algo_regen_below_start(void);
void test_algo_regen_mid_ramp(void);
void test_algo_regen_stop(void);
void test_algo_regen_drive_direction(void);
void test_algo_regen_low_speed(void);
void test_algo_regen_invalid(void);
void test_algo_stall_triggers(void);
void test_algo_stall_heavy_moving(void);
void test_algo_stall_torque_mode(void);
void test_algo_stall_low_current(void);
void test_algo_stall_reset_on_gap(void);
void test_algo_stall_small_command(void);

int main(void) {
    test_algo_thermal_time_to_derate();
    test_algo_thermal_peak_2s();
    test_algo_thermal_continuous();
    test_algo_thermal_limit_curve();
    test_algo_thermal_guards();
    test_algo_regen_below_start();
    test_algo_regen_mid_ramp();
    test_algo_regen_stop();
    test_algo_regen_drive_direction();
    test_algo_regen_low_speed();
    test_algo_regen_invalid();
    test_algo_stall_triggers();
    test_algo_stall_heavy_moving();
    test_algo_stall_torque_mode();
    test_algo_stall_low_current();
    test_algo_stall_reset_on_gap();
    test_algo_stall_small_command();

    printf("%d checks, %d failures\n", g_checks, g_fails);
    return (g_fails == 0) ? 0 : 1;
}

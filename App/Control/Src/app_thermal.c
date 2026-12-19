/**
 * @file    app_thermal.c
 * @brief   热模型运行时实现
 * @author  Kaiser
 *
 * Copyright (c) 2026 Alliance HardwareGroup
 * SPDX-License-Identifier: BSD-3-Clause
 */

#include "app_thermal.h"

#include "algo_thermal.h"
#include "app_fault.h"
#include "app_foc.h"
#include "app_foc_current.h"
#include "app_motor_params.h"
#include "app_ramfunc.h"
#include "app_software_params.h"

/** 环境温度 [℃]（未做板级测温；保守取 25） */
#define APP_THERMAL_T_AMBIENT_C   (25.0f)
/** 额定电流下的稳态温升 [K]（G6618 手册 105 K） */
#define APP_THERMAL_RATED_RISE_C  (105.0f)

static algo_thermal_state_t s_state;
static float s_limit_a;
static bool s_ready;

/** @brief 由当前参数构造模型配置 */
static void thermal_build_cfg(algo_thermal_cfg_t* cfg) {
    const app_motor_params_t* motor = app_motor_params_current();
    const app_software_params_t* software = app_software_params_current();

    cfg->t_ambient_c = APP_THERMAL_T_AMBIENT_C;
    cfg->temp_rated_rise_c = APP_THERMAL_RATED_RISE_C;
    cfg->i_rated_a = motor->i_rated_a;
    cfg->tau_s = motor->protection.thermal_tau_s;
    cfg->t_lower_c = motor->protection.thermal_t_lower_c;
    cfg->t_upper_c = motor->protection.thermal_t_upper_c;
    cfg->i_max_a = software->i_q_continuous_a;
}

void app_thermal_init(void) {
    algo_thermal_cfg_t cfg;

    thermal_build_cfg(&cfg);
    algo_thermal_reset(&s_state, &cfg);
    s_limit_a = s_state.limit_a;
    s_ready = true;
}

void app_thermal_step(float dt_s) {
    algo_thermal_cfg_t cfg;
    const app_motor_params_t* motor = app_motor_params_current();
    float iq_a = 0.0f;

    if (!s_ready) {
        return;
    }
    thermal_build_cfg(&cfg);

    if ((app_foc_get_state() == APP_FOC_STATE_READY) || (app_foc_get_state() == APP_FOC_STATE_RUN)) {
        /* 用 ~32 Hz 平均电流：热时间常数 115 s，单拍瞬时值没有意义 */
        iq_a = g_foc_current_snapshot.i_q_avg_a;
    }
    algo_thermal_step(&s_state, &cfg, iq_a, dt_s);
    s_limit_a = s_state.limit_a;

    /* 热 TRIP 是唯一允许卸力的例外；已锁存时不重复 raise（避免事件计数膨胀） */
    if ((motor->protection.thermal_t_trip_c > 0.0f)
        && (s_state.temp_c >= motor->protection.thermal_t_trip_c)
        && ((app_fault_get_latched() & APP_FAULT_THERMAL) == 0U)) {
        app_fault_raise(APP_FAULT_THERMAL);
    }
}

APP_ATTR_RAMFUNC
float app_thermal_get_limit_a(void) { return s_ready ? s_limit_a : 0.0f; }

float app_thermal_get_temp_c(void) { return s_ready ? s_state.temp_c : 0.0f; }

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
#include "app_analog_signal.h"
#include <math.h>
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
static uint16_t s_ntc_flags;
static float s_reset_temp_c;
static uint16_t s_last_raw[2];
static float s_unchanged_s[2];
static bool s_hot[2];

/** @brief 分路诊断；硬件型号未核实，实测温度只告警，不代替绕组模型。 */
static uint16_t thermal_sensor_flags(unsigned index, float dt, const algo_thermal_cfg_t* cfg,
                                     float trip) {
    adc_channel_t ch = (adc_channel_t)(ADC_CH_NTC0 + index);
    uint16_t raw;
    float temp;
    if (!app_adc_get_raw(ch, &raw)) return 1U;
    if (raw == s_last_raw[index]) {
        if (s_unchanged_s[index] < 6.0f) s_unchanged_s[index] += dt;
    } else {
        s_unchanged_s[index] = 0.0f;
        s_last_raw[index] = raw;
    }
    uint16_t flags = s_unchanged_s[index] >= 5.0f ? 16U : 0U;
    if (raw == 0U) return flags | 3U;
    if (raw >= 65534U) return flags | 5U;
    if (!app_analog_signal_ntc_temp_c(ch, &temp)) return flags | 1U;
    if (temp >= cfg->t_lower_c) s_hot[index] = true;
    else if (temp <= cfg->t_lower_c - 5.0f) s_hot[index] = false;
    if (s_hot[index]) flags |= 8U;
    if (trip > 0.0f && temp >= trip) flags |= 32U;
    return flags;
}

uint16_t app_thermal_diagnostics(void) { return s_ntc_flags; }

APP_ATTR_RAMFUNC
bool app_thermal_clear_allowed(void) {
    return s_ready && s_state.temp_c < s_reset_temp_c;
}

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
    s_reset_temp_c = cfg->t_upper_c;
    cfg->i_max_a = software->i_q_continuous_a;
}

void app_thermal_init(void) {
    algo_thermal_cfg_t cfg;

    thermal_build_cfg(&cfg);
    algo_thermal_reset(&s_state, &cfg);
    s_limit_a = s_state.limit_a;
    s_ntc_flags = 0x101U;
    for (unsigned i = 0; i < 2; ++i) {
        s_hot[i] = false;
        s_unchanged_s[i] = 0;
        s_last_raw[i] = 0;
    }
    s_ready = true;
}

void app_thermal_step(float dt_s) {
    algo_thermal_cfg_t cfg;
    const app_motor_params_t* motor = app_motor_params_current();
    if (!s_ready) return;
    thermal_build_cfg(&cfg);
    float trip = motor->protection.thermal_t_trip_c;
    float ceiling = app_motor_params_default()->protection.thermal_t_trip_c;
    if (!(trip > 0.0f && trip <= ceiling)) trip = ceiling;
    if (s_reset_temp_c >= trip) s_reset_temp_c = trip - 5.0f;
    s_ntc_flags = thermal_sensor_flags(0, dt_s, &cfg, trip)
                  | (uint16_t)(thermal_sensor_flags(1, dt_s, &cfg, trip) << 8);
    /* 三相平均 i² 与额定相 RMS 同口径，同时覆盖 Id、Iq、换向和辨识激励。 */
    algo_thermal_step(&s_state, &cfg, sqrtf(app_fault_phase_energy()), dt_s);
    s_limit_a = s_state.limit_a;

    /* 热 TRIP 是唯一允许卸力的例外；已锁存时不重复 raise（避免事件计数膨胀） */
    if ((trip > 0.0f) && (s_state.temp_c >= trip)
        && ((app_fault_get_latched() & APP_FAULT_THERMAL) == 0U)) {
        app_fault_raise(APP_FAULT_THERMAL);
    } else if (app_thermal_clear_allowed() && (app_fault_get_codes() & APP_FAULT_THERMAL)) {
        app_fault_recovered(APP_FAULT_THERMAL);
    }
}

APP_ATTR_RAMFUNC
float app_thermal_get_limit_a(void) { return s_ready ? s_limit_a : 0.0f; }

float app_thermal_get_temp_c(void) { return s_ready ? s_state.temp_c : 0.0f; }

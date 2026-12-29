/**
 * @file    app_pid.c
 * @brief   离线九参数校验、控制器原子发布及工厂基线恢复
 * @author  Kaiser
 *
 * Copyright (c) 2026 Alliance HardwareGroup
 * SPDX-License-Identifier: BSD-3-Clause
 */
#include "app_pid_internal.h"
#include "app_foc.h"
#include "app_3phase_inverter.h"
#include "app_foc_current.h"
#include "app_hardware_params.h"
#include "app_motion.h"
#include "app_motor_params.h"
#include "app_pid_store.h"
#include "app_software_params.h"
#include "foc_math.h"
#include "intf_boot.h"
#include "intf_sys.h"
#include <string.h>

static app_pid_values_t s_factory, s_applied;
static uint32_t s_mask, s_saved_mask, s_profile;
static bool s_editing, s_ready, s_restore_error, s_dirty;

void app_pid_set_editing(bool editing) { s_editing = editing; }
bool app_pid_editing(void) { return s_editing; }
const app_pid_values_t* app_pid_factory(void) { return &s_factory; }

uint32_t app_pid_status(void) {
    return s_mask | (s_saved_mask << 9) | ((uint32_t)s_dirty << 18)
           | ((uint32_t)s_restore_error << 19) | ((uint32_t)s_editing << 20);
}

bool app_pid_off(void) {
    app_motion_report_t report;
    app_motion_get_report(&report);
    return s_ready && app_foc_current_is_ready() && !report.active && !app_foc_stop_pending()
           && app_foc_get_state() == APP_FOC_STATE_OFF
           && !app_3phase_inverter_is_enabled() && !app_3phase_inverter_gate_power_is_on();
}

/** @brief 同一临界区内取得三个实际控制器的缓存。 */
static void snapshot(app_pid_values_t* values) {
    app_foc_pid_snapshot(values);
    app_motion_pid_snapshot(values);
}

bool app_pid_read(app_pid_values_t* out) {
    if (!s_ready || !out) return false;
    uint32_t key = intf_sys_irq_save();
    snapshot(out);
    intf_sys_irq_restore(key);
    return true;
}

/** @brief 防止换电机/重辨识后重用不匹配的用户参数。 */
static uint32_t profile(void) {
    const app_motor_params_t* motor = app_motor_params_current();
    const float fields[] = {motor->rs_ohm, motor->ls_h, motor->kt_nm_per_a,
                            motor->reducer_ratio, (float)motor->pole_pairs,
                            (float)app_hardware_params_current()->inverter.pwm_freq_hz};
    return boot_crc32(fields, sizeof(fields)) ^ boot_crc32(&s_factory, sizeof(s_factory));
}

app_pid_result_t app_pid_validate(unsigned index, float value) {
    static const float upper[APP_PID_COUNT] = {10, 10000, 0.0001f, 100, 1000, .01f, 100, 100, 1};
    if (index >= APP_PID_COUNT || !foc_finite(value)) return APP_PID_INVALID;
    if (value < 0 || value > upper[index] || (index % 3U == 0 && value == 0))
        return APP_PID_RANGE;
    if (index < 3) {
        const app_motor_params_t* motor = app_motor_params_current();
        float omega = 6.283185307f * (float)app_hardware_params_current()->inverter.pwm_freq_hz / 15;
        float bound = index == 0 ? omega * motor->ls_h :
                      index == 1 ? omega * motor->rs_ohm : 0.25f * motor->ls_h;
        if (!foc_finite(bound) || bound <= 0 || value > bound) return APP_PID_RANGE;
    }
    return APP_PID_OK;
}

/** @brief USB/终端如只改了单例还没有同步缓存，不能用旧缓存反向覆盖。 */
static bool matches_config(const app_pid_values_t* values) {
    const app_software_params_t* sw = app_software_params_current();
    return values->value[0] == sw->control.current_loop.kp &&
           values->value[1] == sw->control.current_loop.ki &&
           values->value[3] == sw->control.speed_loop.kp &&
           values->value[4] == sw->control.speed_loop.ki &&
           values->value[6] == sw->control.position_loop.pos_gain;
}

/** @brief 已校验、不可失败的短发布段；不做 Flash 操作，不重启外设。 */
static void publish(const app_pid_values_t* values, uint32_t mask) {
    app_software_params_t* sw = app_software_params_mutable();
    uint32_t key = intf_sys_irq_save();
    sw->control.current_loop.kp = values->value[0];
    sw->control.current_loop.ki = values->value[1];
    sw->control.speed_loop.kp = values->value[3];
    sw->control.speed_loop.ki = values->value[4];
    sw->control.position_loop.pos_gain = values->value[6];
    app_foc_pid_publish(values);
    app_motion_pid_publish(values);
    intf_sys_irq_restore(key);
    s_applied = *values;
    s_mask = mask;
    app_software_params_pid_mask(mask);
}

app_pid_result_t app_pid_apply(const app_pid_values_t* next, uint32_t mask) {
    if (!app_pid_off()) return APP_PID_LOCKED;
    if (!next || !mask || (mask & ~APP_PID_MASK)) return APP_PID_INVALID;
    app_pid_values_t old;
    if (!app_pid_read(&old) || !matches_config(&old) || profile() != s_profile)
        return APP_PID_CONFLICT;
    app_pid_values_t updated = old;
    for (unsigned i = 0; i < APP_PID_COUNT; ++i) {
        if (!(mask & (1U << i))) {
            if ((s_mask & (1U << i)) && old.value[i] != s_applied.value[i])
                return APP_PID_CONFLICT;
            continue;
        }
        app_pid_result_t rc = app_pid_validate(i, next->value[i]);
        if (rc != APP_PID_OK) return rc;
        updated.value[i] = next->value[i];
    }
    uint32_t previous_mask = s_mask;
    publish(&updated, s_mask | mask);
    app_pid_values_t actual;
    if (!app_pid_read(&actual) || memcmp(&updated, &actual, sizeof(actual)) != 0) {
        publish(&old, previous_mask);
        return APP_PID_APPLY_ERROR;
    }
    s_dirty = true;
    return APP_PID_OK;
}

/** @brief 只向独立用户日志提交被显式选择的增益。 */
static app_pid_result_t persist(uint32_t mask) {
    app_pid_overlay_t overlay = {.profile = s_profile, .mask = mask};
    for (unsigned i = 0; i < APP_PID_COUNT; ++i)
        if (mask & (1U << i)) overlay.gains[i] = s_applied.value[i];
    int rc = app_pid_store_write(&overlay);
    if (rc) return rc == -2 ? APP_PID_VERIFY : APP_PID_FLASH;
    s_saved_mask = mask;
    s_restore_error = false;
    s_dirty = false;
    return APP_PID_OK;
}

app_pid_result_t app_pid_save(void) {
    if (!app_pid_off()) return APP_PID_LOCKED;
    if (s_editing) return APP_PID_BUSY;
    if (app_software_params_current()->storage != APP_SW_STORAGE_KEEP) return APP_PID_UNSUPPORTED;
    app_pid_values_t actual;
    if (!s_mask || !app_pid_read(&actual) || !matches_config(&actual) ||
        memcmp(&actual, &s_applied, sizeof(actual)) || profile() != s_profile)
        return APP_PID_CONFLICT;
    return persist(s_mask);
}

app_pid_result_t app_pid_factory_reset(void) {
    if (!app_pid_off()) return APP_PID_LOCKED;
    if (s_editing) return APP_PID_BUSY;
    if (profile() != s_profile) return APP_PID_CONFLICT;
    app_pid_result_t rc = persist(0);
    if (rc == APP_PID_OK) publish(&s_factory, 0);
    return rc;
}

void app_pid_init(void) {
    s_editing = s_dirty = s_restore_error = false;
    s_mask = s_saved_mask = 0;
    app_software_params_pid_mask(0);
    s_ready = app_foc_current_is_ready();
    if (!app_pid_off() || !app_pid_read(&s_factory)) {
        /* 无启动基线时禁止读写；不能在后续失能时拿运行期增益补作出厂值。 */
        s_ready = false;
        s_restore_error = true;
        return;
    }
    s_applied = s_factory;
    s_profile = profile();
    if (app_software_params_current()->storage != APP_SW_STORAGE_KEEP) return;
    app_pid_overlay_t overlay;
    int rc = app_pid_store_load(&overlay);
    if (rc != 0 || !overlay.mask) {
        s_restore_error = rc < 0;
        return;
    }
    app_pid_values_t next;
    memcpy(next.value, overlay.gains, sizeof(next.value));
    if (overlay.profile != s_profile || app_pid_apply(&next, overlay.mask) != APP_PID_OK) {
        s_restore_error = true;
        return;
    }
    s_dirty = false;
    s_saved_mask = overlay.mask;
}

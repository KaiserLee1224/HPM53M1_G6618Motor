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

/* 仅由 1 kHz IO 任务变更。ISR 只使用一次发布的控制器镜像。 */
static app_pid_values_t s_defaults, s_factory, s_applied, s_saved;
static uint32_t s_mask, s_saved_mask, s_profile, s_model, s_revision;
static uint32_t s_sources, s_saved_sources, s_invalid, s_dirty;
static bool s_editing, s_ready, s_restore_error, s_fcur, s_trial;

int app_pid_index(const char* name) {
    static const char* const names[APP_PID_COUNT] = {
        "software.control.current_loop.kp", "software.control.current_loop.ki",
        "software.control.current_loop.kd", "software.control.speed_loop.kp",
        "software.control.speed_loop.ki", "software.control.speed_loop.kd",
        "software.control.position_loop.pos_gain", "software.control.position_loop.ki",
        "software.control.position_loop.kd"
    };
    for (unsigned i = 0; i < APP_PID_COUNT; ++i)
        if (name && strcmp(name, names[i]) == 0) return (int)i;
    return -1;
}

uint32_t app_pid_revision(void) { return s_revision; }
void app_pid_boot_fcur(bool present) { s_fcur = present; }

/** @brief 每个字段独立记录来源；相邻字段不受影响。 */
static uint32_t set_source(uint32_t old, unsigned index, unsigned source) {
    unsigned shift = index * 3U;
    return (old & ~(7U << shift)) | ((source & 7U) << shift);
}

void app_pid_set_editing(bool editing) { s_editing = editing; }
bool app_pid_editing(void) { return s_editing; }
const app_pid_values_t* app_pid_factory(void) { return &s_factory; }

uint32_t app_pid_status(void) {
    return s_mask | (s_saved_mask << 9) | ((uint32_t)(s_dirty != 0U) << 18)
           | ((uint32_t)(s_restore_error || s_invalid) << 19) | ((uint32_t)s_editing << 20);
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
static uint32_t legacy_profile(const app_pid_values_t* factory) {
    const app_motor_params_t* motor = app_motor_params_current();
    const float fields[] = {motor->rs_ohm, motor->ls_h, motor->kt_nm_per_a,
                            motor->reducer_ratio, (float)motor->pole_pairs,
                            (float)app_hardware_params_current()->inverter.pwm_freq_hz};
    return boot_crc32(fields, sizeof(fields)) ^ boot_crc32(factory, sizeof(*factory));
}

/** @brief 机械身份改变时禁止跨电机恢复；单独重辨识电气模型不影响外环。 */
static uint32_t profile(void) {
    const app_motor_params_t* motor = app_motor_params_current();
    const float fields[] = {motor->kt_nm_per_a, motor->reducer_ratio, (float)motor->pole_pairs};
    return boot_crc32(fields, sizeof(fields));
}

/** @brief 电流增益还受电阻、电感和采样率约束。 */
static uint32_t current_model(void) {
    const app_motor_params_t* motor = app_motor_params_current();
    const float fields[] = {motor->rs_ohm, motor->ls_h, s_factory.value[0], s_factory.value[1],
                            (float)app_hardware_params_current()->inverter.pwm_freq_hz};
    return boot_crc32(fields, sizeof(fields));
}

bool app_pid_view(app_pid_view_t* out) {
    if (!out || !app_pid_read(&out->active)) return false;
    out->saved = s_saved;
    out->baseline = s_factory;
    out->defaults = s_defaults;
    out->revision = s_revision;
    out->dirty = s_dirty;
    out->sources = s_sources;
    out->invalid = s_invalid;
    out->status = app_pid_status();
    return true;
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
           values->value[6] == sw->control.position_loop.pos_gain &&
           values->value[2] == sw->pid_extra.current_kd &&
           values->value[5] == sw->pid_extra.speed_kd &&
           values->value[7] == sw->pid_extra.position_ki &&
           values->value[8] == sw->pid_extra.position_kd;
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
    sw->pid_extra.current_kd = values->value[2];
    sw->pid_extra.speed_kd = values->value[5];
    sw->pid_extra.position_ki = values->value[7];
    sw->pid_extra.position_kd = values->value[8];
    app_foc_pid_publish(values);
    app_motion_pid_publish(values);
    intf_sys_irq_restore(key);
    s_applied = *values;
    s_mask = mask;
    app_software_params_pid_mask(APP_PID_MASK); /* SPRM 永不接管用户增益 */
}

/** @brief 精确到字段；即使掩码相同也可能存在未保存的数值。 */
static void update_dirty(void) {
    s_dirty = (s_mask ^ s_saved_mask) | (s_trial ? 7U : 0U);
    for (unsigned i = 0; i < APP_PID_COUNT; ++i)
        if (s_applied.value[i] != s_saved.value[i]) s_dirty |= 1U << i;
}

/** @brief 只提交显式选择的项，保留其他通道尚未保存的 RAM 改动。 */
static app_pid_result_t persist(uint32_t fields, uint32_t mask, uint32_t sources,
                                const app_pid_values_t* active) {
    app_pid_overlay_t record = {.version = 2, .profile = s_profile, .model = s_model,
        .mask = (s_saved_mask & ~fields) | (mask & fields), .sources = s_saved_sources};
    app_pid_values_t saved = s_saved;
    for (unsigned i = 0; i < APP_PID_COUNT; ++i) {
        uint32_t bit = 1U << i;
        if (fields & bit) {
            saved.value[i] = active->value[i];
            record.sources = set_source(record.sources, i, sources >> (3U * i));
        }
        if (record.mask & bit) record.gains[i] = saved.value[i];
    }
    int rc = app_pid_store_write(&record);
    if (rc) return rc == -2 ? APP_PID_VERIFY : APP_PID_FLASH;
    s_saved = saved;
    s_saved_mask = record.mask;
    s_saved_sources = record.sources;
    s_invalid &= ~fields;
    s_restore_error = false;
    return APP_PID_OK;
}

app_pid_result_t app_pid_update(app_pid_op_t op, app_pid_source_t source,
                                const app_pid_values_t* values, uint32_t fields, uint32_t revision) {
    if (!app_pid_off()) return APP_PID_LOCKED;
    if (s_editing && !(source == APP_PID_CAN && op == APP_PID_APPLY)) return APP_PID_BUSY;
    if (!fields || (fields & ~APP_PID_MASK) || (unsigned)op > APP_PID_BASELINE)
        return APP_PID_INVALID;
    if (s_revision != revision || s_profile != profile() || s_model != current_model())
        return APP_PID_CONFLICT;
    bool save = op == APP_PID_STORE || op == APP_PID_COMMIT || op == APP_PID_RESET;
    if (save && app_software_params_current()->storage != APP_SW_STORAGE_KEEP)
        return APP_PID_UNSUPPORTED;
    /* 旧模型的值不可在无关 SAVE 时重新签名，须先明确重设受影响字段。 */
    if ((save && (s_invalid & ~fields)) || (s_trial && ((fields & 7U) || save))) return APP_PID_CONFLICT;
    app_pid_values_t old;
    if (!app_pid_read(&old) || !matches_config(&old) || memcmp(&old, &s_applied, sizeof(old)))
        return APP_PID_CONFLICT;
    app_pid_values_t next = old;
    uint32_t mask = s_mask, sources = s_sources;
    for (unsigned i = 0; i < APP_PID_COUNT; ++i) {
        uint32_t bit = 1U << i;
        if (!(fields & bit)) continue;
        unsigned origin = source;
        if (op == APP_PID_REVERT) {
            if (s_invalid & bit) return APP_PID_CONFLICT;
            next.value[i] = s_saved.value[i];
            mask = (mask & ~bit) | (s_saved_mask & bit);
            origin = s_saved_sources >> (3U * i);
        } else if (op == APP_PID_RESET || op == APP_PID_BASELINE) {
            next.value[i] = s_factory.value[i];
            mask &= ~bit;
            origin = op == APP_PID_BASELINE ? source :
                     (s_fcur && i < 2U ? APP_PID_FCUR : APP_PID_DEFAULT);
        } else if (op == APP_PID_STORE) {
            if ((s_invalid & bit) && !(mask & bit)) return APP_PID_CONFLICT;
            continue;
        } else {
            if (!values) return APP_PID_INVALID;
            app_pid_result_t rc = app_pid_validate(i, values->value[i]);
            if (rc != APP_PID_OK) return rc;
            next.value[i] = values->value[i];
            mask |= bit;
        }
        sources = set_source(sources, i, origin);
    }
    uint32_t previous = s_mask;
    if (op != APP_PID_STORE) {
        publish(&next, mask);
        app_pid_values_t actual;
        if (!app_pid_read(&actual) || memcmp(&next, &actual, sizeof(next))) {
            publish(&old, previous);
            return APP_PID_APPLY_ERROR;
        }
    }
    if (save) {
        app_pid_result_t rc = persist(fields, mask, sources, &next);
        if (rc != APP_PID_OK) {
            if (op != APP_PID_STORE) publish(&old, previous);
            return rc;
        }
    }
    s_sources = sources;
    update_dirty();
    ++s_revision;
    return APP_PID_OK;
}

app_pid_result_t app_pid_apply(const app_pid_values_t* next, uint32_t mask) {
    return app_pid_update(APP_PID_APPLY, APP_PID_CAN, next, mask, s_revision);
}

app_pid_result_t app_pid_save(void) {
    if (!app_pid_off()) return APP_PID_LOCKED;
    if (s_editing) return APP_PID_BUSY;
    /* SAVE 不得顺带把 USB 试调值或终端尚未确认的参数持久化。 */
    uint32_t fields = 0;
    for (unsigned i = 0; i < APP_PID_COUNT; ++i) {
        if (((s_sources >> (3U * i)) & 7U) == APP_PID_CAN) fields |= 1U << i;
    }
    if (!fields) return APP_PID_CONFLICT;
    return app_pid_update(APP_PID_STORE, APP_PID_CAN, NULL, fields, s_revision);
}

app_pid_result_t app_pid_factory_reset(void) {
    return app_pid_update(APP_PID_RESET, APP_PID_CAN, NULL, APP_PID_MASK, s_revision);
}

/** @brief 初始值来自 YAML。只有旧格式才从已加载的 SPRM 取差异项。 */
static app_pid_values_t defaults(void) {
    const app_software_params_t* sw = app_software_params_default();
    return (app_pid_values_t){{sw->control.current_loop.kp, sw->control.current_loop.ki,
        sw->pid_extra.current_kd, sw->control.speed_loop.kp, sw->control.speed_loop.ki,
        sw->pid_extra.speed_kd, sw->control.position_loop.pos_gain,
        sw->pid_extra.position_ki, sw->pid_extra.position_kd}};
}

void app_pid_init(void) {
    s_editing = s_restore_error = s_trial = false;
    s_mask = s_saved_mask = s_dirty = s_invalid = 0;
    s_sources = s_saved_sources = 0;
    s_revision = 1U;
    app_software_params_pid_mask(APP_PID_MASK);
    s_ready = app_foc_current_is_ready();
    app_pid_values_t legacy;
    if (!app_pid_off() || !app_pid_read(&legacy)) {
        s_ready = false;
        s_restore_error = true;
        return;
    }
    s_profile = profile();
    s_factory = s_defaults = defaults();
    if (s_fcur) {
        s_factory.value[0] = legacy.value[0];
        s_factory.value[1] = legacy.value[1];
        s_sources = set_source(set_source(0, 0, APP_PID_FCUR), 1, APP_PID_FCUR);
    }
    s_model = current_model();
    if (app_software_params_current()->storage == APP_SW_STORAGE_RESET) {
        app_pid_overlay_t empty = {.version = 2};
        s_restore_error = app_pid_store_write(&empty) != 0;
    }
    app_pid_values_t next = s_factory;
    if (app_software_params_current()->storage == APP_SW_STORAGE_KEEP) {
        app_pid_overlay_t record = {0};
        int rc = app_pid_store_load(&record);
        s_restore_error = rc < 0;
        bool old = record.version == 0U;
        if (old && (rc == 0 || rc == 1)) {
            for (unsigned i = 0; i < APP_PID_COUNT; i++) {
                if (!(0x5bU & (1U << i)) || next.value[i] == legacy.value[i]) continue;
                if (app_pid_validate(i, legacy.value[i]) != APP_PID_OK && legacy.value[i] != 0) {
                    s_restore_error = true;
                    continue;
                }
                next.value[i] = legacy.value[i];
                s_sources = set_source(s_sources, i, APP_PID_LEGACY);
                s_mask |= 1U << i;
            }
        }
        if (rc == 0 && record.mask) {
            bool match = old ? record.profile == legacy_profile(&legacy) : record.profile == s_profile;
            if (!match || (record.mask & ~APP_PID_MASK)) s_invalid = record.mask & APP_PID_MASK;
            else if (!old && record.model != s_model) s_invalid = record.mask & 7U;
            for (unsigned i = 0; i < APP_PID_COUNT; i++) {
                uint32_t bit = 1U << i;
                if (!(record.mask & bit) || (s_invalid & bit)) continue;
                if (app_pid_validate(i, record.gains[i]) != APP_PID_OK) {
                    s_invalid |= bit;
                    continue;
                }
                next.value[i] = record.gains[i];
                s_sources = set_source(s_sources, i, old ? APP_PID_CAN : record.sources >> (3U*i));
                s_mask |= bit;
            }
        }
    }
    publish(&next, s_mask);
    s_saved = next;
    s_saved_mask = s_mask;
    s_saved_sources = s_sources;
}

void app_pid_sync_mirror(void) {
    if (app_pid_off()) publish(&s_applied, s_mask);
}

int app_pid_rebase_current(bool calibrated, bool stored) {
    if (!s_ready) return 0;
    if (!app_pid_off()) return -1;
    bool replace = ((s_saved_mask | s_invalid) & 7U) != 0U;
    app_pid_values_t now;
    if (!app_pid_read(&now)) return -1;
    /* 清除 FCUR 只影响下次启动，当前运行模型仍在使用，不对新模型签名。 */
    if (!calibrated) {
        s_trial = true;
        ++s_revision;
        return 0;
    }
    s_trial = !stored;
    now.value[2] = s_defaults.value[2];
    s_mask &= ~7U;
    for (unsigned i = 0; i < 3; ++i) {
        unsigned origin = i == 2 ? APP_PID_DEFAULT : APP_PID_FCUR;
        s_sources = set_source(s_sources, i, origin);
        if (stored) {
            s_factory.value[i] = s_saved.value[i] = now.value[i];
            s_saved_sources = set_source(s_saved_sources, i, origin);
        }
    }
    publish(&now, s_mask);
    if (stored) {
        s_fcur = true;
        s_saved_mask &= ~7U;
        s_invalid &= ~7U;
    }
    s_model = current_model();
    update_dirty();
    ++s_revision;
    /* 相同模型再次标定也须撤销旧电流覆盖，避免重启后无声复活。 */
    if (stored && replace && app_software_params_current()->storage == APP_SW_STORAGE_KEEP
        && (s_invalid || persist(7U, s_mask, s_sources, &now) != APP_PID_OK)) {
        s_restore_error = true;
        s_invalid |= 7U;
        return -1;
    }
    return 0;
}

/**
 * @file    test_param_terminal_guard.c
 * @brief   Terminal param foc_off 守卫：直接编译命令实现并验证拒绝/接受路径
 * @author  Kaiser
 *
 * Copyright (c) 2026 Alliance HardwareGroup
 * SPDX-License-Identifier: BSD-3-Clause
 */

#include "app_foc.h"
#include "app_motor_params.h"
#include "app_terminal_cmd_param.c"

#include <stdarg.h>
#include <stdlib.h>

static app_foc_state_t s_foc_state;

/** @brief app_foc 层替身：本测试只验证终端守卫，不驱动 FOC */
app_foc_state_t app_foc_get_state(void) { return s_foc_state; }
bool app_foc_stop_pending(void) { return false; }

/** @brief CherrySH 输出替身 */
int csh_printf(chry_shell_t* csh, const char* fmt, ...) {
    (void)csh;
    (void)fmt;
    return 0;
}

int app_terminal_cmd_usage(chry_shell_t* csh, const char* usage) {
    (void)csh;
    (void)usage;
    return -1;
}

int app_terminal_cmd_parse_u32(const char* text, uint32_t* out) {
    char* end = NULL;
    unsigned long value = strtoul(text, &end, 0);

    if ((end == text) || (*end != '\0')) {
        return -1;
    }
    *out = (uint32_t)value;
    return 0;
}

int app_terminal_cmd_parse_float(const char* text, float* out) {
    char* end = NULL;
    float value = strtof(text, &end);

    if ((end == text) || (*end != '\0')) {
        return -1;
    }
    *out = value;
    return 0;
}

/** @return 0 = 通过；非0 = 失败数 */
int test_param_terminal_guard(void) {
    int fails = 0;

    app_motor_params_init();
    *app_motor_params_mutable() = *app_motor_params_default();
    s_foc_state = APP_FOC_STATE_RUN;
    float before = app_motor_params_mutable()->rs_ohm;

    /* FOC 非 OFF：foc_off 字段必须拒绝，且不得写入 RAM */
    if (cmd_param_set(NULL, "motor.rs_ohm", "0.5") == 0) {
        fails++;
    }
    if (app_motor_params_mutable()->rs_ohm != before) {
        fails++;
    }

    /* FOC OFF：接受写入，下一次 foc on 由模型重载消费 */
    s_foc_state = APP_FOC_STATE_OFF;
    if (cmd_param_set(NULL, "motor.rs_ohm", "0.5") != 0) {
        fails++;
    }
    if (app_motor_params_mutable()->rs_ohm != 0.5f) {
        fails++;
    }

    /* 所有 PID 在运行中必须拒绝 */
    s_foc_state = APP_FOC_STATE_RUN;
    if (cmd_param_set(NULL, "software.control.current_loop.kp", "2.0") == 0) {
        fails++;
    }
    if (app_software_params_current()->control.current_loop.kp == 2.0f) {
        fails++;
    }

    /* R25 实时更新；保存必须停机，单项恢复后再保存才能撤销覆盖。 */
    app_hardware_params_init();
    if (cmd_param_set(NULL, "hardware.ntc.r25_ohm", "47000") != 0 ||
        cmd_param_save(NULL) == 0) {
        fails++;
    }
    s_foc_state = APP_FOC_STATE_OFF;
    if (cmd_param_save(NULL) != 0) {
        fails++;
    }
    app_hardware_params_init();
    if (app_hardware_params_current()->ntc.r25_ohm != 47000.0f ||
        cmd_param_reset(NULL, "hardware.ntc.r25_ohm") != 0 ||
        cmd_param_save(NULL) != 0) {
        fails++;
    }
    app_hardware_params_init();
    if (app_hardware_params_current()->ntc.r25_ohm != app_hardware_params_default()->ntc.r25_ohm) {
        fails++;
    }

    *app_motor_params_mutable() = *app_motor_params_default();
    *app_software_params_mutable() = *app_software_params_default();
    return fails;
}

#include "app_pid.h"
static app_pid_view_t s_pid_mock = {.revision=1};
bool app_pid_off(void) { return app_foc_get_state()==APP_FOC_STATE_OFF; }
bool app_pid_editing(void) { return false; }
uint32_t app_pid_revision(void) { return s_pid_mock.revision; }
void app_pid_sync_mirror(void) {}
int app_pid_index(const char* name) {
    return name && !strcmp(name,"software.control.current_loop.kp") ? 0 : -1;
}
bool app_pid_read(app_pid_values_t* out) { *out=s_pid_mock.active; return true; }
bool app_pid_view(app_pid_view_t* view) { *view=s_pid_mock; return true; }
app_pid_result_t app_pid_validate(unsigned index, float value) {
    return (index>=9 || value<0) ? APP_PID_RANGE : APP_PID_OK;
}
app_pid_result_t app_pid_update(app_pid_op_t op, app_pid_source_t src,
        const app_pid_values_t* values, uint32_t mask, uint32_t rev) {
    (void)src;
    if (!app_pid_off()) return APP_PID_LOCKED;
    if (rev!=s_pid_mock.revision) return APP_PID_CONFLICT;
    if (mask==0 || mask>511) return APP_PID_INVALID;
    if (op==APP_PID_COMMIT || op==APP_PID_APPLY) s_pid_mock.active=*values;
    ++s_pid_mock.revision;
    return APP_PID_OK;
}

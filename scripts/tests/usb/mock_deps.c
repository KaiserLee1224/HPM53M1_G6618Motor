/**
 * @file    mock_deps.c
 * @brief   USB 协议主机自测：app_usb_proto.c 的外部依赖替身
 * @author  Kaiser
 *
 * 仅用于宿主机自测，不参与目标固件。
 *
 * Copyright (c) 2026 Alliance HardwareGroup
 * SPDX-License-Identifier: BSD-3-Clause
 */

#include "mock_deps.h"

#include "app_boot.h"
#include "app_can_service.h"
#include "app_cogging_identify.h"
#include "app_cogging_store.h"
#include "app_current_identify.h"
#include "app_debug_rtt.h"
#include "app_fault.h"
#include "app_friction_identify.h"
#include "app_inertia_identify.h"
#include "app_motor_identify.h"
#include "app_usb.h"
#include "intf_clock.h"

#include <string.h>

mock_state_t g_mock;

uint8_t app_can_service_get_node_id(void) { return 13U; }

void mock_reset(void) {
    memset(&g_mock, 0, sizeof(g_mock));

    g_mock.ready = true;
    g_mock.write_rc = 0;
    g_mock.analog_ok = true;
    g_mock.ntc_valid = true;
    g_mock.foc_state = APP_FOC_STATE_OFF;
    g_mock.foc_snap.voltage_utilization = 0.5f;
    g_mock.foc_snap.omega_e_rad_s = 62.831853f;
    g_mock.foc_snap.i_d_a = 0.25f;
    g_mock.foc_snap.i_q_a = -0.5f;
    g_mock.foc_snap.speed_out_rad_s = 1.5f;
    g_mock.motion_snap.torque_nm = 2.0f;
    g_mock.motion_snap.shaft_rad = 0.75f;
    g_mock.motion_snap.mode = APP_MOTION_MODE_TORQUE;
    g_mock.analog.i_u_a = 1.0f;
    g_mock.analog.i_v_a = -2.0f;
    g_mock.analog.i_w_a = 1.0f;
    g_mock.analog.v_bus_v = 24.0f;
    g_mock.analog.r_ntc0_ohm = 100000.0f;
    g_mock.analog.r_ntc1_ohm = 90000.0f;
    g_mock.ntc0_c = 25.0f;
    g_mock.ntc1_c = 30.0f;
    g_mock.enc_pair.valid = true;
    g_mock.enc_pair.raw = 1234U;
    g_mock.enc_pair.rad = 0.5f;
    g_mock.enc_output_raw = 5678U;
    g_mock.rotor_deg = 90.0f;
    g_mock.output_deg = 270.0f;

    g_mock.boot_status_ok = true;
    g_mock.boot_status.control_valid = true;
    g_mock.boot_status.active_slot = 0U;
    g_mock.boot_status.pending_slot = BOOT_SLOT_NONE;
    g_mock.boot_status.running_slot = 0U;
    g_mock.boot_status.upgrade_target_slot = 1U;
    g_mock.boot_status.upgrade_target_valid = false;
    g_mock.boot_status.running_version = 7U;
}

/* ---- bulk 通道 ---- */

int app_usb_bulk_write(const uint8_t *data, size_t len, uint32_t timeout_ms) {
    (void) timeout_ms;

    if (g_mock.write_rc != 0) {
        return g_mock.write_rc;
    }
    if ((data == NULL) || (len > sizeof(g_mock.tx))) {
        return -1;
    }
    memcpy(g_mock.tx, data, len);
    g_mock.tx_len = (uint16_t) len;
    g_mock.tx_count++;
    return 0;
}

int app_usb_bulk_read(uint8_t *data, size_t len) {
    size_t remain = (size_t) (g_mock.rx_len - g_mock.rx_pos);
    size_t count = (remain < len) ? remain : len;

    if (count > 0U) {
        memcpy(data, &g_mock.rx[g_mock.rx_pos], count);
        g_mock.rx_pos = (uint16_t) (g_mock.rx_pos + count);
    }
    return (int) count;
}

bool app_usb_bulk_ready(void) { return g_mock.ready; }

/* ---- 模拟量 / 编码器 ---- */

bool app_analog_signal_read_all(app_analog_values_t *values) {
    *values = g_mock.analog;
    return g_mock.analog_ok;
}

bool app_analog_signal_ntc_temp_c(adc_channel_t ch, float *temp_c) {
    if (!g_mock.ntc_valid) {
        return false;
    }
    *temp_c = (ch == ADC_CH_NTC0) ? g_mock.ntc0_c : g_mock.ntc1_c;
    return true;
}

int app_encoder_output_sample(app_encoder_rotor_snapshot_t *rotor, uint16_t *output) {
    *rotor = g_mock.enc_pair;
    *output = g_mock.enc_output_raw;
    return g_mock.enc_pair.valid ? 0 : -1;
}

int app_encoder_read_deg(app_encoder_id_t id, float *deg) {
    *deg = (id == APP_ENCODER_ROTOR) ? g_mock.rotor_deg : g_mock.output_deg;
    return 0;
}

/* ---- 故障 ---- */

void app_fault_raise(uint32_t code) { g_mock.fault_latched |= code; }
uint32_t app_fault_get_codes(void) { return g_mock.fault_codes; }

uint32_t app_fault_get_latched(void) { return g_mock.fault_latched; }

int app_fault_clear(void) {
    if (g_mock.fault_clear_rc != 0) {
        return g_mock.fault_clear_rc;
    }
    g_mock.fault_codes = 0U;
    g_mock.fault_latched = 0U;
    return 0;
}

/* ---- FOC ---- */

app_foc_state_t app_foc_get_state(void) { return g_mock.foc_state; }

int app_foc_enable(void) {
    if (g_mock.foc_enable_rc == 0) {
        g_mock.foc_state = APP_FOC_STATE_READY;
    }
    return g_mock.foc_enable_rc;
}

int app_foc_request_stop(void) { return g_mock.stop_rc; }

bool app_foc_stop_pending(void) { return g_mock.stop_pending; }

void app_foc_current_get_snapshot(app_foc_current_snapshot_t *out) { *out = g_mock.foc_snap; }

/* ---- OTA/DFU ---- */

int app_boot_get_status(app_boot_status_t *out) {
    if (!g_mock.boot_status_ok || (out == NULL)) {
        return -1;
    }
    *out = g_mock.boot_status;
    return 0;
}

void app_boot_request_dfu(void) {
    /* 真机为 noreturn；主机自测若走到这里说明 50ms 延迟未被清零，直接失败 */
    __builtin_trap();
}

/* ---- motion ---- */

void app_motion_get_snapshot(app_motion_snapshot_t *out) { *out = g_mock.motion_snap; }

int app_motion_torque(float torque) {
    g_mock.motion_call = 1;
    g_mock.motion_arg = torque;
    return g_mock.motion_rc;
}

int app_motion_speed(float speed) {
    g_mock.motion_call = 2;
    g_mock.motion_arg = speed;
    return g_mock.motion_rc;
}

int app_motion_position(float position_rad, float vel_ff_rad_s, float torque_ff_nm) {
    (void) vel_ff_rad_s;
    (void) torque_ff_nm;
    g_mock.motion_call = 3;
    g_mock.motion_arg = position_rad;
    return g_mock.motion_rc;
}

int app_motion_prepare_mode_switch(void) {
    if (g_mock.motion_rc != APP_MOTION_CMD_OK)
        return g_mock.motion_rc;
    g_mock.release_count++;
    return 0;
}

/* ---- 时钟 / 日志 ---- */

uint32_t intf_clock_get_cycle(void) { return g_mock.cycles; }

uint32_t intf_clock_get_cpu_freq(void) { return 480000000U; }

int app_debug_printf(const char *fmt, ...) {
    (void) fmt;
    return 0;
}

/* ---- 自整定（TUNE 控制，v1.10） ---- */

void app_motor_identify_get_result(app_motor_identify_result_t *out) {
    if (out != NULL) {
        *out = (app_motor_identify_result_t){
            .failed = true, .fail_reason = APP_IDENTIFY_REASON_ENCODER,
            .rotor_errors = 12, .rotor_jumps = 3, .skipped_samples = 1, .encoder_issue = 6
        };
    }
}

int app_motor_identify_start(void) { return 0; }

void app_motor_identify_abort(void) {}

int app_motor_identify_apply(void) { return 0; }

int app_motor_identify_apply_values(float offset_rad, float direction) {
    (void) offset_rad;
    (void) direction;
    return 0;
}

int app_motor_identify_save(void) { return 0; }

void app_current_identify_get_result(app_current_identify_result_t *out) {
    if (out != NULL) {
        memset(out, 0, sizeof(*out));
    }
}

int app_current_identify_start(void) { return 0; }

void app_current_identify_abort(void) {}

int app_current_identify_apply(void) { return 0; }

int app_current_identify_apply_values(float rs_ohm, float ld_h, float kp, float ki,
                                      float bandwidth_hz) {
    (void) rs_ohm;
    (void) ld_h;
    (void) kp;
    (void) ki;
    (void) bandwidth_hz;
    return 0;
}

int app_current_identify_save(void) { return 0; }

int app_current_identify_clear(void) { return 0; }

void app_inertia_identify_get_snapshot(app_inertia_identify_snapshot_t *out) {
    if (out != NULL) {
        memset(out, 0, sizeof(*out));
    }
}

int app_inertia_identify_start(float max_current_a) {
    (void) max_current_a;
    return 0;
}

void app_inertia_identify_abort(void) {}

int app_inertia_identify_apply(void) { return 0; }

int app_inertia_identify_apply_value(float j_load_kgm2) {
    (void) j_load_kgm2;
    return 0;
}

int app_inertia_identify_save(void) { return 0; }

void app_cogging_identify_get_snapshot(app_cogging_identify_snapshot_t *out) {
    if (out != NULL) {
        memset(out, 0, sizeof(*out));
    }
}

int app_cogging_identify_start(float speed_rad_s, uint16_t revs) {
    (void) speed_rad_s;
    (void) revs;
    return 0;
}

void app_cogging_identify_abort(void) {}

int app_cogging_identify_apply(void) { return 0; }

void app_friction_identify_get_snapshot(app_friction_identify_snapshot_t *out) {
    if (out != NULL) {
        memset(out, 0, sizeof(*out));
    }
}

int app_friction_identify_start(float tolerance) {
    (void) tolerance;
    return 0;
}

void app_friction_identify_abort(void) {}

int app_friction_identify_apply(void) { return 0; }

int app_friction_identify_apply_values(float coulomb_nm, float viscous_nm_per_rad_s) {
    (void) coulomb_nm;
    (void) viscous_nm_per_rad_s;
    return 0;
}

int app_friction_identify_save(void) { return 0; }

int app_cogging_store_save(void) { return 0; }

int app_cogging_store_clear(void) { return 0; }

/* ---- 运行期参数重载 / 零点 / 多圈位置（v1.9/v1.10 协议） ---- */

int app_foc_current_reload_model(void) { return 0; }

int app_motion_gains(float kp, float ki, float coulomb_nm, float viscous_nm_per_rad_s) {
    (void) kp;
    (void) ki;
    (void) coulomb_nm;
    (void) viscous_nm_per_rad_s;
    return 0;
}

int app_motion_position_gains(float pos_gain, float filter_bandwidth_rad_s) {
    (void) pos_gain;
    (void) filter_bandwidth_rad_s;
    return 0;
}

int app_motion_zero_at(float target_rad) {
    (void) target_rad;
    return 0;
}

int app_motion_save(void) { return 0; }

int app_encoder_set_zero(app_encoder_id_t id) {
    (void) id;
    return 0;
}

int app_encoder_set_zero_angle(app_encoder_id_t id, float deg) {
    (void) id;
    (void) deg;
    return 0;
}

int app_motion_position_multi(float position_rad, float vel_ff_rad_s, float torque_ff_nm) {
    (void) position_rad;
    (void) vel_ff_rad_s;
    (void) torque_ff_nm;
    return g_mock.motion_rc;
}

int app_motion_position_rel(float delta_rad, float vel_ff_rad_s, float torque_ff_nm) {
    (void) delta_rad;
    (void) vel_ff_rad_s;
    (void) torque_ff_nm;
    return g_mock.motion_rc;
}

int app_motion_position_limited(float position_rad, float vel_limit_rad_s, float torque_ff_nm,
                                float iq_limit_a) {
    (void) position_rad;
    (void) vel_limit_rad_s;
    (void) torque_ff_nm;
    (void) iq_limit_a;
    return g_mock.motion_rc;
}

int app_boot_set_active(uint8_t slot) {
    (void) slot;
    return 0;
}

void app_boot_request_dfu_target(uint8_t target_slot) {
    (void) target_slot;
    __builtin_trap();
}

void boot_system_reset(void) { __builtin_trap(); }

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
uint32_t app_fault_get_blocking_latched(void) { return g_mock.fault_latched & ~APP_FAULT_COMM_TIMEOUT; }
uint32_t app_fault_get_first(void) { return g_mock.fault_latched; }
uint32_t app_fault_shadow_count(app_fault_action_t action) {
    return action == APP_FLT_ACT_STOP ? 5000U : (uint32_t)action;
}
uint32_t app_fault_last_event(void) { return g_mock.fault_latched; }
uint8_t app_fault_armed_mask(void) { return 7U; }
bool app_analog_signal_offsets_valid(void) { return true; }
bool app_fault_actions_enabled(void) { return false; }
app_fault_action_t app_fault_get_action(void) { return APP_FLT_ACT_WARN; }
uint8_t app_fault_clear_reason(void) { return 0U; }
float app_foc_current_get_i_limit(void) { return 24.3f; }
uint16_t app_thermal_diagnostics(void) { return 0x0800U; }
void app_fault_recovered(uint32_t bits) { (void)bits; }

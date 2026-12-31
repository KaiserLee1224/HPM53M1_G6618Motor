/**
 * @file    test_can_service.c
 * @brief   MCAN 突发接收与 DM 无效角度回报的端到端主机回归
 * @author  Kaiser
 *
 * Copyright (c) 2026 Alliance HardwareGroup
 * SPDX-License-Identifier: BSD-3-Clause
 */
#include "app_can.h"
#include "app_pid.h"
#include "app_can_protocol.h"
#include "app_can_service.h"
#include "app_control_lease.h"
#include "app_fault.h"
#include "app_foc.h"
#include "app_motion.h"
#include "app_motor_params.h"
#include "app_software_params.h"
#include "test_util.h"
#include <string.h>

static intf_can_irq_callback_t s_irq;
static unsigned s_pending, s_sent, s_commands;
static bool s_valid, s_hold;
static bool s_encoder_recovered, s_encoder_loss;
static app_foc_state_t s_foc_state = APP_FOC_STATE_RUN;
bool app_fault_encoder_warn_recovered(void) { return s_encoder_recovered; }
bool app_foc_encoder_loss_latched(void) { return s_encoder_loss; }
static unsigned s_release_count;
static app_software_params_t s_software;
static app_motor_params_t s_motor;
static uint32_t s_fault;
static uint32_t s_now = 1U;
static uint32_t s_rx_id = 0x131;
static uint8_t s_dlc = 4;
static intf_can_frame_t s_last_tx;
static uint8_t s_request[8];
static bool s_edit, s_off;
static app_pid_values_t s_pid;

bool app_pid_off(void) { return s_off; }
bool app_pid_editing(void) { return s_edit; }
void app_pid_set_editing(bool active) { s_edit=active; }
uint32_t app_pid_revision(void) { return 1; }
uint32_t app_pid_status(void) { return 0; }
bool app_pid_read(app_pid_values_t* out) { *out=s_pid; return true; }
const app_pid_values_t* app_pid_factory(void) { return &s_pid; }
app_pid_result_t app_pid_validate(unsigned i, float v) {
    return i<9 && v>=0 ? APP_PID_OK : APP_PID_RANGE;
}
app_pid_result_t app_pid_apply(const app_pid_values_t* gains, uint32_t mask) {
    (void)mask;
    s_pid=*gains;
    return APP_PID_OK;
}
app_pid_result_t app_pid_save(void) { return APP_PID_OK; }
app_pid_result_t app_pid_factory_reset(void) { return APP_PID_OK; }
uint32_t intf_sys_irq_save(void) { return 0; }
void intf_sys_irq_restore(uint32_t state) { (void)state; }
uint32_t intf_clock_get_cycle(void) { return s_now; }
uint32_t intf_clock_get_cpu_freq(void) { return 480000000U; }
void hpm_can_driver_register(void) {}
uint32_t hpm_can_get_clock_freq(uint8_t id) { (void)id; return 0; }
int intf_can_init(intf_can_inst_t id, const intf_can_cfg_t* cfg) {
    (void)id; (void)cfg; return 0;
}
void intf_can_deinit(intf_can_inst_t id) { (void)id; }
int intf_can_get_status(intf_can_inst_t id, intf_can_status_t* out) {
    (void)id;
    *out = (intf_can_status_t){0};
    return 0;
}
int intf_can_config_filter(intf_can_inst_t id, uint32_t index, const intf_can_filter_elem_t* elem) {
    (void)id; (void)index; (void)elem; return 0;
}
int intf_can_config_irq_callback(intf_can_inst_t id, intf_can_irq_callback_t cb, void* user) {
    (void)id; (void)user; s_irq = cb; return 0;
}
int intf_can_receive_nonblocking(intf_can_inst_t id, intf_can_frame_t* frame) {
    (void)id;
    if (!s_pending) return -1;
    *frame = (intf_can_frame_t){.id = s_rx_id, .dlc = s_dlc};
    float value = (float)s_pending--;
    if (s_rx_id >= 0x190) memcpy(frame->data,s_request,8);
    else memcpy(frame->data, &value, sizeof(value));
    return 0;
}
int intf_can_send_nonblocking(intf_can_inst_t id, const intf_can_frame_t* frame, uint8_t* idx) {
    (void)id; (void)idx;
    s_last_tx = *frame;
    ++s_sent;
    return 0;
}
const app_software_params_t* app_software_params_current(void) { return &s_software; }
const app_motor_params_t* app_motor_params_current(void) { return &s_motor; }
uint32_t app_fault_get_latched(void) { return s_fault; }
uint32_t app_fault_get_blocking_latched(void) { return 0; }
int app_fault_clear(void) { return 0; }
void app_fault_raise(uint32_t code) { s_fault |= code; }
bool app_fault_actions_enabled(void) { return false; }
app_fault_action_t app_fault_get_policy(uint32_t code) { (void)code; return APP_FLT_ACT_WARN; }
app_foc_state_t app_foc_get_state(void) { return s_foc_state; }
bool app_foc_stop_pending(void) { return false; }
int app_foc_enable(void) { return 0; }
int app_foc_request_fault_stop(uint32_t code) { (void)code; return 0; }
void app_foc_current_get_snapshot(app_foc_current_snapshot_t* out) {
    *out = (app_foc_current_snapshot_t){0};
}
bool app_analog_signal_ntc_temp_c(adc_channel_t ch, float* value) {
    (void)ch; *value = 25; return true;
}
void app_motion_get_snapshot(app_motion_snapshot_t* out) { *out = (app_motion_snapshot_t){0}; }
void app_motion_get_report(app_motion_report_t* out) {
    *out = (app_motion_report_t){.valid=s_valid, .active=s_hold,
                                  .mode=APP_MOTION_MODE_POSITION, .shaft_rad=1, .output_direction=1, .speed_rad_s=2};
}
int app_motion_speed(float value) {
    CHECK(value == (s_commands < 13U ? (float)(13U - s_commands) : 1.0f));
    s_commands++;
    return 0;
}
int app_motion_stop(void) { return 0; }
int app_motion_release_output(void) { ++s_release_count; return 0; }
int app_motion_prepare_mode_switch(void) {
    return s_hold ? APP_MOTION_CMD_HOLD : app_motion_release_output();
}
int app_motion_mit(float pos, float vel, float kp, float kd, float torque) {
    (void)pos; (void)vel; (void)kp; (void)kd; (void)torque; return 0;
}
int app_motion_position_limited(float pos, float vel, float torque, float limit) {
    (void)pos; (void)vel; (void)torque; (void)limit; return 0;
}

/** @brief 通过 MCAN 接收替身发送 0x123，核对节点 3 的 0x183 回报。 */
static uint8_t feedback_node_three(void) {
    unsigned sent = s_sent;
    s_rx_id = 0x123;
    s_dlc = 8;
    s_pending = 1;
    s_irq(3, INTF_CAN_EVENT_RX_FIFO0_NEW_MSG, NULL);
    app_can_service_step();
    CHECK(s_sent == sent + 1 && s_last_tx.id == 0x183 && s_last_tx.dlc == 8);
    return s_last_tx.data[0];
}

/** @brief 单次 IRQ 后没有后续报文，余帧仍须按序送达。 */
void test_can_service(void) {
    CHECK(app_can_init() == 0);
    s_software.comm.comm_timeout_ms = 100;
    app_can_service_init(1);
    s_dlc = 1;
    s_pending = 1;
    s_irq(3, INTF_CAN_EVENT_RX_FIFO0_NEW_MSG, NULL);
    CHECK(!app_can_service_watchdog_armed());
    app_can_service_step();
    s_dlc = 4;
    s_rx_id = 0x132;
    s_pending = 4;
    s_irq(3, INTF_CAN_EVENT_RX_FIFO0_NEW_MSG, NULL);
    CHECK(!app_can_service_watchdog_armed());
    s_rx_id = 0x131;
    s_pending = 13;
    s_irq(3, INTF_CAN_EVENT_RX_FIFO0_NEW_MSG, NULL);
    CHECK(s_pending == 9);
    CHECK(!app_can_service_watchdog_armed()); /* 接收中断本身不续期 */
    CHECK(s_sent == 0);
    app_can_service_step();
    CHECK(s_sent == 8);
    CHECK(s_last_tx.id == 0x181 && s_last_tx.dlc == 8 && s_last_tx.data[0] == 0xF1);
    uint16_t pos = app_can_dm_float_to_uint(1.0f, -12.5f, 12.5f, 16);
    CHECK((s_last_tx.data[1] * 256 + s_last_tx.data[2]) == pos);
    CHECK(s_last_tx.data[3] == 0x7F && s_last_tx.data[4] == 0xF7 && s_last_tx.data[5] == 0xFF);
    s_valid = true;
    app_can_service_step();
    CHECK(s_sent == 13 && s_commands == 13 && !s_pending);
    CHECK(s_last_tx.data[0] == 0x11 && s_last_tx.data[3] != 0x7F);
    app_can_service_stats_t stats;
    app_can_service_get_stats(&stats);
    CHECK(stats.invalid_feedback == 8 && stats.first_invalid_cycle == 1);
    CHECK(stats.first_invalid_data[0] == 0xF1);
    CHECK(stats.foreign == 4 && stats.bad_frames == 1);
    /* 同一 IRQ 的余帧在超时后才取出：不能按任务时间重新喂狗，也不能重放。 */
    s_pending = 6;
    s_irq(3, INTF_CAN_EVENT_RX_FIFO0_NEW_MSG, NULL);
    s_now += 48000001U;
    app_can_service_step();
    CHECK((s_fault & APP_FAULT_COMM_TIMEOUT) != 0U);
    CHECK(s_commands == 13 && !s_pending);
    /* 合法控制帧跨 32 位周期回绕；坏帧不能刷新时间戳。 */
    s_now = UINT32_MAX - 1000U;
    s_rx_id = 0x131;
    s_dlc = 4;
    s_pending = 1;
    s_irq(3, INTF_CAN_EVENT_RX_FIFO0_NEW_MSG, NULL);
    app_can_service_step();
    CHECK(app_can_service_watchdog_armed());
    s_fault = 0;
    s_now += 47999999U;
    s_rx_id = 0x151;
    s_pending = 1; /* 1.0f 首字节 0，不是使能 magic */
    s_irq(3, INTF_CAN_EVENT_RX_FIFO0_NEW_MSG, NULL);
    app_can_service_step();
    CHECK(!s_fault);
    s_now += 2U;
    app_can_service_step();
    CHECK(s_fault == APP_FAULT_COMM_TIMEOUT);
    /* HOLD 生效时从位置切换速度：保留原输出，不计为成功切换。 */
    s_hold = true;
    s_rx_id = 0x131;
    s_pending = 1;
    app_can_service_get_stats(&stats);
    uint32_t before = stats.rejected;
    s_irq(3, INTF_CAN_EVENT_RX_FIFO0_NEW_MSG, NULL);
    app_can_service_step();
    app_can_service_get_stats(&stats);
    CHECK(s_release_count == 0 && stats.mode_switch == 0);
    CHECK(stats.rejected == before + 1U);
    /* 保留段、应答帧、其他节点均无回包；参数查询不能给运动续命。 */
    s_hold = false;
    app_can_service_init(1);
    s_dlc=8;
    memcpy(s_request,(uint8_t[]){1,17,0x20,1,0,0,0,0},8);
    unsigned sent=s_sent;
    const uint32_t ignored[]={0x191,0x1b1,0x1a2};
    for(unsigned i=0;i<3;i++) {
        s_rx_id=ignored[i]; s_pending=1;
        s_irq(3,INTF_CAN_EVENT_RX_FIFO0_NEW_MSG,NULL);
        app_can_service_step();
        CHECK(s_sent==sent);
    }
    s_rx_id=0x1a1;
    s_pending=1;
    s_pid.value[3]=32.5f;
    s_irq(3,INTF_CAN_EVENT_RX_FIFO0_NEW_MSG,NULL);
    CHECK(!app_can_service_watchdog_armed() && s_sent==sent);
    app_can_service_step();
    CHECK(!app_can_service_watchdog_armed());
    CHECK(s_sent==sent+1 && s_last_tx.id==0x1b1 && s_last_tx.dlc==8);
    CHECK(!memcmp(s_last_tx.data,(uint8_t[]){0x81,17,0x20,0,0,0,2,0x42},8));
    s_fault=0;
    s_rx_id = 0x131;
    s_dlc = 4;
    s_pending = 1;
    s_irq(3, INTF_CAN_EVENT_RX_FIFO0_NEW_MSG, NULL);
    app_can_service_step();
    CHECK(app_can_service_watchdog_armed());
    s_rx_id = 0x1a1;
    s_dlc = 8;
    s_now+=47999999U;
    s_pending=1;
    s_irq(3,INTF_CAN_EVENT_RX_FIFO0_NEW_MSG,NULL);
    app_can_service_step();
    s_now+=2;
    app_can_service_step();
    CHECK(s_fault==APP_FAULT_COMM_TIMEOUT);
    s_off=true;
    memcpy(s_request,(uint8_t[]){2,18,0,1,8,0,0,0},8);
    s_pending=1;
    s_irq(3,INTF_CAN_EVENT_RX_FIFO0_NEW_MSG,NULL);
    app_can_service_step();
    CHECK(s_edit);
    s_irq(3,INTF_CAN_EVENT_BUS_OFF,NULL);
    app_can_service_step();
    CHECK(!s_edit);
    app_can_service_init(3);
    s_valid = true;
    s_fault = APP_FAULT_ENC_READ;
    CHECK(feedback_node_three() == 0xF3);
    s_encoder_recovered = true;
    CHECK(feedback_node_three() == 0x13);
    CHECK(s_fault == APP_FAULT_ENC_READ); /* 不清历史锁存 */
    s_foc_state = APP_FOC_STATE_OFF;
    CHECK(feedback_node_three() == 0x03);
    s_foc_state = APP_FOC_STATE_RUN;
    s_valid = false;
    CHECK(feedback_node_three() == 0xF3);
    s_valid = true;
    s_fault |= APP_FAULT_ADC_TIMEOUT;
    CHECK(feedback_node_three() == 0xF3);
    s_fault = APP_FAULT_ENC_READ | APP_FAULT_OC_TRIP;
    CHECK(feedback_node_three() == 0xA3);
    s_fault = 0;
    s_encoder_loss = true; /* 即使通用故障被清除，未 OFF 前换相锁仍禁止回 OK */
    CHECK(feedback_node_three() == 0xF3);
    app_can_service_get_stats(&stats);
    CHECK(stats.err_f_count == 4U && stats.invalid_feedback == 1U);
    CHECK(stats.last_f_data[0] == 0xF3 && stats.last_f_encoder_loss);
    CHECK(stats.last_f_latched == 0U && stats.last_f_valid);
    CHECK(s_last_tx.data[3] == 0x7F && s_last_tx.data[4] == 0xF7 && s_last_tx.data[5] == 0xFF);
    s_foc_state = APP_FOC_STATE_OFF;
    app_can_service_step();
    CHECK(!app_can_service_watchdog_armed());
    s_foc_state = APP_FOC_STATE_READY;
    app_control_accept(APP_OWNER_USB, s_now, true);
    CHECK(!app_control_allowed(APP_OWNER_CAN));
    CHECK(app_control_heartbeat(1U));
    CHECK(!app_control_heartbeat(1U));
    s_now += 480000001U;
    app_control_lease_tick(false);
    CHECK(app_control_expired());
    s_foc_state = APP_FOC_STATE_OFF;
    app_control_lease_tick(false);
    CHECK(app_control_owner() == APP_OWNER_IDLE);
    CHECK(!app_control_heartbeat(2U));
    app_can_deinit();
}
void app_fault_recovered(uint32_t bits) { (void)bits; }

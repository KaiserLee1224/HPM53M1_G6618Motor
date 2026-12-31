/**
 * @file    app_control_lease.c
 * @brief   控制源与运动超时；不在接收中断刷新
 * @author  Kaiser
 *
 * Copyright (c) 2026 Alliance HardwareGroup
 * SPDX-License-Identifier: BSD-3-Clause
 */
#include "app_control_lease.h"
#include "app_fault.h"
#include "app_foc.h"
#include "intf_clock.h"

#define USB_HEARTBEAT_MS 1000U

static app_control_owner_t s_owner;
static uint16_t s_can_timeout_ms;
static uint32_t s_cycles_per_ms;
static uint32_t s_last_cycle;
static uint32_t s_heartbeat;
static uint64_t s_elapsed;
static bool s_expired;
static bool s_heartbeat_seen;

void app_control_release(void) {
    if (s_expired) app_fault_recovered(APP_FAULT_COMM_TIMEOUT);
    s_owner = APP_OWNER_IDLE;
    s_expired = false;
    s_heartbeat_seen = false;
    s_elapsed = 0;
}

void app_control_lease_init(uint16_t timeout_ms) {
    app_control_release();
    s_can_timeout_ms = timeout_ms;
    s_cycles_per_ms = intf_clock_get_cpu_freq() / 1000U;
}

app_control_owner_t app_control_owner(void) { return s_owner; }
bool app_control_expired(void) { return s_expired; }

bool app_control_allowed(app_control_owner_t source) {
    app_foc_state_t state = app_foc_get_state();
    if (state == APP_FOC_STATE_OFF) app_control_release();
    return state != APP_FOC_STATE_CALIB && state != APP_FOC_STATE_FAULT
           && !app_foc_stop_pending() && (s_owner == APP_OWNER_IDLE || s_owner == source);
}

void app_control_accept(app_control_owner_t source, uint32_t cycle, bool enable) {
    if (enable && s_owner == source) return;
    if (s_expired) app_fault_recovered(APP_FAULT_COMM_TIMEOUT);
    s_owner = source;
    s_last_cycle = cycle;
    s_elapsed = 0U;
    s_expired = false;
}

bool app_control_heartbeat(uint32_t seq) {
    if (!app_control_allowed(APP_OWNER_USB) || s_owner != APP_OWNER_USB || (s_heartbeat_seen &&
            (seq == s_heartbeat || (uint32_t)(seq - s_heartbeat) > INT32_MAX))) return false;
    s_heartbeat = seq;
    s_heartbeat_seen = true;
    app_control_accept(APP_OWNER_USB, intf_clock_get_cycle(), false);
    return true;
}

void app_control_lease_tick(bool suspend_can) {
    app_foc_state_t state = app_foc_get_state();
    if (state == APP_FOC_STATE_OFF || state == APP_FOC_STATE_FAULT) {
        app_control_release();
        return;
    }
    if (state == APP_FOC_STATE_CALIB || app_foc_stop_pending()) {
        app_control_release();
        s_owner = APP_OWNER_LOCAL;
        return;
    }
    if (s_owner != APP_OWNER_USB && s_owner != APP_OWNER_CAN) return;
    uint32_t now = intf_clock_get_cycle();
    uint32_t delta = now - s_last_cycle;
    s_last_cycle = now;
    uint32_t timeout = s_owner == APP_OWNER_USB ? USB_HEARTBEAT_MS : s_can_timeout_ms;
    if (!timeout || s_expired || (s_owner == APP_OWNER_CAN && suspend_can)) return;
    /* 每拍累积，避免 480 MHz 下 16 位毫秒配置乘法溢出。 */
    s_elapsed += delta;
    if (s_elapsed > (uint64_t)timeout * s_cycles_per_ms) {
        s_expired = true;
        app_fault_raise(APP_FAULT_COMM_TIMEOUT);
    }
}

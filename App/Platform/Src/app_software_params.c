/**
 * @file    app_software_params.c
 * @brief   软件参数访问器（工厂常量来自 build/generated/params_generated.c）
 * @author  Kaiser
 *
 * Copyright (c) 2026 Alliance HardwareGroup
 * SPDX-License-Identifier: BSD-3-Clause
 */

#include "app_software_params.h"

#include "app_param.h"
#include "app_param_record.h"
#include "app_ramfunc.h"
#include "params_generated.h"

#include <stdbool.h>
#include <stddef.h>

_Static_assert(
    APP_SOFTWARE_SPRM_BYTES + sizeof(app_param_record_header_t) <= APP_PARAM_DATA_MAX,
    "software params record exceeds app_param slot");
/* 追加字段迁移基准：旧记录（到 storage 为止）必须能被前缀拷贝接受 */
#define APP_SOFTWARE_PARAMS_V1_SIZE (offsetof(app_software_params_t, speed_observer))
_Static_assert(
    APP_SOFTWARE_PARAMS_V1_SIZE > 0U && APP_SOFTWARE_PARAMS_V1_SIZE < sizeof(app_software_params_t),
    "new software params fields must be appended after storage");

/** 运行期参数单例（boot 时 load；Shell param 命令可写） */
static app_software_params_t s_software_params_current;
static bool s_software_params_initialized;
static uint32_t s_pid_mask;
static float s_stored_pid[5];

/** @brief 记录 SPRM 自身的五个旧字段，不能把 FCUR 或用户覆盖反写到 SPRM。 */
static void remember_pid(const app_software_params_t* sw) {
    s_stored_pid[0] = sw->control.current_loop.kp;
    s_stored_pid[1] = sw->control.current_loop.ki;
    s_stored_pid[2] = sw->control.speed_loop.kp;
    s_stored_pid[3] = sw->control.speed_loop.ki;
    s_stored_pid[4] = sw->control.position_loop.pos_gain;
}

void app_software_params_pid_mask(uint32_t mask) { s_pid_mask = mask; }

const app_software_params_t* app_software_params_default(void) {
    return &g_software_params_factory;
}

int app_software_params_load(app_software_params_t* out) {
    if (out == NULL) {
        return -1;
    }
    *out = g_software_params_factory;
    /* reset/override 都忽略 flash；keep 才加载旧版前缀记录。
     * 记录头仍用固定 generation=1，旧固件保存的记录保持兼容。 */
    if (g_software_params_factory.storage != APP_SW_STORAGE_KEEP) {
        return 0;
    }
    int rc = app_param_record_load_prefix(
        APP_PARAM_KEY_SOFTWARE_PARAMS, out, APP_SOFTWARE_SPRM_BYTES, APP_SOFTWARE_PARAMS_V1_SIZE, 1U);
    out->storage = g_software_params_factory.storage;
    /* 不允许旧 SPRM 中的全策略开关在升级后静默恢复 STOP/HOLD。 */
    out->fault.actions_enable = g_software_params_factory.fault.actions_enable;
    if (!(out->fault.oc_trip_a > 0.0f && out->fault.oc_trip_a <= g_software_params_factory.fault.oc_trip_a))
        out->fault.oc_trip_a = g_software_params_factory.fault.oc_trip_a;
    if (!out->fault.adc_stall_ms || out->fault.adc_stall_ms > g_software_params_factory.fault.adc_stall_ms)
        out->fault.adc_stall_ms = g_software_params_factory.fault.adc_stall_ms;
    return rc;
}

int app_software_params_store(void) {
    /* 经 mutable() 懒初始化：未 init 直接 store 也不落全零记录 */
    app_software_params_t copy = *app_software_params_mutable();
    if (s_pid_mask & 1U) copy.control.current_loop.kp = s_stored_pid[0];
    if (s_pid_mask & 2U) copy.control.current_loop.ki = s_stored_pid[1];
    if (s_pid_mask & 8U) copy.control.speed_loop.kp = s_stored_pid[2];
    if (s_pid_mask & 16U) copy.control.speed_loop.ki = s_stored_pid[3];
    if (s_pid_mask & 64U) copy.control.position_loop.pos_gain = s_stored_pid[4];
    int rc = app_param_record_store(APP_PARAM_KEY_SOFTWARE_PARAMS, &copy, APP_SOFTWARE_SPRM_BYTES, 1U);
    if (rc == 0) remember_pid(&copy);
    return rc;
}

/* 隔离冷启动 Flash 读写，禁止 -O3 内联进 ISR 的参数单例访问器。 */
__attribute__((noinline))
void app_software_params_init(void) {
    app_software_params_load(&s_software_params_current);
    s_software_params_initialized = true;
    s_pid_mask = 0;
    remember_pid(&s_software_params_current);
    /* reset：本次启动已用 YAML 默认，回写一条默认记录；
     * 否则下次 keep 还会看到旧 flash。override 不回写。
     * MPRM/FCUR 的清理由 app_logic 在 flash 就绪后统一编排。 */
    if (g_software_params_factory.storage == APP_SW_STORAGE_RESET) {
        (void)app_software_params_store();
    }
}

APP_ATTR_RAMFUNC /* FOC ISR 读取（电流环增益/限幅） */
    const app_software_params_t*
    app_software_params_current(void) {
    if (!s_software_params_initialized) {
        app_software_params_init();
    }
    return &s_software_params_current;
}

app_software_params_t* app_software_params_mutable(void) {
    if (!s_software_params_initialized) {
        app_software_params_init();
    }
    return &s_software_params_current;
}

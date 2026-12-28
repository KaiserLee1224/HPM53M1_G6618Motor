/**
 * @file    app_hardware_params.c
 * @brief   硬件参数访问器（工厂常量来自 build/generated/params_generated.c）
 * @author  Kaiser
 *
 * Copyright (c) 2026 Alliance HardwareGroup
 * SPDX-License-Identifier: BSD-3-Clause
 */

#include "app_hardware_params.h"

#include "app_param.h"
#include "app_param_record.h"
#include "app_ramfunc.h"
#include "params_generated.h"

#include <stdbool.h>
#include <stddef.h>

/** 运行期参数单例（boot 时 load；Shell param 命令可写） */
static app_hardware_params_t s_hardware_params_current;
static bool s_hardware_params_initialized;

const app_hardware_params_t* app_hardware_params_default(void) {
    return &g_hardware_params_factory;
}

/* NT25 只保存一个 float（Ω），旧固件没有此记录；不要序列化整个硬件域。 */
#define NTC_R25_GENERATION (1U)

/** @brief 与参数元数据范围一致；按位排除非有限值，兼容 -ffast-math。 */
static bool ntc_r25_valid(float value) {
    union {
        float value;
        uint32_t bits;
    } raw = {.value = value};
    return (raw.bits & 0x7F800000U) != 0x7F800000U && value >= 1.0f && value <= 1000000.0f;
}

/** @brief 仅接受长度、代次、CRC 及数值均有效的 R25 覆盖。 */
static bool ntc_r25_load(float* value) {
    return app_param_record_load(APP_PARAM_KEY_NTC_R25, value, sizeof(*value),
                                 NTC_R25_GENERATION) == 0 &&
           ntc_r25_valid(*value);
}

void app_hardware_params_load(app_hardware_params_t* out) {
    if (out == NULL) {
        return;
    }
    *out = g_hardware_params_factory;
    float saved;
    if (ntc_r25_load(&saved)) {
        out->ntc.r25_ohm = saved;
    }
}

int app_hardware_params_store_ntc_r25(void) {
    const float value = app_hardware_params_current()->ntc.r25_ohm;
    if (!s_hardware_params_initialized || !ntc_r25_valid(value)) {
        return -1;
    }
    /* 恢复默认即删除覆盖，以后升级仍跟随新出厂值。键不存在时不会擦写。 */
    if (value == g_hardware_params_factory.ntc.r25_ohm) {
        return app_param_erase(APP_PARAM_KEY_NTC_R25);
    }
    float saved;
    if (ntc_r25_load(&saved) && saved == value) {
        return 0;
    }
    return app_param_record_store(APP_PARAM_KEY_NTC_R25, &value, sizeof(value),
                                  NTC_R25_GENERATION);
}

void app_hardware_params_init(void) {
    app_hardware_params_load(&s_hardware_params_current);
    s_hardware_params_initialized = true;
}

APP_ATTR_RAMFUNC /* FOC ISR 读取（电流换算） */
    const app_hardware_params_t*
    app_hardware_params_current(void) {
    return s_hardware_params_initialized ? &s_hardware_params_current : &g_hardware_params_factory;
}

app_hardware_params_t* app_hardware_params_mutable(void) {
    if (!s_hardware_params_initialized) {
        app_hardware_params_init();
    }
    return &s_hardware_params_current;
}

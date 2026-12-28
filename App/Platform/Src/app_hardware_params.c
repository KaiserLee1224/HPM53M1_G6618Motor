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
#include <string.h>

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

/** @brief HWT1 固定布局；未置位的字段跟随后续固件出厂值，0 ns 可显式保存。 */
typedef struct {
    uint32_t mask;             /**< APP_HARDWARE_* 覆盖位 */
    uint32_t pullup_ohm;       /**< NTC 上拉 [Ω] */
    float b_value_k;           /**< NTC B 常数 [K] */
    uint32_t deadtime_comp_ns; /**< 死区补偿 [ns] */
} hardware_tuning_t;

_Static_assert(sizeof(hardware_tuning_t) == 16U, "HWT1 layout");
#define HARDWARE_TUNING_GENERATION (1U)
static hardware_tuning_t s_saved_tuning;

/** @brief 校验整条记录；B 常数按位拒绝非有限数，兼容 fast-math。 */
static bool tuning_valid(const hardware_tuning_t* tuning) {
    union {
        float value;
        uint32_t bits;
    } beta = {.value = tuning->b_value_k};
    return (tuning->mask & ~APP_HARDWARE_TUNING_ALL) == 0U &&
           (!(tuning->mask & APP_HARDWARE_PULLUP) ||
            (tuning->pullup_ohm >= 1U && tuning->pullup_ohm <= 1000000U)) &&
           (!(tuning->mask & APP_HARDWARE_B_VALUE) ||
            ((beta.bits & 0x7F800000U) != 0x7F800000U &&
             beta.value >= 1.0f && beta.value <= 100000.0f)) &&
           (!(tuning->mask & APP_HARDWARE_DEADTIME_COMP) || tuning->deadtime_comp_ns <= 5000U);
}

/** @brief 从有效记录恢复白名单，绝不从 Flash 加载整个硬件域。 */
static hardware_tuning_t load_tuning(app_hardware_params_t* out) {
    hardware_tuning_t saved;
    if (app_param_record_load(APP_PARAM_KEY_HARDWARE_TUNING, &saved, sizeof(saved),
                              HARDWARE_TUNING_GENERATION) != 0 || !tuning_valid(&saved)) {
        return (hardware_tuning_t){0};
    }
    if (saved.mask & APP_HARDWARE_PULLUP) {
        out->ntc.pullup_ohm = saved.pullup_ohm;
    }
    if (saved.mask & APP_HARDWARE_B_VALUE) {
        out->ntc.b_value_k = saved.b_value_k;
    }
    if (saved.mask & APP_HARDWARE_DEADTIME_COMP) {
        out->inverter.deadtime_comp_ns = saved.deadtime_comp_ns;
    }
    return saved;
}

int app_hardware_params_store_tuning(uint32_t reset_fields) {
    if (!s_hardware_params_initialized || (reset_fields & ~APP_HARDWARE_TUNING_ALL)) {
        return -1;
    }
    hardware_tuning_t next = s_saved_tuning;
    if (reset_fields != 0U) {
        next.mask &= ~reset_fields;
    } else {
        const app_hardware_params_t* current = &s_hardware_params_current;
        const app_hardware_params_t* factory = app_hardware_params_default();
        next = (hardware_tuning_t){
            .pullup_ohm = current->ntc.pullup_ohm,
            .b_value_k = current->ntc.b_value_k,
            .deadtime_comp_ns = current->inverter.deadtime_comp_ns,
            .mask = APP_HARDWARE_TUNING_ALL,
        };
        if (!tuning_valid(&next)) {
            return -1;
        }
        if (next.pullup_ohm == factory->ntc.pullup_ohm) {
            next.mask &= ~APP_HARDWARE_PULLUP;
        }
        if (next.b_value_k == factory->ntc.b_value_k) {
            next.mask &= ~APP_HARDWARE_B_VALUE;
        }
        if (next.deadtime_comp_ns == factory->inverter.deadtime_comp_ns) {
            next.mask &= ~APP_HARDWARE_DEADTIME_COMP;
        }
    }
    /* 未选中的字段统一清零，单项恢复后再次提交不因无效负载而重复擦写。 */
    if (!(next.mask & APP_HARDWARE_PULLUP)) {
        next.pullup_ohm = 0U;
    }
    if (!(next.mask & APP_HARDWARE_B_VALUE)) {
        next.b_value_k = 0.0f;
    }
    if (!(next.mask & APP_HARDWARE_DEADTIME_COMP)) {
        next.deadtime_comp_ns = 0U;
    }
    if (next.mask == 0U) {
        if (app_param_erase(APP_PARAM_KEY_HARDWARE_TUNING) != 0) {
            return -1;
        }
    } else {
        hardware_tuning_t stored;
        if (app_param_record_load(APP_PARAM_KEY_HARDWARE_TUNING, &stored, sizeof(stored),
                                  HARDWARE_TUNING_GENERATION) != 0 ||
            memcmp(&next, &stored, sizeof(next)) != 0) {
            if (app_param_record_store(APP_PARAM_KEY_HARDWARE_TUNING, &next, sizeof(next),
                                       HARDWARE_TUNING_GENERATION) != 0) {
                return -1;
            }
        }
    }
    s_saved_tuning = next;
    return 0;
}

/** @brief 返回持久化快照；单独读取到临时变量时不改动单例。 */
static hardware_tuning_t load_hardware(app_hardware_params_t* out) {
    *out = g_hardware_params_factory;
    float saved;
    if (ntc_r25_load(&saved)) {
        out->ntc.r25_ohm = saved;
    }
    return load_tuning(out);
}

void app_hardware_params_load(app_hardware_params_t* out) {
    if (out != NULL) {
        (void)load_hardware(out);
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
    s_saved_tuning = load_hardware(&s_hardware_params_current);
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

/**
 * @file    app_debug_inverter.c
 * @brief   三相逆变桥逐相调试（PWM1 → 合封预驱）
 * @author  Kaiser
 *
 * 相映射（与板级 pinmux 一致）：
 *   U = PWM1 ch4/5（PA20/21 → HIN1/LIN1）
 *   V = PWM1 ch6/7（PA22/23 → HIN2/LIN2）
 *   W = PWM1 ch0/1（PA24/25 → HIN3/LIN3）
 *
 * 仅响应显式逐相调试命令；平台层负责上电初始化，默认关闭输出。
 *
 * 硬件前提（台架）：
 *   - 母线建议低压限流（如 12~24V / 限流 0.2~0.5A），首次检查不接电机
 *
 * Copyright (c) 2026 Alliance HardwareGroup
 * SPDX-License-Identifier: BSD-3-Clause
 */

#include "app_debug_inverter.h"

#include "app_3phase_inverter.h"
#include "app_debug_rtt.h"

#define INVERTER_PHASE_MASK_ALL (0x07U)

void app_debug_inverter_set_output(uint8_t mask) {
    mask &= INVERTER_PHASE_MASK_ALL;

    if (mask == 0U) {
        app_3phase_inverter_disable();
    } else {
#if !defined(APP_ALLOW_RAW_BRIDGE_DEBUG) || !APP_ALLOW_RAW_BRIDGE_DEBUG
        app_debug_printf("[DEBUG] raw bridge output disabled\r\n");
        return;
#endif
        (void)app_3phase_inverter_enable();
        for (uint8_t i = 0U; i < (uint8_t)APP_3PHASE_COUNT; i++) {
            if ((mask & (uint8_t)(1U << i)) != 0U) {
                (void)app_3phase_inverter_release((app_3phase_id_t)i);
            } else {
                (void)app_3phase_inverter_force_low((app_3phase_id_t)i);
            }
        }
    }

    app_debug_printf(
        "[3PH] mask=0x%X [%s%s%s] %s\r\n", (unsigned)mask, ((mask & 1U) != 0U) ? "U" : "-",
        ((mask & 2U) != 0U) ? "V" : "-", ((mask & 4U) != 0U) ? "W" : "-",
        (mask != 0U) ? "ON" : "OFF");
}

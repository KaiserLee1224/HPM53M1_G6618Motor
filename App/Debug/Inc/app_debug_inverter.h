/**
 * @file    app_debug_inverter.h
 * @brief   三相逆变桥逐相调试（PWM1 → 合封预驱）
 * @author  Kaiser
 *
 * Copyright (c) 2026 Alliance HardwareGroup
 * SPDX-License-Identifier: BSD-3-Clause
 */

#ifndef APP_DEBUG_INVERTER_H
#define APP_DEBUG_INVERTER_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/**
 * @brief 逐相输出控制（用于故障定位与相序确认）。
 * @param mask 位掩码：bit0=U、bit1=V、bit2=W；0 = 全关（含 12V 关）
 */
void app_debug_inverter_set_output(uint8_t mask);

#ifdef __cplusplus
}
#endif

#endif /* APP_DEBUG_INVERTER_H */

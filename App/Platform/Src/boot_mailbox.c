/**
 * @file    boot_mailbox.c
 * @brief   启动邮箱（SYSCTL CPU0 GPR）与软件复位（bootloader / 应用共用）
 * @author  Kaiser
 *
 * 软复位后 SYSCTL GPR 保持，bootloader 据此判断"本次复位是应用请求进 DFU"。
 * 邮箱写入后必须立刻复位，中间不要插入其它可能被复位打断的状态。
 *
 * Copyright (c) 2026 Alliance HardwareGroup
 * SPDX-License-Identifier: BSD-3-Clause
 */

#include "intf_boot.h"

#include "hpm_common.h"
#include "hpm_soc.h"
#include "hpm_ppor_drv.h"
#include "hpm_sysctl_drv.h"

void boot_mailbox_request_dfu_target(uint8_t target_slot) {
    uint32_t values[2] = {BOOT_MAILBOX_MAGIC, BOOT_MAILBOX_REQUEST_DFU};
    uint32_t target[1] = {(target_slot <= 1U) ? target_slot : BOOT_MAILBOX_TARGET_NONE};

    (void) sysctl_cpu0_set_gpr(HPM_SYSCTL, BOOT_MAILBOX_GPR_INDEX, 2U, values, false);
    (void) sysctl_cpu0_set_gpr(HPM_SYSCTL, BOOT_MAILBOX_TARGET_GPR_INDEX, 1U, target, false);
}

void boot_mailbox_request_dfu(void) {
    boot_mailbox_request_dfu_target(BOOT_MAILBOX_TARGET_NONE);
}

bool boot_mailbox_consume_dfu_target(uint8_t *target_slot) {
    uint32_t values[2] = {0U, 0U};
    uint32_t target[1] = {BOOT_MAILBOX_TARGET_NONE};
    bool requested;

    if (sysctl_cpu0_get_gpr(HPM_SYSCTL, BOOT_MAILBOX_GPR_INDEX, 2U, values) != status_success) {
        return false;
    }
    requested = (values[0] == BOOT_MAILBOX_MAGIC) && (values[1] == BOOT_MAILBOX_REQUEST_DFU);
    if (requested) {
        (void) sysctl_cpu0_get_gpr(HPM_SYSCTL, BOOT_MAILBOX_TARGET_GPR_INDEX, 1U, target);
        if (target_slot != NULL) {
            *target_slot = (target[0] <= 1U) ? (uint8_t) target[0] : BOOT_MAILBOX_TARGET_NONE;
        }
        values[0] = 0U;
        values[1] = 0U;
        target[0] = BOOT_MAILBOX_TARGET_NONE;
        (void) sysctl_cpu0_set_gpr(HPM_SYSCTL, BOOT_MAILBOX_GPR_INDEX, 2U, values, false);
        (void) sysctl_cpu0_set_gpr(HPM_SYSCTL, BOOT_MAILBOX_TARGET_GPR_INDEX, 1U, target, false);
    }
    return requested;
}

bool boot_mailbox_consume_dfu(void) {
    return boot_mailbox_consume_dfu_target(NULL);
}

void boot_system_reset(void) {
    ppor_reset_mask_set_source_enable(HPM_PPOR, ppor_reset_software);
    ppor_reset_set_hot_reset_enable(HPM_PPOR, ppor_reset_software);
    ppor_sw_reset(HPM_PPOR, 10U);
    for (;;) {
    }
}

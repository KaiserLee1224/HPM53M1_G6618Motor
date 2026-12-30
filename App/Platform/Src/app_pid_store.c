/**
 * @file    app_pid_store.c
 * @brief   槽间 4 KiB 用户 PID 追加日志，整页内写入、CRC 与回读验证
 * @author  Kaiser
 *
 * Copyright (c) 2026 Alliance HardwareGroup
 * SPDX-License-Identifier: BSD-3-Clause
 */
#include "app_pid_store.h"
#include "intf_boot.h"
#include "intf_flash.h"
#include <stdbool.h>
#include <string.h>

#define PID_MAGIC 0x31444950U /* PID1 */
#define PID_SECTOR BOOT_SLOT_GAP_ADDR
#define PID_BYTES BOOT_META_SECTOR_SIZE
_Static_assert(BOOT_SLOT_ACTIVE_ADDR + BOOT_SLOT_SIZE == PID_SECTOR, "PID overlaps slot A");
_Static_assert(PID_SECTOR + PID_BYTES == BOOT_SLOT_BACKUP_ADDR, "PID overlaps slot B");

/** @brief CRC 覆盖前 60 字节；物理偏移即顺序。 */
typedef struct {
    uint32_t magic;
    app_pid_overlay_t data;
    /* PID1 的 12 字节保留区现属于 data，CRC 偏移仍为 60。 */
    uint32_t crc;
} pid_record_t;
_Static_assert(sizeof(pid_record_t) == 64, "PID journal ABI");

/** @brief 禁止使用不匹配的 Flash 几何参数。 */
static const intf_flash_t* pid_flash(void) {
    const intf_flash_t* flash = intf_flash_get();
    if (!flash || !flash->read || !flash->get_sector_size || !flash->get_size ||
        !flash->get_base_addr || flash->get_base_addr() != BOOT_FLASH_BASE ||
        flash->get_size() < BOOT_FLASH_SIZE || flash->get_sector_size() != PID_BYTES)
        return NULL;
    return flash;
}

/** @brief 跳过残缺记录；读失败绝不视为已擦除或已满。 */
static int pid_scan(const intf_flash_t* flash, app_pid_overlay_t* last, uint32_t* next) {
    bool valid = false;
    *next = 0;
    for (uint32_t offset = 0; offset < PID_BYTES; offset += sizeof(pid_record_t)) {
        pid_record_t record;
        if (flash->read(PID_SECTOR + offset, &record, sizeof(record))) return -1;
        const uint8_t* bytes = (const uint8_t*)&record;
        size_t index = 0;
        while (index < sizeof(record) && bytes[index] == 0xffU) ++index;
        if (index == sizeof(record)) continue;
        *next = offset + sizeof(record);
        if (record.magic != PID_MAGIC) return -1; /* 未知用途或不兼容版本，不覆盖 */
        if (record.crc != boot_crc32(&record, offsetof(pid_record_t, crc))) continue;
        if (record.data.version != 0U && record.data.version != 2U) return -1;
        *last = record.data;
        valid = true;
    }
    return valid ? 0 : 1;
}

int app_pid_store_load(app_pid_overlay_t* out) {
    const intf_flash_t* flash = pid_flash();
    uint32_t next;
    return (out && flash) ? pid_scan(flash, out, &next) : -1;
}

int app_pid_store_write(const app_pid_overlay_t* overlay) {
    const intf_flash_t* flash = pid_flash();
    if (!overlay || !flash || !flash->program || !flash->erase_sector) return -1;
    uint32_t offset;
    app_pid_overlay_t last;
    int status = pid_scan(flash, &last, &offset);
    if (status < 0) return -1;
    if ((status == 0 && memcmp(&last, overlay, sizeof(last)) == 0) ||
        (offset == 0 && !overlay->mask && !overlay->version)) return 0;
    if (offset == PID_BYTES) {
        /* 满卷仅回收用户区；断电最坏回退到未被该机制修改的启动基线。 */
        if (flash->erase_sector(PID_SECTOR)) return -1;
        offset = 0;
    }
    pid_record_t record = {.magic = PID_MAGIC, .data = *overlay};
    record.crc = boot_crc32(&record, offsetof(pid_record_t, crc));
    pid_record_t verify;
    if (flash->program(PID_SECTOR + offset, &record, sizeof(record)) ||
        flash->read(PID_SECTOR + offset, &verify, sizeof(verify))) return -1;
    return memcmp(&verify, &record, sizeof(record)) == 0 ? 0 : -2;
}

/**
 * @file    app_can_pid.c
 * @brief   PID v1：独占暂存、全掩码提交、显式保存和出厂恢复
 * @author  Kaiser
 *
 * Copyright (c) 2026 Alliance HardwareGroup
 * SPDX-License-Identifier: BSD-3-Clause
 */
#include "app_can_pid.h"
#include "app_pid.h"
#include <string.h>

_Static_assert(sizeof(float)==4, "CAN requires binary32");
enum {
    PID_READ = 1, PID_BEGIN, PID_WRITE, PID_APPLY, PID_CANCEL, PID_PENDING,
    PID_SAVE, PID_FACTORY_READ, PID_STATUS = 11, PID_CAPS, PID_FACTORY_RESET
};
enum {
    BAD_COMMAND = 1, BAD_KEY = 2, BAD_FORMAT = 3, BAD_TID = 9, INCOMPLETE = 10,
    EXPIRED = 11, BAD_VERSION = 16
};
#define PID_SAVE_WORD  0x45564153U /* SAVE */
#define PID_RESET_WORD 0x54434146U /* FACT */

/** @brief 单节点、单写主机；不在 ISR 内做参数校验或 Flash 操作。 */
typedef struct {
    app_pid_values_t original, pending;
    uint32_t expected, received, started;
    uint8_t tid;
} pid_transaction_t;
static pid_transaction_t s_transaction;
static uint32_t s_timeout_cycles;
static uint8_t s_expired_tid;
static uint32_t s_last_completion;
static uint32_t s_last_mask, s_last_revision;
static uint8_t s_last_tid;

/** @brief 无对齐、无宿主端序假设。 */
static uint32_t load_word(const uint8_t* src) {
    return (uint32_t)src[0] | ((uint32_t)src[1]<<8) | ((uint32_t)src[2]<<16) |
           ((uint32_t)src[3]<<24);
}

/** @brief 显式复制二进制浮点位型。 */
static uint32_t float_word(float value) {
    uint32_t bits;
    memcpy(&bits, &value, sizeof(bits));
    return bits;
}

/** @brief 撤销暂存，不回滚已经应用的 RAM 参数。 */
static void cancel(void) {
    s_transaction = (pid_transaction_t){0};
    app_pid_set_editing(false);
}

void app_can_pid_init(uint32_t cpu_hz) {
    cancel();
    s_timeout_cycles = cpu_hz;
    s_expired_tid = 0;
    s_last_tid = 0;
}

void app_can_pid_tick(uint32_t now) {
    if (s_transaction.tid && (uint32_t)(now - s_transaction.started) >= s_timeout_cycles) {
        s_expired_tid = s_transaction.tid;
        cancel();
    }
    if (s_last_tid && (uint32_t)(now - s_last_completion) >= s_timeout_cycles)
        s_last_tid = 0;
}

/** @brief 仅接受 10..12 / 20..22 / 30..32；0 为管理命令地址。 */
static int pid_index(uint8_t key) {
    unsigned group = key >> 4;
    unsigned term = key & 15U;
    if (group < 1 || group > 3 || term > 2) return -1;
    return (int)((group - 1U) * 3U + term);
}

/** @brief 严格校验管理字；事务从 BEGIN 起固定 1s，不因重试延长。 */
static uint8_t process(uint8_t op, uint8_t tid, uint8_t key, uint32_t word,
                       uint32_t now, uint32_t* result) {
    pid_transaction_t* txn = &s_transaction;
    int index = pid_index(key);
    bool field = op == PID_READ || op == PID_FACTORY_READ || op == PID_WRITE || op == PID_PENDING;
    if (!tid) return BAD_TID;
    if (field && index < 0) return BAD_KEY;
    if (!field && key) return BAD_FORMAT;
    if (op != PID_BEGIN && op != PID_APPLY && op != PID_SAVE && op != PID_WRITE &&
        op != PID_FACTORY_RESET && word) return BAD_FORMAT;
    app_pid_values_t actual;
    if (op == PID_READ || op == PID_FACTORY_READ) {
        if (!app_pid_read(&actual)) return APP_PID_BUSY;
        *result = float_word(op == PID_READ ? actual.value[index] : app_pid_factory()->value[index]);
        return APP_PID_OK;
    }
    if (op == PID_STATUS || op == PID_CAPS) {
        *result = op == PID_STATUS ? app_pid_status() : APP_PID_MASK;
        return APP_PID_OK;
    }
    if (!app_pid_off()) {
        if (txn->tid) cancel();
        return APP_PID_LOCKED;
    }
    if (op == PID_SAVE || op == PID_FACTORY_RESET) {
        if (word != (op == PID_SAVE ? PID_SAVE_WORD : PID_RESET_WORD)) return BAD_FORMAT;
        if (txn->tid) return APP_PID_BUSY;
        uint8_t rc = op == PID_SAVE ? app_pid_save() : app_pid_factory_reset();
        *result = app_pid_status();
        return rc;
    }
    if (op == PID_BEGIN) {
        if (!word || (word & ~APP_PID_MASK)) return BAD_FORMAT;
        if (s_last_tid == tid) return BAD_TID;
        if (txn->tid && (tid != txn->tid || word != txn->expected)) return APP_PID_BUSY;
        if (!txn->tid) {
            if (!app_pid_read(&txn->original)) return APP_PID_BUSY;
            txn->pending = txn->original;
            txn->expected = word;
            txn->tid = tid;
            txn->started = now;
            s_expired_tid = 0;
            app_pid_set_editing(true);
        }
        *result = word;
        return APP_PID_OK;
    }
    if (op != PID_WRITE && op != PID_PENDING && op != PID_APPLY && op != PID_CANCEL)
        return BAD_COMMAND;
    if (!txn->tid && op == PID_APPLY && tid == s_last_tid && word == s_last_mask) {
        if (s_last_revision != app_pid_revision()) return APP_PID_CONFLICT;
        *result = word; /* ACK 丢失，仅确认已完成的事务，不再次发布 */
        return APP_PID_OK;
    }
    if (tid != txn->tid) return tid == s_expired_tid ? EXPIRED : BAD_TID;
    if (op == PID_CANCEL) {
        cancel();
        return APP_PID_OK;
    }
    if (op == PID_WRITE || op == PID_PENDING) {
        uint32_t bit = 1U << index;
        if (!(txn->expected & bit)) return BAD_KEY;
        if (op == PID_WRITE) {
            float value;
            memcpy(&value, &word, sizeof(value));
            uint8_t rc = app_pid_validate((unsigned)index, value);
            if (rc) return rc;
            if ((txn->received & bit) && word != float_word(txn->pending.value[index]))
                return APP_PID_CONFLICT;
            txn->pending.value[index] = value;
            txn->received |= bit;
        }
        if (!(txn->received & bit)) return INCOMPLETE;
        *result = float_word(txn->pending.value[index]);
        return APP_PID_OK;
    }
    if (word != txn->expected) return BAD_FORMAT;
    *result = txn->expected & ~txn->received;
    if (*result) return INCOMPLETE;
    if (!app_pid_read(&actual) || memcmp(&txn->original, &actual, sizeof(actual))) {
        cancel();
        return APP_PID_CONFLICT;
    }
    uint8_t rc = app_pid_apply(&txn->pending, word);
    if (!rc) {
        *result = s_last_mask = word;
        s_last_tid = tid;
        s_last_revision = app_pid_revision();
        s_last_completion = now;
    }
    cancel();
    return rc;
}

void app_can_pid_request(const uint8_t request[8], uint8_t length, uint32_t now,
                         uint8_t response[8]) {
    app_can_pid_tick(now);
    uint32_t result = 0;
    response[0] = length > 0 ? request[0] | 0x80U : 0x80U;
    response[1] = length > 1 ? request[1] : 0;
    response[2] = length > 2 ? request[2] : 0;
    response[3] = length != 8 ? BAD_FORMAT : request[3] != 1 ? BAD_VERSION :
        process(request[0], request[1], request[2], load_word(request+4), now, &result);
    for (unsigned i=0; i<4; ++i) response[4+i] = (uint8_t)(result >> (8U*i));
}

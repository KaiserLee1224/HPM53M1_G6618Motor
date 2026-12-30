/**
 * @file    app_pid.h
 * @brief   三环用户增益：OFF 窗口整体提交，标定基线与用户覆盖分离
 * @author  Kaiser
 *
 * Copyright (c) 2026 Alliance HardwareGroup
 * SPDX-License-Identifier: BSD-3-Clause
 */
#ifndef APP_PID_H
#define APP_PID_H
#include <stdbool.h>
#include <stdint.h>

#define APP_PID_COUNT 9U
#define APP_PID_MASK 0x1ffU
/** @brief 索引 0..8 依次为电流、速度、位置的 Kp/Ki/Kd。 */
typedef struct { float value[APP_PID_COUNT]; } app_pid_values_t;

typedef enum {
    APP_PID_OK = 0, APP_PID_INVALID = 4, APP_PID_RANGE = 5, APP_PID_LOCKED = 6,
    APP_PID_BUSY = 7, APP_PID_UNSUPPORTED = 8, APP_PID_APPLY_ERROR = 12,
    APP_PID_FLASH = 13, APP_PID_VERIFY = 14, APP_PID_CONFLICT = 15
} app_pid_result_t;

/** @brief FCUR 恢复及两个控制器初始化之后、开放命令前调用。 */
void app_pid_init(void);
/** @brief 从控制对象而非待写参数读出九个增益。 */
bool app_pid_read(app_pid_values_t* out);
/** @brief 返回启动基线（FCUR 优先，其次 YAML）。 */
const app_pid_values_t* app_pid_factory(void);
/** @brief 校验连续时间增益；不修改状态。 */
app_pid_result_t app_pid_validate(unsigned index, float value);
/** @brief 整体应用掩码内的字段，不写 Flash。 */
app_pid_result_t app_pid_apply(const app_pid_values_t* next, uint32_t mask);
/** @brief 显式保存已应用的覆盖层。 */
app_pid_result_t app_pid_save(void);
/** @brief 先持久撤销覆盖，成功后恢复本次启动基线。 */
app_pid_result_t app_pid_factory_reset(void);
/** @brief 检查配置窗口是否可用。 */
bool app_pid_off(void);
/** @brief 为 CAN 事务阻止并发使能。 */
void app_pid_set_editing(bool editing);
bool app_pid_editing(void);
/** @brief 返回生效/持久掩码及启动恢复诊断。 */
uint32_t app_pid_status(void);

/** @brief 来源只作追溯，不决定覆盖优先级。 */
typedef enum {
    APP_PID_DEFAULT, APP_PID_FCUR, APP_PID_CAN, APP_PID_USB, APP_PID_TERMINAL,
    APP_PID_YAML, APP_PID_LEGACY
} app_pid_source_t;
typedef enum {
    APP_PID_APPLY, APP_PID_COMMIT, APP_PID_REVERT, APP_PID_RESET, APP_PID_STORE, APP_PID_BASELINE
} app_pid_op_t;
/** @brief 一个 IO 任务内的完整快照，saved 为下次按当前模型恢复的有效值。 */
typedef struct {
    app_pid_values_t active, saved, baseline, defaults;
    uint32_t revision, status, dirty, sources, invalid;
} app_pid_view_t;

/** @brief 普通参数名映射；非 PID 返回 -1。 */
int app_pid_index(const char* name);
/** @brief 读取一致状态，不依赖上位机缓存。 */
bool app_pid_view(app_pid_view_t* out);
/** @brief 当前乐观锁版本，每次成功更新后推进。 */
uint32_t app_pid_revision(void);
/** @brief 使用指定版本和掩码执行一次操作；跨通道编辑冲突不修改控制器。 */
app_pid_result_t app_pid_update(app_pid_op_t op, app_pid_source_t source,
                                const app_pid_values_t* values, uint32_t mask, uint32_t revision);
/** @brief 启动时记录是否存在有效的 FCUR 推荐 PI。 */
void app_pid_boot_fcur(bool present);
/** @brief FCUR 已应用/保存/清除后刷新模型；不改动外环和其它标定。 */
int app_pid_rebase_current(bool calibrated, bool stored);
/** @brief 软件参数整体复位后重建 PID 镜像，不改用户配置。 */
void app_pid_sync_mirror(void);
#endif

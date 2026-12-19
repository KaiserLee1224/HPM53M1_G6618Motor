# 堵转 HOLD / 热降额 / 再生限幅 实施计划

> **For agentic workers:** REQUIRED SUB-SKILL: superpowers:executing-plans（本会话已选定 native 执行）。
> Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 在不卸力的前提下，为 STALL、热过载、再生制动提供判据、限幅与可观测动作。

**Architecture:** 纯算法（`algo_stall` / `algo_thermal` / `algo_regen`）+ 1 kHz 状态推进
（`app_thermal`）+ 运动域集成（`app_motion`）+ 故障动作层扩展（`app_fault` 新增 HOLD）。

**Tech Stack:** C17、无动态内存、纯函数可主机测试、ILM 约束。

**Spec:** `docs/superpowers/specs/2026-11-04-stall-thermal-regen-design.md`

## Global Constraints

- 参数只追加到 `app_motor_params_t` 末尾（前缀迁移，旧 MPRM 不丢 `load_inertia`）。
- 30 kHz ISR 只调用 `.fast` 段函数；新增热路径函数必须 `FOC_ATTR_RAMFUNC` 并过
  `scripts/tests/layout/check_ilm_calls.sh`。
- 不使用 `isnan/isfinite`（pass 2 为 `-O2 -ffast-math`），用位模式判定。
- 动作语义：`actions_enable=false` 时所有 policy 退为 WARN，不改变输出。
- 不得因本批功能触发 force_low / 关 +12V。

---

### Task 1: 参数（MPRM）

**Files:**
- Modify: `App/Control/Inc/app_motor_params.h`（追加 `app_protection_params_t protection;`）
- Modify: `config/motor.yaml`（新增 `protection:` 段）
- Modify: `scripts/gen_params.py`（SCHEMA motor 段追加 12 项）
- Test: `scripts/test_gen_params.py` 现有 goldens；`scripts/tests/params`

**Interfaces:**
- Produces: `motor_params->protection.*`（字段名见 spec §7）。

- [ ] 追加结构体与 YAML；生成器 schema 追加字段。
- [ ] `make artifacts` + `python3 scripts/test_gen_params.py` 通过。
- [ ] 确认 `sizeof(app_motor_params_t)+4 ≤ 240`。

### Task 2: `algo_thermal`

**Files:**
- Create: `App/Algorithm/Inc/algo_thermal.h` / `Src/algo_thermal.c`
- Test: `scripts/tests/protection/test_algo_thermal.c`

**Interfaces:**
- `void algo_thermal_step(algo_thermal_state_t*, const algo_thermal_cfg_t*, float iq_a, float dt_s);`
- `float algo_thermal_limit(const algo_thermal_cfg_t*, float temp_c);`
- 状态：`temp_c`、`limit_a`。

- [ ] 测试：24.3 A→10.9 s±15%，48.6 A→2.5 s±20%，7 A 稳态 130 ℃。
- [ ] 测试：降额单调、边界钳位、NaN 输入保持上一状态。
- [ ] 实现并跑通。

### Task 3: `algo_regen`

**Files:**
- Create: `App/Algorithm/Inc/algo_regen.h` / `Src/algo_regen.c`
- Test: `scripts/tests/protection/test_algo_regen.c`

**Interfaces:**
- `void algo_regen_limit(const algo_regen_cfg_t*, float torque_nm, float speed_rad_s, float vbus_v, algo_regen_result_t*);`

- [ ] 测试：vbus ≤30 V 不限；35 V 时 `|T|→0`；驱动方向不改；`ω=0` 限值有限。
- [ ] 实现并跑通。

### Task 4: `algo_stall`

**Files:**
- Create: `App/Algorithm/Inc/algo_stall.h` / `Src/algo_stall.c`
- Test: `scripts/tests/protection/test_algo_stall.c`

**Interfaces:**
- `bool algo_stall_step(algo_stall_state_t*, const algo_stall_cfg_t*, bool active, bool mode_ok, float vel_cmd, float vel_fb, float iq_a, float i_limit_a, float dt_s);`（触发沿返回 true）

- [ ] 测试：300 ms 触发；重载仍转不触发；TORQUE/位置保持不触发；条件中断清零。
- [ ] 实现并跑通。

### Task 5: 故障层 HOLD + STALL

**Files:**
- Modify: `App/Control/Inc/app_fault.h`（bit12、动作枚举 HOLD、count 13）
- Modify: `App/Control/Src/app_fault.c`（policy 表、优先级、mask）
- Modify: `App/Comm/terminal/Src/app_terminal_cmd.c`（动作名/故障名表补 STALL、COMM_TIMEOUT）
- Test: `scripts/tests/fault`

- [ ] 测试：HOLD 优先级高于 DERATE、低于 STOP；`actions_enable=false` 退 WARN；
      非阻塞锁存不阻止 `foc on`。
- [ ] 实现并跑通。

### Task 6: `app_thermal` + i-limit 合并

**Files:**
- Create: `App/Control/Inc/app_thermal.h` / `Src/app_thermal.c`
- Modify: `App/Control/Src/app_foc_current.c`（`app_foc_current_get_i_limit` 取 min）
- Modify: `App/Logic/app_logic.c`（1 kHz 调用 `app_thermal_step`）
- Test: `scripts/tests/control`

- [ ] 测试：热限值低于 boost 时 `get_i_limit` 返回热限值；恢复后回升。
- [ ] 实现并跑通；`nm` 确认 getter 在 ILM。

### Task 7: `app_motion` 集成

**Files:**
- Modify: `App/Control/Inc/app_motion.h`（snapshot 追加 4 字段、命令码 `HOLD`）
- Modify: `App/Control/Src/app_motion.c`
- Test: `scripts/tests/control`

- [ ] 测试：堵转触发后拒绝新命令、位置/速度/MIT 输出冻结；清除后保持并接受新命令。
- [ ] 测试：regen 限幅只作用于制动方向；`speed_limited` 时也置饱和。
- [ ] 实现并跑通。

### Task 8: CAN 清除语义与 ERR

**Files:**
- Modify: `App/Comm/can/Src/app_can_service.c`（`ACT_CLEAR` 条件）
- Modify: `App/Comm/can/Src/app_can_policy.c` / `Inc/app_can_policy.h`（ERR 映射入参）
- Test: `scripts/tests/can`

- [ ] 测试：STALL+HOLD 时 ERR=F；WARN 时 ERR 不变；使能态可清 STALL、不可清 STOP。
- [ ] 实现并跑通。

### Task 9: 诊断、文档、全量验证

**Files:**
- Modify: `App/Comm/terminal/Src/app_terminal_cmd_foc.c`（`motion show` 行）
- Modify: `docs/can-protocol_v0.1.1.md` / `docs/usb-terminal_v0.1.1.md` / `AGENTS.md`
- Test: `bash scripts/tests/all.sh`、`make artifacts`

- [ ] 文档同步参数、动作、ERR 语义。
- [ ] 全量自测 PASS、layout 54/54、ilm-call 无新增未白名单。

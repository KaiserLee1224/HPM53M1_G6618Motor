# 堵转 HOLD、热过载降额与再生功率软限设计

| 项目 | 内容 |
| :--- | :--- |
| 状态 | 已确认（Kaiser 2026-11-04：按 ODrive 思路推进，台架后置） |
| 日期 | 2026-11-04 |
| 范围 | v0.1.x 最后一批保护能力：STALL / 热降额 / 再生限幅 |
| 参考 | ODrive `fw-v0.5.6`（`motor.cpp` / `controller.cpp` / `thermistor.cpp` / `low_level.cpp`） |
| 非目标 | 制动电阻、母线电流采样、弱磁、OTA、上位机 |

---

## 1. 意图

1. **堵转**：外部机械卡死时给出可观测的锁存告警，**绝不自动卸力**；由主机清错后恢复。
2. **过载**：按 ODrive 的"温度 → 电流降额"结构保护电机，连续转矩回落到热额定。
3. **再生**：按 ODrive 的 `max_regen_current + vbus 斜坡` 结构，用母线电压反馈替代刹车电阻，
   避免急减速触发 OV STOP。

反目标：

- 不得因堵转 / 过载 / 再生而主动断开栅极供电或撤销保持力矩；
- 不得用"电流越限"单独判堵转（与 OC_SLOW 重复且误伤加速段）；
- 不得在电流环 30 kHz 内做浮点热模型（放 1 kHz）。

---

## 2. ODrive 对照

| ODrive | 本设计 |
| :--- | :--- |
| `effective_current_lim = min(config, 硬件, 电机热敏, FET 热敏)` | `i_limit = min(boost/DERATE, 热模型限值, `i_q_max`)` |
| 热敏限流 `base × (T_upper−T)/(T_upper−T_lower)` | 同式；定子用一阶热模型，MOS 用 NTC0（可开关） |
| `temp_limit_lower/upper = 100/120 ℃` 默认 | 定子 100/130 ℃（105 K 温升额定） |
| `ERROR_CURRENT_LIMIT_VIOLATION` → disarm | 不采用；沿用 `i_trip_a` / OC_FAST 的 TRIP |
| `max_regen_current` 母线安培 | `regen.i_max_a`（母线安培） |
| `dc_bus_overvoltage_ramp_start/end` | `regen.vbus_start_v / vbus_stop_v` |
| 刹车电阻泄放 | 无；用制动转矩限幅让母线电压闭环 |

---

## 3. 热模型（定子）

### 3.1 参数来源

G6618（G66-18-KV70）数据手册：

| 项 | 值 |
| :--- | ---: |
| 额定连续电流（105 K 温升） | 7 A |
| 峰值电流 10 s | 24.3 A |
| 峰值电流 2 s | 48.6 A |
| 相电阻 | 0.158 Ω |

### 3.2 模型

```text
dT/dt = [ (I / i_rated)² × ΔT_rated − (T − T_amb) ] / τ

ΔT_rated = 105 K
T_amb     = 25 ℃
i_rated   = motor.i_rated_a        // 7 A
τ         = 115 s                  // 由 10 s / 2 s 两个手册点拟合
```

校验：24.3 A → 10.0 s 到 105 K（手册 10 s）；48.6 A → 2.5 s（手册 2 s）。

### 3.3 降额

```text
T ≤ 100 ℃        → i_thermal = i_q_continuous_a（24.3 A）
100 → 130 ℃     → 线性降到 i_rated_a（7 A）
T ≥ 130 ℃        → 保持 7 A
```

- 低于 100 ℃ 不改变现有 boost/连续限值；
- 降额只缩小电流上限，不产生故障动作；
- `T ≥ 150 ℃`（可配置）→ TRIP（硬件安全底线，唯一例外）；
- 状态机 1 kHz 更新，`app_foc_current_get_i_limit()` 只读结果。

---

## 4. 堵转 STALL

### 4.1 判据（三条件同时成立）

```text
mode ∈ {SPEED, POSITION, MIT}
&& |vel_cmd| ≥ stall.vel_rad_s        // 默认 1.0 rad/s（轴端）
&& |vel_fb|  ≤ stall.vel_floor_rad_s  // 默认 0.1 rad/s（轴端）
&& |iq|      ≥ stall.iq_ratio × i_limit  // 默认 0.9
持续 stall.ms（默认 300）
```

- TORQUE 模式不判；
- 位置保持（vel_cmd≈0）不判；
- 重载但仍在转（vel_fb > 0.1 rad/s）不判。

### 4.2 动作

| `fault.actions_enable` | 锁存 | 输出 | 新运动帧 |
| :--- | :--- | :--- | :--- |
| `false` | WARN（记录） | 不变 | 照常执行 |
| `true` | HOLD | 冻结指令，环路继续 | 拒绝（`APP_MOTION_CMD_HOLD`） |

HOLD 冻结语义：

- POSITION：跳过 `position_step`，保留最后设定点，位置环继续；
- SPEED：冻结 ramp 目标；
- MIT：冻结 `p_des/v_des/kp/kd/t_ff`。

### 4.3 清除

- `0x17N` 在使能态允许清除**非阻塞锁存**（WARN/HOLD）；STOP/TRIP 仍要求 FOC OFF。
- 清除后解除"拒绝新命令"：位置模式按冻结前的目标继续，速度/MIT 保持原指令，
  新命令可随时覆盖。
- `foc off` 在任何时候都可用。

### 4.4 反馈

- 终端 `fault show` 显示 `STALL`；`motion show` 显示 `hold=`。
- CAN ERR：仅当 HOLD 生效时映射 `0xF`；`actions_enable=false` 时不改 ERR，只计数。

---

## 5. 再生限幅

### 5.1 控制律

```text
headroom = clamp((vbus_stop − vbus) / (vbus_stop − vbus_start), 0, 1)
p_allow  = vbus × regen.i_max_a × headroom
t_brake  = p_allow / max(|ω_out|, regen.omega_min_rad_s)

if (T_cmd × ω_out < 0)
    T_cmd = sign(T_cmd) × min(|T_cmd|, t_brake)
```

默认：`i_max_a=4 A`、`vbus_start=30 V`、`vbus_stop=35 V`、`omega_min=1 rad/s`。

- 插入点：`app_motion_step()` 的速度限幅之后、提交 FOC 之前；
- 仅制动方向；驱动方向不受影响；
- `vbus` 非有限 → 本拍不限幅并计数；
- 限幅生效 → `s_velocity_pi.saturated = true`（抗饱和）；
- CALIB/vtest/DIRECT 不经过 motion，天然豁免。

---

## 6. 优先级

```text
TRIP（OC_FAST / i_trip / OV 40 V）
 > STOP（OV 36 V / UV / 通信）
  > HOLD（STALL）
   > 热降额
    > boost I²t
     > 基础限值
```

热降额是乘性/取小，不改变 policy 动作；再生限幅是转矩钳位，不产生故障码。

---

## 7. 参数与存储

`app_software_params_t` 仅剩 4 B，`app_motor_params_t` 有 148 B 余量；新参数全部追加到
`motor.yaml` 的 `protection:` 段（MPRM，前缀迁移，旧记录不受影响）：

| 参数 | 默认 | 单位 |
| :--- | ---: | :--- |
| `protection.thermal_t_lower_c` | 100 | ℃ |
| `protection.thermal_t_upper_c` | 130 | ℃ |
| `protection.thermal_t_trip_c` | 150 | ℃ |
| `protection.thermal_tau_s` | 110 | s |
| `protection.stall_vel_rad_s` | 1.0 | rad/s |
| `protection.stall_vel_floor_rad_s` | 0.1 | rad/s |
| `protection.stall_iq_ratio` | 0.9 | — |
| `protection.stall_ms` | 300 | ms |
| `protection.regen_i_max_a` | 4.0 | A（母线） |
| `protection.regen_vbus_start_v` | 30.0 | V |
| `protection.regen_vbus_stop_v` | 35.0 | V |
| `protection.regen_omega_min_rad_s` | 1.0 | rad/s |

`i_rated_a` / `i_peak_10s_a` 复用现有字段。

---

## 8. 诊断

- `app_motion_snapshot_t` 追加：`speed_target_rad_s`、`hold_active`、`regen_limited`、
  `regen_p_allow_w`。
- `motion show`：`hold=/regen=/t_mod=`。
- `foc`：`i_lim` 已含热降额结果；新增 `t_mod=`。

---

## 9. 验收

主机：

- 热模型：24.3 A→约 10.0 s 到 130 ℃；48.6 A→约 2.5 s；7 A 稳态 130 ℃；降额曲线单调。
- 再生：30 V 以下不限；35 V 时转矩→0；制动方向才生效；`ω=0` 不发散。
- 堵转：重载仍转不触发；卡死 300 ms 触发；`actions_enable=false` 只记录不冻结；
  TORQUE 不触发。
- 故障：HOLD 优先级、使能态清除非阻塞锁存、STOP/TRIP 仍需 OFF。
- 运动：HOLD 拒绝新命令、冻结输出、清除后保持；`foc off` 可退出。

台架（后置）：

1. 夹住输出轴 → STALL 300 ms、电流保持、位置不掉；`0x17N` 恢复。
2. 重物接近上限但仍在慢速上升 → 不触发。
3. `speed 30 → 0`：regen 开/关各 3 轮，开时 vbus < 36 V 且无 OV STOP。
4. 12 A/60 s 温升实测，修正 `tau` 与 `i_rated` 口径。

---

## 10. 假设与风险

- 固件 `i_q` 为峰值（Clarke 幅值不变）；热模型的连续性以 `i_rated_a` 为准，
  峰值/RMS 口径差异只会使保护更保守。
- NTC1（定子）开路；NTC0（MOS）参数未定稿，本批只留接口，默认不参与降额。
- 无制动电阻：再生限幅只能避免 OV，不能消耗能量；减速时间由电源吸收能力决定。
- 7 A 连续对应约 41 Nm 轴端转矩；超过该值的连续负载无法热平衡，属物理限制。

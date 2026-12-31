# G6618 电机控制协议 v0.1.1 与 CAN PID v1 扩展

> **不兼容变更（fw334 之后的 MIT-200 版本）**：发送端与驱动必须同时切换至 ±200 N·m。旧 ±10 主机发送的非零前馈可能被放大 20 倍；没有在线量程协商，不可混用或回放旧帧。此为协议量程，不是放开实际电流/转矩限制。

> [最低保护、告警和台架验收](protection-minimal.md)

> **运动控制**：[ID 分配](#12-id-分配) · [使能与失能](#3-状态帧) · [反馈 ERR](#51-err-码) · [看门狗](#63-通信看门狗) · [节点 0 报文](#9-控制帧速查与-pid-调参)
>
> **三环 PID**：[读写示例](#can-pid) · [帧格式与 OP](#92-帧格式与操作码) · [九项增益](#93-参数白名单与掩码) · [重试与取消](#94-事务重试与取消) · [状态与错误码](#95-状态字与错误码) · [节点 4 排障](#96-节点-4-无写入复测) · [保存与恢复](#97-存储与恢复) · [工具与验收](#98-离线工具与台架验收)

| 项目 | 内容 |
| :--- | :--- |
| 适用对象 | HPM53M1 + G6618 电机（50:1 减速器） |
| 适用固件 | `HPM53M1_G6618Motor`（2026-11-03 起） |
| 物理层 | 经典 CAN（非 FD），默认 **1 Mbps**，**11 位标准帧** |
| 字节序 | MIT 控制与反馈的位域高位在前；位置速度、速度、力位混控和 PID 的多字节数值为小端 |
| 坐标 | **输出轴（减速器后）** 用户坐标，正方向由 `software.motion.output_direction` 定义 |
| 反馈 | 运动/状态请求看 `0x18N` 快照，不等于执行成功；PID 请求只看 `0x1BN` 的操作应答 |
| 兼容性 | 控制帧载荷兼容 DM-J8009P-2EC 手册；**反馈 T 为本电机扩展量程 ±200 Nm**（§1.4） |

### 适用版本与旧分支差异

运动与状态指令按当前固件的 [编解码](../App/Comm/can/Src/app_can_protocol.c)、[动作与 ERR 策略](../App/Comm/can/Src/app_can_policy.c) 和 [收发服务](../App/Comm/can/Src/app_can_service.c) 核对。参数示例取自 [G6618_cfg.yaml](../config/G6618_cfg.yaml)，实机以已加载的参数为准。

**版本边界**：原始 `v1.0.0`（fw304）不含 PID 调参。带 [PID v1 处理器](../App/Comm/can/Src/app_can_pid.c) 的固件沿用原运动帧，另用 `0x1AN / 0x1BN` 调参。不能只看上位机版本：先查 CAPS，再读实际值。fw324 修复了上电自检导致 PID 基线未就绪的问题，见 [§9.6](#96-节点-4-无写入复测)。

| 代码快照 | `0x17N FE` 清锁存 | 反馈 ERR |
| :--- | :--- | :--- |
| `1e8f656`、`main@622fc55`、`feat/usb-bulk@c98c6b6` | 仅 FOC OFF，仍需通过故障条件复检 | 按 §5.1，无 STALL 特判 |
| `feat/foc-v1@0359371`、`v1.0.0` | 无阻塞锁存时允许非 OFF 清 WARN / HOLD；有 STOP / TRIP 阻塞锁存仍需 OFF | STALL 仅告警不单独触发 F；STALL HOLD 映射为 F，A/8/9/D 仍优先 |

---

## 1. 协议概览

### 1.1 角色

- **主机**：PC / MCU / miniPC，发起控制帧。
- **电机**：本固件，执行控制并返回反馈帧。
- 运动与状态使用 `0x110..0x18F`；PID v1 另用 `0x1A0..0x1BF`。低 4 位为节点号。

### 1.2 ID 分配

```text
id = 0x100 | (type << 4) | node          // type 取值见下表
```

| type | 帧 ID | 方向 | 含义 |
| :--- | :--- | :--- | :--- |
| 1 | `0x11N` | 主机→电机 | MIT 控制（8B） |
| 2 | `0x12N` | 主机→电机 | 位置速度模式（8B） |
| 3 | `0x13N` | 主机→电机 | 速度模式（4~8B） |
| 4 | `0x14N` | 主机→电机 | 力位混控模式（8B） |
| 5 | `0x15N` | 主机→电机 | 使能（magic `0xFC`） |
| 6 | `0x16N` | 主机→电机 | 失能（magic `0xFD`） |
| 7 | `0x17N` | 主机→电机 | 清故障（magic `0xFE`） |
| 8 | `0x18N` | 电机→主机 | 运动与状态反馈（8B，§5） |
| 9 | `0x19N` | — | 保留，未分配给调参，不应答 |
| A | `0x1AN` | 主机→电机 | PID v1 请求（8B，§9.2） |
| B | `0x1BN` | 电机→主机 | PID v1 应答（8B，§9.2） |

`N` 为 4 位节点号（0..15；拨码只产生 0..7，见 §2）。节点 0 是独立节点，不是广播。type 按十六进制表示，0 和 C..F 未使用。

### 1.3 通用约定

- 运动给定的时间语义（不适用于 PID 请求）：**最后一条有效帧持续生效**；主机应按自己的控制周期重发（建议 1 kHz）。
- 运动命令被拒绝时**不返回错误码**；主机以“反馈是否跟随”判断，拒绝原因见终端 `can` 的 `rej`。
- 反馈在命令执行后立即组帧发送，因此运动类命令的**首帧反馈**通常仍是执行瞬间的旧状态；
  本文 §10 的“预期反馈”给的是**稳态**值。
- 必须有第二节点/适配器提供 ACK；单节点无对端时发送失败计数会增长，属正常。

### 1.4 与 DM 主机的兼容性

- **控制帧**（MIT / 位置速度 / 速度 / 力位混控 / 使能 / 失能 / 清故障）的 ID 与载荷格式
  兼容 DM 手册，DM 主机可以直接发。
- **反馈 T 的量程是本电机扩展的 ±200 Nm**，不是 DM 的 ±10 Nm。DM 主机读取反馈转矩时
  必须把 `T_MAX` 改成 200，否则会把 100 Nm 读成约 5 Nm。
- **MIT 的 `t_ff` 同样采用 ±200 Nm**，控制端编码必须同步更新。
- 位置/速度反馈仍用 DM 的 ±12.5 rad / ±30 rad/s。

---

## 2. 节点号（DIP）

上电从 CANID 电阻网络读取一次，**ID = 拨码二进制** `S1<<2 | S2<<1 | S3`：

| 拨码 S1 S2 S3 | 节点号 | 反馈 ID |
| :--- | :--- | :--- |
| 000 | 0 | `0x180` |
| 001 | 1 | `0x181` |
| 010 | 2 | `0x182` |
| 011 | 3 | `0x183` |
| 100 | 4 | `0x184` |
| 101 | 5 | `0x185` |
| 110 | 6 | `0x186` |
| 111 | 7 | `0x187` |

- 运行期固定；换档需重新上电。
- 解码失败时回退 `software.can.can_id`（默认 1）；服务初始化时若节点号 >15 则改用 1。
- 终端 `can id` 可查看上电快照（`dip` / `raw` / `spread` / ADC 槽状态）。

---

## 3. 状态帧

| 功能 | ID | DLC | D0 | 行为 |
| :--- | :--- | :--- | :--- | :--- |
| 使能 | `0x15N` | ≥1 | `0xFC` | 使能 FOC；失败只计数，不置故障 |
| 失能 | `0x16N` | ≥1 | `0xFD` | 受控软停（电流归零 → 减速 → 关栅极供电） |
| 清故障 | `0x17N` | ≥1 | `0xFE` | FOC OFF 时可清全部锁存；使能态仅可清非阻塞锁存（WARN/HOLD，如 STALL）；STOP/TRIP 需先失能 |

- D1..D7 可为 0；建议 DLC=8。
- **magic 错误 → 丢帧，不回帧**（只计 `bad`）。
- PID v1 编辑事务未结束时拒绝使能，先 APPLY、CANCEL 或等待超时。使能调用 `app_foc_enable()`：检查停机挂起、初始化、角度链与电流环、FOC 状态；从 OFF 启动还检查阻塞锁存、ADC、转子编码器和电机参数等。**使能成功不等于允许运动**，`motion cal` 不是该入口的硬门槛，运动命令另查标定及反馈。闭环前仍需确认电角度和机械标定。
- `0x16N` 在 OFF 时仅释放输出，否则调用 `app_motion_stop()` 请求停机。正常软停先关 +12V 栅极供电、等待 20 ms、再停 PWM；首帧反馈不保证已经 OFF。

**STALL HOLD 期间**，运动命令不能通过跨模式切换撤销保持输出。失能仍有效；清除 HOLD 后旧目标可能继续执行，清除前先排除触发源并确认目标。

**TRIP 后的恢复顺序**：

```text
0x16N（请求失能，确认回到 OFF） → 排除故障源 → 0x17N（复检、清锁存） → 确认无阻塞故障后再使能
```

---

## 4. 控制帧

所有控制帧要求 FOC 处于 **READY / RUN**；否则丢帧并计数，反馈 ERR 保持当前状态。

### 4.1 MIT 模式（`0x11N`，8 字节）

此处的 `kp` / `kd` 是 MIT 运动给定的刚度与阻尼，**不修改内部三环 PID**。内部调参见 §9.1。

线缆定标：`P_MAX=12.5 rad`、`V_MAX=30 rad/s`、`T_MAX=200 Nm`（MIT t_ff）、`KP_MAX=500`、`KD_MAX=5`。
反馈 T 使用独立量程 `T_FB_MAX=200 Nm`（见 §5）。

| 位 | 字段 |
| :--- | :--- |
| D0<<8 \| D1 | `p_des[15:0]` |
| D2<<4 \| D3>>4 | `v_des[11:0]` |
| (D3&0x0F)<<8 \| D4 | `kp[11:0]` |
| D5<<4 \| D6>>4 | `kd[11:0]` |
| (D6&0x0F)<<8 \| D7 | `t_ff[11:0]` |

解码：

```text
p_des = raw/65535 × 25 − 12.5          [rad]    输出轴
v_des = raw/4095  × 60 − 30            [rad/s]  输出轴
kp    = raw/4095  × 500                 [Nm/rad]
kd    = raw/4095  × 5                   [Nm/(rad/s)]
t_ff  = raw/4095  × 400 − 200           [Nm]（0x7FF 和 0x800 均解作零；0x000/0xFFF 为 −200/+200）
```

行为：

- `p_des` 映射到**距当前连续角最近的一圈**，不是绝对多圈坐标。
- 入口检查最近圈目标与当前连续角的误差，超过 `software.control.mit.pos_err_max_deg`（默认 90°）拒绝本帧；已接受的目标在控制迭代中**钳位误差**，不是每拍重新拒绝。该阈值 ≤0 时不做此项限制。
- `kp` / `kd` 超过本电机上限（当前 **100 / 5.0**）会被**钳到上限**，不拒绝（CAN 入口）；
  终端 `motion mit` 对超限直接拒绝。
  > `kp_max` / `kd_max` 是 **MIT 输入增益的钳位**，不是输出转矩上限。
  > 输出转矩另受 `pos_err_max_deg=90°`、`motion_iq_max_a=30 A`、动态 boost
  > （24.3 A 连续 / 30 A 2 s）与 FOC 2-norm 限幅约束：
  > 24.3 A→约 142 Nm，30 A→约 175.5 Nm。
- 增益有斜坡：`kp` 以 200 (Nm/rad)/s 逼近，`kd` 以 10 (Nm/(rad/s))/s 逼近
  （`200 × kd_max/kp_max`）。`kp=100`、`kd=5` 约 0.5 s 到满值；
  阶跃增益的前 0.5 s 力矩偏软属正常。
- `t_ff` 受力矩上限约束（当前比例 1.0）。
- MIT 默认开启（`software.control.mit.enable: true`）；如需禁用：
  `param set software.control.mit.enable 0`。
- 输出力矩 `τ = kp_eff·e_p + kd_eff·(v_des − v) + t_ff`，无积分。

### 4.2 位置速度模式（`0x12N`，8 字节）

| 字节 | 字段 |
| :--- | :--- |
| D0..D3 | `p_des`，float32 小端 [rad]（输出轴单圈） |
| D4..D7 | `v_des`，float32 小端 [rad/s]（本次最大速度，取绝对值） |

- `p_des` 按 `wrap_2pi()` 折到 `[0, 2π)`，走**最短路径**。
- `v_des` 钳到 `[0.01, 30] rad/s`；再与 YAML 轨迹上限（30 rad/s）取小。
- 位置轨迹要求 `trajectory_vel_limit/accel_limit` 均 >0（当前 30 / 60），否则命令被拒。
- 与 MIT 不同：这是**单圈绝对位置**，不是最近圈连续坐标。

### 4.3 速度模式（`0x13N`，4~8 字节）

| 字节 | 字段 |
| :--- | :--- |
| D0..D3 | `v_des`，float32 小端 [rad/s]（输出轴） |

- DLC 接受 4..8，只取前 4 字节。
- 必须是有限数；CAN 入口不按 ±30 rad/s 截断。`motion_speed_limit_rad_s` 为正时超限拒绝，默认 0 表示不设此项限制。反馈仍按 ±30 rad/s 饱和编码。

### 4.4 力位混控模式（`0x14N`，8 字节）

| 字节 | 字段 |
| :--- | :--- |
| D0..D3 | `p_des`，float32 小端 [rad]（输出轴单圈，最短路径） |
| D4..D5 | `v_raw`，uint16 小端，解码 `v_raw / 100` [rad/s]，服务层钳到 0.01..100，再受轨迹上限约束 |
| D6..D7 | `i_raw`，uint16 小端，解码 `i_des = min(i_raw / 10000, 1)`（标幺） |

- `i_raw > 0` 时附加电流上限 = `i_des × motor.i_peak_10s_a`（默认 24.3 A），再与 `motion_iq_max_a` 和动态限幅取小。
- **`i_raw = 0` 表示不加本帧电流限制，不是零电流或停机。** 例如 `F4 01 E8 03` 表示 5 rad/s、0.1 标幺（默认附加上限 2.43 A）。

---

## 5. 反馈帧（`0x18N`，8 字节）

| 字节 | 内容 |
| :--- | :--- |
| D0 | `(ERR << 4) \| (node & 0x0F)` |
| D1 | POS[15:8] |
| D2 | POS[7:0] |
| D3 | VEL[11:4] |
| D4 | `(VEL[3:0] << 4) \| T[11:8]` |
| D5 | T[7:0] |
| D6 | T_MOS [℃] |
| D7 | T_Rotor（协议字段名，实际取 NTC1）[℃] |

解码：

```text
pos_rad   = POS_raw/65535 × 25 − 12.5     // 输出轴单圈 (−π, π] 落在 ±12.5 码域内
vel_rad_s = VEL_raw/4095  × 60 − 30
torque_nm = T_raw/4095    × 400 − 200     // kt × 实测 iq × 减速比，非转矩传感器
```

- POS 分辨率 0.38 mrad/LSB；本电机只用 `(−π, π]` 段（约 26% 码值）。
- 转矩是按 `kt × 实测 iq × reducer` 的估算值，按 **±200 Nm** 编码（0.098 Nm/LSB）；
  这是本电机的反馈量程，**与 DM 的 ±10 Nm 不同**（见 §1.4）。
- D6/D7 分别取 NTC0、NTC1，读数有效时钳到 0..254 ℃ 并截去小数；无效/开路报 `0xFF`，不是恒定占位值。
- **v0.1.2 变化**：反馈失效时 POS 保留本标定最后位置（没有可信历史时为物理零），VEL/T 编码物理零。ERR=F 或更高优先级故障；不得把错误帧作为位置新样本。[回归与诊断](g6618-v1.0.0-test.md)。

### 5.1 ERR 码

| ERR | 含义 | 本电机来源 |
| :--- | :--- | :--- |
| 0 | 未使能 / 无故障 | 非 READY/RUN，反馈有效且无待上报故障 |
| 1 | 使能正常 | FOC READY / RUN |
| 8 | 过压 | `VBUS_OV` |
| 9 | 欠压 | `VBUS_UV` |
| A | 过流 | `OC_FAST_*` / `OC_SLOW_*` / `OC_TRIP` |
| B | MOS 过温 | **未接入**（无对应故障码） |
| C | 线圈过温 | **未接入**（温度字节与故障码独立） |
| D | 通讯丢失 | `COMM_TIMEOUT` |
| E | 过载 | 预留 |
| F | 其他 | ADC/编码器/热模型/反馈无效或未标定；STALL 且 HOLD 生效时也映射 F（warn-only 不映射） |

多故障优先级：**A > 8 > 9 > D > F > 1/0**（B/C 未接入）。

### 5.2 排查持续 ERR=F

- `rx=1` 只代表主机收到回报。按实际节点验标准帧 ID、DLC=8、D0 低四位。例如节点 3 必须是
  `0x183`，D0=`03` 未使能、`13` 已使能、`F3` 异常。节点 4 的 `04`/`14` 本身不是故障。
- 通过 USB CDC 连接异常板。先保留现场，接收端分别记录两台设备的原始 ID、DLC 和数据。
  不应反复自动清故障或把错误帧当成新测量。
- 终端命令 `can` 的 `now` 为查询当下，`errF` 为本机编码 F 的次数，`lastF` 为最近一次
  F 的编码快照（发送前，并非总线 ACK）。`invalid` 仅计位置无效，故 F 与 invalid 不一定同步增加。
  `pos`：uncalibrated 查 MOTN 机械标定与方向；sample 查双编码器采样；duplicate 查重复序号；
  vernier 查双编码器相位/回差；timing 或 stale 查外环节拍与反馈新鲜度；ok 则优先查故障位。
  `latch` 是原始锁存，`loss` 是独立换相丢失锁，`hold` 是堵转保持。结合 `fault show`、
  `motion show` 和 `enc info` 看实际原因。不要用电角度标定代替 MOTN。
- 仅由 1 kHz 健康计数触发的 ENC_READ（0x200）且策略为 WARN 时，连续 100 个窗口 ADC 推进、
  无新读错、每窗都有新增双编码器样本且全部配对有效，才将该次读错视为已恢复（enc_recovered=1）。
  不清故障历史，不自动使能，不更改保护、动作、喂狗或 Flash；新突发重新计时。
  位置无效、换相丢失、故障注入、带动作故障和其他锁存不会被此规则豁免。
  换相丢失期间即便通用故障位被清掉，也不能报正常，速度/力矩按物理零编码。

---

## 6. 运行时行为

### 6.1 模式切换

- 模式由帧 ID 隐式决定，没有模式寄存器。
- 运动进行中收到**不同运动模式**的帧：
  1. 调用一次“释放输出”（零力矩，**保持 FOC 使能**）；
  2. 丢弃本帧并计数（终端 `can` 的 `switch`）；
  3. 下一帧起接受新模式。
- `0x12N`（位置速度）与 `0x14N`（力位混控）同属位置模式，互相切换**不**触发释放。
- 要彻底停机用 `0x16N`，不要依赖模式切换。

### 6.2 命令拒绝

解码通过后，策略或执行层仍可拒绝命令（`rej`）。拒绝本身没有独立 ERR 码，仍尝试返回当前快照；不能用回帧代替执行确认。常见原因：

- FOC 非 READY/RUN；
- 未标定 / 连续角不可信 / 反馈过期；
- 位置模式未配置轨迹或增益；
- MIT 未启用、位置误差入口超过 `mit.pos_err_max_deg`（`kp/kd` 在 CAN 入口已钳位，
  不会因增益超限被拒）；
- 配置了正的速度上限且速度指令越界。单次/绝对行程及软限位检查属于多圈位置入口，不是 `0x12N` / `0x14N` 的单圈检查。

### 6.3 通信看门狗

- 超时参数为 `software.fault.comm_timeout_ms`（生成器映射到 `sw->comm.comm_timeout_ms`），初始化时读取，默认 100 ms，0 禁用超时检查。
- CAN 使能成功后开始等待首条运动命令。仅本节点**控制层接受**的运动命令按接收时间续期；无效帧、被拒的给定、重复 FC、FD、FE 和模式切换准备均不续期。积压批沿用首次 IRQ 时间，超时后旧给定、使能、清故障均丢弃且不回包；失能仍处理。
- OFF / FAULT / 成功失能解除运动计时；清错不重新启动。CAN 与 USB Bulk 的运动控制权互斥，另一端仍可请求停机。切换来源请先确认 OFF。超时在最低模式只记录告警，**不能假设失联会自动停止输出**。
- USB Bulk 使用独立 1000 ms 心跳；仅接受 USB 控制时的运动提交或专用递增心跳（PARAM_WRITE `runtime.usb.heartbeat`，u32，不入 Flash），普通查询不续期。
- **PID 请求既不启动也不刷新运动看门狗**，查询、写入、保存及恢复均不例外。持续查询 PID 不能代替周期运动控制。
- USB CDC 输入（含 `fault clear`）、WinUSB bulk 均不启动或刷新 CAN 看门狗。已由 CAN 接管的节点仍须按周期发送合法控制帧；切勿用 USB 流量维持运动。
- 已启动、未挂起且间隔**超过**阈值时触发一次 `COMM_TIMEOUT`。仅当该项策略为 STOP 时请求故障停机；默认 `software.fault.actions_enable=false`，只告警。
- `can` 显示 `wd=idle` 或 `wd=armed`，另列 `susp`、`fired`。重新喂狗会清 `fired`，**不等于清故障锁存**。

### 6.4 每拍预算

- 单次 RX IRQ 最多搬 4 帧，慢任务每轮最多处理 8 帧；无后续 IRQ 时仍补取 FIFO 余帧。
- 1 kHz 运动服务：协议环形队列 32 槽（可用 31），每拍最多取 8 帧（包括本节点坏帧，异节点在入环前过滤），最多尝试回 8 帧。
- PID 使用独立的单请求邮箱，每拍在运动处理和看门狗之后最多处理 1 帧；邮箱忙时新请求可能丢弃，排队超过 100 ms 的请求不执行。
- 正常 1 kHz 控制 = 1 帧/ms、1 反馈/ms。
- 总线必须有 ACK；单节点无对端时 `tx_fail`/`tec` 增长、`ep=1` 属正常。

---

## 7. 线缆定标与本电机限幅

| 量 | 线缆定标 | 本电机实际（当前参数） |
| :--- | :--- | :--- |
| 位置 | ±12.5 rad | 单圈 `[-π, π)` |
| 速度 | MIT 与反馈 ±30 rad/s；其他模式见 §4 | `motion_speed_limit_rad_s=0`（不限）；FOC 内部限速 0（关闭） |
| 转矩 | MIT t_ff ±200 Nm；反馈 T ±200 Nm | `motion_iq_max_a=30 A`、连续 24.3 A、boost 30 A/2 s |
| MIT Kp | 0..500 | ≤100（输入增益钳位；超出 CAN 静默钳位、终端拒绝） |
| MIT Kd | 0..5 | ≤5.0（输入增益钳位；线缆满量程） |
| MIT 位置误差 | — | ≤90°（与电流限幅共同决定输出转矩） |
| 位置轨迹 | — | 30 rad/s、60 rad/s² |

转矩估算：`T_out = kt(0.117 Nm/A) × iq × reducer(50)`；1 A iq ≈ 5.85 Nm。

> **MIT 限幅口径**：`kp_max/kd_max` 只限制输入增益，不是输出转矩上限。
> 输出转矩由 `pos_err_max_deg`（90°）+ 电流限幅（24.3 A 连续 / 30 A boost）共同决定。
>
> **参数持久化**：`mit.*` 是 live 参数，`param set` 立即生效；
> `param save`（FOC OFF）写入 flash SPRM。`storage: keep` 时启动优先使用 flash 值，
> YAML 只在无 SPRM 记录时生效——所以改完必须 `param save`，否则重启会回到旧值。
>
> **可设范围**：`kp_max` 的生成器上限是 **100**（`param set` 超过会拒绝）；
> `kd_max` 的生成器上限是 20，但 CAN 的 `kd` 线缆满量程是 **5**——
> 把 `kd_max` 设到 5 以上只对终端 `motion mit` 有意义，对 CAN 输入不会生效。

---

## 8. 终端诊断

> 终端命令的完整说明见 [usb-terminal_v0.1.1.md](usb-terminal_v0.1.1.md)。

```text
can            # node / wd / susp / fired / bus_off；bus 统计；proto: rx drop bad foreign switch rej tx_fail
can id         # 上电 DIP 快照（dip/raw/spread）+ ADC 槽状态
foc            # FOC 状态、限幅、vbus src
motion show    # 模式、位置、速度、iq、MIT 诊断（mit_kp_eff / mit_torque_nm…）
adc dump       # V_VBUS / NTC 温度
fault show     # 故障快照；策略另见 fault policy show
```

---

<a id="9-控制帧速查节点-0"></a>

## 9. 控制帧速查与 PID 调参

> 下列运动帧以 **节点 0** 为例，其他节点把 ID 低 4 位改成 `N`。全部按 DLC=8 给出；magic 帧 D1..D7 可为 0。

### 状态

```text
使能              0x150：FC 00 00 00 00 00 00 00
失能              0x160：FD 00 00 00 00 00 00 00
清故障            0x170：FE 00 00 00 00 00 00 00
```

### 速度

```text
0 rad/s           0x130：00 00 00 00 00 00 00 00
+1 rad/s          0x130：00 00 80 3F 00 00 00 00
-1 rad/s          0x130：00 00 80 BF 00 00 00 00
+5 rad/s          0x130：00 00 A0 40 00 00 00 00
```

### 位置速度

```text
p=0.5 / v=1       0x120：00 00 00 3F 00 00 80 3F
p=0.5 / v=5       0x120：00 00 00 3F 00 00 A0 40
p=0   / v=5       0x120：00 00 00 00 00 00 A0 40
p=π/2 / v=2       0x120：DB 0F C9 3F 00 00 00 40
```

### 力位混控

```text
p=0.5 / v=5 / i=0.1   0x140：00 00 00 3F F4 01 E8 03
p=0.5 / v=2 / i=0.2   0x140：00 00 00 3F C8 00 D0 07
p=0.5 / v=5 / i=0     0x140：00 00 00 3F F4 01 00 00  （不附加限流）
```

### MIT

```text
零力矩（自由）            0x110：7F FF 7F F0 00 00 07 FF
纯阻尼 kp=0 kd=1.0        0x110：7F FF 7F F0 00 33 37 FF
高阻尼 kp=0 kd=2.0        0x110：7F FF 7F F0 00 66 67 FF
速度阻尼 v=+1 kd=1.0      0x110：7F FF 84 30 00 33 37 FF
柔顺保持 kp=2 kd=0.2      0x110：7F FF 7F F0 10 0A 37 FF
保持 p=0 kp=5 kd=0.5      0x110：7F FF 7F F0 28 19 97 FF
保持 p=0 kp=10 kd=0.5     0x110：7F FF 7F F0 51 19 97 FF
保持 p=0.5 kp=10 kd=0.5   0x110：85 1E 7F F0 51 19 97 FF
移到 0.2 kp=10 kd=0.5     0x110：82 0B 7F F0 51 19 97 FF
移到 0.5 kp=20 kd=1.0     0x110：85 1E 7F F0 A3 33 37 FF
移到 1.0 kp=30 kd=1.5     0x110：8A 3C 7F F0 F5 4C C7 FF
移到 1.4 (80°) kp=20 kd=1 0x110：8E 55 7F F0 A3 33 37 FF
移到 -0.5 kp=10 kd=0.5    0x110：7A E0 7F F0 51 19 97 FF
移到 -1.0 kp=20 kd=1.0    0x110：75 C2 7F F0 A3 33 37 FF
保持 0 +0.5 Nm           0x110：7F FF 7F F0 51 19 98 65
保持 0 -0.5 Nm           0x110：7F FF 7F F0 51 19 97 99
保持 0 +1.0 Nm           0x110：7F FF 7F F0 51 19 98 CC
保持 0 -1.0 Nm           0x110：7F FF 7F F0 51 19 97 32
高刚度 kp=50 kd=2.0      0x110：7F FF 7F F1 99 66 67 FF
```

<a id="can-pid"></a>

### 9.1 读取与设置三环 PID（节点 0，PID v1 扩展）

**调参不需要先使能。** 若只是确认链路，完成下面的查询即可。若要验证写权限但不改值，使用 [节点 4 的 BEGIN / CANCEL 示例](#96-节点-4-无写入复测)。

| 目的 | 发送顺序 | 如何确认 |
| :--- | :--- | :--- |
| 查询 | CAPS → STATUS → READ → READ_FACTORY | 支持目标键、无启动异常，能读出实际值和基线 |
| 调整 RAM | BEGIN → WRITE（逐项）→ APPLY → READ | 每帧 D3=`00`，回读值等于设定值 |
| 保留到下次上电 | SAVE → STATUS → 重启后 READ | 检查已保存掩码、未保存标志和实际值 |
| 放弃未应用的更改 | CANCEL | 编辑位清零，原实际值不变 |
| 撤销全部用户 PID 覆盖 | FACTORY_RESET → READ | 实际值回到本机基线；不是整机恢复出厂 |

下面以速度 Kp、Ki 为例。仅 D3=`00` 表示本次请求成功；非零时暂停后续步骤，查 [§9.5](#95-状态字与错误码)。
**左发右收，每次只发一帧**，先匹配应答 ID、DLC、OP、TID、Key，再查 D3。字节均为十六进制。
节点 0 发 `0x1A0`、收 `0x1B0`，换成节点 1 只需改为 `0x1A1` / `0x1B1`，载荷不变。
以下假定本机速度 Kp 基线为 32.5，尚无用户覆盖；示例数值不是推荐整定值。

**第一步：查询。** 这四种操作允许在运行中执行，不会刷新运动看门狗。

```text
TX 0x1A0                     RX 0x1B0
0C 01 00 01 00 00 00 00  ->  8C 01 00 00 FF 01 00 00   CAPS
0B 02 00 01 00 00 00 00  ->  8B 02 00 00 00 00 00 00   STATUS
01 03 20 01 00 00 00 00  ->  81 03 20 00 00 00 02 42   READ 实际速度 Kp
08 04 20 01 00 00 00 00  ->  88 04 20 00 00 00 02 42   READ_FACTORY 速度 Kp
```

**第二步：停机后修改。** 若已使能，先停止周期运动指令，用 §3 的 `0x16N FD` 请求软停。
等待 FOC OFF、无停机挂起、Motion 无输出、三相 PWM 输出和栅极供电均关闭，且电流环与 PID 已就绪。
首帧 `0x18N` 或 ERR=0 不能证明已满足条件。不能用 `FE` 代替停机。

速度 Kp=30、Ki=700 对应掩码 `0x018`。BEGIN 至 APPLY 使用同一个 TID，并在 **1 秒内**逐帧完成。
WRITE 仅暂存，READ_PENDING 查暂存值；APPLY 整组更新 RAM，不写 Flash。

```text
TX 0x1A0                     RX 0x1B0
02 12 00 01 18 00 00 00  ->  82 12 00 00 18 00 00 00   BEGIN
03 12 20 01 00 00 F0 41  ->  83 12 20 00 00 00 F0 41   WRITE 速度 Kp
06 12 20 01 00 00 00 00  ->  86 12 20 00 00 00 F0 41   READ_PENDING（可选）
03 12 21 01 00 00 2F 44  ->  83 12 21 00 00 00 2F 44   WRITE 速度 Ki
04 12 00 01 18 00 00 00  ->  84 12 00 00 18 00 00 00   APPLY
01 12 20 01 00 00 00 00  ->  81 12 20 00 00 00 F0 41   READ 速度 Kp
01 12 21 01 00 00 00 00  ->  81 12 21 00 00 00 2F 44   READ 速度 Ki
0B 13 00 01 00 00 00 00  ->  8B 13 00 00 18 00 04 00   STATUS（已应用，未保存）
```

**第三步（可选）：回读无误后保存。** SAVE 需要 `storage=keep`，保存当前来源仍为 CAN 的已应用项，不只最后一笔；不会顺带保存 USB 或终端的试调。无可保存的 CAN 项返回 CONFLICT。
本例假定没有其他覆盖，成功时 D4..D7 为 `18 30 00 00`。不保存就重启，本次 RAM 更改不保留。

```text
07 14 00 01 53 41 56 45  ->  87 14 00 00 18 30 00 00   SAVE
```

**独立操作：恢复基线。不要接在 SAVE 后自动发送。** 成功后立即撤销全部 PID 用户覆盖，重启仍有效，无需再 SAVE。它不擦除 FCUR、FENC 或机械零位。

```text
0D 15 00 01 46 41 43 54  ->  8D 15 00 00 00 00 00 00   FACTORY_RESET
01 16 20 01 00 00 00 00  ->  81 16 20 00 00 00 02 42   READ 与原基线比较
```

### 9.2 帧格式与操作码

经典 CAN **11 位标准数据帧，DLC=8**。N 为节点号，`0x19N` 保留。PID 请求不附带 `0x18N` 反馈，PID 应答的 D3 与运动反馈的 ERR 无关。
总线 ACK 或适配器“发送成功”都不能替代目标节点的应答。

| 方向 | D0 | D1 | D2 | D3 | D4..D7（小端） |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `0x1AN` 主机 → 电机 | OP | TID（1..255） | Key | 版本 `01` | float32、uint32 或确认字 |
| `0x1BN` 电机 → 主机 | `OP OR 0x80` | 原 TID | 原 Key | 状态码，`00` 成功 | 按下表解释；失败时见 §9.5 |

管理命令的 Key 必须为 `00`。表中“0”指四字节全零，“参数”指 §9.3 中的一个 Key，掩码是非零 uint32。
仅前四行可在运行中使用；**其余操作都要求满足 §9.1 的停机条件**。

| OP | 命令 | Key | 请求 D4..D7 | 成功应答 D4..D7 |
| :--- | :--- | :--- | :--- | :--- |
| `0C` | CAPS | `00` | 0 | 支持掩码 `0x000001FF` |
| `0B` | STATUS | `00` | 0 | 状态字 |
| `01` | READ | 参数 | 0 | 当前控制器实际值 |
| `08` | READ_FACTORY | 参数 | 0 | 本次启动基线值 |
| `02` | BEGIN | `00` | 预期掩码 | 相同掩码 |
| `03` | WRITE | 参数 | 新值 float32 | 暂存值 |
| `06` | READ_PENDING | 参数 | 0 | 已写入的暂存值 |
| `04` | APPLY | `00` | 与 BEGIN 相同的掩码 | 已应用掩码 |
| `05` | CANCEL | `00` | 0 | 0，不回滚已应用的值 |
| `07` | SAVE | `00` | `53 41 56 45`（ASCII SAVE） | 状态字 |
| `0D` | FACTORY_RESET | `00` | `46 41 43 54`（ASCII FACT） | 状态字 |

### 9.3 参数白名单与掩码

只开放以下九项。**Key 选择参数，掩码选择一组参数**，两者不能互换。位置和速度均指输出轴；电流环 d/q 共用增益，分别维护状态。
Ki 是连续时间增益，不要乘采样周期。表中范围用于固件校验，不代表实机稳定范围。

| 参数 | Key（十六进制） | 位 | 单项掩码 | 工具名 | 单位 | 允许范围 |
| :--- | :--- | ---: | :--- | :--- | :--- | :--- |
| 电流 Kp | `10` | 0 | `0x001` | `ikp` | V/A | (0, min(10, Ls·ω)] |
| 电流 Ki | `11` | 1 | `0x002` | `iki` | V/(A·s) | [0, min(10000, Rs·ω)] |
| 电流 Kd | `12` | 2 | `0x004` | `ikd` | V·s/A | [0, min(0.0001, Ls/4)] |
| 速度 Kp | `20` | 3 | `0x008` | `vkp` | N·m/(rad/s) | (0, 100] |
| 速度 Ki | `21` | 4 | `0x010` | `vki` | N·m/rad | [0, 1000] |
| 速度 Kd | `22` | 5 | `0x020` | `vkd` | N·m·s²/rad | [0, 0.01] |
| 位置 Kp | `30` | 6 | `0x040` | `pkp` | 1/s | (0, 100] |
| 位置 Ki | `31` | 7 | `0x080` | `pki` | 1/s² | [0, 100] |
| 位置 Kd | `32` | 8 | `0x100` | `pkd` | 无量纲 | [0, 1] |

- `ω = 2π × PWM 频率 / 15`；Rs、Ls 使用本机电机模型，单位分别为 Ω、H。非有限值被拒绝。
- 多项取掩码按位或。速度 Kp + Ki 为 `0x008 OR 0x010 = 0x018`，请求数据为 `18 00 00 00`。整环：电流 `0x007`、速度 `0x038`、位置 `0x1C0`，全部 `0x1FF`。与早期五参数草案不兼容。
- 三个 Kd 和位置 Ki 默认 0，对应原 PI / PI / P。电流和速度的 D 项对测量值做 1/8 一阶低通后取负微分，首拍不产生微分冲击。位置 D 使用负轴速，位置 I 受速度及后级饱和约束，最大贡献 ±1 rad/s。不要直接照搬离散增益。

### 9.4 事务、重试与取消

1. **单主机逐帧收发。** 同一总线只允许一个写主机；TID 不鉴权。不要同时从 USB、终端调参或执行辨识、升级。
2. **窗口从 BEGIN 起算。** 每笔新事务换 TID，固定 1 秒，重试不续期。同 TID、同掩码重复 BEGIN 不清空暂存。同一 Key 重写相同位型可确认，改成另一数值会冲突，应 CANCEL 后重开。
3. **暂存与生效分开。** 编辑期禁止正常使能。WRITE 必须在声明的掩码内，APPLY 必须写齐并使用原掩码。超时、Bus-Off 或复位会丢弃暂存。CANCEL 不撤销已 APPLY 的增益。
4. **没收到应答时先查状态。** 先检查节点和帧类型。扩展帧、远程帧、异节点及应答 ID 不作为请求处理；单请求邮箱忙时可能丢帧，排队超过 100 ms 不执行。建议普通回复从 20 ms、Flash 操作从 500 ms 起设置主机等待时间，这不是固件的执行时限。
5. **不要盲重发。** 最近一次成功 APPLY 后 1 秒内，仍满足停机条件且没有新事务，可用相同 TID、相同掩码重取应答，不重复应用。SAVE / FACTORY_RESET 丢应答时，先查 STATUS 和 READ，必要时重启再核对。

#### 缺项与取消示例（节点 1）

以下从空闲事务开始，只写速度 Kp 就尝试应用。返回 D3=`0A`，缺失位图 `0x010` 表示还缺速度 Ki；
可在 1 秒窗口内补齐再 APPLY，也可按最后一行取消。取消后实际增益不变。

```text
ID 1A1                       ID 1B1
02 21 00 01 18 00 00 00  ->  82 21 00 00 18 00 00 00   BEGIN
03 21 20 01 00 00 F0 41  ->  83 21 20 00 00 00 F0 41   WRITE vkp
04 21 00 01 18 00 00 00  ->  84 21 00 0A 10 00 00 00   INCOMPLETE
05 21 00 01 00 00 00 00  ->  85 21 00 00 00 00 00 00   CANCEL
```

若功率桥仍带电，同样的 BEGIN 会被拒绝，不会建立事务：

```text
02 21 00 01 18 00 00 00  ->  82 21 00 06 00 00 00 00   LOCKED
```

### 9.5 状态字与错误码

**先看 D3，再解码数据。** `0x18N` 的 ERR、`0x1BN` 的 D3 和 STATUS 数据字是三个不同字段。
D3 非零时不要把 D4..D7 当作增益。D3 按十六进制列出，名称与 [离线解码器](../scripts/can_pid.py) 一致。

| D3 | 名称 | 含义与处理 |
| :--- | :--- | :--- |
| `00` | OK | 本次操作成功；WRITE 不代表已应用，APPLY 不代表已保存 |
| `01` | BAD_COMMAND | 检查 OP |
| `02` | BAD_KEY | Key 不存在，或未包含在本次掩码中 |
| `03` | BAD_FORMAT | 检查 DLC、保留字节、掩码和确认字 |
| `04` | INVALID | 非有限数；检查小端 float32 编码 |
| `05` | RANGE | 超出 §9.3 的范围或电机模型限值 |
| `06` | LOCKED | 检查停机条件及 PID 就绪状态，不要强行重试 |
| `07` | BUSY | READ / READ_FACTORY 表示 PID 未就绪；BEGIN、SAVE 或恢复操作应先查编辑位 |
| `08` | UNSUPPORTED | SAVE 需要 `storage=keep` |
| `09` | BAD_TID | TID 为零、不匹配，或过早复用 |
| `0A` | INCOMPLETE | APPLY 返回缺失掩码；READ_PENDING 表示该项还没写入 |
| `0B` | EXPIRED | 事务已过期，换 TID 重新 BEGIN 并写齐 |
| `0C` | APPLY_ERROR | 应用后校验失败，回读实际值，不继续 SAVE |
| `0D` | FLASH | Flash 访问失败，核对记录，不循环擦写 |
| `0E` | VERIFY | 写后校验失败，检查存储并在重启后复核 |
| `0F` | CONFLICT | 重复写不同值、参数或缓存变化，或无覆盖项可保存；查 STATUS，仍在编辑时可用原 TID 取消 |
| `10` | BAD_VERSION | 请求 D3 必须为 `01` |

#### 状态字解码

成功的 STATUS、SAVE 和 FACTORY_RESET 应答把 D4..D7 解释为小端 uint32，记作 `s`。

| 位 | 提取式 | 含义 |
|---|---|---|
| 0..8 | `s & 0x1FF` | RAM 当前已应用的覆盖掩码 |
| 9..17 | `(s >> 9) & 0x1FF` | 本次启动成功加载或最近成功保存的覆盖掩码 |
| 18 | `(s >> 18) & 1` | 有已应用但未保存的修改 |
| 19 | `(s >> 19) & 1` | 启动异常：基线采集失败、覆盖记录读取失败或与基线不匹配等 |
| 20 | `(s >> 20) & 1` | 有未结束的编辑事务 |

例：`18 00 04 00` → `0x00040018`，RAM 掩码为 `0x018`，已保存掩码为零，尚未保存。
`18 30 00 00` → `0x00003018`，两者均为 `0x018`，未保存标志清零。
修改同一组参数时两个掩码可能相等但值不同，仍要检查位 18 并回读。STATUS 不包含 FOC 状态或运动 ERR。

### 9.6 节点 4 无写入复测

运动反馈 `0x184` 的 ERR 和 PID 应答 `0x1B4` 的 D3 是两套状态。`FD` 请求软停，首帧不保证已停；
`FE` 清故障，不重建 PID 基线。CAPS 只报告支持的键，STATUS 只报告掩码和标志，二者成功都不表示增益可读。

| 现象 | 先检查什么 |
| :--- | :--- |
| 没有 `0x1B4` | 节点、固件是否支持 PID、DLC、帧类型及发送间隔；不要据此判断写入结果 |
| READ 报 `02` | 速度 Kp 的字节是 `20`（十六进制），不是 `14`（十进制 20） |
| READ 成功，BEGIN 报 `06` | 先核实软停已结束，PWM 与栅极供电均关闭 |
| 两种读取均报 `07`，BEGIN 报 `06` | 排查 PID 启动基线；查位 19 和固件版本，重复清故障无效 |

**12.30 节点 4 抓包复盘**（序号为 CSV 的第一列）：

- #63 未见配对应答。#64 使能至 #66 失能间隔 29.086 s，远超默认 100 ms 通信看门狗，#67 的 `D4` 与此一致。PID 请求不喂运动看门狗。
- #69、75、77、87 的 D3 均为 `07`，包括读基线。#81、85 的 `04` 表示节点 4 未使能、ERR=0，但 #83 的 BEGIN 仍返回 `06`。没有 WRITE / APPLY / SAVE 成功的记录。
- 在旧代码的主机回放中，上电自检持续开启三相 PWM 和栅极电源，导致 `app_pid_init()` 拒绝采集基线，PID 在本次启动内一直未就绪。旧版此时 STATUS 仍可能为零。fw324 启动时只配置三相桥，ADC 用 PWM1 计数器触发采样，桥保持关闭。若基线采集仍失败，置 STATUS 位 19，继续拒绝读写，不拿后续运行值充当出厂值。

**不改增益的复测**：升级并重启，保持 OFF，不发送 `FC`，暂停其他调参主机。逐行核对应答；`xx` 为设备实际返回字节。

```text
ID 1A4                       ID 1B4
0C 05 00 01 00 00 00 00  ->  8C 05 00 00 FF 01 00 00   CAPS
0B 04 00 01 00 00 00 00  ->  8B 04 00 00 xx xx xx xx   STATUS：检查位 19、20
01 03 20 01 00 00 00 00  ->  81 03 20 00 xx xx xx xx   READ 速度 Kp
08 07 20 01 00 00 00 00  ->  88 07 20 00 xx xx xx xx   READ_FACTORY 速度 Kp
02 0A 00 01 40 00 00 00  ->  82 0A 00 00 40 00 00 00   BEGIN 位置 Kp
05 0A 00 01 00 00 00 00  ->  85 0A 00 00 00 00 00 00   CANCEL（同 TID，1 秒内）
```

- #20、22 发的是 `14`（十进制 20），返回 `02` 是键错误。速度 Kp 用 `0x20`，掩码 `0x08`；#82 的 `0x40` 选中位置 Kp（`0x30`）。#32–34 的 `0x164` 是失能 ID，不是 PID 请求 ID。
- 位 19 置位时先停止调参。若两种读取都忙，检查固件版本、启动时电流环是否就绪、桥和栅极是否关闭；若能读，核对基线及覆盖记录。不要循环清故障或尝试 SAVE 覆盖异常。
- 已保存覆盖时，实际值和基线可以不同。若只测权限，BEGIN 后立即 CANCEL；手动发送来不及时，等待事务超时并查位 20 清零。二者均不写 Flash。需验证持久化时按 §9.1 完整事务执行，重启核对实际值及基线。

### 9.7 存储与恢复

- **基线**：READ_FACTORY 读取固件 YAML，电流 PI 有有效 FCUR 时用 FCUR 推荐值；READ 返回实际控制器值，包括 USB、终端、导入 YAML 当前生效的修改。旧 SPRM 差异和 PID1 只在旧格式迁移时使用。
- **保存**：仅 keep 持久化。来源没有优先级。USB 对同项应用并保存后，原 CAN 值不会在重启后重新覆盖；仅应用未保存则重启回到保存值。掩码、位 18 统计所有通道，SAVE 后仍有其它入口的未保存项时位 18 可保持 1。CAN 编辑期间其他入口须等待或先 CANCEL；跨版本重发旧 APPLY 可能返回 CONFLICT，重读后新开事务。
- **恢复**：FACTORY_RESET 持久清除所有来源的用户项，包括 USB 和终端。只恢复某一环请用上位机。常规 PID 保存不写 FENC、MOTN、MPRM、SPRM、FCUR、齿槽表和启动日志。模型不匹配、存储策略及兼容边界见[统一 PID](parameter-retention.md#统一-pid-操作)。
- **掉电边界**：用户记录仅写 A/B 槽间的 `0x8008E000..0x8008EFFF`（4 KiB），单镜像也预留此区。每条记录 64 B，追加写入、CRC 校验并回读；相同记录跳过，非本格式数据不自动擦除。扇区满后回收期间掉电可能丢失用户覆盖，不影响出厂标定区。重启后核对 STATUS、READ、READ_FACTORY。

实现：[PID 读写与联锁](../App/Control/Src/app_pid.c) · [Flash 记录](../App/Platform/Src/app_pid_store.c)。

### 9.8 离线工具与台架验收

[离线组帧/解码工具](../scripts/can_pid.py)不访问 CAN 硬件。`set` 只打印 BEGIN、WRITE、APPLY 和回读请求；不会生成 SAVE。省略字段的 `read` / `base` 列出全部九项，仍需逐帧确认。以下命令在仓库根目录执行。

```sh
python scripts/can_pid.py --node 1 caps
python scripts/can_pid.py --node 1 base
python scripts/can_pid.py --node 1 read vkp vki
python scripts/can_pid.py --node 1 status
python scripts/can_pid.py --node 4 --tid 3 read vkp
python scripts/can_pid.py --node 1 --tid 0x12 set vkp=30 vki=700
# 以下两行是独立操作，按需选用，不要将恢复指令接在保存后发送
python scripts/can_pid.py --node 1 --tid 0x13 save
python scripts/can_pid.py --node 1 --tid 0x14 factory
python scripts/can_pid.py decode 81 01 20 00 00 00 02 42
```

#### 台架验收

1. 在电机不可意外运动的环境核对节点、固件、保护状态；保存 9 项 READ_FACTORY 和现有标定快照。
2. 逐项 READ；验证错误节点、0x19N、0x1BN 无额外应答。原运动反馈仍用 0x18N。
3. OFF 下验证缺项、错误 TID、重复写、取消、超时和非有限数；失败时读值不变。
4. 逐环小范围修改、APPLY 和回读；不保存重启回到上次保存状态。SAVE 后重启复核九项、FCUR 及其它标定不变。
5. 单独发送 FACTORY_RESET，立即以及重启后逐项对比基线。测试带电门控、停机挂起、READY/RUN/CALIB/FAULT 均拒绝修改。
6. HIL 验证参数查询不能延长控制租约；验证 Bus-Off 取消、错帧与拥塞、模拟 Flash 故障。
7. 确认控制回路极性、保护及限幅后再评估阶跃、噪声、温升、三环饱和和非零 Kd 下的 ISR 峰值；不要将主机测试等同实机整定。

---

## 10. 示例：控制帧与预期反馈帧

### 10.1 反馈基线

以下示例假设：

- 节点 0，已使能、已标定，初始静止在 **输出轴 0 rad**；
- MOS 温度 40 ℃，`NTC1` 开路 → `0xFF`；
- 无故障。

对应基线反馈：

```text
0x180：10 7F FF 7F F7 FF 28 FF
       │  └──┬──┘ └─┬─┘ └┬┘ └┬┘
       │   POS=0   VEL=0  T=0  T_MOS=40 / T_Rotor=0xFF
       └ ERR=1, node=0
```

> 运动类命令的**首帧**反馈通常是命令执行瞬间的旧状态；表中给的是**稳态**值
> （持续 1 kHz 发送、运动完成后的典型反馈）。

### 10.2 逐条示例

| # | 发送（节点 0） | 预期反馈（稳态） | 说明 |
| :--- | :--- | :--- | :--- |
| 1 | `0x150：FC 00 00 00 00 00 00 00` | `0x180：10 7F FF 7F F7 FF 28 FF` | 使能成功，ERR=1，静止 0 |
| 2 | `0x130：00 00 80 3F 00 00 00 00` | `0x180：10 81 05 84 37 FF 28 FF` | 速度 +1 rad/s，运动到 pos≈0.1 rad 时 |
| 3 | `0x130：00 00 00 00 00 00 00 00` | `0x180：10 83 11 7F F7 FF 28 FF` | 速度 0，停在 pos≈0.3 rad |
| 4 | `0x120：00 00 00 3F 00 00 A0 40` | `0x180：10 85 1E 7F F7 FF 28 FF` | 位置 0.5 rad，到达后 vel≈0 |
| 5 | `0x140：00 00 00 3F F4 01 E8 03` | `0x180：10 85 1E 7F F7 FF 28 FF` | 力位混控 0.5 rad；空载时 T≈0，带载时 T 随负载 |
| 6 | `0x110：7F FF 7F F0 51 19 97 FF` | `0x180：10 7F FF 7F F7 FF 28 FF` | MIT 保持 0（kp=10 kd=0.5），静止 |
| 7 | `0x110：85 1E 7F F0 A3 33 37 FF` | `0x180：10 85 1E 7F F7 FF 28 FF` | MIT 移到 0.5 rad（kp=20 kd=1.0），到达后 |
| 8 | `0x110：7F FF 7F F0 51 19 98 65` | `0x180：10 80 82 7F F8 04 28 FF` | MIT 保持 0 +0.5 Nm；稳态位置误差 ≈0.05 rad，T≈0.5 Nm |
| 9 | `0x160：FD 00 00 00 00 00 00 00` | `0x180：00 85 1E 7F F7 FF 28 FF` | 软停完成，FOC OFF，停在 0.5 rad |
| 10 | `0x170：FE 00 00 00 00 00 00 00` | `0x180：00 85 1E 7F F7 FF 28 FF` | OFF 且无故障，清锁存后状态不变 |
| 11 | 故障注入（过流） | `0x180：A0 7F FF 7F F7 FF 28 FF` | ERR=A；位置为故障时所在位置 |

说明：

- 第 2 条：`81 05` 是 pos≈0.1 rad 的采样；速度码为 `0x843`（D3 与 D4 高半字节，约 1 rad/s）。
- 第 5 条：力位混控的转矩反馈取决于实际负载；空载/水平台架通常接近 0。
- 第 8 条：`80 82` 对应 pos≈0.05 rad，反馈转矩码 `0x804` 约为 0.44 Nm。表中是编码示例，不能由前馈值单独推断稳态转矩或位置误差。
- 第 9 条：软停需要数百 ms；主机需持续发帧才能看到 ERR 从 1 变 0。
- 第 11 条：若反馈无效且无可信位置，运动量按零值编码；过流锁存仍优先报 A。

### 10.3 模式切换示例

```text
主机正在以 0x130 发速度 +1 rad/s
→ 改发 0x120：00 00 00 3F 00 00 A0 40
```

- 第一帧：电机调用 `app_motion_release_output()`，**丢弃该位置帧**，反馈仍是速度模式的状态；
  终端 `can` 的 `switch` +1。
- 第二帧起：进入位置模式，反馈位置开始向 0.5 rad 收敛。

---

## 11. 编解码参考（C++17）

以下代码只依赖标准库，字节拼接不依赖主机字节序，主机侧可直接复用。

```cpp
#include <array>
#include <cstddef>
#include <cstdint>
#include <cstring>

namespace dm_can {

constexpr float kPMax   = 12.5f;
constexpr float kVMax   = 30.0f;
constexpr float kTFFMax = 200.0f;  // MIT t_ff
constexpr float kTFbMax = 200.0f; // 反馈 T
constexpr float kKpMax  = 500.0f;
constexpr float kKdMax  = 5.0f;

using Bytes8 = std::array<std::uint8_t, 8>;

inline void put_f32_le(Bytes8& out, std::size_t off, float v) {
    std::uint32_t u;
    std::memcpy(&u, &v, sizeof(u));
    out[off + 0] = static_cast<std::uint8_t>(u);
    out[off + 1] = static_cast<std::uint8_t>(u >> 8);
    out[off + 2] = static_cast<std::uint8_t>(u >> 16);
    out[off + 3] = static_cast<std::uint8_t>(u >> 24);
}

inline float get_f32_le(const Bytes8& in, std::size_t off) {
    const std::uint32_t u = static_cast<std::uint32_t>(in[off])
                          | (static_cast<std::uint32_t>(in[off + 1]) << 8)
                          | (static_cast<std::uint32_t>(in[off + 2]) << 16)
                          | (static_cast<std::uint32_t>(in[off + 3]) << 24);
    float v;
    std::memcpy(&v, &u, sizeof(v));
    return v;
}

inline void put_u16_le(Bytes8& out, std::size_t off, std::uint16_t v) {
    out[off]     = static_cast<std::uint8_t>(v);
    out[off + 1] = static_cast<std::uint8_t>(v >> 8);
}

inline std::uint32_t float_to_uint(float x, float lo, float hi, unsigned bits) {
    const std::uint32_t max_raw = (1u << bits) - 1u;
    if (!(x > lo)) return 0;          // 含 NaN
    if (x >= hi) return max_raw;
    return static_cast<std::uint32_t>((x - lo) * static_cast<float>(max_raw) / (hi - lo));
}

inline float uint_to_float(std::uint32_t raw, float lo, float hi, unsigned bits) {
    const std::uint32_t max_raw = (1u << bits) - 1u;
    return static_cast<float>(raw) * (hi - lo) / static_cast<float>(max_raw) + lo;
}

// MIT：p [rad]、v [rad/s]、kp [Nm/rad]、kd [Nm/(rad/s)]、t_ff [Nm]
inline Bytes8 mit_encode(float p, float v, float kp, float kd, float t_ff) {
    const auto pr = float_to_uint(p, -kPMax, kPMax, 16);
    const auto vr = float_to_uint(v, -kVMax, kVMax, 12);
    const auto kr = float_to_uint(kp, 0.0f, kKpMax, 12);
    const auto dr = float_to_uint(kd, 0.0f, kKdMax, 12);
    const auto tr = float_to_uint(t_ff, -kTFFMax, kTFFMax, 12);

    return {
        static_cast<std::uint8_t>(pr >> 8),
        static_cast<std::uint8_t>(pr),
        static_cast<std::uint8_t>(vr >> 4),
        static_cast<std::uint8_t>(((vr & 0x0Fu) << 4) | (kr >> 8)),
        static_cast<std::uint8_t>(kr),
        static_cast<std::uint8_t>(dr >> 4),
        static_cast<std::uint8_t>(((dr & 0x0Fu) << 4) | (tr >> 8)),
        static_cast<std::uint8_t>(tr),
    };
}

// 反馈编码（主机侧自测/模拟电机用）
inline Bytes8 feedback_encode(std::uint8_t err, std::uint8_t node, float pos, float vel,
                              float torque, std::uint8_t t_mos = 0xFF,
                              std::uint8_t t_rotor = 0xFF) {
    const auto pr = float_to_uint(pos, -kPMax, kPMax, 16);
    const auto vr = float_to_uint(vel, -kVMax, kVMax, 12);
    const auto tr = float_to_uint(torque, -kTFbMax, kTFbMax, 12);

    return {
        static_cast<std::uint8_t>(((err & 0x0Fu) << 4) | (node & 0x0Fu)),
        static_cast<std::uint8_t>(pr >> 8),
        static_cast<std::uint8_t>(pr),
        static_cast<std::uint8_t>(vr >> 4),
        static_cast<std::uint8_t>(((vr & 0x0Fu) << 4) | (tr >> 8)),
        static_cast<std::uint8_t>(tr),
        t_mos,
        t_rotor,
    };
}

struct Feedback {
    std::uint8_t err;
    float pos_rad;
    float vel_rad_s;
    float torque_nm;
    std::uint8_t t_mos_c;
    std::uint8_t t_rotor_c;
};

inline Feedback feedback_decode(const Bytes8& d) {
    const std::uint32_t pr = (static_cast<std::uint32_t>(d[1]) << 8) | d[2];
    const std::uint32_t vr = (static_cast<std::uint32_t>(d[3]) << 4) | (d[4] >> 4);
    const std::uint32_t tr = (static_cast<std::uint32_t>(d[4] & 0x0Fu) << 8) | d[5];

    return {
        static_cast<std::uint8_t>(d[0] >> 4),
        uint_to_float(pr, -kPMax, kPMax, 16),
        uint_to_float(vr, -kVMax, kVMax, 12),
        uint_to_float(tr, -kTFbMax, kTFbMax, 12),
        d[6],
        d[7],
    };
}

// 位置速度：p [rad] + v_max [rad/s]
inline Bytes8 pos_vel_encode(float p, float v) {
    Bytes8 out{};
    put_f32_le(out, 0, p);
    put_f32_le(out, 4, v);
    return out;
}

struct PosVel {
    float p_rad;
    float v_rad_s;
};

inline PosVel pos_vel_decode(const Bytes8& d) {
    return {get_f32_le(d, 0), get_f32_le(d, 4)};
}

// 速度：v [rad/s]（只占 D0..D3）
inline Bytes8 velocity_encode(float v) {
    Bytes8 out{};
    put_f32_le(out, 0, v);
    return out;
}

// 力位混控：p [rad] + v [rad/s] + i_ratio [0,1]
inline Bytes8 force_pos_encode(float p, float v_rad_s, float i_ratio) {
    Bytes8 out{};
    put_f32_le(out, 0, p);
    put_u16_le(out, 4, static_cast<std::uint16_t>(v_rad_s * 100.0f));
    put_u16_le(out, 6, static_cast<std::uint16_t>(i_ratio * 10000.0f));
    return out;
}

} // namespace dm_can
```

### 11.1 使用示例

> 示意代码：`can_write()` / `printf()` 省略，实际调用换成你的 CAN 驱动接口。

```cpp
const std::uint8_t node = 0;
dm_can::Bytes8 data;

// 使能：0x150，D0=0xFC
data = {};
data[0] = 0xFC;
// can_write(0x150u | node, data);

// 速度 +1 rad/s：0x130
// can_write(0x130u | node, dm_can::velocity_encode(1.0f));

// 位置 0.5 rad / 最大 5 rad/s：0x120
// can_write(0x120u | node, dm_can::pos_vel_encode(0.5f, 5.0f));

// MIT：p=0.5, v=0, kp=20, kd=1.0, t_ff=0：0x110
// can_write(0x110u | node, dm_can::mit_encode(0.5f, 0.0f, 20.0f, 1.0f, 0.0f));

// 反馈解码（0x180 | node 收到的 8 字节）
// dm_can::Feedback fb = dm_can::feedback_decode(rx);
// printf("err=%X pos=%.3f vel=%.3f tq=%.3f Tmos=%u\n",
//        fb.err, fb.pos_rad, fb.vel_rad_s, fb.torque_nm, fb.t_mos_c);
```

> MIT `t_ff` 用 `kTFFMax=200`，反馈 T 用 `kTFbMax=200`。

---

## 12. 已知限制

1. **过温 ERR B/C 未接入**：固件没有 OT 故障码与阈值，不虚构上报。
2. **MIT 默认开启**：如需禁用，`param set software.control.mit.enable 0`。
3. **位置模式必须有梯形轨迹**：`trajectory_vel_limit` 与 `trajectory_accel_limit` 均 >0。
4. **反馈是问询式**：不发帧就没有反馈；主机需按自己的控制周期发送。
5. **必须有 ACK**：单节点无对端时发送失败计数会增长。
6. **MIT 默认误差阈值 90°**：每条新命令按最近圈误差检查；已接受命令在控制循环中钳位误差。
7. **多圈绝对位置不在 CAN 上暴露**：CAN 只表达输出轴单圈；多圈/连续角走 USB 终端。
8. **CAN 参数访问范围**：仅 PID v1 扩展开放三环九项增益，不提供通用参数写入、标定或升级。其他参数和标定走 CDC 终端或 USB bulk；升级通过引导程序的 DFU 接口。
9. **输出编码器持续故障**：反馈无效时按 §5.1 的优先级报错，并可能拒绝运动命令。
10. **反馈 T 刻度 ±200 Nm**：与 DM 的 ±10 Nm 不同；DM 主机读取反馈转矩需改常量，
    控制输入 MIT t_ff 也必须采用 ±200 Nm（约 0.09768 Nm/LSB）。

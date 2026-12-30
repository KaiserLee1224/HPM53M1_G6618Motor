# G6618 电机 USB 终端命令手册 v0.1.1

| 项目     | 内容                                                                                         |
| :------- | :------------------------------------------------------------------------------------------- |
| 适用对象 | HPM53M1 + G6618 电机（50:1 减速器）                                                          |
| 适用固件 | `HPM53M1_G6618Motor`，按 `v1.0.0` 核对 |
| 物理通道 | USB0 复合设备 `34B7:6618` 的 CDC ACM（接口 1/2），CherrySH 文本命令 |
| 提示符   | `G6618@G6618:/$`（旧版截图的用户名为 `HPM53M1`） |
| 角色     | 调试、标定、参数整定；**CAN 运行时控制见 [can-protocol_v0.1.1.md](can-protocol_v0.1.1.md)** |

![1793715482879](image/usb-terminal_v0.1.1/1793715482879.png)

> 接口 0 是上位机使用的 [WinUSB bulk 二进制协议](../Gui/protocol/protocol_spec.md)，不解析下列命令。本文依据 [终端实现](../App/Comm/terminal/Src/)。

---



## 1. 通用约定

### 1.1 连接

- 任意波特率（USB CDC 虚拟串口不依赖波特率，建议 115200）。
- 主机必须拉高 **DTR**；`DTR=0` 时终端输出会被直接丢弃（`usb` 命令可查）。
- 上电后等启动自检完成、出现提示符再输入命令。
- CDC 命令和 bulk 都不会启动或刷新 CAN 运动看门狗。`fault clear` 不会因终端随后静默而引发 `0x800`。已启动的 CAN 看门狗仍按 [CAN 手册 §6.3](can-protocol_v0.1.1.md) 独立计时。

### 1.2 单位（重要）

终端命令使用**输出轴**的工程单位，与 CAN 协议的 rad/rad/s 不同：

| 量     | 终端                                                                          | CAN                          |
| :----- | :---------------------------------------------------------------------------- | :--------------------------- |
| 位置   | `deg`（`motion pos` 为 0~360 单圈；`pos_multi/pos_rel/mit` 为连续 deg） | `rad`                      |
| 速度   | `rpm`（输出轴）                                                             | `rad/s`                    |
| 转矩   | `Nm`（输出轴）                                                              | `Nm`（反馈 T 量程 ±200）  |
| MIT Kp | `Nm/rad`（轴端）                                                            | `Nm/rad`                   |
| MIT Kd | `Nm/(rad/s)`（轴端）                                                        | `Nm/(rad/s)`               |
| 电流   | `A`（FOC q/d 轴物理电流） | `0x14N` 非零标幺值 × `motor.i_peak_10s_a`；0 不附加限流 |

### 1.3 长操作与阻塞行为

- `cal current` / `cal encoder` / `cal rl` / `cal inertia` / `cal cogging` / `motion friction cal` / `foc trace` 以 **job** 形式运行。
- **job 运行期间终端输入被丢弃**，不会因按键中止；等待完成或超时后再操作。
  （部分提示仍写 "any key aborts"，以实际行为为准。）
- `foc off` / `motion off` 会阻塞等待受控停机，最长约 3 s。
- flash 写入（`param save`、`enc zero`、各 `cal ... save`、`motion save`）会短暂关闭中断，USB 可能停顿，**不要在此期间拔线/断电**。

---

## 2. 命令索引

| 命令                                            | 作用                                       | 关键前置                  |
| :---------------------------------------------- | :----------------------------------------- | :------------------------ |
| `ver`                                         | 固件版本、构建时间、复位源                 | —                        |
| `status`                                      | 故障/模拟量/编码器快照                     | —                        |
| `usb`                                         | USB 链路与 Terminal 统计                   | —                        |
| `clear`                                       | 清屏                                       | —                        |
| `reboot confirm`                              | 软件复位                                   | 操作者先确认已停机，见 §3.5 |
| `dfu [show\|confirm\|slot active\|backup]` | 查看槽、进 DFU、指定启动槽 | 写操作需停止、FOC OFF、无停机挂起 |
| `driver power [on\|off]`                       | +12V 栅极供电手动开关                      | FOC OFF                   |
| `can [id]`                                    | CAN 节点/总线/协议统计；`id` 看 DIP 快照 | —                        |
| `adc dump\|diag\|delay <ns>`                    | ADC 通道/速率/触发延时                     | —                        |
| `pwm dump`                                    | HRPWM 比较值与频率                         | —                        |
| `enc info\|zero <rotor\|output>\|clear`          | 编码器读数/置零/清零点                     | 写入前手动确认已停机，见 §4.4 |
| `fault show\|clear\|protect\|policy\|inject`      | 故障锁存与动作策略                         | —                        |
| `profiler dump`                               | 逐 ISR 频率/耗时/outliers                  | —                        |
| `monitor [on\|off]`                            | 常驻状态区（2 Hz）                         | —                        |
| `foc status\|on\|off\|vtest\|dutycap\|bench\|trace` | FOC 使能/电压测试/调制上限/台架/捕获       | 见 §5                    |
| `motor iq [A]\|motor id [A]`                   | 直接 q/d 轴电流                            | FOC READY/RUN、DIRECT 源  |
| `motion ...`                                  | 运动模式、标定、MIT                        | 见 §7                    |
| `cal ...`                                     | 编码器/RL/惯量/齿槽/电流零点标定           | 见 §8                    |
| `cogging ...`                                 | 齿槽/传动角表开关与增益                    | 见 §9                    |
| `param list\|get\|set\|reset\|save`               | 参数访问与持久化                           | `save/reset` 需 FOC OFF |

---

## 3. 系统与状态

### 3.1 `ver`

```text
ver
```

打印固件版本、构建日期/时间、`reset status`。

### 3.2 `status`

```text
status
```

一次性快照：

```text
fault   state=... codes=0x... (名称)
        latched=0x... (名称) first=0x...
analog  i_u=...A i_v=...A i_w=...A v_bus=...V ntc0=...ohm ntc1=...ohm
encoder rotor=... deg output=... deg param=valid|default loop_late=...us
```

### 3.3 `usb`

```text
usb
```

DTR、Terminal 就绪、TX 丢弃字节、CDC `tx_timeouts/tx_drops/rx_drops/bus_resets/xfer_errors`。
`tx_timeouts` 应保持 0（端点卡死强制恢复计数）。

### 3.4 `clear`

```text
clear
```

清屏并重绘提示符。

### 3.5 `reboot confirm`

```text
reboot confirm
```

**必须带 `confirm`**。当前 [app_terminal_cmd_require_motor_stopped()](../App/Comm/terminal/Src/app_terminal_cmd.c) 恒返回 true，`reboot confirm` 没有额外的 FOC OFF 或轴速检查。应先停机并确认 FOC OFF、轴已静止，再执行复位；不要把 `confirm` 当成停机联锁。

### 3.6 `driver power [on|off]`

```text
driver power            # 查询
driver power on         # 开 +12V 栅极供电（PWM 仍关闭）
driver power off        # 关 +12V
```

不带参数只查询。切换供电要求 FOC OFF 且无 stop pending，不会使能 PWM。

### 3.7 `dfu`：启动槽与升级

| 命令 | 行为 |
| :--- | :--- |
| `dfu` 或 `dfu show` | 只读：显示运行槽、活动槽、待确认槽、尝试次数、镜像版本及 DFU 目标；非分槽固件提示 legacy。 |
| `dfu slot active` / `dfu slot backup` | 选择下次启动的物理槽 0 / 1（也接受 `a` / `b` 及大写）；成功后需另行重启，不是选择下载槽。 |
| `dfu confirm` | 读取启动信息后请求复位进入 DFU。串口断开不代表升级成功；应确认 DFU 设备枚举及目标槽。 |

后两项显式检查 FOC OFF 且无停机挂起，不测轴速。命令由 [app_terminal_cmd_sys.c](../App/Comm/terminal/Src/app_terminal_cmd_sys.c) 注册，固件数据不通过 CDC 文本传输。

---

## 4. 诊断

### 4.1 `can [id]`

```text
can        # node / wd / susp / fired / bus_off；bus 统计；proto: rx drop bad foreign switch rej tx_fail
can id     # 上电 DIP 快照：dip/raw/spread + ADC 槽状态
```

### 4.2 `adc dump|diag|delay <ns>`

```text
adc dump        # 原始码/mV/物理量；NTC 行附 temp=
adc diag        # ADC0 速率/ISR 占用、ADC1 SEQ、vbus_fast、寄存器
adc delay <ns>  # 运行期改 PWM1 CMP10 触发延时（默认 500 ns）
```

`adc diag` 的 `rate/isr_cpu` 带自校验：**连续执行两次、间隔 <8.9 s**（cycle 计数 32 位回绕）。

### 4.3 `pwm dump`

```text
pwm dump
```

HRPWM 比较值与频率。

### 4.4 `enc info|zero <rotor|output>|clear`

```text
enc info                 # 两路角度/计数/零点
enc zero rotor           # 转子编码器置零（写 flash）
enc zero output          # 输出编码器置零（写 flash）
enc clear                # 清除两路零点（写 flash）
```

`zero/clear` 会擦写 flash；与 §3.5 同样使用恒真检查，务必先手动确认停机。`enc clear` 未检查两路清零返回值，打印 OK 后仍应通过 `enc info` 核对。这里改的是编码器软件零点，不等同于 `motion zero` 或电角度标定。

### 4.5 `fault show|clear|protect|policy|inject`

```text
fault show                          # 故障快照与策略
fault clear                         # 条件满足时清锁存
fault protect [on|off]              # 动作总开关（运行期 RAM）
fault policy [show]                 # design/live 动作表
fault policy <code> <warn|derate|hold|stop|trip>
fault inject <code> on|off          # 台架注入（不经物理阈值）
```

可用 `<code>`（大小写不敏感）：

```text
OC_FAST_U / OC_FAST_V / OC_FAST_W
OC_SLOW_U / OC_SLOW_V / OC_SLOW_W
VBUS_OV / VBUS_UV
ADC_TMO / ENC_ERR / OC_TRIP
COMM_TIMEOUT / STALL / THERMAL
```

动作级别：`warn | derate | hold | stop | trip`。`hold` 只对 STALL 有意义：冻结当前指令并
拒绝新运动命令，**不卸力**。清故障前先排除触发原因，清除 HOLD 后原目标可能继续执行。

### 4.6 `profiler dump`

```text
profiler dump
```

逐 ISR 的频率/平均/峰值/outliers，用于快环路 CPU 盘点。

### 4.7 `monitor [on|off]`

```text
monitor          # 切换
monitor on       # 打开常驻状态区（2 Hz；Ctrl-C 或 monitor off 关闭）
monitor off
```

状态区绘制在提示符上方，不阻塞命令输入。

---

## 5. FOC

### 5.1 状态与使能

```text
foc [status]     # 默认；state/theta/omega/i_d/i_q/vbus/限幅
foc on           # 使能；检查阻塞锁存和 FOC 就绪条件，不检查轴速为零
foc off          # 受控软停（最长 3 s），完成后关 +12V
```

`foc off` 走正常停机顺序：先关 +12V、等待 20 ms、再停 PWM；不要在高速时直接断总线电源。

### 5.2 电压测试

```text
foc vtest <volts> [<deg>]   # 固定电角度施加电压 1.5 s
foc vtest off               # 立即停止
```

要求 FOC READY/RUN；`<deg>` 为电角度。用于核对相序、电流符号与采样映射，输出力矩很小。

### 5.3 调制上限

```text
foc dutycap            # 查询
foc dutycap 0.95       # 设置 [0.70, 0.98]，仅 OFF，RAM；重启回 0.95
```

改动后必须复核低侧采样窗口。

### 5.4 台架模式

```text
foc bench 1    # 关闭自动停机类保护：i_trip=0、foc_speed_max=0、actions=warn-only
foc bench 0    # 恢复 YAML 默认
```

仅用于限流电源台架；不改变控制律。恢复后 `fault protect` 的状态按默认值。

### 5.5 捕获

```text
foc trace
```

要求 FOC READY/RUN；短时捕获 30 kHz 波形（约 4 ms），完成后经 job 打印。

---

## 6. 直接电流

```text
motor iq            # 查询 q 轴给定/平均/瞬时
motor iq <A>        # 设置 q 轴电流
motor id            # 查询 d 轴
motor id <A>        # 设置 d 轴电流（同时把 iq 清零）
```

要求 FOC READY/RUN，且电流源为 **DIRECT**（`foc on` 后默认；若之前跑过 motion，先
`motion off` / `foc off`，必要时 `motion direct`）。`i_q` 受 `control.limits.i_q_max_a` 限制。

---

## 7. 运动

```text
motion show
motion cal                      # 静止相位标定（FOC OFF、motion idle）
motion apply                    # 应用相位（FOC OFF、已完成 cal；RAM；旧零点失效）
motion zero [save]              # 当前位置置零（FOC OFF、已标定、反馈新鲜；save 同时写 flash）
motion save                     # 相位+零点写 flash（FOC OFF、已标定）
motion off                      # 撤销运动输出并受控停机（等待 FOC OFF + 关 +12V，最长 3 s）
motion direct                   # 切 DIRECT 电流源（仅 FOC OFF）
```

> **运动命令通用前置**：FOC READY/RUN、机械标定有效、方向一致且反馈新鲜；位置模式还要求位置与速度环增益就绪。先确认电角度标定；`electrical_offset_valid` 仅用于告警。终端跨模式先 `motion off`，待 OFF 后重新 `foc on`。

### 7.1 增益

```text
motion gains <kp> <ki> [coulomb] [viscous]    # 速度环；idle
motion pos_gains <pos_gain> [bw]              # 位置环；idle
```

- `kp` [Nm/(rad/s)]、`ki` [Nm/rad]、`coulomb` [Nm]、`viscous` [Nm/(rad/s)]；
- `pos_gain` [1/s]、`bw` [rad/s]（0 = 直通）；
- 运动中不允许改，先 `motion off`。

### 7.2 命令

```text
motion torque <Nm>
motion speed <rpm>
motion pos <deg[0~360]> [vel_ff_rad_s] [torque_ff_nm]
motion pos_multi <deg> [vel_ff_rad_s] [torque_ff_nm]
motion pos_rel <deg> [vel_ff_rad_s] [torque_ff_nm]
```

- `pos`：输出轴单圈绝对位置，走最短路径；360° 归 0。
- `pos_multi`：连续坐标绝对位置（可为负/多圈），要求梯形轨迹已配置。
- `pos_rel`：相对当前连续角的增量。
- 位置命令的速度/力矩前馈单位分别为 `rad/s`、`Nm`。

### 7.3 MIT

```text
motion mit <p_deg> <v_rpm> <kp> <kd> <t_ff>
motion mit_here <v_rpm> <kp> <kd> <t_ff>
```

- `p_deg`：**连续坐标**（不是 0~360 单圈）；`mit_here` 自动取当前连续角。
- `v_rpm`：目标速度（输出 rpm）；`kp` [Nm/rad]、`kd` [Nm/(rad/s)]、`t_ff` [Nm]。
- 要求：`control.mit.enable=1`（默认已开）、已标定、FOC READY/RUN、连续角可信、
  `|p_des − 当前角| ≤ 90°`。
- `kp`/`kd` 超过 `mit.kp_max/kd_max` 会被**拒绝**（CAN 入口则是钳位）。

### 7.4 摩擦前馈

```text
motion friction show
motion friction cal [tol_pct]   # job，约 26 s；需已 motion cal、motion idle、FOC READY/RUN
motion friction apply           # RAM
motion friction save            # flash（FOC OFF）
```

### 7.5 `motion show` 关键行

```text
motion: mode cal zero valid angle active calibrating samples reason
shaft/speed/phase/torque/iq/good/bad
exec: iq_acc hold zoh lim sat
position: sp vel_cmd err
travel: pos sp valid rebase
diag: now cur tgt vff gain
mit: kp kd err tq sat gsat eclamp
protect: hold regen p_allow t_mod i_lim speed_tgt
reject: sample duplicate vernier timing margin
```

---

## 8. 标定

### 8.1 `cal current`

```text
cal current
```

电流零点标定（256 帧）。要求电机停止、无故障、FOC OFF。以 job 运行。

### 8.2 `cal encoder [apply|save|show]`

```text
cal encoder            # 扫描/验证电角度零点（自由轴，约 26 s）
cal encoder apply      # 应用结果到 RAM
cal encoder save       # 写 flash FENC（FOC OFF）
cal encoder show       # runtime/params/valid 与最近结果
```

- 无参运行：FOC READY/RUN，转子**自由**（不装负载）；2 A d 轴 + 自适应 2/4 A q 轴探针。
- `apply` 后零点/方向写 RAM；`save` 需先 `apply`，且 FOC OFF。
- 零点名义值兜底见 `motor.encoder.electrical_offset_rad`；不要用 0 代替。

**电角度中止排查（USB 与终端一致）**

- `FAIL 8` 是编码器，不是 10 s 定时器。看 `cal encoder show` 的 `errors/jumps/held/issue`（本轮读错帧、拒绝跳变、强制角保持拍、退出原因；bulk 的 `u0..u3`）。issue：1 失样、2 跳变、3 序号停滞、4 超龄、5 非有限、6 密集错误；旧固件保留字为 0，不可据此认定无异常。
- 30 kHz 采样、1 kHz 整定。两拍之间已恢复的孤立错误只记数；已建立基线的强制角扫描最多保持一拍，不用旧角推进。验证不允许保持。单拍累计 ≥3 次或滚动 100 拍内 ≥4 次中止。检查双编码器 SPI、供电和采样时序，不要靠加大电流消除报错。
- `FAIL 7` 表示停稳或探针验证失败：检查轴是否自由、方向和联轴器。失败/中止后禁止保存该轮零点，排除原因后重新整定；通过后先停机再应用、保存，重新上电核对 `cal encoder show`。
- 保存齿槽表时需桥和栅极均关闭。擦写跨越多个 1 ms 故障检查周期；仅对未到告警阈值且恢复双路有效采样的间歇读错分窗，回读须匹配本次表 CRC。`0x200` 仍表示编码器读错，保存 ACK 不代表无故障。确认停机、读错不再增加后再清故障；若仍出现 `0x800`，检查 `can` 的 `wd/fired` 和实际 CAN 控制帧，勿反复清锁存。

### 8.3 `cal rl [show|apply|save|clear]`

```text
cal rl            # Rs/Ld + PI 自整定（FOC READY；需先 cal encoder）
cal rl show       # 结果、阶梯落点、retained PASS
cal rl apply      # 应用 kp/ki（FOC OFF）
cal rl save       # 写 flash FCUR
cal rl clear      # 清 FCUR 与 RAM 结果
```

### 8.4 `cal inertia [max_current_a|show|apply|save]`

```text
cal inertia            # 默认最大 2 A；多点正反扫
cal inertia <A>        # 指定最大电流
cal inertia show
cal inertia apply      # 写 motor.load_inertia_kgm2（FOC OFF）
cal inertia save       # 写 MPRM
```

要求自由轴、FOC READY/RUN；`storage: reset` 时 save 的结果下次启动会被 YAML 覆盖。

### 8.5 `cal cogging [speed_rad_s] [revs]|show|apply|save|clear`

```text
cal cogging                    # 默认多点 0.5/1.0/2.0/3.0 rad/s，约 100 s；
                               # 需自由轴、motion idle、FOC READY/RUN
cal cogging <speed_rad_s> <revs>   # 单点快速检查
cal cogging show|apply|save|clear
```

`apply` 要求 FOC OFF；`save` 写独立角表扇区；`clear` 清表并擦扇区。

---

## 9. 齿槽补偿开关

```text
cogging [show]
cogging on|off
cogging rotor on|off
cogging output on|off
cogging gain <0..2>
```

- `on/rotor on/output on` 前必须停止运动。
- 默认由 [G6618_cfg.yaml](../config/G6618_cfg.yaml) 的 `software.control.cogging.*` 决定（当前默认开启）。
- 角表有效但总开关关闭时，用 `cogging on` 打开。

---

## 10. 参数

```text
param list [motor|hardware|software]
param get <name>
param set <name> <value>
param reset [<name>|motor|hardware|software]
param save
```

### 10.1 名称与单位

- 名称空间：`motor.*`、`hardware.*`、`software.*`；`param list` 会打印值、单位和 apply 类型。
- 布尔字段用 `0/1`（YAML 里写 `true/false`）。
- 浮点直接写十进制；范围按生成器 schema，超限会拒绝。

### 10.2 apply 语义

| apply       | 含义                                        |
| :---------- | :------------------------------------------ |
| `live`    | set 立即生效（消费者实时读取）              |
| `foc_off` | set 仅 FOC OFF 接受，下一次 `foc on` 生效 |
| `reboot`  | set 只改 RAM；可持久化的域需先 `param save`，再重启加载 |

### 10.3 持久化与 storage

- `param save`：FOC OFF 且无 stop pending；先保存来源为终端的脏 PID（如有），再写 `motor` + `software` 到 Flash（MPRM/SPRM），另保存 `hardware.ntc.r25_ohm`（NT25）及硬件白名单 HWT1（`hardware.ntc.pullup_ohm`、`hardware.ntc.b_value_k`、`hardware.inverter.deadtime_comp_ns`）；其他硬件参数不保存。
- R25 是 NTC0/NTC1 共用的 25 ℃ 标称阻值，单位 Ω，不是上拉电阻。按实际器件规格设置。升级修复版固件后，旧版未保存的值需重新输入。
- 停机后执行 `param set hardware.ntc.r25_ohm <阻值Ω>` → `param save`，确认 `ntc.r25_ohm=OK`。重新上电后用 `param get hardware.ntc.r25_ohm` 和 `adc dump` 核对。
- `param reset hardware.ntc.r25_ohm` 只恢复 RAM；再执行 `param save` 才删除覆盖并跟随固件出厂值。CAN 的 PID 恢复指令和 `software.storage` 不影响 NT25 或 HWT1。单项恢复后执行 `param save` 会同时保存其他白名单项的当前 RAM 值。
- CDC `param reset`：FOC OFF；只改 RAM，**不写 flash**。重置全部或 motor 会清编码器标定标志。注意：bulk 的 `PARAM_RESET` 会立即尝试写入 motor 和 software，两者不等价。
- `software.storage` 是编译期策略：`keep` 用 flash；`reset` 忽略已存参数、SPRM/MPRM 回 YAML 并写回、清 FCUR 和用户 PID；`override` 仅 SPRM 本次用 YAML，不写回 SPRM。
- 单改某一项（例如 MIT 增益）建议 `param set` + `param save`，不要整体 `reset software`。
- 保护模型参数在 `motor.protection.*`（热降额 / 堵转 / 再生，MPRM 持久化）：
  `thermal_t_lower_c`、`thermal_t_upper_c`、`thermal_t_trip_c`、`thermal_tau_s`、
  `stall_vel_rad_s`、`stall_vel_floor_rad_s`、`stall_iq_ratio`、`stall_ms`、
  `regen_i_max_a`、`regen_vbus_start_v`、`regen_vbus_stop_v`、`regen_omega_min_rad_s`。

---

## 11. 典型流程

### 11.1 首次装机 / 换编码器

```text
foc on
cal encoder              # 自由轴，约 26 s
cal encoder apply
foc off
cal encoder save

motion cal               # FOC OFF、静止
motion apply
motion zero save

foc on
cal rl                   # Rs/Ld + PI（需 FOC READY）
foc off                  # apply/save 只允许在 OFF
cal rl apply
cal rl save
```

### 11.2 日常启动

```text
status
foc on
motion speed 60          # 60 rpm 输出
motion off
foc off
```

### 11.3 MIT 调试

```text
foc on
motion mit_here 0 10 0.5 0     # 原地、低速阻尼、轻刚度
motion show                    # 看 mit: kp/kd/err/tq/sat
motion mit_here 0 20 1.0 0     # 逐步加刚度
motion off
foc off
```

### 11.4 故障恢复

```text
fault show
foc off              # FAULT -> OFF
fault clear          # 排除故障源后再清锁存
fault show           # 确认已解除，再决定是否重新使能
```

---

## 12. 注意事项

1. **终端单位是 deg/rpm/Nm**，CAN 是 rad/rad/s；不要混用。
2. **job 运行期间输入被丢弃**，不会按键中止；等待完成或超时。
3. **flash 写入期间不要断电/拔 USB**；`param save` 等命令会短暂停顿。
4. **`foc off` / `motion off` 是阻塞软停**，最长约 3 s。
5. **`motion off` 与 `foc off` 都会走到 OFF + 关 +12V**；`motion off` 额外先撤销运动输出，
   `foc off` 直接对 FOC 发起软停。高速时两者都可能需要数秒。
6. **`motor iq/id` 需要 DIRECT 电流源**；跑过 motion 后先 `motion off`，必要时 `foc off` + `motion direct`。
7. **`COMM_TIMEOUT` / `STALL` / `THERMAL` 已加入 `fault policy/inject` 名称表**；
   `STALL` 的默认动作是 `hold`，`THERMAL` 是 `trip`。
8. **`storage: keep` 时 flash 覆盖 YAML**；改参数后必须 `param save`，否则重启回旧值。
9. **MIT 默认开启**，但需要已标定、FOC READY/RUN、位置误差 ≤90°。
10. **`adc diag` 需连续两次、间隔 <8.9 s**（32 位 cycle 回绕）。

<a id="pid2"></a>
## 统一 PID（Bulk 能力位 6 / 0x40）

终端 param set 和 motion gains / pos_gains 只能在 OFF 下调 PID，应用到 RAM；param reset 对 PID 恢复标定基线到 RAM；param save 仅提交终端来源的脏 PID，并执行原有普通参数保存。请先核实无 CAN 编辑。PID 变更不刷新运动看门狗。

Bulk 沿用 TUNE_CTRL，kind=5；独立于自整定任务。小端，长度含 op、kind。快照请求仅 2 字节，0x10 当前、0x11 已保存、0x12 基线、0x13 固件默认。成功 60 字节：status/kind/保留/保留，偏移 4 为增益 0，8 为 u32 版本，12 起依次为增益 1..8（f32），44/48/52/56 为 u32 状态、脏掩码、来源和不兼容掩码。多页读取版本和状态须一致，换板或断连后重读。

| op | 动作 | 长度 |
|---|---|---:|
| 0x20 / 0x21 | 应用 / 应用并保存 | 54 |
| 0x22 / 0x23 / 0x24 | 撤回 / 恢复基线并保存 / 保存实际值 | 18 |

写请求：op、kind 后四个 f32 整数依次为版本低 16 位、高 16 位、掩码、来源（3=USB，5=导入 YAML）。应用另附九个有限 f32，仅使用选中项。位序同 CAN：电流、速度、位置各 Kp/Ki/Kd。来源每项占 3 位，从低位起：0 固件、1 FCUR、2 CAN、3 USB、4 终端、5 导入、6 旧参数。成功返回新实际页；冲突或保存失败返回非 OK，先核对版本和保存页，禁止盲重放。

旧 PARAM_READ 仍返回实际值；旧 PARAM_WRITE 对 PID 暂存，须在约 5 s 内 PARAM_COMMIT。不要与普通项混批。新上位机使用单帧带版本写。详见[统一 PID](parameter-retention.md#统一-pid-操作)。

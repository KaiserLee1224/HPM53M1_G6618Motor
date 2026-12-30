# G6618 上位机参数：提交、掉电保持与生效时机

适用范围：带 USB 能力位 0x40（统一 PID）、NT25 和 HWT1 的固件通过 USB 参数协议导出的 125 项。下表不是对其他固件、TCP 模拟器、运动指令、整定保存或固件升级的保证。依据是代码路径和生成表核对，未逐项上板断电实测。

## 先看「掉电保持」，再看「何时使用」

| 上位机标签 | 默认 keep 下数量 | 如何理解 |
|---|---:|---|
| 可保存 | 103 | 32 项电机参数进 MPRM，59 项软件参数进 SPRM，3 项硬件参数进 HWT1，9 项用户增益进 PID2。保存数值不等于控制器立即使用。 |
| 可保存* | 1 | 仅 `hardware.ntc.r25_ohm`，独立 NT25（改回默认值会删除覆盖，后续跟随固件默认值）。旧固件只改 RAM；升级后要重新写入。 |
| 可能覆盖 | 6 | 5 项电机参数和 1 项软件参数。标定或辨识可能优先；不是断定本机存在覆盖。 |
| 仅 RAM | 4 | 只在本次上电期间有效；即使 COMMIT 返回成功也不会保存这些硬件项。 |
| 需重编 | 11 | 10 项硬件初始化/派生配置和 `software.storage`。上位机只读，导入跳过；需改构建配置并重新烧录。 |

- **PID**：停机后整批校验，按选择项提交。读取的是运行对象，而非表格草稿；保存成功要回读实际页及保存页。ACK 和保存页不是硬件断电验证。
- **普通参数**：PARAM_WRITE 改 RAM，PARAM_COMMIT 停机后保存整份 MPRM、SPRM 和独立 NT25、HWT1。不会顺带保存 PID。跨记录不是原子事务；混合导入时普通参数先提交，若 PID 失败请核对部分成功提示。模型和 PID 分批修改，确认模型并重启后再改增益。
- **启动策略**：0/keep 加载标定和匹配的用户值；1/reset 每次启动重置 MPRM、SPRM、FCUR 和用户 PID；2/override 跳过 SPRM 和用户 PID，不清用户记录。非 keep 不支持 PID 保存或持久复位。NT25、HWT1 独立。以编译固件和设备回读为准。
- **兼容性**：无能力位 0x40 的旧固件只使用旧参数路径，不显示三环快照或承诺统一保存。TCP 模拟器不能验证断电保持。
- **时机**：LIVE 为运行期参数；REBOOT 表示初始化期使用；FOC OFF 表示须停机修改，下一次使能重载，不必为此重启。USB v1 把后两者合并编码，上位机按已核对的字段还原。提交重载表示固件会尝试刷新控制器缓存，协议未回传刷新结果。仅参考、预留、拨码优先等字段不能仅靠数值保存推断控制效果。

## 硬件白名单与电机 ID

- USB 握手能力位 4（0x10）启用 HWT1：NTC 上拉电阻（1–1,000,000 Ω）、B 常数（1–100,000 K）和死区补偿（0–5,000 ns）。未声明此位的旧版按仅 RAM 显示，升级后需要重新写入。数值范围是协议边界，不是推荐设置。两个 NTC 通道共用参数。
- HWT1 按位记录相对出厂值的覆盖。单项恢复只去掉对应覆盖，不提交其他待保存硬件值。回到出厂值后跟随后续固件默认值。硬件死区 deadtime_ns 不在名单内；deadtime_comp_ns 在 FOC OFF 写入，下一次使能时重载。
- 左侧「电机 ID」读取已连接驱动板的实际运行节点号（十进制 0–15）。USB Bulk 握手能力位 5（0x20）存在时才查询只读 runtime.can.node_id；它不属于可编辑参数。无 CAN 线也可读取。未连接、TCP、旧版或查询失败显示「—」，不展示备用配置号。换板后重新连接；读取失败可点参数页「读取」重试。

## 可能读回旧值的来源

1. **FENC**：有效编码器标定可覆盖零点、方向和确认位；手改零点或方向还会清除确认位。不要用写确认位代替实际标定。
2. **FCUR**：有效电流辨识可覆盖 Rs、Ls、电流环 Kp/Ki 和带宽。
3. **用户 PID**：只存在一个生效集。控制器、USB、终端和 CAN 共享九项，来源是最近一次应用的渠道，不代表优先级。MIT 阻抗、限幅、滤波、带宽不属于九项。

## 统一 PID 操作

- 上位机「调谐参数 → 三环 PID」经 USB Bulk 读取，**不连接 CAN 总线**。对照实际、已保存、基线、固件 YAML、来源与未保存星号。主界面每约 2 s 检查版本；对话框保持打开时的版本，不在用户编辑时替换输入。发生跨通道变更，先重读再决定是否写入。
- 仅应用：修改选中项 RAM。应用并保存：应用选中值并写 PID2。保存实际值：将选中 RAM 值持久化。撤回：选中项回到保存值，不写 Flash。恢复基线：删除选中用户项并保存。复制 YAML 导出本次快照的实际值（JSON 格式也是 YAML 子集），不是待写草稿。
- 旧 YAML 缺少电流 Kd、速度 Kd、位置 Ki/Kd 时，编译默认 0；上位机导入只提交预览中可写的差异项，不把缺项当成 0。位置 Kp 沿用 pos_gain。固件 YAML 不是实时配置文件。基线 = YAML，电流 PI 有有效 FCUR 时改用其推荐值。
- keep 启动时，旧 SPRM 与默认值不同的可用增益先迁入内存（若有 FCUR，电流 PI 以标定为基线），匹配的 PID1 掩码项再覆盖。首次明确保存或恢复后写 PID2；此后只按 PID2 掩码恢复，旧 SPRM 不再参与。PID1 和 PID2 共用 64 字节日志，旧固件不理解 PID2 语义，降级前导出并另存原值。
- 机械指纹（极对数、减速比、转矩常数）不符时隔离全部用户项；电气指纹（Rs、Ls、PWM 和基线 PI）不符仅隔离电流项。隔离项不应用，保存时需覆盖或恢复所有隔离项，不能把旧值重新标成兼容。指纹不等于设备序列号。
- 显式应用电流辨识结果会替换本次电流环，完成 FCUR 保存后撤销旧电流用户项，外环保留。试调未保存或清除 FCUR 后禁止普通 PID 持久化，请完成辨识保存或重启再编辑。同一扇区回收、跨记录更新期间断电不能保证原子性，失败须重新上电核对。
- 协议见 [CAN 手册 §9](can-protocol_v0.1.1.md#can-pid) 与 [USB 终端](usb-terminal_v0.1.1.md#pid2)。

## 逐项清单

下表按 **keep + 支持 NT25、HWT1** 统计。时机列基于固件元数据并结合实际使用点修正；「—」表示没有该字段可用的在线持久化通路。

| 参数全名 | 时机 / 用途 | 记录及优先来源 | 掉电保持 |
|---|---|---|---|
| `motor.pole_pairs` | FOC OFF | MPRM | 可保存 |
| `motor.rs_ohm` | FOC OFF | MPRM / FCUR | 可能覆盖 |
| `motor.ls_h` | FOC OFF | MPRM / FCUR | 可能覆盖 |
| `motor.ke_vs_per_rad` | 仅参考 | MPRM | 可保存 |
| `motor.flux_linkage_wb` | 仅参考 | MPRM | 可保存 |
| `motor.kt_nm_per_a` | FOC OFF | MPRM | 可保存 |
| `motor.i_rated_a` | LIVE | MPRM | 可保存 |
| `motor.i_peak_10s_a` | LIVE | MPRM | 可保存 |
| `motor.i_peak_2s_a` | 仅参考 | MPRM | 可保存 |
| `motor.vbus_nom_v` | 仅参考 | MPRM | 可保存 |
| `motor.rpm_max` | 仅参考 | MPRM | 可保存 |
| `motor.inertia_kgm2` | LIVE | MPRM | 可保存 |
| `motor.load_inertia_kgm2` | LIVE | MPRM | 可保存 |
| `motor.torque_rated_nm` | 仅参考 | MPRM | 可保存 |
| `motor.torque_peak_10s_nm` | 仅参考 | MPRM | 可保存 |
| `motor.reducer_ratio` | REBOOT | MPRM | 可保存 |
| `motor.encoder.resolution_bits` | 仅参考 | MPRM | 可保存 |
| `motor.encoder.rotor_ring_teeth` | 仅参考 | MPRM | 可保存 |
| `motor.encoder.rotor_pinion_teeth` | 仅参考 | MPRM | 可保存 |
| `motor.encoder.output_pinion_teeth` | 仅参考 | MPRM | 可保存 |
| `motor.encoder.rotor_ratio` | 仅参考 | MPRM | 可保存 |
| `motor.encoder.output_ratio` | LIVE | MPRM | 可保存 |
| `motor.encoder.electrical_offset_rad` | FOC OFF | MPRM / FENC | 可能覆盖 |
| `motor.encoder.direction` | FOC OFF | MPRM / FENC | 可能覆盖 |
| `motor.encoder.electrical_offset_valid` | 标定位 | MPRM / FENC | 可能覆盖 |
| `motor.protection.thermal_t_lower_c` | LIVE | MPRM | 可保存 |
| `motor.protection.thermal_t_upper_c` | LIVE | MPRM | 可保存 |
| `motor.protection.thermal_t_trip_c` | LIVE | MPRM | 可保存 |
| `motor.protection.thermal_tau_s` | LIVE | MPRM | 可保存 |
| `motor.protection.stall_vel_rad_s` | LIVE | MPRM | 可保存 |
| `motor.protection.stall_vel_floor_rad_s` | LIVE | MPRM | 可保存 |
| `motor.protection.stall_iq_ratio` | LIVE | MPRM | 可保存 |
| `motor.protection.stall_ms` | LIVE | MPRM | 可保存 |
| `motor.protection.regen_i_max_a` | LIVE | MPRM | 可保存 |
| `motor.protection.regen_vbus_start_v` | LIVE | MPRM | 可保存 |
| `motor.protection.regen_vbus_stop_v` | LIVE | MPRM | 可保存 |
| `motor.protection.regen_omega_min_rad_s` | LIVE | MPRM | 可保存 |
| `hardware.current_sense.shunt_ohm` | 编译期 | — | 需重编 |
| `hardware.current_sense.amp_gain` | 编译期 | — | 需重编 |
| `hardware.current_sense.a_per_volt` | LIVE | — | 仅 RAM |
| `hardware.current_sense.bias_v` | 编译期 | — | 需重编 |
| `hardware.current_sense.invert` | LIVE | — | 仅 RAM |
| `hardware.vbus_sense.divider_high_ohm` | 编译期 | — | 需重编 |
| `hardware.vbus_sense.divider_low_ohm` | 编译期 | — | 需重编 |
| `hardware.vbus_sense.v_per_volt` | LIVE | — | 仅 RAM |
| `hardware.ntc.pullup_ohm` | LIVE | HWT1 | 可保存 |
| `hardware.ntc.r25_ohm` | LIVE | NT25 | 可保存* |
| `hardware.ntc.b_value_k` | LIVE | HWT1 | 可保存 |
| `hardware.ntc.max_ohm` | LIVE | — | 仅 RAM |
| `hardware.canid_dip.levels` | 编译期 | — | 需重编 |
| `hardware.adc.sample_cycle` | 编译期 | — | 需重编 |
| `hardware.adc.trigger_delay_ns` | 编译期 | — | 需重编 |
| `hardware.inverter.pwm_freq_hz` | 编译期 | — | 需重编 |
| `hardware.inverter.deadtime_ns` | 编译期 | — | 需重编 |
| `hardware.inverter.deadtime_comp_ns` | FOC OFF | HWT1 | 可保存 |
| `software.can.baudrate` | REBOOT | SPRM | 可保存 |
| `software.can.can_id` | 拨码优先 | SPRM | 可保存 |
| `software.can.rx_control_id` | 预留 | SPRM | 可保存 |
| `software.can.tx_report_id` | 预留 | SPRM | 可保存 |
| `software.fault.actions_enable` | LIVE | SPRM | 可保存 |
| `software.fault.oc_trip_a` | REBOOT | SPRM | 可保存 |
| `software.fault.vbus_ov_v` | REBOOT | SPRM | 可保存 |
| `software.fault.vbus_uv_v` | REBOOT | SPRM | 可保存 |
| `software.fault.slow_debounce` | REBOOT | SPRM | 可保存 |
| `software.fault.adc_stall_ms` | REBOOT | SPRM | 可保存 |
| `software.fault.enc_err_delta` | REBOOT | SPRM | 可保存 |
| `software.control.motion_input.vel_ramp_rate` | REBOOT | SPRM | 可保存 |
| `software.control.motion_input.torque_ramp_rate` | REBOOT | SPRM | 可保存 |
| `software.control.current_loop.kp` | FOC OFF | PID2 | 可保存 |
| `software.control.current_loop.ki` | FOC OFF | PID2 | 可保存 |
| `software.control.current_loop.kd` | FOC OFF | PID2 | 可保存 |
| `software.control.current_loop.bandwidth_rad_s` | 辨识用 | SPRM / FCUR | 可能覆盖 |
| `software.control.current_loop.decoupling_en` | LIVE | SPRM | 可保存 |
| `software.control.current_loop.output_delay_s` | REBOOT | SPRM | 可保存 |
| `software.control.speed_observer.enable` | REBOOT | SPRM | 可保存 |
| `software.control.speed_observer.bandwidth_rad_s` | REBOOT | SPRM | 可保存 |
| `software.control.speed_observer.max_speed_rad_s` | REBOOT | SPRM | 可保存 |
| `software.control.speed_loop.kp` | FOC OFF | PID2 | 可保存 |
| `software.control.speed_loop.ki` | FOC OFF | PID2 | 可保存 |
| `software.control.speed_loop.kd` | FOC OFF | PID2 | 可保存 |
| `software.control.speed_loop.friction_coulomb_nm` | 提交重载 | SPRM | 可保存 |
| `software.control.speed_loop.friction_viscous_nm_per_rad_s` | 提交重载 | SPRM | 可保存 |
| `software.control.speed_loop.friction_smoothing_rad_s` | REBOOT | SPRM | 可保存 |
| `software.control.speed_loop.velocity_lpf_coeff` | REBOOT | SPRM | 可保存 |
| `software.control.position_loop.pos_gain` | FOC OFF | PID2 | 可保存 |
| `software.control.position_loop.ki` | FOC OFF | PID2 | 可保存 |
| `software.control.position_loop.kd` | FOC OFF | PID2 | 可保存 |
| `software.control.position_loop.input_filter_bandwidth` | 提交重载 | SPRM | 可保存 |
| `software.control.position_loop.trajectory_vel_limit` | REBOOT | SPRM | 可保存 |
| `software.control.position_loop.trajectory_accel_limit` | REBOOT | SPRM | 可保存 |
| `software.control.position_loop.max_step_deg` | LIVE | SPRM | 可保存 |
| `software.control.position_loop.max_travel_deg` | LIVE | SPRM | 可保存 |
| `software.control.position_loop.travel_min_deg` | LIVE | SPRM | 可保存 |
| `software.control.position_loop.travel_max_deg` | LIVE | SPRM | 可保存 |
| `software.control.mit.enable` | LIVE | SPRM | 可保存 |
| `software.control.mit.kp_max` | LIVE | SPRM | 可保存 |
| `software.control.mit.kd_max` | LIVE | SPRM | 可保存 |
| `software.control.mit.gain_ramp_rate` | LIVE | SPRM | 可保存 |
| `software.control.mit.pos_err_max_deg` | LIVE | SPRM | 可保存 |
| `software.control.mit.t_ff_max_ratio` | LIVE | SPRM | 可保存 |
| `software.control.mit.can_format` | 预留 | SPRM | 可保存 |
| `software.control.mit.friction_ff_en` | LIVE | SPRM | 可保存 |
| `software.control.mit.inertia_ff_en` | LIVE | SPRM | 可保存 |
| `software.fault.comm_timeout_ms` | REBOOT | SPRM | 可保存 |
| `software.control.limits.i_q_max_a` | LIVE | SPRM | 可保存 |
| `software.control.limits.i_q_continuous_a` | REBOOT | SPRM | 可保存 |
| `software.control.limits.i_q_boost_time_s` | REBOOT | SPRM | 可保存 |
| `software.control.limits.i_q_boost_recover_time_s` | REBOOT | SPRM | 可保存 |
| `software.control.limits.i_q_boost_recover_ratio` | REBOOT | SPRM | 可保存 |
| `software.control.limits.duty_max` | LIVE | SPRM | 可保存 |
| `software.control.limits.i_trip_a` | LIVE | SPRM | 可保存 |
| `software.control.limits.foc_speed_max_rad_s` | LIVE | SPRM | 可保存 |
| `software.control.limits.foc_speed_limit_gain` | LIVE | SPRM | 可保存 |
| `software.control.limits.motion_iq_max_a` | REBOOT | SPRM | 可保存 |
| `software.control.limits.motion_speed_limit_rad_s` | REBOOT | SPRM | 可保存 |
| `software.control.limits.motion_speed_limit_gain` | REBOOT | SPRM | 可保存 |
| `software.motion.output_direction` | REBOOT | SPRM | 可保存 |
| `software.control.cogging.enable` | REBOOT | SPRM | 可保存 |
| `software.control.cogging.rotor_enable` | REBOOT | SPRM | 可保存 |
| `software.control.cogging.output_enable` | REBOOT | SPRM | 可保存 |
| `software.control.cogging.gain` | REBOOT | SPRM | 可保存 |
| `software.current_ff.r_en` | LIVE | SPRM | 可保存 |
| `software.current_ff.wl_en` | LIVE | SPRM | 可保存 |
| `software.current_ff.bemf_en` | LIVE | SPRM | 可保存 |
| `software.storage` | 编译期 | — | 需重编 |

## 冷启动复核

1. 在 FOC OFF、关断已结束时连接正确的板，先读取并记录固件版本、storage、原值和独立标定状态。不要为了测试改变保护限值、采样极性或编码器标定。
2. 用已核定适配该板的配置在参数页筛选，核对「仅 RAM」「需重编」「可能覆盖」。用 YAML 预览核对跳过数量，无需下发整份配置。
3. 对需要变更的项提交，记录分类和 RAM 回读值；完全断电、重新供电、重连并点「读取」，逐项比较。R25 应与实际热敏电阻匹配；旧固件需先升级，不应以 RAM 回读代替该步骤。
4. 若仍回到旧值，依次核查 storage、FENC、FCUR、PID2 版本和来源；对仅参考、预留、拨码优先项另查实际消费路径。恢复原配置后重复冷启动核对，再恢复正常运行。

代码依据：[元数据](../scripts/gen_params.py) · [USB 写入和提交](../App/Comm/usb/Src/app_usb_proto.c) · [启动顺序](../App/Logic/app_logic.c) · [MPRM](../App/Control/Src/app_motor_params.c) · [SPRM / PID 掩码](../App/Platform/Src/app_software_params.c) · [统一 PID](../App/Control/Src/app_pid.c) · [NT25 / HWT1](../App/Platform/Src/app_hardware_params.c) · [上位机策略](../Gui/app/lib/state/param_policy.dart)。

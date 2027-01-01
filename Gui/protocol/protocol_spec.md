# Gui ↔ 电机控制板 USB bulk 通讯协议规范 v1.10

本文按 `feat/host-tool@7dd24cd` 的 [协议常量](motor_proto.h)、[固件分发与编解码](../../App/Comm/usb/Src/app_usb_proto.c) 和 [USB 描述符](../../Driver/hpm_impl/drv_usb_cdc.c) 核对。命令号以宏和枚举为准，载荷、状态码和副作用以处理函数为准。

**文档修订号不等于设备上报的次版本。** `feat/usb-bulk@c98c6b6`、`main@622fc55` 的命令表到 `BOOT_INFO`（0x0E）；当前固件还支持 `STATUS_EXT`、`MOTION_EX`、`BOOT_CTRL` 和 `TUNE_CTRL`（0x0F..0x12）以及出轴零点写入。不能单凭 `CAP_CONTROL` 或 `CAP_DFU` 判断这些扩展是否存在。

- 当前实机 `PROTO_INFO` 成功载荷（含状态）：`00 01 00 0F 00 00 00 05 47 36 36 31 38`，即版本 1.0、`caps=0x0000000F`、设备名 `G6618`。§2 的 `gui-sim` 是测试向量，不是实机应答。
- 下文偏移默认从 **PAYLOAD[0]** 起算。同步响应含首字节 `status`；失败通常仅有这 1 字节。主动遥测帧无此字节，`0x8E` 的区分方法见 §10.2。

- 传输层字节序：**全部小端（little-endian）**。
- 帧版本：`MP_VERSION = 0x01`（所有下述扩展沿用）。
- 最大载荷：`MP_MAX_PAYLOAD = 512` 字节。
- 单帧最大线长：`2(SOF) + 5(hdr) + 512(payload) + 2(CRC) = 521` 字节。

---

## 1. 帧格式（Frame Format）

### 1.1 字段布局

| 偏移 | 字段 | 长度 | 类型 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| 0 | `SOF0` | 1 | u8 | 恒 `0xA5` |
| 1 | `SOF1` | 1 | u8 | 恒 `0x5A`（线序 `A5 5A`，即 `MP_SOF0` `MP_SOF1`） |
| 2 | `VER` | 1 | u8 | 恒 `0x01`（`MP_VERSION`） |
| 3 | `CMD` | 1 | u8 | 命令字；响应 = 请求 CMD `\| 0x80` |
| 4 | `SEQ` | 1 | u8 | 序号，请求/响应配对，u8 回绕（255→0） |
| 5 | `LEN` | 2 | u16 LE | `PAYLOAD` 字节数，范围 `0..512` |
| 7 | `PAYLOAD` | `LEN` | bytes | 命令体；响应首字节为 `mp_status_t` |
| 7+LEN | `CRC16` | 2 | u16 LE | CRC16-CCITT-FALSE，覆盖 `VER..PAYLOAD`（偏移 2 .. 6+LEN） |

### 1.2 SOF 与重同步

`SOF` 是 2 字节魔数，线序固定为 `A5 5A`。解析器在字节流中扫描第一个 `0xA5`，
若其后不是 `0x5A`，则丢弃该字节、从下一个字节继续扫描（每步仅前进 1 字节）。

### 1.3 CRC16-CCITT-FALSE

| 参数 | 值 |
| :--- | :--- |
| 算法 | CRC-16/CCITT-FALSE |
| 多项式 poly | `0x1021` |
| 初值 init | `0xFFFF` |
| 输入反转 refin | 否 |
| 输出反转 refout | 否 |
| 结果异或 xorout | `0x0000` |
| 校验值（`"123456789"`） | `0x29B1` |

计算范围：自 `VER`（偏移 2）起，至 `PAYLOAD` 最后一个字节（偏移 `6+LEN`）止。

参考实现（C17）：

```c
uint16_t mp_crc16(const uint8_t *data, uint16_t len)
{
    uint16_t crc = 0xFFFFu;
    for (uint16_t i = 0; i < len; ++i) {
        crc ^= (uint16_t)data[i] << 8;
        for (int b = 0; b < 8; ++b) {
            crc = (crc & 0x8000u) ? (uint16_t)((crc << 1) ^ 0x1021u) : (uint16_t)(crc << 1);
        }
    }
    return crc;
}
```

CRC 为 16-bit 无符号整数，**小端放置**：偏移 `7+LEN` 存低字节，`8+LEN` 存高字节。

### 1.4 响应规则

- 响应 `CMD = 请求 CMD | MP_RESPONSE_BIT (0x80)`。
- 响应 `PAYLOAD` 首字节恒为 `mp_status_t`，其后为对应命令的响应体。
- 响应 `SEQ` 必须与请求 `SEQ` 相同（u8 回绕）。
- 请求（`CMD < 0x80`）不含状态码；无参数命令可为空载荷。主动遥测不属于请求/响应对。

---

## 2. 金帧逐步字节注解（`test_vectors.json`）

以下 4 个金帧取自 `Gui/protocol/test_vectors.json`，逐字节注解。
金向量与契约一致（历史勘误见附录 A）。

### 2.1 `proto_info_req_seq0`

```
A5 5A  01  01  00  0000  E9 CD
```

| 偏移 | 字节 | 字段 | 值 / 含义 |
| :--- | :--- | :--- | :--- |
| 0 | `A5` | SOF0 | — |
| 1 | `5A` | SOF1 | — |
| 2 | `01` | VER | 1 |
| 3 | `01` | CMD | `MP_CMD_PROTO_INFO` |
| 4 | `00` | SEQ | 0 |
| 5–6 | `00 00` | LEN | 0（无载荷） |
| 7–8 | `E9 CD` | CRC16 | 值 `0xCDE9`（小端 `E9 CD`），覆盖 `01 01 00 00 00` |

### 2.2 `proto_info_resp_sim`

```
A5 5A  01  81  00  0F00  00 01 00 03 000000 07 67 75 69 2D 73 69 6D  CF 5D
```

| 偏移 | 字节 | 字段 | 值 / 含义 |
| :--- | :--- | :--- | :--- |
| 0 | `A5` | SOF0 | — |
| 1 | `5A` | SOF1 | — |
| 2 | `01` | VER | 1 |
| 3 | `81` | CMD | `MP_CMD_PROTO_INFO \| 0x80`（响应） |
| 4 | `00` | SEQ | 0 |
| 5–6 | `0F 00` | LEN | 15 |
| 7 | `00` | 载荷[0] | `status = MP_STATUS_OK` |
| 8 | `01` | 载荷[1] | `proto_major = 1` |
| 9 | `00` | 载荷[2] | `proto_minor = 0` |
| 10–13 | `03 00 00 00` | 载荷[3..6] | `caps = 0x00000003`（bit0\|bit1） |
| 14 | `07` | 载荷[7] | `name_len = 7` |
| 15–21 | `67 75 69 2D 73 69 6D` | 载荷[8..14] | 设备名 `"gui-sim"`（ASCII） |
| 22–23 | `CF 5D` | CRC16 | 值 `0x5DCF`（小端 `CF 5D`），覆盖 `01 81 00 0F 00` + 上述载荷 |

### 2.3 `param_read_req_motor_pole_pairs`

```
A5 5A  01  04  01  1100  10 6D6F746F722E706F6C655F7061697273  35 40
```

| 偏移 | 字节 | 字段 | 值 / 含义 |
| :--- | :--- | :--- | :--- |
| 0 | `A5` | SOF0 | — |
| 1 | `5A` | SOF1 | — |
| 2 | `01` | VER | 1 |
| 3 | `04` | CMD | `MP_CMD_PARAM_READ` |
| 4 | `01` | SEQ | 1 |
| 5–6 | `11 00` | LEN | 17 |
| 7 | `10` | 载荷[0] | `name_len = 16` |
| 8–23 | `6D 6F 74 6F 72 2E 70 6F 6C 65 5F 70 61 69 72 73` | 载荷[1..16] | ASCII `"motor.pole_pairs"` |
| 24–25 | `35 40` | CRC16 | 值 `0x4035`（小端 `35 40`），覆盖头 + 载荷 |

### 2.4 `param_read_resp_bad_param_seq1`

```
A5 5A  01  84  01  0100  02  A0 81
```

| 偏移 | 字节 | 字段 | 值 / 含义 |
| :--- | :--- | :--- | :--- |
| 0 | `A5` | SOF0 | — |
| 1 | `5A` | SOF1 | — |
| 2 | `01` | VER | 1 |
| 3 | `84` | CMD | `MP_CMD_PARAM_READ \| 0x80`（响应） |
| 4 | `01` | SEQ | 1 |
| 5–6 | `01 00` | LEN | 1 |
| 7 | `02` | 载荷[0] | `MP_STATUS_BAD_PARAM` |
| 8–9 | `A0 81` | CRC16 | 值 `0x81A0`（小端 `A0 81`），覆盖 `01 84 01 01 00 02` |

---

## 3. 命令表

`CMD` 值来自 `mp_cmd_t`。所有多字节字段小端；`f32` 为 IEEE-754 单精度小端；
`value u32` 为原始位型（按 `type` 重解释）。按名读、写及恢复的 `name_len` 必须为 1..63 字节。固件按各命令检查最短长度，部分处理函数会忽略尾部字节；发送端应严格按表组帧。

§3 列出基础命令及状态、运动扩展；启动和整定命令见 §12（`0x0E`、`0x11`、`0x12`）。

### 3.1 `MP_CMD_PROTO_INFO = 0x01`（版本协商/能力位/设备名）

**请求载荷**：空（`LEN = 0`）。

**响应载荷**：

| 序号 | 字段 | 类型 | 说明 |
| :--- | :--- | :--- | :--- |
| 0 | `status` | u8 | `mp_status_t` |
| 1 | `proto_major` | u8 | 主版本，v1 恒为 `0x01` |
| 2 | `proto_minor` | u8 | 次版本 |
| 3–6 | `caps` | u32 LE | 能力位，见 §6 |
| 7 | `name_len` | u8 | 设备名长度（≤ 32） |
| 8.. | `name` | u8[] | ASCII 设备名 |

### 3.2 `MP_CMD_PARAM_META_COUNT = 0x02`（元数据条目数）

**请求载荷**：空。

**响应载荷**：

| 序号 | 字段 | 类型 | 说明 |
| :--- | :--- | :--- | :--- |
| 0 | `status` | u8 | `mp_status_t` |
| 1–2 | `count` | u16 LE | 参数元数据条目数 |

### 3.3 `MP_CMD_PARAM_META_GET = 0x03`（按序号取元数据）

**请求载荷**：

| 序号 | 字段 | 类型 | 说明 |
| :--- | :--- | :--- | :--- |
| 0–1 | `index` | u16 LE | 元数据序号，`0..count-1` |

**响应载荷**：

| 序号 | 字段 | 类型 | 说明 |
| :--- | :--- | :--- | :--- |
| 0 | `status` | u8 | 越界返回 `MP_STATUS_RANGE_ERR` |
| 1–2 | `index` | u16 LE | 回显序号 |
| 3 | `type` | u8 | `mp_type_t` |
| 4 | `apply` | u8 | `mp_apply_t` |
| 5–8 | `min` | f32 LE | 合法下界 |
| 9–12 | `max` | f32 LE | 合法上界 |
| 13 | `name_len` | u8 | 名称长度 |
| 14.. | `name` | u8[] | ASCII 参数名 |
| +0 | `unit_len` | u8 | 单位串长度（可为 0） |
| +1.. | `unit` | u8[] | 单位字符串字节 |

固件将 F32 映射为 `MP_TYPE_F32=0`，整数（含开关）映射为 `MP_TYPE_U32=1`。只有 live 映射为 `MP_APPLY_LIVE=0`；foc_off 和 reboot 都上报 `MP_APPLY_REBOOT=1`。不能凭这个位区分二者，写入联锁仍使用固件内部元数据。

### 3.4 `MP_CMD_PARAM_READ = 0x04`（按名读参数）

**请求载荷**：

| 序号 | 字段 | 类型 | 说明 |
| :--- | :--- | :--- | :--- |
| 0 | `name_len` | u8 | 参数名长度 |
| 1.. | `name` | u8[] | ASCII 参数名 |

**响应载荷**：

| 序号 | 字段 | 类型 | 说明 |
| :--- | :--- | :--- | :--- |
| 0 | `status` | u8 | 未知名字返回 `MP_STATUS_BAD_PARAM` |
| 1 | `type` | u8 | `mp_type_t` |
| 2–5 | `value` | u32 LE | 原始位型，按 `type` 重解释 |

若 `caps & 0x20`，USB Bulk 主机可用同一条 PARAM_READ 查询 `runtime.can.node_id`（19 字节 ASCII，长度前缀 0x13）。成功示例：`00 01 0D 00 00 00`（OK，U32，实际节点 13）。值取自本机 CAN 服务初始化后的节点号（0..15），不是 `software.can.can_id` 的备用配置。无需发送或接收任何 CAN 报文。该只读键不计入元数据表，WRITE 和 RESET 均拒绝。

### 3.5 `MP_CMD_PARAM_WRITE = 0x05`（按名写参数）

**请求载荷**：

| 序号 | 字段 | 类型 | 说明 |
| :--- | :--- | :--- | :--- |
| 0 | `name_len` | u8 | 参数名长度 |
| 1.. | `name` | u8[] | ASCII 参数名 |
| +0 | `type` | u8 | `mp_type_t` |
| +1–4 | `value` | u32 LE | 原始位型 |

**响应载荷**：`status`（u8）。类型不符 `MP_STATUS_BAD_PARAM`，越界 `MP_STATUS_RANGE_ERR`。

### 3.6 `MP_CMD_PARAM_COMMIT = 0x06`（参数落盘，停机窗口联锁）

**请求载荷**：空。

**响应载荷**：`status`（u8）。FOC 非 OFF 或停机挂起返回 `LOCKED`，存储失败返回 `BUSY`。不单独检查故障锁存位，详见 §11.2。

### 3.7 `MP_CMD_STATUS_GET = 0x07`（运行状态快照）

**请求载荷**：空。

**成功响应载荷**：43 字节（`status` + 42 字节状态体）。

| 序号 | 字段 | 类型 | 说明 |
| :--- | :--- | :--- | :--- |
| 0 | `status` | u8 | `mp_status_t` |
| 1–4 | `fault_flags` | u32 LE | 实时故障位 |
| 5 | `motor_running` | u8 | READY / RUN / CALIB 为 1，其余为 0；不代表轴在转动 |
| 6 | `motor_state` | u8 | 与上一字段同值：STOP=0 / RUN=1，不是 FOC 枚举 |
| 7–10 | `freq_hz` | f32 LE | 运行时 `omega_e_rad_s / (2π)`，否则 0 |
| 11–14 | `mod_pct` | f32 LE | `voltage_utilization × 100`（%） |
| 15–18 | `i_u` | f32 LE | U 相电流 |
| 19–22 | `i_v` | f32 LE | V 相电流 |
| 23–26 | `i_w` | f32 LE | W 相电流 |
| 27–30 | `vbus` | f32 LE | 母线电压 |
| 31–34 | `ntc_temp` | f32 LE | NTC0 温度 [℃] |
| 35–38 | `enc_rotor_deg` | f32 LE | 转子角（度） |
| 39–42 | `enc_output_deg` | f32 LE | 输出轴角（度） |

### 3.8 `MP_CMD_CTRL_CMD = 0x08`（电机控制）

**请求载荷**：

| 序号 | 字段 | 类型 | 说明 |
| :--- | :--- | :--- | :--- |
| 0 | `opcode` | u8 | `mp_ctrl_opcode_t` |
| 1–4 | `value` | 4 字节 LE | 通常 f32；`SET_MODE` 取原始低字节；忽略值时也补足 4 字节 |

`opcode`：`MP_CTRL_START=0x01`、`MP_CTRL_STOP=0x02`、`MP_CTRL_SET_FREQ=0x03`、
`MP_CTRL_SET_MOD=0x04`；v1.1 增量 `MP_CTRL_SET_OUTPUT_ZERO_NOW=0x05`、
`MP_CTRL_SET_OUTPUT_ZERO_ABS=0x06`、`MP_CTRL_SET_MODE=0x07`（详见 §7）；
v1.2 增量 `MP_CTRL_SET_TORQUE=0x08`、`MP_CTRL_SET_SPEED=0x09`、
`MP_CTRL_SET_ANGLE=0x0A`（详见 §8）；`MP_CTRL_ENTER_DFU=0x0B`（§12.2）。

**响应载荷**：`status`（u8）。请求短于 5 字节返回 `BAD_PARAM`；`SET_FREQ`、`SET_MOD` 及未知控制 opcode 返回 `UNSUPPORTED`。各操作的实际联锁不同，见 §11.4。

### 3.9 `MP_CMD_FAULT_GET = 0x09`（故障与锁存）

**请求载荷**：空。

**响应载荷**：

| 序号 | 字段 | 类型 | 说明 |
| :--- | :--- | :--- | :--- |
| 0 | `status` | u8 | `mp_status_t` |
| 1–4 | `fault_flags` | u32 LE | 实时故障位 |
| 5–8 | `latched_flags` | u32 LE | 锁存故障位 |

v1.0.0：bit 10..13 分别为 OC_TRIP、COMM_TIMEOUT、STALL、THERMAL。位图是诊断信息；STALL 位单独置位不代表 HOLD 已生效，需核对实际保护策略。

### 3.10 `MP_CMD_FAULT_CLEAR = 0x0A`（清除故障锁存）

**请求载荷**：空。

**响应载荷**：`status`（u8）。直接调用 `app_fault_clear()` 复检，成功返回 `OK`，失败返回 `LOCKED`。此入口不附加 CAN `0x17N` 的 OFF 检查，也不会执行停机。

### 3.11 `MP_CMD_STREAM_SUB = 0x0B` / `MP_CMD_STREAM_UNSUB = 0x0C`

订阅请求为 `rate_hz u16 LE | batch u16 LE`，不足 4 字节返回 `BAD_PARAM`；退订为空。响应为 `status`，支持的采样率及批量见 §10。

### 3.12 `MP_CMD_PARAM_RESET = 0x0D`（v1.3：按名单/全部恢复出厂默认）
**请求载荷**：

| 序号 | 字段 | 类型 | 说明 |
| :--- | :--- | :--- | :--- |
| 0 | `count` | u8 | 名单条目数；`0` 表示恢复**全部**参数 |
| 1.. | `entries` | u8[] | `count` 组 `name_len u8 \| name`（同 §3.4 的 name 编码） |

空 `PAYLOAD`（`LEN = 0`）与 `count = 0` 等价，均为**全部参数恢复出厂**。

**响应载荷**：`status`（u8）。详情与联锁见 §9。

### 3.13 `MP_CMD_STATUS_EXT = 0x0F`（v1.7：扩展状态快照）

请求载荷为空。成功响应共 **67 字节**，前 43 字节与 §3.7 完全相同，后接 6 个 f32 LE。若上层已剥离 `status`，以下偏移均减 1。

| 偏移 | 字段 | 类型 | 说明 |
| :--- | :--- | :--- | :--- |
| 43–46 | `ntc1_temp` | f32 | NTC1 温度 [°C] |
| 47–50 | `i_d` | f32 | d 轴反馈电流 [A] |
| 51–54 | `i_q` | f32 | q 轴反馈电流 [A] |
| 55–58 | `speed_rad_s` | f32 | `foc.speed_out_rad_s` [rad/s] |
| 59–62 | `torque_nm` | f32 | `motion.torque_nm` [Nm]，不是 CAN 实测 iq 换算值 |
| 63–66 | `pos_rad` | f32 | `motion.shaft_rad`，内部单圈坐标 [rad] |

旧固件不认识 `0x0F` 时，可回退到 `STATUS_GET`。

### 3.14 `MP_CMD_MOTION_EX = 0x10`（v1.8：多圈 / 力位混控位置命令）

请求载荷：`op u8 | f32 args...`（小端）。

| op | 名称 | args |
| :--- | :--- | :--- |
| `0x01` | `MP_MOTION_POS_SINGLE` | `pos_deg` |
| `0x02` | `MP_MOTION_POS_MULTI` | `pos_deg`（连续多圈绝对坐标） |
| `0x03` | `MP_MOTION_POS_REL` | `delta_deg`（多圈相对增量） |
| `0x04` | `MP_MOTION_POS_FF` | `pos_deg \| vel_ff_rad_s \| torque_ff_nm` |
| `0x05` | `MP_MOTION_POS_LIMITED` | `pos_deg \| vel_limit_rad_s \| torque_ff_nm \| iq_limit_a` |

响应载荷：`status`。所有 op 走固件 `app_motion_*` 同一联锁：
需 FOC READY/RUN、已标定、反馈新鲜；多圈还要求连续行程基准。
单圈位置目标范围 `[0, 360]°`；多圈要求可用的梯形轨迹并检查单次、绝对及可选软行程限位。
op 1..5 的最短载荷依次为 5、5、5、13、17 字节；缺字段返回 `BAD_PARAM`，未知 op 返回 `BAD_CMD`。`POS_LIMITED` 的两个限值必须非负，0 表示不附加该限制。

---

## 4. 状态码表（`mp_status_t`）

| 值 | 名称 | 语义 |
| :--- | :--- | :--- |
| `0x00` | `MP_STATUS_OK` | 成功 |
| `0x01` | `MP_STATUS_BAD_CMD` | 未知命令字，或 MOTION_EX / BOOT_CTRL / TUNE_CTRL 的未知 op |
| `0x02` | `MP_STATUS_BAD_PARAM` | 缺必需字段、无效参数名、类型或模式不符等 |
| `0x03` | `MP_STATUS_BUSY` | 资源、存储或操作失败；不保证已经回滚 |
| `0x04` | `MP_STATUS_LOCKED` | 当前动作被拒，具体取决于命令和底层状态，不等价于有故障锁存 |
| `0x05` | `MP_STATUS_UNSUPPORTED` | 不支持的控制 opcode 或整定操作与类型组合 |
| `0x06` | `MP_STATUS_RANGE_ERR` | 数值越界（如 meta 序号越界、写入超 `[min,max]`） |

---

## 5. 传输映射（Transport Mapping）

协议帧本身是面向字节流的、无转义的自同步格式；不同物理链路只负责把字节送达。

### 5.1 USB bulk（当前固件）

应用设备 `34B7:6618`，接口 0，主机 OUT `0x02`、IN `0x82`。接口 1/2 是 [CDC 文本终端](../../docs/usb-terminal_v0.1.1.md)，不是本协议的备用端点；当前 UART 也未接入此解析器。

- 帧字节原样写入/读出，无转义、无二次封装。
- 接收端使用 §1.2 的 SOF 扫描 + §1.3 CRC 校验完成分帧。
- 分帧流程：
  1. 扫描到 `A5 5A`；
  2. 读取 5 字节头（`VER/CMD/SEQ/LEN`），校验 `VER == 0x01` 且 `LEN <= 512`；
  3. 读取 `LEN + 2` 字节（载荷 + CRC）；
   4. 版本、长度或 CRC 错误时固件复位解析状态，静默丢弃，从后续字节寻找新 SOF，不回扫已消耗的帧体。
- 同步响应按 CMD 和 SEQ 配对，同时区分主动遥测（§10.2）。

### 5.2 CAN 是独立协议

当前驱动使用 [DM 风格 CAN 控制与反馈帧](../../docs/can-protocol_v0.1.1.md)，按 ID 选模式，不对上述 USB 帧做分片或重组。

---

## 6. 版本协商与能力位

### 6.1 流程

1. 主机连接后首先发送 `MP_CMD_PROTO_INFO` 请求（空载荷）。
2. 设备返回 `proto_major` / `proto_minor` / `caps` / `name`。
3. 主机判定：
   - **`proto_major != 0x01` → 主机必须拒绝连接并报告错误**（主版本不兼容，禁止继续通讯）。
   - `proto_major == 0x01` 且 `proto_minor` 不同 → 允许连接；次版本差异视为向后兼容，
     未知的次版本特性由能力位约束，主机忽略不认识的能力位。
4. 未声明的能力不主动使用。旧端对未知命令字可返回 `BAD_CMD`，对未知控制 opcode 可返回 `UNSUPPORTED`。探测优先使用只读请求；不要用零点写入、运动或复位命令探测。

### 6.2 `caps` 位定义

| 位 | 名称 | 含义 |
| :--- | :--- | :--- |
| 0 | `CAP_PARAM_WRITE` | 支持 `MP_CMD_PARAM_WRITE` |
| 1 | `CAP_CONTROL` | 支持 `MP_CMD_CTRL_CMD` |
| 2 | `CAP_STREAM` | 一级流订阅（v1.4 起支持，见 §10） |
| 3 | `CAP_DFU` | `MP_CMD_BOOT_INFO` 与 `MP_CTRL_ENTER_DFU`（v1.6，见 §12） |
| 4 | `CAP_HARDWARE_TUNING` | 三项硬件白名单持久化 HWT1，见 §11.2 |
| 5 | `CAP_CAN_NODE_ID` | 支持 USB Bulk 只读查询 `runtime.can.node_id` |
| 6..31 | — | 保留，v1 恒 `0`；接收端忽略未知位 |

金帧 `proto_info_resp_sim` 中 `caps = 0x00000003`，即 `CAP_PARAM_WRITE | CAP_CONTROL`。

---

## 7. v1.1 增量：出轴零点与模式（`MP_CMD_CTRL_CMD` 内）

v1.1 不新增命令字、不改变帧格式与 `STATUS_GET` 布局，仅在 `MP_CMD_CTRL_CMD = 0x08`
（§3.8）内扩展 opcode。请求体恒为 `opcode u8 | value f32 LE`（5 字节）。

### 7.1 opcode 定义

| opcode | 名称 | `value` 语义 |
| :--- | :--- | :--- |
| `0x05` | `MP_CTRL_SET_OUTPUT_ZERO_NOW` | 忽略（传 0）。把当前位置的输出轴读数与 motion 坐标设为 0 |
| `0x06` | `MP_CTRL_SET_OUTPUT_ZERO_ABS` | 指定**当前位置应显示的角度**（度，按一圈折返）；例如传 90，当前位置成为 90°，不是减去 90° |
| `0x07` | `MP_CTRL_SET_MODE` | 以 f32 位型低字节承载 u8：`1`=力矩 / `2`=速度 / `3`=角度 |

要点：

- 固件先调用 `app_motion_zero_at` 更新机械坐标，再设置输出编码器软件零点并 `app_motion_save()`。这会写 flash，不是仅修改显示；不修改转子电角度零点。各步依次执行，失败不保证撤销前面的操作。
- `SET_MODE` 比较 `snap.mode` 与 `mode - 1`，不同时请求释放输出。它不写入待启动模式、不使能电机；v1.0.0 在 STALL HOLD 期间拒绝跨模式释放并返回 LOCKED；实际模式由下一条成功的运动命令决定。`STATUS_GET` 无模式回读字段。

### 7.2 状态码与联锁语义

| 场景 | 返回 `status` |
| :--- | :--- |
| 零点写入：FOC 非 OFF 或停机挂起 | `LOCKED` |
| `SET_OUTPUT_ZERO_ABS` 的 `value` 非有限（先于停机检查） | `RANGE_ERR` |
| 机械标定/方向/反馈未满足置零条件，或任一写入步骤失败 | `BUSY` |
| 零点操作全部完成 | `OK` |
| `SET_MODE` 低字节为 1/2/3，未被 HOLD 拒绝；无单独的 OFF 检查 | `OK` |
| STALL HOLD 期间跨模式切换 | `LOCKED` |
| `SET_MODE` 低字节非法 | `BAD_PARAM` |
| 未知控制 opcode | `UNSUPPORTED` |

### 7.3 帧示例

以下帧可作实现自检（CRC16-CCITT-FALSE，范围 `VER..PAYLOAD`，小端放置）。

**`SET_OUTPUT_ZERO_NOW` 请求（`SEQ=0`）**：

```
A5 5A  01  08  00  0500  05 00 00 00 00  73 FD
```

| 偏移 | 字节 | 含义 |
| :--- | :--- | :--- |
| 2 | `01` | `VER` |
| 3 | `08` | `CMD = MP_CMD_CTRL_CMD` |
| 4 | `00` | `SEQ = 0` |
| 5–6 | `05 00` | `LEN = 5` |
| 7 | `05` | `opcode = MP_CTRL_SET_OUTPUT_ZERO_NOW` |
| 8–11 | `00 00 00 00` | `value = 0.0f`（忽略） |
| 12–13 | `73 FD` | CRC16 `0xFD73` |

**成功响应（`SEQ=0`）**：`A5 5A 01 88 00 0100 00 7D 5C`（`status=OK`，CRC `0x5C7D`）。

**运行中拒绝响应（`SEQ=0`）**：`A5 5A 01 88 00 0100 04 F9 1C`（`status=LOCKED`，CRC `0x1CF9`）。

**`SET_OUTPUT_ZERO_ABS` 请求（`value=90.0`，`SEQ=1`）**：

```
A5 5A  01  08  01  0500  06 00 00 B4 42  3D EE
```

（`90.0f` 位型 `0x42B40000`，小端 `00 00 B4 42`；CRC `0xEE3D`。）

**`SET_MODE` 请求（`mode=2`，`SEQ=2`）**：

```
A5 5A  01  08  02  0500  07 02 00 00 00  3E DB
```

（f32 位型低字节 `0x02`；CRC `0xDB3E`。）

### 7.4 v1.1 兼容性与协商

- **线格式向后兼容**：未使用新 opcode 的 v1.0 流量与金向量完全不受影响
  （`test_vectors.json` 不变）。
- **旧端（固件 v1.0）收到新 opcode**：
  - 若仅按“未知 opcode”处理 → 返回 `MP_STATUS_BAD_CMD (0x01)`；
  - 若设备显式声明不支持 → 返回 `MP_STATUS_UNSUPPORTED (0x05)`。
- **主机容错约定**：v1.1 不新增 `caps` 位（仍沿用 `CAP_CONTROL`）。主机下发新 opcode
  时，须同时容忍 `BAD_CMD` 与 `UNSUPPORTED` 两种拒绝，并将两者视为“设备不支持”，
  据此降级隐藏对应 UI；不得因拒绝而断开连接或视为协议违例。
- `SET_MODE` 可能释放输出，`NOW` 会改写零点，均不可用作无副作用的探活指令。

---

## 8. v1.2 增量：力矩/转速/角度设定（`MP_CMD_CTRL_CMD` 内）

v1.2 叠加在 v1.1 之上，不新增命令字、不改变帧格式、`VER`、状态码表与 `STATUS_GET`
布局，仅在 `MP_CMD_CTRL_CMD = 0x08`（§3.8）内再扩展 3 个 opcode。请求体恒为
`opcode u8 | value f32 LE`（5 字节），与 v1.1 相同。

### 8.1 opcode 定义

| opcode | 名称 | 单位 | `value` 语义 | 越界判定 |
| :--- | :--- | :--- | :--- | :--- |
| `0x08` | `MP_CTRL_SET_TORQUE` | N·m | 力矩设定；负值允许（回馈/反转语义） | 非有限值（NaN/±Inf）→ `RANGE_ERR` |
| `0x09` | `MP_CTRL_SET_SPEED` | rpm | 转速设定；负值允许（反转） | `\|value\| > 20000` 或非有限值 → `RANGE_ERR` |
| `0x0A` | `MP_CTRL_SET_ANGLE` | ° | 单圈绝对位置 `[0, 360]`；相对位移见 §3.14 | 非有限值或运动层判定目标越界 → `RANGE_ERR` |

要点：

- 三个设定值直接调用 `app_motion_*`，不是停机缓存。`STATUS_GET` 不回显目标值；§8.4 的合成显示仅适用于模拟器。
- 速度从 rpm 转成 rad/s，角度从度转成 rad；命令是否接受还取决于运动层的增益、限幅与模式。

### 8.2 状态码与联锁语义

| 场景 | 返回 `status` |
| :--- | :--- |
| FOC READY/RUN、已标定、反馈新鲜，运动层接受目标 | `OK` |
| FOC OFF、反馈失效、未标定、模式冲突等 | `LOCKED` |
| 协议层发现非有限值或转速绝对值 > 20000 rpm | `RANGE_ERR` |
| 运动层返回 `TARGET_LIMIT` / `BAD_PARAM` | 分别为 `RANGE_ERR` / `BAD_PARAM` |
| 未知控制 opcode | `UNSUPPORTED` |

允许在运行中更新同模式目标。协议层先作数值检查，再调用运动层；`STOP` 成功只表示已接受停机请求。

### 8.3 帧示例

以下帧可作实现自检（CRC16-CCITT-FALSE，范围 `VER..PAYLOAD`，小端放置）。

**`SET_TORQUE` 请求（`value = 0.5` N·m，`SEQ=0`）**：

```
A5 5A  01  08  00  0500  08 00 00 00 3F  B5 1B
```

（`0.5f` 位型 `0x3F000000`，小端 `00 00 00 3F`；CRC `0x1BB5`。）

**`SET_SPEED` 请求（`value = 1200` rpm，`SEQ=1`）**：

```
A5 5A  01  08  01  0500  09 00 00 96 44  86 8B
```

（`1200.0f` 位型 `0x44960000`，小端 `00 00 96 44`；CRC `0x8B86`。）

**`SET_ANGLE` 请求（`value = 90.0`°，`SEQ=2`）**：

```
A5 5A  01  08  02  0500  0A 00 00 B4 42  63 AD
```

（`90.0f` 位型 `0x42B40000`，小端 `00 00 B4 42`；CRC `0xAD63`。）

**`SET_TORQUE` 负值请求（`value = −0.5` N·m，`SEQ=3`，允许）**：

```
A5 5A  01  08  03  0500  08 00 00 00 BF  48 42
```

（`−0.5f` 位型 `0xBF000000`，小端 `00 00 00 BF`；CRC `0x4248`。）

成功响应格式同 §7.3：`A5 5A 01 88 <SEQ> 0100 00 <CRC>`。状态码按 §8.2 解读。

### 8.4 sim 演示联动（演示用，非固件承诺）

sim 保存 3 个设定值并与 v1.1 `SET_MODE`（1=力矩 / 2=速度 / 3=角度）联动合成
`STATUS_GET` 演示信号（仅为上位机图表观感，不构成固件行为契约）：

- **模式 = 速度(2)**：转子角速率 = `speed_rpm / 60 × 360` °/s（换算到 tick 即
  `/1000` s/tick）；默认 `speed_rpm = 600` 时恢复既有 3.6 °/tick 观感。
- **模式 = 角度(3)**：出轴角以每 tick ≤ `3°` 的斜坡逼近 `angle_deg` 设定。
- **模式 = 力矩(1)**：三相正弦幅值 = `|torque_nm| / 1.0 × 10 A`，钳位 `±20 A`。
- **未设模式（0）**：维持既有合成（转子 3.6 °/tick、电流幅值 10 A），兼容既有测试。

### 8.5 兼容性与协商

- **线格式向后兼容**：不使用新 opcode 的 v1.0 / v1.1 流量与金向量完全不受影响
  （`test_vectors.json` 不变）。
- **旧端收到新 opcode**：按“未知 opcode”返回 `MP_STATUS_BAD_CMD (0x01)`，或显式返回
  `MP_STATUS_UNSUPPORTED (0x05)`；主机须同时容忍两者并据此降级隐藏对应 UI，不得视为
  协议违例或断连（同 §7.4）。

---

## 9. v1.3 增量：出厂默认恢复（`MP_CMD_PARAM_RESET = 0x0D`）

v1.3 叠加在 v1.2 之上，不改变帧格式、`VER`、状态码表、`STATUS_GET` 布局与金向量，
新增一个**独立命令字**（非 `CTRL_CMD` 内 opcode）`MP_CMD_PARAM_RESET = 0x0D`，
用于把指定参数恢复为**出厂默认值**。

### 9.1 请求编码

请求体采取「计数 + len-prefixed 名字」布局（name 编码与 §3.4 `encode_name` 完全一致）：

```
count u8 | [name_len u8 | name] × count
```

| 情形 | 编码 | 语义 |
| :--- | :--- | :--- |
| 全部恢复 | 空 `PAYLOAD`（`LEN = 0`）或 `count = 0` | 把**全部**参数恢复出厂默认 |
| 按名单恢复 | `count = N > 0` 后跟 `N` 组 `name` | 仅恢复名单内参数 |

`count` 与实际可解码名字组数不符（名单被截断）按 `MP_STATUS_BAD_PARAM` 拒绝。

### 9.2 语义：恢复 + 写入（持久化）

出厂默认来自编译进固件的参数表（[G6618_cfg.yaml](../../config/G6618_cfg.yaml) 经生成器转换），不是主机当前文件，也不是上次保存值。

- 全部恢复会覆盖 motor、hardware、software 三域 RAM；按名单恢复先校验所有名称，再逐项复制默认值。全部恢复或恢复电角度零点/方向会清 `electrical_offset_valid`。
- 随后按顺序写入 **motor、software 两个完整域**，包括未列在名单中的其他 RAM 改动。硬件域仅在全部恢复或名单含 `hardware.ntc.r25_ohm` 时删除 R25 覆盖；其他名单不会连带保存或删除 R25。HWT1 按名单清除对应覆盖，未选中项保留上次落盘值；全部恢复清除 HWT1。首个存储错误返回 `BUSY`；已更新的 RAM 或已成功写入的域不自动回滚。
- 此路径不调用 `PARAM_COMMIT` 的控制参数重载函数。成功不意味着所有运行期副本立即刷新；重启生效的参数仍需重启。

### 9.3 状态码与联锁

| 场景 | 返回 `status` |
| :--- | :--- |
| FOC OFF、名单合法且存储成功 | `MP_STATUS_OK (0x00)` |
| FOC 非 OFF 或停机挂起（在解析名单前判断） | `MP_STATUS_LOCKED (0x04)` |
| 名单含未知名（或名字编码截断） | `MP_STATUS_BAD_PARAM (0x02)` |
| 落盘失败 | `MP_STATUS_BUSY (0x03)` |

要点：

- `PARAM_RESET` 与 `PARAM_COMMIT` 均要求 FOC OFF 且无停机挂起。两者都没有独立的故障锁存位判断；
- **不做部分恢复**：名单中任一名字未知时整体拒绝并返回 `BAD_PARAM`，不改变任何参数；
- **仅恢复**：本命令只把参数写回出厂默认，不涉及控制/故障状态（`fault_flags`、
  `latched_flags`、`motor_running` 等不受影响）。

### 9.4 帧示例

以下帧可作实现自检（CRC16-CCITT-FALSE，范围 `VER..PAYLOAD`，小端放置）。

**全部恢复请求（空载荷，`SEQ=0`）**：

```
A5 5A  01  0D  00  0000  DB 82
```

（CRC `0x82DB`，线序 `DB 82`；覆盖 `01 0D 00 00 00`。）

**按名单恢复请求（`count=1`，`motor.pole_pairs`，`SEQ=1`）**：

```
A5 5A  01  0D  01  1200  01 10 6D6F746F722E706F6C655F7061697273  86 1C
```

（`LEN = 0x0012 = 18`；`count=0x01`、`name_len=0x10`（16 字节）+ `"motor.pole_pairs"`；
CRC `0x1C86`，线序 `86 1C`。）

**成功响应（`SEQ=0`）**：`A5 5A 01 8D 00 0100 00 2A 7F`（`status=OK`，CRC `0x7F2A`）。

**运行中拒绝响应（`SEQ=0`）**：`A5 5A 01 8D 00 0100 04 AE 3F`（`status=LOCKED`，CRC `0x3FAE`）。

### 9.5 兼容性与协商

- **线格式向后兼容**：未使用 `0x0D` 的 v1.0 / v1.1 / v1.2 流量与金向量完全不受影响
  （`test_vectors.json` 不变）。
- **旧端收到 `0x0D`**：按“未知命令字”返回 `MP_STATUS_BAD_CMD (0x01)`，或显式返回
  `MP_STATUS_UNSUPPORTED (0x05)`；主机须同时容忍两者并据此降级隐藏对应 UI，不得视为
  协议违例或断连（同 §7.4）。
- v1.3 不新增 `caps` 位。

---

## 10. v1.4 增量：遥测流（`MP_CMD_STREAM_SUB = 0x0B`）

### 10.1 订阅 / 退订

| 命令 | 请求载荷 | 响应 |
| :--- | :--- | :--- |
| `MP_CMD_STREAM_SUB = 0x0B` | `rate_hz u16 LE` + `batch u16 LE` | `status` |
| `MP_CMD_STREAM_UNSUB = 0x0C` | 空 | `status` |

- `rate_hz` 当前只支持 `1000`，其他值返回 `MP_STATUS_RANGE_ERR`；
- `batch` = 每帧样本数：`0` = 默认 7，范围 `1..7`
  （8B 头 + 7×72B = 512B = `MP_MAX_PAYLOAD` 上限）；
- 订阅成功即生效；退订后不再发送；重复订阅等价于重新开始（`sample_index` 归零）。

### 10.2 数据帧

设备主动发送，**不是**请求的响应：

| 字段 | 类型 | 说明 |
| :--- | :--- | :--- |
| `CMD` | u8 | `MP_CMD_STREAM_DATA = 0x8E` |
| `SEQ` | u8 | 本批首样本 `sample_index & 0xFF`，按批内样本数递增，不是逐帧加 1 |
| `PAYLOAD` | bytes | `mp_stream_header_t` + `count × mp_telemetry_sample_t` |

`mp_stream_header_t`（8B）：`sample_index u32 | count u16 | sample_size u8 | reserved u8`。

`mp_telemetry_sample_t` 固定 **72 字节、无 padding、全小端**，字段顺序见
`motor_proto.h`：`t_us, i_u/i_v/i_w, v_bus, ntc0/ntc1, r_ntc0/r_ntc1,
enc_rotor_deg, enc_output_deg, i_d/i_q, speed_rad_s, torque_nm, pos_rad,
fault_flags, enc_rotor_raw, enc_output_raw`。

**与启动信息应答区分**：`BOOT_INFO` 响应也是 `0x8E`（`0x0E | 0x80`）。不能只看 CMD 或 SEQ。启动信息应答匹配未决请求且 LEN 为 22（成功，旧版兼容 12）或 1（错误）；流帧须满足 `LEN = 8 + 72 × count`、`count=1..7`、`sample_size=72`，最短 80 字节。

约束：

- 采样在**设备 1kHz 回报任务**内完成，不新增 ISR 采样；
- `t_us` 为 u32 微秒，回绕约 71.6 min，主机按差值展开；
- 遥测**有损**：批次写入失败不重传，`sample_index` 仍推进，可用其判断缺样；
- 应答（请求/响应）优先于流帧；两者共用同一 IN 端点，主机 IN 请求长度必须是
  MPS(512) 的整数倍，建议 **1024**（单帧最大 9 + 512 = 521B，512 会把尾包留在端点里）。

### 10.3 caps

v1.4 起 `caps` bit2 = `CAP_STREAM` 置 1。

---

## 11. v1.5 增量：参数写 / 落盘 / 恢复与控制落地

### 11.1 参数写（`MP_CMD_PARAM_WRITE = 0x05`）

- 线格式类型必须与设备元数据一致（固件 `U8/U16/U32 → U32`、`F32 → F32`），否则 `BAD_PARAM`；
- 范围按元数据 `min/max` 校验，越界 `RANGE_ERR`；`F32` 非有限值同样 `RANGE_ERR`；
- `apply = foc_off` 且 FOC 非 OFF → `LOCKED`；
- 写 `motor.encoder.electrical_offset_rad` / `direction` 会清 `electrical_offset_valid`
  （与终端一致，仅告警）；
- **只改 RAM**；落盘用 `PARAM_COMMIT`。

### 11.2 落盘（`MP_CMD_PARAM_COMMIT = 0x06`）

- FOC 非 OFF 或停机中 → `LOCKED`；
- 按顺序持久化 motor、software、`hardware.ntc.r25_ohm`（Ω，float32，1..1,000,000）及 HWT1（能力位 4）。任一存储失败返回 `BUSY`，非原子事务；
- R25 继续使用独立记录 NT25。HWT1 仅允许 `hardware.ntc.pullup_ohm`（U32，1..1000000 Ω）、`hardware.ntc.b_value_k`（F32，1..100000 K）和 `hardware.inverter.deadtime_comp_ns`（U32，0..5000 ns，FOC OFF 写入）。两路 NTC 共用参数。其他硬件项不保存。启动时有效覆盖优先，无记录、版本或校验不符、数值无效时使用固件出厂值；保存出厂值会删除覆盖。
- 未支持 NT25 的旧固件不保存 R25；未声明 HWT1 能力的固件不保证保存新增三项。需升级驱动板固件、重新写入，断电重启后用 `PARAM_READ` 核对，不要只看写入后的 RAM 回显；
- 上述保存均成功后调用 `proto_apply_live_control_params()`，尝试重载电流环模型、速度/摩擦与位置增益；这些重载调用的返回值不进入响应。

### 11.3 恢复出厂（`MP_CMD_PARAM_RESET = 0x0D`）

- `count = 0` 或空载荷 = 恢复全部三个域；否则按名单逐项恢复；
- 先整体校验名单，任一未知名 → `BAD_PARAM`，**不做部分恢复**；
- FOC 非 OFF 或停机挂起 → `LOCKED`；
- **与终端的差异**：本命令恢复后**立即落盘**；终端 `param reset` 只改 RAM。

### 11.4 控制（`MP_CMD_CTRL_CMD = 0x08`）

| opcode | 设备行为 |
| :--- | :--- |
| `START` | `app_foc_enable()`；失败 → `LOCKED`。含约 10ms 栅极供电稳定阻塞（桥未使能） |
| `STOP` | `app_foc_request_stop()`，失败返回 `LOCKED`；正常软停异步完成 |
| `SET_MODE` | 1=力矩 / 2=速度 / 3=角度；非 HOLD 时跨模式先释放，下一设定值进入新模式 |
| `SET_TORQUE` | `app_motion_torque(Nm)` |
| `SET_SPEED` | `app_motion_speed(rpm × 2π/60)`；`\|rpm\| > 20000` → `RANGE_ERR` |
| `SET_ANGLE` | `app_motion_position(deg × π/180, 0, 0)` |
| `SET_FREQ` / `SET_MOD` | `UNSUPPORTED`（本机为 FOC 伺服，无 V/F） |
| `SET_OUTPUT_ZERO_NOW` / `_ABS` | v1.10 起支持：停机窗口写软件零点并持久化 flash |

**联锁**：运行中允许改设定；零点、启动和停机各自检查条件（§7、§8）。不要把模拟器的停机规则套用到真机。

motion 返回码映射：`BAD_PARAM → BAD_PARAM`、`TARGET_LIMIT → RANGE_ERR`、其余非零 → `LOCKED`。

`START` 的 10ms 阻塞会让 1kHz 遥测流出现一次约 10ms 空洞（一次性命令，桥此时未使能）。
`START` 在软停未完成（`s_stop_pending`）时返回 `LOCKED`，上位机应等待后重试
（探针 `--ctrl start` 自动重试 3s）。

### 11.5 caps

v1.5 起 `caps = PARAM_WRITE | CONTROL | STREAM = 0x00000007`。

---

## 12. v1.6 增量：active/backup 槽与 DFU（`BOOT_INFO` / `ENTER_DFU`）

### 12.1 `MP_CMD_BOOT_INFO = 0x0E`（active/backup 槽与启动控制状态）

**请求载荷**：空。

**成功响应载荷**（22 字节；读启动信息失败只有 1 字节 `BUSY`）：

| 序号 | 字段 | 类型 | 说明 |
| :--- | :--- | :--- | :--- |
| 0 | `status` | u8 | `MP_STATUS_OK` / `BUSY`（flash 未就绪） |
| 1 | `running_slot` | u8 | 运行槽：0=ACTIVE，1=BACKUP，`0xFF`=非槽构建 |
| 2 | `active_slot` | u8 | 启动控制记录中的 active 槽（无记录时 0） |
| 3 | `pending_slot` | u8 | 待验证槽：0/1，`0xFF`=无 |
| 4 | `attempts` | u8 | pending 已尝试启动次数（0..3） |
| 5 | `confirmed` | u8 | active 是否已被应用确认 |
| 6 | `target_slot` | u8 | 自动 DFU 目标：分槽运行时 `running_slot ^ 1`，否则 `active_slot ^ 1` |
| 7 | `target_valid` | u8 | 目标槽镜像头合法（0/1，仅头+槽号，不含 payload CRC） |
| 8..11 | `image_version` | u32 | 运行槽镜像头 `image_version`；无效/非槽构建为 0 |
| 12..15 | `slot_active_version` | u32 | ACTIVE 槽镜像版本（无效为 0） |
| 16 | `slot_active_valid` | u8 | ACTIVE 槽镜像头有效 |
| 17..20 | `slot_backup_version` | u32 | BACKUP 槽镜像版本（无效为 0） |
| 21 | `slot_backup_valid` | u8 | BACKUP 槽镜像头有效 |

**语义**：

- 主机在发起升级前读取本命令；fw351 起上位机只接收完整的 `.ota` 文件（内置文件名 `g6618_firmware.ota`），
  包内同时包含 A/B payload，主机按 DFU 目标槽自动选择。
- bootloader 在首个下载块校验镜像头和目标槽，manifest 阶段复检镜像头及 payload CRC；不匹配返回 `DFU_STATUS_ERR_FIRMWARE`。
- 旧固件对 `0x0E` 返回 `BAD_CMD`；主机应据此认为设备不支持 OTA。

### 12.2 `MP_CTRL_ENTER_DFU = 0x0B`（`MP_CMD_CTRL_CMD` 内）

- **联锁**：FOC 必须 `OFF` 且无停机挂起，否则 `LOCKED`；`value` 忽略。
- 固件尝试应答 `OK`，并启动 50 个服务周期（约 50 ms）的倒计时，再请求自动目标 DFU 并复位。**超时不等于成功**，必须核对设备是否重新枚举到 DFU。
- 复位后 bootloader 以 **PID `0x6619`** 枚举 DFU（VID `0x34B7`，序列号不变）；
  上位机读取 DFU 接口报告的目标槽，从同一份 `.ota` 提取对应的带头镜像，通过内置 DFU 写入。不要把整个容器直接发送给 Bootloader，也不要手动选择单槽 BIN。
- manifest 成功后 bootloader 记录 pending 并复位；应用在约 2000 个 1 kHz 服务周期后开始确认，失败间隔约 1 s 再试，最多 3 次。待确认镜像已尝试启动 3 次仍未确认时，下次启动走回退路径。

### 12.3 `MP_CMD_BOOT_CTRL = 0x11`（v1.9：指定启动/DFU 目标槽）

请求载荷：`op u8 | args...`。

| op | 名称 | args | 说明 |
| :--- | :--- | :--- | :--- |
| `0x01` | `SET_ACTIVE` | `slot u8` | 设置下次启动活动槽；需 FOC OFF |
| `0x02` | `ENTER_DFU_TARGET` | `target_slot u8` | 指定 DFU 目标槽并直接复位，成功路径不返回正常应答 |
| `0x03` | `REBOOT` | 空 | 直接重启应用，成功路径不返回正常应答 |

三个操作均要求 FOC OFF 且无停机挂起。缺字段返回 `BAD_PARAM`，未知 op 返回 `BAD_CMD`；槽号不是 0/1、停机条件不满足或设置活动槽失败返回 `LOCKED`。`SET_ACTIVE` 成功返回 `OK`，不自动重启。

指定 DFU 目标时，应用先检查**对侧槽**镜像头有效并将活动槽指向它，兼容旧 bootloader 的 `active ^ 1`；新 bootloader 还可读取邮箱中的目标。若检查或切槽失败，可能直接重启而未进入 DFU。主机要确认重新枚举的设备身份和模式，不能以断连作为成功依据。

### 12.4 `MP_CMD_TUNE_CTRL = 0x12`（v1.10：自整定与结果回读）

请求载荷：`op u8 | kind u8 | args...`。

- `op`：`0=STATUS`、`1=START`、`2=ABORT`、`3=APPLY`、`4=SAVE`、`5=CLEAR`、`6=APPLY_SELECTED`
- `kind`：`0=电角度`、`1=电流环 Rs/Ld/PI`、`2=负载惯量`、`3=齿槽/传动表`、`4=摩擦`

启动参数：kind 0/1 无；kind 2 `max_current_a f32`；kind 3 `speed_rad_s f32 | revs f32`；
kind 4 `tolerance f32`。

成功响应共 60 字节（所有成功操作都返回状态快照；去除统一 status 字节后 59 字节）：
`kind u8 | flags u8 | failure u8 | progress f32 | elapsed_ms u32 | f[8] f32 | u[4] u32`。
`flags`：bit0 active、bit1 done、bit2 failed、bit3 valid、bit4 applied、bit5 busy。
未使用的结果槽补 0。各列按数组下标从 0 依次排列，字段取自 `tune_fill_status`：

| kind | `f[]` | `u[]` |
| :--- | :--- | :--- |
| 0 电角度 | offset_rad, direction, quality, ratio_err, verify_max_deg, i_peak_a, probe_travel_rad, verify_mean_deg | — |
| 1 电流环 | rs_ohm, ld_h, kp, ki, bandwidth_hz, rs_residual_v, ld_residual_a | — |
| 2 惯量 | j_total_kgm2, j_load_kgm2, j_rotor_reflected_kgm2, median_j_total_kgm2, mad_j_total_kgm2, spread_ratio, torque_nm, speed_peak_rad_s | valid_runs, run_count, point_count |
| 3 齿槽 | rotor RMS/峰峰值、output RMS/峰峰值（Nm）、speed_rad_s, travel_rad, speed_cmd_rad_s | samples, point_count, point_index |
| 4 摩擦 | coulomb_nm, viscous_nm_per_rad_s, residual_rms_nm, asymmetry_nm | good_count, bad_count, hold_count |

- `CLEAR` 仅支持 1、3。`APPLY_SELECTED` 按 `f0..f7` 的 f32 LE 布局发送历史记录，0/4 读取 f0、f1，1 读取 f0..f4，2 **仅读 f1**；3 不支持。未支持的组合返回 `UNSUPPORTED`。
- 缺 op/kind 或 kind 越界返回 `BAD_PARAM`，未知 op 返回 `BAD_CMD`。参数读取器会把不完整的 f32 当作 0，发送端应补全；齿槽 revs 按 f32 传输后转为 uint16。底层返回 −2/−3 映射为 `LOCKED`，其他非零值为 `BUSY`。

### 12.5 caps

v1.6 起 `caps = PARAM_WRITE | CONTROL | STREAM | DFU = 0x0000000F`。
`CAP_DFU` 表示设备支持 `BOOT_INFO` 与 `ENTER_DFU`（不表示当前一定有可回滚的镜像）。

---

## 附录 A：金帧勘误记录（已修正）

`test_vectors.json` 的原始 hex 曾与本文 §1–§6 契约不符，已按 controller
ruling 修正，现行文件与契约一致：

1. **`proto_info_req_seq0` 的 CRC 字节序**：原为 `CD E9`（大端，转录错误），
   已改为 `E9 CD`（`0xCDE9` 的小端）。CRC 覆盖范围与值不变。
2. **`proto_info_resp_sim` 缺少响应状态字节**：原载荷 10 字节，未含
   `mp_status_t`。已补 `status = MP_STATUS_OK`（`00`）为首字节。
3. **`proto_info_resp_sim` 设备名与 sim 实现不一致**：原金帧设备名为 `"SIM"`，
   而 sim 实际发送 `"gui-sim"`。已按 sim 真实输出改为 `name_len = 7`、名称
   `67 75 69 2D 73 69 6D`，`LEN = 0x000F`，CRC 按独立实现重算为 `0x5DCF`
   （线序 `CF 5D`）；`sim_device.rs` 新增编码侧逐字符闭环测试。

修正后 4 个金帧的 CRC 均按小端放置，响应帧均以状态字节开头，与
`motor_proto.h` 及本文 §1–§6 一致；`vectors_valid.rs` 的结构校验继续成立。

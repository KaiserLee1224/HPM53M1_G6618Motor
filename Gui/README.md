# G6618Motor Gui

G6618Motor 上位机软件（产品名 **Gui**）：面向电机控制板的参数配置与状态监视工具。
本目录交付 **Rust 通讯核 + 设备模拟器**（spec 的 M0 + M1-Rust 部分），
在无硬件条件下即可跑通「握手 / 元数据 / 参数读写 / 落盘 / 联锁 / 故障」全流程；
并在此基础上交付 **A 阶段 Flutter 桌面界面**（`app/`，经 `flutter_rust_bridge` 调用通讯核）。

- 设计文档：`docs/superpowers/specs/2026-09-29-gui-host-tool-design.md`
- 实施计划：`docs/superpowers/plans/2026-09-29-gui-comm-core-and-sim.md`


## 2026-11-08 上位机界面重写（host-tool 分支）

- `app/lib/ui/host/` 下的新主机壳取代旧侧栏页面作为启动入口：
  - 顶部品牌/六视图导航/链路状态；
  - 左侧系统设备栏；
  - 运行总览、调谐、波形、参数、终端、固件六个视图；
  - 暗色工业主题 + 亮色苏联构成主义主题切换。
- 运行总览采用双编码器全圆表、参数速览、事件记录和实时波形；
  快速控制映射到真实协议的速度 / 转矩 / 位置三种运动模式。
- 连接对话框新增 **USB BULK**：
  - 自动枚举 VID:PID `34B7:6618` 的所有同款设备，按序列号下拉选择；
  - 对应 Rust `nusb` 传输实现，不依赖 COM 口号。
- **串口终端页**现在直接打开真实 USB CDC / COM 口：
  - 内置 `xterm` VT100/ANSI 仿真器，直接在终端区域键盘交互，无独立输入框；
  - 字体使用 Consolas + 微软雅黑/宋体回退，避免中文乱码；
  - 可刷新并选择任意主机串口，默认优先选择 G6618 的 USB CDC；
  - 支持 9600..921600 baud、可选择文本；快捷键按钮保留 `Ctrl+C/D/L`、清屏、复制。
- **运行总览**出轴角度下方提供出轴零点操作：当前角归零，或把当前角设为指定角度；两种操作均写入 flash。
- **调谐页**新增自整定面板：电角度、电流环 Rs/Ld/PI、负载惯量、齿槽/传动表、摩擦；支持启动、中止、FOC 使能/停止、APPLY、SAVE、CLEAR 和 300 ms 状态/结果回读。
- 自整定历史结果在当前上位机会话内缓存，按类型质量评分排序；可手动选择历史结果并 APPLY（齿槽表需当次运行后应用）。
- **固件页**改为上位机内置 `nusb` DFU 1.1 实现，不依赖系统 `dfu-util`：
  - 用户升级产物为 `g6618_firmware.ota`（归档后位于 `releases/v<版本>/firmware/`），包内同时含 A/B linked payload，主机按真实 DFU 目标槽自动选择；
  - 自动枚举 `34B7:6619` DFU 设备，并读取接口字符串中的真实目标槽 `G6618 DFU (A/B)`；
  - 「进入 DFU」可指定滚动更新目标或保留备份的原地更新目标；
  - Windows 和 Linux 文件选择器仅选择 `.ota`；写入前校验包目录、双槽版本、64B 镜像头和 CRC32；
  - 自动读取 `BOOT_INFO`，显示 A/B 槽版本、当前 active/target/版本，并与选中包做差异对比；
  - 刷写过程显示逐块百分比、block 和字节进度条；
  - 支持设置下次启动活动槽 A/B 并重启，用于在两个已安装版本之间切换。
- 状态采样优先订阅固件已有的 1 kHz `STREAM_SUB` 遥测流，获得 NTC1、Id/Iq、
  speed、torque、pos_rad；旧固件没有流时自动回退 `STATUS_GET`。
  因此驱动温度（NTC1）和真实波形不再依赖新固件 `STATUS_EXT`。
- 快速控制改为「设定」只在上位机暂存目标；「测试运行」负责 FOC 使能、模式切换和下发。
- 版本回退允许：升级包预检只校验槽位、镜像头和 CRC，不比较版本号；滚动目标始终按当前活动槽和本次烧入事件选择，烧入低版本后同样可通过 active/pending 机制启动。
  位置模式支持单圈绝对 0–360°、多圈绝对、多圈相对、力位混控（速度/转矩前馈）。
- 出轴表盘使用 motion `pos_rad` 换算后的出轴角度，不再直接使用原始输出编码器角。
- 实时波形支持 CH1 出轴 / CH2 力矩 / CH3 电流任意组合显示，含时间网格、
  通道量程标签和每通道实时读数。

台架/CI 启动辅助环境变量：

```powershell
$env:G6618_AUTOCONNECT='usb'          # 或 127.0.0.1:9000
$env:G6618_START_TAB='terminal'       # overview/tune/scope/params/terminal/dfu
$env:G6618_SERIAL_AUTOCONNECT='1'     # 终端页自动打开首个 G6618 CDC
```

## 目录结构

```text
Gui/
├── app/                 # Flutter 桌面端（入口 lib/main.dart → ui/host/HostShell）
│   ├── lib/legacy/      # 旧版 SinglePage、专属控件；仅供回归测试，保留行为
│   └── test/            # 当前与历史界面测试
├── crates/              # Rust 库、模拟器与跨包测试
│   ├── core/            # gui-core：协议、编解码、传输、会话
│   ├── frb/             # gui-frb：Dart 绑定、USB、DFU、串口
│   ├── sim/             # gui-sim：设备模拟器
│   └── tests/           # gui-tests：TCP 集成测试
├── protocol/            # 固件共享契约 motor_proto.h、协议说明、金向量
├── tools/usb-probe/     # 独立 USB 诊断工具
├── scripts/             # Windows 构建与打包
├── dist/                # 本机试包，正式归档在工程根目录 releases/
├── ref/                 # 设计参考、图标说明与设计工具
├── Cargo.toml           # 工作区入口，仍在 Gui/ 下执行 cargo 命令
└── Cargo.lock
```

## 环境要求

- **Rust**：经 rustup 安装的 stable 工具链，rustc/cargo **≥ 1.75**（workspace 使用 edition 2021
  与 trait 内 `impl Future` 返回位置类型）。
- **本机（无 MSVC link.exe）**：使用 GNU 工具链，在 `Gui/` 下设置一次覆盖即可：

  ```powershell
  rustup override set stable-x86_64-pc-windows-gnu
  ```

  仓库内不保存该设置，每个工作副本执行一次。

- **链接器遮蔽问题（重要）**：若 `w64devkit` 的 `gcc` 在 `PATH` 中，会遮蔽 rustup 自带的
  链接器（其缺少 `libgcc_eh`），导致 GNU 目标链接失败。需在**用户级**
  `%USERPROFILE%\.cargo\config.toml` 显式指定 rustup 工具链自带的链接器：

  ```toml
  [target.x86_64-pc-windows-gnu]
  linker = "<rustup 工具链>/lib/rustlib/x86_64-pc-windows-gnu/bin/self-contained/x86_64-w64-mingw32-gcc.exe"
  ```

  这是**机器本地配置**，不写入仓库（`Gui/.cargo/` 已在 `.gitignore` 中忽略）。

- **有 MSVC 的机器**：直接 `rustup default stable`（msvc）即可构建，无需上述覆盖与链接器配置。

## 容器内编译单一固件包

```bash
cd /workspace/projects/HPM53M1_G6618Motor
export HPM_SDK_BASE=/workspace/sdk/hpm_sdk
make PYTHON=python3 ota-package
```

本次构建输出（正式版另见[归档流程](../releases/README.md)）：

```text
build/output/g6618_firmware.ota
```

上位机仅接受完整 `.ota`，按 DFU 报告的目标自动选槽。不要选择 Bootloader BIN 或独立调试 ELF。

## 构建与测试

在 `Gui/` 目录下执行：

```powershell
cargo build --workspace     # 编译 crates 与独立工具
cargo test  --workspace     # 全量回归：协议金向量 / codec / session / sim / TCP 集成
```

## 真板联调（USB bulk，P1a）

固件已把 USB0 改为复合设备：interface 0 = WinUSB bulk（`0x82` IN / `0x02` OUT），
interface 1/2 = CDC 终端（COM 口）。Windows 10/11 由 WCID 自动绑定 WinUSB，无需 Zadig。

```powershell
cargo run -p usb-probe
```

探针会自检金向量，然后依次请求 `PROTO_INFO` / `PARAM_META_COUNT` / `PARAM_META_GET` /
`PARAM_READ` / `FAULT_GET`，并以 5 Hz 拉 20 次 `STATUS_GET`。全部通过时退出码为 0。
当前固件为只读子集（`caps=0`），写参数/控制命令返回 `UNSUPPORTED`。

## 运行设备模拟器

模拟器在 `127.0.0.1` 上以 TCP 提供协议服务端，Gui 通过真实 `TcpTransport` 连接，
联调路径与将来「无线适配器」链路一致：

```powershell
cargo run -p gui-sim -- --port 9000 --config ../config
```

- `--port`：监听端口，默认 `9000`；
- `--config`：参数目录，默认 `../config`（读取统一 `G6618_cfg.yaml`，与真机参数同源）。

> `PARAM_COMMIT` 会把全部参数写入**进程当前工作目录**下的 `sim_params.json`
> （从 `Gui/` 运行时即 `Gui/sim_params.json`）。

## 图形界面（Flutter / Windows）

Flutter 桌面端界面位于 `Gui/app/`，经 `flutter_rust_bridge` 调用 `gui-frb`（复用 `gui-core`
通讯核）。当前实现 **连接管理 / 参数面板 / Dashboard** 三页 + 常驻状态栏。

### 构建

在 `Gui/app/` 目录下依次执行：

```powershell
flutter pub get                              # 拉取依赖
flutter_rust_bridge_codegen generate         # 仅当 Gui/crates/frb 的 Rust API 变更后才需要
flutter build windows --release              # 生成 release 产物
```

`flutter_rust_bridge_codegen generate` 依据 `Gui/crates/frb/src/api.rs` 重新生成
`Gui/app/lib/bridge/frb/` 下的绑定；**只改 UI 时无需执行**。

### 产物

```text
Gui/app/build/windows/x64/runner/Release/g6618_gui.exe
```

实测 Release / x64：`g6618_gui.exe` **90,624 字节（约 88.5 KiB）**；同目录下还需
`flutter_windows.dll`（21,274,112 B）、`gui_frb.dll`（3,886,341 B）与 `data/`
（含 `app.so` 5,620,616 B）。**分发时须整目录拷贝，不可只拷 exe。**

### 运行

1. 先启动设备模拟器（在 `Gui/` 下）：

   ```powershell
   cargo run -p gui-sim -- --port 9000 --config ../config
   ```

2. 运行 `Release\g6618_gui.exe`，在「连接管理」页填入地址 `127.0.0.1:9000` 后连接。

### 界面功能

- **连接管理**：TCP 链路今期可用；`USB bulk` / `UART` 为 M2 禁用项（列表可见但不可选）。
- **图标定制**：Windows exe/窗口图标替换 `windows/runner/resources/app_icon.ico`；应用内品牌图形/文字、Windows 文件属性修改见 [ICON_CUSTOMIZATION.md](ref/ICON_CUSTOMIZATION.md)。
- **参数面板**：分开标注生效时机和掉电保持，可按保存类型筛选。写入需停机；提交后回读的是设备 RAM，不等于断电验证。详见 [121 项参数清单、启动覆盖规则与验证方法](../docs/parameter-retention.md)。
- **参数页 YAML 导入**：选择统一 `G6618_cfg.yaml`，逐项预览差异和保存方式，需重编的配置不下发。确认后只下发本次可写差异；设备 COMMIT 仍可能保存其他 RAM 改动。
- **Dashboard**：状态卡（母线电压 / 三相电流 / 频率 / 温度 / 编码器角度等）+ 控制
  （启动 / 停止 / 频率 / 调制）+ 联锁提示文案。

### 工具链版本（实测）

| 组件 | 版本 |
| :--- | :--- |
| Flutter | 3.47.5（stable） |
| Dart | 3.13.4 |
| VS Build Tools | 17.14.41（含 Windows 10/11 SDK，提供 `cl.exe` / `link.exe`） |
| flutter_rust_bridge（含 `_codegen`） | 2.13.0 |
| Rust | stable（`x86_64-pc-windows-gnu`，cargo 1.98.1） |

### 图形界面测试

在 `Gui/app/` 下：

```powershell
flutter test      # widget / AppState 单测
flutter analyze   # 静态检查（应无 issue）
```

## 协议契约入口

| 文件 | 作用 |
| :--- | :--- |
| `protocol/motor_proto.h` | **双端契约**：帧格式、命令字、状态码、类型/生效语义；固件将来直接 `#include`，gui-core 为其 Rust 镜像实现 |
| `protocol/protocol_spec.md` | 人读规范：字段逐字节说明、示例帧注解、传输映射、版本协商 |
| `protocol/test_vectors.json` | 金测试向量：独立 C 程序实算的 hex 帧，Rust 与固件两侧共用 |

帧格式（小端）：

```text
| SOF 0xA55A | VER(1) | CMD(1) | SEQ(1) | LEN(2) | PAYLOAD(0..512) | CRC16-CCITT-FALSE(2) |
```

## 已知限制

- **一级流（示波器）**：v1 不实现，`STREAM_SUB` / `STREAM_UNSUB` 返回 `UNSUPPORTED`（属 M3）。
- **传输链路**：当前仅 `LoopbackTransport` / `TcpTransport`；`UsbBulkTransport` / `SerialTransport`
  与真板接入属 M2，依赖固件侧协议服务端。
- **传输多态（M2 注意）**：`Transport` 使用 RPITIT（trait 内 `impl Future`），**非对象安全**，
  不能用 `Box<dyn Transport>`。M2 运行时多链路选择需以 `AnyTransport` 枚举包装或等价方案实现。
- **UI 平台**：**Windows x64 优先**（当前唯一验收平台）；Linux / macOS **未验收**（`flutter create`
  仅生成 `windows/` 平台工程，扩展需 `flutter create --platforms=linux,macos .`）；iOS / Android 移动端**未做**。
- **UI 传输链路**：连接管理页今期仅 **TCP** 可用；**USB bulk / UART 为 M2 禁用项**（依赖固件侧协议服务端）。
- **参数取值范围**：模拟器从 YAML 加载的参数元数据 `min>max`，视为**不限制**；真实范围以固件元数据为准。
- **YAML 表达式值**：带引号的字符串（构建期表达式）在模拟器中**跳过**，不入参数表；
  这与固件参数管线 `scripts/gen_params.py` 的构建期求值不同。

## 许可证

BSD-3-Clause

# HPM53M1 · G6618 Motor · 测试版

测试版本按完整提交计数生成，例：fw349 → v0.3.49，fw350 → v0.3.50。

[GitHub Actions 云端构建、下载和 Release 草稿](docs/github-actions.md)

G6618 电机控制固件（C17 / FreeRTOS）及 AliceDynamic_G6618 上位机（Flutter / Rust）。支持 FOC、速度 / 位置 / MIT 控制、CAN、USB 终端、Bulk 遥测及 A/B OTA。

- [正式发布归档](releases/README.md) · [上位机开发指南](Gui/README.md)
- [历史 v1.0.0 发布记录](docs/release-v1.0.0.md) · [台架验收清单](docs/g6618-v1.0.0-test.md)
- [CAN 协议](docs/can-protocol_v0.1.1.md) · [三环 PID 调参](docs/can-protocol_v0.1.1.md#can-pid) · [USB 终端](docs/usb-terminal_v0.1.1.md) · [上位机协议](Gui/protocol/protocol_spec.md)
- 固件工程在仓库根目录，上位机在 [Gui/](Gui/)，统一出厂参数在 [config/G6618_cfg.yaml](config/G6618_cfg.yaml)。

**上电前确认启动布局、标定与保护策略。** 出厂故障策略默认为告警模式。独立应用镜像不能作为 A/B 槽镜像使用。

## 架构概览

```
┌──────────────────────────────────────────────────────────────┐
│  App/                                                        │
│    Logic/       启动与任务（app_init / RTOS）                 │
│    Comm/        CAN / USB CDC / Bulk                         │
│    Control/     FOC / motion / fault                         │
│    Algorithm/   ★ 纯算法库：PID / PLL / 滤波 / RMS / 斜坡 /    │
│                   迟滞 / 前馈（零硬件依赖）                    │
│    Platform/    ★ 外设能力封装：ADC(PMT) / HRPWM / GPTMR /     │
│                   GPIO / CAN / WS2812 / 模拟量调理 / 蜂鸣器    │
│    Debug/       ★ RTT / ADC / HRPWM / CAN 调试与中断占用分析    │
├──────────────────────────────────────────────────────────────┤
│  Interface/      契约层：intf_* 抽象接口 + intf_default 分发    │
├──────────────────────────────────────────────────────────────┤
│  Driver/         SDK 适配层（唯一可调用 hpm_* API 的地方）      │
│    hpm_impl/     drv_clock / adc / hrpwm / gptmr / trgm / ...  │
│    IrqProfiler/  中断占用分析                                  │
│    WS2812/       WS2812 灯带驱动                               │
├──────────────────────────────────────────────────────────────┤
│  Board/          板级 BSP（时钟 / 引脚 / flash 选项）           │
└──────────────────────────────────────────────────────────────┘
```

详细分层规范见 [AGENTS.md](AGENTS.md)。

## 项目附加文档（HPM53M1_G6618Motor）

- [**CAN 电机控制协议 v0.1.1 与 PID v1**](docs/can-protocol_v0.1.1.md)
  - ID 分配 / 四类控制帧 / 反馈 ERR / 运行时行为 / 三环增益读写、保存、恢复与故障排查
- **USB 终端命令手册 v0.1.1（随时查阅）**：`docs/usb-terminal_v0.1.1.md`
  - 系统/诊断/FOC/运动/标定/参数命令、单位与前置条件、典型流程
- 编码器独立采样器 + FOC 实时域解耦（2026-09-22）
  - 设计：`docs/superpowers/specs/2026-09-22-encoder-sampler-foc-realtime-design.md`
  - 计划：`docs/superpowers/plans/2026-09-22-encoder-sampler-foc-realtime.md`
  - 交付摘要（含 Ozone 工作流 / 未决约束）：`docs/superpowers/2026-09-22-encoder-sampler-foc-realtime-summary.md`
- 宿主测试：
  - `bash scripts/tests/encoder/run.sh`（编码器快照 / SPI3 单一所有者）
  - `bash scripts/tests/foc/run.sh`（FOC 纯数学层，含 `foc_modulation_vmax`）

## 许可证

BSD-3-Clause

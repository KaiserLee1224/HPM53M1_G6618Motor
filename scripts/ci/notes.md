## G6618 / AliceDynamic v{release} · fw{image}

本版为台架测试候选，未完成带功率实机、USB/CAN 联调和 OTA 断电验收。

> **控制端必须同步升级。** MIT 前馈量程已由 ±10 调整为 ±200 N·m，旧给定可能被放大 20 倍。默认通信失联只告警，电机可能保持原目标。请使用独立急停。

### 选择下载
- Windows x64：完整解压 Windows ZIP，运行 `AliceDynamic_G6618.exe`。
- Linux x64：完整解压 Linux tar.gz，运行 `./AliceDynamic_G6618 --check` 后启动 `./AliceDynamic_G6618`。构建基线 Ubuntu 22.04，需要 GTK 3、libudev 和桌面图形环境。
- **日常升级**：已安装兼容 Bootloader 时，只选 `G6618_v{release}_fw{image}.ota`。Windows 和 Linux 包内置同一文件；上位机自动选槽，无需重刷 Bootloader。
- **空板首次安装**：用调试器将 `G6618_Bootloader_v{release}_fw{image}.bin` 烧到 `0x80000400`，复位进入 USB DFU，再用上位机写入上述 OTA。不要将 .ota 作为裸 BIN 烧录。
- **引导调试**：`G6618_Bootloader_v{release}_fw{image}.elf` 带符号和源码行号，对应同名 BIN。调试器可直接加载 ELF，二者选一，不是上位机升级包。
- **独立调试**：`G6618_HPM53M1_Standalone_Debug_v{release}_fw{image}.elf` 用于 J-Link/Ozone 直接加载（-O3，含源码行号）。**会覆盖 Bootloader，不是 OTA 运行镜像的符号文件。**
- **CAN 协议**：`G6618_CAN_Protocol_v{release}_fw{image}.md`，含 PID 事务和故障回报。
- 校验清单：SHA256SUMS.txt。升级前先停机，备份参数、标定和旧固件。

### 主要内容
- 上位机标题为 AliceDynamic，下载及启动文件保留 G6618 后缀。支持 1024×640 紧凑窗口和双编码器细针表盘。
- 连接多台设备时需手选唯一序列号；切换位置子模式后请重新确认目标与前馈。
- 三环 PID 统一管理，支持 CAN 与 USB 参数读写。
- 启动自检、最低保护策略、双 NTC 诊断、运动控制权与上位机保护统计。

[对应源码](https://github.com/KaiserLee1224/HPM53M1_G6618Motor/tree/{source}) · [CAN 协议](https://github.com/KaiserLee1224/HPM53M1_G6618Motor/blob/{source}/docs/can-protocol_v0.1.1.md) · [台架清单](https://github.com/KaiserLee1224/HPM53M1_G6618Motor/blob/{source}/docs/protection-minimal.md)

# G6618 正式发布归档

固件开发输出在 `build/output/`，Windows 临时包在 `Gui/dist/`。本目录按软件版本存放已归档的文件，`make clean` 不会清理这里。版本目录被 Git 忽略，克隆仓库不会带上产物；请另存发布备份，不要用 `git clean -xfd` 清理工程。

## 当前测试版（fw351 起）

- 在线升级：使用同次构建的单文件 `.ota`，Windows/Linux 包内也附带一份。无需手选 A/B 槽。升级完成后重新连接，核对运行版本和确认状态。
- 空板：调试器将 `G6618_Bootloader_*.bin` 写入 `0x80000400`，复位后通过 USB DFU 写入 OTA。已有兼容引导的设备不用重装。先备份参数和标定。
- 调试：`G6618_HPM53M1_Standalone_Debug_*.elf` 为独立直烧应用（-O3 + DWARF），与引导占用相同起始区，不可混刷或用作 OTA 槽符号。调试器可将 CI 的 `/src/HPM53M1_G6618Motor` 映射到本地工程。
- fw353 起另附 `G6618_Bootloader_*.elf`，含引导源码行号，可代替同名 BIN 用于调试器烧录和调试。上位机统一为 `AliceDynamic_G6618`（Windows 加 `.exe`）。GitHub 草稿直接附四个固件文件、CAN 协议 Markdown、两端上位机和校验清单。版本号对应源码提交，协议修订号见文档内部。
- 本地 `make ota-package` 导出 `build/output/bootloader.bin`、`bootloader.elf` 和 `g6618_firmware.ota`；`make artifacts` 另生成调试 ELF。原单槽目标和整片擦除的 `flash-ota` 已移除。两次定址链接仅在 build 内部进行，不再导出裸槽文件或 manifest。
- 验证下载：`python scripts/verify_host_firmware.py <文件.ota> --version <固件序号>`。

## 历史归档（保留原布局）

| 版本 | 固件 | 布局 |
| --- | --- | --- |
| v1.0.0 | fw304 | `firmware/` 存放独立应用、Bootloader、双槽镜像和升级包；`windows/` 存放 Alice Dynamic 便携包 |
| v0.1.2 | 旧开发线 | `host/firmware/` 是带 OTA 的 fw293，`foc/firmware/` 是独立固件；不可互换 |

本次迁移保留历史版本的源码快照、日志与校验记录。v1.0.0 原始发布提交为 `2c01965`，没有用目录调整后的构建覆盖它。每个版本的 `SHA256SUMS` 按版本目录相对路径列出全部归档文件（清单本身除外）。

## 归档后续版本

1. 在发布提交中统一固件、Rust 与 Flutter 软件版本；在工具链环境从同一提交运行 `make artifacts ota-package`，先完成固件和上位机验证。不要混入旧槽镜像。
2. 从项目根目录在 Windows 上运行：

```powershell
.\Gui\scripts\package_windows.ps1 -Publish -FirmwareVersion (git rev-list --count HEAD)
```

使用自定义 IMAGE_VERSION 时改传实际整数；非默认固件输出目录另传 `-FirmwareDirectory`。不传 `-Publish` 只生成试包。正式归档不接受 `-OutputDirectory`，不覆盖已有版本。脚本在 `.staging-*` 中组装并复核后再改名，仅包含固件、Windows 产物与校验清单；不会替代源码快照、台架验收或远程发布。失败时检查残留暂存目录，勿将其当作正式包。

## 复核

在版本目录中执行 `sha256sum -c SHA256SUMS`；在工程根目录执行：

```powershell
python -B scripts/verify_host_firmware.py releases/v1.0.0/firmware --version 304
python -B scripts/verify_host_firmware.py releases/v0.1.2/host/firmware --version 293
```

用户端 A/B 升级使用对应版本的 `g6618_firmware.ota`。独立应用镜像、Bootloader 与槽镜像不能替代 OTA。

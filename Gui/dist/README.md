# G6618 Host 分发包

此目录由 `Gui/scripts/package_windows.ps1` 生成，包含免安装 Windows x64 便携包和 SHA256 校验文件。

```powershell
powershell -ExecutionPolicy Bypass -File Gui/scripts/package_windows.ps1
```

包内包含 Flutter release 运行文件、MSVC 运行库、`config/G6618_cfg.yaml` 和配套 OTA 固件。

应用固件和 DFU bootloader 都带 MS OS 2.0/WCID 描述符；Windows 10 1709+ / Windows 11 会自动绑定 WinUSB，一般无需 Zadig。只有旧固件或异常驱动缓存才需要一次性驱动修复。

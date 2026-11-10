# G6618 Host 分发包

此目录由 `Gui/scripts/package_windows.ps1` 生成，包含免安装 Windows x64 便携包和 SHA256 校验文件。

```powershell
powershell -ExecutionPolicy Bypass -File Gui/scripts/package_windows.ps1
```

包内包含 Flutter release 运行文件、MSVC 运行库、`config/G6618_cfg.yaml` 和配套 OTA 固件。

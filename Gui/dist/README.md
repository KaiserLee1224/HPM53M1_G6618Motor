# AliceDynamic_G6618 · G6618 上位机分发包

此目录仅用于本地试包，不保存正式版本。正式归档请按[发布流程](../../releases/README.md)传入 `-Publish -FirmwareVersion <整数>`。

此目录由 `Gui/scripts/package_windows.ps1` 生成，包含免安装 Windows x64 便携包和 SHA256 校验文件。

```powershell
powershell -ExecutionPolicy Bypass -File Gui/scripts/package_windows.ps1
```

包内包含 Flutter release 运行文件、MSVC 运行库、`config/G6618_cfg.yaml` 和配套 OTA 固件。

打包前先用同一次 `make artifacts ota-package` 导出到工程的 `build/output/`。脚本用 Python 3.10+ 直接核对 OTA 内 A/B 槽版本、载荷 CRC 和 OTA 全包字节，任一不匹配即停止。发布时建议传入 `-FirmwareVersion <预期固件版本号>`，防止整套产物虽一致但版本过旧。可用 `-FirmwareDirectory <目录>` 指定独立固件目录（需包含 g6618_firmware.ota），避免拿到旧固件。默认输出名为 `AliceDynamic_G6618_v<软件版本>_fw<固件版本>.zip`，已有同名输出时用 `-OutputDirectory <新目录>`，不覆盖旧文件。

解压后运行 `AliceDynamic_G6618.exe`。上位机的「停止并锁定」请求设备受控停止，并锁定当前进程的运动控制；不代替硬件急停，也不能拦截独立串口或其他控制器。断线不代表已停机，解锁不会自动恢复运动。固件写入完成后，手动重连同一台设备，在固件页刷新，核对运行槽、版本和启动确认状态。

应用固件和 DFU bootloader 都带 MS OS 2.0/WCID 描述符；Windows 10 1709+ / Windows 11 会自动绑定 WinUSB，一般无需 Zadig。只有旧固件或异常驱动缓存才需要一次性驱动修复。

# 修改 G6618 GUI 图标

## 1. Windows 可执行文件 / 窗口 / 任务栏图标

替换：

```text
Gui/app/windows/runner/resources/app_icon.ico
```

要求：

- `.ico` 文件；
- 建议包含 16、24、32、48、64、128、256 多尺寸；
- 文件名保持不变，`Runner.rc` 已经引用该路径。

替换后执行：

```powershell
cd Gui/app
flutter clean
flutter pub get
flutter build windows --release
```

重新生成分发包：

```powershell
powershell -ExecutionPolicy Bypass -File Gui/scripts/package_windows.ps1
```

Windows 可能缓存旧任务栏图标。若仍显示旧图标，可重命名 `AliceDynamic_G6618.exe` 后再改回，或清理 Windows 图标缓存后重新打开。

## 2. 应用内左上角品牌图形

应用内左上角不是 ICO，而是 Dart 自绘的 `BrandEmblem`：

```text
Gui/app/lib/ui/host/host_widgets.dart
```

两处共用 `HostShell.productName`。Windows 启动窗口标题见 `Gui/app/windows/runner/main.cpp`。正式名称：

```dart
class BrandEmblem extends StatelessWidget
class BrandEmblemPainter extends CustomPainter
```

如果要换成 PNG/SVG 品牌图：

1. 把图片放到 `Gui/app/assets/`；
2. 在 `Gui/app/pubspec.yaml` 的 `flutter.assets` 中登记；
3. 将 `BrandEmblem.build` 改为 `Image.asset(..., width: size, height: size)`；
4. 重新构建。

## 3. 应用内品牌文字

窗口标题：

```text
Gui/app/lib/main.dart
```

界面左上角品牌文字：

```text
Gui/app/lib/ui/host/host_shell.dart
```

搜索：

```text
AliceDynamic_G6618
```

## 4. Windows 文件属性文字

文件名、产品名、公司名、版权信息在：

```text
Gui/app/windows/runner/Runner.rc
```

修改：

```text
FileDescription
ProductName
CompanyName
LegalCopyright
OriginalFilename
```

后重新构建。

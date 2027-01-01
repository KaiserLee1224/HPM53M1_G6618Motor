# AliceDynamic · Windows / Linux 桌面端

窗口标题固定为 `AliceDynamic`。文件名保留机型：Windows `AliceDynamic_G6618.exe`，Linux `./AliceDynamic_G6618`。启动时按可用工作区缩小窗口，最大初始尺寸 1600×1000，最小布局 1024×640（逻辑像素）。
紧凑总览把六个指标移到双表盘与快速控制下方。角度按实际遥测显示，跨零走短弧，高速直接显示采样值；指针不按转速外推，不能据此判断高速转向。多板连接时手选唯一序列号。

回归：在本目录运行 `flutter test test/host_visual_test.dart test/widget_test.dart test/host_workflow_test.dart`。生成日夜对照可用 `flutter test --dart-define=VISUAL_OUTPUT=build/screens test/host_visual_test.dart`。

应用从 `lib/main.dart` 启动。构建步骤与依赖见 [Gui 开发指南](../README.md)，图标说明见 [ref/ICON_CUSTOMIZATION.md](../ref/ICON_CUSTOMIZATION.md)。

- `lib/ui/host/`：现行 HostShell 与各视图。参数面板、通知等可复用页面组件留在 `lib/ui/`。
- `lib/state/`、`lib/theme/`、`lib/widgets/`：共享状态、主题与控件。
- `lib/legacy/ui/`、`lib/legacy/widgets/`：旧版 SinglePage 与专属控件。仅为保留历史实现及测试，主入口不依赖这里。
- `lib/bridge/frb/`：由 `flutter_rust_bridge.yaml` 指向的 [gui-frb](../crates/frb/) 生成。先修改 Rust API，再运行 `flutter_rust_bridge_codegen generate`。
- `test/`：同时覆盖现行与旧版界面。执行 `flutter test`；Windows 构建执行 `flutter build windows --release`。

正式发布使用 [归档流程](../../releases/README.md)，不要只分发 EXE。

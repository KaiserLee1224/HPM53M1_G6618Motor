# AliceDynamic_G6618 · Windows / Linux 桌面端

应用从 `lib/main.dart` 启动。构建步骤与依赖见 [Gui 开发指南](../README.md)，图标说明见 [ref/ICON_CUSTOMIZATION.md](../ref/ICON_CUSTOMIZATION.md)。

- `lib/ui/host/`：现行 HostShell 与各视图。参数面板、通知等可复用页面组件留在 `lib/ui/`。
- `lib/state/`、`lib/theme/`、`lib/widgets/`：共享状态、主题与控件。
- `lib/legacy/ui/`、`lib/legacy/widgets/`：旧版 SinglePage 与专属控件。仅为保留历史实现及测试，主入口不依赖这里。
- `lib/bridge/frb/`：由 `flutter_rust_bridge.yaml` 指向的 [gui-frb](../crates/frb/) 生成。先修改 Rust API，再运行 `flutter_rust_bridge_codegen generate`。
- `test/`：同时覆盖现行与旧版界面。执行 `flutter test`；Windows 构建执行 `flutter build windows --release`。

正式发布使用 [归档流程](../../releases/README.md)，不要只分发 EXE。

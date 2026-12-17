import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import 'bridge/frb/api.dart' as frb;
import 'bridge/frb/frb_generated.dart';
import 'state/app_state.dart';
import 'theme/gui_theme.dart';
import 'ui/host/host_shell.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await _configureWindow();
  _registerFontLicenses();
  try {
    await RustLib.init();
    // FFI smoke: resolves native symbols without needing a device, so a broken
    // bridge fails here instead of on the first user action.
    await frb.isConnected();
    runApp(const GuiApp());
  } catch (error) {
    runApp(BridgeStartupErrorApp(error: error.toString()));
  }
}

/// Hides the native title bar and shows the window once Flutter is ready.
///
/// `TitleBarStyle.hidden` only custom-draws the title area away — it does not
/// strip `WS_THICKFRAME`, so the native frame, drop shadow and edge resize stay
/// intact; `setResizable(true)` makes that explicit. The caption cluster in
/// [TopBar] replaces the hidden native buttons. A failure here (unsupported
/// platform) is non-fatal: the app still starts with its native chrome.
Future<void> _configureWindow() async {
  try {
    await windowManager.ensureInitialized();
    const windowOptions = WindowOptions(
      size: Size(1600, 1000),
      minimumSize: Size(1280, 800),
      center: true,
      title: HostShell.productName,
      titleBarStyle: TitleBarStyle.hidden,
    );
    await windowManager.waitUntilReadyToShow(windowOptions, () async {
      await windowManager.show();
      await windowManager.focus();
    });
    await windowManager.setResizable(true);
  } catch (error) {
    debugPrint('window setup skipped: $error');
  }
}

/// Registers the SIL OFL 1.1 license texts bundled with the CRT terminal font
/// stack (VT323 / Fusion Pixel 12 / Silkscreen / Share Tech Mono) so
/// `showLicensePage` can display them.
void _registerFontLicenses() {
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(const <String>[
      'VT323',
    ], await rootBundle.loadString('assets/fonts/OFL-VT323.txt'));
    yield LicenseEntryWithLineBreaks(const <String>[
      'Fusion Pixel 12',
    ], await rootBundle.loadString('assets/fonts/OFL-FusionPixel.txt'));
    yield LicenseEntryWithLineBreaks(const <String>[
      'Silkscreen',
    ], await rootBundle.loadString('assets/fonts/OFL-Silkscreen.txt'));
    yield LicenseEntryWithLineBreaks(const <String>[
      'Share Tech Mono',
    ], await rootBundle.loadString('assets/fonts/OFL-ShareTechMono.txt'));
  });
}

/// Root widget. Owns the single [AppState] instance and builds the
/// [SinglePage] (top bar + flat zones + status bar).
class GuiApp extends StatefulWidget {
  const GuiApp({super.key});

  @override
  State<GuiApp> createState() => _GuiAppState();
}

/// Minimal fallback shown when the Rust bridge cannot be initialized at
/// startup. The usual cause is a missing/blocked `gui_frb.dll`, so the raw
/// exception is surfaced alongside that hint.
class BridgeStartupErrorApp extends StatelessWidget {
  const BridgeStartupErrorApp({super.key, required this.error});

  final String error;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: HostShell.productName,
      debugShowCheckedModeBanner: false,
      theme: buildGuiTheme(),
      home: Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.error_outline, size: 48),
                const SizedBox(height: 16),
                const Text('Rust 桥接初始化失败'),
                const SizedBox(height: 8),
                const Text('请检查 gui_frb.dll 是否与可执行文件位于同一目录。'),
                const SizedBox(height: 16),
                SelectableText(error, textAlign: TextAlign.center),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _GuiAppState extends State<GuiApp> with SingleTickerProviderStateMixin {
  late final AppState _state = AppState();
  bool _light = false;
  final _frameKey = GlobalKey();
  final _themeButtonKey = GlobalKey();
  late final _reveal =
      AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 360),
      )..addStatusListener((status) {
        if (status == AnimationStatus.completed) {
          setState(() {
            _previous?.dispose();
            _previous = null;
          });
        }
      });
  ui.Image? _previous;
  Offset _origin = Offset.zero;
  Size _frameSize = Size.zero;

  Future<void> _toggleTheme() async {
    // Wait for the button's press feedback to paint before reading its layer.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    final frame = _frameKey.currentContext;
    final boundary = frame?.findRenderObject();
    final button = _themeButtonKey.currentContext?.findRenderObject();
    ui.Image? image;
    if (frame != null &&
        frame.mounted &&
        !MediaQuery.disableAnimationsOf(frame) &&
        boundary is RenderRepaintBoundary &&
        button is RenderBox &&
        boundary.hasSize &&
        button.hasSize &&
        !boundary.size.isEmpty) {
      _origin = button.localToGlobal(
        button.size.center(Offset.zero),
        ancestor: boundary,
      );
      _frameSize = boundary.size;
      // Repeated clicks start from the currently visible composite. Bound the
      // transient texture on high-DPI or ultra-wide desktops.
      final ratio = math.min(
        View.of(frame).devicePixelRatio,
        3840 / _frameSize.longestSide,
      );
      try {
        image = boundary.toImageSync(pixelRatio: ratio);
      } catch (error) {
        debugPrint('Theme capture unavailable: $error');
      }
    }
    _reveal.stop();
    _previous?.dispose();
    setState(() {
      _previous = image;
      _light = !_light;
    });
    if (image != null) _reveal.forward(from: 0);
  }

  /// Append the device name once the PROTO_INFO handshake identifies it.
  String _windowTitle = HostShell.productName;

  @override
  void initState() {
    super.initState();
    _state.addListener(_syncWindowTitle);
    // Optional launch-time connection for bench tests / CI:
    //   G6618_AUTOCONNECT=127.0.0.1:9000  or  G6618_AUTOCONNECT=usb
    final auto = Platform.environment['G6618_AUTOCONNECT'];
    if (auto != null && auto.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _state.connect(auto);
      });
    }
  }

  @override
  void dispose() {
    _reveal.dispose();
    _previous?.dispose();
    _state.removeListener(_syncWindowTitle);
    _state.dispose();
    super.dispose();
  }

  /// Pushes the state-derived title to the native window. The platform channel
  /// only exists in a real desktop window; widget tests have none, so a failed
  /// call is expected and ignored.
  void _syncWindowTitle() {
    final title = _state.connected && _state.deviceName.isNotEmpty
        ? '${HostShell.productName} · ${_state.deviceName}'
        : HostShell.productName;
    if (title == _windowTitle) return;
    _windowTitle = title;
    windowManager.setTitle(title).catchError((Object _) {});
  }

  @override
  Widget build(BuildContext context) {
    final palette = _light
        ? const GuiPalette.light()
        : const GuiPalette.silicon();
    return ListenableBuilder(
      listenable: _state,
      builder: (context, _) => MaterialApp(
        title: _windowTitle,
        debugShowCheckedModeBanner: false,
        theme: buildGuiTheme(palette: palette),
        themeAnimationDuration: Duration.zero,
        home: RepaintBoundary(
          key: _frameKey,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Container(
                key: const Key('window_frame'),
                decoration: BoxDecoration(
                  color: palette.bgVoid,
                  border: Border.all(color: palette.accent, width: 1.5),
                ),
                child: HostShell(
                  state: _state,
                  lightTheme: _light,
                  themeButtonKey: _themeButtonKey,
                  onToggleTheme: _toggleTheme,
                ),
              ),
              if (_previous case final image?)
                IgnorePointer(
                  child: RepaintBoundary(
                    child: CustomPaint(
                      key: const Key('theme-reveal'),
                      painter: _RevealPainter(
                        image,
                        _origin,
                        _frameSize,
                        _reveal,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Only the old pixels are masked. There is one live control tree throughout.
class _RevealPainter extends CustomPainter {
  _RevealPainter(this.image, this.origin, this.frameSize, this.progress)
    : super(repaint: progress);

  final ui.Image image;
  final Offset origin;
  final Size frameSize;
  final Animation<double> progress;

  @override
  void paint(Canvas canvas, Size size) {
    if (size != frameSize || progress.isCompleted) return;
    final farthest = Offset(
      math.max(origin.dx, size.width - origin.dx),
      math.max(origin.dy, size.height - origin.dy),
    ).distance;
    final radius =
        (farthest + 1) *
        const Cubic(0.28, 0.05, 0.26, 1).transform(progress.value);
    final bounds = Offset.zero & size;
    final mask = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(bounds)
      ..addOval(Rect.fromCircle(center: origin, radius: radius));
    canvas.save();
    canvas.clipPath(mask);
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      bounds,
      Paint(),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_RevealPainter old) =>
      old.image != image || old.origin != origin || old.frameSize != frameSize;
}

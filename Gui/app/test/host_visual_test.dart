import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:g6618_gui/main.dart';
import 'package:g6618_gui/ui/host/host_overview.dart';
import 'package:g6618_gui/ui/host/host_secondary_views.dart';
import 'package:g6618_gui/state/app_state.dart';
import 'package:g6618_gui/theme/gui_theme.dart';
import 'package:g6618_gui/ui/host/host_shell.dart';
import 'package:g6618_gui/ui/host/host_widgets.dart';
import 'package:g6618_gui/widgets/gui_button.dart';
import 'package:g6618_gui/widgets/window_caption.dart';

const output = String.fromEnvironment('VISUAL_OUTPUT');

Future<void> loadFonts() async {
  final root = Platform.environment['FLUTTER_ROOT'];
  final windows = Platform.environment['WINDIR'];
  // Exercise the shipped font subset rather than masking missing glyphs with the SDK.
  const releaseIcons = String.fromEnvironment('RELEASE_ICON_FONT');
  if (releaseIcons.isNotEmpty) expect(File(releaseIcons).existsSync(), isTrue);
  final fonts = {
    'VT323': 'assets/fonts/VT323-Regular.ttf',
    'Fusion Pixel 12': 'assets/fonts/FusionPixel12-zh_hans.ttf',
    'Share Tech Mono': 'assets/fonts/ShareTechMono-Regular.ttf',
    'Silkscreen': 'assets/fonts/Silkscreen-Regular.ttf',
    if (releaseIcons.isNotEmpty)
      'MaterialIcons': releaseIcons
    else if (root != null)
      'MaterialIcons':
          '$root/bin/cache/artifacts/material_fonts/materialicons-regular.otf',
    if (windows != null) 'Microsoft YaHei': '$windows/Fonts/msyh.ttc',
  };
  for (final font in fonts.entries) {
    if (!File(font.value).existsSync()) continue;
    final loader = FontLoader(font.key);
    loader.addFont(
      File(font.value).readAsBytes().then((b) => ByteData.sublistView(b)),
    );
    await loader.load();
  }
}

const tabs = ['运行总览', '调谐', '波形', '参数', '终端', '固件'];

const captionKeys = <String, Key>{
  'pin': Key('caption-pin'),
  'minimize': ValueKey(WindowCaptionButtonKind.minimize),
  'maximize': ValueKey(WindowCaptionButtonKind.maximize),
  'close': ValueKey(WindowCaptionButtonKind.close),
};

// Measure the interior, not the border. A clickable but blank key must fail.
Future<void> checkCaptionInk(WidgetTester tester) async {
  final layer =
      tester
              .renderObject<RenderRepaintBoundary>(
                find.byKey(const Key('capture')),
              )
              .debugLayer!
          as OffsetLayer;
  for (final entry in captionKeys.entries) {
    final button = find.byKey(entry.value);
    expect(
      find.descendant(of: button, matching: find.byType(Icon)),
      findsNothing,
    );
    final area = tester.getRect(button).deflate(5);
    final contrast = await tester.runAsync(() async {
      final image = await layer.toImage(area);
      final rgba = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      var low = 255, high = 0;
      for (var i = 1; i < rgba!.lengthInBytes; i += 4) {
        final green = rgba.getUint8(i);
        if (green < low) low = green;
        if (green > high) high = green;
      }
      return high - low;
    });
    expect(contrast, greaterThan(60), reason: entry.key);
  }
}

Map<String, String> controls(WidgetTester tester) {
  final result = <String, String>{};
  void record(String name, Finder finder) {
    final box = tester.getRect(finder);
    result[name] = box.toString();
  }

  for (final title in tabs) {
    record(
      title,
      find
          .ancestor(
            of: find.text(title).first,
            matching: find.byType(GestureDetector),
          )
          .first,
    );
  }
  record('stop', find.byIcon(Icons.stop_circle_outlined));
  for (final entry in captionKeys.entries) {
    record(entry.key, find.byKey(entry.value));
  }
  final buttons = find.byType(GuiButton);
  for (var i = 0; i < buttons.evaluate().length; i++) {
    record(
      '$i:${tester.widget<GuiButton>(buttons.at(i)).label}',
      buttons.at(i),
    );
  }
  return result;
}

Future<void> snapshot(WidgetTester tester, String name) async {
  if (output.isEmpty) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const Key('capture')),
  );
  final positions = controls(tester);
  await tester.runAsync(() async {
    Directory(output).createSync(recursive: true);
    final image = await boundary.toImage();
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    await File('$output/$name.png').writeAsBytes(data!.buffer.asUint8List());
    image.dispose();
    File('$output/$name.json').writeAsStringSync(jsonEncode(positions));
    if (name == 'caption-pinned' ||
        name == 'night-1280' ||
        name == 'day-1280') {
      final layer = boundary.debugLayer! as OffsetLayer;
      for (final (section, bounds) in [
        ('badge', const Rect.fromLTWH(0, 0, 245, 65)),
        ('buttons', Rect.fromLTWH(boundary.size.width - 236, 0, 236, 65)),
      ]) {
        final preview = await layer.toImage(bounds, pixelRatio: 3);
        final png = await preview.toByteData(format: ui.ImageByteFormat.png);
        preview.dispose();
        await File('$output/$name-$section.png')
            .writeAsBytes(png!.buffer.asUint8List());
      }
    }
    if (name.startsWith('encoder-')) {
      final gauges = find.byType(HostEncoderGauge);
      final bounds = tester
          .getRect(gauges.first)
          .expandToInclude(tester.getRect(gauges.last));
      final layer = boundary.debugLayer! as OffsetLayer;
      final closeup = await layer.toImage(bounds.inflate(4), pixelRatio: 2);
      final png = await closeup.toByteData(format: ui.ImageByteFormat.png);
      closeup.dispose();
      await File('$output/$name-dials.png')
          .writeAsBytes(png!.buffer.asUint8List());
    }
  });
}

const _stopped = StatusDto(
  faultFlags: 0,
  motorRunning: false,
  motorState: 0,
  freqHz: 0,
  modPct: 0,
  iU: 0,
  iV: 0,
  iW: 0,
  vbus: 0,
  ntcTemp: 0,
  encRotorDeg: 0,
  encOutputDeg: 0,
);

// Widget 首帧布局可能超过 100 ms。模拟持续遥测，陈旧样本拒绝另有状态单测。
class _StreamingState extends AppState {
  _StreamingState() : super.test(connected: true, status: _stopped);

  @override
  bool get liveStatus => connected && status != null;
}

class _TuneTestState extends AppState {
  _TuneTestState() : super.test(connected: true, status: _stopped);
  int starts = 0;
  int stops = 0;
  int polls = 0;
  @override
  bool get canStartTuning => true;

  @override
  Future<bool> ctrlStop({bool lock = false}) async {
    stops++;
    return true;
  }

  @override
  Future<TuneStatusDto?> tuneControl(
    int op,
    int kind, {
    List<double> args = const [],
  }) async {
    if (op == 1) {
      starts++;
      polls = 0;
    } else if (starts != 0 && ++polls == 1) {
      return null; // 首次回读丢失
    }
    return TuneStatusDto(
      kind: kind,
      flags: op == 1 ? 1 : 4,
      failure: op == 1 ? 0 : 8,
      progress: 0.4,
      elapsedMs: 10000,
      f0: 0,
      f1: 0,
      f2: 0,
      f3: 0,
      f4: 0,
      f5: 0,
      f6: 0,
      f7: 0,
      u0: 3,
      u1: 0,
      u2: 0,
      u3: 6,
    );
  }
}

void main() {
  setUpAll(loadFonts);
  test('整定输入不允许自动回退、不允许小数圈或 NaN，故障位可叠加', () {
    expect(tuneInputError(2, [2]), isNull);
    expect(tuneInputError(2, [2.01]), isNotNull);
    expect(tuneInputError(3, [0, 10]), isNull);
    expect(tuneInputError(3, [1, 0.5]), isNotNull);
    expect(tuneInputError(4, [double.nan]), isNotNull);
    expect(tuneFaultText(0xa00), contains('编码器读错'));
    expect(tuneFaultText(0xa00), contains('CAN 超时'));
    const status = TuneStatusDto(
      kind: 0,
      flags: 4,
      failure: 8,
      elapsedMs: 10000,
      progress: 0.41,
      f0: 0,
      f1: 0,
      f2: 0,
      f3: 0,
      f4: 0,
      f5: 0,
      f6: 0,
      f7: 0,
      u0: 7,
      u1: 1,
      u2: 0,
      u3: 6,
    );
    expect(tuneFailure(status), contains('密集错帧'));
    expect(tuneFailure(status), contains('读错 7'));
  });
  testWidgets('总览故障位清错：点击只发一次，回读后禁用', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final actions = <String>[];
    final state = _StreamingState()
      ..onCtrl = (op) async {
        actions.add(op);
      }
      ..latchedFlags = 0x200
      ..onReadFaults = () async => (0, 0);
    try {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildGuiTheme(),
          home: HostShell(
            state: state,
            lightTheme: false,
            onToggleTheme: () {},
          ),
        ),
      );
      final clear = find.byKey(const Key('overview-clear-faults'));
      expect(find.text('0x200'), findsWidgets);
      expect(state.canClearFaults, isTrue);
      await tester.tap(clear);
      await tester.pump();
      expect(actions, ['faultClear']);
      await tester.pump(const Duration(milliseconds: 180));
      expect(state.latchedFlags, 0);
      expect(state.canClearFaults, isFalse);
      await tester.pump(const Duration(seconds: 3));
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      state.dispose();
    }
  });

  testWidgets('两轮结果完全相同且均丢一次回读：每轮只停一次', (tester) async {
    tester.view.physicalSize = const Size(1280, 980);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final state = _TuneTestState();
    try {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildGuiTheme(),
          home: Scaffold(
            body: HostTunePage(state: state, onLog: (_, _) {}),
          ),
        ),
      );
      await tester.pump();
      for (var i = 1; i <= 2; i++) {
        await tester.ensureVisible(find.text('开始'));
        await tester.tap(find.text('开始'));
        await tester.pump();
        expect(find.text('RUNNING'), findsWidgets);
        await tester.pump(const Duration(milliseconds: 310));
        await tester.pump(const Duration(milliseconds: 310));
        expect(state.stops, i);
        expect(find.textContaining('密集错帧'), findsWidgets);
      }
      expect(state.starts, 2);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      state.dispose();
    }
  });

  testWidgets('USB 实际 ID 显示在左侧设备信息，ID 0 不是离线', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final state = AppState.test();
    try {
      state.onLoadMetas = () {};
      state.onConnect = (_) async => (1, 0, 0x3f, 'G6618');
      state.onParamRead = (_) async => const ParamValueDto(ty: 1, raw: 0);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildGuiTheme(),
          home: RepaintBoundary(
            key: const Key('capture'),
            child: HostShell(
              state: state,
              lightTheme: false,
              onToggleTheme: () {},
            ),
          ),
        ),
      );
      final clear = find.byKey(const Key('overview-clear-faults'));
      expect(
        find.descendant(of: clear, matching: find.text('清错')),
        findsOneWidget,
      );
      final row = find.byKey(const Key('can-node-id'));
      expect(
        find.descendant(of: row, matching: find.text('—')),
        findsOneWidget,
      );
      await state.connect('usb:demo');
      await tester.pump();
      expect(
        find.descendant(of: row, matching: find.text('0')),
        findsOneWidget,
      );
      expect(tester.getTopRight(row).dx, lessThan(200));
      await snapshot(tester, 'usb-id-zero');
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      state.dispose();
    }
  });

  test('wave ranges and phase RMS use measured samples only', () {
    expect(waveRange(1, [double.nan, -128.3, 5]), 129);
    const sample = StatusDto(
      faultFlags: 0,
      motorRunning: false,
      motorState: 0,
      freqHz: 0,
      modPct: 0,
      iU: -1,
      iV: 2,
      iW: -4,
      vbus: 24,
      ntcTemp: 25,
      encRotorDeg: 0,
      encOutputDeg: 0,
    );
    final state = AppState.test(history: [sample, sample]);
    expect(phaseWindowRms(state.chartHistory), [1, 2, 4]);
    state.chartHistory.clear();
    expect(phaseWindowRms(state.chartHistory), isNull);
    state.dispose();
  });
  testWidgets(
    'desktop caption actions track native state and title double-click',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.reset);
      const channel = MethodChannel('window_manager');
      final messenger = tester.binding.defaultBinaryMessenger;
      var pinned = false, maximized = false;
      final actions = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'isMaximized') return maximized;
        if (call.method == 'isAlwaysOnTop') return pinned;
        actions.add(call.method);
        switch (call.method) {
          case 'setAlwaysOnTop':
            pinned = call.arguments['isAlwaysOnTop'] as bool;
          case 'maximize':
            maximized = true;
          case 'unmaximize':
            maximized = false;
        }
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(
        const RepaintBoundary(key: Key('capture'), child: GuiApp()),
      );
      await tester.pump();
      Future<void> press(String tooltip) async {
        await tester.tap(find.byTooltip(tooltip));
        await tester.pump();
        await tester.pump();
      }

      await press('窗口置顶');
      expect(pinned, isTrue);
      expect(find.byTooltip('取消置顶'), findsOneWidget);
      await press('最大化');
      await tester.pump(const Duration(milliseconds: 400));
      await checkCaptionInk(tester);
      expect(maximized, isTrue);
      expect(find.byTooltip('还原窗口'), findsOneWidget);
      await snapshot(tester, 'caption-pinned');
      await press('还原窗口');
      expect(maximized, isFalse);
      expect(pinned, isTrue);
      await press('取消置顶');
      expect(pinned, isFalse);

      const title = Offset(104, 30);
      await tester.tapAt(title);
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tapAt(title);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      expect(maximized, isTrue);
      // An OS restore arrives independently of the Flutter button.
      maximized = false;
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(
          const MethodCall('onEvent', {'eventName': 'unmaximize'}),
        ),
        (_) {},
      );
      await tester.pump();
      expect(find.byTooltip('最大化'), findsOneWidget);
      await press('最小化');
      await press('关闭');
      expect(actions, [
        'setAlwaysOnTop',
        'maximize',
        'unmaximize',
        'setAlwaysOnTop',
        'maximize',
        'minimize',
        'close',
      ]);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'restarting the reveal preserves the current page and releases the mask',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const GuiApp());
      await tester.pump();
      await tester.tap(find.text('波形').first);
      await tester.pump();
      final page = tester.state(find.byType(HostShell));
      for (final icon in [Icons.light_mode, Icons.dark_mode]) {
        await tester.tap(find.byIcon(icon));
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 90));
        expect(find.byKey(const Key('theme-reveal')), findsOneWidget);
        expect(tester.state(find.byType(HostShell)), same(page));
        expect(find.byType(HostScopePage), findsOneWidget);
      }
      await tester.pump(const Duration(milliseconds: 380));
      expect(find.byKey(const Key('theme-reveal')), findsNothing);
      expect(find.byIcon(Icons.light_mode), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('reduced motion bypasses the theme mask', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.reset);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pumpWidget(const GuiApp());
    await tester.pump();
    await tester.tap(find.byIcon(Icons.light_mode));
    await tester.pump();
    await tester.pump();
    expect(find.byIcon(Icons.dark_mode), findsOneWidget);
    expect(find.byKey(const Key('theme-reveal')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('USB enumeration does not silently switch to another motor', () {
    expect(selectUsbSerial(['A', 'B'], null), isNull);
    expect(selectUsbSerial(['A', 'B'], 'B'), 'B');
    expect(selectUsbSerial(['B'], 'A'), isNull);
    expect(selectUsbSerial(['A', 'A'], 'A'), isNull);
    expect(selectUsbSerial(['A'], null), 'A');
    expect(selectUsbSerial(['', 'A'], ''), isNull);
  });

  test('primary work area bounds startup and minimum logical dimensions', () {
    expect(hostWindowSize(const Size(1920, 1080)), const Size(1600, 1000));
    expect(hostWindowSize(const Size(1024, 600)), const Size(1024, 600));
    expect(
      hostWindowSize(const Size(1280, 800), minimum: true),
      const Size(1024, 640),
    );
  });

  testWidgets('encoder follows the short arc and stops on stale samples', (
    tester,
  ) async {
    Future<void> sample(double angle, {bool valid = true}) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildGuiTheme(),
          home: Scaffold(
            body: HostEncoderGauge(
              title: '转子',
              latin: 'ROTOR',
              angleDeg: angle,
              hasAngle: valid,
              hasSpeed: valid,
              rpm: 3,
              maxRpm: 3300,
              color: Colors.cyan,
              rangeLabel: '0–3300',
              direction: 'FWD',
            ),
          ),
        ),
      );
    }

    EncoderGaugePainter painter() =>
        tester
                .widget<CustomPaint>(
                  find.byWidgetPredicate(
                    (w) => w is CustomPaint && w.painter is EncoderGaugePainter,
                  ),
                )
                .painter!
            as EncoderGaugePainter;
    await sample(359);
    await sample(1);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
    expect(painter().visualAngle.value, inInclusiveRange(359, 361));
    await tester.pump(const Duration(milliseconds: 80));
    expect(painter().visualAngle.value % 360, closeTo(1, 0.001));
    await sample(double.nan, valid: false);
    expect(painter().hasAngle, isFalse);
    await sample(359.99);
    expect(find.text('0.0'), findsOneWidget);
    expect(painter().visualAngle.value, closeTo(359.99, 0.001));
  });

  testWidgets(
    'resize keeps target; position mode changes clear target and feedforward',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1600, 1000);
      addTearDown(tester.view.reset);
      final state = _StreamingState()..ctrlMode = 3;
      addTearDown(state.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildGuiTheme(),
          home: HostShell(
            state: state,
            lightTheme: false,
            onToggleTheme: () {},
          ),
        ),
      );
      await tester.pump();
      final fields = find.descendant(
        of: find.byType(HostQuickControl),
        matching: find.byType(TextField),
      );
      String text(Finder f) => tester.widget<TextField>(f).controller!.text;
      await tester.enterText(fields.last, '125.0');
      for (final size in const [
        Size(1280, 800),
        Size(1270, 720),
        Size(1230, 720),
        Size(1152, 720),
        Size(1024, 640),
        Size(1024, 592),
      ]) {
        tester.view.physicalSize = size;
        await tester.pump();
        expect(text(fields.last), '125.0');
        expect(
          find.byIcon(Icons.stop_circle_outlined).hitTestable(),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('overview-clear-faults')).hitTestable(),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull, reason: '$size');
      }
      // Focus scroll and resize can briefly absorb the first pointer event.
      Future<void> choose(String label) async {
        await tester.pump(const Duration(milliseconds: 450));
        await tester.ensureVisible(find.text(label));
        await tester.pump();
        expect(find.text(label).hitTestable(), findsOneWidget);
        await tester.tap(find.text(label));
      }

      await choose('多圈相对');
      await tester.pump();
      expect(text(fields.last), '0.0');
      await choose('力位混控');
      await tester.pump();
      expect(fields, findsNWidgets(3));
      await tester.enterText(fields.first, '2.0');
      await choose('单圈');
      await tester.pump();
      await choose('力位混控');
      await tester.pump();
      expect(text(fields.first), '0.0');
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final width in [1600, 1280, 1024]) {
    testWidgets('host day/night retains controls at $width', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width.toDouble(), width * 0.625);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        const RepaintBoundary(key: Key('capture'), child: GuiApp()),
      );
      await tester.pump();
      final original = controls(tester);
      var rightEdge = tester.getRect(find.text('固件').first).right;
      for (final finder in [
        find.byIcon(Icons.stop_circle_outlined),
        find.byIcon(Icons.light_mode),
        for (final key in captionKeys.values) find.byKey(key),
      ]) {
        final button = finder.hitTestable();
        expect(button, findsOneWidget);
        final rect = tester.getRect(button);
        expect(rect.left, greaterThan(rightEdge));
        rightEdge = rect.right;
      }
      final motor = find.byKey(const ValueKey('hardware-motor'));
      final pcb = find.byKey(const ValueKey('hardware-pcb'));
      expect(pcb, findsNothing);
      final motorBox = tester.getRect(motor);
      expect(motorBox.width, greaterThan(width < 1280 ? 32 : 150));
      expect(
        motorBox.center.dx,
        closeTo(
          tester.getCenter(find.widgetWithText(GuiButton, '连接设备').first).dx,
          1,
        ),
      );
      expect(find.byType(HostEncoderGauge), findsNWidgets(2));
      final host = find.byType(HostPanel).first;
      final night = GuiPalette.of(tester.element(host));
      expect(find.text('停止并锁定 / STOP + LOCK').hitTestable(), findsOneWidget);
      expect(find.text('0x00A5'), findsNothing);
      expect(find.text('READY 待机'), findsNothing);
      await checkCaptionInk(tester);
      await snapshot(tester, 'night-$width');
      await tester.tap(find.byIcon(Icons.light_mode));
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      final reveal = find.byKey(const Key('theme-reveal'));
      expect(reveal, findsOneWidget);
      expect(
        find.byIcon(Icons.stop_circle_outlined).hitTestable(),
        findsOneWidget,
      );
      await snapshot(tester, 'reveal-$width');
      await tester.pump(const Duration(milliseconds: 280));
      expect(reveal, findsNothing);
      expect(find.byIcon(Icons.dark_mode), findsOneWidget);
      await checkCaptionInk(tester);
      await snapshot(tester, 'day-$width');
      expect(tester.getRect(motor), motorBox);
      expect(pcb, findsNothing);
      expect(controls(tester), original);
      expect(Theme.of(tester.element(host)).brightness, Brightness.light);
      expect(night.accent, const Color(0xFF59C7C2));
      expect(night.stNormal, const Color(0xFF85EA8E));
      await tester.tap(find.byIcon(Icons.dark_mode));
      await tester.pump();
      await tester.pump();
      expect(reveal, findsOneWidget);
      await tester.pump(const Duration(milliseconds: 400));
      expect(reveal, findsNothing);
      expect(controls(tester), original);
      expect(Theme.of(tester.element(host)).brightness, Brightness.dark);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('encoder dials hold the last actual sample at $width', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width.toDouble(), width * 0.625);
      addTearDown(tester.view.reset);
      for (final light in [false, true]) {
        final state =
            AppState.test(
                connected: true,
                deviceName: 'G6618 / SIM',
                status: const StatusDto(
                  faultFlags: 0,
                  motorRunning: true,
                  motorState: 1,
                  freqHz: 0,
                  modPct: 0,
                  iU: 0,
                  iV: 0,
                  iW: 0,
                  vbus: 24,
                  ntcTemp: 25,
                  encRotorDeg: 298.4,
                  encOutputDeg: 58.6,
                ),
              )
              ..overviewRpmRotor = 1425
              ..overviewRpmOutput = 28.5;
        addTearDown(state.dispose);
        await tester.pumpWidget(
          MaterialApp(
            theme: buildGuiTheme(
              palette: light
                  ? const GuiPalette.light()
                  : const GuiPalette.silicon(),
            ),
            home: RepaintBoundary(
              key: const Key('capture'),
              child: HostShell(
                state: state,
                lightTheme: light,
                onToggleTheme: () {},
              ),
            ),
          ),
        );
        await tester.pump();
        final gauges = find.byType(HostEncoderGauge);
        final faces = find.byWidgetPredicate(
          (w) => w is CustomPaint && w.painter is EncoderGaugePainter,
        );
        expect(faces, findsNWidgets(2));
        final rotor =
            tester.widget<CustomPaint>(faces.first).painter!
                as EncoderGaugePainter;
        expect(rotor.hasAngle, isTrue);
        expect(rotor.visualAngle.value, closeTo(298.4, 0.01));
        expect(
          find.descendant(of: gauges.first, matching: find.text('1425')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: gauges.last, matching: find.text('28.5')),
          findsOneWidget,
        );
        await snapshot(tester, 'encoder-${light ? "day" : "night"}-$width');
        await tester.pump(const Duration(milliseconds: 32));
        expect(rotor.visualAngle.value, closeTo(298.4, 0.01));
        expect(
          find.descendant(of: gauges.first, matching: find.text('298.4')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: gauges.last, matching: find.text('58.6')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    });

    testWidgets('six offline views switch themes at $width', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width.toDouble(), width * 0.625);
      addTearDown(tester.view.reset);
      final state = AppState.test();
      addTearDown(state.dispose);
      var light = false;
      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, update) => MaterialApp(
            theme: buildGuiTheme(
              palette: light
                  ? const GuiPalette.light()
                  : const GuiPalette.silicon(),
            ),
            home: RepaintBoundary(
              key: const Key('capture'),
              child: HostShell(
                state: state,
                lightTheme: light,
                onToggleTheme: () => update(() => light = !light),
              ),
            ),
          ),
        ),
      );
      final pcb = find.byKey(const ValueKey('hardware-pcb'));
      for (final tab in tabs) {
        await tester.tap(find.text(tab).first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(tester.takeException(), isNull, reason: tab);
        final firmware = tab == '固件';
        expect(pcb, firmware ? findsOneWidget : findsNothing, reason: tab);
        if (firmware) {
          expect(
            find.descendant(of: find.byType(HostDfuPage), matching: pcb),
            findsOneWidget,
          );
          expect(find.textContaining('相位示意'), findsNothing);
          expect(tester.widget<CustomPaint>(pcb).child, isNull);
          expect(
            tester.getSize(pcb).width,
            greaterThanOrEqualTo(width < 1280 ? 235 : 340),
          );
          expect(
            tester.getRect(pcb).top,
            greaterThan(tester.getRect(find.text('DFU LOG')).bottom),
          );
          await snapshot(tester, 'firmware-night-$width');
        }
        await tester.tap(find.byIcon(Icons.light_mode));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(tester.takeException(), isNull, reason: tab);
        expect(pcb, firmware ? findsOneWidget : findsNothing, reason: tab);
        if (firmware) await snapshot(tester, 'firmware-day-$width');
        await tester.tap(find.byIcon(Icons.dark_mode));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
      }
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}

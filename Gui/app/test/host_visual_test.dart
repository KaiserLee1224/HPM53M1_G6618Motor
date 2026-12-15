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

const output = String.fromEnvironment('VISUAL_OUTPUT');

Future<void> loadFonts() async {
  final root = Platform.environment['FLUTTER_ROOT'];
  final windows = Platform.environment['WINDIR'];
  final fonts = {
    'VT323': 'assets/fonts/VT323-Regular.ttf',
    'Fusion Pixel 12': 'assets/fonts/FusionPixel12-zh_hans.ttf',
    'Share Tech Mono': 'assets/fonts/ShareTechMono-Regular.ttf',
    'Silkscreen': 'assets/fonts/Silkscreen-Regular.ttf',
    if (root != null)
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
  for (final icon in [Icons.stop_circle_outlined, Icons.remove, Icons.close]) {
    record(
      icon.codePoint.toString(),
      find
          .ancestor(
            of: find.byIcon(icon).first,
            matching: find.byType(GestureDetector),
          )
          .first,
    );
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
  });
}

void main() {
  setUpAll(loadFonts);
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
  for (final width in [1600, 1280]) {
    testWidgets('host day/night retains controls at $width', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width.toDouble(), width * 0.625);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        const RepaintBoundary(key: Key('capture'), child: GuiApp()),
      );
      await tester.pump();
      final original = controls(tester);
      expect(find.byType(HostEncoderGauge), findsNWidgets(2));
      final host = find.byType(HostPanel).first;
      final night = GuiPalette.of(tester.element(host));
      expect(find.text('停止并锁定 / STOP + LOCK').hitTestable(), findsOneWidget);
      expect(find.text('0x00A5'), findsNothing);
      expect(find.text('READY 待机'), findsNothing);
      await snapshot(tester, 'night-$width');
      await tester.tap(find.byIcon(Icons.light_mode));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byIcon(Icons.dark_mode), findsOneWidget);
      await snapshot(tester, 'day-$width');
      expect(controls(tester), original);
      expect(Theme.of(tester.element(host)).brightness, Brightness.light);
      expect(night.accent, const Color(0xFF59C7C2));
      expect(night.stNormal, const Color(0xFF85EA8E));
      await tester.tap(find.byIcon(Icons.dark_mode));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(controls(tester), original);
      expect(Theme.of(tester.element(host)).brightness, Brightness.dark);
      await tester.pumpWidget(const SizedBox.shrink());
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
            home: HostShell(
              state: state,
              lightTheme: light,
              onToggleTheme: () => update(() => light = !light),
            ),
          ),
        ),
      );
      for (final tab in tabs) {
        await tester.tap(find.text(tab).first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(tester.takeException(), isNull, reason: tab);
        await tester.tap(find.byIcon(Icons.light_mode));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(tester.takeException(), isNull, reason: tab);
        await tester.tap(find.byIcon(Icons.dark_mode));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
      }
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}

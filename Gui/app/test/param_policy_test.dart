import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:g6618_gui/state/app_state.dart';
import 'package:g6618_gui/theme/gui_theme.dart';
import 'package:g6618_gui/ui/host/yaml_import.dart';
import 'package:g6618_gui/ui/param_zone.dart';
import 'package:g6618_gui/widgets/gui_button.dart';
import 'package:g6618_gui/widgets/param_controls.dart';

ParamMetaDto meta(
  String name, {
  int apply = 0,
  double min = 0,
  double max = 9999999,
}) => ParamMetaDto(
  index: 0,
  name: name,
  ty: 0,
  apply: apply,
  unit: '',
  min: min,
  max: max,
);

void main() {
  const ntc = 'hardware.ntc.r25_ohm';
  const b = 'hardware.ntc.b_value_k';
  const storage = 'software.storage';
  const kp = 'software.control.current_loop.kp';
  const vbus = 'software.fault.vbus_ov_v';
  const pwm = 'hardware.inverter.pwm_freq_hz';
  const rs = 'motor.rs_ohm';

  test('HWT1 只按能力位启用，不改变旧板及白名单以外的项', () {
    for (final key in [
      'hardware.ntc.pullup_ohm',
      b,
      'hardware.inverter.deadtime_comp_ns',
    ]) {
      for (final mode in [0, 1, 2]) {
        expect(
          ParamPolicy.resolve(
            meta(key),
            capabilities: 0x0f,
            storage: mode,
            firmware: 314,
          ).retention,
          Retention.volatile,
        );
        expect(
          ParamPolicy.resolve(
            meta(key),
            capabilities: 0x3f,
            storage: mode,
          ).retention,
          Retention.saved,
        );
      }
    }
    expect(
      ParamPolicy.resolve(
        meta('hardware.inverter.deadtime_comp_ns', apply: 1),
        capabilities: 0x3f,
      ).timing,
      'FOC OFF',
    );
    expect(
      ParamPolicy.resolve(
        meta('hardware.ntc.max_ohm'),
        capabilities: 0x3f,
      ).retention,
      Retention.volatile,
    );
    expect(
      ParamPolicy.resolve(
        meta('hardware.inverter.deadtime_ns', apply: 1),
        capabilities: 0x3f,
      ).readOnly,
      isTrue,
    );
  });

  test('实际 CAN ID 含 0 和 15；旧板、越界、断连均不借用备用 ID', () async {
    for (final id in [0, 13, 15, 16, -1]) {
      final state = AppState.test();
      addTearDown(state.dispose);
      state.onLoadMetas = () {};
      state.onConnect = (_) async => (1, 0, id < 0 ? 0x0f : 0x3f, 'G6618');
      final reads = <String>[];
      state.onParamRead = (name) async {
        reads.add(name);
        return ParamValueDto(ty: 1, raw: id);
      };
      state.values['software.can.can_id'] = const ParamValueDto(ty: 1, raw: 1);
      expect(await state.connect('usb'), isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(reads, id < 0 ? isEmpty : ['runtime.can.node_id']);
      expect(state.canNodeId, id >= 0 && id <= 15 ? id : null);
      await state.disconnect();
      expect(state.canNodeId, isNull);
    }
  });

  test('TCP 不查询节点号；USB 首次失败后可重读，不借用配置 ID', () async {
    for (final address in ['usb:demo', '127.0.0.1:9000']) {
      final state = AppState.test();
      addTearDown(state.dispose);
      state.onLoadMetas = () {};
      state.onConnect = (_) async => (1, 0, 0x20, 'G6618');
      var reads = 0;
      state.onParamRead = (name) async {
        expect(name, 'runtime.can.node_id');
        if (++reads == 1) throw Exception('timeout');
        return const ParamValueDto(ty: 1, raw: 7);
      };
      expect(await state.connect(address), isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(state.canNodeId, isNull);
      await state.readAll();
      expect(reads, address.startsWith('usb:') ? 2 : 0);
      expect(state.canNodeId, address.startsWith('usb:') ? 7 : null);
    }
  });

  test('按启动策略和固件能力区分掉电、覆盖与仅 RAM', () {
    Retention route(String key, {int? mode = 0}) =>
        ParamPolicy.resolve(meta(key), storage: mode).retention;
    expect(route(vbus), Retention.saved);
    expect(route(vbus, mode: null), Retention.unknown);
    expect(route('software.future'), Retention.unknown);
    expect(route('motor.pole_pairs', mode: 1), Retention.bypassed);
    expect(route('motor.pole_pairs', mode: 2), Retention.saved);
    expect(route(vbus, mode: 2), Retention.bypassed);
    expect(route(storage), Retention.compiled);
    expect(route(b, mode: 1), Retention.volatile);
    expect(
      ParamPolicy.resolve(meta(b), simulator: true).retention,
      Retention.unknown,
    );
    expect(ParamPolicy.resolve(meta(pwm, apply: 1)).readOnly, isTrue);
    expect(ParamPolicy.resolve(meta(rs, apply: 1)).timing, 'FOC OFF');
    expect(
      ParamPolicy.resolve(meta('motor.encoder.direction')).reason,
      contains('FENC'),
    );
    expect(ParamPolicy.resolve(meta(rs)).reason, contains('FCUR'));
    final control = ParamPolicy.resolve(meta(kp), storage: 0);
    expect(control.reason, contains('CAN PID'));
    expect(control.reason, contains('FCUR'));
    expect(control.retention, Retention.overrideRisk);
    expect(route(ntc), Retention.volatile);
    final r25 = meta(ntc, min: 1, max: 1000000);
    expect(
      ParamPolicy.resolve(r25, firmware: 312).retention,
      Retention.volatile,
    );
    expect(
      ParamPolicy.resolve(r25, firmware: 313, storage: 1).retention,
      Retention.nt25,
    );
    expect(
      ParamPolicy.resolve(meta(ntc, min: 10)).retention,
      Retention.unknown,
    );
  });

  test('小电感和负值不会在编辑或重读后被舍入成零或无符号数', () {
    for (final v in [0.0000336, -0.01234, 0.33333334, 1.5, 1.000000119]) {
      final raw = f32ToRaw(v);
      final text = formatValue(0, raw.toUnsigned(32));
      expect(f32ToRaw(double.parse(text)), raw);
    }
    expect(formatValue(2, 0xffffffff), '-1');
  });

  test('分组提交如实报告 RAM 不一致，保留暂存，不写需重编项', () async {
    final state = AppState.test(
      metas: [meta(b), meta(vbus), meta(storage, apply: 1)],
    );
    addTearDown(state.dispose);
    state.values[storage] = const ParamValueDto(ty: 1, raw: 0);
    state.stageParam(storage, 1, 2);
    expect(state.staged, isEmpty);
    state.stageParam(b, 0, 10);
    state.stageParam(vbus, 0, 11);
    expect(state.stagedSummary().breakdown, '可保存 1 · 仅 RAM 1');
    expect(state.stagedSummary(only: {b}).message, '已提交 · 仅 RAM 1');
    final calls = <String>[];
    state.onParamWrite = (key, ty, raw) async {
      calls.add(key);
    };
    state.onParamCommit = () async {
      calls.add('commit');
    };
    state.onParamRead = (key) async {
      calls.add('read');
      return const ParamValueDto(ty: 0, raw: 12);
    };
    expect(await state.writeStaged(only: {b}), isFalse);
    expect(calls, [b, 'commit', 'read']);
    expect(state.lastError, contains('回读不一致'));
    expect(state.values[b]!.raw, 12);
    expect(state.staged, {b: 10, vbus: 11});
  });

  test('回读异常或断连不报成功，提交中更新的编辑不被抹掉', () async {
    final state = AppState.test(metas: [meta(b)]);
    addTearDown(state.dispose);
    state.onParamWrite = (_, _, _) async {};
    state.onParamCommit = () async {};
    state.stageParam(b, 0, -1);
    state.onParamRead = (_) async => throw Exception('read timeout');
    expect(await state.writeStaged(), isFalse);
    expect(state.staged[b], -1);
    state.onParamRead = (_) async {
      state.stageParam(b, 0, 19);
      return const ParamValueDto(ty: 0, raw: 0xffffffff);
    };
    expect(await state.writeStaged(), isTrue);
    expect(state.staged[b], 19);
    state.onParamCommit = () async {
      state.sessionStart = DateTime.now();
    };
    expect(await state.writeStaged(), isFalse);
    expect(state.staged[b], 19);
  });

  testWidgets('YAML 预览和实际写入跳过编译项，保留其他面板的暂存', (tester) async {
    final state = AppState.test(
      connected: true,
      metas: [meta(b), meta(pwm, apply: 1), meta(vbus)],
    );
    addTearDown(state.dispose);
    state.stageParam(vbus, 0, 11);
    final writes = <String>[];
    state.onParamWrite = (key, ty, raw) async {
      writes.add(key);
    };
    state.onParamCommit = () async {};
    state.onParamRead = (_) async => ParamValueDto(ty: 0, raw: f32ToRaw(3950));
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const yaml =
        'hardware:\n  ntc:\n    b_value_k: 3950\n  inverter:\n    pwm_freq_hz: 20000\n';
    await tester.pumpWidget(
      MaterialApp(
        theme: buildGuiTheme(),
        home: Scaffold(
          body: Builder(
            builder: (ctx) => TextButton(
              onPressed: () => confirmYamlImport(ctx, state, 'test.yaml', yaml),
              child: const Text('预览'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('预览'));
    await tester.pumpAndSettle();
    expect(find.text('需重编 · 跳过'), findsOneWidget);
    expect(find.text('LIVE · 仅 RAM'), findsOneWidget);
    await tester.tap(find.text('确认写入'));
    await tester.pumpAndSettle();
    expect(writes, [b]);
    expect(state.staged, {vbus: 11});
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('参数页同时显示掉电语义和生效门槛，暂存后仍可见', (tester) async {
    final state = AppState.test(
      metas: [
        meta(b),
        meta(pwm, apply: 1),
        meta(ntc, min: 1, max: 1000000),
        meta(kp),
        meta(storage, apply: 1),
        meta(vbus, apply: 1),
        meta(rs, apply: 1),
      ],
    );
    addTearDown(state.dispose);
    state.values[storage] = const ParamValueDto(ty: 1, raw: 0);
    state.stageParam(b, 0, f32ToRaw(3950));
    tester.view.physicalSize = const Size(1280, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildGuiTheme(),
        home: Scaffold(
          body: SingleChildScrollView(child: ParamZone(state: state)),
        ),
      ),
    );
    expect(find.text('仅 RAM'), findsWidgets);
    expect(find.text('可保存'), findsWidgets);
    expect(find.text('需重编'), findsWidgets);
    expect(find.text('可能覆盖'), findsWidgets);
    expect(find.text('可保存*'), findsWidgets);
    expect(find.text('FOC OFF'), findsOneWidget);
    await tester.tap(find.byKey(const Key('retention_volatile')));
    await tester.pumpAndSettle();
    expect(find.text(b), findsOneWidget);
    expect(find.text(kp), findsNothing);
    await tester.tap(find.byKey(const Key('retention_all')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(b));
    await tester.pumpAndSettle();
    expect(find.textContaining('断电后丢失'), findsWidgets);
    await tester.tap(find.widgetWithText(GuiButton, '取消'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(storage));
    await tester.pumpAndSettle();
    expect(find.byType(ParamEditDialog), findsOneWidget);
    expect(find.widgetWithText(GuiButton, '确定'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test('回读中断时清掉旧值和旧启动策略，不显示保存承诺', () async {
    final state = AppState.test(metas: [meta(storage), meta(vbus), meta(b)]);
    addTearDown(state.dispose);
    state.values[storage] = const ParamValueDto(ty: 1, raw: 0);
    state.values[b] = const ParamValueDto(ty: 0, raw: 9);
    state.onParamRead = (name) async {
      if (name != vbus) throw Exception('no response');
      return const ParamValueDto(ty: 0, raw: 1);
    };
    expect(await state.readAll(), isFalse);
    expect(state.values.keys, [vbus]);
    expect(state.policyFor(meta(vbus)).retention, Retention.unknown);
  });

  test('写入或提交失败不把本地猜测设为读回值，保留重试项', () async {
    final state = AppState.test(metas: [meta(b)]);
    addTearDown(state.dispose);
    state.values[b] = const ParamValueDto(ty: 0, raw: 12);
    state.stageParam(b, 0, 15);
    state.onParamWrite = (_, _, _) async {};
    state.onParamCommit = () async {
      throw Exception('commit failed');
    };
    expect(await state.writeStaged(), isFalse);
    expect(state.values[b]!.raw, 12);
    expect(state.staged[b], 15);
  });
}

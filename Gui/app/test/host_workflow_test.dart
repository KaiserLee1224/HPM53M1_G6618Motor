import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:g6618_gui/state/app_state.dart';
import 'package:g6618_gui/theme/gui_theme.dart';
import 'package:g6618_gui/ui/host/host_secondary_views.dart';

const idle = StatusDto(
  faultFlags: 0,
  motorRunning: false,
  motorState: 0,
  freqHz: 0,
  modPct: 0,
  iU: 0,
  iV: 0,
  iW: 0,
  vbus: 24,
  ntcTemp: 25,
  encRotorDeg: 0,
  encOutputDeg: 0,
);

class _Dfu extends AppState {
  _Dfu() : super.test();
  final sent = <String>[];
  final progress = StreamController<DfuProgressDto>();
  @override
  Future<void> refreshDfuDevices() async {}
  @override
  Future<void> refreshBootInfo() async {}
  @override
  Future<FirmwareInfoDto?> inspectFirmware(String path) async =>
      FirmwareInfoDto(
        path: path,
        fileSize: 10,
        slot: 1,
        version: 42,
        payloadSize: 2,
        payloadCrc32: 0,
        loadAddr: 0,
        entry: 0,
        valid: true,
        error: '',
        isPackage: true,
        packageVersion: 42,
        slotAVersion: path.endsWith('mixed.ota') ? 41 : 42,
        slotBVersion: 42,
      );
  @override
  Stream<DfuProgressDto> flashDfuProgress(String serial, String path) {
    sent.add('$serial:$path');
    return progress.stream;
  }
}

void main() {
  test('STOP invalidates a late enable; unlock needs a new idle sample and sends nothing', () async {
    final ops = <String>[];
    final ack = Completer<void>();
    final state = AppState.test(
      connected: true,
      status: idle,
      onCtrl: (op) async {
        ops.add(op);
        if (op == 'start') await ack.future;
      },
    );
    addTearDown(state.dispose);
    final run = state.runTarget(2, 1);
    expect(await state.runTarget(1, 1), isNotNull);
    expect(await state.ctrlStop(lock: true), isTrue);
    expect(state.unlockMotion(), isFalse);
    ack.complete();
    expect(await run, isNotNull);
    expect(await state.ctrlStart(), isFalse);
    expect(await state.setTorque(1), isFalse);
    expect(await state.motionEx(1, [0]), isFalse);
    expect(await state.tuneControl(1, 1), isNull);
    state.feedBatch(StatusBatchDto(samples: const [idle], seq: BigInt.one));
    expect(state.unlockMotion(), isTrue);
    expect(ops, ['start', 'stop']);
  });

  test('mode or target rejection after enable requests a controlled stop and locks', () async {
    for (final fail in ['setMode', 'setSpeed']) {
      final ops = <String>[];
      final state = AppState.test(
        connected: true,
        status: idle,
        onCtrl: (op) async {
          ops.add(op);
          if (op == fail) throw Exception('rejected');
        },
      );
      addTearDown(state.dispose);
      expect(await state.runTarget(2, 1), contains('失败'));
      expect(ops, [
        'start',
        'setMode',
        if (fail == 'setSpeed') 'setSpeed',
        'stop',
      ]);
      expect(state.motionLocked, isTrue);
    }
  });

  test(
    'loss during start prevents stale target and invalidates readings',
    () async {
      final ack = Completer<void>();
      final ops = <String>[];
      final state = AppState.test(
        connected: true,
        status: idle,
        history: const [idle],
        onCtrl: (op) async {
          ops.add(op);
          await ack.future;
        },
      );
      addTearDown(state.dispose);
      final run = state.runTarget(2, 1);
      state.markLinkLost();
      ack.complete();
      expect(await run, isNotNull);
      expect(state.motionLocked, isTrue);
      expect(state.chartHistory.isEmpty, isTrue);
      expect(state.status, isNull);
      expect(ops, ['start']);
    },
  );

  test('boot confirmation requires running and active slots, version and confirmation', () {
    final state = AppState.test()..expectedBoot = (1, 42);
    addTearDown(state.dispose);
    expect(state.bootCheck, 'RECONNECT · REFRESH');
    state.connected = true;
    for (final (slot, version, confirmed, result) in [
      (0, 42, 1, 'SLOT / VERSION MISMATCH'),
      (1, 41, 1, 'SLOT / VERSION MISMATCH'),
      (1, 42, 0, 'PENDING CONFIRM'),
      (1, 42, 1, 'SLOT + VERSION MATCH'),
    ]) {
      state.bootInfo = BootInfoDto(
        runningSlot: slot,
        activeSlot: 1,
        pendingSlot: 0,
        attempts: 0,
        confirmed: confirmed,
        targetSlot: 0,
        targetValid: true,
        version: version,
        slotAValid: true,
        slotBValid: true,
      );
      expect(state.bootCheck, result);
    }
  });

  test(
    'OTA preview rejects wrong extension and mismatched payload versions',
    () async {
      final state = _Dfu();
      addTearDown(state.dispose);
      for (final file in ['old.bin', 'mixed.ota', 'valid.OTA']) {
        final info = (await state.inspectFirmware(file))!;
        expect(isCompleteOta(info), file == 'valid.OTA');
      }
    },
  );

  for (final outcome in ['DONE', 'ERROR', 'closed']) {
    testWidgets(
      'DFU $outcome preserves chosen path, duplicate click is ignored, no premature verification',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1600, 1000);
        addTearDown(tester.view.reset);
        final state = _Dfu()
          ..dfuDevices = const [
            DfuDeviceDto(serial: 'fixture', product: 'test', targetSlot: 1),
          ];
        addTearDown(state.dispose);
        await tester.pumpWidget(
          MaterialApp(
            theme: buildGuiTheme(palette: const GuiPalette.silicon()),
            home: Scaffold(body: HostDfuPage(state: state)),
          ),
        );
        await tester.pump();
        final dir = Directory('build').createTempSync('dfu-test-');
        addTearDown(() => dir.deleteSync(recursive: true));
        final path = '${dir.path}/fixture.ota';
        File(path).writeAsBytesSync([1, 2, 3]);
        await tester.enterText(find.byType(TextField), path);
        await tester.pump(const Duration(seconds: 2));
        await tester.pump();
        final write = find.text('写入固件');
        await tester.tap(write);
        await tester.pump();
        await tester.tap(write);
        await tester.pump();
        expect(state.sent, ['fixture:$path']);
        expect(state.firmwareBusy, isTrue);
        if (outcome != 'closed') {
          state.progress.add(
            DfuProgressDto(
              written: 10,
              total: 10,
              block: 1,
              blocks: 1,
              state: outcome,
              message: 'test',
            ),
          );
        }
        unawaited(state.progress.close());
        await tester.pump();
        expect(state.firmwareBusy, isFalse);
        expect(state.expectedBoot, outcome == 'DONE' ? (1, 42) : null);
        expect(find.text('SLOT + VERSION MATCH'), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}

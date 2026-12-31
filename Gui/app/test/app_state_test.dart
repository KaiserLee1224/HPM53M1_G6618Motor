import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:g6618_gui/bridge/frb/api.dart';
import 'package:g6618_gui/state/app_state.dart';
import 'package:g6618_gui/widgets/chart_history.dart';
import 'package:g6618_gui/widgets/stale_gate.dart';

/// Minimal status snapshot for freshness-seeding tests.
StatusDto makeStatus({
  int faultFlags = 0,
  double iU = 0,
  bool running = false,
}) => StatusDto(
  faultFlags: faultFlags,
  motorRunning: running,
  motorState: 0,
  freqHz: 0,
  modPct: 0,
  iU: iU,
  iV: 0,
  iW: 0,
  vbus: 0,
  ntcTemp: 0,
  encRotorDeg: 0,
  encOutputDeg: 0,
);

void main() {
  test('保护诊断仅放行已确认的 WARN，未知故障和旧固件仍阻塞', () async {
    final state = AppState.test(connected: true, status: makeStatus(faultFlags: 0x800));
    addTearDown(state.dispose);
    expect(state.confirmedIdle, isFalse);
    state.capabilities = 0x80;
    state.onParamRead = (name) async => ParamValueDto(
      ty: 1,
      raw: name.endsWith('.state')
          ? (7 << 14) | (1 << 23) | (1 << 31)
          : name.endsWith('.shadow') ? (1 << 30) | (3 << 20) | (2 << 10) | 1 : 0,
    );
    await state.refreshProtection();
    expect(state.confirmedIdle, isTrue);
    expect(state.protectionSummary, contains('UVW'));
    expect(state.protectionSummary, contains('降额 1 / 保持 2 / 停机 3'));
    state.latchedFlags = 0x801;
    expect(state.blockingFaults, 1);
    state.onParamRead = (_) async => throw StateError('link lost');
    await state.refreshProtection();
    expect(state.confirmedIdle, isFalse);
  });

  test('统一 PID：CAN 后台刷新使旧草稿失效，USB 按项提交并核对保存页', () async {
    final state = AppState.test(connected: true, status: makeStatus());
    addTearDown(state.dispose);
    const key = 'software.control.speed_loop.kp';
    state.capabilities = 0x40;
    state.metas = [
      const ParamMetaDto(
        index: 3,
        name: key,
        ty: 0,
        apply: 2,
        unit: '',
        min: 0,
        max: 100,
      ),
    ];
    state.seedFreshness('status_tile_VBUS', DateTime.now());
    var rev = 65537;
    var kp = 30.0;
    var saved = kp;
    var writes = 0;
    var source = 2;
    state.onPidRequest = (op, args) async {
      if (op >= 0x20) {
        writes++;
        expect(op, 0x21);
        expect(args.take(4), [2, 1, 8, 5]);
        expect(args.length, 13);
        saved = kp = args[7];
        source = 5;
        rev++;
      }
      return TuneStatusDto(
        kind: 5,
        flags: 0,
        failure: 0,
        progress: .42,
        elapsedMs: rev,
        f0: 500,
        f1: 0,
        f2: op == 0x11
            ? saved
            : op == 0x10
            ? kp
            : 32.5,
        f3: 725,
        f4: 0,
        f5: 25,
        f6: 0,
        f7: 0,
        u0: 8,
        u1: kp == saved ? 0 : 8,
        u2: source << 9,
        u3: 0,
      );
    };
    expect(await state.refreshPid(), true);
    expect(state.pid!.origin(3), 'CAN');
    state.stageParam(key, 0, PidSnapshot.encode(35));
    kp = 40;
    rev++;
    expect(await state.refreshPid(background: true), true);
    expect(state.pid!.dirty, 8);
    expect(PidSnapshot.decode(state.values[key]!.raw), 40);
    expect(await state.writeStaged(), false);
    expect(writes, 0);
    state.discardStaged();
    state.stageParam(key, 0, PidSnapshot.encode(35));
    expect(await state.writeStaged(pidSource: 5), true);
    expect(writes, 1);
    expect(state.staged, isEmpty);
    expect(state.pid!.active[3], 35);
    expect(state.pid!.saved[3], 35);
    expect(state.pid!.origin(3), '导入 YAML');
    expect(state.policyFor(state.metas.first).retention, Retention.saved);
    state.status = makeStatus(running: true);
    expect(await state.changePid(0x23, 8, rev), false);
    expect(writes, 1);
  });
  test('PID 快照跨版本时丢弃并重读，不拼接两次写入', () async {
    final state = AppState.test(connected: true, status: makeStatus());
    addTearDown(state.dispose);
    state.capabilities = 0x40;
    var calls = 0;
    state.onPidRequest = (op, args) async {
      calls++;
      return TuneStatusDto(
        kind: 5,
        flags: 0,
        failure: 0,
        progress: calls == 1 ? 1 : 2,
        elapsedMs: calls == 1 ? 1 : 2,
        f0: 0,
        f1: 0,
        f2: 0,
        f3: 0,
        f4: 0,
        f5: 0,
        f6: 0,
        f7: 0,
        u0: 0,
        u1: 0,
        u2: 0,
        u3: 0,
      );
    };
    expect(await state.refreshPid(), true);
    expect(calls, 6);
    expect(state.pid!.active.first, 2);
    expect(state.pid!.revision, 2);
  });
  test('清错走 USB，拒绝重入，不能将 ACK 当作已清零', () async {
    final calls = <String>[];
    final state = AppState.test(
      connected: true,
      status: makeStatus(),
      onCtrl: (op) async {
        calls.add(op);
      },
    );
    addTearDown(state.dispose);
    state.latchedFlags = 0x200;
    state.seedFreshness('status_tile_VBUS', DateTime.now());
    state.onReadFaults = () async => (0x800, 0x800);
    expect(state.canClearFaults, isTrue);
    final clear = state.clearFaultsAndVerify();
    expect(state.canClearFaults, isFalse);
    expect(await state.clearFaultsAndVerify(), isFalse);
    expect(await clear, isFalse);
    expect(state.latchedFlags, 0x800);
    expect(state.lastError, contains('0x800'));
    state.seedFreshness('status_tile_VBUS', DateTime.now());
    state.onReadFaults = () async {
      state.seedFreshness('status_tile_VBUS', DateTime.now());
      return (0, 0);
    };
    expect(await state.clearFaultsAndVerify(), isTrue);
    expect(state.canClearFaults, isFalse);
    expect(calls, ['faultClear', 'faultClear']);
    expect(state.deviceFaults, 0);
  });

  test('断线、无实时状态、运行或升级时不清错，未确认 OFF 不擦标定', () async {
    final state = AppState.test(status: makeStatus(faultFlags: 0x200));
    addTearDown(state.dispose);
    expect(state.canClearFaults, isFalse);
    state.connected = true;
    state.seedFreshness(
      'status_tile_VBUS',
      DateTime.now().subtract(const Duration(seconds: 5)),
    );
    expect(state.canClearFaults, isFalse);
    state.status = makeStatus(faultFlags: 0x200, running: true);
    state.seedFreshness('status_tile_VBUS', DateTime.now());
    expect(state.canClearFaults, isFalse);
    expect(state.canStartTuning, isFalse);
    expect(await state.tuneControl(5, 3), isNull);
    expect(state.lastError, contains('擦除'));
    state.status = makeStatus(faultFlags: 0x200);
    state.firmwareBusy = true;
    expect(state.canClearFaults, isFalse);
    state.firmwareBusy = false;
    state.status = makeStatus();
    expect(state.canStartTuning, isFalse);
  });

  test('connect() 失败后不启动轮询定时器，requestFailures 计 1 次', () async {
    final state = AppState.test(
      connectError: const FrbError(code: 1, message: 'connection refused'),
    );
    addTearDown(state.dispose);

    final ok = await state.connect('127.0.0.1:9000');

    expect(ok, isFalse);
    expect(state.connected, isFalse);
    expect(state.statusTimer, isNull);
    expect(state.requestFailures, 1);
  });

  test('connect() 成功后从 PROTO_INFO 读取型号/协议号并建立会话计时', () async {
    final state = AppState.test();
    addTearDown(state.dispose);
    state.onConnect = (addr) async => (1, 0, 0x03, 'G6618 Motor Controller');

    final ok = await state.connect('127.0.0.1:9000');

    expect(ok, isTrue);
    expect(state.connected, isTrue);
    expect(state.deviceName, 'G6618 Motor Controller');
    expect(state.protoMajor, 1);
    expect(state.protoMinor, 0);
    expect(state.capabilities, 0x03);
    expect(state.sessionUptime, isNotNull);
    expect(state.statusTimer, isNotNull);
  });

  test('旧固件 PROTO_INFO 的 HPM53M1 映射为 G6618 设备名', () async {
    final state = AppState.test();
    addTearDown(state.dispose);
    state.onConnect = (addr) async => (1, 0, 0x03, 'HPM53M1');

    final ok = await state.connect('usb');
    expect(ok, isTrue);
    expect(state.deviceName, 'G6618');
  });

  test('connect() 成功后自动触发 loadMetas（恰 1 次，不阻塞连接返回）', () async {
    final state = AppState.test();
    addTearDown(state.dispose);
    state.onConnect = (addr) async => (1, 0, 0x03, 'G6618 Motor Controller');
    var loads = 0;
    state.onLoadMetas = () => loads++;

    final ok = await state.connect('127.0.0.1:9000');

    expect(ok, isTrue);
    expect(loads, 1);
  });

  test('disconnect() 清空会话时长与握手段，使顶栏诚实回落为 —', () async {
    final state = AppState.test();
    addTearDown(state.dispose);
    state.onConnect = (addr) async => (1, 0, 0x03, 'G6618 Motor Controller');
    await state.connect('127.0.0.1:9000');
    state.ctrlMode = 3;
    state.usbDevices = <UsbDeviceDto>[
      const UsbDeviceDto(
        serial: 'probe',
        product: 'G6618',
        manufacturer: 'AHG',
      ),
    ];

    await state.disconnect();

    expect(state.connected, isFalse);
    expect(state.deviceName, isEmpty);
    expect(state.sessionUptime, isNull);
    expect(state.attempts, 0);
    expect(state.statusTimer, isNull);
    expect(state.ctrlMode, 0);
    expect(state.usbDevices, isEmpty);
    expect(state.values, isEmpty);
    expect(state.metas, isEmpty);
  });

  test('手动断开前先发送 ctrlStop，使电机回到待机态', () async {
    final ops = <String>[];
    final state = AppState.test(
      connected: true,
      onCtrl: (op) async => ops.add(op),
    );
    addTearDown(state.dispose);

    await state.disconnect();

    expect(ops, contains('stop'));
    expect(state.connected, isFalse);
  });

  test('链路丢失后立即回落 OFFLINE 并清空陈旧会话与 bootInfo', () async {
    final state = AppState.test();
    addTearDown(state.dispose);
    state.onConnect = (addr) async => (1, 0, 0x03, 'G6618 Motor Controller');
    await state.connect('127.0.0.1:9000');
    expect(state.connected, isTrue);

    state.markLinkLost();

    expect(state.connected, isFalse);
    expect(state.deviceName, isEmpty);
    expect(state.statusTimer, isNull);
    expect(state.bootInfo, isNull);
    expect(state.sessionUptime, isNull);
    expect(state.lastError, contains('设备已断开'));
  });

  test('控制请求抛 FrbError(code:4) 时 requestFailures 恰 +1 且记录设备码', () async {
    final state = AppState.test();
    addTearDown(state.dispose);
    state.onCtrl = (op) async =>
        throw const FrbError(code: 4, message: 'interlock active');

    final ok = await state.ctrlStart();

    expect(ok, isFalse);
    expect(state.requestFailures, 1);
    expect(state.lastErrorCode, 4);
    expect(state.lastError, contains('interlock active'));
  });

  group('v1.1 出轴零点 API', () {
    test('setOutputZeroNow 注入回调收到 op 名并返回 true', () async {
      final ops = <String>[];
      final state = AppState.test();
      addTearDown(state.dispose);
      state.onCtrl = (op) async => ops.add(op);

      final ok = await state.setOutputZeroNow();

      expect(ok, isTrue);
      expect(ops, <String>['setOutputZeroNow']);
      expect(state.requestFailures, 0);
    });

    test('setOutputZeroAbs 注入回调收到 op 名并返回 true', () async {
      final ops = <String>[];
      final state = AppState.test();
      addTearDown(state.dispose);
      state.onCtrl = (op) async => ops.add(op);

      final ok = await state.setOutputZeroAbs(45.0);

      expect(ok, isTrue);
      expect(ops, <String>['setOutputZeroAbs']);
    });

    test('setOutputZeroNow 失败：记录设备码 code 4 且 requestFailures +1', () async {
      final state = AppState.test();
      addTearDown(state.dispose);
      state.onCtrl = (op) async =>
          throw const FrbError(code: 4, message: 'interlock');

      final ok = await state.setOutputZeroNow();

      expect(ok, isFalse);
      expect(state.lastErrorCode, 4);
      expect(state.requestFailures, 1);
    });
  });

  group('v1.1 控制模式 API', () {
    test('setCtrlMode 注入回调收到 op 名、返回 true 并本地记录模式', () async {
      final ops = <String>[];
      final state = AppState.test();
      addTearDown(state.dispose);
      state.onCtrl = (op) async => ops.add(op);

      final ok = await state.setCtrlMode(2);

      expect(ok, isTrue);
      expect(ops, <String>['setMode']);
      expect(state.ctrlMode, 2);
      expect(state.requestFailures, 0);
    });

    test('setCtrlMode 失败：记录设备码 code 4、requestFailures +1、模式不更新', () async {
      final state = AppState.test();
      addTearDown(state.dispose);
      state.onCtrl = (op) async =>
          throw const FrbError(code: 4, message: 'interlock');

      final ok = await state.setCtrlMode(3);

      expect(ok, isFalse);
      expect(state.lastErrorCode, 4);
      expect(state.requestFailures, 1);
      expect(state.ctrlMode, 0);
    });
  });

  group('v1.2 设定值 API', () {
    test('setTorque / setSpeed / setAngle 注入回调收到 op 名并返回 true', () async {
      final ops = <String>[];
      final state = AppState.test();
      addTearDown(state.dispose);
      state.onCtrl = (op) async => ops.add(op);

      expect(await state.setTorque(1.5), isTrue);
      expect(await state.setSpeed(600.0), isTrue);
      expect(await state.setAngle(-30.0), isTrue);

      expect(ops, <String>['setTorque', 'setSpeed', 'setAngle']);
      expect(state.requestFailures, 0);
    });

    test('设定值失败：记录设备码 code 6 且 requestFailures +1', () async {
      final state = AppState.test();
      addTearDown(state.dispose);
      state.onCtrl = (op) async =>
          throw const FrbError(code: 6, message: 'range');

      expect(await state.setSpeed(20001.0), isFalse);
      expect(state.lastErrorCode, 6);
      expect(state.requestFailures, 1);
    });
  });

  group('暂存-写入模型', () {
    test('stageParam / discardStaged 只改本地暂存，不触设备', () {
      final state = AppState.test();
      addTearDown(state.dispose);
      var touched = false;
      state.onParamWrite = (name, ty, raw) async => touched = true;

      state.stageParam('motor.a', 1, 5);
      expect(state.staged['motor.a'], 5);
      expect(state.dirty, contains('motor.a'));

      state.discardStaged();
      expect(state.staged, isEmpty);
      expect(touched, isFalse);
      expect(state.requestFailures, 0);
    });

    test('writeStaged 逐项 write 后 commit，成功清暂存并刷新值', () async {
      final state = AppState.test(
        metas: const <ParamMetaDto>[
          ParamMetaDto(
            index: 0,
            name: 'motor.a',
            ty: 1,
            apply: 0,
            unit: '',
            min: 0,
            max: 100,
          ),
          ParamMetaDto(
            index: 1,
            name: 'motor.b',
            ty: 0,
            apply: 0,
            unit: '',
            min: 0,
            max: 100,
          ),
        ],
      );
      addTearDown(state.dispose);
      final writes = <(String, int, int)>[];
      var commits = 0;
      state.onParamWrite = (name, ty, raw) async => writes.add((name, ty, raw));
      state.onParamCommit = () async => commits++;
      state.onParamRead = (name) async => name == 'motor.a'
          ? const ParamValueDto(ty: 1, raw: 111)
          : const ParamValueDto(ty: 0, raw: 222);
      state.stageParam('motor.a', 1, 111);
      state.stageParam('motor.b', 0, 222);

      final ok = await state.writeStaged();

      expect(ok, isTrue);
      expect(writes, <(String, int, int)>[
        ('motor.a', 1, 111),
        ('motor.b', 0, 222),
      ]);
      expect(commits, 1);
      expect(state.staged, isEmpty);
      expect(state.values['motor.a']!.raw, 111);
      expect(state.requestFailures, 0);
    });

    test('writeStaged 中途失败即停、不 commit、保留暂存并记录设备码', () async {
      final state = AppState.test(
        metas: const <ParamMetaDto>[
          ParamMetaDto(
            index: 0,
            name: 'motor.a',
            ty: 1,
            apply: 0,
            unit: '',
            min: 0,
            max: 100,
          ),
          ParamMetaDto(
            index: 1,
            name: 'motor.b',
            ty: 1,
            apply: 0,
            unit: '',
            min: 0,
            max: 100,
          ),
        ],
      );
      addTearDown(state.dispose);
      final writes = <String>[];
      var commits = 0;
      state.onParamWrite = (name, ty, raw) async {
        if (name == 'motor.b') {
          throw const FrbError(code: 4, message: 'interlock active');
        }
        writes.add(name);
      };
      state.onParamCommit = () async => commits++;
      state.stageParam('motor.a', 1, 1);
      state.stageParam('motor.b', 1, 2);

      final ok = await state.writeStaged();

      expect(ok, isFalse);
      expect(writes, <String>['motor.a']);
      expect(commits, 0);
      expect(state.staged.keys, containsAll(<String>['motor.a', 'motor.b']));
      expect(state.lastErrorCode, 4);
      expect(state.requestFailures, 1);
    });

    test('无暂存时 writeStaged 直接 false，不触设备', () async {
      final state = AppState.test();
      addTearDown(state.dispose);
      state.onParamCommit = () async => fail('should not commit');

      expect(await state.writeStaged(), isFalse);
    });

    test('writeStaged(only:) 只下发名单内项，名单外暂存保留', () async {
      final state = AppState.test(
        metas: const <ParamMetaDto>[
          ParamMetaDto(
            index: 0,
            name: 'motor.a',
            ty: 1,
            apply: 0,
            unit: '',
            min: 0,
            max: 100,
          ),
          ParamMetaDto(
            index: 1,
            name: 'motor.b',
            ty: 1,
            apply: 0,
            unit: '',
            min: 0,
            max: 100,
          ),
        ],
      );
      addTearDown(state.dispose);
      final writes = <String>[];
      var commits = 0;
      state.onParamWrite = (name, ty, raw) async => writes.add(name);
      state.onParamCommit = () async => commits++;
      state.onParamRead = (name) async => const ParamValueDto(ty: 1, raw: 1);
      state.stageParam('motor.a', 1, 1);
      state.stageParam('motor.b', 1, 2);

      final ok = await state.writeStaged(only: <String>{'motor.a'});

      expect(ok, isTrue);
      expect(writes, <String>['motor.a']);
      expect(commits, 1);
      expect(state.staged.containsKey('motor.a'), isFalse);
      expect(state.staged['motor.b'], 2);
      expect(state.values['motor.a']!.raw, 1);
      expect(state.requestFailures, 0);
    });

    test('writeStaged(only:) 名单无匹配暂存 → false，不触设备', () async {
      final state = AppState.test(
        metas: const <ParamMetaDto>[
          ParamMetaDto(
            index: 0,
            name: 'motor.a',
            ty: 1,
            apply: 0,
            unit: '',
            min: 0,
            max: 100,
          ),
        ],
      );
      addTearDown(state.dispose);
      state.onParamCommit = () async => fail('should not commit');
      state.stageParam('motor.a', 1, 1);

      final ok = await state.writeStaged(only: <String>{'motor.b'});

      expect(ok, isFalse);
      expect(state.staged['motor.a'], 1);
    });

    test('readAll 清空暂存并以设备值刷新基线', () async {
      final state = AppState.test(
        metas: const <ParamMetaDto>[
          ParamMetaDto(
            index: 0,
            name: 'motor.a',
            ty: 1,
            apply: 0,
            unit: '',
            min: 0,
            max: 100,
          ),
        ],
      );
      addTearDown(state.dispose);
      state.values['motor.a'] = const ParamValueDto(ty: 1, raw: 5);
      state.onParamRead = (name) async => const ParamValueDto(ty: 1, raw: 9);
      state.stageParam('motor.a', 1, 7);

      await state.readAll();

      expect(state.staged, isEmpty);
      expect(state.values['motor.a']!.raw, 9);
    });

    test('resetFactory 下发空名单 → 重读全部并清暂存', () async {
      final state = AppState.test(
        metas: const <ParamMetaDto>[
          ParamMetaDto(
            index: 0,
            name: 'motor.a',
            ty: 1,
            apply: 0,
            unit: '',
            min: 0,
            max: 100,
          ),
          ParamMetaDto(
            index: 1,
            name: 'motor.b',
            ty: 1,
            apply: 0,
            unit: '',
            min: 0,
            max: 100,
          ),
        ],
      );
      addTearDown(state.dispose);
      final resets = <List<String>>[];
      final reads = <String>[];
      state.onParamReset = (names) async => resets.add(names);
      state.onParamRead = (name) async {
        reads.add(name);
        return const ParamValueDto(ty: 1, raw: 1);
      };
      state.stageParam('motor.a', 1, 5);

      final ok = await state.resetFactory();

      expect(ok, isTrue);
      expect(resets.single, isEmpty);
      expect(reads, <String>['motor.a', 'motor.b']);
      expect(state.staged, isEmpty);
      expect(state.requestFailures, 0);
    });

    test('resetFactory 联锁拒绝 code 4 → false、记录设备码、不重读', () async {
      final state = AppState.test(
        metas: const <ParamMetaDto>[
          ParamMetaDto(
            index: 0,
            name: 'motor.a',
            ty: 1,
            apply: 0,
            unit: '',
            min: 0,
            max: 100,
          ),
        ],
      );
      addTearDown(state.dispose);
      var read = false;
      state.onParamReset = (names) async =>
          throw const FrbError(code: 4, message: 'locked');
      state.onParamRead = (name) async {
        read = true;
        return const ParamValueDto(ty: 1, raw: 1);
      };

      final ok = await state.resetFactory();

      expect(ok, isFalse);
      expect(state.lastErrorCode, 4);
      expect(read, isFalse);
      expect(state.requestFailures, 1);
    });
  });

  group('数据三态 freshnessOf', () {
    test('从未更新 → unknown；刚更新 → live', () {
      final state = AppState.test();
      addTearDown(state.dispose);

      expect(state.freshnessOf('status_tile_VBUS'), Freshness.unknown);

      state.seedFreshness('status_tile_VBUS', DateTime.now());

      expect(state.freshnessOf('status_tile_VBUS'), Freshness.live);
    });

    test('超过 100ms（约 5 个 1kHz 批）未更新 → stale', () {
      final state = AppState.test();
      addTearDown(state.dispose);

      state.seedFreshness(
        'status_tile_I_IN',
        DateTime.now().subtract(const Duration(milliseconds: 200)),
      );

      expect(state.freshnessOf('status_tile_I_IN'), Freshness.stale);
    });

    test('阈值边界：90ms 仍 live，110ms 转 stale', () {
      final state = AppState.test();
      addTearDown(state.dispose);

      state.seedFreshness(
        'rtt',
        DateTime.now().subtract(const Duration(milliseconds: 90)),
      );
      expect(state.freshnessOf('rtt'), Freshness.live);

      state.seedFreshness(
        'rtt',
        DateTime.now().subtract(const Duration(milliseconds: 110)),
      );
      expect(state.freshnessOf('rtt'), Freshness.stale);
    });

    test('带 status 的测试构造令瓦片 live；无 status 则 unknown', () {
      final withStatus = AppState.test(status: makeStatus());
      addTearDown(withStatus.dispose);
      expect(withStatus.freshnessOf('status_tile_I_IN'), Freshness.live);

      final bare = AppState.test();
      addTearDown(bare.dispose);
      expect(bare.freshnessOf('status_tile_I_IN'), Freshness.unknown);
    });

    test('断连清空时间戳 → 全体 unknown', () async {
      final state = AppState.test(status: makeStatus());
      addTearDown(state.dispose);
      state.seedFreshness('rtt', DateTime.now());

      await state.disconnect();

      expect(state.freshnessOf('status_tile_I_IN'), Freshness.unknown);
      expect(state.freshnessOf('rtt'), Freshness.unknown);
    });

    test('连接态测试构造令 CRC/RESYNC/RETRY/帧 计数 live', () {
      final state = AppState.test(connected: true);
      addTearDown(state.dispose);

      for (final key in const <String>[
        AppState.keyCrc,
        AppState.keyResync,
        AppState.keyRetry,
        AppState.keyFrames,
      ]) {
        expect(state.freshnessOf(key), Freshness.live, reason: key);
      }
    });

    test('staleStatusTiles 只列出已失效的瓦片', () {
      final state = AppState.test(status: makeStatus());
      addTearDown(state.dispose);
      state.seedFreshness(
        'status_tile_I_IN',
        DateTime.now().subtract(const Duration(seconds: 3)),
      );

      expect(state.staleStatusTiles, <String>['status_tile_I_IN']);
    });
  });

  group('chartHistory 60s 环形历史', () {
    test('recordHistory 追加样本，超过 60k 丢弃最旧', () {
      final state = AppState.test();
      addTearDown(state.dispose);

      for (var i = 0; i < 60005; i++) {
        state.recordHistory(makeStatus(iU: i.toDouble()));
      }

      expect(state.chartHistory.len, ChartHistory.capacity);
      expect(ChartHistory.capacity, 60000);
      expect(state.chartHistory.channelAt(0, 0), 5.0);
      expect(
        state.chartHistory.channelAt(0, state.chartHistory.len - 1),
        60004.0,
      );
    });

    test('AppState.test 可注入 history（默认空）', () {
      final injected = AppState.test(
        history: <StatusDto>[makeStatus(iU: 1), makeStatus(iU: 2)],
      );
      addTearDown(injected.dispose);
      expect(injected.chartHistory.len, 2);
      expect(injected.chartHistory.channelAt(0, 1), 2.0);

      final bare = AppState.test();
      addTearDown(bare.dispose);
      expect(bare.chartHistory.isEmpty, isTrue);
    });

    test('disconnect 清空 chartHistory', () async {
      final state = AppState.test(history: <StatusDto>[makeStatus(iU: 1)]);
      addTearDown(state.dispose);

      await state.disconnect();

      expect(state.chartHistory.isEmpty, isTrue);
    });
  });

  group('1kHz 批注入', () {
    test('一批样本全部入环形，status 取批内最新', () {
      final state = AppState.test();
      addTearDown(state.dispose);

      state.feedBatch(
        StatusBatchDto(
          samples: <StatusDto>[
            makeStatus(iU: 1),
            makeStatus(iU: 2),
            makeStatus(iU: 3),
          ],
          seq: BigInt.from(1),
        ),
      );

      expect(state.chartHistory.len, 3);
      expect(state.status!.iU, 3);
    });

    test('节流上限常量为 120 Hz（≥ 屏幕 vsync 的通知窗口）', () {
      expect(kUiRefreshHz, 120);
    });

    testWidgets('UI 刷新节流：120 Hz 窗口内喂 10 批 → notify ≤ 1 次', (tester) async {
      final state = AppState.test();
      var notifies = 0;
      state.addListener(() => notifies++);

      for (var b = 0; b < 10; b++) {
        state.feedBatch(
          StatusBatchDto(
            samples: <StatusDto>[
              for (var i = 0; i < 16; i++) makeStatus(iU: i.toDouble()),
            ],
            seq: BigInt.from(b + 1),
          ),
        );
      }

      // Data within the batch is applied immediately ...
      expect(state.chartHistory.len, 160);
      // ... but notifications are coalesced onto the 120 Hz (~8 ms) tick.
      await tester.pump(const Duration(milliseconds: 9));
      expect(notifies, lessThanOrEqualTo(1));

      // Dispose inside the body: the pending periodic timer would otherwise
      // trip the widget tester's end-of-test timer check.
      state.dispose();
    });

    testWidgets('批次通知最终送达（120 Hz 一次）', (tester) async {
      final state = AppState.test();
      var notifies = 0;
      state.addListener(() => notifies++);

      state.feedBatch(
        StatusBatchDto(
          samples: <StatusDto>[makeStatus(iU: 1)],
          seq: BigInt.one,
        ),
      );
      expect(notifies, 0);

      await tester.pump(const Duration(milliseconds: 9));
      expect(notifies, greaterThanOrEqualTo(1));

      state.dispose();
    });

    test('seq 非连续时计数丢批，连续则不计', () {
      final state = AppState.test();
      addTearDown(state.dispose);

      state.feedBatch(
        StatusBatchDto(samples: <StatusDto>[makeStatus()], seq: BigInt.from(1)),
      );
      state.feedBatch(
        StatusBatchDto(samples: <StatusDto>[makeStatus()], seq: BigInt.from(2)),
      );
      expect(state.droppedBatches, 0);

      // Jump 2 -> 6: batches 3, 4, 5 never arrived.
      state.feedBatch(
        StatusBatchDto(samples: <StatusDto>[makeStatus()], seq: BigInt.from(6)),
      );
      expect(state.droppedBatches, 3);
    });

    test('注入 batch 流后 connect 订阅，批到达即刷新', () async {
      final controller = StreamController<StatusBatchDto>();
      addTearDown(controller.close);
      final state = AppState.test(batch: controller.stream);
      addTearDown(state.dispose);
      state.onConnect = (addr) async => (1, 0, 0x03, 'G6618 Motor Controller');

      await state.connect('127.0.0.1:9000');
      expect(state.connected, isTrue);

      controller.add(
        StatusBatchDto(
          samples: <StatusDto>[makeStatus(iU: 7)],
          seq: BigInt.one,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(state.status!.iU, 7);
      expect(state.freshnessOf(AppState.statusTileKey('I_IN')), Freshness.live);

      await state.disconnect();
      expect(state.chartHistory.isEmpty, isTrue);
      expect(state.droppedBatches, 0);
    });
  });

  group('rtt 往返实测（EMA α=0.2）', () {
    test('首个样本直接采用，后续样本指数平滑', () {
      final state = AppState.test();
      addTearDown(state.dispose);

      state.recordRtt(100);
      expect(state.rttMs, closeTo(100, 1e-6));

      state.recordRtt(200);
      expect(state.rttMs, closeTo(120, 1e-6));
    });

    test('断连清空 rttMs', () async {
      final state = AppState.test();
      addTearDown(state.dispose);
      state.recordRtt(50);

      await state.disconnect();

      expect(state.rttMs, isNull);
    });
  });
}

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../bridge/frb/api.dart' as frb;
import '../bridge/frb/dfu.dart' as frb_dfu;
import '../bridge/frb/serial_terminal.dart' as frb_serial;
import 'param_policy.dart';
import '../widgets/chart_history.dart';
import '../widgets/stale_gate.dart' show Freshness;

// Re-exported so the UI layer depends only on AppState (ui -> state -> bridge)
// and never imports the generated bridge code directly.
export 'param_policy.dart';
export '../bridge/frb/api.dart'
    show
        BootInfoDto,
        DfuProgressDto,
        FirmwareInfoDto,
        ParamMetaDto,
        ParamValueDto,
        StatusBatchDto,
        StatusDto,
        TuneStatusDto,
        StatsDto,
        UsbDeviceDto;
export '../bridge/frb/dfu.dart' show DfuDeviceDto;
export '../bridge/frb/serial_terminal.dart' show SerialPortDto;

/// UI refresh ceiling for batched telemetry [Hz]: the coalescing timer fires
/// every `1000 / kUiRefreshHz` ms (8 ms at 120 Hz), so at most this many
/// notifications per second reach the widget tree no matter how fast batches
/// arrive. At 120 Hz the ceiling sits at or above the panel's own vsync
/// (60–120 Hz), so the waveform tracks the 1 kHz feed within one rendered
/// frame; the higher data rate only piles up work Flutter already coalesces
/// per frame, it does not force extra repaints. The 1 kHz sample feed still
/// lands in [AppState.chartHistory] in full; the waveform follows each
/// notification, while the numeric readouts keep their own 5 Hz throttle.
const int kUiRefreshHz = 120;

class PidSnapshot {
  const PidSnapshot(
    this.active,
    this.saved,
    this.baseline,
    this.defaults,
    this.revision,
    this.status,
    this.dirty,
    this.sources,
    this.invalid,
  );
  final List<double> active, saved, baseline, defaults;
  final int revision, status, dirty, sources, invalid;
  bool get editing => (status & (1 << 20)) != 0;
  String origin(int index) => const [
    '固件 YAML',
    'FCUR',
    'CAN',
    'USB',
    '终端',
    '导入 YAML',
    '旧参数',
    '未知',
  ][(sources >> (index * 3)) & 7];
  static const names = [
    'software.control.current_loop.kp',
    'software.control.current_loop.ki',
    'software.control.current_loop.kd',
    'software.control.speed_loop.kp',
    'software.control.speed_loop.ki',
    'software.control.speed_loop.kd',
    'software.control.position_loop.pos_gain',
    'software.control.position_loop.ki',
    'software.control.position_loop.kd',
  ];
  static List<double> page(frb.TuneStatusDto dto) => [
    dto.progress,
    dto.f0,
    dto.f1,
    dto.f2,
    dto.f3,
    dto.f4,
    dto.f5,
    dto.f6,
    dto.f7,
  ];
  static int encode(double v) => (ByteData(4)..setFloat32(0, v)).getUint32(0);
  static double decode(int raw) =>
      (ByteData(4)..setUint32(0, raw)).getFloat32(0);
}

/// App-wide observable state.
///
/// Holds the connection state plus the device-side statistics that the
/// persistent status bar shows. Parameter table, status snapshot and control
/// state are added by later tasks.
class AppState extends ChangeNotifier {
  AppState();

  bool connected = false;
  String lastError = '';

  /// Device-side code of [lastError], or -1 when unavailable.
  int lastErrorCode = -1;

  String deviceName = '';
  String _transport = '';
  String get transport => connected ? _transport : '';
  double? get reducerRatio => _paramDouble('motor.reducer_ratio');

  /// PROTO_INFO handshake fields: protocol version and capability bitmask.
  int protoMajor = 0;
  int protoMinor = 0;
  int capabilities = 0;

  // 只读运行时节点号；software.can.can_id 是拨码失败的备用值，不能用于显示。
  int? _canNodeId;
  int? get canNodeId => transport == 'USB' ? _canNodeId : null;
  bool get supportsPid => (capabilities & 0x40) != 0;
  PidSnapshot? pid;
  int? _stagedPidVersion;
  int _pidSerial = 0;
  bool _pidReading = false;
  bool pidWriting = false;
  @visibleForTesting
  Future<frb.TuneStatusDto> Function(int op, List<double> args)? onPidRequest;
  Future<frb.TuneStatusDto> _pidRequest(
    int op, [
    List<double> args = const [],
  ]) =>
      onPidRequest?.call(op, args) ??
      frb.tuneControl(op: op, kind: 5, args: args);

  /// 仅在版本变化后读取后三页，跨版本/跨连接的快照不得进入 UI。
  Future<bool> refreshPid({bool background = false}) async {
    if (!supportsPid ||
        !connected ||
        (background && (_pidReading || pidWriting || loadingParams))) {
      return false;
    }
    final session = sessionStart;
    final ticket = ++_pidSerial;
    bool stale() =>
        _disposed ||
        !connected ||
        session != sessionStart ||
        ticket != _pidSerial;
    _pidReading = true;
    try {
      for (var attempt = 0; attempt < 2; attempt++) {
        final first = await _pidRequest(0x10);
        if (stale()) return false;
        if (first.kind != 5 || first.elapsedMs == 0) {
          throw const FormatException('PID 协议版本错误');
        }
        final cached = pid;
        if (background &&
            cached != null &&
            cached.revision == first.elapsedMs &&
            cached.status == first.u0) {
          return true;
        }
        final pages = [PidSnapshot.page(first)];
        for (var op = 0x11; op <= 0x13; op++) {
          final r = await _pidRequest(op);
          if (stale()) return false;
          if (r.kind != 5 ||
              r.elapsedMs != first.elapsedMs ||
              first.u0 != r.u0) {
            break;
          }
          pages.add(PidSnapshot.page(r));
        }
        if (pages.length != 4) continue;
        if (pages.expand((e) => e).any((v) => !v.isFinite)) {
          throw const FormatException('PID 非有限值');
        }
        pid = PidSnapshot(
          pages[0],
          pages[1],
          pages[2],
          pages[3],
          first.elapsedMs,
          first.u0,
          first.u1,
          first.u2,
          first.u3,
        );
        for (var i = 0; i < 9; i++) {
          final name = PidSnapshot.names[i];
          values[name] = frb.ParamValueDto(
            ty: _metaOf(name)?.ty ?? 0,
            raw: PidSnapshot.encode(pages[0][i]),
          );
        }
        notifyListeners();
        return true;
      }
      throw const FormatException('读取期间参数发生变化');
    } catch (e) {
      if (!stale()) {
        pid = null;
        for (final name in PidSnapshot.names) {
          values.remove(name);
        }
        if (!background) return _reject('PID 回读失败：$e');
        notifyListeners();
      }
      return false;
    } finally {
      if (ticket == _pidSerial) _pidReading = false;
    }
  }

  Future<bool> changePid(
    int op,
    int mask,
    int revision, {
    List<double>? next,
    int source = 3,
  }) async {
    if (!supportsPid ||
        pidWriting ||
        !confirmedIdle ||
        stopping ||
        firmwareBusy ||
        clearingFaults) {
      return _reject('请确认已停机、无故障且没有其他写入');
    }
    if (pid?.revision != revision || pid!.editing) {
      return _reject('PID 版本已变化或 CAN 正在编辑，请重新读取');
    }
    if (mask <= 0 ||
        mask > 511 ||
        op < 0x20 ||
        op > 0x24 ||
        (op <= 0x21 && (next?.length != 9 || next!.any((v) => !v.isFinite)))) {
      return _reject('PID 掩码或数值无效');
    }
    final session = sessionStart;
    bool stale() => _disposed || !connected || session != sessionStart;
    pidWriting = true;
    ++_pidSerial;
    _pidReading = false;
    notifyListeners();
    try {
      final r = await _pidRequest(op, [
        (revision & 65535).toDouble(),
        (revision >> 16).toDouble(),
        mask.toDouble(),
        source.toDouble(),
        if (op <= 0x21) ...next!,
      ]);
      if (stale()) return false;
      if (!await refreshPid() || stale()) return false;
      final actual = pid!;
      if (r.kind != 5 ||
          r.elapsedMs != actual.revision ||
          actual.revision != revision + 1) {
        return _reject('提交后版本已变化，请核对最新值');
      }
      for (var i = 0; i < 9; i++) {
        if ((mask & (1 << i)) == 0) continue;
        final target = op == 0x23
            ? actual.baseline[i]
            : op == 0x22
            ? actual.saved[i]
            : op == 0x24
            ? actual.active[i]
            : next![i];
        if (PidSnapshot.encode(actual.active[i]) !=
                PidSnapshot.encode(target) ||
            (op != 0x20 &&
                (actual.saved[i] != actual.active[i] ||
                    (actual.dirty & (1 << i)) != 0))) {
          return _reject('PID 回读不一致：${PidSnapshot.names[i]}');
        }
      }
      _clearError();
      return true;
    } catch (e) {
      if (stale()) return false;
      await refreshPid();
      if (stale()) return false;
      return _reject('PID 提交未确认，请核对版本、OFF、模型和限值：$e');
    } finally {
      pidWriting = false;
      if (!_disposed) notifyListeners();
    }
  }

  bool get supportsProtection => (capabilities & 0x80) != 0;
  int? _protection;
  int _knownFaults = 0;
  int _limits = 0;
  int _events = 0;
  int? _shadow;
  bool _readingProtection = false;
  Timer? _heartbeatTimer;
  int _heartbeat = 0;
  bool _sendingHeartbeat = false;

  // 未被此次诊断覆盖的新故障仍按阻塞处理，老固件保留原有联锁。
  bool get hasProtection => supportsProtection && _protection != null;
  int get blockingFaults => hasProtection
      ? (_protection! & 0x3fff) | (deviceFaults & ~_knownFaults)
      : deviceFaults;
  int get clearReason => ((_protection ?? 0) >> 25) & 7;
  bool get sensorWarning => hasProtection && ((_limits >> 16) != 0 || (_protection! & (1 << 28)) != 0);

  String get protectionSummary {
    final word = _protection;
    if (word == null) return '保护诊断未就绪';
    final stats = _shadow;
    String count(int raw) => raw == 1023 ? '≥1023' : raw.toString();
    final estimate = stats == null
        ? '无影子统计'
        : (stats >> 30) != 1
        ? '未知保护表版本'
        : '设计表 v1 · 仅告警事件按原策略统计（非实际动作）\n'
          '降额 ${count(stats & 1023)} / 保持 ${count((stats >> 10) & 1023)} / 停机 ${count((stats >> 20) & 1023)}';
    final action = const ['WARN', 'DERATE', 'HOLD', 'STOP', 'TRIP'];
    final index = (word >> 19) & 7;
    final owner = const ['无', 'CAN', 'USB', '本地'][(word >> 17) & 3];
    final armed = [for (var i = 0; i < 3; i++)
      if (word & (1 << (14 + i)) != 0) 'UVW'[i]].join();
    final conditions = [
      if ((word & (1 << 28)) != 0) '静态高负载',
      if ((word & (1 << 29)) != 0) '再生限幅',
      if ((word & (1 << 30)) != 0) '速度限幅',
    ];
    final why = const ['允许', '门驱仍开', '未冷却', '等待连续有效转子角', '检查电流、母线和采样'];
    String hex(int v) => '0x${v.toRadixString(16).toUpperCase()}';
    String sensor(int shift) {
      final flags = (_limits >> shift) & 255;
      if (flags == 0) return '正常';
      return [if (flags & 1 != 0) '无效', if (flags & 2 != 0) '低轨',
        if (flags & 4 != 0) '高轨', if (flags & 8 != 0) '温度高',
        if (flags & 16 != 0) '码值不变', if (flags & 32 != 0) '过温'].join(' / ');
    }
    return '''策略  ${word & (1 << 22) != 0 ? '全策略' : '最低保护'}    动作  ${index < action.length ? action[index] : '未知'}
控制源  $owner${word & (1 << 24) != 0 ? '（已超时）' : ''}
WDOG 已布防  ${armed.isEmpty ? '无' : armed}    电流零点  ${word & (1 << 23) != 0 ? '有效' : '未确认'}
当前  ${hex(status?.faultFlags ?? 0)}    锁存  ${hex(latchedFlags)}
阻塞  ${hex(blockingFaults)}    清错  ${clearReason < why.length ? why[clearReason] : '未知'}
首故障  ${hex(_events & 0xffff)}    最近  ${hex(_events >> 16)}
电流上限  ${((_limits & 65535) / 100).toStringAsFixed(2)} A
运动限制  ${conditions.isEmpty ? "无" : conditions.join(" / ")}
NTC0  ${sensor(16)}    NTC1  ${sensor(24)}
$estimate
最低保护下通信超时只告警，不自动停车。''';
  }

  Future<void> refreshProtection() async {
    if (!supportsProtection || !connected || _readingProtection) return;
    final session = sessionStart;
    final epoch = _faultEpoch;
    final observed = deviceFaults;
    bool stale() => _disposed || !connected || session != sessionStart || epoch != _faultEpoch;
    _readingProtection = true;
    try {
      Future<int> field(String key) async {
        final value = await _readParam('runtime.protection.$key');
        if (value.ty != 1 || stale()) throw StateError('无效保护快照');
        return value.raw;
      }
      final limits = await field('limits');
      final events = await field('history');
      final word = await field('state');
      final projection = (word & (1 << 31)) != 0 ? await field('shadow') : null;
      if (stale()) return;
      _limits = limits;
      _events = events;
      _shadow = projection;
      _knownFaults = observed;
      _protection = word;
      if (((word >> 17) & 3) != 2 && !motorRunning) _heartbeatTimer?.cancel();
    } catch (_) {
      if (!stale()) _protection = null;
    } finally {
      _readingProtection = false;
    }
  }

  void _startHeartbeat() {
    if (!supportsProtection || !connected || (_heartbeatTimer?.isActive ?? false)) return;
    final session = sessionStart;
    _heartbeatTimer = Timer.periodic(const Duration(milliseconds: 250), (timer) async {
      if (_disposed || !connected || session != sessionStart || _disconnecting) {
        timer.cancel();
        return;
      }
      if (_sendingHeartbeat || firmwareBusy || stopping) return;
      _sendingHeartbeat = true;
      try {
        await _writeParam('runtime.usb.heartbeat', 1, ++_heartbeat);
      } catch (_) {
        // 不重发运动目标；只报告心跳失败，等待下一周期。
        if (!_disposed && connected && session == sessionStart && motorRunning) {
          lastError = 'USB 控制心跳未确认';
          notifyListeners();
        }
      } finally {
        _sendingHeartbeat = false;
      }
    });
  }

  bool get supportsCanNodeId => (capabilities & 0x20) != 0;

  Future<void> _readCanNodeId() async {
    final session = sessionStart;
    try {
      final value = await _readParam('runtime.can.node_id');
      if (_disposed || !connected || session != sessionStart) return;
      if (value.ty == 1 && value.raw >= 0 && value.raw <= 15) {
        _canNodeId = value.raw;
        notifyListeners();
      }
    } catch (_) {
      // 可选查询失败不阻塞连接；下一次读参数时重试。
    }
  }

  /// Wall-clock start of the current connection session; null when
  /// disconnected.
  DateTime? sessionStart;

  /// Elapsed time since [sessionStart], refreshed by the 500 ms stats poll.
  /// Null while disconnected so the top bar can honestly show `—`.
  Duration? sessionUptime;

  /// Round-trip time of the last `statsGet`, in milliseconds. Measured around
  /// the bridge call and smoothed with an EMA (α = [rttEmaAlpha]); null while
  /// disconnected so the UI honestly shows `—`.
  double? rttMs;

  /// EMA smoothing factor for [rttMs]: each sample moves the estimate 20%.
  static const double rttEmaAlpha = 0.2;

  /// A live value that has not been refreshed for longer than this degrades to
  /// [Freshness.stale]. With a 1 kHz feed (one sample per 1 ms tick) this is
  /// roughly a hundred missed ticks — tight enough that a stalled watch shows
  /// up promptly (design-system §6 rule 2).
  static const Duration kStaleAfter = Duration(milliseconds: 100);

  /// Freshness key of a status tile; matches the `status_zone.dart` widget keys
  /// (`status_tile_<tile>`).
  static String statusTileKey(String tile) => 'status_tile_$tile';

  /// Freshness key of the measured STATUS_GET round-trip time.
  static const String keyRtt = 'rtt';

  /// Freshness key of the device CRC-error counter (`stats.crcErrors`).
  static const String keyCrc = 'crc';

  /// Freshness key of the device reconnect counter (`stats.reconnects`).
  static const String keyResync = 'resync';

  /// Freshness key of the failed-request counter.
  static const String keyRetry = 'retry';

  /// Freshness key of the client-side frame attempt counter (`stats.attempts`).
  static const String keyFrames = 'frames';

  /// Every status tile freshness key, in `status_zone.dart` order.
  ///
  /// The five status tiles are VBUS / I_IN / P_IN / NTC (PCB) / NTC_STATOR;
  /// the two encoder angles keep their keys for [EncoderZone] gating and
  /// F_ELEC keeps its key for the [ScopeZone] phase/frequency panel.
  static const List<String> statusTileKeys = <String>[
    'status_tile_VBUS',
    'status_tile_I_IN',
    'status_tile_P_IN',
    'status_tile_NTC',
    'status_tile_NTC_STATOR',
    'status_tile_ENC_R',
    'status_tile_ENC_O',
    'status_tile_F_ELEC',
  ];

  /// Last-updated wall clock per [freshnessOf] key. Absent = never read.
  final Map<String, DateTime> _freshAt = {};

  /// Device-side counters, refreshed by the 500 ms status poll.
  int reconnects = 0;
  int crcErrors = 0;

  /// Client-side frame attempt counter (`stats.attempts`).
  int attempts = 0;

  /// Client-side count of failed polls / requests.
  int requestFailures = 0;

  bool _firmwareBusy = false;
  bool get firmwareBusy => _firmwareBusy;
  set firmwareBusy(bool value) {
    if (_firmwareBusy == value) return;
    _firmwareBusy = value;
    if (!_disposed) notifyListeners();
  }

  (int, int)? expectedBoot;
  String? get bootCheck {
    final expected = expectedBoot;
    if (expected == null) return null;
    final boot = bootInfo;
    if (!connected || boot == null) return 'RECONNECT · REFRESH';
    if (boot.runningSlot != expected.$1 || boot.version != expected.$2) {
      return 'SLOT / VERSION MISMATCH';
    }
    if (boot.activeSlot != expected.$1 || boot.confirmed != 1) {
      return 'PENDING CONFIRM';
    }
    return 'SLOT + VERSION MATCH';
  }

  /// Boot metadata from the application (A/B slot, version, retry state).
  frb.BootInfoDto? bootInfo;

  Future<void> refreshBootInfo() async {
    if (_disposed) return;
    final session = sessionStart;
    if (!connected) {
      bootInfo = null;
    } else {
      try {
        final info = await frb.bootInfo();
        if (_disposed || !connected || session != sessionStart) return;
        bootInfo = info;
      } catch (e) {
        if (_disposed || session != sessionStart) return;
        bootInfo = null;
        _recordFailure(e);
      }
    }
    notifyListeners();
  }

  /// G6618 DFU bootloader devices (34B7:6619).
  List<frb_dfu.DfuDeviceDto> dfuDevices = [];

  /// True while [refreshDfuDevices] is scanning.
  bool loadingDfuDevices = false;

  Future<void> refreshDfuDevices() async {
    if (_disposed || loadingDfuDevices) return;
    loadingDfuDevices = true;
    notifyListeners();
    try {
      dfuDevices = await frb.dfuDevices();
    } catch (e) {
      dfuDevices = [];
      _recordFailure(e);
    }
    loadingDfuDevices = false;
    if (!_disposed) notifyListeners();
  }

  /// Parse and verify a selected G6618 slot image locally.
  Future<frb.FirmwareInfoDto?> inspectFirmware(String path) async {
    try {
      return await frb.inspectFirmware(path: path);
    } catch (e) {
      _recordFailure(e);
      return null;
    }
  }

  /// Native DFU flash with per-block progress events.
  Stream<frb.DfuProgressDto> flashDfuProgress(String serial, String path) =>
      frb.dfuFlashWithProgress(serial: serial, path: path);

  /// Native in-process DFU flash. Returns the bridge summary on success.
  Future<String?> flashDfu(String serial, String path) async {
    try {
      return await frb.dfuFlash(serial: serial, path: path);
    } catch (e) {
      _recordFailure(e);
      return null;
    }
  }

  /// Host serial ports available to the terminal page.
  List<frb_serial.SerialPortDto> serialPorts = [];

  /// True while [refreshSerialPorts] is scanning the host.
  bool loadingSerialPorts = false;

  /// Refreshes the COM/serial port list for the terminal page.
  Future<void> refreshSerialPorts() async {
    if (_disposed || loadingSerialPorts) return;
    loadingSerialPorts = true;
    notifyListeners();
    try {
      serialPorts = await frb.serialPorts();
    } catch (e) {
      serialPorts = [];
      _recordFailure(e);
    }
    loadingSerialPorts = false;
    if (!_disposed) notifyListeners();
  }

  /// Opens a raw serial stream. The returned byte stream is deliberately
  /// unparsed; the terminal view owns ANSI/VT100 rendering.
  Stream<Uint8List> openSerial(String portName, int baud) {
    return frb.serialOpen(portName: portName, baud: baud);
  }

  Future<bool> writeSerial(List<int> data) async {
    try {
      await frb.serialWrite(data: data);
      return true;
    } catch (e) {
      _recordFailure(e);
      return false;
    }
  }

  Future<void> closeSerial() async {
    try {
      await frb.serialClose();
    } catch (e) {
      _recordFailure(e);
    }
    if (!_disposed) notifyListeners();
  }

  /// Connected G6618 application devices discovered over WinUSB bulk.
  List<frb.UsbDeviceDto> usbDevices = [];

  /// True while [refreshUsbDevices] is scanning USB.
  bool loadingUsbDevices = false;

  /// Refreshes the WinUSB device list. Failures are recorded in [lastError]
  /// but never disturb an active connection.
  Future<void> refreshUsbDevices() async {
    if (_disposed || loadingUsbDevices) return;
    loadingUsbDevices = true;
    notifyListeners();
    try {
      usbDevices = await frb.usbDevices();
    } catch (e) {
      usbDevices = [];
      _recordFailure(e);
    }
    loadingUsbDevices = false;
    if (!_disposed) notifyListeners();
  }

  /// Metadata for every device parameter, loaded via [loadMetas].
  List<frb.ParamMetaDto> metas = [];

  /// Last known value of each parameter, keyed by name.
  final Map<String, frb.ParamValueDto> values = {};

  /// 服务端没有逐项持久化标志，按已核对的固件路径标注，不使用暂存的 storage。
  ParamPolicy policyFor(frb.ParamMetaDto meta) => ParamPolicy.resolve(
    meta,
    storage: values['software.storage']?.raw,
    firmware: bootInfo?.version,
    capabilities: capabilities,
    simulator: transport == 'TCP',
  );

  WriteSummary stagedSummary({Set<String>? only}) => WriteSummary([
    for (final name in staged.keys)
      if (only == null || only.contains(name))
        if (_metaOf(name) case final meta?)
          policyFor(meta)
        else
          const ParamPolicy(Retention.unknown, '未确认', '缺少元数据'),
  ]);

  /// Parameter edits staged locally for the next [writeStaged], keyed by name to
  /// the raw value in the parameter's own [ParamMetaDto.ty] encoding. Nothing
  /// reaches the device until [writeStaged] runs, so the UI can show an
  /// `old → new` comparison before committing.
  final Map<String, int> staged = {};

  /// Legacy alias for panels outside the parameter page (bottom bar / motor
  /// drive readouts): the names currently staged for writing.
  Set<String> get dirty => staged.keys.toSet();

  /// True while [loadMetas] is in flight.
  bool loadingParams = false;

  /// Latest device status sample; the newest sample of the last batch, so a
  /// tile read here is current to within one ~1 ms tick. Cleared on
  /// [disconnect].
  frb.StatusDto? status;

  /// Human-readable snapshot for the overview numbers. Updated at ~10 Hz so
  /// the KPI digits do not flicker at the 1 kHz sampling rate; the waveform
  /// panels keep using [status] / [chartHistory] at full refresh.
  frb.StatusDto? overviewStatus;
  double? overviewRpmRotor;
  double? overviewRpmOutput;
  DateTime? _lastOverviewAt;

  /// EMA smoothing factor for the angular-speed estimates ([rpmRotor] /
  /// [rpmOutput]): each accepted sample moves the estimate 15%.
  static const double rpmEmaAlpha = 0.15;

  /// Sliding window over which the angular-speed derivative is taken. The rpm
  /// is the unwrapped angle swept across this window divided by its elapsed
  /// time, so a single late/dropped sample cannot spike the estimate (design
  /// intent: the readout stays steady under a 1 kHz feed with jitter).
  static const Duration kRpmWindow = Duration(milliseconds: 100);

  /// A longer interval between angle samples than this is a discontinuity (a
  /// stalled or coalesced feed): the sample window is restarted. The **estimate
  /// itself is preserved** — an em dash is reserved for "never had a valid
  /// sample", never for a momentary gap.
  static const Duration kRpmMaxGap = Duration(milliseconds: 500);

  /// Rotor angular-speed estimator; [rpmRotor] reads its EMA.
  final _AngularSpeedTracker _rotorSpeed = _AngularSpeedTracker(
    window: kRpmWindow,
    maxGap: kRpmMaxGap,
    alpha: rpmEmaAlpha,
  );

  /// Output-shaft angular-speed estimator; [rpmOutput] reads its EMA.
  final _AngularSpeedTracker _outputSpeed = _AngularSpeedTracker(
    window: kRpmWindow,
    maxGap: kRpmMaxGap,
    alpha: rpmEmaAlpha,
  );

  /// Wall-clock source for the angle-difference derivative. Overridable in
  /// tests so rpm can be driven without sleeping on the real clock.
  @visibleForTesting
  DateTime Function() clock = DateTime.now;

  /// INPUT CURRENT estimate [A] derived host-side from the three phase currents
  /// and the modulation depth (`i_in = 1.5 · m · I_rms`), under a unity
  /// power-factor assumption. **EST** — never a measurement; null until a
  /// status sample exists (honest `—`).
  double? get iInEst {
    final sample = status;
    return sample == null
        ? null
        : deriveIIn(sample.iU, sample.iV, sample.iW, sample.modPct);
  }

  /// INPUT POWER estimate [W] (`vbus · i_in`). **EST**; null without a status.
  double? get pInEst {
    final sample = status;
    final current = iInEst;
    return (sample == null || current == null)
        ? null
        : derivePIn(sample.vbus, current);
  }

  /// STATOR TEMPERATURE estimate [°C] (`ntc + 8 · (I_rms/10)²`), a
  /// demonstration thermal coefficient. **EST**; null without a status.
  double? get ntcStatorEst {
    final sample = status;
    return sample == null
        ? null
        : deriveNtcStator(sample.ntcTemp, sample.iU, sample.iV, sample.iW);
  }

  /// Rotor angular speed estimate [rpm] from the sliding-window unwrapped angle
  /// difference, EMA-smoothed. **EST**; null only before the first valid
  /// sample — a gap holds the previous estimate rather than blanking it.
  double? get rpmRotor => _rotorSpeed.ema;

  /// Output-shaft angular speed estimate [rpm]; **EST**; null as [rpmRotor].
  double? get rpmOutput => _outputSpeed.ema;

  /// Flat, timestamped 60 s ring of the three phase currents, appended once per
  /// batch by the 1 kHz watch (one sample per 1 ms tick). Drives the ScopeZone
  /// trend chart — a 1 kHz, [ChartHistory.capacity]-sample preview, not the
  /// reserved `STREAM_SUB` stream. Cleared on [disconnect].
  final ChartHistory chartHistory = ChartHistory();

  /// Appends [snapshot] to [chartHistory].
  @visibleForTesting
  void recordHistory(frb.StatusDto snapshot) {
    chartHistory.pushBatch(<frb.StatusDto>[snapshot]);
  }

  /// Batch seq of the last accepted frame, used for gap detection.
  BigInt? _lastSeq;

  /// Number of batches the device seq counter shows as missing (a gap in the
  /// monotonic `seq`). Reset per connection.
  int droppedBatches = 0;

  /// Active subscription to the 1 kHz status watch; null while disconnected or
  /// when the bridge does not provide the watch.
  StreamSubscription<frb.StatusBatchDto>? _batchSub;

  /// Consecutive slow-poll failures before the transport is declared lost.
  int _linkFailures = 0;

  /// Sample rate requested from `start_status_watch` [Hz].
  static const int watchRateHz = 1000;

  /// Test-only replacement for the native watch stream. When set, [connect]
  /// subscribes to it instead of the bridge, so tests can push
  /// [frb.StatusBatchDto] frames and drive history / freshness.
  @visibleForTesting
  Stream<frb.StatusBatchDto>? batch;

  /// Applies one device batch: pushes every sample into [chartHistory], takes
  /// the batch's newest sample as [status], counts a seq gap and marks the UI
  /// dirty. Notifications are **coalesced** by [_markUiDirty] onto the
  /// [kUiRefreshHz] tick and never fire once per sample.
  void _applyBatch(frb.StatusBatchDto batch) {
    if (_disposed) return;
    _linkFailures = 0;
    chartHistory.pushBatch(batch.samples);
    if (batch.samples.isNotEmpty) {
      status = batch.samples.last;
      _sampleRevision++;
      if (_stopRevision != null &&
          _sampleRevision > _stopRevision! &&
          !motorRunning) {
        _stopRevision = null;
      }
      _updateSpeeds(batch.samples.last);
      _updateOverviewSnapshot(batch.samples.last);
      _markFresh(<String>[...statusTileKeys, keyRtt]);
      _clearError();
    }
    _trackSeqGap(batch.seq);
    _markUiDirty();
  }

  /// Refreshes the low-rate overview snapshot. Waveform/high-rate consumers
  /// still read [status], so this throttle only affects textual overview data.
  void _updateOverviewSnapshot(frb.StatusDto sample) {
    final now = clock();
    final previous = _lastOverviewAt;
    if (previous != null &&
        now.difference(previous) < const Duration(milliseconds: 100)) {
      return;
    }
    _lastOverviewAt = now;
    overviewStatus = sample;
    overviewRpmRotor = _rotorSpeed.ema;
    overviewRpmOutput = _outputSpeed.ema;
  }

  /// Advances the two angular-speed estimates from the newest [sample].
  void _updateSpeeds(frb.StatusDto sample) {
    final now = clock();
    _rotorSpeed.add(now, sample.encRotorDeg);
    final outDeg = sample.posRad == null
        ? sample.encOutputDeg
        : sample.posRad! * 180.0 / math.pi;
    _outputSpeed.add(now, outDeg);
  }

  /// Clears the angular-speed estimates and their sample windows (new session /
  /// disconnect).
  void _resetSpeeds() {
    _rotorSpeed.reset();
    _outputSpeed.reset();
  }

  /// Coalescing timer that flushes pending telemetry notifications.
  Timer? _uiTimer;

  /// True when new batched data has arrived since the last notification.
  bool _dirty = false;

  /// Marks telemetry dirty and lazily starts the [kUiRefreshHz] flush timer.
  void _markUiDirty() {
    _dirty = true;
    _uiTimer ??= Timer.periodic(
      Duration(microseconds: Duration.microsecondsPerSecond ~/ kUiRefreshHz),
      (_) => _flushUi(),
    );
  }

  /// Emits at most one notification per tick when data is pending.
  void _flushUi() {
    if (!_dirty || _disposed) return;
    _dirty = false;
    notifyListeners();
  }

  /// Stops the coalescing timer and drops any pending notification.
  void _stopUiTimer() {
    _uiTimer?.cancel();
    _uiTimer = null;
    _dirty = false;
  }

  /// Test seam feeding one batch through the production path.
  @visibleForTesting
  void feedBatch(frb.StatusBatchDto batch) => _applyBatch(batch);

  /// Counts missing batches from a monotonic [seq]: a jump of `n` adds `n - 1`.
  void _trackSeqGap(BigInt seq) {
    final previous = _lastSeq;
    if (previous != null && seq > previous + BigInt.one) {
      droppedBatches += (seq - previous - BigInt.one).toInt();
    }
    _lastSeq = seq;
  }

  /// Starts the 1 kHz status watch (or the injected [batch] stream in tests).
  /// A missing bridge binding is swallowed: the connection stays up and the
  /// tiles honestly degrade to `unknown` until the watch is available.
  void _startWatch() {
    _stopWatch();
    _lastSeq = null;
    droppedBatches = 0;
    _resetSpeeds();
    try {
      final stream = batch ?? frb.startStatusWatch(rateHz: watchRateHz);
      _batchSub = stream.listen(
        _applyBatch,
        onError: (Object error) {
          _handleLinkLost(error);
        },
        onDone: () {
          // An injected test stream closing is not a device loss.
          if (batch == null) _handleLinkLost();
        },
        cancelOnError: true,
      );
    } catch (_) {
      _batchSub = null;
    }
  }

  /// Public hook used by pages that intentionally reset the device into DFU.
  /// The app side must stop pretending the old USB session is still alive.
  void markLinkLost() => _handleLinkLost();

  /// Transport loss path shared by the 1 kHz watch, its onDone/onError and the
  /// slow poll watchdog. It clears the session so the shell honestly shows
  /// OFFLINE and the user has to press connect again.
  void _handleLinkLost([Object? error]) {
    if (_disposed || !connected) return;
    _stopPolling();
    _batchSub?.cancel();
    _batchSub = null;
    _stopUiTimer();
    try {
      frb.stopStatusWatch();
    } catch (_) {}
    if (error != null) {
      _recordFailure(error);
    } else {
      lastError = '设备已断开，请重新连接';
      lastErrorCode = -1;
    }
    _motionEpoch++;
    if (motorRunning || _sendingMotion || stopping) _motionLocked = true;
    _stopRevision = null;
    connected = false;
    deviceName = '';
    protoMajor = 0;
    protoMinor = 0;
    capabilities = 0;
    _canNodeId = null;
    _protection = null;
    sessionStart = null;
    sessionUptime = null;
    attempts = 0;
    rttMs = null;
    ctrlMode = 0;
    status = null;
    overviewStatus = null;
    overviewRpmRotor = null;
    overviewRpmOutput = null;
    _lastOverviewAt = null;
    latchedFlags = 0;
    bootInfo = null;
    metas = [];
    loadingParams = false;
    values.clear();
    pid = null;
    ++_pidSerial;
    _pidReading = false;
    staged.clear();
    _stagedPidVersion = null;
    chartHistory.clear();
    _lastSeq = null;
    droppedBatches = 0;
    _resetSpeeds();
    _freshAt.clear();
    notifyListeners();
  }

  /// Stops the watch: cancels the subscription, then asks the device to stop
  /// streaming. Safe to call repeatedly.
  void _stopWatch() {
    _batchSub?.cancel();
    _batchSub = null;
    try {
      frb.stopStatusWatch();
    } catch (_) {
      // Bridge watch unavailable; nothing to stop.
    }
  }

  /// Latched fault bitmask reported alongside [status].
  int latchedFlags = 0;

  /// Last control mode written through [setCtrlMode] — 1=torque / 2=speed /
  /// 3=angle; 0 until one is accepted. Recorded **locally** because protocol
  /// v1.1 exposes no mode read-back, so the UI must not imply a device echo.
  int ctrlMode = 0;

  /// Whether the motor is currently running; false until a status is read.
  bool get motorRunning => status?.motorRunning ?? false;

  /// Number of latched fault bits currently reported by the device.
  int get latchedCount {
    var bits = latchedFlags;
    var count = 0;
    while (bits != 0) {
      count += bits & 1;
      bits >>= 1;
    }
    return count;
  }

  /// Trust level of the live value behind [key] (design-system §6 rule 2).
  ///
  /// [Freshness.unknown] until the value has ever been read, [Freshness.live]
  /// within [staleAfter] of its last update, and [Freshness.stale] once that
  /// window has elapsed. This is the single place the tri-state is decided, so
  /// a failed poll can never keep passing an old value off as current.
  Freshness freshnessOf(String key) {
    final at = _freshAt[key];
    if (at == null) return Freshness.unknown;
    return DateTime.now().difference(at) > kStaleAfter
        ? Freshness.stale
        : Freshness.live;
  }

  /// Age of the live value behind [key], or null when never read.
  Duration? staleFor(String key) {
    final at = _freshAt[key];
    return at == null ? null : DateTime.now().difference(at);
  }

  /// Status-tile keys that have aged out to [Freshness.stale] (a failed poll).
  /// A never-read tile is not listed — unknown is not the same as stale.
  List<String> get staleStatusTiles => statusTileKeys
      .where((key) => freshnessOf(key) == Freshness.stale)
      .toList();

  /// Test-only: forces the last-updated time of [key] so staleness can be
  /// exercised without waiting on the wall clock.
  @visibleForTesting
  void seedFreshness(String key, DateTime at) => _freshAt[key] = at;

  /// Records a measured STATUS_GET round-trip time [ms], smoothed with an EMA
  /// (α = [rttEmaAlpha]). The first sample is adopted directly.
  @visibleForTesting
  void recordRtt(double ms) => _updateRtt(ms);

  void _updateRtt(double ms) {
    final previous = rttMs;
    rttMs = previous == null ? ms : previous + (ms - previous) * rttEmaAlpha;
  }

  /// Marks every key in [keys] as freshly updated at [at] (defaults to now).
  void _markFresh(Iterable<String> keys, [DateTime? at]) {
    final stamp = at ?? DateTime.now();
    for (final key in keys) {
      _freshAt[key] = stamp;
    }
  }

  /// True when the device interlock would accept a COMMIT: the motor is
  /// stopped and no fault is latched. Mirrors the firmware rule — stop the
  /// drive and clear latched faults before flushing parameters to flash.
  bool get commitAllowed => !motorRunning && latchedFlags == 0;

  /// NTC over-temperature trip threshold [°C] (`software.fault.ntc_ot_c`).
  ///
  /// NOTE: the firmware does not currently expose this parameter — the NTC
  /// over-temperature bit is reserved in `app_fault.h` and neither
  /// `config/software.yaml` nor `app_fault.h` carries an `ntc_ot_c` key — so
  /// this getter is effectively always null and the UI honestly shows `—`.
  /// The PREVIEW's `▲ 接近门限 85` sample is illustrative only; no limit is
  /// fabricated here.
  ///
  /// Read from the already-loaded parameter table; null when that parameter
  /// has not been read yet.
  double? get thresholdNtc => _paramDouble('software.fault.ntc_ot_c');

  /// Bus over-voltage trip threshold [V] (`software.fault.vbus_ov_v`).
  double? get thresholdVbus => _paramDouble('software.fault.vbus_ov_v');

  /// Over-current trip threshold [A], preferring the motor's 10 s peak rating
  /// (`motor.i_peak_10s_a`) and falling back to `software.fault.oc_trip_a`
  /// when only that one is exposed. Null when neither is loaded.
  double? get thresholdCurrent =>
      _paramDouble('motor.i_peak_10s_a') ??
      _paramDouble('software.fault.oc_trip_a');

  /// Rotor-encoder gear ratio (`motor.encoder.rotor_ratio`), the factor from
  /// rotor angle to rotor-encoder angle; dimensionless. Null until the
  /// parameter table has been read, so the UI honestly shows `—`.
  ///
  /// NOTE: the wave brief writes this key as `motor.rotor_ratio`, but the
  /// parameter pipeline (`scripts/gen_params.py`) emits the nested name
  /// `motor.encoder.rotor_ratio`; the real wire key is used here so the ratio
  /// is never a fabricated `—`.
  double? get rotorRatio => _paramDouble('motor.encoder.rotor_ratio');

  /// Output-shaft encoder gear ratio (`motor.encoder.output_ratio`), the factor
  /// from rotor angle to output-encoder angle; dimensionless. Null until the
  /// parameter table has been read.
  double? get outputRatio => _paramDouble('motor.encoder.output_ratio');

  /// Rotor-encoder single-turn absolute resolution [bit]
  /// (`motor.encoder.resolution_bits`); the number of bits spanning one
  /// mechanical revolution. Null until the parameter table has been read, so
  /// the UI honestly shows `—` rather than a fabricated width.
  int? get encoderResolutionBits =>
      _paramDouble('motor.encoder.resolution_bits')?.round();

  /// Decodes parameter [name] to its physical float, or null when unloaded.
  double? _paramDouble(String name) {
    final value = values[name];
    if (value == null) return null;
    return switch (value.ty) {
      0 => (ByteData(
        4,
      )..setUint32(0, value.raw, Endian.little)).getFloat32(0, Endian.little),
      1 || 2 || 3 => value.raw.toDouble(),
      _ => null,
    };
  }

  /// Overrides the bridge control calls when set (test injection). Receives
  /// the operation name (`start`/`stop`/`setFreq`/`setMod`/`faultClear` and the
  /// v1.1 `setOutputZeroNow`/`setOutputZeroAbs`).
  Future<void> Function(String op)? onCtrl;

  /// Periodic [frb.statsGet] refresher; active only while connected.
  Timer? statusTimer;

  /// Test-only: when set, [connect] throws this instead of calling the bridge.
  @visibleForTesting
  Object? connectError;

  /// Test-only: overrides the bridge connect + PROTO_INFO handshake. Receives
  /// the requested address and returns the `(major, minor, caps, name)` tuple.
  @visibleForTesting
  Future<(int, int, int, String)> Function(String addr)? onConnect;

  /// Test-only: invoked in place of the bridge work when [loadMetas] runs, so
  /// tests can observe auto-load triggers without touching the bridge. Always
  /// null in production.
  @visibleForTesting
  void Function()? onLoadMetas;

  bool _disposed = false;

  /// Test-only constructor seeding [metas] and [status] without touching the
  /// bridge. [onCtrl], [onConnect] and [connectError] may be supplied here or
  /// assigned afterwards; the connection/session fields seed the top bar.
  @visibleForTesting
  AppState.test({
    List<frb.ParamMetaDto> metas = const [],
    List<frb.StatusDto> history = const [],
    this.status,
    this.onCtrl,
    this.connectError,
    this.onConnect,
    this.connected = false,
    this.deviceName = '',
    this.protoMajor = 0,
    this.protoMinor = 0,
    this.capabilities = 0,
    this.sessionUptime,
    this.attempts = 0,
    this.rttMs,
    this.batch,
  }) : metas = List.of(metas) {
    chartHistory.pushBatch(history);
    // Seed freshness from the injected snapshot so tri-state wiring is live in
    // tests: a supplied status means its tiles are current, and a connected
    // session means its counters are known. The stamp carries a small margin
    // because widget tests render after construction and can exceed the tight
    // [kStaleAfter]; production never uses this constructor.
    final stamp = DateTime.now().add(const Duration(seconds: 1));
    if (status != null) _markFresh(statusTileKeys, stamp);
    if (connected) {
      _markFresh(<String>[keyCrc, keyResync, keyRetry, keyFrames], stamp);
    }
    if (rttMs != null) _markFresh(<String>[keyRtt], stamp);
  }

  /// Loads the metadata table, then reads every parameter value. Exceptions are
  /// swallowed into [_recordFailure] so callers (notably the auto-load in
  /// [connect]) never see a throw.
  Future<void> loadMetas() async {
    final injected = onLoadMetas;
    if (injected != null) {
      injected();
      return;
    }
    final session = sessionStart;
    bool stale() => _disposed || session != sessionStart;
    loadingParams = true;
    notifyListeners();
    try {
      final n = await frb.paramMetaCount();
      if (stale()) return;
      final list = <frb.ParamMetaDto>[];
      for (var i = 0; i < n; i++) {
        list.add(await frb.paramMetaGet(index: i));
        if (stale()) return;
      }
      metas = list;
      await readAll();
      if (stale()) return;
    } on Exception catch (e) {
      if (stale()) return;
      _recordFailure(e);
    }
    loadingParams = false;
    notifyListeners();
  }

  /// Fire-and-forget parameter auto-load triggered by a successful [connect].
  ///
  /// [loadMetas] already records bridge [Exception]s, but a synchronous bridge
  /// state [Error] would otherwise escape an unawaited future and surface as an
  /// unhandled async error. Swallow anything remaining so the connection state
  /// is never disturbed, and keep polling alive.
  Future<void> _autoLoadMetas() async {
    try {
      if (supportsCanNodeId && transport == 'USB') {
        final session = sessionStart;
        await _readCanNodeId();
        if (_disposed || !connected || sessionStart != session) return;
      }
      await loadMetas();
    } catch (e) {
      _recordFailure(e);
      if (!_disposed) notifyListeners();
    }
  }

  /// Re-reads every parameter value into [values], refreshing the baseline.
  /// Any [staged] edit is dropped — the freshly read device values become the
  /// new baseline (the UI confirms the discard before calling this).
  Future<bool> readAll() async {
    final session = sessionStart;
    var complete = true;
    staged.clear();
    _stagedPidVersion = null;
    if (supportsCanNodeId && transport == 'USB' && _canNodeId == null) {
      await _readCanNodeId();
      if (_disposed || session != sessionStart) return false;
    }
    for (final m in metas) {
      if (supportsPid && PidSnapshot.names.contains(m.name)) continue;
      try {
        final value = await _readParam(m.name);
        if (_disposed || session != sessionStart) return false;
        values[m.name] = value;
      } on Exception catch (e) {
        if (_disposed || session != sessionStart) return false;
        // 失败的项不能继续显示上一次读取的值（尤其是启动策略）。
        complete = false;
        values.remove(m.name);
        _recordFailure(e);
      }
    }
    if (supportsPid && !await refreshPid()) complete = false;
    if (_disposed || session != sessionStart) return false;
    notifyListeners();
    return complete;
  }

  /// Reads one parameter through the injected test seam when present.
  Future<frb.ParamValueDto> _readParam(String name) {
    final injected = onParamRead;
    return injected != null ? injected(name) : frb.paramRead(name: name);
  }

  /// Test-only replacement for [frb.paramWrite]; receives `(name, ty, raw)`.
  @visibleForTesting
  Future<void> Function(String name, int ty, int raw)? onParamWrite;

  /// Test-only replacement for [frb.paramCommit].
  @visibleForTesting
  Future<void> Function()? onParamCommit;

  /// Test-only replacement for [frb.paramRead]; receives the parameter name.
  @visibleForTesting
  Future<frb.ParamValueDto> Function(String name)? onParamRead;

  /// Test-only replacement for [frb.paramResetFactory]; receives the names to
  /// restore (an empty list restores every parameter).
  @visibleForTesting
  Future<void> Function(List<String> names)? onParamReset;

  /// Stages [raw] (encoded as [ty]) for [name] **without** touching the device.
  /// The edit only takes effect when [writeStaged] runs.
  void stageParam(String name, int ty, int raw) {
    final meta = _metaOf(name);
    if (meta != null && policyFor(meta).readOnly) {
      _reject('该项需修改固件配置，不能在线生效：$name');
      return;
    }
    if (supportsPid && PidSnapshot.names.contains(name)) {
      if (pid == null) {
        _reject('先读取有效 PID 快照');
        return;
      }
      if (!staged.keys.any(PidSnapshot.names.contains)) {
        _stagedPidVersion = pid!.revision;
      }
    }
    staged[name] = raw;
    _clearError();
    notifyListeners();
  }

  /// Drops every staged edit; the device is untouched.
  void discardStaged() {
    if (staged.isEmpty) return;
    staged.clear();
    _stagedPidVersion = null;
    notifyListeners();
  }

  /// Writes the staged edits, then requests a single device-wide
  /// commit. Stops at the first failure and reports it through [lastError],
  /// leaving [staged] intact so the user can retry. Clears the written entries
  /// and returns true only after commit and RAM readback, not proof of persistence.
  ///
  /// [only] restricts the batch to the named subset (a table's own parameters);
  /// entries staged outside it stay staged and untouched, so several panels can
  /// stage independently. COMMIT still covers whole device domains. Null writes every
  /// staged entry. Returns false when [only] selects nothing.
  Future<bool> writeStaged({Set<String>? only, int pidSource = 3}) async {
    final entries = staged.entries
        .where((entry) => only == null || only.contains(entry.key))
        .toList(growable: false);
    if (entries.isEmpty) return false;
    final session = sessionStart;
    bool stale() => _disposed || session != sessionStart;
    for (final entry in entries) {
      final meta = _metaOf(entry.key);
      if (meta == null || policyFor(meta).readOnly) {
        return _reject('参数不可在线写入：${entry.key}');
      }
    }
    final gains = entries
        .where((e) => supportsPid && PidSnapshot.names.contains(e.key))
        .toList();
    final ordinary = entries.where((e) => !gains.contains(e)).toList();
    final version = _stagedPidVersion;
    if (gains.isNotEmpty) {
      if (version == null ||
          version != pid?.revision ||
          !confirmedIdle ||
          pid!.editing) {
        return _reject('PID 已变化、CAN 正在编辑或未确认 OFF，请重新读取后再操作');
      }
      if (ordinary.any(
        (e) => const {
          'motor.rs_ohm',
          'motor.ls_h',
          'motor.kt_nm_per_a',
          'motor.reducer_ratio',
          'motor.pole_pairs',
          'hardware.inverter.pwm_freq_hz',
        }.contains(e.key),
      )) {
        return _reject('模型与 PID 需要分批修改。先确认模型并重启，再重新读取和写入 PID');
      }
    }
    var committed = false;
    try {
      for (final entry in ordinary) {
        await _writeParam(entry.key, _metaOf(entry.key)!.ty, entry.value);
        if (stale()) return false;
      }
      if (ordinary.isNotEmpty) await _commitParams();
      if (stale()) return false;
      committed = true;
      // 只验证当前设备 RAM，不把回显当作 Flash 证明。失败时保留暂存。
      for (final entry in ordinary) {
        final ty = _metaOf(entry.key)!.ty;
        final actual = await _readParam(entry.key);
        if (stale()) return false;
        values[entry.key] = actual;
        if (actual.ty != ty ||
            actual.raw.toUnsigned(32) != entry.value.toUnsigned(32)) {
          return _reject('提交后 RAM 回读不一致：${entry.key}，请重新读取');
        }
      }
    } on Exception catch (e) {
      if (stale()) return false;
      _recordFailure(e);
      if (committed) {
        lastError = '已提交，但 RAM 回读失败：$lastError';
        lastErrorCode = -1;
      }
      notifyListeners();
      return false;
    }
    if (gains.isNotEmpty) {
      final next = List<double>.of(pid?.active ?? List.filled(9, 0.0));
      var mask = 0;
      for (final entry in gains) {
        final i = PidSnapshot.names.indexOf(entry.key);
        next[i] = PidSnapshot.decode(entry.value);
        mask |= 1 << i;
      }
      if (!await changePid(
        0x21,
        mask,
        version!,
        next: next,
        source: pidSource,
      )) {
        if (stale()) return false;
        if (ordinary.isNotEmpty) {
          for (final entry in ordinary) {
            if (staged[entry.key] == entry.value) staged.remove(entry.key);
          }
          return _reject('普通参数已提交；$lastError');
        }
        return false;
      }
    }
    for (final entry in entries) {
      if (staged[entry.key] == entry.value) staged.remove(entry.key);
    }
    _clearError();
    notifyListeners();
    return true;
  }

  /// Restores the factory values for [names] (empty = every parameter) on the
  /// device, then re-reads the table so the baseline reflects the restored
  /// values. Independent calibration and PID records may still take precedence.
  Future<bool> resetFactory([List<String> names = const <String>[]]) async {
    try {
      if (supportsPid && names.any(PidSnapshot.names.contains)) {
        if (!names.every(PidSnapshot.names.contains)) {
          return _reject('请将 PID 与普通参数分批恢复');
        }
        final mask = names.fold<int>(
          0,
          (v, n) => v | (1 << PidSnapshot.names.indexOf(n)),
        );
        if (!await changePid(0x23, mask, pid?.revision ?? 0)) return false;
        for (final n in names) {
          staged.remove(n);
        }
        notifyListeners();
        return true;
      }
      final injected = onParamReset;
      if (injected != null) {
        await injected(names);
      } else {
        await frb.paramResetFactory(names: names);
      }
      if (!await readAll()) return _reject('恢复已提交，参数回读不完整，请重新读取');
    } on Exception catch (e) {
      _recordFailure(e);
      notifyListeners();
      return false;
    }
    _clearError();
    notifyListeners();
    return true;
  }

  /// Writes one parameter through the injected test seam when present.
  Future<void> _writeParam(String name, int ty, int raw) {
    final injected = onParamWrite;
    return injected != null
        ? injected(name, ty, raw)
        : frb.paramWrite(name: name, ty: ty, raw: raw.toUnsigned(32));
  }

  /// Commits through the injected test seam when present.
  Future<void> _commitParams() {
    final injected = onParamCommit;
    return injected != null ? injected() : frb.paramCommit();
  }

  /// Looks up the loaded metadata for [name], or null when unknown.
  frb.ParamMetaDto? _metaOf(String name) {
    for (final m in metas) {
      if (m.name == name) return m;
    }
    return null;
  }

  /// Runs a control [op] (through [onCtrl] when injected) and records any
  /// failure so the UI can classify it by [lastErrorCode].
  // Local to this process and the host motion API. Not hardware STO or
  // an interlock on independent CDC clients. Only explicit unlock may resume.
  bool _motionLocked = false;
  bool get motionLocked => _motionLocked;
  bool _disconnecting = false;
  bool _sendingMotion = false;
  bool get sendingMotion => _sendingMotion;
  int _motionEpoch = 0;
  int _sampleRevision = 0;
  int? _stopRevision;
  int _stopsSending = 0;
  bool get liveStatus =>
      connected &&
      status != null &&
      freshnessOf(statusTileKeys.first) == Freshness.live;
  bool get confirmedIdle =>
      liveStatus &&
      !motorRunning &&
      blockingFaults == 0;
  bool get stopping => _stopsSending != 0 || _stopRevision != null;
  bool get canUnlock =>
      motionLocked &&
      confirmedIdle &&
      !stopping &&
      !_sendingMotion &&
      !_disconnecting;

  bool unlockMotion() {
    if (!canUnlock) return false;
    _motionLocked = false;
    notifyListeners();
    return true;
  }

  bool _reject(String message) {
    lastError = message;
    lastErrorCode = -1;
    if (!_disposed) notifyListeners();
    return false;
  }

  bool get _blocked =>
      firmwareBusy ||
      motionLocked ||
      stopping ||
      _disconnecting ||
      clearingFaults;

  bool get canStartTuning =>
      liveStatus &&
      motorRunning &&
      !_blocked &&
      !_sendingMotion &&
      blockingFaults == 0;

  int get deviceFaults => latchedFlags | (status?.faultFlags ?? 0);
  bool clearingFaults = false;
  int _faultEpoch = 0;
  bool get canClearFaults =>
      liveStatus &&
      !motorRunning &&
      deviceFaults != 0 &&
      clearReason == 0 &&
      !clearingFaults &&
      !firmwareBusy &&
      !stopping &&
      !_disconnecting &&
      !_sendingMotion;

  @visibleForTesting
  Future<(int, int)> Function()? onReadFaults;

  /// 清错/写 Flash 后回读设备两种故障位，返回 null 表示无法确认。
  Future<int?> readBackFaults() async {
    final session = sessionStart;
    bool stale() => _disposed || !connected || session != sessionStart;
    if (stale()) return null;
    try {
      await Future<void>.delayed(const Duration(milliseconds: 150));
      if (stale()) return null;
      final read = await (onReadFaults ?? frb.faultGet)();
      if (stale()) return null;
      _faultEpoch++;
      latchedFlags = read.$2;
      _protection = null;
      notifyListeners();
      return read.$1 | read.$2;
    } catch (e) {
      if (!stale()) {
        _recordFailure(e);
        notifyListeners();
      }
      return null;
    }
  }

  /// ACK 只说明命令已接受。等一个看门狗周期再回读 active / latched；
  /// 不在本地伪造清零，也不自动解除急停锁。
  Future<bool> clearFaultsAndVerify() async {
    if (!canClearFaults) return _reject('需在线、停机且存在故障才能清错');
    final session = sessionStart;
    bool stale() => _disposed || !connected || session != sessionStart;
    clearingFaults = true;
    _faultEpoch++;
    notifyListeners();
    try {
      if (!await faultClear() || stale()) return false;
      final remaining = await readBackFaults();
      if (stale() || remaining == null) return false;
      if (remaining != 0) {
        return _reject(
          '故障仍在：0x${remaining.toRadixString(16).toUpperCase()}，请检查原因',
        );
      }
      if (!liveStatus || motorRunning || deviceFaults != 0) {
        return _reject('已发送清错，等待实时状态确认');
      }
      return true;
    } catch (e) {
      if (!stale()) _recordFailure(e);
      return false;
    } finally {
      _faultEpoch++;
      clearingFaults = false;
      if (!_disposed) notifyListeners();
    }
  }

  bool _allowMotion() {
    if (_blocked) return _reject('控件已锁定或停机尚未确认');
    if (!liveStatus && (connected || onCtrl == null)) {
      return _reject('无实时设备状态，请检查连接');
    }
    if (blockingFaults != 0) {
      return _reject('设备故障，禁止启动');
    }
    return true;
  }

  Future<bool> _ctrl(String op, Future<void> Function() fallback) async {
    if (const {
          'start',
          'setMode',
          'setTorque',
          'setSpeed',
          'setAngle',
          'motionEx',
          'setFreq',
          'setMod',
        }.contains(op) &&
        !_allowMotion()) {
      return false;
    }
    final session = sessionStart;
    final epoch = _motionEpoch;
    final wasConnected = connected;
    try {
      final injected = onCtrl;
      if (injected != null) {
        await injected(op);
      } else {
        await fallback();
      }
      if (_disposed ||
          (wasConnected && (!connected || session != sessionStart)) ||
          (op != 'stop' && epoch != _motionEpoch)) {
        return false;
      }
      if (op == 'stop') {
        _heartbeatTimer?.cancel();
      } else if (const {'start', 'setSpeed', 'setAngle', 'setTorque', 'motionEx'}.contains(op)) {
        _startHeartbeat();
      }
      _clearError();
      notifyListeners();
      return true;
    } catch (e) {
      if (_disposed || session != sessionStart) return false;
      _recordFailure(e);
      notifyListeners();
      return false;
    }
  }

  /// Starts the motor. Returns false on failure (see [lastErrorCode]).
  Future<bool> ctrlStart() => _ctrl('start', frb.ctrlStart);

  /// An ACK accepts a controlled stop; it does not prove zero shaft speed.
  Future<bool> ctrlStop({bool lock = false}) async {
    _motionEpoch++;
    if (lock) _motionLocked = true;
    final session = sessionStart;
    if (!connected && onCtrl == null) return _reject('链路已断开，停机未确认');
    _stopsSending++;
    notifyListeners();
    try {
      final ok = await _ctrl('stop', frb.ctrlStop);
      if (!_disposed && connected && session == sessionStart) {
        if (!ok) _motionLocked = true;
        _stopRevision = _sampleRevision;
      }
      return ok;
    } finally {
      _stopsSending--;
      if (!_disposed) notifyListeners();
    }
  }

  /// Apply and save must wait for a fresh post-ACK idle sample.
  Future<bool> stopAndWaitIdle() async {
    final session = sessionStart;
    if (!connected || !await ctrlStop()) return false;
    for (var i = 0; i < 60; i++) {
      if (_disposed || !connected || session != sessionStart) return false;
      if (!stopping && confirmedIdle) return true;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    return _reject('等待停机确认超时，未执行后续操作');
  }

  /// Freeze the request before enabling. A STOP or a session change cancels
  /// all remaining stages, including a late successful enable reply.
  Future<String?> runTarget(
    int mode,
    double target, {
    int positionMode = 0,
    double velocity = 0,
    double torque = 0,
  }) async {
    if (_sendingMotion) return '上一条控制请求尚未完成';
    if (!liveStatus || !_allowMotion()) {
      return !liveStatus ? '等待实时设备状态' : lastError;
    }
    if (!target.isFinite ||
        !velocity.isFinite ||
        !torque.isFinite ||
        torque.abs() > 200 ||
        mode < 1 ||
        mode > 3 ||
        positionMode < 0 ||
        positionMode > 3) {
      return '目标或前馈参数无效';
    }
    if ((mode == 1 && target.abs() > 200) ||
        (mode == 2 && target.abs() > 66) ||
        (mode == 3 &&
            (target.abs() > (positionMode == 1 ? 3600 : 360) ||
                (target < 0 && (positionMode == 0 || positionMode == 3))))) {
      return '目标越界';
    }
    final epoch = _motionEpoch;
    final session = sessionStart;
    bool current() =>
        !_disposed &&
        connected &&
        session == sessionStart &&
        epoch == _motionEpoch;
    final enable = !motorRunning;
    var started = false;
    _sendingMotion = true;
    notifyListeners();
    try {
      if (enable) {
        if (!await ctrlStart()) return current() ? '使能失败：$lastError' : '请求已中断';
        started = true;
      }
      if (!current()) return '请求已中断';
      String? failure;
      if (!await setCtrlMode(mode)) {
        failure = '模式请求失败：$lastError';
      } else if (current()) {
        final ok = switch (mode) {
          1 => await setTorque(target),
          2 => await setSpeed(target),
          _ => await motionEx(positionMode + 1, [
            target,
            if (positionMode == 3) ...[velocity, torque],
          ]),
        };
        if (!ok) failure = '目标下发失败：$lastError';
      }
      if (!current()) return '请求已中断';
      if (failure != null && started) {
        final stopped = await ctrlStop(lock: true);
        return '$failure；${stopped ? "已请求停止并锁定" : "停止未确认，已锁定"}';
      }
      return failure;
    } finally {
      _sendingMotion = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// v1.10: generic self-tuning status/control.
  Future<frb.TuneStatusDto?> tuneControl(
    int op,
    int kind, {
    List<double> args = const <double>[],
  }) async {
    if (!connected || (op == 1 && !_allowMotion())) return null;
    if (op == 1 && !canStartTuning) {
      _reject('请先使能 FOC，确认轴空闲且无故障');
      return null;
    }
    if (const {3, 4, 5, 6}.contains(op) &&
        (!confirmedIdle || stopping || firmwareBusy || clearingFaults)) {
      _reject('停止状态未确认，不能应用、保存或擦除');
      return null;
    }
    final session = sessionStart;
    try {
      final r = await frb.tuneControl(
        op: op,
        kind: kind,
        args: args.map((e) => e.toDouble()).toList(growable: false),
      );
      if (_disposed || !connected || session != sessionStart) return null;
      _clearError();
      notifyListeners();
      return r;
    } catch (e) {
      if (_disposed || session != sessionStart) return null;
      _recordFailure(e);
      notifyListeners();
      return null;
    }
  }

  /// v1.9: select the next boot active slot without flashing.
  Future<bool> bootSetActive(int slot) =>
      _ctrl('bootSetActive', () => frb.bootSetActive(slot: slot));

  /// v1.9: enter DFU with an explicit target slot. Ack may be lost on reset.
  Future<bool> bootEnterDfuTarget(int slot) =>
      _ctrl('bootEnterDfuTarget', () => frb.bootEnterDfuTarget(slot: slot));

  Future<bool> bootReboot() => _ctrl('bootReboot', frb.bootReboot);

  /// v1.8 position extension: single-turn / multi-turn / force-position hybrid.
  Future<bool> motionEx(int op, List<double> values) =>
      _ctrl('motionEx', () => frb.motionEx(op: op, values: values));

  /// Sets the commanded frequency in Hz.
  Future<bool> ctrlSetFreq(double hz) =>
      _ctrl('setFreq', () => frb.ctrlSetFreq(freqHz: hz));

  /// Sets the modulation depth in percent.
  Future<bool> ctrlSetMod(double pct) =>
      _ctrl('setMod', () => frb.ctrlSetMod(modPct: pct));

  /// Clears latched faults. Returns false on failure.
  Future<bool> faultClear() => _ctrl('faultClear', frb.faultClear);

  /// v1.1: sets the **output-shaft** zero point to the current shaft angle.
  /// A stop-window interlock: running or a latched fault → `LOCKED` (code 4).
  /// Returns false on failure (see [lastErrorCode]).
  Future<bool> setOutputZeroNow() =>
      _ctrl('setOutputZeroNow', frb.ctrlSetOutputZeroNow);

  /// v1.6: asks the application to hot-reset into DFU. The acknowledge may be
  /// lost to the reset; callers should also re-scan the USB device.
  Future<bool> enterDfu() => _ctrl('enterDfu', frb.ctrlEnterDfu);

  /// v1.1: sets the **output-shaft** zero point to [deg] (degrees). A
  /// non-finite value → `RANGE_ERR` (code 6). Returns false on failure.
  Future<bool> setOutputZeroAbs(double deg) =>
      _ctrl('setOutputZeroAbs', () => frb.ctrlSetOutputZeroAbs(deg: deg));

  /// v1.1: sets the control mode (1=torque / 2=speed / 3=angle); an invalid
  /// value is rejected by the device as `BAD_CMD`. Switching while running is
  /// refused with `LOCKED` (code 4). On success the requested mode is recorded
  /// in [ctrlMode] (there is no device read-back). Returns false on failure.
  Future<bool> setCtrlMode(int mode) async {
    final ok = await _ctrl('setMode', () => frb.ctrlSetMode(mode: mode));
    if (ok) {
      ctrlMode = mode;
      notifyListeners();
    }
    return ok;
  }

  /// v1.2: sets the torque setpoint [nm] (`N·m`). A non-finite value → `RANGE_ERR`
  /// (code 6); switching while running → `LOCKED` (code 4). Returns false on
  /// failure (see [lastErrorCode]).
  Future<bool> setTorque(double nm) =>
      _ctrl('setTorque', () => frb.ctrlSetTorque(nm: nm));

  /// v1.2: sets the speed setpoint [rpm]. `|value| > 20000` → `RANGE_ERR`
  /// (code 6); switching while running → `LOCKED` (code 4). Returns false on
  /// failure (see [lastErrorCode]).
  Future<bool> setSpeed(double rpm) =>
      _ctrl('setSpeed', () => frb.ctrlSetSpeed(rpm: rpm));

  /// v1.2: sets the angle setpoint [deg] (`°`). A non-finite value → `RANGE_ERR`
  /// (code 6); switching while running → `LOCKED` (code 4). Returns false on
  /// failure (see [lastErrorCode]).
  Future<bool> setAngle(double deg) =>
      _ctrl('setAngle', () => frb.ctrlSetAngle(deg: deg));

  /// Connects to [addr] and reads the device name from PROTO_INFO.
  /// Returns true on success; on failure [lastError] is populated.
  Future<bool> connect(String addr) async {
    try {
      final (int, int, int, String) info;
      final injected = onConnect;
      if (injected != null) {
        info = await injected(addr);
      } else {
        final injectedError = connectError;
        if (injectedError != null) throw injectedError;
        await frb.connect(addr: addr);
        info = await frb.protoInfo();
      }
      protoMajor = info.$1;
      protoMinor = info.$2;
      capabilities = info.$3;
      _canNodeId = null;
      deviceName = _displayDeviceName(info.$4);
      _transport = addr == 'usb' || addr.startsWith('usb:') ? 'USB' : 'TCP';
      connected = true;
      sessionStart = DateTime.now();
      sessionUptime = Duration.zero;
      _linkFailures = 0;
      _lastOverviewAt = null;
      overviewStatus = null;
      overviewRpmRotor = null;
      overviewRpmOutput = null;
      _clearError();
      _startPolling();
      _startWatch();
      // Fire-and-forget: the parameter table (thresholds, warn judgments) must
      // populate without the user pressing「读全部」. loadMetas owns its
      // loadingParams state and records failures, so a bridge error can never
      // escape into the connection state.
      unawaited(_autoLoadMetas());
      notifyListeners();
      return true;
    } catch (e) {
      _stopPolling();
      _stopWatch();
      _recordFailure(e);
      connected = false;
      notifyListeners();
      return false;
    }
  }

  /// Transitional mapping for older firmware that reported the MCU name
  /// instead of the motor model. New firmware reports `G6618` directly.
  String _displayDeviceName(String raw) {
    final name = raw.trim();
    if (name.isEmpty) return name;
    return name.toUpperCase() == 'HPM53M1' ? 'G6618' : name;
  }

  Future<void> disconnect() async {
    if (_disconnecting) return;
    _disconnecting = true;
    // Best-effort safety stop before tearing down the transport. The MCU must
    // not keep executing a previous control command after the host link is gone.
    if (connected) {
      try {
        await ctrlStop();
      } catch (_) {
        // The transport may already be gone; never block disconnect cleanup.
      }
      await Future<void>.delayed(const Duration(milliseconds: 80));
    }
    if (motorRunning || stopping || _sendingMotion) _motionLocked = true;
    _stopPolling();
    _stopWatch();
    _stopUiTimer();
    try {
      await frb.disconnect();
    } catch (e) {
      _recordFailure(e);
    } finally {
      _disconnecting = false;
      _stopRevision = null;
      connected = false;
      deviceName = '';
      protoMajor = 0;
      protoMinor = 0;
      capabilities = 0;
      _canNodeId = null;
      _protection = null;
      sessionStart = null;
      sessionUptime = null;
      attempts = 0;
      rttMs = null;
      ctrlMode = 0;
      status = null;
      overviewStatus = null;
      overviewRpmRotor = null;
      overviewRpmOutput = null;
      _lastOverviewAt = null;
      latchedFlags = 0;
      bootInfo = null;
      metas = [];
      values.clear();
      pid = null;
      ++_pidSerial;
      _pidReading = false;
      staged.clear();
      _stagedPidVersion = null;
      serialPorts.clear();
      usbDevices = [];
      loadingParams = false;
      loadingSerialPorts = false;
      loadingUsbDevices = false;
      chartHistory.clear();
      _lastSeq = null;
      droppedBatches = 0;
      _resetSpeeds();
      _freshAt.clear();
      _clearError();
      notifyListeners();
    }
  }

  void _startPolling() {
    _stopPolling();
    statusTimer = Timer.periodic(const Duration(milliseconds: 500), (tick) {
      unawaited(_pollStats());
      if (supportsPid && !firmwareBusy && tick.tick % 4 == 0) {
        unawaited(refreshPid(background: true));
      }
    });
  }

  void _stopPolling() {
    _heartbeatTimer?.cancel();
    statusTimer?.cancel();
    statusTimer = null;
  }

  /// Slow 500 ms poll kept only for the counters and the latched fault set.
  /// The live telemetry now arrives through the 1 kHz watch ([_startWatch]);
  /// the old single-shot `statusGet` path is gone. The `statsGet` round-trip
  /// is measured into [rttMs].
  Future<void> _pollStats() async {
    final session = sessionStart;
    bool stale() => _disposed || !connected || session != sessionStart;
    try {
      final started = DateTime.now();
      final stats = await frb.statsGet();
      if (stale()) return;
      _updateRtt(DateTime.now().difference(started).inMicroseconds / 1000.0);
      final epoch = _faultEpoch;
      final fault = await frb.faultGet();
      if (stale()) return;
      reconnects = stats.reconnects.toInt();
      crcErrors = stats.crcErrors.toInt();
      attempts = stats.attempts.toInt();
      if (!clearingFaults && epoch == _faultEpoch) latchedFlags = fault.$2;
      await refreshProtection();
      if (stale()) return;
      _markFresh(<String>[keyCrc, keyResync, keyRetry, keyFrames, keyRtt]);
      final start = sessionStart;
      if (start != null) {
        sessionUptime = DateTime.now().difference(start);
      }
      notifyListeners();
    } catch (e) {
      if (stale()) return;
      _protection = null;
      _linkFailures++;
      if (_linkFailures >= 3) {
        _handleLinkLost(e);
        return;
      }
      _recordFailure(e);
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _stopPolling();
    _stopWatch();
    _stopUiTimer();
    super.dispose();
  }

  /// Stores [error] and its device code for later UI classification.
  ///
  /// A concrete [frb.FrbError] is translated into the bridge-agnostic
  /// [GuiException] at this boundary. [frb.FrbError] has no `toString`
  /// override, so its [lastError] is rendered explicitly as
  /// `code=N: message` instead of `Instance of 'FrbError'`.
  void _recordError(Object error) {
    if (error is frb.FrbError) {
      final converted = GuiException(error.code, error.message);
      lastError = 'code=${converted.code}: ${converted.message}';
      lastErrorCode = converted.code;
      return;
    }
    if (error is GuiException) {
      lastError = error.message;
      lastErrorCode = error.code;
      return;
    }
    lastError = error.toString();
    lastErrorCode = exceptionCode(error);
  }

  /// Central failure sink for every bridge request: records [error] and counts
  /// it exactly once in [requestFailures].
  void _recordFailure(Object error) {
    _recordError(error);
    requestFailures++;
  }

  /// Clears the last error and its code.
  void _clearError() {
    lastError = '';
    lastErrorCode = -1;
  }
}

/// GUI-side carrier for a device error code, shielding the UI from the
/// concrete bridge exception type. UI code should branch on [code] only.
class GuiException implements Exception {
  const GuiException(this.code, this.message);

  final int code;
  final String message;

  @override
  String toString() => 'GuiException(code=$code, message=$message)';
}

/// Extracts the device-side error code from a bridge failure.
///
/// Prefers the typed [GuiException]/[frb.FrbError]; falls back to a `code: N`
/// scan of the exception text so wrapped/stringified errors still classify.
/// Returns -1 when no code can be recovered.
int exceptionCode(Object error) {
  if (error is GuiException) return error.code;
  if (error is frb.FrbError) return error.code;
  final match = RegExp(r'code[\s:=]+(\d+)').firstMatch(error.toString());
  return match == null ? -1 : int.parse(match.group(1)!);
}

/// Balanced three-phase RMS of currents [iu], [iv], [iw]:
/// `sqrt((iu²+iv²+iw²) / 3)`.
double _phaseRms(double iu, double iv, double iw) =>
    math.sqrt((iu * iu + iv * iv + iw * iw) / 3.0);

/// INPUT CURRENT estimate [A]: `1.5 · (modPct/100) · I_rms`, derived host-side
/// from the three phase currents under a unity power-factor assumption. A
/// symmetric set of RMS `I` at full modulation yields `1.5 · I`. Clamped to
/// `≥ 0`. **EST** — a derived quantity, never a device measurement.
@visibleForTesting
double deriveIIn(double iu, double iv, double iw, double modPct) {
  final value = 1.5 * (modPct / 100.0) * _phaseRms(iu, iv, iw);
  return value < 0 ? 0.0 : value;
}

/// INPUT POWER estimate [W]: `vbus · iIn`, clamped to `≥ 0`. **EST**.
@visibleForTesting
double derivePIn(double vbus, double iIn) {
  final value = vbus * iIn;
  return value < 0 ? 0.0 : value;
}

/// STATOR TEMPERATURE estimate [°C]: `ntcTemp + 8 · (I_rms/10)²` — a
/// demonstration `I²R`-style coefficient, not a calibrated thermal model.
/// Clamped to `≥ 0`. **EST**.
@visibleForTesting
double deriveNtcStator(double ntcTemp, double iu, double iv, double iw) {
  final ratio = _phaseRms(iu, iv, iw) / 10.0;
  final value = ntcTemp + 8.0 * ratio * ratio;
  return value < 0 ? 0.0 : value;
}

/// Signed shortest-arc angular difference from [prev] to [next] in degrees,
/// in `(-180, 180]`. Unwraps a wrap-around (`170° → -170°` reads as `+20°`)
/// so a differentiated angle never jumps by a full revolution.
@visibleForTesting
double unwrapDeltaDeg(double prev, double next) {
  final delta = (next - prev) % 360.0;
  return delta > 180.0 ? delta - 360.0 : delta;
}

/// Angular speed [rpm] from an unwrapped shortest-arc step: `Δθ/360/Δt·60`.
/// Returns null for a non-positive [deltaSeconds] so a zero/negative interval
/// can never fabricate a speed.
@visibleForTesting
double? deriveRpm(double prevDeg, double nextDeg, double deltaSeconds) {
  if (deltaSeconds <= 0) return null;
  return unwrapDeltaDeg(prevDeg, nextDeg) / 360.0 / deltaSeconds * 60.0;
}

/// One EMA step: the first sample is adopted directly, later samples move the
/// estimate by [alpha] of the residual.
@visibleForTesting
double emaStep(double? previous, double next, double alpha) =>
    previous == null ? next : previous + (next - previous) * alpha;

/// Sliding-window angular-speed estimator for one encoder.
///
/// Keeps the last [window] of `(arrival, angle)` samples and derives rpm from
/// the **unwrapped** angle swept across that window divided by its elapsed
/// time, then EMA-smooths the result by [alpha]. Taking a window rather than a
/// single consecutive pair is robust to sampling jitter: one late or dropped
/// sample no longer spikes the estimate or blanks the readout.
///
/// Once an estimate exists it is **never** cleared back to null — an em dash is
/// reserved for "never had a valid sample". A feed discontinuity longer than
/// [maxGap] restarts the sample window while preserving the last [ema]; while
/// fewer than two samples fall inside the window the previous [ema] is held.
class _AngularSpeedTracker {
  _AngularSpeedTracker({
    required this.window,
    required this.maxGap,
    required this.alpha,
  });

  /// Sliding-window length.
  final Duration window;

  /// Interval beyond which a sample marks a discontinuity (window restart).
  final Duration maxGap;

  /// EMA smoothing factor for the derived rpm.
  final double alpha;

  /// `(arrival, angleDeg)` samples inside the current window, oldest first.
  final List<(DateTime, double)> _samples = <(DateTime, double)>[];

  /// Latest smoothed estimate [rpm]; null until the first valid window.
  double? ema;

  /// Ingests one angle [deg] arriving at [now], refreshing [ema].
  void add(DateTime now, double deg) {
    final latest = _samples.isEmpty ? null : _samples.last.$1;
    if (latest != null && now.difference(latest) > maxGap) {
      _samples.clear();
    }
    _samples.add((now, deg));

    final cutoff = now.subtract(window);
    while (_samples.length >= 2 && _samples.first.$1.isBefore(cutoff)) {
      _samples.removeAt(0);
    }
    if (_samples.length < 2) return;

    final first = _samples.first;
    final last = _samples.last;
    final dt =
        last.$1.difference(first.$1).inMicroseconds /
        Duration.microsecondsPerSecond;
    if (dt <= 0) return;

    var swept = 0.0;
    for (var i = 1; i < _samples.length; i++) {
      swept += unwrapDeltaDeg(_samples[i - 1].$2, _samples[i].$2);
    }
    final rpm = swept / 360.0 / dt * 60.0;
    if (!rpm.isFinite) return;
    ema = emaStep(ema, rpm, alpha);
  }

  /// Clears the sample window and the estimate.
  void reset() {
    _samples.clear();
    ema = null;
  }
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:xterm/xterm.dart';

import '../../state/app_state.dart';
import '../../theme/gui_palette.dart';
import '../../theme/gui_type.dart';
import '../../widgets/gui_button.dart';
import '../../widgets/param_controls.dart';
import '../../widgets/trend_chart.dart';
import '../../widgets/chart_history.dart';
import '../param_zone.dart';
import '../toast_overlay.dart';
import 'hardware_geometry.dart';
import 'hardware_painter.dart';
import 'host_widgets.dart';
import 'yaml_import.dart';

String? tuneInputError(int kind, List<double> values) {
  if (values.any((v) => !v.isFinite)) return '请填写有效数字，不会自动替换为默认值';
  if (kind == 2 &&
      (values.length != 1 || values.first <= 0 || values.first > 2)) {
    return '惯量辨识最大电流需大于 0 且不超过 2 A';
  }
  if (kind == 3 &&
      (values.length != 2 ||
          values.first < 0 ||
          values.first > 5 ||
          values.last < 1 ||
          values.last > 10 ||
          values.last != values.last.roundToDouble())) {
    return '速度 0–5 rad/s（0 为多点），每向 1–10 整圈';
  }
  if (kind == 4 &&
      (values.length != 1 || values.first < 0.05 || values.first > 1)) {
    return '摩擦容差范围为 0.05–1.0';
  }
  return null;
}

String tuneFaultText(int bits) => [
  '0x${bits.toRadixString(16).toUpperCase()}',
  if (bits & 0x200 != 0) '编码器读错：检查供电、SPI 与错帧计数',
  if (bits & 0x800 != 0) 'CAN 超时：检查控制帧周期，USB 不喂狗',
  '停机并排除原因后清错，不要擦除标定',
].join(' · ');

String tuneFailure(TuneStatusDto s) {
  const names = [
    [
      '无',
      '超时',
      '转子未跟随',
      '扫描一致性不足',
      '极对数或传动比不符',
      '回差过大或打滑',
      '测量异常',
      '停稳或探针验证未通过，检查负载和方向',
      '编码器异常',
      '驱动故障',
      'FOC 状态或电流快照无效',
      '已中止',
      '过流',
    ],
    ['无', '已取消', '状态或采样异常', '拟合失败', '阶跃验收失败'],
    ['无', '状态不符', '反馈异常', '超时', '超速', '采样窗口不符', '计算失败', '质量不足', '运动中止', '已中止'],
    ['无', '状态不符', '运动中止', '反馈异常', '超时', '样本不足', '表质量不足', '已中止', '忙'],
    ['无', '运动中止', '速度指令被拒', '速度未稳定', '拟合失败', '残差超限', '正反向不对称'],
  ];
  if (s.kind == 0 && s.failure == 8) {
    const issues = ['请检查采样链路', '失样', '跳变', '序号停滞', '样本超龄', '非有限角度', '密集错帧'];
    final issue = s.u3 < issues.length ? issues[s.u3] : '未知细因';
    return '编码器：$issue · 读错 ${s.u0} / 跳变 ${s.u1} / 保持 ${s.u2}';
  }
  if (s.kind == 1 && s.u0 > 0) {
    const details = [
      '无',
      '状态改变',
      '超时',
      '电流或转子快照无效',
      '轴发生移动',
      '采集无效',
      'q 轴电流异常',
      '电流纹波过大',
      '跟踪异常',
      '校准端口拒绝',
    ];
    if (s.u0 < details.length) return '阶段 ${s.u1} · ${details[s.u0]}';
  }
  return s.kind < names.length && s.failure < names[s.kind].length
      ? names[s.kind][s.failure]
      : '未知错误，请检查固件版本';
}

class HostTunePage extends StatelessWidget {
  const HostTunePage({super.key, required this.state, required this.onLog});

  final AppState state;
  final void Function(String kind, String message) onLog;

  static const List<(String, String, String, List<(String, String)>)> groups =
      <(String, String, String, List<(String, String)>)>[
        (
          'B1',
          '电流环',
          'CURRENT LOOP',
          <(String, String)>[
            ('software.control.current_loop.kp', '比例增益 Kp'),
            ('software.control.current_loop.ki', '积分增益 Ki'),
            ('software.control.current_loop.bandwidth_rad_s', '目标带宽'),
          ],
        ),
        (
          'B2',
          '速度环',
          'SPEED LOOP',
          <(String, String)>[
            ('software.control.speed_loop.kp', '比例增益 Kp'),
            ('software.control.speed_loop.ki', '积分增益 Ki'),
            ('software.control.motion_input.vel_ramp_rate', '速度斜坡'),
          ],
        ),
        (
          'B3',
          '位置环',
          'POSITION LOOP',
          <(String, String)>[
            ('software.control.position_loop.pos_gain', '位置增益 Kp'),
            ('software.control.position_loop.trajectory_vel_limit', '轨迹速度'),
            ('software.control.position_loop.trajectory_accel_limit', '轨迹加速度'),
          ],
        ),
        (
          'B4',
          'MIT 阻抗',
          'MIT IMPEDANCE',
          <(String, String)>[
            ('software.control.mit.kp_max', '刚度上限 Kp'),
            ('software.control.mit.kd_max', '阻尼上限 Kd'),
            ('software.control.mit.gain_ramp_rate', '增益斜坡'),
          ],
        ),
      ];

  Future<void> _read(BuildContext context) async {
    final overlay = Overlay.maybeOf(context);
    final complete = await state.readAll();
    if (overlay != null) {
      showGuiToastIn(
        overlay,
        complete ? '参数已重新读取' : '参数回读不完整，请重新读取',
        tone: complete ? ToastTone.info : ToastTone.warn,
      );
    }
  }

  Future<void> _write(BuildContext context) async {
    final overlay = Overlay.maybeOf(context);
    final summary = state.stagedSummary();
    final ok = await state.writeStaged();
    if (overlay != null) {
      showGuiToastIn(
        overlay,
        ok ? summary.message : '写入未确认：${faultText(state)}',
        tone: !ok
            ? ToastTone.error
            : summary.caution
            ? ToastTone.warn
            : ToastTone.success,
      );
    }
    if (ok) onLog(summary.caution ? 'WARN' : 'OK', summary.message);
  }

  @override
  Widget build(BuildContext context) {
    final p = GuiPalette.of(context);
    final t = GuiTypeScale.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final cardHeight = math.max(290.0, (constraints.maxHeight - 34) * 0.52);
        return SingleChildScrollView(
          child: Column(
            children: <Widget>[
              Container(
                height: 32,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                decoration: BoxDecoration(
                  color: p.bgPanel.withValues(alpha: 0.55),
                  border: Border.all(color: p.lineDim),
                ),
                child: Row(
                  children: <Widget>[
                    Text(
                      '调谐参数',
                      style: t.body.copyWith(fontSize: 11, color: p.fgDim),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '全部暂存 ${state.staged.length} 项',
                      style: t.label.copyWith(
                        fontSize: 10,
                        color: state.staged.isEmpty ? p.fgMute : p.stPending,
                      ),
                    ),
                    const Spacer(),
                    if (state.supportsPid) ...[
                      GuiButton(
                        label: state.pid == null ? '重读 PID' : '三环 PID',
                        icon: Icons.tune,
                        onPressed: () async {
                          if (state.staged.keys.any(
                            PidSnapshot.names.contains,
                          )) {
                            showGuiToast(
                              context,
                              '请先提交或放弃参数表中的 PID 草稿',
                              tone: ToastTone.warn,
                            );
                            return;
                          }
                          if (!await state.refreshPid() ||
                              !context.mounted ||
                              state.pid == null) {
                            return;
                          }
                          await showDialog<void>(
                            context: context,
                            builder: (_) => _PidDialog(state),
                          );
                        },
                      ),
                      const SizedBox(width: 6),
                    ],
                    GuiButton(
                      label: '读取',
                      icon: Icons.refresh,
                      onPressed: () => _read(context),
                    ),
                    const SizedBox(width: 6),
                    GuiButton(
                      label: '写入',
                      variant: GuiButtonVariant.primary,
                      icon: Icons.save,
                      onPressed: state.staged.isEmpty
                          ? null
                          : () => _write(context),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              SizedBox(
                height: cardHeight,
                child: Row(
                  children: <Widget>[
                    for (var i = 0; i < groups.length; i++) ...<Widget>[
                      Expanded(
                        child: _TuneCard(
                          state: state,
                          index: groups[i].$1,
                          title: groups[i].$2,
                          latin: groups[i].$3,
                          fields: groups[i].$4,
                        ),
                      ),
                      if (i != groups.length - 1) const SizedBox(width: 6),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 6),
              SizedBox(
                height: 424,
                child: _AutoTunePanel(state: state, onLog: onLog),
              ),
              const SizedBox(height: 6),
              SizedBox(
                height: 220,
                child: HostPanel(
                  index: 'B7',
                  title: '阶跃示意 · 非实测',
                  latin: 'STEP RESPONSE PREVIEW',
                  trailing: HostChip(label: 'SIMULATED', color: p.valueOrange),
                  footer: const HostPanelFoot(
                    left: 'AMPLITUDE 1.0 · RISE 18 ms · SETTLING 86 ms',
                  ),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
                    child: CustomPaint(painter: _StepPainter(palette: p)),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _TuneCard extends StatelessWidget {
  const _TuneCard({
    required this.state,
    required this.index,
    required this.title,
    required this.latin,
    required this.fields,
  });

  final AppState state;
  final String index;
  final String title;
  final String latin;
  final List<(String, String)> fields;

  @override
  Widget build(BuildContext context) {
    return HostPanel(
      index: index,
      title: title,
      latin: latin,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(7, 6, 7, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            for (var i = 0; i < fields.length; i++) ...<Widget>[
              ParamField(
                state: state,
                name: fields[i].$1,
                label: fields[i].$2,
                compact: true,
              ),
              if (i != fields.length - 1) const SizedBox(height: 5),
            ],
          ],
        ),
      ),
    );
  }
}

class _TuneRecord {
  _TuneRecord({
    required this.id,
    required this.kind,
    required this.flags,
    required this.failure,
    required this.f0,
    required this.f1,
    required this.f2,
    required this.f3,
    required this.f4,
    required this.f5,
    required this.f6,
    required this.f7,
    required this.u0,
    required this.u1,
    required this.u2,
    required this.u3,
    required this.progress,
    required this.elapsedMs,
    required this.at,
  });

  final int id;
  final int kind;
  final int flags;
  final int failure;
  final double f0;
  final double f1;
  final double f2;
  final double f3;
  final double f4;
  final double f5;
  final double f6;
  final double f7;
  final int u0;
  final int u1;
  final int u2;
  final int u3;
  final double progress;
  final int elapsedMs;
  final DateTime at;

  bool get valid => (flags & 0x0f) == 0x0a;
  bool get failed => flags & 0x04 != 0;

  TuneStatusDto toStatus() => TuneStatusDto(
    kind: kind,
    flags: flags,
    failure: failure,
    progress: progress,
    elapsedMs: elapsedMs,
    f0: f0,
    f1: f1,
    f2: f2,
    f3: f3,
    f4: f4,
    f5: f5,
    f6: f6,
    f7: f7,
    u0: u0,
    u1: u1,
    u2: u2,
    u3: u3,
  );

  List<double> get applyArgs => <double>[f0, f1, f2, f3, f4, f5, f6, f7];

  double get score {
    if (!valid) return -1000;
    return switch (kind) {
      0 => f2 * 100 - f3.abs() * 100, // 静默段残差是诊断值，不代表绝对零点误差。
      1 => 100 - f5.abs() * 100 - f6.abs() * 1000,
      2 =>
        100 -
            f5.abs() * 100 -
            (f3.abs() > 1e-12 ? f4.abs() / f3.abs() * 100 : 0),
      3 => -(f0.abs() + f2.abs()) * 100,
      _ => 100 - f2.abs() * 100 - f3.abs() * 100,
    };
  }

  String get recommendation => !valid ? '失败/无效' : (score >= 50 ? '推荐' : '可用');
}

class _AutoTunePanel extends StatefulWidget {
  const _AutoTunePanel({required this.state, required this.onLog});
  final AppState state;
  final void Function(String kind, String message) onLog;
  @override
  State<_AutoTunePanel> createState() => _AutoTunePanelState();
}

class _AutoTunePanelState extends State<_AutoTunePanel> {
  static const List<(int, String)> _types = <(int, String)>[
    (0, '电角度'),
    (1, '电流环'),
    (2, '负载惯量'),
    (3, '齿槽表'),
    (4, '摩擦'),
  ];
  int _kind = 0;
  TuneStatusDto? _status;
  Timer? _poll;
  bool _busy = false;
  final List<_TuneRecord> _records = <_TuneRecord>[];
  final Set<String> _captured = <String>{};
  int _nextId = 1;
  int _generation = 0;
  int _misses = 0;
  bool _reading = false;
  late final DateTime? _session;
  bool get _current =>
      _session == widget.state.sessionStart && widget.state.connected;
  bool get _active => _runActive || ((_status?.flags ?? 0) & 1) != 0;
  int? _selectedId;
  bool _runActive = false;
  bool _applied = false;
  final _maxCurrent = TextEditingController(text: '2.0');
  final _speed = TextEditingController(text: '2.0');
  final _revs = TextEditingController(text: '4');
  final _tolerance = TextEditingController(text: '0.35');

  @override
  void initState() {
    super.initState();
    _session = widget.state.sessionStart;
    Future<void>.microtask(_refresh);
  }

  @override
  void dispose() {
    _poll?.cancel();
    _maxCurrent.dispose();
    _speed.dispose();
    _revs.dispose();
    _tolerance.dispose();
    super.dispose();
  }

  bool get _valid => ((_status?.flags ?? 0) & 0x0f) == 0x0a;
  String get _name => _types.firstWhere((e) => e.$1 == _kind).$2;

  String get _stateText {
    final s = _status;
    if (s == null) return 'NO DATA';
    if (s.flags & 0x01 != 0) return 'RUNNING';
    if (s.flags & 0x04 != 0) return 'FAILED';
    if (s.flags & 0x02 != 0) return 'DONE';
    return 'IDLE';
  }

  Color _stateColor(GuiPalette p) {
    final s = _status;
    if (s == null) return p.fgMute;
    if (s.flags & 0x04 != 0) return p.stFault;
    if (s.flags & 0x01 != 0) return p.stWarn;
    if (s.flags & 0x02 != 0) return p.stNormal;
    return p.fgDim;
  }

  List<_TuneRecord> get _currentRecords {
    final rows = _records.where((r) => r.kind == _kind).toList()
      ..sort((a, b) => b.score.compareTo(a.score));
    return rows;
  }

  _TuneRecord? get _selectedRecord {
    for (final r in _currentRecords) {
      if (r.id == _selectedId) return r;
    }
    return _currentRecords.isEmpty ? null : _currentRecords.first;
  }

  void _captureIfDone(TuneStatusDto s) {
    if ((s.flags & 0x06) == 0) return;
    final key =
        '$_kind:${s.flags}:${s.failure}:${s.elapsedMs}:${s.f0}:${s.f1}:${s.f2}:${s.f3}';
    if (_captured.contains(key)) return;
    _captured.add(key);
    final rec = _TuneRecord(
      id: _nextId++,
      kind: _kind,
      flags: s.flags,
      failure: s.failure,
      f0: s.f0,
      f1: s.f1,
      f2: s.f2,
      f3: s.f3,
      f4: s.f4,
      f5: s.f5,
      f6: s.f6,
      f7: s.f7,
      u0: s.u0,
      u1: s.u1,
      u2: s.u2,
      u3: s.u3,
      progress: s.progress,
      elapsedMs: s.elapsedMs,
      at: DateTime.now(),
    );
    setState(() {
      _records.add(rec);
      _selectedId = rec.id;
    });
    widget.onLog(
      'TUNE',
      rec.valid
          ? '$_name 结果 #${rec.id} 已缓存'
          : '$_name FAIL ${s.failure} · ${tuneFailure(s)}',
    );
  }

  void _schedule() {
    _poll?.cancel();
    _poll = Timer(const Duration(milliseconds: 300), _refresh);
  }

  void _accept(TuneStatusDto s) {
    _misses = 0;
    _poll?.cancel();
    setState(() => _status = s);
    if ((s.flags & 1) != 0) {
      _schedule();
      return;
    }
    // 停机属于本次运行，不得被重复结果去重、失败或中止分支跳过。
    if (_runActive) unawaited(_stopFoc(quiet: true));
    _captureIfDone(s);
  }

  Future<void> _refresh() async {
    if (!mounted || !_current || _busy || _reading) return;
    final generation = _generation;
    final kind = _kind;
    _reading = true;
    final s = await widget.state.tuneControl(0, kind);
    if (!mounted || !_current || generation != _generation) return;
    _reading = false;
    if (s == null || s.kind != kind) {
      if (_active && ++_misses < 3) {
        _schedule();
      } else if (_active) {
        if (_runActive) unawaited(_stopFoc(quiet: true));
        showGuiToast(context, '状态连续回读失败，请确认停机并刷新', tone: ToastTone.error);
      }
      return;
    }
    _accept(s);
  }

  void _invalidatePoll() {
    _poll?.cancel();
    _generation++;
    _reading = false;
    _misses = 0;
  }

  void _start() {
    final args = switch (_kind) {
      2 => [double.tryParse(_maxCurrent.text) ?? double.nan],
      3 => [
        double.tryParse(_speed.text) ?? double.nan,
        double.tryParse(_revs.text) ?? double.nan,
      ],
      4 => [double.tryParse(_tolerance.text) ?? double.nan],
      _ => const <double>[],
    };
    final error = tuneInputError(_kind, args);
    if (error != null) {
      showGuiToast(context, error, tone: ToastTone.warn);
      return;
    }
    unawaited(_run(1, args));
  }

  Future<void> _run(int op, [List<double> args = const <double>[]]) async {
    if (!mounted || !_current || _busy || (op == 1 && _active)) return;
    _invalidatePoll();
    setState(() => _busy = true);
    final s = await widget.state.tuneControl(op, _kind, args: args);
    if (!mounted || !_current) return;
    setState(() => _busy = false);
    if (s == null || s.kind != _kind) {
      showGuiToast(
        context,
        '整定请求未确认：${widget.state.lastError}',
        tone: ToastTone.error,
      );
      if (op == 2 && _runActive) unawaited(_stopFoc(quiet: true));
      _schedule(); // 仅读状态，不自动重发 START、SAVE 或 CLEAR。
      return;
    }
    if (op == 1) {
      _runActive = true;
      _applied = false;
      _captured.removeWhere((key) => key.startsWith('$_kind:'));
      widget.onLog('TUNE', '$_name 自整定开始');
    }
    if (op == 5) {
      _applied = false;
      _selectedId = null;
      _records.removeWhere((record) => record.kind == _kind);
      _status = null;
      showGuiToast(context, '已清除$_name存储记录，不等于清故障', tone: ToastTone.info);
      return;
    }
    _accept(s);
    if (op == 2) {
      if (_runActive) unawaited(_stopFoc(quiet: true));
      widget.onLog('TUNE', '$_name 已请求中止');
    }
  }

  Future<void> _erase() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('擦除$_name标定记录？'),
        content: const Text('此操作会删除设备 Flash 中的标定数据，不能用来清故障。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认擦除'),
          ),
        ],
      ),
    );
    if (ok == true && mounted && _current && !_active) await _run(5);
  }

  Future<void> _applySelected() async {
    final rec = _selectedRecord;
    if (rec == null || !rec.valid || _active) return;
    if (rec.kind == 3) {
      final latest = _currentRecords
          .where((r) => r.kind == 3)
          .fold<_TuneRecord?>(
            null,
            (best, r) => best == null || r.id > best.id ? r : best,
          );
      if (latest?.id != rec.id) {
        showGuiToast(
          context,
          '齿槽/传动表只能应用最近一次当前结果，旧历史表不可回放',
          tone: ToastTone.warn,
        );
        return;
      }
      await _applyAndSaveCogging();
      return;
    }
    if (!await _ensureFocOff() || !mounted || !_current) return;
    _applied = false;
    final s = await widget.state.tuneControl(6, rec.kind, args: rec.applyArgs);
    if (!mounted || !_current) return;
    setState(() {
      _busy = false;
      if (s != null) _status = s;
    });
    if (s == null) {
      showGuiToast(
        context,
        '应用历史结果失败：${widget.state.lastError}',
        tone: ToastTone.error,
      );
    } else {
      _applied = true;
      widget.onLog('TUNE', '已应用历史结果 #${rec.id}');
      showGuiToast(context, '已应用历史结果 #${rec.id}', tone: ToastTone.success);
    }
  }

  void _clearRecords() {
    setState(() {
      _records.clear();
      _captured.clear();
      _selectedId = null;
    });
  }

  Future<void> _enableFoc() async {
    if (!mounted || !_current || _active || _busy) return;
    setState(() => _busy = true);
    final ok = await widget.state.ctrlStart();
    if (mounted && _current) setState(() => _busy = false);
    if (!mounted || !_current) return;
    showGuiToast(
      context,
      ok ? '使能请求已接收，请核对运行状态' : 'FOC 使能失败：${widget.state.lastError}',
      tone: ok ? ToastTone.success : ToastTone.error,
    );
  }

  Future<void> _stopFoc({bool quiet = false}) async {
    if (!mounted || !_current) return;
    _runActive = false;
    final ok = await widget.state.ctrlStop();
    if (!mounted || !_current || (quiet && ok)) return;
    showGuiToast(
      context,
      ok ? '停机请求已接收，等待状态回读' : 'FOC 停止失败：${widget.state.lastError}',
      tone: ok ? ToastTone.info : ToastTone.error,
    );
  }

  Future<bool> _ensureFocOff() async {
    if (_busy || _active || !mounted || !_current) return false;
    _invalidatePoll();
    setState(() => _busy = true);
    final ok = await widget.state.stopAndWaitIdle();
    if (!mounted || !_current) return false;
    if (!ok) {
      setState(() => _busy = false);
      showGuiToast(
        context,
        '停止未确认，操作取消：${widget.state.lastError}',
        tone: ToastTone.error,
      );
      return false;
    }
    _runActive = false;
    return true;
  }

  Future<void> _applyCurrent() async {
    if (_busy || !_valid) return;
    if (!await _ensureFocOff() || !mounted || !_current) return;
    _applied = false;
    final s = await widget.state.tuneControl(3, _kind);
    if (!mounted || !_current) return;
    setState(() {
      _busy = false;
      if (s != null) _status = s;
    });
    if (s == null) {
      showGuiToast(
        context,
        '应用失败：${widget.state.lastError}',
        tone: ToastTone.error,
      );
    } else {
      _applied = true;
      widget.onLog('TUNE', '$_name 当前结果已应用（RAM）');
      showGuiToast(context, '已应用当前结果，下一步可保存', tone: ToastTone.success);
    }
  }

  Future<void> _applyAndSaveCogging() async {
    if (_busy) return;
    if (!await _ensureFocOff() || !mounted || !_current) return;
    _applied = false;
    final applied = await widget.state.tuneControl(3, _kind);
    if (!mounted || !_current) return;
    if (applied == null) {
      setState(() => _busy = false);
      showGuiToast(
        context,
        '齿槽表应用失败：${widget.state.lastError}',
        tone: ToastTone.error,
      );
      return;
    }
    final session = widget.state.sessionStart;
    await Future<void>.delayed(const Duration(milliseconds: 120));
    if (!mounted || !_current) return;
    if (session != widget.state.sessionStart) {
      setState(() => _busy = false);
      showGuiToast(context, '连接已变更，未保存', tone: ToastTone.warn);
      return;
    }
    final saved = await widget.state.tuneControl(4, _kind);
    if (!mounted || !_current) return;
    setState(() {
      _busy = false;
      if (saved != null) _status = saved;
    });
    if (saved == null) {
      _applied = true;
      showGuiToast(
        context,
        '齿槽表已应用，但保存失败：${widget.state.lastError}',
        tone: ToastTone.error,
      );
      widget.onLog('TUNE', '齿槽表已应用（RAM），保存失败');
      return;
    }
    _applied = true;
    widget.onLog('TUNE', '齿槽表已应用并保存 flash');
    await _reportSaved('齿槽表已应用并保存');
  }

  Future<void> _saveCurrent() async {
    if (_busy || !_valid || !_applied) return;
    if (!await _ensureFocOff() || !mounted || !_current) return;
    final s = await widget.state.tuneControl(4, _kind);
    if (!mounted || !_current) return;
    setState(() {
      _busy = false;
      if (s != null) _status = s;
    });
    if (s == null) {
      showGuiToast(
        context,
        '保存失败：${widget.state.lastError}',
        tone: ToastTone.error,
      );
    } else {
      widget.onLog('TUNE', '$_name 结果已保存 flash');
      await _reportSaved('整定结果已保存');
    }
  }

  Future<void> _reportSaved(String message) async {
    final faults = await widget.state.readBackFaults();
    if (!mounted || !_current) return;
    if (faults == null) {
      showGuiToast(context, '$message，但故障回读失败，请核对状态', tone: ToastTone.warn);
    } else if (faults != 0) {
      showGuiToast(
        context,
        '$message · ${tuneFaultText(faults)}',
        tone: ToastTone.warn,
      );
    } else {
      showGuiToast(context, message, tone: ToastTone.success);
    }
  }

  List<(String, String)> _results() => _rowsFor(_status);

  List<(String, String)> _rowsFor(TuneStatusDto? s) {
    if (s == null) return const <(String, String)>[('状态', '无数据')];
    String f(double v, [int digits = 3]) => v.toStringAsFixed(digits);
    return switch (_kind) {
      0 => <(String, String)>[
        ('读错 / 跳变 / 保持', '${s.u0} / ${s.u1} / ${s.u2}'),
        ('探针行程', '${f(s.f6, 4)} rad'),
        ('电角度偏移', '${f(s.f0, 4)} rad'),
        ('方向', f(s.f1, 0)),
        ('质量', f(s.f2)),
        ('极对/传动误差', '${f(s.f3 * 100, 2)} %'),
        ('验证峰值', '${f(s.f4, 2)} °'),
        ('峰值电流', '${f(s.f5, 2)} A'),
      ],
      1 => <(String, String)>[
        ('阶段 / 细因', '${s.u1} / ${s.u0}'),
        ('无效采样', '${s.u2}'),
        ('阶跃验收', s.u3 == 1 ? '通过' : '未确认'),
        ('Rs', '${f(s.f0, 5)} Ω'),
        ('Ld', '${f(s.f1, 6)} H'),
        ('Kp', f(s.f2, 4)),
        ('Ki', f(s.f3, 4)),
        ('带宽', '${f(s.f4, 1)} Hz'),
        ('Rs 残差', '${f(s.f5, 4)} V'),
      ],
      2 => <(String, String)>[
        ('总惯量', '${f(s.f0, 6)} kg·m²'),
        ('负载惯量', '${f(s.f1, 6)} kg·m²'),
        ('转子反射', '${f(s.f2, 6)} kg·m²'),
        ('中位值', f(s.f3, 6)),
        ('MAD', f(s.f4, 6)),
        ('有效/总采样', '${s.u0}/${s.u1}'),
      ],
      3 => <(String, String)>[
        ('转子 RMS', '${f(s.f0, 4)} N·m'),
        ('转子峰峰值', '${f(s.f1, 4)} N·m'),
        ('出轴 RMS', '${f(s.f2, 4)} N·m'),
        ('出轴峰峰值', '${f(s.f3, 4)} N·m'),
        ('采样数', '${s.u0}'),
        ('点位', '${s.u2 + 1}/${s.u1}'),
      ],
      _ => <(String, String)>[
        ('库仑摩擦', '${f(s.f0, 4)} N·m'),
        ('粘性摩擦', '${f(s.f1, 6)} N·m/(rad/s)'),
        ('残差 RMS', '${f(s.f2, 4)} N·m'),
        ('正反不对称', '${f(s.f3, 4)} N·m'),
        ('有效/坏样本', '${s.u0}/${s.u1}'),
      ],
    };
  }

  Widget _param(String label, TextEditingController controller) {
    final p = GuiPalette.of(context);
    final t = GuiTypeScale.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(label, style: t.label.copyWith(fontSize: 9, color: p.fgMute)),
        const SizedBox(width: 5),
        SizedBox(
          width: 70,
          height: 24,
          child: TextField(
            controller: controller,
            keyboardType: const TextInputType.numberWithOptions(
              signed: true,
              decimal: true,
            ),
            style: t.dense.copyWith(fontSize: 10, color: p.fgStrong),
            decoration: const InputDecoration(
              isDense: true,
              contentPadding: EdgeInsets.symmetric(horizontal: 5, vertical: 4),
            ),
          ),
        ),
      ],
    );
  }

  Widget _historyRow(BuildContext context, _TuneRecord r) {
    final p = GuiPalette.of(context);
    final t = GuiTypeScale.of(context);
    final selected = r.id == _selectedRecord?.id;
    final time =
        '${r.at.hour.toString().padLeft(2, '0')}:${r.at.minute.toString().padLeft(2, '0')}:${r.at.second.toString().padLeft(2, '0')}';
    return GestureDetector(
      onTap: () => setState(() => _selectedId = r.id),
      child: Container(
        margin: const EdgeInsets.only(bottom: 4),
        padding: const EdgeInsets.fromLTRB(7, 5, 7, 5),
        decoration: BoxDecoration(
          color: selected
              ? p.accent.withValues(alpha: 0.12)
              : p.bgBase.withValues(alpha: 0.18),
          border: Border.all(color: selected ? p.accent : p.lineDim),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Text(
                  '#${r.id}',
                  style: t.dense.copyWith(
                    fontSize: 10,
                    color: selected ? p.accent : p.fgStrong,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  r.recommendation,
                  style: t.label.copyWith(
                    fontSize: 9,
                    color: r.valid ? p.stNormal : p.stFault,
                  ),
                ),
                if (r.kind == 3) ...<Widget>[
                  const SizedBox(width: 6),
                  Text(
                    r.id ==
                            _currentRecords
                                .where((x) => x.kind == 3)
                                .map((x) => x.id)
                                .fold<int>(0, (a, b) => a > b ? a : b)
                        ? '可应用'
                        : '仅对比',
                    style: t.label.copyWith(
                      fontSize: 8,
                      color:
                          r.id ==
                              _currentRecords
                                  .where((x) => x.kind == 3)
                                  .map((x) => x.id)
                                  .fold<int>(0, (a, b) => a > b ? a : b)
                          ? p.valueGreen
                          : p.fgMute,
                    ),
                  ),
                ],
                const Spacer(),
                Text(
                  'score ${r.score.toStringAsFixed(1)} · $time',
                  style: t.dense.copyWith(fontSize: 9, color: p.fgDim),
                ),
                if (selected) ...<Widget>[
                  const SizedBox(width: 6),
                  Text(
                    '已选',
                    style: t.label.copyWith(fontSize: 9, color: p.accent),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 3),
            Wrap(
              spacing: 12,
              runSpacing: 2,
              children: <Widget>[
                for (final (k, v) in _rowsFor(r.toStatus()))
                  SizedBox(
                    width: 185,
                    child: Row(
                      children: <Widget>[
                        Text(
                          k,
                          style: t.label.copyWith(fontSize: 9, color: p.fgMute),
                        ),
                        const Spacer(),
                        Text(
                          v,
                          style: t.dense.copyWith(
                            fontSize: 9,
                            color: selected ? p.fgStrong : p.fgDim,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = GuiPalette.of(context);
    final t = GuiTypeScale.of(context);
    final s = _status;
    return HostPanel(
      index: 'B6',
      title: '自整定',
      latin: 'AUTO TUNING',
      trailing: HostChip(
        label: _stateText,
        color: _stateColor(p),
        filled: true,
      ),
      footer: const HostPanelFoot(
        left: '先使能 · 轴空闲 · 停机后应用并保存',
        right: 'STATUS READBACK · 300 ms',
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Wrap(
              spacing: 4,
              runSpacing: 4,
              children: <Widget>[
                for (final (id, name) in _types)
                  _TunePick(
                    label: name,
                    active: _kind == id,
                    onTap: _busy || _active
                        ? null
                        : () {
                            _invalidatePoll();
                            setState(() {
                              _kind = id;
                              _status = null;
                              _selectedId = null;
                              _applied = false;
                            });
                            _refresh();
                          },
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: <Widget>[
                Expanded(
                  child: LinearProgressIndicator(
                    value: (s?.progress ?? 0).clamp(0.0, 1.0),
                    minHeight: 5,
                    backgroundColor: p.lineDim,
                    color: _stateColor(p),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  s == null
                      ? 'WAIT'
                      : '${(s.progress * 100).toStringAsFixed(0)}% · ${(s.elapsedMs / 1000).toStringAsFixed(1)}s',
                  style: t.dense.copyWith(fontSize: 10, color: p.fgDim),
                ),
                if (s != null && s.failure != 0) ...<Widget>[
                  const SizedBox(width: 8),
                  Text(
                    'FAIL ${s.failure}',
                    style: t.dense.copyWith(fontSize: 10, color: p.stFault),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 5),
            Wrap(
              spacing: 5,
              runSpacing: 5,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                GuiButton(
                  label: 'FOC 使能',
                  onPressed: _busy || _active || !widget.state.confirmedIdle
                      ? null
                      : _enableFoc,
                ),
                GuiButton(
                  label: '开始',
                  variant: GuiButtonVariant.primary,
                  onPressed: _busy || _active || !widget.state.canStartTuning
                      ? null
                      : _start,
                ),
                GuiButton(
                  label: '停止',
                  onPressed: widget.state.connected ? () => _stopFoc() : null,
                ),
                GuiButton(
                  label: '应用',
                  onPressed: _busy || !_valid ? null : _applyCurrent,
                ),
                GuiButton(
                  label: '保存',
                  onPressed: _busy || !_valid || !_applied
                      ? null
                      : _saveCurrent,
                ),
                GuiButton(
                  label: '中止',
                  onPressed: _busy || !_active ? null : () => _run(2),
                ),
                HostFaultClearButton(state: widget.state),
                if (_kind == 1 || _kind == 3)
                  GuiButton(
                    label: _kind == 1 ? '擦除电流标定' : '擦除齿槽表',
                    onPressed: _busy || _active || !widget.state.confirmedIdle
                        ? null
                        : _erase,
                  ),
                GuiButton(label: '刷新', onPressed: _busy ? null : _refresh),
              ],
            ),
            if (_kind >= 2) ...<Widget>[
              const SizedBox(height: 5),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: <Widget>[
                  if (_kind == 2) _param('最大电流 A', _maxCurrent),
                  if (_kind == 3) ...<Widget>[
                    _param('速度 rad/s', _speed),
                    _param('每向圈数', _revs),
                  ],
                  if (_kind == 4) _param('容差', _tolerance),
                ],
              ),
            ],
            const SizedBox(height: 5),
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    if (widget.state.deviceFaults != 0)
                      Text(
                        tuneFaultText(widget.state.deviceFaults),
                        style: t.body.copyWith(fontSize: 11, color: p.stFault),
                      ),
                    if (s != null && (s.flags & 4) != 0)
                      Text(
                        'FAIL ${s.failure} · ${tuneFailure(s)}',
                        style: t.body.copyWith(fontSize: 11, color: p.stFault),
                      )
                    else if (_kind == 0)
                      Text(
                        '空载自由轴 · 先使能再开始 · 双向扫描与探针约 26 s · 完成后停机',
                        style: t.body.copyWith(fontSize: 11, color: p.fgDim),
                      ),
                    Row(
                      children: <Widget>[
                        Text(
                          '当前结果',
                          style: t.label.copyWith(fontSize: 9, color: p.fgMute),
                        ),
                        const Spacer(),
                        Text(
                          _stateText,
                          style: t.dense.copyWith(
                            fontSize: 9,
                            color: _stateColor(p),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Wrap(
                      spacing: 12,
                      runSpacing: 4,
                      children: <Widget>[
                        for (final (k, v) in _results())
                          SizedBox(
                            width: 190,
                            child: Row(
                              children: <Widget>[
                                Text(
                                  k,
                                  style: t.label.copyWith(
                                    fontSize: 10,
                                    color: p.fgMute,
                                  ),
                                ),
                                const Spacer(),
                                Text(
                                  v,
                                  style: t.dense.copyWith(
                                    fontSize: 10,
                                    color: p.fgStrong,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: <Widget>[
                        Text(
                          '历史结果 ${_currentRecords.length} · 按推荐度排序',
                          style: t.label.copyWith(fontSize: 9, color: p.fgMute),
                        ),
                        const Spacer(),
                        if (_kind == 3)
                          Text(
                            '应用选中 = 应用并保存当前齿槽表',
                            style: t.label.copyWith(
                              fontSize: 9,
                              color: p.valueOrange,
                            ),
                          ),
                        const SizedBox(width: 6),
                        GuiButton(
                          label: '应用选中',
                          variant: GuiButtonVariant.primary,
                          onPressed:
                              _busy ||
                                  _active ||
                                  !(_selectedRecord?.valid ?? false)
                              ? null
                              : _applySelected,
                        ),
                        const SizedBox(width: 5),
                        GuiButton(
                          label: '清空记录',
                          onPressed: _busy ? null : _clearRecords,
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    if (_currentRecords.isEmpty)
                      Text(
                        '尚无历史结果；每次完成/失败的自整定都会在这里归档。',
                        style: t.label.copyWith(fontSize: 9, color: p.fgMute),
                      )
                    else
                      for (final r in _currentRecords) _historyRow(context, r),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TunePick extends StatelessWidget {
  const _TunePick({
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = GuiPalette.of(context);
    final t = GuiTypeScale.of(context);
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(
          color: active ? p.accent.withValues(alpha: 0.16) : p.bgBase,
          border: Border.all(color: active ? p.accent : p.lineDim),
        ),
        child: Text(
          label,
          style: t.body.copyWith(
            fontSize: 10,
            color: active ? p.fgStrong : p.fgDim,
          ),
        ),
      ),
    );
  }
}

class _StepPainter extends CustomPainter {
  _StepPainter({required this.palette});

  final GuiPalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()
      ..color = palette.lineDim.withValues(alpha: 0.65)
      ..strokeWidth = 0.7;
    for (var i = 0; i <= 6; i++) {
      final y = size.height * i / 6;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    final path = Path();
    for (var i = 0; i < 120; i++) {
      final x = size.width * i / 119;
      final tt = i / 12.0;
      final y =
          size.height *
          (0.72 - 0.45 * (1 - math.exp(-tt) * math.cos(tt * 2.6)));
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = palette.valueCyan
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4,
    );
  }

  @override
  bool shouldRepaint(covariant _StepPainter old) => old.palette != palette;
}

class HostScopePage extends StatelessWidget {
  const HostScopePage({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final p = GuiPalette.of(context);
    final t = GuiTypeScale.of(context);
    final history = state.chartHistory;
    final rms = state.liveStatus ? phaseWindowRms(history) : null;
    final mean = rms == null ? 0.0 : rms.reduce((a, b) => a + b) / 3;
    final deviation = rms == null || mean <= 1e-6
        ? null
        : rms.map((v) => (v - mean).abs()).reduce(math.max) * 100 / mean;
    return HostPanel(
      index: 'C1',
      title: '三相电流',
      latin: 'PHASE CURRENT SCOPE',
      trailing: HostChip(
        label: '${history.len} / ${ChartHistory.capacity} SAMPLES',
        color: p.accent,
      ),
      footer: const HostPanelFoot(
        left: 'IU / IV / IW · 拖动平移 / 滚轮缩放',
        right: 'STREAM',
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(6, 6, 6, 6),
              child: TrendChart(
                history: state.chartHistory,
                freshness: state.freshnessOf(AppState.statusTileKey('I_U')),
              ),
            ),
          ),
          const SizedBox(width: 6),
          SizedBox(
            width: 214,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(6, 6, 6, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Expanded(
                    child: HostPanel(
                      index: 'C2',
                      title: '测量',
                      latin: 'MEASURE',
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: Column(
                          children: <Widget>[
                            _ScopeMeasure(
                              label: 'U 相有效值',
                              value: rms == null
                                  ? '—'
                                  : '${rms[0].toStringAsFixed(2)} A',
                              color: p.valueCyan,
                            ),
                            _ScopeMeasure(
                              label: 'V 相有效值',
                              value: rms == null
                                  ? '—'
                                  : '${rms[1].toStringAsFixed(2)} A',
                              color: p.valueGreen,
                            ),
                            _ScopeMeasure(
                              label: 'W 相有效值',
                              value: rms == null
                                  ? '—'
                                  : '${rms[2].toStringAsFixed(2)} A',
                              color: p.valueMagenta,
                            ),
                            _ScopeMeasure(
                              label: '不平衡度',
                              value: deviation == null
                                  ? '—'
                                  : '${deviation.toStringAsFixed(1)} %',
                              color: p.valueOrange,
                            ),
                            const Spacer(),
                            Text(
                              '最近 ≤100 ms · 标称 ${history.sampleRateHz} Hz',
                              style: t.label.copyWith(
                                fontSize: 10,
                                color: p.fgMute,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  HostPanel(
                    index: 'C3',
                    title: '触发（未启用）',
                    latin: 'TRIGGER',
                    expand: false,
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Column(
                        children: <Widget>[
                          _TriggerCell(
                            label: '源 SOURCE',
                            value: '—',
                            color: p.valueCyan,
                          ),
                          _TriggerCell(
                            label: '边沿 EDGE',
                            value: '—',
                            color: p.fg,
                          ),
                          _TriggerCell(
                            label: '电平 LEVEL',
                            value: '—',
                            color: p.valueMagenta,
                          ),
                          _TriggerCell(
                            label: '模式 MODE',
                            value: '—',
                            color: p.stNormal,
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: <Widget>[
                              Expanded(
                                child: GuiButton(
                                  label: '强制触发',
                                  onPressed: null,
                                ),
                              ),
                              const SizedBox(width: 5),
                              Expanded(
                                child: GuiButton(
                                  label: '保存快照',
                                  onPressed: null,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ScopeMeasure extends StatelessWidget {
  const _ScopeMeasure({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final p = GuiPalette.of(context);
    final t = GuiTypeScale.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: <Widget>[
          Container(width: 3, height: 16, color: color),
          const SizedBox(width: 6),
          Text(label, style: t.body.copyWith(fontSize: 10, color: p.fgDim)),
          const Spacer(),
          Text(value, style: t.dense.copyWith(fontSize: 11, color: color)),
        ],
      ),
    );
  }
}

class _TriggerCell extends StatelessWidget {
  const _TriggerCell({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final p = GuiPalette.of(context);
    final t = GuiTypeScale.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 3),
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
      decoration: BoxDecoration(border: Border.all(color: p.lineDim)),
      child: Row(
        children: <Widget>[
          Text(label, style: t.label.copyWith(fontSize: 6, color: p.fgMute)),
          const Spacer(),
          Text(value, style: t.dense.copyWith(fontSize: 8, color: color)),
        ],
      ),
    );
  }
}

class HostParamsPage extends StatelessWidget {
  const HostParamsPage({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    return HostPanel(
      index: 'D1',
      title: '参数表',
      latin: 'PARAMETER TABLE',
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          HostChip(
            label: '${state.metas.length} ITEMS',
            color: GuiPalette.of(context).accent,
          ),
          const SizedBox(width: 6),
          GuiButton(
            label: '导入 YAML',
            icon: Icons.upload_file,
            onPressed: () => importUnifiedYaml(context, state),
          ),
        ],
      ),
      footer: const HostPanelFoot(
        left: 'METADATA DRIVEN · READ / WRITE / COMMIT',
        right: 'YAML IMPORT · DIFF CONFIRM',
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 12),
        child: ParamZone(state: state),
      ),
    );
  }
}

class HostTerminalPage extends StatefulWidget {
  const HostTerminalPage({super.key, required this.state});

  final AppState state;

  @override
  State<HostTerminalPage> createState() => _HostTerminalPageState();
}

class _HostTerminalPageState extends State<HostTerminalPage> {
  late Terminal _terminal;
  final FocusNode _focus = FocusNode();
  StreamSubscription<String>? _sub;
  String? _port;
  int _baud = 115200;
  bool _connecting = false;
  bool _connected = false;
  bool _autoTried = false;
  bool _releasing = false;
  String _status = 'IDLE';

  @override
  void initState() {
    super.initState();
    _terminal = _makeTerminal();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _refreshPorts();
    });
  }

  @override
  void dispose() {
    _releasing = true;
    _sub?.cancel();
    if (_connecting || _connected) unawaited(widget.state.closeSerial());
    _focus.dispose();
    _terminal.onOutput = null;
    super.dispose();
  }

  Terminal _makeTerminal() =>
      Terminal(maxLines: 10000, onOutput: _onTerminalOutput);

  Future<void> _onTerminalOutput(String data) async {
    if (!_connected) return;
    await widget.state.writeSerial(utf8.encode(data));
  }

  Future<void> _refreshPorts() async {
    await widget.state.refreshSerialPorts();
    if (!mounted) return;
    setState(() {
      final current = _port;
      if (current == null ||
          !widget.state.serialPorts.any((p) => p.portName == current)) {
        final g6618 = widget.state.serialPorts
            .where((p) => p.usbVid == 0x34B7)
            .toList();
        _port = g6618.isNotEmpty
            ? g6618.first.portName
            : (widget.state.serialPorts.isEmpty
                  ? null
                  : widget.state.serialPorts.first.portName);
      }
    });
    if (!_autoTried &&
        Platform.environment['G6618_SERIAL_AUTOCONNECT'] == '1' &&
        _port != null) {
      _autoTried = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _connectOrClose());
    }
  }

  Future<void> _releasePort(String status) async {
    if (_releasing) return;
    _releasing = true;
    final sub = _sub;
    _sub = null;
    await sub?.cancel();
    try {
      await widget.state.closeSerial();
    } catch (_) {
      // The OS may already have removed the port after unplug.
    }
    // A closed port is a new terminal session: replace the Terminal object
    // (and therefore TerminalView's ObjectKey) so the viewport is visibly
    // cleared immediately, not only after the next keypress/tab switch.
    final oldTerminal = _terminal;
    oldTerminal.onOutput = null;
    final freshTerminal = _makeTerminal();
    if (mounted) {
      setState(() {
        _terminal = freshTerminal;
        _connected = false;
        _connecting = false;
        _port = null;
        _status = status;
      });
    }
    _releasing = false;
  }

  Future<void> _connectOrClose() async {
    if (_connected) {
      await _releasePort('CLOSED');
      return;
    }
    final port = _port;
    if (port == null) {
      showGuiToast(context, '没有可用的串口，请刷新后选择', tone: ToastTone.warn);
      return;
    }
    setState(() {
      _connecting = true;
      _status = 'OPENING $port @ $_baud';
    });
    try {
      await widget.state.closeSerial();
      final bytes = widget.state.openSerial(port, _baud);
      _sub = utf8.decoder
          .bind(bytes)
          .listen(
            (text) {
              _terminal.write(text);
              if (!mounted) return;
              setState(() {});
            },
            onError: (Object e) async {
              await _releasePort('ERROR');
              if (!mounted) return;
              showGuiToast(context, '串口错误：$e', tone: ToastTone.error);
            },
            onDone: () async {
              await _releasePort('PORT CLOSED');
            },
          );
      if (!mounted) return;
      setState(() {
        _connecting = false;
        _connected = true;
        _status = 'OPEN $port @ $_baud';
      });
      _focus.requestFocus();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _connecting = false;
        _connected = false;
        _status = 'ERROR';
      });
      showGuiToast(context, '打开串口失败：$e', tone: ToastTone.error);
    }
  }

  Future<void> _sendRaw(List<int> bytes) async {
    if (!_connected) return;
    await widget.state.writeSerial(bytes);
  }

  void _clearScreen() {
    _terminal.write('\x1b[2J\x1b[3J\x1b[H');
    _focus.requestFocus();
  }

  Future<void> _copyAll() async {
    final text = _terminal.buffer.getText();
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) {
      showGuiToast(context, '终端内容已复制', tone: ToastTone.info);
    }
  }

  static const _crt = GuiPalette.silicon();

  TerminalTheme _theme() {
    const p = _crt;
    return TerminalTheme(
      cursor: p.accent,
      selection: p.accent.withValues(alpha: 0.24),
      foreground: p.fgStrong,
      background: p.bgBase,
      black: const Color(0xFF0B1112),
      red: p.stFault,
      green: p.stNormal,
      yellow: p.stWarn,
      blue: p.valueCyan,
      magenta: p.valueMagenta,
      cyan: p.valueCyan,
      white: p.fgStrong,
      brightBlack: p.fgMute,
      brightRed: p.stFault,
      brightGreen: p.stNormal,
      brightYellow: p.stWarn,
      brightBlue: p.accent,
      brightMagenta: p.valueMagenta,
      brightCyan: p.accent,
      brightWhite: Colors.white,
      searchHitBackground: p.valueOrange.withValues(alpha: 0.25),
      searchHitBackgroundCurrent: p.valueOrange.withValues(alpha: 0.45),
      searchHitForeground: p.fgStrong,
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = GuiPalette.of(context);
    final t = GuiTypeScale.of(context);
    final ports = widget.state.serialPorts;
    return HostPanel(
      index: 'T1',
      title: '串口终端',
      latin: 'USB CDC TERMINAL · VT100 / ANSI',
      trailing: HostChip(
        label: _status,
        color: _connected ? p.stNormal : (_connecting ? p.stWarn : p.fgDim),
        filled: true,
      ),
      footer: const HostPanelFoot(
        left: '点击终端区域直接输入 · CTRL+C 中断 · CTRL+D EOF · CTRL+L 清屏 · F5 刷新',
        right: 'RAW SERIAL · UTF-8 / ANSI',
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(9, 7, 9, 7),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            LayoutBuilder(
              builder: (context, constraints) {
                final portWidth = constraints.hasBoundedWidth
                    ? math.min(
                        560.0,
                        math.max(280.0, constraints.maxWidth * 0.48),
                      )
                    : 560.0;
                return Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    SizedBox(
                      width: portWidth,
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          isExpanded: true,
                          value: _port,
                          hint: Text(
                            '选择串口设备',
                            style: t.label.copyWith(
                              fontSize: 11,
                              color: p.fgMute,
                            ),
                          ),
                          dropdownColor: p.bgPanel,
                          style: t.dense.copyWith(
                            fontSize: 12,
                            color: p.fgStrong,
                          ),
                          items: <DropdownMenuItem<String>>[
                            for (final port in ports)
                              DropdownMenuItem<String>(
                                value: port.portName,
                                child: Text(
                                  '${port.portName}  ·  ${port.kind}  ${port.detail}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          onChanged: _connected
                              ? null
                              : (v) => setState(() => _port = v),
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 108,
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<int>(
                          isExpanded: true,
                          value: _baud,
                          dropdownColor: p.bgPanel,
                          style: t.dense.copyWith(
                            fontSize: 12,
                            color: p.fgStrong,
                          ),
                          items: const <DropdownMenuItem<int>>[
                            DropdownMenuItem(value: 9600, child: Text('9600')),
                            DropdownMenuItem(
                              value: 19200,
                              child: Text('19200'),
                            ),
                            DropdownMenuItem(
                              value: 38400,
                              child: Text('38400'),
                            ),
                            DropdownMenuItem(
                              value: 57600,
                              child: Text('57600'),
                            ),
                            DropdownMenuItem(
                              value: 115200,
                              child: Text('115200'),
                            ),
                            DropdownMenuItem(
                              value: 230400,
                              child: Text('230400'),
                            ),
                            DropdownMenuItem(
                              value: 460800,
                              child: Text('460800'),
                            ),
                            DropdownMenuItem(
                              value: 921600,
                              child: Text('921600'),
                            ),
                          ],
                          onChanged: _connected
                              ? null
                              : (v) => setState(() => _baud = v ?? 115200),
                        ),
                      ),
                    ),
                    GuiButton(label: '刷新', onPressed: _refreshPorts),
                    GuiButton(
                      label: _connected ? '断开' : '连接',
                      variant: _connected
                          ? GuiButtonVariant.danger
                          : GuiButtonVariant.primary,
                      onPressed: _connecting ? null : _connectOrClose,
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 6),
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  color: _crt.bgBase,
                  border: Border.all(color: p.line),
                ),
                clipBehavior: Clip.hardEdge,
                child: TerminalView(
                  key: ObjectKey(_terminal),
                  _terminal,
                  theme: _theme(),
                  textStyle: const TerminalStyle(
                    fontFamily: 'Consolas',
                    fontFamilyFallback: <String>[
                      'Cascadia Mono',
                      'Microsoft YaHei UI',
                      'Microsoft YaHei',
                      'SimSun',
                      'monospace',
                    ],
                    fontSize: 14,
                    height: 1.25,
                  ),
                  focusNode: _focus,
                  autofocus: true,
                  hardwareKeyboardOnly: true,
                  readOnly: !_connected,
                  padding: const EdgeInsets.all(8),
                  backgroundOpacity: 1,
                  cursorType: TerminalCursorType.block,
                  alwaysShowCursor: true,
                ),
              ),
            ),
            const SizedBox(height: 6),
            Row(
              children: <Widget>[
                Text(
                  _connected ? '终端已接管键盘输入' : '连接串口后点击终端区域开始输入',
                  style: t.label.copyWith(fontSize: 9, color: p.fgMute),
                ),
                const Spacer(),
                _TermButton(
                  label: 'Ctrl+C',
                  onTap: () => _sendRaw(<int>[0x03]),
                ),
                _TermButton(
                  label: 'Ctrl+D',
                  onTap: () => _sendRaw(<int>[0x04]),
                ),
                _TermButton(label: 'Ctrl+L', onTap: _clearScreen),
                _TermButton(label: '清屏', onTap: _clearScreen),
                _TermButton(label: '复制', onTap: _copyAll),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _TermButton extends StatelessWidget {
  const _TermButton({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = GuiPalette.of(context);
    final t = GuiTypeScale.of(context);
    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(left: 4),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        decoration: BoxDecoration(border: Border.all(color: p.lineDim)),
        child: Text(
          label,
          style: t.label.copyWith(fontSize: 6, color: p.fgDim),
        ),
      ),
    );
  }
}

/// Verification in the preview and at write time must mean the same thing.
bool isCompleteOta(FirmwareInfoDto fw) =>
    fw.valid &&
    fw.path.toLowerCase().endsWith('.ota') &&
    fw.isPackage &&
    fw.slotAVersion == fw.packageVersion &&
    fw.slotBVersion == fw.packageVersion;

class _FirmwareDiff extends StatelessWidget {
  const _FirmwareDiff({
    required this.selected,
    required this.current,
    required this.targetSlot,
  });

  final FirmwareInfoDto? selected;
  final BootInfoDto? current;
  final int? targetSlot;

  String _slot(int? s) => switch (s) {
    0 => 'A',
    1 => 'B',
    _ => '—',
  };

  @override
  Widget build(BuildContext context) {
    final p = GuiPalette.of(context);
    final t = GuiTypeScale.of(context);
    final fw = selected;
    final usable = fw != null && isCompleteOta(fw);
    final cur = current;
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 9, 10, 9),
      decoration: BoxDecoration(
        color: p.bgBase.withValues(alpha: 0.30),
        border: Border.all(color: p.line),
      ),
      child: fw == null
          ? Text(
              '选择或输入固件后，在此对比镜像与当前活动固件。',
              style: t.label.copyWith(fontSize: 12, color: p.fgMute),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Text(
                      fw.isPackage ? '单一升级产物 / PACKAGE' : '选中镜像 / IMAGE',
                      style: t.label.copyWith(fontSize: 12, color: p.fgMute),
                    ),
                    const Spacer(),
                    HostChip(
                      label: usable ? 'VERIFIED' : 'INVALID',
                      color: usable ? p.stNormal : p.stFault,
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '${fw.path}  ·  ${fw.fileSize} B',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.dense.copyWith(fontSize: 12, color: p.fgDim),
                ),
                const SizedBox(height: 5),
                if (fw.isPackage)
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: _kv(
                          t,
                          p,
                          'PACKAGE',
                          'v${fw.packageVersion}',
                          p.fgStrong,
                        ),
                      ),
                      Expanded(
                        child: _kv(
                          t,
                          p,
                          'A 槽',
                          fw.slotAVersion == null ? '—' : 'v${fw.slotAVersion}',
                          p.valueCyan,
                        ),
                      ),
                      Expanded(
                        child: _kv(
                          t,
                          p,
                          'B 槽',
                          fw.slotBVersion == null ? '—' : 'v${fw.slotBVersion}',
                          p.valueMagenta,
                        ),
                      ),
                    ],
                  )
                else
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: _kv(
                          t,
                          p,
                          'SLOT',
                          _slot(fw.slot),
                          p.valueMagenta,
                        ),
                      ),
                      Expanded(
                        child: _kv(
                          t,
                          p,
                          'VERSION',
                          'v${fw.version}',
                          p.fgStrong,
                        ),
                      ),
                      Expanded(
                        child: _kv(
                          t,
                          p,
                          'CRC32',
                          '0x${fw.payloadCrc32.toRadixString(16).toUpperCase().padLeft(8, '0')}',
                          p.valueCyan,
                        ),
                      ),
                    ],
                  ),
                if (!usable)
                  Text(
                    fw.valid ? '需完整 .ota 包，A/B 版本必须与包版本一致' : fw.error,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: t.label.copyWith(color: p.stFault),
                  ),
                if (cur != null && usable) ...<Widget>[
                  const SizedBox(height: 5),
                  Divider(color: p.lineDim, height: 1),
                  const SizedBox(height: 5),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: _kv(t, p, '运行', _slot(cur.runningSlot), p.fg),
                      ),
                      Expanded(
                        child: _kv(t, p, '活动', _slot(cur.activeSlot), p.fg),
                      ),
                      Expanded(
                        child: _kv(
                          t,
                          p,
                          '目标',
                          _slot(targetSlot ?? cur.targetSlot),
                          p.valueOrange,
                        ),
                      ),
                      Expanded(
                        child: _kv(
                          t,
                          p,
                          'A/B',
                          '${cur.slotAVersion == null ? '—' : 'v${cur.slotAVersion}'} / ${cur.slotBVersion == null ? '—' : 'v${cur.slotBVersion}'}',
                          p.fgDim,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Text(
                    _diffLine(cur),
                    style: t.label.copyWith(fontSize: 12, color: p.stNormal),
                  ),
                ],
              ],
            ),
    );
  }

  Widget _kv(
    GuiTypeScale t,
    GuiPalette p,
    String key,
    String value,
    Color color,
  ) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text('$key ', style: t.label.copyWith(fontSize: 11, color: p.fgMute)),
        Flexible(
          child: Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.dense.copyWith(fontSize: 12, color: color),
          ),
        ),
      ],
    );
  }

  String _diffLine(BootInfoDto cur) {
    final target = _slot(targetSlot ?? cur.targetSlot);
    return 'A/B 双镜像自动选择 · DFU 目标 $target · 当前运行 ${_slot(cur.runningSlot)}';
  }
}

String _defaultFirmwarePath() {
  final envRoot = Platform.environment['G6618_PROJECT_ROOT'];
  final exeDir = File(Platform.resolvedExecutable).parent;
  final roots = <Directory>[
    exeDir,
    Directory.current,
    if (envRoot != null && envRoot.isNotEmpty) Directory(envRoot),
  ];

  // Portable distribution layout: <exe dir>/firmware/g6618_firmware.ota.
  for (final root in roots) {
    final packaged = File(
      '${root.path}${Platform.pathSeparator}firmware'
      '${Platform.pathSeparator}g6618_firmware.ota',
    );
    if (packaged.existsSync()) return packaged.path;
  }

  // Development layout: walk up until build/output/g6618_firmware.ota.
  for (final start in roots) {
    var dir = start;
    for (var depth = 0; depth < 10; depth++) {
      final candidate = File(
        '${dir.path}${Platform.pathSeparator}build'
        '${Platform.pathSeparator}output'
        '${Platform.pathSeparator}g6618_firmware.ota',
      );
      if (candidate.existsSync()) return candidate.path;
      final parent = dir.parent;
      if (parent.path == dir.path) break;
      dir = parent;
    }
  }
  return '${exeDir.path}${Platform.pathSeparator}firmware'
      '${Platform.pathSeparator}g6618_firmware.ota';
}

class HostDfuPage extends StatefulWidget {
  const HostDfuPage({super.key, required this.state});

  final AppState state;

  @override
  State<HostDfuPage> createState() => _HostDfuPageState();
}

class _HostDfuPageState extends State<HostDfuPage> {
  late final TextEditingController _path;
  final List<String> _log = <String>[
    '内置 nusb DFU 1.1',
    '目标 VID:PID = 34B7:6619',
    '写入前确认 FOC OFF',
    '写入后请重连同一设备，刷新核对启动槽和版本',
  ];
  bool _busy = false;
  String _status = 'IDLE · 等待操作';
  String? _serial;
  FirmwareInfoDto? _firmwareInfo;
  int _inspection = 0;
  bool _scanning = false;
  bool _pending = false;
  Timer? _progressWatch;
  List<DfuDeviceDto> get _devices {
    final devices = widget.state.dfuDevices;
    return devices
        .where(
          (d) =>
              (d.serial.isNotEmpty || devices.length == 1) &&
              devices.where((other) => other.serial == d.serial).length == 1,
        )
        .toList();
  }

  String? get _selected =>
      _devices.any((d) => d.serial == _serial) ? _serial : null;
  Future<void> _exclusive(Future<void> Function() action) async {
    if (_pending || _busy || _scanning || widget.state.firmwareBusy) return;
    final state = widget.state;
    state.firmwareBusy = true;
    setState(() => _pending = true);
    try {
      await action();
    } finally {
      if (!_busy) state.firmwareBusy = false;
      if (mounted) setState(() => _pending = false);
    }
  }

  void _finish(String result, String detail, {bool failed = true}) {
    if (!mounted || !_busy) return;
    _progressWatch?.cancel();
    widget.state.firmwareBusy = false;
    setState(() {
      _busy = false;
      if (!failed) _dfuProgress = 1;
      _dfuProgressText = detail;
      _status = result;
    });
    _append('[${failed ? "ERR" : "DFU"}] $detail');
  }

  void _watchProgress() {
    _progressWatch?.cancel();
    _progressWatch = Timer(const Duration(seconds: 30), () {
      if (!mounted || !_busy) return;
      setState(() => _status = 'TIMEOUT · UNKNOWN');
      _append('[WARN] 30 秒无进度，原生写入可能仍在进行，请勿重复写入或断电');
    });
  }

  int _updateStrategy = 0;
  Timer? _scanTimer;
  StreamSubscription<DfuProgressDto>? _dfuSub;
  double _dfuProgress = 0;
  String _dfuProgressText = '';

  @override
  void initState() {
    super.initState();
    _path = TextEditingController(text: _defaultFirmwarePath());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _refreshDfu();
    });
    _scanTimer = Timer(const Duration(milliseconds: 1800), () {
      if (mounted) _refreshDfu();
    });
  }

  @override
  void dispose() {
    _progressWatch?.cancel();
    _scanTimer?.cancel();
    _dfuSub?.cancel();
    _path.dispose();
    super.dispose();
  }

  void _append(String line) {
    if (!mounted) return;
    setState(() {
      _log.add(line);
      if (_log.length > 100) _log.removeAt(0);
    });
  }

  int? get _dfuTargetSlot => _selected == null
      ? (widget.state.dfuDevices.isEmpty
            ? widget.state.bootInfo?.targetSlot
            : null)
      : _devices.firstWhere((d) => d.serial == _selected).targetSlot;

  Future<void> _pickFirmware() async {
    const group = XTypeGroup(
      label: 'G6618 firmware',
      extensions: <String>['ota'],
    );
    final file = await openFile(acceptedTypeGroups: <XTypeGroup>[group]);
    if (file == null || !mounted || _pending || _busy) return;
    _path.text = file.path;
    await _inspectFirmware();
  }

  Future<void> _inspectFirmware() async {
    final id = ++_inspection;
    final path = _path.text.trim();
    setState(() => _firmwareInfo = null);
    if (path.isEmpty) return;
    final info = await widget.state.inspectFirmware(path);
    if (!mounted || id != _inspection || path != _path.text.trim()) return;
    setState(() => _firmwareInfo = info);
    if (info != null && !isCompleteOta(info)) {
      _append(
        info.valid
            ? '[ERR] 请选择 A/B 版本一致的 .ota'
            : '[ERR] image rejected: ${info.error}',
      );
    }
  }

  Future<void> _refreshDfu() async {
    if (!mounted || _pending || _busy || _scanning) return;
    setState(() => _scanning = true);
    try {
      await widget.state.refreshDfuDevices();
      if (!mounted) return;
      await widget.state.refreshBootInfo();
      if (!mounted) return;
      setState(() {
        // The filtered list may contain only one unique serial on a multi-board
        // bus. Never silently retarget the previous selection after a refresh.
        _serial ??= selectUsbSerial(
          widget.state.dfuDevices.map((d) => d.serial),
          null,
        );
        _status =
            widget.state.bootCheck ??
            (_devices.isEmpty
                ? 'NO DFU DEVICE'
                : 'FOUND ${_devices.length} DEVICE(S)');
      });
      _append('[SCAN] $_status');
      await _inspectFirmware();
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _switchSlot(int slot) async {
    if (!widget.state.connected) {
      showGuiToast(context, '请先连接应用固件', tone: ToastTone.warn);
      return;
    }
    if (!widget.state.confirmedIdle || widget.state.stopping) {
      showGuiToast(context, '请先停止电机', tone: ToastTone.warn);
      return;
    }
    final info = widget.state.bootInfo;
    final valid = slot == 0
        ? (info?.slotAValid ?? false)
        : (info?.slotBValid ?? false);
    if (!valid) {
      showGuiToast(context, '目标槽没有有效镜像，不能切换', tone: ToastTone.error);
      return;
    }
    final ok = await widget.state.bootSetActive(slot);
    if (!mounted) return;
    if (!ok) {
      showGuiToast(
        context,
        '设置活动槽失败：${widget.state.lastError}',
        tone: ToastTone.error,
      );
      return;
    }
    _append('[OK] active slot set to ${slot == 0 ? 'A' : 'B'}; rebooting');
    showGuiToast(
      context,
      '已设为 ${slot == 0 ? 'A' : 'B'} 槽，正在重启',
      tone: ToastTone.success,
    );
    final state = widget.state;
    final version = slot == 0 ? info?.slotAVersion : info?.slotBVersion;
    if (version != null) state.expectedBoot = (slot, version);
    final ack = await state.bootReboot();
    if (ack) state.markLinkLost();
    _append(ack ? '[BOOT] 请重连后刷新核对槽位' : '[WARN] 重启应答未确认，请检查连接并刷新');
  }

  Future<void> _enterDfu() async {
    if (!widget.state.connected) {
      showGuiToast(context, '请先连接应用固件，才能指定 DFU 目标槽', tone: ToastTone.warn);
      return;
    }
    final info = widget.state.bootInfo;
    if (info == null) {
      showGuiToast(context, '启动信息未就绪，请刷新后再试', tone: ToastTone.warn);
      return;
    }
    if (!widget.state.confirmedIdle || widget.state.stopping) {
      showGuiToast(context, '停机未确认，不能请求 DFU', tone: ToastTone.warn);
      return;
    }
    final target = _updateStrategy == 0 ? info.targetSlot : info.activeSlot;
    if (target != 0 && target != 1) {
      showGuiToast(context, '目标槽无效', tone: ToastTone.error);
      return;
    }
    _append(
      _updateStrategy == 0
          ? '[..] rolling update: target ${target == 0 ? 'A' : 'B'}'
          : '[..] keep backup: overwrite active ${target == 0 ? 'A' : 'B'}',
    );
    setState(
      () => _status = 'DFU REQUESTED · TARGET ${target == 0 ? 'A' : 'B'}',
    );
    final state = widget.state;
    final ack = await state.bootEnterDfuTarget(target);
    if (ack) state.markLinkLost();
    if (!mounted) return;
    _scanTimer?.cancel();
    _scanTimer = Timer(const Duration(milliseconds: 1500), _refreshDfu);
    setState(() => _status = ack ? 'WAIT ENUMERATION' : 'RESET UNCONFIRMED');
    if (!ack) _append('[WARN] DFU 应答未确认：${state.lastError}，请检查枚举结果');
  }

  Future<void> _flash() async {
    final serial = _selected;
    final target = _dfuTargetSlot;
    final path = _path.text.trim();
    if (serial == null ||
        target == null ||
        (target != 0 && target != 1) ||
        widget.state.connected) {
      showGuiToast(context, '请断开应用链路并选择唯一、槽位明确的 DFU 设备', tone: ToastTone.warn);
      return;
    }
    if (widget.state.motorRunning) {
      showGuiToast(context, '请先停止电机并确认 FOC OFF', tone: ToastTone.warn);
      return;
    }
    final file = File(path);
    if (!file.existsSync()) {
      showGuiToast(
        context,
        '固件文件不存在：${_path.text.trim()}',
        tone: ToastTone.error,
      );
      return;
    }
    final info = await widget.state.inspectFirmware(path);
    if (!mounted) return;
    if (info == null || !info.valid) {
      showGuiToast(
        context,
        '镜像校验失败：${info?.error ?? widget.state.lastError}',
        tone: ToastTone.error,
      );
      return;
    }
    if (serial != _selected ||
        target != _dfuTargetSlot ||
        path != _path.text.trim() ||
        widget.state.connected) {
      return;
    }
    final version = info.packageVersion;
    if (path != info.path || !isCompleteOta(info)) {
      showGuiToast(
        context,
        '请选择与设备匹配的完整 .ota 升级包，不要选择 Bootloader 或单槽镜像。',
        tone: ToastTone.error,
      );
      return;
    }
    widget.state.expectedBoot = null;
    setState(() {
      _busy = true;
      _dfuProgress = 0;
      _dfuProgressText = '准备写入…';
      _status = 'FLASHING';
    });
    _append('\$ native-dfu flash ${_path.text.trim()}');
    try {
      await _dfuSub?.cancel();
      if (!mounted) return;
      _watchProgress();
      _dfuSub = widget.state
          .flashDfuProgress(serial, path)
          .listen(
            (p) {
              if (!mounted || !_busy) return;
              if (p.state == 'FLASHING') {
                _watchProgress();
                final pct = p.total <= 0
                    ? 0.0
                    : (p.written / p.total).clamp(0.0, 1.0);
                setState(() {
                  _dfuProgress = pct;
                  _dfuProgressText =
                      '${(pct * 100).toStringAsFixed(1)}% · block ${p.block}/${p.blocks} · ${p.written}/${p.total} B';
                  _status = 'FLASHING ${(pct * 100).toStringAsFixed(0)}%';
                });
              } else if (p.state == 'DONE') {
                widget.state.expectedBoot = (target, version);
                _finish(
                  'RECONNECT · REFRESH',
                  '写入完成，请重连同一设备并刷新，核对槽 ${target == 0 ? "A" : "B"} / v$version 和启动确认',
                  failed: false,
                );
              } else {
                _finish('FAILED', p.message);
              }
            },
            onError: (Object error) => _finish('FAILED', '$error'),
            onDone: () => _finish('UNCONFIRMED', '进度流提前关闭，写入结果未确认'),
            cancelOnError: true,
          );
    } catch (e) {
      _finish('FAILED', '$e');
    }
  }

  String _bootSlotText(int? slot, String label) {
    final name = switch (slot) {
      0 => 'A',
      1 => 'B',
      _ => '—',
    };
    final addr = switch (slot) {
      0 => '0x80020000',
      1 => '0x8008F000',
      _ => '',
    };
    return '$label $name $addr';
  }

  @override
  Widget build(BuildContext context) {
    final p = GuiPalette.of(context);
    final t = GuiTypeScale.of(context);
    return HostPanel(
      index: 'F1',
      title: '固件更新',
      latin: 'USB-DFU · A/B SLOTS',
      trailing: HostChip(
        label: _status,
        color: _busy
            ? p.stWarn
            : (_status == 'SLOT + VERSION MATCH' ? p.stNormal : p.fgDim),
        filled: true,
      ),
      footer: const HostPanelFoot(
        left: 'VID:PID 34B7:6619 · NATIVE DFU 1.1 · A/B ROLLBACK',
        right: 'IN-PROCESS · NO EXTERNAL TOOL',
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Expanded(
              flex: 5,
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Container(
                      padding: const EdgeInsets.fromLTRB(10, 9, 10, 9),
                      decoration: BoxDecoration(
                        color: p.bgRaise,
                        border: Border.all(color: p.line),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            '目标槽 / TARGET',
                            style: t.label.copyWith(
                              fontSize: 10,
                              color: p.fgMute,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 12,
                            runSpacing: 5,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: <Widget>[
                              Text(
                                _bootSlotText(
                                  widget.state.bootInfo?.activeSlot,
                                  'ACTIVE',
                                ),
                                style: t.dense.copyWith(
                                  fontSize: 12,
                                  color: p.fg,
                                ),
                              ),
                              Text(
                                _bootSlotText(
                                  widget.state.bootInfo?.targetSlot,
                                  'TARGET',
                                ),
                                style: t.dense.copyWith(
                                  fontSize: 12,
                                  color: p.valueMagenta,
                                ),
                              ),
                              Text(
                                widget.state.bootInfo == null
                                    ? 'FW —'
                                    : 'FW v${widget.state.bootInfo!.version}',
                                style: t.dense.copyWith(
                                  fontSize: 12,
                                  color: p.fgDim,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: <Widget>[
                              Text(
                                '更新策略',
                                style: t.label.copyWith(
                                  fontSize: 11,
                                  color: p.fgMute,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: DropdownButtonHideUnderline(
                                  child: DropdownButton<int>(
                                    isExpanded: true,
                                    value: _updateStrategy,
                                    dropdownColor: p.bgPanel,
                                    style: t.dense.copyWith(
                                      fontSize: 12,
                                      color: p.fgStrong,
                                    ),
                                    items: const <DropdownMenuItem<int>>[
                                      DropdownMenuItem(
                                        value: 0,
                                        child: Text('滚动更新 · 新版本激活，旧活动版本转为备份'),
                                      ),
                                      DropdownMenuItem(
                                        value: 1,
                                        child: Text('保留备份 · 覆盖当前活动槽（风险较高）'),
                                      ),
                                    ],
                                    onChanged: _busy
                                        ? null
                                        : (v) => setState(
                                            () => _updateStrategy = v ?? 0,
                                          ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: <Widget>[
                              Text(
                                '活动版本切换',
                                style: t.label.copyWith(
                                  fontSize: 11,
                                  color: p.fgMute,
                                ),
                              ),
                              Text(
                                'A ${widget.state.bootInfo?.slotAVersion == null ? '—' : 'v${widget.state.bootInfo!.slotAVersion}'}  ·  B ${widget.state.bootInfo?.slotBVersion == null ? '—' : 'v${widget.state.bootInfo!.slotBVersion}'}',
                                style: t.dense.copyWith(
                                  fontSize: 11,
                                  color: p.fgDim,
                                ),
                              ),
                              GuiButton(
                                label: '设为 A',
                                onPressed: _busy || _pending || _scanning
                                    ? null
                                    : () => _exclusive(() => _switchSlot(0)),
                              ),
                              GuiButton(
                                label: '设为 B',
                                onPressed: _busy || _pending || _scanning
                                    ? null
                                    : () => _exclusive(() => _switchSlot(1)),
                              ),
                            ],
                          ),
                          const SizedBox(height: 5),
                          DropdownButtonHideUnderline(
                            child: DropdownButton<String>(
                              isExpanded: true,
                              value: _selected,
                              hint: Text(
                                widget.state.loadingDfuDevices
                                    ? '正在扫描 DFU…'
                                    : '未发现 34B7:6619 DFU 设备',
                                style: t.label.copyWith(
                                  fontSize: 11,
                                  color: p.fgMute,
                                ),
                              ),
                              dropdownColor: p.bgPanel,
                              style: t.dense.copyWith(
                                fontSize: 12,
                                color: p.fgStrong,
                              ),
                              items: <DropdownMenuItem<String>>[
                                for (final d in _devices)
                                  DropdownMenuItem<String>(
                                    value: d.serial,
                                    child: Text(
                                      '${d.product} · ${d.serial.isEmpty ? 'NO SERIAL' : d.serial}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                              ],
                              onChanged: _busy || _pending || _scanning
                                  ? null
                                  : (v) => setState(() => _serial = v),
                            ),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            '设备进入 DFU 后由内置 DFU 后端按 VID:PID 识别；串口 COM 号不参与目标定位。',
                            style: t.label.copyWith(
                              fontSize: 10,
                              color: p.fgDim,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (!widget.state.connected &&
                        widget.state.dfuDevices.isEmpty) ...<Widget>[
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: p.stFault.withValues(alpha: 0.10),
                          border: Border.all(
                            color: p.stFault.withValues(alpha: 0.55),
                          ),
                        ),
                        child: Text(
                          '链路已断开 / LINK LOST · 请重新连接应用后再进入 DFU',
                          style: t.body.copyWith(
                            fontSize: 12,
                            color: p.stFault,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                    Text(
                      '固件文件',
                      style: t.body.copyWith(fontSize: 12, color: p.fgDim),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: TextField(
                            controller: _path,
                            readOnly: _busy || _pending,
                            style: t.dense.copyWith(
                              fontSize: 13,
                              color: p.fgStrong,
                            ),
                            decoration: const InputDecoration(
                              hintText: 'firmware/g6618_firmware.ota',
                            ),
                            onChanged: (_) => _inspectFirmware(),
                          ),
                        ),
                        const SizedBox(width: 6),
                        GuiButton(
                          label: '浏览…',
                          icon: Icons.folder_open,
                          onPressed: _busy || _pending ? null : _pickFirmware,
                        ),
                      ],
                    ),
                    const SizedBox(height: 7),
                    _FirmwareDiff(
                      selected: _firmwareInfo,
                      current: widget.state.bootInfo,
                      targetSlot: _dfuTargetSlot,
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: GuiButton(
                            label: '进入 DFU',
                            icon: Icons.restart_alt,
                            onPressed: _busy || _pending || _scanning
                                ? null
                                : () => _exclusive(_enterDfu),
                          ),
                        ),
                        const SizedBox(width: 5),
                        Expanded(
                          child: GuiButton(
                            label: '刷新设备',
                            icon: Icons.usb,
                            onPressed: _busy || _pending || _scanning
                                ? null
                                : _refreshDfu,
                          ),
                        ),
                        const SizedBox(width: 5),
                        Expanded(
                          child: GuiButton(
                            label: '写入固件',
                            variant: GuiButtonVariant.danger,
                            icon: Icons.system_update_alt,
                            onPressed: _busy || _pending || _scanning
                                ? null
                                : () => _exclusive(_flash),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (_busy || _dfuProgress > 0) ...<Widget>[
                      LinearProgressIndicator(
                        value: _dfuProgress,
                        minHeight: 7,
                        backgroundColor: p.lineDim,
                        color: _status == 'SLOT + VERSION MATCH'
                            ? p.stNormal
                            : p.accent,
                      ),
                      const SizedBox(height: 3),
                      Text(
                        _dfuProgressText,
                        style: t.dense.copyWith(fontSize: 11, color: p.fgDim),
                      ),
                    ],
                    Container(
                      padding: const EdgeInsets.all(7),
                      decoration: BoxDecoration(
                        color: p.valueOrange.withValues(alpha: 0.08),
                        border: Border.all(
                          color: p.valueOrange.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Text(
                        '▲ 写入前必须 FOC OFF；覆盖活动槽时中断可能导致该槽无法启动。',
                        style: t.label.copyWith(
                          fontSize: 10,
                          color: p.valueOrange,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '本页内置 nusb DFU 实现，不依赖系统 dfu-util。',
                      style: t.label.copyWith(fontSize: 10, color: p.fgMute),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 6,
              child: Container(
                padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
                decoration: BoxDecoration(
                  border: Border.all(color: p.lineDim),
                  color: p.bgBase.withValues(alpha: 0.24),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Text(
                          'DFU LOG',
                          style: t.label.copyWith(
                            fontSize: 10,
                            color: p.accent,
                          ),
                        ),
                        const Spacer(),
                        if (_busy)
                          SizedBox(
                            width: 12,
                            height: 12,
                            child: CircularProgressIndicator(
                              strokeWidth: 1.5,
                              color: p.accent,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, constraints) =>
                            SingleChildScrollView(
                              padding: const EdgeInsets.only(right: 8),
                              child: SizedBox(
                                width: constraints.maxWidth - 8,
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: <Widget>[
                                    for (final line in _log)
                                      Padding(
                                        padding: const EdgeInsets.only(
                                          bottom: 4,
                                        ),
                                        child: Text(
                                          line,
                                          softWrap: true,
                                          style: t.dense.copyWith(
                                            fontSize: 12,
                                            color: line.startsWith('[ERR]')
                                                ? p.stFault
                                                : (line.startsWith('[OK]')
                                                      ? p.stNormal
                                                      : p.fgDim),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                      ),
                    ),
                    Divider(height: 14, thickness: 1, color: p.lineDim),
                    Text(
                      'G6618 / DRIVER PCB',
                      style: t.label.copyWith(fontSize: 11, color: p.accent),
                    ),
                    Expanded(
                      flex: 2,
                      child: RepaintBoundary(
                        child: Semantics(
                          label: 'G6618 驱动板线稿',
                          child: Center(
                            child: AspectRatio(
                              aspectRatio: 1,
                              child: CustomPaint(
                                key: const ValueKey('hardware-pcb'),
                                painter: HardwarePainter(HardwarePart.pcb, p),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Per-phase RMS over up to the latest 100 ms of device samples.
List<double>? phaseWindowRms(ChartHistory history) {
  final count = math.min(history.len, math.max(1, history.sampleRateHz ~/ 10));
  if (count == 0) return null;
  final sums = List.filled(3, 0.0);
  for (var i = history.len - count; i < history.len; i++) {
    for (var channel = 0; channel < 3; channel++) {
      final value = history.channelAt(channel, i);
      if (!value.isFinite) return null;
      sums[channel] += value * value;
    }
  }
  return [for (final sum in sums) math.sqrt(sum / count)];
}

String paramDisplay(AppState state, String name) {
  final v = state.values[name];
  if (v == null) return '—';
  if (v.ty == 0) return f32FromRaw(v.raw).toStringAsFixed(2);
  return v.raw.toString();
}

/// 对照页固定打开时的版本，不允许后台轮询替换正在编辑的基准。
class _PidDialog extends StatefulWidget {
  const _PidDialog(this.state);
  final AppState state;
  @override
  State<_PidDialog> createState() => _PidDialogState();
}

class _PidDialogState extends State<_PidDialog> {
  final inputs = List.generate(9, (_) => TextEditingController());
  late final session = widget.state.sessionStart;
  late PidSnapshot snap;
  int selected = 0;
  String note = '';
  bool busy = false;

  @override
  void initState() {
    super.initState();
    load(widget.state.pid!);
  }

  void load(PidSnapshot page) {
    snap = page;
    selected = 0;
    for (var i = 0; i < 9; i++) {
      inputs[i].text = snap.active[i].toString();
    }
  }

  @override
  void dispose() {
    for (final c in inputs) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> action(int op) async {
    final state = widget.state;
    final mask = selected;
    if (busy || session != state.sessionStart) return;
    final next = List<double>.of(snap.active);
    if (op == 0x20 || op == 0x21) {
      for (var i = 0; i < 9; i++) {
        if ((mask & (1 << i)) == 0) continue;
        final value = double.tryParse(inputs[i].text);
        if (value == null ||
            !value.isFinite ||
            value < 0 ||
            (i % 3 == 0 && value == 0)) {
          setState(() => note = '请检查 ${PidSnapshot.names[i]}');
          return;
        }
        next[i] = value;
      }
    }
    if (op == 0x23) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('恢复选中项并保存？'),
          content: const Text('这会删除选中项的用户设置，回到标定基线或固件默认值，不会清除标定。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('恢复并保存'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted || session != state.sessionStart) {
        return;
      }
    }
    setState(() {
      busy = true;
      note = '正在回读…';
    });
    final ok = op == 0
        ? await state.refreshPid()
        : await state.changePid(op, mask, snap.revision, next: next);
    if (!mounted) return;
    setState(() {
      busy = false;
      if (ok && state.pid != null) {
        load(state.pid!);
        note = const {
          0: '已重新读取',
          0x20: '已应用至 RAM，尚未保存',
          0x21: '已应用并保存，回读一致',
          0x22: '已撤回到保存值',
          0x23: '已恢复基线并保存',
          0x24: '已保存选中的实际值',
        }[op]!;
      } else {
        note = state.lastError.isEmpty ? '写入未确认，请刷新' : state.lastError;
      }
    });
  }

  Future<void> copyYaml() async {
    final loops = <String, Map<String, double>>{};
    for (var i = 0; i < 9; i++) {
      final parts = PidSnapshot.names[i].split('.');
      (loops[parts[2]] ??= {})[parts[3]] = snap.active[i];
    }
    await Clipboard.setData(
      ClipboardData(
        text: const JsonEncoder.withIndent('  ').convert({
          'software': {'control': loops},
        }),
      ),
    );
    if (mounted) setState(() => note = '已复制快照中的九项实际值，可另存为 .yaml 导入');
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.state,
    builder: (context, _) {
      final state = widget.state;
      final stale =
          session != state.sessionStart || state.pid?.revision != snap.revision;
      final locked =
          busy ||
          stale ||
          selected == 0 ||
          !state.confirmedIdle ||
          state.stopping ||
          state.pidWriting ||
          state.pid?.editing == true;
      final edited = List.generate(
        9,
        (i) => i,
      ).any((i) => inputs[i].text != snap.active[i].toString());
      final reason = stale
          ? '版本或连接已变化，请重读，旧草稿不会提交'
          : state.pid!.editing
          ? 'CAN 正在编辑'
          : !state.confirmedIdle
          ? '仅在无故障 OFF 时可修改'
          : (snap.status & (1 << 19)) != 0
          ? '恢复异常，请核对模型和标记项'
          : '选择要操作的行。* 表示 RAM 未保存。';
      String fmt(double v) => v.toStringAsPrecision(6);
      return AlertDialog(
        title: Text('三环 PID   ·   版本 ${snap.revision}'),
        content: SizedBox(
          width: 900,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(reason),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: DataTable(
                    columnSpacing: 22,
                    horizontalMargin: 4,
                    dataRowMinHeight: 40,
                    dataRowMaxHeight: 46,
                    columns: [
                      for (final s in [
                        '参数',
                        '实际值',
                        '已保存',
                        '基线',
                        '固件 YAML',
                        '实际来源',
                        '新值',
                      ])
                        DataColumn(label: Text(s)),
                    ],
                    rows: [
                      for (var i = 0; i < 9; i++)
                        DataRow(
                          selected: (selected & (1 << i)) != 0,
                          onSelectChanged: busy
                              ? null
                              : (yes) => setState(() {
                                  if (yes == true) {
                                    selected |= 1 << i;
                                  } else {
                                    selected &= ~(1 << i);
                                  }
                                }),
                          cells: [
                            DataCell(
                              Text(
                                '${const ['电流', '速度', '位置'][i ~/ 3]} ${const ['Kp', 'Ki', 'Kd'][i % 3]}',
                              ),
                            ),
                            DataCell(
                              Text(
                                '${fmt(snap.active[i])}${(snap.dirty & (1 << i)) != 0 ? ' *' : ''}',
                              ),
                            ),
                            DataCell(
                              Text(
                                (snap.invalid & (1 << i)) != 0
                                    ? '不兼容'
                                    : fmt(snap.saved[i]),
                              ),
                            ),
                            DataCell(Text(fmt(snap.baseline[i]))),
                            DataCell(Text(fmt(snap.defaults[i]))),
                            DataCell(Text(snap.origin(i))),
                            DataCell(
                              SizedBox(
                                width: 140,
                                child: TextField(
                                  controller: inputs[i],
                                  enabled: !busy && !stale,
                                  onChanged: (_) => setState(() {
                                    selected |= 1 << i;
                                  }),
                                  decoration: const InputDecoration(
                                    isDense: true,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
                Text(
                  note.isEmpty
                      ? '仅应用不写 Flash；撤回放弃所选 RAM 修改；恢复基线同时清除所选保存值。'
                      : note,
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: busy ? null : copyYaml,
            child: const Text('复制 YAML'),
          ),
          TextButton(
            onPressed: busy ? null : () => action(0),
            child: const Text('重读并丢弃编辑'),
          ),
          TextButton(
            onPressed: locked ? null : () => action(0x22),
            child: const Text('撤回'),
          ),
          TextButton(
            onPressed: locked ? null : () => action(0x23),
            child: const Text('恢复基线'),
          ),
          OutlinedButton(
            onPressed: locked ? null : () => action(0x20),
            child: const Text('仅应用'),
          ),
          FilledButton(
            onPressed: locked ? null : () => action(edited ? 0x21 : 0x24),
            child: Text(edited ? '应用并保存' : '保存实际值'),
          ),
          TextButton(
            onPressed: busy ? null : () => Navigator.pop(context),
            child: const Text('关闭'),
          ),
        ],
      );
    },
  );
}

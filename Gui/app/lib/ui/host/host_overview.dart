import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../state/app_state.dart';
import '../../theme/gui_palette.dart';
import '../../theme/gui_type.dart';
import '../../widgets/gui_button.dart';
import '../../widgets/param_controls.dart';
import '../toast_overlay.dart';
import 'host_widgets.dart';

class HostOverviewPage extends StatelessWidget {
  const HostOverviewPage({
    super.key,
    required this.state,
    required this.logs,
    required this.onLog,
    required this.onOpenTune,
    required this.onOpenScope,
  });

  final AppState state;
  final List<HostLogEntry> logs;
  final void Function(String kind, String message) onLog;
  final VoidCallback onOpenTune;
  final VoidCallback onOpenScope;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final h = constraints.maxHeight;
        final top = math.max(300.0, h * 0.40);
        final middle = math.max(245.0, h * 0.36);
        final bottom = math.max(170.0, h - top - middle - 12);
        return SingleChildScrollView(
          child: SizedBox(
            height: top + middle + bottom + 12,
            child: Column(
              children: <Widget>[
                SizedBox(
                  height: top,
                  child: Row(
                    children: <Widget>[
                      Expanded(flex: 7, child: _DriveOverview(state: state)),
                      const SizedBox(width: 6),
                      Expanded(
                        flex: 4,
                        child: HostQuickControl(
                          key: ValueKey((state.connected, state.sessionStart)),
                          state: state,
                          onLog: onLog,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                SizedBox(
                  height: middle,
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        flex: 7,
                        child: _MiniWaveformPanel(
                          state: state,
                          onOpenScope: onOpenScope,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(flex: 4, child: _ProtectionPanel(state: state)),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                SizedBox(
                  height: bottom,
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        flex: 7,
                        child: _ParameterOverview(
                          state: state,
                          onOpenTune: onOpenTune,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(flex: 4, child: _EventLogPanel(logs: logs)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _DriveOverview extends StatelessWidget {
  const _DriveOverview({required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final p = GuiPalette.of(context);
    final s = state.liveStatus ? (state.overviewStatus ?? state.status) : null;
    final valid = s != null;
    final rotorRpm = state.overviewRpmRotor ?? state.rpmRotor ?? 0.0;
    final outputRpm = state.overviewRpmOutput ?? state.rpmOutput ?? 0.0;
    final outputAngleRaw = s?.posRad == null
        ? (s?.encOutputDeg ?? 0.0)
        : (s!.posRad! * 180.0 / math.pi);
    final outputAngle = ((outputAngleRaw % 360.0) + 360.0) % 360.0;
    final currentIq = s?.iQ;
    final torqueEst = s?.torqueNm;
    final run = valid && state.motorRunning;
    final fault = state.blockingFaults != 0;
    final warning = !fault && (state.deviceFaults != 0 || state.sensorWarning);
    return HostPanel(
      index: 'A1',
      title: '驱动总览',
      latin: 'DRIVE OVERVIEW',
      trailing: HostChip(
        label: !state.connected
            ? 'OFFLINE'
            : fault
            ? 'FAULT'
            : warning
            ? (run ? 'RUN · WARN' : 'WARN 告警')
            : !valid
            ? 'WAIT'
            : (run ? 'RUN 运行' : 'READY 待机'),
        color: !state.connected
            ? p.fgMute
            : fault
            ? p.stFault
            : (run && !warning ? p.stNormal : p.stWarn),
        filled: true,
        icon: Icons.circle,
      ),
      footer: HostPanelFoot(
        left: 'ROTOR 0–3300 RPM   ·   OUTPUT 0–66 RPM',
        right:
            'REALTIME · ${state.freshnessOf(AppState.statusTileKey('ENC_R')).name.toUpperCase()}',
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(7, 5, 7, 5),
        child: Row(
          children: <Widget>[
            Expanded(
              flex: 7,
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: HostEncoderGauge(
                      title: '转子',
                      latin: 'ROTOR',
                      hasAngle: valid,
                      hasSpeed:
                          valid &&
                          (state.overviewRpmRotor ?? state.rpmRotor) != null,
                      angleDeg: s?.encRotorDeg ?? 0,
                      rpm: rotorRpm,
                      maxRpm: 3300,
                      color: p.valueCyan,
                      rangeLabel: '0–3300',
                      direction:
                          valid &&
                              (state.overviewRpmRotor ?? state.rpmRotor) != null
                          ? (rotorRpm > 0.05
                                ? 'FWD / 正转'
                                : (rotorRpm < -0.05 ? 'REV / 反转' : 'ENC HOLD'))
                          : 'WAIT LINK',
                      scaleLabel: rotorRpm.abs() > 120 ? 'VIS CAP' : 'ENC',
                    ),
                  ),
                  _RatioBridge(
                    ratio: state.connected ? state.reducerRatio : null,
                  ),
                  Expanded(
                    child: Column(
                      children: <Widget>[
                        Expanded(
                          child: HostEncoderGauge(
                            title: '出轴',
                            latin: 'OUTPUT',
                            hasAngle: valid,
                            hasSpeed:
                                valid &&
                                (state.overviewRpmOutput ?? state.rpmOutput) !=
                                    null,
                            angleDeg: outputAngle,
                            rpm: outputRpm,
                            maxRpm: 66,
                            color: p.valueGreen,
                            rangeLabel: '0–66',
                            direction:
                                valid &&
                                    (state.overviewRpmOutput ??
                                            state.rpmOutput) !=
                                        null
                                ? (outputRpm > 0.05
                                      ? 'FWD / 正转'
                                      : (outputRpm < -0.05
                                            ? 'REV / 反转'
                                            : 'ENC HOLD'))
                                : 'WAIT LINK',
                            scaleLabel: 'ENC',
                          ),
                        ),
                        const SizedBox(height: 3),
                        _OutputZeroControl(state: state),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            SizedBox(
              width: 270,
              child: Column(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      children: <Widget>[
                        Expanded(
                          child: Row(
                            children: <Widget>[
                              Expanded(
                                child: HostMetricCard(
                                  label: '转矩',
                                  latin: 'TORQUE',
                                  value: torqueEst?.toStringAsFixed(2) ?? '—',
                                  unit: 'N·m',
                                  color: p.valueMagenta,
                                  meter: (torqueEst?.abs() ?? 0) / 200,
                                ),
                              ),
                              const SizedBox(width: 4),
                              Expanded(
                                child: HostMetricCard(
                                  label: 'Iq 电流',
                                  latin: 'IQ',
                                  value: currentIq?.toStringAsFixed(2) ?? '—',
                                  unit: 'A',
                                  color: p.valueGreen,
                                  meter: (currentIq?.abs() ?? 0) / 10,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 4),
                        Expanded(
                          child: Row(
                            children: <Widget>[
                              Expanded(
                                child: HostMetricCard(
                                  label: '母线电压',
                                  latin: 'DC BUS',
                                  value: valid
                                      ? s.vbus.toStringAsFixed(1)
                                      : '—',
                                  unit: 'V',
                                  color: p.valueCyan,
                                  meter: valid ? s.vbus / 60 : 0,
                                ),
                              ),
                              const SizedBox(width: 4),
                              Expanded(
                                child: HostDualTempCard(
                                  motor: valid
                                      ? '${s.ntcTemp.toStringAsFixed(1)}°C'
                                      : '—',
                                  drive: s?.ntc1Temp == null
                                      ? '—'
                                      : '${s!.ntc1Temp!.toStringAsFixed(1)}°C',
                                  motorMeter: valid
                                      ? (s.ntcTemp.clamp(0, 100) / 100)
                                      : 0,
                                  driveMeter: s?.ntc1Temp == null
                                      ? 0
                                      : (s!.ntc1Temp!.clamp(0, 100) / 100),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 5),
                  SizedBox(
                    height: 73,
                    child: Row(
                      children: <Widget>[
                        Expanded(child: _StatusWord(state: state)),
                        const SizedBox(width: 4),
                        Expanded(
                          child: _SessionData(state: state, torque: torqueEst),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OutputZeroControl extends StatefulWidget {
  const _OutputZeroControl({required this.state});

  final AppState state;

  @override
  State<_OutputZeroControl> createState() => _OutputZeroControlState();
}

class _OutputZeroControlState extends State<_OutputZeroControl> {
  final TextEditingController _angle = TextEditingController(text: '0.0');
  bool _busy = false;

  @override
  void dispose() {
    _angle.dispose();
    super.dispose();
  }

  Future<void> _run({required bool current}) async {
    if (!widget.state.connected) {
      showGuiToast(context, '请先连接设备', tone: ToastTone.warn);
      return;
    }
    if (widget.state.motorRunning) {
      showGuiToast(context, '请先停止电机', tone: ToastTone.warn);
      return;
    }
    final deg = current ? 0.0 : double.tryParse(_angle.text.trim());
    if (!current && (deg == null || !deg.isFinite)) {
      showGuiToast(context, '请输入有效角度', tone: ToastTone.error);
      return;
    }
    setState(() => _busy = true);
    final ok = current
        ? await widget.state.setOutputZeroNow()
        : await widget.state.setOutputZeroAbs(deg!);
    if (!mounted) return;
    setState(() => _busy = false);
    showGuiToast(
      context,
      ok
          ? (current
                ? '当前出轴角已设为零点并保存'
                : '出轴角 ${deg!.toStringAsFixed(2)}° 已设为当前角并保存')
          : '零点设置失败：${widget.state.lastError}',
      tone: ok ? ToastTone.success : ToastTone.error,
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = GuiPalette.of(context);
    final t = GuiTypeScale.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Text(
              '出轴零点',
              style: t.caption.copyWith(fontSize: 10, color: p.fgMute),
            ),
            const SizedBox(width: 5),
            SizedBox(
              width: 72,
              height: 24,
              child: TextField(
                controller: _angle,
                textAlign: TextAlign.center,
                textAlignVertical: TextAlignVertical.center,
                keyboardType: const TextInputType.numberWithOptions(
                  signed: true,
                  decimal: true,
                ),
                style: t.dense.copyWith(fontSize: 11, color: p.fgStrong),
                decoration: const InputDecoration(
                  isDense: true,
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 5,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 2),
            Text('°', style: t.caption.copyWith(fontSize: 10, color: p.fgDim)),
          ],
        ),
        const SizedBox(height: 4),
        Row(
          children: <Widget>[
            Expanded(
              child: _ZeroAction(
                label: '当前归零',
                onTap: _busy ? null : () => _run(current: true),
              ),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: _ZeroAction(
                label: '设为该角',
                onTap: _busy ? null : () => _run(current: false),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _ZeroAction extends StatelessWidget {
  const _ZeroAction({required this.label, required this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = GuiPalette.of(context);
    final t = GuiTypeScale.of(context);
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 24,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: p.accent.withValues(alpha: 0.08),
          border: Border.all(color: p.accent.withValues(alpha: 0.55)),
        ),
        child: Text(
          label,
          style: t.caption.copyWith(fontSize: 10, color: p.accent),
        ),
      ),
    );
  }
}

class _RatioBridge extends StatelessWidget {
  const _RatioBridge({required this.ratio});

  final double? ratio;

  @override
  Widget build(BuildContext context) {
    final p = GuiPalette.of(context);
    final t = GuiTypeScale.of(context);
    return SizedBox(
      width: 43,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          Text('RATIO', style: t.label.copyWith(fontSize: 11, color: p.fgMute)),
          const SizedBox(height: 3),
          Text(
            ratio == null ? '—' : '${fmtTiny(ratio!)}:1',
            style: t.data.copyWith(fontSize: 19, color: p.valueMagenta),
          ),
          const SizedBox(height: 5),
          Icon(Icons.arrow_forward, size: 18, color: p.accent),
          const SizedBox(height: 4),
          Text('GEAR', style: t.label.copyWith(fontSize: 11, color: p.fgDim)),
        ],
      ),
    );
  }
}

class _StatusWord extends StatelessWidget {
  const _StatusWord({required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final p = GuiPalette.of(context);
    final t = GuiTypeScale.of(context);
    final sample = state.liveStatus ? state.status : null;
    final flags = state.latchedFlags | (sample?.faultFlags ?? 0);
    final bits = <(String, bool)>[
      ('LINK', state.connected),
      ('RUN', sample?.motorRunning ?? false),
      ('FLT', flags != 0),
    ];
    return Container(
      padding: const EdgeInsets.fromLTRB(7, 5, 6, 4),
      decoration: BoxDecoration(
        border: Border.all(color: p.lineDim),
        color: p.bgBase.withValues(alpha: 0.22),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              if (state.hasProtection)
                Tooltip(
                  message: '查看保护详情',
                  child: InkWell(
                    onTap: () => showDialog<void>(
                      context: context,
                      builder: (context) => AlertDialog(
                        title: const Text('保护与故障快照'),
                        content: SingleChildScrollView(
                          child: SelectableText(state.protectionSummary),
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(context),
                            child: const Text('关闭'),
                          ),
                        ],
                      ),
                    ),
                    child: Text('故障位 · 详情', style: t.body.copyWith(fontSize: 12, color: p.accent)),
                  ),
                )
              else
                Text('故障位', style: t.body.copyWith(fontSize: 12, color: p.fgDim)),
              const Spacer(),
              Text(
                sample == null && flags == 0
                    ? '—'
                    : '0x${flags.toRadixString(16).toUpperCase()}',
                style: t.label.copyWith(fontSize: 11, color: p.fgMute),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Row(
            children: <Widget>[
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      for (final (label, on) in bits)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 2,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            border: Border.all(
                              color: on
                                  ? p.stNormal.withValues(alpha: 0.55)
                                  : p.lineDim,
                            ),
                            color: on
                                ? p.stNormal.withValues(alpha: 0.08)
                                : Colors.transparent,
                          ),
                          child: Text(
                            label,
                            style: t.caption.copyWith(
                              fontSize: 10,
                              height: 1,
                              letterSpacing: 0,
                              color: on
                                  ? (label == 'FLT' ? p.stFault : p.stNormal)
                                  : p.fgMute,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 4),
              HostFaultClearButton(
                key: const Key('overview-clear-faults'),
                state: state,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SessionData extends StatelessWidget {
  const _SessionData({required this.state, required this.torque});

  final AppState state;
  final double? torque;

  @override
  Widget build(BuildContext context) {
    final p = GuiPalette.of(context);
    final t = GuiTypeScale.of(context);
    final uptime = state.sessionUptime;
    final load = ((torque?.abs() ?? 0) / 200 * 100).clamp(0.0, 100.0);
    return Container(
      padding: const EdgeInsets.fromLTRB(7, 5, 6, 4),
      decoration: BoxDecoration(
        border: Border.all(color: p.lineDim),
        color: p.bgBase.withValues(alpha: 0.22),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Text(
                '运行数据',
                style: t.body.copyWith(fontSize: 12, color: p.fgDim),
              ),
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(
                    'SESSION',
                    style: t.label.copyWith(fontSize: 11, color: p.fgMute),
                  ),
                ),
              ),
            ],
          ),
          const Spacer(),
          _kv(context, t, '运行时长', uptime == null ? '—' : formatUptime(uptime)),
          const SizedBox(height: 2),
          _kv(
            context,
            t,
            '量程比',
            torque == null ? '—' : '${load.toStringAsFixed(1)}%',
          ),
        ],
      ),
    );
  }

  Widget _kv(BuildContext context, GuiTypeScale t, String key, String value) {
    final p = GuiPalette.of(context);
    return Row(
      children: <Widget>[
        Text(key, style: t.body.copyWith(fontSize: 11, color: p.fgMute)),
        const Spacer(),
        Text(value, style: t.dense.copyWith(fontSize: 12, color: p.fg)),
      ],
    );
  }
}

double phaseRmsOf(StatusDto? s) {
  if (s == null) return 0;
  return math.sqrt((s.iU * s.iU + s.iV * s.iV + s.iW * s.iW) / 3);
}

String formatUptime(Duration d) {
  final h = d.inHours.toString().padLeft(2, '0');
  final m = (d.inMinutes % 60).toString().padLeft(2, '0');
  final s = (d.inSeconds % 60).toString().padLeft(2, '0');
  return '$h:$m:$s';
}

String fmtTiny(double v, [int decimals = 1]) {
  if (v.abs() < 0.0005) return '0';
  return v.toStringAsFixed(decimals);
}

class HostQuickControl extends StatefulWidget {
  const HostQuickControl({super.key, required this.state, required this.onLog});

  final AppState state;
  final void Function(String kind, String message) onLog;

  @override
  State<HostQuickControl> createState() => _HostQuickControlState();
}

class _HostQuickControlState extends State<HostQuickControl> {
  bool _settingMode = false;
  int _mode = 2;
  int _posMode = 0;
  double _target = 0;
  late final TextEditingController _targetCtrl = TextEditingController(
    text: '0.0',
  );
  final TextEditingController _velFfCtrl = TextEditingController(text: '0.0');
  final TextEditingController _torqueFfCtrl = TextEditingController(
    text: '0.0',
  );

  static const List<(int, String, String)> _modes = <(int, String, String)>[
    (2, '速度', 'SPEED'),
    (1, '转矩', 'TORQUE'),
    (3, '位置', 'POSITION'),
    (4, 'MIT', 'IMPEDANCE'),
    (5, '电流', 'CURRENT'),
  ];

  @override
  void initState() {
    super.initState();
    final m = widget.state.ctrlMode;
    _mode = m >= 1 && m <= 3 ? m : 2;
  }

  @override
  void dispose() {
    _targetCtrl.dispose();
    _velFfCtrl.dispose();
    _torqueFfCtrl.dispose();
    super.dispose();
  }

  String get _title => switch (_mode) {
    1 => '目标转矩',
    2 => '目标出轴转速',
    _ => '目标位置',
  };

  String get _unit => switch (_mode) {
    1 => 'N·m',
    2 => 'rpm',
    _ => '°',
  };

  double get _min => switch (_mode) {
    1 => -200,
    2 => -66,
    _ when _posMode == 1 => -3600,
    _ when _posMode == 2 => -360,
    _ => 0,
  };

  double get _max => switch (_mode) {
    1 => 200,
    2 => 66,
    _ when _posMode == 1 => 3600,
    _ when _posMode == 2 => 360,
    _ => 360,
  };

  String get _hint => switch (_mode) {
    1 => '±200 N·m · ZERO 0',
    2 => '±66 rpm · ZERO 0',
    _ when _posMode == 0 => '单圈绝对 0–360°',
    _ when _posMode == 1 => '多圈绝对 -3600–3600°',
    _ when _posMode == 2 => '多圈相对 -360–360°',
    _ => '力位混控 · 0–360°',
  };

  String get _loop => switch (_mode) {
    1 => 'TARGET → Iq* → 电流 PI → FOC',
    2 => 'TARGET → 速度 PI → Iq → FOC',
    _ => 'TARGET → 位置 P → 速度环 → FOC',
  };

  List<(String, String)> get _previewKeys => switch (_mode) {
    1 => <(String, String)>[
      ('software.control.current_loop.kp', 'Kp'),
      ('software.control.current_loop.ki', 'Ki'),
    ],
    2 => <(String, String)>[
      ('software.control.speed_loop.kp', 'Kp'),
      ('software.control.speed_loop.ki', 'Ki'),
    ],
    _ => <(String, String)>[
      ('software.control.position_loop.pos_gain', 'Kp'),
      ('software.control.position_loop.input_filter_bandwidth', 'BW'),
    ],
  };

  Future<void> _setMode(int mode) async {
    if (widget.state.sendingMotion ||
        !widget.state.liveStatus ||
        widget.state.motionLocked) {
      showGuiToast(context, '请先连接设备、确认实时状态并解除锁定', tone: ToastTone.warn);
      return;
    }
    if (mode > 3) {
      showGuiToast(context, '当前协议仅暴露速度 / 转矩 / 位置三种运动模式', tone: ToastTone.warn);
      return;
    }
    if (widget.state.motorRunning) {
      showGuiToast(context, '请先停止后再切换控制模式', tone: ToastTone.warn);
      return;
    }
    if (_settingMode) return;
    setState(() => _settingMode = true);
    final ok = await widget.state.setCtrlMode(mode);
    if (!mounted) return;
    setState(() => _settingMode = false);
    if (!ok) {
      showGuiToast(
        context,
        '模式切换失败：${widget.state.lastError}',
        tone: ToastTone.error,
      );
      return;
    }
    setState(() {
      _mode = mode;
      _posMode = 0;
      _target = 0;
      _targetCtrl.text = '0.0';
    });
    widget.onLog(
      'MODE',
      '控制模式切换为 ${_modes.firstWhere((e) => e.$1 == mode).$2}',
    );
  }

  void _setTarget(double value) {
    final v = value.clamp(_min, _max).toDouble();
    setState(() {
      _target = _scale(v);
      _targetCtrl.text = _target.toStringAsFixed(_mode == 1 ? 2 : 1);
    });
  }

  double _scale(double v) =>
      (v * (_mode == 1 ? 100 : 10)).roundToDouble() / (_mode == 1 ? 100 : 10);

  void _setPosMode(int posMode) {
    setState(() {
      _posMode = posMode;
      _target = _target.clamp(_min, _max).toDouble();
      _targetCtrl.text = _target.toStringAsFixed(_mode == 1 ? 2 : 1);
    });
  }

  /// Parses the text field and makes it authoritative before staging or
  /// sending. Previously only Enter committed the text, so clicking 设定 /
  /// 测试运行 could send the stale slider value instead of what the user typed.
  bool _syncTargetFromText({bool showError = true}) {
    final text = _targetCtrl.text.trim();
    final parsed = double.tryParse(text);
    if (parsed == null || !parsed.isFinite) {
      if (showError) {
        showGuiToast(context, '请输入有效数值', tone: ToastTone.error);
      }
      return false;
    }
    if (parsed < _min || parsed > _max) {
      if (showError) {
        showGuiToast(
          context,
          '目标越界：$_min ~ $_max $_unit',
          tone: ToastTone.error,
        );
      }
      return false;
    }
    _setTarget(parsed);
    return true;
  }

  void _onTargetTextChanged(String text) {
    final parsed = double.tryParse(text.trim());
    if (parsed == null || !parsed.isFinite) return;
    final clamped = parsed.clamp(_min, _max).toDouble();
    setState(() => _target = _scale(clamped));
  }

  void _stageTarget() {
    if (!_syncTargetFromText()) return;
    widget.onLog(
      'SET',
      '已在上位机准备 $_title ${_target.toStringAsFixed(_mode == 1 ? 2 : 1)} $_unit',
    );
    showGuiToast(context, '目标已设定，点击“测试运行”使能并下发', tone: ToastTone.info);
  }

  Future<void> _testRun() async {
    final state = widget.state;
    if (_settingMode || state.sendingMotion || !_syncTargetFromText()) return;
    final hybrid = _mode == 3 && _posMode == 3;
    final request =
        '$_title ${_target.toStringAsFixed(_mode == 1 ? 2 : 1)} $_unit';
    final error = await state.runTarget(
      _mode,
      _target,
      positionMode: _posMode,
      velocity: hybrid ? double.tryParse(_velFfCtrl.text) ?? double.nan : 0,
      torque: hybrid ? double.tryParse(_torqueFfCtrl.text) ?? double.nan : 0,
    );
    if (!mounted) return;
    final message = error ?? '$request 已下发，运行状态以回读为准';
    widget.onLog(error == null ? 'ACK' : 'ERR', message);
    showGuiToast(
      context,
      message,
      tone: error == null ? ToastTone.info : ToastTone.error,
    );
  }

  Future<void> _stop({bool lock = false}) async {
    final state = widget.state;
    final ok = await state.ctrlStop(lock: lock);
    if (!mounted) return;
    final message = ok ? '受控停机请求已接收，等待状态回读' : '停机未确认：${state.lastError}';
    widget.onLog(ok ? 'ACK' : 'ERR', message);
    showGuiToast(context, message, tone: ok ? ToastTone.info : ToastTone.error);
  }

  void _unlock() {
    if (!widget.state.unlockMotion()) {
      showGuiToast(context, '需连接设备并收到无故障的停止状态后才能解锁', tone: ToastTone.warn);
      return;
    }
    _setTarget(0);
    _velFfCtrl.text = '0.0';
    _torqueFfCtrl.text = '0.0';
    widget.onLog('HOST', '已解除本机运动锁，未下发命令');
  }

  @override
  Widget build(BuildContext context) {
    final p = GuiPalette.of(context);
    final t = GuiTypeScale.of(context);
    return HostPanel(
      index: 'A2',
      title: '快速控制',
      latin: 'QUICK CONTROL',
      trailing: Text(
        widget.state.connected
            ? 'PROTO v${widget.state.protoMajor}.${widget.state.protoMinor}'
            : 'PROTO —',
        style: t.label.copyWith(fontSize: 10, color: p.fgMute),
      ),
      footer: HostPanelFoot(
        left:
            'SET ${_target.toStringAsFixed(_mode == 1 ? 2 : 1)} $_unit · ${_target == 0 ? 'CENTER' : (_target > 0 ? 'FWD' : 'REV')}',
        right: widget.state.motionLocked
            ? 'LOCKED'
            : widget.state.stopping
            ? 'STOPPING'
            : !widget.state.liveStatus
            ? '—'
            : widget.state.motorRunning
            ? 'RUN'
            : 'OFF',
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        for (final (id, zh, en) in _modes) ...<Widget>[
                          Expanded(
                            child: _ModeButton(
                              zh: zh,
                              en: en,
                              active: _mode == id,
                              enabled: id <= 3,
                              onTap: () => _setMode(id),
                            ),
                          ),
                          if (id != _modes.last.$1) const SizedBox(width: 2),
                        ],
                      ],
                    ),
                    if (_mode == 3) ...<Widget>[
                      const SizedBox(height: 4),
                      Row(
                        children: <Widget>[
                          for (final (id, zh, en) in <(int, String, String)>[
                            (0, '单圈', 'SINGLE'),
                            (1, '多圈绝对', 'MULTI ABS'),
                            (2, '多圈相对', 'MULTI REL'),
                            (3, '力位混控', 'POS + FF'),
                          ]) ...<Widget>[
                            Expanded(
                              child: _ModeButton(
                                zh: zh,
                                en: en,
                                active: _posMode == id,
                                enabled: true,
                                onTap: () => _setPosMode(id),
                              ),
                            ),
                            if (id != 3) const SizedBox(width: 2),
                          ],
                        ],
                      ),
                      if (_posMode == 3) ...<Widget>[
                        const SizedBox(height: 4),
                        Row(
                          children: <Widget>[
                            Expanded(
                              child: _SmallNumberField(
                                label: 'VEL FF rad/s',
                                controller: _velFfCtrl,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Expanded(
                              child: _SmallNumberField(
                                label: 'TORQUE FF N·m',
                                controller: _torqueFfCtrl,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                    const SizedBox(height: 4),
                    Row(
                      children: <Widget>[
                        Text(
                          _loop,
                          style: t.caption.copyWith(
                            fontSize: 10,
                            color: p.fgMute,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          _mode == 2
                              ? 'SPEED LOOP'
                              : (_mode == 1 ? 'TORQUE LOOP' : 'POSITION LOOP'),
                          style: t.caption.copyWith(
                            fontSize: 10,
                            color: p.accent,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.fromLTRB(8, 6, 6, 6),
                      decoration: BoxDecoration(
                        border: Border.all(color: p.line),
                        color: p.bgRaise,
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: <Widget>[
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Row(
                                  children: <Widget>[
                                    Text(
                                      _title,
                                      style: t.body.copyWith(
                                        fontSize: 11,
                                        color: p.fgDim,
                                      ),
                                    ),
                                    const Spacer(),
                                    Text(
                                      _hint,
                                      style: t.caption.copyWith(
                                        fontSize: 10,
                                        color: p.fgMute,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 3),
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: <Widget>[
                                    SizedBox(
                                      width: 150,
                                      child: TextField(
                                        controller: _targetCtrl,
                                        keyboardType:
                                            const TextInputType.numberWithOptions(
                                              signed: true,
                                              decimal: true,
                                            ),
                                        onChanged: _onTargetTextChanged,
                                        onSubmitted: (v) {
                                          final parsed = double.tryParse(v);
                                          if (parsed != null &&
                                              parsed.isFinite &&
                                              parsed >= _min &&
                                              parsed <= _max) {
                                            _setTarget(parsed);
                                          }
                                        },
                                        style: t.data.copyWith(
                                          fontSize: 40,
                                          height: 0.8,
                                          color: p.isLight
                                              ? p.fgStrong
                                              : p.accent2,
                                        ),
                                        decoration: const InputDecoration(
                                          border: InputBorder.none,
                                          isDense: true,
                                          contentPadding: EdgeInsets.zero,
                                        ),
                                      ),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 3),
                                      child: Text(
                                        _unit,
                                        style: t.label.copyWith(
                                          fontSize: 12,
                                          color: p.accent,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          GuiButton(label: '设定', onPressed: _stageTarget),
                        ],
                      ),
                    ),
                    const SizedBox(height: 7),
                    _BipolarSlider(
                      value: _target,
                      min: _min,
                      max: _max,
                      onChanged: _setTarget,
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: <Widget>[
                        Text(
                          '${_min.toStringAsFixed(0)} ${_mode == 2 ? 'REV' : ''}',
                          style: t.caption.copyWith(
                            fontSize: 10,
                            color: p.fgMute,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          '0 · CENTER',
                          style: t.caption.copyWith(
                            fontSize: 10,
                            color: p.fgMute,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          '+${_max.toStringAsFixed(0)} ${_mode == 2 ? 'FWD' : ''}',
                          style: t.caption.copyWith(
                            fontSize: 10,
                            color: p.fgMute,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    Row(
                      children: <Widget>[
                        for (final (name, label) in _previewKeys) ...<Widget>[
                          Expanded(
                            child: _ParamPreview(
                              label: label,
                              value: paramDisplay(widget.state, name),
                            ),
                          ),
                          if (name != _previewKeys.last.$1)
                            const SizedBox(width: 4),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 5),
            Row(
              children: <Widget>[
                Expanded(
                  flex: 2,
                  child: GuiButton(
                    label: widget.state.sendingMotion ? '发送中…' : '▶  测试运行',
                    variant: GuiButtonVariant.primary,
                    onPressed:
                        widget.state.sendingMotion ||
                            widget.state.stopping ||
                            widget.state.motionLocked ||
                            !widget.state.liveStatus
                        ? null
                        : _testRun,
                  ),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: GuiButton(
                    label: '■ 停止',
                    variant: GuiButtonVariant.danger,
                    onPressed: widget.state.connected ? () => _stop() : null,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 5),
            Tooltip(
              message: '仅锁定本上位机的运动控制，不是硬件急停；独立串口不受此锁控制。',
              child: GuiButton(
                label: widget.state.motionLocked
                    ? '解除本机运动锁'
                    : '停止并锁定 / STOP + LOCK',
                variant: GuiButtonVariant.danger,
                onPressed: widget.state.motionLocked
                    ? _unlock
                    : () => _stop(lock: true),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SmallNumberField extends StatelessWidget {
  const _SmallNumberField({required this.label, required this.controller});

  final String label;
  final TextEditingController controller;

  @override
  Widget build(BuildContext context) {
    final p = GuiPalette.of(context);
    final t = GuiTypeScale.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(label, style: t.caption.copyWith(fontSize: 10, color: p.fgMute)),
        const SizedBox(height: 2),
        SizedBox(
          height: 28,
          child: TextField(
            controller: controller,
            style: t.dense.copyWith(fontSize: 10, color: p.fgStrong),
            keyboardType: const TextInputType.numberWithOptions(
              signed: true,
              decimal: true,
            ),
            decoration: const InputDecoration(
              isDense: true,
              border: OutlineInputBorder(borderRadius: BorderRadius.zero),
              contentPadding: EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            ),
          ),
        ),
      ],
    );
  }
}

class _ModeButton extends StatelessWidget {
  const _ModeButton({
    required this.zh,
    required this.en,
    required this.active,
    required this.enabled,
    required this.onTap,
  });

  final String zh;
  final String en;
  final bool active;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = GuiPalette.of(context);
    final t = GuiTypeScale.of(context);
    final color = active
        ? (p.isLight ? p.bgPanel : p.stNormal)
        : (enabled ? p.fgDim : p.fgMute.withValues(alpha: 0.5));
    return GestureDetector(
      onTap: enabled ? onTap : null,
      child: Container(
        height: 33,
        padding: const EdgeInsets.symmetric(horizontal: 2),
        decoration: BoxDecoration(
          color: active ? (p.isLight ? p.fgStrong : p.bgActive) : p.bgPanel,
          border: Border.all(
            color: active ? (p.isLight ? p.line : p.stNormal) : p.lineDim,
          ),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Text(
              zh,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.hostHeading.copyWith(
                fontSize: 12,
                height: 1.15,
                color: color,
              ),
            ),
            Text(
              en,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.label.copyWith(
                fontSize: 10,
                height: 1,
                color: active ? color : p.fgMute,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ParamPreview extends StatelessWidget {
  const _ParamPreview({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final p = GuiPalette.of(context);
    final t = GuiTypeScale.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(6, 4, 6, 4),
      decoration: BoxDecoration(border: Border.all(color: p.lineDim)),
      child: Row(
        children: <Widget>[
          Text(label, style: t.caption.copyWith(fontSize: 10, color: p.fgMute)),
          const Spacer(),
          Flexible(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.dense.copyWith(fontSize: 12, color: p.fg),
            ),
          ),
        ],
      ),
    );
  }
}

class _BipolarSlider extends StatelessWidget {
  const _BipolarSlider({
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = GuiPalette.of(context);
    return SizedBox(
      height: 27,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final x = ((value - min) / (max - min)).clamp(0.0, 1.0);
          final center = ((0 - min) / (max - min)).clamp(0.0, 1.0);
          final left = math.min(center, x);
          final right = math.max(center, x);
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) => onChanged(
              min + (d.localPosition.dx / constraints.maxWidth) * (max - min),
            ),
            onHorizontalDragUpdate: (d) => onChanged(
              min + (d.localPosition.dx / constraints.maxWidth) * (max - min),
            ),
            child: Stack(
              alignment: Alignment.center,
              children: <Widget>[
                Positioned(
                  left: 0,
                  right: 0,
                  child: SizedBox(
                    height: 13,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: List.generate(
                        41,
                        (i) => Container(
                          width: 1,
                          height: i % 5 == 0 ? 12 : 6,
                          color: p.line,
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  child: Container(height: 1, color: p.line),
                ),
                Positioned(
                  left: constraints.maxWidth * center - 1,
                  child: Container(width: 2, height: 13, color: p.fgMute),
                ),
                Positioned(
                  left: constraints.maxWidth * left,
                  width: constraints.maxWidth * (right - left),
                  child: Container(
                    height: 3,
                    color: p.accent.withValues(alpha: 0.72),
                  ),
                ),
                Positioned(
                  left: constraints.maxWidth * x - 2,
                  child: Container(
                    width: 5,
                    height: 19,
                    decoration: BoxDecoration(
                      color: p.accent,
                      border: Border.all(color: p.accent),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

String paramDisplay(AppState state, String name) {
  final v = state.values[name];
  if (v == null) return '—';
  if (v.ty == 0) return f32FromRaw(v.raw).toStringAsFixed(2);
  return v.raw.toString();
}

class _MiniWaveformPanel extends StatefulWidget {
  const _MiniWaveformPanel({required this.state, required this.onOpenScope});

  final AppState state;
  final VoidCallback onOpenScope;

  @override
  State<_MiniWaveformPanel> createState() => _MiniWaveformPanelState();
}

class _MiniWaveformPanelState extends State<_MiniWaveformPanel> {
  static const _windowMs = 3000;
  static const _periodMs = 50;
  final _clock = Stopwatch()..start();
  final _times = <int>[];
  final _series = List.generate(3, (_) => <double>[]);
  final Set<int> _selected = <int>{0, 1, 2};
  Timer? _timer;
  int _now = 0;
  DateTime? _session;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: _periodMs), (_) {
      final state = widget.state;
      final s = state.status;
      if (state.sessionStart != _session || !state.liveStatus || s == null) {
        _session = state.sessionStart;
        if (_times.isNotEmpty) {
          setState(() {
            _times.clear();
            for (final channel in _series) {
              channel.clear();
            }
          });
        }
        if (!state.liveStatus || s == null) return;
      }
      setState(() {
        _now = _clock.elapsedMilliseconds;
        while (_times.isNotEmpty && _times.first < _now - _windowMs) {
          _times.removeAt(0);
          for (final channel in _series) {
            channel.removeAt(0);
          }
        }
        _times.add(_now);
        _series[0].add(state.rpmOutput ?? double.nan);
        _series[1].add(s.torqueNm ?? double.nan);
        _series[2].add(s.iQ ?? double.nan);
      });
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = GuiPalette.of(context);
    final t = GuiTypeScale.of(context);
    final s = widget.state.liveStatus ? widget.state.status : null;
    final visible = s != null && widget.state.sessionStart == _session;
    final colors = <Color>[p.series1, p.series2, p.series3];
    final labels = <String>['出轴转速', '力矩', '电流'];
    final units = <String>['RPM', 'N·m', 'A'];
    final values = <String>[
      s == null ? '—' : widget.state.rpmOutput?.toStringAsFixed(1) ?? '—',
      s?.torqueNm?.toStringAsFixed(2) ?? '—',
      s?.iQ?.toStringAsFixed(2) ?? '—',
    ];
    return HostPanel(
      index: 'A3',
      title: '实时波形',
      latin: 'LIVE TELEMETRY',
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          HostChip(
            label: s == null ? 'IDLE' : 'LIVE',
            color: s == null ? p.fgMute : p.stNormal,
            filled: true,
          ),
          const SizedBox(width: 5),
          GestureDetector(
            onTap: widget.onOpenScope,
            child: HostChip(label: '波形页 →', color: p.accent),
          ),
        ],
      ),
      footer: HostPanelFoot(
        left: 'CH1 出轴 · CH2 力矩 · CH3 电流 · 每通道按自身量程归一化',
        right: s == null ? 'NO DATA' : '${_windowMs / 1000} s WINDOW',
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 5, 8, 5),
        child: Column(
          children: <Widget>[
            Row(
              children: <Widget>[
                for (var i = 0; i < labels.length; i++) ...<Widget>[
                  GestureDetector(
                    onTap: () => setState(() {
                      if (_selected.contains(i)) {
                        if (_selected.length > 1) _selected.remove(i);
                      } else {
                        _selected.add(i);
                      }
                    }),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: _selected.contains(i)
                            ? colors[i].withValues(alpha: 0.14)
                            : Colors.transparent,
                        border: Border.all(
                          color: _selected.contains(i)
                              ? colors[i].withValues(alpha: 0.75)
                              : p.lineDim,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Container(
                            width: 6,
                            height: 2,
                            color: _selected.contains(i) ? colors[i] : p.fgMute,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            'CH${i + 1} ${labels[i]}',
                            style: t.caption.copyWith(
                              fontSize: 10,
                              color: _selected.contains(i)
                                  ? colors[i]
                                  : p.fgMute,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            '${values[i]} ${units[i]}',
                            style: t.dense.copyWith(
                              fontSize: 11,
                              color: _selected.contains(i) ? p.fg : p.fgMute,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (i != labels.length - 1) const SizedBox(width: 4),
                ],
                const Spacer(),
                Text(
                  'UI · $_periodMs ms',
                  style: t.label.copyWith(fontSize: 11, color: p.fgMute),
                ),
              ],
            ),
            const SizedBox(height: 5),
            Expanded(
              child: HostWaveChart(
                series: visible ? _series : const [],
                positions: [
                  for (final time in _times) 1 - (_now - time) / _windowMs,
                ],
                colors: colors,
                names: labels,
                selected: _selected,
              ),
            ),
            const SizedBox(height: 3),
            Row(
              children: <Widget>[
                Text(
                  '−${_windowMs / 1000} s',
                  style: t.label.copyWith(fontSize: 11, color: p.fgMute),
                ),
                const Spacer(),
                Text(
                  '−${_windowMs / 2000} s',
                  style: t.label.copyWith(fontSize: 11, color: p.fgMute),
                ),
                const Spacer(),
                Text(
                  'NOW',
                  style: t.label.copyWith(fontSize: 11, color: p.fgDim),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

double waveRange(int channel, List<double> data) {
  var range = const [66.0, 5.0, 10.0][channel];
  for (final value in data) {
    if (value.isFinite && value.abs() > range) {
      range = value.abs().ceilToDouble();
    }
  }
  return range;
}

class HostWaveChart extends StatelessWidget {
  const HostWaveChart({
    super.key,
    this.positions,
    required this.series,
    required this.colors,
    required this.names,
    required this.selected,
  });

  final List<double>? positions;
  final List<List<double>> series;
  final List<Color> colors;
  final List<String> names;
  final Set<int> selected;

  @override
  Widget build(BuildContext context) {
    final p = GuiPalette.of(context);
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: p.lineDim.withValues(alpha: 0.8)),
        color: p.bgBase.withValues(alpha: 0.22),
      ),
      child: CustomPaint(
        painter: _HostWavePainter(
          positions: positions,
          series: series,
          colors: colors,
          names: names,
          selected: selected,
          palette: p,
        ),
        child: const SizedBox.expand(),
      ),
    );
  }
}

class _HostWavePainter extends CustomPainter {
  _HostWavePainter({
    required this.positions,
    required this.series,
    required this.colors,
    required this.names,
    required this.selected,
    required this.palette,
  });

  final List<double>? positions;
  final List<List<double>> series;
  final List<Color> colors;
  final List<String> names;
  final Set<int> selected;
  final GuiPalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    const bottomPad = 3.0;
    final plotH = math.max(10.0, size.height - bottomPad);
    final center = plotH / 2;
    final grid = Paint()
      ..color = palette.lineDim.withValues(alpha: 0.55)
      ..strokeWidth = 0.7;
    final major = Paint()
      ..color = palette.line.withValues(alpha: 0.55)
      ..strokeWidth = 0.9;
    for (var i = 0; i <= 6; i++) {
      final y = plotH * i / 6;
      canvas.drawLine(
        Offset(0, y),
        Offset(size.width, y),
        i == 3 ? major : grid,
      );
    }
    for (var i = 0; i <= 12; i++) {
      final x = size.width * i / 12;
      canvas.drawLine(
        Offset(x, 0),
        Offset(x, plotH),
        i % 3 == 0 ? major : grid,
      );
    }
    final cross = Paint()
      ..color = palette.line
      ..strokeWidth = 1;
    for (var i = 1; i < 12; i++) {
      final x = size.width * i / 12;
      canvas.drawLine(Offset(x, center - 2.5), Offset(x, center + 2.5), cross);
      canvas.drawLine(Offset(x, plotH - 4), Offset(x, plotH), cross);
    }
    canvas.drawLine(Offset(0, plotH - 1), Offset(size.width, plotH - 1), major);
    final ranges = series.indexed
        .map((entry) => waveRange(entry.$1, entry.$2))
        .toList();
    if (selected.isEmpty ||
        !series.indexed.any(
          (entry) =>
              selected.contains(entry.$1) && entry.$2.any((v) => v.isFinite),
        )) {
      _text(
        canvas,
        selected.isEmpty ? 'NO CHANNEL SELECTED' : 'NO DATA',
        Offset(size.width / 2, center),
        palette.fgMute,
        align: TextAlign.center,
      );
      return;
    }
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, 0, size.width, plotH));
    for (var c = 0; c < series.length; c++) {
      if (!selected.contains(c)) continue;
      final data = series[c];
      if (data.isEmpty) continue;
      final maxAbs = ranges[c];
      final path = Path();
      var move = true;
      for (var i = 0; i < data.length; i++) {
        if (!data[i].isFinite) {
          move = true;
          continue;
        }
        final x =
            size.width * (positions?[i] ?? i / math.max(1, data.length - 1));
        final y = center - (data[i] / maxAbs).clamp(-1.0, 1.0) * plotH * 0.38;
        if (move) {
          move = false;
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      final glow = Paint()
        ..color = colors[c].withValues(alpha: 0.18)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4.0;
      if (!palette.isLight) canvas.drawPath(path, glow);
      canvas.drawPath(
        path,
        Paint()
          ..color = colors[c]
          ..style = PaintingStyle.stroke
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = palette.isLight ? 2.1 : 1.6,
      );
    }
    canvas.restore();
    // Right-edge channel tags make the normalized scale explicit.
    for (var c = 0; c < series.length; c++) {
      if (!selected.contains(c)) continue;
      _text(
        canvas,
        '${names[c]} ±${ranges[c].toStringAsFixed(0)}',
        Offset(size.width - 4, 4 + c * 13),
        colors[c],
        align: TextAlign.right,
        size: 11,
      );
    }
  }

  void _text(
    Canvas canvas,
    String text,
    Offset at,
    Color color, {
    TextAlign align = TextAlign.left,
    double size = 11,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontFamily: GuiTypeScale.denseFamily,
          fontFamilyFallback: GuiTypeScale.zhFallback,
          fontSize: size,
          color: color,
          decoration: TextDecoration.none,
        ),
      ),
      textDirection: TextDirection.ltr,
      textAlign: align,
    )..layout(maxWidth: 180);
    final dx = align == TextAlign.right
        ? at.dx - tp.width
        : (align == TextAlign.center ? at.dx - tp.width / 2 : at.dx);
    tp.paint(canvas, Offset(dx, at.dy));
  }

  @override
  bool shouldRepaint(covariant _HostWavePainter old) => true;
}

class _ProtectionPanel extends StatelessWidget {
  const _ProtectionPanel({required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final p = GuiPalette.of(context);
    final t = GuiTypeScale.of(context);
    final s = state.liveStatus ? (state.overviewStatus ?? state.status) : null;
    final rms = phaseRmsOf(s);
    final torque = s?.torqueNm;
    return HostPanel(
      index: 'A4',
      title: '运行监测',
      latin: 'MONITOR',
      trailing: Text(
        'READ ONLY',
        style: t.label.copyWith(fontSize: 10, color: p.fgMute),
      ),
      footer: const HostPanelFoot(left: '显示量程 · 非设备保护阈值'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(9, 7, 9, 7),
        child: Column(
          children: <Widget>[
            _LimitRow(
              label: '母线电压',
              en: 'DC BUS',
              value: s == null ? '—' : '${s.vbus.toStringAsFixed(1)} V',
              ratio: s == null ? 0 : s.vbus / 60,
              color: p.valueCyan,
            ),
            _LimitRow(
              label: '相电流',
              en: 'PHASE RMS',
              value: s == null ? '—' : '${rms.toStringAsFixed(2)} A',
              ratio: s == null ? 0 : rms / 10,
              color: p.valueGreen,
            ),
            _LimitRow(
              label: '电机温度',
              en: 'MOTOR NTC',
              value: s == null ? '—' : '${s.ntcTemp.toStringAsFixed(1)} °C',
              ratio: s == null ? 0 : s.ntcTemp / 100,
              color: p.valueOrange,
            ),
            _LimitRow(
              label: '驱动温度',
              en: 'DRIVE NTC',
              value: s?.ntc1Temp == null
                  ? '—'
                  : '${s!.ntc1Temp!.toStringAsFixed(1)} °C',
              ratio: s?.ntc1Temp == null ? 0 : s!.ntc1Temp!.clamp(0, 100) / 100,
              color: p.valueRed,
            ),
            _LimitRow(
              label: '转矩负载',
              en: 'TORQUE LOAD',
              value: torque == null ? '—' : '${torque.toStringAsFixed(2)} N·m',
              ratio: (torque?.abs() ?? 0) / 200,
              color: p.valueMagenta,
            ),
          ],
        ),
      ),
    );
  }
}

class _LimitRow extends StatelessWidget {
  const _LimitRow({
    required this.label,
    required this.en,
    required this.value,
    required this.ratio,
    required this.color,
  });

  final String label;
  final String en;
  final String value;
  final double ratio;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final p = GuiPalette.of(context);
    final t = GuiTypeScale.of(context);
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 1),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Row(
              children: <Widget>[
                Text(
                  label,
                  style: t.body.copyWith(fontSize: 10, color: p.fgDim),
                ),
                const SizedBox(width: 6),
                Text(
                  en,
                  style: t.label.copyWith(fontSize: 10, color: p.fgMute),
                ),
                const Spacer(),
                Text(
                  value,
                  style: t.dense.copyWith(fontSize: 10, color: color),
                ),
              ],
            ),
            const SizedBox(height: 3),
            HostMeterBar(value: ratio.clamp(0, 1), color: color, height: 4),
            const SizedBox(height: 1),
            Row(
              children: <Widget>[
                Text(
                  '0',
                  style: t.caption.copyWith(
                    fontSize: 10,
                    height: 0.8,
                    color: p.fgMute,
                  ),
                ),
                const Spacer(),
                Text(
                  '100%',
                  style: t.caption.copyWith(
                    fontSize: 10,
                    height: 0.8,
                    color: p.fgMute,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ParameterOverview extends StatelessWidget {
  const _ParameterOverview({required this.state, required this.onOpenTune});

  final AppState state;
  final VoidCallback onOpenTune;

  @override
  Widget build(BuildContext context) {
    final p = GuiPalette.of(context);
    final t = GuiTypeScale.of(context);
    final cards = <(String, String, String, String, String, String, Color)>[
      (
        '电流环',
        'CURRENT',
        'software.control.current_loop.kp',
        'Kp',
        'software.control.current_loop.ki',
        'Ki',
        p.valueGreen,
      ),
      (
        '速度环',
        'SPEED',
        'software.control.speed_loop.kp',
        'Kp',
        'software.control.speed_loop.ki',
        'Ki',
        p.valueCyan,
      ),
      (
        '位置环',
        'POSITION',
        'software.control.position_loop.pos_gain',
        'Kp',
        'software.control.position_loop.input_filter_bandwidth',
        'BW',
        p.valueMagenta,
      ),
      (
        'MIT 阻抗',
        'IMPEDANCE',
        'software.control.mit.kp_max',
        'Kp max',
        'software.control.mit.kd_max',
        'Kd max',
        p.valueOrange,
      ),
    ];
    return HostPanel(
      index: 'A5',
      title: '参数速览',
      latin: 'PARAMETER OVERVIEW',
      trailing: GestureDetector(
        onTap: onOpenTune,
        child: HostChip(label: '打开调谐 →', color: p.accent),
      ),
      footer: const HostPanelFoot(left: 'READ ONLY · LIVE SNAPSHOT · 修改请进入调谐页'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 7, 8, 7),
        child: Row(
          children: <Widget>[
            for (var i = 0; i < cards.length; i++) ...<Widget>[
              Expanded(
                child: Container(
                  padding: const EdgeInsets.fromLTRB(7, 6, 7, 5),
                  decoration: BoxDecoration(
                    border: Border.all(color: p.lineDim),
                    color: p.bgBase.withValues(alpha: 0.20),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Container(width: 2, height: 14, color: cards[i].$7),
                          const SizedBox(width: 5),
                          Text(
                            cards[i].$1,
                            style: t.body.copyWith(
                              fontSize: 11,
                              color: p.fgDim,
                            ),
                          ),
                          Expanded(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerRight,
                              child: Text(
                                cards[i].$2,
                                style: t.label.copyWith(
                                  fontSize: 11,
                                  color: p.fgMute,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const Spacer(),
                      Row(
                        children: <Widget>[
                          Text(
                            cards[i].$4,
                            style: t.label.copyWith(
                              fontSize: 11,
                              color: p.fgMute,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            paramDisplay(state, cards[i].$3),
                            style: t.data.copyWith(
                              fontSize: 20,
                              color: cards[i].$7,
                            ),
                          ),
                        ],
                      ),
                      Row(
                        children: <Widget>[
                          Text(
                            cards[i].$6,
                            style: t.label.copyWith(
                              fontSize: 11,
                              color: p.fgMute,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            paramDisplay(state, cards[i].$5),
                            style: t.data.copyWith(
                              fontSize: 20,
                              color: cards[i].$7,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              if (i != cards.length - 1) const SizedBox(width: 4),
            ],
          ],
        ),
      ),
    );
  }
}

class _EventLogPanel extends StatelessWidget {
  const _EventLogPanel({required this.logs});

  final List<HostLogEntry> logs;

  @override
  Widget build(BuildContext context) {
    final p = GuiPalette.of(context);
    return HostPanel(
      index: 'A6',
      title: '事件记录',
      latin: 'EVENT LOG',
      trailing: HostChip(label: 'LIVE', color: p.stNormal, filled: true),
      footer: const HostPanelFoot(left: 'RING 80 · 本地会话记录', right: 'HOST LOG'),
      child: HostLogList(entries: logs, maxVisible: 4),
    );
  }
}

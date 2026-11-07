import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../state/app_state.dart';
import '../../theme/gui_palette.dart';
import '../../theme/gui_type.dart';
import '../../widgets/gui_button.dart';
import '../../widgets/param_controls.dart';
import '../../widgets/trend_chart.dart';
import '../param_zone.dart';
import '../toast_overlay.dart';
import 'host_widgets.dart';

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
    await state.readAll();
    if (overlay != null)
      showGuiToastIn(overlay, '参数已重新读取', tone: ToastTone.info);
  }

  Future<void> _write(BuildContext context) async {
    final overlay = Overlay.maybeOf(context);
    final ok = await state.writeStaged();
    if (overlay != null) {
      showGuiToastIn(
        overlay,
        ok ? '参数已写入并持久化' : '写入失败：${faultText(state)}',
        tone: ok ? ToastTone.success : ToastTone.error,
      );
    }
    if (ok) onLog('OK', '调谐参数已写入');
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
                      '${state.staged.length} 项待写入',
                      style: t.label.copyWith(
                        fontSize: 7,
                        color: state.staged.isEmpty ? p.fgMute : p.stPending,
                      ),
                    ),
                    const Spacer(),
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
                height: 220,
                child: HostPanel(
                  index: 'B5',
                  title: '阶跃响应',
                  latin: 'STEP RESPONSE',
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
    final s = state.status;
    final rms = phaseRmsOf(s);
    return HostPanel(
      index: 'C1',
      title: '三相电流',
      latin: 'PHASE CURRENT SCOPE',
      trailing: HostChip(label: '1 kHz · 4 s BUFFER', color: p.accent),
      footer: const HostPanelFoot(
        left: 'IU / IV / IW · 拖动平移 / 滚轮缩放',
        right: 'AUTO TRIGGER',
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
                              value: s == null
                                  ? '—'
                                  : '${rms.toStringAsFixed(2)} A',
                              color: p.valueCyan,
                            ),
                            _ScopeMeasure(
                              label: 'V 相有效值',
                              value: s == null
                                  ? '—'
                                  : '${rms.toStringAsFixed(2)} A',
                              color: p.valueGreen,
                            ),
                            _ScopeMeasure(
                              label: 'W 相有效值',
                              value: s == null
                                  ? '—'
                                  : '${rms.toStringAsFixed(2)} A',
                              color: p.valueMagenta,
                            ),
                            _ScopeMeasure(
                              label: '不平衡度',
                              value: s == null ? '—' : '0.3 %',
                              color: p.valueOrange,
                            ),
                            const Spacer(),
                            Text(
                              '采样频率 1 kHz · 60 s 历史',
                              style: t.label.copyWith(
                                fontSize: 7,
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
                    title: '触发',
                    latin: 'TRIGGER',
                    expand: false,
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Column(
                        children: <Widget>[
                          _TriggerCell(
                            label: '源 SOURCE',
                            value: 'IU',
                            color: p.valueCyan,
                          ),
                          _TriggerCell(
                            label: '边沿 EDGE',
                            value: 'RISING',
                            color: p.fg,
                          ),
                          _TriggerCell(
                            label: '电平 LEVEL',
                            value: '2.50 A',
                            color: p.valueMagenta,
                          ),
                          _TriggerCell(
                            label: '模式 MODE',
                            value: 'AUTO',
                            color: p.stNormal,
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: <Widget>[
                              Expanded(
                                child: GuiButton(
                                  label: '强制触发',
                                  onPressed: () =>
                                      showGuiToast(context, '已强制触发（视觉预览）'),
                                ),
                              ),
                              const SizedBox(width: 5),
                              Expanded(
                                child: GuiButton(
                                  label: '保存快照',
                                  onPressed: () =>
                                      showGuiToast(context, '快照保存（视觉预览）'),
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
      trailing: HostChip(
        label: '${state.metas.length} ITEMS',
        color: GuiPalette.of(context).accent,
      ),
      footer: const HostPanelFoot(
        left: 'METADATA DRIVEN · READ / WRITE / COMMIT',
        right: 'SDO CHECKSUM',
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

class _TermLine {
  const _TermLine(this.text, this.color);
  final String text;
  final Color color;
}

class _HostTerminalPageState extends State<HostTerminalPage> {
  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final List<_TermLine> _lines = <_TermLine>[
    _TermLine('G6618 host console · 本地命令映射到现有协议桥', const Color(0xFF4E8E92)),
    _TermLine('输入 help 查看命令。原始 USB CDC 透传将在下一阶段接入。', const Color(0xFF4E8E92)),
  ];

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _add(String text, Color color) {
    if (!mounted) return;
    setState(() => _lines.add(_TermLine(text, color)));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients)
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOut,
        );
    });
  }

  Future<void> _submit(String raw) async {
    final command = raw.trim();
    if (command.isEmpty) return;
    _input.clear();
    _add('HPM53M1@G6618:/\$ $command', const Color(0xFFB8F4F8));
    final parts = command.split(RegExp(r'\s+'));
    final op = parts.first.toLowerCase();
    final state = widget.state;
    if (op == 'help') {
      _add('help                  show this list', const Color(0xFFB2C9C2));
      _add(
        'status                link / telemetry summary',
        const Color(0xFFB2C9C2),
      );
      _add(
        'version               protocol and device identity',
        const Color(0xFFB2C9C2),
      );
      _add(
        'fault | clear         fault flags / clear latched faults',
        const Color(0xFFB2C9C2),
      );
      _add('stop                  stop motion', const Color(0xFFB2C9C2));
      _add('dfu                   request hot-reset into DFU', const Color(0xFFB2C9C2));
      _add('mode speed|torque|angle', const Color(0xFFB2C9C2));
      _add('speed <rpm> | torque <Nm> | angle <deg>', const Color(0xFFB2C9C2));
      _add(
        'param <name>          read host-cached parameter',
        const Color(0xFFB2C9C2),
      );
      return;
    }
    if (op == 'status') {
      final s = state.status;
      _add(
        'link=${state.connected ? 'up' : 'down'}  mode=${state.ctrlMode}  run=${s?.motorRunning ?? false}',
        const Color(0xFF3DDB6E),
      );
      _add(
        'vbus=${s?.vbus.toStringAsFixed(2) ?? '—'}V  iu=${s?.iU.toStringAsFixed(2) ?? '—'}A  iv=${s?.iV.toStringAsFixed(2) ?? '—'}A  iw=${s?.iW.toStringAsFixed(2) ?? '—'}A',
        const Color(0xFF3DDB6E),
      );
      _add(
        'ntc=${s?.ntcTemp.toStringAsFixed(1) ?? '—'}C  rotor=${s?.encRotorDeg.toStringAsFixed(1) ?? '—'}°  output=${s?.encOutputDeg.toStringAsFixed(1) ?? '—'}°',
        const Color(0xFF3DDB6E),
      );
      return;
    }
    if (op == 'version') {
      _add(
        'device=${state.deviceName.isEmpty ? '—' : state.deviceName}  proto=v${state.protoMajor}.${state.protoMinor}  caps=0x${state.capabilities.toRadixString(16)}',
        const Color(0xFFB2C9C2),
      );
      return;
    }
    if (op == 'fault') {
      _add(
        'latched=0x${state.latchedFlags.toRadixString(16).padLeft(8, '0')}  count=${state.latchedCount}',
        state.latchedFlags == 0
            ? const Color(0xFF3DDB6E)
            : const Color(0xFFFF4D4D),
      );
      return;
    }
    if (op == 'clear') {
      final ok = await state.faultClear();
      _add(
        ok ? 'fault clear: OK' : 'fault clear: ${state.lastError}',
        ok ? const Color(0xFF3DDB6E) : const Color(0xFFFF4D4D),
      );
      return;
    }
    if (op == 'stop') {
      final ok = await state.ctrlStop();
      _add(
        ok ? 'stop: OK' : 'stop: ${state.lastError}',
        ok ? const Color(0xFF3DDB6E) : const Color(0xFFFF4D4D),
      );
      return;
    }
    if (op == 'dfu') {
      final ok = await state.enterDfu();
      _add(ok ? 'dfu: command accepted' : 'dfu: ${state.lastError} (reset may have happened)', ok ? const Color(0xFF3DDB6E) : const Color(0xFFF08030));
      return;
    }
    if (op == 'mode' && parts.length >= 2) {
      final m = switch (parts[1].toLowerCase()) {
        'torque' => 1,
        'speed' => 2,
        'angle' || 'position' => 3,
        _ => 0,
      };
      if (m == 0) {
        _add('mode: speed|torque|angle only', const Color(0xFFF08030));
        return;
      }
      final ok = await state.setCtrlMode(m);
      _add(
        ok ? 'mode: OK' : 'mode: ${state.lastError}',
        ok ? const Color(0xFF3DDB6E) : const Color(0xFFFF4D4D),
      );
      return;
    }
    if (op == 'speed' || op == 'torque' || op == 'angle') {
      final v = parts.length >= 2 ? double.tryParse(parts[1]) : null;
      if (v == null) {
        _add('$op: numeric value required', const Color(0xFFF08030));
        return;
      }
      final ok = op == 'speed'
          ? await state.setSpeed(v)
          : (op == 'torque'
                ? await state.setTorque(v)
                : await state.setAngle(v));
      _add(
        ok ? '$op $v: OK' : '$op $v: ${state.lastError}',
        ok ? const Color(0xFF3DDB6E) : const Color(0xFFFF4D4D),
      );
      return;
    }
    if (op == 'param' && parts.length >= 2) {
      _add(
        '${parts[1]} = ${paramDisplay(state, parts[1])}',
        const Color(0xFFB2C9C2),
      );
      return;
    }
    _add('unknown command: $command', const Color(0xFFFF4D4D));
  }

  @override
  Widget build(BuildContext context) {
    final p = GuiPalette.of(context);
    final t = GuiTypeScale.of(context);
    return HostPanel(
      index: 'E1',
      title: 'USB CDC 终端',
      latin: 'TERMINAL',
      trailing: HostChip(
        label: widget.state.connected ? 'LINK ONLINE' : 'OFFLINE',
        color: widget.state.connected ? p.stNormal : p.fgMute,
        filled: true,
      ),
      footer: const HostPanelFoot(
        left: 'HOST CONSOLE · 原始 CDC 透传待接入',
        right: 'DTR 1 · UTF-8',
      ),
      child: Column(
        children: <Widget>[
          Container(
            height: 28,
            padding: const EdgeInsets.symmetric(horizontal: 9),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: p.lineDim)),
            ),
            child: Row(
              children: <Widget>[
                Text(
                  'HPM53M1@G6618:/\$',
                  style: t.dense.copyWith(fontSize: 10, color: p.stNormal),
                ),
                const SizedBox(width: 8),
                Text(
                  '设备侧终端命令映射 · 本地会话',
                  style: t.label.copyWith(fontSize: 7, color: p.fgMute),
                ),
                const Spacer(),
                Text(
                  'DTR 1',
                  style: t.label.copyWith(fontSize: 6, color: p.fgDim),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView.builder(
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
              itemCount: _lines.length,
              itemBuilder: (context, i) => Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Text(
                  _lines[i].text,
                  style: t.dense.copyWith(
                    fontSize: 10,
                    color: _lines[i].color,
                    height: 1.25,
                  ),
                ),
              ),
            ),
          ),
          Container(
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 9),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: p.lineDim)),
              color: p.bgBase.withValues(alpha: 0.24),
            ),
            child: Row(
              children: <Widget>[
                Text(
                  'HPM53M1@G6618:/\$',
                  style: t.dense.copyWith(fontSize: 10, color: p.stNormal),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: TextField(
                    controller: _input,
                    onSubmitted: _submit,
                    style: t.dense.copyWith(fontSize: 10, color: p.fgStrong),
                    decoration: const InputDecoration(
                      border: InputBorder.none,
                      isDense: true,
                      hintText: 'help',
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class HostDfuPage extends StatefulWidget {
  const HostDfuPage({super.key, required this.state});

  final AppState state;

  @override
  State<HostDfuPage> createState() => _HostDfuPageState();
}

class _HostDfuPageState extends State<HostDfuPage> {
  final TextEditingController _path = TextEditingController(
    text: 'build/output/slot_backup.bin',
  );
  final List<String> _log = <String>[
    'DFU 工具链：dfu-util · 目标 VID:PID = 34B7:6619',
    '写入前请确认 FOC OFF；失败不会影响当前活动槽。',
  ];
  bool _busy = false;
  String _status = 'IDLE · 等待操作';

  @override
  void dispose() {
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

  Future<void> _run(List<String> args) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = 'RUNNING · ${args.join(' ')}';
    });
    _append('\$ dfu-util ${args.join(' ')}');
    try {
      final process = await Process.start('dfu-util', args, runInShell: true);
      final stdoutDone = process.stdout
          .transform(const SystemEncoding().decoder)
          .listen(_append)
          .asFuture<void>();
      final stderrDone = process.stderr
          .transform(const SystemEncoding().decoder)
          .listen((line) => _append(line))
          .asFuture<void>();
      final code = await process.exitCode;
      await Future.wait(<Future<void>>[stdoutDone, stderrDone]);
      if (!mounted) return;
      setState(() {
        _status = code == 0 ? 'DONE · exit 0' : 'FAILED · exit $code';
        _busy = false;
      });
      _append(
        code == 0 ? '[OK] dfu-util completed' : '[ERR] dfu-util exit $code',
      );
    } on ProcessException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = 'TOOL MISSING';
      });
      _append('[ERR] dfu-util not found: ${e.message}');
    }
  }

  Future<void> _enterDfu() async {
    if (!widget.state.connected) {
      showGuiToast(context, '请先连接应用固件', tone: ToastTone.warn);
      return;
    }
    final ok = await widget.state.enterDfu();
    _append(
      ok
          ? '[OK] ENTER_DFU command accepted'
          : '[WARN] ENTER_DFU response lost: ${widget.state.lastError}',
    );
    if (mounted) {
      setState(() => _status = ok ? 'DFU REQUESTED' : 'DFU RESET / UNKNOWN');
    }
  }

  Future<void> _flash() async {
    if (widget.state.motorRunning) {
      showGuiToast(context, '请先停止电机并确认 FOC OFF', tone: ToastTone.warn);
      return;
    }
    final file = File(_path.text.trim());
    if (!file.existsSync()) {
      showGuiToast(
        context,
        '固件文件不存在：${_path.text.trim()}',
        tone: ToastTone.error,
      );
      return;
    }
    await _run(<String>['-a', '0', '-D', _path.text.trim()]);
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
            : (_status.startsWith('DONE') ? p.stNormal : p.fgDim),
        filled: true,
      ),
      footer: const HostPanelFoot(
        left: 'VID:PID 34B7:6619 · MANIFEST VERIFY · A/B ROLLBACK',
        right: 'IDLE TIMEOUT 60 s',
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Expanded(
              flex: 5,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: p.valueMagenta.withValues(alpha: 0.55),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          '目标槽 / TARGET',
                          style: t.label.copyWith(fontSize: 7, color: p.fgMute),
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: <Widget>[
                            Text(
                              'ACTIVE 0x80020000',
                              style: t.dense.copyWith(
                                fontSize: 10,
                                color: p.fg,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Text(
                              'BACKUP 0x8008F000',
                              style: t.dense.copyWith(
                                fontSize: 10,
                                color: p.fg,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 5),
                        Text(
                          '设备进入 DFU 后由 dfu-util 按 VID:PID 识别；串口 COM 号不参与目标定位。',
                          style: t.label.copyWith(fontSize: 7, color: p.fgDim),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '固件文件',
                    style: t.body.copyWith(fontSize: 10, color: p.fgDim),
                  ),
                  const SizedBox(height: 4),
                  TextField(
                    controller: _path,
                    style: t.dense.copyWith(fontSize: 11, color: p.fgStrong),
                    decoration: const InputDecoration(
                      hintText: 'build/output/slot_backup.bin',
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: GuiButton(
                          label: '进入 DFU',
                          icon: Icons.restart_alt,
                          onPressed: _busy ? null : _enterDfu,
                        ),
                      ),
                      const SizedBox(width: 5),
                      Expanded(
                        child: GuiButton(
                          label: '刷新设备',
                          icon: Icons.usb,
                          onPressed: _busy ? null : () => _run(<String>['-l']),
                        ),
                      ),
                      const SizedBox(width: 5),
                      Expanded(
                        child: GuiButton(
                          label: '写入固件',
                          variant: GuiButtonVariant.danger,
                          icon: Icons.system_update_alt,
                          onPressed: _busy ? null : _flash,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(7),
                    decoration: BoxDecoration(
                      color: p.valueOrange.withValues(alpha: 0.08),
                      border: Border.all(
                        color: p.valueOrange.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Text(
                      '▲ 写入前必须 FOC OFF；若下载中断，重新上电仍从活动槽启动。',
                      style: t.label.copyWith(
                        fontSize: 7,
                        color: p.valueOrange,
                      ),
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '本页调用系统 dfu-util；请确认 PATH 中可用。',
                    style: t.label.copyWith(fontSize: 7, color: p.fgMute),
                  ),
                ],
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
                          style: t.label.copyWith(fontSize: 7, color: p.accent),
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
                      child: ListView.builder(
                        itemCount: _log.length,
                        itemBuilder: (context, i) => Padding(
                          padding: const EdgeInsets.only(bottom: 3),
                          child: SelectableText(
                            _log[i],
                            style: t.dense.copyWith(
                              fontSize: 9,
                              color: _log[i].startsWith('[ERR]')
                                  ? p.stFault
                                  : (_log[i].startsWith('[OK]')
                                        ? p.stNormal
                                        : p.fgDim),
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

double phaseRmsOf(StatusDto? s) {
  if (s == null) return 0;
  return math.sqrt((s.iU * s.iU + s.iV * s.iV + s.iW * s.iW) / 3);
}

String paramDisplay(AppState state, String name) {
  final v = state.values[name];
  if (v == null) return '—';
  if (v.ty == 0) return f32FromRaw(v.raw).toStringAsFixed(2);
  return v.raw.toString();
}

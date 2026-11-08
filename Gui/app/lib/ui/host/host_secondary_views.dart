import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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

class _AnsiStyle {
  const _AnsiStyle({this.fg, this.bg, this.bold = false});
  final Color? fg;
  final Color? bg;
  final bool bold;
}

class _AnsiSpan {
  const _AnsiSpan(this.text, this.style);
  final String text;
  final _AnsiStyle style;
}

class _AnsiTerminal {
  final List<_AnsiSpan> _spans = <_AnsiSpan>[];
  String _pending = '';
  _AnsiStyle _style = const _AnsiStyle();
  int _chars = 0;
  static const int _maxChars = 24000;

  List<_AnsiSpan> get spans => List<_AnsiSpan>.unmodifiable(_spans);
  String get plainText => _spans.map((s) => s.text).join();

  void clear() {
    _spans.clear();
    _pending = '';
    _chars = 0;
  }

  void feed(Uint8List bytes) {
    if (bytes.isEmpty) return;
    _consume(_pending + utf8.decode(bytes, allowMalformed: true));
    _trim();
  }

  void _consume(String text) {
    _pending = '';
    var i = 0;
    while (i < text.length) {
      final c = text.codeUnitAt(i);
      if (c == 0x1b) {
        if (i + 1 >= text.length) {
          _pending = text.substring(i);
          return;
        }
        final kind = text.codeUnitAt(i + 1);
        if (kind == 0x5b) {
          var j = i + 2;
          while (j < text.length &&
              (text.codeUnitAt(j) < 0x40 || text.codeUnitAt(j) > 0x7e)) {
            j++;
          }
          if (j >= text.length) {
            _pending = text.substring(i);
            return;
          }
          final params = text.substring(i + 2, j);
          final command = text[j];
          if (command == 'm') _sgr(params);
          i = j + 1;
          continue;
        }
        if (kind == 0x5d) {
          final bell = text.indexOf('\x07', i + 2);
          final st = text.indexOf(
            String.fromCharCodes(<int>[0x1b, 0x5c]),
            i + 2,
          );
          final end = <int>[
            if (bell >= 0) bell,
            if (st >= 0) st,
          ].fold<int>(-1, (a, b) => a < 0 || b < a ? b : a);
          if (end < 0 && i + 2 >= text.length) {
            _pending = text.substring(i);
            return;
          }
          i = end < 0
              ? text.length
              : end + (text.codeUnitAt(end) == 0x07 ? 1 : 2);
          continue;
        }
        i += 2;
        continue;
      }
      if (c == 0x0d) {
        i++;
        continue;
      }
      if (c == 0x0a) {
        _append('\n');
        i++;
        continue;
      }
      if (c == 0x08) {
        _backspace();
        i++;
        continue;
      }
      if (c == 0x09) {
        _append('    ');
        i++;
        continue;
      }
      if (c < 0x20 || c == 0x7f) {
        i++;
        continue;
      }
      var j = i + 1;
      while (j < text.length) {
        final n = text.codeUnitAt(j);
        if (n == 0x1b || n < 0x20 || n == 0x7f) break;
        j++;
      }
      _append(text.substring(i, j));
      i = j;
    }
  }

  void _sgr(String raw) {
    final params = raw.isEmpty
        ? <int>[0]
        : raw.split(';').map((x) => int.tryParse(x) ?? 0).toList();
    var i = 0;
    while (i < params.length) {
      final p = params[i];
      if (p == 0) {
        _style = const _AnsiStyle();
      } else if (p == 1) {
        _style = _AnsiStyle(fg: _style.fg, bg: _style.bg, bold: true);
      } else if (p == 22) {
        _style = _AnsiStyle(fg: _style.fg, bg: _style.bg);
      } else if (p == 39) {
        _style = _AnsiStyle(fg: null, bg: _style.bg, bold: _style.bold);
      } else if (p == 49) {
        _style = _AnsiStyle(fg: _style.fg, bg: null, bold: _style.bold);
      } else if (p >= 30 && p <= 37) {
        _style = _AnsiStyle(
          fg: _ansiColor(p - 30),
          bg: _style.bg,
          bold: _style.bold,
        );
      } else if (p >= 90 && p <= 97) {
        _style = _AnsiStyle(
          fg: _ansiColor(p - 90 + 8),
          bg: _style.bg,
          bold: _style.bold,
        );
      } else if (p >= 40 && p <= 47) {
        _style = _AnsiStyle(
          fg: _style.fg,
          bg: _ansiColor(p - 40),
          bold: _style.bold,
        );
      } else if (p >= 100 && p <= 107) {
        _style = _AnsiStyle(
          fg: _style.fg,
          bg: _ansiColor(p - 100 + 8),
          bold: _style.bold,
        );
      } else if (p == 38 || p == 48) {
        if (i + 2 < params.length && params[i + 1] == 5) {
          final color = _xtermColor(params[i + 2]);
          _style = p == 38
              ? _AnsiStyle(fg: color, bg: _style.bg, bold: _style.bold)
              : _AnsiStyle(fg: _style.fg, bg: color, bold: _style.bold);
          i += 2;
        } else if (i + 4 < params.length && params[i + 1] == 2) {
          final color = Color.fromARGB(
            255,
            params[i + 2],
            params[i + 3],
            params[i + 4],
          );
          _style = p == 38
              ? _AnsiStyle(fg: color, bg: _style.bg, bold: _style.bold)
              : _AnsiStyle(fg: _style.fg, bg: color, bold: _style.bold);
          i += 4;
        }
      }
      i++;
    }
  }

  void _append(String text) {
    if (text.isEmpty) return;
    if (_spans.isNotEmpty && _sameStyle(_spans.last.style, _style)) {
      _spans[_spans.length - 1] = _AnsiSpan(_spans.last.text + text, _style);
    } else {
      _spans.add(_AnsiSpan(text, _style));
    }
    _chars += text.length;
  }

  void _backspace() {
    if (_spans.isEmpty) return;
    final last = _spans.last;
    if (last.text.isEmpty) {
      _spans.removeLast();
      return;
    }
    final shortened = last.text.substring(0, last.text.length - 1);
    if (shortened.isEmpty) {
      _spans.removeLast();
    } else {
      _spans[_spans.length - 1] = _AnsiSpan(shortened, last.style);
    }
    _chars--;
  }

  void _trim() {
    while (_chars > _maxChars && _spans.isNotEmpty) {
      final over = _chars - _maxChars;
      final first = _spans.first;
      if (first.text.length <= over) {
        _spans.removeAt(0);
        _chars -= first.text.length;
      } else {
        _spans[0] = _AnsiSpan(first.text.substring(over), first.style);
        _chars -= over;
      }
    }
  }

  bool _sameStyle(_AnsiStyle a, _AnsiStyle b) =>
      a.fg == b.fg && a.bg == b.bg && a.bold == b.bold;

  static Color _ansiColor(int index) {
    const palette = <Color>[
      Color(0xFF151A1B),
      Color(0xFFE06C75),
      Color(0xFF98C379),
      Color(0xFFE5C07B),
      Color(0xFF61AFEF),
      Color(0xFFC678DD),
      Color(0xFF56B6C2),
      Color(0xFFD7DAE0),
      Color(0xFF5C6370),
      Color(0xFFFF7B86),
      Color(0xFFB7E38B),
      Color(0xFFFFD68A),
      Color(0xFF7FC4FF),
      Color(0xFFE39BFF),
      Color(0xFF73D8E6),
      Color(0xFFFFFFFF),
    ];
    return palette[index.clamp(0, 15)];
  }

  static Color _xtermColor(int index) {
    if (index < 16) return _ansiColor(index);
    if (index >= 232) {
      final v = 8 + (index - 232) * 10;
      return Color.fromARGB(255, v, v, v);
    }
    final n = index - 16;
    final r = n ~/ 36;
    final g = (n % 36) ~/ 6;
    final b = n % 6;
    int c(int x) => x == 0 ? 0 : 55 + x * 40;
    return Color.fromARGB(255, c(r), c(g), c(b));
  }
}

class _HostTerminalPageState extends State<HostTerminalPage> {
  final _AnsiTerminal _term = _AnsiTerminal();
  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();
  StreamSubscription<Uint8List>? _sub;
  String? _port;
  int _baud = 115200;
  bool _connecting = false;
  bool _connected = false;
  bool _autoTried = false;
  String _status = 'IDLE';

  @override
  void initState() {
    super.initState();
    _refreshPorts();
  }

  @override
  void dispose() {
    _sub?.cancel();
    widget.state.closeSerial();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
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

  Future<void> _connectOrClose() async {
    if (_connected) {
      await _sub?.cancel();
      _sub = null;
      await widget.state.closeSerial();
      if (!mounted) return;
      setState(() {
        _connected = false;
        _status = 'CLOSED';
      });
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
      _sub = widget.state
          .openSerial(port, _baud)
          .listen(
            (data) {
              _term.feed(data);
              if (!mounted) return;
              setState(() {});
              _scrollToEnd();
            },
            onError: (Object e) {
              if (!mounted) return;
              setState(() {
                _connected = false;
                _status = 'ERROR';
              });
              showGuiToast(context, '串口错误：$e', tone: ToastTone.error);
            },
            onDone: () {
              if (!mounted) return;
              setState(() {
                _connected = false;
                _status = 'PORT CLOSED';
              });
            },
          );
      if (!mounted) return;
      setState(() {
        _connecting = false;
        _connected = true;
        _status = 'OPEN $port @ $_baud';
      });
      _scrollToEnd();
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

  Future<void> _send(String text) async {
    if (!_connected) {
      showGuiToast(context, '请先打开串口', tone: ToastTone.warn);
      return;
    }
    final ok = await widget.state.writeSerial(utf8.encode(text));
    if (!ok && mounted) {
      showGuiToast(
        context,
        '串口写入失败：${widget.state.lastError}',
        tone: ToastTone.error,
      );
    }
  }

  Future<void> _sendRaw(List<int> bytes) async {
    if (!_connected) return;
    await widget.state.writeSerial(bytes);
  }

  Future<void> _sendLine(String text) async {
    await _send('$text\r');
    _input.clear();
    _scrollToEnd();
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (text == null) return;
    _input.text = text;
    _input.selection = TextSelection.collapsed(offset: _input.text.length);
  }

  void _clear() {
    setState(_term.clear);
    _scrollToEnd();
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  Future<void> _copyAll() async {
    await Clipboard.setData(ClipboardData(text: _term.plainText));
    if (mounted) showGuiToast(context, '终端内容已复制', tone: ToastTone.info);
  }

  @override
  Widget build(BuildContext context) {
    final p = GuiPalette.of(context);
    final t = GuiTypeScale.of(context);
    final ports = widget.state.serialPorts;
    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.keyL, control: true): _clear,
        const SingleActivator(LogicalKeyboardKey.keyC, control: true): () =>
            _sendRaw(<int>[0x03]),
        const SingleActivator(LogicalKeyboardKey.keyD, control: true): () =>
            _sendRaw(<int>[0x04]),
        const SingleActivator(LogicalKeyboardKey.keyV, control: true): _paste,
        const SingleActivator(LogicalKeyboardKey.f5): _refreshPorts,
      },
      child: HostPanel(
        index: 'T1',
        title: '串口终端',
        latin: 'USB CDC TERMINAL · ANSI / VT100',
        trailing: HostChip(
          label: _status,
          color: _connected ? p.stNormal : (_connecting ? p.stWarn : p.fgDim),
          filled: true,
        ),
        footer: const HostPanelFoot(
          left: 'CTRL+C 中断 · CTRL+D EOF · CTRL+L 清屏 · CTRL+V 粘贴 · F5 刷新',
          right: 'RAW BYTES · UTF-8 / ANSI',
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(9, 7, 9, 7),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    flex: 5,
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        isExpanded: true,
                        value: _port,
                        hint: Text(
                          '选择串口设备',
                          style: t.label.copyWith(fontSize: 9, color: p.fgMute),
                        ),
                        dropdownColor: p.bgPanel,
                        style: t.dense.copyWith(
                          fontSize: 10,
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
                  const SizedBox(width: 6),
                  SizedBox(
                    width: 108,
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<int>(
                        isExpanded: true,
                        value: _baud,
                        dropdownColor: p.bgPanel,
                        style: t.dense.copyWith(
                          fontSize: 10,
                          color: p.fgStrong,
                        ),
                        items: const <DropdownMenuItem<int>>[
                          DropdownMenuItem(value: 9600, child: Text('9600')),
                          DropdownMenuItem(value: 19200, child: Text('19200')),
                          DropdownMenuItem(value: 38400, child: Text('38400')),
                          DropdownMenuItem(value: 57600, child: Text('57600')),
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
                  const SizedBox(width: 6),
                  GuiButton(label: '刷新', onPressed: _refreshPorts),
                  const SizedBox(width: 6),
                  GuiButton(
                    label: _connected ? '断开' : '连接',
                    variant: _connected
                        ? GuiButtonVariant.danger
                        : GuiButtonVariant.primary,
                    onPressed: _connecting ? null : _connectOrClose,
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Expanded(
                child: Container(
                  padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
                  decoration: BoxDecoration(
                    color: const Color(0xFF071012),
                    border: Border.all(color: p.lineDim),
                  ),
                  child: SingleChildScrollView(
                    controller: _scroll,
                    child: SelectableText.rich(
                      TextSpan(
                        children: <InlineSpan>[
                          for (final span in _term.spans)
                            TextSpan(
                              text: span.text,
                              style: TextStyle(
                                color: span.style.fg ?? const Color(0xFFB8F4F8),
                                backgroundColor: span.style.bg,
                                fontWeight: span.style.bold
                                    ? FontWeight.w700
                                    : FontWeight.w400,
                              ),
                            ),
                        ],
                      ),
                      style: TextStyle(
                        fontFamily: GuiTypeScale.denseFamily,
                        fontSize: 11,
                        height: 1.35,
                        color: p.fgStrong,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Row(
                children: <Widget>[
                  Text(
                    'HPM53M1@G6618:/\$',
                    style: t.dense.copyWith(fontSize: 10, color: p.stNormal),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: TextField(
                      controller: _input,
                      enabled: _connected,
                      onSubmitted: _sendLine,
                      style: t.dense.copyWith(fontSize: 10, color: p.fgStrong),
                      decoration: const InputDecoration(
                        border: InputBorder.none,
                        isDense: true,
                        hintText: '输入终端命令，Enter 发送',
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  _TermButton(
                    label: 'Ctrl+C',
                    onTap: () => _sendRaw(<int>[0x03]),
                  ),
                  _TermButton(
                    label: 'Ctrl+D',
                    onTap: () => _sendRaw(<int>[0x04]),
                  ),
                  _TermButton(label: '清屏', onTap: _clear),
                  _TermButton(label: '复制', onTap: _copyAll),
                ],
              ),
            ],
          ),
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
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
        decoration: BoxDecoration(border: Border.all(color: p.lineDim)),
        child: Text(
          label,
          style: t.label.copyWith(fontSize: 6, color: p.fgDim),
        ),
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
    'DFU 工具链：内置 nusb DFU 1.1 · 目标 VID:PID = 34B7:6619',
    '写入前请确认 FOC OFF；失败不会影响当前活动槽。',
  ];
  bool _busy = false;
  String _status = 'IDLE · 等待操作';
  String? _serial;
  bool _pathAutoSelected = false;

  @override
  void initState() {
    super.initState();
    _refreshDfu();
    Future<void>.delayed(const Duration(milliseconds: 1800), () {
      if (mounted) _refreshDfu();
    });
  }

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

  Future<void> _refreshDfu() async {
    await widget.state.refreshDfuDevices();
    await widget.state.refreshBootInfo();
    if (!mounted) return;
    setState(() {
      if (_serial == null && widget.state.dfuDevices.isNotEmpty) {
        _serial = widget.state.dfuDevices.first.serial;
      }
      final info = widget.state.bootInfo;
      if (!_pathAutoSelected && info != null) {
        _path.text = info.activeSlot == 1
            ? 'build/output/ota/slot_active.bin'
            : 'build/output/ota/slot_backup.bin';
        _pathAutoSelected = true;
      }
      _status = widget.state.dfuDevices.isEmpty
          ? 'NO DFU DEVICE'
          : 'FOUND ${widget.state.dfuDevices.length} DEVICE(S)';
    });
    _append(
      widget.state.dfuDevices.isEmpty
          ? '[ .. ] waiting for 34B7:6619'
          : '[OK] ${widget.state.dfuDevices.length} DFU device(s) enumerated',
    );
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
      Future<void>.delayed(const Duration(milliseconds: 1200), _refreshDfu);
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
    setState(() {
      _busy = true;
      _status = 'FLASHING';
    });
    _append('\$ native-dfu flash ${_path.text.trim()}');
    final result = await widget.state.flashDfu(
      _serial ?? '',
      _path.text.trim(),
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _status = result == null ? 'FAILED' : 'DONE · ${result.toUpperCase()}';
    });
    _append(
      result == null ? '[ERR] ${widget.state.lastError}' : '[OK] $result',
    );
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
            : (_status.startsWith('DONE') ? p.stNormal : p.fgDim),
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
                              _bootSlotText(
                                widget.state.bootInfo?.activeSlot,
                                'ACTIVE',
                              ),
                              style: t.dense.copyWith(
                                fontSize: 10,
                                color: p.fg,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Text(
                              _bootSlotText(
                                widget.state.bootInfo?.targetSlot,
                                'TARGET',
                              ),
                              style: t.dense.copyWith(
                                fontSize: 10,
                                color: p.valueMagenta,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Text(
                              widget.state.bootInfo == null
                                  ? 'FW —'
                                  : 'FW v${widget.state.bootInfo!.version}',
                              style: t.dense.copyWith(
                                fontSize: 10,
                                color: p.fgDim,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 5),
                        DropdownButtonHideUnderline(
                          child: DropdownButton<String>(
                            isExpanded: true,
                            value: _serial,
                            hint: Text(
                              widget.state.loadingDfuDevices
                                  ? '正在扫描 DFU…'
                                  : '未发现 34B7:6619 DFU 设备',
                              style: t.label.copyWith(
                                fontSize: 8,
                                color: p.fgMute,
                              ),
                            ),
                            dropdownColor: p.bgPanel,
                            style: t.dense.copyWith(
                              fontSize: 9,
                              color: p.fgStrong,
                            ),
                            items: <DropdownMenuItem<String>>[
                              for (final d in widget.state.dfuDevices)
                                DropdownMenuItem<String>(
                                  value: d.serial,
                                  child: Text(
                                    '${d.product} · ${d.serial.isEmpty ? 'NO SERIAL' : d.serial}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                            onChanged: _busy
                                ? null
                                : (v) => setState(() => _serial = v),
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          '设备进入 DFU 后由内置 DFU 后端按 VID:PID 识别；串口 COM 号不参与目标定位。',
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
                          onPressed: _busy ? null : _refreshDfu,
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
                    '本页内置 nusb DFU 实现，不依赖系统 dfu-util。',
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

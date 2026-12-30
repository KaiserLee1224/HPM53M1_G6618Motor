import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../state/app_state.dart';
import '../../theme/gui_palette.dart';
import '../toast_overlay.dart';
import '../../theme/gui_type.dart';

/// 总览与整定共用同一条 USB 设备清错路径，独立于标定记录的擦除。
class HostFaultClearButton extends StatelessWidget {
  const HostFaultClearButton({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final color = GuiPalette.of(context);
    return Tooltip(
      message: state.canClearFaults ? '清除故障锁存并回读，不会启动电机' : '需在线、已停机且存在故障',
      child: TextButton(
        style: TextButton.styleFrom(
          foregroundColor: color.stFault,
          disabledForegroundColor: color.fgMute,
          padding: const EdgeInsets.symmetric(horizontal: 5),
          minimumSize: const Size(44, 24),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          side: BorderSide(
            color: state.canClearFaults ? color.stFault : color.lineDim,
          ),
          textStyle: GuiTypeScale.of(context).body.copyWith(fontSize: 11),
        ),
        onPressed: !state.canClearFaults
            ? null
            : () async {
                final session = state.sessionStart;
                final ok = await state.clearFaultsAndVerify();
                if (!context.mounted || session != state.sessionStart) return;
                showGuiToast(
                  context,
                  ok ? '故障已清除，回读为 0' : '清错未确认：${state.lastError}',
                  tone: ok ? ToastTone.success : ToastTone.warn,
                );
              },
        child: Text(state.clearingFaults ? '回读中' : '清错'),
      ),
    );
  }
}

/// Full-window panel vocabulary for the rewritten host tool.
class HostPanel extends StatelessWidget {
  const HostPanel({
    super.key,
    required this.index,
    required this.title,
    required this.latin,
    required this.child,
    this.trailing,
    this.footer,
    this.expand = true,
    this.accent,
  });

  final String index;
  final String title;
  final String latin;
  final Widget child;
  final Widget? trailing;
  final Widget? footer;
  final bool expand;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final p = GuiPalette.of(context);
    final t = GuiTypeScale.of(context);
    final a = accent ?? p.accent;
    final body = Expanded(child: child);
    return Container(
      decoration: BoxDecoration(
        color: p.bgPanel,
        border: Border(
          top: BorderSide(color: p.isLight ? p.line : a, width: 1.4),
          left: BorderSide(color: p.line),
          right: BorderSide(color: p.line),
          bottom: BorderSide(color: p.line),
        ),
      ),
      child: Column(
        mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Container(
            height: 36,
            foregroundDecoration: _HeaderRule(p, index == 'A1'),
            padding: const EdgeInsets.fromLTRB(8, 0, 10, 0),
            decoration: BoxDecoration(
              color: p.isLight ? p.bgPanel : p.bgRaise,
              border: Border(bottom: BorderSide(color: p.line)),
            ),
            child: Row(
              children: <Widget>[
                Container(
                  width: 25,
                  height: 22,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: p.isLight ? p.fgStrong : p.bgBase,
                    border: Border.all(color: p.isLight ? p.fgStrong : a),
                  ),
                  child: Text(
                    index,
                    style: t.dense.copyWith(
                      fontSize: 13,
                      color: p.isLight ? p.bgPanel : a,
                      letterSpacing: 0.4,
                    ),
                  ),
                ),
                const SizedBox(width: 9),
                Text(title, style: t.hostHeading.copyWith(fontSize: 15)),
                const SizedBox(width: 9),
                if (trailing != null) ...<Widget>[
                  trailing!,
                  const SizedBox(width: 9),
                ],
                Expanded(
                  child: Text(
                    latin.toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.label.copyWith(
                      fontSize: 12,
                      color: p.fgDim,
                      letterSpacing: 1.2,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (expand) body else child,
          if (footer != null)
            Container(
              height: 26,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: p.lineDim)),
                color: p.bgBase.withValues(alpha: 0.25),
              ),
              child: Row(children: <Widget>[Expanded(child: footer!)]),
            ),
        ],
      ),
    );
  }
}

/// Painted over the margin only: no extra padding or pointer targets.
class _HeaderRule extends Decoration {
  const _HeaderRule(this.palette, this.lead);
  final GuiPalette palette;
  final bool lead;

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) =>
      _RulePainter(palette, lead);
}

class _RulePainter extends BoxPainter {
  _RulePainter(this.palette, this.lead);
  final GuiPalette palette;
  final bool lead;

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    final width = configuration.size!.width;
    canvas.save();
    canvas.translate(offset.dx, offset.dy);
    final paint = Paint()..color = palette.accent;
    if (palette.isLight) {
      canvas.drawPath(
        Path()
          ..moveTo(34, 29)
          ..lineTo(40, 7)
          ..lineTo(35, 7)
          ..lineTo(29, 29)
          ..close(),
        paint,
      );
    } else if (lead) {
      for (var x = 4.0; x < width - 12; x += 12) {
        for (final y in [3.0, 32.0]) {
          canvas.drawLine(
            Offset(x, y),
            Offset(x + 8, y),
            paint..strokeWidth = 1.3,
          );
        }
      }
    }
    canvas.restore();
  }
}

class HostPanelFoot extends StatelessWidget {
  const HostPanelFoot({super.key, required this.left, this.right});

  final String left;
  final String? right;

  @override
  Widget build(BuildContext context) {
    final p = GuiPalette.of(context);
    final t = GuiTypeScale.of(context);
    return Row(
      children: <Widget>[
        Expanded(
          child: Text(
            left.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.label.copyWith(fontSize: 11, color: p.fgMute),
          ),
        ),
        const SizedBox(width: 6),
        if (right != null)
          Text(
            right!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.label.copyWith(fontSize: 12, color: p.fgDim),
          ),
      ],
    );
  }
}

class HostChip extends StatelessWidget {
  const HostChip({
    super.key,
    required this.label,
    this.color,
    this.filled = false,
    this.icon,
  });

  final String label;
  final Color? color;
  final bool filled;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final p = GuiPalette.of(context);
    final t = GuiTypeScale.of(context);
    final c = color ?? p.accent;
    return Container(
      height: 24,
      padding: const EdgeInsets.symmetric(horizontal: 7),
      decoration: BoxDecoration(
        color: filled ? c.withValues(alpha: 0.16) : Colors.transparent,
        border: Border.all(color: c.withValues(alpha: 0.60)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (icon != null) ...<Widget>[
            Icon(icon, size: 10, color: c),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: t.caption.copyWith(
              fontSize: 10,
              color: c,
              letterSpacing: 0.8,
            ),
          ),
        ],
      ),
    );
  }
}

class HostMeterBar extends StatelessWidget {
  const HostMeterBar({
    super.key,
    required this.value,
    required this.color,
    this.segments = 16,
    this.height = 6,
  });

  final double value;
  final Color color;
  final int segments;
  final double height;

  @override
  Widget build(BuildContext context) {
    final p = GuiPalette.of(context);
    final lit = (value.clamp(0.0, 1.0) * segments).round();
    return SizedBox(
      height: height,
      child: Row(
        children: <Widget>[
          for (var i = 0; i < segments; i++) ...<Widget>[
            Expanded(
              child: Container(
                color: i < lit ? color : p.lineDim.withValues(alpha: 0.68),
              ),
            ),
            if (i != segments - 1) const SizedBox(width: 2),
          ],
        ],
      ),
    );
  }
}

class HostMetricCard extends StatelessWidget {
  const HostMetricCard({
    super.key,
    required this.label,
    required this.latin,
    required this.value,
    required this.unit,
    required this.color,
    this.meter,
  });

  final String label;
  final String latin;
  final String value;
  final String unit;
  final Color color;
  final double? meter;

  @override
  Widget build(BuildContext context) {
    final p = GuiPalette.of(context);
    final t = GuiTypeScale.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
      decoration: BoxDecoration(
        border: Border.all(color: p.line.withValues(alpha: 0.85)),
        color: p.isLight ? p.bgPanel : p.bgBase,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(width: 2, height: 13, color: color),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.label.copyWith(fontSize: 12, color: p.fgDim),
                ),
              ),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    latin.toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.label.copyWith(fontSize: 10, color: p.fgMute),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Flexible(
                child: Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.data.copyWith(
                    fontSize: 28,
                    height: 0.82,
                    color: color,
                    shadows: p.isLight
                        ? null
                        : <Shadow>[
                            Shadow(
                              color: color.withValues(alpha: 0.26),
                              blurRadius: 9,
                            ),
                          ],
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: Text(
                  unit,
                  style: t.label.copyWith(fontSize: 11, color: p.fgDim),
                ),
              ),
            ],
          ),
          if (meter != null) ...<Widget>[
            const SizedBox(height: 6),
            HostMeterBar(value: meter!, color: color, height: 4),
          ],
        ],
      ),
    );
  }
}

class HostDualTempCard extends StatelessWidget {
  const HostDualTempCard({
    super.key,
    required this.motor,
    required this.drive,
    required this.motorMeter,
    required this.driveMeter,
  });

  final String motor;
  final String drive;
  final double motorMeter;
  final double driveMeter;

  @override
  Widget build(BuildContext context) {
    final p = GuiPalette.of(context);
    final t = GuiTypeScale.of(context);
    Widget line(String label, String value, Color color, double meter) => Row(
      children: <Widget>[
        SizedBox(
          width: 28,
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.caption.copyWith(fontSize: 10, color: p.fgDim),
          ),
        ),
        Expanded(
          child: HostMeterBar(value: meter, color: color, height: 4),
        ),
        const SizedBox(width: 5),
        SizedBox(
          width: 42,
          child: Text(
            value,
            textAlign: TextAlign.right,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.data.copyWith(fontSize: 17, height: 0.9, color: color),
          ),
        ),
      ],
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
      decoration: BoxDecoration(
        border: Border.all(color: p.line.withValues(alpha: 0.85)),
        color: p.isLight ? p.bgPanel : p.bgBase,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(width: 2, height: 13, color: p.valueOrange),
              const SizedBox(width: 5),
              Text('温度', style: t.label.copyWith(fontSize: 12, color: p.fgDim)),
              const Spacer(),
              Text(
                'NTC ×2',
                style: t.label.copyWith(fontSize: 10, color: p.fgMute),
              ),
            ],
          ),
          const SizedBox(height: 5),
          line('电机', motor, p.valueOrange, motorMeter),
          const SizedBox(height: 3),
          line('驱动', drive, p.valueRed, driveMeter),
        ],
      ),
    );
  }
}

class HostLogEntry {
  const HostLogEntry(this.time, this.kind, this.message);

  final String time;
  final String kind;
  final String message;
}

class HostLogList extends StatelessWidget {
  const HostLogList({super.key, required this.entries, this.maxVisible = 5});

  final List<HostLogEntry> entries;
  final int maxVisible;

  @override
  Widget build(BuildContext context) {
    final p = GuiPalette.of(context);
    final t = GuiTypeScale.of(context);
    final visible = entries.reversed.take(maxVisible).toList();
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(9, 6, 9, 6),
      itemCount: visible.length,
      separatorBuilder: (_, _) =>
          Divider(height: 1, color: p.lineDim.withValues(alpha: 0.55)),
      itemBuilder: (context, index) {
        final e = visible[index];
        final color = switch (e.kind) {
          'RUN' => p.stWarn,
          'OK' => p.stNormal,
          'ERR' => p.stFault,
          'MODE' => p.valueMagenta,
          'INIT' => p.accent,
          _ => p.valueGreen,
        };
        return Row(
          children: <Widget>[
            SizedBox(
              width: 54,
              child: Text(
                e.time,
                style: t.dense.copyWith(fontSize: 11, color: p.fgMute),
              ),
            ),
            SizedBox(
              width: 35,
              child: Text(
                e.kind,
                style: t.label.copyWith(
                  fontSize: 11,
                  color: color,
                  letterSpacing: 0.7,
                ),
              ),
            ),
            Expanded(
              child: Text(
                e.message,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.body.copyWith(fontSize: 12, color: p.fgDim),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// A full-circle encoder gauge. Needle is visual-angle cumulative, while the
/// digital readout always shows the actual encoder angle.
class HostEncoderGauge extends StatefulWidget {
  const HostEncoderGauge({
    super.key,
    required this.title,
    required this.latin,
    this.hasAngle = true,
    this.hasSpeed = true,
    required this.angleDeg,
    required this.rpm,
    required this.maxRpm,
    required this.color,
    required this.rangeLabel,
    required this.direction,
    this.scaleLabel,
  });

  final String title;
  final String latin;
  final bool hasAngle;
  final bool hasSpeed;
  final double angleDeg;
  final double rpm;
  final double maxRpm;
  final Color color;
  final String rangeLabel;
  final String direction;
  final String? scaleLabel;

  @override
  State<HostEncoderGauge> createState() => _HostEncoderGaugeState();
}

class _HostEncoderGaugeState extends State<HostEncoderGauge>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  // Repaint only the dial on a ticker frame, not the telemetry text or layout.
  late final ValueNotifier<double> _visual;
  Duration? _lastTick;

  @override
  void initState() {
    super.initState();
    _visual = ValueNotifier(widget.angleDeg);
    _ticker = createTicker(_onTick)..start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _visual.dispose();
    super.dispose();
  }

  double _shortestDelta(double deg) {
    var d = (deg + 540.0) % 360.0;
    if (d < 0) d += 360.0;
    return d - 180.0;
  }

  void _onTick(Duration elapsed) {
    final previous = _lastTick;
    _lastTick = elapsed;
    if (previous == null) return;
    final dt = (elapsed - previous).inMicroseconds / 1000000.0;
    if (dt <= 0) return;
    final speed = widget.rpm;
    var visual = _visual.value;
    if (speed.abs() > 0.02) {
      // The needle is intentionally capped visually for very high rotor RPM;
      // the numeric readout still shows the true encoder/axis value.
      final visualRpm = speed.sign * math.min(speed.abs(), 120.0);
      visual += visualRpm * 6.0 * dt.clamp(0.001, 0.05);
      // Correct accumulated phase error without snapping at 10 Hz telemetry.
      if (speed.abs() <= 120.0) {
        visual +=
            _shortestDelta(widget.angleDeg - visual) *
            (1.0 - math.exp(-dt / 0.18));
      }
    } else {
      visual +=
          _shortestDelta(widget.angleDeg - visual) *
          (1.0 - math.exp(-dt / 0.075));
    }
    visual = ((visual % 360.0) + 360.0) % 360.0;
    if (_shortestDelta(visual - _visual.value).abs() < 0.004) return;
    _visual.value = visual;
  }

  @override
  Widget build(BuildContext context) {
    final p = GuiPalette.of(context);
    final t = GuiTypeScale.of(context);
    final angle = ((widget.angleDeg % 360.0) + 360.0) % 360.0;
    return Column(
      children: <Widget>[
        Row(
          children: <Widget>[
            Text(
              widget.latin.toUpperCase(),
              style: t.label.copyWith(fontSize: 10, color: p.fgMute),
            ),
            const SizedBox(width: 5),
            Text(
              widget.title,
              style: t.body.copyWith(fontSize: 12, color: p.fgDim),
            ),
            const Spacer(),
            Text(
              widget.rangeLabel,
              style: t.label.copyWith(fontSize: 10, color: p.fgMute),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Expanded(
          child: LayoutBuilder(
            builder: (context, c) {
              final side = math.min(c.maxWidth, c.maxHeight);
              return Center(
                child: SizedBox(
                  width: side,
                  height: side,
                  child: Stack(
                    alignment: Alignment.center,
                    children: <Widget>[
                      Positioned.fill(
                        child: RepaintBoundary(
                          child: CustomPaint(
                            painter: EncoderGaugePainter(
                              hasAngle: widget.hasAngle,
                              visualAngle: _visual,
                              color: widget.color,
                              palette: p,
                            ),
                          ),
                        ),
                      ),
                      SizedBox(
                        // Keep both lines inside the inner arc on the shorter output dial.
                        width: EncoderGaugePainter.radiusFor(side) * 0.85,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    widget.hasAngle
                                        ? angle.toStringAsFixed(1)
                                        : '—',
                                    style: t.data.copyWith(
                                      fontSize: side * 0.15,
                                      height: 0.95,
                                      letterSpacing: 0,
                                      color: widget.hasAngle
                                          ? p.fgStrong
                                          : p.fgMute,
                                    ),
                                  ),
                                  Text(
                                    '°',
                                    style: t.label.copyWith(
                                      fontSize: side * 0.09,
                                      height: 1,
                                      color: widget.color,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Container(
                              height: 1,
                              width: side * 0.27,
                              margin: const EdgeInsets.symmetric(vertical: 2),
                              color: widget.color.withValues(alpha: 0.48),
                            ),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.baseline,
                                textBaseline: TextBaseline.alphabetic,
                                children: [
                                  Text(
                                    !widget.hasSpeed
                                        ? '—'
                                        : widget.rpm.abs().toStringAsFixed(
                                            widget.maxRpm > 1000 ? 0 : 1,
                                          ),
                                    style: t.data.copyWith(
                                      fontSize: side * 0.096,
                                      height: 1,
                                      letterSpacing: 0,
                                      color: widget.hasSpeed
                                          ? widget.color
                                          : p.fgMute,
                                    ),
                                  ),
                                  const SizedBox(width: 3),
                                  Text(
                                    'RPM',
                                    style: t.label.copyWith(
                                      fontSize: (side * 0.06).clamp(10.0, 13.0),
                                      height: 1,
                                      color: p.fgDim,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      for (final (alignment, label) in const [
                        (Alignment.topCenter, '0°'),
                        (Alignment.centerRight, '90°'),
                        (Alignment.bottomCenter, '180°'),
                        (Alignment.centerLeft, '270°'),
                      ])
                        Align(
                          alignment: alignment,
                          child: Text(
                            label,
                            style: t.label.copyWith(
                              fontSize: (side * 0.06).clamp(10.0, 13.0),
                              letterSpacing: 0,
                              height: 1,
                              color: p.fgDim,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 3),
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                widget.direction,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.label.copyWith(fontSize: 11, color: p.fgDim),
              ),
            ),
            if (widget.scaleLabel != null)
              Text(
                widget.scaleLabel!,
                style: t.label.copyWith(fontSize: 10, color: widget.color),
              ),
          ],
        ),
      ],
    );
  }
}

class EncoderGaugePainter extends CustomPainter {
  EncoderGaugePainter({
    required this.hasAngle,
    required this.visualAngle,
    required this.color,
    required this.palette,
  }) : super(repaint: visualAngle);

  final bool hasAngle;
  final ValueNotifier<double> visualAngle;
  final Color color;
  final GuiPalette palette;

  // Each cell spans 5 degrees, clockwise from 12 o'clock. The pointer itself
  // is continuous: never quantize it to the VFD cell index.
  static const _cells = 72;
  static const _step = 2 * math.pi / _cells;
  static final _axes = List.generate(
    _cells,
    (i) => Offset(math.sin(i * _step), -math.cos(i * _step)),
  );

  // Leave space for the longest bearing (270°) even under the needle tip.
  static double radiusFor(double side) =>
      math.max(0.0, side / 2 - (side * 0.10).clamp(18.0, 23.0));

  @override
  void paint(Canvas canvas, Size size) {
    final r = radiusFor(size.shortestSide);
    if (r < 20) return;
    final night = !palette.isLight;
    final ink = night ? color : palette.fgStrong;
    final center = size.center(Offset.zero);
    final sweep = hasAngle ? (visualAngle.value % 360) * math.pi / 180 : 0.0;
    final stroke = Paint()..style = PaintingStyle.stroke;
    void ring(double radius, double width, Color tint) {
      stroke
        ..color = tint
        ..strokeWidth = width;
      canvas.drawCircle(center, radius, stroke);
    }

    // Recessed face and a narrow, broken index around the digital window.
    canvas.drawCircle(
      center,
      r,
      Paint()..color = night ? palette.bgBase : palette.bgPanel,
    );
    ring(r, 1, ink.withValues(alpha: 0.72));
    ring(r * 0.81, 0.8, ink.withValues(alpha: 0.48));
    final hub = Rect.fromCircle(center: center, radius: r * 0.56);
    stroke
      ..color = ink.withValues(alpha: 0.54)
      ..strokeWidth = 1;
    for (var i = 0; i < 4; i++) {
      canvas.drawArc(
        hub,
        i * math.pi / 2 + 0.1,
        math.pi / 2 - 0.2,
        false,
        stroke,
      );
    }

    // A single phosphor halo for the whole lit arc, never a blur per cell.
    final band = Rect.fromCircle(center: center, radius: r * 0.895);
    if (night && sweep > 0) {
      stroke
        ..color = color.withValues(alpha: 0.36)
        ..strokeWidth = r * 0.14
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * 0.065);
      canvas.drawArc(band, -math.pi / 2, sweep, false, stroke);
      stroke.maskFilter = null;
    }
    final off = ink.withValues(alpha: night ? 0.22 : 0.13);
    final minor = ink.withValues(alpha: 0.62);
    final major = night ? palette.fgStrong : ink;
    for (var i = 0; i < _cells; i++) {
      final lit = (i + 0.5) * _step <= sweep;
      stroke
        ..color = lit ? color : off
        ..strokeWidth = r * 0.107;
      canvas.drawArc(
        band,
        i * _step - math.pi / 2 + _step * 0.12,
        _step * 0.76,
        false,
        stroke,
      );
      final axis = _axes[i];
      final cardinal = i % 18 == 0;
      final index = i % 6 == 0;
      stroke
        ..color = cardinal
            ? major
            : index
            ? ink
            : minor
        ..strokeWidth = cardinal
            ? 2.6
            : index
            ? 1.8
            : 0.85;
      canvas.drawLine(
        center +
            axis *
                (r *
                    (cardinal
                        ? 0.61
                        : index
                        ? 0.66
                        : 0.735)),
        center + axis * (r * 0.79),
        stroke,
      );
    }
    if (!hasAngle) return;

    // A bright lance floats between the readout and the outer index.
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(sweep);
    final blade = Path()
      ..moveTo(0, -r * 1.015)
      ..lineTo(r * 0.048, -r * 0.62)
      ..lineTo(0, -r * 0.54)
      ..lineTo(-r * 0.048, -r * 0.62)
      ..close();
    stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 2.2
      ..color = palette.bgBase;
    canvas.drawPath(blade, stroke);
    canvas.drawPath(
      blade,
      Paint()..color = night ? palette.valueOrange : palette.accent,
    );
    if (night) {
      stroke
        ..color = const Color(0xFFFFF3BF)
        ..strokeWidth = 1.35;
      canvas.drawLine(Offset(0, -r * 0.62), Offset(0, -r), stroke);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant EncoderGaugePainter old) =>
      old.hasAngle != hasAngle ||
      old.visualAngle != visualAngle ||
      old.color != color ||
      old.palette != palette;
}

class HostSparkline extends StatelessWidget {
  const HostSparkline({
    super.key,
    required this.series,
    required this.colors,
    this.labels = const <String>['CH1', 'CH2', 'CH3'],
    this.values = const <String>['—', '—', '—'],
  });

  final List<List<double>> series;
  final List<Color> colors;
  final List<String> labels;
  final List<String> values;

  @override
  Widget build(BuildContext context) {
    final p = GuiPalette.of(context);
    final t = GuiTypeScale.of(context);
    return Column(
      children: <Widget>[
        Expanded(
          child: Container(
            decoration: BoxDecoration(
              border: Border.all(color: p.lineDim.withValues(alpha: 0.75)),
              color: p.bgBase.withValues(alpha: 0.20),
            ),
            child: CustomPaint(
              painter: _SparklinePainter(
                series: series,
                colors: colors,
                palette: p,
              ),
            ),
          ),
        ),
        const SizedBox(height: 5),
        Row(
          children: <Widget>[
            for (var i = 0; i < labels.length; i++)
              Expanded(
                child: Row(
                  children: <Widget>[
                    Container(width: 10, height: 1.5, color: colors[i]),
                    const SizedBox(width: 4),
                    Text(
                      labels[i],
                      style: t.caption.copyWith(fontSize: 10, color: p.fgMute),
                    ),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        values[i],
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.dense.copyWith(fontSize: 9, color: colors[i]),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _SparklinePainter extends CustomPainter {
  _SparklinePainter({
    required this.series,
    required this.colors,
    required this.palette,
  });

  final List<List<double>> series;
  final List<Color> colors;
  final GuiPalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()
      ..color = palette.lineDim.withValues(alpha: 0.62)
      ..strokeWidth = 0.7;
    for (var i = 1; i < 8; i++) {
      final x = size.width * i / 8;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), grid);
    }
    for (var i = 1; i < 4; i++) {
      final y = size.height * i / 4;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    for (var c = 0; c < series.length; c++) {
      final data = series[c];
      if (data.isEmpty) continue;
      final paint = Paint()
        ..color = colors[c]
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2;
      final path = Path();
      for (var i = 0; i < data.length; i++) {
        final x = size.width * i / math.max(1, data.length - 1);
        final y = size.height / 2 - data[i] * size.height * 0.28;
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _SparklinePainter old) =>
      old.series != series || old.colors != colors || old.palette != palette;
}

class BrandEmblem extends StatelessWidget {
  const BrandEmblem({super.key, this.size = 52});

  final double size;

  @override
  Widget build(BuildContext context) {
    final p = GuiPalette.of(context);
    return CustomPaint(
      size: Size.square(size),
      painter: BrandEmblemPainter(palette: p),
    );
  }
}

class BrandEmblemPainter extends CustomPainter {
  BrandEmblemPainter({required this.palette});

  final GuiPalette palette;

  // Same 430-unit geometry and paint order as Gui/ref/screenshots/队徽.svg.
  static final _leg = Path()
    ..moveTo(92.5, 216)
    ..lineTo(125, 272.5)
    ..lineTo(92.5, 328.5)
    ..quadraticBezierTo(91, 331, 87.5, 331)
    ..lineTo(33, 331)
    ..quadraticBezierTo(27, 331, 30, 325.5)
    ..close();
  static final _red = Path()
    ..moveTo(161.5, 331.5)
    ..lineTo(282.5, 122)
    ..lineTo(387.5, 122)
    ..lineTo(214, 423)
    ..close();
  static final _silver = Path()
    ..moveTo(40.5, 122)
    ..lineTo(147, 122)
    ..lineTo(214, 240.5)
    ..lineTo(161.5, 331.5)
    ..close();
  static final _crest = Path()
    ..moveTo(147, 122)
    ..lineTo(210.5, 12)
    ..quadraticBezierTo(214, 6, 217.5, 12)
    ..lineTo(397.5, 325)
    ..quadraticBezierTo(400.5, 331, 394, 331)
    ..lineTo(267, 331)
    ..lineTo(234.5, 274.5)
    ..lineTo(290.5, 274.5)
    ..quadraticBezierTo(301.5, 274.5, 296, 264.5)
    ..lineTo(220.5, 131)
    ..quadraticBezierTo(214, 121, 207.5, 131)
    ..lineTo(179.5, 179.5)
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final scale = size.shortestSide / 430;
    final dark = !palette.isLight;
    const charcoal = Color(0xff303030);
    final fill = Paint()..color = const Color(0xffffffff);
    final outline = Paint()
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..color = dark ? const Color(0xffc6d0ce) : charcoal
      ..strokeWidth = math.max(3.0, 0.9 / scale);
    canvas.save();
    canvas.translate(
      (size.width - size.shortestSide) / 2,
      (size.height - size.shortestSide) / 2,
    );
    canvas.scale(scale);

    // Satellites interrupt the orbit. Keep a visible keyline at caption size.
    canvas.drawCircle(const Offset(214, 221), 177, outline);
    outline.strokeWidth = math.max(4.0, 1.05 / scale);
    fill.color = dark ? palette.bgPanel : Colors.white;
    for (final (center, radius) in const [
      (Offset(309.5, 72), 20.0),
      (Offset(39, 198), 14.0),
    ]) {
      canvas.drawCircle(center, radius, fill);
      canvas.drawCircle(center, radius, outline);
    }

    outline.color = dark ? palette.bgPanel : charcoal;
    canvas.drawPath(_leg, fill..color = Colors.white);
    canvas.drawPath(_leg, outline);
    canvas.drawPath(
      _red,
      fill..color = dark ? const Color(0xffde333d) : const Color(0xffad2025),
    );
    canvas.drawPath(_silver, fill..color = const Color(0xffd9dade));
    canvas.drawPath(_crest, fill..color = Colors.white);
    canvas.drawPath(_crest, outline);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant BrandEmblemPainter old) =>
      old.palette != palette;
}

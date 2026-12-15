import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../theme/gui_palette.dart';
import '../../theme/gui_type.dart';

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
  double _visual = 0;
  Duration? _lastTick;

  @override
  void initState() {
    super.initState();
    _visual = widget.angleDeg;
    _ticker = createTicker(_onTick)..start();
  }

  @override
  void dispose() {
    _ticker.dispose();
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
    var visual = _visual;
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
    if (_shortestDelta(visual - _visual).abs() < 0.004) return;
    if (mounted) setState(() => _visual = visual);
  }

  @override
  Widget build(BuildContext context) {
    final p = GuiPalette.of(context);
    final t = GuiTypeScale.of(context);
    final angle = ((widget.angleDeg % 360.0) + 360.0) % 360.0;
    final visual = _visual;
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
                        child: CustomPaint(
                          painter: EncoderGaugePainter(
                            hasAngle: widget.hasAngle,
                            angle: angle,
                            visualAngle: visual,
                            color: widget.color,
                            palette: p,
                          ),
                        ),
                      ),
                      Container(
                        width: side * 0.51,
                        padding: const EdgeInsets.fromLTRB(4, 3, 4, 2),
                        decoration: BoxDecoration(
                          color: p.bgPanel,
                          border: Border.all(color: widget.color),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                widget.hasAngle
                                    ? angle.toStringAsFixed(1)
                                    : '—',
                                maxLines: 1,
                                style: t.data.copyWith(
                                  fontSize: side * 0.137,
                                  height: 0.82,
                                  color: p.fgStrong,
                                ),
                              ),
                            ),
                            Text(
                              '°',
                              style: t.label.copyWith(
                                fontSize: 10,
                                color: widget.color,
                              ),
                            ),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                !widget.hasSpeed
                                    ? '—'
                                    : widget.rpm.abs().toStringAsFixed(
                                        widget.maxRpm > 1000 ? 0 : 1,
                                      ),
                                maxLines: 1,
                                style: t.data.copyWith(
                                  fontSize: side * 0.094,
                                  height: 0.9,
                                  color: widget.color,
                                ),
                              ),
                            ),
                            Text(
                              'RPM',
                              style: t.label.copyWith(
                                fontSize: 10,
                                color: p.fgDim,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Positioned(
                        top: 0,
                        child: Text(
                          '0°',
                          style: t.label.copyWith(
                            fontSize: 10,
                            letterSpacing: 0,
                            height: 1,
                            color: p.fgMute,
                          ),
                        ),
                      ),
                      Positioned(
                        bottom: 0,
                        child: Text(
                          '180°',
                          style: t.label.copyWith(
                            fontSize: 10,
                            letterSpacing: 0,
                            height: 1,
                            color: p.fgMute,
                          ),
                        ),
                      ),
                      Positioned(
                        right: 0,
                        child: Text(
                          '90°',
                          style: t.label.copyWith(
                            fontSize: 10,
                            letterSpacing: 0,
                            height: 1,
                            color: p.fgMute,
                          ),
                        ),
                      ),
                      Positioned(
                        left: 0,
                        child: Text(
                          '270°',
                          style: t.label.copyWith(
                            fontSize: 10,
                            letterSpacing: 0,
                            height: 1,
                            color: p.fgMute,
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
    required this.angle,
    this.hasAngle = true,
    required this.visualAngle,
    required this.color,
    required this.palette,
  });

  final double angle;
  final bool hasAngle;
  final double visualAngle;
  final Color color;
  final GuiPalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) / 2 - 16;
    if (radius < 20) return;
    final ink = palette.isLight ? palette.fgStrong : color;
    final pointer = palette.isLight ? palette.accent : color;
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..color = ink;
    canvas.drawCircle(center, radius - 14, ring..strokeWidth = 0.75);
    if (!palette.isLight) {
      canvas.drawCircle(center, radius + 2, ring..strokeWidth = 1.4);
    }
    // Indexed bezel: four registration marks and a recessed sector track.
    for (var quadrant = 0; quadrant < 4; quadrant++) {
      final a = quadrant * math.pi / 2;
      final radial = Offset(math.cos(a), math.sin(a));
      canvas.drawLine(
        center + radial * (radius - 14),
        center + radial * (radius - 4),
        Paint()
          ..strokeWidth = palette.isLight ? 3 : 2
          ..color = ink,
      );
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius - 11),
        a + 0.07,
        math.pi / 2 - 0.14,
        false,
        Paint()
          ..color = ink.withValues(alpha: palette.isLight ? 0.16 : 0.22)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3,
      );
    }
    for (var step = 0; step < 12; step++) {
      final a = step * math.pi / 6;
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius - 17),
        a + 0.018,
        math.pi / 6 - 0.036,
        false,
        ring..strokeWidth = step % 3 == 0 ? 2 : 0.65,
      );
    }
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = palette.line.withValues(alpha: 0.9),
    );
    canvas.drawCircle(
      center,
      radius - 3,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..color = palette.lineDim.withValues(alpha: 0.75),
    );
    final arc = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = palette.isLight ? 3.5 : 2.5
      ..strokeCap = StrokeCap.butt
      ..color = pointer;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius - 3),
      -math.pi / 2,
      !hasAngle ? 0 : 2 * math.pi * (visualAngle.clamp(0.0, 360.0) / 360.0),
      false,
      arc,
    );
    for (var i = 0; i < 60; i++) {
      final a = -math.pi / 2 + i * math.pi / 30;
      final major = i % 5 == 0;
      final lit = hasAngle && i / 60.0 <= visualAngle / 360.0;
      final r1 = radius - (major ? 9 : 5);
      final r2 = radius - 1;
      final tick = Paint()
        ..strokeWidth = major ? 1.5 : 0.8
        ..color = lit ? pointer : ink.withValues(alpha: major ? 1 : 0.6);
      canvas.drawLine(
        center + Offset(math.cos(a) * r1, math.sin(a) * r1),
        center + Offset(math.cos(a) * r2, math.sin(a) * r2),
        tick,
      );
    }
    if (!hasAngle) return;
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(visualAngle * math.pi / 180.0);
    final needle = Paint()
      ..strokeWidth = 1.9
      ..strokeCap = StrokeCap.square
      ..color = pointer;
    canvas.drawLine(Offset(0, -3), Offset(0, -radius * 0.86), needle);
    canvas.drawPath(
      Path()
        ..moveTo(0, -radius)
        ..lineTo(-4, -radius + 10)
        ..lineTo(4, -radius + 10)
        ..close(),
      needle,
    );
    canvas.drawCircle(const Offset(0, 0), 3.2, needle);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant EncoderGaugePainter old) =>
      old.hasAngle != hasAngle ||
      old.angle != angle ||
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

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 64.0;
    canvas.scale(s, s);
    final ink = palette.isLight ? palette.bgPanel : palette.bgVoid;
    final paper = palette.fgStrong;
    final red = palette.accent;
    final gray = palette.fgDim.withValues(alpha: 0.48);
    Paint stroke(Color c, double w) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..strokeJoin = StrokeJoin.miter
      ..color = c;
    Paint fill(Color c) => Paint()
      ..style = PaintingStyle.fill
      ..color = c;

    final ring = stroke(palette.lineHi.withValues(alpha: 0.78), 1.4);
    canvas.drawCircle(const Offset(32, 32), 27, ring);
    canvas.drawCircle(const Offset(53, 13), 3.4, ring);
    canvas.drawCircle(const Offset(8, 24), 2.6, ring);

    final grayPath = Path()
      ..moveTo(8, 19)
      ..lineTo(22, 14)
      ..lineTo(38, 37)
      ..lineTo(27, 44)
      ..close();
    canvas.drawPath(grayPath, fill(gray));
    canvas.drawPath(grayPath, stroke(ink, 1.4));

    final white = Path()
      ..moveTo(32, 4)
      ..lineTo(11, 44)
      ..lineTo(22, 44)
      ..lineTo(32, 24)
      ..lineTo(40, 44)
      ..lineTo(51, 44)
      ..close();
    canvas.drawPath(white, fill(paper));
    canvas.drawPath(white, stroke(ink, 1.5));

    final redRight = Path()
      ..moveTo(38, 27)
      ..lineTo(51, 44)
      ..lineTo(35, 44)
      ..close();
    canvas.drawPath(redRight, fill(red));
    canvas.drawPath(redRight, stroke(ink, 1.4));

    final redLower = Path()
      ..moveTo(32, 37)
      ..lineTo(43, 49)
      ..lineTo(32, 61)
      ..lineTo(21, 49)
      ..close();
    canvas.drawPath(redLower, fill(red));
    canvas.drawPath(redLower, stroke(ink, 1.4));

    final inner = Path()
      ..moveTo(22, 31)
      ..lineTo(32, 44)
      ..lineTo(43, 31)
      ..lineTo(37, 31)
      ..lineTo(32, 38)
      ..lineTo(28, 31)
      ..close();
    canvas.drawPath(inner, fill(paper));
    canvas.drawPath(inner, stroke(ink, 1.2));

    final cut = Path()
      ..moveTo(32, 16)
      ..lineTo(23, 33)
      ..lineTo(41, 33)
      ..close();
    canvas.drawPath(cut, fill(palette.bgPanel));
    canvas.drawPath(cut, stroke(ink, 1.2));
  }

  @override
  bool shouldRepaint(covariant BrandEmblemPainter old) =>
      old.palette != palette;
}

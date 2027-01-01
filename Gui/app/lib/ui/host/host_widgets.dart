import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../state/app_state.dart';
import '../../theme/gui_palette.dart';
import '../toast_overlay.dart';
import '../../theme/gui_type.dart';

/// Never infer which board the operator intended on a multi-device bus.
String? selectUsbSerial(Iterable<String> devices, String? selected) {
  final serials = devices.toList();
  if (selected != null &&
      (selected.isNotEmpty || serials.length == 1) &&
      serials.where((sn) => sn == selected).length == 1) {
    return selected;
  }
  return serials.length == 1 && selected == null ? serials.single : null;
}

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

  @override
  State<HostEncoderGauge> createState() => _HostEncoderGaugeState();
}

class _HostEncoderGaugeState extends State<HostEncoderGauge>
    with SingleTickerProviderStateMixin {
  // Only animate between actual samples. A stale RPM must never keep moving
  // the pointer after telemetry has stopped.
  late final AnimationController _visual = AnimationController.unbounded(
    vsync: this,
    value: _angle,
  );

  bool get _valid => widget.hasAngle && widget.angleDeg.isFinite;
  double get _angle => _valid ? widget.angleDeg % 360 : 0;

  @override
  void didUpdateWidget(HostEncoderGauge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_valid ||
        !oldWidget.hasAngle ||
        !oldWidget.angleDeg.isFinite ||
        MediaQuery.disableAnimationsOf(context)) {
      _visual.value = _angle;
      return;
    }
    if (widget.angleDeg == oldWidget.angleDeg) return;
    final from = _visual.value % 360;
    final delta = (_angle - from + 180) % 360 - 180;
    // At high speed there may be whole turns between samples; do not invent
    // a direction of travel by interpolating across an ambiguous half turn.
    if (delta.abs() >= 150 || (widget.hasSpeed && widget.rpm.abs() > 120)) {
      _visual.value = _angle;
    } else {
      _visual.value = from;
      _visual.animateTo(
        from + delta,
        duration: const Duration(milliseconds: 70),
        curve: Curves.easeOut,
      );
    }
  }

  @override
  void dispose() {
    _visual.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = GuiPalette.of(context);
    final t = GuiTypeScale.of(context);
    final speedValid = widget.hasSpeed && widget.rpm.isFinite;
    final degrees = (_angle * 10).round() % 3600 / 10;
    final ink = widget.color;
    return Column(
      children: [
        Row(
          children: [
            Container(width: 3, height: 10, color: ink),
            const SizedBox(width: 5),
            Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  '${widget.latin}  ${widget.title}',
                  style: t.label.copyWith(fontSize: 12, color: p.fgStrong),
                ),
              ),
            ),
            Text(
              widget.rangeLabel,
              style: t.label.copyWith(fontSize: 10, color: p.fgMute),
            ),
          ],
        ),
        const SizedBox(height: 3),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) {
              final side = math.min(box.maxWidth, box.maxHeight);
              return Center(
                child: SizedBox.square(
                  dimension: side,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Positioned.fill(
                        child: RepaintBoundary(
                          child: CustomPaint(painter: _DialFace(ink, p)),
                        ),
                      ),
                      for (final (alignment, label) in const [
                        (Alignment.topCenter, '0°'),
                        (Alignment.centerRight, '90'),
                        (Alignment.bottomCenter, '180'),
                        (Alignment.centerLeft, '270'),
                      ])
                        Align(
                          alignment: alignment,
                          child: Text(
                            label,
                            style: t.label.copyWith(
                              fontSize: (side * .072).clamp(10.0, 13.0),
                              height: 1,
                              letterSpacing: 0,
                              color: p.fgDim,
                            ),
                          ),
                        ),
                      Positioned.fill(
                        child: RepaintBoundary(
                          child: CustomPaint(
                            painter: EncoderGaugePainter(
                              hasAngle: _valid,
                              visualAngle: _visual,
                              color: ink,
                              palette: p,
                            ),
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
        const SizedBox(height: 2),
        Row(
          children: [
            Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _valid ? degrees.toStringAsFixed(1) : '—',
                      style: t.data.copyWith(
                        fontSize: 25,
                        height: .95,
                        color: _valid ? ink : p.fgMute,
                      ),
                    ),
                    Text(
                      '°',
                      style: t.label.copyWith(
                        fontSize: 15,
                        height: 1,
                        color: ink,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Container(
              width: 1,
              height: 16,
              margin: const EdgeInsets.symmetric(horizontal: 10),
              color: p.line,
            ),
            Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(
                      speedValid
                          ? widget.rpm.abs().toStringAsFixed(
                              widget.maxRpm > 1000 ? 0 : 1,
                            )
                          : '—',
                      style: t.data.copyWith(
                        fontSize: 22,
                        height: 1,
                        color: speedValid ? p.fgStrong : p.fgMute,
                      ),
                    ),
                    const SizedBox(width: 3),
                    Text(
                      'RPM',
                      style: t.label.copyWith(fontSize: 11, color: p.fgDim),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        Row(
          children: [
            Expanded(
              child: Container(height: 1, color: ink.withValues(alpha: 0.38)),
            ),
            const SizedBox(width: 6),
            Text(
              speedValid ? widget.direction : 'WAIT LINK',
              style: t.label.copyWith(fontSize: 10, color: p.fgDim),
            ),
          ],
        ),
      ],
    );
  }
}

// Etched azimuth plate. The scale is static; only the hairline needle repaints.
class _DialFace extends CustomPainter {
  const _DialFace(this.ink, this.palette);
  final Color ink;
  final GuiPalette palette;
  static double radius(Size size) => math.max(
    0,
    size.shortestSide / 2 - (size.shortestSide * .12).clamp(17.0, 24.0),
  );
  @override
  void paint(Canvas canvas, Size size) {
    final r = radius(size);
    if (r < 16) return;
    final center = size.center(Offset.zero);
    final pen = Paint()..style = PaintingStyle.stroke;
    canvas.drawCircle(center, r, Paint()..color = palette.bgBase);
    canvas.save();
    canvas.translate(center.dx, center.dy);
    // Fine registration lines and four gaps at the principal bearings.
    pen
      ..strokeWidth = .8
      ..color = ink.withValues(alpha: .20);
    canvas.drawLine(Offset(-r * .69, 0), Offset(r * .69, 0), pen);
    canvas.drawLine(Offset(0, -r * .69), Offset(0, r * .69), pen);
    final rim = Rect.fromCircle(center: Offset.zero, radius: r);
    pen
      ..strokeWidth = 1
      ..color = ink.withValues(alpha: .68);
    for (var i = 0; i < 4; i++) {
      canvas.drawArc(
        rim,
        i * math.pi / 2 + .055,
        math.pi / 2 - .11,
        false,
        pen,
      );
    }
    for (var i = 0; i < 36; i++) {
      final cardinal = i % 9 == 0;
      final major = i % 3 == 0;
      pen
        ..strokeWidth = cardinal
            ? 2
            : major
            ? 1.35
            : .9
        ..color = cardinal
            ? palette.fgStrong
            : ink.withValues(alpha: major ? 0.95 : .55);
      canvas.drawLine(
        Offset(
          0,
          -r *
              (cardinal
                  ? 0.74
                  : major
                  ? 0.81
                  : .89),
        ),
        Offset(0, -r * (cardinal ? 1.03 : .95)),
        pen,
      );
      canvas.rotate(math.pi / 18);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_DialFace old) => old.ink != ink || old.palette != palette;
}

class EncoderGaugePainter extends CustomPainter {
  EncoderGaugePainter({
    required this.hasAngle,
    required this.visualAngle,
    required this.color,
    required this.palette,
  }) : super(repaint: visualAngle);
  final bool hasAngle;
  final Animation<double> visualAngle;
  final Color color;
  final GuiPalette palette;
  @override
  void paint(Canvas canvas, Size size) {
    final r = _DialFace.radius(size);
    if (r < 16) return;
    final center = size.center(Offset.zero);
    final pen = Paint();
    if (hasAngle) {
      final tip = Offset(0, -r * .94);
      final tail = Offset(0, r * .20);
      final ink = palette.valueOrange;
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.rotate(visualAngle.value * math.pi / 180);
      pen
        ..color = ink.withValues(alpha: .23)
        ..strokeWidth = 3.5;
      canvas.drawLine(tail, tip, pen);
      pen
        ..color = ink
        ..strokeWidth = 1.5;
      canvas.drawLine(tail, tip, pen);
      canvas.drawLine(Offset(-2.5, tail.dy), Offset(2.5, tail.dy), pen);
      pen
        ..strokeWidth = 1
        ..color = palette.fgStrong;
      canvas.drawLine(Offset(0, -r * .79), tip, pen);
      canvas.restore();
    }
    pen
      ..style = PaintingStyle.fill
      ..color = palette.bgBase;
    canvas.drawCircle(center, 4.2, pen);
    pen
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = color;
    canvas.drawCircle(center, 3.9, pen);
    if (hasAngle) {
      canvas.drawCircle(
        center,
        1.4,
        pen
          ..style = PaintingStyle.fill
          ..color = palette.fgStrong,
      );
    }
  }

  @override
  bool shouldRepaint(EncoderGaugePainter old) =>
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

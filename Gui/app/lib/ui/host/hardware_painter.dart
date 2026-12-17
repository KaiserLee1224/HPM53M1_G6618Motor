import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../theme/gui_palette.dart';
import 'hardware_geometry.dart';

/// Line weights in logical pixels. Keep fine contacts visible on a small rail
/// without thickening them into filled bands on high-DPI screens.
extension HardwareStroke on CadInk {
  Color color(GuiPalette p) => switch (this) {
    CadInk.edge => p.fgStrong,
    CadInk.secondary => p.isLight ? p.fgDim : p.accent,
    CadInk.contact => p.valueRed,
    CadInk.trace => p.isLight ? p.fgMute : p.line,
  };

  double width(double side) {
    final (minimum, at1024) = switch (this) {
      CadInk.edge => (1.05, 2.5),
      CadInk.secondary => (0.9, 2.1),
      CadInk.contact => (1.05, 2.7),
      CadInk.trace => (0.65, 1.45),
    };
    return math.max(minimum, at1024 * side / 1024);
  }
}

class HardwarePainter extends CustomPainter {
  const HardwarePainter(this.part, this.palette);
  final HardwarePart part;
  final GuiPalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final side = size.shortestSide;
    final bounds = part.viewBox;
    final scale = side / bounds.width;
    final plot = _Paths();
    part.draw(plot, detailed: side >= 340);
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(scale);
    canvas.translate(-bounds.center.dx, -bounds.center.dy);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    for (final ink in [
      CadInk.trace,
      CadInk.secondary,
      CadInk.edge,
      CadInk.contact,
    ]) {
      stroke.color = ink.color(palette);
      stroke.strokeWidth = ink.width(side) / scale;
      canvas.drawPath(plot.paths[ink]!, stroke);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(HardwarePainter old) =>
      old.part != part || old.palette != palette;
}

class _Paths extends HardwarePlot {
  final paths = {for (final ink in CadInk.values) ink: Path()};

  @override
  void line(List<double> points, [CadInk ink = CadInk.edge]) {
    final path = paths[ink]!..moveTo(points[0], points[1]);
    for (var i = 2; i < points.length; i += 2) {
      path.lineTo(points[i], points[i + 1]);
    }
  }

  @override
  void cubic(List<double> points, [CadInk ink = CadInk.edge]) {
    final path = paths[ink]!..moveTo(points[0], points[1]);
    for (var i = 2; i < points.length; i += 6) {
      path.cubicTo(
        points[i],
        points[i + 1],
        points[i + 2],
        points[i + 3],
        points[i + 4],
        points[i + 5],
      );
    }
  }

  @override
  void box(double x, double y, double w, double h, [CadInk ink = CadInk.edge]) {
    paths[ink]!.addRect(Rect.fromLTWH(x, y, w, h));
  }

  @override
  void oval(
    double x,
    double y,
    double rx,
    double ry, [
    CadInk ink = CadInk.edge,
  ]) {
    paths[ink]!.addOval(
      Rect.fromCenter(center: Offset(x, y), width: rx * 2, height: ry * 2),
    );
  }
}

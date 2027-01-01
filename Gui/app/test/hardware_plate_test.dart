import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:g6618_gui/theme/gui_palette.dart';
import 'package:g6618_gui/ui/host/hardware_geometry.dart';
import 'package:g6618_gui/ui/host/hardware_painter.dart';

// Opt-in export: flutter test --dart-define=HARDWARE_OUTPUT=<dir> test/hardware_plate_test.dart
const output = String.fromEnvironment('HARDWARE_OUTPUT');
const pixels = 1024;

String _hex(ui.Color color) =>
    '#${color.toARGB32().toRadixString(16).padLeft(8, "0").substring(2)}';

class _Svg extends HardwarePlot {
  final paths = {for (final ink in CadInk.values) ink: StringBuffer()};
  String number(double value) => value.toStringAsFixed(2);

  @override
  void line(List<double> points, [CadInk ink = CadInk.edge]) {
    expect(points.length % 2, 0);
    paths[ink]!.writeln('<polyline points="${points.map(number).join(" ")}"/>');
  }

  @override
  void cubic(List<double> points, [CadInk ink = CadInk.edge]) {
    expect((points.length - 2) % 6, 0);
    paths[ink]!.writeln(
      '<path d="M${points.take(2).map(number).join(" ")} C${points.skip(2).map(number).join(" ")}"/>',
    );
  }

  @override
  void box(double x, double y, double w, double h, [CadInk ink = CadInk.edge]) {
    paths[ink]!.writeln('<rect x="$x" y="$y" width="$w" height="$h"/>');
  }

  @override
  void oval(
    double x,
    double y,
    double rx,
    double ry, [
    CadInk ink = CadInk.edge,
  ]) {
    paths[ink]!.writeln(
      '<ellipse cx="${number(x)}" cy="${number(y)}" rx="${number(rx)}" ry="${number(ry)}"/>',
    );
  }

  String document(HardwarePart part, GuiPalette palette) {
    final r = part.viewBox;
    final doc = StringBuffer()
      ..writeln(
        '<svg xmlns="http://www.w3.org/2000/svg" width="$pixels" height="$pixels" viewBox="${r.left} ${r.top} ${r.width} ${r.height}" fill="none" stroke-linecap="round" stroke-linejoin="round">',
      )
      ..writeln('<title>G6618 ${part.name} / AliceDynamic_G6618</title>')
      ..writeln(
        '<rect id="background" x="${r.left}" y="${r.top}" width="${r.width}" height="${r.height}" fill="${_hex(palette.bgPanel)}"/>',
      );
    for (final ink in [
      CadInk.trace,
      CadInk.secondary,
      CadInk.edge,
      CadInk.contact,
    ]) {
      doc.writeln(
        '<g id="${ink.name}" stroke="${_hex(ink.color(palette))}" stroke-width="${number(ink.width(pixels.toDouble()) * r.width / pixels)}">',
      );
      doc.write(paths[ink]);
      doc.writeln('</g>');
    }
    doc.writeln('</svg>');
    return doc.toString();
  }
}

void main() {
  test('PCB detail is reduced at rail size without losing the outline', () {
    final compact = _Svg(), large = _Svg();
    HardwarePart.pcb.draw(compact, detailed: false);
    HardwarePart.pcb.draw(large, detailed: true);
    expect(
      large.paths[CadInk.trace]!.length,
      greaterThan(3 * compact.paths[CadInk.trace]!.length),
    );
    for (final plot in [compact, large]) {
      expect(plot.paths[CadInk.edge].toString(), contains('rx="302.00"'));
      expect(
        RegExp('width="130.0" height="144.0"')
            .allMatches(plot.paths[CadInk.edge].toString())
            .length,
        12,
      );
      expect(
        RegExp('rx="67.00"')
            .allMatches(plot.paths[CadInk.secondary].toString())
            .length,
        3,
      );
    }
  });
  for (final part in HardwarePart.values) {
    for (final palette in const [GuiPalette.silicon(), GuiPalette.light()]) {
      final name = '${part.name}-cad-${palette.isLight ? "day" : "night"}';
      test('Render $name and check the SVG plot', () async {
        final plot = _Svg();
        part.draw(plot, detailed: true);
        final svg = plot.document(part, palette);
        expect(svg, isNot(contains('<image')));
        expect(svg, isNot(contains('NaN')));
        final painter = HardwarePainter(part, palette);
        final recorder = ui.PictureRecorder();
        final canvas = ui.Canvas(recorder);
        canvas.drawColor(palette.bgPanel, ui.BlendMode.src);
        painter.paint(canvas, const ui.Size.square(1024));
        final picture = recorder.endRecording();
        final image = await picture.toImage(pixels, pixels);
        picture.dispose();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        expect(bytes!.lengthInBytes, greaterThan(12000));
        if (output.isNotEmpty) {
          Directory(output).createSync(recursive: true);
          File('$output/$name.svg').writeAsStringSync(svg);
          File('$output/$name.png')
              .writeAsBytesSync(bytes.buffer.asUint8List());
        }
      });
    }
  }
}

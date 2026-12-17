// Hand-plotted visible edges of the G6618 assembly. No raster assets.
// Locations follow the two reference views, not a manufacturing drawing.
import 'dart:math' as math;
import 'dart:ui';

enum HardwarePart {
  motor(Rect.fromLTWH(52, 48, 1152, 1152)),
  pcb(Rect.fromLTWH(-2, -46, 1940, 1940));

  const HardwarePart(this.viewBox);
  final Rect viewBox;

  void draw(HardwarePlot plot, {required bool detailed}) {
    switch (this) {
      case motor:
        _motor(plot, detailed);
      case pcb:
        _pcb(plot, detailed);
    }
  }
}

enum CadInk { edge, secondary, contact, trace }

/// The live Canvas painter and the SVG proof exporter use this same geometry.
abstract class HardwarePlot {
  void line(List<double> points, [CadInk ink = CadInk.edge]);
  void cubic(List<double> points, [CadInk ink = CadInk.edge]);
  void box(double x, double y, double w, double h, [CadInk ink = CadInk.edge]);
  void oval(
    double x,
    double y,
    double rx,
    double ry, [
    CadInk ink = CadInk.edge,
  ]);
  void ring(double x, double y, double r, [CadInk ink = CadInk.edge]) =>
      oval(x, y, r, r, ink);
}

void _motor(HardwarePlot p, bool detailed) {
  // Lobed front flange. Only the near-side thickness is visible.
  // dart format off
  p.cubic([
    202, 321,
    202, 290, 242, 275, 258, 240,
    266, 226, 247, 216, 269, 202,
    304, 173, 369, 143, 420, 123,
    453, 109, 466, 126, 491, 128,
    525, 131, 570, 128, 605, 103,
    622, 91, 722, 99, 748, 103,
    827, 112, 854, 119, 869, 137,
    887, 167, 897, 179, 933, 192,
    960, 203, 975, 194, 996, 213,
    1033, 248, 1055, 279, 1055, 320,
    1055, 354, 1000, 362, 997, 395,
    994, 416, 1013, 420, 998, 438,
    959, 478, 886, 511, 836, 530,
    813, 539, 788, 512, 749, 516,
    697, 521, 682, 551, 644, 552,
    573, 554, 486, 544, 425, 528,
    400, 522, 404, 496, 379, 481,
    343, 462, 292, 466, 265, 442,
    220, 399, 202, 366, 202, 321,
  ]);
  p.cubic([
    202, 363,
    216, 407, 244, 444, 266, 468,
    291, 490, 359, 480, 389, 521,
    400, 538, 398, 549, 413, 555,
    490, 580, 563, 587, 645, 585,
    680, 584, 702, 551, 749, 550,
    786, 547, 815, 571, 838, 562,
    900, 540, 977, 501, 1005, 466,
  ]);
  // dart format on
  p.line([202, 321, 202, 790]);
  p.line([1055, 320, 1055, 790]);
  p.line([1004, 426, 1004, 880]);
  p.cubic([1004, 434, 1013, 400, 1055, 393, 1055, 360]);
  for (final (x, y, h) in const <(double, double, double)>[
    (265, 442, 26),
    (398, 508, 34),
    (645, 552, 33),
    (829, 531, 32),
  ]) {
    p.line([x, y, x, y + h]);
  }

  // Bolt circles, open centre bore and opposed retaining tabs.
  const cx = 627.0, cy = 325.0;
  // The outer pattern follows the flange lobes rather than a regular circle.
  for (final (x, y) in const <(double, double)>[
    (238, 320),
    (303, 228),
    (433, 149),
    (823, 152),
    (961, 230),
    (1019, 322),
    (825, 498),
    (625, 532),
    (443, 502),
  ]) {
    p.oval(x, y, 23, 11);
  }
  for (final (x, y) in const <(double, double)>[
    (353, 184),
    (733, 132),
    (929, 439),
    (520, 519),
    (260, 382),
  ]) {
    p.oval(x, y, 16, 8);
  }
  p.oval(cx, cy, 337, 174, CadInk.secondary);
  // dart format off
  p.cubic([
    290, 325,
    290, 432, 440, 515, 627, 515,
    814, 515, 964, 432, 964, 325,
  ], CadInk.trace);
  // dart format on
  for (var i = 0; i < 4; i++) {
    final a = (i * 90 + 30) * math.pi / 180;
    p.oval(cx + 248 * math.cos(a), cy + 129 * math.sin(a), 37, 19);
    for (final delta in [32, 47, 62]) {
      final b = a + delta * math.pi / 180;
      p.oval(cx + 248 * math.cos(b), cy + 129 * math.sin(b), 19, 9.5);
    }
  }
  p.oval(cx, cy, 178, 93, CadInk.secondary);
  p.oval(cx, cy, 120, 62, CadInk.secondary);
  p.oval(cx, cy, 112, 56);
  p.cubic([518, 338, 548, 276, 705, 276, 736, 338], CadInk.trace);
  p.line([510, 296, 526, 281, 552, 292, 537, 308, 510, 296], CadInk.contact);
  p.line([702, 354, 718, 339, 745, 351, 730, 367, 702, 354], CadInk.contact);
  if (detailed) {
    p.cubic([449, 325, 463, 216, 790, 216, 805, 325], CadInk.trace);
    p.line([
      510,
      296,
      510,
      305,
      537,
      317,
      552,
      301,
      552,
      292,
    ], CadInk.secondary);
    p.line([
      702,
      354,
      702,
      363,
      730,
      376,
      745,
      360,
      745,
      351,
    ], CadInk.secondary);
    p.line([537, 308, 537, 317], CadInk.contact);
    p.line([730, 367, 730, 376], CadInk.contact);
  }

  // The split line stops at the recessed side window, not through it.
  // dart format off
  p.cubic([
    202, 581,
    221, 630, 256, 680, 318, 685,
    408, 693, 376, 731, 464, 746,
    522, 757, 578, 760, 642, 760,
  ], CadInk.secondary);
  // dart format on
  p.cubic([836, 739, 907, 719, 968, 671, 1004, 632], CadInk.secondary);
  p.line([1004, 632, 1055, 603], CadInk.secondary);
  p.cubic([642, 636, 721, 634, 782, 625, 836, 607]);
  p.line([642, 636, 642, 906, 690, 875, 805, 861, 836, 878, 836, 607]);
  p.cubic([642, 906, 689, 905, 769, 895, 836, 878]);
  p.line([690, 634, 690, 875], CadInk.secondary);
  p.line([805, 616, 805, 861], CadInk.secondary);
  // dart format off
  p.cubic([
    202, 790,
    230, 904, 416, 975, 627, 975,
    838, 975, 1029, 907, 1055, 790,
  ]);
  // dart format on
  p.cubic([202, 790, 189, 826, 190, 850, 192, 898]);
  p.cubic([1055, 790, 1067, 826, 1066, 850, 1064, 898]);
  p.cubic([193, 844, 209, 960, 394, 1036, 586, 1046], CadInk.secondary);
  p.line([586, 1046, 586, 1015, 666, 1015, 666, 1046], CadInk.contact);
  p.cubic([666, 1046, 863, 1038, 1049, 961, 1065, 844], CadInk.secondary);
  // dart format off
  p.cubic([
    192, 898,
    210, 1010, 389, 1084, 627, 1084,
    865, 1084, 1048, 1010, 1064, 898,
  ], CadInk.secondary);
  p.cubic([
    192, 898,
    192, 1042, 396, 1142, 627, 1142,
    858, 1142, 1064, 1042, 1064, 898,
  ]);
  // dart format on
}

void _pcb(HardwarePlot p, bool detailed) {
  // Position in the original top-view reference (1947 x 1851).
  // The rim terminates at the connector housings instead of passing through.
  p.cubic([150, 692, 249, 342, 542, 115, 884, 80, 934, 73, 899, 125, 944, 125]);
  p.line([944, 125, 994, 125]);
  // dart format off
  p.cubic([
    994, 125,
    1035, 125, 1009, 74, 1056, 80,
    1140, 90, 1226, 111, 1302, 145,
  ]);
  // dart format on
  p.cubic([1390, 190, 1573, 286, 1726, 483, 1786, 692]);
  // dart format off
  p.cubic([
    158, 1186,
    180, 1254, 182, 1296, 230, 1291,
    259, 1285, 267, 1296, 274, 1325,
    282, 1357, 329, 1343, 283, 1392,
    260, 1415, 294, 1447, 310, 1464,
    479, 1662, 705, 1772, 968, 1776,
    1235, 1772, 1460, 1662, 1626, 1464,
    1653, 1434, 1672, 1413, 1648, 1392,
    1600, 1343, 1654, 1357, 1660, 1325,
    1669, 1296, 1677, 1285, 1706, 1291,
    1754, 1296, 1757, 1254, 1779, 1186,
  ]);
  // dart format on
  p.ring(968, 924, 302);
  for (final (x, y) in const <(double, double)>[
    (968, 194),
    (335, 1290),
    (1601, 1290),
  ]) {
    p.ring(x, y, 67, CadInk.secondary);
    p.ring(x, y, 35);
  }

  // Angled headers flanking the top mounting screw.
  for (final sign in [-1, 1]) {
    final x = 968.0 + sign * 184;
    final angle = sign * 0.255;
    void local(List<double> points, [CadInk ink = CadInk.edge]) {
      final xy = <double>[];
      for (var i = 0; i < points.length; i += 2) {
        final u = points[i], v = points[i + 1];
        xy.addAll([
          x + u * math.cos(angle) - v * math.sin(angle),
          180 + u * math.sin(angle) + v * math.cos(angle),
        ]);
      }
      p.line(xy, ink);
    }

    local([-86, -55, 86, -55, 86, 64, -86, 64, -86, -55]);
    local([-86, 35, 86, 35], CadInk.secondary);
    if (detailed) local([-60, 3, -60, -32, 60, -32, 60, 3], CadInk.secondary);
    for (final dx in [-32.0, 0.0, 32.0]) {
      local([dx, -33, dx, -10], CadInk.contact);
    }
  }
  p.box(1276, 168, 114, 92);
  p.box(1302, 145, 62, 23, CadInk.secondary);
  p.line([1319, 205, 1319, 228, 1347, 228, 1347, 205], CadInk.contact);
  p.box(1198, 349, 78, 220, CadInk.secondary);
  for (var i = 0; i < 7; i++) {
    final y = 373.0 + 28 * i;
    p.line([1171, y, 1198, y], CadInk.trace);
    p.line([1231, y, 1250, y], CadInk.contact);
  }
  p.box(1424, 410, 132, 156);
  for (var i = 0; i < 4; i++) {
    final y = 431.0 + 32 * i;
    p.line([1464, y, 1516, y], CadInk.secondary);
    p.line([1487, y - 7, 1487, y + 7], CadInk.contact);
    if (detailed) {
      p.line([1401, y, 1424, y], CadInk.trace);
      p.line([1556, y, 1578, y], CadInk.trace);
    }
  }

  // QFP controller, gate driver and crystal. Pin strokes are grouped at rail size.
  p.box(857, 300, 222, 222);
  p.box(736, 383, 61, 79, CadInk.secondary);
  p.box(430, 471, 104, 118);
  final pins = detailed ? 22 : 6;
  for (var i = 0; i < pins; i++) {
    final u = 866.0 + i * 204 / (pins - 1);
    final v = u - 557;
    p.line([u, 284, u, 300], CadInk.contact);
    p.line([u, 522, u, 538], CadInk.contact);
    p.line([841, v, 857, v], CadInk.contact);
    p.line([1079, v, 1095, v], CadInk.contact);
  }
  for (var i = 0; i < 7; i++) {
    final y = 482.0 + 16 * i;
    p.line([403, y, 430, y], CadInk.secondary);
    p.line([534, y, 561, y], CadInk.secondary);
  }
  if (detailed) {
    p.ring(1059, 503, 5, CadInk.contact);
    p.ring(447, 487, 5, CadInk.contact);
    p.box(395, 348, 44, 79);
    p.box(793, 272, 29, 53);
    p.box(1120, 286, 81, 51);
    p.box(1461, 309, 45, 21);
  }

  // Edge ports, paired bus contacts, shunts and the gate supply.
  for (final right in [false, true]) {
    final x = right ? 1602.0 : 69.0;
    final socket = right ? 1672.0 : 126.0;
    p.box(socket, 693, 138, 147);
    p.line([socket + 30, 693, socket + 30, 840], CadInk.secondary);
    p.box(x, 894, 265, 247, CadInk.secondary);
    final lug = right ? x + 114 : x + 48;
    p.box(lug, 840, 103, 54);
    p.box(lug, 1141, 103, 45);
    final a = right ? x : x + 265;
    final b = a + (right ? -95 : 95);
    for (final y in [950.0, 1075.0]) {
      p.line([a, y - 23, b, y - 23], CadInk.secondary);
      p.line([a, y + 23, b, y + 23], CadInk.secondary);
      final d = right ? -31.0 : 31.0;
      p.cubic([
        b,
        y - 23,
        b + d,
        y - 23,
        b + d,
        y + 23,
        b,
        y + 23,
      ], CadInk.secondary);
      p.line([b - d, y, b, y], CadInk.contact);
      if (detailed) p.line([a + d, y - 23, a + d, y + 23], CadInk.contact);
    }
    final shunt = right ? 1356.0 : 488.0;
    p.box(shunt, 954, 90, 119);
    if (detailed) {
      p.box(shunt + 8, 932, 74, 22, CadInk.trace);
      p.box(shunt + 8, 1073, 74, 22, CadInk.trace);
      for (var i = 0; i < 3; i++) {
        final sx = right ? socket : socket + 138;
        final sy = 752.0 + i * 24;
        p.line([sx, sy, sx + (right ? -25 : 25), sy], CadInk.contact);
      }
    }
  }
  p.box(388, 652, 104, 119);
  p.box(510, 672, 80, 87);
  p.box(522, 819, 73, 37);
  p.box(1294, 629, 60, 67);
  p.box(1376, 653, 62, 52);
  p.box(1471, 664, 86, 32);
  p.box(1396, 754, 29, 66);
  p.box(1574, 738, 32, 72);
  p.box(328, 684, 32, 69);

  // Three repeated half-bridge groups, displaced centre group, W / V / U pads.
  for (final (cx, cy) in const <(double, double)>[
    (640, 1411),
    (968, 1540),
    (1296, 1411),
  ]) {
    for (final dx in [-73.0, 73.0]) {
      for (final dy in [-137.0, 137.0]) {
        final x = cx + dx - 65, y = cy + dy - 72;
        p.box(x, y, 130, 144);
        if (!detailed) continue;
        p.ring(x + 112, y + 14, 4, CadInk.contact);
        for (var k = 0; k < 8; k++) {
          final pin = x + 9 + 16 * k;
          p.line([pin, y - 9, pin, y], CadInk.trace);
          p.line([pin, y + 144, pin, y + 153], CadInk.trace);
        }
      }
    }
    p.box(cx - 61, cy - 31, 122, 62, CadInk.secondary);
    p.line([cx - 17, cy - 17, cx + 17, cy - 17], CadInk.contact);
    p.line([cx - 17, cy + 17, cx + 17, cy + 17], CadInk.contact);
    p.cubic([
      cx - 17,
      cy - 17,
      cx - 40,
      cy - 17,
      cx - 40,
      cy + 17,
      cx - 17,
      cy + 17,
    ], CadInk.contact);
    p.cubic([
      cx + 17,
      cy - 17,
      cx + 40,
      cy - 17,
      cx + 40,
      cy + 17,
      cx + 17,
      cy + 17,
    ], CadInk.contact);
  }
  _routing(p, detailed);
}

// Selective visual routing, not an electrical netlist. Thin features are
// suppressed at sidebar scale, rather than downsampling a dense PCB image.
void _routing(HardwarePlot p, bool detailed) {
  void trace(List<double> path) => p.line(path, CadInk.trace);
  trace([395, 408, 362, 408, 334, 436, 334, 615, 300, 649, 300, 721, 264, 721]);
  trace([561, 491, 569, 491, 569, 462, 632, 399, 632, 305, 667, 270, 741, 270]);
  // dart format off
  trace([
    578, 1008, 599, 1008, 599, 878, 618, 859,
    618, 731, 648, 701, 648, 636, 706, 578,
    869, 578, 906, 541,
  ]);
  // dart format on
  trace([1020, 538, 1057, 575, 1110, 575, 1157, 528, 1171, 528]);
  trace([1095, 385, 1127, 385, 1167, 345, 1198, 345]);
  trace([1218, 569, 1218, 626, 1253, 661, 1294, 661]);
  trace([1501, 410, 1501, 380, 1578, 380, 1628, 430, 1628, 653, 1668, 693]);
  trace([1356, 1007, 1328, 1007, 1328, 868, 1305, 845, 1305, 736, 1345, 696]);
  trace([578, 1032, 604, 1032, 604, 1100, 548, 1156, 548, 1193]);
  trace([1356, 1032, 1332, 1032, 1332, 1100, 1388, 1156, 1388, 1193]);
  trace([410, 1098, 410, 1168, 465, 1223, 491, 1223]);
  trace([1526, 1098, 1526, 1168, 1471, 1223, 1445, 1223]);
  if (!detailed) {
    // A few grouped passives and via marks still read at 100–160 px.
    for (final x in [377.0, 579.0, 1456.0, 1588.0]) {
      for (var i = 0; i < 3; i++) {
        final y = (x == 1456 ? 595.0 : 451.0) + i * 48;
        p.line([x - 10, y, x + 10, y], CadInk.secondary);
      }
    }
    for (final x in [353.0, 1480.0]) {
      for (final y in [1380.0, 1440.0]) {
        p.box(x, y, 65, 30, CadInk.trace);
      }
    }
    for (var i = 0; i < 4; i++) {
      final x = 910.0 + 40 * i;
      p.line([x, 1260, x, 1280], CadInk.secondary);
    }
    return;
  }

  // Parallel signal fan-out with 45-degree bends.
  for (var i = 0; i < 4; i++) {
    final d = i * 10.0;
    trace([841, 328 + d, 803 + d, 328 + d, 776 + d, 355 + d]);
    trace([1095, 412 + d, 1114, 412 + d, 1131, 429 + d, 1171, 429 + d]);
    trace([
      927 + d,
      538,
      927 + d,
      551 + d,
      875,
      603 + d * .35,
      776,
      603 + d * .35,
    ]);
    trace([482 + d, 471, 482 + d, 432, 525 + d, 389]);
  }
  trace([403, 533, 394, 542, 394, 628, 347, 675]);
  trace([467, 589, 467, 605, 525, 663]);
  trace([482, 589, 482, 604, 539, 661]);
  trace([264, 810, 360, 810, 388, 782]);
  trace([264, 825, 360, 825, 388, 853, 433, 853, 497, 917]);
  trace([1170, 450, 1146, 474, 1146, 546, 1102, 590, 1044, 590]);
  trace([1424, 511, 1360, 511, 1324, 547, 1324, 615]);
  trace([1438, 690, 1460, 712, 1528, 712, 1554, 738]);
  trace([1410, 820, 1447, 857, 1584, 857, 1605, 836, 1672, 836]);
  trace([1184, 622, 1184, 700, 1275, 791, 1275, 852, 1307, 884, 1307, 908]);
  trace([597, 1191, 654, 1134, 654, 1084]);
  trace([1339, 1191, 1282, 1134, 1282, 1084]);
  trace([788, 1595, 788, 1640, 741, 1687, 673, 1687]);
  trace([1146, 1595, 1146, 1640, 1193, 1687, 1261, 1687]);

  void chips(
    double x,
    double y,
    int count,
    double dx,
    double dy, {
    double w = 32,
    double h = 16,
  }) {
    for (var i = 0; i < count; i++) {
      final a = x + i * dx, b = y + i * dy;
      p.box(a, b, w, h, CadInk.secondary);
      if (w > h) {
        p.line([a + 7, b, a + 7, b + h], CadInk.trace);
        p.line([a + w - 7, b, a + w - 7, b + h], CadInk.trace);
      } else {
        p.line([a, b + 7, a + w, b + 7], CadInk.trace);
        p.line([a, b + h - 7, a + w, b + h - 7], CadInk.trace);
      }
    }
  }

  chips(351, 451, 7, 0, 27);
  chips(578, 469, 6, 0, 26);
  chips(493, 276, 3, 47, 0);
  chips(727, 481, 3, 0, 35, w: 48, h: 22);
  chips(1106, 466, 3, 0, 28, w: 16, h: 25);
  chips(1368, 351, 4, 28, 0, w: 17, h: 36);
  chips(1456, 606, 4, 25, 0, w: 16, h: 30);
  chips(1263, 272, 4, 42, 0);
  chips(1252, 592, 3, 0, 24, w: 26, h: 14);
  chips(1447, 749, 4, 0, 27);
  chips(338, 1381, 2, 0, 51, w: 81, h: 37);
  chips(1470, 1381, 3, 0, 46, w: 74, h: 33);
  chips(620, 908, 2, 0, 39, w: 17, h: 31);
  chips(1299, 908, 2, 0, 39, w: 17, h: 31);
  for (final x in [464.0, 795.0, 1120.0]) {
    final y = x == 795 ? 1370.0 : 1240.0;
    chips(x, y, 2, 0, 233, w: 16, h: 48);
  }

  void vias(double x, double y, int columns, int rows) {
    for (var i = 0; i < columns; i++) {
      for (var j = 0; j < rows; j++) {
        p.ring(x + i * 15, y + j * 15, 3.1, CadInk.trace);
      }
    }
  }

  vias(651, 336, 5, 4);
  vias(1655, 573, 5, 6);
  vias(610, 995, 4, 6);
  vias(1280, 995, 3, 6);
  vias(908, 1253, 9, 4);
  for (final x in [512.0, 722.0, 840.0, 1050.0, 1168.0, 1378.0]) {
    vias(x, x > 800 && x < 1100 ? 1508 : 1379, 3, 5);
  }
}

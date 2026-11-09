import 'package:flutter_test/flutter_test.dart';
import 'package:g6618_gui/ui/host/yaml_expr.dart';

void main() {
  test('统一配置表达式可跨域引用并递归求值', () {
    final values = <String, Object?>{
      'motor.ls_h': 1.185e-4,
      'motor.rs_ohm': 0.158,
      'motor.kt_nm_per_a': 0.117,
      'motor.pole_pairs': 10,
      'software.control.current_loop.bandwidth_rad_s': 6283.185307,
      'software.control.current_loop.kp':
          'motor.ls_h * control.current_loop.bandwidth_rad_s',
      'software.control.current_loop.ki':
          'motor.rs_ohm * control.current_loop.bandwidth_rad_s',
      'motor.flux_linkage_wb': 'kt_nm_per_a / (1.5 * pole_pairs)',
    };
    final evaluator = YamlExpressionEvaluator(values);
    expect(
      evaluator.evaluate('software.control.current_loop.kp'),
      closeTo(0.7445575, 1e-5),
    );
    expect(
      evaluator.evaluate('software.control.current_loop.ki'),
      closeTo(992.7433, 1e-3),
    );
    expect(evaluator.evaluate('motor.flux_linkage_wb'), closeTo(0.0078, 1e-6));
  });
}

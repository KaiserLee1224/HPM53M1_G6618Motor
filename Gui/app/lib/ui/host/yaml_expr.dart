/// Small arithmetic evaluator for the quoted expressions in G6618_cfg.yaml.
/// It intentionally supports only numeric literals, identifiers, parentheses,
/// and + - * /; YAML expression values can reference either a full path
/// (`motor.ls_h`) or a same-domain leaf (`kt_nm_per_a`).
library;

class YamlExpressionError implements Exception {
  YamlExpressionError(this.message);
  final String message;
  @override
  String toString() => message;
}

class YamlExpressionEvaluator {
  YamlExpressionEvaluator(this.values);

  final Map<String, Object?> values;
  final Map<String, double> _cache = <String, double>{};
  final Set<String> _visiting = <String>{};

  double evaluate(String name) {
    final cached = _cache[name];
    if (cached != null) return cached;
    if (_visiting.contains(name)) {
      throw YamlExpressionError('环引用：$name');
    }
    final raw = values[name];
    if (raw == null) throw YamlExpressionError('未定义符号：$name');
    _visiting.add(name);
    try {
      final result = _asNumber(raw, name);
      _cache[name] = result;
      return result;
    } finally {
      _visiting.remove(name);
    }
  }

  double resolve(String reference, String domain) {
    final direct = values[reference];
    if (direct != null) return _asNumber(direct, reference);
    final localName = '$domain.$reference';
    final local = values[localName];
    if (local != null) return evaluate(localName);
    throw YamlExpressionError('未定义符号：$reference');
  }

  double _asNumber(Object value, String name) {
    if (value is num) {
      final d = value.toDouble();
      if (!d.isFinite) throw YamlExpressionError('非有限数：$name');
      return d;
    }
    if (value is bool) return value ? 1.0 : 0.0;
    if (value is! String) {
      throw YamlExpressionError('不是数值：$name');
    }
    final text = value.trim();
    final direct = num.tryParse(text);
    if (direct != null) return direct.toDouble();
    final parser = _Parser(text, this, name.split('.').first);
    final result = parser.parse();
    if (!result.isFinite) throw YamlExpressionError('非有限数：$name');
    return result;
  }
}

class _Parser {
  _Parser(this.text, this.evaluator, this.domain);
  final String text;
  final YamlExpressionEvaluator evaluator;
  final String domain;
  int _i = 0;

  double parse() {
    final value = _expression();
    _space();
    if (_i != text.length) {
      throw YamlExpressionError('表达式多余字符：${text.substring(_i)}');
    }
    return value;
  }

  double _expression() {
    var value = _term();
    while (true) {
      _space();
      if (_take('+')) {
        value += _term();
      } else if (_take('-')) {
        value -= _term();
      } else {
        return value;
      }
    }
  }

  double _term() {
    var value = _factor();
    while (true) {
      _space();
      if (_take('*')) {
        value *= _factor();
      } else if (_take('/')) {
        final divisor = _factor();
        if (divisor == 0) throw YamlExpressionError('除数为 0');
        value /= divisor;
      } else {
        return value;
      }
    }
  }

  double _factor() {
    _space();
    if (_take('+')) return _factor();
    if (_take('-')) return -_factor();
    if (_take('(')) {
      final value = _expression();
      _space();
      if (!_take(')')) throw YamlExpressionError('缺少右括号');
      return value;
    }
    final start = _i;
    while (_i < text.length) {
      final c = text.codeUnitAt(_i);
      final numeric = (c >= 48 && c <= 57) || c == 46;
      if (!numeric) break;
      _i++;
    }
    if (_i > start) {
      final number = double.tryParse(text.substring(start, _i));
      if (number == null) throw YamlExpressionError('非法数字');
      return number;
    }
    final identStart = _i;
    while (_i < text.length) {
      final c = text.codeUnitAt(_i);
      final valid =
          (c >= 48 && c <= 57) ||
          (c >= 65 && c <= 90) ||
          (c >= 97 && c <= 122) ||
          c == 95 ||
          c == 46;
      if (!valid) break;
      _i++;
    }
    if (_i == identStart) throw YamlExpressionError('缺少操作数');
    return evaluator.resolve(text.substring(identStart, _i), domain);
  }

  bool _take(String token) {
    if (text.startsWith(token, _i)) {
      _i += token.length;
      return true;
    }
    return false;
  }

  void _space() {
    while (_i < text.length && text[_i].trim().isEmpty) {
      _i++;
    }
  }
}

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:yaml/yaml.dart';

import '../../bridge/frb/api.dart' as frb_api;
import '../../state/app_state.dart';
import '../../theme/gui_palette.dart';
import '../../theme/gui_type.dart';
import '../../widgets/gui_button.dart';
import '../../widgets/param_controls.dart';
import '../toast_overlay.dart';
import 'yaml_expr.dart';

class _YamlImportRow {
  _YamlImportRow({
    required this.name,
    required this.meta,
    required this.oldRaw,
    required this.policy,
    required this.newRaw,
  });

  final String name;
  final frb_api.ParamMetaDto meta;
  final int? oldRaw;
  final int newRaw;
  final ParamPolicy policy;
  String get unit => meta.unit;
}

class _YamlScanResult {
  _YamlScanResult({
    required this.rows,
    required this.skipped,
    required this.unchanged,
    required this.unknown,
  });

  final List<_YamlImportRow> rows;
  final int skipped;
  final int unchanged;
  final int unknown;
}

const Map<String, Map<String, int>> _yamlEnumRaw = <String, Map<String, int>>{
  'software.storage': <String, int>{'keep': 0, 'reset': 1, 'override': 2},
  'software.control.mit.can_format': <String, int>{'compact': 0, 'dual': 1},
};

(int?, String?) _coerceYamlScalar(
  String name,
  frb_api.ParamMetaDto meta,
  Object? value,
) {
  num? number;
  if (value is bool) {
    return (value ? 1 : 0, null);
  } else if (value is num) {
    number = value;
  } else if (value is String) {
    final text = value.trim();
    final enumValue = _yamlEnumRaw[name]?[text];
    if (enumValue != null) return (enumValue, null);
    final lower = text.toLowerCase();
    if (const <String>{'true', 'on', 'yes'}.contains(lower)) return (1, null);
    if (const <String>{'false', 'off', 'no'}.contains(lower)) return (0, null);
    final unsignedHex = text.startsWith(RegExp(r'^0[xX]'))
        ? int.tryParse(text.substring(2), radix: 16)
        : null;
    final signedHex = text.startsWith(RegExp(r'^[+-]0[xX]'))
        ? int.tryParse('${text[0]}${text.substring(3)}', radix: 16)
        : null;
    number = unsignedHex ?? signedHex ?? num.tryParse(text);
    if (number == null) return (null, '表达式/非数值，需构建期求值');
  } else {
    return (null, '非标量值');
  }
  final d = number.toDouble();
  if (!d.isFinite) return (null, '不是有限数');
  if (meta.min <= meta.max && (d < meta.min || d > meta.max)) {
    return (null, '超出范围 ${meta.min}..${meta.max}');
  }
  switch (meta.ty) {
    case 0: // f32
      return (f32ToRaw(d), null);
    case 1: // u32
      if (d < 0 || d > 0xFFFFFFFF || d != d.truncateToDouble()) {
        return (null, '不是有效 u32');
      }
      return (d.toInt(), null);
    case 2: // i32
      if (d < -0x80000000 || d > 0x7FFFFFFF || d != d.truncateToDouble()) {
        return (null, '不是有效 i32');
      }
      return (d.toInt() & 0xFFFFFFFF, null);
    case 3: // bool
      return (d == 0 ? 0 : 1, null);
    default:
      return (null, '未知参数类型 ${meta.ty}');
  }
}

_YamlScanResult _scanYamlConfig(AppState state, String text) {
  final root = loadYaml(text);
  if (root is! YamlMap) throw const FormatException('根节点必须是映射');
  final flat = <String, Object?>{};
  void collect(Object? node, String prefix) {
    if (node is YamlMap) {
      for (final entry in node.entries) {
        collect(entry.value, '$prefix.${entry.key}');
      }
    } else {
      flat[prefix] = node;
    }
  }

  for (final domain in const <String>['motor', 'hardware', 'software']) {
    final node = root[domain];
    if (node is YamlMap) collect(node, domain);
  }
  final evaluator = YamlExpressionEvaluator(flat);
  final rows = <_YamlImportRow>[];
  var skipped = 0;
  var unchanged = 0;
  var unknown = 0;
  for (final entry in flat.entries) {
    final meta = metaOf(state, entry.key);
    if (meta == null) {
      unknown++;
      skipped++;
      continue;
    }
    var value = entry.value;
    if (value is String &&
        _yamlEnumRaw[entry.key]?[value.trim()] == null &&
        !const <String>{
          'true',
          'on',
          'yes',
          'false',
          'off',
          'no',
        }.contains(value.trim().toLowerCase()) &&
        num.tryParse(value.trim()) == null) {
      try {
        value = evaluator.evaluate(entry.key);
      } catch (_) {
        skipped++;
        continue;
      }
    }
    final (raw, reason) = _coerceYamlScalar(entry.key, meta, value);
    if (raw == null) {
      skipped++;
      continue;
    }
    final oldRaw = state.values[entry.key]?.raw;
    if (oldRaw?.toUnsigned(32) == raw.toUnsigned(32)) {
      unchanged++;
      continue;
    }
    rows.add(
      _YamlImportRow(
        name: entry.key,
        meta: meta,
        policy: state.policyFor(meta),
        oldRaw: oldRaw,
        newRaw: raw,
      ),
    );
  }
  rows.sort((a, b) => a.name.compareTo(b.name));
  return _YamlScanResult(
    rows: rows,
    skipped: skipped,
    unchanged: unchanged,
    unknown: unknown,
  );
}

Future<void> importUnifiedYaml(BuildContext context, AppState state) async {
  if (!state.connected || state.metas.isEmpty) {
    showGuiToast(context, '请先连接设备并加载参数表', tone: ToastTone.warn);
    return;
  }
  const group = XTypeGroup(
    label: 'G6618 统一配置',
    extensions: <String>['yaml', 'yml'],
  );
  final session = state.sessionStart;
  final file = await openFile(acceptedTypeGroups: <XTypeGroup>[group]);
  if (file == null) return;
  final text = await file.readAsString();
  if (!context.mounted || !state.connected || state.sessionStart != session) {
    return;
  }
  await confirmYamlImport(context, state, file.name, text);
}

/// 由文件选择和预览共用同一套策略；只提交本次确认的可写差异。
Future<void> confirmYamlImport(
  BuildContext context,
  AppState state,
  String fileName,
  String text,
) async {
  final session = state.sessionStart;
  _YamlScanResult scan;
  try {
    scan = _scanYamlConfig(state, text);
  } catch (e) {
    if (context.mounted) {
      showGuiToast(context, 'YAML 解析失败：$e', tone: ToastTone.error);
    }
    return;
  }
  if (scan.rows.isEmpty) {
    if (context.mounted) {
      showGuiToast(
        context,
        '没有可应用的差异：${scan.skipped} 项跳过，${scan.unchanged} 项未变化',
        tone: ToastTone.warn,
      );
    }
    return;
  }
  if (!context.mounted) return;
  final pidRevision = state.pid?.revision;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => _YamlDiffDialog(
      fileName: fileName,
      rows: scan.rows,
      skipped: scan.skipped,
      unchanged: scan.unchanged,
      unknown: scan.unknown,
    ),
  );
  if (confirmed != true || !context.mounted) return;
  if (!state.connected || session != state.sessionStart) {
    showGuiToast(context, '设备连接已变化，请重新导入', tone: ToastTone.warn);
    return;
  }
  final writable = scan.rows.where((row) => !row.policy.readOnly);
  if (state.supportsPid &&
      writable.any((row) => PidSnapshot.names.contains(row.name)) &&
      (pidRevision == null || state.pid?.revision != pidRevision)) {
    showGuiToast(context, 'PID 版本已变化，请重新导入', tone: ToastTone.warn);
    return;
  }
  for (final row in writable) {
    state.stageParam(row.name, row.meta.ty, row.newRaw);
  }
  final names = writable.map((r) => r.name).toSet();
  final summary = state.stagedSummary(only: names);
  final ok = await state.writeStaged(only: names, pidSource: 5);
  if (!context.mounted) return;
  if (!ok) {
    showGuiToast(
      context,
      'YAML 写入未确认：${faultText(state)}',
      tone: ToastTone.error,
    );
    return;
  }
  showGuiToast(
    context,
    summary.message,
    tone: summary.caution ? ToastTone.warn : ToastTone.success,
  );
}

class _YamlDiffDialog extends StatelessWidget {
  const _YamlDiffDialog({
    required this.fileName,
    required this.rows,
    required this.skipped,
    required this.unchanged,
    required this.unknown,
  });

  final String fileName;
  final List<_YamlImportRow> rows;
  final int skipped;
  final int unchanged;
  final int unknown;

  @override
  Widget build(BuildContext context) {
    final p = GuiPalette.of(context);
    final t = GuiTypeScale.of(context);
    final writable = rows.where((row) => !row.policy.readOnly);
    final summary = WriteSummary(writable.map((row) => row.policy));
    final locked = rows.length - writable.length;
    return AlertDialog(
      backgroundColor: p.bgPanel,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero),
      title: Text(
        '导入 YAML · 差异确认',
        style: t.sectionTitle.copyWith(fontSize: 15),
      ),
      content: SizedBox(
        width: 820,
        height: 470,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              '$fileName  ·  ${writable.length} 项可写  ·  $unchanged 项未变化  ·  ${skipped + locked} 项跳过（未知 $unknown，需重编 $locked）',
              style: t.label.copyWith(fontSize: 10, color: p.fgDim),
            ),
            const SizedBox(height: 6),
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  border: Border.all(color: p.lineDim),
                  color: p.bgBase.withValues(alpha: 0.22),
                ),
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 4,
                  ),
                  itemCount: rows.length,
                  separatorBuilder: (context, index) =>
                      Divider(height: 1, color: p.lineDim),
                  itemBuilder: (context, i) {
                    final row = rows[i];
                    final oldText = row.oldRaw == null
                        ? '—'
                        : '${formatValue(row.meta.ty, row.oldRaw!)} ${row.unit}'
                              .trimRight();
                    final newText =
                        '${formatValue(row.meta.ty, row.newRaw)} ${row.unit}'
                            .trimRight();
                    return Row(
                      children: <Widget>[
                        Expanded(
                          flex: 4,
                          child: Text(
                            row.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: t.dense.copyWith(
                              fontSize: 10,
                              color: p.fgStrong,
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 120,
                          child: Text(
                            oldText,
                            maxLines: 1,
                            textAlign: TextAlign.right,
                            style: t.dense.copyWith(
                              fontSize: 10,
                              color: p.fgMute,
                            ),
                          ),
                        ),
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 6),
                          child: Icon(Icons.arrow_forward, size: 12),
                        ),
                        SizedBox(
                          width: 120,
                          child: Text(
                            newText,
                            maxLines: 1,
                            textAlign: TextAlign.right,
                            style: t.dense.copyWith(
                              fontSize: 10,
                              color: p.accent,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 152,
                          child: Tooltip(
                            message: row.policy.reason,
                            child: Text(
                              row.policy.readOnly
                                  ? '需重编 · 跳过'
                                  : row.policy.summary,
                              textAlign: TextAlign.right,
                              style: t.label.copyWith(
                                fontSize: 11,
                                color: row.policy.retention == Retention.saved
                                    ? p.stNormal
                                    : p.stWarn,
                              ),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
            const SizedBox(height: 7),
            Text(
              '本次提交：${summary.breakdown}。仅 RAM 项断电丢失；需重编项不下发。* R25 需 NT25 固件。COMMIT 会保存设备中其他可保存的 RAM 改动。',
              style: t.label.copyWith(fontSize: 11, color: p.stWarn),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        GuiButton(
          label: '取消',
          onPressed: () => Navigator.of(context).pop(false),
        ),
        GuiButton(
          label: '确认写入',
          variant: GuiButtonVariant.primary,
          onPressed: writable.isEmpty
              ? null
              : () => Navigator.of(context).pop(true),
        ),
      ],
    );
  }
}

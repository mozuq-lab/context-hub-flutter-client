import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../core/repository.dart';
import '../parts.dart';

/// 書き直した数字の並び[next]（新しく足した数字はIDなし）と、書いたときに見ていた並び[seen]。
typedef MetricsEdit = ({List<Metric> seen, List<Metric> next});

/// プロジェクトの数字の並びを編集する（足す・名前や目標を変える・並べ替え・外す）。結果は変更後の並び全体（[MetricsEdit]）。
/// 外した数字の値の記録は残り、同じ数字を戻すことはできない（新しい数字になる）。
class MetricsDialog extends StatefulWidget {
  const MetricsDialog({
    super.key,
    required this.projectTitle,
    required this.metrics,
    this.initial,
    this.max = metricsMax,
    this.nameMaxChars = metricNameChars,
    this.unitMaxChars = metricUnitChars,
    this.valueMax = metricValueMax,
  });
  final String projectTitle;

  /// 今の並び（数字がなければ空）。
  final List<Metric> metrics;

  /// 最初に入れておく、前に書いた並び（`sendWritten`）。nullなら今の並び。
  final List<Metric>? initial;
  final int max, nameMaxChars, unitMaxChars;
  final num valueMax;

  @override
  State<MetricsDialog> createState() => _MetricsDialogState();
}

/// 編集中の1つの数字の欄。
class _MetricRow {
  /// [typed]なら、前に打った目標値を丸めずに入れる。
  _MetricRow(Metric? m, {bool typed = false})
    : id = m?.id,
      up = m?.up ?? true,
      name = TextEditingController(text: m?.name ?? ''),
      unit = TextEditingController(text: m?.unit ?? ''),
      target = TextEditingController(
        text: switch (m?.target) {
          final target? => typed ? metricInput(target) : metricNumber(target),
          _ => '',
        },
      ),
      targetOn = TextEditingController(text: m?.targetOn ?? '');
  final String? id;
  bool up;
  final TextEditingController name, unit, target, targetOn;

  /// 元の目標値（入力の表示を丸めても、変えていなければ元の値のまま送る）。
  num? originalTarget;

  void dispose() {
    name.dispose();
    unit.dispose();
    target.dispose();
    targetOn.dispose();
  }
}

class _MetricsDialogState extends State<MetricsDialog> {
  late final rows = [
    for (final m in widget.initial ?? widget.metrics)
      _MetricRow(m, typed: widget.initial != null)..originalTarget = m.target,
  ];

  @override
  void dispose() {
    for (final r in rows) {
      r.dispose();
    }
    super.dispose();
  }

  String? _text(TextEditingController c) {
    final v = c.text.trim();
    return v.isEmpty ? null : normalizeMetricText(v);
  }

  num? _target(_MetricRow r) {
    final t = r.target.text.trim();
    if (t.isEmpty) return null;
    final original = r.originalTarget;
    if (original != null && t == metricNumber(original)) return original;
    return parseMetricInput(t);
  }

  String? nameProblem(_MetricRow r) {
    final v = _text(r.name);
    if (v == null) return '名前を入れてください。';
    if (!validMetricName(v, widget.nameMaxChars)) {
      return '1行・${widget.nameMaxChars}文字以内で入力してください。';
    }
    final key = metricNameKey(v);
    return rows.where((o) {
              final n = _text(o.name);
              return n != null && metricNameKey(n) == key;
            }).length >
            1
        ? '同じ名前の数字があります。'
        : null;
  }

  String? unitProblem(_MetricRow r) {
    final v = _text(r.unit);
    return v == null || validMetricUnit(v, widget.unitMaxChars)
        ? null
        : '1行・${widget.unitMaxChars}文字以内で入力してください。';
  }

  String? targetProblem(_MetricRow r) {
    if (r.target.text.trim().isEmpty) return null;
    final v = _target(r);
    return v != null && validMetricNumber(v, widget.valueMax)
        ? null
        : '数で入力してください。';
  }

  String? targetOnProblem(_MetricRow r) {
    final v = r.targetOn.text.trim();
    if (v.isEmpty) return null;
    if (!validScheduleDate(v)) return 'YYYY-MM-DDの実在する日で入力してください。';
    return r.target.text.trim().isEmpty ? '目標日には目標値が必要です。' : null;
  }

  bool get valid => rows.every(
    (r) =>
        nameProblem(r) == null &&
        unitProblem(r) == null &&
        targetProblem(r) == null &&
        targetOnProblem(r) == null,
  );

  List<Metric> get result => [
    for (final r in rows)
      Metric(
        id: r.id,
        name: _text(r.name)!,
        unit: _text(r.unit),
        direction: r.up ? 'up' : 'down',
        target: _target(r),
        targetOn: r.targetOn.text.trim().isEmpty
            ? null
            : r.targetOn.text.trim(),
      ),
  ];

  bool get changed {
    if (!valid) return true;
    final next = result;
    if (next.length != widget.metrics.length) return true;
    for (var i = 0; i < next.length; i++) {
      if (next[i] != widget.metrics[i]) return true;
    }
    return false;
  }

  Widget _row(int index) {
    final r = rows[index];
    final tag = r.id ?? 'new-$index';
    return Card(
      key: Key('metric-row-$tag'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 3,
                  child: TextField(
                    key: Key('metric-name-$index'),
                    controller: r.name,
                    decoration: InputDecoration(
                      labelText: '名前',
                      hintText: '例: 原稿',
                      errorText: nameProblem(r),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    key: Key('metric-unit-$index'),
                    controller: r.unit,
                    decoration: InputDecoration(
                      labelText: '単位',
                      hintText: '枚',
                      errorText: unitProblem(r),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                IconButton(
                  tooltip: '上へ',
                  icon: const Icon(Icons.arrow_upward, size: 18),
                  onPressed: index == 0
                      ? null
                      : () => setState(
                          () => rows.insert(index - 1, rows.removeAt(index)),
                        ),
                ),
                IconButton(
                  key: Key('metric-remove-$index'),
                  tooltip: '外す',
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: () =>
                      setState(() => rows.removeAt(index).dispose()),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SegmentedButton<bool>(
                  key: Key('metric-direction-$index'),
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: true, label: Text('増やす')),
                    ButtonSegment(value: false, label: Text('減らす')),
                  ],
                  selected: {r.up},
                  onSelectionChanged: (v) => setState(() => r.up = v.first),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    key: Key('metric-target-$index'),
                    controller: r.target,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                      signed: true,
                    ),
                    decoration: InputDecoration(
                      labelText: '目標値（任意）',
                      errorText: targetProblem(r),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    key: Key('metric-target-on-$index'),
                    controller: r.targetOn,
                    decoration: InputDecoration(
                      labelText: '目標日（任意）',
                      hintText: 'YYYY-MM-DD',
                      errorText: targetOnProblem(r),
                      errorMaxLines: 2,
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final removed = widget.metrics
        .where((m) => !rows.any((r) => r.id == m.id))
        .toList();
    return HubAlertDialog(
      key: const Key('metrics-dialog'),
      title: const Text('追っている数字'),
      onClose: () => Navigator.pop(context),
      content: SizedBox(
        width: 640,
        child: DialogScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.projectTitle,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Text(
                '原稿の枚数・残りの件数など、進み具合を表す数字を${widget.max}つまで置けます。値は自分で記録します（AIはメモから拾いません）。',
                style: noteStyle(context),
              ),
              const SizedBox(height: 10),
              for (var i = 0; i < rows.length; i++) _row(i),
              ...overLimit(context, '数字', rows.length, widget.max, 'つ'),
              if (rows.length < widget.max)
                TextButton.icon(
                  key: const Key('metric-add'),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('数字を足す'),
                  onPressed: () => setState(() => rows.add(_MetricRow(null))),
                ),
              if (removed.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    '外す数字: ${removed.map((m) => m.name).join('、')}（記録した値は残りますが、画面には出なくなります）',
                    key: const Key('metrics-removed'),
                    style: noteStyle(context),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('やめる'),
        ),
        FilledButton(
          key: const Key('metrics-submit'),
          onPressed: valid && changed && rows.length <= widget.max
              ? () => Navigator.pop<MetricsEdit>(context, (
                  seen: widget.metrics,
                  next: result,
                ))
              : null,
          child: const Text('依頼する'),
        ),
      ],
    );
  }
}

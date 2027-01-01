import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../core/repository.dart';
import '../labels.dart' show dayOffsetLabel;
import '../parts.dart';

/// 値の入力。[value]がnullならその日の値を取り消す。
typedef MetricValueInput = ({String on, num? value, String? note});

/// 数字に値を記録する（同じ日の値は書き直す）。選んだ日に値があれば、取り消すこともできる。
class MetricValueDialog extends StatefulWidget {
  const MetricValueDialog({
    super.key,
    required this.summary,
    this.initial,
    this.noteMaxChars = metricNoteChars,
    this.valueMax = metricValueMax,
  });

  /// 数字と、今までの値。
  final MetricSummary summary;

  /// 最初に入れておく、前に書いた内容（`sendWritten`）。nullなら今日の値。
  final MetricValueInput? initial;
  final int noteMaxChars;
  final num valueMax;

  @override
  State<MetricValueDialog> createState() => _MetricValueDialogState();
}

class _MetricValueDialogState extends State<MetricValueDialog> {
  late final on = TextEditingController(text: widget.initial?.on ?? hubToday());
  final value = TextEditingController(), note = TextEditingController();

  @override
  void initState() {
    super.initState();
    if (widget.initial case final initial?) {
      edited = true;
      value.text = initial.value == null ? '' : metricInput(initial.value!);
      note.text = initial.note ?? '';
    }
    _fill();
  }

  @override
  void dispose() {
    on.dispose();
    value.dispose();
    note.dispose();
    super.dispose();
  }

  /// 選んだ日の値（なければnull）。
  MetricPoint? get existing =>
      widget.summary.series.where((p) => p.on == on.text.trim()).firstOrNull;

  /// 値・ひとことを本人が書き換えたか（書き換えた後は、日付を変えても欄を上書きしない）。
  bool edited = false;

  /// 最後に欄を入れた日付。
  String? filledOn;

  /// 選んだ日が変わったら、その日の値とひとこと（なければ空）を欄に入れる。本人が書いた値は消さない。
  void _fill() {
    final day = on.text.trim();
    if (!validScheduleDate(day) || day == filledOn) return;
    filledOn = day;
    if (edited) return;
    final p = existing;
    value.text = p == null ? '' : metricNumber(p.value);
    note.text = p?.note ?? '';
  }

  String? get onProblem {
    final v = on.text.trim();
    if (!validScheduleDate(v)) return 'YYYY-MM-DDの実在する日で入力してください。';
    return v.compareTo(hubToday()) > 0 ? '今日までの日を選んでください。' : null;
  }

  num? get valueOf {
    final t = value.text.trim();
    final p = existing;
    // 表示を丸めた値をそのまま送り直さないよう、変えていなければ元の値を使う。
    if (p != null && t == metricNumber(p.value)) return p.value;
    return parseMetricInput(t);
  }

  String? get valueProblem {
    if (value.text.trim().isEmpty) return null;
    final v = valueOf;
    return v != null && validMetricNumber(v, widget.valueMax)
        ? null
        : '数で入力してください。';
  }

  String? get noteValue =>
      note.text.trim().isEmpty ? null : normalizeMetricText(note.text);
  String? get noteProblem {
    final v = noteValue;
    return v == null || validMetricNote(v, widget.noteMaxChars)
        ? null
        : '1行・${widget.noteMaxChars}文字以内で入力してください。';
  }

  @override
  Widget build(BuildContext context) {
    final metric = widget.summary.metric, p = existing;
    final v = valueOf;
    final valid =
        onProblem == null &&
        value.text.trim().isNotEmpty &&
        valueProblem == null &&
        noteProblem == null;
    final changed = p == null || p.value != v || p.note != noteValue;
    final recent = widget.summary.series.reversed.take(5).toList();
    return HubAlertDialog(
      key: const Key('metric-value-dialog'),
      title: Text('${metric.name}の値を記録'),
      onClose: () => Navigator.pop(context),
      content: SizedBox(
        width: 480,
        child: DialogScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(widget.summary.label, style: noteStyle(context)),
              const SizedBox(height: 12),
              TextField(
                key: const Key('metric-value-on'),
                controller: on,
                decoration: InputDecoration(
                  labelText: '日付',
                  hintText: 'YYYY-MM-DD',
                  errorText: onProblem,
                ),
                onChanged: (_) => setState(_fill),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                children: [
                  for (final (label, days) in const [('今日', 0), ('昨日', -1)])
                    if (addScheduleDays(hubToday(), days) case final day)
                      ActionChip(
                        key: Key('metric-value-on-$days'),
                        label: Text(dayOffsetLabel(label, days)),
                        onPressed: () => setState(() {
                          on.text = day;
                          _fill();
                        }),
                      ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                key: const Key('metric-value-value'),
                controller: value,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                  signed: true,
                ),
                decoration: InputDecoration(
                  labelText:
                      '値${metric.unit == null ? '' : '（${metric.unit}）'}',
                  errorText: valueProblem,
                ),
                onChanged: (_) => setState(() => edited = true),
              ),
              const SizedBox(height: 10),
              TextField(
                key: const Key('metric-value-note'),
                controller: note,
                decoration: InputDecoration(
                  counterText:
                      '${note.text.trim().length}/${widget.noteMaxChars}',
                  labelText: 'ひとこと（任意）',
                  errorText: noteProblem,
                ),
                onChanged: (_) => setState(() => edited = true),
              ),
              if (p != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    'この日には${metricNumber(p.value)}${metric.unit ?? ''}が記録されています。依頼すると書き直します。',
                    style: noteStyle(context),
                  ),
                ),
              if (recent.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text('最近の値', style: Theme.of(context).textTheme.labelMedium),
                for (final r in recent)
                  Text(
                    '${r.on}: ${metricNumber(r.value)}${metric.unit ?? ''}${r.note == null ? '' : '「${r.note}」'}',
                    style: noteStyle(context),
                  ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (p != null && onProblem == null)
          TextButton(
            key: const Key('metric-value-clear'),
            onPressed: () => Navigator.pop<MetricValueInput>(context, (
              on: on.text.trim(),
              value: null,
              note: null,
            )),
            child: const Text('この日の値を取り消す'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('やめる'),
        ),
        FilledButton(
          key: const Key('metric-value-submit'),
          onPressed: valid && changed
              ? () => Navigator.pop<MetricValueInput>(context, (
                  on: on.text.trim(),
                  value: v,
                  note: noteValue,
                ))
              : null,
          child: const Text('依頼する'),
        ),
      ],
    );
  }
}

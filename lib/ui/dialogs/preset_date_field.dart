import 'package:flutter/material.dart';

import '../../core/decision_checks.dart' show addMonthsClamped;
import '../../core/models.dart';
import '../parts.dart';

/// 先の日付を1つ選ぶ欄。付けない・既定の候補（今日から1か月後・3か月後など）・日付を選ぶ。
/// 答え合わせの日と、休止したプロジェクトの再開を考える日で共有する。明日から[maxDays]日以内だけを選べる。
/// [prefix]は部品のキーの頭。[noneLabel]がnullなら「付けない」を出さず、既定の候補から選ばせる。
class PresetDateField extends StatelessWidget {
  const PresetDateField({
    super.key,
    required this.prefix,
    required this.value,
    required this.months,
    required this.maxDays,
    required this.onChanged,
    required this.label,
    required this.help,
    this.noneLabel = '付けない',
    this.note,
  });
  final String prefix;

  /// 選んだ日（YYYY-MM-DD）。付けないならnull。
  final String? value;
  final List<int> months;
  final int maxDays;
  final ValueChanged<String?> onChanged;

  /// 欄の見出しと、日付の選択の題。
  final String label, help;
  final String? noneLabel;

  /// 日付を選んでいる間だけ下に添える説明。
  final String? note;

  @override
  Widget build(BuildContext context) {
    final today = hubToday(), last = addScheduleDays(today, maxDays);
    final presets = [
      for (final m in months)
        if (addMonthsClamped(today, m) case final date
            when date.compareTo(today) > 0 && date.compareTo(last) <= 0)
          (label: '$mか月後', date: date),
    ];
    final custom = value != null && !presets.any((p) => p.date == value);
    Future<void> pick() async {
      final first = DateTime.parse(addScheduleDays(today, 1)),
          end = DateTime.parse(last);
      final current = value != null ? DateTime.parse(value!) : first;
      final picked = await showDatePicker(
        context: context,
        initialDate: current.isBefore(first) || current.isAfter(end)
            ? first
            : current,
        currentDate: DateTime.parse(today),
        firstDate: first,
        lastDate: end,
        helpText: help,
      );
      if (picked != null) onChanged(scheduleDate(picked));
    }

    return Column(
      key: Key('$prefix-date'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        fieldLabel(context, label),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (noneLabel case final none?)
              ChoiceChip(
                key: Key('$prefix-none'),
                label: Text(none),
                selected: value == null,
                onSelected: (_) => onChanged(null),
              ),
            for (final p in presets)
              ChoiceChip(
                key: Key('$prefix-${p.label}'),
                label: Text('${p.label}（${p.date}）'),
                selected: value == p.date,
                onSelected: (_) => onChanged(p.date),
              ),
            ChoiceChip(
              key: Key('$prefix-pick'),
              label: Text(custom ? value! : '日付を選ぶ…'),
              selected: custom,
              onSelected: (_) => pick(),
            ),
          ],
        ),
        if (value != null)
          if (note case final text?) fieldNote(context, text, top: 8),
      ],
    );
  }
}

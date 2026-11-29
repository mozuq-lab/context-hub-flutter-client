import 'package:flutter/material.dart';

import '../../core/models.dart';

/// 日付の欄に、今日からの日数で入れる札（表示と日数）。
const scheduleDayOffsets = [
  ('今日', 0),
  ('明日', 1),
  ('3日後', 3),
  ('1週間後', 7),
  ('2週間後', 14),
  ('30日後', 30),
];

/// 日付の形式の誤り。空（付けない）と正しい日付はnull。
String? scheduleDateProblem(String text) {
  final value = text.trim();
  return value.isEmpty || validScheduleDate(value)
      ? null
      : 'YYYY-MM-DDの実在する日で入力してください（2000〜2099年）。';
}

/// 日付（YYYY-MM-DD）の入力欄と、今日からの日数で入れる札。日付は本人が選び、AIは推測しない。
///
/// 期日と見直す日の画面と、次の一手を追加する画面で使う。入力は[controller]が持ち、変わるたびに[onChanged]を呼ぶ。
/// 部品のキーは[keyPrefix]（入力欄）、`<keyPrefix>-clear`（外す）、`<keyPrefix>-<日数>`（札）。
class ScheduleDateField extends StatelessWidget {
  const ScheduleDateField({
    super.key,
    required this.keyPrefix,
    required this.label,
    required this.help,
    required this.controller,
    required this.onChanged,
    this.offsets = scheduleDayOffsets,
  });
  final String keyPrefix, label, help;
  final TextEditingController controller;
  final VoidCallback onChanged;
  final List<(String, int)> offsets;

  @override
  Widget build(BuildContext context) {
    final today = hubToday();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          key: Key(keyPrefix),
          controller: controller,
          decoration: InputDecoration(
            labelText: label,
            hintText: 'YYYY-MM-DD',
            helperText: help,
            helperMaxLines: 2,
            errorText: scheduleDateProblem(controller.text),
            suffixIcon: controller.text.isEmpty
                ? null
                : IconButton(
                    key: Key('$keyPrefix-clear'),
                    tooltip: '外す',
                    icon: const Icon(Icons.clear),
                    onPressed: () {
                      controller.clear();
                      onChanged();
                    },
                  ),
          ),
          onChanged: (_) => onChanged(),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final (label, days) in offsets)
              ActionChip(
                key: Key('$keyPrefix-$days'),
                label: Text(label),
                onPressed: () {
                  controller.text = addScheduleDays(today, days);
                  onChanged();
                },
              ),
          ],
        ),
      ],
    );
  }
}

/// 定例の繰り返しを選ぶ札（なし・毎日・毎週など）。期日がなければ選べない（[enabled]がfalse）。
///
/// [extra]は、選べる札にない繰り返し（今の項目に付いているもの）を選択肢に足す。
/// 部品のキーは`<keyPrefix>-none`と`<keyPrefix>-<単位>-<間隔>`。
class RepeatChips extends StatelessWidget {
  const RepeatChips({
    super.key,
    required this.keyPrefix,
    required this.selected,
    required this.enabled,
    required this.onChanged,
    this.extra,
  });
  final String keyPrefix;
  final RepeatRule? selected, extra;
  final bool enabled;
  final ValueChanged<RepeatRule?> onChanged;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 6,
    runSpacing: 6,
    children: [
      ChoiceChip(
        key: Key('$keyPrefix-none'),
        label: const Text('なし'),
        selected: selected == null,
        onSelected: (_) => onChanged(null),
      ),
      for (final r in {...RepeatRule.choices, ?extra})
        ChoiceChip(
          key: Key('$keyPrefix-${r.unit}-${r.every}'),
          label: Text(r.label),
          selected: selected == r,
          // 期日がなければ繰り返しは付けられない。
          onSelected: enabled ? (_) => onChanged(r) : null,
        ),
    ],
  );
}

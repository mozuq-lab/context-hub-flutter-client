import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../labels.dart' show dayChoiceLabel;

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
                label: Text(
                  days > 1
                      ? label
                      : dayChoiceLabel(label, addScheduleDays(today, days)),
                ),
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
/// [weekdays]なら、曜日の指定（「平日」と「曜日を選ぶ」）も選べる。曜日を指定した繰り返しを選んでいる間は、
/// 月〜日の札を下に出し、押すたびにその曜日を足す・外す（1つは残す）。「曜日を選ぶ」を押すと、[anchor]（期日。なければ今日）の曜日から始める。
/// 部品のキーは`<keyPrefix>-none`、`<keyPrefix>-<単位>-<間隔>`、`<keyPrefix>-workdays`（平日）、
/// `<keyPrefix>-weekdays`（曜日を選ぶ）、`<keyPrefix>-weekday-<1〜7>`（月〜日）。
class RepeatChips extends StatelessWidget {
  const RepeatChips({
    super.key,
    required this.keyPrefix,
    required this.selected,
    required this.enabled,
    required this.onChanged,
    this.extra,
    this.weekdays = false,
    this.anchor,
  });
  final String keyPrefix;
  final RepeatRule? selected, extra;
  final bool enabled, weekdays;
  final String? anchor;
  final ValueChanged<RepeatRule?> onChanged;

  @override
  Widget build(BuildContext context) {
    final days = weekdays ? selected?.weekdays : null,
        // 曜日を選べないとき（対応していない本体）に付いている曜日の指定は、そのままの札として示す。
        other = extra != null && (extra!.weekdays == null || !weekdays)
        ? extra
        : null;
    Widget chip(RepeatRule r, {String? key}) => ChoiceChip(
      key: Key(
        key ??
            '$keyPrefix-${r.unit}-${r.every}${r.weekdays == null ? '' : '-${r.weekdays!.join()}'}',
      ),
      label: Text(r.label),
      selected: selected == r,
      // 期日がなければ繰り返しは付けられない。
      onSelected: enabled ? (_) => onChanged(r) : null,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            ChoiceChip(
              key: Key('$keyPrefix-none'),
              label: const Text('なし'),
              selected: selected == null,
              onSelected: (_) => onChanged(null),
            ),
            for (final r in {...RepeatRule.choices, ?other}) ...[
              chip(r),
              // 平日は、毎日の次に置く。
              if (weekdays && r == RepeatRule.choices.first)
                chip(RepeatRule.workdays, key: '$keyPrefix-workdays'),
            ],
            if (weekdays)
              ChoiceChip(
                key: Key('$keyPrefix-weekdays'),
                label: const Text('曜日を選ぶ'),
                // 平日も曜日の指定なので、曜日の札を出している間はこちらも選ばれた形にする（平日の札と並んで点く）。
                selected: days != null,
                onSelected: enabled
                    ? (_) => onChanged(
                        days != null
                            ? selected
                            : RepeatRule.onWeekdays([
                                scheduleWeekday(anchor ?? hubToday()),
                              ]),
                      )
                    : null,
              ),
          ],
        ),
        if (days != null) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (var d = 1; d <= 7; d++)
                FilterChip(
                  key: Key('$keyPrefix-weekday-$d'),
                  label: Text(RepeatRule.weekdayNames[d - 1]),
                  showCheckmark: false,
                  selected: days.contains(d),
                  onSelected: enabled
                      ? (on) {
                          final next = {...days};
                          on ? next.add(d) : next.remove(d);
                          // 曜日は1つは残す（外すときは「なし」やほかの繰り返しを選ぶ）。
                          if (next.isNotEmpty) {
                            onChanged(RepeatRule.onWeekdays(next));
                          }
                        }
                      : null,
                ),
            ],
          ),
        ],
      ],
    );
  }
}

/// 繰り返しの札の下に添える説明。期日がなければ選べないこと、選ぶと何が起きるかを示す。
String repeatHelp({required bool hasDue, RepeatRule? repeat, bool monthNote = false}) =>
    !hasDue
    ? '繰り返しは期日を入れると選べます。'
    : repeat?.weekdays != null
    ? '選んだ曜日ごとに回が来ます。期日は、選んだ曜日の最初の日に合わせます。「今回を完了」「今回を見送る」で期日が次の曜日へ進み、項目は欄に残ります。'
    : '繰り返しを付けると、「今回を完了」「今回を見送る」で期日が次の回へ進み、項目は欄に残ります。${monthNote ? '毎月は期日の日を覚えます（短い月は月末）。' : ''}';

/// 期日の「必ず」「目安」を選ぶ札（なし・必ず・目安）。期日がなければ選べない（[enabled]がfalse）。
/// 部品のキーは`<keyPrefix>-none`・`<keyPrefix>-firm`・`<keyPrefix>-soft`。
class FirmnessChips extends StatelessWidget {
  const FirmnessChips({
    super.key,
    required this.keyPrefix,
    required this.selected,
    required this.enabled,
    required this.onChanged,
  });
  final String keyPrefix;
  final String? selected;
  final bool enabled;
  final ValueChanged<String?> onChanged;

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
      for (final f in dueFirmnesses)
        ChoiceChip(
          key: Key('$keyPrefix-$f'),
          label: Text(dueFirmnessLabels[f]!),
          selected: selected == f,
          onSelected: enabled ? (_) => onChanged(f) : null,
        ),
    ],
  );
}

/// 「必ず」「目安」の札の下に添える説明。
String firmnessHelp({required bool hasDue, String? firmness}) => !hasDue
    ? '「必ず」「目安」は期日を入れると選べます。'
    : switch (firmness) {
        'firm' => '人や外部と約束した締め切りです。過ぎた日・その日になると期日の欄の先頭に出し、2件重なる日は「期日が重なる日」にします。',
        'soft' => '自分で決めた目安の日です。過ぎても期日を過ぎたものには数えず、「目安を過ぎた N件」の1行にまとめます。',
        _ => '付けなければ今までどおりの期日です。人と約束した締め切りは「必ず」、自分で決めた日は「目安」にできます。',
      };

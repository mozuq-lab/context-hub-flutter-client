import 'package:flutter/material.dart';

import '../../core/due_load.dart';
import '../../core/models.dart';
import '../parts.dart';
import 'schedule_fields.dart';

/// NOWの項目に期日と次に見直す日を付ける画面。日付は本人が選び、AIは推測しない。
class ScheduleDialog extends StatefulWidget {
  const ScheduleDialog({
    super.key,
    required this.item,
    this.repeatSupported = false,
    this.weekdaysSupported = false,
    this.firmnessSupported = false,
    this.load,
    this.scope,
  });
  final NowItemRef item;

  /// 期日が重なる日の数え方と今の重なり（本体が数え方を書いていなければnull）。期日を選んだ日の件数と手間を示す。
  final DueLoad? load;

  /// 項目の置き場（プロジェクトIDかプロジェクト未定）。重なりの数えからこの項目自身を除くのに使う。
  final String? scope;

  /// 本体が繰り返し（定例）に対応している。対応していなければ選ばせない。
  final bool repeatSupported;

  /// 本体が、繰り返しの曜日の指定（平日・月水金など）に対応している。
  final bool weekdaysSupported;

  /// 本体が期日の「必ず」「目安」に対応している。対応していなければ選ばせない。
  final bool firmnessSupported;
  @override
  State<ScheduleDialog> createState() => _ScheduleDialogState();
}

class _ScheduleDialogState extends State<ScheduleDialog> {
  late final due = TextEditingController(text: widget.item.due ?? ''),
      review = TextEditingController(text: widget.item.reviewAfter ?? '');
  late RepeatRule? repeat = widget.item.repeat;
  late String? firmness = widget.item.due == null ? null : widget.item.firmness;

  @override
  void dispose() {
    due.dispose();
    review.dispose();
    super.dispose();
  }

  String? value(TextEditingController c) =>
      c.text.trim().isEmpty ? null : c.text.trim();
  String? problem(TextEditingController c) => scheduleDateProblem(c.text);

  Widget field(
    String key,
    String label,
    String help,
    TextEditingController c, {
    VoidCallback? onChanged,
  }) => ScheduleDateField(
    keyPrefix: 'schedule-$key',
    label: label,
    help: help,
    controller: c,
    onChanged: () => setState(onChanged ?? () {}),
  );

  /// 期日を変えたとき。消したら繰り返しの選択も外し（入れ直したときに前の選択が黙って戻らない）、
  /// 曜日を指定した繰り返しを選んでいれば、新しい期日をその曜日の最初の日に合わせる。
  void dueChanged() {
    final on = value(due), days = repeat?.weekdays;
    if (on == null) {
      if (widget.repeatSupported) repeat = null;
      if (widget.firmnessSupported) firmness = null;
    } else if (widget.repeatSupported && days != null && problem(due) == null) {
      final aligned = alignToWeekdays(on, days);
      if (aligned != on) due.text = aligned;
    }
  }

  /// 選んだ期日の日の件数と手間の合計。重なる日になるなら、近くの空いている日を選べるように示す。
  List<Widget> loadHint(String? on, RepeatRule? repeat, {bool firm = false}) {
    final load = widget.load, scope = widget.scope;
    if (load == null || scope == null || on == null || problem(due) != null) {
      return const [];
    }
    final p = dueLoadPlacement(
      load,
      on,
      scope,
      widget.item,
      repeat: repeat,
      firm: firm,
    );
    if (p == null) return const [];
    final hours = p.hours > 0 ? '・手間 約${hoursLabel(p.hours)}' : '';
    final scheme = Theme.of(context).colorScheme;
    return [
      const SizedBox(height: 8),
      Text(
        p.crowded
            ? '${dateWithWeekday(on)}はこの項目を入れて${p.count}件$hoursになり、期日が重なる日です（目安: 1日${load.settings.maxItems}件・${hoursLabel(load.settings.maxHours)}まで）。${p.firm >= load.settings.firmCrowded ? '「必ず」の期日が${p.firm}件重なります。' : ''}'
            : p.others == 0
            ? '${dateWithWeekday(on)}にほかの期日はありません。'
            : '${dateWithWeekday(on)}はこの項目を入れて${p.count}件$hoursです。',
        key: const Key('schedule-load'),
        style: TextStyle(fontSize: 12, color: p.crowded ? scheme.error : null),
      ),
      if (p.free.isNotEmpty) ...[
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            const Text('近くの空いている日:', style: TextStyle(fontSize: 12)),
            for (final d in p.free)
              ActionChip(
                key: Key('schedule-load-free-$d'),
                label: Text(dateWithWeekday(d)),
                onPressed: () => setState(() {
                  due.text = d;
                  dueChanged();
                }),
              ),
          ],
        ),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final nextDue = value(due), nextReview = value(review);
    // 繰り返しは期日があるときだけ付く。期日を外すと繰り返しも外れる。
    final nextRepeat = nextDue == null
        ? null
        : widget.repeatSupported
        ? repeat
        : widget.item.repeat;
    // 必ず・目安も期日があるときだけ付く。
    final current = widget.item.due == null ? null : widget.item.firmness;
    final nextFirmness = nextDue == null
        ? null
        : widget.firmnessSupported
        ? firmness
        : current;
    final valid = problem(due) == null && problem(review) == null,
        changed =
            nextDue != widget.item.due ||
            nextReview != widget.item.reviewAfter ||
            nextRepeat != widget.item.repeat ||
            nextFirmness != current,
        clearing = nextDue == null && nextReview == null;
    return HubAlertDialog(
      title: const Text('期日と次に見直す日'),
      onClose: () => Navigator.pop(context),
      content: SizedBox(
        width: 520,
        child: DialogScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.item.display,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 16),
              field(
                'due',
                '期日（任意）',
                widget.repeatSupported
                    ? '過ぎた・今日・7日以内になると「次の一手」の先頭に出ます。毎日・毎週などの定例は、期日が来た回だけを出します。'
                    : '過ぎた・今日・7日以内になると「次の一手」の先頭に出ます。',
                due,
                onChanged: dueChanged,
              ),
              ...loadHint(nextDue, nextRepeat, firm: nextFirmness == 'firm'),
              if (widget.repeatSupported) ...[
                const SizedBox(height: 14),
                const Text('繰り返し（定例）', style: TextStyle(fontSize: 13)),
                const SizedBox(height: 6),
                RepeatChips(
                  keyPrefix: 'schedule-repeat',
                  selected: nextRepeat,
                  extra: widget.item.repeat,
                  enabled: nextDue != null,
                  weekdays: widget.weekdaysSupported,
                  anchor: problem(due) == null ? nextDue : null,
                  onChanged: (r) => setState(() {
                    repeat = r;
                    // 曜日を選んだら、期日をその曜日の最初の日に合わせる（平日の定例が土曜から始まらないように）。
                    final days = r?.weekdays, on = value(due);
                    if (days != null && on != null && problem(due) == null) {
                      due.text = alignToWeekdays(on, days);
                    }
                  }),
                ),
                const SizedBox(height: 4),
                Text(
                  repeatHelp(
                    hasDue: nextDue != null,
                    repeat: nextRepeat,
                    monthNote: true,
                  ),
                  key: const Key('schedule-repeat-help'),
                  style: const TextStyle(fontSize: 12),
                ),
              ],
              if (widget.firmnessSupported) ...[
                const SizedBox(height: 14),
                const Text('期日の重み', style: TextStyle(fontSize: 13)),
                const SizedBox(height: 6),
                FirmnessChips(
                  keyPrefix: 'schedule-firmness',
                  selected: nextFirmness,
                  enabled: nextDue != null,
                  onChanged: (f) => setState(() => firmness = f),
                ),
                const SizedBox(height: 4),
                Text(
                  firmnessHelp(hasDue: nextDue != null, firmness: nextFirmness),
                  key: const Key('schedule-firmness-help'),
                  style: const TextStyle(fontSize: 12),
                ),
              ],
              const SizedBox(height: 18),
              field(
                'review',
                '次に見直す日（任意）',
                'その日までは「次の一手」の末尾にたたみます。期日が近ければたたみません。',
                review,
              ),
              const SizedBox(height: 14),
              const Text(
                '日付はMac miniが処理すると現状とHOMEに反映されます。原文とAIの読み取り結果は変わりません。',
                style: TextStyle(fontSize: 12),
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
          key: const Key('schedule-save'),
          onPressed: valid && changed
              ? () => Navigator.pop(context, (
                  due: nextDue,
                  reviewAfter: nextReview,
                  repeat: widget.repeatSupported ? nextRepeat : null,
                  firmness: nextFirmness,
                ))
              : null,
          child: Text(clearing ? '日付を外す' : '依頼する'),
        ),
      ],
    );
  }
}

import 'package:flutter/material.dart';

import '../../core/due_load.dart';
import '../../core/intake_features.dart' show unassignedScope;
import '../../core/models.dart';
import '../parts.dart';
import '../theme.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'item_detail_page.dart';

/// 期日が重なる日（本体の`due_load`と同じ数え方）。ホーム・「次の一手」・週次レビューの欄。
/// 期日を付ける画面の見通しは`schedule_dialog.dart`（[dueLoadPlacement]）。
extension HubDueLoad on HubViewState {
  /// 今日からの日ごとの重なり。本体が数え方を書いていなければnull（欄を出さない）。
  DueLoad? get dueLoadToday => dueLoadOf(repo, hubToday());

  /// 重なりの判定の目安と、手間の数え方の説明（本体のcrowdedSectionと同じ）。
  String dueLoadNote(DueLoad load) {
    final hours = [
      for (final e in itemEfforts)
        '${itemEffortLabels[e]}=${hoursLabel(load.settings.effortHours[e]!)}',
    ].join('・');
    return '${load.rule}です（手間は$hoursとして足し、毎日・平日の定例は数えません）。ずらせる項目は「…」の「期日・見直す日」で付け直してください。';
  }

  /// 1日に数えた項目の行の文（置き場・本文・手間・定例の次の回）。
  String dueLoadItemLine(DueLoadItem x) => [
    x.scope == unassignedScope
        ? 'プロジェクト未定'
        : repo.projects[x.scope]?.title ?? x.scope,
    x.item.display,
  ].join('・');

  String dueLoadItemNote(DueLoadItem x) => [
    if (itemEffortLabels[x.item.effort] case final effort?) '手間 $effort',
    if (x.round) '定例の次の回',
  ].join('・');

  /// 1日の項目を並べた面（項目を押すと詳細を開く）。
  Widget dueLoadDayCard(DueLoadDay d, {required String keyPrefix}) =>
      groupCard(key: Key('$keyPrefix-${d.date}'), [
        ListTile(
          dense: true,
          title: Text(
            '${dateWithWeekday(d.date)} ${d.label}',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
        for (final x in d.items)
          ListTile(
            dense: true,
            title: Text(
              dueLoadItemLine(x),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: dueLoadItemNote(x).isEmpty
                ? null
                : Text(dueLoadItemNote(x)),
            trailing: const Icon(Icons.chevron_right, size: 20),
            onTap: () => openItemDetail(x.scope, x.item),
          ),
      ]);

  /// 今日から数える日ごとの件数の帯。重なる日は色を変える。
  Widget dueLoadStrip(DueLoad load) {
    final scheme = Theme.of(context).colorScheme;
    return Wrap(
      key: const Key('due-load-strip'),
      spacing: 4,
      runSpacing: 4,
      children: [
        for (final d in load.days)
          Tooltip(
            message: '${dateWithWeekday(d.date)} ${d.label}',
            child: Container(
              key: Key('due-load-day-${d.date}'),
              width: 44,
              padding: const EdgeInsets.symmetric(vertical: 4),
              decoration: BoxDecoration(
                color: d.crowded
                    ? scheme.errorContainer
                    : d.count > 0
                    ? scheme.secondaryContainer
                    : scheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(hubRadiusSmall),
              ),
              child: Column(
                children: [
                  Text(
                    '${d.date.substring(5).replaceFirst('-', '/')}'
                    '（${RepeatRule.weekdayNames[scheduleWeekday(d.date) - 1]}）',
                    style: const TextStyle(fontSize: 10),
                  ),
                  Text(
                    '${d.count}',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: d.crowded ? scheme.onErrorContainer : null,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  /// ホームの欄: 重なる日があるときだけ、日と件数を並べる（押すと「次の一手」を開く）。
  List<Widget> dueLoadHome() {
    final load = dueLoadToday;
    final crowded = load?.crowded ?? const <DueLoadDay>[];
    if (crowded.isEmpty) return const [];
    return [
      sectionHeading(
        '期日が重なる日（${crowded.length}日）',
        key: const Key('home-due-load'),
        note: '${load!.rule}です。ずらせる項目は「次の一手」で期日を付け直してください。',
      ),
      groupCard([
        for (final d in crowded.take(HubViewState.homeUnassigned))
          ListTile(
            key: Key('home-due-load-${d.date}'),
            dense: true,
            title: Text(dateWithWeekday(d.date)),
            subtitle: Text(d.label),
            trailing: const Icon(Icons.chevron_right, size: 20),
            onTap: () {
              nextSection = 'next';
              widget.onNavigate('next');
            },
          ),
      ]),
      const SizedBox(height: 12),
    ];
  }

  /// 「次の一手」の欄: 重なる日があるときだけ、日ごとの件数の帯と、重なる日の項目を並べる。
  List<Widget> dueLoadNext() {
    final load = dueLoadToday;
    final crowded = load?.crowded ?? const <DueLoadDay>[];
    if (crowded.isEmpty) return const [];
    return [
      sectionHeading(
        '期日が重なる日（${crowded.length}日）',
        key: const Key('next-due-load'),
        note: dueLoadNote(load!),
      ),
      dueLoadStrip(load),
      const SizedBox(height: 8),
      for (final d in crowded) dueLoadDayCard(d, keyPrefix: 'next-due-load'),
    ];
  }
}

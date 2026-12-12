import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../core/repository.dart';
import '../dialogs/revisit_dialog.dart';
import '../parts.dart';
import 'hub_common.dart';
import 'hub_view.dart';

/// ホームの「今日読み返す」（本体のHOMEと同じ。本人が「また読む日」を付けた記録のうち、その日が来たもの）。
extension HubRevisits on HubViewState {
  /// 予約した日・ひとこと・過ぎた日数の行（本体のrevisitSectionと同じ言い方）。
  String revisitLine(DueRevisit d) {
    final overdue =
        repo.intakeFeatures.revisitLimits?.overdueDays ?? revisitOverdueDays;
    final late = d.overdueDays >= overdue
        ? '・${d.overdueDays}日過ぎています'
        : d.overdueDays > 0
        ? '・${d.overdueDays}日前の予約日'
        : '';
    final note = d.revisit.note == null ? '' : '「${d.revisit.note}」';
    return '${d.reservedOn}に予約$note$late';
  }

  List<Widget> revisitHome() {
    final limits = repo.intakeFeatures.revisitLimits;
    if (!repo.intakeFeatures.revisits || limits == null) return const [];
    final (:due, :upcoming, :missing) = repo.dueRevisits(hubToday());
    if (due.isEmpty && missing == 0) return const [];
    return [
      sectionHeading(
        '今日読み返す（${due.length}件）',
        key: const Key('home-revisits'),
        note: '「また読む日」を付けた記録です。読んだら「読んだ」で外し、まだなら日を進めてください。',
      ),
      if (due.isNotEmpty)
        groupCard([
          for (final d in revisitsExpanded ? due : due.take(limits.homeLimit))
            ListTile(
              key: Key('home-revisit-${d.revisit.inputId}'),
              dense: true,
              title: Text(
                d.latest.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                revisitLine(d),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: () => openRecordFrom(context, d.record),
              trailing: _revisitActions(d),
            ),
        ]),
      if (due.length > limits.homeLimit)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: const Key('home-revisits-more'),
            onPressed: () =>
                refresh(() => revisitsExpanded = !revisitsExpanded),
            child: Text(
              revisitsExpanded
                  ? '先頭の${limits.homeLimit}件だけにする'
                  : 'ほか${due.length - limits.homeLimit}件もすべて表示',
            ),
          ),
        ),
      if (missing > 0)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            '元の記録が見つからない予約が$missing件あります。同期を待ってください。',
            key: const Key('home-revisits-missing'),
            style: noteStyle(context),
          ),
        ),
      const SizedBox(height: 12),
    ];
  }

  Widget _revisitActions(DueRevisit d) {
    final inputId = d.revisit.inputId;
    if (repo.revisitRequestIdFor(inputId) != null) {
      return Text('依頼済み', style: noteStyle(context));
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextButton(
          key: Key('home-revisit-read-$inputId'),
          onPressed: busy
              ? null
              : () => sendRecordRevisit(
                  context,
                  c,
                  inputId,
                  on: null,
                  reason: 'read',
                  saved: '読んだことを保存しました。Mac miniで処理されると「今日読み返す」から外れます。',
                ),
          child: const Text('読んだ'),
        ),
        IconButton(
          key: Key('home-revisit-later-$inputId'),
          tooltip: '日を進める',
          icon: const Icon(Icons.event_repeat_outlined, size: 20),
          onPressed: busy
              ? null
              : () => pickRecordRevisit(context, c, inputId, d.latest.title),
        ),
      ],
    );
  }
}

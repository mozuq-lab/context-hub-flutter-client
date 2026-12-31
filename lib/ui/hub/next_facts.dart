import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../core/next_list.dart';
import '../../core/repository.dart';
import '../look/facts.dart';
import 'agenda_section.dart';
import 'hub_view.dart';
import 'next_pane.dart';
import 'next_row.dart';
import 'progress_section.dart';
import 'promise_delegation_section.dart';
import 'question_section.dart';

/// 右の欄（狭い画面では下から出る面）に並べる、選んだ行に付いている値。
extension HubHubFacts on HubViewState {
  /// 選んだ行に付いている値（期日・繰り返し・手間・相手など）。選択肢・手順・この件のメモ・資料は、続きの節に出す（item_more.dart）。
  List<HubFact> nextFacts(NextRow row, String today) {
    final item = row.item, tag = nextTag(row);
    HubFact fact(
      String label,
      String value, {
      String? note,
      bool late = false,
      String? name,
      VoidCallback? onTap,
    }) => (
      label: label,
      value: value,
      note: note,
      late: late,
      key: name == null || tag == null ? null : Key('$name-label-$tag'),
      onTap: onTap,
    );
    String dueNote(String due, String? firmness) => [
      due.compareTo(today) < 0
          ? '${waitingDays(due, today)}日過ぎ'
          : due == today
          ? '今日'
          : 'あと${waitingDays(today, due)}日',
      ?dueFirmnessLabels[firmness],
    ].join('・');
    if (item == null) {
      final pending = row.pending;
      return [
        if (pending?.due case final due?)
          fact(
            '期日',
            nextDate(due, today, weekday: true),
            note: dueNote(due, pending!.firmness),
          ),
        if (pending?.repeat case final repeat?) fact('繰り返し', repeat.label),
      ];
    }
    // その人の画面にいるときは、押せないふつうの文字にする。
    VoidCallback? person(String? id) =>
        id != null && repo.people.containsKey(id) && widget.page != 'person:$id'
        ? () => leaveNext(() => widget.onNavigate('person:$id'))
        : null;
    return [
      if (item.someday)
        fact(
          'いつかやる',
          '${nextOn(item.somedaySince!, today)}移した',
          note: switch (item.somedayReviewed) {
            final day? when day != item.somedaySince =>
              '最後に見直したのは${nextWritten(day, today)}',
            _ => null,
          },
          name: 'someday',
        ),
      if (item.progressing)
        fact(
          '取りかかり中',
          '${waitingDays(item.progressSince!, today) + 1}日目',
          note: [
            if (progressStale(item, today, progressStaleDays))
              '${waitingDays(progressMoved(item), today)}日更新なし',
            ?item.progressNote,
          ].join('・'),
          name: 'progress',
        ),
      if (item.waiting)
        fact(
          '返事待ち',
          item.waitingWho ?? '相手は書いていません',
          note: nextSince(item.waitingSince!, today),
          name: 'waiting',
        ),
      if (item.promised)
        fact(
          '頼まれたこと',
          promiseFrom(item),
          note: [
            nextSince(item.promiseSince!, today),
            if (item.due == null &&
                waitingDays(item.promiseSince!, today) >= promiseUndatedDays)
              '期日なし',
          ].join('・'),
          name: 'promise',
          onTap: person(item.promisePerson),
        ),
      if (item.delegated) ...[
        fact(
          '任せた相手',
          item.delegationTo ?? 'AI（決めていません）',
          note: [
            nextSince(item.delegationSince!, today),
            if (delegationStale(item, today, delegationStaleDays))
              '${waitingDays(delegationMoved(item), today)}日動きなし'
            else if (delegationMoved(item) case final moved
                when moved != item.delegationSince)
              '最後に動いたのは${nextWritten(moved, today)}',
          ].join('・'),
          late: delegationStale(item, today, delegationStaleDays),
          name: 'delegation',
        ),
        if (item.delegationNote case final note?) fact('ひとこと', note),
        fact('始め方', '任せたAIに「任せた項目をやって」と頼みます'),
      ],
      // ここで答えられる質問は、「答える」を添えて上に出ている。
      if (item.question case final q?
          when !questionWaits(item, merged: row.project?.merged ?? false))
        fact('AIの質問', q.text, note: questionAfter(item), name: 'asked'),
      if (item.reviewAfter case final day?)
        fact(
          '見直す日',
          nextDate(day, today, weekday: true),
          note: day.compareTo(today) <= 0 ? '来ています' : null,
          name: 'review',
        ),
      if (item.due case final due?)
        fact(
          awaitingRound(item, today) ? '次の回' : '期日',
          nextDate(due, today, weekday: true),
          note: dueNote(due, item.firmness),
          late: nextLate(row, today),
          name: 'due',
        ),
      if (item.repeat case final repeat?)
        fact('繰り返し', repeat.label, name: 'repeat'),
      if (itemEffortLabels[item.effort] case final effort?)
        fact('手間', effort, name: 'effort'),
      if (item.contexts.isNotEmpty)
        fact('場所・道具', contextsLabel(item.contexts), name: 'contexts'),
      // その人の画面では、「話した」を添えた囲みに出ている。
      if (item.agendaPerson case final id?
          when talkBox(row.scope, item) == null)
        fact('次に話すこと', agendaName(id), name: 'agenda', onTap: person(id)),
      if (row.project case final project?)
        if (repo.milestoneOfItem(project.id, item) case final milestone?)
          fact(
            '節目',
            milestone.title,
            note: repo.milestonesOf(project.id)?.current?.id == milestone.id
                ? '今の節目'
                : null,
            name: 'milestone',
          ),
    ];
  }
}

import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../core/next_list.dart';
import '../../core/repository.dart';
import '../look/buttons.dart';
import '../look/look.dart';
import 'agenda_section.dart';
import 'hub_view.dart';
import 'item_detail_page.dart';
import 'next_pane.dart';
import 'next_row.dart';
import 'progress_section.dart';
import 'promise_delegation_section.dart';

/// 右の欄に並べる、項目に付いている値の1行。
typedef NextFact = ({
  String label,
  String value,
  String? note,
  bool late,
  Key? key,
  VoidCallback? onTap,
});

/// 右の欄（狭い画面では下から出る面）に並べる、選んだ行に付いている値。
extension HubNextFacts on HubViewState {
  /// 選んだ行に付いている値（期日・繰り返し・手間・相手など）。
  List<NextFact> nextFacts(NextRow row, String today) {
    final item = row.item, tag = nextTag(row);
    NextFact fact(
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
    VoidCallback? person(String? id) =>
        id != null && repo.people.containsKey(id)
        ? () => leaveNext(() => widget.onNavigate('person:$id'))
        : null;
    void detail() => leaveNext(() => openItemDetail(row.scope, item));
    return [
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
              '${waitingDays(delegationMoved(item), today)}日動きなし',
          ].join('・'),
          late: delegationStale(item, today, delegationStaleDays),
          name: 'delegation',
        ),
        if (item.delegationNote case final note?) fact('ひとこと', note),
        fact('始め方', '任せたAIに「任せた項目をやって」と頼みます'),
      ],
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
        fact(
          '繰り返し',
          repeat.label,
          note: item.rounds?.label,
          late: item.lagging,
          name: 'repeat',
        ),
      if (itemEffortLabels[item.effort] case final effort?)
        fact('手間', effort, name: 'effort'),
      if (item.contexts.isNotEmpty)
        fact('場所・道具', contextsLabel(item.contexts), name: 'contexts'),
      if (item.steps case final steps?)
        fact(
          '手順',
          steps.finished ? '全部済み' : steps.items[steps.done],
          note: steps.finished
              ? '項目の完了を確かめる'
              : '${steps.done + 1}/${steps.items.length}',
          name: 'steps',
        ),
      if (item.references.isNotEmpty)
        fact(
          '資料',
          '${item.references.length}件',
          name: 'references',
          onTap: detail,
        ),
      if (item.agendaPerson case final id?)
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
      if (item.choosing)
        fact(
          '選択肢',
          item.options.map((o) => o.label).join('・'),
          note: item.optionsSince == null
              ? null
              : nextSince(item.optionsSince!, today),
          name: 'options',
          onTap: detail,
        ),
      if (item.notes case final notes?)
        fact(
          'この件のメモ',
          '${notes.count}件（最後は${nextWritten(notes.on, today)}）',
          name: 'notes',
          onTap: detail,
        ),
    ];
  }

  Widget nextFactList(List<NextFact> facts) {
    final look = HubLook.of(context),
        scale = MediaQuery.textScalerOf(context).scale(10) / 10,
        value = look.bodyStyle.copyWith(
          fontSize: look.touch ? 16 : look.body,
          height: 1.7,
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, f) in facts.indexed)
          Padding(
            key: f.key,
            padding: EdgeInsets.only(top: i == 0 ? 0 : 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                SizedBox(
                  width: (look.touch ? 82 : 78) * scale.clamp(1, 1.4),
                  child: Text(f.label, style: look.noteStyle),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (f.onTap != null)
                        HubLink(
                          f.value,
                          size: value.fontSize,
                          onPressed: f.onTap,
                        )
                      else
                        Text(
                          f.value,
                          style: f.late
                              ? value.copyWith(color: look.shu)
                              : value,
                        ),
                      if (f.note case final note? when note.isNotEmpty)
                        Text(
                          note,
                          style: look.noteStyle.copyWith(
                            color: f.late ? look.shu : null,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

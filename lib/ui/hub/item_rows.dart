import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../core/repository.dart';
import '../look/buttons.dart';
import '../parts.dart';
import 'hub_common.dart';
import 'agenda_section.dart';
import 'options_section.dart';
import 'promise_delegation_section.dart';
import 'question_section.dart';
import 'milestone_section.dart';
import 'hub_view.dart';
import 'item_action_list.dart';
import 'item_actions.dart';
import 'item_notes_section.dart';
import 'progress_section.dart';

/// プロジェクトの項目に出せる操作（true）と、反映を待っている依頼（〜Pending）。[HubItemRows._itemOps]が求める。
typedef _ItemOps = ({
  bool scheduling,
  bool effortPending,
  bool effort,
  bool contextsPending,
  bool contexts,
  bool referencesPending,
  bool references,
  bool stepsPending,
  bool steps,
  bool waitPending,
  bool wait,
  bool blocksPending,
  bool blocks,
  bool progressPending,
  bool progress,
  bool somedayPending,
  bool someday,
  bool rounds,
  ActionSource? from,
  bool movable,
  bool calendar,
});

/// プロジェクトの項目に出せる操作（右の欄の「ほか」に並べる）と、「片付いたかも」の知らせ。
extension HubItemRows on HubViewState {
  /// AIが「片付いたかも」と示した根拠。完了にするかは本人が決める。
  Widget hintBox(HubProject project, NowItemRef item, NowItemHint hint) {
    final tag = item.key.substring(0, 12);
    return askBox(
      key: Key('hint-$tag-${hint.inputId}'),
      title: '片付いたかも（AIの推測）',
      quote: hint.quote,
      memo: repo.inputRecord(hint.inputId),
      memoKey: const Key('hint-memo'),
      answers: [
        // 完了・解決を報告済みなら、見送りは要らない。
        if (repo.itemRequestIdFor(item.key) == null)
          if (repo.hintDismissRequestIdFor(item.key, hint.inputId) != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text('見送り済み（反映待ち）', style: noteStyle(context)),
            )
          else
            HubLink(
              'まだ終わっていない',
              key: Key('dismiss-hint-$tag'),
              onPressed: busy
                  ? null
                  : () => dismissHints(project, item, [hint]),
            ),
      ],
    );
  }

  /// 「ほか」に並べる、手順の操作（分ける・直す・1つ戻す・外す）。[enabled]でなければ出さない。
  List<ItemAction> stepsMenu(
    String projectId,
    NowItemRef item,
    String tag,
    bool enabled,
  ) => [
    if (enabled)
      ItemAction(
        ItemOp.steps,
        key: Key('steps-$tag'),
        run: () => stepsItem(projectId, item),
        label: item.steps == null ? '手順に分ける' : '手順を直す・外す',
      ),
    if (enabled && (item.steps?.done ?? 0) > 0)
      ItemAction(
        ItemOp.stepsBack,
        key: Key('steps-back-$tag'),
        run: () => moveStep(projectId, item, -1),
        label: '手順を1つ戻す',
      ),
  ];

  /// プロジェクトの項目に出せる操作と、反映待ちの依頼。
  /// [entry]はNOWの行。見つからない（欄から外れた項目など）ときはnullで、「やることにする」を出さない。
  _ItemOps _itemOps(
    HubProject project,
    String section,
    NowEntry? entry,
    NowItemRef item,
  ) {
    final key = item.key;
    final scheduling = repo.scheduleRequestIdFor(key) != null,
    // 手間の目安。依頼が反映待ちの間は出さない。
    effortPending = repo.effortRequestIdFor(key) != null, effort = repo.intakeFeatures.effort && !project.merged,
    // 場所・道具の札。依頼が反映待ちの間は出さない。
    contextsPending = repo.contextsRequestIdFor(key) != null, contexts = repo.intakeFeatures.contexts && !project.merged,
    // 取りかかるときに見る資料。依頼が反映待ちの間は出さない。
    referencesPending = repo.itemReferencesRequestIdFor(key) != null, references = repo.intakeFeatures.itemReferences && !project.merged,
    // 手順（次の一手だけ）。依頼が反映待ちの間は出さない。
    stepsPending = repo.stepsRequestIdFor(key) != null, steps = repo.intakeFeatures.steps && !project.merged && section == 'next' && !item.resolved,
    // 連絡待ちの印。依頼が反映待ちの間は出さない。
    waitPending = repo.waitRequestIdFor(key) != null, wait = repo.intakeFeatures.wait && !project.merged,
    // 先に済ませること（プロジェクトの項目だけ）。依頼が反映待ちの間は出さない。
    blocksPending = repo.blocksRequestIdFor(key) != null, blocks = repo.intakeFeatures.blocks && !project.merged,
    // 取りかかり中（次の一手だけ）。依頼が反映待ちの間は出さない。
    progressPending = repo.progressRequestIdFor(key) != null, progress = progressAvailable(item, merged: project.merged),
    // 「いつかやる」へ移す・戻す。依頼が反映待ちの間は出さない。連絡待ちの項目には出さない。
    somedayPending = repo.somedayRequestIdFor(key) != null,
    // 休止中・完了のプロジェクトはプロジェクトごと「いつかやる」に並ぶので、項目を移すのは進行中だけ（戻すのは出す）。
    someday = repo.intakeFeatures.someday && !project.merged && (project.active || item.someday),
    // 定例の今の回を片付ける。日付の依頼が反映待ちの間は出さない。
    rounds = canCompleteRound(item), from = !project.merged && repo.intakeFeatures.actions && entry != null
        ? actionSourceOf(project, section, entry)
        : null,
    // 本人が追加した行動は、別のプロジェクト・プロジェクト未定へ移せる。ほかの依頼が反映待ちの間は出さない。
    movable = item.action &&
        (section == 'next' || repo.intakeFeatures.actionQuestions) &&
        !item.resolved &&
        !project.merged &&
        repo.projectMergeRequestIdFor(project.id) == null &&
        repo.correctionRequestIdForInput(item.inputId) == null &&
        repo.agendaRequestIdFor(item.key) == null &&
        repo.promiseRequestIdFor(item.key) == null &&
        repo.delegationRequestIdFor(item.key) == null &&
        repo.answerRequestIdFor(item.key) == null &&
        repo.optionsRequestIdFor(item.key) == null &&
        repo.intakeFeatures.actionMoves &&
        !scheduling &&
        !effortPending &&
        !contextsPending &&
        !referencesPending &&
        !stepsPending &&
        !waitPending &&
        !progressPending &&
        !somedayPending &&
        !blocksPending, calendar = c.access.calendarSupported && validScheduleDate(item.due) && !item.resolved;
    return (
      scheduling: scheduling,
      effortPending: effortPending,
      effort: effort,
      contextsPending: contextsPending,
      contexts: contexts,
      referencesPending: referencesPending,
      references: references,
      stepsPending: stepsPending,
      steps: steps,
      waitPending: waitPending,
      wait: wait,
      blocksPending: blocksPending,
      blocks: blocks,
      progressPending: progressPending,
      progress: progress,
      somedayPending: somedayPending,
      someday: someday,
      rounds: rounds,
      from: from,
      movable: movable,
      calendar: calendar,
    );
  }

  /// プロジェクトの項目の「ほか」に出す操作。
  List<ItemAction> itemMenu(
    HubProject project,
    String section,
    NowEntry? entry,
    NowItemRef item,
  ) {
    final tag = item.key.substring(0, 12),
        o = _itemOps(project, section, entry, item);
    return [
      ...progressMenu(
        project.id,
        item,
        tag,
        enabled: o.progress && !o.progressPending,
      ),
      ...stepsMenu(project.id, item, tag, o.steps && !o.stepsPending),
      ...itemNoteMenu(project.id, item, tag),
      ...sharedItemActions(project.id, project.title, item, (
        schedule: !o.scheduling,
        effort: o.effort && !o.effortPending,
        contexts: o.contexts && !o.contextsPending,
        references: o.references && !o.referencesPending,
        wait: o.wait && !o.waitPending && !o.somedayPending && !item.someday,
        unwait: o.wait && !o.waitPending && item.waiting,
        // 頼まれたこと・AIに任せた項目は、黙って一覧から消えないよう「いつかやる」へ移さない（本体も断る）。
        someday:
            o.someday &&
            !o.somedayPending &&
            !o.waitPending &&
            !item.waiting &&
            !item.promised &&
            !item.delegated,
        rounds: o.rounds,
        calendar: o.calendar,
      )),
      ...agendaMenu(
        project.id,
        item,
        tag,
        enabled: agendaAvailable(item, merged: project.merged),
      ),
      ...promiseMenu(
        project.id,
        item,
        tag,
        enabled: promiseAvailable(item, merged: project.merged),
      ),
      ...questionMenu(
        project.id,
        item,
        tag,
        enabled: questionAvailable(item, merged: project.merged),
      ),
      ...delegationMenu(
        project.id,
        item,
        tag,
        enabled: delegationAvailable(item, merged: project.merged),
      ),
      ...optionsMenu(
        project.id,
        item,
        tag,
        enabled: optionsAvailable(project.id, item, merged: project.merged),
      ),
      ...milestoneMenu(project, item, tag),
      if (o.blocks && !o.blocksPending)
        ItemAction(
          ItemOp.blocks,
          key: Key('blocks-$tag'),
          run: () => blocksItem(project.id, item),
          label: item.after == null ? '先に済ませることを選ぶ' : '先に済ませることを変える・外す',
        ),
      if (item.repeating)
        ItemAction(
          ItemOp.stopRepeating,
          key: Key('resolve-$tag'),
          run: () => reportItem(project, item),
          label: '繰り返しをやめる',
        ),
      if (o.from case final from?)
        ItemAction(
          ItemOp.take,
          key: Key(
            'take-action-${digest('${from.inputId}\n${from.text}').substring(0, 12)}',
          ),
          enabled: !c.composing,
          run: () => addAction(project: project, from: from),
          label: 'やることにする',
        ),
      if (o.movable)
        ItemAction(
          ItemOp.move,
          key: Key('move-action-$tag'),
          enabled: !c.composing,
          run: () => moveAction(project.id, item),
          label: 'ほかのプロジェクトへ移す',
        ),
      ItemAction(
        ItemOp.exclude,
        key: Key('exclude-$tag'),
        run: () => excludeItem(project, item),
        label: item.section == 'open' ? '決めなくてよい' : 'もうやらない',
      ),
    ];
  }
}

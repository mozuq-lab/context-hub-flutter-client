import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../core/parser.dart' show clip;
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
import 'item_detail_page.dart';
import 'progress_section.dart';
import 'today_page.dart';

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

/// 次の一手・まだ決めていないことの、くわしく見る画面に並べる操作のボタン・メニュー。
extension HubItemRows on HubViewState {
  /// 項目の下に添える、先に済ませることの説明（先の項目と今の状態）。
  Widget afterNote(NowItemRef item) {
    final after = item.after!, states = prerequisiteStates(item);
    final ready = blockSettled(states);
    final tag = item.key.substring(0, 12);
    return Padding(
      key: Key('after-note-$tag'),
      padding: const EdgeInsets.only(top: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            ready
                ? '先に済ませることが片付きました。取りかかれます。'
                : '先に済ませること（残り${states.where((s) => s == PrerequisiteState.open).length}件）',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.w600,
              color: ready ? Theme.of(context).colorScheme.primary : null,
            ),
          ),
          for (final (i, a) in after.items.indexed)
            Text(
              '${i + 1}. ${clip((repo.findPrerequisite(a)?.text ?? a.text).trim(), 60)}（${scopeTitle(repo.prerequisiteScope(a))}・${prerequisiteStateLabels[states[i]]}）',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          if (states.contains(PrerequisiteState.missing))
            Text(
              '見当たらない項目は待ちません。本文が変わった場合は、選び直してください。',
              style: noteStyle(context),
            ),
        ],
      ),
    );
  }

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

  /// 手順の「…」の操作（分ける・直す・1つ戻す・外す）。[enabled]でなければ出さない。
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

  /// 今の手順を終えたと報告するボタン。手順がない・すべて終えていればnull（元の項目の完了は本人が別に報告する）。
  Widget? stepButton(String projectId, NowItemRef item, String tag) {
    final steps = item.steps;
    if (steps == null || steps.finished) return null;
    return TextButton.icon(
      key: Key('steps-next-$tag'),
      onPressed: busy ? null : () => moveStep(projectId, item, 1),
      icon: const Icon(Icons.skip_next_outlined, size: 15),
      label: Text('手順${steps.done + 1}を終えた'),
    );
  }

  /// 項目の操作。よく使う「完了」（定例は「今回を完了」）と「今日やる」だけを並べ、残りは「…」にまとめる。
  List<Widget> itemButtons(
    HubProject project,
    String section,
    NowEntry entry,
    NowItemRef item, {
    bool detail = true,
  }) {
    final key = item.key, tag = key.substring(0, 12);
    // 完了・解決の報告が反映待ちの間は、ほかの操作を出さない（本体が断るため）。
    if (repo.itemRequestIdFor(key) != null) {
      return [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Text('報告済み（反映待ち）', style: noteStyle(context)),
        ),
      ];
    }
    final o = _itemOps(project, section, entry, item);
    return [
      if (o.rounds)
        TextButton.icon(
          key: Key('round-done-$tag'),
          onPressed: busy
              ? null
              : () => completeRound(project.id, item, 'done'),
          icon: const Icon(Icons.task_alt, size: 15),
          label: Text(occurrenceActionLabels['done']!),
        )
      else if (!item.repeating)
        TextButton.icon(
          key: Key('resolve-$tag'),
          onPressed: busy ? null : () => reportItem(project, item),
          icon: const Icon(Icons.check_circle_outline, size: 15),
          label: Text(section == 'next' ? '完了にする' : '決まったことにする'),
        ),
      if (o.scheduling)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Text('期日を依頼済み（反映待ち）', style: noteStyle(context)),
        ),
      if (o.effortPending)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Text('目安を依頼済み（反映待ち）', style: noteStyle(context)),
        ),
      if (o.contextsPending)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Text('札を依頼済み（反映待ち）', style: noteStyle(context)),
        ),
      if (o.referencesPending)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Text('資料を依頼済み（反映待ち）', style: noteStyle(context)),
        ),
      if (o.stepsPending)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Text('手順を依頼済み（反映待ち）', style: noteStyle(context)),
        ),
      if (o.steps && !o.stepsPending) ?stepButton(project.id, item, tag),
      if (o.waitPending)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Text('返事待ちを依頼済み（反映待ち）', style: noteStyle(context)),
        ),
      if (o.somedayPending)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Text('「いつかやる」を依頼済み（反映待ち）', style: noteStyle(context)),
        ),
      if (o.progressPending) progressPendingNote(),
      if (o.blocksPending)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Text('先に済ませることを依頼済み（反映待ち）', style: noteStyle(context)),
        ),
      // 今日の3つ。
      todayToggle(project.id, key),
      itemMoreButton(Key('item-more-$tag'), project.id, item),
      // 印と経緯をまとめて見る（詳細画面の中では出さない）。
      if (detail) itemDetailButton(project.id, item, tag),
    ];
  }

  /// プロジェクトの項目に出せる操作と、反映待ちの依頼（行のボタン・「…」・詳細画面で共通）。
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

  /// プロジェクトの項目の「…」に出す操作。行の「…」と詳細画面で共通に使う。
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

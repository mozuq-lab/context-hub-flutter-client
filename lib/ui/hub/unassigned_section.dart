import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/intake_features.dart' show unassignedScope;
import '../../core/models.dart';
import '../../core/repository.dart';
import '../notice.dart';
import '../undo.dart';
import '../parts.dart';
import '../reference_shelf.dart';
import 'candidate_drops.dart';
import 'fold_section.dart';
import 'hub_common.dart';
import 'wait_reply_section.dart';
import 'agenda_section.dart';
import 'promise_delegation_section.dart';
import 'question_section.dart';
import 'hub_view.dart';
import 'item_action_list.dart';
import 'item_actions.dart';
import 'item_notes_section.dart';
import 'item_detail_page.dart';
import 'item_rows.dart';
import 'progress_section.dart';
import 'today_page.dart';

/// プロジェクト未定の項目に出せる操作（true）と、反映を待っている依頼（〜Pending）。[HubUnassigned._unassignedOps]が求める。
typedef _UnassignedOps = ({
  bool canTake,
  bool records,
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
  bool progressPending,
  bool progress,
  bool somedayPending,
  bool someday,
  bool rounds,
  bool calendar,
  bool movable,
  bool creatable,
});

/// プロジェクト未定の次の一手（本人の行動とメモから出た行）。
extension HubUnassigned on HubViewState {
  /// プロジェクト未定の行を完了にする（resolve）・やらないことにする（exclude。理由は「もう古い」）・元に戻す（reopen）。
  Future<void> reportUnassigned(NowItemRef item, String action) async {
    final (title, body, ok) = switch (action) {
      'resolve' when item.repeating => (
        '繰り返しをやめる',
        'この繰り返しを終わらせて、一覧から外します。今回の分だけを片付けるときは「今回を完了」を使ってください。',
        '繰り返しをやめる',
      ),
      'resolve' => ('完了にする', 'この行を完了にして、一覧から外します。', '完了にする'),
      'exclude' when item.action => (
        'もうやらない',
        item.repeating
            ? HubItemActions.dropRepeating
            : 'この行を、やらないものとして一覧から外します。完了には数えません。',
        'もうやらない',
      ),
      'exclude' => ('やらない', 'この行を、やらないものとして一覧から外します。メモは残ります。', 'やらない'),
      _ => ('元に戻す', 'この行を一覧へ戻します。', '戻す'),
    };
    // 完了と「もうやらない」は、プロジェクトの次の一手と同じく1回で送る（設定で、先に確かめるようにもできる）。
    // 繰り返しを終わらせるときと元に戻すときは、いつも確かめる。
    if ((action == 'reopen' || item.repeating || c.confirmComplete) &&
        !await confirmAction(title, '${item.shown}\n\n$body', ok)) {
      return;
    }
    if (!mounted) return;
    try {
      // AIの候補は、対応した本体では「断った候補」として残す（次に読むときに、AIにも伝わる）。
      if (action == 'exclude' && !item.action) {
        final result = await c.requestCandidateDrop([
          (scope: unassignedScope, key: item.key),
        ]);
        if (mounted) {
          bulkNotice(
            context,
            c,
            result,
            settledNotice(item, action),
            reported: item.shown,
          );
        }
        return;
      }
      final result = await c.requestItemResolution(
        unassignedScope,
        item.key,
        action,
        reason: action == 'exclude' ? 'outdated' : null,
      );
      if (mounted) {
        requestNotice(
          context,
          c,
          result,
          settledNotice(item, action),
          reported: action == 'reopen'
              ? null
              : item.shown,
        );
      }
    } catch (e) {
      if (mounted) notice(context, HubController.message(e));
    }
  }

  /// どのプロジェクトにも結び付いていない資料の棚を開く。
  void showUnassignedShelf() => Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => ReferenceShelfPage(
        controller: c,
        projectId: null,
        title: 'プロジェクト未定',
        onRecord: openRecordFrom,
      ),
    ),
  );

  /// 週次レビューの「プロジェクト未定」。プロジェクトを決めずに自分で足したやることを先に、
  /// どのプロジェクトにも結び付いていないメモの、AIによるタスクの分類と次の一手の提案を新しい順に並べる。
  /// 本体が対応していれば、行ごとに今日やる・完了・やらない・「やることにする」ができる。
  List<Widget> unassignedGroup() {
    final own = repo.unassignedOwnActions, memos = repo.unassignedMemos,
        listed = memos.take(unassignedShown).toList(),
        rest = repo.unassignedTotal - memos.length,
        actionable = repo.intakeFeatures.unassignedItems,
        closed = closedUnassignedRows(),
        pending = repo.unassignedPendingActions,
        total = repo.unassignedActionCount,
        counts = [
          if (total > 0) 'やること$total件',
          if (repo.unassignedTotal > 0) 'メモ${repo.unassignedTotal}件',
        ];
    return [
      sectionHeading(
        counts.isEmpty ? 'プロジェクト未定' : 'プロジェクト未定（${counts.join('・')}）',
        key: const Key('next-unassigned'),
      ),
      if (own.isNotEmpty || pending.isNotEmpty) ...[
        entryCard([
          for (final action in pending) pendingActionRow(action),
          for (final item in own) unassignedOwnRow(item),
        ], key: const Key('unassigned-own')),
        const SizedBox(height: 12),
      ],
      if (listed.isNotEmpty || rest > 0) ...[
        Text(
          actionable
              ? 'どのプロジェクトにも属さないメモから、AIが拾ったやることの候補です。自分でやると決めたら「やることにする」、今日手を付けるなら「今日やる」、やらないなら「やらない」で一覧から外せます。'
              : 'どのプロジェクトにも属さないメモから、AIが拾ったやることの候補です。メモがプロジェクトに結び付くと、そのプロジェクトへ移ります。',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
      ],
      if (listed.isNotEmpty)
        entryCard([
          for (final memo in listed) unassignedEntry(memo, actionable),
        ]),
      if (memos.length > listed.length)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Center(
            child: OutlinedButton(
              key: const Key('unassigned-more'),
              onPressed: () => refresh(
                () => unassignedShown += HubViewState.unassignedPageSize,
              ),
              child: Text('さらに表示（残り${memos.length - listed.length}件）'),
            ),
          ),
        )
      else if (rest > 0)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            'ほか$rest件は、ここに載せていない古いメモか、原文がこの端末に届いていないメモ、訂正の反映を待っているメモです。',
            key: const Key('unassigned-rest'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      if (closed.isNotEmpty)
        ExpansionTile(
          key: const Key('unassigned-closed'),
          tilePadding: EdgeInsets.zero,
          title: Text(
            '片付けた行（${closed.length}件）',
            style: const TextStyle(fontSize: 14),
          ),
          children: closed,
        ),
    ];
  }

  /// プロジェクト未定の1行（メモの本文か提案）の操作。本体の項目一覧に載っていない行には出さない。
  Widget unassignedActions(String inputId, String text) {
    final item = repo.unassignedRow(inputId, text);
    if (item == null || item.resolved) return const SizedBox.shrink();
    // ほぼ同じ行として本体がこの行へまとめた行があれば、操作の上に添える。
    final folds = repo.foldsInto(unassignedScope, item.key);
    // 本人が書いた、この行についてのメモの件数も同じ場所に添える。
    if (folds.isNotEmpty || item.notes != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (folds.isNotEmpty) foldLine(unassignedScope, folds),
          if (item.notes != null) itemNotesLine(item),
          _unassignedRowActions(item),
        ],
      );
    }
    return _unassignedRowActions(item);
  }

  Widget _unassignedRowActions(NowItemRef item) {
    if (creationNote(item) case final note?) return note;
    // 行動にした行は、操作を出さない（本体が一覧を作り直すと外れる）。
    if (repo.takenOver(item.inputId, item.text)) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Text('やることにしました（反映待ち）', style: noteStyle(context)),
      );
    }
    return unassignedItemActions(item, takeOver: true);
  }

  /// 新しいプロジェクトの最初の次の一手として引き継ぐ依頼をした行に、操作の代わりに出す知らせ。依頼していなければnull。
  Widget? creationNote(NowItemRef item) {
    final title = repo.projectCreationTaking(item);
    if (title == null) return null;
    return Padding(
      key: Key('unassigned-creating-${item.key.substring(0, 12)}'),
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Text(
        '新しいプロジェクト「$title」の次の一手にします（反映待ち）',
        style: noteStyle(context),
      ),
    );
  }

  /// プロジェクト未定の項目の操作（今日やる・完了・却下）。[takeOver]ならAIの行の「やることにする」も出す。
  /// 本人が追加した行動には、対応した本体のとき、期日・手間の目安・定例の回の操作も「…」に出す。
  Widget unassignedItemActions(
    NowItemRef item, {
    bool takeOver = false,
    bool detail = true,
  }) {
    if (creationNote(item) case final note?) return note;
    if (repo.itemRequestIdFor(item.key) != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Text('操作済み（反映待ち）', style: noteStyle(context)),
      );
    }
    final tag = item.key.substring(0, 12),
        o = _unassignedOps(item, takeOver: takeOver),
        more = unassignedMenu(item, takeOver: takeOver);
    return rowActions(
      context,
      Wrap(
        spacing: 2,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          todayToggle(unassignedScope, item.key),
          // 定例の行動は、今の回を完了にする（行動は残る）。ぜんぶ終わらせるときは「繰り返しをやめる」。
          if (o.rounds)
            TextButton.icon(
              key: Key('unassigned-round-done-$tag'),
              onPressed: busy
                  ? null
                  : () => completeRound(unassignedScope, item, 'done'),
              icon: const Icon(Icons.task_alt, size: 15),
              label: Text(occurrenceActionLabels['done']!),
            ),
          TextButton.icon(
            key: Key('unassigned-resolve-$tag'),
            onPressed: busy ? null : () => reportUnassigned(item, 'resolve'),
            icon: const Icon(Icons.check_circle_outline, size: 15),
            label: Text(item.repeating ? '繰り返しをやめる' : '完了'),
          ),
          TextButton.icon(
            key: Key('unassigned-reject-$tag'),
            onPressed: busy ? null : () => reportUnassigned(item, 'exclude'),
            icon: const Icon(Icons.close, size: 15),
            label: Text(item.action ? 'もうやらない' : 'やらない'),
          ),
          if (o.scheduling && o.records)
            Text('期日を依頼済み（反映待ち）', style: noteStyle(context)),
          if (o.effortPending && o.records)
            Text('目安を依頼済み（反映待ち）', style: noteStyle(context)),
          if (o.contextsPending && o.records)
            Text('札を依頼済み（反映待ち）', style: noteStyle(context)),
          if (o.referencesPending && o.records)
            Text('資料を依頼済み（反映待ち）', style: noteStyle(context)),
          if (o.stepsPending && o.records)
            Text('手順を依頼済み（反映待ち）', style: noteStyle(context)),
          if (o.steps && !o.stepsPending)
            ?stepButton(unassignedScope, item, 'unassigned-$tag'),
          if (o.waitPending && o.records)
            Text('返事待ちを依頼済み（反映待ち）', style: noteStyle(context)),
          if (o.somedayPending && o.records)
            Text('「いつかやる」を依頼済み（反映待ち）', style: noteStyle(context)),
          if (o.progressPending && o.records)
            Text('取りかかり中を依頼済み（反映待ち）', style: noteStyle(context)),
          if (more.isNotEmpty)
            itemMoreButton(Key('unassigned-more-$tag'), unassignedScope, item),
          if (o.canTake)
            TextButton.icon(
              key: Key('unassigned-take-$tag'),
              onPressed: busy || c.composing
                  ? null
                  : () => addAction(
                      from: ActionSource(
                        inputId: item.inputId,
                        text: item.text,
                        key: item.key,
                      ),
                      unassigned: true,
                    ),
              icon: const Icon(Icons.person_add_alt, size: 15),
              label: const Text('やることにする'),
            ),
          // 印と経緯をまとめて見る（詳細画面の中では出さない）。
          if (detail) itemDetailButton(unassignedScope, item, tag),
        ],
      ),
    );
  }

  /// プロジェクト未定の項目に出せる操作と、反映待ちの依頼（行のボタン・「…」・詳細画面で共通）。
  _UnassignedOps _unassignedOps(NowItemRef item, {required bool takeOver}) {
    final // 行動にする先は、進行中のプロジェクトかプロジェクト未定。引き取った行を一覧から外すのは
            // プロジェクトを決めない行動に対応した本体だけなので、対応前の本体には出さない。
            canTake =
            takeOver && !item.action && repo.intakeFeatures.unassignedActions,
        records = item.action && repo.intakeFeatures.unassignedRecords,
        scheduling = repo.scheduleRequestIdFor(item.key) != null,
        effortPending = repo.effortRequestIdFor(item.key) != null,
        effort = records && repo.intakeFeatures.effort,
        contextsPending = repo.contextsRequestIdFor(item.key) != null,
        contexts = records && repo.intakeFeatures.contexts,
        referencesPending = repo.itemReferencesRequestIdFor(item.key) != null,
        references = records && repo.intakeFeatures.itemReferences,
        stepsPending = repo.stepsRequestIdFor(item.key) != null,
        steps =
            records &&
            repo.intakeFeatures.steps &&
            item.section == 'next' &&
            !item.resolved,
        waitPending = repo.waitRequestIdFor(item.key) != null,
        wait = records && repo.intakeFeatures.wait,
        progressPending = repo.progressRequestIdFor(item.key) != null,
        progress = records && progressAvailable(item),
        somedayPending = repo.somedayRequestIdFor(item.key) != null,
        someday = records && repo.intakeFeatures.someday,
        rounds = canCompleteRound(item, unassigned: true),
        calendar =
            records &&
            c.access.calendarSupported &&
            validScheduleDate(item.due) &&
            !item.resolved,
            // 本人が追加した行動は、進行中のプロジェクトへ移せる。ほかの依頼が反映待ちの間は出さない。
            movable =
            item.action &&
            !item.resolved &&
            repo.intakeFeatures.actionMoves &&
            repo.intakeFeatures.unassignedActions &&
            repo.correctionRequestIdForInput(item.inputId) == null &&
            repo.agendaRequestIdFor(item.key) == null &&
            repo.promiseRequestIdFor(item.key) == null &&
            repo.delegationRequestIdFor(item.key) == null &&
            repo.answerRequestIdFor(item.key) == null &&
            !scheduling &&
            !effortPending &&
            !contextsPending &&
            !referencesPending &&
            !stepsPending &&
            !waitPending &&
            !progressPending &&
            !somedayPending,
            // 行を、新しいプロジェクトの最初の次の一手にする（プロジェクトの作成と一緒に引き継ぐ）。対応した本体にだけ出す。
            // 本人の行動は移せるとき、AIの行は「やることにする」を選べるときに出す。
            creatable =
            !item.resolved &&
            item.section == 'next' &&
            repo.intakeFeatures.projectFirstAction &&
            (movable || (canTake && !scheduling));
    return (
      canTake: canTake,
      records: records,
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
      progressPending: progressPending,
      progress: progress,
      somedayPending: somedayPending,
      someday: someday,
      rounds: rounds,
      calendar: calendar,
      movable: movable,
      creatable: creatable,
    );
  }

  /// プロジェクト未定の項目の「…」に出す操作。行の「…」と詳細画面で共通に使う。
  List<ItemAction> unassignedMenu(
    NowItemRef item, {
    bool takeOver = false,
  }) {
    final tag = item.key.substring(0, 12),
        o = _unassignedOps(item, takeOver: takeOver);
    return [
      ...progressMenu(
        unassignedScope,
        item,
        'unassigned-$tag',
        enabled: o.progress && !o.progressPending,
      ),
      ...stepsMenu(
        unassignedScope,
        item,
        'unassigned-$tag',
        o.steps && !o.stepsPending,
      ),
      ...itemNoteMenu(unassignedScope, item, 'unassigned-$tag'),
      if (o.movable)
        ItemAction(
          ItemOp.move,
          key: Key('unassigned-move-$tag'),
          enabled: !c.composing,
          run: () => moveAction(unassignedScope, item),
          label: 'プロジェクトへ移す',
        ),
      if (o.creatable)
        ItemAction(
          ItemOp.newProject,
          key: Key('unassigned-new-project-$tag'),
          enabled: !c.composing,
          run: () => newProjectFrom(item),
          label: '新しいプロジェクトにする',
        ),
      ...sharedItemActions(unassignedScope, 'プロジェクト未定', item, (
        schedule: o.records && !o.scheduling,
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
      ), prefix: 'unassigned-'),
      ...agendaMenu(
        unassignedScope,
        item,
        tag,
        enabled: o.records && agendaAvailable(item),
        prefix: 'unassigned-',
      ),
      ...promiseMenu(
        unassignedScope,
        item,
        tag,
        enabled: o.records && item.action && promiseAvailable(item),
        prefix: 'unassigned-',
      ),
      ...questionMenu(
        unassignedScope,
        item,
        tag,
        enabled: o.records && item.action && questionAvailable(item),
        prefix: 'unassigned-',
      ),
      ...delegationMenu(
        unassignedScope,
        item,
        tag,
        enabled: o.records && item.action && delegationAvailable(item),
        prefix: 'unassigned-',
      ),
    ];
  }

  /// プロジェクトを決めずに本人が追加した行動の1行。本人が付けた日付と手間の目安を本文の下に示す。
  Widget unassignedOwnRow(NowItemRef item, {double top = 12}) => Padding(
    key: Key('unassigned-action-${item.key.substring(0, 12)}'),
    padding: EdgeInsets.only(top: top, bottom: 6),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          item.shown,
          style: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w500,
            height: 1.6,
          ),
        ),
        if (itemRecordLabel(item) case final label when label.isNotEmpty)
          Text(
            label,
            key: Key('unassigned-label-${item.key.substring(0, 12)}'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        if (item.waiting)
          Text(
            waitingLabel(item, hubToday()),
            key: Key('waiting-label-${item.key.substring(0, 12)}'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        if (item.progressing) progressLine(item),
        if (item.worked != null) workedLine(item),
        if (item.notes != null) itemNotesLine(item),
        foldLine(unassignedScope, repo.foldsInto(unassignedScope, item.key)),
        if (!item.resolved) agendaLine(item),
        if (!item.resolved) promiseLine(item),
        if (!item.resolved) delegationLine(item),
        if (!item.resolved) questionLine(unassignedScope, item),
        if (item.waiting) waitReplyBox(null, item),
        unassignedItemActions(item),
      ],
    ),
  );

  /// プロジェクト未定の、片付けた行（完了・もうやらない・「やらない」にした候補）。どれも元に戻せる。
  List<Widget> closedUnassignedRows() => !repo.intakeFeatures.unassignedItems
      ? const []
      : [
          for (final item in repo.closedUnassigned) _closedRow(item),
          for (final d in repo.droppedIn(unassignedScope))
            if (d.way is RestoreCandidates) _declinedRow(d),
        ];

  Widget _declinedRow(DroppedCandidate d) => ListTile(
    key: Key('unassigned-closed-${d.key.substring(0, 12)}'),
    dense: true,
    contentPadding: EdgeInsets.zero,
    title: Text(d.shown, maxLines: 2, overflow: TextOverflow.ellipsis),
    subtitle: const Text('やらない'),
    trailing: repo.returning(d)
        ? Text('反映待ち', style: noteStyle(context))
        : TextButton(
            key: Key('unassigned-reopen-${d.key.substring(0, 12)}'),
            onPressed: busy ? null : () => bringBack(d),
            child: const Text('元に戻す'),
          ),
  );

  Widget _closedRow(NowItemRef item) => ListTile(
    key: Key('unassigned-closed-${item.key.substring(0, 12)}'),
    dense: true,
    contentPadding: EdgeInsets.zero,
    title: Text(item.shown, maxLines: 2, overflow: TextOverflow.ellipsis),
    // 完了にした行へまとめたままの行（完了より前のメモの行）も、ここから分けられる。
    subtitle: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(item.excluded ? 'やらない' : '完了'),
        foldLine(unassignedScope, repo.foldsInto(unassignedScope, item.key)),
      ],
    ),
    trailing: repo.itemRequestIdFor(item.key) != null
        ? Text('反映待ち', style: noteStyle(context))
        : TextButton(
            key: Key('unassigned-reopen-${item.key.substring(0, 12)}'),
            onPressed: busy ? null : () => reportUnassigned(item, 'reopen'),
            child: const Text('元に戻す'),
          ),
  );

  /// プロジェクト未定のメモ1件。本体が対応していれば行ごとに操作を付け、いつでも元のメモを開ける。
  Widget unassignedEntry(UnassignedMemo memo, bool actionable) {
    final record = repo.inputRecord(memo.inputId);
    final theme = Theme.of(context);
    return Padding(
      key: Key('unassigned-${memo.inputId}'),
      padding: const EdgeInsets.only(top: 12, bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${hubToday(memo.at)} · ${memo.ownWords ? '自分のメモ' : 'AIのまとめ'}${memo.task ? ' · AIがやることと分類' : ''}',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 2),
          Text(
            memo.text,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w500,
              height: 1.6,
            ),
          ),
          if (actionable && memo.task)
            unassignedActions(memo.inputId, memo.text),
          // 本文と同じ提案や重なった提案は、同じ行（同じキー）なので操作を1回だけ出す。
          // AIの提案は、左に細い線を引いて本文と分ける。
          for (final (index, suggestion) in memo.suggestions.indexed)
            Container(
              margin: const EdgeInsets.only(top: 6),
              padding: const EdgeInsets.only(left: 12),
              decoration: BoxDecoration(
                border: Border(
                  left: BorderSide(
                    color: theme.colorScheme.outlineVariant,
                    width: 2,
                  ),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'AIの候補: $suggestion',
                    style: const TextStyle(height: 1.6),
                  ),
                  if (actionable &&
                      !(memo.task && suggestion == memo.text) &&
                      !memo.suggestions.take(index).contains(suggestion))
                    unassignedActions(memo.inputId, suggestion),
                ],
              ),
            ),
          if (record != null)
            sourceLink(
              context,
              key: Key('unassigned-open-${memo.inputId}'),
              onPressed: () => open(record.id),
              label: '元のメモを開く',
            ),
        ],
      ),
    );
  }
}

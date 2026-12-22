import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/intake_features.dart' show unassignedScope;
import '../../core/models.dart';
import '../../core/repository.dart';
import '../notice.dart';
import '../parts.dart';
import '../reference_shelf.dart';
import 'fold_section.dart';
import 'hub_common.dart';
import 'wait_reply_section.dart';
import 'agenda_section.dart';
import 'promise_delegation_section.dart';
import 'hub_view.dart';
import 'item_actions.dart';
import 'item_notes_section.dart';
import 'item_detail_page.dart';
import 'item_rows.dart';
import 'progress_section.dart';
import 'someday_page.dart';
import 'today_section.dart';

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
  /// プロジェクト未定の行を完了にする（resolve）・却下する（exclude。理由は「もう古い」）・未解決へ戻す（reopen）。
  Future<void> reportUnassigned(NowItemRef item, String action) async {
    final (title, body, ok) = switch (action) {
      'resolve' => ('完了にする', 'この行を完了にして、一覧から外します。', '完了にする'),
      'exclude' when item.action => (
        '却下する',
        'この行動はやらないものとして、一覧から外します。',
        '却下する',
      ),
      'exclude' => ('却下する', 'この行はやらないものとして、一覧から外します。メモは残ります。', '却下する'),
      _ => ('元に戻す', 'この行を一覧へ戻します。', '戻す'),
    };
    if (!await confirmAction(title, '${item.display}\n\n$body', ok) ||
        !mounted) {
      return;
    }
    try {
      final result = await c.requestItemResolution(
        unassignedScope,
        item.key,
        action,
        reason: action == 'exclude' ? 'outdated' : null,
      );
      if (mounted) {
        notice(
          context,
          result.saved
              ? '保存しました。Mac miniで処理されると一覧に反映されます。'
              : '保存結果を確認できません。保存と反映から同じ操作を確認してください。',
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

  /// 「次の一手」画面の「プロジェクト未定」。プロジェクトを決めずに本人が追加した行動を先に、
  /// どのプロジェクトにも結び付いていないメモの、AIによるタスクの分類と次の一手の提案を新しい順に並べる。
  /// 本体が対応していれば、行ごとに今日やる・完了・却下・「やることに確定」ができる。
  /// [own]は、ここに並べる本人の行動（期日の欄・休ませている項目に出したものを除く）。
  /// 本人が追加した行動のうち、[own]（この欄に並べるもの）に入らず、ほかの欄に出したものの置き場（「次の一手」の画面の並び順）。
  List<String> movedPlaces(List<NowItemRef> own) {
    final today = hubToday(),
        listed = {for (final i in own) i.key},
        places = <String>{};
    for (final i in repo.unassignedOwnActions) {
      if (listed.contains(i.key)) continue;
      final b = i.scheduled ? scheduleBucket(i.due, i.reviewAfter, today) : null;
      places.add(
        i.delegated
            ? 'AIに任せた'
            : i.promised
            ? '頼まれたこと'
            : i.progressing
            ? '取りかかり中'
            : b != null && b.hidden
            ? '見直す日まで休ませている項目'
            : awaitingRound(i, today)
            ? '定例'
            : '期日の欄',
      );
    }
    return [
      for (final p in [
        'AIに任せた',
        '取りかかり中',
        '頼まれたこと',
        '期日の欄',
        '定例',
        '見直す日まで休ませている項目',
      ])
        if (places.contains(p)) p,
    ];
  }

  List<Widget> unassignedGroup(List<NowItemRef> own) {
    final memos = repo.unassignedMemos,
        listed = memos.take(unassignedShown).toList(),
        rest = repo.unassignedTotal - memos.length,
        actionable = repo.intakeFeatures.unassignedItems,
        closed = actionable ? repo.closedUnassigned : const <NowItemRef>[],
        pending = repo.unassignedPendingActions,
            // 件数は、期日の欄などに出した行動も含めた全体。
            total =
            repo.unassignedActionCount,
        moved = repo.unassignedOwnActions.length - own.length,
        places = movedPlaces(own),
        counts = [
          if (total > 0) '行動$total件',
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
      if (moved > 0) ...[
        Text(
          'ほかの欄に出している行動が$moved件あります（${places.join('・')}）。',
          key: const Key('unassigned-moved'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
      ],
      if (listed.isNotEmpty || rest > 0) ...[
        Text(
          actionable
              ? 'どのプロジェクトにも属さないメモから、AIがタスクと見た行と提案です（未検証）。自分でやると決めたら「やることに確定」、今日手を付けるなら「今日やる」、やらないなら「却下」で一覧から外せます。'
              : 'どのプロジェクトにも属さないメモから、AIがタスクと見た行と提案です（未検証）。メモがプロジェクトに結び付くと、そのプロジェクトへ移ります。',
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
            '完了・却下した行（${closed.length}件）',
            style: const TextStyle(fontSize: 14),
          ),
          children: [for (final item in closed) closedUnassignedRow(item)],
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
        child: Text('やることに確定しました（反映待ち）', style: noteStyle(context)),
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

  /// プロジェクト未定の項目の操作（今日やる・完了・却下）。[takeOver]ならAIの行を「やることに確定」する操作も出す。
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
          // 定例の行動は、今の回を完了にする（行動は残る）。定例をやめるときは「完了」。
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
            label: Text(o.rounds ? '定例をやめる' : '完了'),
          ),
          TextButton.icon(
            key: Key('unassigned-reject-$tag'),
            onPressed: busy ? null : () => reportUnassigned(item, 'exclude'),
            icon: const Icon(Icons.close, size: 15),
            label: const Text('却下'),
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
            Text('連絡待ちを依頼済み（反映待ち）', style: noteStyle(context)),
          if (o.somedayPending && o.records)
            Text('「いつかやる」を依頼済み（反映待ち）', style: noteStyle(context)),
          if (o.progressPending && o.records)
            Text('取りかかり中を依頼済み（反映待ち）', style: noteStyle(context)),
          if (more.isNotEmpty)
            PopupMenuButton<VoidCallback>(
              key: Key('unassigned-more-$tag'),
              enabled: !busy,
              tooltip: 'ほかの操作',
              icon: const Icon(Icons.more_horiz, size: 18),
              onSelected: (action) => action(),
              itemBuilder: (_) => more,
            ),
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
              label: const Text('やることに確定'),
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
            !scheduling &&
            !effortPending &&
            !contextsPending &&
            !referencesPending &&
            !stepsPending &&
            !waitPending &&
            !progressPending &&
            !somedayPending,
            // 行を、新しいプロジェクトの最初の次の一手にする（プロジェクトの作成と一緒に引き継ぐ）。対応した本体にだけ出す。
            // 本人の行動は移せるとき、AIの行は「やることに確定」できるときに出す。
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
  List<PopupMenuEntry<VoidCallback>> unassignedMenu(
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
        PopupMenuItem(
          key: Key('unassigned-move-$tag'),
          enabled: !c.composing,
          value: () => moveAction(unassignedScope, item),
          child: const Text('プロジェクトへ移す'),
        ),
      if (o.creatable)
        PopupMenuItem(
          key: Key('unassigned-new-project-$tag'),
          enabled: !c.composing,
          value: () => newProjectFrom(unassignedScope, item),
          child: const Text('新しいプロジェクトにする'),
        ),
      if (o.records && !o.scheduling)
        PopupMenuItem(
          key: Key('unassigned-schedule-$tag'),
          value: () => scheduleItem(unassignedScope, item),
          child: Text(item.scheduled ? '期日を変える' : '期日を付ける'),
        ),
      if (o.effort && !o.effortPending)
        PopupMenuItem(
          key: Key('unassigned-effort-$tag'),
          value: () => effortItem(unassignedScope, item),
          child: Text(item.effort == null ? '手間の目安を付ける' : '手間の目安を変える'),
        ),
      if (o.contexts && !o.contextsPending)
        PopupMenuItem(
          key: Key('unassigned-contexts-$tag'),
          value: () => contextsItem(unassignedScope, item),
          child: Text(item.contexts.isEmpty ? '場所・道具の札を付ける' : '場所・道具の札を変える'),
        ),
      if (o.references && !o.referencesPending)
        PopupMenuItem(
          key: Key('unassigned-references-$tag'),
          value: () => referencesItem(unassignedScope, item),
          child: Text(item.references.isEmpty ? '資料を添える' : '資料を変える'),
        ),
      if (o.wait && !o.waitPending && !o.somedayPending && !item.someday)
        PopupMenuItem(
          key: Key('unassigned-wait-$tag'),
          value: () => waitItem(unassignedScope, item),
          child: Text(item.waiting ? '連絡待ちを変える' : '連絡待ちにする'),
        ),
      if (o.wait && !o.waitPending && item.waiting)
        PopupMenuItem(
          key: Key('unassigned-unwait-$tag'),
          value: () => unwaitItem(unassignedScope, item),
          child: const Text('連絡待ちを外す'),
        ),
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
      ...delegationMenu(
        unassignedScope,
        item,
        tag,
        enabled: o.records && item.action && delegationAvailable(item),
        prefix: 'unassigned-',
      ),
      // 頼まれたこと・AIに任せた項目は、黙って一覧から消えないよう「いつかやる」へ移さない（本体も断る）。
      if (o.someday &&
          !o.somedayPending &&
          !o.waitPending &&
          !item.waiting &&
          !item.promised &&
          !item.delegated)
        PopupMenuItem(
          key: Key('unassigned-someday-$tag'),
          value: () => somedayItem(unassignedScope, item),
          child: Text(item.someday ? '「いつかやる」から戻す' : '「いつかやる」へ移す'),
        ),
      if (o.rounds)
        PopupMenuItem(
          key: Key('unassigned-round-skip-$tag'),
          value: () => completeRound(unassignedScope, item, 'skip'),
          child: Text(occurrenceActionLabels['skip']!),
        ),
      if (o.rounds &&
          item.lagging &&
          repo.intakeFeatures.roundKeep &&
          repo.roundKeepRequestIdFor(item.key) == null)
        PopupMenuItem(
          key: Key('unassigned-round-keep-$tag'),
          value: () => keepRound(unassignedScope, item),
          child: const Text('続いていない定例をそのままにする'),
        ),
      if (o.calendar)
        PopupMenuItem(
          key: Key('unassigned-calendar-$tag'),
          value: () => addToCalendar(unassignedScope, 'プロジェクト未定', item),
          child: const Text('カレンダーに入れる'),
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
          item.display,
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
        if (item.waiting) waitReplyBox(null, item),
        unassignedItemActions(item),
      ],
    ),
  );

  /// 完了・却下した行。未解決へ戻せる。
  Widget closedUnassignedRow(NowItemRef item) => ListTile(
    key: Key('unassigned-closed-${item.key.substring(0, 12)}'),
    dense: true,
    contentPadding: EdgeInsets.zero,
    title: Text(item.display, maxLines: 2, overflow: TextOverflow.ellipsis),
    // 完了にした行へまとめたままの行（完了より前のメモの行）も、ここから分けられる。
    subtitle: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(item.excluded ? '却下' : '完了'),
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
            '${hubToday(memo.at)} · ${memo.ownWords ? '本人のメモ' : 'AIの要約・未検証'}${memo.task ? ' · AIがタスクと分類' : ''}',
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
                    'AI提案: $suggestion',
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

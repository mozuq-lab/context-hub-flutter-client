import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/intake_features.dart' show unassignedScope;
import '../../core/item_ops.dart';
import '../../core/models.dart';
import '../../core/repository.dart';
import '../shortcuts.dart' show usesCommandKey;
import 'agenda_section.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'item_action_panel.dart';
import 'item_actions.dart';
import 'item_rows.dart';
import 'progress_section.dart';
import 'promise_delegation_section.dart';
import 'someday_page.dart';
import 'unassigned_section.dart';

export '../../core/item_ops.dart' show ItemOp;

/// 項目の「…」と詳細画面に出す操作1つ。どの操作か（[op]。まとまりと並びはここから決まる）・文言・押したときの処理を持つ。
/// 今の印に合わせて変わるのは[label]と、出すかどうかだけ。
class ItemAction {
  const ItemAction(
    this.op, {
    required this.key,
    required this.label,
    required this.run,
    this.enabled = true,
  });
  final ItemOp op;
  final Key key;
  final String label;
  final bool enabled;
  final FutureOr<void> Function() run;
}

/// プロジェクトの項目とプロジェクト未定の項目で同じ操作を、出せるか（true）。
/// 依頼が反映待ちの種類は、呼ぶ側でfalseにする。
typedef SharedItemOps = ({
  bool schedule,
  bool effort,
  bool contexts,
  bool references,
  bool wait,
  bool unwait,
  bool someday,
  bool rounds,
  bool calendar,
});

/// 項目の「…」に並べる操作の一覧と、それを開くボタン。
extension HubItemActionList on HubViewState {
  /// プロジェクトの項目とプロジェクト未定の項目に共通の操作。[prefix]はプロジェクト未定の項目の鍵の頭（`unassigned-`）。
  List<ItemAction> sharedItemActions(
    String scope,
    String scopeName,
    NowItemRef item,
    SharedItemOps can, {
    String prefix = '',
  }) {
    final tag = item.key.substring(0, 12);
    ItemAction action(ItemOp op, String label, FutureOr<void> Function() run) =>
        ItemAction(
          op,
          key: Key('$prefix${op.id}-$tag'),
          label: label,
          run: run,
        );
    return [
      if (can.schedule)
        action(
          ItemOp.schedule,
          item.scheduled ? '期日を変える' : '期日を付ける',
          () => scheduleItem(scope, item),
        ),
      if (can.effort)
        action(
          ItemOp.effort,
          item.effort == null ? '手間の目安を付ける' : '手間の目安を変える',
          () => effortItem(scope, item),
        ),
      if (can.contexts)
        action(
          ItemOp.contexts,
          item.contexts.isEmpty ? '場所・道具の札を付ける' : '場所・道具の札を変える',
          () => contextsItem(scope, item),
        ),
      if (can.references)
        action(
          ItemOp.references,
          item.references.isEmpty ? '資料を添える' : '資料を変える',
          () => referencesItem(scope, item),
        ),
      if (can.wait)
        action(
          ItemOp.wait,
          item.waiting ? '連絡待ちを変える' : '連絡待ちにする',
          () => waitItem(scope, item),
        ),
      if (can.unwait)
        action(ItemOp.unwait, '連絡待ちを外す', () => unwaitItem(scope, item)),
      if (can.someday)
        action(
          ItemOp.someday,
          item.someday ? '「いつかやる」から戻す' : '「いつかやる」へ移す',
          () => somedayItem(scope, item),
        ),
      if (can.rounds)
        action(
          ItemOp.roundSkip,
          occurrenceActionLabels['skip']!,
          () => completeRound(scope, item, 'skip'),
        ),
      if (can.rounds &&
          item.lagging &&
          repo.intakeFeatures.roundKeep &&
          repo.roundKeepRequestIdFor(item.key) == null)
        action(
          ItemOp.roundKeep,
          '続いていない定例をそのままにする',
          () => keepRound(scope, item),
        ),
      // 本人が付けた期日だけを、端末のカレンダーの予定作成画面へ渡す。保存するかはカレンダーで本人が決める。
      if (can.calendar)
        action(
          ItemOp.calendar,
          'カレンダーに入れる',
          () => addToCalendar(scope, scopeName, item),
        ),
    ];
  }

  /// [scope]にある項目の、今の内容と出せる操作。項目が見つからなければnull。
  /// 片付いた項目・報告の反映を待っている項目・行動にした（新しいプロジェクトへ引き継ぐ）行には、
  /// 印を変える操作を出さない（本体が断るため）。
  ({NowItemRef item, bool closed, List<ItemAction> actions})? itemActionsOf(
    String scope,
    String key,
  ) {
    if (!mounted || c.repository == null) return null;
    final item = (repo.itemsOf(scope) ?? const <NowItemRef>[])
        .where((i) => i.key == key)
        .firstOrNull;
    if (item == null) return null;
    final project = scope == unassignedScope ? null : repo.projects[scope];
    final closed =
        item.resolved ||
        repo.itemRequestIdFor(key) != null ||
        (project == null &&
            (creationNote(item) != null ||
                (!item.action && repo.takenOver(item.inputId, item.text))));
    return (
      item: item,
      closed: closed,
      actions: closed
          ? const []
          : project == null
          ? unassignedMenu(item, takeOver: !item.action)
          : itemMenu(project, item.section, project.entryOf(item), item),
    );
  }

  /// 操作に添える、今付いている印の値（付いていなければnull）。
  String? itemOpValue(String scope, NowItemRef item, ItemOp op) => switch (op) {
    ItemOp.schedule when item.scheduled => [
      if (item.due != null)
        '期日 ${item.due}${dueNotes(item.repeat, item.firmness)}',
      if (item.reviewAfter != null) '見直す日 ${item.reviewAfter}',
    ].join('・'),
    ItemOp.effort => itemEffortLabels[item.effort],
    ItemOp.contexts when item.contexts.isNotEmpty => contextsLabel(
      item.contexts,
    ),
    ItemOp.references when item.references.isNotEmpty =>
      '${item.references.length}件',
    ItemOp.steps => item.steps?.label,
    ItemOp.blocks => switch (item.after) {
      final after? => '${after.items.length}件',
      null => null,
    },
    ItemOp.progressNote when item.progressing => progressDetail(
      item,
      hubToday(),
      progressStaleDays,
    ),
    ItemOp.wait when item.waiting => waitingLabel(item, hubToday()),
    ItemOp.agenda => switch (item.agendaPerson) {
      final person? => agendaName(person),
      null => null,
    },
    ItemOp.promise when item.promised => promiseDetail(item, hubToday()),
    ItemOp.delegate when item.delegated => delegationDetail(item, hubToday()),
    ItemOp.milestone when scope != unassignedScope =>
      repo.milestoneOfItem(scope, item)?.title,
    ItemOp.options when item.choosing => optionsLabel(item),
    ItemOp.note => item.notes?.label,
    _ => null,
  };

  /// 操作を1つ行い、使った操作をこの端末に残す（「よく使う操作」の並びを決めるため）。
  Future<void> runItemAction(ItemAction action) async {
    unawaited(c.rememberItemOp(action.op));
    await action.run();
  }

  /// 「…」のボタン。押すと、操作をまとまりごとに並べた一覧を開く（Macは横の面、ほかは下から出る面）。
  Widget itemMoreButton(Key key, String scope, NowItemRef item) => Builder(
    builder: (button) => IconButton(
      key: key,
      tooltip: 'ほかの操作',
      icon: const Icon(Icons.more_horiz, size: 18),
      onPressed: busy ? null : () => openItemActions(button, scope, item.key),
    ),
  );

  Future<void> openItemActions(
    BuildContext button,
    String scope,
    String key,
  ) async {
    // よく使う操作を読んでいる間の2回目の押下で、一覧を重ねて開かない。
    if (openingItemActions) return;
    openingItemActions = true;
    try {
      await _openItemActions(button, scope, key);
    } finally {
      openingItemActions = false;
    }
  }

  Future<void> _openItemActions(
    BuildContext button,
    String scope,
    String key,
  ) async {
    final box = button.findRenderObject()! as RenderBox,
        overlay =
            Navigator.of(
                  button,
                  rootNavigator: true,
                ).overlay!.context.findRenderObject()!
                as RenderBox,
        anchor = box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
    await c.loadItemOps();
    if (!mounted || !button.mounted || itemActionsOf(scope, key) == null) {
      return;
    }
    // 一覧を閉じてから行う操作（続けて選ぶときは、一覧の中で行う）。
    final chosen = await showItemActionPanel(
      button,
      anchor: usesCommandKey ? anchor : null,
      builder: (context) => ItemActionPanel(
        controller: c,
        read: () => switch (itemActionsOf(scope, key)) {
          final now? => (
            title: now.item.display,
            actions: now.actions,
            pending: repo.pendingFor(now.item),
            valueOf: (op) => itemOpValue(scope, now.item, op),
          ),
          null => null,
        },
        busy: () => !mounted || busy,
        run: runItemAction,
        filterable: usesCommandKey,
      ),
    );
    // 選んだ操作のダイアログを開いている間に、別の項目の一覧を開けるようにする。
    openingItemActions = false;
    if (chosen != null && mounted) await runItemAction(chosen);
  }
}

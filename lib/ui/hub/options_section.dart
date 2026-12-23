import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/intake_features.dart' show unassignedScope;
import '../../core/models.dart';
import '../../core/repository.dart';
import '../dialogs/options_dialog.dart';
import '../notice.dart';
import '../parts.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'item_action_list.dart';

/// 未解決に並べる選択肢（本体のitem-options）。行の「…」の「選択肢を並べる」・行の下の選択肢の名前と、
/// 項目の詳細の選択肢の欄（良い点・気になる点と「これにする」）。選択肢はNOW.mdには個数だけが載る。
extension HubItemOptions on HubViewState {
  /// 選択肢を並べられる（または並んでいる）項目か。プロジェクトの片付いていない未解決だけ（統合済みのプロジェクトを除く）。
  bool optionsAvailable(String scope, NowItemRef item, {bool merged = false}) =>
      repo.intakeFeatures.options &&
      scope != unassignedScope &&
      !merged &&
      item.section == 'open' &&
      !item.resolved;

  /// 決めかねているとみなす日数（本体の`item_options.undecided_days`）。
  int get optionsUndecidedDays =>
      repo.intakeFeatures.optionsLimits?.undecidedDays ??
      optionsUndecidedDaysDefault;

  /// 「…」の操作に並べる、選択肢の操作。依頼が反映待ちの間は出さない。
  List<ItemAction> optionsMenu(
    String scope,
    NowItemRef item,
    String tag, {
    required bool enabled,
  }) {
    if (!enabled || repo.optionsRequestIdFor(item.key) != null) {
      return const [];
    }
    return [
      ItemAction(
          ItemOp.options,
        key: Key('options-$tag'),
        run: () => editItemOptions(context, c, scope, item),
        label: item.choosing ? '選択肢を直す' : '選択肢を並べる',
      ),
      if (item.choosing)
        ItemAction(
          ItemOp.optionsClear,
          key: Key('options-clear-$tag'),
          run: () => optionsClear(scope, item),
          label: '選択肢を外す',
        ),
    ];
  }

  /// 選択肢を並べてからの日数と、決めかねているか（並べた日から[optionsUndecidedDays]日以上）。
  ({int days, bool undecided}) optionsAge(NowItemRef item, String today) {
    final days = waitingDays(item.optionsSince!, today);
    return (days: days, undecided: days >= optionsUndecidedDays);
  }

  /// 行の下に添える、選択肢の名前の並び（NOWの本文には個数だけを書くため、ここで示す）。依頼が反映待ちならそのことを示す。
  Widget optionsLine(NowItemRef item) {
    final tag = item.key.substring(0, 12);
    if (repo.optionsRequestIdFor(item.key) != null) {
      return Padding(
        key: Key('options-pending-$tag'),
        padding: const EdgeInsets.only(top: 2),
        child: Text('選択肢を依頼済み（反映待ち）', style: noteStyle(context)),
      );
    }
    if (!item.choosing || item.optionsSince == null) {
      return const SizedBox.shrink();
    }
    final style = Theme.of(context).textTheme.bodySmall,
        age = optionsAge(item, hubToday());
    return Padding(
      key: Key('options-label-$tag'),
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.alt_route, size: 14, color: style?.color),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              '選択肢: ${item.options.map((o) => o.label).join('・')}（${item.optionsSince}から${age.days}日${age.undecided ? '・決めかねている' : ''}）',
              style: style?.copyWith(
                color: age.undecided
                    ? Theme.of(context).colorScheme.error
                    : null,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 項目の詳細の選択肢の欄に並べる、選択肢ごとの良い点・気になる点と「これにする」。
  /// [decidable]は決められる状態か（片付いていない・ほかの報告や選択肢の依頼が反映待ちでない）。
  List<Widget> optionsDetail(
    String scope,
    NowItemRef item, {
    required bool decidable,
  }) {
    final theme = Theme.of(context);
    final canDecide =
        decidable &&
        scope != unassignedScope &&
        repo.intakeFeatures.options &&
        repo.optionsRequestIdFor(item.key) == null;
    return [
      for (final (i, o) in item.options.indexed)
        Padding(
          key: Key('detail-option-$i'),
          padding: const EdgeInsets.only(top: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${i + 1}. ${o.label}',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (o.pros case final pros?)
                      Text('良い点: $pros', style: theme.textTheme.bodySmall),
                    if (o.cons case final cons?)
                      Text('気になる点: $cons', style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
              if (canDecide)
                TextButton(
                  key: Key('detail-option-choose-$i'),
                  onPressed: busy
                      ? null
                      : () => decideItemOption(context, c, scope, item, o),
                  child: const Text('これにする'),
                ),
            ],
          ),
        ),
    ];
  }

  /// 並べた選択肢を外す（選択肢を使わずに決める・並べ直すとき）。項目は未解決のまま残る。
  Future<void> optionsClear(String scope, NowItemRef item) async {
    if (!await confirmAction(
          '選択肢を外す',
          '${item.display}\n\n並べた選択肢（${item.options.map((o) => o.label).join('・')}）を外すよう依頼します。項目は未解決のまま残ります。選択肢から決めた場合は、外さずに項目の詳細の「これにする」を使ってください。',
          '外す',
        ) ||
        !mounted) {
      return;
    }
    try {
      final result = await c.requestItemOptions(scope, item.key, null);
      if (mounted) {
        notice(
          context,
          result.saved
              ? '選択肢を外す依頼を保存しました。Mac miniで処理されると反映されます。'
              : '保存結果を確認できません。保存と反映から同じ操作を確認してください。',
        );
      }
    } catch (e) {
      if (mounted) notice(context, HubController.message(e));
    }
  }
}

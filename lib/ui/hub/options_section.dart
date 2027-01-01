import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/intake_features.dart' show unassignedScope;
import '../../core/models.dart';
import '../../core/repository.dart';
import '../dialogs/options_dialog.dart';
import '../dialogs/option_ideas_dialog.dart';
import '../look/buttons.dart';
import '../undo.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'item_action_list.dart';

/// 未解決に並べる選択肢（本体のitem-options）の操作。「ほか」の「選択肢を並べる」「選択肢を外す」。
/// 並べた選択肢は、右の欄に出す（item_more.dart）。選択肢はNOW.mdには個数だけが載る。
extension HubItemOptions on HubViewState {
  /// 選択肢を並べられる（または並んでいる）項目か。プロジェクトの片付いていない未解決だけ（統合済みのプロジェクトを除く）。
  bool optionsAvailable(String scope, NowItemRef item, {bool merged = false}) =>
      repo.intakeFeatures.options &&
      scope != unassignedScope &&
      !merged &&
      item.section == 'open' &&
      !item.resolved;

  /// 案を出すだけでは問いを片付けないので、答えを送る操作とは別にする。
  Widget ideasLink(String scope, NowItemRef item, String tag, String about) =>
      HubLink(
        'AIに案を出してもらう',
        key: Key(tag),
        semanticLabel: 'AIに案を出してもらう: $about',
        onPressed: busy
            ? null
            : () => showOptionIdeas(
                context,
                c,
                scope,
                item,
                editable:
                    optionsAvailable(
                      scope,
                      item,
                      merged: repo.projects[scope]?.merged ?? false,
                    ) &&
                    repo.optionsRequestIdFor(item.key) == null,
              ),
      );

  /// 決めかねているとみなす日数（本体の`item_options.undecided_days`）。
  int get optionsUndecidedDays =>
      repo.intakeFeatures.optionsLimits?.undecidedDays ??
      optionsUndecidedDaysDefault;

  /// 「ほか」に並べる、選択肢の操作。依頼が反映待ちの間は出さない。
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

  /// 並べた選択肢を外す（選択肢を使わずに決める・並べ直すとき）。項目は未解決のまま残る。
  Future<void> optionsClear(String scope, NowItemRef item) async {
    if (!await confirmAction(
          '選択肢を外す',
          '${item.shown}\n\n並べた選択肢（${item.options.map((o) => o.label).join('・')}）を外すよう依頼します。項目は「まだ決めていないこと」のまま残ります。選択肢から決めるときは、外さずに「これにする」を押してください。',
          '外す',
        ) ||
        !mounted) {
      return;
    }
    try {
      final result = await c.requestItemOptions(
        scope,
        item.key,
        null,
        seen: item.options,
      );
      told.show(
        (at) => requestNotice(
          at,
          c,
          result,
          '選択肢を外す依頼を保存しました。Mac miniで処理されると反映されます。',
        ),
      );
    } catch (e) {
      tellFailure(e);
    }
  }
}

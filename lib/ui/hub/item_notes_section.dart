import 'package:flutter/material.dart';

import '../../core/intake_features.dart' show unassignedScope;
import '../../core/models.dart';
import '../../core/repository.dart';
import '../dialogs/capture_dialog.dart';
import 'hub_view.dart';
import 'item_action_list.dart';

/// 項目についてのメモ（次の一手・未解決を1つ選んで書くメモ）。書く操作と、書けるか。
extension HubItemNotes on HubViewState {
  /// この項目についてメモを書けるか（本体が対応し、項目一覧に今もあり、統合済みのプロジェクトの項目でない）。片付いた項目にも書ける。
  bool itemNoteAvailable(String scope, NowItemRef item) =>
      repo.intakeFeatures.aboutItem &&
      (scope == unassignedScope || repo.projects[scope]?.merged == false) &&
      (repo.itemsOf(scope) ?? const <NowItemRef>[]).any(
        (i) => i.key == item.key,
      );

  /// メモの入力を、選んだ項目を添えて開く。
  Future<void> writeItemNote(String scope, NowItemRef item) => showCapture(
    context,
    c,
    about: AboutItemTarget(scope: scope, item: item),
  );

  /// 「ほか」に並べる「この件のメモを書く」。
  List<ItemAction> itemNoteMenu(
    String scope,
    NowItemRef item,
    String tag,
  ) => [
    if (itemNoteAvailable(scope, item))
      ItemAction(
        ItemOp.note,
        key: Key('note-$tag'),
        enabled: !c.composing,
        run: () => writeItemNote(scope, item),
        label: 'この件のメモを書く',
      ),
  ];
}

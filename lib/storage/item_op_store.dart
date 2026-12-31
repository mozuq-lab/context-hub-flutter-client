import 'dart:convert';

import '../core/item_ops.dart';
import 'vault_access.dart';

/// 項目の「ほか」でよく使う操作を端末に残す。Vaultには書かず、アプリ専用領域の`item-ops.json`に保存する。
/// 操作の名前と日付だけで項目や置き場の情報を持たないので、Vaultごとには分けない。端末の間ではそろえない。
///
/// 補助なので、読めない・書けないときも操作を止めない。書き込みは直列にする。
class ItemOpStore {
  ItemOpStore(this.access);
  final VaultAccess access;
  static const fileName = 'item-ops.json';
  Future<void> _tail = Future.value();

  /// 端末に残した記録。ファイルを読めなかったときはnull（まだないときの空の記録とは分ける）。
  Future<ItemOpHabits?> read() async {
    await _tail;
    return _read();
  }

  Future<ItemOpHabits?> _read() async {
    final String? raw;
    try {
      raw = await access.readState(fileName);
    } catch (_) {
      return null;
    }
    try {
      return raw == null
          ? const ItemOpHabits()
          : ItemOpHabits.fromJson(jsonDecode(raw));
    } catch (_) {
      // 壊れた記録は空として扱い、次の書き込みで直す。
      return const ItemOpHabits();
    }
  }

  /// 保存されている最新の記録に[change]を当てて書く。読めないときは書かずにnullを返す（固定を消さないため）。
  Future<ItemOpHabits?> update(ItemOpHabits Function(ItemOpHabits) change) {
    final next = _tail.then((_) async {
      final current = await _read();
      if (current == null) return null;
      final habits = change(current);
      try {
        await access.writeState(fileName, jsonEncode(habits.toJson()));
      } catch (_) {
        // 保存に失敗しても、この起動中はそのまま使える。
      }
      return habits;
    });
    _tail = next.then((_) {}, onError: (Object _) {});
    return next;
  }
}

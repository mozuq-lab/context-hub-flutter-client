part of '../controller.dart';

/// 項目の「…」でよく使う操作（使った操作・固定・続けて選ぶ）。端末内だけに残し、Vaultには書かない。
extension HubControllerItemOps on HubController {
  /// 端末に残した記録を1回だけ読み、今日の並びにする。読めなければ次に開いたときに読み直す。
  Future<void> loadItemOps() async {
    final today = hubToday();
    if (!_itemOpsLoaded) {
      final loaded = await itemOpStore.read();
      if (loaded != null) {
        _itemOpsLoaded = true;
        itemOps = loaded;
      }
    }
    final next = itemOps.on(today);
    if (identical(next, itemOps)) return;
    itemOps = next;
    _changed();
  }

  Future<void> _setItemOps(ItemOpHabits Function(ItemOpHabits) change) async {
    // 画面にはすぐ示し、保存は端末の最新の記録に同じ変更を当てる。
    itemOps = change(itemOps);
    _changed();
    final saved = await itemOpStore.update(change);
    // まだ読めていなかったときだけ、端末の記録に当てたものへ替える（続けて変えた分を古い結果で戻さない）。
    if (saved == null || _itemOpsLoaded) return;
    _itemOpsLoaded = true;
    itemOps = saved;
    _changed();
  }

  /// 使った操作を残す。先頭の並びは次の日まで変えない。
  Future<void> rememberItemOp(ItemOp op) {
    final today = hubToday();
    return _setItemOps((habits) => habits.use(op, today));
  }

  Future<void> pinItemOp(ItemOp op, bool value) =>
      _setItemOps((habits) => habits.pin(op, value));

  Future<void> keepItemOpsOpen(bool value) =>
      _setItemOps((habits) => habits.keepingOpen(value));
}

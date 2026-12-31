import '../../core/due_load.dart';
import '../../core/models.dart';
import 'hub_view.dart';

/// 期日が重なる日（本体の`due_load`と同じ数え方）。「次の一手」（`next_page.dart`の`_crowded`）と、「この7日間」の「見直す」に出す。
/// 期日を付ける画面の見通しは`schedule_dialog.dart`（[dueLoadPlacement]）。
extension HubDueLoad on HubViewState {
  /// 今日からの日ごとの重なり。本体が数え方を書いていなければnull（欄を出さない）。
  DueLoad? get dueLoadToday => dueLoadOf(repo, hubToday());

  /// 重なりの判定の目安と、手間の数え方の説明（本体のcrowdedSectionと同じ）。[fix]は、期日を付け直す場所の案内。
  String dueLoadNote(DueLoad load, {required String fix}) {
    final hours = [
      for (final e in itemEfforts)
        '${itemEffortLabels[e]}=${hoursLabel(load.settings.effortHours[e]!)}',
    ].join('・');
    return '${load.rule}です（手間は$hoursとして足し、毎日・平日の繰り返しは数えません）。$fix';
  }
}

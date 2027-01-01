part of '../repository.dart';

/// 1日の区切り（0時すぎのどの時刻までを、前の日の続きとして数えるか）。
extension HubRepositoryDayStart on HubRepository {
  /// 本体が区切りを変えられるか。
  bool get dayStartSupported => intakeFeatures.dayStart != null;

  /// いまの区切りの時刻。反映を待っている変更、Vaultの好み、本体が使っている値の順に見る。
  /// 区切りを知らない前の本体は0時に日付を変えるので、好みの記録が残っていても0にそろえる。
  /// 本体の対応の一覧がまだ届いていない・読めない間（同期の途中など）は、前に読んだときの区切りのままにする
  /// （夜ふけに一度読めなかっただけで今日が翌日へ進み、今日やることが「残り」に回らないように）。
  int get dayStartHour {
    final core = intakeFeatures.dayStart;
    if (core == null && !identical(intakeFeatures, IntakeFeatures.none)) {
      return 0;
    }
    if (_pendingDayStart case final pending?) return pending.hour;
    final shared = sharedPreferences['day'];
    return (shared == null ? null : dayStartValue(shared.value)) ??
        core ??
        _previousDayStart;
  }

  /// いまの区切りが分かっているか。本体の対応の一覧も好みも読めない間は、分からない。
  bool get dayStartKnown =>
      !identical(intakeFeatures, IntakeFeatures.none) ||
      _pendingDayStart != null ||
      sharedPreferences.containsKey('day');

  /// 区切りの変更が、まだ本体に反映されていない。
  bool get dayStartPending => _pendingDayStart != null;
}

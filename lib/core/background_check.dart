/// アプリを閉じている間の確認（Androidだけ）が、最後にどう終わったか。
///
/// 端末が始めた時刻を残し、終わったときに結果を足す。結果がないものは、途中で止まったか、まだ動いている。
class BackgroundCheck {
  const BackgroundCheck(this.startedAt, {this.result, this.detail});
  final DateTime startedAt;

  /// 結果の名前（[AttentionOutcome]の名前か、`failed`・`timeout`・`stopped`）。
  final String? result;

  /// 失敗したときの、エラーの種類と場所（エラーの文は含めない）。
  final String? detail;

  /// 端末が返す形（`startedAt`はUNIX時刻のミリ秒）を読む。記録がない・形が違えばnull。
  static BackgroundCheck? parse(Object? value) {
    if (value case {'startedAt': final int at}
        when at > 0 && at <= 8640000000000000) {
      final result = value['result'], detail = value['detail'];
      return BackgroundCheck(
        DateTime.fromMillisecondsSinceEpoch(at, isUtc: true),
        result: result is String && result.isNotEmpty ? result : null,
        detail: detail is String && detail.isNotEmpty ? detail : null,
      );
    }
    return null;
  }

  /// 本人向けの結果の説明。
  String get label => switch (result) {
    'shown' => '知らせることがあり、通知しました（同じ内容を既に通知していれば、出し直しません）',
    'blocked' => '知らせることがありますが、端末の設定で通知が止められているか、確認の途中でアプリを開いたため、出していません',
    'nothing' => '確かめましたが、新しく知らせることはありませんでした',
    'quiet' => '知らせる期日がありますが、通知を控える時間帯のため出していません',
    'off' => '通知の設定がオフか、アプリでまだ開いていないVaultのため、確かめていません',
    'unreadable' => 'Vaultに読めないものがあり、数が合わないことがあるため通知していません',
    'failed' => '失敗しました${detail == null ? '' : '（$detail）'}',
    'timeout' => '時間内に終わらず、打ち切りました',
    'stopped' => '端末の都合（電池の節約など）で止められました',
    _ => '結果が残っていません（途中で止まったか、まだ動いています）',
  };
}

/// アプリを閉じている間の確認の結果。
enum AttentionOutcome {
  /// 通知を出した。
  shown,

  /// 知らせることはあるが、端末の設定で止められているなどで通知を出せなかった。
  blocked,

  /// 知らせることがない。
  nothing,

  /// 知らせる期日はあるが、通知を控える時間帯。
  quiet,

  /// 設定が無効か、どれが新しいかを判断できないVault。
  off,

  /// Vaultを読み切れず、数を確かめられない。
  unreadable,
}

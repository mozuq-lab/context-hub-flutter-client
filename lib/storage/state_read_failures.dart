/// 状態ファイル（アプリ専用領域の設定・書きかけ）の読み出しの失敗を数える。
///
/// 読み出しそのものの失敗は、一時的なもの（ほかのアプリが書いている途中など）か、端末側が中身を受け付けない
/// もの（大きすぎる・文字コードが不正など）かを区別できない。一時的なものなら、空として上書きすると残した設定を
/// 失うので、しばらくは書かずに読み直す。続けて失敗する（[attempts]回以上、[window]以上の間）ときは、
/// 受け付けない中身とみなして壊れた記録と同じに扱い、空から書き直せるようにする（そうしないと、いつまでも
/// 保存できない）。
class StateReadFailures {
  /// 読めない中身とみなすまでの回数と時間。テストでは時間を0にする。
  static int attempts = 3;
  static Duration window = const Duration(minutes: 1);

  int _count = 0;
  DateTime? _since;

  /// 失敗を記録する。読めない中身とみなしてよい（続けて失敗している）ならtrue。
  bool fail([DateTime? now]) {
    final at = now ?? DateTime.now();
    _since ??= at;
    _count++;
    return _count >= attempts && at.difference(_since!) >= window;
  }

  /// 読めたら数え直す。
  void succeed() {
    _count = 0;
    _since = null;
  }
}

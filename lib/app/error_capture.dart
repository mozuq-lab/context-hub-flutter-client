import 'package:flutter/foundation.dart';

import '../storage/error_log.dart';

/// 想定外のエラー（画面の組み立て・描画・操作の処理と、受け止められなかった非同期のエラー）を端末の記録に残す。
/// 元の扱い（開発中の表示や、端末のログへの出力）は変えない。`main`で1回だけ呼ぶ。
void captureErrors(ErrorLog log) {
  final present = FlutterError.onError;
  FlutterError.onError = (details) {
    // silentは、呼び出し元が代わりの表示を持つもの（画像の読み取りの失敗など）。
    if (!details.silent) log.record(details.exception, details.stack);
    present?.call(details);
  };
  final dispatcher = PlatformDispatcher.instance, before = dispatcher.onError;
  dispatcher.onError = (error, stack) {
    log.record(error, stack);
    return before?.call(error, stack) ?? false;
  };
}

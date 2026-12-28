import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'app/attention_check.dart';
import 'app/controller.dart';
import 'app/error_capture.dart';
import 'app_version.dart';
import 'storage/error_log.dart';
import 'storage/vault_access.dart';
import 'ui/app.dart';
import 'ui/error_log_view.dart';

Future<Map<String, String>> loadSample() async => {
  ...Map<String, String>.from(
    jsonDecode(await rootBundle.loadString('assets/sample.json')),
  ),
  ...Map<String, String>.from(
    (jsonDecode(await rootBundle.loadString('assets/review.json'))
            as Map)['files']
        as Map,
  ),
};

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final access = NativeVaultAccess();
  final errors = ErrorLog(
    access,
    version: appVersion,
    os: '${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
  );
  captureErrors(errors);
  // 日数の過ぎた不具合の記録を消す。
  unawaited(errors.prune());
  final controller = HubController(
    access,
    sampleLoader: loadSample,
    errorLog: errors,
    // 前面に出している間、同期で届いた変更を1分おきに確かめる（変わっていなければ表示はそのまま）。
    autoReloadInterval: const Duration(seconds: 60),
  );
  // 配布版では、組み立てられなかった部分が灰色の面になるだけなので、記録を開ける表示にする。
  // 開発中は、エラーの内容が出るFlutterの表示のままにする。
  if (!kDebugMode) {
    ErrorWidget.builder = (_) => ErrorPlaceholder(controller: controller);
  }
  runApp(ContextHubApp(controller: controller));
}

/// Androidが数時間おきに呼ぶ、アプリを閉じている間の確認待ちの確認。画面は作らない。
@pragma('vm:entry-point')
Future<void> attentionCheck() async {
  WidgetsFlutterBinding.ensureInitialized();
  await runBackgroundCheck(NativeVaultAccess());
}

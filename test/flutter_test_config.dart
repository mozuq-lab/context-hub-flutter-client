import 'dart:async';

import 'package:context_hub_client/core/models.dart';
import 'package:flutter_test/flutter_test.dart';

/// どのテストも、見本のVaultと同じ午前4時の区切りから始める。
///
/// 見本を開く前に数えた日と、開いた後の日が、日本時間の0時〜4時に動かしたときも食い違わないように。
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  // 前のテストで開いたVault（区切りの欄のない見本など）の区切りも、次のテストへ持ち越さない。
  void reset() {
    hubDayStart = dayStartDefault;
    hubNow = DateTime.now;
  }

  reset();
  setUp(reset);
  await testMain();
}

import 'dart:async';

import 'package:context_hub_client/core/models.dart';

/// どのテストも、見本のVaultと同じ午前4時の区切りから始める。
///
/// 見本を開く前に数えた日と、開いた後の日が、日本時間の0時〜4時に動かしたときも食い違わないように。
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  hubDayStart = dayStartDefault;
  await testMain();
}

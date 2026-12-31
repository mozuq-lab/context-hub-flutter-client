import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/main.dart' show loadSample, openVaultAccess;
import 'package:context_hub_client/ui/app.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

/// iPad（シミュレーターを含む）で、架空Vaultの窓口につないで読む・送る。実Vaultの窓口には使わない。
///
///   flutter test integration_test/remote_test.dart -d （iPad） \
///     --dart-define=HUB_URL=http://127.0.0.1:8787 --dart-define=HUB_TOKEN=（合鍵）
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const url = String.fromEnvironment('HUB_URL'),
      token = String.fromEnvironment('HUB_TOKEN'),
      // 画面を外から撮るときに、止めておく秒数。
      hold = int.fromEnvironment('HOLD_SECONDS');
  testWidgets('窓口につなぎ、読んで、メモを送る', (tester) async {
    final access = openVaultAccess(),
        c = HubController(access, sampleLoader: loadSample);
    Future<void> settle(bool Function() done) async {
      for (var i = 0; i < 300 && !done(); i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pumpAndSettle();
    }

    Future<void> show(String name) async {
      debugPrint('画面: $name');
      for (var i = 0; i < hold * 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await tester.pumpWidget(ContextHubApp(controller: c));
    await settle(() => !c.restoring);
    if (c.repository == null) {
      await tester.tap(find.byKey(const Key('welcome-connect')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('connect-url')), url);
      await tester.enterText(find.byKey(const Key('connect-token')), token);
      await show('つなぐ');
      await tester.tap(find.byKey(const Key('connect-submit')));
    }
    await settle(() => c.repository != null && !c.loading);
    expect(c.error, isNull);
    expect(c.remote!.status.value.problem, isNull);
    expect(c.repository!.projects, isNotEmpty);
    await show('ホーム');

    await tester.tap(find.byKey(const Key('new-memo')).hitTestable().first);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('memo-text')),
      'iPadから送った架空のメモ',
    );
    // 保存のボタンは、書いた文を見て押せるようになる。
    await tester.pump();
    await show('メモを書く');
    await tester.ensureVisible(find.byKey(const Key('save-memo')));
    await tester.tap(find.byKey(const Key('save-memo')));
    await settle(
      () =>
          !c.saving &&
          c.ownRequests.isNotEmpty &&
          c.remote!.status.value.unsent == 0,
    );
    expect(c.remote!.status.value.problem, isNull);
    expect(c.pending, isEmpty);
    await show('保存した後');
  }, timeout: const Timeout(Duration(minutes: 5)));
}

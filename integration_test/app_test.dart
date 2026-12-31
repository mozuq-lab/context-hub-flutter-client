import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:uuid/uuid.dart';
import 'package:context_hub_client/main.dart' show loadSample;
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:context_hub_client/storage/capture_service.dart';

import '../test/app_steps.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('実OS bridge: 見本の閲覧・検索・コピー・保存・取り消し・再確認・既存不変', (tester) async {
    final access = NativeVaultAccess();
    final c = HubController(access, sampleLoader: loadSample);
    await tester.pumpWidget(ContextHubApp(controller: c));
    await tester.pumpAndSettle();
    await c.useSample();
    await tester.pumpAndSettle();
    expect(c.error, isNull);
    expect(c.repository!.projects, isNotEmpty);
    Future<Map<String, String>> files() async =>
        (await access.readSnapshot(c.location!)).files;
    final before = await files();
    await readSample(tester, c);
    await writeMemo(tester, '実OS bridgeの架空テストメモ');
    expect(added(before, await files()).single.key, startsWith('Input/REQ-'));
    // 案内の「取り消す」で、OSの保存先からも依頼が消える。
    await undoLast(tester);
    expect(added(before, await files()), isEmpty);
    await writeMemo(tester, '実OS bridgeの架空テストメモ');
    final operation = const Uuid().v4();
    final draft = CaptureDraft(
      operationId: operation,
      text: '実OS排他・再起動確認\n原文保持',
    );
    final service = CaptureService(access, c.location!);
    final saved = await service.save(draft);
    expect(saved.saved, isTrue);
    expect(
      (await CaptureService(access, c.location!).save(draft)).requestId,
      saved.requestId,
    );
    expect((await service.confirm(operation)).saved, isTrue);
    final after = await files();
    for (final entry in before.entries) {
      expect(after[entry.key], entry.value, reason: entry.key);
    }
    expect(after.length, before.length + 2);
    await expectLater(
      NativeVaultAccess.channel.invokeMethod('writeRequest', {
        'handle': c.location!.handle,
        'requestId': '../outside',
        'raw': '拒否',
      }),
      throwsA(isA<PlatformException>()),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}

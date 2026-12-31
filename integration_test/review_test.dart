import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:uuid/uuid.dart';
import 'package:context_hub_client/main.dart' show loadSample;
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/review_candidates.dart';
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:context_hub_client/storage/review_service.dart';

import '../test/app_steps.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('実OS bridge: 候補ともとのメモの確認・取り消し・方針にする依頼・既存ファイル不変', (t) async {
    final access = NativeVaultAccess(),
        c = HubController(NativeVaultAccess(), sampleLoader: loadSample);
    await t.pumpWidget(ContextHubApp(controller: c));
    await t.pumpAndSettle();
    await c.useSample();
    await t.pumpAndSettle();
    expect(c.error, isNull);
    Future<Map<String, String>> files() async =>
        (await access.readSnapshot(c.location!)).files;
    final before = await files();
    expect(c.review!.pending.length, 4);
    // もとのメモを確かめ、使う場所を選んで方針にする。1度目は案内から取り消し、OSの保存先からも依頼が消えることを見る。
    final item = c.review!.pending.firstWhere((i) => i.kind == 'decision'),
        doc = await adoptPolicy(t, item, files);
    final after = await files();
    for (final e in before.entries) {
      expect(after[e.key], e.value, reason: e.key);
    }
    expect(doc.body, '');
    expect(doc.meta['operation'], 'knowledge-approve');
    expect(doc.meta['candidate_id'], item.id);
    final project = c.review!.pending.firstWhere((i) => i.kind == 'project');
    final operation = const Uuid().v4();
    final service = ReviewService(access, c.location!),
        saved = await service.submit(operation, project, 'reject');
    expect(saved.saved, isTrue);
    expect(
      (await service.submit(operation, project, 'reject')).requestId,
      saved.requestId,
    );
    final p = parseMarkdown(
      (await access.readRequest(c.location!, saved.requestId))!,
    );
    expect(p.meta['operation'], 'project-reject');
    expect(p.meta['confirmation_token'], project.confirmationToken);
    expect(p.body, '');
    expect(t.takeException(), isNull);
    c.dispose();
  });
}

import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/review_candidates.dart';
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:context_hub_client/ui/app.dart';

import '../test/app_steps.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('実OS bridge: 方針全文・使う場所・使うのをやめる依頼と既存記録の保持', (t) async {
    final fixture =
            jsonDecode(await rootBundle.loadString('assets/scoped-policy.json'))
                as Map,
        files = Map<String, String>.from(fixture['files'] as Map),
        access = NativeVaultAccess(),
        c = HubController(access, sampleLoader: () async => files);
    await t.pumpWidget(ContextHubApp(controller: c));
    await t.pumpAndSettle();
    await c.useSample();
    await t.pumpAndSettle();
    expect(c.error, isNull);
    final before = await access.readSnapshot(c.location!);
    expect(before.files['POLICY.md'], files['POLICY.md']);
    expect(
      await c.context('example'),
      startsWith(fixture['expected']['text'] as String),
    );
    // 確かめる画面に、提案された使う場所が、プロジェクトの名前で出る。
    await adoptInDetail(t, c.review!.pending.single, place: 'プロジェクト: 対象の例');
    final after = await access.readSnapshot(c.location!),
        request = parseMarkdown(added(before.files, after.files).single.value);
    expect(request.meta, containsPair('scope', 'project'));
    expect(request.meta, containsPair('project_id', 'example'));
    await stopPolicy(
      t,
      c.review!.history.firstWhere((i) => i.retirable && i.kind == 'decision'),
    );
    final finalSnapshot = await access.readSnapshot(c.location!);
    final created = added(before.files, finalSnapshot.files).toList();
    expect(created.length, 2);
    expect(
      created.any(
        (e) => parseMarkdown(e.value).meta['operation'] == 'knowledge-retire',
      ),
      isTrue,
    );
    for (final e in before.files.entries) {
      expect(finalSnapshot.files[e.key], e.value, reason: e.key);
    }
    expect(t.takeException(), isNull);
    c.dispose();
  });
}

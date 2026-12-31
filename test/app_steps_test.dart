import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/review_candidates.dart';
import 'package:context_hub_client/main.dart' show loadSample;
import 'package:context_hub_client/ui/app.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'app_steps.dart';
import 'next_access.dart';
import 'policy_test.dart' show scopedFiles;

/// 端末で動かす検査（`integration_test/`）の画面の手順が、いまの画面で通ることを、Macと電話の大きさで確かめる。
void main() {
  const both = TargetPlatformVariant({
    TargetPlatform.macOS,
    TargetPlatform.android,
  });

  Future<(HubController, SeedAccess, VaultFiles)> open(
    WidgetTester t,
    Map<String, String> files,
  ) async {
    t.view.physicalSize = defaultTargetPlatform == TargetPlatform.macOS
        ? const Size(1280, 800)
        : const Size(412, 915);
    t.view.devicePixelRatio = 1;
    final access = SeedAccess(files),
        c = HubController(access, sampleLoader: () async => files);
    String? copied;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return call.method == 'Clipboard.getData' ? {'text': copied} : null;
      },
    );
    addTearDown(() {
      c.dispose();
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      );
    });
    await t.pumpWidget(ContextHubApp(controller: c));
    await t.pumpAndSettle();
    await c.useSample();
    await t.pumpAndSettle();
    return (
      c,
      access,
      () async => (await access.readSnapshot(c.location!)).files,
    );
  }

  testWidgets('見本を読み、メモを書いて取り消す', (t) async {
    final (c, access, _) = await open(t, (await t.runAsync(loadSample))!);
    await readSample(t, c);
    await writeMemo(t, '架空のテストメモ');
    expect(access.sent.single.body.trim(), '架空のテストメモ');
    await undoLast(t);
    expect(access.sent, isEmpty);
    expect(t.takeException(), isNull);
  }, variant: both);

  testWidgets('方針の候補を、確かめてから方針にする', (t) async {
    final (c, _, files) = await open(t, (await t.runAsync(loadSample))!);
    final item = c.review!.pending.firstWhere((i) => i.kind == 'decision'),
        sent = await adoptPolicy(t, item, files);
    expect(
      (sent.meta['operation'], sent.meta['candidate_id'], sent.body),
      ('knowledge-approve', item.id, ''),
    );
    expect(t.takeException(), isNull);
  }, variant: both);

  testWidgets('提案された場所の方針にし、いまの方針を使うのをやめる', (t) async {
    final (c, access, _) = await open(t, scopedFiles());
    await adoptInDetail(t, c.review!.pending.single, place: 'プロジェクト: 対象の例');
    final old = c.review!.history.firstWhere(
      (i) => i.retirable && i.kind == 'decision',
    );
    await stopPolicy(t, old);
    expect(
      [for (final r in access.sent) r.meta['operation']],
      ['knowledge-approve', 'knowledge-retire'],
    );
    expect(t.takeException(), isNull);
  }, variant: both);
}

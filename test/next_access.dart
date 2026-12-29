import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'next_vault.dart';
import 'widget_test.dart' show MemoryUIAccess;

/// 見本のVaultを読む保存先。保存した依頼は、実際のVaultと同じくInputのファイルとして読める。
class SeedAccess extends MemoryUIAccess {
  SeedAccess(this.files);
  Map<String, String> files;

  /// Vaultを読めない（同期の途中など）。
  bool broken = false;

  /// 保存した依頼を読み直しても見つからない（保存できたか確かめられない）。
  bool unsure = false;

  @override
  Future<VaultSnapshot> readSnapshot(VaultLocation location) async {
    if (broken) throw StateError('Vaultを読めません。');
    return VaultSnapshot({
      ...files,
      for (final MapEntry(:key, :value) in requests.entries)
        'Input/$key.md': value,
    });
  }

  @override
  Future<String?> readRequest(VaultLocation l, String id) async =>
      unsure ? throw StateError('読取不可') : requests[id];

  /// 保存した依頼の、先頭の項目と本文（古い順）。
  List<MarkdownDocument> get sent => [
    for (final raw in requests.values) parseMarkdown(raw),
  ];
}

/// 見本の行[seeds]を開いたアプリを、[size]の画面で「次の一手」から始める。
Future<(HubController, SeedAccess)> startNext(
  WidgetTester tester,
  List<Seed> seeds, {
  Size size = const Size(1280, 1600),
  Map<String, ({String title, String moved})> projects = const {},
  Map<String, String> Function(Map<String, String> files)? change,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  final files = nextVault(seeds, projects: projects),
      access = SeedAccess(change?.call(files) ?? files),
      c = HubController(access, sampleLoader: () async => access.files);
  addTearDown(() {
    c.dispose();
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pumpWidget(ContextHubApp(controller: c));
  await tester.pumpAndSettle();
  await c.useSample();
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('nav-next')).last);
  await tester.pumpAndSettle();
  return (c, access);
}

/// [index]番目の見本の行の鍵に付く、項目キーの頭。
String seedTag(List<Seed> seeds, int index) =>
    seedKey(seeds, index).substring(0, 12);

/// 見えるところまで送ってから押す。
Future<void> press(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/ui/app.dart';
import 'controller_test.dart' show UIAccess;
import 'fixtures.dart';
import 'nav_helpers.dart';
import 'package:context_hub_client/ui/look/pick.dart';
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:context_hub_client/core/models.dart' show digest;

class MemoryUIAccess extends UIAccess {
  final states = <String, String>{}, requests = <String, String>{};
  @override
  Future<void> init() async {}
  @override
  Future<String?> readState(String name) async => states[name];
  @override
  Future<void> writeState(
    String name,
    String raw, {
    bool exclusive = false,
  }) async {
    if (exclusive && states.containsKey(name)) {
      throw StateError('既存');
    }
    states[name] = raw;
  }

  /// 操作の記録の一覧を読んだ回数。
  int journalLists = 0;
  @override
  Future<List<String>> listJournals() async {
    journalLists++;
    return states.keys.where((n) => n != 'settings.json').toList();
  }

  @override
  Future<String?> readRequest(VaultLocation l, String id) async => requests[id];
  @override
  Future<void> writeRequest(VaultLocation l, String id, String raw) async {
    if (requests.containsKey(id)) {
      throw StateError('既存');
    }
    requests[id] = raw;
    writes++;
  }

  @override
  Future<String> withdrawRequest(
    VaultLocation l,
    String id,
    String expectedSha256,
  ) async {
    final raw = requests[id];
    if (raw == null) return 'missing';
    if (digest(raw) != expectedSha256) return 'changed';
    requests.remove(id);
    return 'withdrawn';
  }
}

void main() {
  testWidgets('サンプル→プロジェクト→原文→検索→コピー→メモ保存を操作できる', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    final access = MemoryUIAccess();
    await access.init();
    final c = HubController(access, sampleLoader: () async => fixture().files);
    String? clipboard;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard = call.arguments['text'];
        }
        return null;
      },
    );
    addTearDown(() async {
      c.dispose();
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      );
    });
    await tester.pumpWidget(ContextHubApp(controller: c));
    await tester.pumpAndSettle();
    await tester.tap(find.text('サンプルで試す'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('project-context-hub')).first);
    await tester.pumpAndSettle();
    expect(find.text('現在地'), findsWidgets);
    await tester.tap(find.byKey(const Key('copy-context')));
    await tester.pumpAndSettle();
    expect(clipboard, contains('IN-'));
    // 行を押すと、右の欄に、もとの記録が出る。
    final item = c.repository!.projects['context-hub']!.nowItems.first;
    await openNextRow(tester, item.key.substring(0, 12));
    await tapShown(tester, find.byKey(const Key('source-record')).first);
    expect(recordPage, findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await openPage(tester, 'search');
    await tester.enterText(find.byKey(const Key('search-query')), '同期');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('search-count')), findsOneWidget);
    expect(find.byType(HubPick), findsWidgets);
    await tester.tap(find.byKey(const Key('new-memo')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('memo-text')), '雑な思いつきを保存');
    await tester.pump();
    await tester.tap(find.byKey(const Key('save-memo')));
    await tester.pumpAndSettle();
    // 保存できたら面を閉じて、下の案内で知らせる。
    expect(find.byKey(const Key('memo-text')), findsNothing);
    expect(find.textContaining('保存しました。'), findsOneWidget);
    expect(access.writes, 1);
  });
  testWidgets('狭い画面でも下のタブから最近のメモを開ける', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    final access = MemoryUIAccess();
    await access.init();
    final c = HubController(access, sampleLoader: () async => fixture().files);
    addTearDown(() async {
      c.dispose();
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(ContextHubApp(controller: c));
    await tester.pumpAndSettle();
    await tester.tap(find.text('サンプルで試す'));
    await tester.pumpAndSettle();
    // 狭い画面では、書いたメモは下のタブの「記録」に並ぶ。押すと、下から出る面に中身を出す。
    await openPage(tester, 'recent');
    expect(topTitle(tester), '記録');
    await tapShown(tester, find.byType(HubPick).first);
    expect(find.byKey(const Key('next-sheet')), findsOneWidget);
    expect(find.byKey(const Key('record-body')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

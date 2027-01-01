import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/storage/recent_store.dart';
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:context_hub_client/ui/app.dart';

import 'nav_helpers.dart';
import 'package:context_hub_client/ui/look/tap.dart';
import 'widget_test.dart' show MemoryUIAccess;
import 'fixtures.dart';

final _key = 'a' * 64;

/// 最近開いたものの状態ファイルの読み出しが[failures]回だけ失敗する端末。
class _FlakyAccess extends MemoryUIAccess {
  int failures = 0;
  @override
  Future<String?> readState(String name) async {
    if (name == RecentStore.fileName && failures > 0) {
      failures--;
      throw StateError('読めません');
    }
    return super.readState(name);
  }
}

void main() {
  group('RecentStore', () {
    test('Vaultごとに新しい順で残し、読めない行は飛ばす', () async {
      final access = MemoryUIAccess();
      final store = RecentStore(access);
      await store.write('vault-a', [
        RecentEntry('project', 'context-hub', 'ContextHub'),
        RecentEntry('item', RecentEntry.itemId('_unassigned', _key), '牛乳を買う'),
        RecentEntry('day', '2026-12-01', '2026-12-01（火）'),
      ]);
      await store.write('vault-b', [RecentEntry('person', 'tanaka', '田中さん')]);
      final again = RecentStore(access);
      expect(
        [for (final e in (await again.read('vault-a'))!) '${e.kind}:${e.id}'],
        ['project:context-hub', 'item:_unassigned:$_key', 'day:2026-12-01'],
      );
      expect((await again.read('vault-b'))!.single.title, '田中さん');
      expect(await again.read('vault-c'), isEmpty);
    });

    test('形の違う記録・重複・壊れたファイルは読み飛ばす', () async {
      final access = MemoryUIAccess();
      final at = DateTime.utc(2026, 12, 1).toIso8601String();
      Map<String, String> row(String kind, String id) => {
        'kind': kind,
        'id': id,
        'title': 't',
        'at': at,
      };
      access.states[RecentStore.fileName] = jsonEncode({
        'version': 1,
        'vaults': {
          'v': [
            row('project', 'Bad Id'),
            row('record', 'record-${'b' * 24}'),
            row('record', 'record-${'b' * 24}'),
            row('day', '2026-02-30'),
            row('item', 'no-key'),
            row('unknown', 'x'),
            {'kind': 'project'},
          ],
        },
      });
      final items = (await RecentStore(access).read('v'))!;
      expect([for (final e in items) e.id], ['record-${'b' * 24}']);

      access.states[RecentStore.fileName] = '{壊れた';
      expect(await RecentStore(access).read('v'), isEmpty);
    });

    test('件数とVaultの数に上限を設ける', () async {
      final access = MemoryUIAccess();
      final store = RecentStore(access);
      await store.write('v', [
        for (var i = 0; i < RecentStore.maxItems + 5; i++)
          RecentEntry(
            'day',
            '2026-01-${(i % 28 + 1).toString().padLeft(2, '0')}',
            '$i',
          ),
      ]);
      expect((await store.read('v'))!.length, RecentStore.maxItems);
      for (var i = 0; i <= RecentStore.maxVaults; i++) {
        await store.write('vault-$i', [
          RecentEntry(
            'project',
            'p-$i',
            'p',
            at: DateTime.utc(2026, 1, 1).add(Duration(days: i)),
          ),
        ]);
      }
      final kept =
          jsonDecode(access.states[RecentStore.fileName]!)['vaults'] as Map;
      expect(kept.length, RecentStore.maxVaults);
    });

    test('長い見出しが多くても、状態ファイルの上限（64KiB）に収めて保存する', () async {
      final access = MemoryUIAccess();
      final store = RecentStore(access);
      for (var v = 0; v < RecentStore.maxVaults; v++) {
        await store.write('vault-$v', [
          for (var i = 0; i < RecentStore.maxItems; i++)
            RecentEntry(
              'project',
              'p-$i',
              '長い見出し' * 30,
              at: DateTime.utc(2026, 1, 1).add(Duration(days: v, minutes: i)),
            ),
        ]);
      }
      final raw = access.states[RecentStore.fileName]!;
      expect(utf8.encode(raw).length, lessThanOrEqualTo(RecentStore.budget));
      // 最後に書いたVaultの履歴は残り、古いVaultの履歴から捨てる。
      final kept = (jsonDecode(raw)['vaults'] as Map);
      expect(kept['vault-${RecentStore.maxVaults - 1}'], hasLength(RecentStore.maxItems));
      expect(kept.containsKey('vault-0'), isFalse);
    });

    test('見出しは1行にそろえ、長いものは切る', () {
      final e = RecentEntry('project', 'p-1', '  a\nb\t c  ');
      expect(e.title, 'a b c');
      final long = RecentEntry('project', 'p-1', 'あ' * 300);
      expect(long.title.runes.length, RecentEntry.titleChars);
      expect(long.title.endsWith('…'), isTrue);
    });

    test('操作journalとして扱わない', () {
      expect(CaptureService.nonJournalStates, contains(RecentStore.fileName));
    });
  });

  group('HubController', () {
    test('開いたものを先頭へ移し、外す・消すができ、次に開いたときも残る', () async {
      final access = MemoryUIAccess();
      final c = HubController(
        access,
        sampleLoader: () async => fixture().files,
      );
      await c.useSample();
      final project = c.repository!.orderedProjects.first;
      final record = c.repository!.recent.first;
      await c.rememberRecent('project', project.id, project.title);
      await c.rememberRecent('record', record.id, record.title);
      await c.rememberRecent('project', project.id, project.title);
      // 形の違う鍵は残さない。
      await c.rememberRecent('project', 'Bad Id', 'x');
      expect([for (final e in c.recents) e.id], [project.id, record.id]);
      c.dispose();

      final c2 = HubController(
        access,
        sampleLoader: () async => fixture().files,
      );
      addTearDown(c2.dispose);
      await c2.useSample();
      expect([for (final e in c2.recents) e.id], [project.id, record.id]);
      await c2.forgetRecent(c2.recents.first);
      expect([for (final e in c2.recents) e.id], [record.id]);
      await c2.clearRecents();
      expect(c2.recents, isEmpty);
    });

    test('一度読めなかった後に開いても、保存済みの履歴を消さない', () async {
      final access = _FlakyAccess();
      final c = HubController(
        access,
        sampleLoader: () async => fixture().files,
      );
      addTearDown(c.dispose);
      await c.activate(const VaultLocation('a', 'A'));
      await c.rememberRecent('day', '2026-12-01', '2026-12-01');
      await c.rememberRecent('day', '2026-12-02', '2026-12-02');
      final c2 = HubController(
        access,
        sampleLoader: () async => fixture().files,
      );
      addTearDown(c2.dispose);
      access.failures = 1;
      await c2.activate(const VaultLocation('a', 'A'));
      expect(c2.recents, isEmpty);
      await c2.rememberRecent('day', '2026-12-03', '2026-12-03');
      expect([for (final e in c2.recents) e.id], [
        '2026-12-03',
        '2026-12-02',
        '2026-12-01',
      ]);
    });

    test('別のVaultの履歴は混ぜない', () async {
      final access = MemoryUIAccess();
      final c = HubController(
        access,
        sampleLoader: () async => fixture().files,
      );
      addTearDown(c.dispose);
      await c.activate(const VaultLocation('a', 'A'));
      await c.rememberRecent('day', '2026-12-01', '2026-12-01');
      await c.activate(const VaultLocation('b', 'B'));
      expect(c.recents, isEmpty);
      await c.rememberRecent('day', '2026-12-02', '2026-12-02');
      await c.activate(const VaultLocation('a', 'A'));
      expect([for (final e in c.recents) e.id], ['2026-12-01']);
    });
  });

  testWidgets('開いたプロジェクトを、「記録」の検索欄の「最近開いたもの」から開き直し、履歴から外せる', (tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final access = MemoryUIAccess();
    final c = HubController(access, sampleLoader: () async => fixture().files);
    addTearDown(c.dispose);
    await tester.pumpWidget(ContextHubApp(controller: c));
    await tester.pumpAndSettle();
    await tester.tap(find.text('サンプルで試す'));
    await tester.pumpAndSettle();

    final project = c.repository!.orderedProjects.first;
    await tester.tap(find.byKey(Key('project-${project.id}')));
    await tester.pumpAndSettle();
    expect(c.recents.single.id, project.id);

    // 欄が空で、止まっている間だけ出す。
    await openPage(tester, 'recent');
    final hints = find.byKey(const Key('search-recents')),
        row = find.byKey(Key('recent-project-${project.id}'));
    expect(hints, findsNothing);
    await openPage(tester, 'search');
    expect(hints, findsOneWidget);
    await tester.enterText(find.byKey(const Key('search-query')), '同期');
    await tester.pumpAndSettle();
    expect(hints, findsNothing);
    await tester.tap(find.byKey(const Key('search-erase')));
    await tester.pumpAndSettle();
    expect(hints, findsOneWidget);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('copy-context')), findsOneWidget);
    expect(c.recents.single.id, project.id);

    // 1件だけでも、履歴から外せる。
    await openPage(tester, 'search');
    expect(find.byKey(const Key('recents-clear')), findsOneWidget);
    await tester.tap(find.byKey(Key('recent-forget-project-${project.id}')));
    await tester.pumpAndSettle();
    expect(c.recents, isEmpty);
    expect(hints, findsNothing);
  });

  testWidgets('「最近開いたもの」は5件まで出し、残りを開いてから、確かめて全部消せる', (tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final access = MemoryUIAccess();
    final c = HubController(access, sampleLoader: () async => fixture().files);
    addTearDown(c.dispose);
    await tester.pumpWidget(ContextHubApp(controller: c));
    await tester.pumpAndSettle();
    await tester.tap(find.text('サンプルで試す'));
    await tester.pumpAndSettle();
    for (var d = 1; d <= 7; d++) {
      await c.rememberRecent('day', '2026-12-0$d', '12月$d日');
    }
    await c.rememberRecent('project', 'gone', 'なくなったプロジェクト');
    await openPage(tester, 'search');
    Finder day(int d) => find.byKey(Key('recent-day-2026-12-0$d'));
    // 見つからないものは、そう示し、押せない。
    final gone = find.byKey(const Key('recent-project-gone'));
    expect(tester.widget<HubTap>(gone).label, contains('見つかりません'));
    expect(tester.widget<HubTap>(gone).onTap, isNull);
    expect(day(4), findsOneWidget);
    expect(day(3), findsNothing);
    expect(find.byKey(const Key('recents-clear')), findsNothing);
    await tester.tap(find.text('ほか3件'));
    await tester.pumpAndSettle();
    expect(day(1), findsOneWidget);
    // やめれば消さない。
    await tester.tap(find.byKey(const Key('recents-clear')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('やめる'));
    await tester.pumpAndSettle();
    expect(c.recents, hasLength(8));
    // 検索欄に止まったまま開き直しても、手がかりは出る。
    await openPage(tester, 'search');
    await tester.tap(find.text('ほか3件'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('recents-clear')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirm-action')));
    await tester.pumpAndSettle();
    expect(c.recents, isEmpty);
    expect(tester.takeException(), isNull);
  });
}

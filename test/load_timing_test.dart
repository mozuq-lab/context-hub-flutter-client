import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/load_timing.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:context_hub_client/ui/app.dart';
import 'widget_test.dart' show MemoryUIAccess;
import 'fixtures.dart';

const _location = {'handle': 'saved', 'name': '保存済み', 'identity': 'saved'};

/// 端末が測った内訳を付けて返し、起動時の読取をテストが渡すまで止められる端末。
class TimedAccess extends MemoryUIAccess {
  Completer<void>? hold;
  int fullReads = 0, refreshes = 0;
  SnapshotTimings? timings = const SnapshotTimings(
    listMs: 1200,
    readMs: 10400,
    totalMs: 11700,
    folders: 106,
    launchMs: 900,
  );
  @override
  Future<VaultSnapshot> readSnapshot(VaultLocation location) async {
    fullReads++;
    await hold?.future;
    final base = fixture();
    return VaultSnapshot(
      base.files,
      stamps: {for (final path in base.files.keys) path: '1:1'},
      timings: timings,
    );
  }

  @override
  Future<VaultSnapshot> refreshSnapshot(
    VaultLocation location,
    VaultSnapshot previous,
  ) async {
    refreshes++;
    return VaultSnapshot(
      previous.files,
      stamps: previous.stamps,
      reused: previous.files.length,
      timings: const SnapshotTimings(
        listMs: 700,
        readMs: 0,
        totalMs: 700,
        folders: 106,
      ),
    );
  }
}

void main() {
  test('端末の内訳は、形が合うときだけ読む', () {
    final t = SnapshotTimings.parse({
      'listMs': 1200,
      'readMs': 10400,
      'totalMs': 11700,
      'folders': 106,
      'launchMs': 900,
    })!;
    expect((t.listMs, t.readMs, t.totalMs, t.folders, t.launchMs), (
      1200,
      10400,
      11700,
      106,
      900,
    ));
    // 起動して最初の読取のほかには、起動からの時間は付かない。
    expect(
      SnapshotTimings.parse({
        'listMs': 1,
        'readMs': 2,
        'totalMs': 3,
        'folders': 4,
      })!.launchMs,
      isNull,
    );
    // 測らない端末・版（Macなど）と、形の違うもの。
    expect(SnapshotTimings.parse(null), isNull);
    expect(SnapshotTimings.parse('1200'), isNull);
    expect(SnapshotTimings.parse({'listMs': 1, 'readMs': 2}), isNull);
    expect(
      SnapshotTimings.parse({
        'listMs': -1,
        'readMs': 2,
        'totalMs': 3,
        'folders': 4,
      }),
      isNull,
    );
    expect(
      SnapshotTimings.parse({
        'listMs': 1,
        'readMs': 2,
        'totalMs': 3,
        'folders': 4,
        'launchMs': 'x',
      })!.launchMs,
      isNull,
    );
  });

  test('端末の読取結果に付いた内訳を、読み込んだ記録に残す', () {
    const timings = SnapshotTimings(
      listMs: 1,
      readMs: 2,
      totalMs: 3,
      folders: 4,
    );
    final merged = mergeSnapshot(
      files: {'a.md': '新しい'},
      unchanged: ['b.md'],
      stamps: const {},
      warnings: const [],
      recognized: true,
      previous: {'b.md': '前回'},
      timings: timings,
    );
    expect(merged.timings, same(timings));
    expect(merged.reused, 1);
  });

  test('かかった時間は秒で示し、内訳は上から順に読める行にする', () {
    expect(secondsLabel(0), '0.1秒未満');
    expect(secondsLabel(99), '0.1秒未満');
    expect(secondsLabel(100), '0.1秒');
    expect(secondsLabel(12340), '12.3秒');
    final timing = LoadTiming(
      at: DateTime(2026, 12, 6, 10, 5),
      readMs: 11800,
      read: 734,
      reused: 0,
      parseMs: 200,
      totalMs: 12500,
      device: const SnapshotTimings(
        listMs: 1200,
        readMs: 10400,
        totalMs: 11700,
        folders: 106,
        launchMs: 900,
      ),
    );
    expect(timing.otherMs, 500);
    // 起動して最初の読込では、画面を作り始めてから読み始めるまでも合計に足す。
    expect(timing.wholeMs, 13400);
    expect(loadTimingLines(timing), [
      'アプリの起動から読み始めるまで: 0.9秒',
      'Vaultの読み取り: 11.8秒',
      '　フォルダーの一覧: 1.2秒（106個）',
      '　本文の読み取り: 10.4秒（734件）',
      '　前回の本文を引き継いだファイル: 0件',
      '読んだ記録の解析: 0.2秒',
      'そのほか（端末の設定・保存の確認など）: 0.5秒',
    ]);
    // 端末が内訳を測らないとき（Macなど）と、保存前の確認の読み直し（解析と合計は測らない）。
    final plain = LoadTiming(
      at: DateTime(2026, 12, 6),
      readMs: 40,
      read: 3,
      reused: 731,
    );
    expect((plain.otherMs, plain.wholeMs), (null, null));
    expect(loadTimingLines(plain), [
      'Vaultの読み取り: 0.1秒未満',
      '　本文を読んだファイル: 3件',
      '　前回の本文を引き継いだファイル: 731件',
    ]);
  });

  test('起動時の読込・最後の読込・保存前の確認の読み直しの時間を、別々に残す', () async {
    final access = TimedAccess()..states['settings.json'] = jsonEncode(_location);
    final c = HubController(access, sampleLoader: () async => fixture().files);
    addTearDown(c.dispose);
    expect((c.startupLoad, c.lastLoad, c.lastFullRead), (null, null, null));
    await c.restore();
    final startup = c.startupLoad!;
    expect(c.lastLoad, same(startup));
    expect(startup.read, fixture().files.length);
    expect(startup.reused, 0);
    expect(startup.device!.launchMs, 900);
    expect(startup.parseMs, isNotNull);
    expect(startup.totalMs, isNotNull);
    expect(c.lastFullRead, isNull);
    expect(c.restoring, isFalse);

    // 再読込は変わったファイルだけを読む。起動時の記録は残したまま、最後の読込だけを入れ替える。
    await c.reload();
    expect(c.startupLoad, same(startup));
    expect(c.lastLoad, isNot(same(startup)));
    expect(c.lastLoad!.read, 0);
    expect(c.lastLoad!.reused, fixture().files.length);
    expect(c.lastLoad!.device!.launchMs, isNull);
    expect(access.refreshes, 1);

    // 保存前の確認（コピーの前の読み直し）は、Vault全体を読み直す。
    final reads = access.fullReads;
    await c.context('context-hub');
    expect(access.fullReads, greaterThan(reads));
    expect(c.lastFullRead!.read, fixture().files.length);
    expect(c.lastFullRead!.parseMs, isNull);
    expect(c.startupLoad, same(startup));
  });

  test('保存先がないときは、起動時の読込を記録しない', () async {
    final c = HubController(
      MemoryUIAccess(),
      sampleLoader: () async => fixture().files,
    );
    addTearDown(c.dispose);
    await c.restore();
    expect((c.startupLoad, c.lastLoad, c.restoring), (null, null, false));
    // 起動の後で選んだVaultの読込は、最後の読込にだけ残す。
    await c.useSample();
    expect(c.startupLoad, isNull);
    expect(c.lastLoad, isNotNull);
  });

  testWidgets('選んであるVaultを読んでいる間は、選び直しの画面ではなく読み込み中と示す', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    final access = TimedAccess()
      ..states['settings.json'] = jsonEncode(_location)
      ..hold = Completer<void>();
    final c = HubController(access, sampleLoader: () async => fixture().files);
    addTearDown(() {
      c.dispose();
      tester.view.reset();
    });
    await tester.pumpWidget(ContextHubApp(controller: c));
    await tester.pump();
    expect(find.byKey(const Key('vault-loading')), findsOneWidget);
    expect(find.text('Vaultを読み込んでいます…'), findsOneWidget);
    expect(find.text('Vaultフォルダーを選ぶ'), findsNothing);

    access.hold!.complete();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('vault-loading')), findsNothing);
    expect(find.text('Vaultフォルダーを選ぶ'), findsNothing);
    expect(c.repository, isNotNull);
  });

  testWidgets('保存先がなければ、Vaultを選ぶ画面を出す', (tester) async {
    final c = HubController(
      MemoryUIAccess(),
      sampleLoader: () async => fixture().files,
    );
    addTearDown(c.dispose);
    await tester.pumpWidget(ContextHubApp(controller: c));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('vault-loading')), findsNothing);
    expect(find.text('Vaultフォルダーを選ぶ'), findsOneWidget);
  });

  testWidgets('設定で、読み込みにかかった時間の内訳を見られる', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    final access = TimedAccess()..states['settings.json'] = jsonEncode(_location);
    final c = HubController(access, sampleLoader: () async => fixture().files);
    addTearDown(() {
      c.dispose();
      tester.view.reset();
    });
    await tester.pumpWidget(ContextHubApp(controller: c));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('nav-settings')));
    await tester.pumpAndSettle();
    final row = find.byKey(const Key('load-timing'));
    await tester.ensureVisible(row);
    expect(
      find.descendant(of: row, matching: find.textContaining('起動時 ')),
      findsOneWidget,
    );
    await tester.tap(row);
    await tester.pumpAndSettle();
    final dialog = find.byKey(const Key('load-timing-dialog'));
    expect(dialog, findsOneWidget);
    expect(
      find.descendant(of: dialog, matching: find.textContaining('起動時（')),
      findsOneWidget,
    );
    expect(find.text('アプリの起動から読み始めるまで: 0.9秒'), findsOneWidget);
    expect(find.text('　フォルダーの一覧: 1.2秒（106個）'), findsOneWidget);
    expect(
      find.text('　本文の読み取り: 10.4秒（${fixture().files.length}件）'),
      findsOneWidget,
    );
    // 起動時の読込のほかに読み込んでいなければ、同じ内容を「最後の読み込み」として並べない。
    expect(find.textContaining('最後の読み込み（'), findsNothing);
    await tester.tap(find.text('閉じる'));
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);
  });
}

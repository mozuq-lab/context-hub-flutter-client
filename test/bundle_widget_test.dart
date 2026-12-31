import 'dart:convert';

import 'package:context_hub_client/core/repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/storage/basket_store.dart';
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/look/buttons.dart';

import 'nav_helpers.dart';
import 'widget_test.dart' show MemoryUIAccess;
import 'fixtures.dart';

Future<HubController> open(WidgetTester tester, MemoryUIAccess access) async {
  final c = HubController(access, sampleLoader: () async => fixture().files);
  addTearDown(c.dispose);
  await tester.pumpWidget(ContextHubApp(controller: c));
  await tester.pumpAndSettle();
  // 2回目以降は、前回開いたVault（サンプル）を設定から開き直す。
  if (find.text('サンプルで試す').evaluate().isNotEmpty) {
    await tester.tap(find.text('サンプルで試す'));
    await tester.pumpAndSettle();
  }
  return c;
}

/// Vaultの読取や状態ファイルの読み出しを1回だけ失敗させる。
class FlakyAccess extends MemoryUIAccess {
  bool failSnapshot = false, failBasket = false;
  @override
  Future<VaultSnapshot> readSnapshot(VaultLocation location) {
    if (failSnapshot) {
      failSnapshot = false;
      throw StateError('一時的に読めません');
    }
    return super.readSnapshot(location);
  }

  @override
  Future<String?> readState(String name) async {
    if (failBasket && name == BasketStore.fileName) {
      failBasket = false;
      throw StateError('一時的に読めません');
    }
    return super.readState(name);
  }
}

void main() {
  test('Vaultを開けなかった後の再読込でも、残したかごを読んでから変える', () async {
    final access = FlakyAccess();
    await access.init();
    final first = HubController(
      access,
      sampleLoader: () async => fixture().files,
    );
    await first.useSample();
    final recent = first.repository!.recent;
    await first.toggleBasket(recent[0].id);
    await first.toggleBasket(recent[1].id);
    final target = first.location!;
    first.dispose();

    final c = HubController(access, sampleLoader: () async => fixture().files);
    addTearDown(c.dispose);
    access.failSnapshot = true;
    await c.activate(target);
    expect(c.error, isNotNull);
    await c.reload();
    expect(c.basket.ids, [recent[0].id, recent[1].id]);
    await c.toggleBasket(recent[2].id);
    expect(c.basket.ids, [recent[0].id, recent[1].id, recent[2].id]);
  });

  test('かごの状態ファイルを読めないときは書かず、ほかのVaultのかごを消さない', () async {
    final access = FlakyAccess();
    access.states[BasketStore.fileName] = jsonEncode({
      'version': 1,
      'vaults': {
        'other-vault': {
          'ids': ['record-${'1' * 24}'],
          'max': 6000,
          'at': '2026-11-01T00:00:00Z',
        },
      },
    });
    access.failBasket = true;
    final store = BasketStore(access);
    expect((await store.read('this-vault')).ids, isEmpty);
    await store.write('this-vault', Basket(ids: ['record-${'2' * 24}']));
    expect(access.states[BasketStore.fileName], contains('other-vault'));
    // 次に読めたときは、ほかのVaultのかごを残したまま書く。
    await store.write('this-vault', Basket(ids: ['record-${'2' * 24}']));
    final saved = access.states[BasketStore.fileName]!;
    expect(saved, contains('other-vault'));
    expect(saved, contains('2' * 24));
  });

  String? clipboard;
  setUp(() => clipboard = null);
  void wide(WidgetTester tester) {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard = call.arguments['text'];
        }
        return null;
      },
    );
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      );
    });
  }

  /// 「記録」の一覧の[record]を選び、「ほか」から文脈かごに入れる。
  Future<void> put(WidgetTester t, HubRecord record) async {
    await showInNext(t, find.byKey(Key('record-row-${record.id}')));
    await t.tap(find.byKey(Key('record-row-${record.id}')));
    await t.pumpAndSettle();
    await pressRecordMore(t, 'record-basket');
  }

  testWidgets('記録の「ほか」からかごに入れ、並べ替えてまとめてコピーし、端末に残る', (tester) async {
    wide(tester);
    final access = MemoryUIAccess();
    await access.init();
    final c = await open(tester, access);
    final recent = c.repository!.recent;
    await openPage(tester, 'recent');
    await put(tester, recent[0]);
    expect(find.textContaining('文脈かごに入れました（1件）'), findsOneWidget);
    expect(find.text('文脈かごから外す'), findsOneWidget);
    await put(tester, recent[1]);
    expect(c.basket.ids, [recent[0].id, recent[1].id]);
    // かごに入れたものがある間だけ、「記録」に件数を添えて入口を出す。
    await openRecordNav(tester);
    final entry = find.byKey(const Key('records-basket'));
    expect(tester.widget<HubLine>(entry).note, '2件');
    await tapShown(tester, entry);
    expect(topTitle(tester), '文脈かご');

    // 並べ替えは、行を押した先で行う。続けて押せるよう、右の欄は開いたままにする。
    final box = find.byKey(const Key('basket-box')),
        up = find.byKey(const Key('basket-up')),
        down = find.byKey(const Key('basket-down'));
    bool able(Finder f) =>
        tester.widget<ButtonStyleButton>(f).onPressed != null;
    expect(box, findsNothing);
    await tester.tap(find.byKey(Key('record-row-${recent[0].id}')));
    await tester.pumpAndSettle();
    expect(find.text('2件のうち1番目に渡します。'), findsOneWidget);
    expect((able(up), able(down)), (false, true));
    await tester.tap(down);
    await tester.pumpAndSettle();
    expect(c.basket.ids, [recent[1].id, recent[0].id]);
    expect(find.text('2件のうち2番目に渡します。'), findsOneWidget);
    expect((able(up), able(down)), (true, false));
    final rows = [
      for (final r in recent.take(2))
        tester.getTopLeft(find.byKey(Key('record-row-${r.id}'))).dy,
    ];
    expect(rows[1], lessThan(rows[0]));

    await tester.tap(find.text('12000字'));
    await tester.pumpAndSettle();
    expect(c.basket.maxChars, 12000);
    await tester.tap(find.byKey(const Key('copy-bundle')));
    await tester.pumpAndSettle();
    expect(clipboard, contains('# 選んだ記録（2件）'));
    final order = RegExp(
      r'^## \[([^\]]+)\]',
      multiLine: true,
    ).allMatches(clipboard!).map((m) => m[1]).toList();
    expect(order, [recent[1].sourceId, recent[0].sourceId]);
    expect(find.text('2件をまとめてコピーしました'), findsOneWidget);

    // かごは端末の状態ファイルに残り、Vaultには書かない。保存確認の情報とは分ける。
    expect(access.states.containsKey(BasketStore.fileName), isTrue);
    expect(access.writes, 0);
    await tester.tap(find.byKey(const Key('new-memo')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('memo-text')), 'かごがあっても保存できる');
    await tester.pump();
    await tester.tap(find.byKey(const Key('save-memo')));
    await tester.pumpAndSettle();
    expect(find.textContaining('保存しました。'), findsOneWidget);
    expect(access.writes, 1);

    await tester.pumpWidget(const SizedBox());
    final again = await open(tester, access);
    expect(again.basket.ids, [recent[1].id, recent[0].id]);
    expect(again.basket.maxChars, 12000);
  });

  testWidgets('見つからない記録があるとコピーを止め、外せば再開できる。空にしても、元の並びに戻せる', (tester) async {
    wide(tester);
    final access = MemoryUIAccess();
    await access.init();
    final probe = await open(tester, access);
    final identity = probe.location!.identity,
        recent = probe.repository!.recent.take(2).toList();
    await tester.pumpWidget(const SizedBox());
    access.states[BasketStore.fileName] = jsonEncode({
      'version': 1,
      'vaults': {
        identity: {
          'ids': ['record-${'0' * 24}', for (final r in recent) r.id],
          'max': 6000,
          'at': '2026-11-01T00:00:00Z',
        },
      },
    });
    final c = await open(tester, access);
    await openPage(tester, 'basket');
    expect(find.byKey(const Key('basket-missing')), findsOneWidget);
    final copy = find.byKey(const Key('copy-bundle'));
    expect(tester.widget<FilledButton>(copy).onPressed, isNull);
    await tester.tap(find.byKey(const Key('basket-drop-missing')));
    await tester.pumpAndSettle();
    final ids = [for (final r in recent) r.id];
    expect(c.basket.ids, ids);
    expect(find.byKey(const Key('basket-missing')), findsNothing);
    await tester.tap(copy);
    await tester.pumpAndSettle();
    expect(clipboard, contains(recent.first.sourceId));

    // 1件外し、案内から元の場所へ戻す。
    final undo = find.descendant(
      of: find.byType(SnackBar),
      matching: find.text('取り消す'),
    );
    await tester.tap(find.byKey(Key('record-row-${ids[0]}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('basket-remove')));
    await tester.pumpAndSettle();
    expect(c.basket.ids, [ids[1]]);
    expect(find.byKey(const Key('basket-box')), findsNothing);
    await tester.tap(undo);
    await tester.pumpAndSettle();
    expect(c.basket.ids, ids);

    await tapShown(tester, find.byKey(const Key('basket-clear')));
    expect(find.byKey(const Key('basket-empty')), findsOneWidget);
    // 空にした後に入れたものは、戻した並びの後ろに残す。
    final late = c.repository!.recent[2].id;
    await c.toggleBasket(late);
    await c.toggleBasket(ids[0]);
    await tester.pumpAndSettle();
    await tester.tap(undo);
    await tester.pumpAndSettle();
    expect(c.basket.ids, [...ids, late]);
  });

  testWidgets('空にした後に別のVaultを開いたら、「取り消す」で、開いたVaultのかごに混ぜない', (tester) async {
    wide(tester);
    final access = MemoryUIAccess();
    await access.init();
    final c = await open(tester, access);
    await c.toggleBasket(c.repository!.recent.first.id);
    await openPage(tester, 'recent');
    await openRecordNav(tester);
    await tapShown(tester, find.byKey(const Key('records-basket')));
    await tapShown(tester, find.byKey(const Key('basket-clear')));
    access.current = fixture();
    await c.activate(const VaultLocation('vault', 'テスト'));
    await tester.pumpAndSettle();
    expect(c.basket.ids, isEmpty);
    await tester.tap(
      find.descendant(of: find.byType(SnackBar), matching: find.text('取り消す')),
    );
    await tester.pumpAndSettle();
    expect(c.basket.ids, isEmpty);
    expect(find.textContaining('Vaultが切り替わった'), findsOneWidget);
  });

  testWidgets('狭い画面では、「記録」の入口から開き、行を押すと下から出る面で並べ替える', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final access = MemoryUIAccess();
    await access.init();
    final c = await open(tester, access);
    final ids = [for (final r in c.repository!.recent.take(2)) r.id];
    for (final id in ids) {
      await c.toggleBasket(id);
    }
    await openPage(tester, 'recent');
    await openRecordNav(tester);
    await tapShown(tester, find.byKey(const Key('records-basket')));
    await tester.tap(find.byKey(Key('record-row-${ids[1]}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('basket-up')));
    await tester.pumpAndSettle();
    expect(c.basket.ids, [ids[1], ids[0]]);
    // 面の中の「何番目」も、すぐに変わる。
    expect(find.text('2件のうち1番目に渡します。'), findsOneWidget);
    await tester.tap(find.byKey(const Key('basket-remove')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('basket-box')), findsNothing);
    expect(c.basket.ids, [ids[0]]);
    expect(await tester.binding.handlePopRoute(), isTrue);
    await tester.pumpAndSettle();
    expect(topTitle(tester), '記録');
    expect(tester.takeException(), isNull);
  });
}

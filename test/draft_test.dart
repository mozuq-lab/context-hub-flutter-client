import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/storage/draft_store.dart';
import 'package:context_hub_client/storage/state_read_failures.dart';
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:context_hub_client/ui/app.dart';
import 'fixtures.dart';
import 'nav_helpers.dart';
import 'next_access.dart' show noticeText;
import 'widget_test.dart' show MemoryUIAccess;

/// Inputへの書き込みを止めておけるアクセス。
class BlockingAccess extends MemoryUIAccess {
  Completer<void>? gate;
  @override
  Future<void> writeRequest(VaultLocation l, String id, String raw) async {
    await gate?.future;
    await super.writeRequest(l, id, raw);
  }
}

/// 書き込み後に応答が失われ、確認の読取もできない（保存結果が不明になる）アクセス。
class LosingAccess extends MemoryUIAccess {
  bool lose = false;
  @override
  Future<void> writeRequest(VaultLocation l, String id, String raw) async {
    await super.writeRequest(l, id, raw);
    if (lose) throw StateError('応答消失');
  }

  @override
  Future<String?> readRequest(VaultLocation l, String id) async {
    if (lose) throw StateError('読取不可');
    return super.readRequest(l, id);
  }
}

/// Inputへ書けない（保存先に書き込めないなど。何も書かずに失敗する）アクセス。
class FailingWriteAccess extends MemoryUIAccess {
  bool fail = false;
  @override
  Future<void> writeRequest(VaultLocation l, String id, String raw) async {
    if (fail) throw StateError('書込不可');
    await super.writeRequest(l, id, raw);
  }
}

/// 状態ファイル（書きかけ）の読み出しに失敗するアクセス。
class UnreadableDraftsAccess extends MemoryUIAccess {
  bool broken = false;
  @override
  Future<String?> readState(String name) async {
    if (broken && name == DraftStore.fileName) throw StateError('読取不可');
    return super.readState(name);
  }
}

WritingDraft draft(String text, {DateTime? at, String? op}) =>
    WritingDraft(text: text, updatedAt: at ?? DateTime.now(), operationId: op);

Future<HubController> openSample(
  WidgetTester tester,
  MemoryUIAccess access,
) async {
  tester.view.physicalSize = const Size(1280, 900);
  tester.view.devicePixelRatio = 1;
  await access.init();
  final c = HubController(access, sampleLoader: () async => fixture().files);
  addTearDown(() {
    c.dispose();
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pumpWidget(ContextHubApp(controller: c));
  await tester.pumpAndSettle();
  await tester.tap(find.text('サンプルで試す'));
  await tester.pumpAndSettle();
  return c;
}

Future<void> openForm(WidgetTester tester) => openWrite(tester);

Future<void> closeForm(WidgetTester tester) => closeWrite(tester);

/// 書く欄の文。
String typed(WidgetTester tester) => tester
    .widget<TextField>(find.byKey(const Key('memo-text')))
    .controller!
    .text;

void main() {
  group('DraftStore', () {
    test('Vaultと種類ごとに残し、読み直しても戻る', () async {
      final access = MemoryUIAccess();
      final store = DraftStore(access);
      final a = DraftStore.keyFor('vault-a'),
          b = DraftStore.keyFor('vault-b'),
          g = DraftStore.keyFor('vault-a', gitDraftId: 'GDR-X');
      await store.write(a, draft('Aのメモ'));
      await store.write(b, draft('Bのメモ'));
      await store.write(g, draft('下書きの続き'));
      final again = DraftStore(access);
      expect((await again.read(a))!.text, 'Aのメモ');
      expect((await again.read(b))!.text, 'Bのメモ');
      expect((await again.read(g))!.text, '下書きの続き');
      await again.remove(a);
      expect(await DraftStore(access).read(a), isNull);
    });

    test('印を付けたメモで「調べない」を選んでいたことも残す', () {
      final kept = WritingDraft.fromJson(
        WritingDraft(
          text: '調べて: UPS',
          noResearch: true,
          updatedAt: DateTime.utc(2026, 12, 1),
        ).toJson(),
      )!;
      expect(kept.noResearch, isTrue);
      expect(
        WritingDraft.fromJson(
          WritingDraft(text: 'メモ', updatedAt: DateTime.utc(2026, 12, 1)).toJson(),
        )!.noResearch,
        isFalse,
      );
      // 形の違う値は、書きかけごと使わない。
      expect(
        WritingDraft.fromJson({
          ...WritingDraft(text: 'メモ', updatedAt: DateTime.utc(2026, 12, 1)).toJson(),
          'nr': 'yes',
        }),
        isNull,
      );
    });

    test('空の本文は残さない', () async {
      final access = MemoryUIAccess();
      final store = DraftStore(access);
      final key = DraftStore.keyFor('v');
      await store.write(key, draft('途中'));
      await store.write(key, draft('  '));
      expect(await DraftStore(access).read(key), isNull);
    });

    test('容量を超えると古い書きかけから捨てる', () async {
      final access = MemoryUIAccess();
      final store = DraftStore(access);
      final long = 'あ' * 8000; // UTF-8で24000バイト
      final base = DateTime.utc(2026, 11, 1);
      for (var i = 0; i < 4; i++) {
        await store.write(
          DraftStore.keyFor('v$i'),
          draft(long, at: base.add(Duration(hours: i))),
        );
      }
      final raw = access.states[DraftStore.fileName]!;
      expect(utf8.encode(raw).length, lessThanOrEqualTo(DraftStore.budget));
      final again = DraftStore(access);
      expect(await again.read(DraftStore.keyFor('v0')), isNull);
      expect(await again.read(DraftStore.keyFor('v3')), isNotNull);
    });

    test('容量を超えてファイルに書けない書きかけも、開いている間は持ち、空きができたら書く', () async {
      final access = MemoryUIAccess();
      final store = DraftStore(access);
      final long = 'あ' * 8000, base = DateTime.utc(2026, 11, 1);
      final keys = [for (var i = 0; i < 3; i++) DraftStore.keyFor('v$i')];
      for (final (i, key) in keys.indexed) {
        await store.write(key, draft(long, at: base.add(Duration(hours: i))));
        expect(await store.kept(key), isTrue);
      }
      expect(await store.kept(keys.first), isFalse);
      expect(store.crowded, isTrue);
      expect((await store.read(keys.first))!.text, long);
      await store.remove(keys.last);
      expect(await store.kept(keys.first), isTrue);
      expect(store.crowded, isFalse);
      expect((await DraftStore(access).read(keys.first))!.text, long);
      // 残っていない（消した）ものは、残せなかったことにしない。
      expect(await store.kept(keys.last), isTrue);
    });

    test('容量が足りなくても保存結果が不明な書きかけは捨てず、本文だけを外す', () async {
      final access = MemoryUIAccess();
      final store = DraftStore(access);
      final long = 'あ' * 8000;
      final base = DateTime.utc(2026, 11, 1);
      final locked = DraftStore.keyFor('locked');
      await store.write(locked, draft(long, at: base, op: 'op-1'));
      await store.write(
        DraftStore.keyFor('old'),
        draft(long, at: base.add(const Duration(hours: 1))),
      );
      await store.write(
        DraftStore.keyFor('a'),
        draft(long, at: base.add(const Duration(hours: 2))),
      );
      final again = DraftStore(access);
      // 保存を試みていない古い書きかけを先に捨て、保存結果が不明な書きかけは本文ごと残る。
      expect(await again.read(DraftStore.keyFor('old')), isNull);
      expect((await again.read(locked))!.text.length, 8000);
      // 保存結果が不明な書きかけが2件と最新の書きかけで容量を超えると、古い方の本文だけを外す。
      await store.write(
        DraftStore.keyFor('locked2'),
        draft(long, at: base.add(const Duration(hours: 3)), op: 'op-2'),
      );
      await store.write(
        DraftStore.keyFor('c'),
        draft(long, at: base.add(const Duration(hours: 4))),
      );
      final last = DraftStore(access);
      final kept = await last.read(locked);
      expect(kept!.operationId, 'op-1');
      expect(kept.text.isEmpty, isTrue);
      expect(
        (await last.read(DraftStore.keyFor('locked2')))!.text.length,
        8000,
      );
      expect(await last.read(DraftStore.keyFor('a')), isNull);
      expect(await last.read(DraftStore.keyFor('c')), isNotNull);
      expect(
        utf8.encode(access.states[DraftStore.fileName]!).length,
        lessThanOrEqualTo(DraftStore.budget),
      );
    });

    test('残さない設定でも、保存結果が不明な操作は本文を消して操作IDだけを残す', () async {
      final access = MemoryUIAccess();
      final store = DraftStore(access);
      final key = DraftStore.keyFor('v'), memo = DraftStore.keyFor('w');
      await store.write(key, draft('送った内容', op: 'op-1'));
      await store.write(memo, draft('途中'));
      await store.setEnabled(false);
      final again = DraftStore(access);
      expect(await again.read(memo), isNull);
      final kept = await again.read(key);
      expect(kept!.operationId, 'op-1');
      expect(kept.text, isEmpty);
      expect(access.states[DraftStore.fileName], isNot(contains('送った内容')));
    });

    test('残さない設定の後に保存を試みた操作も、本文を外して操作IDだけを残す', () async {
      final access = MemoryUIAccess();
      final store = DraftStore(access);
      final key = DraftStore.keyFor('v');
      await store.setEnabled(false);
      await store.write(key, draft('送る内容', op: 'op-2'));
      final again = DraftStore(access);
      final kept = await again.read(key);
      expect(kept!.operationId, 'op-2');
      expect(kept.text, isEmpty);
      expect(access.states[DraftStore.fileName], isNot(contains('送る内容')));
      // 確かめたら消せる。
      await again.remove(key);
      expect(await DraftStore(access).read(key), isNull);
    });

    test('残さない設定にすると書きかけを消し、以後も残さない', () async {
      final access = MemoryUIAccess();
      final store = DraftStore(access);
      final key = DraftStore.keyFor('v');
      await store.write(key, draft('途中'));
      await store.setEnabled(false);
      await store.write(key, draft('また書いた'));
      final again = DraftStore(access);
      expect(await again.enabled(), isFalse);
      expect(await again.read(key), isNull);
      expect(access.states[DraftStore.fileName], isNot(contains('途中')));
    });

    test('状態ファイルを読めない間は書かず、読めたら残っていた書きかけに、その間の変更を重ねる', () async {
      final access = UnreadableDraftsAccess();
      final a = DraftStore.keyFor('v'),
          b = DraftStore.keyFor('v', gitDraftId: 'GDR-X'),
          c = DraftStore.keyFor('v', continues: 'IN-1'),
          d = DraftStore.keyFor('w');
      final before = DraftStore(access);
      await before.write(a, draft('残っていたメモ'));
      await before.write(b, draft('保存を試みた下書き', op: 'op-b'));
      await before.write(c, draft('後で消す続き'));
      final saved = access.states[DraftStore.fileName]!;

      // 読めない間は、残っている書きかけと操作IDを空で上書きしない。この起動中に書いた分は手元に持つ。
      access.broken = true;
      final store = DraftStore(access);
      expect(await store.read(a), isNull);
      await store.write(d, draft('読めない間に書いたメモ', op: 'op-d'));
      await store.remove(c);
      expect(access.states[DraftStore.fileName], saved);
      expect((await store.read(d))!.operationId, 'op-d');
      expect(store.unreadable, isTrue);
      expect(await store.kept(d), isFalse);

      // 読めるようになったら、残っていた内容に、読めない間の変更（追加と削除）を重ねて書く。
      access.broken = false;
      expect((await store.read(a))!.text, '残っていたメモ');
      expect((await store.read(b))!.operationId, 'op-b');
      expect((await store.read(d))!.text, '読めない間に書いたメモ');
      expect(await store.read(c), isNull);
      await store.write(a, draft('書き足したメモ'));
      final again = DraftStore(access);
      expect((await again.read(a))!.text, '書き足したメモ');
      expect((await again.read(b))!.operationId, 'op-b');
      expect((await again.read(d))!.operationId, 'op-d');
      expect(await again.read(c), isNull);

      // 読めない間に「残さない」へ変えた設定も、読めたときに残っていた書きかけへ当てる。
      access.broken = true;
      final off = DraftStore(access);
      await off.setEnabled(false);
      access.broken = false;
      expect(await off.enabled(), isFalse);
      expect(await off.read(a), isNull);
      expect((await off.read(b))!.text, '');
      expect((await off.read(b))!.operationId, 'op-b');
      await off.setRelatedEnabled(false);
      final last = DraftStore(access);
      expect(await last.enabled(), isFalse);
      expect(await last.read(a), isNull);
      expect((await last.read(d))!.operationId, 'op-d');
    });

    test('読めない間に開いた空のフォームや「残さない」設定で、保存を確かめていない書きかけと設定を崩さない', () async {
      final access = UnreadableDraftsAccess();
      final a = DraftStore.keyFor('v'), b = DraftStore.keyFor('w');
      final before = DraftStore(access);
      await before.write(a, draft('保存を試みたメモ', op: 'op-a'));
      await before.setEnabled(false);
      expect((await DraftStore(access).read(a))!.operationId, 'op-a');

      access.broken = true;
      final store = DraftStore(access);
      // 読めない間は「残す」設定に見え、空のフォームの書きかけ（操作IDなし）や新しい本文が書かれる。
      await store.write(a, draft(''));
      await store.write(b, draft('読めない間に書いた本文'));
      access.broken = false;
      // 読めたら、保存を確かめていない操作IDを残し、「残さない」設定に合わせて本文を残さない。
      expect((await store.read(a))!.operationId, 'op-a');
      expect(await store.read(b), isNull);
      expect(await store.enabled(), isFalse);
      // 読めたときに重ねた結果は、次の書き込みを待たずに書く。
      await Future<void>.delayed(Duration.zero);
      final again = DraftStore(access);
      expect((await again.read(a))!.operationId, 'op-a');
      expect(jsonDecode(access.states[DraftStore.fileName]!).toString(), isNot(contains('読めない間に書いた本文')));
    });

    test('書きかけを続けて読めないときは、受け付けない中身とみなして空から書き直す', () async {
      final window = StateReadFailures.window;
      StateReadFailures.window = Duration.zero;
      addTearDown(() => StateReadFailures.window = window);
      final access = UnreadableDraftsAccess()..broken = true;
      access.states[DraftStore.fileName] = '{"version":1,"drafts":{}}';
      final store = DraftStore(access), key = DraftStore.keyFor('v');
      await store.write(key, draft('1回目'));
      await store.write(key, draft('2回目'));
      expect(access.states[DraftStore.fileName], '{"version":1,"drafts":{}}');
      await store.write(key, draft('3回目'));
      expect(access.states[DraftStore.fileName], contains('3回目'));
    });

    test('読み込むたびに見る「書き直す」の書きかけでは、読めない回数を数え進めない', () async {
      final window = StateReadFailures.window;
      StateReadFailures.window = Duration.zero;
      addTearDown(() => StateReadFailures.window = window);
      final access = UnreadableDraftsAccess(),
          key = DraftStore.keyFor('v', refused: 'REQ-1');
      final before = DraftStore(access);
      await before.write(key, draft('残っていた文', op: 'op-1'));
      await before.write(DraftStore.keyFor('v'), draft('ふつうのメモ', op: 'op-2'));
      await before.write(
        DraftStore.keyFor('w', refused: 'REQ-3'),
        draft('別のVault', op: 'op-3'),
      );
      await before.write(
        DraftStore.keyFor('v', refused: 'REQ-4'),
        draft('まだ送っていない文'),
      );
      access.broken = true;
      final store = DraftStore(access);
      for (var i = 0; i < 5; i++) {
        expect(await store.rewritten('v'), isEmpty);
      }
      access.broken = false;
      expect((await store.read(key))!.text, '残っていた文');
      expect(await store.rewritten('v'), {'REQ-1': 'op-1'});
    });

    test('壊れた記録は空として扱い、操作journalの検査にも含めない', () async {
      final access = MemoryUIAccess();
      access.states[DraftStore.fileName] = '{壊れた';
      expect(await DraftStore(access).read(DraftStore.keyFor('v')), isNull);
      final service = CaptureService(
        access,
        const VaultLocation('sample', '架空'),
      );
      expect(await service.pending(), isEmpty);
    });
  });

  testWidgets('閉じた書きかけを次に開いたときに戻し、保存したら消す', (tester) async {
    final access = MemoryUIAccess();
    await openSample(tester, access);
    await openForm(tester);
    await tester.enterText(find.byKey(const Key('memo-text')), '書きかけの思いつき');
    await tester.pump(const Duration(seconds: 1));
    await closeForm(tester);
    expect(access.states[DraftStore.fileName], contains('書きかけの思いつき'));

    await openForm(tester);
    expect(find.byKey(const Key('draft-restored')), findsOneWidget);
    expect(find.text('書きかけの思いつき'), findsOneWidget);
    await tester.tap(find.byKey(const Key('save-memo')));
    await tester.pumpAndSettle();
    expect(noticeText(tester), startsWith('保存しました。'));
    expect(access.writes, 1);
    expect(access.states[DraftStore.fileName], isNot(contains('書きかけの思いつき')));

    await openForm(tester);
    expect(find.byKey(const Key('draft-restored')), findsNothing);
    expect(typed(tester), isEmpty);
  });

  testWidgets('「いつのこと」で昨日を選ぶと、書きかけに残し、出来事の日付を付けて保存する', (tester) async {
    final access = MemoryUIAccess();
    await openSample(tester, access);
    await openForm(tester);
    final yesterday = addScheduleDays(hubToday(), -1);
    await openWriteMore(tester);
    expect(find.byKey(const Key('memo-happened')), findsOneWidget);
    await tester.tap(find.byKey(Key('memo-happened-$yesterday')));
    await tester.enterText(find.byKey(const Key('memo-text')), '昨日の打ち合わせ');
    await tester.pump(const Duration(seconds: 1));
    await closeForm(tester);
    await openForm(tester);
    // 選んだ日は、「ほか」を開かなくても札で分かる。
    expect(find.byKey(const Key('write-tag-happened')), findsOneWidget);
    await openWriteMore(tester);
    expect(
      tester
          .widget<ChoiceChip>(find.byKey(Key('memo-happened-$yesterday')))
          .selected,
      isTrue,
    );
    await tester.tap(find.byKey(const Key('save-memo')));
    await tester.pumpAndSettle();
    final meta = parseMarkdown(access.requests.values.single).meta;
    expect(meta['happened_on'], yesterday);
    // 次に開いたときは「今日」に戻る。
    await openForm(tester);
    expect(find.byKey(const Key('write-tag-happened')), findsNothing);
    await openWriteMore(tester);
    expect(
      tester
          .widget<ChoiceChip>(find.byKey(const Key('memo-happened-today')))
          .selected,
      isTrue,
    );
  });

  testWidgets('本体が365日より長くさかのぼれるときは、その範囲の出来事の日付で保存できる', (tester) async {
    final access = MemoryUIAccess();
    await access.init();
    final files = {...fixture().files};
    files['90_system/intake-features.json'] = jsonEncode({
      ...jsonDecode(files['90_system/intake-features.json']!) as Map,
      'max_backdate_days': 730,
    });
    access.current = VaultSnapshot(files);
    final c = HubController(access, sampleLoader: () async => files);
    addTearDown(c.dispose);
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ContextHubApp(controller: c));
    await tester.pumpAndSettle();
    await tester.tap(find.text('サンプルで試す'));
    await tester.pumpAndSettle();
    await openForm(tester);
    await openWriteMore(tester);
    await tester.tap(
      find.byKey(Key('memo-happened-${addScheduleDays(hubToday(), -1)}')),
    );
    await tester.enterText(find.byKey(const Key('memo-text')), '去年の打ち合わせ');
    await tester.pump(const Duration(seconds: 1));
    await closeForm(tester);
    // 書きかけの日付を400日前にして開き直す（本体の範囲内なので戻る）。
    final old = addScheduleDays(hubToday(), -400);
    final raw = jsonDecode(access.states[DraftStore.fileName]!) as Map;
    for (final d in (raw['drafts'] as Map).values) {
      (d as Map)['h'] = old;
    }
    access.states[DraftStore.fileName] = jsonEncode(raw);
    // 書きかけは読込のたびに読み直さないため、アプリを開き直す。
    final again = HubController(access, sampleLoader: () async => files);
    addTearDown(again.dispose);
    await tester.pumpWidget(ContextHubApp(controller: again));
    await tester.pumpAndSettle();
    await tester.tap(find.text('サンプルで試す'));
    await tester.pumpAndSettle();
    await openForm(tester);
    expect(find.byKey(const Key('write-tag-happened')), findsOneWidget);
    await tester.tap(find.byKey(const Key('save-memo')));
    await tester.pumpAndSettle();
    expect(noticeText(tester), startsWith('保存しました。'));
    final meta = parseMarkdown(access.requests.values.single).meta;
    expect(meta['happened_on'], old);
  });

  testWidgets('対応を書き出していない本体では「いつのこと」を出さない', (tester) async {
    final access = MemoryUIAccess();
    await access.init();
    final files = {...fixture().files}
      ..remove('90_system/intake-features.json');
    access.current = VaultSnapshot(files);
    final c = HubController(access, sampleLoader: () async => files);
    addTearDown(c.dispose);
    await tester.pumpWidget(ContextHubApp(controller: c));
    await tester.pumpAndSettle();
    await tester.tap(find.text('サンプルで試す'));
    await tester.pumpAndSettle();
    await openForm(tester);
    await openWriteMore(tester);
    expect(find.byKey(const Key('memo-happened')), findsNothing);
  });

  testWidgets('アプリが一時停止したら待たずに書きかけを残す', (tester) async {
    final access = MemoryUIAccess();
    await openSample(tester, access);
    await openForm(tester);
    await tester.enterText(find.byKey(const Key('memo-text')), '止まる直前');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(access.states[DraftStore.fileName], contains('止まる直前'));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
  });

  testWidgets('書きかけは消して書き始められ、書き始めるまでは戻せる', (tester) async {
    final access = MemoryUIAccess();
    await openSample(tester, access);
    await openForm(tester);
    await tester.enterText(find.byKey(const Key('memo-text')), '要らないメモ');
    await tester.pump(const Duration(seconds: 1));
    await closeForm(tester);
    await openForm(tester);
    await tapShown(tester, find.byKey(const Key('draft-discard')));
    expect(find.byKey(const Key('draft-restored')), findsNothing);
    expect(typed(tester), isEmpty);
    expect(access.states[DraftStore.fileName], isNot(contains('要らないメモ')));
    // 押し間違いなら、書き始める前に戻せる。
    await tapShown(tester, find.byKey(const Key('draft-back')));
    expect(typed(tester), '要らないメモ');
    expect(access.states[DraftStore.fileName], contains('要らないメモ'));
    await tapShown(tester, find.byKey(const Key('draft-discard')));
    await tester.enterText(find.byKey(const Key('memo-text')), '別のメモ');
    await tester.pump(const Duration(seconds: 1));
    expect(find.byKey(const Key('draft-back')), findsNothing);
    expect(access.states[DraftStore.fileName], isNot(contains('要らないメモ')));
  });

  testWidgets('保存結果が不明なまま閉じた書きかけは、再送せず同じ操作の確認へ戻す', (tester) async {
    final access = LosingAccess()..lose = true;
    await openSample(tester, access);
    await openForm(tester);
    await tester.enterText(find.byKey(const Key('memo-text')), '結果不明のメモ');
    await tester.pump();
    await tester.tap(find.byKey(const Key('save-memo')));
    await tester.pumpAndSettle();
    expect(
      find.text('保存できたか確かめられていません。送り直さずに、同じ操作を確認してください。'),
      findsOneWidget,
    );
    await closeForm(tester);

    access.lose = false;
    await openForm(tester);
    expect(find.byKey(const Key('draft-restored')), findsOneWidget);
    expect(find.byKey(const Key('save-memo')), findsNothing);
    expect(find.byKey(const Key('confirm-same')), findsOneWidget);
    await tester.tap(find.byKey(const Key('confirm-same')));
    await tester.pumpAndSettle();
    expect(noticeText(tester), startsWith('保存しました。'));
    expect(access.writes, 1);
    expect(access.states[DraftStore.fileName], isNot(contains('結果不明のメモ')));
  });

  testWidgets('保存を始める前に、操作IDを書きかけへ残す', (tester) async {
    final access = BlockingAccess()..gate = Completer<void>();
    await openSample(tester, access);
    await openForm(tester);
    await tester.enterText(find.byKey(const Key('memo-text')), '保存中のメモ');
    await tester.pump();
    await tester.tap(find.byKey(const Key('save-memo')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    final raw = jsonDecode(access.states[DraftStore.fileName]!) as Map;
    final stored = (raw['drafts'] as Map).values.single as Map;
    expect(stored['t'], '保存中のメモ');
    expect(stored['o'], isA<String>());
    access.gate!.complete();
    await tester.pumpAndSettle();
    expect(noticeText(tester), startsWith('保存しました。'));
  });

  testWidgets('書きかけを残さない設定でも、保存を始める前に操作IDだけを残す', (tester) async {
    final access = BlockingAccess()..gate = Completer<void>();
    await openSample(tester, access);
    await openForm(tester);
    await openWriteMore(tester);
    await tapShown(tester, find.byKey(const Key('keep-drafts')));
    await tester.enterText(find.byKey(const Key('memo-text')), '残さないメモ');
    await tester.pump();
    await tester.tap(find.byKey(const Key('save-memo')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    final raw = access.states[DraftStore.fileName]!;
    expect(raw, isNot(contains('残さないメモ')));
    final stored =
        ((jsonDecode(raw) as Map)['drafts'] as Map).values.single as Map;
    expect(stored['o'], isA<String>());
    expect(stored['t'], isEmpty);
    access.gate!.complete();
    await tester.pumpAndSettle();
    expect(noticeText(tester), startsWith('保存しました。'));
    // 保存を確かめたら操作IDも消す。
    expect(
      ((jsonDecode(access.states[DraftStore.fileName]!) as Map)['drafts']
              as Map)
          .isEmpty,
      isTrue,
    );
  });

  testWidgets('保存結果が不明な書きかけは、同じ操作を確認するまで閉じられない', (tester) async {
    final access = LosingAccess()..lose = true;
    await openSample(tester, access);
    await openForm(tester);
    await tester.enterText(find.byKey(const Key('memo-text')), 'まだ不明なメモ');
    await tester.pump();
    await tester.tap(find.byKey(const Key('save-memo')));
    await tester.pumpAndSettle();
    await closeForm(tester);

    await openForm(tester);
    expect(find.byKey(const Key('draft-restored')), findsOneWidget);
    expect(find.byKey(const Key('draft-discard')), findsNothing);
    expect(find.byKey(const Key('draft-leave')), findsNothing);
    // 確かめ終わるまでは、ほかの書き方へも移れない。
    expect(find.byKey(const Key('write-ways')), findsNothing);
    await tester.tap(find.byKey(const Key('confirm-same')));
    await tester.pumpAndSettle();
    // 確認しても結果が分からないときは、書きかけから離れて新しく書ける。
    await tapShown(tester, find.byKey(const Key('draft-leave')));
    expect(find.byKey(const Key('write-ways')), findsOneWidget);
    expect(find.byKey(const Key('save-memo')), findsOneWidget);
    expect(access.writes, 1);
  });

  testWidgets('保存と反映で保存が確かめられた書きかけは戻さない', (tester) async {
    final access = LosingAccess()..lose = true;
    final c = await openSample(tester, access);
    await openForm(tester);
    await tester.enterText(find.byKey(const Key('memo-text')), '後で確認されたメモ');
    await tester.pump();
    await tester.tap(find.byKey(const Key('save-memo')));
    await tester.pumpAndSettle();
    await closeForm(tester);
    // フォームの外（受付状況）で同じ操作を確認する。
    access.lose = false;
    final op = c.pending.single.operationId;
    expect((await c.confirm(op)).saved, isTrue);
    await tester.pumpAndSettle();

    await openForm(tester);
    expect(find.byKey(const Key('draft-restored')), findsNothing);
    expect(find.byKey(const Key('save-memo')), findsOneWidget);
    expect(access.states[DraftStore.fileName], isNot(contains('後で確認されたメモ')));
  });

  testWidgets('Inputへ書けなかった保存は、保存と反映で破棄して、書きかけを送り直せる', (tester) async {
    final access = FailingWriteAccess()..fail = true;
    final c = await openSample(tester, access);
    await openForm(tester);
    await tester.enterText(find.byKey(const Key('memo-text')), '届かなかったメモ');
    await tester.pump();
    await tester.tap(find.byKey(const Key('save-memo')));
    await tester.pumpAndSettle();
    // 依頼のファイルがないと確かめられたときは、確認を繰り返させず、破棄できることを伝える。
    expect(find.textContaining('保存できていません。'), findsOneWidget);
    expect(find.byKey(const Key('discard-unsaved')), findsOneWidget);
    await closeForm(tester);
    final waiting = c.pending.single;
    expect(waiting.missing, isTrue);
    expect(waiting.occurredAt, isNotNull);
    // 全体の案内も、確認だけでなく破棄できることを伝える。
    expect(find.textContaining('うち1件は保存できていません'), findsOneWidget);

    await tester.tap(find.byKey(const Key('notice-intake')));
    await tester.pumpAndSettle();
    expect(find.text('保存できていない操作'), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(Key('pending-missing-${waiting.requestId}')))
          .data,
      allOf(contains('の操作です。'), contains('書き込みが届いていません')),
    );
    expect(find.text(waiting.requestId), findsOneWidget);
    await tester.tap(find.byKey(Key('pending-discard-${waiting.requestId}')));
    await tester.pumpAndSettle();
    // 「やめる」（閉じる）と紛れない名前にする。
    expect(find.text('取りやめる'), findsNothing);
    await tester.tap(find.text('破棄する'));
    await tester.pumpAndSettle();
    expect(c.pending, isEmpty);
    expect(
      find.byKey(Key('pending-discard-${waiting.requestId}')),
      findsNothing,
    );
    expect(access.requests, isEmpty);

    // 書きかけは残っていて、同じ操作の確認ではなく、新しい操作として送り直せる。
    access.fail = false;
    await openForm(tester);
    expect(find.byKey(const Key('draft-restored')), findsOneWidget);
    expect(find.byKey(const Key('confirm-same')), findsNothing);
    await tester.tap(find.byKey(const Key('save-memo')));
    await tester.pumpAndSettle();
    expect(noticeText(tester), startsWith('保存しました。'));
    expect(access.requests.keys.single, isNot(waiting.requestId));
    expect(
      parseMarkdown(access.requests.values.single).body.trim(),
      '届かなかったメモ',
    );
    expect(c.pending, isEmpty);
  });

  testWidgets('書きかけを残さない設定でも、フォームの中で破棄すれば、書いた内容のまま送り直せる', (tester) async {
    final access = FailingWriteAccess()..fail = true;
    final c = await openSample(tester, access);
    await openForm(tester);
    await openWriteMore(tester);
    await tapShown(tester, find.byKey(const Key('keep-drafts')));
    await tester.enterText(find.byKey(const Key('memo-text')), '残さない設定のメモ');
    await tester.pump();
    await tester.tap(find.byKey(const Key('save-memo')));
    await tester.pumpAndSettle();
    final waiting = c.pending.single;
    expect(find.byKey(const Key('confirm-same')), findsOneWidget);
    // フォームを閉じずに破棄する（閉じると、残さない設定では本文が消える）。
    await tester.ensureVisible(find.byKey(const Key('discard-unsaved')));
    await tester.tap(find.byKey(const Key('discard-unsaved')));
    await tester.pumpAndSettle();
    expect(c.pending, isEmpty);
    expect(find.byKey(const Key('discard-unsaved')), findsNothing);
    expect(find.byKey(const Key('confirm-same')), findsNothing);
    expect(find.text('残さない設定のメモ'), findsOneWidget);
    // 破棄した操作IDは、書きかけにも残さない（次に開いたときに、確認へ戻さない）。
    expect(
      access.states[DraftStore.fileName] ?? '',
      isNot(contains(waiting.operationId)),
    );

    access.fail = false;
    await tester.tap(find.byKey(const Key('save-memo')));
    await tester.pumpAndSettle();
    expect(noticeText(tester), startsWith('保存しました。'));
    expect(access.requests.keys.single, isNot(waiting.requestId));
    expect(
      parseMarkdown(access.requests.values.single).body.trim(),
      '残さない設定のメモ',
    );
  });

  testWidgets('保存と反映で破棄した操作をフォームで確かめると、書いた内容のまま保存し直せる', (tester) async {
    final access = FailingWriteAccess()..fail = true;
    final c = await openSample(tester, access);
    await openForm(tester);
    await tester.enterText(find.byKey(const Key('memo-text')), '別の画面で破棄したメモ');
    await tester.pump();
    await tester.tap(find.byKey(const Key('save-memo')));
    await tester.pumpAndSettle();
    final waiting = c.pending.single;
    // フォームを開いたまま、別の画面（保存と反映）で破棄したのと同じ状態にする。
    await c.discardPending(waiting.operationId);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirm-same')));
    await tester.pumpAndSettle();
    expect(find.textContaining('破棄済み'), findsOneWidget);
    expect(find.byKey(const Key('confirm-same')), findsNothing);
    expect(find.byKey(const Key('save-memo')), findsOneWidget);
    expect(find.text('別の画面で破棄したメモ'), findsOneWidget);
  });

  testWidgets('Mac miniが受け付けた記録が届いている依頼と、30日以上前の操作は、届いていないと言い切らない', (
    tester,
  ) async {
    final access = FailingWriteAccess()..fail = true;
    final c = await openSample(tester, access);
    await openForm(tester);
    await tester.enterText(find.byKey(const Key('memo-text')), '古い操作のメモ');
    await tester.pump();
    await tester.tap(find.byKey(const Key('save-memo')));
    await tester.pumpAndSettle();
    await closeForm(tester);
    final waiting = c.pending.single;
    // 読み込んだ後で受付の記録が届いた依頼は、画面の読込が古くても破棄しない（いまのVaultを読み直して確かめる）。
    final receipt = '90_system/intake/${waiting.requestId}.json';
    final loaded = access.current;
    access.current = VaultSnapshot({...loaded.files, receipt: '{}'});
    await expectLater(
      c.discardPending(waiting.operationId),
      throwsA(
        isA<StateError>().having((e) => e.message, 'message', contains('届いています')),
      ),
    );
    await tester.pumpAndSettle();
    expect(c.pending.single.operationId, waiting.operationId);
    // 断った記録が届いている依頼も、書き込みが届いていたものなので破棄しない。
    final refused =
        '90_system/intake-errors/${digest('Input/${waiting.requestId}.md')}.json';
    access.current = VaultSnapshot({...loaded.files, refused: '{}'});
    await expectLater(c.discardPending(waiting.operationId), throwsStateError);
    await tester.pumpAndSettle();
    expect(c.pending.single.operationId, waiting.operationId);
    access.current = loaded;

    // 受け付けた依頼を本体がまとめて片付けるほど古い操作は、ファイルがなくても、届いていないと言い切らない。
    final name = '${waiting.operationId}.json';
    final journal = jsonDecode(access.states[name]!) as Map<String, dynamic>;
    journal['occurredAt'] = DateTime.now()
        .toUtc()
        .subtract(const Duration(days: intakeArchiveMinDays + 1))
        .toIso8601String();
    access.states[name] = jsonEncode(journal);
    await c.reload();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('notice-intake')));
    await tester.pumpAndSettle();
    final text = tester
        .widget<Text>(find.byKey(Key('pending-missing-${waiting.requestId}')))
        .data!;
    expect(text, contains('まとめて片付けた可能性があります'));
    expect(text, isNot(contains('書き込みが届いていません')));
    // 破棄はできる（変わるのはこの端末の記録だけ）。
    await tester.tap(find.byKey(Key('pending-discard-${waiting.requestId}')));
    await tester.pumpAndSettle();
    expect(find.textContaining('記録に入っていないことを確かめてから'), findsWidgets);
    await tester.tap(find.text('破棄する'));
    await tester.pumpAndSettle();
    expect(c.pending, isEmpty);
  });

  testWidgets('編集とプロジェクトの作成も、書いた面の中で破棄して、書いた内容のまま送り直せる', (tester) async {
    final access = FailingWriteAccess()..fail = true;
    final c = await openSample(tester, access);
    await openPage(tester, 'search');
    await tester.enterText(find.byKey(const Key('search-query')), 'バックアップ');
    await tester.pumpAndSettle();
    await openRecordRow(tester, 'バックアップ');
    await tester.tap(find.byKey(const Key('write-correction')));
    await tester.pumpAndSettle();
    await saveEdit(tester, '届かなかった訂正文。');
    final first = c.pending.single;
    expect(first.missing, isTrue);
    expect(find.byKey(const Key('save-correction')), findsNothing);
    await tester.tap(find.byKey(const Key('discard-unsaved')));
    await tester.pumpAndSettle();
    expect(c.pending, isEmpty);
    expect(find.text('届かなかった訂正文。'), findsOneWidget);
    access.fail = false;
    await tester.tap(find.byKey(const Key('save-correction')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('correction-text')), findsNothing);
    expect(access.requests.keys.single, isNot(first.requestId));
    expect(
      parseMarkdown(access.requests.values.single).body.trim(),
      '届かなかった訂正文。',
    );

    // プロジェクトの作成。
    access.fail = true;
    await openPage(tester, 'projects');
    await tapShown(tester, find.byKey(const Key('new-project')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('project-create-title')),
      '家庭菜園',
    );
    await tester.tap(find.byKey(const Key('project-create-submit')));
    await tester.pumpAndSettle();
    final second = c.pending.single;
    expect(second.missing, isTrue);
    expect(find.byKey(const Key('project-create-submit')), findsNothing);
    await tester.ensureVisible(find.byKey(const Key('discard-unsaved')));
    await tester.tap(find.byKey(const Key('discard-unsaved')));
    await tester.pumpAndSettle();
    expect(c.pending, isEmpty);
    expect(find.text('家庭菜園'), findsOneWidget);
    access.fail = false;
    await tester.tap(find.byKey(const Key('project-create-submit')));
    await tester.pumpAndSettle();
    expect(find.text('この端末に作成の依頼を保存しました'), findsOneWidget);
    final create = access.requests.entries
        .map((e) => (e.key, parseMarkdown(e.value).meta))
        .firstWhere((e) => e.$2['operation'] == 'project-create');
    expect(create.$1, isNot(second.requestId));
    expect(create.$2['title'], '家庭菜園');
  });

  for (final restart in [false, true]) {
    testWidgets('保存を確かめられなかった次の一手は、破棄すると「書く」に戻る（アプリを開き直す: $restart）', (
      tester,
    ) async {
      final access = FailingWriteAccess();
      var c = await openSample(tester, access);
      await openAdd(tester);
      await tester.enterText(find.byKey(const Key('action-text')), '牛乳を買う');
      await tester.pumpAndSettle();
      access.fail = true;
      await tester.tap(find.byKey(const Key('action-submit')));
      await tester.pumpAndSettle();
      final waiting = c.pending.single;
      expect(waiting.missing, isTrue);
      expect((await c.leftLines())!.lines.texts, isEmpty);
      if (restart) {
        await tester.pumpWidget(const SizedBox());
        c = HubController(access, sampleLoader: () async => fixture().files);
        addTearDown(c.dispose);
        await tester.pumpWidget(ContextHubApp(controller: c));
        await tester.pumpAndSettle();
      }
      await openIntake(tester);
      await tester.tap(find.byKey(Key('pending-discard-${waiting.requestId}')));
      await tester.pumpAndSettle();
      expect(find.textContaining('「確認」の「書き直す」に'), findsNothing);
      expect(find.textContaining('書いた文は、「書く」に残っています。'), findsOneWidget);
      await tester.tap(find.text('破棄する'));
      await tester.pumpAndSettle();
      expect(c.pending, isEmpty);
      expect((await c.leftLines())!.lines.texts, ['牛乳を買う']);
      await openWrite(tester);
      expect(typed(tester), '牛乳を買う');
      expect(find.byKey(const Key('action-submit')), findsOneWidget);
    });
  }

  testWidgets('依頼のファイルがあるかを確かめられない保存確認待ちには、破棄を出さな', (tester) async {
    final access = LosingAccess()..lose = true;
    final c = await openSample(tester, access);
    await openForm(tester);
    await tester.enterText(find.byKey(const Key('memo-text')), '結果不明のメモ');
    await tester.pump();
    await tester.tap(find.byKey(const Key('save-memo')));
    await tester.pumpAndSettle();
    await closeForm(tester);
    final waiting = c.pending.single;
    expect(waiting.missing, isFalse);
    await tester.tap(find.byKey(const Key('notice-intake')));
    await tester.pumpAndSettle();
    expect(find.text('同じ操作を確認'), findsOneWidget);
    expect(
      find.byKey(Key('pending-discard-${waiting.requestId}')),
      findsNothing,
    );
    await expectLater(c.discardPending(waiting.operationId), throwsStateError);
    await tester.pumpAndSettle();
    expect(c.pending.single.operationId, waiting.operationId);
  });
}

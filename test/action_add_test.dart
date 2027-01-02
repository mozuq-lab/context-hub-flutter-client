import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:context_hub_client/ui/app.dart';
import 'dart:async';
import 'nav_helpers.dart';
import 'capture_test.dart' show TempAccess, location;
import 'fixtures.dart' show UnassignedRows;
import 'home_widget_test.dart' show HomeScreenAccess;
import 'package:context_hub_client/ui/hub/action_add.dart' show showActionAdd;
import 'package:context_hub_client/ui/dialogs/capture_dialog.dart' show WriteWay;
import 'package:context_hub_client/ui/hub/hub_view.dart' show HubView;
import 'package:context_hub_client/ui/hub/next_row.dart' show nextDate;
import 'package:context_hub_client/ui/look/buttons.dart' show HubSegments;
import 'package:context_hub_client/ui/look/select.dart' show HubSelect;
import 'package:context_hub_client/ui/undo.dart' show wordsKept;
import 'package:context_hub_client/ui/write_parts.dart' show WriteNote;
import 'next_access.dart' show SeedAccess, noticeText;
import 'shortcuts_test.dart' show press;
import 'unassigned_proposals_test.dart' show inboxFiles, sample;
import 'widget_test.dart' show MemoryUIAccess;
import 'work_records_test.dart' show protocol;

const fixturePath = 'test/fixtures/unassigned-and-proposals.json';
const weekly = RepeatRule('week', 1);

/// 対応表の「行動の追加と一緒に付けられる項目」を差し替える（期日と繰り返しを知らない古い本体など）。
Map<String, String> withActionFields(List<String> fields) {
  final files = inboxFiles(),
      features = jsonDecode(files[intakeFeaturesPath]!) as Map<String, dynamic>;
  features['action_fields'] = fields;
  files[intakeFeaturesPath] = jsonEncode(features);
  return files;
}

/// 対応表から、行動の追加への対応を外す（さらに古い本体）。
Map<String, String> withoutActions() {
  final files = inboxFiles(),
      features = jsonDecode(files[intakeFeaturesPath]!) as Map<String, dynamic>;
  features['capture_kinds'] = [
    for (final k in features['capture_kinds'] as List)
      if (k != 'action') k,
  ];
  files[intakeFeaturesPath] = jsonEncode(features);
  return files;
}

/// 2件目より後の依頼を書けない端末（依頼を書けたか確かめられず、保存の確認待ちで止まる）。
class _FailingAccess extends MemoryUIAccess {
  @override
  Future<void> writeRequest(VaultLocation l, String id, String raw) async {
    if (requests.isNotEmpty) throw StateError('書けません');
    await super.writeRequest(l, id, raw);
  }
}

/// [saved]件より後の操作の記録（journal）を書けない端末（依頼を書く前に失敗して止まる）。[broken]を下ろすと直る。
class _BrokenJournalAccess extends MemoryUIAccess {
  bool broken = true;
  int saved = 1;
  @override
  Future<void> writeState(
    String name,
    String raw, {
    bool exclusive = false,
  }) async {
    if (broken && exclusive && requests.length >= saved) {
      throw StateError('端末の空きがありません');
    }
    await super.writeState(name, raw, exclusive: exclusive);
  }
}

Future<HubController> controllerOf(
  MemoryUIAccess access,
  Map<String, String> files,
) async {
  await access.init();
  access.current = VaultSnapshot(files);
  final c = HubController(access, sampleLoader: () async => files);
  addTearDown(c.dispose);
  await c.useSample();
  return c;
}

List<Map<String, dynamic>> requestsOf(MemoryUIAccess a) => [
  for (final raw in a.requests.values) parseMarkdown(raw).meta,
];

/// 書く欄[key]の文。
String typed(WidgetTester t, String key) =>
    t.widget<TextField>(find.byKey(Key(key))).controller!.text;

/// 主なボタンの文（「足す」「3件を足す」）。
String submitText(WidgetTester t) => t
    .widget<Text>(
      find.descendant(
        of: find.byKey(const Key('action-submit')),
        matching: find.byType(Text),
      ),
    )
    .data!;

/// 足せなかった訳。
String failure(WidgetTester t) =>
    t.widget<WriteNote>(find.byKey(const Key('action-failure'))).text;

void main() {
  test('対応表から、追加と一緒に期日と繰り返しを付けられるかを読む', () {
    final now = HubRepository(VaultSnapshot(inboxFiles())).intakeFeatures;
    expect(now.actionDue, isTrue);
    expect(now.actionRepeat, isTrue);
    final old = HubRepository(
      VaultSnapshot(withActionFields(['effort', 'contexts'])),
    ).intakeFeatures;
    expect(old.actions, isTrue);
    expect(old.actionDue, isFalse);
    expect(old.actionRepeat, isFalse);
    // 期日だけを知る本体では、繰り返しは選ばせない。
    final dueOnly = HubRepository(
      VaultSnapshot(withActionFields(['effort', 'contexts', 'due'])),
    ).intakeFeatures;
    expect(dueOnly.actionDue, isTrue);
    expect(dueOnly.actionRepeat, isFalse);
  });

  test('期日と繰り返しを添えた行動の依頼を本体が受理し、定例の行動として載せる', () async {
    final access = TempAccess();
    await access.init();
    try {
      final service = CaptureService(access, location);
      final saved = await service.saveAction(
        'a1111111-2222-4333-8444-666666666666',
        unassignedScope,
        '燃えるゴミを出す',
        due: '2026-12-01',
        repeat: weekly,
      );
      final raw = (await access.readRequest(location, saved.requestId))!,
          meta = parseMarkdown(raw).meta;
      expect(meta['kind'], 'action');
      expect(meta['due'], '2026-12-01');
      expect(meta['repeat'], {'unit': 'week', 'every': 1});
      // 同期前の反映待ちの行にも、選んだ期日と繰り返しを示せる。
      final pending = HubRepository(
        VaultSnapshot({...inboxFiles(), 'Input/${saved.requestId}.md': raw}),
      );
      expect(pending.warnings, isEmpty);
      final waiting = pending.unassignedPendingActions.single;
      expect(waiting.due, '2026-12-01');
      expect(waiting.repeat, weekly);
      // 本体が受け付けると、追加と同時に期日と繰り返しの付いた行動として載る（日付の依頼を別に送らない）。
      final synced = HubRepository(
        VaultSnapshot(
          await protocol(access, saved.requestId, fixturePath, 'routine'),
        ),
      );
      expect(synced.warnings, isEmpty);
      final item = synced.unassignedOwnActions.single;
      expect(item.text, '燃えるゴミを出す');
      expect(item.due, '2026-12-01');
      expect(item.repeat, weekly);
      expect(synced.unassignedPendingActions, isEmpty);
    } finally {
      await access.directory.delete(recursive: true);
    }
  });

  test('期日だけを添えた行動の依頼も本体が受理する。繰り返しだけ・誤った日付は端末で断る', () async {
    final access = TempAccess();
    await access.init();
    try {
      final service = CaptureService(access, location);
      await expectLater(
        service.saveAction(
          'b1111111-2222-4333-8444-666666666666',
          unassignedScope,
          '電球を買う',
          repeat: weekly,
        ),
        throwsFormatException,
      );
      await expectLater(
        service.saveAction(
          'b1111111-2222-4333-8444-666666666667',
          unassignedScope,
          '電球を買う',
          due: '2026-02-30',
        ),
        throwsFormatException,
      );
      final saved = await service.saveAction(
        'b1111111-2222-4333-8444-666666666668',
        unassignedScope,
        '電球を買う',
        due: '2026-12-05',
      );
      final meta = parseMarkdown(
        (await access.readRequest(location, saved.requestId))!,
      ).meta;
      expect(meta['due'], '2026-12-05');
      expect(meta.containsKey('repeat'), isFalse);
      final synced = HubRepository(
        VaultSnapshot(
          await protocol(access, saved.requestId, fixturePath, 'dated'),
        ),
      );
      final item = synced.unassignedOwnActions.single;
      expect(item.due, '2026-12-05');
      expect(item.repeat, isNull);
    } finally {
      await access.directory.delete(recursive: true);
    }
  });

  test('まとめて追加は1件ずつ別の依頼にし、同じ期日と繰り返しを付ける', () async {
    final access = MemoryUIAccess(),
        c = await controllerOf(access, inboxFiles());
    final batch = await c.requestActions(
      unassignedScope,
      ['牛乳を買う', '卵を買う', 'パンを買う'],
      due: '2026-12-01',
      repeat: weekly,
    );
    expect((batch.saved, batch.total, batch.last.saved), (3, 3, true));
    final requests = requestsOf(access);
    expect(requests, hasLength(3));
    expect({for (final r in requests) r['request_id']}, hasLength(3));
    for (final r in requests) {
      expect(r['kind'], 'action');
      expect(r.containsKey('project'), isFalse);
      expect(r['due'], '2026-12-01');
      expect(r['repeat'], {'unit': 'week', 'every': 1});
    }
    expect(
      [for (final raw in access.requests.values) parseMarkdown(raw).body.trim()],
      ['牛乳を買う', '卵を買う', 'パンを買う'],
    );
  });

  test('まとめて追加は、件数・重複・元の行との併用・繰り返しだけの指定を保存前に断る', () async {
    final access = MemoryUIAccess(),
        c = await controllerOf(access, inboxFiles());
    Future<void> refused(Future<Object?> Function() run, String part) =>
        expectLater(
          run,
          throwsA(
            isA<StateError>().having((e) => e.message, 'message', contains(part)),
          ),
        );
    await refused(() => c.requestActions(unassignedScope, []), 'まとめて足せるのは');
    await refused(
      () => c.requestActions(unassignedScope, ['同じ', '同じ']),
      'まとめて足せるのは',
    );
    await refused(
      () => c.requestActions(unassignedScope, [
        for (var i = 0; i <= actionBatchMax; i++) '行動$i',
      ]),
      'まとめて足せるのは',
    );
    await refused(
      () => c.requestActions(
        unassignedScope,
        ['一つ目', '二つ目'],
        from: const ActionSource(
          inputId: 'IN-01M2DSFVRRA5MFS95MKFPP2CCM',
          text: '元の行',
        ),
      ),
      'まとめて足せるのは',
    );
    await refused(
      () => c.requestActions(unassignedScope, ['行動'], repeat: weekly),
      '繰り返しには期日',
    );
    await refused(
      () => c.requestActions(unassignedScope, ['行動'], due: '2026-13-01'),
      '期日と繰り返し',
    );
    expect(access.requests, isEmpty);
  });

  test('期日と繰り返しを知らない本体には、期日を添えた追加を送らない', () async {
    final access = MemoryUIAccess(),
        c = await controllerOf(access, withActionFields(['effort', 'contexts']));
    await expectLater(
      c.requestActions(unassignedScope, ['牛乳を買う'], due: '2026-12-01'),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('期日や繰り返しを付けることに対応していません'),
        ),
      ),
    );
    expect(access.requests, isEmpty);
    // 期日を添えなければ、これまでどおり追加できる。
    final plain = await c.requestActions(unassignedScope, ['牛乳を買う']);
    expect(plain.saved, 1);
    expect(requestsOf(access).single.containsKey('due'), isFalse);
  });

  test('まとめて追加の途中で保存を確認できなくなったら、そこで止めて確認待ちにする', () async {
    final access = _FailingAccess(),
        c = await controllerOf(access, inboxFiles());
    final batch = await c.requestActions(unassignedScope, [
      '牛乳を買う',
      '卵を買う',
      'パンを買う',
    ]);
    expect(batch.saved, 1);
    expect(batch.total, 3);
    // 2件目は保存を確認できない依頼として返り、失敗の理由は付かない。3件目は保存を試みない。
    expect(batch.last.saved, isFalse);
    expect(batch.error, isNull);
    expect(c.pending, hasLength(1));
    expect(access.requests, hasLength(1));
    expect(
      parseMarkdown(access.requests.values.single).body.trim(),
      '牛乳を買う',
    );
    // 確認待ちが残っている間は、次の追加を受け付けない。
    await expectLater(
      c.requestActions(unassignedScope, ['パンを買う']),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('保存できたか確かめていない操作があります'),
        ),
      ),
    );
  });

  test('まとめて追加の途中の失敗は、保存できた件数と理由を返し、残りはやり直せる', () async {
    final access = _BrokenJournalAccess(),
        c = await controllerOf(access, inboxFiles());
    final batch = await c.requestActions(unassignedScope, [
      '牛乳を買う',
      '卵を買う',
      'パンを買う',
    ]);
    expect((batch.saved, batch.total), (1, 3));
    // 最後に結果の分かった依頼は保存できた1件目で、止まった理由が付く。
    expect(batch.last.saved, isTrue);
    expect(HubController.message(batch.error!), '端末の空きがありません');
    expect(c.pending, isEmpty);
    expect(access.requests, hasLength(1));
    // 1件目から失敗したときは、失敗をそのまま伝える。
    await expectLater(
      c.requestActions(unassignedScope, ['卵を買う', 'パンを買う']),
      throwsA(isA<StateError>()),
    );
    expect(access.requests, hasLength(1));
    // 直った後は、残りを改めて追加できる（保存済みの1件目とは別の依頼になる）。
    access.broken = false;
    final rest = await c.requestActions(unassignedScope, ['卵を買う', 'パンを買う']);
    expect((rest.saved, rest.total, rest.error), (2, 2, null));
    expect(
      [for (final raw in access.requests.values) parseMarkdown(raw).body.trim()],
      ['牛乳を買う', '卵を買う', 'パンを買う'],
    );
    expect({for (final r in requestsOf(access)) r['request_id']}, hasLength(3));
  });

  // 日本時間の0時から午前4時までは前日の続き。「明日」に日付を添え、年をまたぐときは年も示す。
  for (final (at, label, tomorrow) in [
    ('2026-12-31T23:59:59', '明日', '2027-01-01'),
    ('2027-01-01T03:59:59', '明日（2027年1月1日）', '2027-01-01'),
    ('2027-01-01T04:00:00', '明日', '2027-01-02'),
    ('2027-01-02T03:59:59', '明日（1月2日）', '2027-01-02'),
  ]) {
    testWidgets('狭い画面の「書く」から、期日と繰り返しを付けて複数の行動をまとめて足す（$at）', (t) async {
      final previous = hubNow;
      addTearDown(() => hubNow = previous);
      final now = DateTime.parse('$at+09:00');
      hubNow = () => now;
      final a = MemoryUIAccess(),
          c = await sample(t, a, inboxFiles(), size: const Size(390, 900));
      // やることを足す入口は、「書く」の中の切り替えにある（下のタブを増やさない）。
      await openWrite(t, 1);
      expect(find.byKey(const Key('memo-text')), findsOneWidget);
      expect(submitText(t), '足す');
      // 改行の種類によらず行に分け、表から貼り付けた行のタブは空白にする。空の行と同じ文面の行は数えない。
      await t.enterText(
        find.byKey(const Key('memo-text')),
        '牛乳を買う\r\n\n 卵を買う \n牛乳を買う\nパンを\t買う',
      );
      await t.pumpAndSettle();
      expect(submitText(t), '3件を足す');
      await openWriteMore(t);
      // プロジェクトを開いていなければ、決めない行動を最初に選んでおく。
      expect(find.textContaining('プロジェクト未定の次の一手に載ります。'), findsOneWidget);
      // 繰り返しは、期日を入れるまで選べない。
      ChoiceChip chip(String key) => t.widget<ChoiceChip>(find.byKey(Key(key)));
      expect(chip('action-repeat-week-1').onSelected, isNull);
      await choose(t, 'action-due', 'action-due-1');
      expect(dueShown(t), label);
      await tapShown(t, find.byKey(const Key('action-repeat-week-1')));
      expect(chip('action-repeat-week-1').selected, isTrue);
      await t.tap(find.byKey(const Key('action-submit')));
      await t.pumpAndSettle();
      final requests = requestsOf(a);
      expect(requests, hasLength(3));
      for (final r in requests) {
        expect(r['kind'], 'action');
        expect(r.containsKey('project'), isFalse);
        expect(r['due'], tomorrow);
        expect(r['repeat'], {'unit': 'week', 'every': 1});
      }
      expect(
        [for (final raw in a.requests.values) parseMarkdown(raw).body.trim()],
        ['牛乳を買う', '卵を買う', 'パンを 買う'],
      );
      expect(noticeText(t), startsWith('次の一手に3件を足しました。'));
      // すべて保存できたので、次に開いた画面には何も戻さない。
      expect(await c.leftLines(), isNull);
      await openWrite(t);
      expect(find.byKey(const Key('draft-restored')), findsNothing);
      expect(typed(t, 'memo-text'), isEmpty);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('反映待ちの行に、追加と一緒に選んだ期日と繰り返しを示す', (t) async {
    final a = MemoryUIAccess(), c = await sample(t, a, inboxFiles());
    await openAdd(t);
    await t.enterText(find.byKey(const Key('action-text')), '燃えるゴミを出す');
    await pickDue(t, '2026-12-01');
    await openWriteMore(t);
    await tapShown(t, find.byKey(const Key('action-repeat-week-1')));
    await t.tap(find.byKey(const Key('action-submit')));
    await t.pumpAndSettle();
    a.current = VaultSnapshot({
      ...inboxFiles(),
      for (final e in a.requests.entries) 'Input/${e.key}.md': e.value,
    });
    await c.reload();
    await t.pumpAndSettle();
    final waiting = c.repository!.unassignedPendingActions.single;
    expect((waiting.due, waiting.repeat), ('2026-12-01', weekly));
    await openPage(t, 'next');
    // 期日は行に、曜日の付いた期日と繰り返しは、行を押した右の欄に出る。
    final row = find.byKey(Key('pending-action-${waiting.requestId}'));
    expect(find.byKey(const Key('next-due')), findsOneWidget);
    await openRow(t, row);
    final pane = find.byKey(const Key('next-pane'));
    expect(
      find.descendant(
        of: pane,
        matching: find.text(
          nextDate('2026-12-01', hubToday(), weekday: true),
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: pane, matching: find.text('毎週')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('pane-pending')), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('11件以上の行は追加できないと示し、AIの行を行動にする画面は1件のまま日付の欄を出さない', (t) async {
    final a = MemoryUIAccess(), c = await sample(t, a, inboxFiles());
    await openAdd(t);
    Future<void> write(String lines) async {
      await t.enterText(find.byKey(const Key('action-text')), lines);
      await t.pumpAndSettle();
    }

    bool can() =>
        t
            .widget<FilledButton>(find.byKey(const Key('action-submit')))
            .onPressed !=
        null;
    String problem() =>
        t.widget<Text>(find.byKey(const Key('action-problem'))).data!;
    await write([for (var i = 0; i <= actionBatchMax; i++) '行動$i'].join('\n'));
    expect(problem(), 'まとめて足せるのは$actionBatchMax件までです。');
    expect(can(), isFalse);
    // 同じ文面の行は1件にまとめ、文字数もその1件で数える（入力の全体では数えない）。
    final half = 'あ' * (actionTextChars ~/ 2 + 1);
    await write('$half\n$half');
    expect(find.byKey(const Key('action-problem')), findsNothing);
    expect((submitText(t), can()), ('足す', true));
    await write('あ' * (actionTextChars + 1));
    expect(
      problem(),
      '$actionTextChars文字以内で書いてください（いま${actionTextChars + 1}文字）。',
    );
    expect(can(), isFalse);
    await write('${'あ' * (actionTextChars + 1)}\n牛乳');
    expect(problem(), '1件は$actionTextChars文字以内で書いてください。');
    expect(can(), isFalse);
    await closeWrite(t);
    // AIの行を行動にするときは、元の行の期日・目安・札を本体が写すので、1件だけを追加する。
    await openPage(t, 'next');
    final repo = c.repository!,
        memo = repo.unassignedMemos.firstWhere((m) => m.suggestions.isNotEmpty),
        row = repo.unassignedRow(memo.inputId, memo.suggestions.first)!,
        tag = row.key.substring(0, 12);
    await openNextRow(t, tag);
    await t.tap(find.byKey(const Key('pane-take-edit')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('action-from')), findsOneWidget);
    // 改行は入らず、確定（Return）で足す。
    await write('1行目\n2行目');
    expect(typed(t, 'action-text'), isNot(contains('\n')));
    for (final key in ['action-due', 'write-more']) {
      expect(find.byKey(Key(key)), findsNothing);
    }
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(requestsOf(a), hasLength(1));
    expect(t.takeException(), isNull);
  });

  testWidgets('直して「やることにする」を取り消すと、次に開いたときに直した文が戻る', (t) async {
    final a = SeedAccess(inboxFiles()), c = await sample(t, a, a.files);
    await openPage(t, 'next');
    final repo = c.repository!,
        memo = repo.unassignedMemos.firstWhere((m) => m.suggestions.isNotEmpty),
        row = repo.unassignedRow(memo.inputId, memo.suggestions.first)!;
    Future<void> open() async {
      await openNextRow(t, row.key.substring(0, 12));
      await tapShown(t, find.byKey(const Key('pane-take-edit')));
    }

    await open();
    expect(typed(t, 'action-text'), row.text);
    await t.enterText(find.byKey(const Key('action-text')), '自分で直した文');
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('action-submit')));
    await t.pumpAndSettle();
    expect(requestsOf(a), hasLength(1));
    await t.tap(find.widgetWithText(SnackBarAction, '取り消す'));
    await t.pumpAndSettle();
    expect(requestsOf(a), isEmpty);
    expect(noticeText(t), contains(wordsKept));
    await open();
    expect(typed(t, 'action-text'), '自分で直した文');
    expect(t.takeException(), isNull);
  });

  testWidgets('秘密情報らしい文字列は行ごとに確かめ、戻って直すと書いた内容のまま直せる', (t) async {
    const secret = 'sk-ant-api03-abcdefghijklmnopqrstuvwxyz0123',
        lines = '牛乳を買う\nキーは $secret を使う';
    final a = MemoryUIAccess();
    await sample(t, a, inboxFiles());
    await openAdd(t);
    await t.enterText(find.byKey(const Key('action-text')), lines);
    await pickDue(t, '2026-12-10');
    await t.tap(find.byKey(const Key('action-submit')));
    await t.pumpAndSettle();
    // 2行目にあっても知らせる。
    expect(find.byKey(const Key('secret-warning')), findsOneWidget);
    await t.tap(find.text('戻って直す'));
    await t.pumpAndSettle();
    expect(a.requests, isEmpty);
    expect(find.byKey(const Key('action-dialog')), findsOneWidget);
    // 自分で戻ったときは、足せなかったとは示さない。
    expect(find.byKey(const Key('action-restored')), findsNothing);
    expect(find.byKey(const Key('action-failure')), findsNothing);
    expect(typed(t, 'action-text'), lines);
    expect(dueShown(t), nextDate('2026-12-10', hubToday(), weekday: true));
    await t.tap(find.byKey(const Key('action-submit')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('secret-redact')));
    await t.pumpAndSettle();
    // 伏せ字も行ごとで、行の数は変わらない。
    final bodies = [
      for (final raw in a.requests.values) parseMarkdown(raw).body.trim(),
    ];
    expect(bodies, hasLength(2));
    expect(bodies.first, '牛乳を買う');
    expect(bodies.last, isNot(contains(secret)));
    expect(bodies.last, startsWith('キーは '));
    expect(requestsOf(a).map((r) => r['due']), everyElement('2026-12-10'));
    expect(t.takeException(), isNull);
  });

  for (final (name, leave) in [
    ('「戻る」', (WidgetTester t) async => t.binding.handlePopRoute()),
    // 足せずに閉じるしかないことがあるので、足せなかった後だけは「やめる」でも残す。
    ('「やめる」', closeWrite),
  ]) {
    testWidgets('足せなかった内容は、$nameで閉じても次に開くと戻り、そこで「やめる」と消える', (t) async {
      final a = MemoryUIAccess(), c = await sample(t, a, inboxFiles());
      await openAdd(t);
      await t.enterText(find.byKey(const Key('action-text')), '牛乳を買う\n卵を買う');
      await pickDue(t, '2026-12-10');
      await openWriteMore(t);
      await tapShown(t, find.byKey(const Key('action-repeat-week-1')));
      // 画面を開いている間に、行動の追加を知らない本体の内容へ変わった（保存の前の確認で断られる）。
      a.current = VaultSnapshot(withoutActions());
      await t.tap(find.byKey(const Key('action-submit')));
      await t.pumpAndSettle();
      expect(a.requests, isEmpty);
      // 閉じずに、訳を欄の下に出す。
      expect(failure(t), startsWith('足せませんでした。'));
      expect(typed(t, 'action-text'), '牛乳を買う\n卵を買う');
      expect(dueShown(t), nextDate('2026-12-10', hubToday(), weekday: true));
      await leave(t);
      await t.pumpAndSettle();
      expect(find.byKey(const Key('action-dialog')), findsNothing);
      expect(noticeText(t), startsWith('書いたことは、残してあります。'));
      expect((await c.leftLines())?.lines.texts, ['牛乳を買う', '卵を買う']);
      // 対応した本体の内容に戻ると、書いた行と選んだ期日・繰り返しを戻して開く。
      a.current = VaultSnapshot(inboxFiles());
      await c.reload();
      await t.pumpAndSettle();
      await openAdd(t);
      expect(find.byKey(const Key('action-restored')), findsOneWidget);
      expect(typed(t, 'action-text'), '牛乳を買う\n卵を買う');
      expect(dueShown(t), nextDate('2026-12-10', hubToday(), weekday: true));
      expect(find.byKey(const Key('write-tag-repeat')), findsOneWidget);
      // やめると破棄し、次は空の画面を開く。
      await closeWrite(t);
      expect(await c.leftLines(), isNull);
      await openAdd(t);
      expect(find.byKey(const Key('action-restored')), findsNothing);
      expect(typed(t, 'action-text'), isEmpty);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('途中まで足せたら、残りの行だけを欄に残し、足し直した後は、まとめて取り消せる', (t) async {
    final a = _BrokenJournalAccess(), c = await sample(t, a, inboxFiles());
    await openAdd(t);
    await t.enterText(
      find.byKey(const Key('action-text')),
      '牛乳を買う\n卵を買う\nパンを買う',
    );
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('action-submit')));
    await t.pumpAndSettle();
    expect(a.requests, hasLength(1));
    // 足せた件数と、止まった理由を示す。
    expect(failure(t), '3件のうち1件を足しました。残りの2件は、足せませんでした。端末の空きがありません');
    expect(typed(t, 'action-text'), '卵を買う\nパンを買う');
    a.broken = false;
    await t.tap(find.byKey(const Key('action-submit')));
    await t.pumpAndSettle();
    expect(a.requests, hasLength(3));
    expect(await c.leftLines(), isNull);
    // 先に足した1件も含めて知らせる。
    expect(noticeText(t), startsWith('次の一手に3件を足しました。'));
    expect(t.takeException(), isNull);
  });

  testWidgets('文を渡して開いた画面で足せずに残った行も、前に残した行とは別に残し、次に開いたときに戻す', (t) async {
    final a = _BrokenJournalAccess(), c = await sample(t, a, inboxFiles());
    Finder key(String name) => find.byKey(Key(name));
    Future<void> submit(String lines) async {
      await t.enterText(key('action-text'), lines);
      await t.pumpAndSettle();
      await t.tap(key('action-submit'));
      await t.pumpAndSettle();
    }

    Future<void> back() async {
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(key('action-dialog'), findsNothing);
    }

    await openAdd(t);
    await submit('牛乳を買う\n卵を買う');
    await back();
    expect((await c.leftLines())?.lines.texts, ['卵を買う']);
    // 足した1件のことも、残した行のことも知らせる。
    expect(noticeText(t), '次の一手に足しました。残りは、もう一度開くと、続きから足せます。');
    // 懸念の備えなどから開いた画面には、前に残した行を混ぜない。
    a.saved = 2;
    final project = c.repository!.actionableProjects.last;
    final adding = showActionAdd(
      t.element(find.byType(HubView)),
      c,
      project: project,
      initialTexts: ['予備日を決める'],
    );
    await t.pumpAndSettle();
    expect(typed(t, 'action-text'), '予備日を決める');
    expect(key('action-restored'), findsNothing);
    await submit('予備日を決める\n会場に電話する\n案内を送る');
    expect(a.requests, hasLength(2));
    expect(failure(t), startsWith('3件のうち1件を足しました。残りの2件は、足せませんでした。'));
    await back();
    expect(await adding, isTrue);

    a.broken = false;
    for (final lines in ['会場に電話する\n案内を送る', '卵を買う']) {
      await openAdd(t);
      expect(key('action-restored'), findsOneWidget);
      expect(typed(t, 'action-text'), lines);
      await t.tap(key('action-submit'));
      await t.pumpAndSettle();
    }
    expect(await c.leftLines(), isNull);
    expect([
      for (final raw in a.requests.values.skip(1))
        (parseMarkdown(raw).body.trim(), parseMarkdown(raw).meta['project']),
    ], [
      ('予備日を決める', project.id),
      ('会場に電話する', project.id),
      ('案内を送る', project.id),
      ('卵を買う', parseMarkdown(a.requests.values.first).meta['project']),
    ]);
    expect(t.takeException(), isNull);
  });

  testWidgets('プロジェクトを決めて開いた画面には、そのプロジェクトに足せずに残った行だけを戻し、ほかの行には触らない', (t) async {
    final a = _BrokenJournalAccess()..saved = 0,
        c = await sample(t, a, inboxFiles());
    Finder key(String name) => find.byKey(Key(name));
    final project = c.repository!.actionableProjects.last;
    Future<void> open() async {
      unawaited(
        showActionAdd(t.element(find.byType(HubView)), c, project: project),
      );
      await t.pumpAndSettle();
    }

    Future<void> leave(String line) async {
      await t.enterText(key('action-text'), line);
      await t.pumpAndSettle();
      await t.tap(key('action-submit'));
      await t.pumpAndSettle();
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
    }

    await openAdd(t);
    await leave('牛乳を買う');
    final kept = (await c.leftLines())!.lines;
    expect(kept.projectId, unassignedScope);
    expect(kept.texts, ['牛乳を買う']);
    // プロジェクト未定に足そうとした行は、プロジェクトの画面には出さず、やめても残る。
    await open();
    expect(key('action-restored'), findsNothing);
    expect(typed(t, 'action-text'), isEmpty);
    await closeWrite(t);
    await open();
    await leave('会場に電話する');
    expect(a.requests, isEmpty);
    a.broken = false;
    await open();
    expect(key('action-restored'), findsOneWidget);
    expect(typed(t, 'action-text'), '会場に電話する');
    await closeWrite(t);
    await openAdd(t);
    expect(typed(t, 'action-text'), '牛乳を買う');
    expect(t.takeException(), isNull);
  });

  test('確かめられなかった1件を破棄しても、別に書いて残した行とは混ぜず、Vaultごとに戻す', () async {
    final a = _FailingAccess(), c = await controllerOf(a, inboxFiles());
    ActionDraft draft(List<String> texts, [String? due]) => (
      projectId: unassignedScope,
      texts: texts,
      effort: null,
      contexts: null,
      due: due,
      repeat: null,
      firmness: null,
      question: false,
    );
    // 1件目だけは書ける端末なので、先に1件送っておく。
    await c.requestActions(unassignedScope, ['先に足した行']);
    Future<String> stop(String text, [List<String> rest = const []]) async {
      final last = (await c.requestActions(unassignedScope, [text])).last;
      expect(last.missing, isTrue);
      await c.keepLines(
        c.newLines(),
        draft(rest),
        sent: [(operation: last.operationId, text: text)],
      );
      return last.operationId;
    }

    Future<List<(List<String>, String?)>> taken() async {
      final all = <(List<String>, String?)>[];
      for (var l = await c.leftLines(); l != null; l = await c.leftLines()) {
        expect(l.unsure, isEmpty);
        all.add((l.lines.texts, l.lines.due));
        await c.takeLines(l);
      }
      return all;
    }

    final home = c.location!;
    Future<void> keep(ActionDraft lines) => c.keepLines(c.newLines(), lines);
    await keep(draft(['卵を買う', 'パンを買う'], '2099-01-05'));
    final milk = await stop('牛乳を買う');
    // 確かめるまでは、足せていない行に入れない。
    final waiting = (await c.leftLines())!;
    expect(waiting.lines.texts, isEmpty);
    expect(waiting.unsure.single.text, '牛乳を買う');
    await c.discardPending(milk);
    expect(
      '${await taken()}',
      '[([牛乳を買う], null), ([卵を買う, パンを買う], 2099-01-05)]',
    );

    // 一緒に書いて、送らずに残した行とは、1つにして戻す（間に別の行を残していても）。
    final first = await stop('釘を買う', ['ねじを買う']);
    await keep(draft(['本を返す']));
    // 別のVaultでも同じことが起きても、先のVaultの行を忘れない。
    await c.activate(const VaultLocation('other', 'ほかのVault'));
    final second = await stop('切手を買う');
    await c.discardPending(second);
    expect('${await taken()}', '[([切手を買う], null)]');
    await c.activate(home);
    await c.discardPending(first);
    expect('${await taken()}', '[([本を返す], null), ([釘を買う, ねじを買う], null)]');
  });

  testWidgets('保存の確認待ちがあるときは、追加の画面を開く前に知らせる', (t) async {
    final a = _FailingAccess(), c = await sample(t, a, inboxFiles());
    await openAdd(t);
    await t.enterText(
      find.byKey(const Key('action-text')),
      '牛乳を買う\n卵を買う\nパンを買う',
    );
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('action-submit')));
    await t.pumpAndSettle();
    // 送り直さないよう、面を閉じて知らせる。
    expect(find.byKey(const Key('action-dialog')), findsNothing);
    expect(
      noticeText(t),
      allOf(
        startsWith('3件のうち1件を足しました。次の1件は、保存できたか確かめられません。'),
        contains('残りの1件は、まだ足していません。'),
      ),
    );
    expect(c.pending, hasLength(1));
    // 確認できなかった1件は保存と反映で確かめるので、その後の行だけを残す。
    expect((await c.leftLines())?.lines.texts, ['パンを買う']);
    await openAdd(t);
    expect(find.byKey(const Key('action-dialog')), findsNothing);
    expect(find.textContaining('保存できたか確かめていない操作があります'), findsOneWidget);
    // 確認できなかった1件は、保存できていないと確かめて破棄すると、足せていない行に戻る。
    expect(c.pending.single.missing, isTrue);
    await c.discardPending(c.pending.single.operationId);
    await t.pumpAndSettle();
    expect(c.pending, isEmpty);
    expect((await c.leftLines())?.lines.texts, containsAll(['卵を買う', 'パンを買う']));
    expect(t.takeException(), isNull);
  });

  testWidgets('期日を消すと繰り返しも外れ、入れ直しても黙って戻らない', (t) async {
    final a = MemoryUIAccess();
    await sample(t, a, inboxFiles());
    await openAdd(t);
    await t.enterText(find.byKey(const Key('action-text')), '歯医者を予約する');
    await pickDue(t, '2026-12-10');
    await openWriteMore(t);
    ChoiceChip chip(String key) => t.widget<ChoiceChip>(find.byKey(Key(key)));
    await tapShown(t, find.byKey(const Key('action-repeat-month-1')));
    expect(chip('action-repeat-month-1').selected, isTrue);
    await choose(t, 'action-due', 'action-due-clear');
    expect(dueShown(t), '期日なし');
    expect(find.text('繰り返しは期日を入れると選べます。'), findsOneWidget);
    // 日付を入れ直しても、前に選んだ繰り返しは黙って戻らない。
    await pickDue(t, '2026-12-11');
    expect(chip('action-repeat-month-1').selected, isFalse);
    expect(chip('action-repeat-none').selected, isTrue);
    await choose(t, 'action-due', 'action-due-clear');
    await t.tap(find.byKey(const Key('action-submit')));
    await t.pumpAndSettle();
    final request = requestsOf(a).single;
    expect(request.containsKey('due'), isFalse);
    expect(request.containsKey('repeat'), isFalse);
    expect(t.takeException(), isNull);
  });

  testWidgets('「書く」とキーボードから足す画面を開き、開いているプロジェクトを選んでおく', (t) async {
    final a = MemoryUIAccess(), c = await sample(t, a, inboxFiles());
    String place(String key) =>
        t.widget<HubSelect<String>>(find.byKey(Key(key))).value;
    await openAdd(t);
    expect(find.byKey(const Key('action-dialog')), findsOneWidget);
    expect(place('action-project'), unassignedScope);
    await closeWrite(t);
    // プロジェクトを開いているときは、そのプロジェクトを追加先に選んでおく。
    final project = c.repository!.actionableProjects.firstWhere(
      (p) => !p.merged,
    );
    await t.tap(find.byKey(Key('project-${project.id}')).last);
    await t.pumpAndSettle();
    await openAdd(t);
    expect(place('action-project'), project.id);
    await closeWrite(t);
    // 「書く」では、メモはAIに選ばせ、やることに切り替えたときにだけ選んでおく。
    await openWrite(t);
    expect(place('memo-project'), '');
    await turnWrite(t, 1);
    expect(place('action-project'), project.id);
    await turnWrite(t, 0);
    expect(place('memo-project'), '');
    await turnWrite(t, 1);
    await t.enterText(find.byKey(const Key('memo-text')), '資料を印刷する');
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('action-submit')));
    await t.pumpAndSettle();
    expect(requestsOf(a).single['project'], project.id);
    // 自分で選んだものは、切り替えても変えない。
    await openWrite(t, 1);
    await choose(t, 'action-project', 'action-project-unassigned');
    await turnWrite(t, 0);
    await turnWrite(t, 1);
    expect(place('action-project'), unassignedScope);
    expect(t.takeException(), isNull);
  });

  testWidgets('期日と繰り返しを知らない本体では、追加の画面に日付の欄を出さない', (t) async {
    final a = MemoryUIAccess();
    await sample(t, a, withActionFields(['effort', 'contexts']));
    await openAdd(t);
    expect(find.byKey(const Key('action-dialog')), findsOneWidget);
    expect(find.byKey(const Key('action-due')), findsNothing);
    await openWriteMore(t);
    expect(find.byKey(const Key('action-repeat-none')), findsNothing);
    // まとめて追加は、本体の版によらず使える。
    await t.enterText(find.byKey(const Key('action-text')), '牛乳を買う\n卵を買う');
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('action-submit')));
    await t.pumpAndSettle();
    expect(requestsOf(a), hasLength(2));
    expect(t.takeException(), isNull);
  });

  testWidgets('行動の追加を知らない本体では、画面の外の入口を出さない', (t) async {
    final a = MemoryUIAccess();
    await sample(t, a, withoutActions());
    await openWrite(t);
    // 「書く」の切り替えは、メモとAIと考えるの2つになる。
    expect(
      t.widget<HubSegments<WriteWay>>(find.byKey(const Key('write-ways'))).values,
      [(WriteWay.memo, 'メモ'), (WriteWay.think, 'AIと考える')],
    );
    await closeWrite(t);
    // キーボード操作の一覧には載っているので、何も起きないままにせず、できない理由を知らせる。
    await press(t, LogicalKeyboardKey.keyT);
    expect(find.byKey(const Key('action-dialog')), findsNothing);
    expect(find.textContaining('次の一手を足す操作に対応していない'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('行動の追加を知らない本体では、アイコン長押しの操作から開かずに知らせる', (t) async {
    final a = HomeScreenAccess()..action = 'action';
    final files = withoutActions();
    a.current = VaultSnapshot(files);
    final c = HubController(a, sampleLoader: () async => files);
    addTearDown(c.dispose);
    await c.useSample();
    await t.pumpWidget(ContextHubApp(controller: c));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('action-dialog')), findsNothing);
    expect(find.textContaining('次の一手を足す操作に対応していない'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('アイコン長押しの「次の一手を追加」から、追加の画面を開く', (t) async {
    expect(launchActions, contains('action'));
    final a = HomeScreenAccess()..action = 'action';
    t.view.physicalSize = const Size(390, 900);
    t.view.devicePixelRatio = 1;
    final files = inboxFiles();
    a.current = VaultSnapshot(files);
    final c = HubController(a, sampleLoader: () async => files);
    addTearDown(() {
      c.dispose();
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });
    await c.useSample();
    await t.pumpWidget(ContextHubApp(controller: c));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('action-dialog')), findsOneWidget);
    expect(a.action, isNull);
    await closeWrite(t);
    // 開いたままのアプリへ届いた操作でも開く。
    a.action = 'action';
    a.onAction!();
    await t.pumpAndSettle();
    expect(find.byKey(const Key('action-dialog')), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}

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
import 'capture_test.dart' show TempAccess, location;
import 'home_widget_test.dart' show HomeScreenAccess;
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

/// 2件目より後の依頼を書けない端末（保存の途中で止まる）。
class _FailingAccess extends MemoryUIAccess {
  @override
  Future<void> writeRequest(VaultLocation l, String id, String raw) async {
    if (requests.isNotEmpty) throw StateError('書けません');
    await super.writeRequest(l, id, raw);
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
    await refused(() => c.requestActions(unassignedScope, []), 'まとめて追加');
    await refused(
      () => c.requestActions(unassignedScope, ['同じ', '同じ']),
      'まとめて追加',
    );
    await refused(
      () => c.requestActions(unassignedScope, [
        for (var i = 0; i <= actionBatchMax; i++) '行動$i',
      ]),
      'まとめて追加',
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
      'まとめて追加',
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

  test('まとめて追加の途中で保存できなくなったら、そこで止めて保存できた件数を返す', () async {
    final access = _FailingAccess(),
        c = await controllerOf(access, inboxFiles());
    final batch = await c.requestActions(unassignedScope, [
      '牛乳を買う',
      '卵を買う',
      'パンを買う',
    ]);
    expect(batch.saved, 1);
    expect(batch.total, 3);
    // 保存できたのは1件目だけ。2件目の後は続けて保存しない。
    expect(access.requests, hasLength(1));
    expect(
      parseMarkdown(access.requests.values.single).body.trim(),
      '牛乳を買う',
    );
  });

  testWidgets('狭い画面の右下から、期日と繰り返しを付けて複数の行動をまとめて追加する', (t) async {
    final a = MemoryUIAccess(),
        c = await sample(t, a, inboxFiles(), size: const Size(390, 900));
    // メモの追加と、次の一手の追加を並べる。
    expect(find.byKey(const Key('new-memo')), findsOneWidget);
    await t.tap(find.byKey(const Key('new-action')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('action-dialog')), findsOneWidget);
    // 画面の外の入口からは、プロジェクトを決めない行動を最初に選んでおく。
    expect(find.textContaining('プロジェクト未定の次の一手に載ります'), findsOneWidget);
    await t.enterText(
      find.byKey(const Key('action-text')),
      '牛乳を買う\n\n 卵を買う \n牛乳を買う\nパンを買う',
    );
    await t.pumpAndSettle();
    // 空の行と同じ文面の行は数えない。
    expect(find.text('3件'), findsOneWidget);
    expect(find.text('3件を追加する'), findsOneWidget);
    // 繰り返しは、期日を入れるまで選べない。
    ChoiceChip chip(String key) => t.widget<ChoiceChip>(find.byKey(Key(key)));
    expect(chip('action-repeat-week-1').onSelected, isNull);
    await t.ensureVisible(find.byKey(const Key('action-due-1')));
    await t.tap(find.byKey(const Key('action-due-1')));
    await t.pumpAndSettle();
    final tomorrow = addScheduleDays(hubToday(), 1);
    expect(
      t.widget<TextField>(find.byKey(const Key('action-due'))).controller!.text,
      tomorrow,
    );
    await t.ensureVisible(find.byKey(const Key('action-repeat-week-1')));
    await t.tap(find.byKey(const Key('action-repeat-week-1')));
    await t.pumpAndSettle();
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
    expect(find.textContaining('次の一手3件の追加を保存しました'), findsOneWidget);
    // 反映待ちの行に、選んだ期日と繰り返しを示す。
    a.current = VaultSnapshot({
      ...inboxFiles(),
      for (final e in a.requests.entries) 'Input/${e.key}.md': e.value,
    });
    await c.reload();
    await t.pumpAndSettle();
    expect(c.repository!.unassignedPendingActions, hasLength(3));
    expect(
      c.repository!.unassignedPendingActions.map((p) => (p.due, p.repeat)),
      everyElement((tomorrow, weekly)),
    );
    expect(t.takeException(), isNull);
  });

  testWidgets('期日を消すと繰り返しも外れ、誤った日付では追加できない', (t) async {
    final a = MemoryUIAccess();
    await sample(t, a, inboxFiles());
    await t.tap(find.byKey(const Key('new-action')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('action-text')), '歯医者を予約する');
    await t.enterText(find.byKey(const Key('action-due')), '2026-12-10');
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('action-repeat-month-1')));
    await t.pumpAndSettle();
    FilledButton submit() =>
        t.widget<FilledButton>(find.byKey(const Key('action-submit')));
    expect(submit().onPressed, isNotNull);
    await t.enterText(find.byKey(const Key('action-due')), '2026-12-32');
    await t.pumpAndSettle();
    expect(submit().onPressed, isNull);
    await t.tap(find.byKey(const Key('action-due-clear')));
    await t.pumpAndSettle();
    expect(find.text('繰り返しは期日を入れると選べます。'), findsOneWidget);
    await t.tap(find.byKey(const Key('action-submit')));
    await t.pumpAndSettle();
    final request = requestsOf(a).single;
    expect(request.containsKey('due'), isFalse);
    expect(request.containsKey('repeat'), isFalse);
    expect(t.takeException(), isNull);
  });

  testWidgets('広い画面ではサイドバーとキーボードから追加の画面を開き、表示中のプロジェクトを選んでおく', (t) async {
    final a = MemoryUIAccess(), c = await sample(t, a, inboxFiles());
    await t.tap(find.byKey(const Key('new-action')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('action-dialog')), findsOneWidget);
    await t.tap(find.text('やめる'));
    await t.pumpAndSettle();
    await press(t, LogicalKeyboardKey.keyT);
    expect(find.byKey(const Key('action-dialog')), findsOneWidget);
    await t.tap(find.text('やめる'));
    await t.pumpAndSettle();
    // プロジェクトを開いているときは、そのプロジェクトを追加先に選んでおく。
    final project = c.repository!.actionableProjects.firstWhere(
      (p) => !p.merged,
    );
    await t.tap(find.byKey(Key('project-${project.id}')).last);
    await t.pumpAndSettle();
    await press(t, LogicalKeyboardKey.keyT);
    expect(find.byKey(const Key('action-dialog')), findsOneWidget);
    await t.enterText(find.byKey(const Key('action-text')), '資料を印刷する');
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('action-submit')));
    await t.pumpAndSettle();
    expect(requestsOf(a).single['project'], project.id);
    expect(t.takeException(), isNull);
  });

  testWidgets('期日と繰り返しを知らない本体では、追加の画面に日付の欄を出さない', (t) async {
    final a = MemoryUIAccess();
    await sample(t, a, withActionFields(['effort', 'contexts']));
    await t.tap(find.byKey(const Key('new-action')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('action-dialog')), findsOneWidget);
    expect(find.byKey(const Key('action-due')), findsNothing);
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
    expect(find.byKey(const Key('new-memo')), findsOneWidget);
    expect(find.byKey(const Key('new-action')), findsNothing);
    await press(t, LogicalKeyboardKey.keyT);
    expect(find.byKey(const Key('action-dialog')), findsNothing);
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
    await t.tap(find.text('やめる'));
    await t.pumpAndSettle();
    // 開いたままのアプリへ届いた操作でも開く。
    a.action = 'action';
    a.onAction!();
    await t.pumpAndSettle();
    expect(find.byKey(const Key('action-dialog')), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}

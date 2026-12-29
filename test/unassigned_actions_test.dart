import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/core/home_widget.dart';
import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'capture_test.dart' show TempAccess, location;
import 'nav_helpers.dart';
import 'unassigned_proposals_test.dart' show inboxFiles, sample;
import 'widget_test.dart' show MemoryUIAccess;
import 'work_records_test.dart' show protocol;

const fixturePath = 'test/fixtures/unassigned-and-proposals.json';

/// 対応表から、プロジェクトを決めない行動への対応を外す（古い本体）。
Map<String, String> withoutActionScopes() {
  final files = inboxFiles(),
      features = jsonDecode(files[intakeFeaturesPath]!) as Map<String, dynamic>;
  features.remove('action_scopes');
  files[intakeFeaturesPath] = jsonEncode(features);
  return files;
}

/// 端末に保存した依頼を、同期前のVaultに足す。
Future<HubRepository> withRequest(TempAccess access, String requestId) async =>
    HubRepository(
      VaultSnapshot({
        ...inboxFiles(),
        'Input/$requestId.md': (await access.readRequest(location, requestId))!,
      }),
    );

/// プロジェクト未定の行動を1件、固定参照の本体が受け付けて反映したVault。
Future<Map<String, String>> syncedOwnAction(WidgetTester t) async {
  return (await t.runAsync(() async {
    final access = TempAccess();
    await access.init();
    try {
      final saved = await CaptureService(access, location).saveAction(
        '41111111-2222-4333-8444-666666666666',
        unassignedScope,
        '電池を買う',
      );
      return await protocol(access, saved.requestId, fixturePath, 'widget');
    } finally {
      await access.directory.delete(recursive: true);
    }
  }))!;
}

void main() {
  test('対応した本体は、プロジェクトを決めない行動を受け付けると示す', () {
    expect(
      HubRepository(VaultSnapshot(inboxFiles())).intakeFeatures.unassignedActions,
      isTrue,
    );
    expect(
      HubRepository(
        VaultSnapshot(withoutActionScopes()),
      ).intakeFeatures.unassignedActions,
      isFalse,
    );
  });

  test('プロジェクトを決めない行動の依頼を本体が受理し、プロジェクト未定の行動として載る', () async {
    final access = TempAccess();
    await access.init();
    try {
      final service = CaptureService(access, location);
      final saved = await service.saveAction(
        '21111111-2222-4333-8444-666666666666',
        unassignedScope,
        '牛乳を買う',
      );
      final meta = parseMarkdown(
        (await access.readRequest(location, saved.requestId))!,
      ).meta;
      expect(meta['kind'], 'action');
      expect(meta.containsKey('project'), isFalse);
      // 同期前は、プロジェクト未定の反映待ちの行動として数える。
      final pending = await withRequest(access, saved.requestId);
      expect(pending.warnings, isEmpty);
      expect(pending.unassignedPendingActions.single.text, '牛乳を買う');
      expect(pending.unassignedPendingActions.single.projectId, unassignedScope);
      expect(pending.unassignedActionCount, 1);
      expect(
        pending.intake.firstWhere((i) => i.id == saved.requestId).title,
        contains('（プロジェクト未定）'),
      );
      final before = homeWidgetContent(pending, confirm: 0)['counts'] as String;
      final base =
          homeWidgetContent(
                HubRepository(VaultSnapshot(inboxFiles())), confirm: 0,
              )['counts']
              as String;
      int count(String s) =>
          int.parse(RegExp(r'次の一手 (\d+)件').firstMatch(s)![1]!);
      expect(count(before), count(base) + 1);
      // 本体が受け付けると、プロジェクト未定の項目一覧に本人の言葉のまま載り、反映待ちから外れる。
      final synced = HubRepository(
        VaultSnapshot(
          await protocol(access, saved.requestId, fixturePath, 'unassigned'),
        ),
      );
      expect(synced.warnings, isEmpty);
      expect(synced.unassignedPendingActions, isEmpty);
      final item = synced.unassignedOwnActions.single;
      expect(item.text, '牛乳を買う');
      expect(item.label, actionLabel);
      expect(item.action, isTrue);
      expect(synced.unassignedActionCount, 1);
      expect(
        synced.intake.firstWhere((i) => i.id == saved.requestId).detail,
        'Mac miniが、次の一手に足しました。',
      );
      // プロジェクトの次の一手には載らない。
      expect(
        synced.projects.values.expand((p) => p.nowItems).where((i) => i.action),
        isEmpty,
      );
    } finally {
      await access.directory.delete(recursive: true);
    }
  });

  test('プロジェクト未定のAIの行を行動にすると、元の行は一覧から外れる', () async {
    final access = TempAccess();
    await access.init();
    try {
      final repo = HubRepository(VaultSnapshot(inboxFiles())),
          memo = repo.unassignedMemos.firstWhere((m) => m.suggestions.isNotEmpty),
          row = repo.unassignedRow(memo.inputId, memo.suggestions.first)!;
      final service = CaptureService(access, location);
      final saved = await service.saveAction(
        '31111111-2222-4333-8444-666666666666',
        unassignedScope,
        '自分の言葉で直した行動',
        from: ActionSource(inputId: row.inputId, text: row.text, key: row.key),
      );
      final pending = await withRequest(access, saved.requestId);
      expect(pending.pendingActionFrom(row.inputId, row.text), isTrue);
      expect(pending.takenOver(row.inputId, row.text), isTrue);
      final synced = HubRepository(
        VaultSnapshot(
          await protocol(access, saved.requestId, fixturePath, 'take-over'),
        ),
      );
      expect(synced.warnings, isEmpty);
      final item = synced.unassignedOwnActions.single;
      expect(item.text, '自分の言葉で直した行動');
      expect(item.fromKey, row.key);
      expect(synced.unassignedRow(row.inputId, row.text), isNull);
      expect(synced.takenOver(row.inputId, row.text), isTrue);
      expect(
        synced.unassignedMemos
            .where((m) => m.inputId == row.inputId)
            .expand((m) => m.suggestions),
        isNot(contains(row.text)),
      );
    } finally {
      await access.directory.delete(recursive: true);
    }
  });

  testWidgets('「次の一手」画面から、プロジェクトを決めずに行動を追加し、反映待ちとして示す', (t) async {
    final a = MemoryUIAccess(), c = await sample(t, a, inboxFiles());
    await openPage(t, 'next');
    await t.tap(find.byKey(const Key('next-add-action')));
    await t.pumpAndSettle();
    // 追加先に「プロジェクト未定」を選べる。
    if (find.byKey(const Key('action-project')).evaluate().isNotEmpty) {
      await t.tap(find.byKey(const Key('action-project')));
      await t.pumpAndSettle();
      await t.tap(find.text('プロジェクト未定').last);
      await t.pumpAndSettle();
    }
    expect(find.textContaining('プロジェクト未定の次の一手に載ります'), findsOneWidget);
    await t.enterText(find.byKey(const Key('action-text')), '歯医者を予約する');
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('action-submit')));
    await t.pumpAndSettle();
    final request = parseMarkdown(a.requests.values.single);
    expect(request.meta['kind'], 'action');
    expect(request.meta.containsKey('project'), isFalse);
    expect(request.body.trim(), '歯医者を予約する');
    a.current = VaultSnapshot({
      ...inboxFiles(),
      'Input/${request.meta['request_id']}.md': a.requests.values.single,
    });
    await c.reload();
    await t.pumpAndSettle();
    final own = find.byKey(const Key('next-unassigned'));
    expect(
      find.descendant(of: own, matching: find.text('プロジェクト未定')),
      findsOneWidget,
    );
    expect(find.descendant(of: own, matching: find.text('1')), findsOneWidget);
    expect(
      find.byKey(Key('pending-action-${request.meta['request_id']}')),
      findsOneWidget,
    );
    expect(t.takeException(), isNull);
  });

  testWidgets('プロジェクト未定の候補は、丸を押すとやることになり、「直してやることにする」ではプロジェクト未定を選んでおく', (t) async {
    final a = MemoryUIAccess(), c = await sample(t, a, inboxFiles());
    await openPage(t, 'next');
    final repo = c.repository!,
        memo = repo.unassignedMemos.firstWhere((m) => m.suggestions.isNotEmpty),
        row = repo.unassignedRow(memo.inputId, memo.suggestions.first)!,
        tag = row.key.substring(0, 12);
    // 自分で足した行がまだなければ、そう書いて、候補への入口を出す。
    expect(find.byKey(const Key('next-empty')), findsOneWidget);
    await tapShown(t, find.byKey(const Key('next-empty-candidates')));
    await settleRows(t);
    expect(find.byKey(const Key('next-candidates-note')), findsOneWidget);
    // 文を直したいときは、行を押して「直してやることにする」を選ぶ。
    await openNextRow(t, tag);
    await t.tap(find.byKey(const Key('pane-take-edit')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('action-from')), findsOneWidget);
    expect(find.textContaining('プロジェクト未定の次の一手に載り'), findsOneWidget);
    await t.tap(find.text('やめる'));
    await t.pumpAndSettle();
    expect(a.requests, isEmpty);
    // 丸を押すと、文を変えずに1回で送る。
    await t.tap(find.byKey(Key('unassigned-take-$tag')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('action-dialog')), findsNothing);
    expect(find.widgetWithText(SnackBarAction, '取り消す'), findsOneWidget);
    final sent = parseMarkdown(a.requests.values.single), meta = sent.meta;
    expect(sent.body.trim(), row.text);
    expect(meta.containsKey('project'), isFalse);
    expect(meta['meta'], containsPair('action_from_key', row.key));
    a.current = VaultSnapshot({
      ...inboxFiles(),
      'Input/${meta['request_id']}.md': a.requests.values.single,
    });
    await c.reload();
    await t.pumpAndSettle();
    // 反映を待たずに候補から外し、自分のやることとして並べる。
    expect(find.byKey(Key('unassigned-take-$tag')), findsNothing);
    await openPage(t, 'next');
    expect(
      find.byKey(Key('pending-action-${meta['request_id']}')),
      findsOneWidget,
    );
    expect(t.takeException(), isNull);
  });

  testWidgets('反映したプロジェクト未定の行動を、「今日」の候補と「次の一手」に出し、完了を報告できる', (t) async {
    final synced = await syncedOwnAction(t);
    final a = MemoryUIAccess(), c = await sample(t, a, synced);
    final item = c.repository!.unassignedOwnActions.single,
        tag = item.key.substring(0, 12);
    // 今日の3つをまだ選んでいなければ、自分で足したものから勧める。
    expect(find.byKey(Key('today-offer-$tag')), findsOneWidget);
    await openPage(t, 'next');
    expect(find.byKey(Key('next-row-$tag')), findsOneWidget);
    expect(find.text('電池を買う'), findsOneWidget);
    // 本人が追加した行動には、「やることに確定」は出さない。
    expect(find.byKey(Key('unassigned-take-$tag')), findsNothing);
    await t.ensureVisible(find.byKey(Key('unassigned-resolve-$tag')));
    await t.tap(find.byKey(Key('unassigned-resolve-$tag')));
    await t.pumpAndSettle();
    // 次の一手と同じく、確認の画面を出さずに1回で送る。
    expect(find.byKey(const Key('confirm-action')), findsNothing);
    final meta = parseMarkdown(a.requests.values.single).meta;
    expect(meta['operation'], 'item-resolution');
    expect(meta['project_id'], unassignedScope);
    expect(meta['item_key'], item.key);
    expect(meta['action'], 'resolve');
    expect(t.takeException(), isNull);
  });

  testWidgets('プロジェクト未定の定例は、今回を完了は1回で送り、繰り返しをやめるのはいつも確かめる', (t) async {
    final files = await syncedOwnAction(t);
    const path = '90_system/now-items/$unassignedScope.json';
    final items = jsonDecode(files[path]!) as Map<String, dynamic>;
    final own = (items['items'] as List).cast<Map>().firstWhere(
      (i) => i['text'] == '電池を買う',
    );
    own['schedule'] = {
      'id': 'SCH-01M7AAAAAAAAAAAAAAAAAAAA00',
      'due': '2026-11-20',
      'review_after': null,
      'repeat': {'unit': 'week', 'every': 1},
    };
    final a = MemoryUIAccess(),
        c = await sample(t, a, {...files, path: jsonEncode(items)});
    final item = c.repository!.unassignedOwnActions.single,
        tag = item.key.substring(0, 12);
    expect(item.repeating, isTrue);
    await openPage(t, 'next');
    // 「繰り返しをやめる」は、行を押した右の欄の「ほか」にある。
    await openNextRow(t, tag);
    await t.tap(find.byKey(Key('unassigned-more-$tag')));
    await t.pumpAndSettle();
    final stop = find.byKey(Key('unassigned-resolve-$tag'));
    await t.ensureVisible(stop);
    expect(
      find.descendant(of: stop, matching: find.text('繰り返しをやめる')),
      findsOneWidget,
    );
    await t.tap(stop);
    await t.pumpAndSettle();
    expect(a.requests, isEmpty);
    expect(find.byKey(const Key('confirm-action')), findsOneWidget);
    // 送るほうに「やめる」と書いてあるので、閉じるほうは「戻る」にする。
    await t.tap(find.text('戻る'));
    await t.pumpAndSettle();
    expect(a.requests, isEmpty);
    // 「もうやらない」も、今回の分だけのつもりで繰り返しごと終わらせないよう、確かめる。
    final drop = find.byKey(Key('unassigned-reject-$tag'));
    await t.ensureVisible(drop);
    await t.tap(drop);
    await t.pumpAndSettle();
    expect(find.textContaining('「今回を見送る」を使ってください'), findsOneWidget);
    await t.tap(find.text('戻る'));
    await t.pumpAndSettle();
    expect(a.requests, isEmpty);
    await t.tap(find.byKey(Key('unassigned-round-done-$tag')));
    await t.pumpAndSettle();
    final meta = parseMarkdown(a.requests.values.single).meta;
    expect(meta['operation'], 'item-occurrence');
    expect(find.widgetWithText(SnackBarAction, '取り消す'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('プロジェクトを決めない行動に対応していない本体では、追加先に選ばせない', (t) async {
    final a = MemoryUIAccess(), c = await sample(t, a, withoutActionScopes());
    expect(c.repository!.intakeFeatures.unassignedActions, isFalse);
    await openPage(t, 'next');
    // 対応前の本体は引き取った行を一覧から外さないため、プロジェクト未定の行に「やることに確定」を出さない。
    for (final item in c.repository!.unassignedItems) {
      expect(
        find.byKey(Key('unassigned-take-${item.key.substring(0, 12)}')),
        findsNothing,
      );
    }
    if (find.byKey(const Key('next-add-action')).evaluate().isNotEmpty) {
      await t.tap(find.byKey(const Key('next-add-action')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('action-project-unassigned')), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const Key('action-dialog')),
          matching: find.text('プロジェクト未定'),
        ),
        findsNothing,
      );
      await t.tap(find.text('やめる'));
      await t.pumpAndSettle();
    }
    expect(t.takeException(), isNull);
  });
}

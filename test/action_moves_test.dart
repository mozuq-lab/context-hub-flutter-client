import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/storage/capture_service.dart';

import 'nav_helpers.dart';
import 'capture_test.dart' show TempAccess, location;
import 'fixtures.dart';
import 'package:context_hub_client/core/next_list.dart' show nextPendingPrefix;
import 'package:context_hub_client/core/today.dart';
import 'package:context_hub_client/core/today_view.dart';
import 'unassigned_actions_test.dart' show fixturePath;
import 'unassigned_proposals_test.dart' show inboxFiles, sample;
import 'unassigned_records_test.dart' show writeFixture;
import 'widget_test.dart' show MemoryUIAccess;
import 'work_records_test.dart' show protocol;

const projectId = 'garden';

/// 対応表から、行動を移す操作への対応を外す（古い本体）。
Map<String, String> withoutMoves(Map<String, String> files) {
  final features =
      jsonDecode(files[intakeFeaturesPath]!) as Map<String, dynamic>;
  features.remove('action_moves');
  return {...files, intakeFeaturesPath: jsonEncode(features)};
}

/// プロジェクト未定の行動を1件追加し、本体が反映したVaultを返す。
Future<Map<String, String>> withOwnAction(
  TempAccess access,
  String text,
) async {
  final saved = await CaptureService(access, location).saveAction(
    '61111111-2222-4333-8444-666666666666',
    unassignedScope,
    text,
  );
  return protocol(access, saved.requestId, fixturePath, 'own');
}

void main() {
  test('対応した本体は、行動を別の置き場へ移せると示す', () {
    expect(
      HubRepository(VaultSnapshot(inboxFiles())).intakeFeatures.actionMoves,
      isTrue,
    );
    expect(
      HubRepository(
        VaultSnapshot(withoutMoves(inboxFiles())),
      ).intakeFeatures.actionMoves,
      isFalse,
    );
  });

  test('プロジェクト未定の行動をプロジェクトへ移す依頼を本体が受理し、元の行動は一覧から外れ、追加の依頼も反映待ちに戻らない', () async {
    final access = TempAccess();
    await access.init();
    try {
      var files = await withOwnAction(access, '見積もりを頼む');
      var repo = HubRepository(VaultSnapshot(files));
      final item = repo.unassignedOwnActions.single;
      expect(repo.unassignedPendingActions, isEmpty);
      final service = CaptureService(access, location);
      final moved = await service.saveAction(
        '62111111-2222-4333-8444-666666666666',
        projectId,
        item.text,
        from: ActionSource(inputId: item.inputId, text: item.text, key: item.key),
      );
      // 反映待ちの間は、元の行動をプロジェクト未定から外し、移す先に反映待ちとして示す（二重に数えない）。
      final request = (await access.readRequest(location, moved.requestId))!;
      final pending = HubRepository(
        VaultSnapshot({...files, 'Input/${moved.requestId}.md': request}),
      );
      expect(pending.warnings, isEmpty);
      expect(pending.unassignedOwnActions, isEmpty);
      expect(pending.unassignedPendingActions, isEmpty);
      expect(pending.projects[projectId]!.pendingActions.single.from?.key, item.key);
      // 今日やることに選んでいたら、反映待ちの間は移す先の反映待ちの行、反映された後は移した先の行に当てる。
      final pick = TodayPick.of(unassignedScope, item);
      expect(todayOpen(pending, pick), isTrue);
      expect(
        TodayView(
          pending,
          now: DateTime.now(),
          focus: TodayFocus(date: hubToday(), picks: [pick]),
        ).addingRow(todayEntry(pending, pick))?.id,
        '$nextPendingPrefix${moved.requestId}',
      );
      files = await protocol(
        access,
        moved.requestId,
        await writeFixture(access, files),
        'move',
      );
      repo = HubRepository(VaultSnapshot(files));
      expect(repo.warnings, isEmpty);
      expect(repo.unassignedOwnActions, isEmpty);
      // 元の行動の追加の依頼は、元の行動が一覧から外れても反映待ちに戻らない。
      expect(repo.unassignedPendingActions, isEmpty);
      expect(
        repo.intake.where((i) => i.detail == 'Mac miniが、次の一手に足しました。'),
        hasLength(2),
      );
      final project = repo.projects[projectId]!;
      expect(project.pendingActions, isEmpty);
      final target = project.nowItems.singleWhere((i) => i.action);
      expect(
        (target.text, target.fromInputId, target.fromKey),
        (item.text, item.inputId, item.key),
      );
      expect(
        project.sections['next']!.any((e) => e.itemKey == target.key),
        isTrue,
      );
      final followed = settledPick(repo, pick)!;
      expect(
        (followed.projectId, followed.itemKey, followed.input),
        (projectId, target.key, target.inputId),
      );
      // 戻すときは、移した先の行動をもう一度移す。
      final back = await service.saveAction(
        '64111111-2222-4333-8444-666666666666',
        unassignedScope,
        target.text,
        from: ActionSource(
          inputId: target.inputId,
          text: target.text,
          key: target.key,
        ),
      );
      files = await protocol(
        access,
        back.requestId,
        await writeFixture(access, files),
        'back',
      );
      repo = HubRepository(VaultSnapshot(files));
      expect(repo.warnings, isEmpty);
      expect(repo.projects[projectId]!.nowItems.where((i) => i.action), isEmpty);
      expect(repo.unassignedOwnActions.single.fromKey, target.key);
      expect(repo.unassignedPendingActions, isEmpty);
      final returned = settledPick(repo, followed)!, own = repo.unassignedOwnActions.single;
      expect((returned.projectId, returned.itemKey), (unassignedScope, own.key));
      // 文を編集すると項目のキーは変わるが、足した記録は同じなので、選んだままにできる。
      final edited = await service.saveCorrection(
        '66111111-2222-4333-8444-666666666666',
        own.inputId,
        '見積もりを2社に頼む',
      );
      files = await protocol(
        access,
        edited.requestId,
        await writeFixture(access, files),
        'edit',
      );
      final after = HubRepository(VaultSnapshot(files)),
          rewritten = after.unassignedOwnActions.single;
      expect(after.warnings, isEmpty);
      expect((rewritten.text, rewritten.inputId), ('見積もりを2社に頼む', own.inputId));
      expect(rewritten.key, isNot(own.key));
      expect(settledPick(after, returned)?.itemKey, rewritten.key);
      expect(repo.projects[projectId]!.pendingActions, isEmpty);
      // 移す依頼がこの端末の受付にない（本体のCLIで移したなど）ときも、同期済みの入力から移したと分かり、
      // 元の行動の追加の依頼を反映待ちに戻さない。
      final viaCli = HubRepository(
        VaultSnapshot({
          for (final e in files.entries)
            if (e.key != 'Input/${moved.requestId}.md' &&
                e.key != 'Input/${back.requestId}.md')
              e.key: e.value,
        }),
      );
      expect(viaCli.unassignedPendingActions, isEmpty);
      expect(viaCli.unassignedOwnActions.single.fromKey, target.key);
    } finally {
      await access.directory.delete(recursive: true);
    }
  });

  test('NOWを手で直したプロジェクトでも、引き取ったAIの行は、行動をほかへ移した後も並べない（本体と同じ）', () async {
    final access = TempAccess();
    await access.init();
    addTearDown(() => access.directory.delete(recursive: true));
    final service = CaptureService(access, location);
    const now = '10_projects/context-hub/NOW.md', hub = 'context-hub';
    var files = fixtureFiles(), n = 0;
    // 本体が作る範囲を手で直すと、本体はNOW.mdを書き直さなくなる。
    files.update(
      now,
      (raw) => raw.replaceFirst('# 現在地\n', '# 現在地\n- 手で書き足した行\n'),
    );
    HubRepository read() =>
        HubRepository(VaultSnapshot(files));
    Future<void> take(String scope, String text, [NowItemRef? from]) async {
      final saved = await service.saveAction(
        '6${++n}111111-2222-4333-8444-777777777777',
        scope,
        text,
        from: from == null
            ? null
            : ActionSource(
                inputId: from.inputId,
                text: from.text,
                key: from.key,
              ),
      );
      files = await protocol(
        access,
        saved.requestId,
        await writeFixture(access, files),
        'hand-$n',
      );
    }

    List<String> rows() => [
      for (final e in read().projects[hub]!.sections['next']!) e.text,
    ];
    final row = read().itemsOf(hub)!.firstWhere((i) => i.section == 'next');
    expect(rows(), [row.text]);
    await take(hub, row.text, row);
    await take(
      unassignedScope,
      row.text,
      read().itemsOf(hub)!.singleWhere((i) => i.action),
    );
    expect(rows(), isEmpty);
    // 元のプロジェクトの項目一覧だけが書き直されても、NOW.mdに残っている元の行を戻さない。
    await take(hub, '備品を数える');
    expect(files[now], contains(row.text));
    expect(files[now], contains('手で書き足した行'));
    expect(rows(), isNot(contains(row.text)));
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('文を直しても、何度移しても、先に済ませる行動と今日やることに選んだ行動を見失わない（本体と同じ判断）', () async {
    final access = TempAccess();
    await access.init();
    addTearDown(() => access.directory.delete(recursive: true));
    const hub = 'context-hub';
    final service = CaptureService(access, location);
    var files = fixtureFiles(), count = 0;
    HubRepository read() => HubRepository(fixture(files));
    String operation() =>
        '${'${++count}'.padLeft(8, '0')}-2222-4333-8444-777777777777';
    Future<void> take(Future<CaptureResult> request) async => files =
        await protocol(
          access,
          (await request).requestId,
          await writeFixture(access, files),
          'taken-$count',
        );
    ItemAfterRef after(NowItemRef i) =>
        ItemAfterRef(hub, i.key, i.section, i.text, i.inputId);
    NowItemRef named(String text) =>
        read().itemsOf(hub)!.singleWhere((i) => i.action && i.text == text);

    /// 先に済ませることの、いまの置き場・キー・状態（待つ側の並び順）。本体の判断と同じことを確かめて返す。
    Future<List<(String, String, String)>> found() async {
      final repo = read(),
          app = [
            for (final item in repo.itemsOf(hub)!)
              if (item.after case final after?)
                (
                  item.key,
                  [
                    for (final ref in after.items)
                      (
                        repo.prerequisiteScope(ref),
                        repo.findPrerequisite(ref)?.key ?? '',
                        repo.prerequisiteState(ref).name,
                      ),
                  ],
                ),
          ],
          out = File('${access.directory.path}/prerequisites.json'),
          node = await Process.run('node', [
            'scripts/list_prerequisites.mjs',
            await writeFixture(access, files),
            out.path,
          ]);
      expect(repo.warnings, isEmpty);
      expect(node.exitCode, 0, reason: '${node.stderr}');
      expect(jsonDecode(await out.readAsString()), [
        for (final (key, refs) in app)
          [
            hub,
            key,
            [
              for (final (scope, key, state) in refs) [scope, key, state],
            ],
          ],
      ]);
      return [for (final (_, refs) in app) ...refs];
    }

    // 作業要約から拾った行と文が同じ行動を足して、先に済ませる。
    final row = read().itemsOf(hub)!.firstWhere((i) => i.section == 'next');
    await take(service.saveAction(operation(), hub, row.text));
    await take(service.saveAction(operation(), hub, '経費を締める'));
    var own = named(row.text);
    final pick = TodayPick.of(hub, own);
    await take(
      service.saveItemBlocks(operation(), hub, named('経費を締める'), [after(own)]),
    );
    expect(await found(), [(hub, own.key, 'open')]);

    // 文を直すと、項目キーが変わり、文が同じだったAIの行がまた並ぶ。AIの行を、行動の代わりにしない。
    await take(
      service.saveCorrection(operation(), own.inputId, '${row.text}（控えも）'),
    );
    final before = own.key;
    own = named('${row.text}（控えも）');
    expect(own.key, isNot(before));
    expect(read().itemsOf(hub)!.map((i) => i.key), contains(row.key));
    expect(await found(), [(hub, own.key, 'open')]);

    await take(service.saveAction(operation(), hub, '備品を数える'));
    await take(
      service.saveItemBlocks(operation(), hub, named('備品を数える'), [after(row)]),
    );

    // AIの行をやることにして、どちらも、ほかの置き場へ移してから戻す。
    var taken = row;
    var from = hub;
    for (final to in [hub, unassignedScope, hub]) {
      Future<NowItemRef> move(NowItemRef i) async {
        await take(
          service.saveAction(
            operation(),
            to,
            i.text,
            from: ActionSource(inputId: i.inputId, text: i.text, key: i.key),
          ),
        );
        return read().itemsOf(to)!.singleWhere((x) => x.fromKey == i.key);
      }

      taken = await move(taken);
      if (to != from) own = await move(own);
      from = to;
      expect(await found(), [
        (to, own.key, 'open'),
        (to, taken.key, 'open'),
      ]);
      expect(settledPick(read(), pick)?.itemKey, own.key);
      expect(locatePick(read(), TodayPick.of(hub, row))?.item.key, taken.key);
    }

    await take(service.saveItemResolution(operation(), hub, own, 'resolve'));
    expect(await found(), [(hub, own.key, 'done'), (hub, taken.key, 'open')]);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('移す先の一覧だけが先に同期されても、元の行動を二重に並べない', () async {
    final access = TempAccess();
    await access.init();
    try {
      final before = await withOwnAction(access, '見積もりを頼む');
      final item = HubRepository(VaultSnapshot(before)).unassignedOwnActions.single;
      final moved = await CaptureService(access, location).saveAction(
        '63111111-2222-4333-8444-666666666666',
        projectId,
        item.text,
        from: ActionSource(inputId: item.inputId, text: item.text, key: item.key),
      );
      final after = await protocol(
        access,
        moved.requestId,
        await writeFixture(access, before),
        'move',
      );
      // プロジェクトの項目一覧は新しく、プロジェクト未定の項目一覧はまだ古い。
      const unassigned = '90_system/now-items/$unassignedScope.json';
      final repo = HubRepository(
        VaultSnapshot({...after, unassigned: before[unassigned]!}),
      );
      expect(repo.unassignedOwnActions, isEmpty);
      expect(repo.projects[projectId]!.nowItems.where((i) => i.action), hasLength(1));
    } finally {
      await access.directory.delete(recursive: true);
    }
  });

  test('移す依頼は、本人が追加した未完了の行動を、別の進行中の置き場へだけ送る', () async {
    final access = TempAccess();
    await access.init();
    addTearDown(() => access.directory.delete(recursive: true));
    final files = await withOwnAction(access, '見積もりを頼む');
    final a = MemoryUIAccess()..current = VaultSnapshot(files);
    final c = HubController(a, sampleLoader: () async => files);
    addTearDown(c.dispose);
    await c.useSample();
    final repo = c.repository!,
        own = repo.unassignedOwnActions.single,
        ai = repo.unassignedItems.firstWhere((i) => !i.action);
    await expectLater(
      c.requestMoveAction(unassignedScope, own.key, unassignedScope),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      c.requestMoveAction(unassignedScope, ai.key, projectId),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      c.requestMoveAction(unassignedScope, own.key, 'missing'),
      throwsA(isA<StateError>()),
    );
    expect(a.requests, isEmpty);
    // 文面の訂正が反映待ちの行動は移さない（訂正前の文面で移してしまうため）。
    final correction = await CaptureService(access, location).saveCorrection(
      '65111111-2222-4333-8444-666666666666',
      own.inputId,
      '見積もりを2社に頼む',
    );
    final withCorrection = {
      ...files,
      'Input/${correction.requestId}.md': (await access.readRequest(
        location,
        correction.requestId,
      ))!,
    };
    final correcting = MemoryUIAccess()
      ..current = VaultSnapshot(withCorrection);
    final e = HubController(
      correcting,
      sampleLoader: () async => withCorrection,
    );
    addTearDown(e.dispose);
    await e.useSample();
    expect(e.repository!.correctionRequestIdForInput(own.inputId), isNotNull);
    await expectLater(
      e.requestMoveAction(unassignedScope, own.key, projectId),
      throwsA(isA<StateError>()),
    );
    expect(correcting.requests, isEmpty);
    final saved = await c.requestMoveAction(unassignedScope, own.key, projectId);
    expect(saved.saved, isTrue);
    final meta = parseMarkdown(a.requests.values.single).meta;
    expect(meta['project'], projectId);
    expect(meta['meta'], {
      'action_from_input': own.inputId,
      'action_from_text': own.text,
      'action_from_key': own.key,
    });

    // 対応前の本体には送らない。
    final old = withoutMoves(files);
    final b = MemoryUIAccess()..current = VaultSnapshot(old);
    final d = HubController(b, sampleLoader: () async => old);
    addTearDown(d.dispose);
    await d.useSample();
    await expectLater(
      d.requestMoveAction(unassignedScope, own.key, projectId),
      throwsA(isA<StateError>()),
    );
    expect(b.requests, isEmpty);
  });

  testWidgets('プロジェクト未定の行動の「…」から「プロジェクトへ移す」で移す先を選び、元の行は反映待ちの間も並べない', (t) async {
    final files = (await t.runAsync(() async {
      final access = TempAccess();
      await access.init();
      try {
        return await withOwnAction(access, '見積もりを頼む');
      } finally {
        await access.directory.delete(recursive: true);
      }
    }))!;
    final a = MemoryUIAccess(), c = await sample(t, a, files);
    final item = c.repository!.unassignedOwnActions.single,
        tag = item.key.substring(0, 12);
    await openPage(t, 'next');
    await openNextRow(t, tag);
    await t.tap(find.byKey(Key('unassigned-more-$tag')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(Key('unassigned-move-$tag')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('move-action-dialog')), findsOneWidget);
    // プロジェクト未定からは、プロジェクトだけを選べる。
    expect(find.byKey(const Key('move-action-to-$unassignedScope')), findsNothing);
    await t.tap(find.byKey(const Key('move-action-to-$projectId')));
    await t.pumpAndSettle();
    final request = a.requests.values.single,
        meta = parseMarkdown(request).meta;
    expect(meta['project'], projectId);
    expect(meta['meta'], containsPair('action_from_key', item.key));
    a.current = VaultSnapshot({
      ...files,
      'Input/${meta['request_id']}.md': request,
    });
    await c.reload();
    await t.pumpAndSettle();
    expect(find.byKey(Key('next-row-$tag')), findsNothing);
    expect(
      find.byKey(Key('pending-action-${meta['request_id']}')),
      findsWidgets,
    );
    expect(t.takeException(), isNull);
  });

  testWidgets('対応前の本体では、「プロジェクトへ移す」を出さない', (t) async {
    final files = (await t.runAsync(() async {
      final access = TempAccess();
      await access.init();
      try {
        return withoutMoves(await withOwnAction(access, '見積もりを頼む'));
      } finally {
        await access.directory.delete(recursive: true);
      }
    }))!;
    final a = MemoryUIAccess(), c = await sample(t, a, files);
    final tag = c.repository!.unassignedOwnActions.single.key.substring(0, 12);
    await openPage(t, 'next');
    await openNextRow(t, tag);
    await t.tap(find.byKey(Key('unassigned-more-$tag')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('pane-more-choices')), findsOneWidget);
    expect(find.byKey(Key('unassigned-move-$tag')), findsNothing);
    expect(t.takeException(), isNull);
  });
}


import 'dart:convert';
import 'dart:io';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/next_list.dart';
import 'package:context_hub_client/core/record_list.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/ui/hub/record_rows.dart' show recordKindName;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'capture_test.dart' show TempAccess, location;
import 'confirm_page_test.dart' show phone;
import 'nav_helpers.dart';
import 'next_access.dart';
import 'next_vault.dart';
import 'unassigned_proposals_test.dart' show inboxFiles;
import 'work_records_test.dart' show protocol;

/// 候補の「もう済んでいる」。どの種類の候補でも、1回押せば完了になる。

/// 見本の行。候補は1〜4。
const _seeds = [
  Seed('自分で足したこと'),
  Seed('庭の柵を直す', kind: SeedKind.summary, day: 2),
  Seed('壁の色を選ぶ', kind: SeedKind.unverified, day: 3),
  Seed('網戸を張り替える', kind: SeedKind.proposal, day: 4),
  Seed('保険の書類を送る', kind: SeedKind.summary, project: unassignedScope),
];

/// 「提案」の行を1回で完了にできる本体が書いたVaultにする（[on]がfalseなら、できない本体）。
Map<String, String> _doneFeature(Map<String, String> files, {bool on = true}) {
  final features = jsonDecode(files[intakeFeaturesPath]!) as Map,
      fields = [...features['action_fields'] as List]..remove('done');
  return {
    ...files,
    intakeFeaturesPath: jsonEncode({
      ...features,
      'action_fields': [...fields, if (on) 'done'],
    }),
  };
}

Finder _at(String key) => find.byKey(Key(key));

/// いま画面に出ている文（折り返しのための幅のない文字は除く）。
String _shown(WidgetTester tester) => [
  for (final w in tester.widgetList<RichText>(find.byType(RichText)))
    w.text.toPlainText(),
].join('\n').replaceAll('\u2060', '');

Finder _done(int index) => _at('candidate-done-${seedTag(_seeds, index)}');

/// 「提案」の行だけの見本に、文[text]の候補を置いたときの依頼の本文。
Future<Map<String, dynamic>> _sentFor(WidgetTester tester, String text) async {
  final rows = [Seed(text, kind: SeedKind.proposal)];
  final (_, access) = await startNext(tester, rows, change: _doneFeature);
  await openCandidates(tester);
  await press(tester, _at('candidate-done-${seedTag(rows, 0)}'));
  final sent = access.sent.single;
  return {...sent.meta, 'body': sent.body.trim()};
}

void main() {
  final undo = find.widgetWithText(SnackBarAction, '取り消す');

  test('本体が「提案」の行を1回で完了にし、「元に戻す」で自分のやることとして戻る', () async {
    final access = TempAccess();
    await access.init();
    try {
      final service = CaptureService(access, location),
          files = inboxFiles(),
          before = HubRepository(VaultSnapshot(files));
      final garden = before.projects['garden']!,
          from = before.proposalSource(garden.sections['proposals']!.first)!;
      final saved = await service.saveAction(
        '51111113-2222-4333-8444-555555555555',
        'garden',
        actionTextOf(from.text),
        from: from,
        done: true,
      );
      final base = File('${access.directory.path}/base.json');
      await base.writeAsString(jsonEncode(files));
      final repo = HubRepository(
        VaultSnapshot(
          await protocol(access, saved.requestId, base.path, 'done'),
        ),
      );
      expect(repo.warnings, isEmpty);
      final now = repo.projects['garden']!,
          item = now.resolvedItems.singleWhere((i) => i.text == from.text);
      expect([
        for (final e in now.sections['proposals']!)
          repo.proposalSource(e)?.text,
      ], isNot(contains(from.text)));
      expect(now.pendingActions, isEmpty);
      final status = repo.intake.firstWhere((s) => s.id == saved.requestId);
      expect(status.state, 'accepted');
      expect(status.detail, 'Mac miniが、完了にしました。');
      final way = repo.reversalOf(saved.requestId)!;
      expect(way.state, ReversalState.ready);
      expect((way.way! as ReopenItem).item.key, item.key);

      // 取り消しが間に合わなかった（依頼のファイルだけが消えた）ときも、同じように戻せる。
      final withdrawn = Map<String, String>.from(
            jsonDecode(
              await File('${access.directory.path}/done.json').readAsString(),
            ),
          )..remove('Input/${saved.requestId}.md'),
          late = HubRepository(VaultSnapshot(withdrawn))
              .reversalOf(saved.requestId);
      expect((late!.way! as ReopenItem).item.key, item.key);

      final back = await service.saveItemResolution(
        '61111113-2222-4333-8444-555555555555',
        'garden',
        item,
        'reopen',
      );
      final again = HubRepository(
        VaultSnapshot(
          await protocol(
            access,
            back.requestId,
            '${access.directory.path}/done.json',
            'back',
          ),
        ),
      );
      expect(again.reversalOf(saved.requestId)?.state, ReversalState.back);
      expect(
        nextListOf(
          again,
          now: DateTime(2026, 12),
        ).projects.expand((p) => p.rows).map((r) => r.text),
        contains(from.text),
      );

      // 戻した行動をほかへ移しても、元の依頼は反映待ちに戻らない。
      final own = again.projects['garden']!.nowItems.singleWhere(
        (i) => i.action && i.text == from.text,
      );
      final moved = await service.saveAction(
        '71111113-2222-4333-8444-555555555555',
        unassignedScope,
        own.text,
        from: ActionSource(inputId: own.inputId, text: own.text, key: own.key),
      );
      final last = HubRepository(
        VaultSnapshot(
          await protocol(
            access,
            moved.requestId,
            '${access.directory.path}/back.json',
            'moved',
          ),
        ),
      );
      expect(
        last.intake.firstWhere((s) => s.id == saved.requestId).detail,
        'Mac miniが、完了にしました。',
      );
      expect(last.pendingActionFrom(from.inputId, from.text), isFalse);
    } finally {
      await access.directory.delete(recursive: true);
    }
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('長い・改行のある候補の文は、行動の文にできる形に整える', () {
    expect(actionTextOf(' 柵を\n直す\u202E '), '柵を 直す');
    for (final text in ['あ' * 201, 'あ' * 198 + ' ' * 2 + 'い' * 9]) {
      expect(validActionText(actionTextOf(text)), isTrue);
      expect(actionTextOf(text), endsWith('…'));
    }
    expect(actionTextOf('あ' * 200), 'あ' * 200);
  });

  testWidgets('どの候補にも出て、1回押すと完了の依頼を送り、反映を待たずに消える。取り消すと戻る', (tester) async {
    final (_, access) = await startNext(tester, _seeds, change: _doneFeature);
    await openCandidates(tester);
    expect(find.text('もう済んでいる'), findsNWidgets(4));
    for (final i in [1, 2, 3, 4]) {
      await press(tester, _done(i));
      final sent = access.sent.single, meta = sent.meta;
      if (i == 3) {
        expect(meta['operation'], 'capture');
        expect(meta['kind'], 'action');
        expect(meta['done'], true);
        expect(meta['project'], 'context-hub');
        expect(meta['meta'], {
          'action_from_input': seedInput(i),
          'action_from_text': _seeds[i].text,
        });
        expect(sent.body.trim(), _seeds[i].text);
      } else {
        expect(meta['operation'], 'item-resolution');
        expect(meta['action'], 'resolve');
        expect(meta['item_key'], seedKey(_seeds, i));
      }
      expect(noticeText(tester), startsWith('「${_seeds[i].text}」を完了にしました。'));
      expect(_done(i), findsNothing);
      // やることの一覧には並べない。
      expect(
        _at('pending-action-${access.requests.keys.single}'),
        findsNothing,
      );
      await tester.tap(undo);
      await settleRows(tester);
      expect(access.requests, isEmpty);
      expect(_done(i), findsOne);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('右の欄からも1回で完了にでき、「ほかの操作」に同じ操作を重ねない', (tester) async {
    final (_, access) = await startNext(tester, _seeds, change: _doneFeature);
    await openCandidates(tester);
    await openRow(tester, _at('next-row-${seedTag(_seeds, 2)}'));
    await press(tester, _at('item-more-${seedTag(_seeds, 2)}'));
    expect(find.text('決まったことにする'), findsNothing);
    expect(find.text('完了にする'), findsNothing);
    await press(tester, _at('pane-settle'));
    expect(access.sent.single.meta['action'], 'resolve');
    expect(_at('pane-settle'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('対応前の本体では、「提案」の行にだけ出さず、理由を書く', (tester) async {
    await startNext(
      tester,
      _seeds,
      change: (files) => _doneFeature(files, on: false),
    );
    await openCandidates(tester);
    expect(find.text('もう済んでいる'), findsNWidgets(3));
    await openRow(tester, find.text(_seeds[3].text));
    expect(_at('pane-settle'), findsNothing);
    expect(_at('pane-not-settled'), findsOne);
    expect(tester.takeException(), isNull);
  });

  testWidgets('長い「提案」は、文を縮めて送り、元の文は元の行の参照に残す', (tester) async {
    final text = '倉庫の棚を組み立てる手順' * 20, sent = await _sentFor(tester, text);
    expect(validActionText(sent['body']), isTrue);
    expect((sent['meta'] as Map)['action_from_text'], text);
  });

  testWidgets('「完了などの前に確かめる」がオンなら、確かめてから送る', (tester) async {
    final (c, access) = await startNext(tester, _seeds, change: _doneFeature);
    await c.setConfirmComplete(true);
    await openCandidates(tester);
    await press(tester, _done(3));
    expect(access.requests, isEmpty);
    await tester.tap(find.text('やめる'));
    await settleRows(tester);
    expect(access.requests, isEmpty);
    expect(_done(3), findsOne);
    await press(tester, _done(3));
    await tester.tap(find.widgetWithText(FilledButton, 'もう済んでいる'));
    await settleRows(tester);
    expect(access.sent.single.meta['done'], true);
  });

  testWidgets('プロジェクトの画面でも、行を押すと「提案」の行を完了にでき、反映待ちと「記録」から何をしたか分かる', (
    tester,
  ) async {
    final (c, access) = await startNext(
      tester,
      _seeds,
      size: const Size(1280, 4000),
      change: _doneFeature,
    );
    await openDirect(tester, 'project:context-hub');
    await openRow(tester, find.text(_seeds[3].text));
    await press(tester, _at('pane-settle'));
    await settleRows(tester);
    expect(access.sent.single.meta['done'], true);
    expect(find.text(_seeds[3].text), findsNothing);
    final repo = c.repository!;
    expect(
      repo.intake.single.title,
      '候補に「もう済んでいる」: ${_seeds[3].text}（AI Context Hub）',
    );
    // 自分で足したやることとは示さない。
    final sent = RecordBook.of(repo).entries
        .singleWhere((e) => e.memo?.root.pending ?? false);
    expect(recordKindName(sent), 'もう済んでいる');
    await openPage(tester, 'recent');
    await press(tester, _at('search-more'));
    await press(tester, _at('search-kind-action'));
    await openRecordRow(tester, _seeds[3].text);
    expect(_shown(tester), contains('「もう済んでいる」を選んだ候補'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('断られたら、理由を添えて候補に戻る。反映待ちの間は「編集」を出さない', (tester) async {
    final (c, access) = await startNext(tester, _seeds, change: _doneFeature);
    await openCandidates(tester);
    await press(tester, _done(3));
    final id = access.requests.keys.single;
    expect(c.repository!.unassignedPendingActions, isEmpty);
    expect(c.repository!.projects['context-hub']!.pendingActions, isEmpty);
    final memo = c.repository!.pendingMemos.singleWhere(
      (m) => m.sourceId == id,
    );
    expect(c.canEditPending(memo), isFalse);
    access.refuse(id);
    await c.reload();
    await settleRows(tester);
    expect(_done(3), findsOne);
    expect(
      c.repository!.intake.single.detail,
      startsWith('この候補は、もう一覧にありませんでした。'),
    );
  });

  testWidgets('「未確認」の候補は、どの画面でも「決まった」でなく「完了」と示す', (tester) async {
    final (c, access) = await startNext(tester, _seeds, change: _doneFeature);
    await openCandidates(tester);
    await press(tester, _done(2));
    NowItemRef item() => c.repository!.projects['context-hub']!.nowItems
        .singleWhere((i) => i.text == _seeds[2].text);
    expect(c.repository!.itemRequestNameFor(item()), '完了');
    expect(c.repository!.intake.single.title, startsWith('完了報告: '));

    // 本体が反映した後。
    const list = '90_system/now-items/context-hub.json',
        res = 'RES-01KBZZZZZZZZZZZZZZZZZZZZZZ',
        at = '2026-12-01T00:00:00.000Z';
    final now = jsonDecode(access.files[list]!) as Map<String, dynamic>;
    for (final row in now['items'] as List) {
      if ((row as Map)['key'] == item().key) {
        row['resolution'] = {'id': res, 'created_at': at, 'source': 'test'};
      }
    }
    access.files = {
      ...access.files,
      list: jsonEncode(now),
      '90_system/item-resolutions/$res.json': jsonEncode({
        'schema_version': 1,
        'id': res,
        'project_id': 'context-hub',
        'item_key': item().key,
        'section': 'open',
        'text': item().text,
        'input_id': item().inputId,
        'action': 'resolve',
        'source': 'test',
        'created_at': at,
      }),
    };
    access.requests.clear();
    await c.reload();
    await settleRows(tester);
    final repo = c.repository!;
    expect(repo.doneItems.singleWhere((d) => d.id == res).question, isFalse);
    expect(
      repo.itemTimeline('context-hub', item()).map((e) => e.label),
      contains('完了にした'),
    );
    final entry = RecordBook.of(repo).entries
        .singleWhere((e) => e.done?.id == res);
    expect(recordKindName(entry), '片付けたこと');
    final finished = RegExp(r'片付けた$', multiLine: true);
    await openPage(tester, 'recent');
    await openRecordRow(tester, _seeds[2].text);
    expect(_shown(tester), contains(finished));
    expect(_shown(tester), isNot(contains('決まった')));
    await openItemPane(tester, 'context-hub', item());
    expect(_shown(tester), contains(finished));
    expect(_shown(tester), isNot(contains('決まった')));
    // もとのメモから見ても、決めることとは示さない。
    await openPage(tester, 'recent');
    await openRecordRow(tester, 'もとのメモ2');
    expect(_shown(tester), contains('やることの候補・片付けた'));
    expect(_shown(tester), isNot(contains('決まった')));
    await openDirect(tester, 'project:context-hub');
    await tapShown(tester, _at('resolved-items'));
    expect(_shown(tester), contains(RegExp(r'^完了$', multiLine: true)));
    expect(_shown(tester), isNot(contains('決まった')));
  });

  testWidgets('狭い画面でも押せる', (tester) async {
    final (_, access) = await startNext(
      tester,
      _seeds,
      size: phone,
      change: _doneFeature,
    );
    await openCandidates(tester);
    await tester.ensureVisible(_done(3));
    await press(tester, _done(3));
    expect(access.sent.single.meta['done'], true);
    expect(tester.takeException(), isNull);
  });
}

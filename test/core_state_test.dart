import 'dart:convert';
import 'dart:io';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/next_list.dart';
import 'package:context_hub_client/core/organize_skips.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/record_list.dart';
import 'package:context_hub_client/core/reflection.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/core/run_status.dart';
import 'package:context_hub_client/core/today_view.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/ui/look/row.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'actions_test.dart' show withRequest;
import 'areas_steps_retry_test.dart' show withFailed;
import 'capture_test.dart' show TempAccess, location;
import 'confirm_page_test.dart' show at;
import 'fixtures.dart';
import 'nav_helpers.dart';
import 'next_access.dart';
import 'next_vault.dart';
import 'record_vault.dart';
import 'work_records_test.dart' show protocol, projectId;

// 本体が一覧に足した、短い見出し・関係ありそうなメモ・現在地の下書き・動作状況・「自動読み取りから外す」の読み方と見せ方。

const _op = '11111111-2222-4333-8444-999999999999',
    _itemsPath = '90_system/now-items/$projectId.json',
    _nowPath = '10_projects/$projectId/NOW.md';

/// 動作状況の記録。時刻は[now]からさかのぼった時間で渡す。
String _run(
  DateTime now, {
  String status = 'ok',
  Duration ended = const Duration(minutes: 10),
  Duration started = const Duration(minutes: 12),
  Duration? ok = const Duration(minutes: 10),
  int streak = 0,
  List<Map<String, Object?>> failures = const [],
  Map<String, Object?>? watch,
}) {
  String back(Duration d) => now.subtract(d).toUtc().toIso8601String();
  return jsonEncode({
    'schema_version': 1,
    'core': {'version': '0.1.0', 'commit': 'a1b2c3d${'0' * 33}'},
    'cycle': {
      'status': status,
      'started_at': back(started),
      'finished_at': back(ended),
      'ok_at': ok == null ? null : back(ok),
      'failed_streak': streak,
      'failures': failures,
      'counts': null,
    },
    'watch': watch,
  });
}

/// 一覧を作った時刻を[listed]、動作状況を[run]にした、[now]に確かめたときの反映の様子。
Reflection _reflection(DateTime now, String? run, {required Duration listed}) {
  const index = '90_system/review/index.json';
  final files = nextVault(const [Seed('庭の柵を直す')]);
  return Reflection.of(
    HubRepository(
      nextSnapshot({
        ...files,
        index: jsonEncode({
          ...jsonDecode(files[index]!) as Map,
          'generated_at': now.subtract(listed).toUtc().toIso8601String(),
        }),
        runStatusPath: ?run,
      }),
    ),
    mine: (_) => true,
    checkedAt: now,
  );
}

OrganizeSkip _skip(
  int n,
  String input,
  String action,
  int hour, {
  int attempts = 2,
}) => OrganizeSkip(
  id: 'OSK-$n',
  inputId: input,
  skip: action == 'skip',
  attempts: attempts,
  decidedAt: DateTime.utc(2026, 12, 1, hour),
);

/// 本体の記録1件。
Map<String, String> _skipFile(String input, {String action = 'skip'}) {
  final id = 'OSK-${'1' * 26}';
  return {
    '90_system/organize-skips/$id.json': jsonEncode({
      'schema_version': 1,
      'id': id,
      'action': action,
      'input_id': input,
      'attempts': 2,
      'source': 'cli',
      'decided_at': '2026-12-01T00:00:00Z',
      'created_at': '2026-12-01T00:00:00Z',
    }),
  };
}

/// 項目一覧[path]に[change]をかける。
Map<String, String> _items(
  Map<String, String> files,
  void Function(Map<String, dynamic> list) change, {
  String path = _itemsPath,
}) {
  final list = jsonDecode(files[path]!) as Map<String, dynamic>;
  change(list);
  return {...files, path: jsonEncode(list)};
}

Map<String, String> _draft(
  Map<String, String> files,
  List<(String, String)> lines, {
  String at = '2026-12-01T00:00:00Z',
}) => _items(
  files,
  (list) => list['current_draft'] = {
    'created_at': at,
    'lines': [
      for (final (text, input) in lines)
        {
          'text': text,
          'input_ids': [input],
        },
    ],
  },
);

/// 反映を待っている、「自動読み取りから外す」とする（またはやめる）依頼。[n]は受付IDに使う1文字。
Map<String, String> _skipRequest(
  String n,
  String input,
  String action,
  int hour,
) => {
  'Input/REQ-${n * 32}.md': encodePacket({
    'schema_version': 1,
    'request_id': 'REQ-${n * 32}',
    'source': 'cli',
    'occurred_at': '2026-12-01T0$hour:00:00.000Z',
    'operation': 'organize-skip',
    'action': action,
    'input_id': input,
    'confirmed': true,
  }, ''),
};

void main() {
  group('本体の動作状況', () {
    final now = DateTime.utc(2026, 12, 28, 3);
    const hour = Duration(hours: 1), minutes = Duration(minutes: 10);

    test('最後の反映は、一覧と動作状況の新しいほうで数え、途中で止まった回は数えない', () {
      for (final (run, listed, since) in [
        (null, hour * 5, hour * 5),
        (_run(now), hour * 5, minutes),
        // 前の版へ戻した本体では、記録が古いまま残る。
        (
          _run(now, ended: hour * 40, started: hour * 41, ok: hour * 40),
          hour,
          hour,
        ),
        // 一部だけできなかった回は、反映はできている。
        (
          _run(
            now,
            status: 'failed',
            ok: hour * 30,
            streak: 3,
            failures: [
              {'part': 'synthesis', 'message': '時間切れ'},
            ],
          ),
          hour * 30,
          minutes,
        ),
        (
          _run(
            now,
            status: 'failed',
            ok: hour * 4,
            streak: 2,
            failures: [
              {'part': 'stopped', 'message': '設定を読めません'},
            ],
          ),
          hour * 5,
          hour * 4,
        ),
        ('{壊れている', hour * 5, hour * 5),
      ]) {
        expect(_reflection(now, run, listed: listed).since, since);
      }
    });

    test('止まったこと・続けて止められたこと・一部ができなかったことを見分ける', () {
      Reflection of(
        List<Map<String, Object?>> failures, {
        int streak = 1,
        Duration ended = const Duration(minutes: 10),
        Duration ok = const Duration(hours: 5),
        Duration listed = const Duration(hours: 5),
      }) => _reflection(
        now,
        _run(
          now,
          status: 'failed',
          ok: ok,
          streak: streak,
          ended: ended,
          started: ended + minutes,
          failures: failures,
        ),
        listed: listed,
      );
      final stopped = of([
        {'part': 'stopped', 'message': 'project.mdを読めません'},
      ]);
      expect(stopped.halt!.haltReason, 'project.mdを読めません');
      expect((stopped.trouble, stopped.stuck), (true, true));
      expect(stopped.label, '反映が停止中');
      // 終わる前に止められた回は、しばらく1回も終わっていないときだけ示す（続けて失敗した回数には、前の回の別の失敗も入る）。
      for (final (streak, last, halted) in [
        (1, hour * 9, false),
        (2, hour, false),
        (2, hour * 9, true),
      ]) {
        final cut = _reflection(
          now,
          _run(
            now,
            status: 'failed',
            streak: streak,
            started: minutes,
            ended: last,
            ok: hour * 30,
            failures: [
              {'part': 'interrupted'},
            ],
          ),
          listed: last,
        );
        expect(cut.halt != null, halted, reason: '$streak $last');
      }
      // AIが読めなかったメモは、1件ずつ別に知らせる。知らない部分は、まとめて示す。
      final partly = of([
        {'part': 'organize', 'count': 2},
        {'part': 'ask', 'count': 2},
        {'part': 'これから増える部分'},
      ]);
      expect(partly.halt, isNull);
      expect(partly.parts, ['AIに聞くへの答え2件', 'そのほかの処理']);
      expect(partly.trouble, isFalse);
      // 送ったものを続けて受け取れないときは、待っているものがあり、見張りも動いていないときだけ、止まっているとする。
      for (final (streak, waiting, running, halted) in [
        (3, true, false, true),
        (3, true, true, false),
        (3, false, false, false),
        (1, true, false, false),
      ]) {
        final state = Reflection.of(
          HubRepository(
            nextSnapshot({
              ...nextVault(const [Seed('庭の柵を直す')]),
              runStatusPath: _run(
                now,
                status: 'failed',
                streak: streak,
                failures: [
                  {'part': 'intake-blocked'},
                ],
                watch: {
                  'running': running,
                  'checked_at': now.toIso8601String(),
                  'answers': true,
                },
              ),
              if (waiting) ..._skipRequest('1', seedInput(0), 'skip', 1),
            }),
          ),
          mine: (_) => true,
          checkedAt: now,
        );
        expect(state.waiting, hasLength(waiting ? 1 : 0));
        expect(state.halt != null, halted, reason: '$streak $waiting $running');
        expect(state.parts, halted ? isEmpty : ['送ったものの受け取り']);
      }
      // それからMac miniが動いていないときは、遅れとして示す。一覧のほうがずっと新しいときは、記録を使わない。
      final old = of(
        [
          {'part': 'stopped'},
        ],
        ended: hour * 20,
        ok: hour * 30,
        listed: hour * 30,
      );
      expect((old.halt, old.late), (null, true));
      final reverted = of(
        [
          {'part': 'stopped'},
        ],
        ended: hour * 13,
        ok: hour * 30,
        listed: minutes,
      );
      expect((reverted.halt, reverted.flow), (null, '反映待ちなし'));
    });

    test('版は、取得元の変更の名前の頭を添えて示す', () {
      final run = RunStatus.decode(_run(now));
      expect(run.label, '0.1.0（a1b2c3d）');
      expect(const RunStatus(version: '0.1.0').label, '0.1.0');
    });

    testWidgets('止まっているときは、今日と左下で知らせ、理由と本体の版を確かめられる', (t) async {
      final now = DateTime.now();
      final (c, access) = await startNext(
        t,
        const [Seed('庭の柵を直す')],
        change: (files) => {
          ...files,
          runStatusPath: _run(
            now,
            status: 'failed',
            streak: 3,
            ok: null,
            failures: [
              {'part': 'stopped', 'message': '設定を読めません'},
            ],
          ),
        },
      );
      // サンプルでは遅れを数えないが、止まったことは記録のとおりに示す。
      expect(c.reflection.halt, isNotNull);
      await openPage(t, 'home');
      expect(find.textContaining('反映が途中で止まっています'), findsOneWidget);
      await press(t, find.byKey(const Key('today-late-open')));
      expect(
        find.textContaining('Mac miniは動いていますが、反映が途中で止まっています。'),
        findsOneWidget,
      );
      expect(find.text('理由: 設定を読めません'), findsOneWidget);
      await t.tapAt(const Offset(5, 5));
      await t.pumpAndSettle();
      c.openPage('settings');
      await t.pumpAndSettle();
      expect(find.textContaining('Mac miniの本体 0.1.0（a1b2c3d）'), findsOneWidget);
      expect(access.requests, isEmpty);
    });

    testWidgets('聞いたことに続けて答える本体では、まもなく届くと伝える', (t) async {
      final now = DateTime.now();
      Map<String, Object?> watch({
        bool running = true,
        bool answers = true,
        Duration ago = const Duration(minutes: 5),
      }) => {
        'running': running,
        'checked_at': now.subtract(ago).toUtc().toIso8601String(),
        'answers': answers,
      };
      final (c, access) = await startNext(t, const [Seed('庭の柵を直す')]);
      for (final (watch, soon) in [
        (watch(), true),
        (watch(running: false), false),
        (watch(answers: false), false),
        (watch(ago: const Duration(hours: 4)), false),
        (null, false),
      ]) {
        access.files = {
          ...access.files,
          runStatusPath: _run(now, watch: watch),
        };
        await c.reload();
        expect(c.answersSoon, soon);
      }
    });
  });

  group('自動読み取りから外す', () {
    test('同じメモでは最後の判断が効き、後からの「もう一度読んでもらう」と、読み終えたことで外れる', () {
      const a = 'IN-A', b = 'IN-B', c = 'IN-C', d = 'IN-D', e = 'IN-E';
      final state = organizeSkipState(
        [
          // 届いた順ではなく、判断した順に読む。
          _skip(1, a, 'unskip', 1),
          _skip(2, a, 'skip', 2),
          _skip(3, b, 'skip', 1),
          _skip(4, c, 'skip', 1),
          // 続けて外したときは、最も少ない試行回数で、まだ試していないかを決める。
          _skip(5, d, 'skip', 1),
          _skip(6, d, 'unskip', 2),
          _skip(7, d, 'unskip', 3, attempts: 3),
          _skip(8, e, 'unskip', 1),
        ],
        [
          OrganizeRetry(
            id: 'ORT-1',
            inputId: b,
            attempts: 2,
            decidedAt: DateTime.utc(2026, 12, 1, 2),
          ),
          OrganizeRetry(
            id: 'ORT-2',
            inputId: a,
            attempts: 2,
            decidedAt: DateTime.utc(2026, 12, 1, 1, 30),
          ),
        ],
        (id) => switch (id) {
          c => (status: 'organized', attempts: 1),
          d => (status: 'failed', attempts: 2),
          _ => null,
        },
      );
      expect(state.skipped, {a});
      expect(state.reopened, {d});
    });

    test('読めなかったメモの数には、自動でやり直すもの・読ませないとしたものを入れない', () {
      final files = fixtureFiles(),
          input = HubRepository(fixture(files))
              .projects[projectId]!
              .nowItems
              .first
              .inputId;
      HubRepository read(int attempts, [Map<String, String> more = const {}]) =>
          HubRepository(
            fixture({...withFailed(files, input, attempts: attempts), ...more}),
          );
      List<String> waiting(HubRepository repo) => [
        for (final r in repo.organizeFailures) r.sourceId,
      ];
      final once = read(1);
      expect(waiting(once), isEmpty);
      expect(once.organizeAutoRetryAt(input), isNotNull);
      final twice = read(2);
      expect(waiting(twice), [input]);
      expect(twice.organizeAutoRetryAt(input), isNull);
      // 自動でやり直さない本体では、1回目から知らせる。
      final features = jsonDecode(files[intakeFeaturesPath]!) as Map;
      expect(
        waiting(
          read(1, {
            intakeFeaturesPath: jsonEncode({
              ...features,
              'organize_auto_retry': {'enabled': false, 'after_hours': 3},
            }),
          }),
        ),
        [input],
      );
      final skipped = read(2, _skipFile(input));
      expect(skipped.warnings, isEmpty);
      expect(waiting(skipped), isEmpty);
      expect(skipped.organizeSkipped(input), isTrue);
      final back = read(2, _skipFile(input, action: 'unskip'));
      expect(waiting(back), isEmpty);
      expect(back.organizeSkipped(input), isFalse);
      expect(back.organizeAwaited(input), isTrue);
    });

    test('読ませない依頼と、やめる依頼を、本体が受け取る', () async {
      final access = TempAccess();
      await access.init();
      addTearDown(() => access.directory.delete(recursive: true));
      final service = CaptureService(access, location),
          input = HubRepository(fixture())
              .projects[projectId]!
              .nowItems
              .first
              .inputId,
          files = withFailed(fixtureFiles(), input, attempts: 2),
          start = File('${access.directory.path}/start.json')
            ..writeAsStringSync(jsonEncode(files));
      final saved = await service.saveOrganizeSkip(_op, input, skip: true);
      final pending = await withRequest(access, files, saved.requestId);
      expect(pending.warnings, isEmpty);
      expect(pending.organizeSkipRequestIdFor(input), saved.requestId);
      expect(pending.organizeSkipped(input), isTrue);
      final taken = await protocol(access, saved.requestId, start.path, 'skip'),
          after = HubRepository(fixture(taken));
      expect(after.warnings, isEmpty);
      expect(after.organizeSkipRequestIdFor(input), isNull);
      expect(after.organizeSkipped(input), isTrue);
      expect(
        after.intake.firstWhere((i) => i.id == saved.requestId).detail,
        startsWith('このメモは自動読み取りから外れています。'),
      );
      final next = File('${access.directory.path}/next.json')
            ..writeAsStringSync(jsonEncode(taken)),
          undo = await service.saveOrganizeSkip(
            '21111111-2222-4333-8444-999999999999',
            input,
            skip: false,
          ),
          back = HubRepository(
            fixture(await protocol(access, undo.requestId, next.path, 'back')),
          );
      expect(back.organizeSkipped(input), isFalse);
      expect(back.organizeAwaited(input), isTrue);
      IntakeStatus sent(HubRepository repo) =>
          repo.intake.firstWhere((i) => i.id == undo.requestId);
      expect(sent(back).detail, '次に動いたときに、AIが読みます。');
      // もう一度読んでも読めなかったときは、そう伝える。
      final again = HubRepository(
        fixture(
          withFailed(
            Map<String, String>.from(
              jsonDecode(
                File('${access.directory.path}/back.json').readAsStringSync(),
              ) as Map,
            ),
            input,
            attempts: 3,
          ),
        ),
      );
      expect(again.organizeFailures, hasLength(1));
      expect(sent(again).detail, contains('今度も読めませんでした'));
      // まだ1度も読んでいないメモも、印がなければ次に読まれるが、読ませないとすれば読まれない（検査の側で確かめる）。
      final unread = {...fixtureFiles()}
            ..remove('90_system/receipts/$input.json'),
          fresh = File('${access.directory.path}/fresh.json')
            ..writeAsStringSync(jsonEncode(unread)),
          first = await service.saveOrganizeSkip(
            '31111111-2222-4333-8444-999999999999',
            input,
            skip: true,
          );
      expect(
        HubRepository(
          fixture(await protocol(access, first.requestId, fresh.path, 'first')),
        ).organizeSkipped(input),
        isTrue,
      );
    });

    test('別の端末から古い依頼が遅れて届いても、新しい判断を優先する', () {
      const seeds = [Seed('庭の柵を直す', kind: SeedKind.summary)];
      final input = seedInput(0);
      for (final skip in [true, false]) {
        final recorded = _skipFile(input, action: skip ? 'skip' : 'unskip');
        final repo = HubRepository(
          nextSnapshot({
            ...withFailed(nextVault(seeds), input, attempts: 2),
            for (final e in recorded.entries)
              e.key: e.value.replaceAll('T00:', 'T02:'),
            ..._skipRequest('1', input, skip ? 'unskip' : 'skip', 1),
          }),
        );
        expect(repo.organizeSkipped(input), skip);
        expect(repo.organizeSkipRequestIdFor(input), isNull);
        expect(repo.intake.single.state, 'waiting');
      }
    });

    test('整理をやり直した記録より前に出した除外依頼は、届くのが遅れても効かない', () {
      const seeds = [Seed('庭の柵を直す', kind: SeedKind.summary)];
      final input = seedInput(0), retry = 'ORT-${'1' * 26}';
      final repo = HubRepository(
        nextSnapshot({
          ...withFailed(nextVault(seeds), input, attempts: 2),
          ..._skipRequest('1', input, 'skip', 1),
          '90_system/organize-retries/$retry.json': jsonEncode({
            'schema_version': 1,
            'id': retry,
            'input_id': input,
            'attempts': 2,
            'created_at': '2026-12-01T02:00:00Z',
          }),
        }),
      );
      expect(repo.organizeSkipped(input), isFalse);
      expect(repo.organizeAwaited(input), isTrue);
    });

    test('読み終えたメモには効かず、反対の依頼が2つあれば後のほうが効く', () {
      const seeds = [Seed('庭の柵を直す', kind: SeedKind.summary)];
      final input = seedInput(0), read = nextVault(seeds);
      final late = HubRepository(
        nextSnapshot({...read, ..._skipRequest('1', input, 'skip', 1)}),
      );
      expect(late.organizeSkipped(input), isFalse);
      expect(late.intake.single.detail, startsWith('AIが、先に読み終えました。'));
      // 受付IDの順と、決めた順は関係がない。
      for (final (one, two) in [(1, 2), (2, 1)]) {
        final repo = HubRepository(
          nextSnapshot({
            ...withFailed(read, input, attempts: 2),
            ..._skipRequest('1', input, 'skip', one),
            ..._skipRequest('2', input, 'unskip', two),
          }),
        );
        expect(repo.organizeSkipped(input), one > two);
      }
    });

    test('編集する前の文をAIが読み終えているメモでは選べない。編集した後は、そう伝える', () {
      HubRepository repo({required bool failed, bool skipped = false}) =>
          HubRepository(
            nextSnapshot({
              ...withMemoList(nextVault(const [Seed('庭の柵を直す')]), [
                Memo(
                  91,
                  '駅前の会場を見に行く',
                  at: '2026-11-20T00:00:00.000Z',
                  failed: failed,
                  reference: !failed,
                ),
                const Memo(
                  92,
                  '駅前の会場を、次の週に見に行く',
                  at: '2026-11-21T00:00:00.000Z',
                  edits: 91,
                  failed: true,
                ),
              ]),
              if (skipped) ..._skipFile(const Memo(92, '', at: '').id),
            }),
          );
      final edited = const Memo(92, '', at: '').id;
      expect(repo(failed: true).organizeSkippable(edited), isTrue);
      final before = repo(failed: false);
      expect(before.organizeSkippable(edited), isFalse);
      expect(before.organizeSkippable(edited, skip: false), isTrue);
    });

    test('AIに渡す文章では、待っているメモではなく、関連するメモの側に並べる', () {
      final files = fixtureFiles(),
          input = HubRepository(fixture(files))
              .projects[projectId]!
              .nowItems
              .first
              .inputId;
      String part(Map<String, String> files) =>
          HubRepository(fixture(files))
              .context(projectId)
              .split('## 関連メモ')
              .last;
      final failed = withFailed(files, input, attempts: 2);
      expect(part(failed), isNot(contains('読まないメモ')));
      expect(part({...failed, ..._skipFile(input)}), contains('読まないメモ'));
    });

    testWidgets('送った後に読み直すと、断る', (t) async {
      const seeds = [Seed('庭の柵を直す', kind: SeedKind.summary)];
      final input = seedInput(0);
      final (c, access) = await startNext(t, seeds);
      Future<void> refused(bool skip, String words) => expectLater(
        c.requestOrganizeSkip(input, skip: skip),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains(words),
          ),
        ),
      );
      await refused(true, 'もう読み終えている');
      access.files = withFailed(access.files, input, attempts: 2);
      await refused(false, '自動読み取りから外れていません');
      await c.requestOrganizeSkip(input, skip: true);
      await refused(true, '反映待ち');
      access
        ..requests.clear()
        ..files = {...access.files, ..._skipFile(input)};
      await refused(true, 'すでに自動読み取りから外');
    });

    testWidgets('記録で自動読み取りから外す前に、ほかのAI機能では引き続き使うと伝える', (t) async {
      const seeds = [Seed('庭の柵を直す', kind: SeedKind.summary)];
      final input = seedInput(0);
      await startNext(
        t,
        seeds,
        change: (files) => withFailed(files, input, attempts: 2),
      );
      await openPage(t, 'recent');
      await openRecordRow(t, '庭の柵を直す');
      expect(at('organize-skip'), findsOneWidget);
      expect(find.textContaining('「AIに聞く」や「今週の気づき」'), findsOneWidget);
    });

    testWidgets('確認のカードから送り、記録から戻せる', (t) async {
      const seeds = [Seed('庭の柵を直す', kind: SeedKind.summary)];
      final input = seedInput(0);
      final (c, access) = await startNext(
        t,
        seeds,
        change: (files) => withFailed(files, input, attempts: 2),
      );
      await openPage(t, 'review');
      expect(find.text('自動読み取りから外す'), findsOneWidget);
      expect(find.textContaining('「AIに聞く」や「今週の気づき」'), findsOneWidget);
      await press(t, at('confirm-skip'));
      await settleRows(t);
      expect(
        access.sent.single.meta,
        containsPair('operation', 'organize-skip'),
      );
      expect(access.sent.single.meta, containsPair('action', 'skip'));
      expect(access.sent.single.meta, containsPair('input_id', input));
      expect(c.repository!.organizeFailures, isEmpty);
      // 反映されると、記録から戻せる。
      access
        ..requests.clear()
        ..files = {...access.files, ..._skipFile(input)};
      await c.reload();
      await t.pumpAndSettle();
      await openPage(t, 'recent');
      await openRecordRow(t, '庭の柵を直す');
      expect(at('organize-skip-panel'), findsOneWidget);
      expect(at('organize-retry-panel'), findsNothing);
      await press(t, at('organize-unskip'));
      expect(access.sent.single.meta, containsPair('action', 'unskip'));
    });
  });

  group('短い見出し', () {
    const long = '来月の文化祭で配る案内の紙を、去年の版を見ながら作り直して印刷所に送る',
        other = '駅前の会場を借りられる日を、電話で聞いてから候補の日を3つに絞っておく';
    const seeds = [
      Seed(long, marks: {'title': '文化祭の案内を作り直す'}),
      Seed(other, kind: SeedKind.proposal, day: 2),
    ];
    Map<String, String> titled(Map<String, String> files) => _items(
      files,
      (list) => (list['proposals'] as List).single['title'] = '会場の候補の日を絞る',
    );

    testWidgets('一覧には見出しを、行を押した先にはもとの文を出す', (t) async {
      final (c, _) = await startNext(t, seeds, change: titled);
      Finder row(String text) =>
          find.byWidgetPredicate((w) => w is HubRow && w.text == text);
      expect(row('文化祭の案内を作り直す'), findsOneWidget);
      expect(row(long), findsNothing);
      await openNextRow(t, seedTag(seeds, 0));
      expect(find.text(long), findsWidgets);
      // 候補も同じ。
      final list = nextListOf(c.repository!, now: DateTime.now());
      expect(list.candidates.single.line, '会場の候補の日を絞る');
      expect(list.candidates.single.shown, other);
      // 探すときは、見出しでももとの文でも見つかる。
      for (final words in ['案内を作り直す', '印刷所']) {
        final now = RecordBook.of(c.repository!).now(words, at: DateTime.now());
        expect(now!.next.single.shown, long, reason: words);
      }
    });

    test('形の違う見出しは使わない', () {
      for (final bad in [null, 3, '', ' ', 'あ' * 61, '一\n二']) {
        expect(itemTitleOf(bad), isNull);
      }
      expect(itemTitleOf(' 会場を**決める** '), '会場を決める');
    });
  });

  group('関係ありそうなメモ', () {
    const seeds = [
      Seed(
        '会場を決める',
        marks: {
          'related': [
            {
              'input_id': 'IN-01KB0000000000000000000001',
              'quote': '駅前は夜まで使えるらしい',
            },
            // 原文の届いていないメモは出さない。
            {'input_id': 'IN-01KB0000000000000000009999', 'quote': '届いていない'},
          ],
        },
      ),
      Seed('駅前は夜まで使えるらしい', kind: SeedKind.reading, day: 2),
    ];

    testWidgets('項目の中身に、AIの推測として出し、関係ないと答えられる', (t) async {
      final (c, access) = await startNext(t, seeds);
      await openNextRow(t, seedTag(seeds, 0));
      expect(at('detail-related'), findsOneWidget);
      expect(find.textContaining('駅前は夜まで使えるらしい'), findsWidgets);
      expect(find.textContaining('届いていない'), findsNothing);
      await press(t, at('unrelated-${seedInput(1)}'));
      await settleRows(t);
      expect(access.sent.single.meta, {
        ...access.sent.single.meta,
        'operation': 'item-hint-dismiss',
        'project_id': 'context-hub',
        'item_key': seedKey(seeds, 0),
        'input_id': seedInput(1),
      });
      expect(at('detail-related'), findsNothing);
      // 片付ける依頼を送った項目では、答えられない（送っても断られる）。
      access.requests.clear();
      await c.reload();
      await t.pumpAndSettle();
      expect(at('unrelated-${seedInput(1)}'), findsOneWidget);
      await press(t, at('pane-done'));
      await settleRows(t);
      await openNextRow(t, seedTag(seeds, 0));
      expect(at('detail-related'), findsOneWidget);
      expect(at('unrelated-${seedInput(1)}'), findsNothing);
      access.requests.clear();
      await c.reload();
      await c.requestHintDismiss(
        'context-hub',
        seedKey(seeds, 0),
        seedInput(1),
      );
      expect(c.repository!.intake.first.title, '「関係ありそうなメモ」に「関係ない」: 会場を決める');
    });

    test('「関係ない」を本体が受け取り、後からでも「片付いたかも」と見分ける', () async {
      final access = TempAccess();
      await access.init();
      addTearDown(() => access.directory.delete(recursive: true));
      final sample = fixtureFiles(),
          before = HubRepository(fixture()).projects[projectId]!,
          row = before.nowItems.first,
          memo = before.nowItems
              .firstWhere((i) => i.inputId != row.inputId)
              .inputId,
          listed = (jsonDecode(sample[_itemsPath]!) as Map)['items'] as List,
          raw = listed.firstWhere((i) => (i as Map)['key'] == row.key) as Map,
          files = {
            ..._items(
              sample,
              (list) =>
                  (list['items'] as List).firstWhere(
                    (i) => (i as Map)['key'] == row.key,
                  )['related'] = [
                    {'input_id': memo, 'quote': '手がかり'},
                  ],
            ),
            '90_system/item-relations.json': jsonEncode({
              'schema_version': 1,
              'relations': [
                {
                  'memo_id': memo,
                  'read_id': memo,
                  'project_id': projectId,
                  'item_key': row.key,
                  'section': raw['section'],
                  'input_id': row.inputId,
                  'text': raw['text'],
                  'quote': '手がかり',
                  'created_at': '2026-10-20T00:00:00Z',
                },
              ],
            }),
          },
          start = File('${access.directory.path}/start.json')
            ..writeAsStringSync(jsonEncode(files));
      NowItemRef read(Map<String, String> files) =>
          HubRepository(fixture(files)).projects[projectId]!.nowItems
              .firstWhere((i) => i.key == row.key);
      expect(read(files).related.single.inputId, memo);
      final saved = await CaptureService(
            access,
            location,
          ).saveHintDismiss(_op, projectId, read(files), memo),
          taken = await protocol(
            access,
            saved.requestId,
            start.path,
            'related',
          );
      expect(read(taken).related, isEmpty);
      final sent = HubRepository(fixture(taken)).intake
          .firstWhere((i) => i.id == saved.requestId);
      expect(sent.title, startsWith('「関係ありそうなメモ」に「関係ない」: '));
    });
  });

  group('現在地の下書き', () {
    const seeds = [
      Seed('会場を決める'),
      Seed('原稿が半分まで進んだ', kind: SeedKind.reading, day: 2),
    ];
    Map<String, String> drafted(Map<String, String> files) => _draft(files, [
      ('原稿は半分まで進んでいる', seedInput(1)),
      ('会場はまだ決まっていない', seedInput(0)),
    ]);

    testWidgets('自分で書いた文がなければ、AIのまとめとして出し、自分の現在地にできる', (t) async {
      final (c, access) = await startNext(t, seeds, change: drafted);
      await openDirect(t, 'project:$projectId');
      expect(find.textContaining('AIのまとめ・'), findsWidgets);
      final rows = find.byWidgetPredicate(
        (w) => w is HubRow && w.text == '原稿は半分まで進んでいる',
      );
      expect(rows, findsOneWidget);
      // 「今日」の続きからにも、同じ文を添える。
      expect(
        continueRowOf(
          c.repository!,
          c.repository!.projects[projectId]!,
          now: DateTime.now(),
        ).text,
        '原稿は半分まで進んでいる',
      );
      await press(t, at('current-draft-use'));
      expect(
        t.widget<TextField>(at('project-current-text')).controller!.text,
        '原稿は半分まで進んでいる\n会場はまだ決まっていない',
      );
      await press(t, at('project-current-submit'));
      expect(access.sent.single.meta, containsPair('base', null));
      expect(access.sent.single.body.trim(), '原稿は半分まで進んでいる\n会場はまだ決まっていない');
      expect(at('current-draft-answers'), findsNothing);
    });

    testWidgets('使わないと答えると、書いていなくても下げる依頼を送る', (t) async {
      final (_, access) = await startNext(t, seeds, change: drafted);
      await openDirect(t, 'project:$projectId');
      await press(t, at('current-draft-drop'));
      await settleRows(t);
      expect(
        access.sent.single.meta,
        containsPair('operation', 'project-current'),
      );
      expect(access.sent.single.body.trim(), isEmpty);
      expect(find.textContaining('AIのまとめを下げる依頼は、'), findsOneWidget);
      expect(at('current-draft-answers'), findsNothing);
    });

    testWidgets('自分の現在地があれば残し、今のままでよいと答えると、同じ文を送る', (t) async {
      final today = DateTime.now().toUtc().toIso8601String();
      final (_, access) = await startNext(
        t,
        seeds,
        change: (files) => _items(
          drafted(files),
          (list) => list['current'] = {
            'id': 'PCU-${'1' * 26}',
            'lines': ['会場の返事を待っている'],
            'written_at': today,
          },
        ),
      );
      await openDirect(t, 'project:$projectId');
      expect(at('own-current'), findsOneWidget);
      expect(at('current-draft-note'), findsOneWidget);
      expect(find.text('この案で書き直す'), findsOneWidget);
      await press(t, at('current-draft-drop'));
      await settleRows(t);
      expect(access.sent.single.meta, containsPair('base', 'PCU-${'1' * 26}'));
      expect(access.sent.single.body.trim(), '会場の返事を待っている');
    });

    test('下書きを下げる依頼と、今の文をそのまま残す依頼を、本体が受け取る', () async {
      final access = TempAccess();
      await access.init();
      addTearDown(() => access.directory.delete(recursive: true));
      final service = CaptureService(access, location),
          input = HubRepository(fixture())
              .projects[projectId]!
              .nowItems
              .first
              .inputId;
      var files = fixtureFiles(), count = 0;
      Future<(HubRepository, CaptureResult)> take(
        Future<CaptureResult> Function(String operation) send,
      ) async {
        final n = ++count,
            saved = await send('${'$n' * 8}-2222-4333-8444-999999999999'),
            start = File('${access.directory.path}/start-$n.json')
              ..writeAsStringSync(jsonEncode(files));
        files = await protocol(access, saved.requestId, start.path, 'out-$n');
        final repo = HubRepository(fixture(files));
        expect(repo.warnings, isEmpty);
        return (repo, saved);
      }

      // 本体がメモから作った下書き。一覧に載せるかは、本体が決める。
      void write() => files = {
        ...files,
        '90_system/current-drafts.json': jsonEncode({
          'schema_version': 1,
          'attempt': {
            'at': DateTime.now().toUtc().toIso8601String(),
            'status': 'done',
          },
          'drafts': [
            {
              'project_id': projectId,
              'created_at': DateTime.now().toUtc().toIso8601String(),
              'until': '2099-01-01T00:00:00Z',
              'basis': 'a' * 64,
              'lines': [
                {
                  'text': '検証が進んでいる',
                  'sources': [
                    {'input_id': input, 'latest_id': input},
                  ],
                },
              ],
            },
          ],
        }),
      };
      HubProject project(HubRepository repo) => repo.projects[projectId]!;
      write();
      final (drafted, _) = await take(
        (o) => service.saveAction(o, projectId, '別のやること'),
      );
      expect(project(drafted).currentDraft!.texts, ['検証が進んでいる']);
      final (dropped, sent) = await take(
        (o) => service.saveProjectCurrent(o, projectId, null, const []),
      );
      expect(project(dropped).currentDraft, isNull);
      expect(dropped.pendingCurrentOf(projectId), isNull);
      expect(
        dropped.intake.firstWhere((i) => i.id == sent.requestId).title,
        startsWith('AIのまとめを下げる依頼: '),
      );
      // 自分で書いた文があるときに同じ文を送ると、その文は残り、下書きだけが下がる。
      final (own, _) = await take(
        (o) => service.saveProjectCurrent(o, projectId, null, ['自分で書いた文']),
      );
      write();
      final (both, _) = await take(
        (o) => service.saveAction(o, projectId, 'もう1つのやること'),
      );
      expect(project(both).currentDraft, isNotNull);
      expect(project(both).ownCurrent!.lines, ['自分で書いた文']);
      final (kept, _) = await take(
        (o) => service.saveProjectCurrent(
          o,
          projectId,
          project(own).ownCurrent!.id,
          ['自分で書いた文'],
        ),
      );
      expect(project(kept).currentDraft, isNull);
      expect(project(kept).ownCurrent!.lines, ['自分で書いた文']);
    });

    testWidgets('取り消した後に案から書き直しても、同じ行を重ねない', (t) async {
      final (_, access) = await startNext(t, seeds, change: drafted);
      await openDirect(t, 'project:$projectId');
      List<String> written() => t
          .widget<TextField>(at('project-current-text'))
          .controller!
          .text
          .split('\n');
      await press(t, at('current-draft-use'));
      await press(t, at('project-current-submit'));
      Future<void> undo() async {
        await press(
          t,
          find.descendant(
            of: at('project-current-requested'),
            matching: find.text('取り消す'),
          ),
        );
        await settleRows(t);
        expect(access.requests, isEmpty);
      }

      await undo();
      await press(t, at('current-draft-use'));
      expect(written(), ['原稿は半分まで進んでいる', '会場はまだ決まっていない']);
    });

    testWidgets('今のままでよいを取り消しても、書いていない文を書きかけにしない', (t) async {
      await startNext(
        t,
        seeds,
        change: (files) => _items(
          drafted(files),
          (list) => list['current'] = {
            'id': 'PCU-${'1' * 26}',
            'lines': ['会場の返事を待っている', '原稿を書き始めた'],
            'written_at': '2026-11-30T00:00:00Z',
          },
        ),
      );
      await openDirect(t, 'project:$projectId');
      await press(t, at('current-draft-drop'));
      await settleRows(t);
      await press(
        t,
        find.descendant(
          of: at('project-current-requested'),
          matching: find.text('取り消す'),
        ),
      );
      await settleRows(t);
      await press(t, at('current-draft-use'));
      expect(
        t.widget<TextField>(at('project-current-text')).controller!.text,
        '原稿は半分まで進んでいる\n会場はまだ決まっていない',
      );
    });

    testWidgets('見ていた案が新しい案に替わっていたら、下げずに知らせる', (t) async {
      final (c, access) = await startNext(t, seeds, change: drafted);
      await openDirect(t, 'project:$projectId');
      access.files = _draft(access.files, [
        ('会場を3つに絞った', seedInput(0)),
      ], at: '2026-12-02T00:00:00Z');
      await press(t, at('current-draft-drop'));
      await settleRows(t);
      expect(access.requests, isEmpty);
      expect(noticeText(t), contains('AIのまとめが新しくなっています'));
      expect(c.repository!.projects[projectId]!.currentDraft!.texts, [
        '会場を3つに絞った',
      ]);
    });

    test('形の違う下書きだけを捨て、項目の操作は止めない', () {
      final repo = HubRepository(
            fixture(
              _items(
                fixtureFiles(),
                (list) => list['current_draft'] = {'lines': []},
              ),
            ),
          ),
          project = repo.projects[projectId]!;
      expect(project.currentDraft, isNull);
      expect(project.nowItems, isNotEmpty);
      expect(repo.warnings, isNotEmpty);
    });
  });

  test('項目を片付けた・現在地を書いた日時も、動いた日に数える', () {
    final files = fixtureFiles(), now = files[_nowPath]!;
    DateTime? moved(String extra) => HubRepository(
      fixture({
        ...files,
        _nowPath: now.replaceFirst('generated_at:', '${extra}generated_at:'),
      }),
    ).projects[projectId]!.lastActivityAt;
    final before = moved('')!;
    expect(
      moved('last_moved_at: 2030-01-02T03:04:05Z\nlast_moved_by: done\n'),
      DateTime.utc(2030, 1, 2, 3, 4, 5),
    );
    expect(moved('last_moved_at: 2000-01-02T03:04:05Z\n'), before);
  });

  test('「やらない」にした候補が載りきらないときは、残りの件数も分かる', () {
    final repo = HubRepository(
      fixture(
        _items(fixtureFiles(), (list) {
          list['declined'] = [
            for (var i = 0; i < 100; i++)
              {
                'id': 'CDC-$i',
                'key': i.toRadixString(16).padLeft(64, '0'),
                'section': 'proposal',
                'text': '候補$i',
                'input_id': 'IN-01KB0000000000000000000001',
                'at': '2026-12-01T00:00:00Z',
              },
          ];
          list['declined_total'] = 112;
        }),
      ),
    );
    expect(repo.declinedCut(projectId), isTrue);
    expect(repo.droppedHidden, 12);
  });
}

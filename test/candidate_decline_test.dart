import 'dart:convert';
import 'dart:io';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/next_list.dart';
import 'package:context_hub_client/core/parser.dart' show parseMarkdown;
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/storage/vault_access.dart'
    show VaultLocation;
import 'package:context_hub_client/ui/look/phrase_text.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'capture_test.dart' show TempAccess, location;
import 'confirm_page_test.dart' show phone;
import 'fixtures.dart';
import 'item_options_test.dart' show open, refused;
import 'nav_helpers.dart';
import 'next_access.dart';
import 'next_vault.dart';

import 'package:context_hub_client/ui/hub/hub_view.dart';

import 'unassigned_proposals_test.dart' show inboxFiles;
import 'work_records_test.dart' show protocol;

/// AIの候補を「やらない」と断る・断った候補を元に戻す（本体の`candidate-decline`）。
///
/// 1件ずつの「やらない」の、行の動き（消える・12秒は取り消せる）は`next_page_test.dart`が確かめる。

/// 見本の行。断れるのは、確かめていない読み取り（2・5）・「提案」（3）・プロジェクト未定のメモの行（4）。
const _seeds = [
  Seed('自分で足したこと'),
  Seed('庭の柵を直す', kind: SeedKind.summary, day: 2),
  Seed('壁の色を選ぶ', kind: SeedKind.unverified, day: 3),
  Seed('網戸を張り替える', kind: SeedKind.proposal, day: 4),
  Seed('保険の書類を送る', kind: SeedKind.summary, project: unassignedScope),
  Seed('物置の鍵を探す', kind: SeedKind.unverified, day: 6),
];

CandidateTarget _target(int index, [List<Seed> seeds = _seeds]) =>
    (scope: seeds[index].project, key: seedKey(seeds, index));

Finder at(String key) => find.byKey(Key(key));

Finder _drop(int index) => at('candidate-drop-${seedTag(_seeds, index)}');

Finder _back(int index) => at('candidate-back-${seedTag(_seeds, index)}');

/// 「やらない」にした候補の欄の見出し（一覧の頭の入口にも、同じ文字が出る）。
Finder _droppedTitle(String count) => find.descendant(
  of: at('candidate-dropped'),
  matching: find.byWidgetPredicate(
    (w) => w is PhraseText && w.data == '「やらない」にした候補 $count',
  ),
);

/// 「今回の答え」に残った言葉。
Finder _answered(String said) =>
    find.byWidgetPredicate((w) => w is PhraseText && w.data == said);

/// 断った・戻した記録のID。時刻は2026年12月4日ごろで、見本の一覧（11月30日）より後。
String _recordId(int n) => 'CDC-01M9${'$n'.padLeft(22, '0')}';

/// 本体の代わりに、断る・戻す依頼を受け取って、受領記録と項目一覧を書く。NOW.mdとメモの一覧は、まだ届いていないままにする。
class _Mini {
  _Mini(this.access);
  final SeedAccess access;

  /// 断った行の、元の姿（戻すときに、同じ欄へ同じ中身で戻す）。
  final _rows = <String, (String part, Object? row)>{};
  var _count = 0;

  String _list(String scope) => '90_system/now-items/$scope.json';

  /// 依頼[request]（渡さなければ、最後に送ったもの）を受け取る。[skipped]は、当てはまらずに飛ばした候補。[reflected]でなければ、
  /// 一覧はまだ作り直していない。
  String take({
    String? request,
    Set<CandidateTarget> skipped = const {},
    bool reflected = true,
  }) {
    final id = request ?? access.requests.keys.last,
        m = parseMarkdown(access.requests[id]!).meta,
        all = [
          for (final t in m['candidates'] as List)
            (
              scope: (t as Map)['project_id'] as String,
              key: t['item_key'] as String,
            ),
        ];
    Map<String, Object?> json(CandidateTarget t) => {
      'project_id': t.scope,
      'item_key': t.key,
    };
    access.accept(
      id,
      result: {
        'action': m['action'],
        'declineId': _recordId(++_count),
        'candidates': [
          for (final t in all)
            if (!skipped.contains(t)) json(t),
        ],
        'skipped': [
          for (final t in skipped) {...json(t), 'cause': 'closed'},
        ],
      },
    );
    if (reflected) {
      reflect([
        for (final t in all)
          if (!skipped.contains(t)) t,
      ], restore: m['action'] == 'restore');
    }
    return id;
  }

  /// 断った・戻した候補[targets]の置き場の、項目一覧を作り直す。
  void reflect(List<CandidateTarget> targets, {bool restore = false}) {
    for (final t in targets) {
      final list =
          jsonDecode(access.files[_list(t.scope)]!) as Map<String, dynamic>;
      list['generated_at'] = '2026-12-05T00:00:0$_count.000Z';
      final declined = [...?list['declined'] as List?];
      if (restore) {
        final (part, row) = _rows[t.key]!;
        declined.removeWhere((d) => (d as Map)['key'] == t.key);
        list[part] = [...?list[part] as List?, row];
      } else {
        for (final part in ['proposals', 'items']) {
          for (final row in [...?list[part] as List?]) {
            if ((row as Map)['key'] != t.key) continue;
            (list[part] as List).remove(row);
            _rows[t.key] = (part, row);
            declined.insert(0, {
              'key': t.key,
              'section': part == 'proposals' ? 'proposal' : row['section'],
              'text': row['text'],
              'input_id': row['input_id'],
              'id': _recordId(_count),
              'at': '2026-12-04T00:00:0$_count.000Z',
            });
          }
        }
      }
      list['declined'] = declined;
      access.files = {...access.files, _list(t.scope): jsonEncode(list)};
    }
  }
}

/// 見本の[index]件目を「先に済ませること」に選んだ印。
Map<String, Object?> _waitsFor(int index) => {
  'after': {
    'id': 'BLK-${'1' * 26}',
    'items': [
      {
        'project_id': _seeds[index].project,
        'item_key': seedKey(_seeds, index),
        'section': 'open',
        'text': _seeds[index].text,
        'input_id': seedInput(index),
      },
    ],
  },
};

/// 1回に2件までまとめて断れる本体の、続けて送る途中で失敗する保存先。[failing]件目は依頼を用意できず（端末に書けない）、
/// [lost]件目は保存できたか確かめられない。
class _FlakyAccess extends SeedAccess {
  _FlakyAccess({this.failing, this.lost})
    : super({
        ...nextVault(_seeds),
        intakeFeaturesPath: jsonEncode({
          ...jsonDecode(nextVault(_seeds)[intakeFeaturesPath]!) as Map,
          'candidate_declines': {'max': 2},
        }),
      });
  final int? failing, lost;
  int _prepared = 0, _written = 0;

  @override
  Future<void> writeState(
    String name,
    String raw, {
    bool exclusive = false,
  }) async {
    // 操作の記録を新しく作る書き込み（排他）だけを数える。
    if (exclusive && name != 'settings.json' && ++_prepared == failing) {
      throw StateError('端末に書き込めません');
    }
    await super.writeState(name, raw, exclusive: exclusive);
  }

  @override
  Future<void> writeRequest(VaultLocation l, String id, String raw) async {
    if (++_written == lost) throw StateError('応答なし');
    await super.writeRequest(l, id, raw);
  }
}

/// 「やることの候補」の画面を開いたアプリ。
Future<(HubController, SeedAccess, _Mini)> _start(
  WidgetTester tester, {
  List<Seed> seeds = _seeds,
  Size size = const Size(1280, 1600),
  Map<String, String> Function(Map<String, String> files)? change,
  SeedAccess? using,
}) async {
  final (c, access) = await startNext(
    tester,
    seeds,
    size: size,
    change: change,
    using: using,
  );
  await openCandidates(tester);
  return (c, access, _Mini(access));
}

/// Vaultを読み直して、画面が落ち着くまで待つ。
Future<void> _reload(WidgetTester tester, HubController c) async {
  await c.reload();
  await settleRows(tester);
}

void main() {
  final mac = TargetPlatformVariant.only(TargetPlatform.macOS),
      undo = find.widgetWithText(SnackBarAction, '取り消す');

  group('読み取りと依頼', () {
    test('「提案」の行のキーと断った候補を読み、形の合わないものは飛ばす。対応前の本体では断れない', () {
      final files = nextVault(_seeds),
          path = '90_system/now-items/context-hub.json',
          list = jsonDecode(files[path]!) as Map<String, dynamic>;
      Map<String, Object?> row(int n, String section, {bool gone = false}) => {
        'key': '$n' * 64,
        'section': section,
        'text': '断ったもの**$n**',
        'input_id': seedInput(n),
        'id': _recordId(n),
        'at': '2026-12-0${n}T00:00:00.000Z',
        if (gone) 'gone': true,
      };
      list['proposals'] = [
        ...list['proposals'] as List,
        {'key': 'x', 'text': '形の合わないキー', 'input_id': seedInput(1)},
      ];
      list['declined'] = [
        row(3, 'open'),
        row(2, 'proposal', gone: true),
        {...row(1, 'open'), 'section': 'current'},
        '形の合わない行',
      ];
      final repo = HubRepository(
            nextSnapshot({...files, path: jsonEncode(list)}),
          ),
          project = repo.projects['context-hub']!,
          entry = project.sections['proposals']!.single;
      expect(repo.warnings, isEmpty);
      expect(repo.intakeFeatures.candidateDeclines, isTrue);
      expect(repo.intakeFeatures.candidateDeclinesMax, 100);
      expect(repo.proposalKey(project, entry), seedKey(_seeds, 3));
      expect(
        [for (final d in project.declined) (d.shown, d.gone)],
        [('断ったもの3', false), ('断ったもの2', true)],
      );
      // 戻しても行の現れない候補は、「やらない」にした候補に並べない。
      expect(repo.droppedCandidates.map((d) => d.shown), ['断ったもの3']);

      final old = HubRepository(nextSnapshot(withoutDeclines(files)));
      expect(old.warnings, isEmpty);
      expect(old.intakeFeatures.candidateDeclines, isFalse);
      expect(
        old.proposalKey(
          old.projects['context-hub']!,
          old.projects['context-hub']!.sections['proposals']!.single,
        ),
        isNull,
      );
    });

    test('Dartの断る・戻す依頼を本体が受け付け、候補が一覧から消えて、戻すと元の欄へ戻る', () async {
      final access = TempAccess();
      await access.init();
      try {
        final service = CaptureService(access, location);
        for (final (name, n, files, pick) in [
          (
            'inbox',
            1,
            inboxFiles(),
            // 「提案」とプロジェクト未定のメモの行を、まとめて断る。
            (HubRepository repo) => <CandidateTarget>[
              (
                scope: 'garden',
                key: repo.projects['garden']!.proposals.first.key,
              ),
              (scope: unassignedScope, key: repo.unassignedItems.first.key),
              (scope: unassignedScope, key: repo.unassignedItems[1].key),
            ],
          ),
          (
            'open',
            2,
            fixtureFiles(),
            // 確かめていない読み取り。
            (HubRepository repo) => <CandidateTarget>[
              (
                scope: 'context-hub',
                key: repo.projects['context-hub']!.nowItems[1].key,
              ),
            ],
          ),
        ]) {
          final before = HubRepository(VaultSnapshot(files)),
              targets = pick(before);
          bool listed(HubRepository repo, CandidateTarget t) =>
              (repo.projects[t.scope]?.proposals.any((p) => p.key == t.key) ??
                  false) ||
              repo.itemsOf(t.scope)!.any((i) => i.key == t.key);
          expect(targets.every((t) => listed(before, t)), isTrue);
          final max = before.intakeFeatures.candidateDeclinesMax!;
          final saved = await service.saveCandidateDecline(
            '5111111$n-2222-4333-8444-555555555555',
            targets,
            max: max,
          );
          final base = File('${access.directory.path}/base-$name.json');
          await base.writeAsString(jsonEncode(files));
          final after = await protocol(
                access,
                saved.requestId,
                base.path,
                'declined-$name',
              ),
              repo = HubRepository(VaultSnapshot(after));
          // NOW.mdの末尾に付く「やらないと断った候補」の欄も、読み違えない。
          expect(repo.warnings, isEmpty, reason: name);
          for (final t in targets) {
            expect(listed(repo, t), isFalse, reason: name);
            expect(
              repo.declinedIn(t.scope).map((d) => (d.key, d.gone)),
              contains((t.key, false)),
            );
            if (t.scope == unassignedScope) continue;
            final now = after['10_projects/${t.scope}/NOW.md']!,
                text = repo
                    .declinedIn(t.scope)
                    .firstWhere((d) => d.key == t.key)
                    .shown;
            expect(now, contains('やらないと断った候補'));
            expect(now, contains(text));
            expect(
              [
                for (final part in repo.projects[t.scope]!.sections.values)
                  for (final e in part) e.text,
              ].where((shown) => shown.contains(text)),
              isEmpty,
              reason: name,
            );
          }
          expect(
            repo.droppedCandidates.map((d) => (scope: d.scope, key: d.key)),
            unorderedEquals(targets),
          );
          final status = repo.intake.firstWhere((s) => s.id == saved.requestId);
          expect(status.state, 'accepted');
          expect(status.detail, '候補を「やらない」にしました。');
          expect(repo.reversalOf(saved.requestId)?.state, ReversalState.ready);

          final restored = await service.saveCandidateDecline(
            '6111111$n-2222-4333-8444-555555555555',
            targets,
            max: max,
            restore: true,
          );
          final again = HubRepository(
            VaultSnapshot(
              await protocol(
                access,
                restored.requestId,
                '${access.directory.path}/declined-$name.json',
                'restored-$name',
              ),
            ),
          );
          expect(again.warnings, isEmpty, reason: name);
          for (final t in targets) {
            expect(listed(again, t), isTrue, reason: name);
            expect(again.declinedIn(t.scope), isEmpty);
          }
          expect(again.droppedCandidates, isEmpty);
          expect(
            again.intake.firstWhere((s) => s.id == restored.requestId).detail,
            '候補を、元の一覧に戻しました。',
          );
          expect(again.reversalOf(saved.requestId)?.state, ReversalState.back);
          // 戻す依頼そのものは、元に戻すものではない。
          expect(again.reversalOf(restored.requestId), isNull);
        }
      } finally {
        await access.directory.delete(recursive: true);
      }
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('自分で足した行動・片付けた項目・一覧にない候補・「先に済ませること」に選んだ候補は、理由を示して送らない', () async {
      final seeds = [
        Seed('自分で足したこと', marks: _waitsFor(2)),
        ..._seeds.skip(1).take(4),
        Seed(
          '物置の鍵を探す',
          kind: SeedKind.unverified,
          day: 6,
          marks: {
            'resolution': {
              'id': 'RES-${'1' * 26}',
              'at': '2026-11-20T00:00:00Z',
            },
          },
        ),
      ];
      final (c, access) = await open(nextVault(seeds));
      expect(c.repository!.warnings, isEmpty);
      const changed = '現状が更新されています。表示を確認してから操作してください。',
          needed = '「自分で足したこと」の「先に済ませること」に選んである候補なので、先にその設定を外してください。';
      for (final (target, message) in [
        (_target(0, seeds), changed),
        (_target(5, seeds), changed),
        ((scope: 'context-hub', key: 'f' * 64), changed),
        (_target(2, seeds), needed),
      ]) {
        await refused(
          () async => (await c.requestCandidateDrop([target])).requests.single,
          access,
          message,
        );
      }
      // 送れるものと一緒なら、送れるものだけを送り、残りを数える。変わってはいないものは、理由ごとに分ける。
      final result = await c.requestCandidateDrop([
        _target(0, seeds),
        _target(2, seeds),
        _target(3, seeds),
      ]);
      expect((result.saved, result.changed, result.failed), (1, 1, 0));
      expect(result.held, {needed: 1});
      expect(access.requests, hasLength(1));
      // 同じ候補には、反映を待つ間は、もう送らない。
      access.current = nextSnapshot({
        ...nextVault(seeds),
        for (final MapEntry(:key, :value) in access.requests.entries)
          'Input/$key.md': value,
      });
      await refused(
        () async =>
            (await c.requestCandidateDrop([_target(3, seeds)])).requests.single,
        access,
        'この候補への依頼は、もう送ってあります。「反映待ち」で確かめてください。',
      );
    });

    test('本体の上限を超える候補は、依頼を分けて続けて送る', () async {
      final files = nextVault(_seeds),
          features = jsonDecode(files[intakeFeaturesPath]!) as Map;
      features['candidate_declines'] = {'max': 2};
      final access = SeedAccess({
            ...files,
            intakeFeaturesPath: jsonEncode(features),
          }),
          c = HubController(access, sampleLoader: () async => access.files);
      addTearDown(c.dispose);
      await c.useSample();
      final result = await c.requestCandidateDrop([
        for (final i in [2, 3, 4, 5, 1]) _target(i),
      ]);
      expect((result.saved, result.skipped, result.failed), (5, 0, 0));
      expect(
        [
          for (final d in access.sent)
            (d.meta['operation'], (d.meta['candidates'] as List?)?.length),
        ],
        [
          ('candidate-decline', 2),
          ('candidate-decline', 2),
          // AIの作業の記録で確かめた次の一手は、「もう古い」として1件ずつ外す。
          ('item-resolution', null),
        ],
      );
      expect(result.requests, hasLength(3));
    });

    test('反映を待つ間は候補を隠し、飛ばされた候補は戻す。受け取られた後は、送った依頼から戻し方が分かる', () async {
      final access = SeedAccess(nextVault(_seeds)),
          mini = _Mini(access),
          c = HubController(access, sampleLoader: () async => access.files);
      addTearDown(c.dispose);
      await c.useSample();
      bool hidden(int i) =>
          c.repository!.itemRequestIdFor(seedKey(_seeds, i)) != null;
      IntakeStatus status(String id) =>
          c.repository!.intake.firstWhere((s) => s.id == id);

      await c.requestCandidateDrop([_target(2), _target(3), _target(4)]);
      final id = access.requests.keys.single;
      await c.reload();
      expect(
        [for (var i = 1; i < 6; i++) hidden(i)],
        [false, true, true, true, false],
      );
      expect(
        c.repository!.itemRequestNameFor(
          c.repository!.unassignedItems.singleWhere(
            (i) => i.key == seedKey(_seeds, 4),
          ),
        ),
        '「やらない」',
      );
      expect(status(id).title, '候補3件に「やらない」: 壁の色を選ぶ など');
      // 受け取られる前は、依頼を取り消せる（元に戻す方法は、まだない）。
      expect(c.repository!.reversalOf(id)?.state, ReversalState.waiting);

      // 受け取られて、一覧がまだ届いていない。
      mini.take(reflected: false, skipped: {_target(4)});
      await c.reload();
      expect([hidden(2), hidden(3), hidden(4)], [true, true, false]);
      expect(status(id).detail, 'Mac miniが受け取り済み。現状の同期を待っています。');
      expect(c.repository!.reversalOf(id)?.state, ReversalState.waiting);

      mini.reflect([_target(2), _target(3)]);
      await c.reload();
      expect([hidden(2), hidden(3), hidden(4)], [false, false, false]);
      expect(status(id).detail, '候補を「やらない」にしました。1件は、もう片付いているか、一覧にないため、そのままです。');
      // 一覧から消えた後も、見出しには、断った候補の文が出る。
      expect(status(id).title, '候補3件に「やらない」: 壁の色を選ぶ など');
      final ready = c.repository!.reversalOf(id)!;
      expect(ready.state, ReversalState.ready);
      expect(
        (ready.way! as RestoreCandidates).candidates,
        unorderedEquals([_target(2), _target(3)]),
      );

      // 1件だけ先に戻すと、残りだけが戻し方に入る。
      await c.requestCandidateRestore([_target(3)]);
      await c.reload();
      expect(
        (c.repository!.reversalOf(id)!.way! as RestoreCandidates).candidates,
        [_target(2)],
      );
      expect(
        status(access.requests.keys.last).title,
        '「やらない」にした候補を元に戻す: 網戸を張り替える',
      );
      await c.requestReversals([c.repository!.reversalOf(id)!.way!]);
      await c.reload();
      expect(c.repository!.reversalOf(id)!.state, ReversalState.sent);
      // 戻したことにするのは、2つ目の依頼（残り1件）だけ。
      mini.take();
      await c.reload();
      expect(c.repository!.reversalOf(id)!.state, ReversalState.sent);
      expect([
        for (final t in c.repository!.projects['context-hub']!.nowItems) t.key,
      ], contains(seedKey(_seeds, 2)));
    });

    test('戻してから、もう一度断った候補は、前の答えの「元に戻す」には入れない', () async {
      final access = SeedAccess(nextVault(_seeds)),
          mini = _Mini(access),
          c = HubController(access, sampleLoader: () async => access.files);
      addTearDown(c.dispose);
      await c.useSample();
      Future<String> send(Future<Object> Function() request) async {
        await request();
        final id = mini.take();
        await c.reload();
        return id;
      }

      final both = await send(
            () => c.requestCandidateDrop([_target(2), _target(3)]),
          ),
          restored = await send(() => c.requestCandidateRestore([_target(2)])),
          again = await send(() => c.requestCandidateDrop([_target(2)]));
      List<CandidateTarget> back(String id) =>
          (c.repository!.reversalOf(id)!.way! as RestoreCandidates).candidates;
      expect(back(both), [_target(3)]);
      expect(back(again), [_target(2)]);
      expect(c.repository!.reversalOf(restored), isNull);
      // 両方とも戻すと、前の答えも、断り直した答えも、戻ったことになる。
      await send(() => c.requestCandidateRestore([_target(2), _target(3)]));
      for (final id in [both, again]) {
        expect(c.repository!.reversalOf(id)!.state, ReversalState.back);
      }
    });

    test('断った候補は、NOW.mdやメモの一覧が後から届いても、並べ直さない', () async {
      final access = SeedAccess(nextVault(_seeds)),
          mini = _Mini(access),
          c = HubController(access, sampleLoader: () async => access.files);
      addTearDown(c.dispose);
      await c.useSample();
      await c.requestCandidateDrop([_target(2), _target(3), _target(4)]);
      mini.take();
      await c.reload();
      final repo = c.repository!;
      // NOW.mdには、まだ行が残っている。
      expect(repo.projects['context-hub']!.sections['proposals'], isNotEmpty);
      expect(repo.unassignedMemos, isNotEmpty);
      expect(repo.itemRequestIdFor(seedKey(_seeds, 3)), isNull);
      expect(nextRows(repo), unorderedEquals([_seeds[1].text, _seeds[5].text]));
      expect(
        repo.droppedCandidates.map((d) => d.shown),
        unorderedEquals([_seeds[2].text, _seeds[3].text, _seeds[4].text]),
      );
    });

    test('断った・片付けた・やることにした・移した行は、NOW.mdに残っていても、操作できない行として並べず、数えない', () {
      final from = [
            for (final (i, text) in const [(1, '柵を直す'), (2, 'くぎを買う')])
              {
                'action': {
                  'from': {
                    'input_id': seedInput(i),
                    'text': text,
                    'key': digest('context-hub\nnext\n${seedInput(i)}\n$text'),
                  },
                },
              },
          ],
          seeds = [
            // やることにした行（1）と、別の置き場へ移した行（2）の、移した先。
            Seed('柵を直す', marks: from[0]),
            const Seed('柵を直す', kind: SeedKind.summary),
            const Seed('くぎを買う'),
            Seed('くぎを買う', project: unassignedScope, marks: from[1]),
            // 断った読み取り・片付けた問い・片付けたやること。
            const Seed('壁の色 を選ぶ', kind: SeedKind.unverified),
            const Seed('棚をどこに置くか', kind: SeedKind.open),
            const Seed('ペンキを買う'),
            // 残っている行。
            const Seed('紙の種類を決める', kind: SeedKind.open),
            const Seed('ねじを買う'),
          ],
          files = nextVault(seeds),
          path = '90_system/now-items/context-hub.json',
          list = jsonDecode(files[path]!) as Map<String, dynamic>;
      const gone = {1, 2, 4}, closed = {5, 6};
      List<String> rows(HubRepository repo, String section) => [
        for (final e in repo.projects['context-hub']!.entriesWithSource(
          section,
        ))
          e.text,
      ];
      // 項目一覧だけが、先に新しくなっている。
      final late = HubRepository(
        nextSnapshot({
          ...files,
          path: jsonEncode({
            ...list,
            'items': [
              for (final item in list['items'] as List)
                if (!gone.any((i) => item['key'] == seedKey(seeds, i)))
                  {
                    ...item as Map<String, dynamic>,
                    if (closed.any((i) => item['key'] == seedKey(seeds, i)))
                      'resolution': {
                        'id': 'RES-${'5' * 26}',
                        'at': '2026-12-01T00:00:00.000Z',
                        'source': 'app',
                      },
                  },
            ],
            'declined': [
              {
                'key': seedKey(seeds, 4),
                'section': 'open',
                // NOWの行では、改行が空白になっている。
                'text': '壁の色\nを選ぶ',
                'input_id': seedInput(4),
                'id': _recordId(1),
                'at': '2026-12-01T00:00:00.000Z',
              },
            ],
          }),
        }),
      );
      expect(late.warnings, isEmpty);
      expect(rows(late, 'next'), hasLength(2));
      expect(rows(late, 'open').single, contains(seeds[7].text));
      expect(late.projects['context-hub']!.activeEntries('next'), hasLength(2));
      expect([
        for (final r in nextListOf(late, now: nextNow).rows) r.text,
      ], unorderedEquals([seeds[0].text, seeds[3].text, seeds[8].text]));
    });

    test('文を直した自分のやることは、NOW.mdに直す前の文が残っていても、直した文で出して操作でき、片付けたら並べない', () {
      const seeds = [
            Seed('封筒を買う'),
            Seed('切手を買う'),
            Seed('のりを買う'),
            Seed('会場をどこにするか', kind: SeedKind.question),
          ],
          edited = {0: '封筒と切手を買う', 1: '記念切手を買う', 3: '会場をいつ決めるか'};
      final files = nextVault(seeds),
          path = '90_system/now-items/context-hub.json',
          list = jsonDecode(files[path]!) as Map<String, dynamic>;
      String key(int i) => digest(
        'context-hub\n${i == 3 ? 'open' : 'next'}\n${seedInput(i)}\n${edited[i]}',
      );
      // 項目一覧だけを書き直した。1件目と問いは文を直し、2件目は直してから片付けた。
      HubRepository read(String at) => HubRepository(
        nextSnapshot({
          ...files,
          path: jsonEncode({
            ...list,
            'generated_at': at,
            'items': [
              for (final item in list['items'] as List)
                if ([
                      for (final i in edited.keys)
                        if (item['key'] == seedKey(seeds, i)) i,
                    ].firstOrNull
                    case final i?)
                  {
                    ...item as Map<String, dynamic>,
                    'key': key(i),
                    'text': edited[i],
                    if (i == 1)
                      'resolution': {
                        'id': 'RES-${'5' * 26}',
                        'at': '2026-12-01T00:00:00.000Z',
                        'source': 'app',
                      },
                  }
                else
                  item,
            ],
          }),
        }),
      );
      List<(String, String?)> rows(HubRepository repo, String section) => [
        for (final e in repo.projects['context-hub']!.entriesWithSource(
          section,
        ))
          (e.text, e.itemKey),
      ];
      final late = read('2026-12-01T00:00:00.000Z');
      expect(late.warnings, isEmpty);
      expect(rows(late, 'next'), [
        ('$actionLabel${edited[0]}', key(0)),
        ('$actionLabel${seeds[2].text}', seedKey(seeds, 2)),
      ]);
      expect(rows(late, 'open'), [('$questionLabel${edited[3]}', key(3))]);
      expect(
        [
          for (final r in nextListOf(late, now: nextNow).rows)
            (r.text, r.item?.key),
        ],
        unorderedEquals([
          (edited[0], key(0)),
          (seeds[2].text, seedKey(seeds, 2)),
        ]),
      );

      // NOW.mdのほうが新しければ、一覧が届くまで、新しい文のまま出す。
      final early = read('2026-11-29T00:00:00.000Z');
      expect(rows(early, 'next').take(2), [
        ('$actionLabel${seeds[0].text}', null),
        ('$actionLabel${seeds[1].text}', null),
      ]);
    });
  });

  group('まとめて「やらない」にする', () {
    testWidgets('選んだ候補を1回で送り、「今回の答え」に1つの答えとして残って、まとめて取り消せる', (tester) async {
      final (_, access, _) = await _start(tester);
      await press(tester, at('candidate-pick-start'));
      await settleRows(tester);
      // 選んでいる間は、行の下の「やらない」も、丸も出さない。
      expect(find.text('やらない'), findsNothing);
      expect(
        find.byWidgetPredicate((w) => '${w.key}'.contains('take-action-')),
        findsNothing,
      );
      expect(at('candidate-pick-start'), findsNothing);
      final send = at('candidate-drop-picked');
      expect(tester.widget<FilledButton>(send).onPressed, isNull);
      expect(find.text('「やらない」にするものを選ぶ'), findsOne);

      // 「提案」の行も、項目になっている行も選べる。
      await press(tester, find.text(_seeds[3].text));
      await press(tester, find.text(_seeds[1].text));
      expect(find.text('2件を「やらない」にする'), findsOne);
      await press(tester, at('candidate-pick-all'));
      expect(find.text('5件を「やらない」にする'), findsOne);
      expect(find.text('選択を解除'), findsOne);
      await press(tester, find.text(_seeds[5].text));
      expect(find.text('4件を「やらない」にする'), findsOne);
      expect(access.requests, isEmpty);

      await press(tester, send);
      await settleRows(tester);
      expect(
        [for (final d in access.sent) d.meta['operation']],
        ['candidate-decline', 'item-resolution'],
      );
      expect(
        access.sent.first.meta['candidates'],
        unorderedEquals([
          for (final i in [2, 3, 4])
            {'project_id': _seeds[i].project, 'item_key': seedKey(_seeds, i)},
        ]),
      );
      expect(noticeText(tester), '4件を候補から外しました。Mac miniで処理されると反映されます。');
      // 全部送れたら、選ぶのを終える。
      expect(at('candidate-bar'), findsNothing);
      expect(_drop(5), findsOne);
      expect(find.text('やらない'), findsOne);
      expect(_answered('候補4件を「やらない」にした'), findsOne);

      // 取り消すと、選んでいたところまで戻る（選び直さずに、直して送れる）。2件の依頼でも、Vaultを読むのは前と後の1回ずつ。
      access.reads = 0;
      await press(tester, at('answer-cancel-${access.requests.keys.first}'));
      await settleRows(tester);
      expect(access.requests, isEmpty);
      expect(access.reads, 2);
      expect(find.text('4件を「やらない」にする'), findsOne);
      await press(tester, at('candidate-pick-cancel'));
      await settleRows(tester);
      for (var i = 1; i < 6; i++) {
        expect(_drop(i), findsOne, reason: '$i');
      }

      // ほかのものを選び始めていたら、混ぜない。
      await press(tester, at('candidate-pick-start'));
      await settleRows(tester);
      await press(tester, find.text(_seeds[2].text));
      await press(tester, find.text(_seeds[3].text));
      await press(tester, send);
      await settleRows(tester);
      await press(tester, at('candidate-pick-start'));
      await settleRows(tester);
      await press(tester, find.text(_seeds[5].text));
      await tester.tap(undo);
      await settleRows(tester);
      expect(access.requests, isEmpty);
      expect(find.text('1件を「やらない」にする'), findsOne);
      expect(tester.takeException(), isNull);
    });

    for (final (name, fromAnswers) in [('案内', false), ('「今回の答え」', true)]) {
      testWidgets('まとめて送った依頼の一部だけを取り消せたら、その候補だけ、選んでいたところに戻す（$nameから）', (
        tester,
      ) async {
        final (_, access, mini) = await _start(tester);
        await press(tester, at('candidate-pick-start'));
        await settleRows(tester);
        for (final i in [1, 2, 3, 4]) {
          await press(tester, find.text(_seeds[i].text));
        }
        await press(tester, at('candidate-drop-picked'));
        await settleRows(tester);
        final [declined, excluded] = access.requests.keys.toList();
        // まとめて断った3件は、Mac miniがもう受け取っていた（まだ、この端末に届いていない）。
        mini.take(request: declined, reflected: false);
        await (fromAnswers
            ? press(tester, at('answer-cancel-$declined'))
            : tester.tap(undo));
        await settleRows(tester);
        expect(access.requests.keys, [declined]);
        expect(access.requests, isNot(contains(excluded)));
        expect(find.text('1件を「やらない」にする'), findsOne);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('まとめて外した答えを取り消した返事が切れたら、取り消せたとは言わず、消えたと分かれば並べ直す', (
      tester,
    ) async {
      final (c, access, _) = await _start(tester);
      await press(tester, at('candidate-pick-start'));
      await settleRows(tester);
      for (final i in [2, 3, 4]) {
        await press(tester, find.text(_seeds[i].text));
      }
      await press(tester, at('candidate-drop-picked'));
      await settleRows(tester);
      expect(access.requests, hasLength(1));
      access.loseReply = true;
      await tester.tap(undo);
      await settleRows(tester);
      expect(noticeText(tester), '途中で切れました。取り消せたか、まだ確かめられません。「反映待ち」で確かめてください。');
      access
        ..loseReply = false
        ..unsure = false;
      await _reload(tester, c);
      for (final i in [2, 3, 4]) {
        expect(_drop(i), findsOne, reason: '$i');
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('選んでいる途中でなくなった候補は、また並んでも選ばれていない。選べるものがなくなったら終わる', (
      tester,
    ) async {
      final (c, _, mini) = await _start(tester);
      Future<void> elsewhere(List<int> indexes, {bool restore = false}) async {
        mini.reflect([for (final i in indexes) _target(i)], restore: restore);
        await _reload(tester, c);
      }

      await press(tester, at('candidate-pick-start'));
      await settleRows(tester);
      await press(tester, find.text(_seeds[2].text));
      await press(tester, find.text(_seeds[3].text));
      await elsewhere([3]);
      expect(find.text('1件を「やらない」にする'), findsOne);
      await elsewhere([3], restore: true);
      expect(find.text(_seeds[3].text), findsOne);
      expect(find.text('1件を「やらない」にする'), findsOne);

      await elsewhere([1, 2, 3, 4, 5]);
      expect(at('candidate-bar'), findsNothing);
      await elsewhere([2, 4, 5], restore: true);
      expect(at('candidate-bar'), findsNothing);
      expect(at('candidate-pick-start'), findsOne);
      expect(tester.takeException(), isNull);
    });

    testWidgets('送っている間の「戻る」では選ぶのをやめず、終わったら、残りの候補を先頭から見せる', (tester) async {
      final (_, access, _) = await _start(tester, size: phone);
      await press(tester, at('candidate-pick-start'));
      await settleRows(tester);
      await press(tester, find.text(_seeds[2].text));
      await press(tester, find.text(_seeds[1].text));
      access.delay = const Duration(milliseconds: 300);
      await tester.tap(at('candidate-drop-picked'));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(at('candidate-bar'), findsOne);
      await passTime(tester, const Duration(seconds: 4));
      access.delay = Duration.zero;
      await settleRows(tester);
      expect(access.requests, hasLength(2));
      expect(at('candidate-bar'), findsNothing);
      expect(at('confirm-group-title').hitTestable(), findsOne);
      expect(at('candidate-pick-start').hitTestable(), findsOne);
      expect(tester.takeException(), isNull);
    });

    testWidgets('一部しか送れなかった後に取り消すと、残っていたものと一緒に、選んでいたところまで戻る', (tester) async {
      final (_, access, _) = await _start(
        tester,
        using: _FlakyAccess(failing: 1),
      );
      await press(tester, at('candidate-pick-start'));
      await settleRows(tester);
      await press(tester, at('candidate-pick-all'));
      await press(tester, at('candidate-drop-picked'));
      await settleRows(tester);
      expect(noticeText(tester), startsWith('3件を送りました。2件は送れませんでした'));
      expect(find.text('2件を「やらない」にする'), findsOne);
      await tester.tap(undo);
      await settleRows(tester);
      expect(access.requests, isEmpty);
      expect(find.text('5件を「やらない」にする'), findsOne);
    });

    for (final (name, access, change, notice) in [
      (
        '送らなかった理由と、保存できなかった理由を取り違えない',
        () => _FlakyAccess(failing: 1),
        // 選んだ後に、ほかの端末で「先に済ませること」に選ばれた。
        (SeedAccess access) => access.files = {
          ...nextVault([
            Seed('自分で足したこと', marks: _waitsFor(2)),
            ..._seeds.skip(1),
          ]),
          intakeFeaturesPath: access.files[intakeFeaturesPath]!,
        },
        '2件を送りました。1件は、送っていません。「自分で足したこと」の「先に済ませること」に選んである候補なので、先にその設定を外してください。'
            '2件は送れませんでした（端末に書き込めません）。',
      ),
      (
        '確かめられない候補と、まだ送っていない候補を、候補の数で伝える',
        () => _FlakyAccess(lost: 2),
        (SeedAccess access) {},
        '2件を送りました。2件は、保存できたか確かめられません。「反映待ち」で確かめてください。残りの1件は、まだ送っていません。',
      ),
    ]) {
      testWidgets('一部しか送れなかったら、$name', (tester) async {
        final (_, vault, _) = await _start(tester, using: access());
        await press(tester, at('candidate-pick-start'));
        await settleRows(tester);
        await press(tester, at('candidate-pick-all'));
        change(vault);
        await press(tester, at('candidate-drop-picked'));
        await settleRows(tester);
        expect(noticeText(tester), notice);
      });
    }

    testWidgets('まだ外せない行には四角を出さず、理由を書く。選ぶ間は、出していない丸の説明を出さない', (tester) async {
      Finder said(String text) => find.byWidgetPredicate(
        (w) => w is PhraseText && '${w.data}'.contains(text),
      );
      final (_, _, _) = await _start(
        tester,
        // 「提案」の行のキーが、項目一覧にまだ載っていない。
        change: (files) {
          const path = '90_system/now-items/context-hub.json';
          final list = jsonDecode(files[path]!) as Map<String, dynamic>;
          return {
            ...files,
            path: jsonEncode({...list, 'proposals': const []}),
          };
        },
      );
      expect(said('丸を押すと、自分のやることになります。'), findsOne);
      await press(tester, at('candidate-pick-start'));
      await settleRows(tester);
      expect(said('丸を押すと、自分のやることになります。'), findsNothing);
      expect(said('四角のない行は、まだ外せません。Mac miniの次の反映の後に選べます。'), findsOne);
      await press(tester, at('candidate-pick-all'));
      expect(find.text('4件を「やらない」にする'), findsOne);
      expect(tester.takeException(), isNull);
    });

    testWidgets('選び始めた直後に続けて押しても、替わって出た「やめる」を受けない', (tester) async {
      await _start(tester);
      await tester.ensureVisible(at('candidate-pick-start'));
      await tester.pumpAndSettle();
      await tester.tap(at('candidate-pick-start'));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(at('candidate-pick-cancel'));
      await settleRows(tester);
      expect(at('candidate-bar'), findsOne);
      await tester.tap(at('candidate-pick-cancel'));
      await settleRows(tester);
      expect(at('candidate-bar'), findsNothing);
    });

    testWidgets('「やめる」・Esc・Androidの「戻る」で選ぶのをやめ、選んだものは送らない', (tester) async {
      final (_, access, _) = await _start(tester);
      for (final leave in [
        () => press(tester, at('candidate-pick-cancel')),
        () async {
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await settleRows(tester);
        },
        () async {
          await tester.binding.handlePopRoute();
          await settleRows(tester);
        },
      ]) {
        await press(tester, at('candidate-pick-start'));
        await settleRows(tester);
        await press(tester, find.text(_seeds[2].text));
        expect(find.text('1件を「やらない」にする'), findsOne);
        await leave();
        await settleRows(tester);
        // 候補の画面には残り、次に選び始めるときは、何も選んでいない。
        expect(at('candidate-bar'), findsNothing);
        expect(at('next-candidates-note'), findsOne);
        await press(tester, at('candidate-pick-start'));
        await settleRows(tester);
        expect(find.text('「やらない」にするものを選ぶ'), findsOne);
        await press(tester, at('candidate-pick-cancel'));
        await settleRows(tester);
      }
      expect(access.requests, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('キーボードだけで選んで送れて、止まる場所を見失わない', variant: mac, (tester) async {
      final (_, access, _) = await _start(tester);
      await focusOn(tester, 'candidate-pick-start');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settleRows(tester);
      // 選び始めると、一覧の先頭の行に止まる（新しいメモの順なので、最後の見本の行）。
      expect(focusedIn('next-row-${seedTag(_seeds, 5)}'), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(find.text('2件を「やらない」にする'), findsOne);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settleRows(tester);
      expect(focusedIn('candidate-pick-start'), isTrue);
      expect(access.requests, isEmpty);

      // 送った後は、帯がなくなるので、選び始める操作に戻る。
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settleRows(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(focusedIn('candidate-drop-picked'), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settleRows(tester);
      expect(access.requests, hasLength(1));
      expect(focusedIn('candidate-pick-start'), isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('「完了などの前に確かめる」がオンなら、選んだものを並べて確かめる', (tester) async {
      final (c, access, _) = await _start(tester);
      c.confirmComplete = true;
      await press(tester, at('candidate-pick-start'));
      await settleRows(tester);
      await press(tester, find.text(_seeds[2].text));
      await press(tester, find.text(_seeds[3].text));
      await press(tester, at('candidate-drop-picked'));
      expect(find.byType(AlertDialog), findsOne);
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.textContaining('・${_seeds[3].text}'),
        ),
        findsOne,
      );
      // 題に「やらない」が入るので、閉じるほうは「戻る」。
      await press(tester, find.text('戻る'));
      expect(access.requests, isEmpty);
      expect(find.text('2件を「やらない」にする'), findsOne);
      await press(tester, at('candidate-drop-picked'));
      // 確かめている間に一覧が動いても、「はい」と答えたものは捨てない。
      tester.state<HubViewState>(find.byType(HubView)).holdNext();
      await tester.tap(at('confirm-action'));
      await settleRows(tester);
      expect(access.requests, hasLength(1));
      expect(tester.takeException(), isNull);
    });

    testWidgets('たくさん選んでも、確かめる画面の中を送って、全部を読める', (tester) async {
      final seeds = [
        for (var i = 0; i < 40; i++)
          Seed('外す候補その$i', kind: SeedKind.unverified, day: i + 1),
      ];
      final (c, access, _) = await _start(tester, seeds: seeds, size: phone);
      c.confirmComplete = true;
      await press(tester, at('candidate-pick-start'));
      await settleRows(tester);
      await press(tester, at('candidate-pick-all'));
      await press(tester, at('candidate-drop-picked'));
      expect(tester.takeException(), isNull);
      final body = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.textContaining('・${seeds.last.text}'),
      );
      expect(body, findsOne);
      expect(tester.getRect(body).height, greaterThan(phone.height));
      await tester.drag(body, const Offset(0, -3000));
      await tester.pumpAndSettle();
      expect(
        tester.getRect(body).bottom,
        lessThan(tester.getRect(at('confirm-action')).top),
      );
      await tester.tap(at('confirm-action'));
      await settleRows(tester);
      expect(access.sent.single.meta['candidates'], hasLength(40));
    });

    testWidgets('狭い画面でも、下の帯から選んで送れる', (tester) async {
      final (_, access, _) = await _start(tester, size: const Size(390, 844));
      await press(tester, at('candidate-pick-start'));
      await settleRows(tester);
      await press(tester, at('candidate-pick-all'));
      await press(tester, at('candidate-drop-picked'));
      await settleRows(tester);
      expect(access.requests, hasLength(2));
      // 候補がなくなったら、選ぶのも終わり、「やらない」にした分は、反映を待つ間は一覧に並ばない。
      expect(at('candidate-bar'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('元に戻す', () {
    testWidgets('「やらない」にした候補の一覧から1件ずつ戻せて、反映されると候補に並び直す', (tester) async {
      final (c, access, mini) = await _start(tester);
      expect(at('candidate-dropped'), findsNothing);
      await press(tester, at('candidate-pick-start'));
      await settleRows(tester);
      await press(tester, find.text(_seeds[3].text));
      await press(tester, find.text(_seeds[4].text));
      await press(tester, at('candidate-drop-picked'));
      await settleRows(tester);
      mini.take();
      await _reload(tester, c);

      // 畳んだまま、件数だけを出す。
      await showInNext(tester, at('candidate-dropped'));
      expect(_droppedTitle('2件'), findsOne);
      expect(_back(3), findsNothing);
      await press(tester, at('candidate-dropped'));
      expect(
        find.descendant(
          of: at('dropped-${seedTag(_seeds, 4)}'),
          matching: find.textContaining('プロジェクト未定・'),
        ),
        findsOne,
      );
      await press(tester, _back(3));
      await settleRows(tester);
      final meta = access.sent.last.meta;
      expect(meta['operation'], 'candidate-decline');
      expect(meta['action'], 'restore');
      expect(meta['candidates'], [
        {'project_id': 'context-hub', 'item_key': seedKey(_seeds, 3)},
      ]);
      expect(
        noticeText(tester),
        '「${_seeds[3].text}」を元の一覧に戻すよう依頼しました。反映されると戻ります。',
      );
      expect(_back(3), findsNothing);
      expect(find.text('元に戻しています'), findsOne);
      expect(_drop(3), findsNothing);

      mini.take();
      await _reload(tester, c);
      expect(_drop(3), findsOne);
      expect(_droppedTitle('1件'), findsOne);
      expect(at('dropped-${seedTag(_seeds, 3)}'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('「元に戻す」を続けて押したうち、先に断られた理由を、次に送れた案内と一緒に伝える', (tester) async {
      final (c, access, mini) = await _start(tester);
      await press(tester, at('candidate-pick-start'));
      await settleRows(tester);
      await press(tester, find.text(_seeds[3].text));
      await press(tester, find.text(_seeds[4].text));
      await press(tester, at('candidate-drop-picked'));
      await settleRows(tester);
      mini.take();
      await _reload(tester, c);
      await showInNext(tester, at('candidate-dropped'));
      await press(tester, at('candidate-dropped'));
      await settleRows(tester);
      ScaffoldMessenger.of(tester.element(_back(3))).clearSnackBars();
      await tester.pumpAndSettle();
      final sent = access.requests.length;
      access.delay = const Duration(milliseconds: 400);
      await tester.tap(_back(3));
      await passTime(tester, const Duration(milliseconds: 100));
      await tester.tap(_back(4));
      // 1件目は、送る前の読み直しで、ほかの端末がもう元に戻していたと分かる。
      mini.reflect([_target(3)], restore: true);
      await passTime(tester, const Duration(seconds: 3));
      access.delay = Duration.zero;
      await tester.pumpAndSettle();
      expect(access.requests, hasLength(sent + 1));
      expect(
        noticeText(tester),
        '「${_seeds[3].text}」は送れませんでした（現状が更新されています。表示を確認してから操作してください。）。'
        '「${_seeds[4].text}」を元の一覧に戻すよう依頼しました。反映されると戻ります。',
      );
    });

    testWidgets('一覧の頭の入口から、いちばん下の「やらない」にした候補へ移れる', (tester) async {
      final seeds = [
        for (var i = 0; i < 40; i++)
          Seed('候補その$i', kind: SeedKind.unverified, day: i + 1),
      ];
      final (c, _, mini) = await _start(tester, seeds: seeds, size: phone);
      expect(at('candidate-dropped-open'), findsNothing);
      mini.reflect([_target(3, seeds), _target(4, seeds)]);
      await _reload(tester, c);
      expect(at('candidate-dropped').hitTestable(), findsNothing);
      await press(tester, at('candidate-dropped-open'));
      await settleRows(tester);
      expect(at('candidate-dropped').hitTestable(), findsOne);
      for (final i in [3, 4]) {
        expect(
          at('candidate-back-${seedTag(seeds, i)}').hitTestable(),
          findsOne,
        );
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('一覧が受け取りの知らせより先に届いたら、反映を待ってから「元に戻す」を出す', (tester) async {
      final (c, access, mini) = await _start(tester);
      await press(tester, _drop(3));
      await settleRows(tester);
      mini.reflect([_target(3)]);
      await _reload(tester, c);
      await press(tester, at('candidate-dropped-open'));
      await settleRows(tester);
      final row = at('dropped-${seedTag(_seeds, 3)}');
      expect(find.descendant(of: row, matching: find.text('反映待ち')), findsOne);
      expect(_back(3), findsNothing);
      access.accept(
        access.requests.keys.single,
        result: {
          'action': 'decline',
          'declineId': _recordId(1),
          'candidates': [
            {'project_id': 'context-hub', 'item_key': seedKey(_seeds, 3)},
          ],
          'skipped': const [],
        },
      );
      await _reload(tester, c);
      expect(_back(3), findsOne);
      expect(tester.takeException(), isNull);
    });

    testWidgets('キーボードで「元に戻す」を続けて押すと、次の候補へ進み、なくなったら欄の見出しに止まる', variant: mac, (
      tester,
    ) async {
      final (c, access, mini) = await _start(tester);
      mini.reflect([_target(2)]);
      mini.reflect([_target(3)]);
      mini.reflect([_target(5)]);
      await _reload(tester, c);
      Future<void> enter() async {
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await settleRows(tester);
      }

      await focusOn(tester, 'candidate-dropped-open');
      await enter();
      expect(focusedIn('candidate-dropped'), isTrue);
      // 新しく外した順に並ぶので、いちばん上は最後に外したもの。
      final order = [
        for (final d in c.repository!.droppedCandidates)
          'candidate-back-${d.key.substring(0, 12)}',
      ];
      expect(order, hasLength(3));
      await focusOn(tester, order[1]);
      await enter();
      expect(focusedIn(order[2]), isTrue);
      await enter();
      expect(focusedIn(order[0]), isTrue);
      await enter();
      expect(focusedIn('candidate-dropped'), isTrue);
      expect(
        [for (final d in access.sent) d.meta['action']],
        ['restore', 'restore', 'restore'],
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('「今回の答え」をキーボードで取り消すと、次の答えの操作に止まる', variant: mac, (
      tester,
    ) async {
      final (_, access, _) = await _start(tester);
      for (final i in [2, 3, 4]) {
        await press(tester, _drop(i));
        await settleRows(tester);
      }
      final [first, second, third] = [
        for (final id in access.requests.keys) 'answer-cancel-$id',
      ];
      // 新しい順に並ぶ。
      for (final (now, next) in [(second, first), (first, third)]) {
        await focusOn(tester, now);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await settleRows(tester);
        expect(at(now), findsNothing);
        expect(focusedIn(next), isTrue, reason: now);
      }
      expect(access.requests, hasLength(1));
      expect(tester.takeException(), isNull);
    });

    testWidgets('本体の一覧に載りきらないほど外してあれば、そう書く。文字が大きいときは「元に戻す」を文の下に置く', (
      tester,
    ) async {
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      Map<String, String> declined(Map<String, String> files, int count) {
        const path = '90_system/now-items/context-hub.json';
        final list = jsonDecode(files[path]!) as Map<String, dynamic>;
        return {
          ...files,
          path: jsonEncode({
            ...list,
            'declined': [
              for (var i = 0; i < count; i++)
                {
                  'key': '$i'.padLeft(12, '0').padRight(64, 'a'),
                  'section': 'open',
                  'text': '前に外した、少し長い文の候補その$i',
                  'input_id': seedInput(1),
                  'id': _recordId(i),
                  'at': '2026-12-01T00:00:00.000Z',
                },
            ],
          }),
        };
      }

      final (c, access, _) = await _start(
        tester,
        size: phone,
        change: (files) => declined(files, 99),
      );
      final note = at('candidate-dropped-note');
      String said() => tester.widget<PhraseText>(note).data!;
      await press(tester, at('candidate-dropped-open'));
      await settleRows(tester);
      expect(said(), '元に戻すと、外す前にあった一覧に、また並びます。');
      access.files = declined(access.files, 100);
      await _reload(tester, c);
      expect(said(), endsWith('ここには、置き場ごとに新しい100件までが並びます。'));

      final back = at('candidate-back-${'0' * 12}'),
          text = find.descendant(
            of: at('dropped-${'0' * 12}'),
            matching: find.byType(PhraseText),
          );
      expect(
        tester.getRect(back).left,
        greaterThanOrEqualTo(tester.getRect(text).right),
      );
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      await tester.pumpAndSettle();
      expect(
        tester.getRect(back).top,
        greaterThanOrEqualTo(tester.getRect(text).bottom),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('候補が残っていなくても、「確認」から「やらない」にした候補を開いて戻せる', (tester) async {
      const seeds = [
        Seed('自分で足したこと'),
        Seed('壁の色を選ぶ', kind: SeedKind.unverified, day: 3),
      ];
      final (c, access) = await startNext(tester, seeds);
      final mini = _Mini(access);
      await openCandidates(tester);
      await press(tester, at('candidate-drop-${seedTag(seeds, 1)}'));
      await settleRows(tester);
      mini.take();
      await _reload(tester, c);
      await openPage(tester, 'home');
      await openPage(tester, 'review');
      await settleRows(tester);
      expect(at('confirm-group-candidate'), findsNothing);
      expect(
        find.descendant(of: at('confirm-dropped'), matching: find.text('1件')),
        findsOne,
      );
      await press(tester, at('confirm-dropped'));
      await settleRows(tester);
      // 開いたときから、一覧が見えている。
      await press(tester, at('candidate-back-${seedTag(seeds, 1)}'));
      await settleRows(tester);
      expect(access.sent.last.meta['action'], 'restore');
      expect(tester.takeException(), isNull);
    });

    testWidgets('受け取られた答えは、「今回の答え」と「送ったものの一覧」から戻せる', (tester) async {
      final (c, access, mini) = await _start(tester);
      await press(tester, _drop(2));
      await settleRows(tester);
      final id = mini.take(reflected: false);
      await _reload(tester, c);
      // 反映を待つ間は、取り消すことも戻すこともできない。
      expect(at('answer-cancel-$id'), findsNothing);
      expect(at('answer-back-$id'), findsNothing);
      expect(find.text('受け取り済み'), findsOne);

      mini.reflect([_target(2)]);
      await _reload(tester, c);
      await press(tester, at('answer-back-$id'));
      await settleRows(tester);
      expect(access.sent.last.meta['action'], 'restore');
      expect(at('answer-back-$id'), findsNothing);
      expect(find.text('元に戻しています'), findsOne);
      // 戻す依頼を取り消すと、また戻せる。
      await tester.tap(undo);
      await settleRows(tester);
      expect(access.requests, hasLength(1));
      expect(at('answer-back-$id'), findsOne);

      await openIntake(tester);
      await openSent(tester, id);
      expect(sentState(tester), endsWith('「元に戻す」で、送る前に戻せます。'));
      await press(tester, at('reverse-$id'));
      await settleRows(tester);
      expect(access.sent.last.meta['action'], 'restore');
      expect(at('reverse-$id'), findsNothing);
      expect(sentState(tester), endsWith('元に戻す依頼を送ってあります（反映待ち）。'));
      final restored = mini.take();
      await _reload(tester, c);
      expect(at('reverse-$id'), findsNothing);
      expect(sentState(tester), endsWith('いまは、もう元に戻っています。'));
      await openSent(tester, restored);
      expect(at('reverse-$restored'), findsNothing);
      expect(c.repository!.reversalOf(id)?.state, ReversalState.back);
      expect(tester.takeException(), isNull);
    });

    /// 候補[indexes]を選んで、まとめて「やらない」にする。
    Future<void> drop(WidgetTester tester, List<int> indexes) async {
      await press(tester, at('candidate-pick-start'));
      await settleRows(tester);
      for (final i in indexes) {
        await press(tester, find.text(_seeds[i].text));
      }
      await press(tester, at('candidate-drop-picked'));
      await settleRows(tester);
    }

    testWidgets('まとめて外した答えの一部が受け取られていたら、候補の数で伝えて、残りを戻せる', (tester) async {
      final (c, access, mini) = await _start(tester);
      await drop(tester, [1, 2, 3, 4]);
      // 候補3件を1つにまとめた依頼だけが、先に受け取られた。
      final [declined, excluded] = [...access.requests.keys];
      mini.take(request: declined);
      await _reload(tester, c);
      await press(tester, at('answer-cancel-$excluded'));
      await settleRows(tester);
      expect(noticeText(tester), '4件のうち1件だけを取り消しました。残りは、Mac miniが既に受け取っています。');
      expect(find.textContaining('4件のうち1件は取り消した・'), findsOne);
      await press(tester, at('answer-back-$declined'));
      await settleRows(tester);
      expect(noticeText(tester), '候補3件を、元の一覧に戻すよう依頼しました。反映されると戻ります。');
      expect(tester.takeException(), isNull);
    });

    testWidgets('「取り消す」の間に一部が受け取られていたら、残りの候補の数を言って、反映を待つ', (tester) async {
      final (_, access, mini) = await _start(tester);
      await drop(tester, [1, 2, 3, 4]);
      mini.take(request: access.requests.keys.first, reflected: false);
      await tester.tap(undo);
      await settleRows(tester);
      expect(
        noticeText(tester),
        startsWith('1件は取り消しました。残りの3件は、Mac miniが既に受け取っているため、反映を待っています。'),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('まとめて外した候補の名前を、案内でかぎかっこを重ねずに出し、残りの1件はその名前で戻す', (tester) async {
      final (c, access, mini) = await _start(tester);
      await drop(tester, [2, 3]);
      final id = mini.take(reflected: false);
      // まだ受け取られたことを知らないまま、「今回の答え」から取り消す。
      await press(tester, at('answer-cancel-$id'));
      await settleRows(tester);
      expect(noticeText(tester), contains('反映されたら、ここに「元に戻す」を出します。'));
      mini.reflect([_target(2), _target(3)]);
      await _reload(tester, c);
      expect(noticeText(tester), endsWith('」などが反映されました。元に戻せます。'));
      expect(noticeText(tester), isNot(contains('「「')));

      final first = _seeds[3].text, rest = _seeds[2].text;
      await c.requestCandidateRestore([_target(3)]);
      await settleRows(tester);
      await press(tester, at('answer-back-$id'));
      await settleRows(tester);
      expect(
        noticeText(tester),
        allOf('「$rest」を元の一覧に戻すよう依頼しました。反映されると戻ります。', isNot(contains(first))),
      );
      expect(access.requests, hasLength(3));
      expect(tester.takeException(), isNull);
    });

    testWidgets('取り消しが間に合わなかった答えは、「取り消した依頼」から元に戻せる', (tester) async {
      final (c, access, mini) = await _start(tester);
      await press(tester, _drop(2));
      await settleRows(tester);
      // Mac miniが受け取った記録が届く前に、取り消した。
      final before = access.files,
          id = mini.take(reflected: false),
          after = access.files;
      access.files = before;
      await tester.tap(undo);
      await settleRows(tester);
      expect(access.requests, isEmpty);
      access.files = after;
      await _reload(tester, c);

      await openIntake(tester);
      await openSent(tester, id, withdrawn: true);
      expect(
        find.descendant(
          of: at('withdrawn-$id'),
          matching: find.text('取り消しが間に合いませんでした'),
        ),
        findsOne,
      );
      expect(sentState(tester), startsWith('取り消しが間に合いませんでした。'));
      // 受け取った記録だけが先に届いた間は、候補がまだ並んでいても、もう戻っているとは言わない。
      expect(sentState(tester), endsWith('反映されると、ここから元に戻せます。'));
      expect(at('reverse-$id'), findsNothing);
      mini.reflect([_target(2)]);
      await _reload(tester, c);
      expect(sentState(tester), endsWith('「元に戻す」で、送る前に戻せます。'));
      await press(tester, at('reverse-$id'));
      await settleRows(tester);
      expect(access.sent.single.meta['action'], 'restore');
      expect(
        noticeText(tester),
        '「${_seeds[2].text}」を元の一覧に戻すよう依頼しました。反映されると戻ります。',
      );
      expect(at('reverse-$id'), findsNothing);
      expect(sentState(tester), endsWith('元に戻す依頼を送ってあります（反映待ち）。'));
      mini.take();
      await _reload(tester, c);
      expect(sentState(tester), endsWith('いまは、もう元に戻っています。'));
      expect(tester.takeException(), isNull);
    });

    testWidgets('「取り消す」を押したときに、もう受け取られていたら、反映を待って「元に戻す」を出す', (tester) async {
      final (c, access, mini) = await _start(tester);
      await press(tester, _drop(3));
      await settleRows(tester);
      mini.take(reflected: false);
      await tester.tap(undo);
      await settleRows(tester);
      expect(noticeText(tester), contains('反映されたら、ここに「元に戻す」を出します。'));
      expect(access.requests, hasLength(1));

      mini.reflect([_target(3)]);
      await _reload(tester, c);
      final back = find.widgetWithText(SnackBarAction, '元に戻す');
      expect(back, findsOne);
      await tester.tap(back);
      await settleRows(tester);
      expect(access.sent.last.meta['action'], 'restore');
      expect(access.sent.last.meta['candidates'], [
        {'project_id': 'context-hub', 'item_key': seedKey(_seeds, 3)},
      ]);
      expect(tester.takeException(), isNull);
    });
  });

  group('ほかの画面', () {
    testWidgets('プロジェクトの画面でも、「提案」の行を断って、「外したこと」から戻せる', (tester) async {
      final (c, access, mini) = await _start(
        tester,
        size: const Size(1280, 4000),
      );
      await tapShown(tester, at('project-context-hub'));
      await settleRows(tester);
      final tag = seedTag(_seeds, 3);
      await press(tester, find.text(_seeds[3].text));
      await press(tester, at('pane-drop'));
      await settleRows(tester);
      expect(access.sent.single.meta['operation'], 'candidate-decline');
      // 反映を待たずに候補から外す。外したことには、反映されてから載る。
      expect(find.text(_seeds[3].text), findsNothing);
      expect(at('excluded-items'), findsNothing);

      mini.take();
      await _reload(tester, c);
      await press(tester, at('excluded-items'));
      final closed = at('closed-$tag');
      expect(
        find.descendant(of: closed, matching: find.text(_seeds[3].text)),
        findsOne,
      );
      await press(tester, at('reopen-$tag'));
      await settleRows(tester);
      expect(access.sent.last.meta['action'], 'restore');
      expect(
        find.descendant(of: closed, matching: find.text('元に戻しています')),
        findsOne,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('断ったプロジェクト未定の候補は、「次の一手」の下の片付けた行からも戻せる', (tester) async {
      final (c, access, mini) = await _start(tester);
      await openPage(tester, 'review');
      await press(tester, at('confirm-group-candidate'));
      await settleRows(tester);
      final tag = seedTag(_seeds, 4);
      await press(tester, at('candidate-drop-$tag'));
      await settleRows(tester);
      expect(access.sent.single.meta['operation'], 'candidate-decline');
      mini.take();
      await _reload(tester, c);
      await openPage(tester, 'next');
      await showInNext(tester, at('unassigned-closed'));
      await press(tester, at('unassigned-closed'));
      await press(tester, at('unassigned-reopen-$tag'));
      await settleRows(tester);
      expect(access.sent.last.meta['action'], 'restore');
      expect(
        find.descendant(
          of: at('unassigned-closed-$tag'),
          matching: find.text('元に戻しています'),
        ),
        findsOne,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('断る依頼に対応する前の本体', () {
    testWidgets('まとめて選んだ候補は「もう古い」として1件ずつ外し、同じ一覧から元に戻せる', (tester) async {
      final (c, access, _) = await _start(tester, change: withoutDeclines);
      String note() =>
          tester.widget<PhraseText>(at('next-candidates-note')).data!;
      expect(note(), startsWith('「やらない」は候補から外すだけです。'));
      await press(tester, at('candidate-pick-start'));
      await settleRows(tester);
      // 「提案」の行は、まだ外せないので選べない。
      expect(note(), endsWith('四角のない行は、本体にまだ外す操作がないため、選べません。'));
      await press(tester, find.text(_seeds[3].text));
      expect(find.text('「やらない」にするものを選ぶ'), findsOne);
      await press(tester, at('candidate-pick-all'));
      expect(find.text('4件を「やらない」にする'), findsOne);
      await press(tester, find.text(_seeds[1].text));
      await press(tester, find.text(_seeds[5].text));
      await press(tester, at('candidate-drop-picked'));
      await settleRows(tester);
      expect(
        [
          for (final d in access.sent)
            (d.meta['operation'], d.meta['action'], d.meta['reason']),
        ],
        [
          for (var i = 0; i < 2; i++)
            ('item-resolution', 'exclude', 'outdated'),
        ],
      );
      // 画面で押したのは「やらない」なので、「送ったものの一覧」でも、断る依頼と同じ見出しにする。
      expect([
        for (final s in c.repository!.intake) s.title,
      ], everyElement(startsWith('候補に「やらない」: ')));
      final id = access.requests.keys.first,
          key = access.sent.first.meta['item_key'] as String;
      _exclude(access, id, key);
      await _reload(tester, c);
      await showInNext(tester, at('candidate-dropped'));
      await press(tester, at('candidate-dropped'));
      await press(tester, at('candidate-back-${key.substring(0, 12)}'));
      await settleRows(tester);
      expect(access.sent.last.meta['operation'], 'item-resolution');
      expect(access.sent.last.meta['action'], 'reopen');
      expect(access.sent.last.meta['item_key'], key);
      expect(tester.takeException(), isNull);
    });
  });
}

/// 「次の一手」の候補に並ぶ行の文。
List<String> nextRows(HubRepository repo) => [
  for (final row in nextListOf(repo, now: nextNow).candidates) row.shown,
];

/// 「もう古い」として外す報告[id]を、本体が受け取って、項目[key]の一覧に書いたことにする。
void _exclude(SeedAccess access, String id, String key) {
  final m = access.sent.firstWhere((d) => d.meta['item_key'] == key).meta,
      scope = m['project_id'] as String,
      path = '90_system/now-items/$scope.json';
  final record = 'RES-01M9${'9'.padLeft(22, '0')}';
  const at = '2026-12-04T00:00:00Z';
  access.accept(
    id,
    result: {
      'projectId': scope,
      'itemKey': key,
      'action': 'exclude',
      'resolutionId': record,
    },
  );
  final list = jsonDecode(access.files[path]!) as Map<String, dynamic>,
      row = (list['items'] as List).cast<Map>().singleWhere(
        (row) => row['key'] == key,
      );
  list['generated_at'] = '2026-12-05T00:00:00.000Z';
  row['resolution'] = {
    'id': record,
    'at': at,
    'action': 'exclude',
    'reason': 'outdated',
  };
  access.files = {
    ...access.files,
    path: jsonEncode(list),
    '90_system/item-resolutions/$record.json': jsonEncode({
      'schema_version': 1,
      'id': record,
      'project_id': scope,
      'item_key': key,
      'input_id': row['input_id'],
      'action': 'exclude',
      'reason': 'outdated',
      'created_at': at,
    }),
  };
}

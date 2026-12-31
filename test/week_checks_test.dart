import 'dart:convert';

import 'package:context_hub_client/core/confirm_list.dart';
import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/memo_splits.dart' show mixedMemosPath;
import 'package:context_hub_client/core/next_list.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/core/week_checks.dart';
import 'package:flutter_test/flutter_test.dart';

import 'concerns_looking_back_test.dart' show twoConcerns;
import 'flow_rounds_test.dart' show laggingRounds, withFlow;
import 'goals_firmness_test.dart' show goalJson, withGoals;
import 'memo_splits_test.dart' show mixedRow;
import 'milestones_revisits_test.dart' show ulidId;
import 'next_list_test.dart' show daily, doing, waitMark;
import 'next_vault.dart';
import 'weekly_review_test.dart' show weeklyPath;

const _project = 'context-hub';

WeekChecks _checks(Map<String, String> files, {int cards = 0}) {
  final repo = HubRepository(nextSnapshot(files));
  expect(repo.warnings, isEmpty);
  return WeekChecks(repo, now: nextNow, cards: cards);
}

List<String> _texts(Iterable<NextRow> rows) => [for (final r in rows) r.text];

/// 日数を添えた行を、読める形にする。
List<(String, int)> _aged(List<AgedRow> rows) => [
  for (final r in rows) (r.row.text, r.days),
];

/// 始めたまま（任せたまま・頼まれたまま）、[on]から動きのない印。
Map<String, Object?> _progress(String on) => {
  'progress': {'id': 'PROG-${'1' * 26}', 'since': on, 'updated': on},
};
Map<String, Object?> _delegation(String on) => {
  'delegation': {'id': 'DELEG-${'1' * 26}', 'since': on, 'to': 'Codex'},
};
Map<String, Object?> _promise(String on) => {
  'promise': {'id': 'PROM-${'1' * 26}', 'since': on, 'who': '田中'},
};

/// 項目[index]番目を片付けた（外した）報告。
Map<String, String> _reported(
  Map<String, String> files,
  List<Seed> seeds,
  int index, {
  String operation = 'item-resolution',
  Map<String, Object?> fields = const {'action': 'resolve'},
}) {
  final id = 'REQ-${'$index'.padLeft(32, '0')}';
  return {
    ...files,
    'Input/$id.md': encodePacket({
      'schema_version': 1,
      'request_id': id,
      'source': 'context-hub-client/test',
      'occurred_at': '2026-12-01T00:00:00Z',
      'operation': operation,
      'project_id': seeds[index].project,
      'item_key': seedKey(seeds, index),
      'confirmed': true,
      ...fields,
    }, ''),
  };
}

void main() {
  test('どの行も1つの段にだけ並び、手を付けなくてよいものは並ばない', () {
    final checks = _checks(
      nextVault([
        const Seed('長く残っている行動', day: 10),
        const Seed('もっと長く残っている行動', day: 9),
        const Seed('新しい行動', day: 20),
        Seed('過ぎた行動', marks: dueMark('2026-11-28'), day: 2),
        Seed('今週の行動', marks: dueMark('2026-12-05'), day: 3),
        Seed('先の行動', marks: dueMark('2026-12-20'), day: 4),
        Seed(
          '目安を過ぎた行動',
          marks: dueMark('2026-11-20', firmness: 'soft'),
          day: 5,
        ),
        Seed(
          '目安を少し過ぎた行動',
          marks: dueMark('2026-11-28', firmness: 'soft'),
          day: 6,
        ),
        Seed('見直す日まで休ませた行動', marks: dueMark(null, review: '2026-12-20')),
        Seed('返事を待つ行動', marks: waitMark('2026-11-10'), day: 7),
        const Seed('未定の行動', project: unassignedScope, day: 8),
        const Seed('AIが拾った行動', kind: SeedKind.summary),
        Seed('止まった取りかかり中', marks: _progress('2026-11-10'), day: 9),
        const Seed('動いている取りかかり中', marks: doing),
        Seed(
          '期日のある取りかかり中',
          marks: {..._progress('2026-11-10'), ...dueMark('2026-12-02')},
        ),
        Seed('任せたままの行動', marks: _delegation('2026-11-12')),
        Seed('任せたばかりの行動', marks: _delegation('2026-11-25')),
        Seed('返す日のない頼まれたこと', marks: _promise('2026-11-15')),
        Seed('頼まれたばかりのこと', marks: _promise('2026-11-25')),
        Seed(
          '返す日のある頼まれたこと',
          marks: {..._promise('2026-11-10'), ...dueMark('2026-12-03')},
        ),
        Seed(
          '続いていない繰り返し',
          marks: {
            ...dueMark('2026-12-01', repeat: daily),
            'rounds': laggingRounds,
          },
        ),
        Seed('次の回を待つ繰り返し', marks: dueMark('2026-12-02', repeat: daily)),
      ]),
    );
    expect(_texts(checks.unassigned), ['未定の行動']);
    // もとのメモの古い順。
    expect(_aged(checks.lingering), [('もっと長く残っている行動', 22), ('長く残っている行動', 21)]);
    // 期日のあるものは「期日」にだけ並べる。
    expect(_aged(checks.stalled), [('止まった取りかかり中', 21)]);
    expect(_aged(checks.idle), [('任せたままの行動', 19)]);
    expect(_texts(checks.waiting), ['返事を待つ行動']);
    expect(_aged(checks.undated), [('返す日のない頼まれたこと', 16)]);
    expect(_texts(checks.dated), [
      '過ぎた行動',
      '期日のある取りかかり中',
      '返す日のある頼まれたこと',
      '今週の行動',
    ]);
    expect(_aged(checks.softLate), [('目安を過ぎた行動', 11)]);
    expect(_texts(checks.lagging), ['続いていない繰り返し']);
    // AIが拾っただけの行は、「確認」の種類にだけ数える。
    expect(checks.kinds, [ConfirmGroup.candidate]);
    expect(checks.counts, {
      WeekStep.inbox: 1,
      WeekStep.unassigned: 1,
      WeekStep.projects: 4,
      WeekStep.stale: 0,
      WeekStep.waiting: 2,
      WeekStep.dates: 6,
      WeekStep.someday: 0,
    });
    expect(checks.present, [
      WeekStep.inbox,
      WeekStep.unassigned,
      WeekStep.projects,
      WeekStep.waiting,
      WeekStep.dates,
    ]);
  });

  test('答えて反映を待っている行は、並べたまま件数から外す', () {
    final seeds = [
          const Seed('長く残っている行動', day: 10),
          const Seed('ほかに残っている行動', day: 9),
          Seed('返事を待つ行動', marks: waitMark('2026-11-10'), day: 7),
          Seed('過ぎた行動', marks: dueMark('2026-11-28'), day: 2),
        ],
        files = nextVault(seeds),
        before = _checks(files);
    expect(before.count(WeekStep.projects), 2);
    expect(before.present, [
      WeekStep.projects,
      WeekStep.waiting,
      WeekStep.dates,
    ]);

    final after = _checks(
      _reported(
        _reported(_reported(files, seeds, 0), seeds, 2),
        seeds,
        3,
        operation: 'item-schedule',
        fields: {'due': '2026-12-04', 'review_after': null},
      ),
    );
    expect(_texts(after.lingering.map((r) => r.row)), [
      'ほかに残っている行動',
      '長く残っている行動',
    ]);
    expect(_texts(after.waiting), ['返事を待つ行動']);
    expect(after.count(WeekStep.projects), 1);
    expect(after.count(WeekStep.waiting), 0);
    expect(after.count(WeekStep.dates), 0);
    // 答え終えた段は、残っていないものとして扱う。
    expect(after.present, [WeekStep.projects]);
  });

  test('日数の目安は、本体が一覧と対応表に書いたものに合わせる', () {
    final files = nextVault([
          const Seed('長く残っている行動', day: 10),
          Seed(
            '目安を過ぎた行動',
            marks: dueMark('2026-11-20', firmness: 'soft'),
            day: 5,
          ),
          Seed('止まった取りかかり中', marks: _progress('2026-11-10'), day: 9),
          const Seed('決めていない問い', kind: SeedKind.question, day: 1),
        ]),
        list = jsonDecode(files[weeklyPath]!) as Map<String, dynamic>,
        features =
            jsonDecode(files[intakeFeaturesPath]!) as Map<String, dynamic>;
    var checks = _checks(files);
    expect(checks.openOld, 1);
    expect(checks.count(WeekStep.projects), 2);
    expect(checks.count(WeekStep.dates), 1);

    checks = _checks({
      ...files,
      weeklyPath: jsonEncode({
        ...list,
        'next_stale_days': 30,
        'open_stale_days': 60,
        'soft_late_days': 21,
      }),
      intakeFeaturesPath: jsonEncode({
        ...features,
        'item_progress': {
          ...features['item_progress'] as Map<String, dynamic>,
          'stale_days': 28,
        },
      }),
    });
    expect(checks.openOld, 0);
    expect(checks.lingering, isEmpty);
    expect(checks.stalled, isEmpty);
    expect(checks.softLate, isEmpty);
    expect(checks.present, [WeekStep.inbox]);
  });

  test('次の一手のないプロジェクトを、候補の件数と一緒に挙げる。待っているもの・止まっているプロジェクトは除く', () {
    const moved = '2026-11-28T09:00:00+09:00';
    final seeds = [
      const Seed('長く残っている行動'),
      const Seed('冊子の候補', project: 'booklet', kind: SeedKind.summary, day: 2),
      Seed('返事を待つ', project: 'garden', marks: waitMark('2026-11-20'), day: 3),
      const Seed('止まった行動', project: 'old', day: 4),
      const Seed('報告する行動', project: 'last', day: 28),
    ];
    final files = nextVault(
      seeds,
      projects: {
        'booklet': (title: '冊子', moved: moved),
        'garden': (title: '庭', moved: moved),
        'old': (title: '前の仕事', moved: '2026-10-01T09:00:00+09:00'),
        'last': (title: '残り1つ', moved: moved),
      },
    );
    var checks = _checks(files);
    expect(
      [for (final e in checks.empty) (e.project.title, e.candidates)],
      [('冊子', 1)],
    );
    expect([for (final p in checks.groups.stalled) p.title], ['前の仕事']);
    // 止まっているプロジェクトの行動は、長く残っているものに重ねて出さない。
    expect(_aged(checks.lingering), [('長く残っている行動', 30)]);
    expect(checks.count(WeekStep.projects), 2);
    expect(checks.count(WeekStep.stale), 1);

    // 最後の1つを片付けると、次に何をするかを聞く。状態を変える依頼を送ったプロジェクトは挙げない。
    final id = 'REQ-${'2' * 32}';
    checks = _checks({
      ..._reported(files, seeds, 4),
      'Input/$id.md': encodePacket({
        'schema_version': 1,
        'request_id': id,
        'source': 'context-hub-client/test',
        'occurred_at': '2026-12-01T00:00:00Z',
        'operation': 'project-status',
        'project_id': 'booklet',
        'project_hash': checks.repo.projects['booklet']!.definitionHash,
        'status': 'paused',
        'confirmed': true,
      }, ''),
    });
    expect([for (final e in checks.empty) e.project.title], ['残り1つ']);
  });

  test('見直す目標・しばらく見直していない懸念・残りが増えているプロジェクトを挙げる', () {
    final base = nextVault(const [Seed('新しい行動', day: 28)]);
    final checks = _checks(
      withFlow(
        withGoals(twoConcerns(files: base, reviewOn: '2026-12-20'), [
          goalJson(
            ulidId('GL', 1),
            '終わった目標',
            start: '2026-10-01',
            end: '2026-11-30',
          ),
          goalJson(
            ulidId('GL', 2),
            '続いている目標',
            start: '2026-11-01',
            end: '2027-01-31',
          ),
        ]),
      ),
    );
    expect([for (final s in checks.goals) s.goal.title], ['終わった目標']);
    expect(
      [for (final w in checks.worries) (w.project.id, w.concern.text, w.days)],
      [(_project, '印刷所の締切に間に合わない', 30)],
    );
    expect([for (final s in checks.growing) s.scope], [_project]);
    expect(checks.count(WeekStep.projects), 3);

    // 見直す日が来た懸念は、「確認」で1件ずつ聞くので、ここには並べない。
    final due = _checks(twoConcerns(files: base, reviewOn: '2026-12-01'));
    expect(due.worries, isEmpty);
  });

  test('「確認」に出ているものは、1件ずつのカード・まとめて決めるもの・混ざっていそうなメモを数える', () {
    final files = {
      ...nextVault(const [
        Seed('AIが拾った行動', kind: SeedKind.summary, day: 28),
        Seed('AIの提案', kind: SeedKind.proposal, day: 28),
        Seed('最近の問い', kind: SeedKind.question, day: 28),
        Seed('長く決めていない問い', kind: SeedKind.question),
      ]),
      mixedMemosPath: jsonEncode({
        'schema_version': 1,
        'total': 1,
        'memos': [
          {
            ...mixedRow,
            'input_id': seedInput(1),
            'text_input_id': seedInput(1),
            'path': '00_inbox/2026-11-28_${seedInput(1)}.md',
          },
        ],
      }),
    };
    final checks = _checks(files, cards: 2);
    expect(checks.kinds, [ConfirmGroup.candidate, ConfirmGroup.open]);
    expect(checks.mixed, 1);
    expect(checks.count(WeekStep.inbox), 2 + 2 + 2 + 1);
    expect(checks.openOld, 1);
    expect(checks.present.first, WeekStep.inbox);
  });
}

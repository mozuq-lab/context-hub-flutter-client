import 'package:context_hub_client/core/period_view.dart';
import 'package:context_hub_client/core/record_list.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures.dart';
import 'item_detail_test.dart' show itemRecord;
import 'milestones_revisits_test.dart' show ulidId;
import 'periods_test.dart' hide main;

/// 「月と年のふりかえり」に並べるもの（本体のまとめの行と、アプリが持つ記録の結び付け）。画面は`period_page_test.dart`、まとめの
/// 読み取りは`periods_test.dart`が確かめる。

/// 片付けた報告。[at]は日本時間の日付。
MapEntry<String, String> _reported(
  int n,
  String at,
  String text, {
  String section = 'next',
}) => itemRecord(
  'item-resolutions',
  ulidId('RES', n),
  '$n'.padLeft(64, 'a'),
  '${at}T03:00:00Z',
  {'action': 'resolve', 'text': text},
  section: section,
);

PeriodView _view(
  Map<String, Object?> lists, {
  List<MapEntry<String, String>> records = const [],
  int extra = 0,
}) {
  final repo = HubRepository(
    fixture({
      ...withPeriods(fixtureFiles(), [
        month('2026-11', extraResolved: extra, lists: lists),
      ]),
      ...Map.fromEntries(records),
    }),
  );
  expect(repo.warnings, isEmpty);
  return PeriodView.of(RecordBook.of(repo), repo.periodSummary('2026-11'));
}

void main() {
  test('決めたことに出したものは、片付けたことではくり返さない（理由の付いた次の一手は残す）', () {
    final view = _view({
      'decisions': [
        {
          ...inProject,
          'resolution_id': ulidId('RES', 1),
          'question': 'どこに植えるか',
          'on': '2026-11-05',
          'chosen': '南側',
        },
      ],
      'resolved': [
        {...done('どこに植えるか', '2026-11-05', reason: '日当たり'), 'section': 'open'},
        done('どこに植えるか', '2026-11-05'),
        {...done('苗を買うか', '2026-11-06'), 'section': 'open'},
      ],
    }, extra: 4);
    expect(view.decisions.single.row.chosen, '南側');
    expect(
      [for (final l in view.done) (l.row.text, l.row.question)],
      [('どこに植えるか', false), ('苗を買うか', true)],
    );
    // 本体が数えた7件のうち、決めたことに出した1件を除く。並べていないのは4件。
    expect((view.doneCount, view.beyond), (6, 4));
  });

  test('片付けたことは、日・文・プロジェクトで記録と結び付ける。同じ文が2件あれば1件ずつ当て、見つからなければ付けない', () {
    final view = _view(
      {
        'resolved': [
          done('水をやる', '2026-11-05'),
          done('水をやる', '2026-11-05'),
          done('水をやる', '2026-11-05'),
          done('水をやる', '2026-11-06'),
          {
            ...done('種をまく', '2026-11-07'),
            'project_id': '_unassigned',
            'project': 'プロジェクト未定',
          },
        ],
      },
      records: [
        _reported(1, '2026-11-05', '水をやる'),
        _reported(2, '2026-11-05', '水をやる'),
        _reported(3, '2026-11-07', '種をまく'),
      ],
    );
    final ids = [for (final l in view.done) l.entry?.id];
    expect(ids.take(2).toSet(), {
      'done:${ulidId('RES', 1)}',
      'done:${ulidId('RES', 2)}',
    });
    expect(ids.skip(2), [null, null, null]);
    // 名前は、重ならない。
    expect({for (final l in view.done) l.id}, hasLength(5));
    expect(view.done.first.id, view.done.first.entry!.id);
    expect(view.done.last.id, 'period-done-4');
  });

  test('決めたことと答え合わせが同じ報告を指していても、並びの名前は重ならない', () {
    final id = ulidId('RES', 1);
    final view = _view(
      {
        'decisions': [
          {
            ...inProject,
            'resolution_id': id,
            'question': 'どこに植えるか',
            'on': '2026-11-05',
          },
        ],
        'checks': [
          {
            ...inProject,
            'resolution_id': id,
            'question': 'どこに植えるか',
            'decided_on': '2026-11-05',
            'outcome': 'good',
            'on': '2026-11-20',
          },
        ],
      },
      records: [_reported(1, '2026-11-05', 'どこに植えるか', section: 'open')],
    );
    expect(view.decisions.single.entry?.id, 'done:$id');
    expect(view.checks.single.entry?.id, 'done:$id');
    expect(view.decisions.single.id, 'done:$id');
    expect(view.checks.single.id, 'period-checks-0');
  });

  test('終えたこと・越えた節目・閉じた目標は、1つに合わせて古い順に並べる', () {
    final view = _view({
      'finished': [
        {...inProject, 'on': '2026-11-20', 'note': 'ひと区切り'},
      ],
      'milestones': [
        {
          ...inProject,
          'milestone_id': 'MS-1',
          'title': '下見を終える',
          'on': '2026-11-04',
        },
      ],
      'goals': [
        {'title': '毎朝走る', 'outcome': 'dropped', 'on': '2026-11-20'},
        {'title': '本を10冊読む', 'outcome': 'achieved', 'on': '2026-11-01'},
      ],
    });
    expect(
      [for (final m in view.marks) (m.kind, m.row.text)],
      [
        (PeriodMark.achieved, '本を10冊読む'),
        (PeriodMark.milestone, '下見を終える'),
        (PeriodMark.finished, '庭の計画'),
        (PeriodMark.dropped, '毎朝走る'),
      ],
    );
    expect(view.done, isEmpty);
    expect(view.doneCount, 0);
  });
}

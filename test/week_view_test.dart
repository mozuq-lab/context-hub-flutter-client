import 'package:context_hub_client/core/record_list.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/core/week_view.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures.dart';
import 'item_detail_test.dart' show itemRecord;
import 'milestones_revisits_test.dart' show ulidId;
import 'project_merge_test.dart' show mergeStates;
import 'record_vault.dart';
import 'work_records_test.dart' show projectId;

const _today = '2026-12-29', _other = 'hub-tool';

WeekView _week(Map<String, String> files, {int days = 7}) => WeekView.of(
  RecordBook.of(HubRepository(fixture(files))),
  today: _today,
  days: days,
);

/// 表を、読める形にする。
List<(String, String)> _table(WeekView week) => [
  for (final r in week.rows)
    (r.title, r.counts.map((n) => n == 0 ? '.' : '$n').join()),
];

MapEntry<String, String> _done(
  int n,
  String at,
  String text, {
  String? decided,
  String project = projectId,
}) => itemRecord(
  'item-resolutions',
  ulidId('RES', n),
  '$n'.padLeft(64, 'a'),
  at,
  {
    'project_id': project,
    'action': 'resolve',
    'text': text,
    if (decided != null) 'decided': {'text': decided, 'reason': null},
  },
  section: decided == null ? 'next' : 'open',
);

void main() {
  /// 7日の中と外に、書いたものと片付けたものがあるVault。日時はどれも日本時間の昼。
  Map<String, String> vault() => {
    ...withMemoList(withoutMemos(), const [
      // 7日より前と、いちばん古い日。
      Memo(1, '前の週のメモ', at: '2026-12-22T03:00:00Z', project: projectId),
      Memo(2, 'いちばん古い日のメモ', at: '2026-12-23T03:00:00Z', project: projectId),
      Memo(
        3,
        '同じ日の作業',
        at: '2026-12-26T03:00:00Z',
        work: true,
        project: projectId,
      ),
      Memo(4, '足したやること', at: '2026-12-26T04:00:00Z', action: true),
      Memo(5, '足した問い', at: '2026-12-27T04:00:00Z', question: true),
      // アイデアのもとのメモは、1件に数える。
      Memo(6, 'アイデアのメモ', at: '2026-12-27T05:00:00Z', idea: 'アイデアの要約'),
      Memo(7, '直す前のメモ', at: '2026-12-28T01:00:00Z', project: _other),
      // 直した日ではなく、もとのメモの日に数える。
      Memo(8, '直した後のメモ', at: '2026-12-29T01:00:00Z', edits: 7),
      // 日本時間の29日1時は、1日の区切り（見本では午前4時）の前なので、28日の続き。
      Memo(9, '夜ふけに書いたメモ', at: '2026-12-28T16:00:00Z', project: _other),
      Memo(10, '朝早くに書いたメモ', at: '2026-12-28T19:30:00Z', project: _other),
    ]),
    ...Map.fromEntries([
      _done(1, '2026-12-25T03:00:00Z', '机の幅を測る'),
      _done(2, '2026-12-29T03:00:00Z', '配り方をどうするか', decided: '直接渡す'),
      _done(3, '2026-12-20T03:00:00Z', '前に片付けたこと'),
      // 繰り返しの回は、次の期日の記録が続けて届いたことから分かる。
      for (final (i, due) in ['2026-12-24', '2026-12-31'].indexed)
        itemRecord(
          'item-schedules',
          ulidId('SCH', 1 + i),
          'e' * 64,
          '2026-12-24T0${1 + i}:00:00Z',
          {
            'project_id': projectId,
            'text': '花に水をやる',
            'due': due,
            'review_after': null,
            'repeat': {'unit': 'week', 'every': 1},
          },
        ),
    ]),
  };

  test('今日までの7日を、プロジェクトごとの表にする', () {
    final week = _week(vault());
    expect(week.days.first, '2026-12-23');
    expect(week.days.last, _today);
    expect(week.days, hasLength(7));
    expect(_table(week), [
      ('AI Context Hub', '1111..1'),
      ('hub-tool', '.....21'),
      // プロジェクト未定は、いちばん多くても最後。
      ('プロジェクト未定', '...12..'),
    ]);
    expect(week.rows.last.project, isNull);
    expect(week.rows.first.total, 5);
    expect(week.most, 2);
  });

  test('書いたメモと、片付けたことの件数を数える', () {
    final week = _week(vault());
    // AIの作業の記録・足したやることと問いは、「メモ」には数えない。編集は、もとのメモと合わせて1件。
    expect(week.memos, 5);
    // 決めたことも、片付けたことに入れる。繰り返しの回は、別に数える。
    expect(week.done, 2);
    expect(week.rounds, 1);
    expect([for (final e in week.closed) e.text], ['直接渡す', '机の幅を測る']);
  });

  test('同じ件数なら、後に動いたプロジェクトを先に並べる', () {
    final week = _week(
      withMemoList(withoutMemos(), const [
        Memo(1, '先に動いた', at: '2026-12-24T03:00:00Z', project: projectId),
        Memo(2, '後に動いた', at: '2026-12-28T03:00:00Z', project: _other),
      ]),
    );
    expect([for (final r in week.rows) r.project], [_other, projectId]);
  });

  test('動きのない週は、空の表にする', () {
    final week = _week(
      withMemoList(withoutMemos(), const [
        Memo(1, '前の月のメモ', at: '2026-11-01T03:00:00Z'),
        // 時計の進んだ端末から届いた、先の日のメモ。
        Memo(2, '先の日のメモ', at: '2026-12-31T03:00:00Z'),
      ]),
    );
    expect(week.isEmpty, isTrue);
    expect((week.memos, week.done, week.rounds), (0, 0, 0));
    expect(week.closed, isEmpty);
    expect(week.most, 0);
  });

  test('統合したプロジェクトの動きは、統合先に数える', () async {
    final files = withMemoList(
      withoutMemos((await mergeStates()).merged),
      const [
        Memo(1, '統合元に書いた', at: '2026-12-26T03:00:00Z', project: _other),
        Memo(2, '統合先に書いた', at: '2026-12-27T03:00:00Z', project: projectId),
      ],
    );
    expect(_table(_week(files)), [('AI Context Hub', '...11..')]);
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('件数の多さを3段で表し、少ないときは薄いままにする', () {
    List<int> shades(int most) => [
      for (var n = 0; n <= most; n++) recordShade(n, most),
    ];
    expect(shades(1), [0, 1]);
    expect(shades(2), [0, 1, 2]);
    expect(shades(3), [0, 1, 2, 3]);
    expect(shades(6), [0, 1, 1, 2, 2, 3, 3]);
    expect(shades(12), [0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3]);
  });
}

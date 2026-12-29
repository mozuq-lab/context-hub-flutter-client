import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/core/json_record.dart';
import 'package:context_hub_client/core/repository.dart';

import 'backup_status_test.dart' show check;
import 'fixtures.dart';
import 'insights_test.dart' show insightsFiles;

/// 読み手の関数を1つ呼ぶ例。[field]は投げたときの欄（nullなら投げない）。
typedef _Case = ({
  String name,
  Map<String, Object?> json,
  Object? Function(JsonRecord) read,
  String? field,
  Object? value,
});

final _cases = <_Case>[
  (
    name: '文字列',
    json: {'a': 'x'},
    read: (r) => r.str('a'),
    field: null,
    value: 'x',
  ),
  (
    name: '文字列でない',
    json: {'a': 1},
    read: (r) => r.str('a'),
    field: 'a',
    value: null,
  ),
  (
    name: 'ない欄は文字列でない',
    json: {},
    read: (r) => r.str('a'),
    field: 'a',
    value: null,
  ),
  (
    name: '空文字は既定で認める',
    json: {'a': ''},
    read: (r) => r.str('a'),
    field: null,
    value: '',
  ),
  (
    name: '空文字を認めない',
    json: {'a': ''},
    read: (r) => r.str('a', nonEmpty: true),
    field: 'a',
    value: null,
  ),
  (
    name: '空白だけは nonEmpty で認める',
    json: {'a': ' '},
    read: (r) => r.str('a', nonEmpty: true),
    field: null,
    value: ' ',
  ),
  (
    name: '空白だけを認めない',
    json: {'a': ' \n'},
    read: (r) => r.str('a', nonBlank: true),
    field: 'a',
    value: null,
  ),
  (
    name: '形の合う文字列',
    json: {'a': 'ab12'},
    read: (r) => r.str('a', pattern: RegExp(r'^[a-z0-9]+$')),
    field: null,
    value: 'ab12',
  ),
  (
    name: '形の違う文字列',
    json: {'a': 'AB'},
    read: (r) => r.str('a', pattern: RegExp(r'^[a-z]+$')),
    field: 'a',
    value: null,
  ),
  (
    name: 'nullの欄はないとみなす',
    json: {'a': null},
    read: (r) => r.optStr('a'),
    field: null,
    value: null,
  ),
  (
    name: 'ある欄は確かめる',
    json: {'a': 2},
    read: (r) => r.optStr('a'),
    field: 'a',
    value: null,
  ),
  (
    name: '決まった値',
    json: {'a': 'ok'},
    read: (r) => r.oneOf('a', const ['ok', 'failed']),
    field: null,
    value: 'ok',
  ),
  (
    name: '決まった値でない',
    json: {'a': 'maybe'},
    read: (r) => r.oneOf('a', const ['ok', 'failed']),
    field: 'a',
    value: null,
  ),
  (
    name: '真偽値',
    json: {'a': false},
    read: (r) => r.boolean('a'),
    field: null,
    value: false,
  ),
  (
    name: '真偽値でない',
    json: {'a': 'false'},
    read: (r) => r.boolean('a'),
    field: 'a',
    value: null,
  ),
  (
    name: '範囲の整数',
    json: {'a': 3},
    read: (r) => r.integer('a', min: 1, max: 3),
    field: null,
    value: 3,
  ),
  (
    name: '下限より小さい',
    json: {'a': 0},
    read: (r) => r.integer('a', min: 1),
    field: 'a',
    value: null,
  ),
  (
    name: '上限より大きい',
    json: {'a': 4},
    read: (r) => r.integer('a', max: 3),
    field: 'a',
    value: null,
  ),
  (
    name: '小数は整数でない',
    json: {'a': 1.5},
    read: (r) => r.integer('a'),
    field: 'a',
    value: null,
  ),
  (
    name: 'ない整数',
    json: {},
    read: (r) => r.optInt('a', min: 0),
    field: null,
    value: null,
  ),
  (
    name: 'ある整数は範囲も確かめる',
    json: {'a': -1},
    read: (r) => r.optInt('a', min: 0),
    field: 'a',
    value: null,
  ),
  (
    name: '時差付きの日時',
    json: {'a': '2026-12-20T09:00:00+09:00'},
    read: (r) => r.time('a'),
    field: null,
    value: DateTime.utc(2026, 12, 20),
  ),
  (
    name: '時差のない日時',
    json: {'a': '2026-12-20T09:00:00'},
    read: (r) => r.time('a'),
    field: 'a',
    value: null,
  ),
  (
    name: '日付',
    json: {'a': '2026-02-28'},
    read: (r) => r.date('a'),
    field: null,
    value: '2026-02-28',
  ),
  (
    name: 'ない日付',
    json: {'a': '2026-02-30'},
    read: (r) => r.date('a'),
    field: 'a',
    value: null,
  ),
  (
    name: 'ない日付の欄',
    json: {},
    read: (r) => r.optDate('a'),
    field: null,
    value: null,
  ),
  (
    name: '配列の件数',
    json: {
      'a': [1, 2],
    },
    read: (r) => r.list('a', max: 2).length,
    field: null,
    value: 2,
  ),
  (
    name: '配列の上限を超える',
    json: {
      'a': [1, 2, 3],
    },
    read: (r) => r.list('a', max: 2),
    field: 'a',
    value: null,
  ),
  (
    name: '空の配列を認めない',
    json: {'a': []},
    read: (r) => r.list('a', nonEmpty: true),
    field: 'a',
    value: null,
  ),
  (
    name: '配列でない',
    json: {'a': {}},
    read: (r) => r.list('a'),
    field: 'a',
    value: null,
  ),
  (
    name: 'オブジェクトの配列の中の欄',
    json: {
      'a': [
        {'b': 'x'},
        {'b': 1},
      ],
    },
    read: (r) => [for (final x in r.records('a')) x.str('b')],
    field: 'a[1].b',
    value: null,
  ),
  (
    name: 'オブジェクトでない行',
    json: {
      'a': [
        {'b': 'x'},
        'y',
      ],
    },
    read: (r) => r.records('a'),
    field: 'a[1]',
    value: null,
  ),
  (
    name: '入れ子のオブジェクトの欄',
    json: {
      'a': {
        'b': [
          {'c': true},
        ],
      },
    },
    read: (r) => r.record('a').records('b').single.str('c'),
    field: 'a.b[0].c',
    value: null,
  ),
  (
    name: 'オブジェクトでない欄',
    json: {'a': []},
    read: (r) => r.record('a'),
    field: 'a',
    value: null,
  ),
  (
    name: 'ないオブジェクトの欄',
    json: {},
    read: (r) => r.optRecord('a'),
    field: null,
    value: null,
  ),
  (
    name: '読み手で表せない確かめ',
    json: {'a': 1},
    read: (r) => r.check('a', false),
    field: 'a',
    value: null,
  ),
];

/// 本体の一覧を書き換えたVault。
Map<String, String> _changed(
  Map<String, String> files,
  String path,
  void Function(Map<String, dynamic>) change,
) {
  final j = jsonDecode(files[path]!) as Map<String, dynamic>;
  change(j);
  return {...files, path: jsonEncode(j)};
}

String _warning(String path, String field) =>
    '$path: 形式・参照・整合性を確認できません（欄: $field）。同期の後に読み直してください。';

const _weekly = '90_system/weekly-review.json',
    _flow = '90_system/item-flow.json',
    _someday = '90_system/someday.json';
const _wrv = '90_system/weekly-reviews/WRV-01M2DSFVQMH65989604KSVE1PV.json',
    _sdr = '90_system/someday-reviews/SDR-01M2DSFVQMH65989604KSVE1PV.json';

/// 週次レビュー・いつかやる・推移・バックアップの確認・今週の気づきの記録を壊した例と、注意に添える欄。
/// どれも、共通の読み手に移す前から読めない記録として扱っていたもの。
final _broken =
    <({String name, Map<String, String> files, String path, String field})>[
      (
        name: '点検の一覧の作った日時がない',
        files: _changed(
          fixtureFiles(),
          _weekly,
          (j) => j.remove('generated_at'),
        ),
        path: _weekly,
        field: 'generated_at',
      ),
      (
        name: '長く残っている項目のキーの形が違う',
        files: _changed(
          fixtureFiles(),
          _weekly,
          (j) => (j['lingering'] as List).first['item_key'] = 'x',
        ),
        path: _weekly,
        field: 'lingering[0].item_key',
      ),
      (
        name: '長く残っている項目の置き場がプロジェクトIDでない',
        files: _changed(
          fixtureFiles(),
          _weekly,
          (j) => (j['lingering'] as List).first['scope'] = 'Not A Project',
        ),
        path: _weekly,
        field: 'lingering[0].scope',
      ),
      (
        name: '期日の段の区分が決まった値でない',
        files: _changed(
          fixtureFiles(),
          _weekly,
          (j) => j['dated'] = [
            {
              ...(j['lingering'] as List).first as Map,
              'due': '2026-11-20',
              'bucket': 'later',
            },
          ],
        ),
        path: _weekly,
        field: 'dated[0].bucket',
      ),
      (
        name: 'プロジェクトの停滞が真偽値でない',
        files: _changed(
          fixtureFiles(),
          _weekly,
          (j) => (j['projects'] as List).first['stale'] = 'yes',
        ),
        path: _weekly,
        field: 'projects[0].stale',
      ),
      (
        name: '確認待ちの件数がオブジェクトでない',
        files: _changed(fixtureFiles(), _weekly, (j) => j['inbox'] = []),
        path: _weekly,
        field: 'inbox',
      ),
      (
        name: '最後の見直しのIDの形が違う',
        files: _changed(
          fixtureFiles(),
          _weekly,
          (j) => j['last_review'] = {'id': 'WRV-x', 'on': '2026-11-20'},
        ),
        path: _weekly,
        field: 'last_review.id',
      ),
      (
        name: '見直す間隔が0日',
        files: _changed(fixtureFiles(), _weekly, (j) => j['interval_days'] = 0),
        path: _weekly,
        field: 'interval_days',
      ),
      (
        name: '見直す懸念の行がオブジェクトでない',
        files: _changed(fixtureFiles(), _weekly, (j) => j['concerns'] = ['x']),
        path: _weekly,
        field: 'concerns[0]',
      ),
      (
        name: '見直した記録の日付がない日',
        files: {
          ...fixtureFiles(),
          _wrv: jsonEncode({
            'schema_version': 1,
            'id': 'WRV-01M2DSFVQMH65989604KSVE1PV',
            'on': '2026-11-31',
            'created_at': '2026-11-22T00:00:00Z',
          }),
        },
        path: _wrv,
        field: 'on',
      ),
      (
        name: '推移の週の片付けた数がオブジェクトでない',
        files: _changed(
          fixtureFiles(),
          _flow,
          (j) => (j['weeks'] as List).first['closed'] = 1,
        ),
        path: _flow,
        field: 'weeks[0].closed',
      ),
      (
        name: '推移の増え続けた週の数が負',
        files: _changed(fixtureFiles(), _flow, (j) => j['growing_weeks'] = -1),
        path: _flow,
        field: 'growing_weeks',
      ),
      (
        name: 'いつかやるの一覧が配列でない',
        files: _changed(fixtureFiles(), _someday, (j) => j['entries'] = {}),
        path: _someday,
        field: 'entries',
      ),
      (
        name: 'いつかやるのアイデアのIDの形が違う',
        files: _changed(
          fixtureFiles(),
          _someday,
          (j) => j['entries'] = [
            {
              'kind': 'idea',
              'idea_id': 'IDEA-x',
              'summary': 'x',
              'path': '20_ideas/x.md',
              'since': '2026-11-01',
              'reviewed': '2026-11-01',
            },
          ],
        ),
        path: _someday,
        field: 'entries[0].idea_id',
      ),
      (
        name: 'いつかやるの見直しの対象が決まった値でない',
        files: {
          ...fixtureFiles(),
          _sdr: jsonEncode({
            'schema_version': 1,
            'id': 'SDR-01M2DSFVQMH65989604KSVE1PV',
            'created_at': '2026-11-22T00:00:00Z',
            'target': 'other',
            'target_id': 'x',
            'action': 'keep',
          }),
        },
        path: _sdr,
        field: 'target',
      ),
      () {
        final bad = check(
          'A',
          archivedAt: '2026-11-01T03:30:00Z',
          checkedAt: '2026-11-01T04:00:00Z',
        );
        final j = jsonDecode(bad.value) as Map<String, dynamic>;
        j['issues'] = ['読めないファイル'];
        return (
          name: '復元できたのに問題がある確認結果',
          files: {...fixtureFiles(), bad.key: jsonEncode(j)},
          path: bad.key,
          field: 'issues',
        );
      }(),
      () {
        final bad = check(
          'B',
          archivedAt: '2026-11-01T03:30:00Z',
          checkedAt: '2026-11-01T04:00:00Z',
        );
        final j = jsonDecode(bad.value) as Map<String, dynamic>;
        j['archive'] = '../vault.tar.gz';
        return (
          name: 'アーカイブの名前にフォルダーを含む確認結果',
          files: {...fixtureFiles(), bad.key: jsonEncode(j)},
          path: bad.key,
          field: 'archive',
        );
      }(),
      (
        name: '今週の気づきの根拠のメモが空',
        files: _changed(
          insightsFiles(),
          HubRepository.insightsPath,
          (j) => ((j['latest'] as Map)['items'] as List).first['sources'] = [],
        ),
        path: HubRepository.insightsPath,
        field: 'latest.items[0].sources',
      ),
      (
        name: '今週の気づきの項目のキーが重なる',
        files: _changed(insightsFiles(), HubRepository.insightsPath, (j) {
          final items = (j['latest'] as Map)['items'] as List;
          items[1]['key'] = items[0]['key'];
        }),
        path: HubRepository.insightsPath,
        field: 'latest.items[1].key',
      ),
      (
        name: '無効にした今週の気づきでも、一覧の形は確かめる',
        files: _changed(insightsFiles(), HubRepository.insightsPath, (j) {
          j['enabled'] = false;
          j['latest'] = 'x';
        }),
        path: HubRepository.insightsPath,
        field: 'latest',
      ),
    ];

void main() {
  group('読み手の関数', () {
    for (final c in _cases) {
      test(c.name, () {
        final record = JsonRecord(c.json);
        if (c.field == null) {
          expect(c.read(record), c.value);
        } else {
          expect(
            () => c.read(record),
            throwsA(
              isA<RecordFormatException>().having(
                (e) => e.field,
                'field',
                c.field,
              ),
            ),
          );
        }
      });
    }
  });

  test('JSONとして読めない・オブジェクトでない・版が違う本文は、欄なしか版の欄で投げる', () {
    Matcher field(String f) => throwsA(
      isA<RecordFormatException>().having((e) => e.field, 'field', f),
    );
    expect(() => JsonRecord.decode('{'), field(''));
    expect(() => JsonRecord.decode('[]'), field(''));
    expect(
      () => JsonRecord.versioned('{"schema_version":2}'),
      field('schema_version'),
    );
    expect(() => JsonRecord.versioned('{}'), field('schema_version'));
    expect(JsonRecord.versioned('{"schema_version":1,"a":"x"}').str('a'), 'x');
    // 例外の文言にも欄を入れる。
    expect(
      const RecordFormatException('a.b[0]', '文字列ではありません').toString(),
      '記録の形が違います: a.b[0]（文字列ではありません）',
    );
  });

  group('壊れた記録の注意に、形の違った欄を添える', () {
    for (final c in _broken) {
      test(c.name, () {
        final repo = HubRepository(fixture(c.files));
        expect(repo.problemPaths, contains(c.path));
        expect(repo.warnings, contains(_warning(c.path, c.field)));
      });
    }
  });

  test('対応前の本体が書かない段・知らない種類の行・形の合わないしまったアイデアでは、一覧を捨てない', () {
    var files = _changed(fixtureFiles(), _weekly, (j) {
      for (final key in [
        'progress_stale',
        'progress_stale_total',
        'undecided',
        'undecided_total',
        'undecided_days',
        'concerns',
        'concerns_total',
      ]) {
        j[key] = null;
      }
    });
    files = _changed(files, _someday, (j) {
      j['entries'] = [
        ...j['entries'] as List,
        {'kind': 'future-kind', 'id': 'x'},
      ];
      j['closed_ideas'] = [
        'x',
        {'idea_id': 'IDEA-x', 'action': 'start', 'on': '2026-11-01'},
        {
          'idea_id': 'IDEA-01M2DSFVQMH65989604KSVE1PV',
          'action': 'drop',
          'on': '2026-11-01',
        },
      ];
    });
    final before = HubRepository(fixture(fixtureFiles())).somedayEntries;
    final repo = HubRepository(fixture(files));
    expect(repo.warnings, isEmpty);
    expect(repo.somedayEntries, hasLength(before.length));
    expect(repo.weeklyReview!.progressStale, isEmpty);
    expect(repo.weeklyReview!.undecidedDays, greaterThan(0));
    expect(repo.closedIdeas.keys, ['IDEA-01M2DSFVQMH65989604KSVE1PV']);
  });

  test('無効にした今週の気づきは、最新の回の中身を確かめずに何も出さない', () {
    final files = _changed(insightsFiles(), HubRepository.insightsPath, (j) {
      j['enabled'] = false;
      ((j['latest'] as Map)['items'] as List).first['sources'] = [];
    });
    final repo = HubRepository(fixture(files));
    expect(repo.problemPaths, isNot(contains(HubRepository.insightsPath)));
    expect(repo.insights, isNull);
  });
}

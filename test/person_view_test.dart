import 'dart:convert';

import 'package:context_hub_client/core/intake_features.dart'
    show intakeFeaturesPath, unassignedScope;
import 'package:context_hub_client/core/next_list.dart' show NextRow;
import 'package:context_hub_client/core/person_view.dart';
import 'package:context_hub_client/core/record_list.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:flutter_test/flutter_test.dart';

import 'agenda_test.dart' show withPerson;
import 'fixtures.dart';
import 'item_detail_test.dart' show itemRecord;
import 'milestones_revisits_test.dart' show ulidId;
import 'next_list_test.dart' show waitMark;
import 'next_vault.dart';
import 'people_test.dart' show personFiles;
import 'record_vault.dart';
import 'work_records_test.dart' show projectId;

/// 1人の画面に並べるもの。画面は`person_page_test.dart`、人の定義の読み取りと依頼は`people_test.dart`が確かめる。

Map<String, Object?> _asked(String since, {String? who, String? due}) => {
  'promise': {
    'id': 'PROM-${'1' * 26}',
    'since': since,
    'person': ?(who == null ? 'tanaka' : null),
    'who': ?who,
  },
  if (due != null) ...dueMark(due),
};

const _talk = {
  'agenda': {'id': 'AGD-11111111111111111111111111', 'person': 'tanaka'},
};

/// 田中さん（呼び名は「田中」）の画面に並べるもの。
PersonView _view(Map<String, String> files, {Set<String> picked = const {}}) {
  final repo = HubRepository(nextSnapshot({...withPerson(const {}), ...files}));
  expect(repo.warnings, isEmpty);
  return PersonView.of(
    RecordBook.of(repo),
    repo.people['tanaka']!,
    now: nextNow,
    picked: picked,
  );
}

List<String> _texts(List<NextRow> rows) => [for (final r in rows) r.text];

/// 項目への記録1件。[n]は記録の番号、[key]は項目のキーの最初の文字。
MapEntry<String, String> _mark(
  String kind,
  int n,
  String key,
  int day,
  Map<String, Object?> fields, {
  String text = '見積もりを返す',
  String section = 'next',
}) => itemRecord(
  kind == 'PROM' ? 'item-promises' : 'item-resolutions',
  ulidId(kind, n),
  key * 64,
  '2026-11-${'$day'.padLeft(2, '0')}T03:00:00Z',
  {'text': text, ...fields},
  section: section,
);

MapEntry<String, String> _promise(
  int n,
  String key,
  int day, {
  String text = '見積もりを返す',
  String? who,
  bool off = false,
}) => _mark('PROM', n, key, day, text: text, {
  'promise': off
      ? null
      : {
          'since': '2026-11-01',
          'person': ?(who == null ? 'tanaka' : null),
          'who': ?who,
        },
});

MapEntry<String, String> _closed(
  int n,
  String key,
  int day, {
  String text = '見積もりを返す',
  bool reopen = false,
}) => _mark('RES', n, key, day, text: text, {
  'action': reopen ? 'reopen' : 'resolve',
});

void main() {
  test('頼まれていること・次に話すこと・残っていることに分け、1つの行は1か所にだけ出す', () {
    final view = _view(
      nextVault([
        Seed('期日のない頼まれごと', marks: _asked('2026-11-10')),
        Seed('先に頼まれたこと', marks: _asked('2026-11-01')),
        Seed('近い頼まれごと', marks: _asked('2026-11-12', due: '2026-12-05')),
        Seed('過ぎた頼まれごと', marks: _asked('2026-11-20', due: '2026-11-28')),
        Seed('田中さん（営業）と書いた頼まれごと', marks: _asked('2026-11-15', who: '田中さん（営業）')),
        const Seed('田中さんと予算を話す', marks: _talk),
        Seed('田中さんに頼まれてもいる話', marks: {..._asked('2026-11-11'), ..._talk}),
        const Seed('田中さんに電話する'),
        Seed('見本の返事', marks: waitMark('2026-11-20', who: '田中部長')),
        const Seed('田中さんに誰が説明するか', kind: SeedKind.question),
        const Seed('田中さんに本を返す', project: unassignedScope),
        const Seed('田中さんの資料を読む', kind: SeedKind.summary),
        const Seed('田中さんの返事の決め方', kind: SeedKind.open),
        const Seed('関わりのない用事'),
      ]),
    );
    // 期日を過ぎたもの→期日の近い順→期日のないものは、頼まれた日の古い順。
    expect(_texts(view.promised), [
      '過ぎた頼まれごと',
      '近い頼まれごと',
      '先に頼まれたこと',
      '期日のない頼まれごと',
      '田中さんに頼まれてもいる話',
      '田中さん（営業）と書いた頼まれごと',
    ]);
    expect(_texts(view.agenda), ['田中さんと予算を話す']);
    // 返事を待っているものが先。AIが拾っただけの行（やることの候補）は出さない。
    expect(view.others.first.text, '見本の返事');
    expect(_texts(view.others).toSet(), {
      '見本の返事',
      '田中さんに電話する',
      '田中さんに本を返す',
      '田中さんに誰が説明するか',
      '田中さんの返事の決め方',
    });
    expect(view.others, hasLength(5));
  });

  test('休んでいるプロジェクトの項目と「いつかやる」も残っていることに出し、終わったプロジェクトのものは出さない', () {
    final files = nextVault(
      const [
        Seed(
          '田中さんと旅行に行く',
          marks: {
            'someday': {
              'id': 'SMD-11111111111111111111111111',
              'since': '2026-09-01',
              'reviewed': '2026-09-01',
            },
          },
        ),
        Seed('休んでいる件を田中さんに聞く', project: 'resting'),
        Seed('休んでいる件の、田中さんの話', project: 'resting', kind: SeedKind.summary),
        Seed('終わった件を田中さんに聞く', project: 'over'),
      ],
      projects: {
        'resting': (title: '休んでいる件', moved: '2026-10-01T09:00:00+09:00'),
        'over': (title: '終わった件', moved: '2026-10-01T09:00:00+09:00'),
      },
    );
    for (final (id, status) in [('resting', 'paused'), ('over', 'done')]) {
      final path = '10_projects/$id/project.md';
      files[path] = files[path]!.replaceFirst(
        'status: active',
        'status: $status',
      );
      expect(files[path], contains('status: $status'));
    }
    final view = _view(files);
    expect(_texts(view.others).toSet(), {'田中さんと旅行に行く', '休んでいる件を田中さんに聞く'});
    // AIが拾っただけの行でも、今日やることに選んでいれば、本人のものとして出す。
    final item = view.others
        .firstWhere((r) => r.scope == 'resting')
        .project!
        .nowItems
        .firstWhere((i) => i.text.contains('田中さんの話'));
    expect(
      _texts(_view(files, picked: {item.key}).others),
      contains('休んでいる件の、田中さんの話'),
    );
  });

  test('「やることにする」のない古い本体では、AIの行も残っていることに出す', () {
    final files = nextVault(const [Seed('田中さんの資料を読む', kind: SeedKind.summary)]);
    expect(_view(files).others, isEmpty);
    final features =
        jsonDecode(files[intakeFeaturesPath]!) as Map<String, dynamic>;
    files[intakeFeaturesPath] = jsonEncode({
      ...features,
      'capture_kinds': [
        for (final kind in features['capture_kinds'] as List)
          if (kind != 'action') kind,
      ],
    });
    expect(_texts(_view(files).others), ['田中さんの資料を読む']);
  });

  test('名前か呼び名の出てくる記録を新しい順に集め、[[ ]] で指したメモも入れる', () {
    final files = withMemoList(withoutMemos(), [
      const Memo(
        1,
        '田中さんから電話があった',
        at: '2026-11-10T03:00:00Z',
        project: projectId,
      ),
      const Memo(2, '関わりのないメモ', at: '2026-11-11T03:00:00Z'),
      const Memo(
        3,
        'ＴＡＮＡＫＡに送った',
        at: '2026-11-12T03:00:00Z',
        work: true,
        project: projectId,
      ),
      const Memo(4, '佐藤さんに会った', at: '2026-11-13T03:00:00Z'),
      const Memo(5, '田中さんに会った', at: '2026-11-13T04:00:00Z', edits: 4),
      const Memo(6, '田中さんに頼む', at: '2026-11-14T03:00:00Z'),
      const Memo(7, '鈴木さんに頼む', at: '2026-11-14T04:00:00Z', edits: 6),
      const Memo(8, '前の名前で書いたメモ', at: '2026-11-15T03:00:00Z'),
    ]);
    final linked = HubRepository(fixture(files)).records.values
        .firstWhere((r) => r.sourceId == ulidId('IN', 8))
        .sourceId;
    final view = _view({
      ...files,
      ...personFiles(aliases: ['田中', 'tanaka']),
      '90_system/record-links.json': jsonEncode({
        'schema_version': 1,
        'links': [
          {'from': linked, 'kind': 'person', 'id': 'tanaka', 'text': '田中（旧姓）'},
        ],
        'links_total': 1,
        'unresolved': <Object?>[],
        'unresolved_total': 0,
      }),
      ...Map.fromEntries([
        _closed(1, 'a', 16, text: '田中さんに返事をする'),
        _mark('RES', 2, 'b', 17, text: '誰に頼むか', section: 'open', {
          'action': 'resolve',
          'decided': {'text': '田中さんに頼む'},
        }),
        _closed(3, 'c', 18, text: '水をやる'),
      ]),
    });
    // 決めたことは、答えだけに名前が出てきても入れる。編集したメモは、いまの文で見る。
    expect(
      [for (final e in view.records) (e.kind, e.text)],
      [
        (RecordKind.decided, '田中さんに頼む'),
        (RecordKind.done, '田中さんに返事をする'),
        (RecordKind.memo, '前の名前で書いたメモ'),
        (RecordKind.memo, '田中さんに会った'),
        (RecordKind.work, 'ＴＡＮＡＫＡに送った'),
        (RecordKind.memo, '田中さんから電話があった'),
      ],
    );
    expect(view.lastDay, '2026-11-17');
    expect(
      [for (final p in view.projects) (p.project.id, p.count)],
      [(projectId, 4)],
    );
  });

  group('返したこと', () {
    List<String> returned(List<MapEntry<String, String>> records) => [
      for (final e in _view({
        ...fixtureFiles(),
        ...Map.fromEntries(records),
      }).returned)
        e.id,
    ];
    String done(int n) => 'done:${ulidId('RES', n)}';

    test('頼まれた印を付けたまま片付けたものを、新しい順に並べる', () {
      expect(
        returned([
          _promise(1, 'a', 2),
          _closed(1, 'a', 5),
          _promise(2, 'b', 3, text: '資料を送る', who: '田中さん（営業）'),
          _closed(2, 'b', 6, text: '資料を送る'),
          // 別の人に頼まれたこと。
          _promise(3, 'c', 3, text: '鍵を返す', who: '佐藤さん'),
          _closed(3, 'c', 7, text: '鍵を返す'),
          // 頼まれていないもの。
          _closed(4, 'd', 8, text: '水をやる'),
        ]),
        [done(2), done(1)],
      );
    });

    test('片付ける前に印を外したものと、元に戻したものは出さない', () {
      expect(
        returned([
          _promise(1, 'a', 2),
          _promise(2, 'a', 3, off: true),
          _closed(1, 'a', 5),
        ]),
        isEmpty,
      );
      expect(
        returned([
          _promise(1, 'a', 2),
          _closed(1, 'a', 5),
          _closed(2, 'a', 6, reopen: true),
        ]),
        isEmpty,
      );
      // 片付けた後に付けた印では、返したことにしない。
      expect(returned([_closed(1, 'a', 5), _promise(1, 'a', 6)]), isEmpty);
    });

    test('作業の記録でキーが変わっても引き継ぐ。同じ文の別の項目の印は使わない', () {
      // 同じ欄の同じ文なら、キーが変わっても同じもの。
      expect(returned([_promise(1, 'a', 2), _closed(1, 'b', 5)]), [done(1)]);
      // 欄が違う。
      expect(
        returned([
          _promise(1, 'a', 2),
          _mark('RES', 1, 'b', 5, section: 'open', const {'action': 'resolve'}),
        ]),
        isEmpty,
      );
      // 先に片付いた項目の印。
      expect(
        returned([_promise(1, 'a', 2), _closed(1, 'a', 4), _closed(2, 'b', 5)]),
        [done(1)],
      );
      // 今も一覧にある項目の印。
      final item = HubRepository(fixture(fixtureFiles()))
          .projects[projectId]!
          .nowItems
          .first;
      expect(
        returned([
          itemRecord(
            'item-promises',
            ulidId('PROM', 1),
            item.key,
            '2026-11-02T03:00:00Z',
            {
              'text': item.text,
              'input_id': item.inputId,
              'promise': {'since': '2026-11-01', 'person': 'tanaka'},
            },
          ),
          _closed(1, 'b', 5, text: item.text),
        ]),
        isEmpty,
      );
    });
  });
}

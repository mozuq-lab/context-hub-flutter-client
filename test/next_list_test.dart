import 'dart:convert';

import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/next_list.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:flutter_test/flutter_test.dart';

import 'next_vault.dart';

NextList listOf(
  Map<String, String> files, {
  String section = 'next',
  NextFilter filter = const NextFilter(),
  Set<String> picked = const {},
}) {
  final repo = HubRepository(nextSnapshot(files));
  expect(repo.warnings, isEmpty);
  return nextListOf(
    repo,
    section: section,
    now: nextNow,
    filter: filter,
    picked: picked,
  );
}

List<String> texts(Iterable<NextRow> rows) => [for (final r in rows) r.text];

Map<String, Object?> waitMark(String since, {String? review, String? who}) => {
  'waiting': {'id': 'WAIT-${'1' * 26}', 'since': since, 'who': ?who},
  if (review != null) ...dueMark(null, review: review),
};
const doing = {
  'progress': {
    'id': 'PROG-11111111111111111111111111',
    'since': '2026-11-20',
    'updated': '2026-11-25',
  },
};
const someday = {
  'someday': {
    'id': 'SMD-11111111111111111111111111',
    'since': '2026-11-01',
    'reviewed': '2026-11-01',
  },
};
const delegated = {
  'delegation': {
    'id': 'DELEG-11111111111111111111111111',
    'since': '2026-11-22',
    'to': 'Codex',
  },
};
const promised = {
  'promise': {
    'id': 'PROM-11111111111111111111111111',
    'since': '2026-11-22',
    'who': '田中',
  },
};
const daily = {'unit': 'day', 'every': 1};

void main() {
  test('本人のものだけをまん中に並べ、AIが拾った行は候補に分ける', () {
    final list = listOf(
      nextVault(const [
        Seed('本人が足した行動'),
        Seed('作業要約の次の一手', kind: SeedKind.summary, day: 3),
        Seed('AIの提案', kind: SeedKind.proposal, day: 5),
        Seed('未確認の読み取り', kind: SeedKind.unverified, day: 4),
        Seed('まだ決めていないこと', kind: SeedKind.open),
        Seed('未定の行動', project: unassignedScope),
        Seed('未定のメモ', project: unassignedScope, kind: SeedKind.summary, day: 6),
        Seed(
          '未定の提案',
          project: unassignedScope,
          kind: SeedKind.proposal,
          day: 2,
        ),
      ]),
    );
    expect(texts(list.projects.single.rows), ['本人が足した行動']);
    expect(texts(list.unassigned), ['未定の行動']);
    expect(list.count, 2);
    // 候補は新しいメモの順。元の行を指していて、「やることに確定」できる。
    expect(texts(list.candidates), [
      '未定のメモ',
      'AIの提案',
      '未確認の読み取り',
      '作業要約の次の一手',
      '未定の提案',
    ]);
    expect(
      list.candidates.every((r) => r.candidate && r.source != null),
      isTrue,
    );
    expect(list.candidates.map((r) => r.memoId), [
      seedInput(6),
      seedInput(2),
      seedInput(3),
      seedInput(1),
      seedInput(7),
    ]);
    // 名前は重ならず、名前から行を引ける。
    final ids = [for (final r in list.rows) r.id];
    expect(ids.toSet().length, ids.length);
    expect(list.find(ids.last)?.text, '未定の提案');
    expect(list.find('なし'), isNull);
    expect(list.empty, isEmpty);
  });

  test('候補でも、本人が印を付けた行・今日の3つに選んだ行は、まん中に並べる', () {
    final seeds = [
      Seed('期日を付けた読み取り', kind: SeedKind.summary, marks: dueMark('2026-12-03')),
      const Seed('今日やる読み取り', kind: SeedKind.summary),
      const Seed('まだの読み取り', kind: SeedKind.summary),
      const Seed('未定の読み取り', project: unassignedScope, kind: SeedKind.summary),
    ];
    // 項目一覧の印は、プロジェクト未定のAIの行には付かない。今日の3つは端末だけの印なので、どちらにも効く。
    final list = listOf(
      nextVault(seeds),
      picked: {seedKey(seeds, 1), seedKey(seeds, 3)},
    );
    expect(texts(list.due), ['期日を付けた読み取り']);
    expect(texts(list.projects.single.rows), ['今日やる読み取り']);
    expect(texts(list.unassigned), ['未定の読み取り']);
    expect(texts(list.candidates), ['まだの読み取り']);
    expect(list.count, 3);
  });

  test('「やることに確定」に対応していない本体では、候補に分けずに全部を並べる', () {
    final files = nextVault(const [
          Seed('作業要約の次の一手', kind: SeedKind.summary),
          Seed('AIの提案', kind: SeedKind.proposal),
        ]),
        features = jsonDecode(files[intakeFeaturesPath]!) as Map;
    features['capture_kinds'] = ['memo', 'work-summary'];
    final list = listOf({...files, intakeFeaturesPath: jsonEncode(features)});
    expect(texts(list.projects.single.rows), ['作業要約の次の一手']);
    expect(list.candidates, isEmpty);
    expect(list.count, 1);
  });

  test('1つの行を1つのまとまりにだけ入れ、決まった順に並べる', () {
    final seeds = [
      Seed('来週の期日', marks: dueMark('2026-12-10')),
      Seed('明日の期日', marks: dueMark('2026-12-02')),
      Seed('過ぎた期日', marks: dueMark('2026-11-28')),
      Seed('今日の必ず', marks: dueMark('2026-12-01', firmness: 'firm')),
      Seed('過ぎた目安', marks: dueMark('2026-11-27', firmness: 'soft')),
      const Seed('取りかかり中', marks: doing),
      Seed('取りかかり中で期日もある', marks: {...doing, ...dueMark('2026-12-05')}),
      Seed('返事を待つ', marks: waitMark('2026-11-26', who: '佐藤')),
      Seed('待って見直す日が来た', marks: waitMark('2026-11-20', review: '2026-12-01')),
      const Seed('AIに任せた', marks: delegated),
      Seed('頼まれた', marks: {...promised, ...dueMark('2026-12-04')}),
      Seed('毎日の定例', marks: dueMark('2026-12-02', repeat: daily)),
      Seed('休ませている', marks: dueMark(null, review: '2026-12-20')),
      const Seed('いつかやる', marks: someday),
      const Seed('ふつうの行動'),
    ];
    final list = listOf(nextVault(seeds));
    // 「必ず」の今日・期限切れを先頭に、残りは期日の近い順。
    expect(texts(list.due), ['今日の必ず', '過ぎた期日', '明日の期日', '来週の期日']);
    expect(texts(list.softLate), ['過ぎた目安']);
    expect(texts(list.progress), ['取りかかり中', '取りかかり中で期日もある']);
    expect(texts(list.waiting), ['AIに任せた', '返事を待つ']);
    expect(texts(list.checks), ['待って見直す日が来た']);
    expect(texts(list.promised), ['頼まれた']);
    expect(texts(list.routines), ['毎日の定例']);
    expect(texts(list.resting), ['休ませている']);
    expect(texts(list.projects.single.rows), ['ふつうの行動']);
    expect(list.someday, 1);
    // 連絡待ちと「いつかやる」は件数に入れない。
    expect(list.count, seeds.length - 3);
    // 日の帯には、待っているものと休ませている項目を除く、期日のある行を出す。過ぎたものは今日に含める。
    expect(texts(list.datedOn('2026-12-01')), ['過ぎた目安', '過ぎた期日', '今日の必ず']);
    expect(texts(list.datedOn('2026-12-02')), ['明日の期日', '毎日の定例']);
    expect(texts(list.datedOn('2026-12-05')), ['取りかかり中で期日もある']);
    expect(list.datedAfter(14), isEmpty);
    expect(texts(list.datedAfter(7)), ['来週の期日']);
  });

  test('先に済ませることが残っていれば待っているものへ、片付いたら取りかかれる項目へ入れる', () {
    final seeds = <Seed>[const Seed('先にする'), const Seed('あとでする')];
    Map<String, String> vault({required bool done}) {
      final all = [
        Seed(
          '先にする',
          marks: done
              ? {
                  'resolution': {
                    'id': 'RES-${'1' * 26}',
                    'at': '2026-11-30T00:00:00.000Z',
                    'source': 'cli',
                  },
                }
              : const {},
        ),
        Seed(
          'あとでする',
          marks: {
            'after': {
              'id': 'BLK-${'1' * 26}',
              'items': [
                {
                  'project_id': 'context-hub',
                  'item_key': seedKey(seeds, 0),
                  'section': 'next',
                  'text': '先にする',
                  'input_id': seedInput(0),
                },
              ],
            },
          },
        ),
      ];
      return nextVault(all);
    }

    final blocked = listOf(vault(done: false));
    expect(texts(blocked.waiting), ['あとでする']);
    expect(blocked.ready, isEmpty);
    expect(blocked.count, 2);
    final ready = listOf(vault(done: true));
    expect(texts(ready.ready), ['あとでする']);
    expect(ready.waiting, isEmpty);
  });

  test('動いているプロジェクトと止まっているプロジェクトを分け、何もないプロジェクトを挙げる', () {
    final list = listOf(
      nextVault(
        const [
          Seed('いまの作業'),
          Seed('止まった作業', project: 'garden'),
          Seed('読み取りだけ', project: 'house', kind: SeedKind.summary),
        ],
        projects: const {
          'garden': (title: '庭の手入れ', moved: '2026-11-10T09:00:00+09:00'),
          'house': (title: '家の修理', moved: '2026-11-27T09:00:00+09:00'),
          'trip': (title: '旅行', moved: '2026-11-26T09:00:00+09:00'),
        },
      ),
    );
    expect([for (final p in list.projects) p.project.id], ['context-hub']);
    expect([for (final p in list.stale) p.project.id], ['garden']);
    // 候補があるプロジェクトは「次の一手がない」に入れない。
    expect([for (final p in list.empty) p.id], ['trip']);
  });

  test('手間・札・日で絞り込み、札の件数は、選んだときに並ぶ件数と同じにする', () {
    final seeds = [
      const Seed(
        '短くて家で',
        marks: {
          'effort': 'quick',
          'contexts': ['家'],
        },
      ),
      const Seed(
        '短くて外で',
        marks: {
          'effort': 'quick',
          'contexts': ['外出先'],
        },
      ),
      Seed(
        '1時間で家で',
        marks: {
          'effort': 'hour',
          'contexts': ['家'],
          ...dueMark('2026-12-03'),
        },
      ),
      const Seed('目安も札もない'),
      // いま手を付けられないものは、数えず、出さない。
      Seed(
        '待っている',
        marks: {
          'effort': 'quick',
          'contexts': ['家'],
          ...waitMark('2026-11-25'),
        },
      ),
      Seed(
        '休ませている',
        marks: {
          'effort': 'quick',
          ...dueMark(null, review: '2026-12-20'),
        },
      ),
      Seed(
        '見直す日が来た返事待ち',
        marks: {
          'effort': 'quick',
          ...waitMark('2026-11-20'),
          ...dueMark(null, review: '2026-12-01'),
        },
      ),
    ];
    final files = nextVault(seeds), all = listOf(files);
    expect(texts(all.checks), ['見直す日が来た返事待ち']);
    expect(all.efforts, {'quick': 2, 'hour': 3, 'none': 1});
    expect(all.contexts, {'家': 2, '外出先': 1, contextFilterNone: 1});
    for (final MapEntry(key: effort, value: count) in all.efforts.entries) {
      final list = listOf(files, filter: NextFilter(effort: effort));
      expect(list.matched, count, reason: effort);
      expect(list.waiting, isEmpty);
      expect(list.checks, isEmpty);
      expect(list.resting, isEmpty);
      // 見出しの件数は絞り込みで変えない。
      expect(list.count, all.count);
    }
    final both = listOf(
      files,
      filter: const NextFilter(effort: 'quick', context: '家'),
    );
    expect(texts(both.projects.single.rows), ['短くて家で']);
    expect(both.matched, 1);
    // ほかの絞り込みを当てたまま、その札を選んだときの件数。
    expect(both.efforts, {'quick': 1, 'hour': 2, 'none': 0});
    expect(both.contexts, {'家': 1, '外出先': 1, contextFilterNone: 0});
    // 日を選ぶと、その日が期日の行だけにする。
    final day = listOf(files, filter: const NextFilter(day: '2026-12-03'));
    expect(texts(day.due), ['1時間で家で']);
    expect(day.projects, isEmpty);
    expect(day.matched, 1);
    // 目安も札も使っていなければ、札を出さない。
    final plain = listOf(nextVault(const [Seed('印のない行動')]));
    expect(plain.efforts, isEmpty);
    expect(plain.contexts, isEmpty);
  });

  test('日を選んだときは、次の回を待つ定例や任せたものも、その日が期日なら出す', () {
    final files = nextVault([
      Seed('毎日の定例', marks: dueMark('2026-12-02', repeat: daily)),
      Seed('任せた', marks: {...delegated, ...dueMark('2026-12-02')}),
      Seed('別の日', marks: dueMark('2026-12-04')),
    ]);
    final list = listOf(files, filter: const NextFilter(day: '2026-12-02'));
    expect(texts(list.routines), ['毎日の定例']);
    expect(texts(list.waiting), ['任せた']);
    expect(list.due, isEmpty);
    expect(list.matched, 2);
    // 目安の絞り込みでは出さない。
    final effort = listOf(files, filter: const NextFilter(effort: 'none'));
    expect(effort.routines, isEmpty);
    expect(effort.waiting, isEmpty);
  });

  test('未解決には本人の問いとAIの読み取りを並べ、次の一手の「未確認」は候補に出す', () {
    final files = nextVault(const [
      Seed('自分で足した問い', kind: SeedKind.question),
      Seed('未解決の読み取り', kind: SeedKind.open),
      Seed('次の一手の読み取り', kind: SeedKind.unverified),
      Seed('行動'),
    ]);
    final open = listOf(files, section: 'open');
    expect(texts(open.projects.single.rows), ['自分で足した問い', '未解決の読み取り']);
    expect(open.count, 2);
    expect(open.candidates, isEmpty);
    expect(texts(listOf(files).candidates), ['次の一手の読み取り']);
    // 未解決の行を引き取れない本体では、未解決に残す。
    final features = jsonDecode(files[intakeFeaturesPath]!) as Map;
    features['action_from_sections'] = ['next'];
    final old = {...files, intakeFeaturesPath: jsonEncode(features)};
    expect(listOf(old, section: 'open').count, 3);
    expect(listOf(old).candidates, isEmpty);
  });

  test('未解決の欄の、待っているもの・頼まれたことは、次の一手の画面にもまとめる（件数には入れない）', () {
    final files = nextVault([
      Seed('返事を待つ問い', kind: SeedKind.question, marks: waitMark('2026-11-26')),
      const Seed('頼まれた問い', kind: SeedKind.question, marks: promised),
      const Seed('ふつうの問い', kind: SeedKind.question),
    ]);
    final list = listOf(files);
    expect(texts(list.waiting), ['返事を待つ問い']);
    expect(texts(list.promised), ['頼まれた問い']);
    expect(list.waiting.single.question, isTrue);
    expect(list.count, 0);
    expect(listOf(files, section: 'open').count, 2);
  });

  test('同じ行は、読み直しても同じ名前になる', () {
    const seeds = [
      Seed('行動'),
      Seed('提案', kind: SeedKind.proposal),
      Seed('未定のメモ', project: unassignedScope, kind: SeedKind.summary),
    ];
    List<String> ids(Map<String, String> files) => [
      for (final r in listOf(files).rows) r.id,
    ];
    final files = nextVault(seeds);
    expect(ids(files), ids(nextVault(seeds)));
    expect(
      ids(files).first,
      nextItemId(
        'context-hub',
        digest('context-hub\nnext\n${seedInput(0)}\n行動'),
      ),
    );
  });
}

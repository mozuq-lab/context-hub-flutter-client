import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/core/repository.dart';

import 'fixtures.dart';

/// 項目の印の記録（`90_system/item-*/`）の種類ごとの読み取り。
/// [field]は記録が必ず持つ欄（期日・手間・定例の「そのまま」は持たなくてよい）、[valid]は欄の正しい値、
/// [invalid]は形式に合わない値、[latest]は項目ごとの最新の記録IDを返す公開の名前（覚えない種類はnull）。
typedef MarkCase = ({
  String dir,
  String prefix,
  String? field,
  Map<String, Object?> valid,
  Map<String, Object?> invalid,
  String? Function(HubRepository repo, String key)? latest,
});

final List<MarkCase> markCases = [
  (
    dir: 'item-schedules',
    prefix: 'SCH',
    field: null,
    valid: {'due': '2026-12-01', 'review_after': null},
    invalid: {'due': '2026-13-45'},
    latest: (repo, key) => repo.latestScheduleIdFor(key),
  ),
  (
    dir: 'item-efforts',
    prefix: 'EFF',
    field: null,
    valid: {'effort': 'hour'},
    invalid: {'effort': 'week'},
    latest: (repo, key) => repo.latestEffortIdFor(key),
  ),
  (
    dir: 'item-contexts',
    prefix: 'CTX',
    field: 'contexts',
    valid: {
      'contexts': ['家'],
    },
    invalid: {'contexts': '家'},
    latest: (repo, key) => repo.latestContextIdFor(key),
  ),
  (
    dir: 'item-references',
    prefix: 'IREF',
    field: 'references',
    valid: {'references': null},
    invalid: {
      'references': [{}],
    },
    latest: (repo, key) => repo.latestItemReferenceIdFor(key),
  ),
  (
    dir: 'item-steps',
    prefix: 'STP',
    field: 'steps',
    valid: {'steps': null},
    invalid: {'steps': 'x'},
    latest: (repo, key) => repo.latestStepsIdFor(key),
  ),
  (
    dir: 'item-blocks',
    prefix: 'BLK',
    field: 'after',
    valid: {'after': null},
    invalid: {'after': []},
    latest: (repo, key) => repo.latestBlocksIdFor(key),
  ),
  (
    dir: 'item-waits',
    prefix: 'WAIT',
    field: 'waiting',
    valid: {
      'waiting': {'since': '2026-11-20'},
    },
    invalid: {
      'waiting': {'since': 'x'},
    },
    latest: (repo, key) => repo.latestWaitIdFor(key),
  ),
  (
    dir: 'item-agendas',
    prefix: 'AGD',
    field: 'person',
    valid: {'person': null},
    invalid: {'person': '田中'},
    latest: (repo, key) => repo.latestAgendaIdFor(key),
  ),
  (
    dir: 'item-round-keeps',
    prefix: 'RKP',
    field: null,
    valid: {},
    invalid: {'item_key': 1},
    latest: null,
  ),
  (
    dir: 'item-progress',
    prefix: 'PROG',
    field: 'progress',
    valid: {
      'progress': {'since': '2026-11-20'},
    },
    invalid: {
      'progress': {'since': 'x'},
    },
    latest: (repo, key) => repo.latestProgressIdFor(key),
  ),
  (
    dir: 'item-somedays',
    prefix: 'SMD',
    field: 'someday',
    valid: {
      'someday': {'since': '2026-11-20'},
    },
    invalid: {
      'someday': {'since': 'x'},
    },
    latest: (repo, key) => repo.latestSomedayIdFor(key),
  ),
  (
    dir: 'item-milestones',
    prefix: 'IMS',
    field: 'milestone',
    valid: {'milestone': 'MS-01KB0000000000000000000001'},
    invalid: {'milestone': 'IMS-01KB0000000000000000000001'},
    latest: (repo, key) => repo.latestItemMilestoneIdFor(key),
  ),
  (
    dir: 'item-promises',
    prefix: 'PROM',
    field: 'promise',
    valid: {
      'promise': {'since': '2026-11-20', 'who': '山田さん'},
    },
    invalid: {
      'promise': {'since': 'x', 'who': '山田さん'},
    },
    latest: (repo, key) => repo.latestPromiseIdFor(key),
  ),
  (
    dir: 'item-delegations',
    prefix: 'DELEG',
    field: 'delegation',
    valid: {
      'delegation': {'since': '2026-11-20', 'to': 'Claude Code'},
    },
    invalid: {
      'delegation': {'since': 'x'},
    },
    latest: (repo, key) => repo.latestDelegationIdFor(key),
  ),
  (
    dir: 'item-questions',
    prefix: 'QST',
    field: 'question',
    valid: {
      'question': {
        'ask_id': 'QST-01KB0000000000000000000001',
        'state': 'open',
        'text': '税込みで書きますか',
        'asked_on': '2026-11-20',
      },
    },
    invalid: {
      'question': {
        'ask_id': 'QST-01KB0000000000000000000001',
        'state': 'answered',
        'text': '税込みで書きますか',
        'asked_on': '2026-11-20',
      },
    },
    latest: (repo, key) => repo.latestQuestionIdFor(key),
  ),
  (
    dir: 'item-options',
    prefix: 'OPT',
    field: 'options',
    valid: {
      'options': {
        'since': '2026-11-20',
        'list': [
          {'label': '直接渡す'},
          {'label': '郵送する'},
        ],
      },
    },
    invalid: {
      'options': {'since': 'x', 'list': []},
    },
    latest: (repo, key) => repo.latestOptionsIdFor(key),
  ),
];

/// 先頭の[prefix]と、末尾が[n]の記録ID（ULIDの文字だけを使う）。
String markId(String prefix, int n) =>
    '$prefix-01KB${n.toString().padLeft(22, '0')}';

const itemKey =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

String markPath(MarkCase c, String id) => '90_system/${c.dir}/$id.json';

/// 本体が書く形の記録。[extra]で欄を足す・上書きする（nullの値も欄として残す）。
String markRecord(String id, Map<String, Object?> extra) => jsonEncode({
  'schema_version': 1,
  'id': id,
  'item_key': itemKey,
  'created_at': '2026-12-01T00:00:00.000Z',
  ...extra,
});

void main() {
  for (final c in markCases) {
    group('${c.dir} の記録', () {
      test('正しい記録は読め、項目ごとに名前の新しい記録を最新とする', () {
        final older = markId(c.prefix, 1), newer = markId(c.prefix, 2);
        // 名前の新しい記録を先に並べても、最新は名前で決まる。
        final repo = HubRepository(
          fixture({
            ...fixtureFiles(),
            markPath(c, newer): markRecord(newer, c.valid),
            markPath(c, older): markRecord(older, c.valid),
          }),
        );
        expect(repo.problemPaths, isNot(contains(markPath(c, older))));
        expect(repo.problemPaths, isNot(contains(markPath(c, newer))));
        if (c.latest != null) expect(c.latest!(repo, itemKey), newer);
      });

      test('形式に合わない記録は注意に出し、最新には数えない', () {
        final good = markId(c.prefix, 1);
        final broken = <String, String>{
          // 欄の値が正しくない
          markPath(c, markId(c.prefix, 3)): markRecord(markId(c.prefix, 3), {
            ...c.valid,
            ...c.invalid,
          }),
          // ファイル名と記録のIDが違う
          markPath(c, markId(c.prefix, 4)): markRecord(
            markId(c.prefix, 5),
            c.valid,
          ),
          // 版が違う
          markPath(c, markId(c.prefix, 6)): markRecord(markId(c.prefix, 6), {
            ...c.valid,
            'schema_version': 2,
          }),
          // 作成日時がない
          markPath(c, markId(c.prefix, 7)): markRecord(markId(c.prefix, 7), {
            ...c.valid,
            'created_at': null,
          }),
          // 項目キーがない
          markPath(c, markId(c.prefix, 8)): markRecord(markId(c.prefix, 8), {
            ...c.valid,
            'item_key': null,
          }),
          // JSONとして読めない
          markPath(c, markId(c.prefix, 9)): '{',
          // 必ず持つ欄がない
          if (c.field != null)
            markPath(c, markId(c.prefix, 10)): _withoutField(
              markRecord(markId(c.prefix, 10), c.valid),
              c.field!,
            ),
        };
        final repo = HubRepository(
          fixture({
            ...fixtureFiles(),
            markPath(c, good): markRecord(good, c.valid),
            ...broken,
          }),
        );
        for (final path in broken.keys) {
          expect(repo.problemPaths, contains(path), reason: path);
        }
        expect(repo.problemPaths, isNot(contains(markPath(c, good))));
        if (c.latest != null) expect(c.latest!(repo, itemKey), good);
      });

      test('別の種類の名前のファイルと、ほかの置き場のファイルは読まない', () {
        final other = c.prefix == 'SCH' ? 'EFF' : 'SCH';
        final stray = markPath(c, markId(other, 1)),
            nested = '90_system/${c.dir}/old/${markId(c.prefix, 1)}.json',
            text = '90_system/${c.dir}/${markId(c.prefix, 1)}.md';
        final repo = HubRepository(
          fixture({...fixtureFiles(), stray: '{', nested: '{', text: '{'}),
        );
        expect(repo.problemPaths, isNot(contains(stray)));
        expect(repo.problemPaths, isNot(contains(nested)));
        expect(repo.problemPaths, isNot(contains(text)));
        if (c.latest != null) expect(c.latest!(repo, itemKey), isNull);
      });
    });
  }
  test('読めない記録の注意は、種類の一覧の順に、種類の中ではファイルの順に出す', () {
    // ファイルの並びは種類の一覧と逆にし、種類の中では名前の新しい順にする。
    final paths = [
      for (final c in markCases.reversed)
        for (final n in [2, 1]) markPath(c, markId(c.prefix, n)),
    ];
    final repo = HubRepository(
      fixture({...fixtureFiles(), for (final path in paths) path: '{'}),
    );
    final order = [
      for (final w in repo.warnings)
        for (final path in paths)
          if (w.startsWith('$path:')) path,
    ];
    expect(order, [
      for (final c in markCases)
        for (final n in [2, 1]) markPath(c, markId(c.prefix, n)),
    ]);
  });
}

String _withoutField(String body, String field) {
  final m = jsonDecode(body) as Map<String, dynamic>..remove(field);
  return jsonEncode(m);
}

import 'dart:convert';

import 'package:context_hub_client/core/intake_features.dart'
    show unassignedScope;
import 'package:context_hub_client/core/next_list.dart' show NextRow;
import 'package:context_hub_client/core/parser.dart' show encodePacket;
import 'package:context_hub_client/core/record_list.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:flutter_test/flutter_test.dart';

import 'agenda_test.dart' show withPerson;
import 'day_view_test.dart' show withDays;
import 'fixtures.dart';
import 'item_detail_test.dart' show itemRecord;
import 'memo_splits_test.dart' show memoId, splitRecord, withMemo;
import 'milestones_revisits_test.dart' show ulidId;
import 'next_vault.dart';
import 'pending_memos_test.dart' show capture, req;
import 'record_vault.dart';
import 'research_test.dart' show researchRecord;
import 'work_records_test.dart' show projectId;

RecordBook _book(Map<String, String> files) =>
    RecordBook.of(HubRepository(fixture(files)));

List<String> _texts(Iterable<RecordHit> hits) => [
  for (final h in hits) h.entry.text,
];

const _op = '11111111-1111-4111-8111-111111111111';

void main() {
  /// メモ・AIの作業の記録・足したやること・問い・アイデア・資料・編集・片付けたこと・決めたことが1件ずつあるVault。
  Map<String, String> all() => {
    ...withMemoList(fixtureFiles(), const [
      Memo(1, '駅から歩ける宿が3つ見つかった。\n朝食つきは1つだけ。', at: '2026-12-20T01:00:00Z'),
      Memo(
        2,
        '## 現在地\n- [確認済み] 本の登録まで動いた\n- [確認済み] 一覧が速くなった。\n## 次の一手\n- [確認済み] 並べ替えを足す',
        at: '2026-12-21T01:00:00Z',
        work: true,
        project: projectId,
      ),
      Memo(3, '電池を買う', at: '2026-12-22T01:00:00Z', action: true),
      Memo(4, '色をどうするか', at: '2026-12-22T02:00:00Z', question: true),
      Memo(5, 'ベランダでトマトを育ててみたい', at: '2026-12-23T01:00:00Z', idea: '家庭菜園を始める案'),
      Memo(6, '機種の比べ方の一覧', at: '2026-12-24T01:00:00Z', reference: true),
      Memo(7, '集まりは5人', at: '2026-12-25T01:00:00Z'),
      Memo(8, '集まりは6人になった', at: '2026-12-26T01:00:00Z', edits: 7),
      Memo(9, '読めなかった文', at: '2026-12-27T01:00:00Z', failed: true),
    ]),
    ...Map.fromEntries([
      itemRecord(
        'item-resolutions',
        'RES-01KAXQZ0000000000000000001',
        'a' * 64,
        '2026-12-24T03:00:00Z',
        {'action': 'resolve', 'text': '机の幅を測る'},
      ),
      itemRecord(
        'item-resolutions',
        'RES-01KAXQZ0000000000000000002',
        'b' * 64,
        '2026-12-26T03:00:00Z',
        {
          'action': 'resolve',
          'text': '配り方をどうするか',
          'decided': {'text': '直接渡す', 'reason': '早く試せる'},
        },
        section: 'open',
      ),
    ]),
  };

  test('メモ・AIの作業・片付けたこと・決めたことを、1つの新しい順の一覧にまとめる', () {
    final book = _book(all());
    final hits = book.search(const RecordQuery());
    expect(
      _texts(hits).take(8),
      [
        '読めなかった文',
        '直接渡す',
        '集まりは6人になった',
        '机の幅を測る',
        '機種の比べ方の一覧',
        'ベランダでトマトを育ててみたい',
        '本の登録まで動いた。一覧が速くなった。',
        '駅から歩ける宿が3つ見つかった。 朝食つきは1つだけ。',
      ].take(8),
    );
    final by = {for (final h in hits) h.entry.text: h.entry};
    // 編集したメモは1行にまとめ、もとのメモの日時に、いまの文を出す。
    expect(by['集まりは6人になった']!.day, '2026-12-25');
    expect(by['集まりは6人になった']!.edited, isTrue);
    expect(by.keys, isNot(contains('集まりは5人')));
    // 決めたことは、決めた文と、もとの問い。
    expect(by['直接渡す']!.question, '配り方をどうするか');
    expect(by['読めなかった文']!.unread, isTrue);
    expect(by['ベランダでトマトを育ててみたい']!.idea, isNotNull);
    expect(by['機種の比べ方の一覧']!.reference, isTrue);
    expect(by['本の登録まで動いた。一覧が速くなった。']!.places, [projectId]);
    // 自分の文かどうかで、書体を分ける。
    expect(
      [for (final h in hits.take(8)) h.entry.own],
      [true, false, true, false, true, true, false, true],
    );
    // 足したやること・問いは「すべて」には並べない。
    expect(_texts(hits), isNot(contains('電池を買う')));
    expect(_texts(hits), isNot(contains('色をどうするか')));
  });

  test('札ごとに、当てはまるものだけを並べる', () {
    final book = _book(all());
    List<String> tab(RecordTab t) => _texts(book.search(RecordQuery(tab: t)));
    expect(tab(RecordTab.decided), ['直接渡す']);
    expect(tab(RecordTab.done), ['机の幅を測る']);
    expect(tab(RecordTab.memo).take(3), ['読めなかった文', '集まりは6人になった', '機種の比べ方の一覧']);
    // アイデアは、AIの要約ではなく、もとのメモの文を出す。
    expect(tab(RecordTab.idea), [
      'ベランダでトマトを育ててみたい',
      '数日ぶりの開発再開を助ける仕組み、面白そう。 https://example.com/context',
    ]);
    expect(tab(RecordTab.reference), ['機種の比べ方の一覧']);
    expect(tab(RecordTab.work), ['本の登録まで動いた。一覧が速くなった。', 'サンプルで原文保存を確認した。']);
    expect(tab(RecordTab.action), ['色をどうするか', '電池を買う']);
    expect(tab(RecordTab.edited), ['集まりは6人になった']);
    expect(tab(RecordTab.shelved), isEmpty);
  });

  test('語で探すと、編集の前の文や、AIの要約だけに当たったことが分かる', () {
    final book = _book(all());
    final now = book.search(RecordQuery(words: '6人'));
    expect(_texts(now), ['集まりは6人になった']);
    expect(now.single.older, isNull);
    final before = book.search(RecordQuery(words: '5人'));
    expect(_texts(before), ['集まりは6人になった']);
    expect(before.single.older!.body.trim(), '集まりは5人');
    final idea = book.search(RecordQuery(words: '家庭菜園'));
    expect(_texts(idea), ['ベランダでトマトを育ててみたい']);
    expect(idea.single.summary, '家庭菜園を始める案');
    // メモの文にも当たれば、要約のことは言わない。
    final both = book.search(RecordQuery(words: '育てて'));
    expect(both.single.summary, isNull);
    // 決めたことは、理由と問いでも見つかる。
    expect(_texts(book.search(RecordQuery(words: '早く試せる'))), ['直接渡す']);
    expect(_texts(book.search(RecordQuery(words: '配り方'))), ['直接渡す']);
    // 全角・大文字の違いは区別しない。語はすべて入っているものだけ。
    expect(_texts(book.search(RecordQuery(words: '３つ 朝食'))), hasLength(1));
    expect(_texts(book.search(RecordQuery(words: '3つ 夕食'))), isEmpty);
  });

  test('語で探したときだけ、足したやることも「すべて」に出す（同じ文がほかに出ていれば出さない）', () {
    final book = _book(all());
    expect(_texts(book.search(RecordQuery(words: '電池'))), ['電池を買う']);
    expect(_texts(book.search(RecordQuery(words: '色を'))), ['色をどうするか']);
    // 見本の「次の一手」にいまある行の、足したときの記録は重ねない。
    final next = _book(nextVault(const [Seed('牛乳を買う')]));
    expect(_texts(next.search(RecordQuery(words: '牛乳'))), isEmpty);
    expect(next.now('牛乳', at: nextNow)!.next.map((r) => r.text), ['牛乳を買う']);
    expect(
      _texts(next.search(RecordQuery(words: '牛乳', tab: RecordTab.action))),
      ['牛乳を買う'],
    );
  });

  test('上の「いまの状態」に出ないやることは、足したときの記録で見つかる', () {
    const someday = {
      'someday': {
        'id': 'SMD-11111111111111111111111111',
        'since': '2026-11-01',
        'reviewed': '2026-11-01',
      },
    };
    final files = nextVault(
      const [
        Seed('牛乳を買う', project: unassignedScope, marks: someday),
        Seed('絵の具を買う', marks: someday),
        Seed('種をまく', project: 'garden'),
      ],
      projects: {'garden': (title: '庭', moved: '2026-11-28T09:00:00+09:00')},
    );
    const garden = '10_projects/garden/project.md';
    files[garden] = files[garden]!.replaceFirst(
      'status: active',
      'status: paused',
    );
    final book = _book(files);
    for (final text in ['牛乳を買う', '絵の具を買う', '種をまく']) {
      final q = RecordQuery(words: text);
      expect(
        book.nowOf(q, at: nextNow)?.next ?? const <NextRow>[],
        isEmpty,
        reason: text,
      );
      expect(_texts(book.search(q, now: nextNow)), [text]);
    }
  });

  test('送ったばかりのやることと問いは、「いまの状態」と重ねて並べない', () {
    final book = _book({
      ...nextVault(const []),
      for (final (op, text, extra) in [
        (_op, '電球を買う', const <String, Object?>{}),
        (
          _op.replaceAll('1', '2'),
          '電球の色をどうするか',
          const {
            'meta': {'action_section': 'open'},
            'project': projectId,
          },
        ),
      ])
        'Input/${req(op)}.md': capture(
          op,
          text,
          at: '2026-11-30T00:00:00.000Z',
          extra: {'kind': 'action', ...extra},
        ),
    });
    const q = RecordQuery(words: '電球');
    final now = book.nowOf(q, at: nextNow)!;
    expect(
      [
        for (final r in [...now.next, ...now.open]) r.text,
      ],
      ['電球を買う', '電球の色をどうするか'],
    );
    expect(_texts(book.search(q, now: nextNow)), isEmpty);
    expect(
      _texts(
        book.search(
          const RecordQuery(words: '電球', tab: RecordTab.action),
          now: nextNow,
        ),
      ),
      hasLength(2),
    );
  });

  test('種類・期間・タグ・日で絞っているときは、「いまの状態」を出さない', () {
    final book = _book(nextVault(const [Seed('牛乳を買う')]));
    RecordNow? now(RecordQuery q) => book.nowOf(q, at: nextNow);
    expect(now(const RecordQuery(words: '牛乳'))!.next, hasLength(1));
    expect(
      now(const RecordQuery(words: '牛乳', project: projectId))!.next,
      hasLength(1),
    );
    for (final q in const [
      RecordQuery(words: '牛乳', tab: RecordTab.memo),
      RecordQuery(words: '牛乳', days: 7),
      RecordQuery(words: '牛乳', tag: '買い物'),
      RecordQuery(day: '2026-11-01'),
      RecordQuery(),
    ]) {
      expect(now(q), isNull);
    }
    // 上に出さないので、足したときの記録を並べる。
    expect(
      _texts(
        book.search(const RecordQuery(words: '牛乳', days: 60), now: nextNow),
      ),
      ['牛乳を買う'],
    );
  });

  test('一致の多い順に並べ替えられる', () {
    final book = _book(
      withMemoList(withoutMemos(), const [
        Memo(1, '宿の話。宿と宿を比べる', at: '2026-12-20T01:00:00Z'),
        Memo(2, '宿を探す', at: '2026-12-21T01:00:00Z'),
      ]),
    );
    expect(_texts(book.search(RecordQuery(words: '宿'))), [
      '宿を探す',
      '宿の話。宿と宿を比べる',
    ]);
    expect(_texts(book.search(RecordQuery(words: '宿', ranked: true))), [
      '宿の話。宿と宿を比べる',
      '宿を探す',
    ]);
  });

  test('プロジェクト・期間・タグで絞れる', () {
    final book = _book(
      withMemoList(withoutMemos(), const [
        Memo(1, '前のメモ', at: '2026-11-01T01:00:00Z', project: projectId),
        Memo(2, '#旅行 の持ち物', at: '2026-12-20T01:00:00Z', project: projectId),
        Memo(3, 'ほかのメモ', at: '2026-12-21T01:00:00Z'),
      ]),
    );
    expect(_texts(book.search(RecordQuery(project: projectId))), [
      '#旅行 の持ち物',
      '前のメモ',
    ]);
    expect(
      _texts(
        book.search(
          RecordQuery(project: projectId, days: 30),
          now: DateTime.utc(2026, 12, 25),
        ),
      ),
      ['#旅行 の持ち物'],
    );
    expect(_texts(book.search(RecordQuery(tag: '旅行'))), ['#旅行 の持ち物']);
    expect(
      _texts(book.search(RecordQuery(tab: RecordTab.done, tag: '旅行'))),
      isEmpty,
    );
  });

  test('期間は、今日を入れて数える（「この7日間」の画面と同じ）', () {
    final book = _book(
      withMemoList(withoutMemos(), const [
        Memo(1, '7日前のメモ', at: '2026-12-18T10:00:00Z'),
        Memo(2, '6日前の朝のメモ', at: '2026-12-18T19:30:00Z'),
        Memo(3, '今日のメモ', at: '2026-12-25T01:00:00Z'),
      ]),
    );
    // 12月25日の昼。12月19日の午前4時からが、この7日間に入る。
    final now = DateTime.utc(2026, 12, 25, 3);
    expect(_texts(book.search(const RecordQuery(days: 7), now: now)), [
      '今日のメモ',
      '6日前の朝のメモ',
    ]);
    expect(
      _texts(book.search(const RecordQuery(days: 7, words: 'メモ'), now: now)),
      ['今日のメモ', '6日前の朝のメモ'],
    );
  });

  test('編集したメモは、絞り込みを元の記録で、語をいまの文で先に見る', () {
    String edit(int n, String text) => encodePacket({
      'schema_version': 1,
      'request_id': req(_op),
      'source': 'context-hub-client/$_op',
      'occurred_at': '2026-12-28T00:00:00.000Z',
      'operation': 'correct',
      'target_id': ulidId('IN', n),
    }, text);
    final book = _book({
      ...withMemoList(withoutMemos(), const [
        Memo(
          1,
          '#旅行 の持ち物。歯ブラシ',
          at: '2026-12-20T01:00:00Z',
          project: projectId,
        ),
        Memo(2, '#旅行 の宿。駅の近く', at: '2026-12-21T01:00:00Z'),
        Memo(3, '#旅行 の宿。駅の近くで朝食つき', at: '2026-12-22T01:00:00Z', edits: 2),
      ]),
      'Input/${req(_op)}.md': edit(1, '#旅行 の持ち物。歯ブラシとタオル'),
    });
    final now = DateTime.utc(2026, 12, 25);
    // 編集の反映を待っている間も、絞り込みから消えない。
    const stuff = '#旅行 の持ち物。歯ブラシとタオル', inn = '#旅行 の宿。駅の近くで朝食つき';
    List<RecordHit> search(RecordQuery q) => book.search(q, now: now);
    expect(_texts(search(const RecordQuery(tag: '旅行'))), [inn, stuff]);
    expect(_texts(search(const RecordQuery(project: projectId))), [stuff]);
    expect(_texts(search(const RecordQuery(days: 7))), [inn, stuff]);
    expect(_texts(search(const RecordQuery(days: 2))), isEmpty);
    // 直した後の文と、直す前の文のどちらでも見つかる。
    for (final words in ['タオル', '歯ブラシ']) {
      for (final q in [
        RecordQuery(words: words),
        RecordQuery(words: words, tag: '旅行'),
        RecordQuery(words: words, project: projectId, days: 7),
      ]) {
        final hit = search(q).single;
        expect((hit.entry.text, hit.older), (stuff, null), reason: words);
      }
    }
    expect(search(const RecordQuery(words: 'タオル', tag: '買い物')), isEmpty);
    // 受け取られた編集も同じ。いまの文に当たるのに「編集する前の文」とは言わない。
    for (final words in ['宿', '駅の近く', '朝食']) {
      final hit = search(RecordQuery(words: words, tag: '旅行')).single;
      expect((hit.entry.text, hit.older), (inn, null), reason: words);
    }
  });

  test('話ごとに分けたメモは、分けなかった部分の文でも見つかる', () {
    final book = _book(withMemo(records: [splitRecord], parts: true));
    final rest = book.search(const RecordQuery(words: '暑かった')).single.entry;
    expect(rest.text, '植え替えの土を買う 見積もりの返事を書く 金額 納期 今日は暑かった');
    expect(rest.memo!.root.sourceId, memoId);
    // 分けた方に当たる語では、分けた方だけを並べる。語のない一覧にも、元のメモは出さない。
    expect(_texts(book.search(const RecordQuery(words: '植え替え'))), [
      '植え替えの土を買う',
    ]);
    expect(
      _texts(book.search(const RecordQuery())).where((t) => t.contains('暑')),
      isEmpty,
    );
  });

  test('反映待ちのメモも並び、語・プロジェクト・期間で探せて、届いた後も同じ名前で見つかる', () {
    final files = {
      ...fixtureFiles(),
      'Input/${req(_op)}.md': capture(
        _op,
        '送ったばかりの文',
        at: '2026-12-28T00:00:00.000Z',
        extra: {'project': projectId},
      ),
    };
    final book = _book(files), now = DateTime.utc(2026, 12, 29);
    final first = book.search(const RecordQuery()).first.entry;
    expect((first.text, first.pending, first.own), ('送ったばかりの文', true, true));
    expect(first.places, [projectId]);
    expect(first.day, '2026-12-28');
    expect(_texts(book.search(RecordQuery(words: 'ばかり'))), ['送ったばかりの文']);
    expect(_texts(book.search(RecordQuery(words: 'ほかの語'))), isEmpty);
    expect(
      _texts(book.search(RecordQuery(project: projectId, days: 7), now: now)),
      ['送ったばかりの文'],
    );
    expect(_texts(book.search(RecordQuery(days: 7), now: now)), ['送ったばかりの文']);
    expect(_texts(book.search(RecordQuery(tag: '旅行'))), isEmpty);
    expect(book.dayCounts('2026-12'), {'2026-12-28': 1});
    expect(_texts(book.search(RecordQuery(day: '2026-12-28'))), ['送ったばかりの文']);

    // 原文になって届いた後も、選んでいた行として見つかる。
    final came = _book(
      withMemoList(fixtureFiles(), [
        Memo(
          1,
          '送ったばかりの文',
          at: '2026-12-28T00:00:00Z',
          meta: {'source_event_id': req(_op)},
        ),
      ]),
    );
    expect(came.find(first.id)!.text, '送ったばかりの文');
    expect(came.find(first.id)!.pending, isFalse);
    expect(came.find('sent:REQ-${'9' * 32}'), isNull);
  });

  test('日を選ぶと、その日のものを、足したやること・繰り返しの回・締め・週次レビューまで並べる', () {
    final book = _book(withDays(fixtureFiles()));
    final memo = book.search(RecordQuery(day: '2026-09-14'));
    expect(
      [for (final h in memo) h.entry.kind],
      [RecordKind.memo, RecordKind.memo, RecordKind.work, RecordKind.memo],
    );
    // 出来事の日付のあるメモは、書いた日が分かり、仮の時刻は出さない。
    final happened = memo.first.entry;
    expect(happened.text, '会議で配布方法を決めた');
    expect((happened.writtenOn, happened.timed), ('2026-09-16', false));
    expect((memo.last.entry.writtenOn, memo.last.entry.timed), (null, true));

    final closed = book.search(RecordQuery(day: '2026-11-24'));
    expect(
      [for (final h in closed) (h.entry.kind, h.entry.text)],
      [
        (RecordKind.close, '見積もりの返事を確かめる'),
        (RecordKind.done, '今は一覧にない項目'),
        (RecordKind.done, 'サンプルの検索を確認する。'),
      ],
    );
    final round = book.search(RecordQuery(day: '2026-11-20')).single.entry;
    expect((round.kind, round.round!.due), (RecordKind.round, '2026-11-27'));
    expect(
      book.search(RecordQuery(day: '2026-11-23')).single.entry.kind,
      RecordKind.review,
    );
    // 札で絞れる。
    expect(
      book.search(RecordQuery(day: '2026-11-24', tab: RecordTab.done)),
      hasLength(2),
    );
    expect(book.search(RecordQuery(day: '2026-11-30')), isEmpty);
  });

  test('日を選んだ一覧の件数は、カレンダーの件数と合う', () {
    final book = _book(
      {
        ...withMemoList(withoutMemos(), const [
          Memo(1, 'メモ1', at: '2026-12-20T01:00:00Z'),
          // AIがまとめたアイデアだけが残り、もとのメモは記録にないもの。
          Memo(2, 'メモ2', at: '2026-12-20T02:00:00Z', idea: 'アイデアの要約'),
        ]),
        'Input/${req(_op)}.md': capture(
          _op,
          '送ったばかりの文',
          at: '2026-12-22T01:00:00.000Z',
        ),
      }..remove('00_inbox/2026-12-20_${ulidId('IN', 2)}.md'),
    );
    expect(
      [for (final e in book.onDay('2026-12-20')) e.kind],
      [RecordKind.idea, RecordKind.memo],
    );
    for (final MapEntry(key: day, value: n)
        in book.dayCounts('2026-12').entries) {
      expect(book.search(RecordQuery(day: day)), hasLength(n), reason: day);
    }
    expect(book.dayCounts('2026-12'), {'2026-12-20': 1, '2026-12-22': 1});
    // アイデアは、種類で選べば出る。
    expect(
      book.search(const RecordQuery(day: '2026-12-20', tab: RecordTab.idea)),
      hasLength(1),
    );
    // 反映を待っているメモだけの日にも、前後から移れる。
    expect(book.days, ['2026-12-20', '2026-12-22']);
    expect(book.around('2026-12-20'), (previous: null, next: '2026-12-22'));
    expect(book.around('2026-12-21'), (
      previous: '2026-12-20',
      next: '2026-12-22',
    ));
    expect(book.around('2026-12-22'), (previous: '2026-12-20', next: null));
  });

  test('語で探すと、いまの状態（次の一手・決めていないこと・現在地・プロジェクト・人）も分かる', () {
    final book = _book(
      nextVault(
        const [
          Seed('宿を予約する'),
          Seed('宿の候補を聞く', kind: SeedKind.summary),
          Seed('宿の数をどうするか', kind: SeedKind.question),
        ],
        projects: {
          'garden': (title: '宿の庭の手入れ', moved: '2026-11-28T09:00:00+09:00'),
        },
      ),
    );
    final now = book.now('宿', at: nextNow)!;
    // AIが拾っただけの候補は出さない（もとのメモが、下に並ぶ）。
    expect([for (final r in now.next) r.text], ['宿を予約する']);
    expect([for (final r in now.open) r.text], ['宿の数をどうするか']);
    expect([for (final p in now.projects) p.title], ['宿の庭の手入れ']);
    expect(now.people, isEmpty);
    // プロジェクトで絞っているときは、そのプロジェクトのものだけ。
    expect(book.now('宿', at: nextNow, project: 'garden'), isNull);
    expect(book.now('', at: nextNow), isNull);
    expect(book.now('当たらない語', at: nextNow), isNull);

    final people = _book(withPerson()).now('田中', at: nextNow)!;
    expect([for (final p in people.people) p.id], ['tanaka']);
    final current = _book(fixtureFiles()).now('原文保存', at: nextNow)!;
    expect(current.current.single.entry.text, 'サンプルで原文保存を確認した。');
    // 現在地として出したプロジェクトは、重ねて出さない。
    expect(current.projects, isEmpty);
  });

  test('AIに頼んだことは、新しい順に1つに並び、受け取られても答えが届いても、同じ名前で見つかる', () {
    const id = 'REQ-0123456789abcdef0123456789abcdef',
        raw =
            '---\n{"schema_version":1,"request_id":"$id","source":"context-hub-client/x","occurred_at":"2026-12-28T01:00:00.000Z","operation":"ask"}\n---\n宿はどこにした？';
    Map<String, Object?> answer(
      String id, {
      required String at,
      String? request,
      String? answered,
    }) => {
      'schema_version': 1,
      'id': id,
      'status': answered == null ? 'pending' : 'not-found',
      'question': '宿はどこにした？',
      'project': null,
      'source': request == null ? 'cli' : 'context-hub-client/x',
      'source_event_id': ?request,
      'asked_at': at,
      'attempts': answered == null ? 0 : 1,
      'last_attempt_at': answered,
      'answered_at': answered,
      'sentences': <Object?>[],
      'candidates': <Object?>[],
      'dropped': 0,
      'model': answered == null ? null : 'mock',
      'error': null,
    };
    final mine = ulidId('ASK', 1),
        cli = ulidId('ASK', 2),
        found = ulidId('RSR', 3),
        base = {
          ...fixtureFiles(),
          'Input/$id.md': raw,
          '90_system/answers/$cli.json': jsonEncode(
            answer(cli, at: '2026-12-27T01:00:00.000Z', answered: null),
          ),
          '90_system/research/$found.json': jsonEncode(
            researchRecord({
              'id': found,
              'project': projectId,
              'asked_at': '2026-12-29T01:00:00.000Z',
              'finished_at': '2026-12-29T02:00:00.000Z',
            }),
          ),
        };
    // 送った直後。どのプロジェクトの話かは、選ばなくてよい。
    var book = _book(base);
    expect(
      [for (final a in book.asks) a.id],
      ['research:$found', 'ask:$id', 'ask:$cli'],
    );
    expect(
      [for (final a in book.asks) (a.project, a.cameAt)],
      [(projectId, DateTime.utc(2026, 12, 29, 2)), (null, null), (null, null)],
    );
    // 受け取られて、答えを待っている間。
    book = _book({
      ...base,
      '90_system/answers/$mine.json': jsonEncode(
        answer(mine, at: '2026-12-28T01:05:00.000Z', request: id),
      ),
    });
    expect(book.asks, hasLength(3));
    expect(book.asked('ask:$id')?.ask?.answer?.id, mine);
    expect(book.asked('ask:$id')?.cameAt, isNull);
    // 答えが届いた後。
    book = _book({
      ...base,
      '90_system/answers/$mine.json': jsonEncode(
        answer(
          mine,
          at: '2026-12-28T01:05:00.000Z',
          request: id,
          answered: '2026-12-28T03:00:00.000Z',
        ),
      ),
    });
    expect(book.asks, hasLength(3));
    expect(book.asked('ask:$id')?.cameAt, DateTime.utc(2026, 12, 28, 3));
    expect(book.asked('ask:$id')?.question, '宿はどこにした？');
    expect(book.asked('ask:${ulidId('ASK', 9)}'), isNull);
  });

  test('メモの文は、行の頭の記号を除いて1つづきにし、AIの作業の記録は現在地の文にする', () {
    expect(
      recordWords('# 題\n\n- 1つめ\n- [x] 2つめ\n> 引いた文\n**強い**文'),
      '題 1つめ 2つめ 引いた文 強い文',
    );
    expect(
      recordWords('## 実施した作業\n- 直した\n- 確かめた。\n## 次の一手\n- 出す', work: true),
      '直した。確かめた。出す',
    );
    expect(
      recordWords('## 次の一手\n- 出す\n## 現在地（9/14）\n- [確認済み] 直した', work: true),
      '直した',
    );
    expect(recordWords('## 見出しだけ', work: true), '見出しだけ');
    expect(recordWords('  \n'), '');
  });

  test('出している文にない語が当たった所を、本文から抜き出す', () {
    const body = '## 現在地\n- 本の登録まで動いた\n## 決定\n- 保存は圧縮しない';
    expect(
      recordPlace(body, ['圧縮'], shown: '本の登録まで動いた'),
      '現在地 本の登録まで動いた 決定 保存は圧縮しない',
    );
    // もう出している語は探さない。一部だけ出していれば、残りの語の所を出す。
    expect(recordPlace(body, ['登録'], shown: '本の登録まで動いた'), isNull);
    final long = '$body\n${'間の文。' * 60}\n- ＡＢＣの話';
    expect(
      recordPlace(long, ['登録', 'abc'], shown: '本の登録まで動いた'),
      allOf(startsWith('…'), contains('ABCの話')),
    );
    expect(recordPlace(body, ['当たらない語']), isNull);
    // 記号など、除いた所だけに当たったとき。
    expect(recordPlace(body, ['##']), isNull);
  });

  test('プロジェクトの、名前でない所に当たったら、その前後が分かる', () {
    final book = _book(fixtureFiles());
    final now = book.now('手動領域', at: nextNow)!;
    expect([for (final p in now.projects) p.id], [projectId]);
    expect(now.inside.keys, [projectId]);
    expect(now.inside[projectId], startsWith('（手動領域: この領域は再生成しても保持されます）'));
    // まとめの行に当たったら、出典などを除いた、その行の文だけにする。
    final line = book.now('後日検討', at: nextNow)!;
    expect(line.inside, {projectId: '提案: 同期導入は後日検討する。'});
    // 名前に当たったものには、付けない。
    final named = book.now('context', at: nextNow)!;
    expect([for (final p in named.projects) p.id], [projectId]);
    expect(named.inside, isEmpty);
  });

  test('当たった所の前後を抜き出す', () {
    final text = '${'あ' * 60}宿を探す${'い' * 200}';
    final cut = recordSnippet(text, ['宿']);
    expect(cut, startsWith('…${'あ' * 24}宿を探す'));
    expect(cut.length, lessThanOrEqualTo(160));
    // 初めのほうで当たれば、頭から出す。
    expect(recordSnippet('宿を探す。朝食つき', ['朝食']), '宿を探す。朝食つき');
    // 全角の違いで当たったときは、そろえた文を出す。
    expect(recordSnippet('ＡＩに聞く', ['ai']), 'AIに聞く');
    expect(recordSnippet('AIに聞く', ['ai']), 'AIに聞く');
    // 絵文字の途中で切らない。
    final emoji = '${'あ' * 20}${'😀' * 10}宿';
    expect(recordSnippet(emoji, ['宿']).runes.contains(0xFFFD), isFalse);
    expect(recordSnippet('当たらない文', ['宿']), '当たらない文');
  });
}

import 'dart:convert';

import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/next_list.dart' show nextRowOf;
import 'package:context_hub_client/core/parser.dart' show encodePacket;
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/core/today.dart';
import 'package:context_hub_client/core/today_view.dart';
import 'package:flutter_test/flutter_test.dart';

import 'blocks_day_close_withdraw_test.dart' show withDayClose;
import 'next_list_test.dart'
    show daily, delegated, doing, promised, someday, texts, waitMark;
import 'next_vault.dart';

import 'package:context_hub_client/core/due_notice.dart';

TodayView _view(
  Map<String, String> files, {
  TodayFocus focus = const TodayFocus(),
}) {
  final repo = HubRepository(nextSnapshot(files));
  expect(repo.warnings, isEmpty);
  return TodayView(repo, now: nextNow, focus: focus);
}

/// 本人が書いた現在地を、プロジェクト[id]の項目一覧に足す。
Map<String, String> withOwnCurrent(
  Map<String, String> files,
  String id,
  List<String> lines, {
  String writtenAt = '2026-11-29T00:00:00.000Z',
}) {
  final path = '90_system/now-items/$id.json';
  return {
    ...files,
    path: jsonEncode({
      ...jsonDecode(files[path]!) as Map<String, dynamic>,
      'current': {
        'id': 'PCU-${'1' * 26}',
        'lines': lines,
        'written_at': writtenAt,
      },
    }),
  };
}

void main() {
  test('期日が近いものは、過ぎたもの・今日・明日と、「必ず」の2日先までを、期日の順に並べる', () {
    // 見本の今日は2026-12-01（火）。
    final seeds = [
      Seed('過ぎたもの', marks: dueMark('2026-11-28')),
      Seed('今日のもの', marks: dueMark('2026-12-01')),
      Seed('明日のもの', marks: dueMark('2026-12-02')),
      Seed('明後日のもの', marks: dueMark('2026-12-03')),
      Seed('必ずの明後日', marks: dueMark('2026-12-03', firmness: 'firm')),
      Seed('必ずの3日先', marks: dueMark('2026-12-04', firmness: 'firm')),
      // 目安の日を過ぎただけのものは、毎日せかさない。
      Seed('目安を過ぎた', marks: dueMark('2026-11-20', firmness: 'soft')),
      Seed('目安の今日', marks: dueMark('2026-12-01', firmness: 'soft')),
      Seed('任せた今日', marks: {...dueMark('2026-12-01'), ...delegated}),
      Seed('任せた明日', marks: {...dueMark('2026-12-02'), ...delegated}),
      Seed('今日までに決めること', kind: SeedKind.question, marks: dueMark('2026-12-01')),
      Seed('AIが拾った、過ぎた問い', kind: SeedKind.open, marks: dueMark('2026-11-28')),
      Seed('来週決めること', kind: SeedKind.question, marks: dueMark('2026-12-08')),
      Seed('頼まれた今日', marks: {...dueMark('2026-12-01'), ...promised}),
      Seed('返事待ち', marks: waitMark('2026-11-20', review: '2026-12-01')),
      // 短い間隔の定例は、次の回の日が来るまで出さない。
      Seed('毎日の定例', marks: dueMark('2026-12-02', repeat: daily)),
    ];
    final files = nextVault(seeds);
    expect(texts(_view(files).near), [
      '過ぎたもの',
      'AIが拾った、過ぎた問い',
      '今日のもの',
      '目安の今日',
      '任せた今日',
      '頼まれた今日',
      '今日までに決めること',
      '明日のもの',
      '必ずの明後日',
    ]);
    // 期日の通知で数えるものは、どれもここに出る（通知を押した先で、当の項目が見つからないことがないように）。
    final repo = HubRepository(nextSnapshot(files)),
        shown = {for (final r in _view(files).near) r.item!.key};
    expect(dueItems(repo, '2026-12-01'), hasLength(7));
    expect(
      dueItems(repo, '2026-12-01').map((i) => i.key),
      everyElement(isIn(shown)),
    );

    // 今日やることに選んだもの・持ち越しに出ているものは、上に出ているので並べない。
    TodayPick pick(int i) =>
        TodayPick('context-hub', seedKey(seeds, i), seeds[i].text);
    expect(
      texts(
        _view(
          files,
          focus: TodayFocus(
            date: '2026-12-01',
            picks: [pick(1)],
            carry: [pick(0)],
          ),
        ).near,
      ),
      [
        'AIが拾った、過ぎた問い',
        '目安の今日',
        '任せた今日',
        '頼まれた今日',
        '今日までに決めること',
        '明日のもの',
        '必ずの明後日',
      ],
    );
  });

  test('前の日の残りは、反映されて片付いたものを出さず、送って待っているものは、聞かずに残す', () {
    final seeds = [
      const Seed('まだのもの'),
      const Seed(
        '済んだもの',
        marks: {
          'resolution': {
            'id': 'RES-11111111111111111111111111',
            'at': '2026-12-01T00:00:00.000Z',
            'source': 'cli',
          },
        },
      ),
      const Seed('いつかへ移したもの', marks: someday),
      const Seed('送ったもの'),
    ];
    final sent = 'REQ-${'1' * 32}';
    TodayPick pick(int i) =>
        TodayPick('context-hub', seedKey(seeds, i), seeds[i].text, carried: 1);
    final focus = TodayFocus(
          date: '2026-12-01',
          carry: [
            for (var i = 0; i < seeds.length; i++) pick(i),
            TodayPick('context-hub', 'f' * 64, '言い換えられたもの', carried: 1),
          ],
        ),
        view = _view({
          ...nextVault(seeds),
          'Input/$sent.md': encodePacket({
            'schema_version': 1,
            'request_id': sent,
            'source': 'context-hub-client/test',
            'occurred_at': '2026-12-01T00:00:00.000Z',
            'operation': 'item-resolution',
            'action': 'resolve',
            'project_id': 'context-hub',
            'item_key': seedKey(seeds, 3),
            'confirmed': true,
          }, ''),
        }, focus: focus);
    expect(
      [for (final e in view.carry) (e.text, view.asks(e))],
      [('まだのもの', true), ('送ったもの', false), ('言い換えられたもの', false)],
    );
  });

  test('今日やることの候補は、取りかかり中・7日以内の期日・期日のないものの順に3件', () {
    final seeds = [
      const Seed('自分で足した行動'),
      const Seed('確定した行動', kind: SeedKind.summary, marks: {'effort': 'quick'}),
      const Seed('AIが拾っただけ', kind: SeedKind.summary, day: 2),
      Seed('来週のもの', marks: dueMark('2026-12-07')),
      Seed('先のもの', marks: dueMark('2026-12-20')),
      Seed('今日のもの', marks: dueMark('2026-12-01')),
      const Seed('取りかかり中', marks: doing),
      const Seed('未定の行動', project: unassignedScope),
      Seed('返事待ち', marks: waitMark('2026-11-20')),
      const Seed('止まった所の行動', project: 'garden'),
    ];
    final files = nextVault(
      seeds,
      projects: {
        'garden': (title: '庭の手入れ', moved: '2026-10-01T09:00:00+09:00'),
      },
    );
    // 今日のものは「期日が近いもの」に出ているので、候補には出さない。
    expect(texts(_view(files).offers), ['取りかかり中', '来週のもの', '自分で足した行動']);
    // 選んだものは候補から外れ、次のものが出る。
    TodayFocus chosen(List<int> picks) => TodayFocus(
      date: '2026-12-01',
      picks: [
        for (final i in picks)
          TodayPick(seeds[i].project, seedKey(seeds, i), seeds[i].text),
      ],
    );
    expect(texts(_view(files, focus: chosen([6, 3])).offers), [
      '自分で足した行動',
      '未定の行動',
      '止まった所の行動',
    ]);
    expect(texts(_view(files, focus: chosen([6, 3, 0, 7, 9])).offers), [
      '確定した行動',
    ]);
  });

  test('続きからは、現在地のあるもの、ないもの、止まっているものの順に3件', () {
    final seeds = [
      const Seed('行動', day: 3),
      const Seed('行動', project: 'novel', day: 2),
      const Seed('長い話の始まり', project: 'garden', kind: SeedKind.open, day: 1),
      const Seed('行動', project: 'zeta', day: 1),
    ];
    final files = withOwnCurrent(
      nextVault(
        seeds,
        projects: {
          'novel': (title: '小説', moved: '2026-11-25T09:00:00+09:00'),
          'garden': (title: '庭', moved: '2026-11-27T09:00:00+09:00'),
          'zeta': (title: '古い企画', moved: '2026-10-01T09:00:00+09:00'),
        },
      ),
      'novel',
      ['第3章の冒頭まで直した', '次は年表'],
    );
    final rows = _view(files).continues;
    expect(
      [for (final r in rows) (r.project.id, r.kind, r.text, r.day)],
      [
        ('novel', ContinueKind.own, '第3章の冒頭まで直した', '2026-11-29'),
        // 足した行動は、一覧の行として出ているので、最後のメモには数えない。
        (
          'context-hub',
          ContinueKind.memo,
          '同期とバックアップを分けるにはどうする？',
          '2026-09-14',
        ),
        ('garden', ContinueKind.memo, 'もとのメモ2。長い話の始まり', '2026-11-01'),
      ],
    );
    // 止まっているプロジェクトの現在地は、動いているものより後ろに出す。まだ何も書いていないプロジェクトも、動いていれば出す。
    final stale = _view(
      withOwnCurrent(
        nextVault(
          seeds.sublist(0, 1),
          projects: {
            'blank': (title: '始めたばかり', moved: '2026-11-20T09:00:00+09:00'),
            'zeta': (title: '古い企画', moved: '2026-10-01T09:00:00+09:00'),
          },
        ),
        'zeta',
        ['ここまで書いた'],
        writtenAt: '2026-10-01T00:00:00.000Z',
      ),
    ).continues;
    expect(
      [for (final r in stale) (r.project.id, r.kind)],
      [
        ('context-hub', ContinueKind.memo),
        ('blank', ContinueKind.none),
        ('zeta', ContinueKind.own),
      ],
    );
  });

  group('「昨日の自分から」と、今日の締め', () {
    const day = 'DAY-01KAXQZ0000000000000000001';

    /// 締めの依頼（[note]は「明日の自分へ」）か、出ている文を消す依頼。
    MapEntry<String, String> request(
      int n,
      Map<String, Object?> meta, [
      String note = '',
    ]) {
      final id = 'REQ-${'$n' * 32}';
      return MapEntry(
        'Input/$id.md',
        encodePacket({
          'schema_version': 1,
          'request_id': id,
          'source': 'context-hub-client/test',
          'occurred_at': '2026-12-01T0$n:00:00.000Z',
          'operation': 'day-close',
          'confirmed': true,
          ...meta,
        }, note),
      );
    }

    final files = nextVault(const [Seed('自分で足した行動')]);

    test('前の日の文は、今日を締めるまで出す。締めの依頼は、反映を待たずに使う', () {
      // 反映済みの昨日の文。
      final yesterday = withDayClose(files, day, '2026-11-30', '図の余白から見る');
      var view = _view(yesterday);
      expect(view.closed, isNull);
      expect(view.note?.note, '図の余白から見る');
      // 反映を待っている昨日の文も出す。古い文より、新しい文を先にする。
      view = _view({
        ...yesterday,
        ...Map.fromEntries([
          request(1, {'action': 'close', 'on': '2026-11-30'}, '新しい文'),
        ]),
      });
      expect(view.repo.pendingDayClose?.note, '新しい文');
      expect(view.note?.note, '新しい文');
      expect(view.closed, isNull);
      // 今日を締めたら、前の日の文はしまい、今日の締めを示す。
      view = _view({
        ...yesterday,
        ...Map.fromEntries([
          request(1, {'action': 'close', 'on': '2026-12-01'}, '明日は表紙から'),
        ]),
      });
      expect(view.note, isNull);
      expect((view.closed?.on, view.closed?.note), ('2026-12-01', '明日は表紙から'));
      // 反映された今日の締めも同じ。文を書かずに締めても、締めたことは分かる。
      view = _view(withDayClose(files, day, '2026-12-01', null));
      expect(view.note, isNull);
      expect((view.closed?.on, view.closed?.note), ('2026-12-01', null));
    });

    test('消すよう頼んだ文は、反映を待たずに隠す。文を書かずに締めた日は、出すものがない', () {
      final yesterday = withDayClose(files, day, '2026-11-30', '図の余白から見る');
      final view = _view({
        ...yesterday,
        ...Map.fromEntries([
          request(1, {'action': 'dismiss', 'close_id': day}),
        ]),
      });
      expect(view.repo.dayCloseRequestId, isNotNull);
      expect(view.repo.pendingDayClose, isNull);
      expect((view.note, view.closed), (null, null));
      expect(_view(withDayClose(files, day, '2026-11-30', null)).note, isNull);
      // 何も締めていなければ、どちらもない。
      expect((_view(files).note, _view(files).closed), (null, null));
    });
  });

  test('項目1つを行にすると、一覧の行と同じ名前になる', () {
    final seeds = [
      const Seed('自分で足した行動'),
      const Seed('未定の行動', project: unassignedScope),
      const Seed('決めること', kind: SeedKind.question),
    ];
    final view = _view(nextVault(seeds)), repo = view.repo;
    final own = repo.projects['context-hub']!.nowItems.first,
        loose = repo.unassignedItems.single;
    expect(nextRowOf(repo, 'context-hub', own).id, view.list.rows.first.id);
    expect(
      view.list.find(nextRowOf(repo, unassignedScope, loose).id),
      isNotNull,
    );
    expect(nextRowOf(repo, unassignedScope, loose).project, isNull);
  });

  test('日付の数え方', () => expect(hubToday(nextNow), '2026-12-01'));
}

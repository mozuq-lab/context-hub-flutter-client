import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/home_widget.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/core/today.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/hub/next_row.dart' show nextDate;
import 'package:context_hub_client/ui/look/buttons.dart' show HubOperation;
import 'package:context_hub_client/ui/look/phrase_text.dart';
import 'package:context_hub_client/core/parser.dart' show parseMarkdown;

import 'nav_helpers.dart';
import 'next_access.dart' show noticeText;
import 'widget_test.dart' show MemoryUIAccess;
import 'next_actions_test.dart' show multiProjectFiles;
import 'next_vault.dart' show ownRows;
import 'project_pins_test.dart' show FailingStateAccess;
import 'blocks_day_close_withdraw_test.dart' show nextKey;
import 'item_detail_test.dart' show itemRecord;
import 'recurring_ask_preferences_test.dart' show withRepeat;
import 'work_records_test.dart' show projectId;
import 'fixtures.dart';

String key(String c) => c * 64;
TodayPick pick(String c, {int carried = 0}) =>
    TodayPick('p-$c', key(c), '項目$c', carried: carried);

/// 項目一覧の先頭の次の一手を毎週の定例にし、[clearedAt]に回を片付けた記録（本体が付けた次の回の期日[due]）を足す。
Map<String, String> withClearedRound(
  Map<String, String> files, {
  required String due,
  required String clearedAt,
}) => {
  ...withRepeat(files, 0, due: due),
  ...Map.fromEntries([
    itemRecord(
      'item-schedules',
      'SCH-01KAXQZ0000000000000000001',
      nextKey,
      '2000-01-01T01:00:00Z',
      {
        'due': addScheduleDays(due, -7),
        'review_after': null,
        'repeat': {'unit': 'week', 'every': 1},
      },
    ),
    itemRecord(
      'item-schedules',
      'SCH-01KAXQZ0000000000000000002',
      nextKey,
      clearedAt,
      {
        'due': due,
        'review_after': null,
        'repeat': {'unit': 'week', 'every': 1},
      },
    ),
  ]),
};

/// [repo]の進行中のプロジェクトの、次の一手・未解決の項目（プロジェクトID、項目）。
List<(String, NowItemRef)> itemsOf(HubRepository repo) => [
  for (final p in repo.actionableProjects)
    for (final i in p.nowItems)
      if (!i.resolved) (p.id, i),
];

void main() {
  test('持ち越した定例を今日もう一度選ぶと、続けた日数は残し、期日は選んだ時点のものにする', () {
    final key = 'a' * 64;
    final focus = TodayFocus(
      date: '2026-11-21',
      carry: [TodayPick('p', key, '請求書を出す', carried: 1, due: '2026-11-20')],
    ).add(TodayPick('p', key, '請求書を出す', due: '2026-11-27'));
    expect(focus.carry, isEmpty);
    expect(focus.picks.single.carried, 1);
    expect(focus.picks.single.due, '2026-11-27');
  });

  test('今日の3つは3件までで、同じ項目を重ねず、持ち越しから選ぶと続けた日数を残す', () {
    var t = const TodayFocus(date: '2026-11-21');
    t = t.add(pick('a')).add(pick('b')).add(pick('a'));
    expect(t.picks.map((p) => p.itemKey), [key('a'), key('b')]);
    t = t.add(pick('c'));
    expect(t.full((_) => true), isTrue);
    expect(() => t.add(pick('d')), throwsStateError);
    t = t.remove(key('b'));
    expect(t.picks.map((p) => p.itemKey), [key('a'), key('c')]);
    // 持ち越しの確認にある項目を選ぶと、持ち越しから移し、続けた日数はそのまま。
    final carried = TodayFocus(
      date: '2026-11-21',
      carry: [pick('e', carried: 2)],
    ).add(pick('e'));
    expect(carried.carry, isEmpty);
    expect(carried.picks.single.carried, 2);
  });

  test('日付が変わると、片付いていない項目だけを持ち越しの確認へ回し、続けた日数を数える', () {
    final t = TodayFocus(
      date: '2026-11-20',
      picks: [pick('a'), pick('b', carried: 1)],
      carry: [pick('c', carried: 2)],
    );
    // 同じ日なら何もしない。
    expect(identical(t.rollOver('2026-11-20', (_) => true), t), isTrue);
    final next = t.rollOver('2026-11-21', (p) => p.itemKey != key('a'));
    expect(next.date, '2026-11-21');
    expect(next.picks, isEmpty);
    // 片付いたaは消える。前の日に選んだbを先に置き、決めていなかった持ち越しcも日数を1つ増やす。
    expect(
      [for (final p in next.carry) (p.itemKey, p.carried)],
      [(key('b'), 2), (key('c'), 3)],
    );
    // 上限を超えるときは、古い持ち越しから手放し、前の日に選んだものを残す。
    final crowded = TodayFocus(
      date: '2026-11-20',
      picks: [pick('a'), pick('b'), pick('c')],
      carry: [
        for (final c in ['d', 'e', 'f', '1', '2']) pick(c),
      ],
    ).rollOver('2026-11-21', (_) => true);
    expect(crowded.carry.map((p) => p.projectId), [
      'p-a',
      'p-b',
      'p-c',
      'p-d',
      'p-e',
      'p-f',
    ]);
    // 読み直しても同じ状態になる（読むたびに日数は増えない）。
    expect(
      jsonEncode(TodayFocus.fromJson(next.toJson()).toJson()),
      jsonEncode(next.toJson()),
    );
  });

  test('1日を締めたときに「明日も」と残した項目は、次の日も今日の3つにそのまま残る', () {
    final closed = TodayFocus(
      date: '2026-11-20',
      picks: [pick('a', carried: 1), pick('b'), pick('c')],
      carry: [pick('d')],
    ).close('2026-11-20', keep: {key('a'), key('b'), key('d')});
    // 残すと決められるのは、今日の3つに入ったものだけ（3つ選んであるので、前の日の残りは入らない）。
    expect(closed.keep, {key('a'), key('b')});

    // 端末に保存しても、決めたことを忘れない。
    final stored = TodayFocus.fromJson(jsonDecode(jsonEncode(closed.toJson())));
    expect(stored.keep, closed.keep);

    // 同じ日のうちは変わらない。
    expect(stored.rollOver('2026-11-20', (_) => true).keep, closed.keep);

    // 次の日は、残すと決めたものだけが今日の3つに残り、ほかは持ち越しの確認へ回る。
    final next = stored.rollOver('2026-11-21', (_) => true);
    expect(next.picks.map((p) => p.itemKey), [key('a'), key('b')]);
    expect(next.picks.map((p) => p.carried), [2, 1]);
    expect(next.carry.map((p) => p.itemKey), [key('c'), key('d')]);
    // 決めたことは1回だけ使う。その日も締めなければ、次の日は確認へ回る。
    expect(next.keep, isEmpty);
    expect(next.rollOver('2026-11-22', (_) => true).picks, isEmpty);

    // 締めた後で片付いたものは残さない。
    final done = stored.rollOver('2026-11-21', (p) => p.itemKey != key('a'));
    expect(done.picks.map((p) => p.itemKey), [key('b')]);

    // 外したものは、残すと決めたことも消える。
    expect(closed.remove(key('a')).keep, {key('b')});
  });

  test('締めを取り消すと、締める前に選んでいた3つに戻る。締めた後に足したものは、入るだけ残す', () {
    final before = TodayFocus(
      date: '2026-12-01',
      picks: [pick('a', carried: 2), pick('b')],
      carry: [pick('d')],
    );
    final closed = before.close(
      '2026-12-01',
      keep: {key('b')},
      drop: {key('a')},
    );
    expect([for (final p in closed.picks) p.itemKey], [key('b')]);
    final again = closed.reopen(before);
    expect([for (final p in again.picks) p.itemKey], [key('a'), key('b')]);
    expect(again.picks.first.carried, 2);
    expect(again.keep, isEmpty);
    expect(again.carry.single.itemKey, key('d'));
    // 締めた後に選んだもの（前の日の残りから移したものを含む）。
    final added = closed.add(pick('d')).add(pick('c')).reopen(before);
    expect(
      [for (final p in added.picks) p.itemKey],
      [key('a'), key('b'), key('d')],
    );
    expect(added.carry, isEmpty);
    // 日付が変わっていたら、変わった後の選び方のままにする。
    final next = closed.rollOver('2026-12-02', (_) => true);
    expect(next.reopen(before), same(next));
    // 締める前が分からないとき（アプリを開き直した後など）は、「明日も」と残したことだけを消す。
    final unknown = closed.reopen(null);
    expect([for (final p in unknown.picks) p.itemKey], [key('b')]);
    expect(unknown.keep, isEmpty);
    expect(unknown.rollOver('2026-12-02', (_) => true).picks, isEmpty);
  });

  test('前の日の残りに答えないまま締めても、「明日も」と「外す」を選んだとおりに残す', () {
    List<String> names(List<TodayPick> list) => [
      for (final p in list) p.itemKey.substring(0, 1),
    ];
    final before = TodayFocus(
      date: '2026-12-01',
      picks: [pick('a')],
      carry: [
        pick('b', carried: 2),
        pick('c', carried: 1),
        pick('d', carried: 1),
        pick('e', carried: 1),
      ],
    );
    final closed = before.close(
      '2026-12-01',
      keep: {for (final c in 'abde'.split('')) key(c)},
      drop: {key('c')},
    );
    // 空いているところへ移し、入りきらない分は残りのままにする。
    expect(names(closed.picks), ['a', 'b', 'd']);
    expect(names(closed.carry), ['e']);
    expect(closed.keep, {key('a'), key('b'), key('d')});
    // 次の日は、確かめずに今日の3つに入り、入りきらなかった分だけを聞く。
    final next = closed.rollOver('2026-12-02', (_) => true);
    expect(names(next.picks), ['a', 'b', 'd']);
    expect([for (final p in next.picks) p.carried], [1, 3, 2]);
    expect(names(next.carry), ['e']);

    // 締めを取り消すと、移したものは残りに、外したものは元のところに戻る。
    expect(closed.reopen(before).toJson(), before.toJson());
    // 締めた後に選んだものは、残りから選んだものも、今日の3つに残す。
    final later = closed.remove(key('b')).add(pick('f')).reopen(before);
    expect(names(later.picks), ['a', 'f']);
    expect(names(later.carry), ['b', 'c', 'd', 'e']);
    final taken = before
        .close('2026-12-01', keep: {key('a')}, drop: {key('b')})
        .add(pick('c'))
        .reopen(before);
    expect(names(taken.picks), ['a', 'c']);
    expect(names(taken.carry), ['b', 'd', 'e']);

    // 今日の3つが片付いたもので埋まっていれば、片付いたものと入れ替わる。
    final full = TodayFocus(
      date: '2026-12-01',
      picks: [pick('a'), pick('b'), pick('c')],
      carry: [pick('d'), pick('e')],
    );
    bool open(TodayPick p) => p.itemKey != key('b');
    final swapped = full.close(
      '2026-12-01',
      keep: {for (final c in 'acde'.split('')) key(c)},
      open: open,
    );
    expect(names(swapped.picks), ['a', 'c', 'd']);
    expect(names(swapped.carry), ['e']);
    expect(swapped.reopen(full, open: open).toJson(), full.toJson());
  });

  test('締めを取り消して3つを超えるときは、締めた後に選んだものから外す。片付いたものがあれば、入れ替えて残す', () {
    final before = TodayFocus(
      date: '2026-12-01',
      picks: [pick('a'), pick('b'), pick('c')],
    );
    final later = before
        .close('2026-12-01', keep: {key('a')}, drop: {key('b'), key('c')})
        .add(pick('d'));
    expect(later.reopen(before).toJson(), before.toJson());
    final kept = later.reopen(before, open: (p) => p.itemKey != key('b'));
    expect(
      [for (final p in kept.picks) p.itemKey],
      [key('a'), key('c'), key('d')],
    );
  });

  test('決めた日時は、日付が変わっても残る。前の版の記録では、続けて残っている日数からさかのぼる', () {
    bool all(TodayPick _) => true;
    final at = DateTime.utc(2026, 12, 1, 3);
    expect(TodayFocus(date: '2026-12-01', at: at).chosenAt, isNull);
    final old = TodayFocus(date: '2026-12-01', picks: [pick('a')]),
        first = old.decided(at);
    // 何日か開かず、その後に答えずに開いても、「明日も」と残していても、行が替わっても、変わらない。
    for (final (focus, both) in [
      (first, '1 / 0'),
      (first.rollOver('2026-12-05', all).rollOver('2026-12-06', all), '0 / 1'),
      (
        first.close('2026-12-01', keep: {key('a')}).rollOver('2026-12-05', all),
        '1 / 0',
      ),
      (first.settle((_) => pick('f')), '1 / 0'),
      (first.keepAll(), '1 / 0'),
    ]) {
      expect('${focus.picks.length} / ${focus.carry.length}', both);
      expect(focus.chosenAt, at);
      expect(
        TodayFocus.fromJson(jsonDecode(jsonEncode(focus.toJson()))).chosenAt,
        at,
      );
    }
    // 前の版の記録では、その日のはじめ（見本の区切りの午前4時）と見る。
    DateTime start(String day) => DateTime.parse('${day}T04:00:00+09:00');
    expect(old.chosenAt, start('2026-12-01'));
    final daily = old.rollOver('2026-12-02', all).rollOver('2026-12-03', all);
    expect((daily.from, daily.chosenAt), ('2026-12-02', start('2026-12-01')));
    expect(old.rollOver('2026-12-05', all).chosenAt, start('2026-12-01'));
    // いちばん後に選んだものの日にする。
    final more = old
        .rollOver('2026-12-02', all)
        .add(pick('b'))
        .rollOver('2026-12-03', all);
    expect((more.carry.length, more.chosenAt), (2, start('2026-12-02')));
  });

  test('締めている間に日付が変わったら、「明日も」と残したものは確かめずに今日の3つへ入れる', () {
    final next = TodayFocus(
      date: '2026-12-01',
      picks: [pick('a'), pick('b'), pick('c')],
    ).rollOver('2026-12-02', (_) => true);
    expect(next.from, '2026-12-01');
    final closed = next.close(
      '2026-12-01',
      keep: {key('a'), key('c')},
      drop: {key('b')},
    );
    expect(closed.date, '2026-12-02');
    expect([for (final p in closed.picks) p.itemKey], [key('a'), key('c')]);
    expect(closed.picks.map((p) => p.carried), [1, 1]);
    expect(closed.carry, isEmpty);
    // 新しい日の「明日も」は、まだ決めていない。
    expect(closed.keep, isEmpty);
    // 新しい日に、もう3つ選んでいたら、入らない分は前の日の残りとして聞く。
    final busy = next
        .add(pick('d'))
        .add(pick('e'))
        .close('2026-12-01', keep: {key('a'), key('c')}, drop: {key('b')});
    expect(
      [for (final p in busy.picks) p.itemKey],
      [key('d'), key('e'), key('a')],
    );
    expect([for (final p in busy.carry) p.itemKey], [key('c')]);
  });

  test('3つ選んであっても、片付いたものがあれば、先に選んだものから入れ替わる', () {
    final focus = TodayFocus(
      date: '2026-12-01',
      picks: [pick('a'), pick('b'), pick('c')],
    );
    bool open(TodayPick p) => p.itemKey != key('b') && p.itemKey != key('c');
    expect(focus.full((_) => true), isTrue);
    expect(focus.full(open), isFalse);
    expect(() => focus.add(pick('d')), throwsStateError);
    final next = focus.add(pick('d'), open: open);
    expect(
      [for (final p in next.picks) p.itemKey],
      [key('a'), key('c'), key('d')],
    );
    // 件数はいつも3つまで。片付いていないものは、外れない。
    expect(
      () => next.add(pick('e'), open: (p) => p.itemKey != key('z')),
      throwsStateError,
    );
  });

  test('足したばかりの文は仮の名前で覚え、一覧に載ったら、その項目の選択に置き換える', () {
    final request = 'REQ-${'1' * 32}',
        added = TodayPick.added(request, '  ${'長' * 50}  ');
    // 文は40文字までにして覚え、端末に保存しても、足した依頼を忘れない。
    expect(added.text.length, lessThanOrEqualTo(41));
    expect(added.unassigned, isTrue);
    final saved = TodayPick.fromJson(added.toJson())!;
    expect((saved.request, saved.itemKey), (request, added.itemKey));

    final focus =
        TodayFocus(
              date: '2026-12-01',
              picks: [added, pick('a')],
              carry: [pick('b')],
            )
            .close('2026-12-01', keep: {added.itemKey, key('a')})
            .rollOver('2026-12-02', (_) => true);
    expect(focus.picks.first.carried, 1);
    // まだ載っていなければ、そのまま。
    expect(focus.settle((_) => null).toJson(), focus.toJson());
    // 載ったら置き換える。続けた日数と「明日も」は引き継ぎ、ほかの選択はそのまま。
    final kept = TodayFocus(
      date: focus.date,
      picks: focus.picks,
      carry: focus.carry,
      keep: {added.itemKey},
    );
    final settled = kept.settle((p) => p.request == request ? pick('c') : null);
    expect([for (final p in settled.picks) p.itemKey], [key('c'), key('a')]);
    expect(settled.picks.first.carried, 1);
    expect(settled.picks.first.request, isNull);
    expect(settled.keep, {key('c')});
    // 載った項目を、もう選んでいたら1つにする。持ち越しの確認に残っていたものも同じ。
    expect(
      [
        for (final p
            in kept
                .settle((p) => p.request == request ? pick('a') : null)
                .picks)
          p.itemKey,
      ],
      [key('a')],
    );
    final again = kept.settle((p) => p.request == request ? pick('b') : null);
    expect([for (final p in again.picks) p.itemKey], [key('b'), key('a')]);
    expect(again.carry, isEmpty);
    // 別の行に替わったものがなければ、何もしない。
    final plain = TodayFocus(date: '2026-12-01', picks: [pick('a')]);
    expect(plain.settle((_) => null), same(plain));
  });

  test('「明日も」の記録が壊れていても、選んでいる項目の分だけを使う', () {
    final read = TodayFocus.fromJson({
      'date': '2026-11-20',
      'picks': [pick('a').toJson()],
      'keep': [key('a'), key('z'), 3, 'x'],
    });
    expect(read.keep, {key('a')});
    expect(
      TodayFocus.fromJson({
        'date': '2026-11-20',
        'picks': [pick('a').toJson()],
        'keep': 'x',
      }).keep,
      isEmpty,
    );
  });

  test('壊れた記録は、読める項目だけを上限まで使う', () {
    final t = TodayFocus.fromJson({
      'date': '2026-11-21',
      'picks': [
        {'p': 'a', 'k': key('a'), 't': 'x'},
        {'p': 'a', 'k': key('a'), 't': '重複'},
        {'p': '', 'k': key('b'), 't': 'プロジェクトなし'},
        {'p': 'c', 'k': 'not-a-key', 't': '形の違う鍵'},
        'ゴミ',
        {'p': 'd', 'k': key('d'), 't': 'y', 'n': -1},
        {'p': 'e', 'k': key('e'), 't': 'z'},
        {'p': 'f', 'k': key('f'), 't': 'z'},
        {'p': 'g', 'k': key('9'), 't': '上限を超える'},
      ],
      'carry': 'ゴミ',
    });
    expect(t.picks.map((p) => p.projectId), ['a', 'e', 'f']);
    expect(t.carry, isEmpty);
    expect(TodayFocus.fromJson('ゴミ').isEmpty, isTrue);
    expect(TodayFocus.fromJson({'date': '昨日'}).date, isNull);
  });

  test('今日の3つは端末の設定にVaultごとに保存し、Vaultには何も書かず、翌日は持ち越しの確認になる', () async {
    final access = MemoryUIAccess();
    final files = multiProjectFiles();
    access.current = fixture(files);
    // 開き直すため、途中で閉じる（後片付けで二度閉じない）。
    final c = HubController(access, sampleLoader: () async => files);
    await c.useSample();
    final items = itemsOf(c.repository!);
    expect(items.length, greaterThanOrEqualTo(4));
    for (final (project, item) in items.take(3)) {
      await c.setToday(project, item.key, true);
    }
    expect(c.today.picks.map((p) => p.itemKey), [
      for (final (_, i) in items.take(3)) i.key,
    ]);
    await expectLater(
      c.setToday(items[3].$1, items[3].$2.key, true),
      throwsA(
        isA<StateError>().having((e) => e.message, 'message', contains('3件まで')),
      ),
    );
    // NOWにない項目は選べない。
    await expectLater(c.setToday('side-app', key('f'), true), throwsStateError);
    expect(access.requests, isEmpty);
    final saved = jsonDecode(access.states['settings.json']!) as Map;
    expect((saved['today'] as Map)['sample']['date'], hubToday());
    expect((saved['today'] as Map)['sample']['picks'], hasLength(3));

    // 前の日に選んだことにして、開き直す。選んだ項目は持ち越しの確認へ回る。
    (saved['today'] as Map)['sample']['date'] = '2000-01-01';
    access.states['settings.json'] = jsonEncode(saved);
    final target = c.location!;
    c.dispose();
    final d = HubController(access, sampleLoader: () async => files);
    addTearDown(d.dispose);
    await d.activate(target);
    expect(d.today.picks, isEmpty);
    expect(d.today.carry.map((p) => (p.itemKey, p.carried)), [
      for (final (_, i) in items.take(3)) (i.key, 1),
    ]);
    // 持ち越しは開いたときに記録し、読み直しても日数は増えない。
    await d.reload();
    expect(d.today.carry.map((p) => p.carried), [1, 1, 1]);
    // 今日も続ける・外す。
    await d.setToday(items[0].$1, items[0].$2.key, true);
    await d.dropCarried(items[1].$2.key);
    expect(d.today.picks.single.carried, 1);
    expect(d.today.carry.map((p) => p.itemKey), [items[2].$2.key]);
    await d.clearCarried();
    expect(d.today.carry, isEmpty);
    expect(access.requests, isEmpty);
  });

  test('NOWから見つからない項目も持ち越し、本人に外してもらう（同期の途中で見えないだけのこともある）', () {
    final files = multiProjectFiles();
    final repo = HubRepository(fixture(files));
    final (project, item) = itemsOf(repo).first;
    final chosen = TodayFocus(
      date: '2026-11-20',
      picks: [
        TodayPick(project, item.key, item.text),
        TodayPick(project, key('f'), '消えた項目'),
      ],
    );
    final next = chosen.rollOver('2026-11-21', (p) => todayOpen(repo, p));
    expect(next.carry.map((p) => p.itemKey), [item.key, key('f')]);
    expect(todayEntry(repo, chosen.picks[1]).missing, isTrue);
    expect(todayEntry(repo, chosen.picks[1]).text, '消えた項目');
  });

  test('設定を保存できなければ、選んだことにしない', () async {
    final access = FailingStateAccess();
    final files = multiProjectFiles();
    access.current = fixture(files);
    final c = HubController(access, sampleLoader: () async => files);
    addTearDown(c.dispose);
    await c.useSample();
    final (project, item) = itemsOf(c.repository!).first;
    access.fail = true;
    await expectLater(c.setToday(project, item.key, true), throwsStateError);
    expect(c.today.picks, isEmpty);
  });

  test('ホーム画面ウィジェットは、今日の3つに選んだ次の一手を先に出す', () {
    final repo = HubRepository(fixture(ownRows(multiProjectFiles())));
    const settings = HomeWidgetSettings(showText: true);
    expect(homeWidgetContent(repo, confirm: 0, settings: settings)['lines'], [
      '設定画面を作る。（別のアプリ）',
      'サンプルの検索を確認する。（AI Context Hub）',
    ]);
    final chosen = repo.projects['context-hub']!.nowItems.firstWhere(
      (i) => i.section == 'next',
    );
    expect(
      homeWidgetContent(
        repo,
        confirm: 0,
        settings: settings,
        focus: TodayFocus(
          picks: [TodayPick('context-hub', chosen.key, chosen.text)],
        ),
      )['lines'],
      ['サンプルの検索を確認する。（AI Context Hub）', '設定画面を作る。（別のアプリ）'],
    );
  });

  testWidgets('次の一手から「今日やる」を選ぶと、「今日」のいちばん上に出て、右の欄から外せる', (tester) async {
    tester.view.physicalSize = const Size(1280, 2400);
    tester.view.devicePixelRatio = 1;
    final access = MemoryUIAccess();
    await access.init();
    final files = multiProjectFiles();
    access.current = VaultSnapshot(files);
    final c = HubController(access, sampleLoader: () async => files);
    addTearDown(() async {
      c.dispose();
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(ContextHubApp(controller: c));
    await tester.pumpAndSettle();
    await tester.tap(find.text('サンプルで試す'));
    await tester.pumpAndSettle();
    // 何も選んでいなければ、選べることだけを出す。
    expect(find.byKey(const Key('today-blank')), findsOneWidget);
    await openPage(tester, 'next');
    final item = c.repository!.projects['side-app']!.nowItems.firstWhere(
      (i) => i.section == 'next',
    );
    final short = item.key.substring(0, 12);
    // AIが拾った候補を選ぶと、自分のやることとして、まん中の一覧に移る。
    await openNextRow(tester, short);
    await tester.tap(find.byKey(Key('today-$short')));
    await tester.pumpAndSettle();
    expect(nextCount(tester), '1件');
    // 右の欄の「今日の3つ」で、選んだことが分かり、外すこともできる。
    await openNextRow(tester, short);
    expect(
      tester.widget<HubOperation>(find.byKey(Key('today-$short'))).selected,
      isTrue,
    );
    // 「今日」のいちばん上に出る。
    await openPage(tester, 'home');
    final row = find.byKey(Key('today-row-$short'));
    expect(row, findsOneWidget);
    expect(find.text('1 / 3'), findsOneWidget);
    expect(
      tester.getTopLeft(find.byKey(const Key('today'))).dy,
      lessThan(tester.getTopLeft(find.byKey(const Key('today-continue'))).dy),
    );
    // 行を押すと右に中身が出て、そこから外せる。次の一手には残る。
    await openRow(tester, row);
    await tester.tap(find.byKey(Key('today-$short')));
    await tester.pumpAndSettle();
    expect(row, findsNothing);
    expect(c.today.picks, isEmpty);
    expect(access.requests, isEmpty);
  });

  testWidgets('前の日の残りに、今日もやる・外すで答えられ、3日続くと注意を添える', (tester) async {
    tester.view.physicalSize = const Size(1280, 2400);
    tester.view.devicePixelRatio = 1;
    final access = MemoryUIAccess();
    await access.init();
    final files = multiProjectFiles();
    access.current = VaultSnapshot(files);
    final repo = HubRepository(fixture(files));
    final items = itemsOf(repo);
    access.states['settings.json'] = jsonEncode({
      'handle': 'sample',
      'name': 'サンプル',
      'identity': 'sample',
      'today': {
        'sample': {
          'date': '2000-01-01',
          'picks': [
            for (final (p, i) in items.take(2))
              {'p': p, 'k': i.key, 't': i.text, 'n': 2},
          ],
        },
      },
    });
    final c = HubController(access, sampleLoader: () async => files);
    addTearDown(() async {
      c.dispose();
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(ContextHubApp(controller: c));
    await tester.pumpAndSettle();
    if (c.location == null) {
      await tester.tap(find.text('サンプルで試す'));
      await tester.pumpAndSettle();
    }
    String asked() =>
        tester.widget<PhraseText>(find.byKey(const Key('today-carry'))).data!;
    expect(asked(), '前の日の残りです。今日もやりますか？');
    // 2件以上あるときは、まとめても外せる。
    expect(find.byKey(const Key('today-carry-clear')), findsOneWidget);
    final first = items[0].$2.key.substring(0, 12),
        second = items[1].$2.key.substring(0, 12);
    expect(find.textContaining('3日続けて残っています。小さく分けると'), findsNWidgets(2));
    await tester.tap(find.byKey(Key('today-keep-$first')));
    await tester.pumpAndSettle();
    expect(find.text('1 / 3'), findsOneWidget);
    expect(find.byKey(Key('today-row-$first')), findsOneWidget);
    expect(find.byKey(Key('today-carried-$first')), findsNothing);
    expect(find.byKey(Key('today-carried-$second')), findsOneWidget);
    expect(find.byKey(const Key('today-carry-clear')), findsNothing);
    await settleRows(tester);
    await tester.tap(find.byKey(Key('today-drop-$second')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('today-carry')), findsNothing);
    expect(noticeText(tester), contains('次の一手に残っています'));
    expect(c.today.picks.single.itemKey, items[0].$2.key);
  });

  test('定例は、選んだ日から後に回を片付けていれば持ち越さない', () {
    final repo = HubRepository(
      fixture(
        withClearedRound(
          fixtureFiles(),
          due: '2026-11-27',
          clearedAt: '2026-11-20T03:00:00Z',
        ),
      ),
    );
    final project = repo.projects[projectId]!, item = project.nowItems.first;
    expect((item.key, item.repeating), (nextKey, true));
    // 回を片付ける前（期日が今回の分のとき）に選んだもの。
    final before = HubRepository(
      fixture(withRepeat(fixtureFiles(), 0, due: '2026-11-20')),
    ).projects[projectId]!;
    final chosen = TodayPick.of(before.id, before.nowItems.first);
    expect((chosen.itemKey, chosen.due), (nextKey, '2026-11-20'));
    expect(TodayPick.fromJson(chosen.toJson())!.due, '2026-11-20');
    expect(chosen.carry().due, '2026-11-20');
    // 定例は回を片付けても項目が欄に残る。選んだ日を渡さなければ、片付いたとは決めない。
    expect(todayOpen(repo, chosen), isTrue);
    expect(todayOpen(repo, chosen, since: '2026-11-20'), isFalse);
    // 反映が日付をまたいだ回（選んだ日より後の記録）も、片付けたものとして扱う。
    expect(todayOpen(repo, chosen, since: '2026-11-19'), isFalse);
    // 回を片付けた後の日に選び直したものは、まだ片付いていない。
    expect(todayOpen(repo, chosen, since: '2026-11-21'), isTrue);
    final next = TodayFocus(
      date: '2026-11-20',
      picks: [chosen],
    ).rollOver('2026-11-21', (p) => todayOpen(repo, p, since: '2026-11-20'));
    expect(next.carry, isEmpty);
    // 同じ日に回を片付けた後で選んだもの（選んだときの期日が、もう次の回）は、選んだ後には片付けていない。
    final after = TodayPick.of(project.id, item);
    expect(after.due, '2026-11-27');
    expect(todayOpen(repo, after, since: '2026-11-20'), isTrue);
    // 期日を覚えていない前の版の選択は、日付だけで見分ける。
    final legacy = TodayPick(projectId, item.key, item.text);
    expect(todayOpen(repo, legacy, since: '2026-11-20'), isFalse);
    // 回を片付けていない定例は、ほかの項目と同じく持ち越す。
    final plain = HubRepository(
      fixture(withRepeat(fixtureFiles(), 0, due: '2026-11-20')),
    );
    expect(todayOpen(plain, chosen, since: '2026-11-20'), isTrue);
  });

  testWidgets('今日の3つの定例は「今回を完了」で回だけを片付け、定例そのものは終わらせない', (tester) async {
    tester.view.physicalSize = const Size(1280, 2400);
    tester.view.devicePixelRatio = 1;
    final access = MemoryUIAccess();
    await access.init();
    final files = withRepeat(fixtureFiles(), 0, due: '2026-11-16');
    access.current = fixture(files);
    final c = HubController(access, sampleLoader: () async => files);
    addTearDown(() {
      c.dispose();
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(ContextHubApp(controller: c));
    await tester.pumpAndSettle();
    await tester.tap(find.text('サンプルで試す'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('project-$projectId')).first);
    await tester.pumpAndSettle();
    final short = nextKey.substring(0, 12);
    await tester.ensureVisible(find.byKey(Key('today-$short')));
    await tester.tap(find.byKey(Key('today-$short')));
    await tester.pumpAndSettle();
    await openPage(tester, 'home');
    // 丸を押すと、今回の分だけを片付ける。「完了にする」（定例をやめる報告）は出さない。
    Finder inRow(Finder f) =>
        find.descendant(of: find.byKey(Key('today-row-$short')), matching: f);
    final done = inRow(find.byKey(Key('round-done-$short')));
    expect(done, findsOneWidget);
    expect(find.byKey(Key('resolve-$short')), findsNothing);
    await tester.tap(done);
    await tester.pumpAndSettle();
    final request = parseMarkdown(access.requests.values.single).meta;
    expect(
      (request['operation'], request['action'], request['due']),
      ('item-occurrence', 'done', '2026-11-16'),
    );

    // 依頼が同期されて反映待ちの間は、済んだものとして示し、同じ操作を重ねて出さない。
    access.current = fixture({
      ...files,
      for (final e in access.requests.entries) 'Input/${e.key}.md': e.value,
    });
    await c.reload();
    await tester.pumpAndSettle();
    expect(inRow(find.text('反映待ち')), findsOneWidget);
    expect(find.byKey(Key('round-done-$short')), findsNothing);
    expect(find.byKey(Key('resolve-$short')), findsNothing);
    final pending = c.repository!;
    expect(todayOpen(pending, c.today.picks.single), isFalse);

    // 本体が次の回の期日を付けたら、今回の分は片付いたと示す（項目は欄に残り、定例は続く）。
    final now = DateTime.now().toUtc(),
        nextDue = addScheduleDays(hubToday(now), 7);
    access.current = fixture(
      withClearedRound(files, due: nextDue, clearedAt: now.toIso8601String()),
    );
    await c.reload();
    await tester.pumpAndSettle();
    expect(
      inRow(
        find.textContaining(
          '今回の分は片付きました（次は${nextDate(nextDue, hubToday(now), weekday: true)}）',
        ),
      ),
      findsOneWidget,
    );
    expect(find.byKey(Key('round-done-$short')), findsNothing);
    expect(find.byKey(const Key('today-all-done')), findsOneWidget);
    final item = c.repository!.projects[projectId]!.nowItems.first;
    expect((item.repeating, item.resolved), (true, false));
  });

  testWidgets('前の日の残りの定例は、今回の分を片付けたら、今日もやるかを聞かない', (tester) async {
    tester.view.physicalSize = const Size(1280, 2400);
    tester.view.devicePixelRatio = 1;
    final access = MemoryUIAccess();
    await access.init();
    final files = withRepeat(fixtureFiles(), 0, due: '2026-11-16');
    access.current = fixture(files);
    final short = nextKey.substring(0, 12);
    access.states['settings.json'] = jsonEncode({
      'handle': 'sample',
      'name': 'サンプル',
      'identity': 'sample',
      'today': {
        'sample': {
          'date': hubToday(),
          'from': addScheduleDays(hubToday(), -1),
          'carry': [
            {
              'p': projectId,
              'k': nextKey,
              't': '定例の項目',
              'n': 1,
              'd': '2026-11-16',
            },
          ],
        },
      },
    });
    final c = HubController(access, sampleLoader: () async => files);
    addTearDown(() {
      c.dispose();
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(ContextHubApp(controller: c));
    await tester.pumpAndSettle();
    if (c.location == null) {
      await tester.tap(find.text('サンプルで試す'));
      await tester.pumpAndSettle();
    }
    final row = find.byKey(Key('today-carried-$short')),
        keep = find.byKey(Key('today-keep-$short'));
    expect(row, findsOneWidget);
    expect(keep, findsOneWidget);

    // その場で今回の分を片付けると、反映されるまでは送ったことを示し、今日もやるかは聞かない。
    await tester.tap(find.byKey(Key('round-done-$short')));
    await tester.pumpAndSettle();
    access.current = fixture({
      ...files,
      for (final e in access.requests.entries) 'Input/${e.key}.md': e.value,
    });
    await c.reload();
    await tester.pumpAndSettle();
    expect(row, findsOneWidget);
    expect(keep, findsNothing);
    expect(
      tester.widget<PhraseText>(find.byKey(const Key('today-carry'))).data,
      '昨日の残りです。',
    );

    // 反映されたら、もう残りではないので並べない。
    final now = DateTime.now().toUtc();
    access.current = fixture(
      withClearedRound(
        files,
        due: addScheduleDays(hubToday(now), 7),
        clearedAt: now.toIso8601String(),
      ),
    );
    await c.reload();
    await tester.pumpAndSettle();
    expect(row, findsNothing);
    expect(find.byKey(const Key('today-carry')), findsNothing);
  });
}

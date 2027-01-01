import 'dart:convert';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/intake_features.dart'
    show unassignedScope;
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/next_list.dart' show nextItemId;
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/today.dart' show todayOpen;
import 'package:context_hub_client/ui/hub/hub_view.dart';
import 'package:context_hub_client/ui/hub/next_pane.dart';
import 'package:context_hub_client/ui/hub/next_row.dart'
    show nextDate, nextWritten;
import 'package:context_hub_client/ui/look/buttons.dart';
import 'package:context_hub_client/ui/look/row.dart';
import 'package:context_hub_client/ui/look/selectable_phrase.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'milestones_revisits_test.dart' show ulidId;
import 'nav_helpers.dart';
import 'next_access.dart';
import 'next_vault.dart';
import 'package:context_hub_client/ui/look/select.dart';
import 'record_vault.dart';

/// 「いつかやる」の画面。種類ごとの一覧と、行を押したところ（右の欄か、下から出る面）に出る、中身と見直す操作。

String _on(int days) => addScheduleDays(hubToday(), days);

/// 「いつかやる」に置いた印。[since]日前に置き、[reviewed]日前に見直した。
Map<String, Object?> _kept(int n, int since, [int? reviewed]) => {
  'someday': {
    'id': ulidId('SMD', n),
    'since': _on(-since),
    'reviewed': _on(-(reviewed ?? since)),
  },
};

/// 何もしていない行、置いて長い自分の行（プロジェクト未定）、見直した行、今日置いた問い。
final _seeds = [
  const Seed('机を置く場所の幅を測る', day: 3),
  Seed('物置の棚を作る', day: 4, project: unassignedScope, marks: _kept(1, 41)),
  Seed('単語帳を作る', day: 5, marks: _kept(2, 20, 7)),
  Seed('朝の時間をどうするか', day: 6, kind: SeedKind.question, marks: _kept(3, 0)),
];

/// 休んでいるプロジェクト。手がかりを残したものと、また始めるかを考える日を決めたもの。
const _garden = 'garden', _novel = 'novel';

/// アイデアのメモ。要約がメモと違うものと、メモの文のままのもの、しまったもの。
final _memos = [
  Memo(
    1,
    'ベランダが空いている。日当たりもよさそう。',
    at: '${_on(-50)}T01:00:00Z',
    idea: 'ベランダでトマトを育てる',
  ),
  Memo(2, '寝る前に本を読む', at: '${_on(-30)}T01:00:00Z', idea: '寝る前に本を読む'),
  Memo(3, '古い椅子を塗り直す', at: '${_on(-30)}T01:00:00Z', idea: '古い椅子を塗り直す'),
];

/// 本体が書く形で、休んでいるプロジェクトとアイデアを足し、項目の印（`someday`）と合わせて、「いつかやる」の一覧を作る。
Map<String, String> _withSomeday(Map<String, String> files) {
  final out = withMemoList(files, _memos), entries = <Map<String, Object?>>[];
  void add(String kind, int since, int reviewed, Map<String, Object?> more) =>
      entries.add({
        'kind': kind,
        'since': _on(-since),
        'reviewed': _on(-reviewed),
        ...more,
      });
  for (final (id, since, resume) in [(_garden, 80, null), (_novel, 12, 9)]) {
    final path = '10_projects/$id/project.md', doc = parseMarkdown(out[path]!);
    out[path] = encodePacket({...doc.meta, 'status': 'paused'}, doc.body);
    out['90_system/project-status/${ulidId('PST', since)}.json'] = jsonEncode({
      'schema_version': 1,
      'id': ulidId('PST', since),
      'project_id': id,
      'from': 'active',
      'to': 'paused',
      'before_hash': 'a' * 64,
      'after_hash': 'b' * 64,
      'source': 'flutter',
      'changed_at': '${_on(-since)}T03:00:00.000Z',
      if (id == _garden) 'note': '苗の本を読んでから',
    });
    add('project', since, since, {
      'project_id': id,
      'title': doc.meta['title'],
      if (resume != null) 'resume_on': _on(resume),
    });
  }
  for (final (n, since, reviewed) in [(1, 46, 46), (2, 25, 11)]) {
    final id = ulidId('IDEA', n);
    add('idea', since, reviewed, {
      'idea_id': id,
      'summary': _memos[n - 1].idea,
      'path': '20_ideas/$id.md',
    });
  }
  for (final MapEntry(key: path, :value) in out.entries.toList()) {
    if (!path.startsWith('90_system/now-items/')) continue;
    final list = jsonDecode(value) as Map<String, dynamic>;
    for (final item in list['items'] as List) {
      if ((item as Map)['someday'] case final Map mark?) {
        final scope = list['project'];
        entries.add({
          'kind': 'item',
          'scope': scope,
          'title': scope == unassignedScope ? 'プロジェクト未定' : 'AI Context Hub',
          'item_key': item['key'],
          'section': item['section'],
          'label': item['label'],
          'text': item['text'],
          'since': mark['since'],
          'reviewed': mark['reviewed'],
        });
      }
    }
  }
  entries.sort((a, b) => '${a['reviewed']}'.compareTo('${b['reviewed']}'));
  return {
    ...out,
    '90_system/someday.json': jsonEncode({
      'schema_version': 1,
      'generated_at': '${_on(0)}T00:00:00.000Z',
      'review_days': 30,
      'entries': entries,
      'closed_ideas': [
        {'idea_id': ulidId('IDEA', 3), 'action': 'drop', 'on': _on(-3)},
      ],
    }),
  };
}

Finder at(String key) => find.byKey(Key(key));

/// 一覧の行の鍵に付く、対象の名前の頭。
String _tag(String ref) => digest(ref).substring(0, 12);

final _shelf = _tag('item:$unassignedScope:${seedKey(_seeds, 1)}'),
    _words = _tag('item:context-hub:${seedKey(_seeds, 2)}'),
    _morning = _tag('item:context-hub:${seedKey(_seeds, 3)}'),
    _tomato = _tag('idea:${ulidId('IDEA', 1)}'),
    _reading = _tag('idea:${ulidId('IDEA', 2)}'),
    _resting = _tag('project:$_garden'),
    _writing = _tag('project:$_novel');

/// 「いつかやる」を開く。
Future<(HubController, SeedAccess)> _open(
  WidgetTester t, {
  Size size = const Size(1280, 1600),
  Map<String, String> Function(Map<String, String> files)? change,
}) async {
  final (c, access) = await startNext(
    t,
    _seeds,
    size: size,
    projects: {
      _garden: (title: '庭の手入れ', moved: '${_on(-80)}T09:00:00+09:00'),
      _novel: (title: '小説', moved: '${_on(-12)}T09:00:00+09:00'),
    },
    change: (files) => change?.call(_withSomeday(files)) ?? _withSomeday(files),
  );
  await openPage(t, 'someday');
  return (c, access);
}

/// 行[tag]の部品。
HubRow _row(WidgetTester t, String tag) {
  final row = at('someday-$tag'),
      inside = find.descendant(of: row, matching: find.byType(HubRow));
  return t.widget<HubRow>(inside.evaluate().isEmpty ? row : inside);
}

/// 行[tag]を押して、中身を出す。
Future<void> _press(WidgetTester t, String tag) async {
  await openRow(t, at('someday-$tag'));
  await settleRows(t);
}

/// 右の欄か、下から出る面の題。
String _title(WidgetTester t) => t
    .widget<SelectablePhrase>(
      find
          .descendant(
            of: at('next-sheet').evaluate().isEmpty
                ? at('next-pane')
                : at('next-sheet'),
            matching: find.byType(SelectablePhrase),
          )
          .first,
    )
    .data;

/// 送った依頼。
Map<String, Object?> _sent(SeedAccess access) => access.sent.last.meta;

bool _enabled(WidgetTester t, String key) =>
    t.widget<ButtonStyleButton>(at(key)).onPressed != null;

void main() {
  testWidgets('種類ごとに、長く見直していない順に並べて、置いてからの長さを添える', (t) async {
    await _open(t);
    expect(t.widget<Text>(at('someday-count')).data, '7件');
    double top(String key) => t.getTopLeft(at(key)).dy;
    final order = [
      'someday-title',
      'someday-items',
      for (final tag in [_shelf, _words, _morning]) 'someday-$tag',
      'someday-projects',
      for (final tag in [_resting, _writing]) 'someday-$tag',
      'someday-ideas',
      for (final tag in [_tomato, _reading]) 'someday-$tag',
      'someday-closed',
    ];
    expect([
      for (final key in order) top(key),
    ], [for (final key in order) top(key)]..sort());
    expect(
      [
        for (final tag in [
          _shelf,
          _words,
          _morning,
          _resting,
          _writing,
          _tomato,
          _reading,
        ])
          (_row(t, tag).when, _row(t, tag).late),
      ],
      [
        ('置いてから41日', true),
        ('見直してから7日', false),
        ('今日置いた', false),
        ('休んでから80日', true),
        ('${nextDate(_on(9), hubToday())}に見直す', false),
        ('置いてから46日', true),
        ('見直してから11日', false),
      ],
    );
    // 休みにしたときの手がかりと、要約と違うもとのメモを添える。
    expect(_row(t, _resting).memo, '苗の本を読んでから');
    expect(_row(t, _tomato).memo, _memos[0].text);
    expect(_row(t, _reading).memo, isNull);
    // 自分で足した行の頭に本体が付ける語は、出さない。
    expect(find.textContaining('本人が追加'), findsNothing);
    // 置いていない行は並べない。
    expect(find.text(_seeds[0].text), findsNothing);
  });

  testWidgets('長く見直していないものは「確認」でまとめて見直し、「いつかやる」へ戻れる', (t) async {
    await _open(t);
    expect(t.widget<HubLine>(at('someday-stale')).note, '3件');
    await press(t, at('someday-stale'));
    await settleRows(t);
    for (final tag in [_shelf, _resting, _tomato]) {
      expect(at('confirm-entry-$tag'), findsOne);
    }
    expect(at('confirm-entry-$_words'), findsNothing);
    await t.binding.handlePopRoute();
    await settleRows(t);
    expect(at('someday-title'), findsOne);
  });

  testWidgets('項目を押すと操作を出し、「いまやる」で元の欄へ戻し、取り消せる', (t) async {
    final (c, access) = await _open(t);
    expect(at('someday-help'), findsOne);
    await _press(t, _words);
    expect(_title(t), '単語帳を作る');
    expect(
      find.descendant(
        of: at('someday-label-${seedTag(_seeds, 2)}'),
        matching: find.text('最後に見直したのは${nextWritten(_on(-7), hubToday())}'),
      ),
      findsOne,
    );
    // 今日やることには、戻してからでないと入れられない。
    final today = 'today-${seedTag(_seeds, 2)}';
    expect(t.widget<HubOperation>(at(today)).onPressed, isNull);
    await press(t, at('pane-someday-start'));
    await settleRows(t);
    expect(
      (
        _sent(access)['operation'],
        _sent(access)['project_id'],
        _sent(access)['item_key'],
        _sent(access)['someday'],
      ),
      ('item-someday', 'context-hub', seedKey(_seeds, 2), null),
    );
    // 反映を待つ間は、重ねて決めない。
    expect(_row(t, _words).sent, isTrue);
    expect(at('someday-actions'), findsNothing);
    final id = access.requests.keys.single;
    expect(waitingText(t, 'pane-pending-$id'), '「いまやる」は、まだ反映されていません。');
    // 今日やることには、反映を待たずに入れられて、片付いたものとは見なさない。
    await press(t, at(today));
    expect(c.today.picked(seedKey(_seeds, 2)), isTrue);
    expect(todayOpen(c.repository!, c.today.picks.single), isTrue);
    await press(t, at(today));
    await press(t, at('pane-withdraw-$id'));
    await settleRows(t);
    expect(access.requests, isEmpty);
    expect(at('someday-actions'), findsOne);
    expect(c.pending, isEmpty);
  });

  testWidgets('プロジェクト未定の項目も、このまま置く・もうやらないを選べる', (t) async {
    final (_, access) = await _open(t);
    await _press(t, _shelf);
    await press(t, at('pane-someday-keep'));
    await settleRows(t);
    expect(_sent(access)['project_id'], unassignedScope);
    expect(_sent(access)['someday'], {'since': _on(-41), 'reviewed': _on(0)});
    await press(t, at('pane-withdraw-${access.requests.keys.single}'));
    await settleRows(t);
    await press(t, at('pane-someday-drop'));
    await settleRows(t);
    expect(
      (
        _sent(access)['operation'],
        _sent(access)['action'],
        _sent(access)['reason'],
      ),
      ('item-resolution', 'exclude', 'outdated'),
    );
  });

  testWidgets('今日置いたものは、このまま置くを押せない', (t) async {
    await _open(t);
    await _press(t, _morning);
    expect(_enabled(t, 'pane-someday-keep'), isFalse);
    expect(find.text('今日見直しました'), findsOne);
    expect(_enabled(t, 'pane-someday-start'), isTrue);
  });

  testWidgets('休んでいるプロジェクトは、手がかりを添えて、また始める・まだ休む・終わりにするから選ぶ', (t) async {
    final (_, access) = await _open(t);
    await _press(t, _resting);
    expect(_title(t), '庭の手入れ');
    expect(find.text('苗の本を読んでから'), findsWidgets);
    expect(at('pane-someday-keep'), findsNothing);
    // 終わりにするときは、残っているものと締めのひとことを聞く。
    await press(t, at('pane-someday-drop'));
    await settleRows(t);
    expect(find.text('「庭の手入れ」を終わりにする'), findsOne);
    await t.tap(find.text('やめる'));
    await settleRows(t);
    expect(access.requests, isEmpty);
    // まだ休む日を選ぶ。
    await press(t, at('pane-someday-rest'));
    await press(t, at('project-resume-3か月後'));
    await press(t, at('project-rest-submit'));
    await settleRows(t);
    expect(
      (
        _sent(access)['operation'],
        _sent(access)['target_id'],
        _sent(access)['action'],
        _sent(access)['on'],
      ),
      ('someday-review', _garden, 'keep', _on(0)),
    );
    expect(at('someday-asked'), findsOne);
    expect(at('someday-actions'), findsNothing);
    await press(t, at('pane-withdraw-${access.requests.keys.single}'));
    await settleRows(t);
    await press(t, at('pane-someday-start'));
    await settleRows(t);
    expect(
      (
        _sent(access)['operation'],
        _sent(access)['project_id'],
        _sent(access)['status'],
      ),
      ('project-status', _garden, 'active'),
    );
  });

  testWidgets('アイデアは、もとのメモとつないで出し、始めると最初の次の一手を足せる', (t) async {
    final (_, access) = await _open(t);
    await _press(t, _tomato);
    expect(_title(t), 'ベランダでトマトを育てる');
    expect(
      find.descendant(
        of: at('source-record'),
        matching: find.textContaining('ベランダが空いている'),
      ),
      findsOne,
    );
    await press(t, at('pane-someday-start'));
    await settleRows(t);
    expect(
      (
        _sent(access)['operation'],
        _sent(access)['target'],
        _sent(access)['target_id'],
        _sent(access)['action'],
      ),
      ('someday-review', 'idea', ulidId('IDEA', 1), 'start'),
    );
    expect(at('action-dialog'), findsOne);
    // どのプロジェクトのことかは決まっていないので、未定から選ぶ。
    expect(
      t.widget<HubSelect<String>>(at('action-project')).value,
      unassignedScope,
    );
  });

  testWidgets('しまったアイデアと、開いたアイデアの記録へ移れて、「戻る」で同じ中身に戻る', (t) async {
    await _open(t);
    await press(t, at('someday-closed'));
    await settleRows(t);
    expect(foundCount(t), 1);
    await t.binding.handlePopRoute();
    await settleRows(t);
    await _press(t, _tomato);
    await press(t, at('someday-go'));
    await settleRows(t);
    expect(at('record-body'), findsOne);
    await t.binding.handlePopRoute();
    await settleRows(t);
    expect(_title(t), 'ベランダでトマトを育てる');
  });

  testWidgets('狭い画面では下から面を出し、決めると閉じて、一覧に反映待ちの印を付ける', (t) async {
    final (_, access) = await _open(t, size: const Size(412, 900));
    await _press(t, _reading);
    expect(at('next-sheet'), findsOne);
    await press(t, at('pane-someday-keep'));
    await settleRows(t);
    expect(at('next-sheet'), findsNothing);
    expect(_sent(access)['action'], 'keep');
    await showInNext(t, at('someday-$_reading'));
    expect(_row(t, _reading).sent, isTrue);
    expect(t.takeException(), isNull);
  });

  testWidgets('Escは右の欄だけを閉じ、「戻る」で「次の一手」へ戻る', (t) async {
    await _open(t);
    await _press(t, _resting);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await settleRows(t);
    expect(at('pane-close'), findsNothing);
    expect(at('someday-title'), findsOne);
    await press(t, at('page-back'));
    await settleRows(t);
    expect(at('next-someday'), findsOne);
  });

  testWidgets('一覧にない項目は開けず、理由を添える', (t) async {
    await _open(
      t,
      change: (files) {
        final list = jsonDecode(
              files['90_system/someday.json']!,
            ) as Map<String, dynamic>,
            item = (list['entries'] as List).firstWhere(
              (e) => (e as Map)['kind'] == 'item' && e['text'] == '単語帳を作る',
            );
        item['item_key'] = 'f' * 64;
        return {...files, '90_system/someday.json': jsonEncode(list)};
      },
    );
    final gone = _row(t, _tag('item:context-hub:${'f' * 64}'));
    expect(gone.onTap, isNull);
    expect(gone.note, contains('見つかりません'));
  });

  testWidgets('空・まだ一覧がない・対応していない本体では、その理由を書く', (t) async {
    final (c, access) = await _open(t);
    Future<void> put(Map<String, String> files) async {
      access.files = files;
      await c.reload();
      await settleRows(t);
    }

    final files = access.files;
    await put({
      ...files,
      '90_system/someday.json': jsonEncode({
        ...jsonDecode(files['90_system/someday.json']!) as Map,
        'entries': <Object?>[],
        'closed_ideas': <Object?>[],
      }),
    });
    expect(at('someday-empty'), findsOne);
    expect(at('someday-count'), findsNothing);
    await put({...files}..remove('90_system/someday.json'));
    expect(at('someday-missing'), findsOne);
    final old = jsonDecode(files['90_system/intake-features.json']!) as Map;
    old['operations'] = [
      for (final o in old['operations'] as List)
        if (o != 'item-someday' && o != 'someday-review') o,
    ];
    await put(
      {...files, '90_system/intake-features.json': jsonEncode(old)}
        ..remove('90_system/someday.json'),
    );
    expect(at('someday-unsupported'), findsOne);
  });

  testWidgets('自分の行は1回で「いつかやる」へ移し、AIが書いた行は先に確かめる', (t) async {
    final seeds = [
      _seeds[0],
      const Seed('見積もりを2社から取る', day: 4, kind: SeedKind.summary),
    ];
    final (_, access) = await startNext(t, seeds);
    Future<void> move(int index) async {
      final tag = seedTag(seeds, index);
      t
          .state<HubViewState>(find.byType(HubView))
          .openPane(
            nextItemId('context-hub', seedKey(seeds, index)),
            wide: true,
          );
      await settleRows(t);
      await openItemMore(t, tag);
      await press(t, at('someday-$tag'));
      await settleRows(t);
    }

    await move(0);
    expect(at('confirm-action'), findsNothing);
    expect(_sent(access)['operation'], 'item-someday');
    expect(_sent(access)['someday'], {'since': _on(0)});
    await move(1);
    expect(find.textContaining('言い回しが変わると「いつかやる」から外れます'), findsOne);
    await press(t, at('confirm-action'));
    await settleRows(t);
    expect(access.sent, hasLength(2));
  });
}

import 'dart:convert';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/next_list.dart' show nextItemId;
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/ui/hub/hub_common.dart';
import 'package:context_hub_client/ui/hub/hub_view.dart';
import 'package:context_hub_client/ui/hub/item_more.dart';
import 'package:context_hub_client/ui/hub/next_row.dart';
import 'package:context_hub_client/ui/look/selectable_phrase.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'nav_helpers.dart';
import 'next_access.dart';
import 'next_vault.dart';

/// 行を押したところ（右の欄か、下から出る面）に出る、項目1つの中身。

const _project = 'context-hub';

String _on(int days) => addScheduleDays(hubToday(), days);

const _measure = Seed('机を置く場所の幅を測る', day: 3),
    _order = Seed('棚を注文する', day: 4),
    _color = Seed('棚の色をどうするか', day: 5, kind: SeedKind.question),
    _plain = [_measure, _order, _color];

Seed _with(Seed seed, Map<String, Object?> marks) =>
    Seed(seed.text, day: seed.day, kind: seed.kind, marks: marks);

/// [index]番目を先に済ませること。
Map<String, Object?> _after(int index) => {
  'after': {
    'id': 'BLK-${'1' * 26}',
    'items': [
      {
        'project_id': _project,
        'item_key': seedKey(_plain, index),
        'section': 'next',
        'text': _plain[index].text,
        'input_id': seedInput(index),
      },
    ],
  },
};

/// [_done]の日の、動きの前に置く言い方（「11/28に」）。
String _doneOn() => nextOn('2026-11-28', hubToday());

const _done = {
  'resolution': {
    'id': 'RES-01KB0000000000000000000001',
    'at': '2026-11-28T09:00:00+09:00',
  },
};

final _steps = {
  'steps': {
    'id': 'STP-${'1' * 26}',
    'items': ['巻き尺を出す', '壁の幅を測る', '写真を撮る'],
    'done': 1,
  },
};

Finder at(String key) => find.byKey(Key(key));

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

NowItemRef _item(HubController c, int index) => c.repository!
    .itemsOf(_project)!
    .firstWhere((i) => i.key == seedKey(_plain, index));

HubViewState _view(WidgetTester t) =>
    t.state<HubViewState>(find.byType(HubView, skipOffstage: false));

void main() {
  final tags = [for (var i = 0; i < _plain.length; i++) seedTag(_plain, i)];

  testWidgets('手順を右の欄に並べ、いまの手順を「終えた」で進める', (t) async {
    final (_, access) = await startNext(t, [_with(_measure, _steps)]);
    await openNextRow(t, tags[0]);
    final part = at('steps-label-${tags[0]}');
    expect([
      for (final text in t.widgetList<Text>(
        find.descendant(of: part, matching: find.byType(Text)),
      ))
        ?text.data,
    ], containsAllInOrder(['1/3', '巻き尺を出す', '2', '壁の幅を測る', '3', '写真を撮る']));
    await press(t, at('steps-next-${tags[0]}'));
    final sent = access.sent.single.meta;
    expect(
      (sent['operation'], (sent['steps'] as Map)['done']),
      ('item-steps', 2),
    );
    // 反映を待つ間は、重ねて進めない。
    expect(at('steps-next-${tags[0]}'), findsNothing);
    expect(at('pane-pending-${access.requests.keys.single}'), findsOne);
  });

  testWidgets('絞り込みで並んでいない項目へも、つながりから移れて、中身を出したままにする', (t) async {
    await startNext(t, [
      _with(_measure, const {'effort': 'quick'}),
      _with(_order, _after(0)),
    ]);
    await press(t, at('effort-filter-quick'));
    expect(at('next-row-${tags[1]}'), findsNothing);
    await openNextRow(t, tags[0]);
    await press(
      t,
      find.descendant(
        of: at('detail-dependents'),
        matching: find.textContaining(_order.text),
      ),
    );
    expect(_title(t), _order.text);
    expect(at('pane-done'), findsOne);
    final after = at('after-note-${tags[1]}');
    expect(find.descendant(of: after, matching: find.text('残り1件')), findsOne);
    // 待っている相手へ戻れる。
    await press(
      t,
      find.descendant(of: after, matching: find.textContaining(_measure.text)),
    );
    expect(_title(t), _measure.text);
    expect(t.takeException(), isNull);
  });

  testWidgets('片付いた項目は、いつ片付けたかと「元に戻す」を出す。開いている間に片付いても、そのまま替わる', (t) async {
    final (c, access) = await startNext(t, _plain);
    await openNextRow(t, tags[0]);
    expect(at('pane-done'), findsOne);
    access.files = nextVault([_with(_measure, _done), _order, _color]);
    await c.reload();
    await settleRows(t);
    // 一覧からは消え、右の欄には、いつ片付けたかが残る。
    expect(at('next-row-${tags[0]}'), findsNothing);
    expect(at('pane-done'), findsNothing);
    await openItemPane(t, _project, _item(c, 0));
    expect(_title(t), _measure.text);
    expect(find.text('${_doneOn()}片付けた'), findsOne);
    await press(t, at('record-reopen'));
    final sent = access.sent.single.meta;
    expect((sent['operation'], sent['action']), ('item-resolution', 'reopen'));
    expect(at('record-reopen'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('決まった問いは、何に決めたかと理由を出す。外した項目は、外した理由を出す', (t) async {
    final (c, access) = await startNext(t, [
      _measure,
      _with(_order, {
        'resolution': {
          'id': 'RES-01KB0000000000000000000002',
          'at': '2026-11-28T09:00:00+09:00',
          'action': 'exclude',
          'reason': 'outdated',
          'note': 'もう1つ買った',
        },
      }),
      _with(_color, _done),
    ]);
    access.files = {
      ...access.files,
      '90_system/item-resolutions/RES-01KB0000000000000000000001.json':
          jsonEncode({
            'schema_version': 1,
            'id': 'RES-01KB0000000000000000000001',
            'project_id': _project,
            'item_key': seedKey(_plain, 2),
            'section': 'open',
            'text': _color.text,
            'input_id': seedInput(2),
            'action': 'resolve',
            'source': 'test',
            'created_at': '2026-11-28T00:00:00.000Z',
            'decided': {'text': '白にする', 'reason': '部屋が明るく見える'},
          }),
    };
    await c.reload();
    await settleRows(t);
    await openItemPane(t, _project, _item(c, 2));
    expect(_title(t), '白にする');
    for (final text in ['${_doneOn()}決めた', '問い', _color.text, '部屋が明るく見える']) {
      expect(
        find.descendant(of: at('next-pane'), matching: find.text(text)),
        findsOne,
        reason: text,
      );
    }
    final dropped = _item(c, 1);
    expect(dropped.excluded, isTrue);
    await openItemPane(t, _project, dropped);
    expect(find.text('${_doneOn()}外した'), findsOne);
    expect(find.text('もう1つ買った'), findsOne);
    expect(at('record-reopen'), findsOne);
  });

  testWidgets('記録の画面の上では下から出る面に重ね、閉じると、下の画面の右の欄は元のまま', (t) async {
    final (c, _) = await startNext(t, _plain);
    await openNextRow(t, tags[1]);
    final view = _view(t), before = view.nextPicked;
    expect(before, nextItemId(_project, seedKey(_plain, 1)));
    // 記録を1画面で開く。
    view.open(
      c.repository!.records.values.firstWhere((r) => r.kind == 'memo').id,
    );
    await t.pumpAndSettle();
    expect(recordPage, findsOne);
    view.openItem(_project, _item(c, 0));
    await t.pumpAndSettle();
    expect(at('next-sheet'), findsOne);
    expect(_title(t), _measure.text);
    // 面の中の「閉じる」を押す。
    await t.tap(
      find.descendant(of: at('next-sheet'), matching: at('pane-close')),
    );
    await t.pumpAndSettle();
    expect(at('next-sheet'), findsNothing);
    expect(recordPage, findsOne);
    await goBack(t);
    await settleRows(t);
    expect(view.nextPicked, before);
    expect(_title(t), _order.text);
    expect(t.takeException(), isNull);
  });

  testWidgets('自分で足した項目の文は、右の欄から直せる。直した文の反映を待っていることも示す', (t) async {
    final (c, access) = await startNext(t, [
      _measure,
      const Seed(
        'AIが拾った次の一手',
        kind: SeedKind.summary,
        marks: {
          'progress': {
            'id': 'PROG-01KB0000000000000000000001',
            'since': '2026-11-20',
            'updated': '2026-11-20',
          },
        },
      ),
    ]);
    await openNextRow(t, tags[0]);
    await press(t, at('pane-edit'));
    expect(find.text('文を直す'), findsWidgets);
    await saveEdit(t, '机を置く場所の幅と奥行きを測る');
    expect(access.sent.single.meta['operation'], 'correct');
    await c.reload();
    await settleRows(t);
    if (at('pane-close').evaluate().isEmpty) await openNextRow(t, tags[0]);
    expect(find.text('文の変更は、まだ反映されていません。'), findsOne);
    // AIが拾った文は、もとのメモのほうを直す。
    final ai = c.repository!.itemsOf(_project)!.firstWhere((i) => !i.action);
    await openItemPane(t, _project, ai);
    expect(_title(t), 'AIが拾った次の一手');
    expect(at('pane-edit'), findsNothing);
  });

  testWidgets('「いつかやる」へ移した項目も、いつ移したかと操作を出す', (t) async {
    final (c, _) = await startNext(t, [
      _with(_measure, {
        'someday': {
          'id': 'SMD-01KB0000000000000000000001',
          'since': _on(-1),
          'reviewed': _on(0),
        },
      }),
      _order,
    ]);
    expect(at('next-row-${tags[0]}'), findsNothing);
    await openItemPane(t, _project, _item(c, 0));
    expect(
      find.descendant(
        of: at('someday-label-${tags[0]}'),
        matching: find.text('昨日移した'),
      ),
      findsOne,
    );
    expect(find.text('最後に見直したのは今日'), findsOne);
    // 戻す操作は題の下に出るので、「ほか」には並べない。
    expect(at('pane-someday-start'), findsOne);
    await openItemMore(t, tags[0]);
    expect(at('pane-more-choices'), findsOne);
    expect(at('someday-${tags[0]}'), findsNothing);
  });

  testWidgets('狭い画面でも同じ中身を下から出す面に出し、Escで閉じる', (t) async {
    await startNext(t, [
      _with(_measure, _steps),
      _with(_order, _after(0)),
      _color,
    ], size: const Size(760, 900));
    await openNextRow(t, tags[1]);
    expect(at('next-sheet'), findsOne);
    await press(
      t,
      find.descendant(
        of: at('after-note-${tags[1]}'),
        matching: find.textContaining(_measure.text),
      ),
    );
    // 面は開いたまま、中身だけが替わる。
    expect(at('next-sheet'), findsOne);
    expect(_title(t), _measure.text);
    expect(at('steps-label-${tags[0]}'), findsOne);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(at('next-sheet'), findsNothing);
    expect(t.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/intake_features.dart'
    show unassignedScope;
import 'package:context_hub_client/core/people.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/look/buttons.dart';
import 'package:context_hub_client/ui/look/phrase_text.dart';
import 'package:context_hub_client/ui/look/row.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'agenda_test.dart' show withPerson, withoutAgenda;
import 'item_detail_test.dart' show itemRecord;
import 'milestones_revisits_test.dart' show ulidId;
import 'nav_helpers.dart';
import 'next_access.dart';
import 'next_vault.dart';
import 'record_vault.dart';
import 'records_page_test.dart' show ago, at, done, on, pane, row;
import 'work_records_test.dart' show projectId;

/// 1人の画面。並べ方・行を押したとき・「話した」・登録の操作・戻り方を確かめる。
///
/// 何をどの順に並べるかは`person_view_test.dart`、「次に話すこと」と「頼まれたこと」の印は`agenda_test.dart`と
/// `promises_delegations_test.dart`、人の登録の依頼は`people_test.dart`が確かめる。

const _wide = Size(1280, 2400), _phone = Size(390, 844);

final _seeds = [
  Seed(
    '見積もりを返す',
    marks: {
      'promise': {
        'id': 'PROM-${'1' * 26}',
        'since': ago(5),
        'person': 'tanaka',
      },
    },
  ),
  const Seed(
    '予算の話をする',
    marks: {
      'agenda': {'id': 'AGD-11111111111111111111111111', 'person': 'tanaka'},
    },
  ),
  const Seed('田中さんに本を返す', project: unassignedScope),
];

/// 頼まれていること・返したこと・次に話すこと・残っていること・記録が、どれもあるVault。[memos]は、名前の出てくるメモの数。
Map<String, String> _busy({int memos = 2}) => withPerson({
  ...withMemoList(nextVault(_seeds), [
    for (var i = 0; i < memos; i++)
      Memo(i + 1, '田中さんのメモ$i', at: on(i + 1), project: projectId),
  ]),
  ...Map.fromEntries([
    itemRecord(
      'item-promises',
      ulidId('PROM', 1),
      '1'.padLeft(64, 'a'),
      on(9),
      {
        'text': '資料を送る',
        'promise': {'since': ago(9), 'person': 'tanaka'},
      },
    ),
    done(1, on(3), '資料を送る'),
  ]),
});

/// [files]を開いたアプリを、[size]の画面で、「記録」の「人」から田中さんの画面を開いた所から始める。
Future<(HubController, SeedAccess)> _open(
  WidgetTester t,
  Map<String, String> files, {
  Size size = _wide,
}) async {
  t.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final access = SeedAccess(files),
      c = HubController(access, sampleLoader: () async => access.files);
  addTearDown(c.dispose);
  await t.pumpWidget(ContextHubApp(controller: c));
  await t.pumpAndSettle();
  await c.useSample();
  await t.pumpAndSettle();
  await openPage(t, 'recent');
  await openRecordNav(t);
  await tapShown(t, at('person-tanaka'));
  await settleRows(t);
  return (c, access);
}

/// 文が[text]の行。
Finder _line(String text) =>
    find.byWidgetPredicate((w) => w is HubRow && w.text == text);

void main() {
  testWidgets('頼まれていることから順に並べ、返したことは畳んでおく', (t) async {
    await _open(t, _busy());
    expect(topTitle(t), '人');
    expect(t.widget<PhraseText>(at('person-title')).data, '田中さん');
    expect(t.widget<Text>(at('person-last')).data, '最後に出てきたのは昨日');
    const parts = [
      'person-title',
      'person-called',
      'person-promised',
      'person-returned',
      'person-agenda',
      'person-others',
      'person-records',
      'person-projects',
      'person-edit',
    ];
    final tops = [for (final p in parts) t.getTopLeft(at(p)).dy];
    expect(tops, [...tops]..sort());
    expect(find.text('資料を送る'), findsNothing);
    // 頼んだ人の名前は、行ではくり返さない。
    expect(
      t.widget<HubRow>(_line('見積もりを返す')).note ?? '',
      isNot(contains('田中さん')),
    );
    expect(row('田中さんのメモ0'), findsOneWidget);
    expect(t.widget<HubRow>(_line('田中さんに本を返す')).project, 'プロジェクト未定');

    await press(t, at('person-returned'));
    await press(t, at('person-returned-done:${ulidId('RES', 1)}'));
    expect(pane(t), contains('資料を送る'));
    // 選んでいるものを畳むと、右の欄も閉じる。
    await press(t, at('person-returned'));
    expect(find.text('資料を送る'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('次に話すことを開くと「話した」を選べ、取り消せる。項目は残る', (t) async {
    final (_, access) = await _open(t, _busy());
    await openRow(t, _line('予算の話をする'));
    expect(pane(t), contains('話した'));
    // 「次に話すこと」の相手は、囲みに出ているので、下の一覧ではくり返さない。
    expect(find.textContaining('次に話すこと'), findsNWidgets(2));
    await press(t, at('pane-agenda-done'));
    expect(access.sent.single.meta, containsPair('operation', 'item-agenda'));
    expect(access.sent.single.meta['person'], isNull);
    expect(noticeText(t), contains('項目は残ります'));
    expect(at('pane-agenda-done'), findsNothing);
    await t.tap(
      find.descendant(of: find.byType(SnackBar), matching: find.text('取り消す')),
    );
    await t.pumpAndSettle();
    expect(access.requests, isEmpty);
    expect(at('pane-agenda-done'), findsOneWidget);
    // 話していない項目には、出さない。
    await openRow(t, _line('見積もりを返す'));
    expect(at('pane-agenda'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('その人の画面では、頼んだ人の名前を押せない。ほかの画面では押すとその人の画面へ移る', (t) async {
    await _open(t, _busy());
    final asked = at('promise-label-${seedTag(_seeds, 0)}');
    VoidCallback? tap() => t
        .widget<InkWell>(
          find.descendant(of: asked, matching: find.byType(InkWell)),
        )
        .onTap;
    await openRow(t, _line('見積もりを返す'));
    expect(asked, findsOneWidget);
    expect(
      find.descendant(of: asked, matching: find.byType(InkWell)),
      findsNothing,
    );
    await openPage(t, 'next');
    await openRow(t, _line('見積もりを返す'));
    expect(tap(), isNotNull);
    await tapShown(t, asked);
    expect(topTitle(t), '人');
    expect(t.takeException(), isNull);
  });

  testWidgets('Escは右の欄を閉じ、「戻る」で「記録」へ戻る', (t) async {
    await _open(t, _busy());
    await openRow(t, _line('見積もりを返す'));
    expect(at('pane-done'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(at('pane-done'), findsNothing);
    expect(topTitle(t), '人');
    await press(t, at('page-back'));
    expect(topTitle(t), '記録');
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('狭い画面では、行を押すと下から中身が出て、「戻る」で閉じてから「記録」へ戻る', (t) async {
    await _open(t, _busy(), size: _phone);
    expect(at('next-pane'), findsNothing);
    await openRow(t, _line('予算の話をする'));
    expect(at('pane-agenda-done'), findsOneWidget);
    expect(await t.binding.handlePopRoute(), isTrue);
    await t.pumpAndSettle();
    expect(at('pane-agenda-done'), findsNothing);
    expect(topTitle(t), '人');
    expect(await t.binding.handlePopRoute(), isTrue);
    await t.pumpAndSettle();
    expect(topTitle(t), '記録');
    expect(t.takeException(), isNull);
  });

  testWidgets('記録は10件ずつ並べ、押すと中身を出す', (t) async {
    await _open(t, _busy(memos: 13));
    expect(t.widget<HubSection>(at('person-records')).count, 13);
    expect(row('田中さんのメモ'), findsNWidgets(10));
    await press(t, at('person-records-more'));
    expect(row('田中さんのメモ'), findsNWidgets(13));
    await press(t, row('田中さんのメモ12'));
    expect(
      find.descendant(
        of: at('next-pane'),
        matching: find.textContaining('田中さんのメモ12', findRichText: true),
      ),
      findsWidgets,
    );
    // 名前に地の色は付けない（どの行にも出てくるため）。
    expect(
      find.descendant(
        of: row('田中さんのメモ3'),
        matching: find.byWidgetPredicate(
          (w) => w is PhraseText && w.data == '田中さんのメモ3',
        ),
      ),
      findsOneWidget,
    );
  });

  testWidgets('本体が一覧を作る前でも、いまの記録から並べる。1つもないところは、付け方を添える', (t) async {
    final files = withPerson(nextVault(const [Seed('水をやる')]))
      ..remove(personPagePath('tanaka'));
    final (c, access) = await _open(t, files);
    expect(at('person-last'), findsNothing);
    expect(at('person-promised'), findsNothing);
    expect(at('person-others'), findsNothing);
    expect(at('person-projects'), findsNothing);
    expect(at('person-agenda-empty'), findsOneWidget);
    expect(at('person-records-empty'), findsOneWidget);
    access.files = {
      ...files,
      ...withMemoList(const {}, [Memo(1, '田中さんのメモ', at: on(1))]),
    };
    await c.reload();
    await t.pumpAndSettle();
    expect(at('person-records-empty'), findsNothing);
    expect(row('田中さんのメモ'), findsOneWidget);
    // 「次に話すこと」のない古い本体では、付け方も出さない。
    access.files = withoutAgenda(files);
    await c.reload();
    await t.pumpAndSettle();
    expect(at('person-agenda-empty'), findsNothing);
  });

  testWidgets('名前と呼び名の変更は、反映を待つ間に取り消せる。外された人の画面からは戻れる', (t) async {
    final (c, access) = await _open(t, _busy());
    await press(t, at('person-edit'));
    await t.enterText(at('person-aliases'), '田中\nTanaka');
    await t.pumpAndSettle();
    await press(t, at('person-submit'));
    expect(access.sent.single.meta, containsPair('action', 'edit'));
    expect(at('person-requested'), findsOneWidget);
    expect(t.widget<ButtonStyleButton>(at('person-edit')).onPressed, isNull);
    await press(
      t,
      find.descendant(of: at('person-requested'), matching: find.text('取り消す')),
    );
    // 書いた呼び名が消えるので、確かめてから取り消す。
    await press(t, at('confirm-action'));
    expect(access.requests, isEmpty);
    expect(at('person-requested'), findsNothing);
    expect(t.widget<ButtonStyleButton>(at('person-edit')).onPressed, isNotNull);

    access.files = {...access.files}
      ..remove(personDefinitionPath('tanaka'))
      ..remove(personPagePath('tanaka'));
    await c.reload();
    await t.pumpAndSettle();
    expect(at('person-missing'), findsOneWidget);
    await press(t, at('page-back'));
    expect(topTitle(t), '記録');
    expect(t.takeException(), isNull);
  });
}

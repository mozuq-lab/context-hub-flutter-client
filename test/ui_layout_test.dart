import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/ui/views.dart' show compactWhen;
import 'package:context_hub_client/ui/look/buttons.dart';
import 'fixtures.dart';
import 'insights_test.dart' show insightsFiles, expected, turnTo;
import 'nav_helpers.dart';
import 'package:context_hub_client/ui/look/select.dart' show HubCheck;
import 'unassigned_proposals_test.dart' show sample;
import 'widget_test.dart' show MemoryUIAccess;

/// 画面の作り直しで決めた、押しやすさと見分けやすさの約束。
void main() {
  testWidgets('Androidでは、行の操作と今週の気づきの反応を指で押せる大きさにする', (t) async {
    final c = await sample(t, MemoryUIAccess(), insightsFiles());
    final items = c.repository!.insights!.items;
    // 文字だけの操作は、見た目を小さくしても、押せる高さを48にする。
    final reacted = (expected['reaction'] as Map)['key'] as String;
    await turnTo(t, reacted);
    expect(
      t.getSize(find.byKey(Key('insight-useful-$reacted'))).height,
      greaterThanOrEqualTo(48),
    );
    final question = items.firstWhere(
      (i) => insightAnswerSections.contains(i.section),
    );
    await turnTo(t, question.key);
    expect(
      t.getSize(find.byKey(Key('insight-answer-${question.key}'))).height,
      greaterThanOrEqualTo(48),
    );
  });

  testWidgets('プロジェクトの呼び名とキーワードには、何のためのものかを画面に書いておく', (t) async {
    await sample(t, MemoryUIAccess(), fixture().files);
    await t.tap(find.byKey(const Key('project-context-hub')).first);
    await t.pumpAndSettle();
    await openProjectMore(t);
    // 長押しで選べる文字なので、説明を吹き出しに隠さず、文字として出す。
    expect(find.textContaining('メモを見分ける手がかり'), findsOneWidget);
  });

  testWidgets('複数を選べる札は、色だけでなく印でも選んだことを示す', (t) async {
    await sample(t, MemoryUIAccess(), fixture().files);
    await openPage(t, 'projects');
    await tapShown(t, find.byKey(const Key('goals-add')));
    final chip = find.byKey(const Key('goal-project-context-hub'));
    await tapShown(t, chip);
    final shown = t.widget<FilterChip>(chip);
    expect((shown.selected, shown.showCheckmark), (true, true));
  });

  testWidgets('「記録」で選んだ種類は、札の色だけでなく、一覧の見出しでも分かる', (t) async {
    await sample(t, MemoryUIAccess(), fixture().files);
    await openPage(t, 'recent');
    final chip = find.byKey(const Key('search-kind-memo')),
        head = find.byKey(const Key('search-count'));
    expect(head, findsNothing);
    await tapShown(t, chip);
    expect(t.widget<ChoiceChip>(chip).selected, isTrue);
    expect(t.widget<HubSection>(head).title, 'メモ');
    expect(foundCount(t), isPositive);
    // もう一度押すと、全部に戻る。
    await tapShown(t, chip);
    expect(t.widget<ChoiceChip>(chip).selected, isFalse);
    expect(head, findsNothing);
  });

  testWidgets('AIの作業の記録として保存するかは「ほか」で選び、閉じている間は札で示す', (t) async {
    final a = MemoryUIAccess();
    await sample(t, a, fixture().files);
    await openWrite(t);
    // はじめは、書く欄と下の帯だけを出す。
    final kind = find.byKey(const Key('memo-kind-work-summary')),
        tag = find.byKey(const Key('write-tag-kind'));
    expect(kind, findsNothing);
    expect(tag, findsNothing);
    await openWriteMore(t);
    expect(t.widget<HubCheck>(kind).value, isFalse);
    await tapShown(t, kind);
    expect(t.widget<HubCheck>(kind).value, isTrue);
    await tapShown(t, find.byKey(const Key('write-more')));
    expect(kind, findsNothing);
    expect(tag, findsOneWidget);
    await t.enterText(find.byKey(const Key('memo-text')), 'AIの作業の報告を貼る');
    await t.pump();
    await t.tap(find.byKey(const Key('save-memo')));
    await t.pumpAndSettle();
    expect(find.textContaining('保存しました。'), findsOneWidget);
    expect(a.requests.values.single, contains('work-summary'));
  });

  testWidgets('狭い画面のダイアログは、画面の端から16だけ空けて本文の幅を広く取る', (t) async {
    await sample(
      t,
      MemoryUIAccess(),
      fixture().files,
      size: const Size(400, 860),
    );
    // 「書く」は画面いっぱいに出し、3つの書き方の名前を折り返させない。
    await openWrite(t);
    expect(t.getSize(find.byKey(const Key('write-whole'))).width, 400);
    for (final way in ['メモ', 'やること', 'AIと考える']) {
      final label = find.descendant(
        of: find.byKey(const Key('write-ways')),
        matching: find.text(way),
      );
      expect(t.getSize(label).height, lessThan(24), reason: way);
    }
    await openWriteMore(t);
    await tapShown(t, find.byKey(const Key('template-manage')));
    final surface = find
        .descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(Material),
        )
        .first;
    expect(t.getSize(surface).width, greaterThanOrEqualTo(400 - 32 - 0.5));
  });

  test('記録の日時は短く書き、出来事の日付があれば書いた日時も添える', () {
    HubRecord at(String? when, [Map<String, Object?> meta = const {}]) =>
        HubRecord(
          sourceId: 's',
          path: 'inputs/x.md',
          title: 't',
          body: '',
          kind: 'memo',
          origin: 'user-note',
          source: 'app',
          at: when == null ? null : DateTime.parse(when),
          metadata: meta,
        );
    // 日本時間で数える（UTCの15時は翌日の0時）。
    expect(compactWhen(at('2026-11-23T01:05:00Z'), '2026-11-23'), '今日 10:05');
    expect(compactWhen(at('2026-11-22T15:00:00Z'), '2026-11-23'), '今日 00:00');
    expect(compactWhen(at('2026-11-22T01:05:00Z'), '2026-11-23'), '昨日 10:05');
    expect(compactWhen(at('2026-11-03T00:00:00Z'), '2026-11-23'), '11月3日 09:00');
    // 年をまたいだ昨日と、去年の日付。
    expect(compactWhen(at('2026-12-31T03:00:00Z'), '2027-01-01'), '昨日 12:00');
    expect(compactWhen(at('2026-12-30T03:00:00Z'), '2027-01-01'), '2026年12月30日 12:00');
    expect(compactWhen(at(null), '2026-11-23'), '');
    final happened = {
      'happened_on': '2026-11-22',
      'recorded_at': '2026-11-23T01:00:00Z',
    };
    expect(
      compactWhen(at('2026-11-22T03:00:00Z', happened), '2026-11-23'),
      '昨日のこと（今日 10:00に書いた）',
    );
    expect(
      compactWhen(
        at('2025-12-01T03:00:00Z', {
          'happened_on': '2025-12-01',
          'recorded_at': '2026-11-20T01:00:00Z',
        }),
        '2026-11-23',
      ),
      '2025年12月1日のこと（11月20日 10:00に書いた）',
    );
  });
}

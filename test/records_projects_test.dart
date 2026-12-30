import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart' show encodePacket;
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/ui/hub/next_row.dart' show nextDate;
import 'package:context_hub_client/ui/page_titles.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'confirm_vault.dart' show withoutOperation;
import 'goals_firmness_test.dart' show goalJson, withGoals;
import 'milestones_revisits_test.dart' show ulidId;
import 'nav_helpers.dart';
import 'next_access.dart';
import 'next_vault.dart';
import 'research_test.dart' show withResearch;

/// 「記録」（探す・聞く・振り返る入口と、最近のメモ）と「プロジェクト」（一覧と目標）の画面。
///
/// 週次レビューの入口は`weekly_review_test.dart`、反映待ちのメモは`pending_memos_test.dart`、ピン留めの並び替えは
/// `project_pins_test.dart`、領域は`areas_test.dart`、目標の編集は`goals_firmness_test.dart`が確かめる。

const _wide = Size(1280, 1600), _phone = Size(390, 844);

final _seeds = [
  const Seed('会場の見積もりを頼む'),
  const Seed('苗を注文する', project: 'garden', day: 3),
];

const _projects = {
  'garden': (title: '庭の手入れ', moved: '2026-11-28T09:00:00+09:00'),
  'zine': (title: '小冊子', moved: '2026-11-20T09:00:00+09:00'),
};

Finder at(String key) => find.byKey(Key(key));

/// 自分の書いたメモ1件のファイル。[on]に書いたことにする。
MapEntry<String, String> _memo(int n, String on, String text) {
  final id = 'IN-01KC${n.toString().padLeft(22, '0')}';
  return MapEntry('00_inbox/${on}_$id.md', '''
---
schema_version: 1
id: $id
kind: memo
source: cli
source_event_id: memo-$n
occurred_at: ${on}T09:00:00+09:00
received_at: ${on}T09:00:00+09:00
origin: user-note
---
$text
''');
}

/// [seeds]のほかに[change]を加えたVaultを開いて、[page]から始める。
Future<(HubController, SeedAccess)> _start(
  WidgetTester tester,
  String page, {
  Size size = _wide,
  Map<String, String> Function(Map<String, String> files)? change,
}) async {
  final opened = await startNext(
    tester,
    _seeds,
    projects: _projects,
    size: size,
    change: change,
  );
  await openPage(tester, page);
  return opened;
}

/// 左の並び（狭い画面では下のタブ）と、上の帯の「戻る」で、来た画面へ戻る。
Future<void> _back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

void main() {
  group('記録', () {
    for (final size in [_wide, _phone]) {
      final width = '${size.width.toInt()}幅';
      testWidgets('並んでいる入口からそれぞれの画面を開き、「戻る」で記録に戻る（$width）', (t) async {
        await _start(t, 'recent', size: size, change: withResearch);
        final names = ['ask', 'digest', 'days', 'people', 'ideas', 'research'];
        for (final name in names) {
          await tapShown(t, at('records-$name'));
          expect(topTitle(t), hubPageTitle(name), reason: name);
          expect(at('page-back'), findsOneWidget, reason: name);
          await _back(t);
          expect(topTitle(t), '記録', reason: name);
        }
        // 何も入れていない文脈かごは、並べない。
        expect(at('records-basket'), findsNothing);
      });
    }

    testWidgets('本体が対応していない入口は出さない', (t) async {
      await _start(
        t,
        'recent',
        change: (files) => withoutOperation(
          withoutOperation(withResearch(files), 'ask'),
          'research',
        ),
      );
      expect(at('records-ask'), findsNothing);
      expect(at('records-research'), findsNothing);
      expect(at('records-digest'), findsOneWidget);
    });

    testWidgets('「記録を探す」を押すと、そのまま書き始められる', (t) async {
      await _start(t, 'recent');
      await tapShown(t, at('records-search'));
      expect(topTitle(t), hubPageTitle('search'));
      final focused = FocusManager.instance.primaryFocus?.context;
      expect(
        focused?.findAncestorWidgetOfExactType<TextField>(),
        isNotNull,
        reason: '検索欄に止まっている',
      );
      t.testTextInput.enterText('見積もり');
      await t.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(TextField),
          matching: find.text('見積もり'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('前の今ごろに書いたものを並べ、押すとその日を開く', (t) async {
      final today = hubToday(),
          days = [
            for (final months in lookingBackMonths)
              for (final date in lookingBackDates(today, months))
                (date, lookingBackLabel(months)),
          ];
      // 月末の日によっては、同じ日にちのない月がある。どれか1日は、いつでもある。
      expect(days, isNotEmpty);
      final (date, label) = days.first;
      await _start(
        t,
        'recent',
        change: (files) => {
          ...files,
          ...Map.fromEntries([_memo(1, date, '冊子の紙を決めた日の覚え書き')]),
        },
      );
      final line = at('records-back-$date');
      expect(
        find.descendant(of: line, matching: find.text(label)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: line, matching: find.textContaining('冊子の紙を決めた日')),
        findsOneWidget,
      );
      await tapShown(t, line);
      expect(topTitle(t), hubPageTitle('days'));
      expect(find.textContaining('冊子の紙を決めた日'), findsWidgets);
    });

    testWidgets('書いたものがなければ、そう伝える', (t) async {
      await _start(
        t,
        'recent',
        change: (files) => {
          for (final MapEntry(:key, :value) in files.entries)
            if (!key.startsWith('00_inbox/')) key: value,
        },
      );
      expect(find.text('まだ何も書いていません。書いたものは、ここに並びます。'), findsOneWidget);
    });
  });

  group('プロジェクト', () {
    testWidgets('進行中と休んでいるものを分けて並べ、ピン留めすると先頭へ移る', (t) async {
      final (c, access) = await _start(
        t,
        'projects',
        change: (files) {
          const path = '10_projects/zine/project.md';
          return {
            ...files,
            path: files[path]!.replaceFirst(
              RegExp(r'^status: .*$', multiLine: true),
              'status: paused',
            ),
          };
        },
      );
      double top(String key) => t.getTopLeft(at(key)).dy;
      expect(at('all-projects-pinned'), findsNothing);
      expect(top('all-projects-active'), lessThan(top('all-project-garden')));
      expect(top('all-project-garden'), lessThan(top('all-projects-rest')));
      expect(top('all-projects-rest'), lessThan(top('all-project-zine')));
      await tapShown(t, at('pin-garden'));
      expect(top('all-projects-pinned'), lessThan(top('all-project-garden')));
      expect(top('all-project-garden'), lessThan(top('all-projects-active')));
      // 並びはこの端末だけのもので、Vaultには書かない。
      expect(access.requests, isEmpty);
      expect(c.repository!.isPinned('garden'), isTrue);

      await tapShown(t, at('all-project-garden'));
      expect(at('all-project-garden'), findsNothing);
      expect(at('page-back'), findsOneWidget);
      expect(find.text('庭の手入れ'), findsWidgets);
      await _back(t);
      expect(at('all-project-garden'), findsOneWidget);
    });

    testWidgets('進行中のプロジェクトは、左の並びと同じ順に並べる。名前が左の並びにない幅では、そこに出るとは言わない', (
      t,
    ) async {
      final (c, access) = await _start(t, 'projects');
      List<String> order(String prefix) {
        final ids = ['context-hub', 'garden', 'zine'];
        return ids..sort(
          (a, b) => t
              .getTopLeft(at('$prefix$a'))
              .dy
              .compareTo(t.getTopLeft(at('$prefix$b')).dy),
        );
      }

      // 最近動いた順。
      expect(order('project-'), ['context-hub', 'garden', 'zine']);
      expect(order('all-project-'), order('project-'));
      // 別のプロジェクトにメモが届けば、どちらの順も変わる。
      access.files = nextVault(
        _seeds,
        projects: {
          ..._projects,
          'zine': (title: '小冊子', moved: '2026-12-01T08:00:00+09:00'),
        },
      );
      await c.reload();
      await t.pumpAndSettle();
      expect(order('project-').first, 'zine');
      expect(order('all-project-'), order('project-'));

      final note = find.textContaining('ピン留めしたプロジェクトは、');
      expect(
        t.widget<Text>(note).data,
        startsWith('ピン留めしたプロジェクトは、この一覧と左の並びの先頭に並びます'),
      );
      t.view.physicalSize = const Size(900, 1600);
      await t.pumpAndSettle();
      expect(at('project-garden'), findsNothing);
      expect(
        t.widget<Text>(note).data,
        startsWith('ピン留めしたプロジェクトは、この一覧の先頭に並びます'),
      );
    });

    testWidgets('行には、先頭の自分のやることを、区分の語を付けずに出す。なければ、AIが拾った候補と分かるように出す', (
      t,
    ) async {
      final due = addScheduleDays(hubToday(), 40);
      final (_, access) = await startNext(t, [
        const Seed('AIが拾った下調べ', kind: SeedKind.summary),
        Seed('**会場**の見積もりを頼む', day: 2, marks: dueMark(due)),
        const Seed('苗の数を見直す', project: 'garden', kind: SeedKind.summary),
        const Seed('決めたいこと', project: 'zine', kind: SeedKind.question),
        const Seed('展示の台の候補を見る', project: 'zine', kind: SeedKind.summary),
        Seed(
          '展示の台を探す',
          project: 'zine',
          kind: SeedKind.summary,
          marks: dueMark(due),
        ),
      ], projects: _projects);
      await openPage(t, 'projects');
      Finder line(String project, String text) => find.descendant(
        of: at('all-project-$project'),
        matching: find.text(text),
      );
      expect(
        line('context-hub', '会場の見積もりを頼む · 期日 ${nextDate(due, hubToday())}'),
        findsOneWidget,
      );
      expect(line('garden', '候補: 苗の数を見直す'), findsOneWidget);
      // AIが拾った行でも、自分で期日を付けていれば、「次の一手」と同じく自分のやることとして出す。
      expect(
        line('zine', '展示の台を探す · 期日 ${nextDate(due, hubToday())}'),
        findsOneWidget,
      );
      // 並んだピンの印は、どのプロジェクトのものかを読み上げる。
      expect(
        (t.widget<IconButton>(at('pin-garden')).icon as Icon).semanticLabel,
        '庭の手入れ',
      );
      // 決めたいことは次の一手ではないので、状態の1行だけになる。
      expect(
        find.descendant(
          of: at('all-project-zine'),
          matching: find.textContaining('決めたいこと'),
        ),
        findsNothing,
      );
      expect(access.requests, isEmpty);
    });

    testWidgets('足したばかりのやることは、反映を待っていると分かるように、先に出す', (t) async {
      final id = 'REQ-${'1' * 32}';
      await _start(
        t,
        'projects',
        change: (files) => {
          ...files,
          'Input/$id.md': encodePacket({
            'schema_version': 1,
            'request_id': id,
            'source': 'context-hub-client/test',
            'occurred_at': '${hubToday()}T09:00:00+09:00',
            'operation': 'capture',
            'kind': 'action',
            'project': 'garden',
          }, '椅子を借りる'),
        },
      );
      Finder line(String text) => find.descendant(
        of: at('all-project-garden'),
        matching: find.text(text),
      );
      expect(line('椅子を借りる（反映待ち）'), findsOneWidget);
      expect(line('苗を注文する'), findsNothing);
    });

    testWidgets('前回見てから変わったプロジェクトを数え、まとめて見たことにできる', (t) async {
      final (c, access) = await _start(t, 'projects');
      expect(at('projects-changes'), findsNothing);
      access.files = nextVault([
        ..._seeds,
        const Seed('鉢を並べ替える', project: 'garden', day: 9),
      ], projects: _projects);
      await c.reload();
      await t.pumpAndSettle();
      expect(
        t.widget<Text>(at('projects-changes')).data,
        '前回見てから変化のあったプロジェクト 1件',
      );
      expect(at('project-changes-garden'), findsOneWidget);
      await tapShown(t, at('mark-all-seen'));
      expect(at('projects-changes'), findsNothing);
      expect(at('project-changes-garden'), findsNothing);
    });

    testWidgets('プロジェクトがなければ、決めなくても書けることを伝える', (t) async {
      await _start(
        t,
        'projects',
        change: (files) => {
          for (final MapEntry(:key, :value) in files.entries)
            if (!key.startsWith('10_projects/')) key: value,
        },
      );
      expect(at('projects-empty'), findsOneWidget);
      expect(at('new-project'), findsOneWidget);
    });

    for (final (size, side) in [(_wide, true), (_phone, false)]) {
      testWidgets(
        '目標は、${side ? '広い画面では右の欄' : '狭い画面では一覧の上'}に出し、結んでいないプロジェクトを数える',
        (t) async {
          await _start(
            t,
            'projects',
            size: size,
            change: (files) =>
                withGoals(files, [goalJson(ulidId('GL', 1), '春までに冊子を配る')]),
          );
          final goals = t.getTopLeft(at('all-projects-goals')),
              list = t.getTopLeft(at('all-projects-active'));
          if (side) {
            expect(goals.dx, greaterThan(list.dx + 400));
          } else {
            expect(goals.dy, lessThan(list.dy));
          }
          expect(
            t.widget<Text>(at('goals-unlinked')).data,
            'どの目標にも結んでいない進行中のプロジェクト: 2件',
          );
        },
      );
    }
  });
}

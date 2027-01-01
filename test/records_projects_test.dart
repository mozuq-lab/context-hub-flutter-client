import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart' show encodePacket;
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/ui/look/buttons.dart';
import 'package:context_hub_client/ui/look/phrase_text.dart';
import 'package:context_hub_client/ui/look/tap.dart';
import 'package:context_hub_client/ui/page_titles.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'attention_test.dart' show withDraft;
import 'confirm_vault.dart' show withoutOperation;
import 'goals_firmness_test.dart' show goalJson, withGoals;
import 'milestones_revisits_test.dart' show ulidId;
import 'nav_helpers.dart';
import 'next_access.dart';
import 'next_vault.dart';

import 'package:context_hub_client/ui/look/pick.dart';

import 'research_test.dart' show withResearch;
import 'today_view_test.dart' show withOwnCurrent;
import 'work_records_test.dart' show projectId;

/// 「記録」の右の欄の入口と、「プロジェクト」（一覧と目標）の画面。
///
/// 「記録」の一覧と検索は`records_page_test.dart`、週次レビューの入口は`weekly_review_test.dart`、反映待ちのメモは
/// `pending_memos_test.dart`、ピン留めの並び替えは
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
  await settleRows(tester);
}

void main() {
  group('記録', () {
    for (final size in [_wide, _phone]) {
      final width = '${size.width.toInt()}幅';
      testWidgets('右の欄の入口からそれぞれの画面を開き、「戻る」で記録に戻る（$width）', (t) async {
        await _start(t, 'recent', size: size, change: withResearch);
        for (final (entry, page) in const [
          ('records-digest', 'digest'),
          // カレンダーの月の名前。
          ('day-month', 'days'),
        ]) {
          await openRecordNav(t);
          await tapShown(t, at(entry));
          expect(topTitle(t), hubPageTitle(page), reason: page);
          expect(at('page-back'), findsOneWidget, reason: page);
          await _back(t);
          expect(topTitle(t), '記録', reason: page);
        }
        // AIに頼む欄は、「記録」の中に開く。
        for (final name in ['ask', 'research']) {
          await openRecordNav(t);
          await tapShown(t, at('records-$name'));
          expect(topTitle(t), '記録', reason: name);
          expect(at('$name-question'), findsOneWidget, reason: name);
          await tapShown(t, at('ask-close'));
          expect(at('$name-question'), findsNothing, reason: name);
        }
        // 何も入れていない文脈かごは、並べない。
        await openRecordNav(t);
        expect(at('records-people'), findsOneWidget);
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
      expect(topTitle(t), '記録');
      expect(at('day-title'), findsOneWidget);
      expect(foundCount(t), isNull);
      expect(
        t.widget<HubPick>(find.byType(HubPick)).label,
        contains('冊子の紙を決めた日'),
      );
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
      expect(at('records-empty'), findsOneWidget);
      expect(find.byType(HubPick), findsNothing);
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
      // ピン留めがなければ、進行中のものから見出しなしで並べる。
      expect(at('all-projects-pinned'), findsNothing);
      expect(at('all-projects-active'), findsNothing);
      expect(top('all-project-garden'), lessThan(top('all-projects-rest')));
      expect(top('all-projects-rest'), lessThan(top('all-project-zine')));
      // ピン留めと並び替えは、一覧の下の入口から、1つの画面でする。
      expect(at('pinned-garden'), findsNothing);
      await tapShown(t, at('reorder-pins'));
      await tapShown(t, at('pin-add-garden'));
      expect(at('pin-row-garden'), findsOneWidget);
      await tapShown(t, at('pin-order-close'));
      expect(at('pinned-garden'), findsOneWidget);
      expect(top('all-projects-pinned'), lessThan(top('all-project-garden')));
      expect(
        top('all-project-garden'),
        lessThan(top('all-project-context-hub')),
      );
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

      // ピン留めの説明は、ピン留めしたものがあるときだけ出す。
      Finder note(String text) => find.byWidgetPredicate(
        (w) => w is PhraseText && (w.data ?? '').startsWith(text),
      );
      expect(note('ピン留めしたプロジェクトは、'), findsNothing);
      await c.setPinned('garden', true);
      await t.pumpAndSettle();
      expect(note('ピン留めしたプロジェクトは、この一覧と左の並びの先頭に並びます'), findsOneWidget);
      t.view.physicalSize = const Size(900, 1600);
      await t.pumpAndSettle();
      expect(at('project-garden'), findsNothing);
      expect(note('ピン留めしたプロジェクトは、この一覧の先頭に並びます'), findsOneWidget);
    });

    testWidgets('しばらく動きのない進行中のプロジェクトは、「止まっているもの」にまとめる', (t) async {
      String days(int n) => '${addScheduleDays(hubToday(), -n)}T09:00:00+09:00';
      await startNext(
        t,
        _seeds,
        projects: {
          'garden': (title: '庭の手入れ', moved: days(3)),
          'zine': (title: '小冊子', moved: days(projectStaleDays + 5)),
        },
      );
      await openPage(t, 'projects');
      double top(String key) => t.getTopLeft(at(key)).dy;
      expect(top('all-project-garden'), lessThan(top('all-projects-still')));
      expect(top('all-projects-still'), lessThan(top('all-project-zine')));
      for (final (id, moved) in [
        ('garden', '3日前'),
        ('zine', '${projectStaleDays + 5}日前'),
      ]) {
        expect(
          find.descendant(
            of: at('all-project-$id'),
            matching: find.text(moved),
          ),
          findsOneWidget,
          reason: id,
        );
      }
    });

    testWidgets('行には、いちばん新しく書いてあることと、次の一手の件数を出す', (t) async {
      final (_, access) = await startNext(
        t,
        [
          const Seed('会場の見積もりを頼む'),
          const Seed('苗の数を見直す', project: 'garden', kind: SeedKind.summary),
          const Seed('展示の台を探す', project: 'zine'),
          const Seed('刷る部数を決める', project: 'zine', day: 2),
        ],
        projects: _projects,
        change: (files) => withOwnCurrent(files, 'zine', ['台の寸法まで決めた', '次は部数']),
      );
      await openPage(t, 'projects');
      Finder line(String project, String text) => find.descendant(
        of: at('all-project-$project'),
        matching: find.text(text, findRichText: true),
      );
      String counts(String project) =>
          t.widget<Text>(at('project-status-$project')).data!;
      // 自分で書いた現在地は、最初の1行を出す。やることの文は並べない。
      expect(line('zine', '台の寸法まで決めた'), findsOneWidget);
      expect(find.text('展示の台を探す'), findsNothing);
      expect(counts('zine'), '次の一手 2件');
      expect(counts('context-hub'), startsWith('次の一手 1件'));
      // 自分のやることがなければ、AIが拾った候補の数を添える。
      expect(counts('garden'), '次の一手はありません・候補 1件');
      // 押す範囲が1つなので、読み上げも1つにまとめる。
      final label = t.widget<HubTap>(at('all-project-zine')).label!;
      expect(label, startsWith('小冊子、最後に動いたのは'));
      expect(label, endsWith('台の寸法まで決めた、次の一手 2件'));
      expect(access.requests, isEmpty);
    });

    testWidgets('次の一手の件数は、開いた画面の見出しと同じ数え方にし、いちばん近い期日を添える', (t) async {
      final today = hubToday(), daily = {'every': 1, 'unit': 'day'};
      String on(int days) => addScheduleDays(today, days);
      await startNext(t, [
        Seed('展示の台を探す', project: 'zine', marks: dueMark(on(3))),
        Seed('刷る部数を決める', project: 'zine', marks: dueMark(on(6)), day: 2),
        // 返事を待っているものも並ぶ。次の回を待っている繰り返しは、別に畳む。
        Seed(
          '印刷所の返事を受け取る',
          project: 'zine',
          marks: {
            'waiting': {'id': ulidId('WAIT', 1), 'since': on(-2), 'who': '印刷所'},
          },
          day: 3,
        ),
        Seed(
          '原稿を1枚書く',
          project: 'zine',
          marks: dueMark(on(1), repeat: daily),
          day: 4,
        ),
        Seed('苗を注文する', project: 'garden', marks: dueMark(on(-2)), day: 5),
        // 目安の日を過ぎただけのものは、急がないので出さない。
        Seed('会場の見積もりを頼む', marks: dueMark(on(-2), firmness: 'soft'), day: 6),
      ], projects: _projects);
      await openPage(t, 'projects');
      Text say(String key) => t.widget<Text>(at(key));
      expect(say('project-status-zine').data, '次の一手 3件');
      expect(say('project-due-zine').data, startsWith('期日 '));
      expect(say('project-due-zine').data, isNot(contains('過ぎ')));
      expect(say('project-due-garden').data, '期日 2日過ぎ');
      expect(
        say('project-due-garden').style!.color,
        isNot(say('project-due-zine').style!.color),
      );
      expect(at('project-due-context-hub'), findsNothing);
      expect(
        t.widget<HubTap>(at('all-project-garden')).label,
        contains('次の一手 1件、期日 2日過ぎ'),
      );
      for (final (id, count) in [('zine', 3), ('garden', 1)]) {
        await openDirect(t, 'project:$id');
        expect(sectionCount(t, 'project-next'), count, reason: id);
        await _back(t);
      }
    });

    testWidgets('足したばかりのやることも、反映を待たずに次の一手の件数に入れる', (t) async {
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
      expect(t.widget<Text>(at('project-status-garden')).data, '次の一手 2件');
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
        t.widget<PhraseText>(at('projects-changes')).data,
        '前回見てから、1件に変化があります。',
      );
      expect(at('project-changes-garden'), findsOneWidget);
      await tapShown(t, at('mark-all-seen'));
      expect(at('projects-changes'), findsNothing);
      expect(at('project-changes-garden'), findsNothing);
    });

    testWidgets('休んでいるものの行にも、前回見てからの変化と、まだ答えていない下書きを添える', (t) async {
      const path = '10_projects/$projectId/project.md';
      Map<String, String> vault(List<Seed> seeds) {
        final files = nextVault(seeds, projects: _projects);
        return withDraft({
          ...files,
          path: files[path]!.replaceFirst('status: active', 'status: paused'),
        });
      }

      final (c, access) = await _start(
        t,
        'projects',
        change: (files) => vault(_seeds),
      );
      HubLine line() => t.widget(at('all-project-$projectId'));
      String? below() => line().below;
      expect(below(), 'コミット履歴の下書き 1件');
      // 日数だけでは、休みにした日からの長さに見えるので、何の日数かを言う。
      expect(line().note, startsWith('休み・動いたのは'));
      access.files = vault([..._seeds, const Seed('机を並べる', day: 9)]);
      await c.reload();
      await settleRows(t);
      expect(below(), '新しい項目 1件・コミット履歴の下書き 1件');
      // 開けば、変化は見たことになる。
      await openDirect(t, 'project:$projectId');
      await _back(t);
      expect(below(), 'コミット履歴の下書き 1件');
    });

    testWidgets('止まっている日数は、左の並びと同じ数え方で出す', (t) async {
      // 日本時間の暦日で数える（夜に書いたものは、書いた時刻からの経過時間で数えると1日ずれる）。
      final on = addScheduleDays(hubToday(), -30), days = 30;
      await startNext(
        t,
        _seeds,
        projects: {'zine': (title: '小冊子', moved: '${on}T23:59:59+09:00')},
      );
      await openDirect(t, 'project:zine');
      expect(find.text('$days日、動きがありません。'), findsOneWidget);
      expect(
        find.descendant(
          of: at('project-zine').first,
          matching: find.text('$days日前'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('定義に手で書かれた知らない状態は、進行中として扱い、その名前を「…」の中で見せる', (t) async {
      await _start(
        t,
        'projects',
        change: (files) => {
          for (final e in files.entries)
            e.key: e.key == '10_projects/garden/project.md'
                ? e.value.replaceFirst('status: active', 'status: idea')
                : e.value,
        },
      );
      expect(at('all-project-garden'), findsOneWidget);
      await openDirect(t, 'project:garden');
      await openProjectMore(t);
      expect(
        find.descendant(
          of: at('project-status'),
          matching: find.text('進行中（idea）'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('プロジェクトがなければ、AIの案を待つか、自分で作れることを伝える', (t) async {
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
              list = t.getTopLeft(at('all-project-context-hub'));
          if (side) {
            expect(goals.dx, greaterThan(list.dx + 400));
          } else {
            expect(goals.dy, lessThan(list.dy));
          }
          expect(
            t.widget<PhraseText>(at('goals-unlinked')).data,
            'どの目標にも結んでいない進行中のプロジェクトが2件あります。',
          );
        },
      );
    }
  });
}

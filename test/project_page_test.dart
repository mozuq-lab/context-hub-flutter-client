import 'dart:convert';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/hub/next_row.dart';
import 'package:context_hub_client/ui/look/buttons.dart';
import 'package:context_hub_client/ui/look/milestone_track.dart';
import 'package:context_hub_client/ui/look/row.dart';
import 'package:context_hub_client/ui/look/selectable_phrase.dart';
import 'package:context_hub_client/ui/look/tap.dart';
import 'package:context_hub_client/ui/record_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'attention_test.dart' show withConflict, withDraft;
import 'concerns_looking_back_test.dart' show twoConcerns;
import 'decisions_test.dart' show decision, res, withDecisions;
import 'excerpts_metrics_test.dart' show mt1, oneMetric, withExcerpt, withValue;
import 'fixtures.dart';
import 'milestones_revisits_test.dart'
    show ms2, ms3, threeMilestones, ulidId, withMilestones;
import 'nav_helpers.dart';
import 'next_access.dart';
import 'next_vault.dart';
import 'project_current_test.dart' show withCurrent;
import 'record_vault.dart';
import 'widget_test.dart' show MemoryUIAccess;
import 'work_records_test.dart' show projectId;

/// プロジェクトの画面の並びと、行を押したときに右の欄（狭い画面では下から出る面）へ出るもの。
///
/// 一覧と目標は`records_projects_test.dart`、現在地を書く画面は`project_current_test.dart`、項目の操作は`next_page_test.dart`、
/// 統合は`project_merge_test.dart`が確かめる。

const _wide = Size(1280, 1600), _phone = Size(390, 844);

Finder at(String key) => find.byKey(Key(key));

/// [files]のVaultを開き、見本のプロジェクトの画面を出す。
Future<(HubController, MemoryUIAccess)> _open(
  WidgetTester tester,
  Map<String, String> files, {
  Size size = _wide,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final access = MemoryUIAccess()..current = fixture(files);
  await access.init();
  final c = HubController(access, sampleLoader: () async => files);
  addTearDown(c.dispose);
  await tester.pumpWidget(ContextHubApp(controller: c));
  await c.useSample();
  await tester.pumpAndSettle();
  await openDirect(tester, 'project:$projectId');
  return (c, access);
}

/// 送った依頼が同期された形にして読み直す（まだMac miniが処理していない）。
Future<void> _sync(
  WidgetTester tester,
  HubController c,
  MemoryUIAccess access,
  Map<String, String> files,
) async {
  access.current = fixture({
    ...files,
    for (final e in access.requests.entries) 'Input/${e.key}.md': e.value,
  });
  await c.reload();
  await settleRows(tester);
}

/// 見本の行[seeds]だけのVaultで、見本のプロジェクトの画面を開く。[status]はプロジェクトの状態。
Future<(HubController, SeedAccess)> _seeded(
  WidgetTester t,
  List<Seed> seeds, {
  String status = 'active',
}) async {
  const path = '10_projects/$projectId/project.md';
  final opened = await startNext(
    t,
    seeds,
    size: _wide,
    change: (files) => {
      ...files,
      path: files[path]!.replaceFirst('status: active', 'status: $status'),
    },
  );
  await openDirect(t, 'project:$projectId');
  return opened;
}

/// 「いつかやる」へ移した印。[days]日前に移した。
Map<String, Object?> _someday(int days) {
  final on = addScheduleDays(hubToday(), -days);
  return {
    'someday': {
      'id': 'SMD-${'$days'.padLeft(26, '1')}',
      'since': on,
      'reviewed': on,
    },
  };
}

Map<String, dynamic> _sent(MemoryUIAccess access) =>
    parseMarkdown(access.requests.values.last).meta;

/// [of]の中に、[text]を含む文があるか（1つだけ）。
void _says(Finder of, String text) => expect(
  find.descendant(of: of, matching: find.textContaining(text)),
  findsOneWidget,
  reason: text,
);

/// 全部の欄がそろうVault。
Map<String, String> _full() {
  var files = twoConcerns(files: threeMilestones(fixtureFiles()));
  files = withValue(oneMetric(files), n: 1, on: '2026-12-01', value: 100);
  files = withDraft(withExcerpt(files, n: 1));
  return withDecisions(files, decisions: [decision(1)], plain: 1);
}

void main() {
  final repo = HubRepository(fixture()),
      project = repo.projects[projectId]!,
      next = project.nowItems[0].key.substring(0, 12);

  group('並び', () {
    testWidgets('広い画面では、進めることをまん中に、手がかりと数字を右に並べる', (t) async {
      await _open(t, _full(), size: const Size(1280, 3000));
      final pane = t.getRect(at('next-pane'));
      var y = 0.0;
      for (final name in [
        'project-title',
        'project-milestones',
        'project-current',
        'project-next',
        'project-open',
        'project-concerns',
        'project-decisions',
      ]) {
        final rect = t.getRect(at(name).first);
        expect(rect.right, lessThanOrEqualTo(pane.left), reason: name);
        expect(rect.top, greaterThan(y), reason: name);
        y = rect.top;
      }
      y = 0;
      for (final name in [
        'project-candidates',
        'project-memos',
        'project-metrics',
        'project-excerpts',
      ]) {
        final rect = t.getRect(at(name).first);
        expect(rect.left, greaterThan(pane.left), reason: name);
        expect(rect.top, greaterThan(y), reason: name);
        y = rect.top;
      }
    });

    testWidgets('狭い画面では、進めることの後に、手がかりと数字を続ける', (t) async {
      await _open(t, _full(), size: const Size(390, 6000));
      expect(at('next-pane'), findsNothing);
      var y = 0.0;
      for (final name in [
        'project-title',
        'project-milestones',
        'project-current',
        'project-next',
        'project-open',
        'project-concerns',
        'project-decisions',
        'project-candidates',
        'project-memos',
        'project-metrics',
        'project-excerpts',
      ]) {
        final top = t.getTopLeft(at(name).first).dy;
        expect(top, greaterThan(y), reason: name);
        y = top;
      }
    });
  });

  group('現在地', () {
    testWidgets('自分の文がなければ、AIのまとめを1行ずつ出す。押すともとの記録が出て、直してから自分の現在地にできる', (
      t,
    ) async {
      final (_, access) = await _open(t, fixtureFiles());
      final head = t.widget<HubSection>(at('project-current'));
      expect(head.note, 'AIのまとめ・${nextWritten('2026-09-14', hubToday())}の記録まで');
      expect(at('own-current'), findsNothing);
      await press(t, find.text('サンプルで原文保存を確認した。').first);
      // 右の欄に、もとの記録と、自分の現在地にする操作が出る。
      expect(at('pane-put-current'), findsOneWidget);
      expect(find.text('自分の現在地にする'), findsOneWidget);
      expect(at('source-record'), findsWidgets);
      await press(t, at('pane-put-current'));
      final field = t.widget<TextField>(at('project-current-text'));
      expect(field.controller!.text, 'サンプルで原文保存を確認した。');
      await t.enterText(at('project-current-text'), '原文の保存までは済んだ');
      await t.pumpAndSettle();
      await press(t, at('project-current-submit'));
      final sent = parseMarkdown(access.requests.values.single);
      expect(sent.meta['operation'], 'project-current');
      expect(sent.body.trim(), '原文の保存までは済んだ');
    });

    testWidgets('自分の文があれば、それだけを大きく出し、AIのまとめは畳む。畳んだ文は、自分の文の後ろに足せる', (t) async {
      await _open(t, withCurrent(fixtureFiles()));
      final own = find.descendant(
        of: at('own-current'),
        matching: find.byType(SelectablePhrase),
      );
      expect(t.widget<SelectablePhrase>(own).data, '原稿は半分まで\n会場の返事を待っている');
      expect(
        t.widget<HubSection>(at('project-current')).note,
        startsWith('自分で書いた・'),
      );
      expect(find.text('サンプルで原文保存を確認した。'), findsNothing);
      await press(t, at('project-readings'));
      await press(t, find.text('サンプルで原文保存を確認した。').first);
      expect(find.text('現在地に足す'), findsOneWidget);
      await press(t, at('pane-put-current'));
      expect(
        t.widget<TextField>(at('project-current-text')).controller!.text,
        '原稿は半分まで\n会場の返事を待っている\nサンプルで原文保存を確認した。',
      );
    });
  });

  group('節目', () {
    Map<String, String> ahead(List<String?> targets) =>
        withMilestones(fixtureFiles(), [
          for (final (i, on) in targets.indexed)
            {'id': ulidId('MS', i + 1), 'title': '節目${i + 1}', 'target': ?on},
        ]);

    testWidgets('目標日が順にそろっていれば線の上に並べ、押すと編集を開く', (t) async {
      final today = hubToday();
      await _open(
        t,
        ahead([addScheduleDays(today, 10), addScheduleDays(today, 40)]),
      );
      expect(find.byType(MilestoneTrack), findsOneWidget);
      final first = t.getRect(at('project-milestone-${ulidId('MS', 1)}')),
          second = t.getRect(at('project-milestone-${ulidId('MS', 2)}'));
      expect(second.left, greaterThan(first.right), reason: '横に並ぶ');
      await press(t, at('project-milestone-${ulidId('MS', 1)}'));
      expect(find.byType(AlertDialog), findsOneWidget);
    });

    testWidgets('日付のない節目が混じる・過ぎているときは、縦に並べて日付か過ぎた日数を添える', (t) async {
      await _open(t, threeMilestones(fixtureFiles()));
      final second = t.getRect(at('project-milestone-$ms2')),
          third = t.getRect(at('project-milestone-$ms3'));
      expect(third.top, greaterThanOrEqualTo(second.bottom), reason: '縦に並ぶ');
      final late = waitingDays('2026-12-20', hubToday());
      _says(at('project-milestone-$ms2'), '$late日過ぎ');
      // 過ぎた日数は横に出ているので、下では繰り返さない。
      expect(at('project-milestones-summary'), findsNothing);
      // 越えた節目は「…」の中に出す。
      expect(find.textContaining('試作'), findsNothing);
      await openProjectMore(t);
      expect(find.textContaining('試作'), findsOneWidget);
    });
  });

  testWidgets('抜き書きと、[[ ]]で指しているメモは、押すともとのメモが右の欄（狭い画面では下から出る面）に出る', (t) async {
    final files = withMemoList(fixtureFiles(), const [
      Memo(1, 'サンプルのことを書いたメモ', at: '2026-11-10T03:00:00Z'),
      Memo(2, 'サンプルのことを書き直したメモ', at: '2026-11-11T03:00:00Z', edits: 1),
    ]);
    final linked = {
      ...withExcerpt(files, n: 1),
      '90_system/record-links.json': jsonEncode({
        'schema_version': 1,
        'links': [
          {
            'from': ulidId('IN', 1),
            'kind': 'project',
            'id': projectId,
            'text': 'サンプル',
          },
        ],
        'links_total': 1,
        'unresolved': <Object?>[],
        'unresolved_total': 0,
      }),
    };
    for (final size in const [Size(1280, 3000), Size(390, 6000)]) {
      final (c, _) = await _open(t, linked, size: size);
      final wide = size.width > 820;
      for (final (row, body) in [
        ('project-excerpt-${ulidId('EXC', 1)}', 'サンプルで原文保存を確認した。'),
        ('backlink-project-${ulidId('IN', 1)}', 'サンプルのことを書き直したメモ'),
      ]) {
        await tapShown(t, at(row));
        final box = at(wide ? 'next-pane' : 'next-sheet');
        expect(
          find.descendant(of: box, matching: at('record-body')),
          findsOneWidget,
          reason: '$size $row',
        );
        expect(
          find.descendant(of: box, matching: find.textContaining(body)),
          findsWidgets,
          reason: '$size $row',
        );
        expect(find.byType(RecordView), findsNothing);
        await press(t, at('pane-close'));
        expect(at('record-body'), findsNothing);
      }
      c.openPage('home');
      await t.pumpAndSettle();
    }
  });

  group('決めたこと', () {
    testWidgets('押すと、もとの問い・理由・見送った案が右に出て、考え直すか、一覧から外せる', (t) async {
      final files = withDecisions(fixtureFiles(), decisions: [decision(1)]);
      final (c, access) = await _open(t, files);
      await press(t, find.text('直接渡す'));
      final pane = at('next-pane');
      for (final text in ['APKの配布方法をどうするか', '審査を待たずに試せる', 'Google Play']) {
        _says(pane, text);
      }
      await press(t, at('decision-exclude-${res(1)}'));
      expect(_sent(access)['operation'], 'item-decision-mark');
      expect(_sent(access)['action'], 'exclude');
      await _sync(t, c, access, files);
      expect(at('decision-exclude-${res(1)}'), findsNothing);
      expect(find.textContaining('反映待ち'), findsWidgets);
    });

    testWidgets('多いときは5件まで出し、「ほかN件」をキーボードで押すと、続きの先頭へ移る', (t) async {
      final files = withDecisions(
        fixtureFiles(),
        decisions: [for (var i = 1; i <= 8; i++) decision(i)],
      );
      await _open(t, files, size: const Size(1280, 2400));
      expect(find.text('ほか3件'), findsOneWidget);
      expect(at('decision-${res(6)}'), findsNothing);
      await focusOn(t, 'decisions-more');
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pumpAndSettle();
      expect(at('decision-${res(8)}'), findsOneWidget);
      expect(focusedIn('decision-${res(6)}'), isTrue);
    });
  });

  group('手がかり', () {
    testWidgets('コミット履歴の下書きは件数だけを出し、押すと「確認」の下書きを開いて、戻るとここへ帰る', (t) async {
      await _open(t, withDraft(fixtureFiles()));
      _says(at('project-drafts'), '1件');
      await press(t, at('project-drafts'));
      expect(topTitle(t), '確認');
      expect(at('confirm-group-title'), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(topTitle(t), 'プロジェクト');
      expect(at('project-title'), findsOneWidget);
    });

    testWidgets('数字は、今の値と目標、このままだといつ届くかを短い日付で出す', (t) async {
      var files = oneMetric();
      files = withValue(files, n: 1, on: '2026-12-01', value: 100);
      files = withValue(files, n: 2, on: '2026-12-26', value: 150);
      await _open(t, files);
      final metric = at('project-metric-$mt1');
      final due = nextDate('2027-02-01', hubToday(), weekday: false);
      _says(metric, '目標日（$due）に届かない見込み');
      expect(
        find.descendant(of: metric, matching: find.textContaining('2027-')),
        findsNothing,
      );
      final shown = find.descendant(
        of: at('project-metric-label-$mt1'),
        matching: find.byType(RichText),
      );
      expect(t.widget<RichText>(shown.first).text.toPlainText(), '150 / 300枚');
    });
  });

  group('知らせ', () {
    testWidgets('まとめの更新が止まっているときは、その理由だけを出し、同じことを2度言わない', (t) async {
      await _open(t, withConflict(fixtureFiles()));
      expect(at('now-conflict'), findsOneWidget);
      expect(find.text(HubProject.changedWarning), findsNothing);
      // 止まったときの版が届いていなければ、中身が書かれたときのままでないことだけを伝える。
      final changed = withConflict(fixtureFiles())
        ..removeWhere((path, _) => path.contains('conflict'));
      await _open(t, changed);
      expect(at('now-conflict'), findsNothing);
      expect(find.text(HubProject.changedWarning), findsOneWidget);
    });

    testWidgets('まとめがまだ作られていないときは、困りごとの色にせずに、次の反映で作られることを言う', (t) async {
      await _open(t, {...fixtureFiles()}..remove(nowPath));
      final note = find.ancestor(
        of: find.text(HubProject.notMade),
        matching: find.byType(HubNote),
      );
      expect(t.widget<HubNote>(note).late, isFalse);
    });

    testWidgets('メモを編集した後は、まとめに届くまでだけ、ふつうの色で知らせ、AIに渡す文章を作れない訳を言う', (t) async {
      const root = Memo(
            801,
            '土は来週買う。',
            at: '2026-11-01T00:00:00Z',
            project: projectId,
          ),
          edit = Memo(802, '土はもう買った。', at: '2026-11-02T00:00:00Z', edits: 801);
      final copied = <String>[];
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        },
      );
      addTearDown(
        () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      final files = withMemoList(fixtureFiles(), [root, edit]),
          late = find.byWidgetPredicate((w) => w is HubNote && w.late);
      final (c, access) = await _open(t, files);
      expect(t.widget<HubNote>(at('project-before-edit')).late, isFalse);
      expect(late, findsNothing);
      await press(t, at('copy-context'));
      expect(noticeText(t), contains('編集したメモが、まだプロジェクトのまとめに反映されていない'));
      expect(copied, isEmpty);
      // AIが読み終え、まとめも書き直された。拾ったことがなくても、止まり続けない。
      access.current = fixture(
        withReadEdit(files, root, edit, at: '2026-11-02T01:00:00Z'),
      );
      await c.reload();
      await settleRows(t);
      expect(at('project-before-edit'), findsNothing);
      expect(late, findsNothing);
      await press(t, at('copy-context'));
      expect(copied.single, contains('土はもう買った。'));
    });

    testWidgets('前回見てから増えた項目を並べ、押すと中身を出す。候補にも「NEW」を付ける', (t) async {
      const seeds = [Seed('会場の見積もりを頼む')],
          more = [
            ...seeds,
            Seed('机を並べる', day: 2),
            Seed('椅子を借りる', day: 3),
            Seed('案内を刷る', day: 4),
            Seed('名札を用意する', day: 5),
            Seed('受付の係を決める', kind: SeedKind.summary, day: 6),
          ];
      final (c, access) = await _seeded(t, seeds);
      expect(at('project-changes'), findsNothing);
      await openPage(t, 'home');
      access.files = nextVault(more);
      await c.reload();
      await openDirect(t, 'project:$projectId');
      _says(at('project-changes'), '新しい項目が5件');
      // 3件まで出し、残りは「ほかN件」に畳む。
      String line(int i) => t.widget<HubTap>(at('project-added-$i')).label!;
      expect(line(0), '新しい項目: 机を並べる（次の一手）');
      expect(at('project-added-3'), findsNothing);
      await press(t, at('project-added-more'));
      final last = [for (var i = 0; i < 5; i++) line(i)]
          .indexWhere((l) => l.contains('受付の係を決める'));
      expect(line(last), '新しい項目: 受付の係を決める（やることの候補）');
      await press(t, at('project-added-$last'));
      expect(
        find.descendant(
          of: at('next-pane'),
          matching: find.text('受付の係を決める', findRichText: true),
        ),
        findsWidgets,
      );
      await press(t, at('pane-close'));
      // 右の欄の候補も、新しいものだと分かる。
      expect(
        find.descendant(
          of: at('project-candidates-rows').evaluate().isEmpty
              ? at('next-pane')
              : at('project-candidates-rows'),
          matching: find.byType(FreshMark),
        ),
        findsOneWidget,
      );
    });
  });

  group('いつかやる', () {
    for (final (status, name) in const [
      ('active', '進行中'),
      ('paused', '休んでいる'),
      ('done', '終わった'),
    ]) {
      testWidgets('$nameプロジェクトでも、置いた項目をその場で開いて、いまやることにできる', (t) async {
        final seeds = [
          const Seed('会場の見積もりを頼む'),
          Seed('棚を作る', marks: _someday(3), day: 2),
          Seed('犬を飼うか', kind: SeedKind.question, marks: _someday(40), day: 3),
        ];
        final (_, access) = await _seeded(t, seeds, status: status);
        await press(t, at('project-someday'));
        // 長く見直していない順。次の一手も、決めることも並べる。
        final old = at('next-row-${seedTag(seeds, 2)}'),
            recent = at('next-row-${seedTag(seeds, 1)}');
        expect(t.getTopLeft(old).dy, lessThan(t.getTopLeft(recent).dy));
        await openRow(t, recent);
        await press(t, at('pane-someday-start'));
        expect(
          (
            access.sent.single.meta['operation'],
            access.sent.single.meta['item_key'],
            access.sent.single.meta['someday'],
          ),
          ('item-someday', seedKey(seeds, 1), null),
        );
      });
    }
  });

  group('このプロジェクトについて', () {
    testWidgets('「…」で右の欄に開き、閉じると「…」へ戻る。ピン留めはその場で替わる', (t) async {
      final (c, _) = await _open(t, fixtureFiles());
      await focusOn(t, 'project-more');
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pumpAndSettle();
      _says(at('next-pane'), 'このプロジェクトについて');
      _says(at('project-pin'), 'ピン留めする');
      await press(t, at('project-pin'));
      expect(c.repository!.isPinned(projectId), isTrue);
      _says(at('project-pin'), 'ピン留めを外す');
      await press(t, at('pane-close'));
      expect(at('project-pin'), findsNothing);
      expect(at('project-candidates'), findsOneWidget);
    });

    testWidgets('狭い画面では下から出る面に開き、行を押すと面を閉じてから開く', (t) async {
      await _open(t, fixtureFiles(), size: _phone);
      await press(t, at('project-more'));
      expect(at('next-sheet'), findsOneWidget);
      await press(t, at('project-definition'));
      expect(at('next-sheet'), findsNothing);
      expect(find.byType(AlertDialog), findsOneWidget);
    });
  });

  group('次の一手', () {
    testWidgets('足したばかりのやることは、多いときも「ほかN件」に畳まない', (t) async {
      // 期日の近いものが先に並ぶので、期日のないものは、後ろへ回る。
      final due = dueMark(addScheduleDays(hubToday(), 1)),
          seeds = [
            for (var i = 1; i <= 8; i++) Seed('案内を$i枚刷る', marks: due, day: i),
          ];
      await _seeded(t, seeds);
      String more() => t
          .widget<HubTap>(
            find.descendant(
              of: at('project-next-more'),
              matching: find.byType(HubTap),
              matchRoot: true,
            ),
          )
          .label!;
      final hidden = RegExp(r'\d+').firstMatch(more())![0]!;
      await t.enterText(
        find.descendant(
          of: at('next-quick-add'),
          matching: find.byType(EditableText),
        ),
        '椅子を借りる',
      );
      await t.testTextInput.receiveAction(TextInputAction.done);
      await settleRows(t);
      expect(
        find.descendant(
          of: at('part-project-next'),
          matching: find.text('椅子を借りる', findRichText: true),
        ),
        findsOneWidget,
      );
      expect(RegExp(r'\d+').firstMatch(more())![0], hidden);
    });

    testWidgets('打ちかけた文は、ほかの画面へ移っても残り、「次の一手」の画面の欄とは混ざらない', (t) async {
      await _open(t, fixtureFiles());
      final field = find.descendant(
        of: at('next-quick-add'),
        matching: find.byType(EditableText),
      );
      String written() => t.widget<EditableText>(field).controller.text;
      await t.enterText(field, '目次を見直す');
      await openPage(t, 'next');
      expect(written(), isEmpty);
      await openDirect(t, 'project:$projectId');
      expect(written(), '目次を見直す');
    });

    testWidgets('候補の丸を押すと自分のやることになり、反映を待つ間は「次の一手」に並ぶ', (t) async {
      final files = fixtureFiles();
      final (c, access) = await _open(t, files);
      expect(t.widget<HubSection>(at('project-next')).count, isNull);
      expect(t.widget<HubSection>(at('project-candidates')).count, 2);
      final row = find.ancestor(
        of: find.text('サンプルの検索を確認する。'),
        matching: find.byType(HubRow),
      );
      await t.tapAt(t.getTopLeft(row) + const Offset(20, 14));
      await settleRows(t);
      expect(access.requests, isNotEmpty);
      await _sync(t, c, access, files);
      expect(t.widget<HubSection>(at('project-candidates')).count, 1);
      expect(find.text('サンプルの検索を確認する。'), findsOneWidget);
      expect(
        t.getTopLeft(find.text('サンプルの検索を確認する。')).dx,
        lessThan(t.getTopLeft(at('next-pane')).dx),
      );
      expect(at('next-row-$next'), findsNothing);
    });
  });
}

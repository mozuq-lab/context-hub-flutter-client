import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/core/confirm_list.dart';
import 'package:context_hub_client/core/guide.dart';
import 'package:context_hub_client/core/models.dart' show weekStepNames;
import 'package:context_hub_client/ui/page_titles.dart';

import 'confirm_vault.dart';
import 'layout_sweep.dart';
import 'record_vault.dart' show withEveryRecord;

import 'package:context_hub_client/ui/hub/session.dart' show hubPlaceOf;

/// 見本の項目の「…」から画面が開く操作（`ItemOp`のID）。見本にない印の操作（カレンダーに足すなど）は含まない。
const _dialogOps = {
  'steps', 'blocks', 'schedule', 'someday', 'wait', 'agenda', 'promise', //
  'delegate', 'note', 'effort', 'contexts', 'references', 'move', 'exclude',
  'options', 'milestone-item', 'progress-note', 'progress-stop',
  'take-action', 'stop-repeating', 'answer', 'delegate-clear',
  'options-clear', 'new-project',
};

/// プロジェクトの「…」から画面が開く操作。
const _projectOps = {
  'project-status',
  'project-definition',
  'project-merge',
  'project-goal-add',
  'project-concerns-add',
};

/// 前に似た問いを決めていた問いの下に出る、前の結論と返事。
final _repeated = find.byWidgetPredicate(
  (w) => switch (w.key) {
    ValueKey<String>(:final value) => value.startsWith('decision-repeat-'),
    _ => false,
  },
);

/// 全部の画面を、幅と文字の大きさを変えて開き、下まで送って、はみ出しがないことを確かめる。
/// 落ちたときは「画面・幅・文字の大きさ: 誤り（ファイル:行）」を1行ずつ示す。
void main() {
  test('画面の名前は、すべて題名の一覧（hubPageTitles）にある', () {
    // 画面を足して一覧に入れ忘れると、下のテストで開かれないため、ここで落とす。
    final used = <String>{
      for (final file in Directory('lib').listSync(recursive: true))
        if (file is File && file.path.endsWith('.dart'))
          for (final m in RegExp(
            r"""(?:\bpage == |\b(?:openPage|goTo|show)\()'([a-z]+)'""",
          ).allMatches(file.readAsStringSync()))
            m[1]!,
    };
    expect(used, containsAll(['home', 'next', 'digest', 'settings']));
    // 主な画面の中のところに付けた別名（「検索」など）は、その画面の名前で見る。
    Set<String> pages(Iterable<String> names) => {
      for (final name in names) hubPlaceOf(name).$1,
    };
    expect(pages(used).difference(hubPageTitles.keys.toSet()), isEmpty);
    // 使い方の文書が開く画面（入力の画面を除く）も、一覧にある。
    expect(
      pages(guidePages.values.map((p) => p.target))
          .difference({...hubPageTitles.keys, 'capture', 'action', 'guided'}),
      isEmpty,
    );
  });

  for (final at in layoutCases) {
    testWidgets('幅${at.width.round()}・文字${at.scale}倍で、どの画面もはみ出さない', (
      tester,
    ) async {
      final sweep = LayoutSweep(tester, at);
      await sweep.run(() async {
        final repo = sweep.c.repository!;
        for (final MapEntry(key: page, value: title) in hubPageTitles.entries) {
          await sweep.page(page, title);
          if (page != 'digest') continue;
          // 「この7日間」は、「見直す」の段と、畳んである文章・グラフもすべて開く。
          final opened = [
            for (final name in [
              for (final step in weekStepNames) 'weekly-step-$step',
              'week-digest',
              'flow-all-table',
            ])
              if (await sweep.press(find.byKey(Key(name)), '$title（$name）'))
                name,
          ];
          expect(opened, containsAll(['weekly-step-inbox', 'week-digest']));
          expect(opened, hasLength(greaterThan(5)), reason: '$opened');
        }
        for (final id in repo.projects.keys) {
          await sweep.page('project:$id', hubDetailPageTitles['project:']!);
        }
        await sweep.page(
          'shelf:${repo.projects.keys.first}',
          hubDetailPageTitles['shelf:']!,
        );
        await sweep.page(hubLooseShelf, hubDetailPageTitles['shelf:']!);
        expect(repo.people, isNotEmpty);
        for (final id in repo.people.keys) {
          await sweep.page('person:$id', hubDetailPageTitles['person:']!);
        }
      });
    });
  }

  // 行の中身と、反映待ち・見た目の面。どの幅でも形が変わるので、並べ方の境ごとに開く。
  for (final at in const <LayoutCase>[
    (width: 320, scale: 1.3),
    (width: 360, scale: 2.0),
    (width: 900, scale: 2.0),
    (width: 1280, scale: 1.3),
  ]) {
    testWidgets(
      '幅${at.width.round()}・文字${at.scale}倍で、「次の一手」の行の中身と、今日やることを選ぶ画面・締める画面がはみ出さない',
      (tester) async {
        final sweep = LayoutSweep(tester, at);
        await sweep.run(() async {
          expect(await sweep.rowPanes(), greaterThan(10));
          await sweep.dayScreens();
        });
      },
    );
    testWidgets('幅${at.width.round()}・文字${at.scale}倍で、「書く」の3つの書き方がはみ出さない', (
      tester,
    ) async {
      final sweep = LayoutSweep(tester, at);
      await sweep.run(sweep.memoDialog);
    });
    testWidgets(
      '幅${at.width.round()}・文字${at.scale}倍で、「確認」のカードと種類ごとの画面・反映待ちの一覧がはみ出さない',
      (tester) async {
        final sweep = LayoutSweep(tester, at, vault: confirmVault(long: true));
        await sweep.run(() async {
          await sweep.sendTwo();
          expect(await sweep.confirmCards(), hasLength(10));
          for (final group in confirmVaultGroups) {
            final folded = await sweep.confirmGroup(group);
            expect(folded, group == ConfirmGroup.open, reason: group.title);
            if (group != ConfirmGroup.open) continue;
            // 前に似た問いを決めていた問いの、前の結論と3つの返事も見ている。
            expect(await sweep.shows(_repeated), isTrue);
          }
          await sweep.rowPanes();
          await sweep.page('home', '今日');
          await sweep.panels();
          expect(
            await sweep.sentPanes(),
            containsAll([
              ...['waiting', 'waiting・文', 'conflict・文', 'rejected・文'],
              ...['rejected・途中・文', '取り消した', '取り消した・遅れ'],
            ]),
          );
        });
      },
    );
  }

  // 「記録」の1件ずつの中身と、探しているとき・頼むときの形。
  for (final at in const <LayoutCase>[
    (width: 320, scale: 1.3),
    (width: 360, scale: 2.0),
    (width: 900, scale: 2.0),
    (width: 1280, scale: 1.3),
  ]) {
    testWidgets('幅${at.width.round()}・文字${at.scale}倍で、「記録」の中身と、探す・頼む欄がはみ出さない', (
      tester,
    ) async {
      final sweep = LayoutSweep(
        tester,
        at,
        vault: withEveryRecord(layoutVault, project: 'long-names'),
      );
      await sweep.run(() async {
        expect(
          await sweep.recordScreens(),
          containsAll([
            for (final k in ['', '・編集済み', '・読めない', '・アイデア', '・ファイル']) 'memo$k',
            ...['work', 'action', 'question', 'done', 'decided', 'round'],
            ...['close', '答え・answered', '答え・not-found', '答え・failed'],
            '調べた結果',
          ]),
        );
      });
    });
  }

  // ダイアログは数が多いので、狭い画面の2つの組み合わせだけで開く。
  for (final at in const <LayoutCase>[
    (width: 320, scale: 1.3),
    (width: 360, scale: 2.0),
  ]) {
    testWidgets(
      '幅${at.width.round()}・文字${at.scale}倍で、書く画面と項目の「…」のダイアログがはみ出さない',
      (tester) async {
        final sweep = LayoutSweep(tester, at);
        await sweep.run(() async {
          await sweep.page('project:long-names', 'プロジェクト');
          for (final key in [
            'project-current-edit',
            'project-add-action',
            'project-add-question',
          ]) {
            await sweep.dialog(find.byKey(Key(key)), '「$key」の画面');
          }
          // 見本の項目で画面が開くはずの操作。開かなくなったら、操作か見本か道具のどれかが変わっている。
          expect(_dialogOps.difference(await sweep.itemDialogs()), isEmpty);
        });
      },
    );
  }

  // はじめから低い画面（キーボードを出さなくても、題を本文と一緒に送る形になる）。
  for (final (at, height) in const <(LayoutCase, double)>[
    ((width: 844, scale: 1.15), 390),
    ((width: 568, scale: 1.0), 320),
    ((width: 360, scale: 2.0), 640),
  ]) {
    testWidgets(
      '${at.width.round()}×${height.round()}・文字${at.scale}倍の画面で、書く画面・今日を締める画面・プロジェクトと項目の操作の画面が開く',
      (tester) async {
        final sweep = LayoutSweep(tester, at, height: height);
        await sweep.run(() async {
          await sweep.memoDialog();
          await sweep.dayScreens();
          expect(_projectOps.difference(await sweep.projectDialogs()), isEmpty);
          expect(_dialogOps.difference(await sweep.itemDialogs()), isEmpty);
        });
      },
    );
  }

  // 横向きの電話と、低い縦の電話。
  for (final (at, height, keyboard) in const <(LayoutCase, double, double)>[
    ((width: 844, scale: 1.0), 390, 200),
    ((width: 360, scale: 1.0), 640, 290),
  ]) {
    testWidgets(
      '${at.width.round()}×${height.round()}の画面でキーボードを出しても、ダイアログの書いている欄が見える',
      (tester) async {
        final sweep = LayoutSweep(
          tester,
          at,
          height: height,
          keyboard: keyboard,
        );
        await sweep.run(() async {
          await sweep.memoDialog();
          await sweep.page('project:long-names', 'プロジェクト');
          for (final key in ['project-current-edit', 'project-add-action']) {
            await sweep.dialog(find.byKey(Key(key)), '「$key」の画面');
          }
          await sweep.itemDialogs();
          expect(sweep.fields, greaterThan(10));
        });
      },
    );
  }
}

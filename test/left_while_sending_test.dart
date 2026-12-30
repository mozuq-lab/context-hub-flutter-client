import 'dart:io';

import 'package:context_hub_client/app/controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'blocks_day_close_withdraw_test.dart' show withResolved;
import 'confirm_answers_test.dart' show said;
import 'confirm_page_test.dart';
import 'confirm_vault.dart';
import 'item_questions_test.dart' show withQuestion;
import 'nav_helpers.dart';
import 'next_access.dart';
import 'next_vault.dart';
import 'periods_test.dart' show withPeriods;
import 'project_current_test.dart' show withCurrent;

/// 依頼を保存している間に画面を移ったときと、続けて次を押したときに、送れなかったことと理由を黙って捨てないことを確かめる。
/// 送る順番が来る前に画面を移った分の数え方は、`confirm_writes_test.dart`が確かめる。

const _project = 'context-hub',
    _why = 'Vaultを読めません。',
    _changed = '現状が更新されています。表示を確認してから操作してください。';

/// 保存に時間がかかる間に設定を開き、出た案内を集める。[fails]なら、送る前にVaultを読めずに終わる。
Future<Set<String>> _sendAndLeave(
  WidgetTester t,
  HubController c,
  SeedAccess access,
  String submit, {
  bool fails = true,
}) async {
  await t.ensureVisible(at(submit));
  await t.pumpAndSettle();
  access
    ..delay = const Duration(milliseconds: 600)
    ..broken = fails;
  await t.tap(at(submit));
  await passTime(t, const Duration(milliseconds: 200));
  return leaveWhileSending(t, c, access);
}

void main() {
  test('操作の結果を、画面が残っているときだけ知らせる書き方をしない', () {
    // 保存を待つ間に画面を移ると、結果が黙って消える。画面の中では`told`、ほかでは[NoticeTarget]で知らせる。
    // （アプリの土台は、いつも残っている）
    final only = RegExp(
      r'(?:if \((?:context\.)?mounted\) \{?|'
      r'\);\s*if \(!(?:context\.)?mounted\) return[^;]*;)'
      r'\s*(?:requestNotice|bulkNotice|notice)\(',
    );
    expect([
      for (final f in Directory('lib/ui').listSync(recursive: true))
        if (f is File &&
            f.path.endsWith('.dart') &&
            !f.path.endsWith('/ui/app.dart') &&
            only.hasMatch(f.readAsStringSync()))
          f.path,
    ], isEmpty);
  });

  group('保存している間に設定を開いても、送れなかった理由を、移った先の画面で伝える', () {
    /// プロジェクトの画面で書くもの。書いて、送るボタンの鍵を返す。
    final writes = <String, Future<String> Function(WidgetTester t)>{
      '次の一手': (t) async {
        await press(t, at('project-add-action'));
        await t.enterText(at('action-text'), '見取り図を描く');
        return 'action-submit';
      },
      '現在地': (t) async {
        await press(t, at('project-current-edit'));
        await t.enterText(at('project-current-text'), '下書きは半分まで');
        return 'project-current-submit';
      },
      '懸念': (t) async {
        await press(t, at('project-more'));
        await press(t, at('project-concerns-add'));
        if (at('concern-text-0').evaluate().isEmpty) {
          await press(t, at('concern-add'));
        }
        await t.enterText(at('concern-text-0'), '雨で会場が使えない');
        return 'concerns-submit';
      },
      '目標': (t) async {
        await press(t, at('project-more'));
        await press(t, at('project-goal-add'));
        await t.enterText(at('goal-title'), '冊子を配り終える');
        return 'goal-save';
      },
    };
    for (final MapEntry(key: name, value: write) in writes.entries) {
      testWidgets(name, (t) async {
        final (c, access) = await startNext(t, const [Seed('一つ目')]);
        await openDirect(t, 'project:$_project');
        final submit = await write(t);
        await t.pumpAndSettle();
        final notices = await _sendAndLeave(t, c, access, submit);
        expect(access.requests, isEmpty);
        expect(notices.where((n) => n.startsWith(_why)), hasLength(1));
      });
    }

    // 書いた文を残して、書く画面を開き直すもの。書く画面を開く操作と、欄・送るボタンの鍵。
    const seeds = [Seed('一つ目')];
    final tag = seedTag(seeds, 0);
    final again =
        <String, (Future<void> Function(WidgetTester t), String, String)>{
          '現在地': (
            (t) async {
              await openDirect(t, 'project:$_project');
              await press(t, at('project-current-edit'));
            },
            'project-current-text',
            'project-current-submit',
          ),
          '月のひとこと': (
            (t) async {
              await openDirect(t, 'days');
              await press(t, at('day-span-month'));
              await press(t, at('period-note-edit'));
            },
            'period-note-input',
            'period-note-submit',
          ),
          'AIからの質問への答え': (
            (t) async {
              await openPage(t, 'next');
              await openNextRow(t, tag);
              await press(t, at('item-more-$tag'));
              await press(t, at('answer-$tag'));
            },
            'question-answer',
            'question-submit',
          ),
        };
    for (final MapEntry(key: name, value: (open, field, submit))
        in again.entries) {
      testWidgets('$nameに書いた文は、残しておき、次に開いたときに戻す', (t) async {
        final (c, access) = await startNext(
          t,
          seeds,
          change: (files) => withPeriods(withQuestion(files, 0), const []),
        );
        String text() => t.widget<TextField>(at(field)).controller!.text;
        await open(t);
        await t.enterText(at(field), '下書きは半分まで');
        final notices = await _sendAndLeave(t, c, access, submit);
        expect(notices, contains('$_why書いたことは、残してあります。もう一度開くと、続きから書けます。'));
        access.broken = false;
        await c.reload();
        await openPage(t, 'home');
        await open(t);
        expect(text(), '下書きは半分まで');
        // やめたら、次からは出さない。
        await t.tap(find.text('やめる'));
        await t.pumpAndSettle();
        await openPage(t, 'home');
        await open(t);
        expect(text(), isEmpty);
      });
    }

    testWidgets('残している間に、ほかの端末で現在地が書かれていたら、その文も出す', (t) async {
      final (c, access) = await startNext(t, seeds);
      final (open, field, submit) = again['現在地']!;
      await open(t);
      await t.enterText(at(field), '下書きは半分まで');
      await _sendAndLeave(t, c, access, submit);
      access
        ..broken = false
        ..files = withCurrent(access.files);
      await c.reload();
      await openPage(t, 'home');
      await open(t);
      expect(
        find.text('送れなかった文を戻しました。 今の現在地: 原稿は半分まで / 会場の返事を待っている'),
        findsOneWidget,
      );
    });
  });

  group('順番に送る列の途中で設定を開いたとき', () {
    testWidgets('片付けられた依頼を、「送っていません」とは言わない', (t) async {
      final (c, access) = await startConfirm(t);
      await openCard(t, '返事が来たかも');
      await answer(t, 'came');
      final id = access.requests.keys.single;
      access.refuse(id);
      await c.reload();
      await settleCard(t);
      await openCard(t, '失敗・返事待ちを外す');
      final notices = await _sendAndLeave(
        t,
        c,
        access,
        'confirm-clear',
        fails: false,
      );
      expect(access.requests, isEmpty);
      expect(notices.where((n) => n.contains('送っていません')), isEmpty);
      expect(notices.where((n) => n.contains('片付けました')), hasLength(1));
    });

    testWidgets('「読んだ」を送れなかった理由を、「送っていません」に替えない', (t) async {
      final (c, access) = await startConfirm(t);
      await openCard(t, 'また読む日');
      final notices = await _sendAndLeave(t, c, access, 'confirm-read');
      expect(access.requests, isEmpty);
      expect(notices, contains(_why));
      expect(notices.where((n) => n.contains('送っていません')), isEmpty);
    });

    testWidgets('状態を変えられなかった理由を、「送っていません」に替えない', (t) async {
      final (c, access) = await startConfirm(t);
      await openCard(t, 'また始めるかを考える日');
      await press(t, at('confirm-finish'));
      final notices = await _sendAndLeave(
        t,
        c,
        access,
        'project-status-submit',
      );
      expect(access.requests, isEmpty);
      expect(
        notices.where((n) => n.contains('「小説」の状態は変えていません') && n.contains(_why)),
        hasLength(1),
      );
      expect(notices.where((n) => n.contains('送っていません')), isEmpty);
    });
  });

  group('2件続けて送る操作の途中で設定を開いたとき', () {
    /// 「返事待ちにする」で、相手と見直す日の両方を選ぶ。
    Future<void> wait(WidgetTester t, List<Seed> seeds) async {
      final tag = seedTag(seeds, 0);
      await openNextRow(t, tag);
      await press(t, at('item-more-$tag'));
      await press(t, at('wait-$tag'));
      await press(t, at('wait-review-7'));
    }

    testWidgets('返事待ちに続けて、見直す日も送る', (t) async {
      const seeds = [Seed('一つ目')];
      final (c, access) = await startNext(t, seeds);
      await wait(t, seeds);
      await _sendAndLeave(t, c, access, 'wait-submit', fails: false);
      expect([
        for (final r in access.sent) r.meta['operation'],
      ], unorderedEquals(['item-wait', 'item-schedule']));
    });

    testWidgets('見直す日だけを送れなかったら、そう伝える', (t) async {
      const seeds = [Seed('一つ目')];
      final (c, access) = await startNext(t, seeds);
      await wait(t, seeds);
      access.afterWrite = () =>
          access.files = withResolved(access.files, seedKey(seeds, 0));
      final notices = await _sendAndLeave(
        t,
        c,
        access,
        'wait-submit',
        fails: false,
      );
      expect(access.requests, hasLength(1));
      expect(notices, contains('返事待ちは依頼しましたが、見直す日は送れませんでした: $_changed'));
    });

    testWidgets('根拠のメモが2つある「まだ」の、2つめを送れなかったら、そう伝える', (t) async {
      final seeds = confirmSeeds(), at0 = ConfirmSeed.settled;
      final files = withConfirmItem(confirmVault(), at0, {
        'hints': [
          for (final from in [ConfirmSeed.doneMemo, ConfirmSeed.replyMemo])
            {
              'input_id': seedInput(from.index),
              'quote': seeds[from.index].text,
              'at': '2026-11-20T00:00:00.000Z',
            },
        ],
      });
      final (c, access) = await startConfirm(t, files: files);
      await press(t, at('confirm-group-done'));
      await settleRows(t);
      access.afterWrite = () =>
          access.files = withResolved(access.files, seedKey(seeds, at0.index));
      final notices = await _sendAndLeave(
        t,
        c,
        access,
        'not-yet-${tagOf(at0)}',
        fails: false,
      );
      expect(access.requests, hasLength(1));
      expect(notices, contains('一部だけ送りました。$_changed'));
      // 送れた分は「今回の答え」に残り、取り消せる。
      await openPage(t, 'review');
      await settleRows(t);
      expect(said('まだ片付いていない'), findsOneWidget);
    });
  });

  group('続けて押したとき', () {
    const seeds = [Seed('一つ目'), Seed('二つ目', day: 2), Seed('三つ目', day: 3)];

    /// 並んだ丸を、送り終わるのを待たずに続けて押す。
    Future<void> tick(WidgetTester t, List<int> indexes) async {
      for (final i in indexes) {
        await t.tap(at('resolve-${seedTag(seeds, i)}'));
        await passTime(t, const Duration(milliseconds: 100));
      }
    }

    testWidgets('先に断られた理由を、次に送れた案内と一緒に、行の名前を付けて伝える', (t) async {
      final (c, access) = await startNext(t, seeds);
      access.delay = const Duration(milliseconds: 400);
      await tick(t, [0, 1]);
      // 1件目は、送る前の読み直しで、ほかの端末で片付いていたと分かる。
      access.files = withResolved(access.files, seedKey(seeds, 0));
      await passTime(t, const Duration(seconds: 3));
      access.delay = Duration.zero;
      await t.pumpAndSettle();
      expect(access.requests, hasLength(1));
      expect(noticeText(t), '「一つ目」は送れませんでした（$_changed）。「二つ目」を完了にしました。');
      // 「取り消す」は、送れたほうに効く。
      await t.tap(find.widgetWithText(SnackBarAction, '取り消す'));
      await t.pumpAndSettle();
      expect(access.requests, isEmpty);
      expect(c.pending, isEmpty);
    });

    testWidgets('同じ理由で続けて断られた分は、件数にまとめる', (t) async {
      final (_, access) = await startNext(t, seeds);
      access.delay = const Duration(milliseconds: 400);
      await tick(t, [0, 1, 2]);
      for (final i in [0, 1]) {
        access.files = withResolved(access.files, seedKey(seeds, i));
      }
      await passTime(t, const Duration(seconds: 4));
      access.delay = Duration.zero;
      await t.pumpAndSettle();
      expect(access.requests, hasLength(1));
      expect(noticeText(t), '2件は送れませんでした（$_changed）。「三つ目」を完了にしました。');
    });

    testWidgets('最後の1件だけを送れなかったら、その理由だけをすぐに伝える', (t) async {
      final (_, access) = await startNext(t, seeds);
      access.delay = const Duration(milliseconds: 400);
      await tick(t, [0, 1]);
      access.files = withResolved(access.files, seedKey(seeds, 1));
      await passTime(t, const Duration(seconds: 3));
      access.delay = Duration.zero;
      await t.pumpAndSettle();
      expect(access.requests, hasLength(1));
      expect(noticeText(t), _changed);
    });
  });
}

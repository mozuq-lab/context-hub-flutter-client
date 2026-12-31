import 'dart:async';
import 'dart:io';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/core/review_candidates.dart';
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:context_hub_client/ui/undo.dart' show unsavedNotice;
import 'package:context_hub_client/ui/write_parts.dart' show WriteNote;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'blocks_day_close_withdraw_test.dart' show withResolved;
import 'confirm_answers_test.dart' show said;
import 'confirm_page_test.dart';
import 'confirm_vault.dart';
import 'insights_test.dart' show insightsFiles, turnTo;
import 'item_questions_test.dart' show withQuestion;
import 'nav_helpers.dart';
import 'next_access.dart';
import 'next_vault.dart';
import 'periods_test.dart' show withPeriods;
import 'policy_test.dart' show scopedFiles;
import 'policy_views_test.dart' show folded;
import 'project_current_test.dart' show withCurrent;
import 'unassigned_proposals_test.dart' show inboxFiles, leadOf, sample;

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

/// Vaultを読むのを、[gate]が開くまで待たせる（結果が届く時を、画面の動きに合わせる）。
class _GatedAccess extends SeedAccess {
  _GatedAccess(super.files);
  Completer<void>? gate;

  @override
  Future<VaultSnapshot> readSnapshot(VaultLocation location) async {
    await gate?.future;
    return super.readSnapshot(location);
  }
}

void main() {
  test('操作の結果を、画面が残っているときだけ知らせる書き方をしない', () {
    // 保存を待つ間に画面を移ると、結果が黙って消える。画面の中では`told`、ほかでは[NoticeTarget]で知らせる。
    // （アプリの土台と、その文脈を持つ`root`は、いつも残っている）
    const tell = r'(?:requestNotice|bulkNotice|notice)\(',
        shown = r'(?<!root\.)\bmounted\b';
    final only = [
      RegExp('if \\([^;{]*$shown[^;{]*\\)\\s*$tell'),
      // 中かっこの中。知らせる前に、ほかの文があっても見つける（整えた書き方では、閉じるかっこの字下げが`if`とそろう）。
      RegExp(
        '^( *)if \\([^\\n]*$shown[^\\n]*\\) \\{\\n'
        '(?:(?!\\1\\}).*\\n)*?\\1 .*\\b$tell',
        multiLine: true,
      ),
      RegExp('\\);\\s*if \\(!(?:context\\.)?mounted\\) return[^;]*;\\s*$tell'),
    ];
    expect([
      for (final f in Directory('lib/ui').listSync(recursive: true))
        if (f is File &&
            f.path.endsWith('.dart') &&
            !f.path.endsWith('/ui/app.dart'))
          if (f.readAsStringSync() case final text
              when only.any((p) => p.hasMatch(text)))
            f.path,
    ], isEmpty);
  });

  group('保存している間に設定を開いても、送れたかどうかを、移った先の画面で伝える', () {
    final routine = [
      Seed(
        '毎週の片付け',
        marks: dueMark(hubToday(), repeat: {'unit': 'week', 'every': 1}),
      ),
    ];
    for (final (name, skips, told) in [
      ('完了', false, '「毎週の片付け」の今回を完了にしました。次は'),
      ('見送り', true, '「毎週の片付け」の今回を見送りました。次は'),
    ]) {
      testWidgets('繰り返しの、今回の$name', (t) async {
        final (c, access) = await startNext(t, routine);
        final tag = seedTag(routine, 0);
        if (skips) {
          await openNextRow(t, tag);
          await press(t, at('item-more-$tag'));
        }
        final notices = await _sendAndLeave(
          t,
          c,
          access,
          skips ? 'round-skip-$tag' : 'round-done-$tag',
          fails: false,
        );
        expect(access.requests, hasLength(1));
        expect(notices.where((n) => n.startsWith(told)), hasLength(1));
      });
    }

    testWidgets('気づきへの反応を、保存できたか確かめられないとき', (t) async {
      final access = SeedAccess(insightsFiles()),
          c = await sample(t, access, access.files),
          item = c.repository!.insights!.items.firstWhere(
            (i) => i.reaction == null,
          );
      await turnTo(t, item.key);
      access.full = true;
      final notices = await _sendAndLeave(
        t,
        c,
        access,
        'insight-useful-${item.key}',
        fails: false,
      );
      expect(notices, contains(unsavedNotice));
    });

    testWidgets('まとめて選んで送った分を、保存できたか確かめられないとき（同じことを2回は言わない）', (t) async {
      final (c, access) = await startConfirm(t);
      await press(t, at('confirm-group-candidate'));
      await settleRows(t);
      await press(t, at('candidate-pick-start'));
      await settleRows(t);
      await press(t, at('candidate-pick-all'));
      access.full = true;
      final notices =
          await _sendAndLeave(
              t,
              c,
              access,
              'candidate-drop-picked',
              fails: false,
            )
            ..remove('');
      expect(notices, hasLength(1));
      expect('反映待ち'.allMatches(notices.single), hasLength(1));
    });
  });

  group('保存している間に設定を開いても、送れなかった理由を、移った先の画面で伝える', () {
    /// プロジェクトの画面で書くもの。書いて、送るボタンの鍵を返す。
    final writes = <String, Future<String> Function(WidgetTester t)>{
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

    testWidgets('次の一手は、書いた面を閉じずに、理由をその中で伝える', (t) async {
      final (c, access) = await startNext(t, const [Seed('一つ目')]);
      await openDirect(t, 'project:$_project');
      await press(t, at('project-add-action'));
      await t.enterText(at('action-text'), '見取り図を描く');
      await t.pumpAndSettle();
      final notices = await _sendAndLeave(t, c, access, 'action-submit');
      expect(access.requests, isEmpty);
      expect(notices.where((n) => n.contains(_why)), isEmpty);
      expect(
        t.widget<WriteNote>(at('action-failure')).text,
        startsWith('足せませんでした。$_why'),
      );
      // 書いた文はそのまま残り、直ったらもう一度押せる。
      expect(
        t.widget<TextField>(at('action-text')).controller!.text,
        '見取り図を描く',
      );
      access
        ..broken = false
        ..delay = Duration.zero;
      await c.reload();
      await t.pumpAndSettle();
      await t.tap(at('action-submit'));
      await settleRows(t);
      expect(access.requests, hasLength(1));
      expect(at('action-text'), findsNothing);
      expect(noticeText(t), startsWith('次の一手に足しました。'));
    });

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
        find.text('送れなかった内容を戻しました。今の現在地: 原稿は半分まで / 会場の返事を待っている'),
        findsOneWidget,
      );
    });
  });

  group('候補の詳細で、送っている間に「戻る」を押しても、送れたかどうかを、戻った先の画面で伝える', () {
    // 詳細を開く候補の選び方（nullなら、いま有効な方針）と、確かめる画面までの操作、送るボタン、送れたときの文。
    final asks =
        <
          String,
          (Map<String, String> Function(), String?, String?, String, String)
        >{
          '方針にする': (
            scopedFiles,
            'CAN-01MATSH3KAYY2YJHMTFKRT5GKC',
            null,
            'review-approve',
            'を、方針にしました。',
          ),
          '外す': (
            scopedFiles,
            'CAN-01MATSH3KAYY2YJHMTFKRT5GKC',
            null,
            'review-reject',
            'を、候補から外しました。',
          ),
          'プロジェクトにする': (
            inboxFiles,
            leadOf(HubRepository(VaultSnapshot(inboxFiles())).review).id,
            null,
            'review-approve',
            'を、プロジェクトにします。',
          ),
          '使うのをやめる': (
            scopedFiles,
            null,
            'review-retire',
            'confirm-action',
            'を使うのをやめます。',
          ),
          'まだ有効': (scopedFiles, null, null, 'policy-keep', '「まだ有効」と記録します。'),
          'まとめた候補を分ける': (
            () => folded().$1,
            folded().$2,
            null,
            'review-unfold-${folded().$3}',
            'を分けます。',
          ),
        };
    for (final MapEntry(key: name, value: (files, id, ask, send, told))
        in asks.entries) {
      for (final (how, prepare, expected) in [
        ('送れた', (SeedAccess a) {}, told),
        ('確かめられない', (SeedAccess a) => a.full = true, unsavedNotice),
        ('送れなかった', (SeedAccess a) => a.broken = true, _why),
      ]) {
        testWidgets('$name・$how', (t) async {
          final access = SeedAccess(files()),
              c = await sample(t, access, access.files);
          await openDirect(t, 'candidates');
          final item = id ?? c.review!.history.firstWhere((i) => i.keepable).id;
          await tapShown(t, at('review-$item'));
          if (ask != null) await tapShown(t, at(ask));
          await t.ensureVisible(at(send));
          await t.pumpAndSettle();
          prepare(access);
          access.delay = const Duration(milliseconds: 600);
          await t.tap(at(send));
          await passTime(t, const Duration(milliseconds: 200));
          await goBack(t);
          final notices = <String>{};
          for (var i = 0; i < 12; i++) {
            await passTime(t, const Duration(milliseconds: 500));
            notices.add(noticeText(t) ?? '');
          }
          access.delay = Duration.zero;
          await t.pumpAndSettle();
          expect(topTitle(t), '候補の一覧');
          expect(
            notices.where((n) => n.contains(expected)),
            hasLength(1),
            reason: '$notices',
          );
          expect(c.saving, isFalse);
        });
      }
    }
  });

  group('候補の詳細で、結果が届くときに、画面が動いている途中でも、案内は1回だけ出す', () {
    for (final (how, prepare, expected) in [
      ('送れた', (SeedAccess a) {}, '「新しい採用候補」を、候補から外しました。'),
      ('確かめられない', (SeedAccess a) => a.full = true, unsavedNotice),
      ('送れなかった', (SeedAccess a) => a.broken = true, _why),
    ]) {
      for (final (where, leave) in [
        ('「戻る」で閉じる動きの間', (WidgetTester t) => goBack(t)),
        (
          '上に、もとの記録を開いている間',
          (WidgetTester t) => t.tap(at('review-source').first),
        ),
      ]) {
        testWidgets('$where・$how', (t) async {
          final access = _GatedAccess(scopedFiles()),
              c = await sample(t, access, access.files);
          await openDirect(t, 'candidates');
          await tapShown(t, at('review-CAN-01MATSH3KAYY2YJHMTFKRT5GKC'));
          await t.ensureVisible(at('review-reject'));
          await t.pumpAndSettle();
          prepare(access);
          final gate = access.gate = Completer();
          await t.tap(at('review-reject'));
          await passTime(t, const Duration(milliseconds: 500));
          await t.ensureVisible(at('review-source').first);
          await t.pump();
          await leave(t);
          await t.pump();
          await t.pump(const Duration(milliseconds: 50));
          // 「戻る」で閉じていても、まだ動いている途中なので、画面は残っている。
          expect(
            find.byKey(const Key('review-reject'), skipOffstage: false),
            findsOneWidget,
          );
          gate.complete();
          final notices = <String>{};
          for (var i = 0; i < 8; i++) {
            await passTime(t, const Duration(milliseconds: 100));
            notices.add(noticeText(t) ?? '');
          }
          await t.pumpAndSettle();
          expect(notices.where((n) => n.startsWith(expected)), hasLength(1));
          expect(c.saving, isFalse);
        });
      }
    }

    testWidgets('読み込みが終わるのを待つ間に「戻る」を押したら、確かめる画面を一覧の上に出さない', (t) async {
      final access = _GatedAccess(scopedFiles()),
          c = await sample(t, access, access.files);
      await openDirect(t, 'candidates');
      final item = c.review!.history.firstWhere((i) => i.retirable);
      await tapShown(t, at('review-${item.id}'));
      await t.ensureVisible(at('review-retire'));
      await t.pumpAndSettle();
      final gate = access.gate = Completer();
      unawaited(c.reload());
      await t.pump();
      await t.tap(at('review-retire'));
      await passTime(t, const Duration(milliseconds: 200));
      expect(at('confirm-action'), findsNothing);
      await goBack(t);
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      gate.complete();
      await t.pumpAndSettle();
      expect(topTitle(t), '候補の一覧');
      expect(at('confirm-action'), findsNothing);
      expect(access.requests, isEmpty);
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

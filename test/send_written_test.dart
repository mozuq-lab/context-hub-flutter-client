import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/concerns.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/ui/notice_box.dart';
import 'package:context_hub_client/ui/send_written.dart';
import 'package:context_hub_client/ui/undo.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'concerns_looking_back_test.dart' show cn1, cn3, withConcerns;
import 'confirm_page_test.dart' show at, startConfirm, tagOf;
import 'confirm_vault.dart';
import 'goals_firmness_test.dart' show gl1, gl2, goalJson, withGoals;
import 'nav_helpers.dart';
import 'next_access.dart';
import 'next_vault.dart' show seedKey;

import 'package:context_hub_client/ui/parts.dart' show HubAlertDialog;

/// 書く欄のある小さな画面で、書いた文を、送り終えるか「やめる」を押すまで残すこと（`sendWritten`）を確かめる。
/// 保存している間に元の画面を離れたときは、`left_while_sending_test.dart`が確かめる。

const _project = 'project:$confirmProject', _full = '端末の空きがありません。';

/// 書く画面。開く操作と、書く欄の鍵・文、送るボタンの鍵、依頼の種類。
typedef _Form = ({
  Future<void> Function(WidgetTester t, HubController c) open,
  Map<String, String> words,
  String submit,
  String operation,
});

final _tag = {for (final s in ConfirmSeed.values) s: tagOf(s)};

bool _shown(String key) => at(key).evaluate().isNotEmpty;

/// 項目[seed]の「ほか」にある操作[key]を押す。
Future<void> _more(
  WidgetTester t,
  HubController c,
  ConfirmSeed seed,
  String key,
) async {
  final item = c.repository!.projects[confirmProject]!.nowItems.firstWhere(
    (i) => i.key == seedKey(confirmSeeds(), seed.index),
  );
  await openItemPane(t, confirmProject, item);
  await openItemMore(t, _tag[seed]!);
  await tapShown(t, at('$key-${_tag[seed]}'));
}

Future<void> _record(WidgetTester t, String key) async {
  await openPage(t, 'recent');
  await openRecordRow(t, ConfirmSeed.doneMemo.text);
  await pressRecordMore(t, key);
}

final _forms = <String, _Form>{
  '現在地': (
    open: (t, c) async {
      await openDirect(t, _project);
      await press(t, at('project-current-edit'));
    },
    words: {'project-current-text': '下書きは半分まで'},
    submit: 'project-current-submit',
    operation: 'project-current',
  ),
  '懸念': (
    open: (t, c) async {
      await openDirect(t, _project);
      await press(t, at('project-concerns-edit'));
      if (_shown('concerns-dialog') && !_shown('concern-text-2')) {
        await press(t, at('concern-add'));
      }
    },
    words: {'concern-text-2': '雨で会場が使えない', 'concern-prep-2': '屋内の部屋も押さえる'},
    submit: 'concerns-submit',
    operation: 'project-concerns',
  ),
  '目標': (
    open: (t, c) async {
      await openDirect(t, _project);
      await openProjectMore(t);
      await tapShown(t, at('project-goal-add'));
    },
    words: {'goal-title': '冊子を配り終える', 'goal-done-when': '残りが10部を切る'},
    submit: 'goal-save',
    operation: 'goals',
  ),
  '選択肢': (
    open: (t, c) => _more(t, c, ConfirmSeed.undecided, 'options'),
    words: {
      'option-label-0': '白い紙',
      'option-pros-0': '安い',
      'option-label-1': 'クリーム色の紙',
    },
    submit: 'options-submit',
    operation: 'item-options',
  ),
  '抜き書き': (
    open: (t, c) => _record(t, 'excerpt-add'),
    words: {
      'excerpt-quote': ConfirmSeed.doneMemo.text,
      'excerpt-note': '会場を決める手がかり',
    },
    submit: 'excerpt-submit',
    operation: 'record-excerpt',
  ),
  'また読む日': (
    open: (t, c) => _record(t, 'revisit-set'),
    words: {'revisit-note': '金額を見直す'},
    submit: 'revisit-submit',
    operation: 'record-revisit',
  ),
  '答え合わせ': (
    open: (t, c) async {
      await openPage(t, 'review');
      await settleRows(t);
      await press(t, at('confirm-group-check'));
      await settleRows(t);
      await tapShown(t, at('check-words-$confirmDecision'));
      if (_shown('decision-check-dialog')) {
        await tapShown(t, at('decision-check-outcome-good'));
      }
    },
    words: {'decision-check-note': '人の流れが見えた'},
    submit: 'decision-check-submit',
    operation: 'item-decision-check',
  ),
  'AIからの質問への答え': (
    open: (t, c) => _more(t, c, ConfirmSeed.asked, 'answer'),
    words: {'question-answer': '会場の案内を先に書く'},
    submit: 'question-submit',
    operation: 'item-answer',
  ),
  '月のひとこと': (
    open: (t, c) async {
      await openDirect(t, 'days');
      await press(t, at('period-note-edit'));
    },
    words: {'period-note-input': '冊子の形が決まった'},
    submit: 'period-note-submit',
    operation: 'period-note',
  ),
};

String _typed(WidgetTester t, String key) =>
    t.widget<TextField>(at(key)).controller!.text;

Map<String, String> _written(WidgetTester t, _Form form) => {
  for (final key in form.words.keys) key: _typed(t, key),
};

Future<void> _write(WidgetTester t, _Form form) async {
  for (final MapEntry(:key, :value) in form.words.entries) {
    await t.ensureVisible(at(key));
    await t.enterText(at(key), value);
  }
  await t.pumpAndSettle();
}

Future<void> _send(WidgetTester t, _Form form) async {
  await tapShown(t, at(form.submit));
  await settleRows(t);
}

/// 本文の先頭に出ている知らせ。
NoticeBox? _note(WidgetTester t) =>
    _shown('form-note') ? t.widget<NoticeBox>(at('form-note')) : null;

void main() {
  for (final MapEntry(key: name, value: form) in _forms.entries) {
    group(name, () {
      testWidgets('送れなければ、訳を添えて同じ内容で開き直し、そのまま送れる。取り消すと、次に開いたときに戻る', (t) async {
        final (c, access) = await startConfirm(t);
        await form.open(t, c);
        expect(_note(t), isNull);
        await _write(t, form);
        access.noJournal = true;
        await _send(t, form);
        expect(access.requests, isEmpty);
        expect(_note(t)?.text, startsWith(_full));
        expect(_note(t)?.error, isTrue);
        expect(_written(t, form), form.words);
        // 同じ訳を、下の案内で重ねて言わない。
        expect(noticeText(t), isNull);

        access.noJournal = false;
        await _send(t, form);
        expect(at(form.submit), findsNothing);
        expect(access.sent.single.meta['operation'], form.operation);

        // 案内の「取り消す」で取り消すと、書いた文は、次に開いたときに戻る。
        await t.tap(
          find.descendant(
            of: find.byType(SnackBar),
            matching: find.text('取り消す'),
          ),
        );
        await settleRows(t);
        expect(access.requests, isEmpty);
        expect(noticeText(t), undoneNotice(wordsKept));
        await openPage(t, 'home');
        await form.open(t, c);
        expect(_note(t)?.text, '取り消した内容を戻しました。');
        expect(_note(t)?.error, isFalse);
        expect(_written(t, form), form.words);
        // もう一度送れる。
        await _send(t, form);
        expect(access.sent.single.meta['operation'], form.operation);
        expect(c.unconfirmed, isEmpty);
      });

      testWidgets('×と「戻る」では、書いたことを消してよいかを聞く。「やめる」は、そのまま閉じる', (t) async {
        final (c, access) = await startConfirm(t);
        await form.open(t, c);
        // 書いていなければ、聞かずに閉じる。
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
        expect(at(form.submit), findsNothing);
        expect(at('write-lose'), findsNothing);

        await openPage(t, 'home');
        await form.open(t, c);
        await _write(t, form);
        for (final leave in [
          () => t.tap(at('dialog-close')),
          () => t.binding.handlePopRoute(),
        ]) {
          await leave();
          await t.pumpAndSettle();
          expect(at('write-lose'), findsOneWidget);
          await t.tap(
            find.descendant(
              of: find.byType(HubAlertDialog).last,
              matching: find.text('続きを書く'),
            ),
          );
          await t.pumpAndSettle();
          expect(_written(t, form), form.words);
        }
        await t.tap(at('dialog-close'));
        await t.pumpAndSettle();
        await t.tap(at('write-lose'));
        await t.pumpAndSettle();
        expect(at(form.submit), findsNothing);

        // 消して閉じた文も、「やめる」で閉じた文も、次には出さない。
        for (var i = 0; i < 2; i++) {
          await openPage(t, 'home');
          await form.open(t, c);
          expect(_note(t), isNull);
          expect(_written(t, form).values, everyElement(isEmpty));
          await _write(t, form);
          await tapShown(t, find.text('やめる'));
          expect(at('write-lose'), findsNothing);
          expect(at(form.submit), findsNothing);
        }
        expect(access.requests, isEmpty);
      });

      testWidgets('保存できたか確かめられないときは、確かめ終わるまで書く画面を開かず、残した文は、なかったと分かったら戻す', (
        t,
      ) async {
        final (c, access) = await startConfirm(t);
        await form.open(t, c);
        await _write(t, form);
        access.full = true;
        await _send(t, form);
        expect(at(form.submit), findsNothing);
        expect(noticeText(t), unsavedNotice);
        expect(c.unconfirmed, hasLength(1));
        // 確かめるまでは、書いても送れないので、開く前に伝える。
        access.full = false;
        await openPage(t, 'home');
        ScaffoldMessenger.of(t.element(at('nav-home'))).clearSnackBars();
        await t.pumpAndSettle();
        await form.open(t, c);
        expect(at(form.submit), findsNothing);
        expect(noticeText(t), uncertainFirst);

        // 「反映待ち」で、なかった依頼を捨てる。
        final lost = c.unconfirmed.single;
        await c.discardPending(lost.operationId);
        await t.pumpAndSettle();
        await openPage(t, 'home');
        await form.open(t, c);
        expect(_note(t)?.text, '送れなかった内容を戻しました。');
        expect(_written(t, form), form.words);
        await _send(t, form);
        expect(access.sent.single.meta['operation'], form.operation);
      });

      testWidgets('実は保存できていたと分かったら、残した文は出さない', (t) async {
        final (c, access) = await startConfirm(t);
        await form.open(t, c);
        await _write(t, form);
        access.unsure = true;
        await _send(t, form);
        expect(at(form.submit), findsNothing);
        expect(noticeText(t), unsavedNotice);
        access.unsure = false;
        final sent = c.unconfirmed.single;
        await c.confirm(sent.operationId);
        await t.pumpAndSettle();
        expect(c.unconfirmed, isEmpty);
        expect(access.requests, hasLength(1));
        // 反映待ちの間は書く画面を開けないので、消えたことにしてから開く。
        access.requests.clear();
        await c.reload();
        await openPage(t, 'home');
        await form.open(t, c);
        expect(_note(t), isNull);
        expect(_written(t, form).values, everyElement(isEmpty));
      });
    });
  }

  group('書いている間に、ほかの端末で変わっていたら', () {
    Map<String, Object?> concern(String id, String text) => {
      'id': id,
      'text': text,
      'weight': 'low',
      'since': '2026-11-01',
    };

    testWidgets('懸念は、いまの並びに合わせて開き直し、書いた文はそのまま送れる', (t) async {
      final (c, access) = await startConfirm(t);
      final form = _forms['懸念']!;
      await form.open(t, c);
      await _write(t, form);
      // 1件目は書き直され、2件目は閉じられ、新しい1件が足された。
      access.files = withConcerns(access.files, [
        concern(cn1, '印刷所の締切が早まる'),
        concern(cn3, '予備の紙が足りない'),
      ], n: 2);
      await _send(t, form);
      expect(access.requests, isEmpty);
      expect(_note(t)?.text, startsWith('懸念が別の端末などで変わっています。'));
      expect(
        [for (var i = 0; i < 3; i++) _typed(t, 'concern-text-$i')],
        ['印刷所の締切が早まる', '雨で会場が使えない', '予備の紙が足りない'],
      );
      expect(at('concern-text-3'), findsNothing);
      await _send(t, form);
      expect(
        [
          for (final x in access.sent.single.meta['concerns'] as List)
            ((x as Map)['id'], x['text']),
        ],
        [(cn1, '印刷所の締切が早まる'), (null, '雨で会場が使えない'), (cn3, '予備の紙が足りない')],
      );
    });

    testWidgets('書き直していた目標がなくなっていたら、新しい目標として置き直せる', (t) async {
      final (c, access) = await startConfirm(
        t,
        files: withGoals(confirmVault(), [goalJson(gl1, '冊子を作り終える')]),
      );
      await openPage(t, 'projects');
      await tapShown(t, find.textContaining('冊子を作り終える').first);
      await tapShown(t, at('goal-edit-$gl1'));
      await t.enterText(at('goal-title'), '冊子を配り終える');
      await t.pumpAndSettle();
      access.files = withGoals(access.files, [goalJson(gl2, '庭を片付ける')], n: 2);
      await _send(t, _forms['目標']!);
      expect(access.requests, isEmpty);
      expect(_note(t)?.text, startsWith('目標が別の端末などで変わっています。'));
      expect(_typed(t, 'goal-title'), '冊子を配り終える');
      await _send(t, _forms['目標']!);
      expect(
        [
          for (final g in access.sent.single.meta['goals'] as List)
            ((g as Map)['id'], g['title']),
        ],
        [(gl2, '庭を片付ける'), (null, '冊子を配り終える')],
      );
    });

    test('懸念の並びの合わせ方', () {
      Concern at(String? id, String text, {String? sign}) =>
          Concern(id: id, text: text, weight: 'low', sign: sign);
      List<(String?, String)> merged(
        List<Concern> seen,
        List<Concern> next,
        List<Concern> now,
      ) => [for (final c in rebaseConcerns(seen, next, now)) (c.id, c.text)];
      final a = at('A', '締切'), b = at('B', '体調'), c = at('C', '雨');
      // 変わっていなければ、書いたとおり。
      expect(merged([a, b], [at('A', '締切が早い'), b, at(null, '紙')], [a, b]), [
        ('A', '締切が早い'),
        ('B', '体調'),
        (null, '紙'),
      ]);
      // 外した懸念は、ほかの端末で書き直されていても外したまま。書き直した懸念が閉じられていたら、新しい懸念にする。
      expect(merged([a, b], [at('B', '体調を崩す')], [at('A', '別の締切'), c]), [
        (null, '体調を崩す'),
        ('C', '雨'),
      ]);
      // 手を付けていない懸念は、いまの内容に替わり、閉じられていたら残さない。
      expect(merged([a, b], [a, b], [at('A', '締切', sign: '第3章')]), [
        ('A', '締切'),
      ]);
      expect(
        rebaseConcerns([a], [a], [at('A', '締切', sign: '第3章')]).single.sign,
        '第3章',
      );
    });
  });

  testWidgets('日付だけなら、聞かずに閉じ、送れなくても訳だけを伝える', (t) async {
    final (c, access) = await startConfirm(t);
    final form = _forms['また読む日']!;
    await form.open(t, c);
    await t.enterText(at('revisit-on'), addScheduleDays(hubToday(), 10));
    await t.pumpAndSettle();
    await t.tap(at('dialog-close'));
    await t.pumpAndSettle();
    expect(at(form.submit), findsNothing);
    await form.open(t, c);
    access.noJournal = true;
    await _send(t, form);
    expect(at(form.submit), findsNothing);
    expect(noticeText(t), startsWith(_full));
    access.noJournal = false;
    await form.open(t, c);
    expect(_note(t), isNull);
  });

  testWidgets('秘密情報らしい文は送る前に確かめ、「戻って直す」と、書いたまま開き直す', (t) async {
    final (c, access) = await startConfirm(t);
    final form = _forms['また読む日']!;
    const secret = '合鍵は sk-ant-api03-abcdefghijklmnopqrstuvwxyz0123';
    await form.open(t, c);
    await t.enterText(at('revisit-note'), secret);
    await t.pumpAndSettle();
    await tapShown(t, at(form.submit));
    expect(at('secret-warning'), findsOneWidget);
    await t.tap(find.text('戻って直す'));
    await t.pumpAndSettle();
    expect(access.requests, isEmpty);
    expect(_note(t), isNull);
    expect(_typed(t, 'revisit-note'), secret);
    // 変えていなくても、×で閉じるときは聞く。
    await t.tap(at('dialog-close'));
    await t.pumpAndSettle();
    expect(at('write-lose'), findsOneWidget);
    await t.tap(find.text('続きを書く').last);
    await t.pumpAndSettle();
    await tapShown(t, at(form.submit));
    await t.tap(at('secret-redact'));
    await settleRows(t);
    expect(access.sent.single.meta['note'], '合鍵は [伏せ字:APIキー]');
  });

  testWidgets('「反映待ち」で捨てる前に、書いた文が残っていることを伝える', (t) async {
    final (c, access) = await startConfirm(t);
    final form = _forms['目標']!;
    await form.open(t, c);
    await _write(t, form);
    access.full = true;
    await _send(t, form);
    access.full = false;
    final lost = c.unconfirmed.single;
    await openIntake(t);
    await tapShown(t, at('pending-${lost.requestId}'));
    await tapShown(t, at('pending-discard-${lost.requestId}'));
    expect(
      find.textContaining('書いた文は残っています。同じところをもう一度開くと、続きから書けます。'),
      findsOneWidget,
    );
    await t.tap(at('confirm-action'));
    await settleRows(t);
    expect(c.unconfirmed, isEmpty);
    await form.open(t, c);
    expect(_written(t, form), form.words);
  });
}

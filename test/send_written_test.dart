import 'dart:async';
import 'dart:convert';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/concerns.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/rebase.dart';
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:context_hub_client/ui/notice_box.dart';
import 'package:context_hub_client/ui/send_written.dart';
import 'package:context_hub_client/ui/undo.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';

import 'agenda_test.dart' show withPerson;
import 'concerns_looking_back_test.dart' show cn1, cn3, withConcerns;
import 'confirm_page_test.dart' show at, startConfirm, tagOf;
import 'confirm_vault.dart';
import 'excerpts_metrics_test.dart' show mt1, withMetrics;
import 'goals_firmness_test.dart' show gl1, gl2, goalJson, withGoals;
import 'milestones_revisits_test.dart' show ulidId, withMilestones;
import 'nav_helpers.dart';
import 'next_access.dart';
import 'next_vault.dart' show seedKey;
import 'people_test.dart' show personFiles;
import 'shelf_page_test.dart' show withShelf;

import 'package:context_hub_client/ui/parts.dart' show HubAlertDialog;

/// 書く欄のある小さな画面で、書いた文を、送り終えるか「やめる」を押すまで残すこと（`sendWritten`）を確かめる。
/// 保存している間に元の画面を離れたときは、`left_while_sending_test.dart`が確かめる。

const _project = 'project:$confirmProject',
    _full = '端末の空きがありません。',
    _unreadable = 'Vaultを読めません。';

/// 書く画面。開く操作と、書く欄の鍵・文、送るボタンの鍵、依頼の種類。
class _Form {
  const _Form({
    required this.open,
    required this.words,
    required this.submit,
    required this.operation,
    this.files,
    this.write,
    this.cancel = 'やめる',
  });
  final Future<void> Function(WidgetTester t, HubController c) open;
  final Map<String, String> words;
  final String submit, operation;

  /// 開くのに要る記録を、見本に足したもの。
  final Map<String, String> Function(Map<String, String> files)? files;

  /// 欄に直に書けないとき（別の画面で書いて並べるものなど）の書き方。
  final Future<void> Function(WidgetTester t)? write;

  /// 書いたことを捨てて閉じるボタン。
  final String cancel;

  Future<(HubController, SeedAccess)> start(WidgetTester t) =>
      startConfirm(t, files: files?.call(confirmVault()));
}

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
  '現在地': _Form(
    open: (t, c) async {
      await openDirect(t, _project);
      await press(t, at('project-current-edit'));
    },
    words: {'project-current-text': '下書きは半分まで'},
    submit: 'project-current-submit',
    operation: 'project-current',
  ),
  '懸念': _Form(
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
  '目標': _Form(
    open: (t, c) async {
      await openDirect(t, _project);
      await openProjectMore(t);
      await tapShown(t, at('project-goal-add'));
    },
    words: {'goal-title': '冊子を配り終える', 'goal-done-when': '残りが10部を切る'},
    submit: 'goal-save',
    operation: 'goals',
  ),
  '選択肢': _Form(
    open: (t, c) => _more(t, c, ConfirmSeed.undecided, 'options'),
    words: {
      'option-label-0': '白い紙',
      'option-pros-0': '安い',
      'option-label-1': 'クリーム色の紙',
    },
    submit: 'options-submit',
    operation: 'item-options',
  ),
  '返事待ち': _Form(
    open: (t, c) => _more(t, c, ConfirmSeed.settled, 'wait'),
    words: {'wait-who': '印刷所の佐藤さん'},
    submit: 'wait-submit',
    operation: 'item-wait',
  ),
  '頼まれたこと': _Form(
    open: (t, c) => _more(t, c, ConfirmSeed.settled, 'promise'),
    words: {'promise-who': '町内会の田中さん'},
    submit: 'promise-submit',
    operation: 'item-promise',
  ),
  '抜き書き': _Form(
    open: (t, c) => _record(t, 'excerpt-add'),
    words: {
      'excerpt-quote': ConfirmSeed.doneMemo.text,
      'excerpt-note': '会場を決める手がかり',
    },
    submit: 'excerpt-submit',
    operation: 'record-excerpt',
  ),
  '資料の名前': _Form(
    files: (files) => withShelf(files, const []),
    open: (t, c) => _record(t, 'reference-add'),
    words: {'reference-title-field': '会場の相談のまとめ'},
    submit: 'reference-title-save',
    operation: 'reference-mark',
  ),
  'また読む日': _Form(
    open: (t, c) => _record(t, 'revisit-set'),
    words: {'revisit-note': '金額を見直す'},
    submit: 'revisit-submit',
    operation: 'record-revisit',
  ),
  '答え合わせ': _Form(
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
  'AIからの質問への答え': _Form(
    open: (t, c) => _more(t, c, ConfirmSeed.asked, 'answer'),
    words: {'question-answer': '会場の案内を先に書く'},
    submit: 'question-submit',
    operation: 'item-answer',
  ),
  '月のひとこと': _Form(
    open: (t, c) async {
      await openDirect(t, 'days');
      await press(t, at('period-note-edit'));
    },
    words: {'period-note-input': '冊子の形が決まった'},
    submit: 'period-note-submit',
    operation: 'period-note',
  ),
  '進み具合': _Form(
    files: (files) => withConfirmItem(files, ConfirmSeed.settled, {
      'progress': {
        'id': 'PROG-${'1' * 26}',
        'since': '2026-12-01',
        'updated': '2026-12-01',
      },
    }),
    open: (t, c) => _more(t, c, ConfirmSeed.settled, 'progress-note'),
    words: {'progress-note': '2社に頼んだ。残りは1社'},
    submit: 'progress-submit',
    operation: 'item-progress',
  ),
  'AIに任せる': _Form(
    open: (t, c) => _more(t, c, ConfirmSeed.settled, 'delegate'),
    words: {'delegation-to': 'codex', 'delegation-note': '3社を比べて表にする'},
    submit: 'delegation-submit',
    operation: 'item-delegation',
  ),
  '手順': _Form(
    open: (t, c) => _more(t, c, ConfirmSeed.settled, 'steps'),
    words: {'steps-input': '項目を書き出す\n3社に送る'},
    submit: 'steps-submit',
    operation: 'item-steps',
  ),
  '資料': _Form(
    open: (t, c) => _more(t, c, ConfirmSeed.settled, 'references'),
    words: {'item-reference-selected-0': '会場の地図'},
    write: (t) async {
      await t.enterText(at('item-reference-url'), 'https://example.com/map');
      await t.enterText(at('item-reference-url-title'), '会場の地図');
      await tapShown(t, at('item-reference-url-add'));
    },
    submit: 'item-references-submit',
    operation: 'item-references',
  ),
  '外す理由': _Form(
    open: (t, c) => _more(t, c, ConfirmSeed.undecided, 'exclude'),
    words: {'exclude-note': '去年と同じ紙でよい'},
    submit: 'exclude-submit',
    operation: 'item-resolution',
    cancel: '戻る',
  ),
  'プロジェクトの定義': _Form(
    open: (t, c) => _about(t, 'definition'),
    words: {
      'definition-outcome': '冊子を配り終える',
      'definition-not-doing': '電子版は作らない',
    },
    submit: 'definition-submit',
    operation: 'project-definition',
  ),
  '節目': _Form(
    open: (t, c) => _about(t, 'milestones-edit'),
    words: {'milestone-row-0': '1. 下書きを読み合わせる'},
    write: (t) async {
      await tapShown(t, at('milestone-add'));
      await t.enterText(at('milestone-title'), '下書きを読み合わせる');
      await t.pump();
      await tapShown(t, at('milestone-fields-submit'));
    },
    submit: 'milestones-submit',
    operation: 'project-milestones',
  ),
  '数字': _Form(
    open: (t, c) async {
      await _about(t, 'metrics-edit');
      if (_shown('metrics-dialog') && !_shown('metric-name-0')) {
        await press(t, at('metric-add'));
      }
    },
    words: {'metric-name-0': '刷った部数', 'metric-unit-0': '部'},
    submit: 'metrics-submit',
    operation: 'project-metrics',
  ),
  '数字の値': _Form(
    files: (files) => withMetrics(files, [
      {'id': mt1, 'name': '刷った部数', 'unit': '部', 'direction': 'up'},
    ]),
    open: (t, c) async {
      await openDirect(t, _project);
      await tapShown(t, at('project-metric-record-$mt1'));
    },
    words: {'metric-value-value': '120.125', 'metric-value-note': '試し刷りを含む'},
    submit: 'metric-value-submit',
    operation: 'metric-value',
  ),
  '人の登録': _Form(
    open: (t, c) async {
      await openPage(t, 'recent');
      await tapShown(t, at('person-add'));
    },
    words: {'person-name': '山田さん', 'person-aliases': '山田'},
    submit: 'person-submit',
    operation: 'person-definition',
  ),
};

/// プロジェクトの「ほか」にある行[name]を押す。
Future<void> _about(WidgetTester t, String name) async {
  await openDirect(t, _project);
  await openProjectMore(t);
  await tapShown(t, at('project-$name'));
}

/// 欄[key]に入っている文。書く欄でなければ、その行の題（なければ空）。
String _typed(WidgetTester t, String key) => !_shown(key)
    ? ''
    : switch (t.widget(at(key))) {
        TextField(:final controller) => controller!.text,
        _ =>
          t
              .widget<Text>(
                find.descendant(of: at(key), matching: find.byType(Text)).first,
              )
              .data!,
      };

Map<String, String> _written(WidgetTester t, _Form form) => {
  for (final key in form.words.keys) key: _typed(t, key),
};

Future<void> _write(WidgetTester t, _Form form) async {
  if (form.write case final write?) return write(t);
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
        final (c, access) = await form.start(t);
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

      testWidgets('電話の幅でも、説明と例が途中で切れない。書く前から朱の訳を出さない', (t) async {
        final (c, _) = await form.start(t);
        await form.open(t, c);
        t.view.physicalSize = const Size(390, 844);
        await t.pumpAndSettle();
        Finder shown(Type type) => find.descendant(
          of: find.byType(HubAlertDialog).last,
          matching: find.byType(type),
        );
        expect([
          for (final field in t.widgetList<InputDecorator>(
            shown(InputDecorator),
          ))
            ?field.decoration.errorText,
        ], isEmpty);
        expect([
          for (final words in t.renderObjectList<RenderParagraph>(
            shown(RichText),
          ))
            if (words.didExceedMaxLines ||
                words.maxLines == 1 &&
                    words.getMaxIntrinsicWidth(double.infinity) >
                        words.size.width + 1)
              words.text.toPlainText(),
        ], isEmpty);
      });

      testWidgets('×と「戻る」では、書いたことを消してよいかを聞く。「やめる」は、そのまま閉じる', (t) async {
        final (c, access) = await form.start(t);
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
          await tapShown(t, find.text(form.cancel));
          expect(at('write-lose'), findsNothing);
          expect(at(form.submit), findsNothing);
        }
        expect(access.requests, isEmpty);
      });

      testWidgets('保存できたか確かめられないときは、確かめ終わるまで書く画面を開かず、残した文は、なかったと分かったら戻す', (
        t,
      ) async {
        final (c, access) = await form.start(t);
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

      testWidgets('送れないまま閉じても、次に開いたときに戻る。Vaultを読めるようになれば、そのまま送れる', (t) async {
        final (c, access) = await form.start(t);
        await form.open(t, c);
        await _write(t, form);
        access.broken = true;
        for (final leave in [
          () => tapShown(t, find.text(form.cancel)),
          () => t.tap(at('dialog-close')),
          () => t.binding.handlePopRoute(),
        ]) {
          await _send(t, form);
          expect(_note(t)?.text, startsWith(_unreadable));
          // 閉じても残るので、消してよいかは聞かない。
          await leave();
          await settleRows(t);
          expect(at('write-lose'), findsNothing);
          expect(at(form.submit), findsNothing);
          expect(noticeText(t), keptNotice);
          await openPage(t, 'home');
          await form.open(t, c);
          expect(_note(t)?.text, '送れなかった内容を戻しました。');
          expect(_written(t, form), form.words);
        }
        await _send(t, form);
        expect(_note(t)?.text, startsWith(_unreadable));
        expect(access.requests, isEmpty);
        access.broken = false;
        await _send(t, form);
        expect(at(form.submit), findsNothing);
        expect(access.sent.single.meta['operation'], form.operation);
        expect(c.error, isNull);
      });

      testWidgets('実は保存できていたと分かったら、残した文は出さない', (t) async {
        final (c, access) = await form.start(t);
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

    testWidgets('定義は、書き直した欄だけを、いまの定義に重ねる', (t) async {
      Map<String, String> define(
        Map<String, String> files, {
        required List<String> aliases,
        String? outcome,
      }) => {
        ...files,
        '10_projects/$confirmProject/project.md': [
          '---\nid: $confirmProject\ntitle: 案内の冊子\nstatus: active',
          'aliases: ${jsonEncode(aliases)}',
          'keywords: ["印刷"]',
          if (outcome != null) 'outcome: ${jsonEncode(outcome)}',
          '---\n# 案内の冊子\n',
        ].join('\n'),
      };
      final (c, access) = await startConfirm(
        t,
        files: define(confirmVault(), aliases: ['冊子', '案内']),
      );
      await _about(t, 'definition');
      expect(_typed(t, 'definition-aliases'), '冊子\n案内');
      await t.enterText(at('definition-aliases'), '案内\nパンフレット');
      await t.pumpAndSettle();
      access.files = define(
        access.files,
        aliases: ['冊子', '案内', '小冊子'],
        outcome: '500部を配り終える',
      );
      await tapShown(t, at('definition-submit'));
      await settleRows(t);
      expect(access.requests, isEmpty);
      expect(_note(t)?.text, startsWith('プロジェクト定義が変更されています。'));
      // 消した「冊子」は消したまま、足した「パンフレット」は残し、別の端末で足した「小冊子」と、終わりの形も出す。
      expect(_typed(t, 'definition-aliases'), '案内\n小冊子\nパンフレット');
      expect(_typed(t, 'definition-outcome'), '500部を配り終える');
      await tapShown(t, at('definition-submit'));
      await settleRows(t);
      final sent = access.sent.single.meta;
      expect(sent['aliases'], ['案内', '小冊子', 'パンフレット']);
      expect(sent.containsKey('outcome'), isFalse);
      expect(c.unconfirmed, isEmpty);
    });

    testWidgets('人の名前と呼び名は、書き直した方だけを、いまの内容に重ねる', (t) async {
      final (_, access) = await startConfirm(
        t,
        files: withPerson(confirmVault()),
      );
      await openDirect(t, 'person:tanaka');
      await tapShown(t, at('person-edit'));
      await t.enterText(at('person-aliases'), '田中\nTanaka');
      await t.pumpAndSettle();
      access.files = {
        ...access.files,
        ...personFiles(name: '田中花子さん', aliases: ['田中', '花子']),
      };
      await tapShown(t, at('person-submit'));
      await settleRows(t);
      expect(access.requests, isEmpty);
      expect(_note(t)?.text, startsWith('人の定義が変更されています。'));
      expect(_typed(t, 'person-name'), '田中花子さん');
      expect(_typed(t, 'person-aliases'), '田中\n花子\nTanaka');
      await tapShown(t, at('person-submit'));
      await settleRows(t);
      expect(access.sent.single.meta['aliases'], ['田中', '花子', 'Tanaka']);
    });

    testWidgets('節目と数字も、いまの並びに合わせて開き直す', (t) async {
      String ms(int n) => ulidId('MS', n);
      final (c, access) = await startConfirm(
        t,
        files: withMilestones(confirmVault(), [
          {'id': ms(1), 'title': '下書き'},
          {'id': ms(2), 'title': '校正'},
        ]),
      );
      final milestones = _forms['節目']!, metrics = _forms['数字']!;
      await milestones.open(t, c);
      await _write(t, milestones);
      expect(_typed(t, 'milestone-row-2'), '3. 下書きを読み合わせる');
      // 1件目は名前が変わり、2件目は外れて、新しい1件が足された。
      access.files = withMilestones(access.files, [
        {'id': ms(1), 'title': '下書きを書き終える'},
        {'id': ms(3), 'title': '印刷'},
      ], n: 2);
      await _send(t, milestones);
      expect(access.requests, isEmpty);
      expect(_note(t)?.text, startsWith('節目が別の端末などで変わっています。'));
      await _send(t, milestones);
      expect(
        [
          for (final m in access.sent.single.meta['milestones'] as List)
            ((m as Map)['id'], m['title']),
        ],
        [(ms(1), '下書きを書き終える'), (null, '下書きを読み合わせる'), (ms(3), '印刷')],
      );

      access.requests.clear();
      await openPage(t, 'home');
      await metrics.open(t, c);
      await _write(t, metrics);
      await t.enterText(at('metric-target-0'), '500.125');
      await t.pump();
      access.files = withMetrics(access.files, [
        {'id': mt1, 'name': '配った部数', 'direction': 'up'},
      ]);
      await _send(t, metrics);
      expect(_note(t)?.text, startsWith('数字が別の端末などで変わっています。'));
      // 打った目標値は、丸めずに戻す。
      expect(_typed(t, 'metric-target-0'), '500.125');
      await _send(t, metrics);
      expect(
        [
          for (final m in access.sent.last.meta['metrics'] as List)
            ((m as Map)['id'], m['name'], m['target']),
        ],
        [(null, '刷った部数', 500.125), (mt1, '配った部数', null)],
      );
    });

    test('1行に1つの欄は、足した行と消した行だけを重ねる', () {
      // 変わっていなければ、書いたとおり（並べ替えも）。
      expect(rebaseLines(['A', 'B'], ['B', 'A', 'C'], ['A', 'B']), [
        'B',
        'A',
        'C',
      ]);
      expect(rebaseLines(['A', 'B'], ['B', 'C'], ['A', 'B', 'D']), [
        'B',
        'D',
        'C',
      ]);
      // 両方で足した行は1つ、ほかの端末で消えた行は消えたまま。
      expect(rebaseLines(['A', 'B'], ['A', 'B', 'C'], ['C', 'A']), ['C', 'A']);
      expect(rebaseValue('A', 'A', 'B'), 'B');
      expect(rebaseValue('A', 'C', 'B'), 'C');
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

  testWidgets('送れなかった後に書き直してから閉じるときは、消してよいかを聞き、消したら戻さない', (t) async {
    final (c, access) = await startConfirm(t);
    final form = _forms['現在地']!, field = at(form.words.keys.single);
    await form.open(t, c);
    await _write(t, form);
    access.noJournal = true;
    await _send(t, form);
    await t.enterText(field, '下書きは半分まで。続きは明日');
    await t.pumpAndSettle();
    await t.tap(at('dialog-close'));
    await t.pumpAndSettle();
    await t.tap(
      find.descendant(
        of: find.byType(HubAlertDialog).last,
        matching: find.text('続きを書く'),
      ),
    );
    await t.pumpAndSettle();
    expect(t.widget<TextField>(field).controller!.text, '下書きは半分まで。続きは明日');
    await t.tap(at('dialog-close'));
    await t.pumpAndSettle();
    await t.tap(at('write-lose'));
    await settleRows(t);
    expect(at(form.submit), findsNothing);
    expect(noticeText(t), isNull);
    await form.open(t, c);
    expect(_note(t), isNull);
    expect(access.requests, isEmpty);
  });

  testWidgets('送るのを待つ間にVaultが切り替わったら、送らずに、元のVaultで開いたときに戻す', (t) async {
    final (c, access) = await startConfirm(t);
    final form = _forms['返事待ち']!, home = c.location!;
    await form.open(t, c);
    await _write(t, form);
    await t.ensureVisible(at(form.submit));
    access.delay = const Duration(milliseconds: 300);
    unawaited(c.reload());
    await t.pump(const Duration(milliseconds: 50));
    await t.tap(at(form.submit));
    await t.pump();
    unawaited(c.activate(const VaultLocation('other', '別のVault')));
    await passTime(t, const Duration(seconds: 2));
    access.delay = Duration.zero;
    await t.pumpAndSettle();
    expect(access.requests, isEmpty);
    expect(at(form.submit), findsNothing);
    expect(
      noticeText(t),
      'Vaultが切り替わったため、送っていません。書いたことは、元のVaultで、もう一度開くと残っています。',
    );
    // 切り替えた先では、出さない。
    await form.open(t, c);
    expect(_note(t), isNull);
    await t.tap(find.text('やめる'));
    await t.pumpAndSettle();
    await c.activate(home);
    await t.pumpAndSettle();
    await form.open(t, c);
    expect(_note(t)?.text, '送れなかった内容を戻しました。');
    expect(_written(t, form), form.words);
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

  testWidgets('外しただけの依頼は、取り消しても、次に開いたときに外した形で出さない', (t) async {
    final (c, access) = await startConfirm(t);
    final form = _forms['懸念']!;
    await openDirect(t, _project);
    await press(t, at('project-concerns-edit'));
    final before = [for (var i = 0; i < 2; i++) _typed(t, 'concern-text-$i')];
    await press(t, at('concern-remove-0'));
    // 行が減った分、×が、押した所へ動いてくる。続けて押しても閉じないので、少し待ってから押す。
    await settleRows(t);
    // 書いていないので、×では聞かずに閉じる。
    await t.tap(at('dialog-close'));
    await t.pumpAndSettle();
    expect(at(form.submit), findsNothing);
    await press(t, at('project-concerns-edit'));
    await press(t, at('concern-remove-0'));
    await _send(t, form);
    expect(access.requests, hasLength(1));
    await t.tap(
      find.descendant(of: find.byType(SnackBar), matching: find.text('取り消す')),
    );
    await settleRows(t);
    expect(access.requests, isEmpty);
    await openPage(t, 'home');
    await openDirect(t, _project);
    await press(t, at('project-concerns-edit'));
    expect(_note(t), isNull);
    expect([for (var i = 0; i < 2; i++) _typed(t, 'concern-text-$i')], before);
    expect(c.unconfirmed, isEmpty);
  });

  const secret = '合鍵は sk-ant-api03-abcdefghijklmnopqrstuvwxyz0123';

  for (final (name, note) in [
    ('進み具合', 'progress-note'),
    ('AIに任せる', 'delegation-note'),
    ('数字の値', 'metric-value-note'),
  ]) {
    testWidgets('$nameのひとことも、秘密情報の知らせから「戻って直す」と、書いたまま開き直す', (t) async {
      final form = _forms[name]!;
      final (c, access) = await form.start(t);
      await form.open(t, c);
      await _write(t, form);
      await t.enterText(at(note), secret);
      await t.pump();
      await tapShown(t, at(form.submit));
      await t.tap(find.text('戻って直す'));
      await t.pumpAndSettle();
      expect(access.requests, isEmpty);
      expect(_written(t, form), {...form.words, note: secret});
      await tapShown(t, at(form.submit));
      await t.tap(at('secret-redact'));
      await settleRows(t);
      final sent = jsonEncode(access.sent.single.meta);
      expect(sent, contains('"合鍵は [伏せ字:APIキー]"'));
      expect(sent, isNot(contains('sk-ant')));
    });
  }

  testWidgets('秘密情報らしい文は送る前に確かめ、「戻って直す」と、書いたまま開き直す', (t) async {
    final (c, access) = await startConfirm(t);
    final form = _forms['また読む日']!;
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

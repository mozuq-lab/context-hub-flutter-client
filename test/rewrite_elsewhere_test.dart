import 'dart:convert';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/preferences.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/ui/dialogs/item_references_dialog.dart';
import 'package:context_hub_client/ui/dialogs/options_dialog.dart';
import 'package:context_hub_client/ui/notice_box.dart';
import 'package:context_hub_client/ui/send_written.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'concerns_looking_back_test.dart' show cn1, withConcerns;
import 'confirm_page_test.dart' show at, startConfirm, tagOf;
import 'confirm_vault.dart';
import 'excerpts_metrics_test.dart' show mt1, withMetrics;
import 'goals_firmness_test.dart' show gl1, goalJson, withGoals;
import 'milestones_revisits_test.dart' show ulidId, withMilestones, withRevisit;
import 'nav_helpers.dart';
import 'next_access.dart';
import 'next_vault.dart' show Seed, SeedKind, dueMark, seedInput, seedKey;
import 'periods_test.dart' show month, noteId, withPeriods;
import 'project_current_test.dart' show withCurrent;
import 'shelf_page_test.dart' show withShelf;
import 'unassigned_records_test.dart' show dateAfter;

/// 印や並びの全体を書き直す小さな画面で、書いている間に別の端末などで変わった分を、知らずに消さないことを確かめる。
/// 書いた文を残すこと（`sendWritten`）は、`send_written_test.dart`が確かめる。

const _project = 'project:$confirmProject';
final _tag = tagOf(ConfirmSeed.settled);

bool _shown(String key) => at(key).evaluate().isNotEmpty;

/// 欄[key]に入っている文。書く欄でなければ、その行の文をつないだもの。
String _typed(WidgetTester t, String key) => switch (t.widget(at(key))) {
  TextField(:final controller) => controller!.text,
  _ => [
    for (final e
        in find.descendant(of: at(key), matching: find.byType(Text)).evaluate())
      (e.widget as Text).data,
  ].join('／'),
};

NowItemRef _item(HubController c, [ConfirmSeed seed = ConfirmSeed.settled]) => c
    .repository!
    .projects[confirmProject]!
    .nowItems
    .firstWhere((i) => i.key == seedKey(confirmSeeds(), seed.index));

/// 項目[seed]の「ほか」にある操作[key]を押す。
Future<void> _more(
  WidgetTester t,
  HubController c,
  String key, [
  ConfirmSeed seed = ConfirmSeed.settled,
]) async {
  await openItemPane(t, confirmProject, _item(c, seed));
  await openItemMore(t, tagOf(seed));
  await tapShown(t, at('$key-${tagOf(seed)}'));
}

/// プロジェクトの「ほか」にある行[name]を押す。
Future<void> _about(WidgetTester t, String name) async {
  await openDirect(t, _project);
  await openProjectMore(t);
  await tapShown(t, at('project-$name'));
}

Future<void> _type(WidgetTester t, String key, String text) async {
  await t.ensureVisible(at(key));
  await t.enterText(at(key), text);
  await t.pumpAndSettle();
}

Future<void> _send(WidgetTester t, String submit) async {
  await tapShown(t, at(submit));
  await settleRows(t);
}

/// 送ろうとすると、何も送らずに、[why]を訳に添えて、同じ画面を開き直すこと。
Future<void> _reopened(
  WidgetTester t,
  SeedAccess access,
  String submit,
  String why,
) async {
  await _send(t, submit);
  expect(access.requests, isEmpty);
  expect(t.widget<NoticeBox>(at('form-note')).text, why);
}

/// 開き直した内容を送って、送った依頼の中身を返す。
Future<Map<String, dynamic>> _sent(
  WidgetTester t,
  SeedAccess access,
  String submit,
) async {
  await _send(t, submit);
  expect(at(submit), findsNothing);
  return access.sent.single.meta;
}

Future<void> _undo(WidgetTester t, SeedAccess access) async {
  await t.tap(
    find.descendant(of: find.byType(SnackBar), matching: find.text('取り消す')),
  );
  await settleRows(t);
  expect(access.requests, isEmpty);
}

/// 好みの記録に、別の端末が置いた一覧[items]（札か領域）。
Map<String, String> _vocabulary(
  Map<String, String> files,
  String group,
  List<String> items, {
  int n = 1,
}) => {
  ...files,
  clientPreferencesPath: jsonEncode({
    'schema_version': 1,
    'groups': {
      group: {
        'updated_at': '2026-11-2${n}T01:00:00.000Z',
        'device': 'mac',
        'request_id': 'REQ-other$n',
        'value': {'items': items},
      },
    },
  }),
};

void main() {
  group('プロジェクトの並びは、書き直した欄だけを、いまの内容に重ねる', () {
    String ms(int n) => ulidId('MS', n);

    testWidgets('目標の名前を直した間に、終わりの日と目安が変わった', (t) async {
      final goal = goalJson(gl1, '冊子を作り終える', end: dateAfter(60));
      final (_, access) = await startConfirm(
        t,
        files: withGoals(confirmVault(), [goal]),
      );
      await openPage(t, 'projects');
      await tapShown(t, at('goal-$gl1'));
      await tapShown(t, at('goal-edit-$gl1'));
      await _type(t, 'goal-title', '冊子を配り終える');
      access.files = withGoals(access.files, [
        {...goal, 'end': dateAfter(120), 'done_when': '残りが10部を切る'},
      ], n: 2);
      await _reopened(
        t,
        access,
        'goal-save',
        '目標が別の端末などで変わっています。表示を確認してから操作してください。',
      );
      expect(_typed(t, 'goal-title'), '冊子を配り終える');
      expect(_typed(t, 'goal-end'), dateAfter(120));
      expect(_typed(t, 'goal-done-when'), '残りが10部を切る');
      final sent = await _sent(t, access, 'goal-save');
      expect(
        (sent['goals'] as List).single,
        allOf(
          containsPair('title', '冊子を配り終える'),
          containsPair('end', dateAfter(120)),
          containsPair('done_when', '残りが10部を切る'),
        ),
      );
    });

    testWidgets('節目の名前を直した間に、越えたことになった', (t) async {
      final first = {'id': ms(1), 'title': '下書き', 'target': dateAfter(20)},
          second = {'id': ms(2), 'title': '校正'};
      final (_, access) = await startConfirm(
        t,
        files: withMilestones(confirmVault(), [first, second]),
      );
      await _about(t, 'milestones-edit');
      await tapShown(t, at('milestone-menu-0'));
      await tapShown(t, at('milestone-edit-0'));
      await _type(t, 'milestone-title', '下書きを書き終える');
      await tapShown(t, at('milestone-fields-submit'));
      final passed = {'passed_on': hubToday(), 'note': '思ったより早くできた'};
      access.files = withMilestones(access.files, [
        {...first, ...passed},
        second,
      ], n: 2);
      await _reopened(
        t,
        access,
        'milestones-submit',
        '節目が別の端末などで変わっています。表示を確認してから操作してください。',
      );
      expect((await _sent(t, access, 'milestones-submit'))['milestones'], [
        {...first, 'title': '下書きを書き終える', ...passed},
        {...second, 'target': null, 'passed_on': null, 'note': null},
      ]);
    });

    testWidgets('節目を1つ足した間に、並べ替わった', (t) async {
      Map<String, Object?> row(int n, String title) => {
        'id': ms(n),
        'title': title,
      };
      final (_, access) = await startConfirm(
        t,
        files: withMilestones(confirmVault(), [
          row(1, '下書き'),
          row(2, '校正'),
          row(3, '印刷'),
        ]),
      );
      await _about(t, 'milestones-edit');
      await tapShown(t, at('milestone-add'));
      await _type(t, 'milestone-title', '配る');
      await tapShown(t, at('milestone-fields-submit'));
      access.files = withMilestones(access.files, [
        row(3, '印刷'),
        row(1, '下書き'),
        row(2, '校正'),
      ], n: 2);
      await _reopened(
        t,
        access,
        'milestones-submit',
        '節目が別の端末などで変わっています。表示を確認してから操作してください。',
      );
      expect(
        [
          for (final m
              in (await _sent(t, access, 'milestones-submit'))['milestones']
                  as List)
            (m as Map)['title'],
        ],
        ['印刷', '下書き', '校正', '配る'],
      );
    });

    testWidgets('節目が上限を超えたら、外す数を示し、外すまで送らない', (t) async {
      final list = [
        for (var n = 1; n < milestonesMax; n++) {'id': ms(n), 'title': '節目$n'},
      ];
      final (_, access) = await startConfirm(
        t,
        files: withMilestones(confirmVault(), list),
      );
      await _about(t, 'milestones-edit');
      await tapShown(t, at('milestone-add'));
      await _type(t, 'milestone-title', '配る');
      await tapShown(t, at('milestone-fields-submit'));
      expect(at('form-over'), findsNothing);
      access.files = withMilestones(access.files, [
        ...list,
        {'id': ms(9), 'title': '印刷'},
      ], n: 2);
      await _send(t, 'milestones-submit');
      expect(
        t.widget<Text>(at('form-over')).data,
        '節目は$milestonesMaxつまでです。1つ外してください。',
      );
      FilledButton submit() => t.widget(at('milestones-submit'));
      expect(submit().onPressed, isNull);
      await tapShown(t, at('milestone-menu-0'));
      await tapShown(t, at('milestone-remove-0'));
      expect(at('form-over'), findsNothing);
      expect(submit().onPressed, isNotNull);
    });

    testWidgets('懸念の文を直した間に、備えと見直す日が付いた', (t) async {
      Map<String, Object?> row({String? prep, String? on}) => {
        'id': cn1,
        'text': '締切に間に合わない',
        'prep': ?prep,
        'review_on': ?on,
        'weight': 'low',
        'since': '2026-11-01',
      };
      final (_, access) = await startConfirm(
        t,
        files: withConcerns(confirmVault(), [row()], n: 2),
      );
      await openDirect(t, _project);
      await press(t, at('project-concerns-edit'));
      await _type(t, 'concern-text-0', '印刷所の締切に間に合わない');
      access.files = withConcerns(access.files, [
        row(prep: '1週間の延長を相談する', on: dateAfter(14)),
      ], n: 3);
      await _reopened(
        t,
        access,
        'concerns-submit',
        '懸念が別の端末などで変わっています。表示を確認してから操作してください。',
      );
      expect(_typed(t, 'concern-prep-0'), '1週間の延長を相談する');
      expect(
        ((await _sent(t, access, 'concerns-submit'))['concerns'] as List)
            .single,
        allOf(
          containsPair('id', cn1),
          containsPair('text', '印刷所の締切に間に合わない'),
          containsPair('prep', '1週間の延長を相談する'),
          containsPair('review_on', dateAfter(14)),
        ),
      );
    });

    testWidgets('数字の名前を直した間に、目標値が付いた', (t) async {
      Map<String, Object?> row({num? target, String? on}) => {
        'id': mt1,
        'name': '原稿',
        'unit': '枚',
        'direction': 'up',
        'target': ?target,
        'target_on': ?on,
      };
      final (_, access) = await startConfirm(
        t,
        files: withMetrics(confirmVault(), [row()]),
      );
      await _about(t, 'metrics-edit');
      await _type(t, 'metric-name-0', '原稿の枚数');
      access.files = withMetrics(
        access.files,
        [row(target: 300, on: dateAfter(30))],
        n: 2,
        base: ulidId('PMT', 1),
        changedAt: '2026-11-02T00:00:00.000Z',
      );
      await _reopened(
        t,
        access,
        'metrics-submit',
        '数字が別の端末などで変わっています。表示を確認してから操作してください。',
      );
      expect(
        ((await _sent(t, access, 'metrics-submit'))['metrics'] as List).single,
        allOf(
          containsPair('name', '原稿の枚数'),
          containsPair('target', 300),
          containsPair('target_on', dateAfter(30)),
        ),
      );
    });
  });

  group('項目の印は、書き直した欄だけを、いまの内容に重ねる', () {
    Map<String, Object?> steps(List<String> items, int done, int n) => {
      'steps': {'id': ulidId('STP', n), 'items': items, 'done': done},
    };

    /// 印[before]の付いた項目の画面[open]で書いている間に、[after]に変わった様子を作る。
    Future<(HubController, SeedAccess)> changed(
      WidgetTester t, {
      Map<String, Object?> before = const {},
      required String open,
      required Map<String, String> words,
      required Map<String, Object?> after,
      ConfirmSeed seed = ConfirmSeed.settled,
    }) async {
      final (c, access) = await startConfirm(
        t,
        files: withConfirmItem(confirmVault(), seed, before),
      );
      await _more(t, c, open, seed);
      for (final MapEntry(:key, :value) in words.entries) {
        await _type(t, key, value);
      }
      access.files = withConfirmItem(access.files, seed, after);
      return (c, access);
    }

    testWidgets('手順を直した間に、足されて1つ進んだ', (t) async {
      final (_, access) = await changed(
        t,
        before: steps(['項目を書き出す', '3社に送る'], 0, 1),
        open: 'steps',
        words: {'steps-input': '項目を書き出す\n5社に送る'},
        after: steps(['項目を書き出す', '去年の見積もりを見る', '3社に送る', '比べる'], 1, 2),
      );
      await _reopened(
        t,
        access,
        'steps-submit',
        'この項目の手順は、別の端末などで変わっています。今の手順を確かめてから操作してください。'
            '今の手順: 項目を書き出す / 去年の見積もりを見る / 3社に送る / 比べる',
      );
      expect((await _sent(t, access, 'steps-submit'))['steps'], {
        'items': ['項目を書き出す', '去年の見積もりを見る', '比べる', '5社に送る'],
        'done': 1,
      });
    });

    testWidgets('見る資料を足した間に、別の資料が足された', (t) async {
      final price = {
        'kind': 'url',
        'url': 'https://example.com/price',
        'title': '去年の見積もり',
      };
      final (c, access) = await startConfirm(t);
      await _more(t, c, 'references');
      await _type(t, 'item-reference-url', 'https://example.com/map');
      await _type(t, 'item-reference-url-title', '会場の地図');
      await tapShown(t, at('item-reference-url-add'));
      access.files = withConfirmItem(access.files, ConfirmSeed.settled, {
        'references': [price],
      });
      await _reopened(
        t,
        access,
        'item-references-submit',
        'この項目に添えた資料は、別の端末などで変わっています。今の資料を確かめてから操作してください。',
      );
      expect((await _sent(t, access, 'item-references-submit'))['references'], [
        price,
        {'kind': 'url', 'url': 'https://example.com/map', 'title': '会場の地図'},
      ]);
    });

    testWidgets('進み具合を書いた間に、始めた日とひとことが変わった', (t) async {
      Map<String, Object?> mark(int n, String since, [String? note]) => {
        'progress': {
          'id': ulidId('PROG', n),
          'since': since,
          'updated': since,
          'note': ?note,
        },
      };
      final (_, access) = await changed(
        t,
        before: mark(1, '2026-12-01'),
        open: 'progress-note',
        words: {'progress-note': '2社に頼んだ'},
        after: mark(2, '2026-11-20', '3社に頼んで、1社から返事が来た'),
      );
      await _reopened(
        t,
        access,
        'progress-submit',
        '取りかかり中の印が別の端末で変わっています。表示を確認してから操作してください。'
            '今のひとこと: 3社に頼んで、1社から返事が来た',
      );
      expect((await _sent(t, access, 'progress-submit'))['progress'], {
        'since': '2026-11-20',
        'note': '2社に頼んだ',
      });
    });

    testWidgets('任せる相手を変えた間に、ひとことが書き直された', (t) async {
      Map<String, Object?> mark(int n, String note) => {
        'delegation': {
          'id': ulidId('DELEG', n),
          'since': '2026-12-20',
          'to': 'Codex',
          'note': note,
        },
      };
      final (_, access) = await changed(
        t,
        before: mark(1, '下書きまで'),
        open: 'delegate',
        words: {'delegation-to': 'Claude'},
        after: mark(2, '見積もりの比較まで'),
      );
      await _reopened(
        t,
        access,
        'delegation-submit',
        'この項目のAIへの任せ方は、別の端末などで変わっています。今の内容を確かめてから操作してください。'
            '今のひとこと: 見積もりの比較まで',
      );
      expect((await _sent(t, access, 'delegation-submit'))['delegation'], {
        'since': '2026-12-20',
        'to': 'Claude',
        'note': '見積もりの比較まで',
      });
    });

    testWidgets('返事待ちの相手を直した間に、頼んだ日が変わった', (t) async {
      Map<String, Object?> mark(int n, String since) => {
        'waiting': {'id': ulidId('WAIT', n), 'since': since, 'who': '印刷所'},
      };
      final (_, access) = await changed(
        t,
        before: mark(1, '2026-12-20'),
        open: 'wait',
        words: {'wait-who': '印刷所の佐藤さん'},
        after: mark(2, '2026-12-28'),
      );
      await _reopened(
        t,
        access,
        'wait-submit',
        'この項目の返事待ちは、別の端末などで変わっています。今の相手と頼んだ日を確かめてから操作してください。',
      );
      expect((await _sent(t, access, 'wait-submit'))['waiting'], {
        'since': '2026-12-28',
        'who': '印刷所の佐藤さん',
      });
    });

    testWidgets('頼まれた相手を直した間に、頼まれた日が変わった', (t) async {
      Map<String, Object?> mark(int n, String since) => {
        'promise': {'id': ulidId('PROM', n), 'since': since, 'who': '高橋さん'},
      };
      final (_, access) = await changed(
        t,
        before: mark(1, '2026-12-20'),
        open: 'promise',
        words: {'promise-who': '町内会の高橋さん'},
        after: mark(2, '2026-12-28'),
      );
      await _reopened(
        t,
        access,
        'promise-submit',
        'この項目の「頼まれたこと」は、別の端末などで変わっています。今の頼んだ人と日を確かめてから操作してください。',
      );
      expect((await _sent(t, access, 'promise-submit'))['promise'], {
        'since': '2026-12-28',
        'who': '町内会の高橋さん',
      });
    });

    testWidgets('選択肢を直した間に、良い点と1つの案が足された', (t) async {
      Map<String, Object?> options(int n, List<ItemOption> list) => {
        'options': {
          'id': ulidId('OPT', n),
          'since': '2026-12-01',
          'list': [for (final o in list) o.toJson()],
        },
      };
      final (_, access) = await changed(
        t,
        seed: ConfirmSeed.undecided,
        before: options(1, const [ItemOption('白い紙'), ItemOption('厚い紙')]),
        open: 'options',
        words: {'option-cons-0': '透ける'},
        after: options(2, const [
          ItemOption('白い紙', pros: '安い'),
          ItemOption('厚い紙'),
          ItemOption('再生紙'),
        ]),
      );
      await _reopened(
        t,
        access,
        'options-submit',
        'この項目の選択肢は、別の端末などで変わっています。今の選択肢を確かめてから操作してください。'
            '今の選択肢: 白い紙、良い点: 安い / 厚い紙 / 再生紙',
      );
      expect((await _sent(t, access, 'options-submit'))['options'], [
        {'label': '白い紙', 'pros': '安い', 'cons': '透ける'},
        {'label': '厚い紙'},
        {'label': '再生紙'},
      ]);
    });

    testWidgets('AIからの質問には、別の端末で答えていたら、その答えを示してから送り直す', (t) async {
      final (c, access) = await startConfirm(t);
      final question = jsonDecode(
        access.files['90_system/now-items/$confirmProject.json']!,
      )['items'].firstWhere((i) => i['key'] == _item(c, ConfirmSeed.asked).key);
      await _more(t, c, 'answer', ConfirmSeed.asked);
      await _type(t, 'question-answer', '会場の案内を先に書く');
      access.files = withConfirmItem(access.files, ConfirmSeed.asked, {
        'question': {
          ...question['question'] as Map,
          'state': 'answered',
          'answer': '日程を先に書く',
          'answered_on': hubToday(),
        },
      });
      await _reopened(
        t,
        access,
        'question-submit',
        'この質問には、別の端末などで答えています。今の答えを確かめてから操作してください。今の答え: 日程を先に書く',
      );
      expect(_typed(t, 'question-answer'), '会場の案内を先に書く');
      expect((await _sent(t, access, 'question-submit'))['action'], 'answer');
    });

    testWidgets('見直す日だけを変えた間に延びた期日を、元の期日に戻さない', (t) async {
      final (c, access) = await startConfirm(
        t,
        files: withConfirmItem(
          confirmVault(),
          ConfirmSeed.settled,
          dueMark(dateAfter(5)),
        ),
      );
      await openItemPane(t, confirmProject, _item(c));
      await tapShown(t, at('pane-due'));
      await tapShown(t, at('schedule-$_tag'));
      await _type(t, 'schedule-review', dateAfter(3));
      access.files = withConfirmItem(
        access.files,
        ConfirmSeed.settled,
        dueMark(dateAfter(40)),
      );
      await _send(t, 'schedule-save');
      expect(access.requests, isEmpty);
      expect(noticeText(t), 'この項目の日付が変わっていました。新しい日付を確かめてから、もう一度選んでください。');
      expect(_item(c).due, dateAfter(40));
    });

    testWidgets('札を選んだ間に変わった札は、訳だけを伝えて、置き換えない', (t) async {
      final (c, access) = await startConfirm(
        t,
        files: _vocabulary(confirmVault(), 'contexts', ['家', '電話']),
      );
      await _more(t, c, 'contexts');
      await tapShown(t, at('contexts-choice-家'));
      access.files = withConfirmItem(access.files, ConfirmSeed.settled, {
        'contexts': ['電話'],
      });
      await _send(t, 'contexts-submit');
      expect(access.requests, isEmpty);
      expect(at('contexts-dialog'), findsNothing);
      expect(noticeText(t), 'この項目の札は、別の端末などで変わっています。今の札を確かめてから、もう一度選んでください。');
    });
  });

  group('端末をまたぐ一覧は、足した分と外した分だけを重ねる', () {
    for (final (name, group, open, prefix, operation) in [
      (
        '札の一覧',
        'contexts',
        (WidgetTester t, HubController c) async {
          await _more(t, c, 'contexts');
          await tapShown(t, at('contexts-edit-vocabulary'));
        },
        'vocabulary',
        '札の一覧',
      ),
      (
        '領域の一覧',
        'areas',
        (WidgetTester t, HubController c) async {
          await _about(t, 'area-edit');
          await tapShown(t, at('area-vocabulary-edit'));
        },
        'area-vocabulary',
        '領域の一覧',
      ),
    ]) {
      testWidgets('$nameに足した間に、別の端末で足された。送れなければ、足した分を残して開き直す', (t) async {
        final (c, access) = await startConfirm(
          t,
          files: _vocabulary(confirmVault(), group, ['家', '外']),
        );
        await open(t, c);
        await _type(t, '$prefix-input', '印刷所');
        await tapShown(t, at('$prefix-add'));
        await tapShown(t, at('$prefix-remove-外'));
        access.files = _vocabulary(access.files, group, ['家', '外', '畑'], n: 2);
        await _reopened(
          t,
          access,
          '$prefix-submit',
          '$operationは、別の端末などで変わっています。今の一覧を確かめてから操作してください。',
        );
        List<String> rows() => [
          for (final e
              in find
                  .byWidgetPredicate(
                    (w) => '${w.key}'.contains("'$prefix-row-"),
                  )
                  .evaluate())
            '${e.widget.key}'.split('-row-').last.replaceAll("'>]", ''),
        ];
        expect(rows(), ['家', '畑', '印刷所']);

        // 端末に書けなくても、足した分は残る。
        access.noJournal = true;
        await _reopened(t, access, '$prefix-submit', '端末の空きがありません。');
        expect(rows(), ['家', '畑', '印刷所']);
        access.noJournal = false;
        await _send(t, '$prefix-submit');
        expect(at('$prefix-submit'), findsNothing);
        final sent = jsonDecode(access.sent.single.body) as Map;
        expect(((sent['groups'] as Map)[group] as Map)['value'], {
          'items': ['家', '畑', '印刷所'],
        });
      });
    }
  });

  group('記録とひとこと', () {
    testWidgets('また読む日のひとことを直した間に、日が変わった', (t) async {
      final input = seedInput(ConfirmSeed.doneMemo.index);
      Map<String, String> marked(Map<String, String> files, int n, int days) =>
          withRevisit(
            files,
            n: n,
            input: input,
            on: dateAfter(days),
            note: '金額を見直す',
            decidedAt: '2026-12-0${n}T00:00:00.000Z',
          );
      final (_, access) = await startConfirm(
        t,
        files: marked(confirmVault(), 1, 7),
      );
      await openPage(t, 'recent');
      await openRecordRow(t, ConfirmSeed.doneMemo.text);
      await pressRecordMore(t, 'revisit-set');
      await _type(t, 'revisit-note', '金額と人数を見直す');
      access.files = marked(access.files, 2, 30);
      await _reopened(
        t,
        access,
        'revisit-submit',
        'この記録の「また読む日」は、別の端末などで変わっています。今の日とひとことを確かめてから操作してください。'
            '今の読み返す日: ${dateAfter(30)}',
      );
      expect(_typed(t, 'revisit-on'), dateAfter(30));
      expect(
        await _sent(t, access, 'revisit-submit'),
        allOf(
          containsPair('on', dateAfter(30)),
          containsPair('note', '金額と人数を見直す'),
        ),
      );
    });

    testWidgets('月のひとことは、別の端末で書かれた文を示してから送り直す', (t) async {
      final now = hubToday().substring(0, 7);
      final (_, access) = await startConfirm(
        t,
        files: withPeriods(
          confirmVault(),
          [month(now, inputs: 2)],
          notes: [(1, now, 'はじめのひとこと')],
        ),
      );
      await openDirect(t, 'days');
      await press(t, at('period-note-edit'));
      await _type(t, 'period-note-input', 'この端末で書いたひとこと');
      access.files = {
        ...access.files,
        '90_system/period-notes/${noteId(2)}.json': jsonEncode({
          'schema_version': 1,
          'id': noteId(2),
          'period': now,
          'note': '旅行がよかった',
          'source': 'cli',
          'created_at': '2026-12-02T00:00:00.000Z',
        }),
      };
      await _send(t, 'period-note-submit');
      expect(access.requests, isEmpty);
      expect(
        t.widget<NoticeBox>(at('form-note')).text,
        endsWith('今のひとこと: 旅行がよかった'),
      );
      expect(_typed(t, 'period-note-input'), 'この端末で書いたひとこと');
      await _sent(t, access, 'period-note-submit');
    });

    testWidgets('資料の名前を変えた間に外されていたら、黙って資料に戻さない', (t) async {
      final input = seedInput(ConfirmSeed.doneMemo.index);
      final (c, access) = await startConfirm(
        t,
        files: withShelf(confirmVault(), [
          {
            'input_id': input,
            'label': '会場の見積もり',
            'title': '会場の見積もり',
            'ai_summary': null,
            'added_by': 'person',
            'mark_id': ulidId('REFM', 1),
            'unorganized': false,
            'failed': false,
            'urls': const <String>[],
            'skipped_urls': 0,
            'file': null,
            'projects': const [confirmProject],
            'project': confirmProject,
            'corrected': false,
            'pending_correction': false,
            'occurred_at': '${dateAfter(-3)}T03:00:00Z',
          },
        ]),
      );
      await openPage(t, 'recent');
      await openRecordRow(t, '会場の見積もり');
      await pressRecordMore(t, 'reference-rename');
      await _type(t, 'reference-title-field', '会場の見積もり（決まった版）');
      access.files = withShelf(access.files, const []);
      await _reopened(
        t,
        access,
        'reference-title-save',
        'この資料は、別の端末などで資料から外れています。名前は変えていません。',
      );
      expect(c.repository!.referenceEntryOf(input), isNull);
      // 戻すなら、資料に加える画面として送る。
      expect(find.text('資料に加える'), findsWidgets);
      expect(
        await _sent(t, access, 'reference-title-save'),
        allOf(
          containsPair('action', 'add'),
          containsPair('title', '会場の見積もり（決まった版）'),
        ),
      );
    });
  });

  group('取り消した内容を戻すとき', () {
    testWidgets('取り消した新しい目標は、ほかのプロジェクトで置く目標に出さない', (t) async {
      final (_, access) = await startConfirm(
        t,
        files: {
          ...confirmVault(),
          '10_projects/garden/project.md': '---\nid: garden\ntitle: 家庭菜園\nstatus: active\naliases: []\nkeywords: []\n---\n# 家庭菜園\n',
        },
      );
      Future<void> add(String project) async {
        await openDirect(t, 'project:$project');
        await openProjectMore(t);
        await tapShown(t, at('project-goal-add'));
      }

      bool linked(String id) =>
          t.widget<FilterChip>(at('goal-project-$id')).selected;
      await add(confirmProject);
      await _type(t, 'goal-title', '冊子を配り終える');
      await _send(t, 'goal-save');
      await _undo(t, access);
      await add('garden');
      expect(at('form-note'), findsNothing);
      expect(_typed(t, 'goal-title'), isEmpty);
      expect((linked('garden'), linked(confirmProject)), (true, false));
      await tapShown(t, find.text('やめる'));
      // もとのプロジェクトでは、続きから書ける。
      await add(confirmProject);
      expect(_typed(t, 'goal-title'), '冊子を配り終える');
      expect((linked('garden'), linked(confirmProject)), (false, true));
    });

    testWidgets('外す理由は、いま押したボタンの方にし、ひとことは残す', (t) async {
      const seeds = [
        Seed('会場の下見に行く', kind: SeedKind.unverified),
        Seed('印刷所に連絡する'),
      ];
      final (_, access) = await startNext(t, seeds);
      await openCandidates(t);
      await openNextRow(t, seedTag(seeds, 0));
      await tapShown(t, at('pane-wrong-project'));
      await _type(t, 'exclude-note', '別の催しの話');
      await _send(t, 'exclude-submit');
      expect(access.sent.single.meta['reason'], 'wrong-project');
      await _undo(t, access);
      if (!_shown('pane-misread')) await openNextRow(t, seedTag(seeds, 0));
      await tapShown(t, at('pane-misread'));
      expect(_typed(t, 'exclude-note'), '別の催しの話');
      expect(
        await _sent(t, access, 'exclude-submit'),
        allOf(
          containsPair('reason', 'misread'),
          containsPair('note', '別の催しの話'),
        ),
      );
    });

    testWidgets('1行を外しただけの手順と現在地は、取り消したら、外す前のまま開く', (t) async {
      final (c, access) = await startConfirm(
        t,
        files: withConfirmItem(
          withCurrent(confirmVault()),
          ConfirmSeed.settled,
          {
            'steps': {
              'id': ulidId('STP', 1),
              'items': ['項目を書き出す', '去年の見積もりを見る', '3社に送る'],
              'done': 0,
            },
          },
        ),
      );
      await _more(t, c, 'steps');
      await _type(t, 'steps-input', '項目を書き出す\n3社に送る');
      await _send(t, 'steps-submit');
      await _undo(t, access);
      await openPage(t, 'home');
      await _more(t, c, 'steps');
      expect(at('form-note'), findsNothing);
      expect(_typed(t, 'steps-input'), '項目を書き出す\n去年の見積もりを見る\n3社に送る');
      await tapShown(t, find.text('やめる'));

      await openDirect(t, _project);
      await tapShown(t, at('project-current-edit'));
      final before = _typed(t, 'project-current-text');
      await _type(t, 'project-current-text', before.split('\n').first);
      await _send(t, 'project-current-submit');
      await _undo(t, access);
      await tapShown(t, at('project-current-edit'));
      expect(at('form-note'), findsNothing);
      expect(_typed(t, 'project-current-text'), before);
    });
  });

  testWidgets('保存できたか確かめていない操作があれば、新しいプロジェクトの画面を開かずに伝える', (t) async {
    final (c, access) = await startConfirm(t);
    access.unsure = true;
    await openItemPane(t, confirmProject, _item(c, ConfirmSeed.overdue));
    await tapShown(t, at('pane-done'));
    await settleRows(t);
    expect(c.unconfirmed, hasLength(1));
    ScaffoldMessenger.of(t.element(at('nav-home'))).clearSnackBars();
    await openPage(t, 'projects');
    await tapShown(t, at('new-project'));
    expect(at('project-create-submit'), findsNothing);
    expect(noticeText(t), uncertainFirst);
  });

  group('並びの重ね方', () {
    Milestone ms(String? id, String title, {String? passedOn, String? note}) =>
        Milestone(id: id, title: title, passedOn: passedOn, note: note);
    List<(String?, String)> merged(
      List<Milestone> seen,
      List<Milestone> next,
      List<Milestone> now,
    ) => [for (final m in rebaseMilestones(seen, next, now)) (m.id, m.title)];
    final a = ms('A', '下書き'), b = ms('B', '校正'), c = ms('C', '印刷');

    test('手元で並べ替えたら手元の並びのまま、増えた1件は後ろに置く', () {
      expect(merged([a, b], [b, a, ms(null, '配る')], [a, b, c]), [
        ('B', '校正'),
        ('A', '下書き'),
        (null, '配る'),
        ('C', '印刷'),
      ]);
    });

    test('並べ替えていなければ、いまの並びに、足した1件を前の1件の後ろへ差し込む', () {
      // 途中に足した1件は、書いたときの前の1件に付いていく。
      expect(merged([a, b, c], [a, ms(null, '相談'), b, c], [c, a, b]), [
        ('C', '印刷'),
        ('A', '下書き'),
        (null, '相談'),
        ('B', '校正'),
      ]);
      // 終わりに足した1件は、別の端末で増えた1件の前に置く。
      expect(merged([a, b], [a, b, ms(null, '配る')], [a, b, c]), [
        ('A', '下書き'),
        ('B', '校正'),
        (null, '配る'),
        ('C', '印刷'),
      ]);
      // はじめの1件も足せる。
      expect(merged(const [], [ms(null, '配る')], [a]), [
        (null, '配る'),
        ('A', '下書き'),
      ]);
    });

    test('外した1件は外したまま、手を付けていない1件は、なくなっていれば残さない', () {
      expect(merged([a, b], [b], [a, b, c]), [('B', '校正'), ('C', '印刷')]);
      expect(merged([a, b], [a, b], [b]), [('B', '校正')]);
      // 書き直していた1件がなくなっていたら、新しい1件として残す。
      expect(merged([a, b], [ms('A', '下書きを書き終える'), b], [b]), [
        (null, '下書きを書き終える'),
        ('B', '校正'),
      ]);
    });

    test('節目の越えた日とひとことは、1組で扱う', () {
      final passed = ms('A', '下書き', passedOn: '2026-12-20', note: '早くできた');
      // 名前だけを直したら、別の端末で越えたことは残る。
      final renamed = rebaseMilestones([a], [ms('A', '下書きを書き終える')], [
        passed,
      ]).single;
      expect(
        (renamed.title, renamed.passedOn, renamed.note),
        ('下書きを書き終える', '2026-12-20', '早くできた'),
      );
      // 手元で「越えていない」に戻したら、別の端末のひとことだけを残さない。
      final back = rebaseMilestones([passed], [a], [
        ms('A', '下書き', passedOn: '2026-12-20', note: '3日早くできた'),
      ]).single;
      expect((back.passedOn, back.note), (null, null));
    });

    test('懸念と数字は、書き直した欄だけを重ねる', () {
      Concern concern(String text, {String? prep, String? on}) => Concern(
        id: 'A',
        text: text,
        weight: 'low',
        prep: prep,
        reviewOn: on,
        since: '2026-11-01',
      );
      final kept = rebaseConcerns([concern('締切')], [concern('締切が早い')], [
        concern('締切', prep: '延長を相談する', on: '2027-01-10'),
      ]).single;
      expect(
        (kept.text, kept.prep, kept.reviewOn),
        ('締切が早い', '延長を相談する', '2027-01-10'),
      );

      Metric metric(String name, {num? target, String? on}) => Metric(
        id: 'A',
        name: name,
        direction: 'up',
        target: target,
        targetOn: on,
      );
      final named = rebaseMetrics([metric('原稿')], [metric('原稿の枚数')], [
        metric('原稿', target: 300, on: '2027-01-31'),
      ]).single;
      expect(
        (named.name, named.target, named.targetOn),
        ('原稿の枚数', 300, '2027-01-31'),
      );
      // 手元で目標値を外したら、別の端末で変えた目標日だけを残さない。
      final cleared = rebaseMetrics(
        [metric('原稿', target: 300, on: '2027-01-31')],
        [metric('原稿')],
        [metric('原稿', target: 300, on: '2027-02-28')],
      ).single;
      expect((cleared.target, cleared.targetOn), (null, null));
    });

    test('目標のプロジェクトは、足した分と外した分だけを重ねる', () {
      Goal goal(String title, List<String> projects, {String? end}) => Goal(
        id: 'A',
        title: title,
        start: '2026-12-01',
        end: end ?? '2027-02-28',
        projectIds: projects,
      );
      final merged = rebaseGoal(
        goal('冊子', ['a', 'b']),
        goal('冊子', ['b', 'c']),
        goal('冊子を配る', ['a', 'b', 'd'], end: '2027-03-31'),
      );
      expect((merged.title, merged.end), ('冊子を配る', '2027-03-31'));
      expect(merged.projectIds, ['b', 'd', 'c']);
      // 書き直していた目標がなくなっていたら、書いたとおりに残す。
      expect(
        rebaseGoal(goal('冊子', ['a']), goal('冊子を配る', ['a']), null).title,
        '冊子を配る',
      );
    });

    test('選択肢は名前で、資料は相手で見分ける', () {
      expect(
        rebaseOptions(
          const [ItemOption('白い紙'), ItemOption('厚い紙')],
          const [ItemOption('白い紙', cons: '透ける'), ItemOption('薄い紙')],
          const [
            ItemOption('白い紙', pros: '安い'),
            ItemOption('厚い紙'),
            ItemOption('再生紙'),
          ],
        ),
        const [
          ItemOption('白い紙', pros: '安い', cons: '透ける'),
          ItemOption('薄い紙'),
          ItemOption('再生紙'),
        ],
      );
      final map = ItemReference.url('https://example.com/map', title: '地図'),
          price = ItemReference.url('https://example.com/price'),
          named = ItemReference.url('https://example.com/price', title: '見積もり'),
          memo = ItemReference.input('IN-1');
      expect(rebaseReferences([price], [price, map], [named, memo]), [
        named,
        memo,
        map,
      ]);
      expect(rebaseReferences([price, memo], [memo], [named, memo]), [memo]);
    });
  });
}

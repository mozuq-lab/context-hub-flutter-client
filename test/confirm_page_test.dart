import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/review_candidates.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/hub/confirm_card.dart';
import 'package:context_hub_client/ui/look/buttons.dart';
import 'package:context_hub_client/ui/look/phrase_text.dart';
import 'package:context_hub_client/ui/look/tap.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'confirm_vault.dart';
import 'decisions_test.dart' show decision, repeat, withDecisions;
import 'fixtures.dart' show inputId;
import 'item_questions_test.dart' show withQuestion;
import 'milestones_revisits_test.dart' show ulidId, withRevisit;
import 'nav_helpers.dart';
import 'next_access.dart';
import 'next_vault.dart' show Seed, SeedKind, dueMark, seedInput, seedKey;
import 'review_test.dart' show review, reviewFiles;

/// 「確認」の画面。1件ずつ答えるカードと、種類ごとにまとめて決める画面の、答えと依頼・送った後の動きを確かめる。
///
/// 何を並べるかは`confirm_list_test.dart`、質問のカードは`item_questions_test.dart`、方針の候補は`policy_views_test.dart`、
/// 見直す日が来た返事待ちの「もう少し待つ」と休んでいるプロジェクトは、それぞれの機能のテストが確かめる。

/// 見本のVaultを開いたアプリを、[size]の画面で「確認」から始める。
Future<(HubController, SeedAccess)> startConfirm(
  WidgetTester tester, {
  Size size = const Size(1280, 2000),
  Map<String, String>? files,
  bool sure = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  final access = SeedAccess(files ?? confirmVault()),
      c = HubController(access, sampleLoader: () async => access.files);
  addTearDown(() {
    c.dispose();
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pumpWidget(ContextHubApp(controller: c));
  await tester.pumpAndSettle();
  await c.useSample();
  c.confirmComplete = sure;
  await tester.pumpAndSettle();
  await openPage(tester, 'review');
  await settleRows(tester);
  return (c, access);
}

const phone = Size(390, 844);

Finder at(String key) => find.byKey(Key(key));

/// 鍵[key]の部品の文。印に重ねた件数のように、中に文を持つ部品では、その文。
String text(WidgetTester tester, String key) {
  final widget = tester.widget(at(key));
  if (widget is PhraseText) return widget.data!;
  if (widget is Text) return widget.data!;
  return tester
      .widget<Text>(find.descendant(of: at(key), matching: find.byType(Text)))
      .data!;
}

/// 送れたことを見せている間と、並びが変わった直後を過ぎるまで待つ。
Future<void> settleCard(WidgetTester tester) async {
  await tester.pumpAndSettle();
  await tester.pump(HubConfirmCard.sentShown);
  await settleRows(tester);
}

/// カードに[name]と答えて、次のカードに替わるまで待つ。
Future<void> answer(WidgetTester tester, String name) async {
  await press(tester, at('confirm-$name'));
  await settleCard(tester);
}

/// 種類の画面[group]を開いて、[name]の答えを押す。
Future<void> decide(WidgetTester tester, String group, String name) async {
  await press(tester, at('confirm-group-$group'));
  await settleRows(tester);
  await press(tester, at(name));
  await settleRows(tester);
}

/// 送った依頼のうち、どの依頼にもある項目を除いたもの。項目のキーと原文のハッシュは、あることだけを見る。
Map<String, Object?> request(SeedAccess access) => {
  for (final MapEntry(:key, :value) in access.sent.last.meta.entries)
    if (!const {
      'schema_version',
      'request_id',
      'source',
      'occurred_at',
      'confirmed',
    }.contains(key))
      key:
          const {
            'item_key',
            'project_hash',
            'target_hash',
            'candidate_hash',
            'draft_hash',
            'confirmation_token',
          }.contains(key)
          ? '…'
          : '$value',
};

String tagOf(ConfirmSeed seed) => seedTag(confirmSeeds(), seed.index);

/// 見本のプロジェクト案と、コミット履歴の下書き。
final proposal = review(reviewFiles()).pending
    .singleWhere((i) => i.kind == 'project' && i.title == 'ノート管理の改善')
    .id;
const draft = 'GDR-01M7AAAAAAAAAAAAAAAAAAAAAA';

/// 「いつかやる」の見直しに並ぶ、休んでいるプロジェクトの鍵。
final zine = digest('project:zine').substring(0, 12);

void main() {
  group('カード', () {
    testWidgets('答えると、送ったことを見せてから次のカードに替わり、「今回の答え」から取り消すと戻る', (t) async {
      final (c, access) = await startConfirm(t);
      expect(text(t, 'confirm-count'), '残り9件');
      expect(text(t, 'badge-review'), '9');
      expect(cardTitle(t), 'このメモを、AIが2回続けて読めませんでした。');

      // 続けて押しても、送るのは1回だけ。送ったことを見せている間は、カードを替えない。
      await t.ensureVisible(at('confirm-retry'));
      await t.pumpAndSettle();
      final button = t.getCenter(at('confirm-retry'));
      await t.tapAt(button);
      await t.pump();
      await t.tapAt(button);
      await t.pump(const Duration(milliseconds: 50));
      await t.tapAt(button);
      await t.pump(const Duration(milliseconds: 50));
      expect(access.requests, hasLength(1));
      expect(text(t, 'confirm-kind'), 'AIが読めなかったメモ');
      expect(noticeText(t), '次に動いたときに、もう一度読みます。');

      await t.pump(HubConfirmCard.sentShown);
      await t.pump();
      expect(text(t, 'confirm-kind'), 'バックアップ');
      expect(text(t, 'confirm-count'), '残り8件');
      expect(text(t, 'badge-review'), '8');
      await settleRows(t);

      final id = access.requests.keys.single;
      await press(t, at('answer-cancel-$id'));
      await settleCard(t);
      expect(access.requests, isEmpty);
      expect(at('answer-cancel-$id'), findsNothing);
      expect(text(t, 'confirm-kind'), 'AIが読めなかったメモ');
      expect(text(t, 'confirm-count'), '残り9件');
      expect(c.confirmCount, 9);
    });

    testWidgets('また読む日が来たのに、もとのメモが届いていないものは、件数だけを伝える', (t) async {
      final files = confirmVault();
      await startConfirm(
        t,
        files: withRevisit(
          files,
          n: 2,
          input: 'IN-01M2DSFVRRA5MFS95MKFPP2CCZ',
          on: hubToday(),
        ),
      );
      expect(text(t, 'confirm-count'), '残り9件');
      await showInNext(t, at('confirm-missing-revisits'));
      expect(
        text(t, 'confirm-missing-revisits'),
        'また読む日が来たメモのうち1件は、もとのメモがまだこの端末に届いていません。同期されると、ここに並びます。',
      );
    });

    testWidgets('「あとで」はうしろへ回し、ひととおり見たら、もう一度見られる', (t) async {
      final (_, access) = await startConfirm(t);
      final kinds = <String>[];
      while (at('confirm-kind').evaluate().isNotEmpty && kinds.length < 20) {
        kinds.add(text(t, 'confirm-kind'));
        await answer(t, 'later');
        // 案内は最初の1回だけ。狭い画面では、続けて送る間、一覧への入口に重なるため。
        expect(
          find.text('あとで、もう一度出します。'),
          kinds.length == 1 ? findsOneWidget : findsNothing,
        );
        ScaffoldMessenger.of(t.element(at('confirm-count'))).clearSnackBars();
        await t.pumpAndSettle();
      }
      expect(kinds, [
        'AIが読めなかったメモ',
        'バックアップ',
        'まとめの更新が止まっています',
        'Claude Codeからの質問',
        '返事が来たかも',
        '見直す日が来た返事待ち',
        'また始めるかを考える日',
        'また読む日',
        '見直す日が来た懸念',
      ]);
      expect(access.requests, isEmpty);
      // うしろへ回しても、件数からは外さない。
      expect(text(t, 'confirm-count'), '残り9件');
      expect(text(t, 'confirm-seen'), 'ひととおり見ました。');
      expect(find.byKey(const Key('confirm-group-done')), findsOneWidget);

      await press(t, at('confirm-again'));
      await settleRows(t);
      expect(text(t, 'confirm-kind'), kinds.first);
    });

    /// 答えるものも決めるものもない見本。候補の一覧は[index]（nullなら、届いていない）。
    Map<String, String> nothing(String? index) => {
      for (final MapEntry(:key, :value) in confirmVault().entries)
        if (!key.startsWith('90_system/') && !key.startsWith('10_projects/'))
          key: value,
      '90_system/review/index.json': ?index,
    };
    const emptyIndex =
        '{"schema_version":1,"generated_at":"2026-12-01T00:00:00Z","projects":[],"items":[]}';

    testWidgets('答えるものも決めるものもなければ、そう伝えて「今日」へ戻れる', (t) async {
      await startConfirm(t, files: nothing(emptyIndex));
      expect(at('confirm-count'), findsNothing);
      expect(at('badge-review'), findsNothing);
      expect(text(t, 'confirm-empty'), '確認するものは、ありません。');
      await press(t, at('confirm-home'));
      expect(topTitle(t), '今日');
    });

    for (final (state, index, reason) in [
      ('届いていない', null, '候補の一覧が、まだこの端末に届いていません。'),
      ('読めない', '{', '候補の一覧を読めません。'),
      (
        '欠けている',
        emptyIndex.replaceFirst(
          '"items":[]',
          '"items":[],"pages":[{"path":"90_system/review/page-00001.json","hash":"${'0' * 64}"}]',
        ),
        '候補の一覧の一部が、まだこの端末に届いていません。',
      ),
    ]) {
      testWidgets('候補の一覧が$stateときは、訳を先頭に出し、確認するものがないとは言い切らない', (t) async {
        await startConfirm(t, files: nothing(index));
        expect(find.textContaining(reason), findsOneWidget);
        expect(text(t, 'confirm-empty'), '読めている分には、確認するものはありません。');
      });
    }

    testWidgets('「使う場所」に選べないプロジェクトがあることは、方針の候補を決めるときにだけ知らせる', (t) async {
      const project = '10_projects/garden/project.md';
      final files = confirmVault();
      await startConfirm(
        t,
        files: {...files, project: '${files[project]}\n追記'},
      );
      final note = find.text(ReviewRepository.projectsStaleWarning);
      expect(note, findsNothing);
      await press(t, at('confirm-group-policy'));
      await settleRows(t);
      expect(note, findsOneWidget);
    });

    testWidgets('候補の一覧を読めないときは、残りを全部決めても、ぜんぶ見たとは言わない', (t) async {
      await startConfirm(
        t,
        files: confirmVault()..remove('90_system/review/index.json'),
      );
      await decide(t, 'draft', 'draft-dismiss-$draft');
      expect(text(t, 'confirm-group-done'), '読めている分は、ぜんぶ見ました。');
      expect(find.textContaining('候補の一覧が、まだこの端末に届いていません。'), findsOneWidget);
    });

    for (final (kind, name, sent, said, notice) in [
      (
        'AIが読めなかったメモ',
        'retry',
        {
          'operation': 'organize-retry',
          'input_id': seedInput(ConfirmSeed.unread.index),
          'attempts': '2',
        },
        'もう一度読んでもらう',
        '次に動いたときに、もう一度読みます。',
      ),
      (
        'まとめの更新が止まっています',
        'restore',
        {
          'operation': 'conflict-resolve',
          'target': '10_projects/context-hub/NOW.md',
          'target_hash': '…',
        },
        'AIの版に戻す',
        '「案内の冊子」のまとめを、作り直すよう頼みました。',
      ),
      (
        '返事が来たかも',
        'came',
        {
          'operation': 'item-wait',
          'project_id': 'context-hub',
          'item_key': '…',
          'waiting': 'null',
        },
        '返事が来た',
        '「校正の返事を待つ」の返事待ちを外しました。',
      ),
      (
        '返事が来たかも',
        'done',
        {
          'operation': 'item-resolution',
          'project_id': 'context-hub',
          'item_key': '…',
          'action': 'resolve',
        },
        '片付いた',
        '「校正の返事を待つ」を完了にしました。',
      ),
      (
        '返事が来たかも',
        'not-reply',
        {
          'operation': 'item-wait-reply',
          'project_id': 'context-hub',
          'item_key': '…',
          'action': 'dismiss',
          'input_id': seedInput(ConfirmSeed.replyMemo.index),
        },
        '返事ではない',
        'このメモを、返事の候補から外しました。返事待ちは続きます。',
      ),
      (
        '見直す日が来た返事待ち',
        'came',
        {
          'operation': 'item-wait',
          'project_id': 'context-hub',
          'item_key': '…',
          'waiting': 'null',
        },
        '返事が来た',
        '「印刷所の返事を待つ」の返事待ちを外しました。',
      ),
      (
        'また始めるかを考える日',
        'resume',
        {
          'operation': 'project-status',
          'project_id': 'novel',
          'project_hash': '…',
          'status': 'active',
        },
        'また始める',
        '「小説」を、また始めます。',
      ),
      (
        'また読む日',
        'read',
        {
          'operation': 'record-revisit',
          'input_id': inputId,
          'on': 'null',
          'reason': 'read',
        },
        '読んだ',
        '読み返しました。',
      ),
    ]) {
      testWidgets('「$kind」に「$said」と答える', (t) async {
        final (c, access) = await startConfirm(t);
        await openCard(t, kind);
        final before = c.confirmCount;
        t
            .state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger).first)
            .clearSnackBars();
        await t.pumpAndSettle();
        await answer(t, name);
        expect(access.requests, hasLength(1));
        expect(request(access), sent);
        expect(noticeText(t), notice);
        expect(c.confirmCount, before - 1);
        expect(at('confirm-kind'), findsOneWidget);
        expect(text(t, 'confirm-kind'), isNot(kind));
        final answers = find.ancestor(
          of: at('confirm-answers'),
          matching: find.byType(Column),
        );
        expect(
          find.descendant(
            of: answers.first,
            matching: find.byWidgetPredicate(
              (w) => w is PhraseText && w.data == said,
            ),
          ),
          findsOneWidget,
        );
      });
    }

    testWidgets('日を選ぶ画面を開いてやめると、カードは残り、続けて答えられる', (t) async {
      final (_, access) = await startConfirm(t);
      for (final (kind, name) in [
        ('また読む日', 'later-day'),
        ('見直す日が来た懸念', 'review'),
      ]) {
        await openCard(t, kind);
        await answer(t, name);
        final close = find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('やめる'),
        );
        expect(close, findsOneWidget);
        await t.tap(close);
        await settleCard(t);
        expect(find.byType(AlertDialog), findsNothing);
        expect(text(t, 'confirm-kind'), kind);
      }
      expect(access.requests, isEmpty);
      // やめた後も、同じカードにそのまま答えられる。
      await press(t, at('confirm-open-project'));
      await openPage(t, 'review');
      await settleRows(t);
      expect(text(t, 'confirm-kind'), '見直す日が来た懸念');
      await answer(t, 'later');
      await press(t, at('confirm-again'));
      await openCard(t, 'また読む日');
      await answer(t, 'read');
      expect(access.requests, hasLength(1));
    });

    testWidgets('保存できないときは、カードを残して理由を伝える', (t) async {
      final (_, access) = await startConfirm(t);
      access.full = true;
      await answer(t, 'retry');
      expect(access.requests, isEmpty);
      expect(noticeText(t), contains('保存'));
      expect(text(t, 'confirm-kind'), 'AIが読めなかったメモ');
      expect(text(t, 'confirm-count'), '残り9件');
    });

    testWidgets('キーで答えると、次のカードの最初の答えに止まり、続けて答えられる', (t) async {
      final (_, access) = await startConfirm(t);
      final first = t.widget<ButtonStyleButton>(at('confirm-retry')).focusNode!;
      // カードには1回で止まり（もとのメモ）、中は矢印で動く。
      for (var i = 0; i < 10 && !focusedIn('confirm-card'); i++) {
        await t.sendKeyEvent(LogicalKeyboardKey.tab);
        await t.pump();
      }
      for (var i = 0; i < 3 && !first.hasPrimaryFocus; i++) {
        await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await t.pump();
      }
      expect(first.hasPrimaryFocus, isTrue);
      // 止まっているところには、枠が出ている。
      double ring(String name) => t
          .widget<Material>(
            find.descendant(of: at(name), matching: find.byType(Material)),
          )
          .shape!
          .dimensions
          .horizontal;
      expect(ring('confirm-retry'), 4);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await settleCard(t);
      expect(access.requests, hasLength(1));
      expect(text(t, 'confirm-kind'), 'バックアップ');

      // 答えのないカードでは、「あとで」に止まる。
      final later = t.widget<DecoratedBox>(
        find
            .descendant(
              of: at('confirm-later'),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      expect((later.decoration as BoxDecoration).border, isNotNull);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await settleCard(t);
      expect(text(t, 'confirm-kind'), 'まとめの更新が止まっています');
      expect(
        t
            .widget<ButtonStyleButton>(at('confirm-restore'))
            .focusNode!
            .hasPrimaryFocus,
        isTrue,
      );
      expect(ring('confirm-restore'), 4);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await settleCard(t);
      expect(access.requests, hasLength(2));
      expect(text(t, 'confirm-kind'), 'Claude Codeからの質問');
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('キーで答えて、次が書いて答える質問なら、そのまま書ける', (t) async {
      await startConfirm(
        t,
        files: withQuestion(
          confirmVault(),
          ConfirmSeed.asked.index,
          question: {
            'ask_id': ulidId('QST', 1),
            'state': 'open',
            'text': '掲示の大きさはどうしますか',
            'choices': <String>[],
            'by': 'claude-code',
            'asked_on': addScheduleDays(hubToday(), -1),
          },
        ),
      );
      await openCard(t, 'まとめの更新が止まっています');
      t
          .widget<ButtonStyleButton>(at('confirm-restore'))
          .focusNode!
          .requestFocus();
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await settleCard(t);
      expect(text(t, 'confirm-title'), '掲示の大きさはどうしますか');
      expect(t.testTextInput.hasAnyClients, isTrue);
      t.testTextInput.enterText('A3で2枚');
      await t.pump();
      expect(
        t.widget<TextField>(at('confirm-words')).controller!.text,
        'A3で2枚',
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('キーで最後の1件まで送ると、「もう一度見る」に止まる', (t) async {
      final (_, access) = await startConfirm(t);
      FocusNode? later() => Focus.maybeOf(
        t.element(
          find.descendant(of: at('confirm-later'), matching: find.text('あとで')),
        ),
      );
      for (var i = 0; i < 9; i++) {
        later()!.requestFocus();
        await t.pump();
        await t.sendKeyEvent(LogicalKeyboardKey.enter);
        await settleCard(t);
      }
      expect(at('confirm-seen'), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await settleCard(t);
      expect(text(t, 'confirm-kind'), 'AIが読めなかったメモ');
      expect(access.requests, isEmpty);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('低い窓で下まで送って答えても、次のカードを題から見せる', (t) async {
      await startConfirm(
        t,
        size: const Size(1100, 420),
        files: confirmVault(long: true),
      );
      for (final name in ['retry', 'later', 'restore']) {
        await answer(t, name);
        expect(
          t.getTopLeft(at('confirm-count')).dy,
          greaterThanOrEqualTo(0),
          reason: '$name の後',
        );
      }
    });
  });

  group('種類ごとの画面', () {
    final settled = tagOf(ConfirmSeed.settled),
        undecided = tagOf(ConfirmSeed.undecided),
        choosing = tagOf(ConfirmSeed.choosing);
    for (final (group, name, sent, said, notice) in [
      (
        'done',
        'settled-$settled',
        {
          'operation': 'item-resolution',
          'project_id': 'context-hub',
          'item_key': '…',
          'action': 'resolve',
        },
        '片付いた',
        '「会場の見積もりを頼む」を完了にしました。',
      ),
      (
        'done',
        'not-yet-$settled',
        {
          'operation': 'item-hint-dismiss',
          'project_id': 'context-hub',
          'item_key': '…',
          'input_id': seedInput(ConfirmSeed.doneMemo.index),
        },
        'まだ片付いていない',
        '「会場の見積もりを頼む」は、まだ片付いていないことにしました。',
      ),
      (
        'check',
        'check-good-$confirmDecision',
        {
          'operation': 'item-decision-check',
          'project_id': 'context-hub',
          'item_key': '…',
          'resolution_id': confirmDecision,
          'outcome': 'good',
        },
        'よかった',
        '「よかった」と答えました。',
      ),
      (
        'someday',
        'someday-start-$zine',
        {
          'operation': 'project-status',
          'project_id': 'zine',
          'project_hash': '…',
          'status': 'active',
        },
        'また始める',
        null,
      ),
      (
        'proposal',
        'proposal-drop-$proposal',
        {
          'operation': 'project-reject',
          'candidate_id': proposal,
          'candidate_hash': '…',
          'confirmation_token': '…',
        },
        '作らないことにした',
        '「ノート管理の改善」は、作らないことにしました。メモは残っています。',
      ),
      (
        'proposal',
        'proposal-make-$proposal',
        {
          'operation': 'project-approve',
          'candidate_id': proposal,
          'candidate_hash': '…',
          'confirmation_token': '…',
        },
        'プロジェクトにする',
        '「ノート管理の改善」を、プロジェクトにします。',
      ),
      (
        'draft',
        'draft-dismiss-$draft',
        {
          'operation': 'git-draft-dismiss',
          'draft_id': draft,
          'draft_hash': '…',
        },
        '送らないことにした',
        null,
      ),
    ]) {
      testWidgets('「$group」で「$said」と答えると、1回で送って一覧から外す', (t) async {
        final (_, access) = await startConfirm(t);
        await decide(t, group, name);
        expect(find.byType(AlertDialog), findsNothing);
        expect(access.requests, hasLength(1));
        expect(request(access), sent);
        if (notice != null) expect(noticeText(t), notice);
        expect(at(name), findsNothing);
        expect(text(t, 'confirm-group-done'), 'ぜんぶ見ました。');
        // 右の「今回の答え」に残る。
        expect(
          find.byWidgetPredicate((w) => w is PhraseText && w.data == said),
          findsOneWidget,
        );
        expect(
          at('answer-cancel-${access.requests.keys.single}'),
          findsOneWidget,
        );
        // 戻ると、全部決めた種類は並ばない。
        await press(t, at('confirm-group-leave'));
        expect(at('confirm-kind'), findsOneWidget);
        expect(at('confirm-group-$group'), findsNothing);
      });
    }

    testWidgets('答え合わせの答えは、行でも、ひとことを添える画面でも、同じ順に並べる', (t) async {
      await startConfirm(t);
      await tapShown(t, at('confirm-group-check'));
      await settleRows(t);
      List<String> order(String Function(String outcome) key) {
        final places = {
          for (final o in ['good', 'bad', 'unsure'])
            o: t.getTopLeft(at(key(o))),
        };
        int compare(String a, String b) {
          final p = places[a]!, q = places[b]!;
          return p.dy == q.dy ? p.dx.compareTo(q.dx) : p.dy.compareTo(q.dy);
        }

        return places.keys.toList()..sort(compare);
      }

      const expected = ['good', 'bad', 'unsure'];
      expect(order((o) => 'check-$o-$confirmDecision'), expected);
      await tapShown(t, at('check-words-$confirmDecision'));
      expect(order((o) => 'decision-check-outcome-$o'), expected);
    });

    testWidgets('「まだ決めていないこと」に添える種類は、本体が書く区分の語ではなく、画面の言い方で出す', (t) async {
      const seeds = [
        Seed('自分で足した問い', kind: SeedKind.question),
        Seed('AIが読み取った問い', kind: SeedKind.open, day: 2),
        Seed('AIが出した問い', kind: SeedKind.open, label: '提案・判断待ち: ', day: 3),
      ];
      await startNext(t, seeds);
      await openPage(t, 'review');
      await press(t, at('confirm-group-open'));
      await settleRows(t);
      for (final (i, kind) in ['・自分で足した', '', '・AIの提案'].indexed) {
        expect(
          find.descendant(
            of: at('confirm-entry-${seedTag(seeds, i)}'),
            matching: find.text('AI Context Hub$kind'),
          ),
          findsOneWidget,
          reason: seeds[i].text,
        );
      }
      expect(at('confirm-readings'), findsNothing);
    });

    testWidgets('前に似た問いを決めていれば、問いの下に前の結論を出し、返事を「今回の答え」に残す', (t) async {
      const seeds = [
        Seed('アプリの配り方をどうするか', kind: SeedKind.open),
        Seed('紙の種類', kind: SeedKind.open, day: 2),
      ];
      final tag = seedTag(seeds, 0);
      final (_, access) = await startNext(
        t,
        seeds,
        change: (files) => withDecisions(
          files,
          decisions: [decision(1)],
          repeats: [repeat(seedKey(seeds, 0))],
        ),
      );
      await openPage(t, 'review');
      await press(t, at('confirm-group-open'));
      await settleRows(t);
      final box = at('decision-repeat-$tag');
      expect(
        find.descendant(of: at('confirm-entry-$tag'), matching: box),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: box,
          matching: find.byWidgetPredicate(
            (w) =>
                w is PhraseText &&
                (w.data?.startsWith('前に決めています: 「直接渡す」') ?? false),
          ),
        ),
        findsOneWidget,
      );
      expect(at('decision-repeat-${seedTag(seeds, 1)}'), findsNothing);

      await press(t, at('decision-keep-$tag'));
      await press(t, at('confirm-action'));
      await settleRows(t);
      expect(request(access), containsPair('action', 'resolve'));
      expect(at('confirm-entry-$tag'), findsNothing);
      // ほかの答えと同じく「今回の答え」に残り、そこから取り消せる。
      expect(
        find.byWidgetPredicate((w) => w is PhraseText && w.data == '前の結論のまま'),
        findsOneWidget,
      );
      await press(t, at('answer-cancel-${access.requests.keys.single}'));
      await settleRows(t);
      expect(access.requests, isEmpty);
      expect(at('confirm-entry-$tag'), findsOneWidget);

      // 「別の問い」は、問いを残して、前の結論だけを出さなくする。
      await press(t, at('decision-different-$tag'));
      await settleRows(t);
      expect(request(access), containsPair('action', 'different'));
      expect(box, findsNothing);
      expect(at('confirm-entry-$tag'), findsOneWidget);
    });

    testWidgets('AIの読み取りは「まだ決めていないこと」のいちばん下に畳み、開くと種類を添えて並べる', (t) async {
      const seeds = [
        Seed('紙の種類', kind: SeedKind.open),
        Seed('登録の画面ができた', kind: SeedKind.reading, day: 2),
        Seed(
          '前の版で動いた',
          kind: SeedKind.open,
          label: '過去の報告との差異（矛盾・時点差は未確認）: ',
          day: 3,
        ),
      ];
      final (_, access) = await startNext(t, seeds);
      await openPage(t, 'review');
      await press(t, at('confirm-group-open'));
      await settleRows(t);
      // 見出しの件数は、決めることだけ。
      expect(find.text('1件'), findsOneWidget);
      expect(at('confirm-entry-${seedTag(seeds, 0)}'), findsOneWidget);
      final readings = at('confirm-readings');
      expect(
        find.descendant(
          of: readings,
          matching: find.byWidgetPredicate(
            (w) => w is PhraseText && w.data == 'AIの読み取り 2件',
          ),
        ),
        findsOneWidget,
      );
      expect(at('next-row-${seedTag(seeds, 1)}'), findsNothing);
      await press(t, readings);
      for (final (i, kind) in [(1, 'AIの推測'), (2, '前の作業の記録にだけある')]) {
        expect(
          find.descendant(
            of: at('next-row-${seedTag(seeds, i)}'),
            matching: find.textContaining(kind),
          ),
          findsOneWidget,
          reason: seeds[i].text,
        );
      }
      expect(find.textContaining('過去の報告'), findsNothing);

      // 行を押すと右の欄に操作が出て、外すと一覧から消える。
      await press(t, at('next-row-${seedTag(seeds, 1)}'));
      final tag = seedTag(seeds, 1);
      await press(t, at('item-more-$tag'));
      await press(t, at('exclude-$tag'));
      await press(t, at('exclude-submit'));
      await settleRows(t);
      expect(request(access), containsPair('action', 'exclude'));
      expect(at('next-row-${seedTag(seeds, 1)}'), findsNothing);
      expect(at('next-row-${seedTag(seeds, 2)}'), findsOneWidget);
    });

    testWidgets('休ませた問いと順番待ちの問いは、下に畳んで件数に入れず、開くといつ決めるかが分かる', (t) async {
      final review = addScheduleDays(hubToday(), 9),
          seeds = [
            const Seed('紙の種類', kind: SeedKind.open),
            Seed(
              '休ませた問い',
              kind: SeedKind.question,
              marks: dueMark(null, review: review),
              day: 2,
            ),
          ];
      await startNext(t, seeds);
      await openPage(t, 'review');
      await press(t, at('confirm-group-open'));
      await settleRows(t);
      expect(find.text('1件'), findsOneWidget);
      expect(at('confirm-entry-${seedTag(seeds, 1)}'), findsNothing);
      await press(t, at('confirm-shelved'));
      expect(
        find.descendant(
          of: at('next-row-${seedTag(seeds, 1)}'),
          matching: find.textContaining('に見直す'),
        ),
        findsOneWidget,
      );
      // 行を押すと、右の欄で日を変えたり、決まったことにしたりできる。
      await press(t, at('next-row-${seedTag(seeds, 1)}'));
      expect(at('item-more-${seedTag(seeds, 1)}'), findsOneWidget);
    });

    testWidgets('続けて押しても、詰まって上がってきた別の行には答えない', (t) async {
      final seeds = [
        for (final what in ['紙の色', '紙の厚さ', '表紙の絵', '配る日'])
          Seed('$whatをどうするか', kind: SeedKind.question),
      ];
      final (_, access) = await startNext(t, seeds);
      await openPage(t, 'review');
      await press(t, at('confirm-group-open'));
      await settleRows(t);
      final first = t.getCenter(at('undecided-${seedTag(seeds, 0)}'));
      expect(
        t.getCenter(at('undecided-${seedTag(seeds, 1)}')).dx,
        first.dx,
        reason: '同じところに、次の行の同じ操作が上がってくる',
      );
      for (var i = 0; i < 5; i++) {
        await t.tapAt(first);
        await t.pump(const Duration(milliseconds: 60));
      }
      expect(access.requests, hasLength(1));
      expect(at('undecided-${seedTag(seeds, 0)}'), findsNothing);
      // 並びが落ち着けば、上がってきた行にも答えられる。
      await settleRows(t);
      expect(t.getCenter(at('undecided-${seedTag(seeds, 1)}')), first);
      await t.tapAt(first);
      await settleRows(t);
      expect(access.requests, hasLength(2));
      expect(at('undecided-${seedTag(seeds, 1)}'), findsNothing);
    });

    testWidgets('「まだ決めていないこと」の「決めなくてよい」は1回で外し、取り消すと戻る', (t) async {
      final (_, access) = await startConfirm(t);
      await decide(t, 'open', 'undecided-$undecided');
      expect(request(access), {
        'operation': 'item-resolution',
        'project_id': 'context-hub',
        'item_key': '…',
        'action': 'exclude',
        'reason': 'outdated',
      });
      expect(noticeText(t), '「紙の種類をどうするか」は、決めなくてよいことにしました。');
      expect(at('undecided-$undecided'), findsNothing);
      // もう1件（選択肢を並べた問い）は残る。
      expect(at('option-0-$choosing'), findsOneWidget);
      await press(t, at('answer-cancel-${access.requests.keys.single}'));
      await settleRows(t);
      expect(access.requests, isEmpty);
      expect(at('undecided-$undecided'), findsOneWidget);
    });

    testWidgets('「決まった」と選択肢は、答え合わせの日などを聞いてから送り、やめると残る', (t) async {
      final (_, access) = await startConfirm(t);
      await press(t, at('confirm-group-open'));
      await settleRows(t);
      for (final name in ['decided-$undecided', 'option-0-$choosing']) {
        await press(t, at(name));
        expect(find.byType(AlertDialog), findsOneWidget, reason: name);
        await t.tap(find.text('やめる'));
        await settleRows(t);
        expect(access.requests, isEmpty);
        expect(at(name), findsOneWidget);
      }
      await press(t, at('option-0-$choosing'));
      await press(t, at('decision-submit'));
      await settleRows(t);
      expect(request(access), containsPair('chosen', '300部'));
      expect(at('option-0-$choosing'), findsNothing);
      expect(
        find.byWidgetPredicate(
          (w) => w is PhraseText && w.data == '「300部」に決めた',
        ),
        findsOneWidget,
      );
    });

    testWidgets('設定で「先に確かめる」にすると、どの答えも確かめてから送る', (t) async {
      final (_, access) = await startConfirm(t, sure: true);
      for (final (group, name) in [
        ('done', 'settled-$settled'),
        ('open', 'undecided-$undecided'),
        ('proposal', 'proposal-drop-$proposal'),
        ('proposal', 'proposal-make-$proposal'),
        ('draft', 'draft-dismiss-$draft'),
        ('someday', 'someday-start-$zine'),
      ]) {
        await decide(t, group, name);
        expect(find.byType(AlertDialog), findsOneWidget, reason: name);
        await t.tap(find.text('やめる'));
        await settleRows(t);
        expect(access.requests, isEmpty, reason: name);
        expect(at(name), findsOneWidget, reason: name);
        await press(t, at('confirm-group-back'));
        await settleRows(t);
      }
      await decide(t, 'done', 'settled-$settled');
      await press(t, at('confirm-action'));
      await settleRows(t);
      expect(access.requests, hasLength(1));
      expect(at('confirm-group-done'), findsOneWidget);
    });

    testWidgets('根拠のメモが2つあるときは、1回の答えで両方を見送り、1回で両方を取り消せる', (t) async {
      const memos = [ConfirmSeed.doneMemo, ConfirmSeed.replyMemo];
      final (_, access) = await startConfirm(
        t,
        files: withConfirmItem(confirmVault(), ConfirmSeed.settled, {
          'hints': [
            for (final memo in memos)
              {
                'input_id': seedInput(memo.index),
                'quote': memo.text,
                'at': '2026-11-20T00:00:00.000Z',
              },
          ],
        }),
      );
      await decide(t, 'done', 'not-yet-$settled');
      expect(
        [for (final d in access.sent) d.meta['input_id']],
        [for (final memo in memos) seedInput(memo.index)],
      );
      expect(at('confirm-group-done'), findsOneWidget);
      final ids = [...access.requests.keys];
      await press(t, at('answer-cancel-${ids.first}'));
      await settleRows(t);
      expect(access.requests, isEmpty);
      expect(noticeText(t), '「会場の見積もりを頼む」を取り消しました。');
      expect(at('not-yet-$settled'), findsOneWidget);

      // 片方だけ先に受け取られていたら、もう片方だけを取り消し、直し方を伝える。
      await press(t, at('not-yet-$settled'));
      await settleRows(t);
      final [first, second] = [...access.requests.keys];
      access.accept(first);
      await press(t, at('answer-cancel-$first'));
      await settleRows(t);
      expect(access.requests.keys, [first]);
      expect(noticeText(t), startsWith('2件のうち1件だけを取り消しました。'));
      expect(access.requests, isNot(contains(second)));
    });

    testWidgets('もとのメモが多いときは3件だけ並べ、残りがあることと開くところを出す', (t) async {
      final memos = [
        ConfirmSeed.doneMemo,
        ConfirmSeed.replyMemo,
        ConfirmSeed.unread,
        ConfirmSeed.candidate,
        ConfirmSeed.reading,
      ];
      await startConfirm(
        t,
        files: withConfirmItem(confirmVault(), ConfirmSeed.settled, {
          'hints': [
            for (final memo in memos)
              {
                'input_id': seedInput(memo.index),
                'quote': memo.text,
                'at': '2026-11-20T00:00:00.000Z',
              },
          ],
        }),
      );
      await press(t, at('confirm-group-done'));
      await settleRows(t);
      final entry = at('confirm-entry-$settled'),
          sources = find.descendant(of: entry, matching: at('confirm-source')),
          more = at('more-sources-$settled');
      expect(sources, findsNWidgets(3));
      expect(t.widget<HubLink>(more).label, 'もとのメモをほか2件見る');
      await press(t, more);
      await settleRows(t);
      expect(sources, findsNWidgets(5));
      expect(more, findsNothing);
    });

    testWidgets('「まだ決めていないこと」の行は、題と補足をまとめて押せて、同じ文のメモは繰り返さない', (t) async {
      const seeds = [
        Seed('壁の色をどうするか', kind: SeedKind.question),
        Seed('床の色をどうするか', kind: SeedKind.open, day: 2),
      ];
      await startNext(
        t,
        seeds,
        size: phone,
        change: (files) => {
          for (final MapEntry(:key, :value) in files.entries)
            key: value.replaceAll('もとのメモ1。床の色をどうするか', '床の色をどうするか。'),
        },
      );
      await openPage(t, 'review');
      if (at('confirm-group-open').evaluate().isEmpty) {
        await press(t, at('confirm-list-open'));
      }
      await press(t, at('confirm-group-open'));
      await settleRows(t);
      final entry = at('confirm-entry-${seedTag(seeds, 1)}'),
          head = find.descendant(
            of: entry,
            matching: find.byWidgetPredicate(
              (w) => w is HubTap && w.label == '床の色をどうするか、AI Context Hub',
            ),
          );
      expect(t.getSize(head).height, greaterThanOrEqualTo(48));
      // 補足（プロジェクト名）のところを押しても開く。
      await t.tap(
        find.descendant(of: head, matching: find.text('AI Context Hub')),
      );
      await settleRows(t);
      expect(at('pane-project'), findsOneWidget);
      await t.binding.handlePopRoute();
      await settleRows(t);
      final source = find.descendant(of: entry, matching: at('confirm-source'));
      expect(source, findsOneWidget);
      final shown = t
          .widgetList<RichText>(
            find.descendant(of: source, matching: find.byType(RichText)),
          )
          .map((w) => w.text.toPlainText())
          .join();
      expect(shown, startsWith('もとのメモ'));
      expect(shown, isNot(contains('床の色')));
    });

    testWidgets('縦に長い画面でも、問いと答えが離れすぎない', (t) async {
      await startConfirm(t, size: const Size(390, 1800));
      final question = t.getRect(at('confirm-detail')).bottom,
          answer = t.getRect(at('confirm-later')).bottom;
      expect(answer - question, lessThan(500));
      expect(answer, lessThan(900));
    });

    testWidgets('種類の画面の題は、行の文と同じ左の位置にそろう', (t) async {
      await startConfirm(t);
      for (final group in ['done', 'open', 'someday']) {
        await press(t, at('confirm-group-$group'));
        await settleRows(t);
        final entry = find.byWidgetPredicate((w) {
          final key = w.key;
          return key is ValueKey<String> &&
              key.value.startsWith('confirm-entry-');
        });
        expect(
          t.getRect(at('confirm-group-title')).left,
          t
              .getRect(
                find
                    .descendant(
                      of: entry.first,
                      matching: find.byType(PhraseText),
                    )
                    .first,
              )
              .left,
          reason: group,
        );
        await press(t, at('confirm-group-back'));
        await settleRows(t);
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('「しばらく休む」は、残っているやることと、また始めるかを考える日を聞いてから、休みにする', (t) async {
      final (_, access) = await startConfirm(t);
      await decide(t, 'stall', 'stall-rest-garden');
      expect(find.text('「庭の手入れ」を休みにする'), findsOneWidget);
      // 聞くのは休むことだけで、ほかの状態は選ばせない。
      expect(at('project-status-done'), findsNothing);
      expect(find.text('残っている次の一手・まだ決めていないこと（1件）'), findsOneWidget);
      await t.tap(find.text('やめる'));
      await settleRows(t);
      expect(access.requests, isEmpty);
      expect(at('stall-rest-garden'), findsOneWidget);

      // 残っている1件を完了にして休む。
      await press(t, at('stall-rest-garden'));
      await settleRows(t);
      final tag = tagOf(ConfirmSeed.stalled);
      await press(t, at('project-status-choice-$tag'));
      await t.tap(find.text('完了にする').last);
      await settleRows(t);
      await press(t, at('project-status-submit'));
      await settleRows(t);
      expect(
        [for (final d in access.sent) d.meta['operation']],
        ['item-resolution', 'project-status'],
      );
      expect(request(access), containsPair('status', 'paused'));
      expect(noticeText(t), '残っていた1件を片付けて、「庭の手入れ」を休みにしました。');
      expect(text(t, 'confirm-group-done'), 'ぜんぶ見ました。');
      expect(
        find.byWidgetPredicate((w) => w is PhraseText && w.data == '休みにした'),
        findsOneWidget,
      );
      // 1回で、2つとも取り消せる。
      await press(t, at('answer-cancel-${access.requests.keys.first}'));
      await settleRows(t);
      expect(access.requests, isEmpty);
      expect(at('stall-rest-garden'), findsOneWidget);
    });

    testWidgets('休んでいるプロジェクトの「終わりにする」は、「いつかやる」の画面でも、残りと締めのひとことを聞いてから送る', (
      t,
    ) async {
      final (_, access) = await startConfirm(t);
      // 「確認」と「いつかやる」の画面で、同じ操作は同じ名前にする。
      List<String> labels(String id) => [
        for (final b
            in t
                .widgetList<Text>(
                  find.descendant(of: at(id), matching: find.byType(Text)),
                )
                .map((w) => w.data!))
          if (b != '小冊子' && b != 'あとで' && b != '開く' && !b.contains('・')) b,
      ];
      await decide(t, 'someday', 'someday-drop-$zine');
      expect(find.text('「小冊子」を終わりにする'), findsOneWidget);
      expect(at('project-status-paused'), findsNothing);
      expect(at('project-status-note-field'), findsOneWidget);
      await t.tap(find.text('やめる'));
      await settleRows(t);
      expect(access.requests, isEmpty);
      expect(at('someday-drop-$zine'), findsOneWidget);
      final asked = labels('confirm-entry-$zine');

      await openPage(t, 'someday');
      await openRow(t, at('someday-$zine'));
      for (final name in ['また始める', 'まだ休む', '終わりにする']) {
        expect(asked, contains(name));
        expect(
          find.descendant(of: at('someday-actions'), matching: find.text(name)),
          findsOneWidget,
          reason: name,
        );
      }
      await tapShown(t, at('pane-someday-drop'));
      await settleRows(t);
      expect(find.text('「小冊子」を終わりにする'), findsOneWidget);
      await t.enterText(at('project-status-note-field'), '3号まで出せた');
      await press(t, at('project-status-submit'));
      await settleRows(t);
      expect(
        request(access),
        allOf(
          containsPair('operation', 'project-status'),
          containsPair('project_id', 'zine'),
          containsPair('status', 'done'),
        ),
      );
      expect(access.sent.single.body, contains('3号まで出せた'));
    });

    testWidgets('期日のある行だけのプロジェクトは、「次の一手なし」と言わず、プロジェクトの画面で見せる', (t) async {
      await startNext(
        t,
        [Seed('苗を注文する', project: 'garden', marks: dueMark('2026-11-05'))],
        projects: {
          'garden': (title: '庭の手入れ', moved: '2026-11-01T09:00:00+09:00'),
        },
      );
      await openPage(t, 'review');
      await press(t, at('confirm-group-stall'));
      await settleRows(t);
      final entry = at('confirm-entry-garden');
      expect(
        find.descendant(of: entry, matching: find.textContaining('次の一手 1件')),
        findsOneWidget,
      );
      expect(at('stall-next-garden'), findsNothing);
      await press(t, at('stall-open-garden'));
      await settleRows(t);
      expect(topTitle(t), 'プロジェクト');
      expect(t.widget<PhraseText>(at('project-title')).data, '庭の手入れ');
    });

    testWidgets('「次の一手を見る」は、そのプロジェクトの行を見せる', (t) async {
      await startConfirm(t);
      await decide(t, 'stall', 'stall-next-garden');
      expect(topTitle(t), '次の一手');
      expect(at('next-stale-garden'), findsOneWidget);
      expect(
        t.getTopLeft(at('next-stale-garden')).dy,
        lessThan(t.view.physicalSize.height),
      );
    });
  });

  for (final width in [390.0, 960.0, 1280.0]) {
    testWidgets('残りの件数は、画面の幅によらず左の並びか下のタブにも出す（${width.toInt()}幅）', (t) async {
      final handle = t.ensureSemantics();
      final (c, _) = await startConfirm(t, size: Size(width, 900));
      expect(c.confirmCount, 9);
      expect(text(t, 'badge-review'), '9');
      // 印だけに縮めた並びでも、読み上げでは名前と件数を伝える。
      expect(find.bySemanticsLabel('確認、9件'), findsOneWidget);
      await answer(t, 'retry');
      expect(text(t, 'badge-review'), '8');
      expect(find.bySemanticsLabel('確認、8件'), findsOneWidget);
      handle.dispose();
    });
  }

  group('狭い画面', () {
    testWidgets('文字を大きくしても、「使う場所」は名前が読める幅にする', (t) async {
      t.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      await startConfirm(t, size: phone);
      await press(t, at('confirm-list-open'));
      await settleRows(t);
      await press(t, at('confirm-group-policy'));
      await settleRows(t);
      final place = find.byWidgetPredicate(
        (w) => switch (w.key) {
          ValueKey(:final String value) => value.startsWith('policy-place-'),
          _ => false,
        },
      );
      expect(t.getSize(place.first).width, greaterThan(300));
    });

    testWidgets('折り返した答えのボタンは、上下に間を空ける', (t) async {
      t.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      await startConfirm(t, size: const Size(360, 844));
      await press(t, at('confirm-list-open'));
      await settleRows(t);
      await press(t, at('confirm-group-check'));
      await settleRows(t);
      final rects = [
        for (final e in find.byType(OutlinedButton).evaluate())
          t.getRect(find.byWidget(e.widget)),
      ];
      expect(rects.length, greaterThan(1));
      expect(
        rects.map((r) => r.top).toSet().length,
        greaterThan(1),
        reason: '折り返している',
      );
      for (final (i, a) in rects.indexed) {
        for (final b in rects.skip(i + 1)) {
          expect(a.inflate(3.9).overlaps(b.inflate(3.9)), isFalse);
        }
      }
    });

    testWidgets('カードを画面いっぱいに出し、まとめて見るものは下の1行から開いて、順に戻れる', (t) async {
      final (_, access) = await startConfirm(t, size: phone);
      Future<void> back() async {
        await t.binding.handlePopRoute();
        await settleRows(t);
      }

      expect(at('confirm-card'), findsOneWidget);
      expect(at('confirm-groups'), findsNothing);
      await press(t, at('confirm-list-open'));
      await settleRows(t);
      expect(at('confirm-card'), findsNothing);
      expect(at('confirm-groups'), findsOneWidget);
      await decide(t, 'done', 'settled-${tagOf(ConfirmSeed.settled)}');
      expect(access.requests, hasLength(1));
      expect(at('confirm-group-done'), findsOneWidget);

      // 種類の画面 → 一覧 → カード → 「今日」。
      await back();
      expect(at('confirm-group-title'), findsNothing);
      expect(at('confirm-group-done'), findsNothing);
      expect(at('confirm-groups'), findsOneWidget);
      await showInNext(t, at('confirm-answers'));
      expect(at('confirm-answers'), findsOneWidget);
      await back();
      expect(at('confirm-card'), findsOneWidget);
      expect(at('confirm-groups'), findsNothing);
      await back();
      expect(topTitle(t), '今日');
    });

    testWidgets('全部うしろへ回すと一覧になり、もう一度見ると、カードから始まる', (t) async {
      await startConfirm(t, size: phone);
      for (var i = 0; i < 9; i++) {
        expect(at('confirm-card'), findsOneWidget);
        await answer(t, 'later');
      }
      expect(at('confirm-card'), findsNothing);
      expect(text(t, 'confirm-seen'), 'ひととおり見ました。');
      expect(at('confirm-groups'), findsOneWidget);
      await press(t, at('confirm-again'));
      await settleRows(t);
      expect(at('confirm-card'), findsOneWidget);
      expect(text(t, 'confirm-kind'), 'AIが読めなかったメモ');
    });
  });
}

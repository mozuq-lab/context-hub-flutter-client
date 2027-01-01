import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/intake_features.dart'
    show unassignedScope;
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/ui/hub/hub_view.dart' show HubViewState;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'nav_helpers.dart';
import 'next_access.dart';
import 'next_vault.dart';

String _day(int days) => addScheduleDays(hubToday(), days);

const _tab = LogicalKeyboardKey.tab,
    _enter = LogicalKeyboardKey.enter,
    _up = LogicalKeyboardKey.arrowUp,
    _down = LogicalKeyboardKey.arrowDown,
    _left = LogicalKeyboardKey.arrowLeft,
    _right = LogicalKeyboardKey.arrowRight;

Future<void> _key(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

/// 「次の一手」を、キーボードだけで使えることと、読み上げで分かることを確かめる。
void main() {
  final mac = TargetPlatformVariant.only(TargetPlatform.macOS);
  final seeds = [
    Seed('期日のもの一', marks: dueMark(_day(1))),
    Seed('期日のもの二', marks: dueMark(_day(2))),
    Seed('期日のもの三', marks: dueMark(_day(3))),
    for (var i = 0; i < 12; i++) Seed('庭の行$i', project: 'garden'),
    for (var i = 0; i < 3; i++) Seed('未定の行$i', project: unassignedScope),
    for (var i = 0; i < 4; i++)
      Seed('読み取り$i', kind: SeedKind.summary, day: 9 - i),
  ];
  final projects = {
    'garden': (title: '庭の手入れ', moved: '${_day(-2)}T09:00:00+09:00'),
  };
  String row(int index) => 'next-row-${seedTag(seeds, index)}';
  String ring(int index) => 'resolve-${seedTag(seeds, index)}';
  // 候補（読み取り0〜3）は[candidate]番目から。丸と「やらない」。
  const candidate = 18, size = Size(1280, 1400);
  String take(int index) =>
      'take-action-${digest('${seedInput(index)}\n${seeds[index].text}').substring(0, 12)}';
  String done(int index) => 'candidate-done-${seedTag(seeds, index)}';
  String drop(int index) => 'candidate-drop-${seedTag(seeds, index)}';

  group('Tabと矢印', () {
    testWidgets('Tabはまとまりごとに1回だけ止まり、右の欄まで少ない回数で届く', (tester) async {
      await startNext(tester, seeds, size: size, projects: projects);
      await openNextRow(tester, seedTag(seeds, 0));
      await focusOn(tester, row(0));
      var presses = 0;
      while (!focusedIn('next-pane') && presses < 20) {
        await _key(tester, _tab);
        presses++;
      }
      // 期日・庭の手入れ・プロジェクト未定と、畳んだ残りを通って、右の欄へ移る。
      expect(presses, lessThanOrEqualTo(6));
      expect(focusedIn('next-pane'), isTrue);
      expect(tester.takeException(), isNull);
    }, variant: mac);

    testWidgets('上下は同じ縦の並びを、左右は同じ行の隣と右の欄を行き来する', (tester) async {
      await startNext(tester, seeds, size: size, projects: projects);
      await openNextRow(tester, seedTag(seeds, 0));
      await focusOn(tester, ring(0));
      await _key(tester, _down);
      expect(focusedIn(ring(1)), isTrue);
      await _key(tester, _down);
      expect(focusedIn(ring(2)), isTrue);
      // まとまりの見出しを通って、次のまとまりの丸へ移る。
      for (var i = 0; i < 2 && !focusedIn(ring(3)); i++) {
        await _key(tester, _down);
      }
      expect(focusedIn(ring(3)), isTrue);
      await _key(tester, _right);
      expect(focusedIn(row(3)) && !focusedIn(ring(3)), isTrue);
      await _key(tester, _down);
      expect(focusedIn(row(4)) && !focusedIn(ring(4)), isTrue);
      await _key(tester, _up);
      expect(focusedIn(row(3)) && !focusedIn(ring(3)), isTrue);
      await _key(tester, _right);
      expect(focusedIn('today-hover-${seedTag(seeds, 3)}'), isTrue);
      await _key(tester, _right);
      expect(focusedIn('next-pane'), isTrue);
      // 右の欄からは、開いている行の文へ戻る。
      for (var i = 0; i < 4 && focusedIn('next-pane'); i++) {
        await _key(tester, _left);
      }
      expect(focusedIn(row(0)) && !focusedIn(ring(0)), isTrue);
      expect(tester.takeException(), isNull);
    }, variant: mac);

    testWidgets('候補の一覧では、丸からは次の丸へ、文からは「もう済んでいる」を通って次の文へ、「やらない」へは右へ動く', (
      tester,
    ) async {
      final (_, access) = await startNext(
        tester,
        seeds,
        size: size,
        projects: projects,
      );
      await openCandidates(tester);
      await focusOn(tester, take(candidate));
      await _key(tester, _down);
      expect(focusedIn(take(candidate + 1)), isTrue);
      await _key(tester, _up);
      expect(focusedIn(take(candidate)), isTrue);
      await _key(tester, _right);
      expect(focusedIn(row(candidate)) && !focusedIn(take(candidate)), isTrue);
      await _key(tester, _down);
      expect(focusedIn(done(candidate)), isTrue);
      await _key(tester, _right);
      expect(focusedIn(drop(candidate)), isTrue);
      await _key(tester, _down);
      expect(
        focusedIn(row(candidate + 1)) &&
            !focusedIn(take(candidate + 1)) &&
            !focusedIn(drop(candidate + 1)),
        isTrue,
      );
      expect(access.requests, isEmpty);
      expect(tester.takeException(), isNull);
    }, variant: mac);

    testWidgets('書いている間に、前に開いていた行が画面に出てきても、入力を奪わない', (tester) async {
      await startNext(
        tester,
        seeds,
        size: const Size(1280, 400),
        projects: projects,
      );
      const last = candidate - 1;
      await openNextRow(tester, seedTag(seeds, last));
      await focusOn(tester, 'pane-close');
      final list = Scrollable.of(tester.element(find.byKey(Key(row(last)))))
          .position;
      list.jumpTo(0);
      await tester.pumpAndSettle();
      // 開いていた行は、画面から離れて組み立てられていない。
      expect(find.byKey(Key(row(last))), findsNothing);
      await _key(tester, LogicalKeyboardKey.escape);
      expect(find.byKey(const Key('pane-close')), findsNothing);
      final field = find.byKey(const Key('next-quick-add'));
      await tester.tap(field);
      await tester.enterText(field, '書いている途中');
      await tester.pumpAndSettle();
      list.jumpTo(list.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(find.byKey(Key(row(last))), findsOne);
      expect(focusedIn('next-quick-add'), isTrue);
      expect(tester.takeException(), isNull);
    }, variant: mac);

    testWidgets('Androidの広い画面で、右の欄を開いていても、PageDown・PageUpでまん中の一覧を送る', (
      tester,
    ) async {
      await startNext(
        tester,
        seeds,
        size: const Size(1280, 500),
        projects: projects,
      );
      await openNextRow(tester, seedTag(seeds, 0));
      final list = Scrollable.of(tester.element(find.byKey(Key(row(0)))))
          .position;
      list.jumpTo(0);
      await _key(tester, LogicalKeyboardKey.pageDown);
      expect(tester.takeException(), isNull);
      expect(list.pixels, greaterThan(100));
      await _key(tester, LogicalKeyboardKey.pageUp);
      expect(tester.takeException(), isNull);
      expect(list.pixels, 0);
    });

    testWidgets('畳んだまとまりを開いたら、↓で中へ入り、Tabでは1回でまとまりを出る', (tester) async {
      final resting = [
        const Seed('ふつうの行'),
        for (var i = 0; i < 4; i++)
          Seed('休ませている行$i', marks: dueMark(_day(9), review: _day(4))),
      ];
      await startNext(tester, resting, size: const Size(760, 1400));
      bool inside() => [
        for (final (i, _) in resting.indexed)
          if (i > 0) 'next-row-${seedTag(resting, i)}',
      ].any(focusedIn);
      await focusOn(tester, 'next-resting');
      await _key(tester, _enter);
      expect(focusedIn('next-resting'), isTrue);
      await _key(tester, _down);
      expect(focusedIn('next-row-${seedTag(resting, 1)}'), isTrue);
      await _key(tester, _down);
      expect(focusedIn('next-row-${seedTag(resting, 2)}'), isTrue);
      await _key(tester, _tab);
      expect(inside() || focusedIn('next-resting'), isFalse);
      expect(tester.takeException(), isNull);
    }, variant: mac);
  });

  group('Enter', () {
    testWidgets('丸で完了にした後は同じ行の文に止まり、続けて押しても別の行は完了にしない', (tester) async {
      final (_, access) = await startNext(
        tester,
        seeds,
        size: size,
        projects: projects,
      );
      // 前に止まっていた丸へ戻らないことを確かめるため、別の丸を通っておく。
      await focusOn(tester, ring(0));
      await focusOn(tester, ring(4));
      await _key(tester, _enter);
      expect(access.sent.single.meta['item_key'], seedKey(seeds, 4));
      expect(focusedIn(row(4)) && !focusedIn(ring(4)), isTrue);
      await _key(tester, _enter);
      expect(access.requests, hasLength(1));
      // 少し間をあけた2回目は、同じ行を開く。
      await settleRows(tester);
      await _key(tester, _enter);
      expect(access.requests, hasLength(1));
      expect(find.byKey(const Key('pane-close')), findsOne);
      expect(tester.takeException(), isNull);
    }, variant: mac);

    testWidgets('丸でEnterを押し続けても、1件だけ完了にする', (tester) async {
      final (_, access) = await startNext(
        tester,
        seeds,
        size: size,
        projects: projects,
      );
      await focusOn(tester, ring(1));
      await focusOn(tester, ring(5));
      await tester.sendKeyDownEvent(_enter);
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 80));
        await tester.sendKeyRepeatEvent(_enter);
      }
      await tester.sendKeyUpEvent(_enter);
      await tester.pumpAndSettle();
      expect(access.requests, hasLength(1));
      expect(tester.takeException(), isNull);
    }, variant: mac);

    testWidgets('右の欄をEscか「閉じる」で閉じると、開いていた行へ戻る', (tester) async {
      await startNext(tester, seeds, size: size, projects: projects);
      for (final close in [LogicalKeyboardKey.escape, _enter]) {
        await openNextRow(tester, seedTag(seeds, 1));
        await focusOn(tester, 'pane-close');
        await _key(tester, close);
        expect(find.byKey(const Key('pane-done')), findsNothing);
        expect(
          focusedIn(row(1)) && !focusedIn(ring(1)),
          isTrue,
          reason: close.keyLabel,
        );
      }
      expect(tester.takeException(), isNull);
    }, variant: mac);

    for (final (name, step) in [
      ('期日を選んだ', 'pane-due'),
      ('完了にした', 'pane-done'),
    ]) {
      testWidgets('右の欄で$name後は「閉じる」に止まり、Enterで開いていた行へ戻る', (tester) async {
        final (_, access) = await startNext(
          tester,
          seeds,
          size: size,
          projects: projects,
        );
        await openNextRow(tester, seedTag(seeds, 1));
        // 前に別の行の丸に止まっていても、そこへは戻らない。
        await focusOn(tester, ring(4));
        await focusOn(tester, step);
        await _key(tester, _enter);
        if (step == 'pane-due') {
          await focusOn(tester, 'pane-due-${_day(0)}');
          await _key(tester, _enter);
        }
        expect(access.requests, hasLength(1));
        expect(focusedIn('pane-close'), isTrue);
        // 続けて押した分では閉じない。
        await _key(tester, _enter);
        expect(focusedIn('pane-close'), isTrue);
        await settleRows(tester);
        await _key(tester, _enter);
        expect(find.byKey(const Key('pane-close')), findsNothing);
        expect(focusedIn(row(1)) && !focusedIn(ring(1)), isTrue);
        expect(access.requests, hasLength(1));
        expect(tester.takeException(), isNull);
      }, variant: mac);
    }

    testWidgets('候補の「ほかの操作」は、押すと開き、もう一度押すと畳む。止まるところは変わらない', (tester) async {
      await startNext(tester, seeds, size: size, projects: projects);
      await openCandidates(tester);
      await openNextRow(tester, seedTag(seeds, candidate));
      final more = 'item-more-${seedTag(seeds, candidate)}',
          choices = find.byKey(const Key('pane-more-choices'));
      await focusOn(tester, more);
      for (final (label, shown) in [
        ('ほかの操作を閉じる', findsOne),
        ('ほかの操作', findsNothing),
      ]) {
        await settleRows(tester);
        await _key(tester, _enter);
        expect(choices, shown);
        expect(find.text(label), findsOne);
        expect(focusedIn(more), isTrue);
      }
      expect(tester.takeException(), isNull);
    }, variant: mac);

    testWidgets('下から出る面で片付けた後は、前に止まっていた別の候補の「やらない」へ戻らない', (tester) async {
      final (_, access) = await startNext(
        tester,
        seeds,
        size: const Size(700, 1000),
        projects: projects,
      );
      await openCandidates(tester);
      await focusOn(tester, drop(candidate));
      await openNextRow(tester, seedTag(seeds, candidate + 1));
      await focusOn(tester, 'pane-drop');
      await _key(tester, _enter);
      expect(access.requests, hasLength(1));
      expect(find.byKey(const Key('next-sheet')), findsNothing);
      expect(focusedIn(row(candidate)) && !focusedIn(drop(candidate)), isTrue);
      await tester.pump(HubViewState.shiftHold);
      await _key(tester, _enter);
      expect(access.requests, hasLength(1));
      expect(tester.takeException(), isNull);
    }, variant: mac);

    for (final where in ['丸', '文']) {
      testWidgets('$whereに止まっている行が、ほかの端末で片付いて消えたら、次の行の文に止まる', (tester) async {
        // 項目の名前は並べた順で決まるので、消す行は見本の最後に置き、期日で先頭に並べる。
        final before = [
          for (var i = 1; i < 4; i++) Seed('残る行$i', marks: dueMark(_day(i))),
          Seed('片付く行', marks: dueMark(_day(0))),
        ];
        final (c, access) = await startNext(tester, before, size: size);
        await focusOn(tester, 'resolve-${seedTag(before, 3)}');
        if (where == '文') await _key(tester, _right);
        access.files = nextVault(before.sublist(0, 3));
        expect(await c.refreshQuietly(), isTrue);
        await tester.pumpAndSettle();
        expect(find.text('片付く行'), findsNothing);
        final next = seedTag(before, 0);
        expect(
          focusedIn('next-row-$next') && !focusedIn('resolve-$next'),
          isTrue,
        );
        await tester.pump(HubViewState.shiftHold);
        await _key(tester, _enter);
        expect(access.requests, isEmpty);
        expect(find.byKey(const Key('pane-close')), findsOne);
        expect(tester.takeException(), isNull);
      }, variant: mac);
    }

    testWidgets('右の欄からキーで開いた画面では、そのまま文を書ける', (tester) async {
      await startNext(tester, seeds, size: size, projects: projects);
      await openNextRow(tester, seedTag(seeds, 0));
      await focusOn(tester, 'pane-note');
      await _key(tester, _enter);
      expect(find.byKey(const Key('write-box')), findsOne);
      expect(
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<EditableText>(),
        isNotNull,
      );
      expect(tester.takeException(), isNull);
    }, variant: mac);

    testWidgets('候補を「やらない」にすると次の候補へ移り、最後の1件なら画面の先頭へ戻る', (tester) async {
      final few = [
        const Seed('自分の行動'),
        const Seed('読み取り一', kind: SeedKind.summary, day: 9),
        const Seed('読み取り二', kind: SeedKind.summary, day: 8),
      ];
      final (_, access) = await startNext(tester, few, size: size);
      await openCandidates(tester);
      await focusOn(tester, 'candidate-drop-${seedTag(few, 1)}');
      await _key(tester, _enter);
      expect(access.requests, hasLength(1));
      expect(focusedIn('next-row-${seedTag(few, 2)}'), isTrue);
      expect(focusedIn('candidate-drop-${seedTag(few, 2)}'), isFalse);
      await tester.pump(const Duration(seconds: 1));
      await focusOn(tester, 'candidate-drop-${seedTag(few, 2)}');
      await _key(tester, _enter);
      expect(access.requests, hasLength(2));
      expect(focusedIn('confirm-group-back'), isTrue);
      expect(tester.takeException(), isNull);
    }, variant: mac);
  });

  group('読み上げ', () {
    SemanticsNode? named(WidgetTester tester, String label) {
      SemanticsNode? found;
      void walk(SemanticsNode node) {
        if (node.label == label && !node.isInvisible) found ??= node;
        node.visitChildren((child) {
          walk(child);
          return true;
        });
      }

      walk(
        tester
            .binding
            .renderViews
            .first
            .owner!
            .semanticsOwner!
            .rootSemanticsNode!,
      );
      return found;
    }

    testWidgets('「＋」は、書いてあるかどうかで名前が変わり、くわしく足す入口とは分けて読む', (tester) async {
      final semantics = tester.ensureSemantics();
      await startNext(tester, seeds, size: size, projects: projects);
      final write = named(tester, '文を書く（次の一手を足す）');
      expect(write, isNotNull);
      expect(write!.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
      expect(named(tester, 'くわしく足す（期日やプロジェクトを付ける）'), isNotNull);
      await tester.enterText(find.byKey(const Key('next-quick-add')), '電池を買う');
      await tester.pumpAndSettle();
      expect(named(tester, '文を書く（次の一手を足す）'), isNull);
      expect(named(tester, '書いた文を足す'), isNotNull);
      semantics.dispose();
      expect(tester.takeException(), isNull);
    });

    testWidgets('止まっている行を、読み上げでも「止まっている」と伝える', (tester) async {
      final semantics = tester.ensureSemantics();
      await startNext(tester, seeds, size: size, projects: projects);
      await focusOn(tester, ring(0));
      final focused = <SemanticsNode>[];
      void walk(SemanticsNode node) {
        if (node.flagsCollection.isFocused.toBoolOrNull() ?? false) {
          focused.add(node);
        }
        node.visitChildren((child) {
          walk(child);
          return true;
        });
      }

      walk(
        tester
            .binding
            .renderViews
            .first
            .owner!
            .semanticsOwner!
            .rootSemanticsNode!,
      );
      expect(focused.where((n) => n.label.contains('期日のもの一')), isNotEmpty);
      semantics.dispose();
      expect(tester.takeException(), isNull);
    }, variant: mac);
  });
}

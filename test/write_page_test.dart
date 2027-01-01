import 'dart:async';

import 'package:context_hub_client/ai/guided_services.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/guided.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/dialogs/capture_dialog.dart'
    show WriteWay;
import 'package:context_hub_client/ui/guided_form.dart' show putBackThinking;
import 'package:context_hub_client/ui/look/buttons.dart' show HubSegments;
import 'package:context_hub_client/ui/look/select.dart' show HubSelect;
import 'package:context_hub_client/ui/undo.dart' show keptNotice, wordsKept;
import 'package:context_hub_client/ui/write_parts.dart' show WriteNote;
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';

import 'confirm_page_test.dart' show at;
import 'guided_test.dart'
    show FakeModel, MemorySecrets, question, recordSummary;
import 'nav_helpers.dart';
import 'next_access.dart';
import 'next_vault.dart';

/// 「書く」の3つの書き方（メモ・やること・AIと考える）と、その切り替え。書いた文が、閉じても、失敗しても、取り消しても、
/// 残ることを確かめる。

const _seeds = [Seed('一つ目')], _project = 'context-hub';

typedef _App = ({HubController c, SeedAccess access, FakeModel model});

/// 見本の行[seeds]を、偽のAIと鍵を付けて開く。[using]は、前に開いたときの端末の状態を引き継ぐとき。
Future<_App> _start(
  WidgetTester t, {
  Size size = const Size(1280, 1000),
  List<Seed> seeds = _seeds,
  SeedAccess? using,
}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  final access = using ?? SeedAccess(nextVault(seeds)),
      model = FakeModel(),
      c = HubController(
        access,
        sampleLoader: () async => access.files,
        guided: GuidedServices(
          model: model,
          secrets: MemorySecrets()..value = 'sk-ant-test-key-0000000000',
        ),
      );
  addTearDown(() {
    c.dispose();
    t.view.resetPhysicalSize();
    t.view.resetDevicePixelRatio();
  });
  await t.pumpWidget(ContextHubApp(controller: c));
  await t.pumpAndSettle();
  await c.useSample();
  await t.pumpAndSettle();
  return (c: c, access: access, model: model);
}

/// いまの端末の状態と依頼の写し（ここでアプリが終わったことにする）。
SeedAccess _copyOf(SeedAccess access) => SeedAccess(access.files)
  ..states.addAll(access.states)
  ..requests.addAll(access.requests);

/// アプリが終わった[left]のところから、開き直す。
Future<_App> _reopen(WidgetTester t, SeedAccess left) async {
  await t.pumpWidget(const SizedBox());
  return _start(t, using: left);
}

/// [access]に書いた依頼の文（書いた順）。
List<String> _sentTexts(SeedAccess access) => [
  for (final sent in access.sent) sent.body.trim(),
];

String _typed(WidgetTester t) =>
    t.widget<TextField>(at('memo-text')).controller!.text;

Future<void> _write(WidgetTester t, String text) async {
  await t.enterText(at('memo-text'), text);
  await t.pumpAndSettle();
}

/// いまの書き方。
WriteWay _way(WidgetTester t) =>
    t.widget<HubSegments<WriteWay>>(at('write-ways')).selected;

bool _can(WidgetTester t, String button) =>
    t.widget<FilledButton>(at(button)).onPressed != null;

/// 選ぶ欄[field]で、いま選んであるもの。
String _chosen(WidgetTester t, String field) =>
    t.widget<HubSelect<String>>(at(field)).value;

Finder _action(String label) =>
    find.descendant(of: find.byType(SnackBar), matching: find.text(label));

/// 下の知らせの操作[label]を押す。
Future<void> _act(WidgetTester t, String label) async {
  await t.tap(_action(label));
  await settleRows(t);
}

/// 「取り消す」を押し、依頼を消した後の読み直しを待つ間に、アプリが終わる。そのときの端末の状態から開き直す。
Future<_App> _endWhileUndoing(WidgetTester t, SeedAccess access) async {
  access
    ..reads = 0
    ..delay = const Duration(seconds: 1);
  await t.tap(_action('取り消す'));
  await passTime(t, const Duration(milliseconds: 1500));
  // 何件送っていても、消す前と、消した後に1回ずつ読む。
  expect(access.requests, isEmpty);
  expect(access.reads, 2);
  final left = _copyOf(access);
  access.delay = Duration.zero;
  await settleRows(t);
  expect(access.reads, 2);
  return _reopen(t, left);
}

void main() {
  testWidgets(
    '書き方を替えても、文とプロジェクトは残り、ボタンと下に出すものだけが替わる',
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.android,
    }),
    (t) async {
      final (:c, :access, model: _) = await _start(
        t,
        size: defaultTargetPlatform == TargetPlatform.macOS
            ? const Size(1280, 832)
            : const Size(390, 844),
      );
      await openWrite(t);
      expect(_way(t), WriteWay.memo);
      await _write(t, '見取り図を描く');
      await press(t, at('memo-project'));
      await t.tap(find.text(c.repository!.projects[_project]!.title).last);
      await t.pumpAndSettle();
      for (final (way, project, button, others) in const [
        (1, 'action-project', 'action-submit', ['save-memo', 'guided-start']),
        (2, 'guided-project', 'guided-start', ['save-memo', 'action-submit']),
        (0, 'memo-project', 'save-memo', ['action-submit', 'guided-start']),
        // 間を飛ばしても同じ。
        (2, 'guided-project', 'guided-start', ['save-memo', 'action-submit']),
        (1, 'action-project', 'action-submit', ['save-memo', 'guided-start']),
      ]) {
        await turnWrite(t, way);
        expect(_way(t), WriteWay.values[way]);
        expect(_typed(t), '見取り図を描く');
        expect(_chosen(t, project), _project);
        expect(_can(t, button), isTrue, reason: button);
        for (final other in others) {
          expect(at(other), findsNothing);
        }
      }
      // メモで選んだプロジェクトに、やることとして入る。
      await press(t, at('action-submit'));
      await settleRows(t);
      expect(at('memo-text'), findsNothing);
      expect(access.sent.single.meta, containsPair('project', _project));
    },
  );

  testWidgets('閉じたときの書き方と、選んだものが、次に開いたときに戻り、足したら消える', (t) async {
    final (c: _, :access, model: _) = await _start(t);
    final due = addScheduleDays(hubToday(), 20);
    await openWrite(t, 1);
    await _write(t, '花を買う\nリボンを選ぶ');
    await pickDue(t, due);
    final shown = dueShown(t);
    await openWriteMore(t);
    await press(t, at('action-effort-quick'));
    await closeWrite(t);
    expect(noticeText(t), keptNotice);
    await openWrite(t);
    expect(_way(t), WriteWay.action);
    expect(_typed(t), '花を買う\nリボンを選ぶ');
    expect(dueShown(t), shown);
    expect(at('write-tag-effort'), findsOneWidget);
    expect(
      t.widget<WriteNote>(at('draft-restored')).text,
      startsWith('書きかけの続きです'),
    );
    await press(t, at('action-submit'));
    await settleRows(t);
    expect(at('memo-text'), findsNothing);
    expect([for (final d in access.sent) d.body.trim()], ['花を買う', 'リボンを選ぶ']);
    // 足した後は、いつもの「メモ」から始まる。
    await openWrite(t);
    expect(_way(t), WriteWay.memo);
    expect(_typed(t), isEmpty);
    expect(at('draft-restored'), findsNothing);
  });

  testWidgets('書きかけの続きを保存している間も、確かめられなかったときも、前回の知らせを出さない', (t) async {
    final (c: _, :access, model: _) = await _start(t);
    await openWrite(t);
    await _write(t, '花を買う');
    await closeWrite(t);
    await openWrite(t);
    String? restored() => at('draft-restored').evaluate().isEmpty
        ? null
        : t.widget<WriteNote>(at('draft-restored')).text;
    expect(restored(), startsWith('書きかけの続きです'));
    access
      ..delay = const Duration(seconds: 1)
      ..unsure = true;
    await t.tap(at('save-memo'));
    await t.pump(const Duration(milliseconds: 100));
    expect(restored(), startsWith('書きかけの続きです'));
    access.delay = Duration.zero;
    await t.pump(const Duration(seconds: 1));
    await settleRows(t);
    // 確かめられなかったことは、下の知らせだけで伝える。
    expect(restored(), isNull);
    expect(at('memo-unsure'), findsOneWidget);
    // 閉じて、もう一度開いたときは、前回のことだと伝える。
    await closeWrite(t);
    await openWrite(t);
    expect(restored(), startsWith('前回、保存できたか確かめられないまま閉じた書きかけです'));
  });

  testWidgets('「書く」から足したやることをまとめて取り消すと、行と選んだものが「書く」に戻る', (t) async {
    final (c: _, :access, model: _) = await _start(t);
    await openWrite(t, 1);
    await _write(t, '花を買う\nリボンを選ぶ');
    await choose(t, 'action-due', 'action-due-7');
    final shown = dueShown(t);
    await press(t, at('action-submit'));
    await settleRows(t);
    expect(access.requests, hasLength(2));
    expect(noticeText(t), startsWith('次の一手に2件を足しました。'));
    await _act(t, '取り消す');
    expect(access.requests, isEmpty);
    expect(noticeText(t), '取り消しました。$wordsKept');
    await openWrite(t);
    expect(_way(t), WriteWay.action);
    expect(_typed(t), '花を買う\nリボンを選ぶ');
    expect(dueShown(t), shown);
  });

  testWidgets('取り消した後の読み直しを待つ間にアプリが終わっても、書いた文は「書く」に戻っている', (t) async {
    final (c: _, :access, model: _) = await _start(t);
    await openWrite(t);
    await _write(t, '庭の土を替える');
    await press(t, at('save-memo'));
    await settleRows(t);
    final (c: _, access: next, model: _) = await _endWhileUndoing(t, access);
    await openWrite(t);
    expect(_way(t), WriteWay.memo);
    expect(_typed(t), '庭の土を替える');
    // 分けて送ったメモは、全部をつないで戻す。
    await _write(t, '花を買う\n\n会場を探す\n\n手紙を書く');
    await openWriteMore(t);
    await tapShown(t, at('memo-split-send'));
    await press(t, at('memo-split-submit'));
    await settleRows(t);
    expect(next.requests, hasLength(3));
    final (c: _, access: last, model: _) = await _endWhileUndoing(t, next);
    await openWrite(t);
    expect(_typed(t), '花を買う\n\n会場を探す\n\n手紙を書く');
    // やることは、行と選んだものを戻す。
    await turnWrite(t, 1);
    await _write(t, '花を買う\nリボンを選ぶ\n手紙を書く');
    await choose(t, 'action-due', 'action-due-7');
    final shown = dueShown(t);
    await press(t, at('action-submit'));
    await settleRows(t);
    expect(last.requests, hasLength(3));
    await _endWhileUndoing(t, last);
    await openWrite(t);
    expect(_way(t), WriteWay.action);
    expect(_typed(t), '花を買う\nリボンを選ぶ\n手紙を書く');
    expect(dueShown(t), shown);
  });

  testWidgets('途中の1件を保存できたか確かめられなければ、閉じて知らせ、残りの行を書きかけに残す', (t) async {
    final (:c, :access, model: _) = await _start(t);
    await openWrite(t, 1);
    await _write(t, '花を買う\nリボンを選ぶ\n手紙を書く');
    access.afterWrite = () => access.full = true;
    await press(t, at('action-submit'));
    await settleRows(t);
    expect(access.requests, hasLength(1));
    expect(c.unconfirmed, hasLength(1));
    expect(at('memo-text'), findsNothing);
    expect(
      noticeText(t),
      allOf(
        contains('3件のうち1件を足しました。次の1件は、保存できたか確かめられません。'),
        contains('残りの1件は、まだ足していません。もう一度「書く」を開くと、続きから足せます。'),
      ),
    );
    await openWrite(t);
    expect(_way(t), WriteWay.action);
    expect(_typed(t), '手紙を書く');
    expect(
      t.widget<WriteNote>(at('lines-unsure')).text,
      '前に足そうとした「リボンを選ぶ」は、保存できたか確かめられていません。「反映待ち」で確かめてください。',
    );
    await closeWrite(t);
    // 保存できていないと確かめて破棄すると、前の行に戻り、もう一度足せる。
    access
      ..full = false
      ..afterWrite = null;
    await c.discardPending(c.unconfirmed.single.operationId);
    await t.pumpAndSettle();
    await openWrite(t);
    expect(_way(t), WriteWay.action);
    expect(_typed(t), 'リボンを選ぶ\n手紙を書く');
    expect(at('lines-unsure'), findsNothing);
    await press(t, at('action-submit'));
    await settleRows(t);
    expect(_sentTexts(access), ['花を買う', 'リボンを選ぶ', '手紙を書く']);
    await openWrite(t);
    expect(_typed(t), isEmpty);
    expect(_way(t), WriteWay.memo);
  });

  testWidgets('足している途中でアプリが終わっても、足した行はもう一度出さず、残りの行だけを戻す', (t) async {
    final (c: _, :access, model: _) = await _start(t);
    await openWrite(t, 1);
    await _write(t, '花を買う\nリボンを選ぶ\n手紙を書く');
    await choose(t, 'action-due', 'action-due-7');
    final shown = dueShown(t);
    await t.pump(const Duration(seconds: 1));
    // 1件ずつ書いたところ（読み返して確かめる前）で、アプリが終わる。
    final ends = <SeedAccess>[];
    access
      ..delay = const Duration(seconds: 1)
      ..afterWrite = () => ends.add(_copyOf(access));
    await t.tap(at('action-submit'));
    await passTime(t, const Duration(milliseconds: 1500));
    expect(ends, hasLength(3));
    expect(at('memo-text'), findsOneWidget);
    // 保存した後の読み直しを待つ間に、ホームへ戻って終わっても、同じ。
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await t.pump(const Duration(milliseconds: 100));
    ends.add(_copyOf(access));
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settleRows(t);

    for (final (i, rest) in ['リボンを選ぶ\n手紙を書く', '手紙を書く', '', ''].indexed) {
      final (:c, access: after, model: _) = await _reopen(t, ends[i]);
      await openWrite(t);
      expect(_typed(t), rest, reason: '${i + 1}件目');
      expect(_way(t), rest.isEmpty ? WriteWay.memo : WriteWay.action);
      if (rest.isNotEmpty) expect(dueShown(t), shown);
      expect(at('lines-unsure'), i < 3 ? findsOneWidget : findsNothing);
      if (i == 3) continue;
      // 書きかけの1件を確かめると、保存できている。残りを足すと、ちょうど3件になる。
      await closeWrite(t);
      expect((await c.confirm(c.unconfirmed.single.operationId)).saved, isTrue);
      await t.pumpAndSettle();
      await openWrite(t);
      expect(_typed(t), rest);
      expect(at('lines-unsure'), findsNothing);
      if (rest.isNotEmpty) {
        await press(t, at('action-submit'));
        await settleRows(t);
      }
      expect(_sentTexts(after), ['花を買う', 'リボンを選ぶ', '手紙を書く']);
    }
  });

  testWidgets('送る前にアプリが終わったら、書いた行をそのまま戻す', (t) async {
    final (c: _, :access, model: _) = await _start(t);
    await openWrite(t, 1);
    await _write(t, '花を買う\nリボンを選ぶ');
    await t.pump(const Duration(seconds: 1));
    access
      ..delay = const Duration(seconds: 1)
      ..noJournal = true;
    await t.tap(at('action-submit'));
    // 1件目を書く前に、行を控えてある。
    await passTime(t, const Duration(milliseconds: 500));
    final before = _copyOf(access);
    await passTime(t, const Duration(milliseconds: 600));
    final after = _copyOf(access);
    await settleRows(t);
    expect(access.requests, isEmpty);
    for (final left in [before, after]) {
      await _reopen(t, left);
      await openWrite(t);
      expect(_typed(t), '花を買う\nリボンを選ぶ');
      expect(_way(t), WriteWay.action);
      expect(at('lines-unsure'), findsNothing);
    }
  });

  testWidgets('書きかけのメモがあれば、足せなかった行とは混ぜず、メモを片付けた後に戻す', (t) async {
    final (:c, :access, model: _) = await _start(t);
    await openPage(t, 'next');
    await t.enterText(at('next-quick-add'), '花を買う');
    await t.pumpAndSettle();
    access.full = true;
    await press(t, at('next-quick-submit'));
    await settleRows(t);
    access.full = false;
    await openWrite(t);
    expect(at('lines-unsure'), findsOneWidget);
    await _write(t, '見取り図を描く');
    await closeWrite(t);
    await c.discardPending(c.unconfirmed.single.operationId);
    await t.pumpAndSettle();
    await openWrite(t);
    expect((_way(t), _typed(t)), (WriteWay.memo, '見取り図を描く'));
    expect(
      t.widget<WriteNote>(at('lines-held')).text,
      startsWith('足せなかったやることが、ほかに1件あります。'),
    );
    await press(t, at('save-memo'));
    await settleRows(t);
    await openWrite(t);
    expect((_way(t), _typed(t)), (WriteWay.action, '花を買う'));
    expect(at('lines-held'), findsNothing);
  });

  testWidgets('書きかけを残さない設定では、足せなかった行を端末のファイルに書かず、アプリを閉じるまで戻せる', (t) async {
    final (:c, :access, model: _) = await _start(t);
    await c.drafts.setEnabled(false);
    await openWrite(t, 1);
    await _write(t, '花を買う\nリボンを選ぶ\n手紙を書く');
    access.afterWrite = () => access.full = true;
    await press(t, at('action-submit'));
    await settleRows(t);
    access
      ..full = false
      ..afterWrite = null;
    for (final text in ['リボンを選ぶ', '手紙を書く']) {
      expect(access.states.values.where((v) => v.contains(text)), isEmpty);
    }
    await c.discardPending(c.unconfirmed.single.operationId);
    await t.pumpAndSettle();
    await openWrite(t);
    expect((_way(t), _typed(t)), (WriteWay.action, 'リボンを選ぶ\n手紙を書く'));
    await closeWrite(t);
    await press(t, at('write-lose'));
    await openWrite(t);
    expect(_typed(t), isEmpty);
  });

  testWidgets('足せなかった行は面に残り、直ったら、残りをまとめて足せる', (t) async {
    final (c: _, :access, model: _) = await _start(t);
    await openWrite(t, 1);
    await _write(t, '花を買う\nリボンを選ぶ');
    access.broken = true;
    await press(t, at('action-submit'));
    await settleRows(t);
    expect(access.requests, isEmpty);
    expect(
      t.widget<WriteNote>(at('action-failure')).text,
      '足せませんでした。Vaultを読めません。',
    );
    expect(_typed(t), '花を買う\nリボンを選ぶ');
    access.broken = false;
    await press(t, at('action-submit'));
    await settleRows(t);
    expect(access.requests, hasLength(2));
    expect(at('memo-text'), findsNothing);
  });

  testWidgets('保存した後の読み直しに失敗しても、読めるようになっていれば、次のメモを保存できる', (t) async {
    final (:c, :access, model: _) = await _start(t);
    Future<void> save(String text) async {
      await openWrite(t);
      await _write(t, text);
      await press(t, at('save-memo'));
      await settleRows(t);
      expect(at('memo-text'), findsNothing);
    }

    access.broken = true;
    await save('花を買う');
    expect(c.error, 'Vaultを読めません。');
    access.broken = false;
    await save('リボンを選ぶ');
    expect(access.requests, hasLength(2));
    expect(c.error, isNull);
  });

  testWidgets('書きかけを残さない設定では、閉じる前に確かめ、取り消した文は、次の1回だけ戻す', (t) async {
    final (:c, :access, model: _) = await _start(t);
    await c.drafts.setEnabled(false);
    await openWrite(t);
    await _write(t, '見取り図を描く');
    await closeWrite(t);
    await press(t, find.text('続きを書く'));
    expect(_typed(t), '見取り図を描く');
    await closeWrite(t);
    await press(t, at('write-lose'));
    expect(at('memo-text'), findsNothing);
    await openWrite(t);
    expect(_typed(t), isEmpty);
    await _write(t, '花を買う');
    await press(t, at('save-memo'));
    await settleRows(t);
    await _act(t, '取り消す');
    expect(access.requests, isEmpty);
    await openWrite(t);
    expect(_typed(t), '花を買う');
    await closeWrite(t);
    await press(t, at('write-lose'));
    await openWrite(t);
    expect(_typed(t), isEmpty);
  });

  testWidgets('プロジェクトを選ばずに書きかけた文は、プロジェクトの画面から開いても、なしのまま戻す', (t) async {
    await _start(t);
    // 書きかけがなければ、開いているプロジェクトにする。
    await openDirect(t, 'project:$_project');
    await press(t, at('project-write'));
    expect(_chosen(t, 'memo-project'), _project);
    await closeWrite(t);
    await openPage(t, 'home');
    await openWrite(t);
    await _write(t, '買うものを思い出した');
    expect(_chosen(t, 'memo-project'), isEmpty);
    await closeWrite(t);
    await openDirect(t, 'project:$_project');
    await press(t, at('project-write'));
    expect(_typed(t), '買うものを思い出した');
    expect(_chosen(t, 'memo-project'), isEmpty);
  });

  group('AIと考える', () {
    /// 「書く」に[seed]と書いて、問答を始める。
    Future<_App> begin(WidgetTester t, String seed) async {
      final app = await _start(t);
      await openWrite(t);
      await _write(t, seed);
      await turnWrite(t, 2);
      app.model.replies.addAll([
        question('何に迷っていますか？', ['順番', '範囲']),
        question('どちらが先？', ['A', 'B']),
        recordSummary(),
      ]);
      await press(t, at('guided-start'));
      expect(find.text('何に迷っていますか？'), findsOneWidget);
      // 始めたら、書く欄も切り替えも出さない。
      expect(at('memo-text'), findsNothing);
      expect(at('write-ways'), findsNothing);
      return app;
    }

    testWidgets('問答の途中で閉じると、きっかけの文を書きかけに残さず、続きは「AIと考える」に残る', (t) async {
      await begin(t, '発表の順番');
      await press(t, at('guided-option-0'));
      await closeWrite(t);
      expect(noticeText(t), '問答は、残してあります。「AIと考える」を開くと、続きから答えられます。');
      await openWrite(t);
      expect(_way(t), WriteWay.memo);
      expect(_typed(t), isEmpty);
      // 前の問答を続けても、いま書いている文は残る。
      await _write(t, '別のこと');
      await turnWrite(t, 2);
      expect(at('guided-resume'), findsOneWidget);
      await press(t, at('guided-resume-continue'));
      expect(find.text('どちらが先？'), findsOneWidget);
      await closeWrite(t);
      await openWrite(t);
      expect(_typed(t), '別のこと');
    });

    /// 1問答えて、まとめまで進める。
    Future<void> wrapUp(WidgetTester t) async {
      await press(t, at('guided-option-0'));
      expect(find.text('どちらが先？'), findsOneWidget);
      await press(t, at('guided-wrap'));
      expect(at('guided-summary'), findsOneWidget);
    }

    /// 「自分の言葉で答える」の欄に書いてある文。
    String answer(WidgetTester t) =>
        t.widget<TextField>(at('guided-other-text')).controller!.text;

    /// 「自分の言葉で答える」に[words]と書く。
    Future<void> say(WidgetTester t, String words) async {
      if (at('guided-other-text').evaluate().isEmpty) {
        await press(t, at('guided-other'));
      }
      await t.enterText(at('guided-other-text'), words);
      await t.pumpAndSettle();
    }

    testWidgets('自分の言葉で書きかけた答えは、閉じても、アプリが終わっても、続けるときに戻る', (t) async {
      final (c: _, :access, model: _) = await begin(t, '発表の順番');
      await say(t, 'まだ決めきれない');
      await closeWrite(t);
      await openWrite(t, 2);
      await press(t, at('guided-resume-continue'));
      expect(answer(t), 'まだ決めきれない');
      // 打ってから少したてば、閉じる前にアプリが終わっても残る。
      await say(t, 'まだ決めきれない。理由は3つ');
      await t.pump(const Duration(seconds: 1));
      final app = await _reopen(t, _copyOf(access));
      await openWrite(t, 2);
      await press(t, at('guided-resume-continue'));
      expect(answer(t), 'まだ決めきれない。理由は3つ');
      app.model.replies.add(question('どちらが先？', ['A', 'B']));
      await press(t, at('guided-other-send'));
      expect(
        app.model.prompts.last.turn,
        contains('何に迷っていますか？ → 「まだ決めきれない。理由は3つ」（自由入力）'),
      );
      // 答えた後の問いには、前の問いに書いた文を残さない。
      expect(find.text('どちらが先？'), findsOneWidget);
      expect(at('guided-other-text'), findsNothing);
      await press(t, at('guided-other'));
      expect(answer(t), isEmpty);
    });

    testWidgets('いくつか選ぶ問いで選びかけたものも、閉じて開き直すと戻る', (t) async {
      final (c: _, :access, :model) = await _start(t);
      model.replies.addAll([
        question('当てはまるものは？', ['順番', '範囲', '長さ'], multi: true),
        question('どちらが先？', ['A', 'B']),
      ]);
      await openWrite(t, 2);
      await _write(t, '発表の順番');
      await press(t, at('guided-start'));
      await press(t, at('guided-option-0'));
      await press(t, at('guided-option-2'));
      await closeWrite(t);
      // 端末のファイルが傷んでいて、問いにない選択肢が混ざっていたら、使わない。
      access.states['guided.json'] = access.states['guided.json']!.replaceFirst(
        '{"s":["順番","長さ"]}',
        '{"s":["順番","長さ","ほかの問い"]}',
      );
      await openWrite(t, 2);
      await press(t, at('guided-resume-continue'));
      expect(_can(t, 'guided-next'), isTrue);
      await press(t, at('guided-next'));
      expect(model.prompts.last.turn, contains('当てはまるものは？ → 順番、長さ（選択）'));
    });

    testWidgets('1つ前に戻ると、前に書いた答えを直せる。書きかけの答えは、消す前に聞く', (t) async {
      final (c: _, access: _, :model) = await begin(t, '発表の順番');
      await say(t, 'どちらも大事');
      await press(t, at('guided-other-send'));
      expect(find.text('どちらが先？'), findsOneWidget);
      // まだ何も書いていなければ、聞かずに戻る。
      await press(t, at('guided-back'));
      expect(find.text('何に迷っていますか？'), findsOneWidget);
      expect(answer(t), 'どちらも大事');
      model.replies.insert(0, question('どちらから？', ['A', 'B']));
      await say(t, 'どちらも大事。まず範囲');
      await press(t, at('guided-other-send'));
      expect(model.prompts.last.turn, contains('「どちらも大事。まず範囲」（自由入力）'));
      await say(t, 'Aだと思う');
      for (final link in ['guided-back', 'guided-unknown', 'guided-wrap']) {
        await press(t, at(link));
        expect(at('guided-confirm-action'), findsOneWidget, reason: link);
        await press(t, find.text('やめる'));
        expect(answer(t), 'Aだと思う', reason: link);
      }
      await press(t, at('guided-back'));
      await press(t, at('guided-confirm-action'));
      expect(find.text('何に迷っていますか？'), findsOneWidget);
      expect(answer(t), 'どちらも大事。まず範囲');
    });

    testWidgets('書きかけを残さない設定でも、前の問答を続けて保存したとき、書いていた別の文は次に開いたときに戻る', (t) async {
      final (:c, :access, model: _) = await begin(t, '発表の順番');
      await press(t, at('guided-option-0'));
      await closeWrite(t);
      await c.drafts.setEnabled(false);
      await openWrite(t);
      await _write(t, '別のこと');
      await turnWrite(t, 2);
      await press(t, at('guided-resume-continue'));
      await press(t, at('guided-wrap'));
      await press(t, at('guided-save'));
      await settleRows(t);
      expect(access.requests, hasLength(1));
      await openWrite(t);
      expect(_typed(t), '別のこと');
    });

    for (final (name, broken) in [
      ('残せない', (SeedAccess access) => access.noWrite),
      ('読めない', (SeedAccess access) => access.noRead),
    ]) {
      testWidgets('問答の状態を端末に$nameときは、閉じても、きっかけの文を書きかけに残す', (t) async {
        final (c: _, :access, model: _) = await _start(t);
        broken(access).add('guided.json');
        await openWrite(t);
        await _write(t, '発表の順番');
        await turnWrite(t, 2);
        await press(t, at('guided-start'));
        expect(at('memo-text'), findsNothing);
        expect(at('guided-error'), findsOneWidget);
        await closeWrite(t);
        broken(access).clear();
        await openWrite(t);
        expect(_way(t), WriteWay.think);
        expect(_typed(t), '発表の順番');
      });
    }

    testWidgets('ほかの読み込みと重なっても、終わるのを待って、まとめを保存する', (t) async {
      final (:c, :access, model: _) = await begin(t, '発表の順番');
      await wrapUp(t);
      access.delay = const Duration(milliseconds: 400);
      unawaited(c.reload());
      await t.pump(const Duration(milliseconds: 50));
      expect(c.loading, isTrue);
      await t.tap(at('guided-save'));
      await passTime(t, const Duration(seconds: 3));
      access.delay = Duration.zero;
      await settleRows(t);
      expect(at('guided-summary'), findsNothing);
      expect(access.requests, hasLength(1));
    });

    testWidgets('まとめを保存した後に状態を残せなくても、きっかけの文は書きかけに戻さない', (t) async {
      final (:c, :access, model: _) = await begin(t, '発表の順番');
      await press(t, at('guided-option-0'));
      await press(t, at('guided-wrap'));
      access.afterWrite = () => access.noWrite.add('guided.json');
      await press(t, at('guided-save'));
      await settleRows(t);
      expect(access.requests, hasLength(1));
      access.noWrite.clear();
      expect(await c.drafts.read(c.draftKey()!), isNull);
    });

    testWidgets('問答を破棄すると、きっかけの文が書く欄に戻る', (t) async {
      await begin(t, '発表の順番');
      await wrapUp(t);
      await press(t, at('guided-discard'));
      await press(t, at('guided-confirm-action'));
      expect(_way(t), WriteWay.think);
      expect(_typed(t), '発表の順番');
      await turnWrite(t, 0);
      expect(_can(t, 'save-memo'), isTrue);
      await closeWrite(t);
      await openWrite(t);
      expect(_typed(t), '発表の順番');
    });

    testWidgets('まとめの保存を取り消すと、問答の続きに戻る', (t) async {
      final (c: _, :access, model: _) = await begin(t, '発表の順番');
      await wrapUp(t);
      await t.enterText(at('guided-summary'), 'Aを先にする。');
      await t.pumpAndSettle();
      await press(t, at('guided-save'));
      await settleRows(t);
      expect(at('guided-summary'), findsNothing);
      expect(access.requests, hasLength(1));
      await _act(t, '取り消す');
      expect(access.requests, isEmpty);
      expect(noticeText(t), '取り消しました。問答は、「AIと考える」を開くと残っています。');
      await openWrite(t);
      expect(_way(t), WriteWay.memo);
      expect(_typed(t), isEmpty);
      await turnWrite(t, 2);
      await press(t, at('guided-resume-continue'));
      expect(
        t.widget<TextField>(at('guided-summary')).controller!.text,
        'Aを先にする。',
      );
      // 直して、もう一度保存できる。
      await press(t, at('guided-save'));
      await settleRows(t);
      expect(access.requests, hasLength(1));
      // 取り消した後の読み直しを待つ間にアプリが終わっても、問答は残っている。
      await _endWhileUndoing(t, access);
      await openWrite(t, 2);
      await press(t, at('guided-resume-continue'));
      expect(
        t.widget<TextField>(at('guided-summary')).controller!.text,
        'Aを先にする。',
      );
    });

    testWidgets('ほかの問答を始めた後に保存を取り消しても、いまの問答を消さず、まとめを「書く」に戻す', (t) async {
      final (:c, :access, model: _) = await begin(t, '発表の順番');
      await press(t, at('guided-option-0'));
      await closeWrite(t);
      final now = access.states['guided.json'];
      expect(now, contains('発表の順番'));
      final before = GuidedSession(
        id: '0f8fad5b-d9cb-469f-a165-70867728950e',
        vault: c.location!.identity,
        purpose: GuidedPurpose.sparring,
        startedAt: DateTime.now(),
        summary: '紙は白にする。',
      );
      expect(await putBackThinking(c, before, key: c.draftKey()), wordsKept);
      expect(access.states['guided.json'], now);
      await openWrite(t);
      expect(_typed(t), startsWith('紙は白にする。'));
      await turnWrite(t, 2);
      await press(t, at('guided-resume-continue'));
      expect(find.text('どちらが先？'), findsOneWidget);
    });

    testWidgets(
      '始めてから保存するまで、マウスを使わずに進められる',
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
      (t) async {
        final (c: _, :access, :model) = await _start(t);
        model.replies.addAll([
          question('当てはまるものは？', ['順番', '範囲', '長さ'], multi: true),
          question('どちらが先？', ['A', 'B']),
          question('いつまでに？', ['今週', '来週']),
          recordSummary(),
        ]);
        Future<void> key(LogicalKeyboardKey key, {bool command = false}) async {
          if (command) await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
          await t.sendKeyEvent(key);
          if (command) await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
          await settleRows(t);
        }

        await openWrite(t, 2);
        await _write(t, '発表の順番');
        // 書く欄がなくなっても、キーは面に届く。
        await key(LogicalKeyboardKey.enter, command: true);
        expect(find.text('当てはまるものは？'), findsOneWidget);
        await key(LogicalKeyboardKey.tab);
        expect(focusedIn('guided-option-0'), isTrue);
        await key(LogicalKeyboardKey.space);
        await key(LogicalKeyboardKey.tab);
        await key(LogicalKeyboardKey.tab);
        await key(LogicalKeyboardKey.space);
        await key(LogicalKeyboardKey.enter, command: true);
        expect(model.prompts.last.turn, contains('順番、長さ（選択）'));
        // 自分の言葉で答える欄には、開いたらそのまま書ける。Escで、選択肢に戻る。
        expect(find.text('どちらが先？'), findsOneWidget);
        await focusOn(t, 'guided-other');
        await key(LogicalKeyboardKey.enter);
        expect(focusedIn('guided-other-text'), isTrue);
        await key(LogicalKeyboardKey.escape);
        expect(at('guided-option-0'), findsOneWidget);
        await focusOn(t, 'guided-other');
        await key(LogicalKeyboardKey.enter);
        await t.enterText(at('guided-other-text'), '両方とも');
        await key(LogicalKeyboardKey.enter, command: true);
        expect(model.prompts.last.turn, contains('「両方とも」（自由入力）'));
        // 途中でEscを押すと、問答を残して閉じる。
        expect(find.text('いつまでに？'), findsOneWidget);
        await key(LogicalKeyboardKey.escape);
        expect(at('write-box'), findsNothing);
        await openWrite(t, 2);
        await focusOn(t, 'guided-resume-continue');
        await key(LogicalKeyboardKey.enter);
        expect(find.text('いつまでに？'), findsOneWidget);
        await focusOn(t, 'guided-wrap');
        await key(LogicalKeyboardKey.enter);
        expect(at('guided-summary'), findsOneWidget);
        await key(LogicalKeyboardKey.enter, command: true);
        expect(at('write-box'), findsNothing);
        expect(access.requests, hasLength(1));
      },
    );
  });

  testWidgets('0時から1日の区切りまでは、選ぶ日にどの日かを添え、その日を送る', (t) async {
    addTearDown(() => hubNow = DateTime.now);
    hubNow = () => DateTime.parse('2026-12-31T00:30:00+09:00');
    final (c: _, :access, model: _) = await _start(t);
    await openWrite(t);
    await openWriteMore(t);
    expect(find.text('今日（12月30日）'), findsOne);
    expect(find.text('昨日（12月29日）'), findsOne);
    await turnWrite(t, 1);
    await choose(t, 'action-due', 'action-due-1');
    expect(dueShown(t), '明日（12月31日）');
    await _write(t, '申請書を出す');
    await press(t, at('action-submit'));
    expect('${access.sent.single.meta['due']}', '2026-12-31');
  });

  testWidgets('日付を選ぶ画面と、文字を選んだときのメニューも、日本語で出る', (t) async {
    await _start(t);
    await openWrite(t, 1);
    await _write(t, '花を買う');
    await t.longPressAt(t.getTopLeft(at('memo-text')) + const Offset(24, 16));
    await t.pumpAndSettle();
    expect(find.text('コピー'), findsOneWidget);
    expect(find.text('Copy'), findsNothing);
    final day = DateTime.parse(hubToday());
    await choose(t, 'action-due', 'action-due-pick');
    expect(find.text('${day.year}年${day.month}月'), findsOneWidget);
    for (final word in ['期日', 'やめる', '選ぶ']) {
      expect(
        find.descendant(
          of: find.byType(DatePickerDialog),
          matching: find.text(word),
        ),
        findsOneWidget,
      );
    }
    // 週は、「記録」のカレンダーと同じく、月曜から並べる。
    double left(String day) => t
        .getTopLeft(
          find.descendant(
            of: find.byType(CalendarDatePicker),
            matching: find.text(day),
          ),
        )
        .dx;
    expect(left('月'), lessThan(left('火')));
    expect(left('月'), lessThan(left('日')));
  });

  testWidgets(
    '長い文を書いていても、Tabは、下に隠れた札を回ってから、下の帯へ移る',
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.android,
    }),
    (t) async {
      await _start(t, size: const Size(1280, 832));
      await openWrite(t);
      await openWriteMore(t);
      final day = addScheduleDays(hubToday(), -1);
      await tapShown(t, at('memo-happened-$day'));
      await tapShown(t, at('write-more'));
      await _write(t, [for (var i = 0; i < 60; i++) '$i行目'].join('\n'));
      final scroll = Scrollable.of(t.element(at('memo-text'))).position;
      scroll.jumpTo(0);
      await t.pumpAndSettle();
      Future<void> tab() async {
        await t.sendKeyEvent(LogicalKeyboardKey.tab);
        await t.pumpAndSettle();
      }

      await tab();
      expect(focusedIn('write-tag-happened'), isTrue);
      expect(scroll.pixels, greaterThan(0));
      await tab();
      expect(focusedIn('write-scroll'), isFalse);
      // Androidのタブレットでは、画面いっぱいの面になる。
      expect(
        focusedIn(
          defaultTargetPlatform == TargetPlatform.macOS
              ? 'write-box'
              : 'write-whole',
        ),
        isTrue,
      );
    },
  );

  testWidgets(
    '書き方の切り替えへTabで戻ると、選んである書き方に止まる',
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    (t) async {
      await _start(t);
      await openWrite(t, 1);
      Future<void> key(LogicalKeyboardKey key) async {
        await t.sendKeyEvent(key);
        await t.pumpAndSettle();
      }

      /// 切り替えに止まるまで、Tabで回る。
      Future<void> around() async {
        for (var i = 0; i < 40 && !focusedIn('write-ways'); i++) {
          await key(LogicalKeyboardKey.tab);
        }
      }

      await around();
      expect(focusedIn('write-way-1'), isTrue);
      // 矢印で隣へ動いただけなら、選んでいない。
      await key(LogicalKeyboardKey.arrowRight);
      expect(focusedIn('write-way-2'), isTrue);
      expect(_way(t), WriteWay.action);
      await key(LogicalKeyboardKey.tab);
      expect(focusedIn('write-ways'), isFalse);
      await around();
      expect(focusedIn('write-way-1'), isTrue);
    },
  );

  testWidgets('「最近のメモ」の行には、見出しや太字の記号を出さない', (t) async {
    await _start(t);
    await openWrite(t);
    await _write(t, '## 打ち合わせ\n会場を**決めた**。');
    await press(t, at('save-memo'));
    await settleRows(t);
    await openPage(t, 'home');
    expect(find.bySemanticsLabel('打ち合わせ 会場を決めた。、今日・反映待ち'), findsOneWidget);
  });
}

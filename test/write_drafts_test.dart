import 'dart:async';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/storage/draft_store.dart';
import 'package:context_hub_client/ui/look/select.dart' show HubSelect;
import 'package:context_hub_client/ui/undo.dart' show keptNotice, wordsKept;
import 'package:context_hub_client/ui/write_end.dart';
import 'package:context_hub_client/ui/write_parts.dart' show WriteNote;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'confirm_page_test.dart' show at;
import 'nav_helpers.dart';
import 'next_access.dart';
import 'next_vault.dart';

/// 「書く」の書きかけを、端末のファイルで読み書きできないとき・長すぎてつなげないとき・残さない設定のときにも、書いたことを黙って
/// 失わないことを確かめる。

const _seeds = [Seed('一つ目')], _project = 'context-hub';

/// アプリを開く。[left]は、前に開いたときの端末の状態を引き継ぐとき。
Future<(HubController, SeedAccess)> _open(
  WidgetTester t, [
  SeedAccess? left,
]) async {
  await t.pumpWidget(const SizedBox());
  return startNext(t, _seeds, using: left);
}

/// いまの端末の状態と依頼の写し（ここでアプリが終わったことにする）。
SeedAccess _copyOf(SeedAccess access) => SeedAccess(access.files)
  ..states.addAll(access.states)
  ..requests.addAll(access.requests);

String _typed(WidgetTester t) =>
    t.widget<TextField>(at('memo-text')).controller!.text;

/// [text]を書き、書きかけが残るまで待つ。
Future<void> _write(WidgetTester t, String text) async {
  await t.enterText(at('memo-text'), text);
  await t.pump(const Duration(seconds: 1));
  await t.pumpAndSettle();
}

Future<void> _save(WidgetTester t) async {
  await press(t, at('save-memo'));
  await settleRows(t);
}

/// 書く面に出ている知らせ[key]の文。出ていなければnull。
String? _note(WidgetTester t, String key) =>
    at(key).evaluate().isEmpty ? null : t.widget<WriteNote>(at(key)).text;

/// 取り消したメモの文[text]を、「書く」へ戻す。
Future<String> _back(HubController c, String text) => putBackWriting(
  c,
  vault: c.location?.identity,
  key: c.draftKey(),
  draft: WritingDraft(text: text, updatedAt: DateTime.now()),
);

const _another = 'ほかにも、前の書きかけがあります。いま書いてあるものを保存するか消してから、もう一度開くと出ます。',
    _whileOpen = '端末に書き込めないので、書いたことは、アプリを開いている間だけ残ります。もう一度開くと、続きから書けます。';

void main() {
  testWidgets('前の書きかけを読めないときに開いて閉じても、それを消さない', (t) async {
    final (_, access) = await _open(t);
    await openWrite(t);
    await _write(t, '庭の土を替える');
    await closeWrite(t);
    final (_, next) = await _open(
      t,
      _copyOf(access)..noRead.add(DraftStore.fileName),
    );
    await openWrite(t);
    expect(_typed(t), isEmpty);
    expect(_note(t, 'draft-unread'), '前の書きかけを、いまは読めません。閉じて開き直すと、出ることがあります。');
    await closeWrite(t);
    next.noRead.clear();
    await openWrite(t);
    expect(_typed(t), '庭の土を替える');
    expect(_note(t, 'draft-unread'), isNull);
    expect(_note(t, 'draft-another'), isNull);
  });

  for (final (then, soon) in const [('書き始めたところで', true), ('閉じてから', false)]) {
    testWidgets('前の書きかけを読めないときに書いたものは、別に残して1つずつ出す（$then読めるようになる）', (t) async {
      final (_, access) = await _open(t);
      await openWrite(t);
      await _write(t, '庭の土を替える');
      await closeWrite(t);
      final (_, next) = await _open(
        t,
        _copyOf(access)..noRead.add(DraftStore.fileName),
      );
      await openWrite(t);
      if (soon) next.noRead.clear();
      await _write(t, '花を買う');
      await closeWrite(t);
      expect(noticeText(t), soon ? keptNotice : _whileOpen);
      next.noRead.clear();
      await openWrite(t);
      // 後に書いたものから出す。
      expect(_typed(t), '花を買う');
      expect(_note(t, 'draft-another'), _another);
      await closeWrite(t);
      final (_, last) = await _open(t, _copyOf(next));
      await openWrite(t);
      expect(_typed(t), '花を買う');
      await _save(t);
      await openWrite(t);
      expect(_typed(t), '庭の土を替える');
      expect(_note(t, 'draft-another'), isNull);
      await _save(t);
      expect([for (final d in last.sent) d.body.trim()], ['花を買う', '庭の土を替える']);
      await openWrite(t);
      expect(_typed(t), isEmpty);
    });
  }

  testWidgets('読めなかった前の書きかけが、保存を確かめていないものなら、先に出して確かめてもらう', (t) async {
    final (_, access) = await _open(t);
    await openWrite(t);
    await _write(t, '庭の土を替える');
    access.unsure = true;
    await _save(t);
    expect(at('memo-unsure'), findsOneWidget);
    await closeWrite(t);
    final (_, next) = await _open(
      t,
      _copyOf(access)
        ..unsure = true
        ..noRead.add(DraftStore.fileName),
    );
    await openWrite(t);
    await _write(t, '花を買う');
    await closeWrite(t);
    next.noRead.clear();
    await openWrite(t);
    expect(_typed(t), '庭の土を替える');
    expect(_note(t, 'draft-restored'), startsWith('前回、保存できたか確かめられないまま閉じた'));
    expect(_note(t, 'draft-another'), _another);
    next.unsure = false;
    await press(t, at('confirm-same'));
    await settleRows(t);
    expect(next.requests, hasLength(1));
    await openWrite(t);
    expect(_typed(t), '花を買う');
    expect(_note(t, 'draft-another'), isNull);
  });

  testWidgets('書きかけを端末に書き込めなければ、書いている間も、閉じたときも知らせる', (t) async {
    final (_, access) = await _open(t);
    access.noWrite.add(DraftStore.fileName);
    await openWrite(t);
    await _write(t, '花を買う');
    expect(
      _note(t, 'draft-unkept'),
      '書きかけを、この端末に書き込めません。アプリを閉じると、ここに書いたことは残りません。',
    );
    await closeWrite(t);
    expect(noticeText(t), _whileOpen);
    await openWrite(t);
    expect(_typed(t), '花を買う');
    access.noWrite.clear();
    await _write(t, '花と鉢を買う');
    expect(_note(t, 'draft-unkept'), isNull);
    await closeWrite(t);
    expect(noticeText(t), keptNotice);
  });

  testWidgets('「くわしく足す」に書いたことを端末に残せないときも、閉じたときに知らせる', (t) async {
    final (_, access) = await _open(t);
    access.noWrite.add(DraftStore.fileName);
    for (final told in [_whileOpen, keptNotice]) {
      await press(t, at('next-add-action'));
      await t.enterText(at('action-text'), '花を買う');
      await t.pumpAndSettle();
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(at('action-text'), findsNothing);
      expect(noticeText(t), told);
      access.noWrite.clear();
    }
  });

  testWidgets('書きかけが多くて端末に残しきれなければ、閉じたときに、そう知らせる', (t) async {
    final (c, _) = await _open(t);
    for (final (i, mark) in ['あ', 'い'].indexed) {
      await c.drafts.write(
        c.draftKey(continues: 'IN-$i')!,
        WritingDraft(
          text: mark * 7900,
          updatedAt: DateTime.now().subtract(Duration(days: 3 - i)),
        ),
      );
    }
    await openWrite(t);
    await _write(t, 'う' * 7900);
    await closeWrite(t);
    expect(noticeText(t), '$keptNotice書きかけが多いので、前のものは、アプリを開いている間だけ残ります。');
  });

  test('行き先や日付、資料の指定の違う文をつないで、後の指定で上書きしない', () {
    final now = DateTime.now();
    final memo = WritingDraft(text: '庭の記録', updatedAt: now);
    for (final other in [
      WritingDraft(text: '花', project: _project, updatedAt: now),
      WritingDraft(text: '花', happenedOn: '2026-12-20', updatedAt: now),
      WritingDraft(text: '花', reference: true, updatedAt: now),
      WritingDraft(text: '花', way: 'think', updatedAt: now),
    ]) {
      expect(addWriting(memo, other), isNull);
      expect(addWriting(other, memo), isNull);
    }
  });

  testWidgets('取り消したメモを、書きかけのやることの行として送らない', (t) async {
    final (c, access) = await _open(t);
    await openWrite(t, 1);
    await _write(t, '花を買う');
    await closeWrite(t);
    await _back(c, '庭の記録');
    await openWrite(t);
    expect(_typed(t), '花を買う');
    expect(_note(t, 'draft-another'), _another);
    await press(t, at('action-submit'));
    await settleRows(t);
    expect(access.sent.single.body.trim(), '花を買う');
    await openWrite(t);
    expect(at('save-memo'), findsOneWidget);
    expect(_typed(t), '庭の記録');
  });

  testWidgets('取り消した文を戻すとき、つなぐと長すぎれば、つながずに1つずつ出す', (t) async {
    final (c, _) = await _open(t);
    final first = 'あ' * 5000, next = 'い' * 5000;
    await openWrite(t);
    await _write(t, next);
    await closeWrite(t);
    expect(await _back(c, first), wordsKept);
    await openWrite(t);
    expect(_typed(t), next);
    expect(_note(t, 'draft-another'), _another);
    await closeWrite(t);
    await openWrite(t);
    expect(_typed(t), next);
    await press(t, at('draft-discard'));
    await closeWrite(t);
    await openWrite(t);
    expect(_typed(t), first);
    expect(_note(t, 'draft-another'), isNull);
    await press(t, at('draft-discard'));
    await closeWrite(t);
    // 端末に残さない設定でも同じ。短いものは、書いた順につなぐ。
    await c.drafts.setEnabled(false);
    for (final text in [first, next, '花を買う']) {
      await _back(c, text);
    }
    await openWrite(t);
    expect(_typed(t), '$next\n\n花を買う');
    expect(_note(t, 'draft-another'), _another);
    await closeWrite(t);
    await press(t, at('write-lose'));
    await openWrite(t);
    expect(_typed(t), first);
  });

  testWidgets('保存している間は、端末の「戻る」で閉じず、済んだら閉じて知らせる', (t) async {
    final (_, access) = await _open(t);
    await openWrite(t);
    await _write(t, '花を買う');
    access.delay = const Duration(seconds: 2);
    await t.tap(at('save-memo'));
    await t.pump(const Duration(milliseconds: 50));
    await t.binding.handlePopRoute();
    await passTime(t, const Duration(seconds: 1));
    expect(at('memo-text'), findsOneWidget);
    await passTime(t, const Duration(seconds: 5));
    access.delay = Duration.zero;
    await settleRows(t);
    expect(at('memo-text'), findsNothing);
    expect(access.sent.single.body.trim(), '花を買う');
    expect(noticeText(t), startsWith('保存しました。'));
  });

  testWidgets('取り消した文は、保存を確かめていない書きかけには足さず、それを片付けた後に出す', (t) async {
    final (c, access) = await _open(t);
    await openWrite(t);
    await _write(t, '花を買う');
    access.unsure = true;
    await _save(t);
    await closeWrite(t);
    expect(await _back(c, '庭の土を替える'), wordsKept);
    await openWrite(t);
    // 送ったかもしれないメモの文は、変えない。
    expect(_typed(t), '花を買う');
    expect(_note(t, 'draft-another'), _another);
    access.unsure = false;
    await press(t, at('confirm-same'));
    await settleRows(t);
    await openWrite(t);
    expect(_typed(t), '庭の土を替える');
    expect([for (final d in access.sent) d.body.trim()], ['花を買う']);
  });

  testWidgets('上に別の画面が重なっていても、書く面だけを閉じる', (t) async {
    await _open(t);
    final ends = <WriteEnd?>[];
    late BuildContext inside;
    unawaited(
      openWriting(t.element(find.byType(Scaffold).first), (context) {
        inside = context;
        return const Text('書く面');
      }).then(ends.add),
    );
    await t.pumpAndSettle();
    unawaited(
      showDialog<void>(context: inside, builder: (_) => const Text('上の画面')),
    );
    await t.pumpAndSettle();
    leaveWriting(inside, writingKept);
    // 閉じている途中にもう一度呼ばれても、ほかの画面は閉じない。
    leaveWriting(inside);
    await settleRows(t);
    expect(find.text('書く面'), findsNothing);
    expect(find.text('上の画面'), findsOneWidget);
    expect(ends, [same(writingKept)]);
    expect(noticeText(t), keptNotice);
  });

  testWidgets('残さない設定では、保存できていないと分かったメモを閉じる前に確かめる', (t) async {
    final (c, access) = await _open(t);
    await c.drafts.setEnabled(false);
    await openWrite(t);
    await _write(t, '花を買う');
    access.full = true;
    await _save(t);
    expect(at('memo-unsure'), findsOneWidget);
    await closeWrite(t);
    await press(t, find.text('続きを書く'));
    expect(_typed(t), '花を買う');
    await press(t, at('discard-unsaved'));
    await settleRows(t);
    access.full = false;
    await _save(t);
    expect(access.sent.single.body.trim(), '花を買う');
  });

  testWidgets('分けて送ったものを取り消すと、行き先が別々なら、プロジェクトを選び直してもらう', (t) async {
    final (c, access) = await _open(t);
    final title = c.repository!.projects[_project]!.title,
        undo = find.descendant(
          of: find.byType(SnackBar),
          matching: find.text('取り消す'),
        );
    for (final (second, project, told) in [
      ('AIが選ぶ', '', '$wordsKeptプロジェクトは、選び直してください。'),
      (title, _project, wordsKept),
    ]) {
      await openWrite(t);
      await _write(t, '花を買う\n\n会場を探す');
      await openWriteMore(t);
      await tapShown(t, at('memo-split-send'));
      for (final (i, to) in [title, second].indexed) {
        await t.tap(at('memo-split-target-$i'));
        await t.pumpAndSettle();
        await t.tap(find.text(to).last);
        await t.pumpAndSettle();
      }
      await press(t, at('memo-split-submit'));
      await settleRows(t);
      expect(access.requests, hasLength(2));
      await t.tap(undo);
      await settleRows(t);
      expect(access.requests, isEmpty);
      expect(noticeText(t), '取り消しました。$told');
      await openWrite(t);
      expect(_typed(t), '花を買う\n\n会場を探す');
      expect(t.widget<HubSelect<String>>(at('memo-project')).value, project);
      await press(t, at('draft-discard'));
      await closeWrite(t);
    }
  });

  testWidgets('ほかの読み込みと重なっても、終わるのを待って、1件でも、分けても保存する', (t) async {
    final (c, access) = await _open(t);
    Future<void> whileReading(String button) async {
      await t.ensureVisible(at(button));
      await t.pumpAndSettle();
      access.delay = const Duration(milliseconds: 400);
      unawaited(c.reload());
      await t.pump(const Duration(milliseconds: 50));
      expect(c.loading, isTrue);
      await t.tap(at(button));
      await passTime(t, const Duration(seconds: 4));
      access.delay = Duration.zero;
      await settleRows(t);
    }

    await openWrite(t);
    await _write(t, '花を買う');
    await whileReading('save-memo');
    expect(at('memo-text'), findsNothing);
    await openWrite(t);
    await _write(t, '会場を探す\n\n手紙を書く');
    await openWriteMore(t);
    await tapShown(t, at('memo-split-send'));
    await whileReading('memo-split-submit');
    expect(at('memo-text'), findsNothing);
    expect(
      [
        for (final raw in access.requests.values)
          parseMarkdown(raw).body.trim(),
      ],
      ['花を買う', '会場を探す', '手紙を書く'],
    );
  });
}

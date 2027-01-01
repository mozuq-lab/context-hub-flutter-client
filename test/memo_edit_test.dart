import 'dart:async';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/parser.dart' show parseMarkdown;
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/undo.dart'
    show keptNotice, unsavedNotice, wordsKept;
import 'package:context_hub_client/ui/write_parts.dart' show WriteNote;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'confirm_page_test.dart' show at;
import 'nav_helpers.dart';
import 'next_access.dart';
import 'record_vault.dart';
import 'records_page_test.dart' show on;

/// 「メモを編集」の面。直した文が、閉じても、送れなくても、取り消しても残ることと、ほかで直されたメモに気づかずに上書きしないこと。

const _first = '宿は駅の近くにする', _fixed = '宿は駅から歩けるところにする';

/// メモ1件（受け取られた後）を開いて、「メモを編集」の面を出す。
Future<(HubController, SeedAccess)> _start(
  WidgetTester t, {
  Size size = const Size(1280, 900),
}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  final access = SeedAccess(
        withMemoList(withoutMemos(), [Memo(1, _first, at: on(1))]),
      ),
      c = HubController(access, sampleLoader: () async => access.files);
  addTearDown(() {
    c.dispose();
    t.view
      ..resetPhysicalSize()
      ..resetDevicePixelRatio();
  });
  await t.pumpWidget(ContextHubApp(controller: c));
  await t.pumpAndSettle();
  await c.useSample();
  await t.pumpAndSettle();
  await openPage(t, 'recent');
  await openRecordRow(t, _first);
  await _edit(t);
  return (c, access);
}

Future<void> _edit(WidgetTester t) => tapShown(t, at('write-correction'));

Future<void> _type(WidgetTester t, String text) async {
  await t.enterText(at('correction-text'), text);
  await t.pump();
}

String _text(WidgetTester t) =>
    t.widget<TextField>(at('correction-text')).controller!.text;

String _note(WidgetTester t, String name) => t.widget<WriteNote>(at(name)).text;

bool _canSave(WidgetTester t) =>
    t.widget<FilledButton>(at('save-correction')).onPressed != null;

/// 送った依頼（操作・直す相手・文）。
({String? operation, String? target, String text}) _sent(SeedAccess access) {
  final doc = parseMarkdown(access.requests.values.single);
  return (
    operation: doc.meta['operation'] as String?,
    target: doc.meta['target_id'] as String?,
    text: doc.body.trim(),
  );
}

void main() {
  testWidgets('直した文は、閉じても残り、もう一度開くと続きから書ける。いまの文にも戻せる', (t) async {
    final (_, access) = await _start(t);
    expect(_text(t), _first);
    expect(_canSave(t), isFalse);
    await _type(t, _fixed);
    expect(_canSave(t), isTrue);
    await closeWrite(t);
    expect(at('correction-text'), findsNothing);
    expect(noticeText(t), keptNotice);
    expect(access.requests, isEmpty);

    await _edit(t);
    expect(_text(t), _fixed);
    expect(_note(t, 'draft-restored'), '書きかけの続きです。');
    // いまの文に戻しても、直しかけの文は、書き始めるまで取り戻せる。
    await tapShown(t, at('draft-discard'));
    expect(_text(t), _first);
    expect(_canSave(t), isFalse);
    await tapShown(t, at('draft-back'));
    expect(_text(t), _fixed);
    await tapShown(t, at('draft-discard'));
    await _type(t, '$_first。');
    expect(at('draft-back'), findsNothing);

    // 直していなければ、残さずに閉じる。
    await _type(t, _first);
    ScaffoldMessenger.of(t.element(find.byType(Scaffold).first))
        .clearSnackBars();
    await closeWrite(t);
    expect(find.byType(SnackBar), findsNothing);
    await _edit(t);
    expect(_text(t), _first);
    expect(at('draft-restored'), findsNothing);
  });

  testWidgets('ほかの読み込みと重なっても、終わるのを待って保存する', (t) async {
    final (c, access) = await _start(t);
    await _type(t, _fixed);
    access.delay = const Duration(milliseconds: 400);
    unawaited(c.reload());
    await t.pump(const Duration(milliseconds: 50));
    expect(c.loading, isTrue);
    await t.tap(at('save-correction'));
    await passTime(t, const Duration(seconds: 3));
    access.delay = Duration.zero;
    await t.pumpAndSettle();
    expect(at('correction-text'), findsNothing);
    expect(_sent(access).text, _fixed);
  });

  testWidgets('保存すると閉じて知らせ、取り消した文は、次に開いたときに戻る', (t) async {
    final (c, access) = await _start(t);
    await saveEdit(t, _fixed);
    expect(at('correction-text'), findsNothing);
    expect(noticeText(t), '編集を保存しました。次の反映で、AIが読みます。');
    expect(_sent(access), (
      operation: 'correct',
      target: Memo(1, '', at: on(1)).id,
      text: _fixed,
    ));

    await t.tap(find.widgetWithText(SnackBarAction, '取り消す'));
    await t.pumpAndSettle();
    expect(access.requests, isEmpty);
    expect(noticeText(t), endsWith(wordsKept));
    await _edit(t);
    expect(_text(t), _fixed);
    expect(_note(t, 'draft-restored'), '取り消した編集を戻しました。');
    // もう一度送れる。
    await tapShown(t, at('save-correction'));
    expect(_sent(access).text, _fixed);
    expect(c.unconfirmed, isEmpty);
  });

  testWidgets('直している間に、ほかの編集が届いたら、直した文を残したまま知らせる', (t) async {
    final (c, access) = await _start(t);
    await _type(t, _fixed);
    access.files = withMemoList(access.files, [
      Memo(2, '宿は海の近くにする', at: on(1, 12), edits: 1),
    ]);
    await tapShown(t, at('save-correction'));
    expect(access.requests, isEmpty);
    expect(_text(t), _fixed);
    expect(
      _note(t, 'correction-elsewhere'),
      'このメモの文が、ほかで直されています。見比べてから保存してください。',
    );
    // いまの文と、直した文を見比べられる。
    await tapShown(t, at('draft-discard'));
    expect(_text(t), '宿は海の近くにする');
    await tapShown(t, at('draft-back'));
    expect(_text(t), _fixed);
    // もう一度押せば、届いた編集の後の編集として送る。
    await tapShown(t, at('save-correction'));
    expect(_sent(access), (
      operation: 'correct',
      target: Memo(2, '', at: on(1)).id,
      text: _fixed,
    ));
    expect(c.unconfirmed, isEmpty);
  });

  testWidgets('閉じている間に、ほかの編集が届いたときも、開き直すと知らせる', (t) async {
    final (c, access) = await _start(t);
    await _type(t, _fixed);
    await closeWrite(t);
    access.files = withMemoList(access.files, [
      Memo(2, '宿は海の近くにする', at: on(1, 12), edits: 1),
    ]);
    await c.reload();
    await t.pumpAndSettle();
    await _edit(t);
    expect(_text(t), _fixed);
    expect(at('correction-elsewhere'), findsOneWidget);
    expect(at('draft-restored'), findsNothing);
  });

  testWidgets('保存を確かめられないまま閉じても、破棄すると、次に開いたときに戻る', (t) async {
    final (c, access) = await _start(t);
    access.full = true;
    await saveEdit(t, _fixed);
    expect(_note(t, 'correction-unsure'), startsWith('保存できていません。'));
    expect(at('save-correction'), findsNothing);
    expect(at('confirm-same'), findsOneWidget);
    await closeWrite(t);
    expect(noticeText(t), unsavedNotice);

    // 確かめるまでは、開かない（書いても送れない）。
    await _edit(t);
    expect(at('correction-text'), findsNothing);
    expect(noticeText(t), startsWith('保存できたか確かめていない操作があります。'));

    await c.discardPending(c.unconfirmed.single.operationId);
    access.full = false;
    await t.pumpAndSettle();
    await _edit(t);
    expect(_text(t), _fixed);
    expect(at('draft-restored'), findsOneWidget);
    await tapShown(t, at('save-correction'));
    expect(_sent(access).text, _fixed);
  });

  testWidgets('Escは、直していないときだけ閉じる。端末の「戻る」は、直した文を残して閉じる', (t) async {
    await _start(t, size: const Size(412, 915));
    await _type(t, _fixed);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(_text(t), _fixed);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(at('correction-text'), findsNothing);
    expect(noticeText(t), keptNotice);

    await _edit(t);
    await tapShown(t, at('draft-discard'));
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(at('correction-text'), findsNothing);
  });
}

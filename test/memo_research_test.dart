import 'dart:convert';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/storage/draft_store.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/look/select.dart' show HubCheck;
import 'package:context_hub_client/ui/undo.dart' show wordsKept;
import 'package:context_hub_client/ui/write_end.dart'
    show addWriting, putBackWriting;
import 'package:context_hub_client/ui/write_parts.dart' show WriteNote;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'confirm_page_test.dart' show at;
import 'fixtures.dart' show fixtureFiles;
import 'milestones_revisits_test.dart' show ulidId;
import 'nav_helpers.dart';
import 'next_access.dart';
import 'record_vault.dart';
import 'records_page_test.dart' show on, row;
import 'research_test.dart' show researchId, researchRecord, withResearch;

/// メモの最初の印から頼む「調べてまとめる」。「書く」・「メモを編集」での案内と、「記録」での取り消し。

const _question = '小さなUPSの選び方', _marked = '調べて: $_question';

/// アプリを「記録」から始める。[extra]は、足すファイル。[on]なら、本体がメモからの依頼を受け付ける。
Future<(HubController, SeedAccess)> _open(
  WidgetTester t, {
  Map<String, String> extra = const {},
  Map<String, String>? files,
  bool on = true,
}) async {
  t.view.physicalSize = const Size(1280, 1200);
  t.view.devicePixelRatio = 1;
  final access = SeedAccess({
        ...withResearch(files ?? fixtureFiles(), fromMemos: on),
        ...extra,
      }),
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
  return (c, access);
}

/// 本体の、まだ答えていない調べものの記録。[attempts]は、調べ始めた回数。
Map<String, String> _waiting({int attempts = 0}) => {
  '90_system/research/$researchId.json': jsonEncode(
    researchRecord({
      'status': 'pending',
      'source': 'memo',
      'source_event_id': ulidId('IN', 1),
      'question': _question,
      'attempts': attempts,
      'last_attempt_at': null,
      'finished_at': null,
      'title': '',
      'report': '',
      'web_sources': <Object>[],
      'record_sources': <Object>[],
    }),
  ),
};

Future<void> _write(WidgetTester t, String words) async {
  await t.enterText(at('memo-text'), words);
  await t.pump(const Duration(seconds: 1));
  await t.pumpAndSettle();
}

Future<void> _save(WidgetTester t) async {
  await press(t, at('save-memo'));
  await settleRows(t);
}

String _words(WidgetTester t) =>
    t.widget<TextField>(at('memo-text')).controller!.text.trim();

/// 「調べてまとめる」にも頼むかの印。出ていなければnull。
HubCheck? _check(WidgetTester t) => at('memo-research').evaluate().isEmpty
    ? null
    : t.widget<HubCheck>(at('memo-research'));

String? _said(WidgetTester t, String key) =>
    at(key).evaluate().isEmpty ? null : t.widget<WriteNote>(at(key)).text;

void main() {
  group('「書く」', () {
    testWidgets('最初に印を付けたメモだけ、頼むことを示す。そのまま保存すると、本体が印で見分ける', (t) async {
      final (_, access) = await _open(t);
      await openWrite(t);
      await _write(t, '$_questionを調べて欲しい');
      expect(_check(t), isNull);
      // 調べることを書く前は、書けば頼めることを伝える。
      for (final empty in ['調べて:', '調べて: これ']) {
        await _write(t, empty);
        expect(_check(t), isNull, reason: empty);
        expect(_said(t, 'memo-research-empty'), contains('調べてほしいことを書くと'));
      }
      await _write(t, _marked);
      expect(_said(t, 'memo-research-empty'), isNull);
      expect(_check(t)!.value, isTrue);
      expect(_check(t)!.note, startsWith('「$_question」を、AIがWebで調べて'));
      await _save(t);
      expect(access.sent.single.body.trim(), _marked);
      expect(access.sent.single.meta.containsKey('research'), isFalse);
      expect(noticeText(t), contains('その後に、Webでも調べます。'));
    });

    testWidgets('外すと、メモとしてだけ保存する。閉じても、取り消しても、外したまま戻る', (t) async {
      final (_, access) = await _open(t);
      await openWrite(t);
      await _write(t, _marked);
      await press(t, at('memo-research'));
      expect(_check(t)!.value, isFalse);
      expect(_check(t)!.note, 'メモとしてだけ保存します。');
      await t.pump(const Duration(seconds: 1));
      await closeWrite(t);
      await openWrite(t);
      expect(_check(t)!.value, isFalse);
      await _save(t);
      expect(access.sent.single.meta['research'], false);
      expect(access.sent.single.body.trim(), _marked);
      expect(noticeText(t), isNot(contains('Web')));

      await t.tap(find.text('取り消す'));
      await settleRows(t);
      expect(access.requests, isEmpty);
      expect(noticeText(t), contains(wordsKept));
      await openWrite(t);
      expect(_check(t)!.value, isFalse);
      // 印を消すと、何も出さず、何も添えない。
      await _write(t, _question);
      expect(_check(t), isNull);
      await _save(t);
      expect(access.sent.single.meta.containsKey('research'), isFalse);
    });

    testWidgets('印を付けたメモは、取り消しても、別の書きかけとつながない', (t) async {
      final (c, access) = await _open(t);
      await openWrite(t);
      await _write(t, '今日は暑かった');
      await closeWrite(t);
      await putBackWriting(
        c,
        vault: c.location?.identity,
        key: c.draftKey(),
        draft: WritingDraft(text: _marked, updatedAt: DateTime.now()),
      );
      await openWrite(t);
      expect(_words(t), '今日は暑かった');
      expect(_check(t), isNull);
      await _save(t);
      expect(access.sent.single.body.trim(), '今日は暑かった');
      await openWrite(t);
      expect(_words(t), _marked);
      expect(_check(t)!.value, isTrue);
    });

    test('印が最初にある文は、前にも後にもつながない', () {
      WritingDraft draft(String text) =>
          WritingDraft(text: text, updatedAt: DateTime(2026));
      expect(addWriting(draft(_marked), draft('今日は暑かった')), isNull);
      expect(addWriting(draft('今日は暑かった'), draft(_marked)), isNull);
      expect(addWriting(draft('あ'), draft('い'))!.text, 'あ\n\nい');
    });

    testWidgets('「消して書く」と、はじめの様子に戻る', (t) async {
      await _open(t);
      await openWrite(t);
      await _write(t, _marked);
      await press(t, at('memo-research'));
      await t.pump(const Duration(seconds: 1));
      await closeWrite(t);
      await openWrite(t);
      await press(t, at('draft-discard'));
      await _write(t, _marked);
      expect(_check(t)!.value, isTrue);
    });

    testWidgets('話ごとに分けて送ると、印のある話だけを頼む。外すと、どの話も頼まない', (t) async {
      final (_, access) = await _open(t);
      Future<List<Object?>> split(String words) async {
        final before = access.requests.length;
        await openWriteMore(t);
        await press(t, at('memo-split-send'));
        await press(t, at('memo-split-submit'));
        await settleRows(t);
        return [
          for (final sent in access.sent.skip(before)) sent.meta['research'],
        ];
      }

      await openWrite(t);
      // 途中の話にだけ印があるときは、分けて送れば頼めることを伝える。
      await _write(t, '今日は暑かった\n\n調べて: 扇風機の選び方');
      expect(_check(t), isNull);
      expect(_said(t, 'memo-research-split'), contains('このまま保存すると、調べません。'));
      const both = '調べて: 小型の除湿機\n\n今日は暑かった\n\n#調べて 扇風機の選び方';
      await _write(t, both);
      expect(_check(t)!.note, contains('印がある話（2件）を、それぞれ調べます。'));
      expect(await split(both), [null, null, null]);
      expect(noticeText(t), contains('「調べて」の印がある2件は、Webでも調べます。'));

      await openWrite(t);
      await _write(t, both);
      await press(t, at('memo-research'));
      expect(await split(both), [false, null, false]);
      expect(noticeText(t), isNot(contains('Web')));
      // まとめて取り消すと、外したまま戻る。もう一度分ける画面でも外したままで、そのまま送っても頼まない。
      await t.tap(find.text('取り消す'));
      await settleRows(t);
      await openWrite(t);
      expect(_check(t)!.value, isFalse);
      await openWriteMore(t);
      await press(t, at('memo-split-send'));
      expect(t.widget<HubCheck>(at('split-research')).value, isFalse);
      await press(t, find.text('やめる'));
      expect(await split(both), [false, null, false]);
    });

    testWidgets('話をまとめて初めて調べることができたときも、分ける画面で外せる', (t) async {
      final (_, access) = await _open(t);
      await openWrite(t);
      await _write(t, '今日の記録\n\n調べて:\n\n扇風機の選び方');
      await openWriteMore(t);
      await press(t, at('memo-split-send'));
      final check = at('split-research'), join = at('memo-split-join-2');
      expect(check, findsNothing);
      await press(t, join);
      expect(t.widget<HubCheck>(check).note, contains('印がある話（1件）'));
      await press(t, check);
      expect(t.widget<HubCheck>(check).note, 'メモとしてだけ保存します。');
      // 分け方を変えて戻しても、外したまま。
      await press(t, join);
      expect(check, findsNothing);
      await press(t, join);
      expect(t.widget<HubCheck>(check).value, isFalse);
      await press(t, at('memo-split-submit'));
      await settleRows(t);
      expect([for (final s in access.sent) s.meta['research']], [null, false]);
      expect(access.sent.last.body.trim(), '調べて:\n\n扇風機の選び方');
      expect(noticeText(t), isNot(contains('Web')));
    });

    testWidgets('資料として保存するメモは頼めないことを示し、対応していない本体では何も出さない', (t) async {
      final (c, access) = await _open(t);
      await openWrite(t);
      await _write(t, _marked);
      await openWriteMore(t);
      await press(t, at('capture-reference'));
      expect(_check(t), isNull);
      expect(_said(t, 'memo-research-reference'), contains('頼みません'));
      await press(t, at('capture-reference'));
      expect(_check(t), isNotNull);

      access.files = withResearch(access.files);
      await c.reload();
      await t.pumpAndSettle();
      expect(_check(t), isNull);
      for (final key in ['empty', 'reference']) {
        expect(_said(t, 'memo-research-$key'), isNull);
      }
      await _save(t);
      expect(access.sent.single.meta.containsKey('research'), isFalse);
      expect(noticeText(t), isNot(contains('Web')));
    });

    testWidgets('受け付けられなかったメモを書き直すと、頼まないことにした印も引き継ぐ', (t) async {
      final (c, access) = await _open(t);
      await openWrite(t);
      await _write(t, _marked);
      await press(t, at('memo-research'));
      await _save(t);
      access.refuse(access.requests.keys.single);
      await c.reload();
      await t.pumpAndSettle();
      await openPage(t, 'review');
      await press(t, find.text('書き直す'));
      expect(_words(t), _marked);
      expect(_check(t)!.value, isFalse);
    });
  });

  group('「メモを編集」', () {
    Future<void> edit(WidgetTester t, String words) async {
      await openRecordRow(t, words);
      await tapShown(t, at('write-correction'));
    }

    testWidgets('受け取られる前のメモは、直した文の印で頼むかを示す', (t) async {
      await _open(t);
      await openWrite(t);
      await _write(t, _question);
      await _save(t);
      await edit(t, _question);
      expect(_said(t, 'correction-research'), isNull);
      await t.enterText(at('correction-text'), _marked);
      await t.pump();
      expect(_said(t, 'correction-research'), startsWith('最初に「調べて」の印があるので'));
      await t.enterText(at('correction-text'), '調べて: これ');
      await t.pump();
      expect(_said(t, 'correction-research'), contains('調べてほしいことを書くと'));
    });

    testWidgets('頼まずに保存したメモは、直しても頼まないことを示す', (t) async {
      await _open(t);
      await openWrite(t);
      await _write(t, _marked);
      await press(t, at('memo-research'));
      await _save(t);
      await edit(t, _marked);
      expect(_said(t, 'correction-research'), contains('頼まずに保存したメモなので'));
    });

    testWidgets('受け取られた後に印を付けても頼めないことを示す。初めから印のあるメモには出さない', (t) async {
      await _open(
        t,
        files: withMemoList(withoutMemos(), [
          Memo(1, '宿は駅の近くにする', at: on(1)),
          Memo(2, _marked, at: on(2)),
        ]),
      );
      await edit(t, '宿は駅の近くにする');
      await t.enterText(at('correction-text'), '調べて: 駅の近くの宿');
      await t.pump();
      expect(_said(t, 'correction-research'), contains('受け取られた後の編集で'));
      await closeWrite(t);
      await edit(t, _marked);
      await t.enterText(at('correction-text'), '$_marked。');
      await t.pump();
      expect(_said(t, 'correction-research'), isNull);
    });
  });

  group('「記録」の、メモから頼んだ調べもの', () {
    Map<String, String> vault({int attempts = 0}) => {
      ...withMemoList(withoutMemos(), [Memo(1, _marked, at: on(0))]),
      ..._waiting(attempts: attempts),
    };

    testWidgets('もとのメモを開ける。取り消すと、反映を待っていることを示し、もう一度は送らせない', (t) async {
      final (c, access) = await _open(t, files: vault());
      await openAsked(t, _question);
      expect(find.textContaining('頼んだ・メモから'), findsOneWidget);
      expect(
        find.textContaining('受け取ってから15分ほどたつと、次の反映でAIが調べます。'),
        findsOneWidget,
      );
      await press(t, at('research-memo'));
      expect(topTitle(t), '記録の詳細');
      expect(find.textContaining(_marked), findsWidgets);
      await goBack(t);
      await t.pumpAndSettle();

      await press(t, at('research-cancel'));
      await settleRows(t);
      final sent = access.sent.single;
      expect(sent.meta['operation'], 'research-cancel');
      expect(sent.meta['research_id'], researchId);
      expect(noticeText(t), '「$_question」は、調べずに閉じます。メモは残ります。');
      expect(at('research-cancelling'), findsOneWidget);
      expect(at('research-cancel'), findsNothing);
      expect(row('$_question、調べもの・メモから・取り消しの反映待ち'), findsOneWidget);
      // 知らせの「取り消す」で、やめることをやめられる。
      await t.tap(find.text('取り消す'));
      await settleRows(t);
      expect(access.requests, isEmpty);
      expect(row('$_question、調べもの・メモから・調べ待ち'), findsOneWidget);
      await press(t, at('research-cancel'));
      await settleRows(t);
      expect(access.requests, hasLength(1));
      await expectLater(c.requestResearchCancel(researchId), throwsStateError);
      expect(access.requests, hasLength(1));
    });

    testWidgets('断られたら、訳を示して、もう一度送れるようにする', (t) async {
      final (c, access) = await _open(t, files: vault());
      await openAsked(t, _question);
      await press(t, at('research-cancel'));
      await settleRows(t);
      access.refuse(access.requests.keys.single);
      await c.reload();
      await t.pumpAndSettle();
      expect(at('research-cancel-refused'), findsOneWidget);
      await press(t, at('research-cancel'));
      await settleRows(t);
      expect(access.requests, hasLength(2));
      expect(at('research-cancelling'), findsOneWidget);

      // もう調べ始めていたので断られたときは、訳だけを示す。
      access.refuse(access.requests.keys.last);
      access.files = {...access.files, ..._waiting(attempts: 1)};
      await c.reload();
      await t.pumpAndSettle();
      expect(find.textContaining('Mac miniが調べ始めました。'), findsOneWidget);
      expect(at('research-cancel-refused'), findsOneWidget);
      expect(at('research-cancel'), findsNothing);
    });

    testWidgets('設定「完了などの前に確かめる」が入なら、先に聞く', (t) async {
      final (c, access) = await _open(t, files: vault());
      c.confirmComplete = true;
      await openAsked(t, _question);
      await press(t, at('research-cancel'));
      expect(
        find.textContaining('メモは残ります。Mac miniがもう調べ始めていれば'),
        findsOneWidget,
      );
      await press(t, find.text('戻る'));
      expect(access.requests, isEmpty);
      await press(t, at('research-cancel'));
      await press(t, at('confirm-action'));
      await settleRows(t);
      expect(access.requests, hasLength(1));
    });

    testWidgets('もう調べ始めていれば、取り消すところを出さず、送ろうとしても断る', (t) async {
      final (c, access) = await _open(t, files: vault(attempts: 1));
      await openAsked(t, _question);
      expect(find.textContaining('頼んだ・メモから'), findsOneWidget);
      expect(at('answer-waiting'), findsOneWidget);
      expect(at('research-cancel'), findsNothing);
      await expectLater(c.requestResearchCancel(researchId), throwsStateError);
      expect(access.requests, isEmpty);
    });
  });
}

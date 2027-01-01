import 'dart:async';
import 'dart:io';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/remote/remote_vault_access.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/dialogs/connect_dialog.dart';
import 'package:context_hub_client/ui/look/look.dart';
import 'package:context_hub_client/ui/shortcuts.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures.dart';
import 'remote_hub.dart';

void main() {
  late Directory directory;
  late FakeHub hub;
  setUp(() {
    directory = tempDirectory();
    hub = FakeHub(fixtureFiles());
  });
  tearDown(() => directory.deleteSync(recursive: true));

  /// ファイルの読み書きと画面の動きを、落ち着くまで交互に進める（1回の読み書きごとに1回ずつ進む）。
  /// 保存中は、画面の時刻だけ進めてもファイルの読み書きが終わらない。完了を待つときも回数に上限を置く。
  Future<void> settle(WidgetTester tester, {bool Function()? until}) async {
    const steps = 100;
    for (var i = 1; i <= steps * 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 4)),
      );
      await tester.pump(const Duration(milliseconds: 50));
      if (i >= steps && (until == null || until())) return;
    }
    fail('ファイルの読み書きと画面の更新が終わりませんでした。');
  }

  Future<HubController> start(WidgetTester tester) async {
    tester.view
      ..physicalSize = const Size(1194, 834)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = HubController(
      remoteAccess(hub, directory, secret: MemorySecret()),
      sampleLoader: () async => fixtureFiles(),
    );
    addTearDown(c.dispose);
    await tester.pumpWidget(ContextHubApp(controller: c));
    await settle(tester);
    return c;
  }

  testWidgets('ようこそ画面からつなぎ、つながらないときは写しと未送信の数を示す', (tester) async {
    final c = await start(tester);
    expect(find.text('Vaultフォルダーを選ぶ'), findsNothing);
    await tester.tap(find.byKey(const Key('welcome-connect')));
    await settle(tester);

    // 合鍵の形・URLの誤りは、閉じずにその場で示す。
    await tester.enterText(find.byKey(const Key('connect-url')), hubUrl);
    await tester.tap(find.byKey(const Key('connect-submit')));
    await settle(tester);
    expect(find.text('合鍵を入れてください。'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('connect-token')),
      'wrong-token-0123456789abcdef',
    );
    await tester.tap(find.byKey(const Key('connect-submit')));
    await settle(tester);
    expect(find.text('合鍵が違います'), findsOneWidget);
    expect(find.byKey(const Key('connect-dialog')), findsOneWidget);

    await tester.enterText(find.byKey(const Key('connect-token')), hubToken);
    await tester.tap(find.byKey(const Key('connect-submit')));
    final dialog = find.byKey(const Key('connect-dialog'));
    await settle(tester, until: () => dialog.evaluate().isEmpty && !c.loading);
    expect(dialog, findsNothing);
    expect(c.repository!.projects, isNotEmpty);
    expect(find.byKey(const Key('remote-note')), findsNothing);

    hub.offline = true;
    CaptureResult? result;
    final saved = c.save(
      const CaptureDraft(
        operationId: '11111111-2222-4333-8444-555555555555',
        text: '圏外で書いたメモ',
      ),
    );
    unawaited(saved.then((value) => result = value));
    await settle(tester, until: () => result != null);
    expect(result!.saved, isTrue);
    expect(find.textContaining('送っていないもの1件'), findsOneWidget);

    hub.offline = false;
    await tester.tap(find.byKey(const Key('remote-retry')));
    final note = find.byKey(const Key('remote-note'));
    await settle(tester, until: () => note.evaluate().isEmpty && !c.loading);
    expect(note, findsNothing);
    expect(hub.files.keys.where((p) => p.startsWith('Input/')), hasLength(1));

    // 画面から書いたメモも、同じように届く。
    await tester.tap(find.byKey(const Key('new-memo')));
    await settle(tester);
    await tester.enterText(find.byKey(const Key('memo-text')), '画面から書いたメモ');
    await tester.pump();
    await tester.tap(find.byKey(const Key('save-memo')));
    await settle(
      tester,
      until: () => find.byKey(const Key('memo-text')).evaluate().isEmpty,
    );
    expect(
      hub.files.values.where((raw) => raw.contains('画面から書いたメモ')),
      hasLength(1),
    );
    // 保存できると、書く面は閉じている。
    expect(find.byKey(const Key('memo-text')), findsNothing);

    await tester.tap(find.byKey(const Key('nav-look')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('nav-settings')));
    await settle(tester);
    expect(find.textContaining('Mac miniから受け取った記録を表示しています'), findsOneWidget);
    expect(find.byKey(const Key('choose-vault')), findsNothing);
    await tester.tap(find.byKey(const Key('connect-remote')));
    await settle(tester);
    final url = tester.widget<TextField>(find.byKey(const Key('connect-url')));
    expect(url.controller!.text, hubUrl);
    expect(find.text('同じURLなら、空のままで前に入れた合鍵を使います。'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('足した一手の取り消しの返事が切れても、書いた文は欄に戻り、消えた依頼は送り直さない', (tester) async {
    final c = await start(tester);
    unawaited(c.connectRemote(hubUrl, hubToken));
    await settle(tester, until: () => c.repository != null && !c.loading);
    await tester.tap(find.byKey(const Key('nav-next')));
    await settle(tester);
    final field = find.byKey(const Key('next-quick-add'));
    await tester.enterText(field, '席の並べ方の案を書く');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    final undo = find.descendant(
      of: find.byType(SnackBar),
      matching: find.text('取り消す'),
    );
    await settle(tester, until: () => undo.hitTestable().evaluate().isNotEmpty);
    Iterable<String> sent() =>
        hub.files.keys.where((p) => p.startsWith('Input/'));
    expect(sent(), hasLength(1));

    hub.loseReply = true;
    await tester.tap(undo);
    await settle(
      tester,
      until: () =>
          sent().isEmpty &&
          tester.widget<TextField>(field).controller!.text.isNotEmpty,
    );
    expect(sent(), isEmpty);
    expect(tester.widget<TextField>(field).controller!.text, '席の並べ方の案を書く');
    expect(find.textContaining('取り消せたか、まだ確かめられません。'), findsOneWidget);

    hub
      ..loseReply = false
      ..calls.clear();
    unawaited(c.reload());
    await settle(tester, until: () => !c.loading);
    expect(hub.calls.where((call) => call.startsWith('send')), isEmpty);
    expect(sent(), isEmpty);
    expect(tester.takeException(), isNull);
  });

  test('つながりの知らせ', () {
    expect(remoteNote(const RemoteStatus(unsent: 2)), isNull);
    expect(
      remoteNote(const RemoteStatus(problem: 'つながりません。', unsent: 3, refused: 1, refusal: '理由')),
      allOf(contains('送っていないもの2件'), contains('受け付けなかったものが1件')),
    );
  });

  test('iPadは、指で押す寸法とコマンドキーを使う', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      expect(HubLook.resolve(Brightness.light).touch, isTrue);
      expect(usesCommandKey, isTrue);
      expect(onDesktop, isFalse);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}

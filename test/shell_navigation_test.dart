import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/notice.dart';
import 'package:context_hub_client/ui/look/look.dart';
import 'package:context_hub_client/ui/theme.dart';
import 'fixtures.dart';
import 'nav_helpers.dart';
import 'shortcuts_test.dart' show press;
import 'widget_test.dart' show MemoryUIAccess;

const memoTitle = '同期とバックアップを分けるにはどうする？';

Future<HubController> openSample(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  final access = MemoryUIAccess();
  await access.init();
  final c = HubController(access, sampleLoader: () async => fixture().files);
  addTearDown(() async {
    c.dispose();
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pumpWidget(ContextHubApp(controller: c));
  await tester.pumpAndSettle();
  await tester.tap(find.text('サンプルで試す'));
  await tester.pumpAndSettle();
  return c;
}

/// 「記録」の最近のメモから、記録の詳細を開く。
Future<void> openRecord(WidgetTester tester) async {
  await openPage(tester, 'recent');
  await tapShown(tester, find.text(memoTitle).first);
  expect(find.text('出典・日時'), findsOneWidget);
}

/// 端末の「戻る」を1回押す。アプリが受けたか（受けなければ、端末がアプリを閉じる）を返す。
Future<bool> systemBack(WidgetTester tester) async {
  final handled = await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
  return handled;
}

/// 指定した場所だけ読めないVault。
class _BadAccess extends MemoryUIAccess {
  @override
  Future<VaultSnapshot> readSnapshot(VaultLocation location) {
    if (location.handle == 'bad') throw StateError('読めません');
    return super.readSnapshot(location);
  }
}

void main() {
  testWidgets('広い画面では、左の並びと本文の両方が読み上げに載る', (tester) async {
    final semantics = tester.ensureSemantics();
    await openSample(tester, const Size(1280, 900));
    for (final label in ['今日', '次の一手', '記録', 'プロジェクト', '見た目と設定']) {
      expect(
        find.semantics.byPredicate(
          (n) =>
              (n.label.split('\n').first == label || n.tooltip == label) &&
              n.flagsCollection.isButton,
        ),
        findsWidgets,
        reason: label,
      );
    }
    // 詳細を本文に重ねても、左の並びは残る。
    await openRecord(tester);
    expect(find.semantics.byLabel(RegExp('^書く')), findsOne);
    expect(find.semantics.byLabel(RegExp('出典・日時')), findsWidgets);
    semantics.dispose();
  });

  testWidgets('狭い画面では、操作付きの案内や記録の詳細が出ていても、まん中の「書く」を押せる', (tester) async {
    await openSample(tester, const Size(390, 800));
    final write = find.byKey(const Key('new-memo'));
    // 操作付きの案内は閉じるまで残るので、ボタンと重ならないことを確かめる。
    notice(
      tester.element(write),
      '受け付けられました',
      action: (label: '記録', onPressed: () {}),
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .getRect(find.byType(SnackBar))
          .overlaps(tester.getRect(write)),
      isFalse,
    );
    await tester.tap(write);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('memo-text')), findsOneWidget);
    await tester.tap(find.text('フォームを閉じる'));
    await tester.pumpAndSettle();
    // 詳細を開いている間も、下のタブと一緒に残る。閉じると、開いていた詳細に戻る。
    await openRecord(tester);
    await tester.tap(write);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('memo-text')), findsOneWidget);
    await tester.tap(find.text('フォームを閉じる'));
    await tester.pumpAndSettle();
    expect(find.text('出典・日時'), findsOneWidget);
  });

  for (final size in [const Size(390, 800), const Size(1200, 800)]) {
    testWidgets('設定を開いたままVaultを読めなくなったら、ようこそ画面に戻る（${size.width.toInt()}幅）', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      final access = _BadAccess();
      await access.init();
      final c = HubController(
        access,
        sampleLoader: () async => fixture().files,
      );
      addTearDown(() {
        c.dispose();
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      await tester.pumpWidget(ContextHubApp(controller: c));
      await tester.pumpAndSettle();
      await tester.tap(find.text('サンプルで試す'));
      await tester.pumpAndSettle();
      await openPage(tester, 'settings');
      expect(find.byKey(const Key('choose-vault')), findsOneWidget);
      await c.activate(const VaultLocation('bad', 'Bad'));
      await tester.pumpAndSettle();
      expect(c.repository, isNull);
      expect(find.byKey(const Key('choose-vault')), findsNothing);
      expect(find.text('サンプルで試す'), findsOneWidget);
    });
  }

  testWidgets('広い画面では、記録の詳細を開いたまま左の並びからほかの画面へ移れる', (tester) async {
    await openSample(tester, const Size(1280, 900));
    await openRecord(tester);
    // 左の並びは詳細の横に残る。
    expect(find.byKey(const Key('nav-next')).hitTestable(), findsOneWidget);
    await tester.tap(find.byKey(const Key('nav-next')));
    await tester.pumpAndSettle();
    expect(find.text('出典・日時'), findsNothing);
    expect(topTitle(tester), '次の一手');
    // 詳細を閉じた後も、元の画面へ戻る操作は要らない（戻る先の詳細は残らない）。
    expect(find.byType(BackButton), findsNothing);
    await openPage(tester, 'recent');
    expect(find.text('出典・日時'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('広い画面では、記録の詳細を開いたままプロジェクトを開ける', (tester) async {
    await openSample(tester, const Size(1280, 900));
    await openRecord(tester);
    await tester.tap(find.byKey(const Key('project-context-hub')));
    await tester.pumpAndSettle();
    expect(find.text('出典・日時'), findsNothing);
    expect(topTitle(tester), 'プロジェクト');
    expect(find.byKey(const Key('copy-context')), findsOneWidget);
  });

  testWidgets('記録の詳細を開いたまま、キーボードで画面を移れる', (tester) async {
    await openSample(tester, const Size(1280, 900));
    await openRecord(tester);
    await press(tester, LogicalKeyboardKey.digit3);
    expect(find.text('出典・日時'), findsNothing);
    expect(topTitle(tester), '次の一手');
    // 詳細から戻った後も、続けてキーが届く。
    await press(tester, LogicalKeyboardKey.digit1);
    expect(topTitle(tester), '今日');
    expect(tester.takeException(), isNull);
  });

  testWidgets('詳細の「戻る」とAndroidの戻る操作は、開いている詳細だけを閉じる', (tester) async {
    await openSample(tester, const Size(1280, 900));
    await openRecord(tester);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('出典・日時'), findsNothing);
    expect(topTitle(tester), '記録');
    await tapShown(tester, find.text(memoTitle).first);
    expect(find.text('出典・日時'), findsOneWidget);
    // 端末の「戻る」はアプリを閉じず、詳細を閉じる。
    expect(await systemBack(tester), isTrue);
    expect(find.text('出典・日時'), findsNothing);
    expect(topTitle(tester), '記録');
  });

  testWidgets('狭い画面では、詳細を開いたまま下のタブからほかの画面へ移れる', (tester) async {
    await openSample(tester, const Size(390, 844));
    await openRecord(tester);
    // 下のタブは詳細の下にも残る。
    await tester.tap(find.byKey(const Key('nav-home')));
    await tester.pumpAndSettle();
    expect(find.text('出典・日時'), findsNothing);
    expect(topTitle(tester), '今日');
    // 開いていた詳細は、戻っても残っていない。
    await openPage(tester, 'recent');
    expect(find.text('出典・日時'), findsNothing);
    // 同じタブをもう一度押すと、詳細だけを閉じる。
    await openRecord(tester);
    await tester.tap(find.byKey(const Key('nav-recent')));
    await tester.pumpAndSettle();
    expect(find.text('出典・日時'), findsNothing);
    expect(topTitle(tester), '記録');
    expect(tester.takeException(), isNull);
  });

  testWidgets('狭い画面で詳細の上に下から出る面を開いたとき、Androidの戻る操作は面だけを閉じる', (tester) async {
    await openSample(tester, const Size(390, 844));
    await openRecord(tester);
    await tester.tap(find.byKey(const Key('new-memo')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('memo-text')), findsOneWidget);
    expect(await systemBack(tester), isTrue);
    expect(find.byKey(const Key('memo-text')), findsNothing);
    expect(find.text('出典・日時'), findsOneWidget);
    // もう一度の「戻る」で詳細を閉じる。
    expect(await systemBack(tester), isTrue);
    expect(find.text('出典・日時'), findsNothing);
    expect(topTitle(tester), '記録');
  });

  for (final size in const [Size(390, 844), Size(1280, 900)]) {
    testWidgets('下位の画面は、来た道を1つずつ戻る（${size.width.toInt()}幅）', (tester) async {
      await openSample(tester, size);
      // 記録、検索、アイデアの順に開く。
      await openPage(tester, 'recent');
      await tapShown(tester, find.byKey(const Key('records-ideas')));
      expect(topTitle(tester), 'アイデア');
      await openDirect(tester, 'people');
      expect(topTitle(tester), '人');
      await tester.tap(find.byKey(const Key('page-back')));
      await tester.pumpAndSettle();
      expect(topTitle(tester), 'アイデア');
      // 行き来しても、道のりは長くならない（前に通った画面へは、戻る）。
      await openDirect(tester, 'people');
      await openDirect(tester, 'ideas');
      await tester.tap(find.byKey(const Key('page-back')));
      await tester.pumpAndSettle();
      expect(topTitle(tester), '記録');
      expect(find.byKey(const Key('page-back')), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Androidの「戻る」は、下位の画面から主な画面、「今日」の順に戻り、「今日」ではアプリを閉じる', (
    tester,
  ) async {
    await openSample(tester, const Size(390, 844));
    await openPage(tester, 'recent');
    await tapShown(tester, find.byKey(const Key('records-ideas')));
    expect(await systemBack(tester), isTrue);
    expect(topTitle(tester), '記録');
    expect(await systemBack(tester), isTrue);
    expect(topTitle(tester), '今日');
    expect(await systemBack(tester), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('本文の領域で選択肢の一覧を開いている間は、ショートカットで入力フォームを開かない', (tester) async {
    await openSample(tester, const Size(1280, 900));
    await press(tester, LogicalKeyboardKey.keyF);
    final dropdown = find.byWidgetPredicate(
      (w) => w is DropdownButtonFormField,
    );
    expect(dropdown, findsWidgets);
    await tester.tap(dropdown.first);
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.keyN);
    expect(find.text('思いつきを、そのまま。'), findsNothing);
  });

  for (final size in [const Size(1280, 900), const Size(400, 800)]) {
    testWidgets('「反映待ち」の画面で項目を開いた画面は、「閉じる」でその画面だけを閉じる（${size.width.toInt()}幅）', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      final access = MemoryUIAccess();
      await access.init();
      final files = fixtureFiles();
      access.current = VaultSnapshot(files, loadedAt: DateTime(2000));
      final c = HubController(access, sampleLoader: () async => files);
      addTearDown(() async {
        c.dispose();
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      await tester.pumpWidget(ContextHubApp(controller: c));
      await tester.pumpAndSettle();
      await tester.tap(find.text('サンプルで試す'));
      await tester.pumpAndSettle();
      // この端末で保存したメモが、同期でVaultに届いた（Mac miniはまだ受け取っていない）。
      final saved = await tester.runAsync(
        () => c.save(
          const CaptureDraft(
            operationId: '0b9d4c3a-1111-4222-8333-444455556667',
            text: '帰りに牛乳を買う',
          ),
        ),
      );
      access.current = VaultSnapshot({
        ...files,
        'Input/${saved!.requestId}.md': access.requests[saved.requestId]!,
      }, loadedAt: DateTime(2000));
      await tester.runAsync(c.refreshQuietly);
      await tester.pumpAndSettle();
      await openIntake(tester);
      expect(topTitle(tester), '送ったものの一覧');
      final intakeItem = find.ancestor(
        of: find.textContaining('保存済み'),
        matching: find.byType(ListTile),
      );
      expect(intakeItem, findsOneWidget);
      await tester.tap(intakeItem);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.text('閉じる'));
      await tester.pumpAndSettle();
      // 開いた画面だけが閉じ、「反映待ち」の一覧はそのまま残る。
      expect(find.byType(AlertDialog), findsNothing);
      expect(topTitle(tester), '送ったものの一覧');
      expect(intakeItem, findsOneWidget);
      // 右上の閉じる（×）ボタンも、同じくその画面だけを閉じる。
      await tester.tap(intakeItem);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('dialog-close')));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(topTitle(tester), '送ったものの一覧');
      expect(intakeItem, findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('続けて出した案内は、前の案内が消えるのを待たずに出る', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () {
                notice(context, '一つ目の案内');
                notice(context, '二つ目の案内');
              },
              child: const Text('出す'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('出す'));
    // 既定のSnackBarなら一つ目が4秒出続け、二つ目はその後になる。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('二つ目の案内'), findsOneWidget);
    expect(find.text('一つ目の案内'), findsNothing);
    await tester.pumpAndSettle(const Duration(seconds: 1));
  });

  test('案内を出しておく時間は文の長さに合わせ、4〜10秒に収める', () {
    expect(noticeDuration('保存しました'), const Duration(seconds: 4));
    expect(noticeDuration('あ' * 60), const Duration(milliseconds: 6800));
    expect(noticeDuration('あ' * 500), const Duration(seconds: 10));
  });

  test('明るい表示と暗い表示で、カードの余白・枠と入力欄の形をそろえる', () {
    final light = hubTheme(Brightness.light), dark = hubTheme(Brightness.dark);
    for (final t in [light, dark]) {
      expect(t.cardTheme.margin, EdgeInsets.zero);
      expect(t.cardTheme.elevation, 0);
      expect(t.inputDecorationTheme.border, isA<OutlineInputBorder>());
    }
    expect(light.colorScheme.brightness, Brightness.light);
    expect(dark.colorScheme.brightness, Brightness.dark);
    // 面は色味のない灰色にし、緑がかった背景にしない。
    final bg = light.scaffoldBackgroundColor;
    expect((bg.r - bg.g).abs() < .02 && bg.b >= bg.g, isTrue);
    expect(
      light.colorScheme.primary,
      HubLook.resolve(Brightness.light).acc,
    );
  });
}

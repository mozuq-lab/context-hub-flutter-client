import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/ui/dialogs/choose_dialog.dart';
import 'package:context_hub_client/ui/look/buttons.dart';
import 'package:context_hub_client/ui/parts.dart';
import 'nav_helpers.dart';
import 'shell_navigation_test.dart' show openRecord, openSample;

/// ダイアログを開くボタンだけの画面。押すと[dialog]を開き、閉じたときの戻り値を[result]に残す。
/// [form]なら、書く欄のある画面として開く。
class _Opener extends StatefulWidget {
  const _Opener(this.dialog, this.form);
  final Widget Function(BuildContext dialog) dialog;
  final bool form;
  @override
  State<_Opener> createState() => _OpenerState();
}

class _OpenerState extends State<_Opener> {
  Object? result = 'まだ閉じていない';
  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: TextButton(
        onPressed: () async {
          final r = await (widget.form
              ? showForm<Object>(context, widget.dialog)
              : showDialog<Object>(context: context, builder: widget.dialog));
          setState(() => result = r);
        },
        child: const Text('開く'),
      ),
    ),
  );
}

Future<_OpenerState> _open(
  WidgetTester tester,
  Widget Function(BuildContext dialog) dialog, {
  Size size = const Size(1280, 900),
  bool form = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: _Opener(dialog, form)));
  await tester.tap(find.text('開く'));
  await tester.pumpAndSettle();
  return tester.state<_OpenerState>(find.byType(_Opener));
}

void main() {
  /// lib の Dart ファイル（共通部品の parts.dart を除く）。
  Iterable<File> sources() => Directory('lib')
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .where((f) => f.uri.path != 'lib/ui/parts.dart');

  test('アプリのダイアログは、すべて右上に閉じるボタンのある形で開く', () {
    // 閉じるボタンの付かない作りを直接使わず、parts.dart の部品を通す。
    // 全画面のダイアログ（Dialog.fullscreen・fullscreenDialog）は AppBar の右端に閉じるボタンを置く。
    final banned = RegExp(
      r'(?<![\w.])(Alert|Simple|About|CupertinoAlert)?Dialog(\.adaptive)?\(|'
      r'show(About|General|Cupertino)Dialog\(|show(Modal)?BottomSheet\(',
    );
    final offenders = <String>[];
    for (final file in sources()) {
      final lines = file.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final line = lines[i];
        if (banned.hasMatch(line)) offenders.add('${file.path}:${i + 1}');
      }
    }
    expect(offenders, isEmpty);
  });

  test('閉じるボタンは、どのダイアログでも、そのダイアログのボタンのどれかと同じ処理をする', () {
    // onClose の処理（「busy ? null : 」を除く）が、同じダイアログの中の onPressed のどれかと同じ文であること。
    // 手で書き足すときに、取り消し以外の処理や、ページの context で閉じる処理を渡していないかを見る。
    // 「今日を締める」だけは、わざと分けている。×は書いたひとことを残して閉じ、「やめる」は書きかけを捨てる。
    const keeps = {'day_close_dialog.dart': '()=>Navigator.pop(context)'};
    final mismatched = <String>[];
    var checked = 0;
    String norm(String s) => s.replaceAll(RegExp(r'\s+'), '');
    for (final file in sources()) {
      final text = file.readAsStringSync();
      final starts = RegExp(r'HubAlertDialog\(').allMatches(text).toList();
      for (var k = 0; k < starts.length; k++) {
        final body = text.substring(
          starts[k].start,
          k + 1 < starts.length ? starts[k + 1].start : text.length,
        );
        final close = RegExp(
          r'onClose:\s*(?:busy\s*\?\s*null\s*:\s*)?(\(\)\s*=>[^\n]*?\)|_\w+),\n',
        ).firstMatch(body);
        final line = text.substring(0, starts[k].start).split('\n').length;
        if (close == null) {
          mismatched.add('${file.path}:$line（onClose が読めない）');
          continue;
        }
        final want = norm(close.group(1)!);
        final presses = RegExp(
          r'onPressed:\s*(?:busy\s*\?\s*null\s*:\s*)?(\(\)\s*=>[\s\S]*?\)|_\w+),\n',
        ).allMatches(body).map((m) => norm(m.group(1)!));
        final kept = keeps[file.uri.pathSegments.last];
        if (kept == null ? !presses.contains(want) : want != kept) {
          mismatched.add('${file.path}:$line');
        }
        checked++;
      }
    }
    expect(mismatched, isEmpty);
    expect(checked, greaterThan(30));
  });

  test('書く・選ぶ画面は、枠の外を押しても閉じない開き方で開く', () {
    // 素の`showDialog`は、枠の外を押すと閉じ、選びかけた日付や札も消える。書く欄や、選んでから送る所のある画面は`showForm`で、
    // 確かめるだけなら`askBefore`、1つを選ぶだけなら`chooseOne`で開く。ここに並べたのは、閉じても何も失わないもの。
    const safe = {
      // 開き方そのもの。
      'lib/ui/parts.dart': 2,
      'lib/ui/ask_before.dart': 1,
      'lib/ui/dialogs/choose_dialog.dart': 1,
      // 閉じる前に、書いたことを自分で残す。
      'lib/ui/write_end.dart': 1,
      'lib/ui/hub/project_actions.dart': 1,
      'lib/ui/hub/today_page.dart': 1,
      'lib/ui/dialogs/settle_dialog.dart': 1,
      // 押した所から、すぐに保存する。
      'lib/ui/hub/projects_page.dart': 1,
      'lib/ui/dialogs/capture/templates.dart': 1,
      'lib/ui/dialogs/settings_dialogs.dart': 2,
      // 読む・行を1つ押す・確かめるだけ。
      'lib/ui/dialogs/decision_check_dialog.dart': 1,
      'lib/ui/dialogs/guide_dialog.dart': 1,
      'lib/ui/dialogs/tag_chooser.dart': 1,
      'lib/ui/error_log_view.dart': 1,
      'lib/ui/hub/fold_section.dart': 1,
      'lib/ui/hub_image.dart': 1,
      'lib/ui/mermaid_block.dart': 1,
      'lib/ui/preference_sync_view.dart': 1,
      'lib/ui/save_checks.dart': 1,
      'lib/ui/shell/menus.dart': 1,
      'lib/ui/shortcuts.dart': 1,
    };
    final raw = <String, int>{}, asks = <String>{};
    for (final file in [...sources(), File('lib/ui/parts.dart')]) {
      for (final line in file.readAsLinesSync()) {
        if (line.trimLeft().startsWith('//')) continue;
        final path = file.uri.path,
            opens = RegExp(r'\bshowDialog(<\w+>)?\(').allMatches(line).length;
        if (opens > 0) raw[path] = (raw[path] ?? 0) + opens;
        if (line.contains('showDialog<bool>(')) asks.add(path);
      }
    }
    expect(raw, safe);
    // 「する／やめる」を聞くだけの画面を、別に作らない（題・ボタンの言い方と、止まる所がそろうように）。
    expect(asks, {
      'lib/ui/parts.dart',
      'lib/ui/ask_before.dart',
      'lib/ui/hub/today_page.dart',
    });
  });

  test('Escでも閉じないダイアログを作らない', () {
    // `barrierDismissible: false`では、枠の外だけでなくEscも効かなくなる。書く欄のある画面は`showForm`で開く。「書く」の面だけは、
    // Escを自分で受ける。
    final stuck = [
      for (final file in sources())
        if (file.uri.pathSegments.last != 'write_end.dart')
          for (final (i, line) in file.readAsLinesSync().indexed)
            if (line.contains('barrierDismissible: false'))
              '${file.path}:${i + 1}',
    ];
    expect(stuck, isEmpty);
  });

  testWidgets('書く欄のある画面は、枠の外では閉じず、Escでは、書いたことがあれば聞いてから閉じる', (tester) async {
    Future<_OpenerState> open() => _open(
      tester,
      (dialog) => HubAlertDialog(
        title: const Text('書く画面'),
        onClose: () => Navigator.pop(dialog, 'やめた'),
        content: const DialogScroll(child: TextField()),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, 'やめた'),
            child: const Text('やめる'),
          ),
        ],
      ),
      form: true,
    );
    Future<void> escape() async {
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    }

    var opener = await open();
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    expect(find.text('書く画面'), findsOneWidget);
    // 書く欄に止まっていなくても、Escは効く。
    await escape();
    expect(find.text('書く画面'), findsNothing);
    expect(opener.result, 'やめた');

    opener = await open();
    await tester.enterText(find.byType(TextField), '書きかけの文');
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    expect(find.byType(HubAlertDialog), findsOneWidget);
    await escape();
    expect(find.byKey(const Key('write-lose')), findsOneWidget);
    // 聞かれたところでのEscは、書くほうへ戻る。
    await escape();
    expect(find.byKey(const Key('write-lose')), findsNothing);
    expect(find.text('書きかけの文'), findsOneWidget);
    await escape();
    await tester.tap(find.byKey(const Key('write-lose')));
    await tester.pumpAndSettle();
    expect(find.text('書く画面'), findsNothing);
    expect(opener.result, 'やめた');
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('1つを選ぶ画面は、押した行を返して閉じる。選べない行は押せず、広い窓でも横に広がらない', (tester) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final chosen = <String?>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => chosen.add(
              await chooseOne(
                context,
                name: 'move',
                title: '移す先を選ぶ',
                about: '会場に電話する',
                note: '押すと、そのプロジェクトへ移します。',
                choices: const [
                  (key: 'to-a', id: 'a', label: '町内会', note: null, able: true),
                  (
                    key: 'to-b',
                    id: 'b',
                    label: '春の家族旅行',
                    note: 'いまここにあります',
                    able: false,
                  ),
                ],
              ),
            ),
            child: const Text('開く'),
          ),
        ),
      ),
    );
    Future<void> press(Finder at) async {
      await tester.tap(at, warnIfMissed: false);
      await tester.pumpAndSettle();
    }

    await press(find.text('開く'));
    final dialog = find.descendant(
      of: find.byKey(const Key('move')),
      matching: find.byType(Material),
    );
    expect(tester.getSize(dialog.first).width, lessThan(560));
    expect(
      tester.widget<HubLine>(find.byKey(const Key('to-b'))).onPressed,
      null,
    );
    await press(find.byKey(const Key('to-b')));
    expect(chosen, isEmpty);
    await press(find.byKey(const Key('to-a')));
    expect(chosen, ['a']);
    await press(find.text('開く'));
    await press(find.text('やめる'));
    expect(chosen, ['a', null]);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  test('どのダイアログの本文も、入りきらない画面では送れる', () {
    // 短い文でも、低い画面や大きな文字では入りきらない。送れない本文は、後ろが黙って切れる。
    final stuck = <String>[];
    var checked = 0;
    for (final file in sources()) {
      final lines = file.readAsLinesSync();
      for (final (i, line) in lines.indexed) {
        if (!line.contains('HubAlertDialog(')) continue;
        // 整えた書き方では、閉じるかっこの字下げが、開いた行とそろう。
        final indent = line.substring(0, line.length - line.trimLeft().length);
        final body = lines
            .skip(i + 1)
            .takeWhile((l) => !l.startsWith('$indent)'))
            .join('\n');
        if (!body.contains('DialogScroll(')) {
          stuck.add('${file.path}:${i + 1}');
        }
        checked++;
      }
    }
    expect(stuck, isEmpty);
    expect(checked, greaterThan(50));
  });

  for (final size in [const Size(1280, 900), const Size(390, 800)]) {
    testWidgets('閉じるボタンは、取り消しのボタンと同じ値で閉じ、長い題名でも右上に残る（${size.width.toInt()}幅）', (
      tester,
    ) async {
      final opener = await _open(
        tester,
        (dialog) => HubAlertDialog(
          title: const Text('とても長い題名のダイアログで、狭い画面では二行以上に折り返す題名'),
          onClose: () => Navigator.pop(dialog, false),
          content: const Text('本文'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('やめる'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('する'),
            ),
          ],
        ),
        size: size,
      );
      // ダイアログの面（まわりの余白を除く）。
      final dialog = tester.getRect(
        find.descendant(of: find.byType(Dialog), matching: find.byType(Material)).first,
      );
      final close = tester.getRect(find.byKey(const Key('dialog-close')));
      expect(dialog.right - close.right, inInclusiveRange(8, 16));
      expect(close.top - dialog.top, inInclusiveRange(8, 20));
      expect(
        tester.getRect(find.textContaining('とても長い題名')).right,
        lessThanOrEqualTo(close.left),
      );
      await tester.tap(find.byKey(const Key('dialog-close')));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(opener.result, false);
    });
  }

  testWidgets('取り消せない間は、閉じるボタンも、枠の外も、「戻る」も効かない', (tester) async {
    await _open(
      tester,
      (dialog) => const HubAlertDialog(title: Text('保存中'), onClose: null),
    );
    final button = tester.widget<IconButton>(
      find.byKey(const Key('dialog-close')),
    );
    expect(button.onPressed, isNull);
    await tester.tap(find.byKey(const Key('dialog-close')), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.text('保存中'), findsOneWidget);
    // 閉じてしまうと、失敗を伝えるところがなくなる。
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    expect(find.text('保存中'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('保存中'), findsOneWidget);
  });

  for (final size in [const Size(1280, 900), const Size(390, 800)]) {
    testWidgets('メモを追加のフォームは、右上の閉じるボタンで閉じる（${size.width.toInt()}幅）', (
      tester,
    ) async {
      await openSample(tester, size);
      await tester.tap(find.byKey(const Key('new-memo')).first);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('memo-text')), findsOneWidget);
      await tester.tap(find.byKey(const Key('dialog-close')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('memo-text')), findsNothing);
      expect(topTitle(tester), '今日');
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('記録の詳細の上で開いたフォームを閉じるボタンで閉じても、詳細は残る', (tester) async {
    await openSample(tester, const Size(1280, 900));
    await openRecord(tester);
    final title = topTitle(tester);
    await tester.tap(find.byKey(const Key('new-memo')).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('dialog-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('memo-text')), findsNothing);
    expect(topTitle(tester), title);
    expect(recordPage, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Macの「ContextHub Clientについて」は、ライセンスを開けて、閉じるボタンで閉じる', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.menu,
      (call) async => null,
    );
    try {
      await openSample(tester, const Size(1280, 900));
      await settleRows(tester);
      final bar = tester.widget<PlatformMenuBar>(find.byType(PlatformMenuBar));
      final about = (bar.menus.first as PlatformMenu).menus
          .expand((g) => (g as PlatformMenuItemGroup).members)
          .cast<PlatformMenuItem>()
          .firstWhere((i) => i.label == 'ContextHub Clientについて');
      about.onSelected!();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('about-dialog')), findsOneWidget);
      expect(find.textContaining('バージョン'), findsOneWidget);
      await tester.tap(find.text('ライセンスを表示'));
      await tester.pumpAndSettle();
      expect(find.byType(LicensePage), findsOneWidget);
      await goBack(tester);
      await tester.pumpAndSettle();
      expect(find.byType(LicensePage), findsNothing);
      expect(find.byKey(const Key('about-dialog')), findsOneWidget);
      await tester.tap(find.byKey(const Key('dialog-close')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('about-dialog')), findsNothing);
      expect(topTitle(tester), '今日');
      expect(tester.takeException(), isNull);
    } finally {
      debugDefaultTargetPlatformOverride = null;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.menu,
        null,
      );
    }
  });
}

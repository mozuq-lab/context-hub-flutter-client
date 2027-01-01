import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show LicenseRegistry;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/appearance.dart';
import 'package:context_hub_client/main.dart' show addFontLicenses;
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/look/buttons.dart';
import 'package:context_hub_client/ui/look/focus_block.dart';
import 'package:context_hub_client/ui/look/icons.dart';
import 'package:context_hub_client/ui/look/look.dart';
import 'package:context_hub_client/ui/look/phrase_text.dart';
import 'package:context_hub_client/ui/theme.dart';

import 'fixtures.dart';
import 'widget_test.dart' show MemoryUIAccess;

/// WCAGの明るさの比。
double contrast(Color a, Color b) {
  double lum(Color c) {
    double f(double v) =>
        v <= .03928 ? v / 12.92 : math.pow((v + .055) / 1.055, 2.4).toDouble();
    return .2126 * f(c.r) + .7152 * f(c.g) + .0722 * f(c.b);
  }

  final x = lum(a), y = lum(b);
  return (math.max(x, y) + .05) / (math.min(x, y) + .05);
}

Widget host(Widget child, {Brightness brightness = Brightness.light}) =>
    MaterialApp(
      theme: hubTheme(brightness),
      home: Scaffold(body: child),
    );

/// 折り返しのモデルが入っていないアプリ。
class _NoModel extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async => throw FlutterError('ありません');
}

void main() {
  group('色', () {
    for (final brightness in Brightness.values) {
      test('$brightness の文字と印は、置く面の上で読める', () {
        final l = HubLook.resolve(brightness);
        for (final (name, ink, faces) in [
          ('本文', l.ink, [l.bg, l.side, l.pane, l.card, l.sel, l.hover]),
          ('補足', l.sub, [l.bg, l.side, l.pane, l.card, l.sel, l.hover]),
          ('日時', l.mute, [l.bg, l.pane, l.card]),
          ('藍', l.acc, [l.bg, l.side, l.pane, l.card, l.sel, l.hover]),
          ('朱', l.shu, [l.bg, l.side, l.pane, l.card, l.shuBg]),
          ('主なボタン', l.onBtn, [l.btn, l.btnHover]),
          ('知らせの操作', l.toastAction, [l.toast]),
        ]) {
          for (final face in faces) {
            expect(
              contrast(ink, face),
              greaterThanOrEqualTo(4.5),
              reason: name,
            );
          }
        }
        // 丸の印と書き込む欄の線は、文字ではないので3以上。
        for (final face in [l.bg, l.pane, l.card]) {
          expect(contrast(l.ring, face), greaterThanOrEqualTo(3));
        }
      });
    }

    test('書体は、画面の文字がゴシック、自分の文は設定に合わせる', () {
      final theme = hubTheme(Brightness.light);
      expect(theme.textTheme.bodyLarge!.fontFamily, hubGothic);
      expect(theme.textTheme.headlineSmall!.fontFamily, hubGothic);
      expect(theme.extension<HubLook>()!.ownStyle().fontFamily, hubMincho);
      final gothic = hubTheme(
        Brightness.dark,
        font: OwnFont.gothic,
      ).extension<HubLook>()!;
      expect(gothic.ownStyle().fontFamily, hubGothic);
      expect(gothic.ownStyle().fontWeight, FontWeight.w400);
    });

    test('すべての印の形を読める', () {
      for (final icon in HubIcons.values) {
        final box = icon.path.getBounds();
        expect(
          box.isEmpty && icon != HubIcons.more,
          isFalse,
          reason: icon.name,
        );
        expect(box.left >= 0 && box.top >= 0, isTrue, reason: icon.name);
        expect(box.right <= 20 && box.bottom <= 20, isTrue, reason: icon.name);
      }
    });
  });

  test('配られている部品は、どれも THIRD_PARTY_NOTICES.txt にライセンスを載せている', () {
    final names = [
      for (final m in RegExp(
        r'^  (\w+):\n(?:    .*\n)*?    source: hosted$',
        multiLine: true,
      ).allMatches(File('pubspec.lock').readAsStringSync()))
        m[1]!,
    ];
    expect(names, containsAll(['intl', 'markdown', 'yaml']));
    final bar = '=' * 72;
    final told = {
      for (final m in RegExp(
        '^$bar\\n(\\w+)(?:（.*）)?\\n$bar\\n(?=\\s*[^=\\s])',
        multiLine: true,
      ).allMatches(File('THIRD_PARTY_NOTICES.txt').readAsStringSync()))
        m[1]!,
    };
    expect(names.where((name) => !told.contains(name)), isEmpty);
  });

  group('同梱する書体', () {
    test('pubspecに書いた書体のファイルがあり、ライセンスを添えている', () {
      final spec = File('pubspec.yaml').readAsStringSync();
      final files = RegExp(r'asset: (assets/fonts/\S+\.ttf)')
          .allMatches(spec)
          .map((m) => m[1]!)
          .toList();
      expect(files, hasLength(4));
      for (final file in files) {
        expect(File(file).existsSync(), isTrue, reason: file);
      }
      final notices = File('THIRD_PARTY_NOTICES.txt').readAsStringSync();
      for (final (name, file) in const [
        ('IBM Plex Sans JP', 'OFL-IBMPlexSansJP.txt'),
        ('Zen Old Mincho', 'OFL-ZenOldMincho.txt'),
      ]) {
        expect(notices, contains('$name（assets/fontsに同梱）'));
        expect(
          File('assets/fonts/$file').readAsStringSync(),
          contains('SIL OPEN FONT LICENSE Version 1.1'),
        );
      }
    });

    testWidgets('「ライセンス」の画面に、書体のライセンスも出す', (tester) async {
      addFontLicenses();
      final names = await tester.runAsync(
        () async => [
          await for (final entry in LicenseRegistry.licenses) ...entry.packages,
        ],
      );
      expect(names, containsAll(['IBM Plex Sans JP', 'Zen Old Mincho']));
    });
  });

  group('文節の折り返し', () {
    tearDown(Phrases.unload);

    /// 描いている文（折り返しを禁じる文字が入ったもの）。
    String drawn(WidgetTester tester) => tester
        .widget<RichText>(
          find.descendant(
            of: find.byType(PhraseText),
            matching: find.byType(RichText),
          ),
        )
        .text
        .toPlainText();

    testWidgets('文節の途中では折り返さず、文字としては元の文のまま扱える', (tester) async {
      await tester.runAsync(Phrases.load);
      const text = '今日は良い天気ですね。';
      expect(Phrases.split(text), ['今日は', '良い', '天気ですね。']);
      await tester.pumpWidget(host(const PhraseText(text)));
      expect(find.text(text), findsOneWidget);
      expect(find.bySemanticsLabel(text), findsOneWidget);
      expect(
        drawn(tester).split('\u2060').join(),
        text,
        reason: '折り返しを禁じる文字のほかは変えない',
      );
      expect(drawn(tester), contains('今\u2060日\u2060は良\u2060い天'));
      // 幅のない文字なので、文の幅は変わらない。
      final wide = tester.getSize(find.byType(PhraseText)).width;
      Phrases.unload();
      await tester.pumpWidget(host(const PhraseText(text, key: Key('plain'))));
      expect(drawn(tester), text);
      expect(tester.getSize(find.byType(PhraseText)).width, wide);
    });

    testWidgets('区切りのモデルを読めなくても、文はそのまま出し、後から読み直せる', (tester) async {
      await tester.runAsync(() => Phrases.load(_NoModel()));
      const text = '今日は良い天気ですね。';
      expect(Phrases.split(text), [text]);
      await tester.pumpWidget(host(const PhraseText(text)));
      expect(find.text(text), findsOneWidget);
      expect(drawn(tester), text);
      await tester.runAsync(Phrases.load);
      expect(Phrases.split(text), hasLength(3));
    });

    testWidgets('狭い幅では、文節の切れ目で折り返す', (tester) async {
      await tester.runAsync(Phrases.load);
      const text = '今日は良い天気ですね。';
      // テストの書体は、1文字の幅が文字の大きさと同じ。7文字分の幅で折り返す。
      List<String> lines() {
        final box = tester.renderObject<RenderParagraph>(
          find.descendant(
            of: find.byType(PhraseText),
            matching: find.byType(RichText),
          ),
        );
        final drawnText = box.text.toPlainText();
        final painter = TextPainter(
          text: box.text,
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: box.constraints.maxWidth);
        final out = <String>[];
        for (var at = 0; at < drawnText.length;) {
          final line = painter.getLineBoundary(TextPosition(offset: at));
          out.add(line.textInside(drawnText).replaceAll('\u2060', ''));
          at = line.end;
        }
        painter.dispose();
        return out;
      }

      Future<List<String>> draw(Key key) async {
        await tester.pumpWidget(
          host(
            Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 14 * 7,
                child: PhraseText(
                  text,
                  key: key,
                  style: const TextStyle(fontSize: 14, letterSpacing: 0),
                ),
              ),
            ),
          ),
        );
        return lines();
      }

      expect(await draw(const Key('phrase')), ['今日は良い', '天気ですね。']);
      Phrases.unload();
      expect(await draw(const Key('plain')), ['今日は良い天気', 'ですね。']);
    });

    testWidgets('英数字と空白のあいだには、折り返しを禁じる文字を入れない', (tester) async {
      await tester.runAsync(Phrases.load);
      expect(Phrases.join('ContextHub Client 0.9'), 'ContextHub Client 0.9');
      expect(Phrases.join(''), '');
      expect(Phrases.join('あ'), 'あ');
      // 絵文字や濁点の結合文字を途中で切らない。
      const family = '👨‍👩‍👧で行く';
      expect(Phrases.join(family).replaceAll('\u2060', ''), family);
      expect(Phrases.join(family), startsWith('👨‍👩‍👧\u2060で'));
    });
  });

  group('見た目の設定', () {
    Future<(HubController, MemoryUIAccess)> open(
      WidgetTester tester, {
      MemoryUIAccess? access,
    }) async {
      tester.view.physicalSize = const Size(1280, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final target = access ?? MemoryUIAccess();
      final c = HubController(
        target,
        sampleLoader: () async => fixture().files,
      );
      addTearDown(c.dispose);
      await tester.pumpWidget(ContextHubApp(key: UniqueKey(), controller: c));
      await tester.pumpAndSettle();
      return (c, target);
    }

    MaterialApp app(WidgetTester tester) =>
        tester.widget<MaterialApp>(find.byType(MaterialApp));

    testWidgets('明るさと書体を変えると、すぐに変わり、次に開いたときも同じになる', (tester) async {
      final (c, access) = await open(tester);
      expect(app(tester).themeMode, ThemeMode.system);
      await c.useSample();
      await tester.pumpAndSettle();
      c.openPage('settings');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings-brightness-2')));
      await tester.pumpAndSettle();
      expect(app(tester).themeMode, ThemeMode.dark);
      await tester.tap(find.byKey(const Key('settings-font-1')));
      await tester.pumpAndSettle();
      final page = tester.element(find.byKey(const ValueKey('settings')));
      expect(Theme.of(page).brightness, Brightness.dark);
      expect(HubLook.of(page).ownStyle().fontFamily, hubGothic);
      expect((jsonDecode(access.states['settings.json']!) as Map)['look'], {
        'brightness': 'dark',
        'font': 'gothic',
      });

      final (again, _) = await open(tester, access: access);
      expect(app(tester).themeMode, ThemeMode.dark);
      expect(again.appearance.value.font, OwnFont.gothic);
      // はじめの設定へ戻したら、設定ファイルにも残さない。
      await again.setAppearance(const HubAppearance());
      expect(
        (jsonDecode(access.states['settings.json']!) as Map).containsKey(
          'look',
        ),
        isFalse,
      );
    });

    testWidgets('左下の印からも、画面を移らずに変えられる', (tester) async {
      final (c, access) = await open(tester);
      await c.useSample();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('nav-look')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('look-panel')), findsOne);
      await tester.tap(find.byKey(const Key('panel-look-brightness-2')));
      await tester.pumpAndSettle();
      expect(app(tester).themeMode, ThemeMode.dark);
      expect(
        (jsonDecode(access.states['settings.json']!) as Map)['look'],
        containsPair('brightness', 'dark'),
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('look-panel')), findsNothing);
      expect(find.byKey(const Key('settings-brightness-2')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    test('知らない値は、はじめの設定として扱う', () {
      for (final value in [
        null,
        1,
        {'brightness': 'sepia', 'font': 3},
      ]) {
        expect(HubAppearance.fromJson(value), const HubAppearance());
      }
    });
  });

  testWidgets('区画の中はTabで1回だけ止まり、矢印で動く', (tester) async {
    final pressed = <String>[];
    Widget button(String name) =>
        TextButton(onPressed: () => pressed.add(name), child: Text(name));
    await tester.pumpWidget(
      host(
        Column(
          children: [
            button('前'),
            FocusBlock(
              child: Column(
                children: [for (final n in 'abc'.split('')) button(n)],
              ),
            ),
            button('後'),
          ],
        ),
      ),
    );
    Future<void> key(LogicalKeyboardKey k) async {
      await tester.sendKeyEvent(k);
      await tester.pump();
    }

    Future<String> focused() async {
      pressed.clear();
      await key(LogicalKeyboardKey.enter);
      return pressed.join();
    }

    await key(LogicalKeyboardKey.tab);
    expect(await focused(), '前');
    await key(LogicalKeyboardKey.tab);
    expect(await focused(), 'a');
    await key(LogicalKeyboardKey.arrowDown);
    expect(await focused(), 'b');
    await key(LogicalKeyboardKey.tab);
    expect(await focused(), '後');
    // 戻ってきたら、前に止まっていたところから続ける。
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await key(LogicalKeyboardKey.tab);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(await focused(), 'b');
  });

  testWidgets('切り替えは、選んでいるものを読み上げでも伝える', (tester) async {
    var value = 'a';
    await tester.pumpWidget(
      host(
        StatefulBuilder(
          builder: (context, set) => HubSegments(
            label: '並び',
            name: 'order',
            values: const [('a', '新しい順'), ('b', '古い順')],
            selected: value,
            onChanged: (v) => set(() => value = v),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('order-1')));
    await tester.pumpAndSettle();
    expect(value, 'b');
    expect(
      tester.getSemantics(find.byKey(const Key('order-1'))),
      isSemantics(isSelected: true, isButton: true, label: '古い順'),
    );
  });
}

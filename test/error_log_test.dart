import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/attention_check.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/app/error_capture.dart';
import 'package:context_hub_client/core/background_check.dart';
import 'package:context_hub_client/core/error_report.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/storage/error_log.dart';
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/error_log_view.dart';
import 'package:context_hub_client/ui/page_titles.dart';

import 'fixtures.dart';
import 'nav_helpers.dart';
import 'widget_test.dart' show MemoryUIAccess;

/// 読み書きの失敗と回数を調べる端末。
class LogAccess extends MemoryUIAccess {
  bool failRead = false, failWrite = false;
  int logWrites = 0;
  BackgroundCheck? check;
  final ended = <(String?, String?)>[];
  @override
  bool get attentionNotificationsSupported => true;
  @override
  Future<BackgroundCheck?> lastBackgroundCheck() async => check;
  @override
  Future<void> finishBackgroundCheck({String? result, String? detail}) async =>
      ended.add((result, detail));
  @override
  Future<String?> readState(String key) async =>
      failRead ? throw StateError('読めない') : super.readState(key);
  @override
  Future<void> writeState(
    String key,
    String value, {
    bool exclusive = false,
  }) async {
    if (key == ErrorLog.fileName) {
      if (failWrite) throw StateError('書けない');
      logWrites++;
    }
    return super.writeState(key, value, exclusive: exclusive);
  }
}

const secret = '採用候補の山田さんの希望年収';

StackTrace trace(int line, {String file = 'ui/app.dart'}) =>
    StackTrace.fromString('''
#0      List.[] (dart:core-patch/growable_array.dart:264:36)
#1      _HubShellState.build.<anonymous closure> (package:context_hub_client/$file:$line:12)
#2      StatefulElement.build (package:flutter/src/widgets/framework.dart:5931:27)
#3      read (file:///Users/someone/private/tool.dart:3:1)
<asynchronous suspension>
$secret
''');

void main() {
  final start = DateTime.utc(2026, 12, 28, 3);

  test('状態ファイルは、記録の送信待ちとして数えない', () {
    expect(CaptureService.nonJournalStates, contains(ErrorLog.fileName));
  });

  test('エラーの文・ファイルのパス・IDを残さず、種類と場所だけを残す', () async {
    final access = LogAccess(),
        log = ErrorLog(access, version: '1.2.3', os: 'macos 15');
    log.page = 'project:prj_secret';
    log.record(FormatException('読めません', secret, 3), trace(120));
    log.record(StateError(secret), null);
    final entries = await log.read();
    expect(entries.map((e) => e.type), ['StateError', 'FormatException']);
    expect(entries[0].places, isEmpty);
    expect(entries[1].places, [
      'lib/ui/app.dart:120 _HubShellState.build.<anonymous closure>',
    ]);
    expect(entries[1].screen, 'project');
    final raw = (await access.readState(ErrorLog.fileName))!,
        text = errorReport(
          entries,
          version: '1.2.3',
          os: 'macos 15',
          screenLabel: errorScreenLabel,
          time: (t) => t.toIso8601String(),
        );
    for (final out in [raw, text]) {
      expect(out, contains('FormatException'));
      expect(out, contains('lib/ui/app.dart:120'));
      for (final hidden in [secret, '山田', '読めません', 'someone', 'prj_secret']) {
        expect(out, isNot(contains(hidden)));
      }
    }
  });

  test('1つのものを開く画面は、IDを落とした種類だけを残す', () {
    for (final (page, kind, title) in [
      ('project:prj_secret', 'project', 'プロジェクト'),
      ('person:PRS-secret', 'person', '人'),
      ('shelf:prj_secret', 'shelf', '資料'),
      (hubLooseShelf, 'shelf', '資料'),
    ]) {
      expect(errorScreen(page), kind);
      expect(errorScreenLabel(kind), title);
    }
  });

  test('アプリのコードが出てこないときは、内側の場所を使う', () {
    expect(
      errorPlaces(
        StackTrace.fromString(
          '#0      RenderBox.layout (package:flutter/src/rendering/box.dart:10:2)\n'
          '#1      _run (dart:async/zone.dart:1525:13)',
        ),
      ),
      [
        'flutter/src/rendering/box.dart:10 RenderBox.layout',
        'dart:async/zone.dart:1525 _run',
      ],
    );
    expect(errorPlaces(StackTrace.current), isNotEmpty);
  });

  test('同じ場所で続くエラーは1件にまとめ、書き込みは間を空ける', () async {
    var now = start;
    final access = LogAccess(), log = ErrorLog(access, now: () => now);
    for (var i = 0; i < 500; i++) {
      log.record(StateError('$i'), trace(1));
      now = now.add(const Duration(milliseconds: 16));
      await Future<void>.delayed(Duration.zero);
    }
    expect(access.logWrites, 1);
    final entries = await log.read();
    expect(entries.single.count, 500);
    expect(entries.single.first, start);
    expect(entries.single.last.isAfter(start), isTrue);
    expect(access.logWrites, 2);
    log.dispose();
  });

  test('20件・30日までを残し、開き直しても回数を引き継ぐ', () async {
    var now = start;
    final access = LogAccess();
    var log = ErrorLog(access, now: () => now);
    for (var i = 1; i <= 25; i++) {
      now = now.add(const Duration(minutes: 1));
      log.record(StateError(''), trace(i));
    }
    expect((await log.read()).map((e) => e.places.single.split(' ').first), [
      for (var i = 25; i > 5; i--) 'lib/ui/app.dart:$i',
    ]);
    log.dispose();
    log = ErrorLog(access, now: () => now);
    log.record(StateError(''), trace(25));
    var entries = await log.read();
    expect(entries, hasLength(20));
    expect(entries.first.count, 2);
    log.dispose();
    now = now.add(const Duration(days: 31));
    log = ErrorLog(access, now: () => now);
    await log.prune();
    expect(
      jsonDecode((await access.readState(ErrorLog.fileName))!)['errors'],
      isEmpty,
    );
    // 消すものがなければ書かない。
    final writes = access.logWrites;
    await ErrorLog(access, now: () => now).prune();
    expect(access.logWrites, writes);
    log.dispose();
  });

  test('長い記録でも、状態ファイルの上限を超えない', () async {
    final access = LogAccess(), log = ErrorLog(access);
    for (var i = 0; i < 20; i++) {
      log.record(
        StateError(''),
        StackTrace.fromString(
          [
            for (var j = 0; j < 6; j++)
              '#$j ${'😀' * 900} (package:context_hub_client/f$i.dart:$j:1)',
          ].join('\n'),
        ),
      );
    }
    expect(await log.read(), hasLength(20));
    final raw = (await access.readState(ErrorLog.fileName))!;
    // 上限を超える分は、古いものから書かない。
    final kept = (jsonDecode(raw) as Map)['errors'] as List;
    expect(kept.length, inInclusiveRange(2, 19));
    expect((kept.first as Map)['places'][0], startsWith('lib/f19.dart'));
    expect(utf8.encode(raw).length, lessThanOrEqualTo(ErrorLog.budget));
    log.dispose();
  });

  test('読み書きに失敗しても投げず、読めない間は上書きしない', () async {
    var now = start;
    final access = LogAccess();
    final first = ErrorLog(access, now: () => now)
      ..record(StateError(''), trace(1));
    await first.read();
    final log = ErrorLog(access, now: () => now);
    access.failRead = true;
    log.record(StateError(''), trace(2));
    expect(await log.read(), hasLength(1));
    expect(access.logWrites, 1);
    access
      ..failRead = false
      ..failWrite = true;
    expect(await log.read(), hasLength(2));
    expect(await log.clear(), isFalse);
    expect(await log.read(), hasLength(2));
    access.failWrite = false;
    expect(await log.clear(), isTrue);
    expect(await log.read(), isEmpty);
    // 壊れた記録は空として扱い、次のエラーを残せる。
    for (final broken in ['{', '[]', '{"version":1,"errors":[1,{"type":2}]}']) {
      await access.writeState(ErrorLog.fileName, broken);
      final again = ErrorLog(access, now: () => now)
        ..record(StateError(''), trace(3));
      expect(await again.read(), hasLength(1));
    }
  });

  testWidgets('組み立てのエラーを記録し、元の扱いも呼ぶ。silentは記録しない', (tester) async {
    final access = LogAccess(), log = ErrorLog(access);
    final before = FlutterError.onError,
        dispatcher = PlatformDispatcher.instance;
    final beforeAsync = dispatcher.onError;
    final seen = <Object>[];
    FlutterError.onError = (d) => seen.add(d.exception);
    dispatcher.onError = null;
    try {
      captureErrors(log);
      await tester.pumpWidget(
        Builder(builder: (_) => throw StateError(secret)),
      );
      FlutterError.onError!(
        FlutterErrorDetails(exception: ArgumentError('x'), silent: true),
      );
      // 受け止められなかった非同期のエラーは、端末の標準の扱いに任せる。
      expect(dispatcher.onError!(UnsupportedError('x'), trace(9)), isFalse);
    } finally {
      FlutterError.onError = before;
      dispatcher.onError = beforeAsync;
    }
    expect(seen, hasLength(2));
    final entries = await tester.runAsync(log.read);
    expect(entries!.map((e) => e.type), ['UnsupportedError', 'StateError']);
    log.dispose();
  });

  group('画面', () {
    Future<(LogAccess, HubController)> open(
      WidgetTester tester, {
      Size size = const Size(1280, 900),
      double scale = 1,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      final access = LogAccess();
      await access.init();
      access.current = fixture(fixtureFiles());
      final c = HubController(
        access,
        sampleLoader: () async => fixtureFiles(),
        errorLog: ErrorLog(access, version: '1.2.3', os: 'macos 15'),
      );
      addTearDown(() {
        c.dispose();
        tester.view.reset();
        tester.platformDispatcher.clearAllTestValues();
      });
      await tester.pumpWidget(ContextHubApp(controller: c));
      await tester.pumpAndSettle();
      await c.activate(const VaultLocation('vault', 'テスト'));
      await tester.pumpAndSettle();
      return (access, c);
    }

    testWidgets('設定から開き、文面をコピーして、記録を消せる', (tester) async {
      final (_, c) = await open(tester);
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      c.errorLog.record(StateError(secret), trace(77));
      c.errorLog.record(StateError(secret), trace(77));
      await openPage(tester, 'settings');
      await tester.scrollUntilVisible(
        find.byKey(const Key('error-log')),
        200,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('settings')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.ensureVisible(find.byKey(const Key('error-log')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('error-log')));
      await tester.pumpAndSettle();
      expect(find.text('StateError'), findsOneWidget);
      expect(find.textContaining('2回'), findsOneWidget);
      expect(find.textContaining('lib/ui/app.dart:77'), findsOneWidget);
      expect(find.textContaining('山田'), findsNothing);
      expect(find.byKey(const Key('error-log-check')), findsNothing);
      await tester.tap(find.byKey(const Key('error-log-copy')));
      await tester.pumpAndSettle();
      expect(copied, contains('- アプリ: 1.2.3\n- OS: macos 15'));
      expect(copied, contains('`lib/ui/app.dart:77'));
      expect(copied, isNot(contains('山田')));
      expect(find.textContaining('コピーしました'), findsOneWidget);
      await tester.tap(find.byKey(const Key('error-log-clear')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('error-log-empty')), findsOneWidget);
      expect(await c.errorLog.read(), isEmpty);
    });

    testWidgets('閉じている間の確認の結果を、通知を使っているときだけ示す', (tester) async {
      final (access, c) = await open(tester);
      access.check = BackgroundCheck(
        start,
        result: 'failed',
        detail: 'StateError lib/a.dart:1 f',
      );
      c.attentionNotify = true;
      showErrorLog(tester.element(find.byType(Scaffold).first), c);
      await tester.pumpAndSettle();
      final line = tester
          .widget<Text>(find.byKey(const Key('error-log-check')))
          .data!;
      expect(line, contains('12:00'));
      expect(line, contains('失敗しました（StateError lib/a.dart:1 f）'));
      // 不具合がなくても、確認の結果を報告に入れられる。
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('error-log-copy')))
            .onPressed,
        isNotNull,
      );
    });

    testWidgets('狭い幅と大きな文字でも、はみ出さない', (tester) async {
      final (_, c) = await open(tester, size: const Size(320, 640), scale: 2);
      for (var i = 0; i < 20; i++) {
        c.errorLog.record(
          StateError(''),
          trace(i, file: 'ui/${'long_name_' * 12}.dart'),
        );
      }
      showErrorLog(tester.element(find.byType(Scaffold).first), c);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const Key('error-log-copy')).hitTestable(),
        findsOneWidget,
      );
    });

    testWidgets('表示できなかった部分から記録を開ける', (tester) async {
      final (_, c) = await open(tester);
      final navigator = tester.state<NavigatorState>(
        find.byType(Navigator).first,
      );
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => Center(child: ErrorPlaceholder(controller: c)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('この部分を表示できませんでした'), findsOneWidget);
      await tester.tap(find.byKey(const Key('error-placeholder')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('error-log-dialog')), findsOneWidget);
    });

    testWidgets('外枠がないところでも、代わりの表示そのものは失敗しない', (tester) async {
      final access = LogAccess();
      final c = HubController(access, sampleLoader: () async => fixtureFiles());
      addTearDown(c.dispose);
      await tester.pumpWidget(ErrorPlaceholder(controller: c));
      expect(tester.takeException(), isNull);
      expect(find.textContaining('開き直してください'), findsOneWidget);
      await tester.tap(find.byKey(const Key('error-placeholder')));
      expect(tester.takeException(), isNull);
      // 幅や高さが決まっていない場所・とても小さい場所。
      for (final child in [
        Row(children: [ErrorPlaceholder(controller: c)]),
        ListView(children: [ErrorPlaceholder(controller: c)]),
        Center(
          child: SizedBox(
            width: 12,
            height: 6,
            child: ErrorPlaceholder(controller: c),
          ),
        ),
      ]) {
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: MediaQuery(
              data: const MediaQueryData(size: Size(800, 600)),
              child: child,
            ),
          ),
        );
        expect(tester.takeException(), isNull);
      }
    });
  });

  group('閉じている間の確認（Android）', () {
    test('結果を伝え、失敗は種類と場所だけを残す', () async {
      final access = LogAccess();
      await runBackgroundCheck(access);
      expect(access.ended, [('off', null)]);
      access
        ..ended.clear()
        ..failRead = true;
      await runBackgroundCheck(access);
      final (result, detail) = access.ended.single;
      expect(result, 'failed');
      expect(detail, startsWith('StateError'));
      expect(detail, isNot(contains('読めない')));
    });

    test('端末の返す形を読み、どの結果にも説明がある', () {
      expect(BackgroundCheck.parse(null), isNull);
      expect(BackgroundCheck.parse({'startedAt': 0}), isNull);
      expect(BackgroundCheck.parse({'startedAt': 1 << 62}), isNull);
      final v = BackgroundCheck.parse(<Object?, Object?>{
        'startedAt': start.millisecondsSinceEpoch,
        'result': 'nothing',
        'detail': null,
      })!;
      expect(v.startedAt, start);
      final unknown = BackgroundCheck(start).label;
      for (final name in [
        for (final o in AttentionOutcome.values) o.name,
        'failed',
        'timeout',
        'stopped',
      ]) {
        expect(BackgroundCheck(start, result: name).label, isNot(unknown));
      }
    });
  });
}

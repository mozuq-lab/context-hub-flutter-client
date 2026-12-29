import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/intake_features.dart'
    show unassignedScope;
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/next_list.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/hub/hub_view.dart';
import 'package:context_hub_client/ui/hub/item_action_list.dart';
import 'package:context_hub_client/ui/hub/next_candidates.dart';
import 'package:context_hub_client/ui/hub/next_pane.dart';
import 'package:context_hub_client/ui/hub/next_row.dart';
import 'package:context_hub_client/ui/look/look.dart';
import 'package:context_hub_client/ui/look/row.dart';

import 'nav_helpers.dart';
import 'widget_test.dart' show MemoryUIAccess;

/// 画面のはみ出しを探す道具。決めた幅と文字の大きさで画面を開き、下まで送りながら、描いたときの誤り（はみ出しなど）を集める。
/// 見本は`scripts/prepare_layout_fixture.mjs`が本体から作った架空のVault（長い名前・長い項目・件数の多い一覧を含む）。
typedef LayoutCase = ({double width, double scale});

/// 開いて確かめる幅と文字の大きさの組み合わせ。幅は320・360・400・900・1280、文字は標準・1.3倍・2倍のどれもが、少なくとも1回は出る。
const layoutCases = <LayoutCase>[
  (width: 320, scale: 1.0),
  (width: 320, scale: 1.3),
  (width: 360, scale: 2.0),
  (width: 400, scale: 1.3),
  (width: 900, scale: 1.0),
  (width: 900, scale: 2.0),
  (width: 1280, scale: 1.3),
];

final Map<String, String> layoutVault = Map<String, String>.from(
  jsonDecode(File('test/fixtures/layout-vault.json').readAsStringSync()) as Map,
);

class LayoutSweep {
  LayoutSweep(this.tester, this.at);
  final WidgetTester tester;
  final LayoutCase at;
  late final HubController c;

  /// 見つけた誤り（1件1行。同じ画面の同じ場所は1回だけ）。
  final problems = <String>{};
  String _where = '';

  Future<void> _start() async {
    tester.view.physicalSize = Size(at.width, at.width < 600 ? 800 : 900);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = at.scale;
    final access = MemoryUIAccess();
    await access.init();
    access.current = VaultSnapshot(layoutVault);
    c = HubController(access, sampleLoader: () async => layoutVault);
    addTearDown(() {
      c.dispose();
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });
    _where = '最初の画面';
    await tester.pumpWidget(ContextHubApp(controller: c));
    await _settle();
    await c.useSample();
    await _settle();
  }

  /// [body]で画面を開いて集めた誤りを、1行ずつ示して落とす。
  /// 誤りの受け手は、判定の前に必ず元へ戻す（戻す前に落とすと、テストが終わらなくなる）。
  Future<void> run(Future<void> Function() body) async {
    final before = FlutterError.onError;
    FlutterError.onError = _collect;
    try {
      await _start();
      await body();
    } catch (e) {
      problems.add(
        '$_where・$_sizeで止まりました: ${_oneLine('${e is TestFailure ? e.message : e}')}',
      );
    } finally {
      FlutterError.onError = before;
    }
    expect(problems, isEmpty, reason: '\n${problems.join('\n')}');
  }

  /// 動きが止まるまで進める。止まらない画面は、待ち続けずにその名前を示して落とす。
  Future<void> _settle() async {
    try {
      await tester.pumpAndSettle(
        const Duration(milliseconds: 100),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 20),
      );
    } on FlutterError {
      fail('$_whereの動きが止まりません');
    }
  }

  String get _size => '幅${at.width.round()}・文字${at.scale}倍';

  static String _oneLine(String text) =>
      text.replaceAll(RegExp(r'\s+'), ' ').trim();

  void _collect(FlutterErrorDetails details) {
    final text = details.toString();
    final message = _oneLine(details.exceptionAsString());
    // 原因のウィジェットを書いた場所（アプリのファイルと行）。
    final file = RegExp(r'(lib/[\w/]+\.dart:\d+)').firstMatch(text)?[1];
    problems.add('$_where・$_size: $message（${file ?? '場所は不明'}）');
  }

  /// 画面を開き、いちばん下まで送る。[title]は画面の題名（別の画面を開いたまま通ったことにしない）。
  Future<void> page(String page, String title) async {
    _where = '$title（$page）';
    c.openPage(page);
    await _settle();
    expect(topTitle(tester), title, reason: '$_whereを開けませんでした');
    await scrollThrough();
  }

  /// 開いている画面のどこかに[found]があるか（先頭から下まで送って探す）。
  Future<bool> shows(Finder found) => _scroll(until: found);

  /// 開いている画面のボタンを探して押し、次の内容も下まで送る。画面のどこにもなければfalse。
  Future<bool> press(Finder button, String name) async {
    if (!await _scroll(until: button)) return false;
    _where = name;
    await tester.ensureVisible(button);
    await _settle();
    await tester.tap(button);
    await _settle();
    await scrollThrough();
    return true;
  }

  /// ボタンを押して、画面に重ねて開くもの（ダイアログなど）を確かめ、閉じる。開かなければ落とす。
  Future<void> dialog(Finder button, String name) async {
    expect(await press(button, name), isTrue, reason: '$nameを開くボタンがありません');
    expect(_navigator.canPop(), isTrue, reason: '$nameが開きません');
    await closeAll();
  }

  NavigatorState get _navigator =>
      Navigator.of(tester.element(find.byType(HubShell)), rootNavigator: true);

  /// 画面に重ねて開いたもの（ダイアログ・操作の一覧）をすべて閉じる。
  Future<void> closeAll() async {
    _navigator.popUntil((route) => route.isFirst);
    await _settle();
  }

  /// 項目の「…」から開くダイアログを、操作の種類ごとに1回ずつ開いて下まで送る。
  /// 長い名前のプロジェクトの項目で開き、そこにない操作は、出せるほかの項目で開く。画面が開いた操作の名前を返す。
  Future<Set<String>> itemDialogs() async {
    final repo = c.repository!, tried = <ItemOp>{}, opened = <String>{};
    final scopes = [
      'long-names',
      ...repo.projects.keys.where((id) => id != 'long-names'),
      unassignedScope,
    ];
    for (final scope in scopes) {
      await page(
        scope == unassignedScope ? 'next' : 'project:$scope',
        scope == unassignedScope ? '次の一手' : 'プロジェクト',
      );
      final hub = tester.state<HubViewState>(find.byType(HubView));
      for (final item in repo.itemsOf(scope) ?? const <NowItemRef>[]) {
        for (final op in ItemOp.values) {
          final action = hub
              .itemActionsOf(scope, item.key)
              ?.actions
              .where((a) => a.op == op && a.enabled)
              .firstOrNull;
          if (action == null || !tried.add(op)) continue;
          _where = '項目の「${action.label}」（${op.id}）';
          unawaited(hub.runItemAction(action));
          await _settle();
          // 画面を出さずに、そのまま依頼を保存する操作もある。
          if (_navigator.canPop()) opened.add(op.id);
          await scrollThrough();
          await closeAll();
        }
      }
    }
    return opened;
  }

  /// 「次の一手」の行を、出せる操作と付いている印の違うものから1つずつ選び、右の欄（狭い画面では下から出る面）と、
  /// その中で開く「期日」「ほか」を出す（中身は一度に並ぶので、送らなくても誤りが出る）。選んだ行の数を返す。
  Future<int> nextRows() async {
    await page('next', '次の一手');
    final hub = tester.state<HubViewState>(find.byType(HubView)),
        seen = <String>{};
    for (final section in ['next', 'open']) {
      hub.refresh(() => hub.nextSection = section);
      await _settle();
      final wide = at.width >= hubWideWindow,
          view = NextView(
            list: nextListOf(
              c.repository!,
              section: section,
              now: DateTime.now(),
            ),
            wide: wide,
            shape: HubRowShape.columns,
            added: const {},
          );
      for (final row in view.list.rows) {
        final item = row.item;
        final kind = [
          section,
          row.scope == unassignedScope,
          row.candidate,
          row.text.length > 60,
          if (item != null) ...[
            for (final a
                in hub.itemActionsOf(row.scope, item.key)?.actions ??
                    const <ItemAction>[])
              if (a.enabled) a.op.id,
            item.due != null,
            item.steps != null,
            item.notes != null,
            item.references.isNotEmpty,
            item.question != null,
            item.options.isNotEmpty,
          ],
        ].join('|');
        if (!seen.add(kind)) continue;
        _where = '「次の一手」の行の中身（${row.shown}）';
        if (row.candidate) {
          hub.showCandidates();
          await _settle();
        }
        hub.pickNext(row, view);
        await _settle();
        final pane = find.byKey(Key(wide ? 'next-pane' : 'next-sheet'));
        expect(pane, findsOne);
        for (final open in ['pane-due', 'item-more-', 'unassigned-more-']) {
          final button = find.descendant(
            of: pane,
            matching: find.byWidgetPredicate(
              (w) => switch (w.key) {
                ValueKey<String>(:final value) =>
                  open.endsWith('-') ? value.startsWith(open) : value == open,
                _ => false,
              },
            ),
          );
          if (button.evaluate().isEmpty) continue;
          await tester.ensureVisible(button.first);
          await tester.tap(button.first);
          await _settle();
        }
        hub.closeNextPane();
        if (row.candidate) hub.hideCandidates();
        await _settle();
      }
    }
    return seen.length;
  }

  /// 「やることの候補」の全件を並べ、下まで送る。
  Future<void> candidates() async {
    await page('next', '次の一手');
    final hub = tester.state<HubViewState>(find.byType(HubView));
    _where = '「やることの候補」の一覧';
    hub.showCandidates();
    await _settle();
    expect(find.byKey(const Key('next-candidates-note')), findsOne);
    await scrollThrough();
    hub.hideCandidates();
    await _settle();
  }

  /// 反映待ちの一覧と、見た目の設定を開く。
  Future<void> panels() async {
    for (final (button, panel, name) in const [
      ('nav-sync', 'sync-panel', '反映待ちの一覧'),
      ('nav-look', 'look-panel', '見た目の設定'),
    ]) {
      if (at.width < hubWideWindow) {
        await tester.tap(find.byKey(const Key('nav-more')));
        await _settle();
      }
      _where = name;
      final open = find.byKey(Key(button));
      await tester.ensureVisible(open);
      await _settle();
      await tester.tap(open);
      await _settle();
      expect(find.byKey(Key(panel)), findsOne, reason: '$nameが開きません');
      await closeAll();
    }
  }

  /// 今いちばん手前に出ている縦のスクロールを、画面の高さずつ下まで送る。
  Future<void> scrollThrough() async {
    await _scroll();
  }

  /// 本文を下まで送る。[until]を渡すと、それが現れたところで止めてtrueを返す（一覧は、見えている近くだけが作られる）。
  Future<bool> _scroll({Finder? until}) async {
    bool found() => until != null && until.evaluate().isNotEmpty;
    if (found()) return true;
    final scrollables = find.byWidgetPredicate(
      (w) =>
          w is Scrollable &&
          axisDirectionToAxis(w.axisDirection) == Axis.vertical,
    );
    // 入力欄の中のスクロールではなく、いちばん大きい（本文の）スクロールを送る。
    ScrollableState? body;
    var best = 0.0;
    for (final e in scrollables.hitTestable().evaluate()) {
      final state = (e as StatefulElement).state as ScrollableState;
      if (!state.position.hasContentDimensions) continue;
      final size = (e.renderObject! as RenderBox).size,
          area = size.width * size.height;
      if (area > best) {
        best = area;
        body = state;
      }
    }
    if (body == null) return false;
    final position = body.position;
    while (position.pixels < position.maxScrollExtent) {
      position.jumpTo(
        (position.pixels + position.viewportDimension * 0.8).clamp(
          0,
          position.maxScrollExtent,
        ),
      );
      await tester.pump();
      if (found()) return true;
    }
    position.jumpTo(0);
    await _settle();
    return false;
  }
}

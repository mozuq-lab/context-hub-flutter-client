import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/ai/claude_client.dart';
import 'package:context_hub_client/ai/guided_services.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/confirm_list.dart';
import 'package:context_hub_client/core/intake_features.dart'
    show unassignedScope;
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/next_list.dart';
import 'package:context_hub_client/core/record_list.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/storage/capture_service.dart'
    show CaptureDraft;
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/dialogs/capture_dialog.dart';
import 'package:context_hub_client/ui/dialogs/correction_dialog.dart';
import 'package:context_hub_client/ui/hub/confirm_page.dart';
import 'package:context_hub_client/ui/hub/hub_view.dart';
import 'package:context_hub_client/ui/hub/item_action_list.dart';
import 'package:context_hub_client/ui/hub/next_pane.dart';
import 'package:context_hub_client/ui/hub/next_row.dart';
import 'package:context_hub_client/ui/hub/record_ask.dart';
import 'package:context_hub_client/ui/hub/record_nav.dart' show recordNavPane;
import 'package:context_hub_client/ui/hub/record_rows.dart';
import 'package:context_hub_client/ui/hub/records_page.dart';
import 'package:context_hub_client/ui/hub/session.dart' show Asking;
import 'package:context_hub_client/ui/hub/shelf_page.dart';
import 'package:context_hub_client/ui/look/buttons.dart';
import 'package:context_hub_client/ui/look/look.dart';
import 'package:context_hub_client/ui/look/row.dart';
import 'package:context_hub_client/ui/page_titles.dart' show hubLooseShelf;
import 'package:context_hub_client/ui/write_frame.dart';

import 'guided_test.dart' show MemorySecrets;
import 'nav_helpers.dart';
import 'next_access.dart' show SeedAccess, stuckCode;
import 'package:context_hub_client/ui/review_view.dart' show ReviewDetail;
import 'package:context_hub_client/ui/hub/confirm_groups.dart';
import 'package:context_hub_client/core/review_candidates.dart';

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
  /// [vault]は開く見本（渡さなければ[layoutVault]）。[height]は画面の高さ、[keyboard]は、欄に書くときに出るキーボードの高さ
  /// （渡さなければ出さない）。
  LayoutSweep(
    this.tester,
    this.at, {
    Map<String, String>? vault,
    this.height,
    this.keyboard,
  }) : access = SeedAccess(vault ?? layoutVault);
  final WidgetTester tester;
  final LayoutCase at;
  final double? height, keyboard;

  /// [typing]で確かめた欄の数。
  int fields = 0;
  final SeedAccess access;
  late final HubController c;

  /// 見つけた誤り（1件1行。同じ画面の同じ場所は1回だけ）。
  final problems = <String>{};
  String _where = '';

  Future<void> _start() async {
    tester.view.physicalSize = Size(
      at.width,
      height ?? (at.width < 600 ? 800 : 900),
    );
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = at.scale;
    c = HubController(
      access,
      sampleLoader: () async => access.files,
      // 「AIと考える」は、鍵の置き場を読み終えるまで中身を出さない。
      guided: GuidedServices(model: ClaudeClient(), secrets: MemorySecrets()),
    );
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

  /// 「候補の一覧」と、そこに並ぶ候補の詳細（畳んであるところと、使う場所の一覧も）を、すべて開く。開いた詳細の数を返す。
  Future<int> candidates() async {
    await page('candidates', '候補の一覧');
    final review = c.review!,
        items = [...review.pending, ...review.attention, ...review.history];
    for (final item in items) {
      _where = '候補の詳細（${item.label}・${item.status}「${item.title}」）';
      unawaited(_hub.openReview(item.id));
      await _settle();
      expect(topTitle(tester), '候補の詳細', reason: '$_whereを開けませんでした');
      for (final key in const [
        'review-older',
        'review-body-toggle',
        'review-info',
      ]) {
        final all = find.byKey(Key(key));
        for (var i = 0; i < all.evaluate().length; i++) {
          await _tapShown(all.at(i));
        }
      }
      if (find.byKey(const Key('review-target')).evaluate().isNotEmpty) {
        await choose(tester, 'review-target', 'review-place-');
      }
      await scrollThrough();
      Navigator.pop(tester.element(find.byType(ReviewDetail)));
      await _settle();
    }
    return items.length;
  }

  /// プロジェクト[project]（nullなら、プロジェクト未定）の資料の画面と、並ぶ資料（外した資料も）の中身を、すべて開く。
  /// 開いた資料の数を返す。
  Future<int> shelf(String? project) async {
    final repo = c.repository!;
    await page(project == null ? hubLooseShelf : 'shelf:$project', '資料');
    await showInNext(tester, find.byKey(const Key('shelf-removed')));
    await press(find.byKey(const Key('shelf-removed')), '外した資料');
    await scrollThrough();
    final ids = [
      for (final e
          in project == null
              ? repo.unassignedReferences
              : repo.referencesFor(project))
        e.inputId,
      for (final e
          in project == null
              ? repo.unassignedRemovedReferences
              : repo.removedReferencesFor(project))
        e.inputId,
    ];
    for (final id in ids) {
      _where = '資料の中身（$id）';
      _hub.openReference(id);
      await _settle();
      expect(
        find.descendant(
          of: find.byKey(Key(_wide ? 'next-pane' : 'next-sheet')),
          matching: find.byKey(const Key('reference-box')),
        ),
        findsOne,
        reason: '$_whereを開けませんでした',
      );
      _hub.closeNextPane();
      await _settle();
    }
    return ids.length;
  }

  /// 開いている画面のどこかに[found]があるか（先頭から下まで送って探す）。
  Future<bool> shows(Finder found) => _scroll(until: found);

  /// 開いている画面のボタンを探して押し、次の内容も下まで送る。画面のどこにもなければfalse。
  Future<bool> press(Finder button, String name) async {
    if (!await _scroll(until: button)) return false;
    _where = name;
    await tester.ensureVisible(button);
    await _settle();
    await _hold();
    await tester.tap(button);
    await _settle();
    await scrollThrough();
    return true;
  }

  /// 前に押した所に替わって出たボタンも、続けて押した分とみなされないように、間をあける。
  Future<void> _hold() => tester.pump(HubViewState.shiftHold);

  Future<void> _tapShown(Finder target) async {
    await _hold();
    await tapShown(tester, target);
  }

  /// ボタンを押して、画面に重ねて開くもの（ダイアログなど）を確かめ、閉じる。開かなければ落とす。
  Future<void> dialog(Finder button, String name) async {
    expect(await press(button, name), isTrue, reason: '$nameを開くボタンがありません');
    expect(_navigator.canPop(), isTrue, reason: '$nameが開きません');
    await typing();
    await closeAll();
  }

  /// 開いたダイアログの欄に、順に文字を入れる場所を移し、キーボードを出しても、その欄が見えていることを確かめる
  /// （[keyboard]を渡したときだけ）。
  Future<void> typing() async {
    if (keyboard == null) return;
    final fields = find.descendant(
      of: find.byWidgetPredicate((w) => w is AlertDialog || w is WriteFrame),
      matching: find.byType(EditableText),
    );
    for (var i = 0; i < fields.evaluate().length; i++) {
      final state = tester.state<EditableTextState>(fields.at(i));
      if (state.widget.readOnly) continue;
      this.fields++;
      state.widget.focusNode.requestFocus();
      await _settle();
      tester.view.viewInsets = FakeViewPadding(bottom: keyboard!);
      await _settle();
      final caret = _shown(state);
      if (!state.widget.focusNode.hasFocus || caret.height < 14) {
        final name = tester
            .widget<TextField>(
              find
                  .ancestor(of: fields.at(i), matching: find.byType(TextField))
                  .first,
            )
            .decoration;
        problems.add(
          '$_where・$_size: 欄「${name?.labelText ?? name?.hintText}」が、キーボードを出すと見えません（$caret）',
        );
      }
      tester.view.resetViewInsets();
      await _settle();
    }
  }

  /// 書いている行の、いま見えているところ（送る面とキーボードで隠れたところを除く）。
  Rect _shown(EditableTextState text) {
    final editable = text.renderEditable;
    var rect = MatrixUtils.transformRect(
      editable.getTransformTo(null),
      editable.getLocalRectForCaret(text.textEditingValue.selection.extent),
    );
    for (RenderObject? at = editable.parent; at != null; at = at.parent) {
      if (at case final RenderBox box when at is RenderAbstractViewport) {
        rect = rect.intersect(box.localToGlobal(Offset.zero) & box.size);
      }
    }
    return rect.intersect(
      Offset.zero &
          Size(
            tester.view.physicalSize.width,
            tester.view.physicalSize.height - tester.view.viewInsets.bottom,
          ),
    );
  }

  HubViewState get _hub => tester.state<HubViewState>(find.byType(HubView));
  bool get _wide => at.width >= hubWideWindow;

  /// 画面全体に開いた画面（「AIと考える」など）の下でも見つける。
  NavigatorState get _navigator => Navigator.of(
    tester.element(find.byType(HubShell, skipOffstage: false)),
    rootNavigator: true,
  );

  /// 画面に重ねて開いたもの（ダイアログ・操作の一覧）をすべて閉じる。
  Future<void> closeAll() async {
    _navigator.popUntil((route) => route.isFirst);
    await _settle();
  }

  /// 「書く」を、3つの書き方のそれぞれで開く。選んだものの札が並んだところと、「ほか」を開いたところも、下まで送る。
  Future<void> memoDialog() async {
    // 選んだものが残っていると、次の書き方で違う形になる。
    await c.drafts.setEnabled(false);
    for (final (name, way, primary) in const [
      ('メモ', 0, 'save-memo'),
      ('やること', 1, 'action-submit'),
      ('AIと考える', 2, null),
    ]) {
      _where = '「書く」の「$name」';
      unawaited(
        showCapture(tester.element(find.byType(HubShell)), c, ways: true),
      );
      await _settle();
      if (way > 0) await _tapShown(find.byKey(Key('write-way-$way')));
      for (final key in ['memo-text', ?primary]) {
        expect(find.byKey(Key(key)), findsOne, reason: '$keyがありません');
      }
      await scrollThrough();
      await tester.enterText(
        find.byKey(const Key('memo-text')),
        '折り返す長さの文を書いて、下の帯と、選んだものの札が、書く欄と重ならないことを確かめる',
      );
      await _settle();
      final more = find.byKey(const Key('write-more'));
      if (more.evaluate().isNotEmpty) {
        await _tapShown(more);
        _where = '「書く」の「$name」の「ほか」';
        await scrollThrough();
        await typing();
        for (final key in [
          'capture-reference',
          'memo-kind-work-summary',
          'action-effort-quick',
          'action-section-open',
        ]) {
          final choice = find.byKey(Key(key));
          if (choice.evaluate().isEmpty) continue;
          await _tapShown(choice);
          await scrollThrough();
        }
        await _tapShown(more);
        _where = '「書く」の「$name」の札';
        await scrollThrough();
      }
      await typing();
      await closeAll();
    }
    await c.drafts.setEnabled(true);
    await _editDialog();
  }

  /// 「メモを編集」を、直しかけの続きとして（いちばん知らせの多い形で）開く。
  Future<void> _editDialog() async {
    final repo = c.repository!,
        memo = repo.recent.firstWhere(
          (r) => r.kind == 'memo' && repo.correctionChainOf(r.id)?.last == r,
        ),
        shell = tester.element(find.byType(HubShell));
    c.keepWritten(
      c.location!.identity,
      'edit/${memo.metadata['source_event_id'] ?? memo.sourceId}',
      (
        written: (text: memo.body, project: null, from: '前の文'),
        undone: false,
        operation: null,
      ),
    );
    _where = '「メモを編集」';
    unawaited(showCorrection(shell, c, memo));
    await _settle();
    for (final key in ['correction-text', 'correction-elsewhere']) {
      expect(find.byKey(Key(key)), findsOne, reason: '$keyがありません');
    }
    await scrollThrough();
    await typing();
    await closeAll();
  }

  /// プロジェクトの「…」（このプロジェクトについて）を開いて下まで送り、そこから開くダイアログを、操作の種類ごとに1回ずつ開いて
  /// 下まで送る。画面が開いた操作の名前を返す。
  Future<Set<String>> projectDialogs() async {
    final tried = <String>{}, opened = <String>{};
    // 「このプロジェクトについて」の行（右の欄か、下から出る面に並ぶ）。
    final lines = find.byWidgetPredicate(
      (w) =>
          w is HubLine &&
          w.onPressed != null &&
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('project-'),
    );
    Future<bool> about(String id) async {
      await page('project:$id', 'プロジェクト');
      final more = find.byKey(const Key('project-more'));
      if (!await shows(more)) return false;
      return press(more, 'プロジェクトの「…」（$id）');
    }

    for (final id in c.repository!.projects.keys) {
      if (!await about(id)) continue;
      await scrollThrough();
      final names = {
        for (final line in tester.widgetList<HubLine>(lines))
          (line.key! as ValueKey<String>).value,
      };
      await closeAll();
      for (final name in names) {
        if (!tried.add(name) || !await about(id)) continue;
        _where = 'プロジェクトの「…」の「$name」';
        tester.widget<HubLine>(find.byKey(Key(name))).onPressed!();
        await _settle();
        if (!_navigator.canPop()) continue;
        opened.add(name);
        await scrollThrough();
        await typing();
        await closeAll();
      }
    }
    return opened;
  }

  /// 項目の「…」から開くダイアログを、操作の種類ごとに1回ずつ開いて下まで送る。
  /// 長い名前のプロジェクトの項目で開き、そこにない操作は、出せるほかの項目で開く。画面が開いた操作の名前を返す。
  Future<Set<String>> itemDialogs() async {
    final repo = c.repository!, opened = <String>{};
    // 本人が足した項目とAIが拾った項目では、同じ操作でも開く画面が違う。
    final tried = <(ItemOp, bool)>{};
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
      final hub = _hub;
      for (final item in repo.itemsOf(scope) ?? const <NowItemRef>[]) {
        for (final op in ItemOp.values) {
          final action = hub
              .itemActionsOf(scope, item.key)
              ?.actions
              .where((a) => a.op == op && a.enabled)
              .firstOrNull;
          if (action == null || !tried.add((op, item.action))) continue;
          _where = '項目の「${action.label}」（${op.id}）';
          unawaited(hub.runItemAction(action));
          await _settle();
          // 画面を出さずに、そのまま依頼を保存する操作もある。
          if (_navigator.canPop()) opened.add(op.id);
          await scrollThrough();
          await typing();
          await closeAll();
        }
      }
    }
    return opened;
  }

  /// 「次の一手」と、「確認」の「やることの候補」「まだ決めていないこと」の行を、出せる操作と付いている印の違うものから1つずつ選び、
  /// 右の欄（狭い画面では下から出る面）と、その中で開く「期日」「ほか」を出す（中身は一度に並ぶので、送らなくても誤りが出る）。
  /// 選んだ行の数を返す。
  Future<int> rowPanes() async {
    final repo = c.repository!, now = DateTime.now(), seen = <String>{};
    final next = nextListOf(repo, now: now),
        groups = ConfirmGroups(repo, now: now);
    for (final (section, list, rows) in [
      ('next', next, next.rows.where((r) => !r.candidate)),
      (ConfirmGroup.candidate.name, next, groups.candidates),
      (ConfirmGroup.open.name, groups.openList, groups.open),
    ]) {
      if (rows.isEmpty) continue;
      if (section == 'next') {
        await page('next', '次の一手');
      } else {
        await confirmGroup(ConfirmGroup.values.byName(section));
      }
      final view = NextView(
        list: list,
        wide: _wide,
        shape: HubRowShape.columns,
        added: const {},
      );
      for (final row in rows) {
        final item = row.item;
        final kind = [
          section,
          row.scope == unassignedScope,
          row.text.length > 60,
          if (item != null) ...[
            for (final a
                in _hub.itemActionsOf(row.scope, item.key)?.actions ??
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
        _where = '行の中身（$section・${row.shown}）';
        _hub.pickNext(row, view);
        await _settle();
        final pane = find.byKey(Key(_wide ? 'next-pane' : 'next-sheet'));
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
        _hub.closeNextPane();
        await _settle();
      }
    }
    return seen.length;
  }

  /// 「記録」の、絞り込み・検索欄の手がかり・AIに頼む欄・1日分の一覧と、種類や状態の違う1件ずつの中身（右の欄か、下から出る面）を
  /// 出す。中身を出した種類を返す。
  Future<Set<String>> recordScreens() async {
    await page('recent', '記録');
    final kinds = <String>{}, book = _hub.book;
    Future<void> show(String kind, String name, VoidCallback open) async {
      if (!kinds.add(kind)) return;
      _where = '「記録」の中身（$kind・$name）';
      open();
      await _settle();
      final pane = find.byKey(Key(_wide ? 'next-pane' : 'next-sheet'));
      expect(pane, findsOne, reason: '$_whereを開けませんでした');
      final more = find.descendant(
        of: pane,
        matching: find.byKey(const Key('record-more')),
      );
      if (more.evaluate().isNotEmpty) {
        await tester.ensureVisible(more);
        await tester.tap(more);
        await _settle();
      }
      _hub.closeNextPane();
      await _settle();
    }

    for (final e in [
      ...book.entries,
      for (final day in c.repository!.dayDates) ...book.onDay(day),
    ]) {
      if (e.kind == RecordKind.review) continue;
      final kind = [
        e.kind.name,
        if (e.unread) '読めない',
        if (e.edited) '編集済み',
        if (e.idea != null) 'アイデア',
        if (e.memo?.root.attachment != null) 'ファイル',
        if (e.done?.item != null) '一覧にある',
      ].join('・');
      await show(kind, e.id, () => _hub.openEntry(e, wide: _wide));
    }
    for (final ask in book.asks) {
      await show(
        ask.ask == null ? '調べた結果' : '答え・${ask.ask!.answer?.status}',
        ask.id,
        () => _hub.openPane(ask.id, wide: _wide),
      );
    }
    if (!_wide) {
      await show('日付・ふりかえり・人', '入口', () {
        _hub.openPane(recordNavPane, wide: false);
      });
    }

    expect(
      await press(find.byKey(const Key('search-more')), '「記録」の絞り込み'),
      isTrue,
    );
    for (final tab in RecordTab.values) {
      _where = '「記録」の「${tab.label}」';
      _hub.findBy(RecordQuery(tab: tab, project: 'long-names', days: 365));
      await _settle();
      await scrollThrough();
    }
    for (final day in c.repository!.dayDates.reversed.take(4)) {
      _where = '「記録」の1日分（$day）';
      _hub.findDay(day);
      await _settle();
      await scrollThrough();
    }
    _hub.clearFind();
    await _settle();
    // 検索欄に止まると、最近開いたものとタグが出る。
    final query = find.byKey(const Key('search-query'));
    expect(await shows(query), isTrue);
    _where = '「記録」の検索欄の手がかり';
    await tester.ensureVisible(query);
    await tester.tap(query);
    await _settle();
    expect(find.byKey(const Key('search-hints')), findsOne);
    for (final words in ['文', '折り返す 長さ', '見つからない語']) {
      _where = '「記録」で「$words」を探した結果';
      await tester.enterText(query, words);
      await _settle();
      await scrollThrough();
    }
    await tester.enterText(query, '');
    await _settle();
    for (final (what, name) in const [
      (Asking.ask, 'AIに聞く'),
      (Asking.research, '調べてまとめる'),
    ]) {
      _where = '「記録」の「$name」の欄';
      _hub.openAsking(what);
      await _settle();
      expect(await shows(find.byKey(const Key('ask-close'))), isTrue);
      await scrollThrough();
      _hub.closeAsking();
      await _settle();
    }
    return kinds;
  }

  /// 「確認」の、まとめて見るものの[group]を開き、下まで送る。
  Future<bool> confirmGroup(ConfirmGroup group) async {
    if (tester.widget<HubView>(find.byType(HubView)).page != 'review') {
      await page('review', '確認');
    }
    _where = '「確認」の「${group.title}」';
    _hub.openConfirm(group);
    await _settle();
    expect(
      find.byKey(const Key('confirm-group-title')),
      findsOne,
      reason: '$_whereを開けませんでした',
    );
    await scrollThrough();
    // いちばん下に畳んだものも開く。
    return press(
      find.byKey(const Key('confirm-readings')),
      '「確認」の「${group.title}」の「AIの読み取り」',
    );
  }

  /// 「確認」のカードを、「あとで」で順に送りながら全部出す。狭い画面では、カードごとに一覧も開く。出したカードの種類を返す。
  Future<Set<String>> confirmCards() async {
    await page('review', '確認');
    final kinds = <String>{},
        kind = find.byKey(const Key('confirm-kind')),
        later = find.byKey(const Key('confirm-later')),
        list = find.byKey(const Key('confirm-list-open'));
    for (var i = 0; i < 20 && kind.evaluate().isNotEmpty; i++) {
      final name = tester.widget<Text>(kind).data!;
      _where = '「確認」のカード（$name）';
      kinds.add(name);
      // 前のカードの案内が下に残っていると、一覧への入口や、送った先のボタンに重なる。
      ScaffoldMessenger.of(tester.element(kind)).clearSnackBars();
      await scrollThrough();
      final wait = find.byKey(const Key('confirm-wait'));
      if (wait.evaluate().isNotEmpty) {
        await tester.ensureVisible(wait);
        await tester.tap(wait);
        await _settle();
        expect(find.byKey(const Key('confirm-days-7')), findsOne);
        await scrollThrough();
      }
      if (!_wide) {
        await _tapShown(list);
        await scrollThrough();
        await _tapShown(find.byKey(const Key('confirm-back-to-card')));
      }
      // カードが替わった直後と、一覧から戻った直後は、続けて押した1回を受けない。
      await settleRows(tester);
      await _tapShown(later);
      await settleRows(tester);
    }
    _where = '「確認」のカードを見終えたところ';
    expect(find.byKey(const Key('confirm-seen')), findsOne);
    await scrollThrough();
    return kinds;
  }

  /// 「今日やること」を選ぶ画面と、今日を締める画面。
  Future<void> dayScreens() async {
    await page('home', '今日');
    for (final (button, inside, name) in const [
      ('today-pick', 'pick-done', '今日やることを選ぶ画面'),
      ('today-close', 'day-close-submit', '今日を締める画面'),
    ]) {
      final open = find.byKey(Key(button));
      expect(await shows(open), isTrue, reason: '$nameへの入口がありません');
      _where = name;
      await _tapShown(open);
      expect(find.byKey(Key(inside)), findsOne, reason: '$nameが開きません');
      await scrollThrough();
      if (_navigator.canPop()) {
        await closeAll();
      } else {
        await _tapShown(find.byKey(Key(inside)));
      }
    }
  }

  /// 反映待ちの一覧と、見た目の設定を開く。狭い画面の反映待ちの印は、待っているものか失敗があるときだけ出る。
  Future<void> panels() async {
    await page('home', '今日');
    for (final (button, panel, name) in [
      (_wide ? 'nav-sync' : 'bar-sync', 'sync-panel', '反映待ちの一覧'),
      ('nav-look', 'look-panel', '見た目の設定'),
    ]) {
      _where = name;
      await _tapShown(find.byKey(Key(button)));
      expect(find.byKey(Key(panel)), findsOne, reason: '$nameが開きません');
      await scrollThrough();
      await closeAll();
    }
  }

  /// この端末から依頼を2件送り、1件を受け付けられなかったことにする（「反映待ち」と「確認」の失敗を出すため）。
  Future<void> sendTwo() async {
    final repo = c.repository!,
        project = repo.actionableProjects.firstWhere(
          (p) => p.nowItems.any((i) => i.action),
        ),
        items = project.nowItems.where((i) => i.action).toList();
    for (final item in items.take(2)) {
      await c.requestItemEffort(project.id, item.key, 'quick');
    }
    access.refuse(access.requests.keys.first);
    await c.reload();
    await _settle();
    expect(c.reflection.refused, hasLength(1));
    expect(c.reflection.waiting, isNotEmpty);
  }

  /// 「送ったものの一覧」に、様子の違うものをひととおり並べ、1件ずつの中身（右の欄か、下から出る面）を出す。出した中身の様子を返す。
  Future<Set<String>> sentPanes() async {
    var op = 0;
    Future<String> memo() async => (await c.save(
      CaptureDraft(
        operationId: '0b9f5c1e-6c0a-4a52-9a35-0000000000${op++ + 10}',
        text:
            '${'長い見出しの、保存したメモの1行目がどこまでも続く。' * 6}\n\n'
            '${'https://example.com/very/long/address/without/any/space/' * 3}\n',
        kind: 'memo',
      ),
    )).requestId;
    await c.withdrawRequest(await memo());
    // 取り消しが間に合わなかったもの。
    final late = await memo(), raw = access.requests[late]!;
    await c.withdrawRequest(late);
    access.requests[late] = raw;
    access.accept(late);
    access.requests.remove(late);
    access.refuse(await memo(), conflict: true);
    access.refuse(await memo(), code: stuckCode);
    access.refuse(await memo());
    await memo();
    // 保存できなかったもの。
    access.full = true;
    await memo();
    access.full = false;
    await c.reload();
    await page('intake', '送ったものの一覧');
    final seen = <String>{};
    Future<void> show(String kind, String id) async {
      if (!seen.add(kind)) return;
      _where = '「送ったものの一覧」の中身（$kind）';
      _hub.openPane('intake:$id', wide: _wide);
      await _settle();
      expect(
        find.descendant(
          of: find.byKey(Key(_wide ? 'next-pane' : 'next-sheet')),
          matching: find.byKey(const Key('intake-request')),
        ),
        findsOne,
        reason: '$_whereを開けませんでした',
      );
      _hub.closeNextPane();
      await _settle();
    }

    for (final s in c.repository!.intake) {
      await show(
        [s.state, if (s.retrying) '途中', if (s.written) '文'].join('・'),
        s.id,
      );
    }
    for (final w in c.withdrawnRequests) {
      await show('取り消した${c.withdrawnTooLate(w) ? '・遅れ' : ''}', w.requestId);
    }
    return seen;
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

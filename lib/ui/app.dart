import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/appearance.dart';
import '../core/repository.dart';
import 'parts.dart';
import '../app/controller.dart';
import 'views.dart';
import 'preference_sync_view.dart';
import 'guided_view.dart';
import '../core/models.dart';
import '../core/capture_progress.dart';
import '../core/parser.dart' show clip;
import '../app_version.dart';
import 'shortcuts.dart';
import 'theme.dart';
import 'undo.dart';
import 'page_titles.dart';
import 'dialogs/connect_dialog.dart';
import 'dialogs/guide_dialog.dart';
import 'dialogs/settings_dialogs.dart';
import 'error_log_view.dart';
import 'hub/quick_add.dart';
import 'look/appearance_controls.dart';
import 'look/icons.dart';
import 'look/keep_in_view.dart';
import 'look/look.dart';
import 'look/tap.dart';
import 'shell/sync_panel.dart';

part 'shell/lifecycle.dart';
part 'shell/menus.dart';
part 'shell/navigation.dart';
part 'shell/settings.dart';

class ContextHubApp extends StatelessWidget {
  const ContextHubApp({super.key, required this.controller});
  final HubController controller;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: controller.appearance,
    builder: (context, look, home) => MaterialApp(
      title: 'ContextHub Client',
      debugShowCheckedModeBanner: false,
      theme: hubTheme(Brightness.light, font: look.font),
      darkTheme: hubTheme(Brightness.dark, font: look.font),
      themeMode: switch (look.brightness) {
        HubBrightness.auto => ThemeMode.system,
        HubBrightness.light => ThemeMode.light,
        HubBrightness.dark => ThemeMode.dark,
      },
      builder: hubThemeForWidth,
      home: home,
    ),
    child: HubShell(controller: controller),
  );
}

class HubShell extends StatefulWidget {
  const HubShell({super.key, required this.controller});
  final HubController controller;
  @override
  State<HubShell> createState() => _HubShellState();
}

class _HubShellState extends State<HubShell> {
  String page = 'home';
  final searchFocus = FocusNode(debugLabel: 'search-query');

  /// 「次の一手」の1行で足す欄の書きかけ。設定を開いてもVaultを切り替えても失わないよう、画面の外で持つ。
  final quickAdd = QuickAddDrafts();

  /// 本文の領域の画面の重なり。記録や候補の詳細はここへ開き、サイドバーを残す。
  final contentNavigator = GlobalKey<NavigatorState>();
  final shellScaffold = GlobalKey<ScaffoldState>();

  /// 詳細を開いたときのVault。Vaultが変わったら、前のVaultの詳細を閉じる。
  String? shownVault;

  /// 画面全体のショートカットを受けるフォーカス。入力欄が消えて画面の外へ外れたら、ここへ戻す。
  final shellFocus = FocusNode(debugLabel: 'hub-shell');
  HubController get c => widget.controller;

  /// 前面に戻ったこと・前面にある間の時間の経過を受けて、同期で届いた変更を確かめる。
  late final AppLifecycleListener _lifecycle;
  Timer? _autoReloadTimer;

  /// 記録の画面でタグを押した回数（[HubController.tagSearches]）のうち、検索の画面を開いた分。
  int _tagSearchesShown = 0;

  /// 記録の本文の [[ ]] リンクからプロジェクト・人の画面を開いた回数（[HubController.pageRequests]）のうち、開いた分。
  int _pageRequestsShown = 0;

  /// 前面に戻ったときは、この時間より前に読み込んでいたら確かめる（すぐ切り替えたときに読み直さない）。
  static const _resumeAfter = Duration(seconds: 20);

  /// ウインドウを閉じている（隠れている）間に確かめる間隔。
  static const _hiddenReloadEvery = Duration(minutes: 5);
  @override
  void initState() {
    super.initState();
    // ショートカットやウィジェットからの起動は、保存先を読み終えてから扱う。
    c.restore().whenComplete(_launch);
    c.access.listenLaunchActions(_launch);
    FocusManager.instance.addListener(keepFocus);
    resetNotices();
    c.addListener(_announce);
    noticeHeld.addListener(_announce);
    c.addListener(_followTagSearch);
    c.addListener(_followPageRequest);
    _lifecycle = AppLifecycleListener(
      onResume: () {
        final checked = c.lastCheckedAt;
        if (checked == null ||
            DateTime.now().difference(checked) >= _resumeAfter) {
          _autoReload();
        }
        _startAutoReloadTimer();
      },
      // ウインドウが見えている間は、前面になくても同じ間隔で確かめる。
      onShow: () {
        c.setShown(true);
        _startAutoReloadTimer();
      },
      // Macはウインドウを閉じても動き続け、ドックに件数を出し続けるため、間隔を空けて確かめ続ける。
      onHide: () {
        c.setShown(false);
        if (c.access.dockBadgeSupported) {
          _startAutoReloadTimer(hidden: true);
        } else {
          _autoReloadTimer?.cancel();
        }
      },
    );
    _startAutoReloadTimer();
  }

  /// 記録の画面でタグが押されたら、詳細を閉じて検索の画面を開く（絞り込みは検索の画面がタグを受け取って行う）。
  void _followTagSearch() {
    if (!mounted || c.tagSearches == _tagSearchesShown) return;
    _tagSearchesShown = c.tagSearches;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      show('search');
      // 保存の途中などで移れなかったときは、押したタグを捨てる（後で検索を開いたときに、書いた検索語を消して絞り込まない）。
      if (page != 'search') c.tagSearch = null;
    });
  }

  /// 記録の本文の [[ ]] リンクでプロジェクト・人が押されたら、詳細を閉じてその画面を開く。
  void _followPageRequest() {
    if (!mounted || c.pageRequests == _pageRequestsShown) return;
    _pageRequestsShown = c.pageRequests;
    final target = c.pageRequest;
    c.pageRequest = null;
    if (target == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // 「使い方を探す」からは、入力の画面も開ける。
      final form = switch (target) {
        'capture' => HubCommand.newMemo,
        'action' => HubCommand.newAction,
        'guided' => HubCommand.guided,
        _ => null,
      };
      if (form == null) {
        show(target);
      } else {
        command(form);
      }
    });
  }

  /// 自動の知らせを出す予約をしたか。
  bool _announcing = false;

  /// 自動の知らせを今出せるか。読み込み・保存・入力・確認の途中と、本人の操作の結果の案内が出ている間は待ち、
  /// 終わった後の次の変化で知らせる。
  bool get _canAnnounce =>
      mounted && !c.loading && !c.saving && !c.composing && !noticeHeld.value;

  /// 自動の知らせ（反映を待っていた「未解決に戻す」と、足した問いの「選択肢を並べる」と、この端末から保存したメモの進み具合）を1つ出す。
  /// 操作の結果の案内より先に取り出して消してしまわないよう、描いた後にもう一度確かめてから取り出す。
  void _announce() {
    if (_announcing || !_canAnnounce) return;
    if (!c.hasReopenOffer && !c.hasOptionsOffer && !c.hasCaptureNotices) {
      return;
    }
    _announcing = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _announcing = false;
      if (!_canAnnounce) return;
      if (!_offerReopen() && !_offerOptions()) _announceCaptures();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// 「取り消す」を押したときに反映待ちだった項目が反映されていたら、「未解決に戻す」を案内する。出したらtrue。
  bool _offerReopen() {
    final offer = c.takeReopenOffer();
    if (offer == null) return false;
    final vault = c.location?.identity;
    notice(
      context,
      '「${clip(offer.display, 40)}」が反映されました。元の欄へ戻せます。',
      action: (
        label: '未解決に戻す',
        onPressed: () {
          if (mounted) reopenReported(context, c, offer, vault: vault);
        },
      ),
    );
    return true;
  }

  /// この端末から足した問いが未解決に載ったら、「選択肢を並べる」を案内する。出したらtrue。
  bool _offerOptions() {
    final offer = c.takeOptionsOffer();
    if (offer == null) return false;
    final vault = c.location?.identity;
    notice(
      context,
      '「${clip(offer.item.text, 40)}」が未解決に載りました。',
      action: (
        label: '選択肢を並べる',
        onPressed: () {
          if (!mounted) return;
          // 案内を出した後にVaultが切り替わっていたら、別のVaultへ依頼を書かない。
          if (c.location?.identity != vault) {
            notice(context, 'Vaultが切り替わったため、ここで止めました。');
            return;
          }
          // 案内を出してから、別の端末で選択肢を並べた・片付けた・移した問いには、空の画面から上書きしない。
          final now = c.repository
              ?.itemsOf(offer.projectId)
              ?.where((i) => i.key == offer.item.key)
              .firstOrNull;
          if (now == null ||
              now.resolved ||
              now.options.isNotEmpty ||
              c.repository!.itemRequestIdFor(now.key) != null ||
              c.repository!.optionsRequestIdFor(now.key) != null) {
            notice(context, 'この問いは、案内を出した後に変わりました。プロジェクトの画面で確かめてください。');
            return;
          }
          editItemOptions(context, c, offer.projectId, now);
        },
      ),
    );
    return true;
  }

  /// この端末から保存したメモが、Miniで受け付けられた・整理された・受け付けられなかったことを知らせる。
  void _announceCaptures() {
    final message = captureNoticeText(c.takeCaptureNotices());
    if (message.text.isEmpty) return;
    notice(
      context,
      message.text,
      automatic: true,
      action: (
        label: message.page == 'intake' ? '保存と反映' : '最近のメモ',
        onPressed: () {
          if (idle && c.repository != null) show(message.page);
        },
      ),
    );
  }

  @override
  void dispose() {
    _autoReloadTimer?.cancel();
    _lifecycle.dispose();
    c.removeListener(_announce);
    noticeHeld.removeListener(_announce);
    c.removeListener(_followTagSearch);
    c.removeListener(_followPageRequest);
    FocusManager.instance.removeListener(keepFocus);
    searchFocus.dispose();
    quickAdd.dispose();
    shellFocus.dispose();
    super.dispose();
  }

  /// 入力欄が閉じたり画面が変わったりしてフォーカスがこの画面のルートへ戻ったときだけ、ショートカットが届くよう戻す。
  /// フォームや確認（別のルート）を開いている間は奪わない。
  /// アプリが背後に回ったとき（フォーカスが最上位へ移る）は触らず、OSが元の入力欄へ戻すのに任せる。
  void keepFocus() {
    if (!mounted ||
        shellFocus.hasFocus ||
        !shellFocus.canRequestFocus ||
        !idle) {
      return;
    }
    final scope = shellFocus.enclosingScope;
    if (scope != null &&
        scope != FocusManager.instance.rootScope &&
        FocusManager.instance.primaryFocus == scope) {
      shellFocus.requestFocus();
    }
  }

  /// フォームや確認が開いている間は、メニューからの操作を受け付けない（画面のショートカットはその外に届かない）。
  bool get idle =>
      mounted &&
      (ModalRoute.of(context)?.isCurrent ?? true) &&
      !contentPopupOpen;

  /// [navigator]のいちばん上の画面（何も閉じない）。
  static Route<dynamic>? topRoute(NavigatorState? navigator) {
    Route<dynamic>? top;
    navigator?.popUntil((route) {
      top ??= route;
      return true;
    });
    return top;
  }

  /// 本文の領域に、選択肢の一覧などのポップアップが開いているか。
  bool get contentPopupOpen =>
      topRoute(contentNavigator.currentState) is PopupRoute;

  /// メニュー（drawer）が開いているか。Androidの「戻る」では先にメニューを閉じる。
  bool drawerOpen = false;
  bool get canCompose =>
      c.repository != null && c.captureWarning == null && !c.loading;
  bool get canReload => c.location != null && !c.loading;

  /// 次の一手を追加できるか（メモを書ける状態で、本体が行動の追加に対応し、保存の途中でない）。
  bool get canAct => canCompose && !c.saving && canAddAction(c);
  static const _noActionAdd = 'Mac miniの本体が次の一手の直接追加に対応していないか、追加先がありません。';

  /// 画面の外の入口（右下のボタン・サイドバー・キーボード・アイコン長押し）から次の一手を追加する。
  /// プロジェクトの画面からは、そのプロジェクトを最初に選んでおく。それ以外は、買い物のような単発のやることを足しやすいよう、プロジェクト未定を選んでおく。
  Future<void> addAction() =>
      showActionAdd(context, c, unassigned: true, initialProject: openProject);
  String? get openProject =>
      page.startsWith('project:') ? page.substring(8) : null;

  /// 画面を切り替える。開いた画面で判断できる判断待ちは、見たものとして既読にする。
  /// 本文の領域に開いている詳細（記録・候補など）は閉じて、選んだ画面を出す。
  void show(String target) {
    // 保存の途中で詳細を閉じると、結果の案内を出せなくなるため、終わるまで待ってもらう。
    if (c.saving && (contentNavigator.currentState?.canPop() ?? false)) {
      notice(context, '保存が終わってから、ほかの画面へ移ってください。');
      return;
    }
    closeDetails();
    setState(() => page = target);
    c.showPage(target);
  }

  /// 本文の領域に重ねて開いた詳細をすべて閉じる。
  void closeDetails() =>
      contentNavigator.currentState?.popUntil((route) => route.isFirst);

  void goTo(String target) {
    if (!idle || c.repository == null) return;
    show(target);
    if (target == 'search') {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) searchFocus.requestFocus();
      });
    }
  }

  Future<void> run(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      if (mounted) {
        notice(context, HubController.message(e));
      }
    }
  }

  /// メニューの項目が選ばれているか。ふりかえりは週次レビューを、人は一人ひとりの画面も含む。
  bool selectedPage(String target) =>
      page == target ||
      (target == 'digest' && page == 'weekly') ||
      (target == 'people' && page.startsWith('person:'));

  /// 下のタブに置く、毎日使う画面（狭い画面）。広い画面ではサイドバーの上段に同じ順で並べる。
  static const primaryPages = [
    ('home', 'ホーム', Icons.home_outlined, Icons.home),
    ('next', '次の一手', Icons.checklist_outlined, Icons.checklist),
    ('review', '確認待ち', Icons.fact_check_outlined, Icons.fact_check),
    ('recent', '最近のメモ', Icons.notes_outlined, Icons.notes),
  ];

  /// 本文の領域に詳細などを重ねているか。右下の「メモを追加」を隠すのに使う。
  bool detailOpen = false;

  /// 本文の領域の画面の重なりの変化を受けて、[detailOpen]を更新する。
  late final _contentObserver = _ContentObserver(() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final open = contentNavigator.currentState?.canPop() ?? false;
      if (open != detailOpen) setState(() => detailOpen = open);
    });
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: c,
    builder: (context, _) {
      final width = MediaQuery.sizeOf(context).width,
          wide = width >= hubWideWindow,
              // 窓の幅がないときは、左の並びを印だけに縮め、ほかの画面はメニューから開く。
              narrowNav =
              wide && width < hubRoomyWindow;
      final has = c.repository != null;
      final vault = c.location?.identity;
      if (vault != shownVault) {
        shownVault = vault;
        // 前のVaultの記録を開いたまま、別のVaultへ依頼を書かないよう閉じる。
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) closeDetails();
        });
      }
      // 開いたまま画面が広がると、メニューは閉じた通知なしに消えるため、開いていない扱いに戻す。
      final menu = has && (!wide || narrowNav);
      if (!menu) drawerOpen = false;
      return keyboard(
        Scaffold(
          key: shellScaffold,
          drawer: menu ? Drawer(child: navigation(true)) : null,
          onDrawerChanged: (open) => setState(() => drawerOpen = open),
          bottomNavigationBar: wide || !has ? null : bottomBar(),
          // 狭い画面では、メモの追加を右下のボタンから行う。案内（SnackBar）と位置を調整し合うよう、外側に置く。
          // 詳細や一覧を本文の領域に重ねている間と設定の画面では出さない。
          floatingActionButton:
              has && !wide && page != 'settings' && !detailOpen
              ? Builder(
                  // 文字を打っている間は、狭くなった画面で書いている欄や一覧を覆わないよう隠す。
                  // 画面全体をキーボードの動きのたびに組み立て直さないよう、ここだけで見る。
                  builder: (context) =>
                      MediaQuery.viewInsetsOf(context).bottom > 0
                      ? const SizedBox.shrink()
                      : memoButton(),
                )
              : null,
          // 2つ並べたボタンは、Scaffoldが1つの丸いボタンと同じ出し方（拡大と回転）で出すので、出し入れの動きを付けない。
          floatingActionButtonAnimator: has && canAddAction(c)
              ? FloatingActionButtonAnimator.noAnimation
              : null,
          body: Row(
            children: [
              if (wide && has)
                SizedBox(
                  // 横向きのスマートフォンでは、切り欠きの分だけ広げる（中の印が縮まないように）。
                  width:
                      MediaQuery.paddingOf(context).left +
                      (narrowNav
                          ? _HubShellNavigation.railWidth
                          : _HubShellNavigation.navWidth),
                  // 選んでいる項目の背景はMaterialの上に描かれるため、色はMaterialで付ける。
                  child: Material(
                    color: HubLook.of(context).side,
                    child: narrowNav ? rail() : navigation(false),
                  ),
                ),
              Expanded(
                // Androidの「戻る」は、開いている詳細を先に閉じる。
                // メニューが開いている間はメニューを先に閉じる（詳細は閉じない）。
                child: MediaQuery.removePadding(
                  context: context,
                  // 左の端の余白は、左の並びが使っている。
                  removeLeft: wide && has,
                  child: NavigatorPopHandler<Object?>(
                    enabled: !drawerOpen,
                    onPopWithResult: (_) {
                      final scaffold = shellScaffold.currentState;
                      if (scaffold?.isDrawerOpen ?? false) {
                        scaffold!.closeDrawer();
                      } else {
                        contentNavigator.currentState?.maybePop();
                      }
                    },
                    // 本文の画面の重なりは、それより前に描いたものを読み上げから外す。
                    // 左の並びまで外れないよう、本文だけを1つの入れ物にする。
                    child: Semantics(
                      container: true,
                      explicitChildNodes: true,
                      child: Navigator(
                        key: contentNavigator,
                        observers: [_contentObserver],
                        pages: [
                          MaterialPage<void>(
                            key: const ValueKey('hub-main'),
                            child: _main(context, wide: wide, has: has),
                          ),
                        ],
                        onDidRemovePage: (_) {},
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );

  /// 本文の領域のいちばん下の画面。選んでいる画面の題名・操作と、その内容。
  /// 広い画面の「次の一手」は、題名と切り替えを自分の見出しに出すので、上の帯を付けない。
  Widget _main(BuildContext context, {required bool wide, required bool has}) =>
      Scaffold(
        appBar: has && wide && page == 'next'
            ? null
            : _bar(wide: wide, has: has),
        body: SafeArea(
          // 「次の一手」の右の欄は、地を画面の端まで伸ばし、中身だけを内側へ寄せる。
          right: !(wide && has && page == 'next'),
          bottom: false,
          child: _body(wide: wide, has: has),
        ),
      );

  /// 上の帯。
  AppBar _bar({required bool wide, required bool has}) {
    final now = has && !wide ? reflectionNow(c) : null,
        title = has
            ? hubPageTitles[page] ??
                  hubDetailPageTitles.entries
                      .where((e) => page.startsWith(e.key))
                      .firstOrNull
                      ?.value ??
                  hubPageTitles['home']!
            : 'ContextHub',
            // 帯に題名が入りきらないときは、反映の様子を印だけにする。題の左右の余白と、検索・再読込の印の分を引く。
            small =
            now != null &&
            MediaQuery.sizeOf(context).width -
                    MediaQuery.paddingOf(context).horizontal -
                    textWidth(
                      context,
                      title,
                      Theme.of(context).appBarTheme.titleTextStyle,
                    ) -
                    SyncButton.widthOf(context, now) <
                2 * 20 + 2 * 48 + 8;
    return AppBar(
      automaticallyImplyLeading: false,
      title: Text(title),
      actions: [
        // 狭い画面では、待っているものや失敗があるときだけ、反映の様子を右上に出す（広い画面では左の並びの下）。
        if (now != null && now.notable)
          SyncButton(
            key: const Key('bar-sync'),
            state: now,
            iconOnly: small,
            onPressed: openSync,
          ),
        // 狭い画面では、検索を上の帯から開く（広い画面ではサイドバーの検索欄）。
        if (has && !wide)
          IconButton(
            key: const Key('nav-search'),
            tooltip: '検索',
            isSelected: page == 'search',
            icon: const HubIcon(HubIcons.find),
            onPressed: () => goTo('search'),
          ),
        // 指で押す端末の「次の一手」では、下へ引いて読み直す。
        if (c.location != null &&
            !(has && page == 'next' && HubLook.of(context).touch))
          IconButton(
            tooltip: '再読込',
            onPressed: c.loading ? null : () => run(c.reload),
            icon: const Icon(Icons.refresh, size: 21),
          ),
        if (!has)
          IconButton(
            tooltip: 'このアプリについて',
            icon: const Icon(Icons.info_outline),
            onPressed: about,
          ),
        const SizedBox(width: 8),
      ],
    );
  }

  Widget _body({required bool wide, required bool has}) => Column(
    children: [
      if (c.loading) const LinearProgressIndicator(minHeight: 2),
      for (final notice in [
        if (c.error != null)
          NoticeBox(
            c.error!,
            error: true,
            // 広い画面の「次の一手」には再読込の印がないので、読み直す操作はここにも置く。
            action: canReload
                ? (
                    key: const Key('notice-reload'),
                    label: 'もう一度読む',
                    onPressed: () => run(c.reload),
                  )
                : null,
          ),
        if (c.location?.handle != 'sample')
          if (c.remote?.status.value case final status? when c.error == null)
            if (remoteNote(status) case final text?)
              NoticeBox(
                text,
                key: const Key('remote-note'),
                action: status.problem == null || !canReload
                    ? null
                    : (
                        key: const Key('remote-retry'),
                        label: 'つなぎ直す',
                        onPressed: () => run(c.reload),
                      ),
              ),
        if (c.captureWarning != null) NoticeBox(c.captureWarning!, error: true),
        if (c.pending.isNotEmpty)
          // 保存できていないと確かめられた操作は、確認を繰り返しても進まないので、破棄できることを伝える。
          NoticeBox(
            c.pending.any((p) => p.missing)
                ? '保存を確かめられていない操作が${c.pending.length}件あります（うち${c.pending.where((p) => p.missing).length}件は保存できていません）。保存と反映で、確認するか破棄してください。それまで、一部の操作は保存できません。'
                : '保存確認待ちが${c.pending.length}件あります。保存と反映から同じ操作を確認できます。',
            action: page == 'intake'
                ? null
                : (
                    key: const Key('notice-intake'),
                    label: '保存と反映を開く',
                    onPressed: () => show('intake'),
                  ),
          ),
      ])
        Padding(
          padding: EdgeInsets.fromLTRB(wide ? 24 : 12, 10, wide ? 24 : 12, 0),
          child: notice,
        ),
      Expanded(
        // Vaultを読めていないときは、設定を開いていても、ようこそ画面（Vaultを選ぶ・サンプル）を出す。
        // 保存先を確かめている間と、選んであるVaultを読んでいる間は、ようこそ画面の代わりに読み込み中と示す
        // （Vaultを選び直す画面に見えると、設定が消えたように見えるため）。
        child: !has
            ? (c.restoring || (c.loading && c.location != null)
                  ? _loadingView()
                  : _welcome())
            : page == 'settings'
            ? settingsView(wide: wide)
            : HubView(
                controller: c,
                page: page,
                onNavigate: show,
                quickAdd: quickAdd,
                searchFocus: searchFocus,
              ),
      ),
    ],
  );

  /// 保存先を確かめている間と、選んであるVaultを読んでいる間（起動時・Vaultの切り替え・失敗後の再読込）の表示。
  Widget _loadingView() => Center(
    key: const Key('vault-loading'),
    child: Padding(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(
            width: 28,
            height: 28,
            child: CircularProgressIndicator(strokeWidth: 3),
          ),
          const SizedBox(height: 20),
          Text(
            c.location == null ? '保存先を確かめています…' : 'Vaultを読み込んでいます…',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Text(
            '記録の数が多いと、時間がかかることがあります。',
            style: noteStyle(context),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    ),
  );

  Widget _welcome() => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 600),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.auto_stories_outlined, size: 48),
            const SizedBox(height: 24),
            const Text(
              '散らばった考えに、\n戻れる場所を。',
              style: TextStyle(
                fontSize: 34,
                fontWeight: FontWeight.w600,
                height: 1.35,
                letterSpacing: -1,
              ),
            ),
            const SizedBox(height: 20),
            const Text(
              'プロジェクトの現在地を読み、原文をたどり、思いつきを残す。\nいつものMarkdown Vaultを、この端末でも。',
              style: TextStyle(fontSize: 16, height: 1.8),
            ),
            const SizedBox(height: 32),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                if (c.remote == null)
                  FilledButton.icon(
                    onPressed: c.loading ? null : () => run(c.chooseVault),
                    icon: const Icon(Icons.folder_open),
                    label: const Text('Vaultフォルダーを選ぶ'),
                  )
                else
                  FilledButton.icon(
                    key: const Key('welcome-connect'),
                    onPressed: c.loading
                        ? null
                        : () => showConnectRemote(context, c),
                    icon: const Icon(Icons.link),
                    label: const Text('Mac miniにつなぐ'),
                  ),
                OutlinedButton(
                  onPressed: c.loading ? null : () => run(c.useSample),
                  child: const Text('サンプルで試す'),
                ),
              ],
            ),
            const SizedBox(height: 24),
            Text(
              c.remote == null
                  ? 'サンプルは架空の内容です。同期はSyncthing等で行い、更新は「再読込」で確認します。'
                  : 'サンプルは架空の内容です。つなぐには、Mac miniで窓口（ctx app-server）を動かしておきます。読んだ記録の写しは、この端末に残ります。',
              style: noteStyle(context),
            ),
          ],
        ),
      ),
    ),
  );
}

/// 本文の領域の画面が重なったり閉じたりしたことを知らせる。
class _ContentObserver extends NavigatorObserver {
  _ContentObserver(this.changed);
  final VoidCallback changed;
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      changed();
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => changed();
  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      changed();
  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) =>
      changed();
}

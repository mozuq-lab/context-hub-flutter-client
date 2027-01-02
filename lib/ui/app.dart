import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/appearance.dart';
import '../core/repository.dart';
import 'look/focus_on_top.dart';
import 'look/text_width.dart';
import 'parts.dart';
import '../app/controller.dart';
import 'views.dart';
import 'preference_sync_view.dart';
import 'guided_view.dart';
import 'work_trial.dart';
import 'work_items.dart' show addWorkItem;
import 'japanese.dart';
import '../core/models.dart';
import '../core/capture_progress.dart';
import '../core/intake_features.dart' show unassignedScope;
import '../core/parser.dart' show clip;
import '../core/record_list.dart' show RecordQuery;
import '../app_version.dart';
import 'shortcuts.dart';
import 'theme.dart';
import 'undo.dart';
import 'page_titles.dart';
import 'dialogs/connect_dialog.dart';
import 'dialogs/day_start_dialog.dart';
import 'dialogs/guide_dialog.dart';
import 'dialogs/settings_dialogs.dart';
import 'error_log_view.dart';
import 'look/appearance_controls.dart';
import 'look/buttons.dart';
import 'look/focus_block.dart';
import 'look/icons.dart';
import 'look/keep_in_view.dart';
import 'look/look.dart';
import 'look/marks.dart';
import 'look/press_guard.dart';
import 'look/tap.dart';
import 'shell/back_to.dart';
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
      // 日付を選ぶ画面・文字を選んだときのメニューなど、標準の部品も日本語にする（同梱の書体にない漢字も、日本の字形で出る）。
      locale: const Locale('ja'),
      supportedLocales: const [Locale('ja')],
      localizationsDelegates: HubJapanese.delegates,
      theme: hubTheme(Brightness.light, font: look.font),
      darkTheme: hubTheme(Brightness.dark, font: look.font),
      themeMode: switch (look.brightness) {
        HubBrightness.auto => ThemeMode.system,
        HubBrightness.light => ThemeMode.light,
        HubBrightness.dark => ThemeMode.dark,
      },
      builder: (context, child) => PressGuard(
        child: StopsInView(child: hubThemeForWidth(context, child)),
      ),
      navigatorObservers: [FocusOnTop()],
      home: home,
    ),
    child: HubShell(controller: controller),
  );
}

/// 通ってきた画面と、その中で開いていたところ。
typedef HubStop = ({String page, HubPlace? place});

/// 主な画面を開く前に見ていた画面[at]と、そこまでの道のり。そこも、ほかの画面から中を直接開いたものなら、その前のところ。
class _Before {
  const _Before(this.at, this.trail, this.before);
  final HubStop at;
  final List<HubStop> trail;
  final _Before? before;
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

  /// 書きかけと、今回の答え。設定を開いてもVaultを切り替えても失わないよう、画面の外で持つ。
  final session = HubSession();

  /// 本文の領域の画面の重なり。記録や候補の詳細はここへ開き、左の並びと下のタブを残す。
  final contentNavigator = GlobalKey<NavigatorState>();
  final _onTop = FocusOnTop();

  /// 本文の画面。移る前に、中で開いているところを聞く。
  final hub = GlobalKey<HubViewState>();

  /// 主な画面から下位の画面へ、たどってきた道のり（古い順）。戻る印と、Androidの「戻る」で1つずつ戻る。
  final trail = <HubStop>[];

  /// 主な画面を開く前に見ていたところ。
  _Before? before;

  /// 詳細を開いたときのVault。Vaultが変わったら、前のVaultの詳細を閉じる。
  String? shownVault;

  /// 画面全体のショートカットを受けるフォーカス。入力欄が消えて画面の外へ外れたら、ここへ戻す。
  final shellFocus = FocusNode(debugLabel: 'hub-shell');
  HubController get c => widget.controller;

  /// 前面に戻ったこと・前面にある間の時間の経過を受けて、同期で届いた変更を確かめる。
  late final AppLifecycleListener _lifecycle;
  Timer? _autoReloadTimer;

  /// 記録の画面でタグを押した回数（[HubController.tagSearches]）のうち、「記録」を開いた分。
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
    c.dialogOpen = _dialogOpen;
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
      onShow: _startAutoReloadTimer,
      // Macはウインドウを閉じても動き続け、ドックに件数を出し続けるため、間隔を空けて確かめ続ける。
      onHide: () {
        unawaited(c.flushPreferences());
        if (c.access.dockBadgeSupported) {
          _startAutoReloadTimer(hidden: true);
        } else {
          _autoReloadTimer?.cancel();
        }
      },
      // Macで終えるとき（⌘Q）は、隠れたことを知らせずに終わる。待っている好みを送ってから終える（長くは待たせない）。
      onExitRequested: () async {
        await c.flushPreferences().timeout(
          const Duration(seconds: 3),
          onTimeout: () {},
        );
        return AppExitResponse.exit;
      },
    );
    _startAutoReloadTimer();
  }

  /// 記録の画面でタグが押されたら、詳細を閉じて、「記録」をそのタグで絞って開く。保存の途中などで移れなければ、何もしない。
  void _followTagSearch() {
    if (!mounted || c.tagSearches == _tagSearchesShown) return;
    _tagSearchesShown = c.tagSearches;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final tag = c.tagSearch;
      c.tagSearch = null;
      if (!mounted || tag == null) return;
      openAt('recent', HubPlace(find: RecordQuery(tag: tag), direct: true));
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

  /// 自動の知らせ（反映を待っていた「元に戻す」と、足した問いの「選択肢を並べる」と、ほかの端末で替わった今日やることと、この端末から
  /// 保存したメモの進み具合）を1つ出す。
  /// 操作の結果の案内より先に取り出して消してしまわないよう、描いた後にもう一度確かめてから取り出す。
  void _announce() {
    if (_announcing || !_canAnnounce) return;
    if (!c.hasReversalOffer &&
        !c.hasOptionsOffer &&
        !c.todayReplaced &&
        !c.hasCaptureNotices) {
      return;
    }
    _announcing = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _announcing = false;
      if (!_canAnnounce) return;
      if (!_offerReversal() && !_offerOptions() && !_announceToday()) {
        _announceCaptures();
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// 「取り消す」を押したときに反映待ちだった答えが反映されていたら、「元に戻す」を案内する。出したらtrue。
  bool _offerReversal() {
    final offer = c.takeReversalOffer();
    if (offer == null) return false;
    final vault = c.location?.identity;
    notice(
      context,
      '${quoted(offer.about)}が反映されました。元に戻せます。',
      action: (
        label: '元に戻す',
        onPressed: () {
          if (mounted) {
            reverseAnswer(
              context,
              c,
              offer.requests,
              offer.about,
              vault: vault,
            );
          }
        },
      ),
    );
    return true;
  }

  /// この端末から足した問いが「まだ決めていないこと」に載ったら、「選択肢を並べる」を案内する。出したらtrue。
  bool _offerOptions() {
    final offer = c.takeOptionsOffer();
    if (offer == null || c.workSwitching) return false;
    final vault = c.location?.identity;
    notice(
      context,
      '「${clip(offer.item.shown, 40)}」が「まだ決めていないこと」に載りました。',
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
          if (c.workSwitching ||
              now == null ||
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

  /// この端末で今日やることに選んでいたものが、ほかの端末で後から選んだものに替わったことを知らせる。出したらtrue。
  bool _announceToday() {
    if (!c.takeTodayReplaced()) return false;
    notice(
      context,
      '今日やることが、ほかの端末であとから選んだものに替わりました。',
      automatic: true,
      action: page == 'home'
          ? null
          : (
              label: hubPageTitles['home']!,
              onPressed: () {
                if (idle && c.repository != null) show('home');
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
        label: hubPageTitles[message.page]!,
        onPressed: () {
          if (!idle || c.repository == null) return;
          // 「確認」を案内するのは、受け付けられなかったときだけ。
          message.page == 'review' ? showFailures() : show(message.page);
        },
      ),
    );
  }

  @override
  void dispose() {
    _autoReloadTimer?.cancel();
    _lifecycle.dispose();
    if (c.dialogOpen == _dialogOpen) c.dialogOpen = null;
    c.removeListener(_announce);
    noticeHeld.removeListener(_announce);
    c.removeListener(_followTagSearch);
    c.removeListener(_followPageRequest);
    FocusManager.instance.removeListener(keepFocus);
    searchFocus.dispose();
    session.dispose();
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
  bool _dialogOpen() => !idle;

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

  bool get canCompose =>
      c.repository != null && c.captureWarning == null && !c.loading;
  bool get canReload => canRefreshDisplay(c);

  /// 次の一手を追加できるか（メモを書ける状態で、本体が行動の追加に対応し、保存の途中でない）。
  bool get canAct =>
      canCompose &&
      !c.saving &&
      (c.workSwitching
          ? c.workActive && c.work.view.can('create')
          : canAddAction(c));
  static const _noActionAdd = 'Mac miniの本体が次の一手を足す操作に対応していないか、足す先がありません。';

  /// 「書く」を開く。メモのほかに、やること・AIと考えるへも切り替えられる。[project]を渡すと、そのプロジェクトを選んでおく。
  Future<void> write([String? project]) => showCapture(
    context,
    c,
    project: project,
    openProject: openProject,
    onNavigate: show,
    ways: !c.workSwitching,
  );

  /// 画面の外の入口（メモを書く画面・キーボード・アイコン長押し）から次の一手を足す。
  /// プロジェクトの画面からは、そのプロジェクトを最初に選んでおく。それ以外は、買い物のような単発のやることを足しやすいよう、プロジェクト未定を選んでおく。
  Future<void> addAction() => c.workSwitching
      ? addWorkItem(context, c, openProject, 'task')
      : showActionAdd(context, c, initialProject: openProject);

  /// 開いている画面のプロジェクト（その資料の画面も、同じプロジェクトとして扱う）。
  String? get openProject => switch (page.split(':')) {
    ['project' || 'shelf', final id] when id != unassignedScope => id,
    _ => null,
  };

  /// 左の並びと下のタブで、選んでいる印を付ける主な画面。
  String get section => hubSectionOf(page);

  /// 画面を切り替える。本文の領域に開いている詳細（記録・候補など）は閉じて、選んだ画面を出す。
  /// 主な画面は、いつも先頭から見せる。開いている画面をもう一度選んだときも、中で開いているところを閉じて先頭へ戻す。
  void show(String target) => openAt(target);

  /// 「失敗」の印から「確認」を開く。「あとで」に回した失敗も、先頭に出し直す。
  void showFailures() => openAt('review', const HubPlace(failures: true));

  /// [name]の画面の、[place]を開く。
  void openAt(String name, [HubPlace? place]) => _move(() {
    final (target, inside) = hubPlaceOf(name);
    place ??= inside;
    final here = (page: page, place: hub.currentState?.place);
    if (hubMainPages.contains(target)) {
      // 同じ画面の中の別のところを直接開いたとき（「記録」で読んでいるメモのタグを押したときなど）も、いまのところへ戻れるようにする。
      if (target != page || (place?.direct ?? false)) {
        // ほかの画面の中のここを直接開いてきたときは、そこからさらに戻る先も残す。
        before = _Before(
          here,
          [...trail],
          [...trail, here].any((stop) => stop.place?.direct ?? false)
              ? before
              : null,
        );
        trail.clear();
      }
      _land(target, place ?? const HubPlace());
    } else if (target != page) {
      // 前に通った画面へは、進むのではなく戻る（行き来しても、道のりが長くならないように）。
      final at = trail.lastIndexWhere((stop) => stop.page == target);
      if (at < 0) {
        trail.add(here);
      } else {
        place ??= trail[at].place;
        trail.removeRange(at, trail.length);
      }
      _land(target, place);
    }
  });

  /// 前に見ていた画面の、開いていたところへ戻る。
  void goBack() => _move(() {
    if (trail.isNotEmpty) {
      final to = trail.removeLast();
      _land(to.page, to.place);
    } else if (before case final from?) {
      before = from.before;
      trail.addAll(from.trail);
      _land(from.at.page, from.at.place);
    } else {
      _land('home', const HubPlace());
    }
  });

  void _land(String target, HubPlace? place) {
    page = target;
    session.opening = place;
    c.errorLog.page = target;
  }

  void _move(VoidCallback change) {
    // 保存の途中で詳細を閉じると、結果の案内を出せなくなるため、終わるまで待ってもらう。
    if (c.saving && (contentNavigator.currentState?.canPop() ?? false)) {
      notice(context, '保存が終わってから、ほかの画面へ移ってください。');
      return;
    }
    closeDetails();
    setState(change);
  }

  /// 本文の領域に重ねて開いた詳細をすべて閉じる。
  void closeDetails() =>
      contentNavigator.currentState?.popUntil((route) => route.isFirst);

  void goTo(String target) {
    if (!idle || c.repository == null) return;
    // 「記録」で探している途中なら、書いた語と条件を残して、欄に止まる。
    if (target == 'search' && page == 'recent') {
      closeDetails();
      hub.currentState?.startFinding();
    } else {
      show(target);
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

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: c,
    builder: (context, _) {
      final width = MediaQuery.sizeOf(context).width,
          wide = width >= hubWideWindow,
              // 窓の幅がないときは、左の並びを印だけに縮める。
              narrowMenu =
              wide && width < hubRoomyWindow,
          has = c.repository != null,
          vault = c.location?.identity;
      if (vault != shownVault) {
        shownVault = vault;
        // 前のVaultのプロジェクトや、開いていたところへは戻さない。
        trail.clear();
        before = null;
        // 前のVaultの記録を開いたまま、別のVaultへ依頼を書かないよう閉じる。
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) closeDetails();
        });
      }
      return keyboard(
        Scaffold(
          bottomNavigationBar: wide || !has || _workSwitchPage
              ? null
              : tabBar(),
          body: Row(
            children: [
              if (wide && has && !_workSwitchPage)
                SizedBox(
                  // 横向きのスマートフォンでは、切り欠きの分だけ広げる（中の印が縮まないように）。
                  width:
                      MediaQuery.paddingOf(context).left +
                      (narrowMenu
                          ? _HubShellNavigation.railWidth
                          : _HubShellNavigation.navWidth),
                  // 選んでいる項目の背景はMaterialの上に描かれるため、色はMaterialで付ける。
                  child: Material(
                    color: HubLook.of(context).side,
                    child: narrowMenu ? rail() : sideMenu(),
                  ),
                ),
              Expanded(
                // 下のタブと画面のキーボードの分は、外側のScaffoldが引いた後の余白から始める。外の余白のまま渡すと、本文の画面が
                // もう1度引いて、書いている欄が見えないほど縮む。
                child: Builder(
                  builder: (context) => MediaQuery.removePadding(
                    context: context,
                    // 左の端の余白は、左の並びが使っている。
                    removeLeft: wide && has && !_workSwitchPage,
                    // Androidの「戻る」は、開いている詳細を先に閉じる。
                    child: NavigatorPopHandler<Object?>(
                      onPopWithResult: (_) =>
                          contentNavigator.currentState?.maybePop(),
                      // 本文の画面の重なりは、それより前に描いたものを読み上げから外す。
                      // 左の並びまで外れないよう、本文だけを1つの入れ物にする。
                      child: Semantics(
                        container: true,
                        explicitChildNodes: true,
                        child: Navigator(
                          key: contentNavigator,
                          observers: [_onTop],
                          pages: [
                            MaterialPage<void>(
                              key: const ValueKey('hub-main'),
                              child: _main(wide: wide, has: has),
                            ),
                          ],
                          onDidRemovePage: (_) {},
                        ),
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

  /// 本文の領域のいちばん下の画面。主な画面は、題名と操作を自分の見出しに出すので、上の帯を付けない。
  Widget _main({required bool wide, required bool has}) {
    final own = has && hubOwnHead(page), notices = _notices();
    if (_workSwitchPage) wide = false;
    return Scaffold(
      appBar: own ? null : _bar(wide: wide, has: has),
      body: SafeArea(
        // 自分で見出しを書く画面の右の欄は、地を画面の上と右の端まで伸ばし、中身だけを内側へ寄せる（[HubColumns.columns]）。
        // 知らせを上に出している間は、上の余白は知らせの前に空ける。
        top: !(own && wide) || notices.isNotEmpty,
        right: !(own && wide),
        bottom: false,
        child: _body(notices, wide: wide, has: has),
      ),
    );
  }

  /// 下位の画面と、Vaultを開いていないときの、上の帯。
  AppBar _bar({required bool wide, required bool has}) {
    if (!has) {
      return AppBar(
        automaticallyImplyLeading: false,
        title: const Text('ContextHub'),
        actions: [
          if (c.location != null) RefreshDisplayButton(c),
          IconButton(
            tooltip: 'このアプリについて',
            icon: const Icon(Icons.info_outline),
            onPressed: about,
          ),
          const SizedBox(width: 8),
        ],
      );
    }
    // 狭い画面では、待っているものや失敗があるときだけ、反映の様子を右上に出す（広い画面では左の並びの下）。
    final now = wide ? null : c.reflection,
        title = hubPageTitle(page) ?? '',
            // 帯に題名が入りきらないときは、反映の様子を印だけにする。戻る印と、題の左右の余白の分を引く。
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
                56 + 2 * 20 + 8;
    return AppBar(
      automaticallyImplyLeading: false,
      leading: IconButton(
        key: const Key('page-back'),
        tooltip: '戻る',
        icon: const HubIcon(HubIcons.back),
        onPressed: goBack,
      ),
      title: Text(title),
      actions: [
        if (now != null && now.notable)
          SyncButton(
            key: const Key('bar-sync'),
            state: now,
            iconOnly: small,
            onPressed: openSync,
          ),
        const SizedBox(width: 8),
      ],
    );
  }

  /// どの画面でも、本文のいちばん上に出す知らせ（読めない・保存を確かめられない）。
  List<Widget> _notices() => [
    if (c.error != null)
      NoticeBox(
        c.error!,
        error: true,
        action: canReload
            ? (
                key: const Key('notice-reload'),
                label: 'もう一度読む',
                onPressed: () => refreshDisplay(context, c),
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
                    onPressed: () => refreshDisplay(context, c),
                  ),
          ),
    if (c.captureWarning != null) NoticeBox(c.captureWarning!, error: true),
    // 好みをそろえる依頼はアプリが自分で確かめ直すので、ここでは知らせない（「反映待ち」には出る）。
    if (c.unconfirmed case final left when left.isNotEmpty)
      // 保存できていないと確かめられた操作は、確認を繰り返しても進まないので、破棄できることを伝える。
      NoticeBox(
        left.any((p) => p.missing)
            ? '保存を確かめられていない操作が${left.length}件あります（うち${left.where((p) => p.missing).length}件は保存できていません）。「送ったものの一覧」で、確認するか破棄してください。それまで、一部の操作は保存できません。'
            : '保存を確かめられていない操作が${left.length}件あります。「送ったものの一覧」で、同じ操作をもう一度確かめられます。',
        action: page == 'intake'
            ? null
            : (
                key: const Key('notice-intake'),
                label: '「送ったものの一覧」を開く',
                onPressed: () => show('intake'),
              ),
      ),
  ];

  // 通常利用では共通のナビゲーションを使う。確認前や停止中だけ、変更を止めた一覧を出す。
  bool get _workSwitchPage =>
      c.workSwitching && !c.workActive && (page == 'home' || page == 'next');

  Widget _body(List<Widget> notices, {required bool wide, required bool has}) =>
      Stack(
        fit: StackFit.expand,
        children: [
          Column(
            children: [
              for (final notice in notices)
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    wide ? 24 : 12,
                    10,
                    wide ? 24 : 12,
                    0,
                  ),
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
                    : _workSwitchPage
                    ? WorkSwitchPage(
                        c,
                        write: canCompose ? write : null,
                        open: show,
                      )
                    : page == 'settings'
                    ? BackTo(goBack, child: settingsView(wide: wide))
                    : HubView(
                        key: hub,
                        controller: c,
                        page: page,
                        onNavigate: show,
                        session: session,
                        shell: (
                          sync: openSync,
                          look: openLook,
                          write: canCompose
                              ? ([project]) => unawaited(write(project))
                              : null,
                          open: openAt,
                          back: goBack,
                        ),
                        searchFocus: searchFocus,
                      ),
              ),
            ],
          ),
          // 読み直している間の線は、中身に重ねて出す（出るたび・消えるたびに、画面が上下に動かないように）。
          if (c.loading)
            const SafeArea(
              bottom: false,
              child: Align(
                alignment: Alignment.topCenter,
                child: LinearProgressIndicator(minHeight: 2),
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

  /// Vaultを選ぶ前の画面。
  Widget _welcome() {
    final look = HubLook.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('散らばった考えに、\n戻れる場所を。', style: look.headingStyle),
              const SizedBox(height: 16),
              Text(
                'プロジェクトの現在地を読み、もとのメモをたどり、思いつきを残す。\nいつものMarkdown Vaultを、この端末でも。',
                style: look.bodyStyle,
              ),
              const SizedBox(height: 28),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  if (c.remote == null)
                    FilledButton.icon(
                      onPressed: c.loading ? null : () => run(c.chooseVault),
                      icon: const HubIcon(HubIcons.project),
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
              const SizedBox(height: 20),
              Text(
                c.remote == null
                    ? 'Syncthingなどで同期しているフォルダーを選ぶと、届いた変更は自動で読み込みます。\nサンプルは架空の内容です。'
                    : 'つなぐには、Mac miniで窓口（ctx app-server）を動かしておきます。読んだ記録の写しは、この端末に残ります。\nサンプルは架空の内容です。',
                style: look.noteStyle,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

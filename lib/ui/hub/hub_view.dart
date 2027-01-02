import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/controller.dart';
import '../../core/confirm_list.dart';
import '../../core/models.dart';
import '../../core/period_view.dart' show PeriodView;
import '../../core/person_view.dart';
import '../../core/record_list.dart';
import '../../core/repository.dart';
import '../../core/review_candidates.dart' show ReviewRepository;
import '../../core/week_view.dart' show WeekView;
import '../../storage/capture_service.dart' show CaptureResult;
import '../look/focus_block.dart';
import '../look/icons.dart';
import '../look/look.dart';
import '../look/tap.dart';
import '../notice.dart';
import '../page_titles.dart';
import '../parts.dart';
import '../save_checks.dart';
import '../shell/back_to.dart';
import '../shell/sync_panel.dart';
import '../undo.dart';
import 'basket_page.dart';
import 'candidate_drops.dart';
import 'candidates_page.dart';
import 'columns.dart';
import 'confirm_page.dart';
import 'intake_page.dart';
import 'next_page.dart';
import 'next_pane.dart';
import 'people_page.dart';
import 'period_page.dart';
import 'project_page.dart';
import 'projects_page.dart';
import 'record_ask.dart';
import 'record_nav.dart' show recordNavPane;
import 'records_page.dart';
import 'session.dart';
import 'shelf_page.dart';
import 'someday_page.dart';
import 'today_page.dart';
import 'today_pick_page.dart';
import 'week_page.dart';
import 'work_page.dart';
import 'week_review.dart';

/// アプリの枠が持つ操作。[sync]は反映待ちの一覧、[look]は見た目と設定（どちらも、押したボタンの位置を渡す）、
/// [write]はメモを書く画面を開く（いま書けなければnull。渡せば、そのプロジェクトを選んでおく）。[open]は、画面の中の決まったところを
/// 開く。
/// [back]は、前に見ていた画面の、開いていたところへ戻る。
typedef ShellLinks = ({
  ValueChanged<BuildContext> sync,
  ValueChanged<BuildContext> look,
  void Function([String? project])? write,
  void Function(String page, HubPlace place) open,
  VoidCallback back,
});

class HubView extends StatefulWidget {
  const HubView({
    super.key,
    required this.controller,
    required this.page,
    required this.onNavigate,
    required this.session,
    required this.shell,
    this.searchFocus,
  });
  final HubController controller;
  final String page;
  final void Function(String) onNavigate;

  /// 画面を作り直しても残しておくもの（書きかけ・今回の答えなど）。
  final HubSession session;

  /// アプリの枠が持つ操作のうち、画面の中にも入口を置くもの。
  final ShellLinks shell;

  /// 検索欄のフォーカス。キーボード操作（⌘F）で検索を開いたときに入力欄へ移る。
  final FocusNode? searchFocus;
  @override
  State<HubView> createState() => HubViewState();
}

/// 本文の領域の各画面（今日・確認・次の一手・記録・プロジェクトと、そこから開く画面）の状態。
/// 画面ごとの組み立てと操作は、同じフォルダーの拡張（`extension ... on HubViewState`）に分けている。
/// 状態（検索条件・表示件数・絞り込み）はこのクラスだけが持つ。
class HubViewState extends State<HubView> {
  /// 「記録」で探している条件と、その語を書く欄。
  RecordQuery find = const RecordQuery();
  final queryController = TextEditingController();

  /// 画面を開いたときの、探す条件。
  RecordQuery cameFind = const RecordQuery();

  /// 「記録」の検索欄と、そのすぐ下に出す手がかりに止まっているか。どちらかに止まっている間だけ、手がかりを出す。
  bool findingField = false, findingBelow = false;
  bool get finding => findingField || findingBelow;

  /// 日を選ぶ前に、「記録」を送っていたところ。
  double? beforeDay;

  /// 「記録」で開いている、AIに頼む欄。[cameAsking]は、ほかの画面からその欄を開きに来たとき。
  Asking? asking, cameAsking;

  /// 条件に当てはまったもの（[foundFor]が同じ間は探し直さない）と、語が当たったいまの状態。
  Object? foundFor;
  List<RecordHit> found = const [];
  RecordNow? foundNow;

  /// 「記録」で、はじめから開いておく月のうち、いちばん古い月（画面を開いたときに決め、見ている間は変えない）。
  (Object, String?)? openMonths;

  /// 一覧は[pageSize]件ずつ表示し、「さらに読み込む」で古い記録へさかのぼる。
  static const pageSize = 50;
  int shown = pageSize;

  /// カレンダーに出している月（YYYY-MM）。nullなら、選んでいる日の月・ふりかえっている月か、今月。
  String? dayMonth;

  /// 「月と年のふりかえり」で読んでいる期間（「2026-12」か「2026」）と、年の棒からその月へ進んできたなら、その年
  /// （「戻る」で、年へ戻る）。
  String period = '';
  String? fromYear;

  /// 前に読んでいた月（年から月へ切り替えたときに、同じ年なら、そこへ戻る）。
  String? periodMonth;

  /// 「月と年のふりかえり」に並べるもの。同じ記録と期間の間は、数え直さない。
  ((HubRepository, String, String), PeriodView)? periodSeen;

  /// 1人の画面に並べるもの（記録・人・日付・今日やることと、そのときの中身）。
  ((HubRepository, String, String, String), PersonView)? personSeen;

  /// 「今日」の画面で、今日やることを選んでいるか。
  bool picking = false;

  /// 「今日」の候補から選んでいる途中か。1つ選んでも、画面を移るまでは、残りの候補を出しておく。
  bool offering = false;

  /// 「今日」の「今週の気づき」で見ている1件の番号。
  int insightAt = 0;

  /// 「確認」で開いている、まとめて見るものの種類。nullなら1件ずつ答えるもの。
  ConfirmGroup? confirmGroup;

  /// ほかの画面から、画面の中のところを直接開いているか（「戻る」で、その画面へ戻る。[HubPlace.direct]）。
  bool direct = false;

  /// 狭い画面の「確認」で、1件ずつ答えるところから離れて、まとめて見るものの一覧を開いているか。
  bool confirmListing = false;

  /// 答えを送っているカード。送れて「答えた」と見えるまでは、一覧から消えても出し続ける。[confirmSent]は、送れたか。
  ConfirmCard? confirmHeld;
  bool confirmSent = false;

  /// 自分の言葉で答える欄に止まっている質問のカードの名前。
  String? confirmWriting;

  /// 「失敗 N件」から来たときに見せる、失敗のカードの名前。答え終えるまで、書きかけの質問より先に出す。
  Set<String> confirmFirst = const {};

  /// 「もう少し待つ」を押して、いつもう一度聞くかを選んでいるカードの名前。
  String? confirmChoosing;

  /// 方針の候補で、「残りを外す」を確かめているか。
  bool policyDropping = false;

  /// 狭い画面の「確認」で、答えと下の一覧への入口の間に、余分に空ける高さ。答えた後の案内が「あとで」に重ならないようにする。
  /// 見ている間に動かすと、押そうとした答えがずれるので、画面を開いたときとカードを替えたときにだけ決める（[liftConfirm]）。
  double confirmLift = 0;
  final confirmFoot = GlobalKey();

  /// 出ている案内の高さに合わせて、[confirmLift]を決め直す。画面を描き終えてから呼ぶ。
  void liftConfirm() {
    final foot = confirmFoot.currentContext?.size?.height,
        lift = foot == null ? 0.0 : math.max(0.0, noticeCover() - foot);
    if (lift != confirmLift) refresh(() => confirmLift = lift);
  }

  /// カードの最初の答えに止まるためのフォーカス（キーボードで答えた後に、次のカードの答えへ移すのに使う）と、カードの入れ物
  /// （カードの中のどこかに止まっているかを見る）。
  final confirmFocus = FocusNode(debugLabel: 'confirm-answer'),
      confirmBox = FocusNode(
        debugLabel: 'confirm-card',
        canRequestFocus: false,
        skipTraversal: true,
      );
  Timer? _confirmTimer;

  /// 「やることの候補」の、「やらない」にした候補の欄（上の「元に戻す」への入口から、ここまで送る）。
  final droppedFold = GlobalKey();

  /// 欄に止まっているか。
  bool get fieldFocused => _field != null;
  EditableTextState? get _field => FocusManager.instance.primaryFocus?.context
      ?.findAncestorStateOfType<EditableTextState>();

  /// この画面の上に、ほかの画面や面（メモを書く・確認など）を重ねていないか。
  bool get onTop =>
      (ModalRoute.of(context)?.isCurrent ?? true) &&
      !Navigator.of(context, rootNavigator: true).canPop();

  /// 答えたカードを、[after]の後に次のカードへ替える。替えた直後は、続けて押した分を受けない（[holdNext]）。
  void releaseConfirm(Duration after, {bool focus = false}) {
    _confirmTimer?.cancel();
    void release() {
      if (!mounted) return;
      // 送っている間に、メモを書く画面を開いた・ほかの欄に書き始めたときは、そこから奪わない（見えていない次のカードに、続けて打った
      // Enterやスペースで答えてしまう）。
      final here = focus && onTop && confirmBox.hasFocus;
      refresh(() {
        confirmHeld = null;
        confirmSent = false;
      });
      holdNext();
      confirmFromTop();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        // 狭い画面で全部に答えると、カードから一覧へ替わる。前に見た一覧の途中からではなく、先頭から見せる。
        confirmFromTop();
        liftConfirm();
        if (here) _toAnswer();
      });
    }

    if (after == Duration.zero) {
      release();
    } else {
      _confirmTimer = Timer(after, release);
    }
  }

  /// 描き直した後に、カードの最初の答え（カードがなくなっていれば、替わって出るところ）に止まる。
  void focusAnswer() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _toAnswer();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _toAnswer() {
    if (!onTop) return;
    if (focusable(confirmFocus)) {
      stopAt(confirmFocus);
    } else {
      nextMiddle.currentState?.enter();
    }
  }

  /// 「確認」を先頭から見せる。長いカードの下まで送って答えたとき、次のカードが上に隠れたままにならないように。
  /// 「今日」のカードは、答えるとなくなるので、見ているところを動かさない。
  void confirmFromTop() {
    if (_middleScroll case final position? when widget.page == 'review') {
      position.jumpTo(position.minScrollExtent);
    }
  }

  /// まん中の列を、いま送っているところ（描く前などで分からなければnull）。
  double? get middleOffset => _middleScroll?.pixels;

  /// 描き直した後に、まん中の列を[to]まで送る（短くなっていれば、いちばん下まで）。
  void scrollMiddle(double to) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final position = _middleScroll;
      position?.jumpTo(
        to.clamp(position.minScrollExtent, position.maxScrollExtent),
      );
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// 描き直した後に、まん中の一覧を、[part]が先頭に見えるところまで送り、[then]を行う。長い一覧は、近くまで送ってから先の行を
  /// 組み立てるので、出てくるまで下へ送る。
  void revealPart(GlobalKey part, VoidCallback then) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (part.currentContext case final at?) {
          unawaited(Scrollable.ensureVisible(at));
          then();
          return;
        }
        final position = _middleScroll;
        if (position == null || position.pixels >= position.maxScrollExtent) {
          return;
        }
        position.jumpTo(position.maxScrollExtent);
        revealPart(part, then);
      });

  /// まん中の列の、上下に送るところ。列に送る道具（ScrollController）を渡すと、Androidの広い画面のPageDownが列に届かなくなる
  /// ので、列の中から探す。
  ScrollPosition? get _middleScroll {
    ScrollPosition? found;
    void visit(Element e) {
      if (found != null) return;
      if (e case StatefulElement(state: ScrollableState(:final position))
          when position.axis == Axis.vertical) {
        if (position.hasPixels) found = position;
        return;
      }
      e.visitChildren(visit);
    }

    nextMiddle.currentContext?.visitChildElements(visit);
    return found;
  }

  /// 「次の一手」の絞り込み。
  NextNarrowing get narrowing => widget.session.narrowing(c.location?.identity);

  /// 「次の一手」画面の14日の帯で選んでいる日（YYYY-MM-DD）。nullならすべて。
  String? nextDay;

  /// 「次の一手」画面で、右の欄（狭い画面では下から出る面）に中身を出している行の名前（`NextRow.id`）。
  String? nextPicked;

  /// [nextPicked]が、いまの一覧に並んでいなくても中身を出し続ける項目か（ほかの項目やリンクから開いたもの。一覧の行を押して開いた
  /// ものは、一覧から消えたら欄を閉じる）。
  bool nextAnywhere = false;

  /// 下から出る面を、記録などの画面の上に重ねて開いているか（広い画面でも、面のまま見せる）。
  bool sheetCovered = false;

  /// 右の欄で開いている操作（`due`・`more`・`pins`）。
  String? nextPaneOpen;

  /// 「次の一手」画面で、残りまで開いたまとまりの名前。[nextClosed]は、絞り込んでいる間（ふだんは畳むものも開く）に畳んだもの。
  final Set<String> nextOpened = {}, nextClosed = {};

  /// 開いて、見えるところまで送るまとまりの名前（[HubPlace.fold]）。
  String? nextReveal;

  /// 「見直す」の段を見終えるたびに変える番号（同じ段へも、もう一度送る）。
  int weekTurn = 0;

  /// 数えておいた、この7日間の動き（数えたときの記録と日付を添える）。
  ((RecordBook, String), WeekView)? weekSeen;

  /// 1行で足す欄（文は、画面の外で持つ[HubSession.quickAdd]。「今日」と「次の一手」で同じ書きかけを使い、プロジェクトの画面では、
  /// プロジェクトごとに分ける）。
  final nextAddFocus = FocusNode();
  TextEditingController get nextAddText =>
      widget.session.quickAdd.of(c.location?.identity);

  /// 開いている画面のプロジェクト。プロジェクトの画面でなければ（Vaultになければ）null。
  HubProject? get openProject => widget.page.startsWith('project:')
      ? repo.projects[widget.page.substring(8)]
      : null;

  /// 「確認」の、あとに回したものと今回の答え。「今日」の「ひとつだけ確認」でも同じものを使う。
  ConfirmSession get confirming => widget.session.confirm(c.location?.identity);

  /// 画面を開いた番号（開き直したら、一覧の先頭から始める。「戻る」では、前の番号に戻す）。
  int nextVisit = 0;

  /// 下から出る面は別の画面として描かれるので、[refresh]のたびに番号を変えて描き直させる。
  final nextRedraw = ValueNotifier(0);

  /// 開いている下から出る面を閉じる。開いていなければnull。
  VoidCallback? closeNextSheet;

  /// 「次の一手」の、まん中の一覧と右の欄。矢印は列の中を動き、列の端で隣へ移る。
  final nextMiddle = GlobalKey<FocusColumnState>(),
      nextSide = GlobalKey<FocusColumnState>();

  /// 「次の一手」の行の文に止まるためのフォーカス（行の名前ごと）。右の欄を閉じた後や、候補を片付けた後に、行の文へ移すのに使う。
  final Map<String, FocusNode> _nextLines = {};
  FocusNode nextLine(String id) =>
      _nextLines.putIfAbsent(id, () => FocusNode(debugLabel: 'next-line'));

  /// 右の欄の「閉じる」。欄の中で止まっていた部品が消えたとき（片付けた・保存を始めたなど）は、ここへ戻る。
  final nextCloseFocus = FocusNode(debugLabel: 'next-pane-close');

  /// 前に描いたとき、右の欄に行の中身を出していたか。
  bool nextPaneFilled = false;

  /// 描き直した後に、[id]の行の文へ止まる場所を移す。行が画面にもうなければ[others]のうち画面にある最初の行へ、それもなければ
  /// まん中の列の先頭へ移す（どこにも止まっていないと、Tabが窓の先頭から始まるため）。
  /// メモを書く画面などを重ねている間と、欄に書いている間は、そちらから奪わない（続けて打ったスペースやEnterで、移った先の行を
  /// 片付けてしまう）。
  void focusNext(String? id, {Iterable<String> others = const []}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !onTop || fieldFocused) return;
      for (final name in [?id, ...others]) {
        final node = _nextLines[name];
        // 止まる場所そのものか、行を包んでいるだけのものなら、その中の先頭。
        for (final at in [?node, ...?node?.traversalDescendants]) {
          if (!focusable(at)) continue;
          stopAt(at);
          return;
        }
      }
      nextMiddle.currentState?.enter();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// 押すとなくなる操作（「元に戻す」「取り消す」など）を行う。[id]は、その操作に付けた名前（[nextLine]）。キーボードで押していたら、
  /// 終わった後に、画面に残っている操作（[id]、なければ[others]の先頭から）へ止まる場所を移す。
  Future<void> keepingPlace(
    String id,
    Iterable<String> others,
    Future<void> Function() run,
  ) async {
    final held = nextLine(id).hasFocus;
    await run();
    if (held && mounted) focusNext(id, others: others);
  }

  /// 片付ける・確定する・外す依頼を送っている行の名前（続けて押しても1回だけ送る）。
  final Set<String> nextSending = {};
  Future<void> _turns = Future.value();

  /// 順番に送る列の、まだ終わっていない件数と、列が空でなくなってから入れた件数。
  int _inTurn = 0, _inRow = 0;

  /// 列の終わりにまとめて知らせること。送れなかったもの、画面を移った後に保存を確かめられなかったものがあるか、送る前に画面を
  /// 移った件数。
  final List<({String? about, String partly, String why})> _refused = [];
  bool _unsure = false;
  int _unsent = 0;

  /// 列が空でなくなったときに出ていた案内。
  Object? _noticed;

  /// 操作の結果を知らせる先。
  late final NoticeTarget told;

  /// 操作の失敗[e]を、理由と一緒に知らせる。[partly]は、一部だけを送れたときに、理由の前に添える文。
  ///
  /// 順番に送る列の途中では、続けて押した次の操作の案内にすぐ替わってしまうので、列の終わりにまとめて知らせる。
  void tellFailure(Object e, {String partly = ''}) {
    final why = HubController.message(e), turn = Zone.current[_turn];
    if (turn == null || mounted && _inTurn == 1 && _refused.isEmpty) {
      told.say('$partly$why');
    } else {
      _refused.add((about: turn as String, partly: partly, why: why));
    }
  }

  /// 行を片付ける依頼を、押した順に1件ずつ送る。保存や読み直しの間に押した分も、終わるのを待って送る。
  /// [about]は、何についての操作か（続けて押したうちの、どれを送れなかったのかを伝えるのに使う）。
  ///
  /// 送る途中の誤りは、ここで知らせてnullを返す。順番が来る前に、この画面がなくなっていた（設定を開いた・Vaultを切り替えた）ときも、
  /// 送らずにnullを返す。すぐに知らせられなかったことは、列の終わりにまとめて知らせる（押したのに、黙って捨てない）。
  /// [tells]は、保存を確かめられなかったことを、画面を移った後も、呼ぶ側が返った結果から知らせるとき（ここでは重ねて言わない）。
  Future<T?> nextInTurn<T>(
    Future<T> Function() send, {
    String about = '',
    bool tells = false,
  }) {
    final vault = c.location?.identity;
    bool same() => c.location?.identity == vault;
    Future<T?> run() async {
      final saved = <CaptureResult>[],
          waiting = c.unconfirmed.length,
          before = shownNotice;
      var heard = false;
      try {
        await c.whenIdle();
        if (mounted && same()) {
          final result = await c.collectSaved(saved, send);
          heard = tells;
          return result;
        }
        _unsent++;
      } catch (e) {
        // 途中でVaultが切り替わって送れなかったものは、理由ではなく、送っていない件数で知らせる。
        if (same() || saved.isNotEmpty) {
          tellFailure(e);
        } else {
          _unsent++;
        }
      } finally {
        _inTurn--;
        // 画面を移った後は、送る操作が自分で知らせていなければ、ここで伝える。
        if (!mounted &&
            !heard &&
            saved.isEmpty &&
            c.unconfirmed.length > waiting &&
            shownNotice == before) {
          _unsure = true;
        }
        if (_inTurn == 0) _tellRest(same: same());
      }
      return null;
    }

    if (_inTurn == 0) {
      _inRow = 0;
      _noticed = shownNotice;
    }
    _inTurn++;
    _inRow++;
    final turn = _turns.then((_) => runZoned(run, zoneValues: {_turn: about}));
    _turns = turn;
    return turn;
  }

  static const _turn = #HubViewTurn;

  /// 順番に送る列が終わったので、まだ知らせていないことをまとめて知らせる。最後の操作の案内（「取り消す」も）は残し、そこに足す。
  void _tellRest({required bool same}) {
    final reasons = <(String, String), List<String?>>{};
    for (final (:about, :partly, :why) in _refused) {
      (reasons[(partly, why)] ??= []).add(about);
    }
    String line(String partly, String why, List<String?> about) {
      final name = about.length > 1
          ? '${about.length}件'
          : quoted(about.single ?? '');
      return _inRow == 1 || about.length == 1 && about.single == ''
          ? '$partly$why'
          : partly.isEmpty
          ? '$nameは送れませんでした（$why）。'
          : '$nameは、$partly$why';
    }

    final since = _noticed,
        before = [
          for (final MapEntry(key: (partly, why), value: about)
              in reasons.entries)
            line(partly, why, about),
        ].join(),
        after = [
          if (_unsure) unsavedNotice,
          if (_unsent > 0)
            same
                ? '送る前に画面を移ったため、最後に押した$_unsent件は、送っていません。もう一度押してください。'
                : '送る前にVaultを切り替えたため、最後に押した$_unsent件は、送っていません。元のVaultを開いて、もう一度押してください。',
        ].join();
    _refused.clear();
    _unsure = false;
    _unsent = 0;
    if (before.isEmpty && after.isEmpty) return;
    // まとめて送った結果の案内は、次の描き直しの後に出る（[HubConfirmBar.sendFromBar]）。その後で足す。
    WidgetsBinding.instance
      ..addPostFrameCallback(
        (_) => scheduleMicrotask(
          () => told.show(
            (at) => addToNotice(at, before: before, after: after, since: since),
          ),
        ),
      )
      ..ensureVisualUpdate();
  }

  /// 行がずれた直後か。続けて押したつもりの1回や、読み直しで動く前のところを狙った1回で、ずれてきた別の行を片付けないよう、
  /// 少しの間だけ丸などを受けない。
  bool get nextShifting => _shift.held;
  final _shift = PressHold();
  void holdNext() => _shift.hold();

  /// いま押した分を受けるか。受けたら、続けて押した分は少しの間だけ受けない（押すと、同じところに別のものが来る操作で使う）。
  bool takePress() => _shift.take();

  /// [holdNext]で受けない時間。
  static const shiftHold = PressHold.time;
  List<String> _drawn = const [];

  /// 描く行の名前（画面の並び順）を、前に描いたときと比べる。並びが変わっていたら（片付けた・反映された・ほかの端末で変わった
  /// など）[holdNext]にする。止まっていた行がなくなっていたら、その次（なければ前）の行へ移す。
  void nextDrawn(List<String> ids) {
    final was = _drawn, both = math.min(was.length, ids.length);
    _drawn = ids;
    if (!listEquals(was.sublist(0, both), ids.sublist(0, both))) holdNext();
    final left = ids.toSet(),
        at = was.indexWhere(
          (id) =>
              !left.contains(id) && (_nextLines[id]?.parent?.hasFocus ?? false),
        );
    if (at < 0) return;
    focusNext(
      null,
      others: [
        ...was.skip(at + 1),
        ...was.take(at).toList().reversed,
      ].where(left.contains),
    );
  }

  /// 長い一覧を、まとまりごとに畳んで出すか。画面を開いたときの件数で決め、見ている間は
  /// 変えない。1件片付けて境を下回るたびに残りが一度に開くと、一覧が大きくずれ、続けて押した丸が別の行に当たる。
  bool nextFolds(int count) {
    final now = (nextVisit, c.location?.identity);
    if (_foldsAt != now) {
      _foldsAt = now;
      _folds = count > 24;
    }
    return _folds;
  }

  (int, String?)? _foldsAt;
  bool _folds = false;

  HubController get c => widget.controller;
  HubRepository get repo => c.repository!;

  @override
  void initState() {
    super.initState();
    told = NoticeTarget(context);
    HardwareKeyboard.instance.addHandler(_escape);
    _arrive();
    _visit();
  }

  /// 画面を開いたときに、頼まれたところ（[HubSession.opening]。なければ画面の先頭）を開いておく。
  void _arrive() {
    final at = widget.session.opening ?? const HubPlace(), page = widget.page;
    widget.session.opening = null;
    nextVisit = at.visit ?? widget.session.visit();
    direct = at.direct;
    picking = page == 'home' && at.picking;
    offering = false;
    confirmGroup = page == 'review' ? at.group : null;
    confirmListing = page == 'review' && at.listing;
    nextReveal = const {'next', 'home', 'recent', 'digest'}.contains(page)
        ? at.fold
        : null;
    nextOpened
      ..clear()
      ..addAll([...at.opened, ?nextReveal]);
    nextClosed
      ..clear()
      ..addAll(at.closed);
    nextPicked = at.picked;
    nextAnywhere = at.anywhere;
    nextDay = at.day;
    // 主な画面を開き直したときは、前に探していた条件を残さず、全部から見せる（「戻る」では、探していたところへ戻る）。
    find = at.find ?? const RecordQuery();
    if (queryController.text != find.words) queryController.text = find.words;
    // 検索欄に止まったまま「記録」を開き直したときは、止まっていることを知らせ直してもらえない。
    findingField = page == 'recent' && (widget.searchFocus?.hasFocus ?? false);
    findingBelow = false;
    beforeDay = null;
    asking = at.asking;
    cameAsking = at.direct ? at.asking : null;
    cameFind = find;
    if (page == 'recent' && at.visit == null && asking != null) {
      startAsking(asking!);
    }
    // カレンダーは、新しく開いたときは今月（選んだ日か、ふりかえる月があれば、その月）から、戻ったときは見ていた月を見せる。
    dayMonth = at.month;
    period = at.period ?? hubToday().substring(0, 7);
    fromYear = at.fromYear;
    periodMonth = null;
    if (at.finding) startFinding();
    if (page == 'recent' && nextReveal == 'people') {
      // 狭い画面では、人の一覧は下から出る面の中にある。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !wideWindow && onTop) {
          openPane(recordNavPane, wide: false);
        }
      });
    }
    if (page == 'digest' && nextReveal == 'weekly') startWeekReview();
    // 決まったまとまりを見せに来たときは、絞り込みで隠れないように外す。
    if (page == 'next' && nextReveal != null) narrowing.clear();
    confirmWriting = null;
    confirmFirst = {
      if (at.failures)
        for (final card in confirmAll())
          if (card is RefusedCard || card is UnreadCard) card.id,
    };
    confirming.later.removeWhere(confirmFirst.contains);
    if (page == 'review') {
      // 前の画面で操作した案内が出たままでも、「あとで」などが隠れないようにする。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) liftConfirm();
      });
    }
  }

  /// 「記録」の検索欄に止まる。下まで送っていたら、先頭へ戻る（欄は、先頭にいる間だけ組み立てられている）。
  void startFinding() {
    scrollMiddle(0);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.searchFocus?.requestFocus();
    });
  }

  /// いま開いているところ。ほかの画面から「戻る」で、ここへ戻る。
  HubPlace get place => HubPlace(
    visit: nextVisit,
    direct: direct,
    picking: picking,
    group: confirmGroup,
    listing: confirmListing,
    opened: {...nextOpened},
    closed: {...nextClosed},
    picked: nextPicked,
    anywhere: nextAnywhere,
    day: nextDay,
    find: find,
    asking: asking,
    month: dayMonth,
    period: period,
    fromYear: fromYear,
  );

  /// 右の欄と、画面の中で開くところを持つ画面か。
  bool get _layered =>
      const {
        'home',
        'review',
        'next',
        'recent',
        'digest',
        'days',
        'basket',
        'someday',
        'intake',
      }.contains(widget.page) ||
      hubDetailPageTitles.keys.any(widget.page.startsWith);

  /// Escで、開いているところを1つずつ閉じる。行を押してもフォーカスは移らないので、画面全体で受ける。
  /// 確認の画面や記録を重ねている間は、そちらに任せる。文字の変換の途中では、変換の取り消しに使う。
  bool _escape(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape ||
        !_layered ||
        c.repository == null ||
        !onTop) {
      return false;
    }
    if (_field case final field?) {
      if (field.textEditingValue.composing.isValid) return false;
      FocusManager.instance.primaryFocus!.unfocus();
      return true;
    }
    return stepBack();
  }

  /// 開いているところを1つ閉じる（右の欄、画面の中で開いたところの順）。閉じるものがなければfalse。
  bool stepBack() {
    if (nextPicked != null || nextPaneOpen != null) {
      closeNextPane();
      return true;
    }
    final back = innerBack;
    back?.call();
    return back != null;
  }

  /// 画面の中で開いたところから、1つ前へ戻る操作。開いていなければnull。
  VoidCallback? get innerBack => switch (widget.page) {
    'home' when picking => leaveTodayPick,
    'review' when pickingCandidates => leavePicks,
    'review' when confirmInside => closeConfirmGroup,
    // ほかの画面から「AIに聞く」などを開いたときは、その画面へ戻る。
    'recent' when asking != null && asking != cameAsking => closeAsking,
    'recent' when find.active && !direct => clearFind,
    // ほかの画面から条件を付けて開いた後に、語や条件を足していれば、先にそれを外す（日を前後へ移っただけなら外さない）。
    'recent' when find.active && find.put(day: cameFind.day) != cameFind => () {
      queryController.text = cameFind.words;
      findBy(cameFind);
    },
    'days' when fromYear != null => () => showPeriod(fromYear!),
    _ when direct => widget.shell.back,
    _ => null,
  };

  @override
  void didUpdateWidget(HubView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 開いている画面をもう一度選んだときも、中で開いているところを閉じて、先頭から見せる。
    if (oldWidget.page != widget.page || widget.session.opening != null) {
      // 前の画面の行を出している面は、描き終えてから閉じる。
      if (closeNextSheet case final close?) {
        WidgetsBinding.instance.addPostFrameCallback((_) => close());
      }
      shown = pageSize;
      nextPaneOpen = null;
      _drawn = const [];
      // 画面を移るボタンを続けて押した2回目が、替わって出た画面の、同じところにあるボタンに当たらないように。
      if (oldWidget.page != widget.page) holdNext();
      _arrive();
      insightAt = 0;
      confirmChoosing = null;
      policyDropping = false;
      _visit();
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_escape);
    // 面はアプリの上に重なっているので、この画面と一緒には消えない（設定を開いたときなど）。
    if (closeNextSheet case final close?) {
      WidgetsBinding.instance.addPostFrameCallback((_) => close());
    }
    _shift.dispose();
    _confirmTimer?.cancel();
    queryController.dispose();
    nextAddFocus.dispose();
    nextCloseFocus.dispose();
    confirmFocus.dispose();
    confirmBox.dispose();
    nextRedraw.dispose();
    for (final node in _nextLines.values) {
      node.dispose();
    }
    super.dispose();
  }

  /// プロジェクトを開いたら、前回見たときとの比較を固定してから既読にする。
  /// プロジェクトと人の画面は、この端末の「最近開いたもの」にも残す。
  void _visit() {
    final page = widget.page;
    if (!page.startsWith('project:') && !page.startsWith('person:')) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.page != page) return;
      final repo = c.repository;
      if (page.startsWith('project:')) {
        final id = page.substring(8);
        c.beginVisit(id);
        final project = repo?.projects[id];
        if (project != null) c.rememberRecent('project', id, project.title);
      } else {
        final id = page.substring(7), person = repo?.people[id];
        if (person != null) c.rememberRecent('person', id, person.name);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    settlePicks();
    return BackTo(
      // 右の欄、画面の中で開いたところ、下位の画面、主な画面の順に、1つずつ戻る。「今日」では、アプリを閉じる
      // （狭い画面で下から出る面は、「戻る」を自分で受けて閉じる）。
      wideWindow && (nextPicked != null || nextPaneOpen != null)
          ? closeNextPane
          : innerBack ??
                (widget.page == hubMainPages.first
                    ? null
                    : !hubMainPages.contains(widget.page)
                    ? widget.shell.back
                    : () => widget.onNavigate(hubMainPages.first)),
      child: _screen(context),
    );
  }

  Widget _screen(BuildContext context) {
    final children = <Widget>[];
    if (repo.snapshot.limitReached) {
      children.add(
        const Padding(
          key: Key('snapshot-limit'),
          padding: EdgeInsets.only(bottom: 12),
          child: NoticeBox(
            'Vaultの記録が多く、アプリが一度に読める上限に達しました。一部の記録を読めていないため、読み取り済みのメモが「読み取り前」に見えたり、「確認」の候補や方針が欠けたりすることがあります。「AIに渡す文章」は作れません。Vaultの記録そのものは失われていません。',
            error: true,
          ),
        ),
      );
    }
    for (final box in _warnings([
      ...repo.warnings,
      // 候補の一覧を読み切れていないと、「確認」の候補が少なく見える。「使う場所」の注意は、方針の候補を決めるときにだけ要る。
      if (widget.page == 'review' || widget.page == 'candidates')
        for (final warning in repo.review.warnings)
          if (warning != ReviewRepository.projectsStaleWarning ||
              widget.page == 'candidates' ||
              confirmGroup == ConfirmGroup.policy)
            warning,
    ])) {
      children.add(
        Padding(padding: const EdgeInsets.only(bottom: 12), child: box),
      );
    }
    final page = widget.page;
    if (c.workActive && (page == 'home' || page == 'next')) {
      return workScreen(children);
    }
    if (page == 'home') return todayScreen(children);
    if (page == 'review') return confirmScreen(children);
    if (page == 'candidates') return candidatesScreen(children);
    if (page == 'next') return nextScreen(children);
    if (page == 'recent') return recordsScreen(children);
    if (page == 'digest') return weekScreen(children);
    if (page == 'days') return periodScreen(children);
    if (page == 'basket') return basketScreen(children);
    if (page == 'someday') return somedayScreen(children);
    if (page == 'intake') return intakeScreen(children);
    if (page == 'projects') return projectsScreen(children);
    if (openProject case final project?) {
      return projectScreen(project, children);
    }
    if (page == hubLooseShelf) return shelfScreen(null, children);
    if (page.startsWith('shelf:')) {
      if (repo.projects[page.substring(6)] case final project?) {
        return shelfScreen(project, children);
      }
    }
    final one = page.startsWith('person:');
    if (one) {
      if (repo.people[page.substring(7)] case final person?) {
        return personScreen(person, children);
      }
    }
    children.addAll([
      // 上の帯がないので、戻る印は画面に置く。
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: IconButton(
          key: const Key('page-back'),
          tooltip: '戻る',
          onPressed: widget.shell.back,
          icon: const HubIcon(HubIcons.back, size: 20),
        ),
      ),
      one
          ? const Text(
              'この人は登録されていません。外された可能性があります。',
              key: Key('person-missing'),
            )
          : const Text('このVaultにプロジェクトがありません。', key: Key('project-missing')),
    ]);
    final list = ListView(
      key: ValueKey('${c.location?.handle}:$page'),
      padding: pagePadding(context),
      children: children,
    );
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: pageMaxWidth),
        child: HubLook.of(context).touch
            ? RefreshIndicator(
                onRefresh: () => refreshDisplay(context, c),
                child: list,
              )
            : list,
      ),
    );
  }

  /// 読み込みの注意。読めないファイルは1つずつ注意になるので、3件から先は1つの囲みにまとめ、押すと全部を並べる（画面が注意で
  /// 埋まらないように）。
  List<Widget> _warnings(List<String> warnings) {
    const name = 'warnings', limit = 30;
    if (warnings.length <= 2) {
      return [for (final w in warnings) NoticeBox(w, error: true)];
    }
    final open = nextOpened.contains(name), more = warnings.length - limit;
    return [
      NoticeBox(
        'Vaultに、読めない記録や、そろっていない記録が${warnings.length}件あります。同期の途中なら、済んだ後に読み直してください。',
        key: const Key('vault-warnings'),
        error: true,
        action: (
          key: const Key('vault-warnings-open'),
          label: open ? '閉じる' : '中身を見る',
          onPressed: () => refresh(
            () => open ? nextOpened.remove(name) : nextOpened.add(name),
          ),
        ),
      ),
      if (open)
        NoticeBox(
          [
            for (final w in warnings.take(limit)) '・$w',
            if (more > 0) 'ほか$more件',
          ].join('\n'),
          key: const Key('vault-warnings-list'),
        ),
    ];
  }

  /// プロジェクトの一覧の、領域での絞り込み（この端末の表示だけ）。nullはすべて、[noAreaLabel]は領域なし。
  String? areaFilter;

  bool calendarOpening = false;

  /// 拡張から画面を描き直す（`setState`は`State`のサブクラスの中でしか呼べないため）。
  void refresh(VoidCallback change) {
    setState(change);
    nextRedraw.value++;
  }
}

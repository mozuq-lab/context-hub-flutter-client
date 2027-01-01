import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// 画面の1つの列（まん中の一覧・右の欄）。
///
/// 矢印は、この中だけを動く。上下は同じ縦の並び（丸は丸、文は文）へ、左右は同じ行の隣へ移る。
/// 左右の端でさらに押したときは、[toLeft]・[toRight]で隣の列へ移る。
///
/// 止まっていた部品が消えた（押せなくなった）とき、Flutterは前に止まっていたところへ戻す。それが別の行の丸だと、続けて押した
/// Enterでその行まで片付けてしまうので、丸ではなく同じ行の文に止める。列の外へ出てしまうときは、[home]（なければ列の先頭）へ戻す。
class FocusColumn extends StatefulWidget {
  const FocusColumn({
    super.key,
    this.toLeft,
    this.toRight,
    this.home,
    required this.child,
  });
  final VoidCallback? toLeft, toRight;

  /// 止まっていた部品が消えたときの戻り先。
  final FocusNode? home;
  final Widget child;

  @override
  State<FocusColumn> createState() => FocusColumnState();
}

class FocusColumnState extends State<FocusColumn> {
  final _node = FocusNode(
    debugLabel: 'focus-column',
    canRequestFocus: false,
    skipTraversal: true,
  );
  final _policy = _ColumnPolicy();

  /// 画面にある列と、直前に止まっていたところ、それがあった列。
  static final _columns = <FocusColumnState>[];
  static FocusNode? _last;
  static FocusColumnState? _from;

  /// [stopAt]・[enter]で決めた行き先。
  static FocusNode? _aimed;

  /// 上下に動いている間の、元の縦の並びの左端（[_goalAt]に止まっている間だけ使う）。
  double _goal = 0;
  FocusNode? _goalAt;

  /// この列のどこかに止まっているか。
  bool get hasFocus => _node.hasFocus;

  /// この列の、見えている先頭へ移る。丸には止まらない（続けて押したEnterで片付けないように）。止まれるところがなければfalse。
  bool enter() {
    final stops = _policy.inOrder(_node.traversalDescendants);
    if (stops.isEmpty) return false;
    final area = _node.rect,
        first = stops.firstWhere(
          (n) => area.contains(n.rect.center),
          orElse: () => stops.first,
        );
    _policy.requestFocusCallback(
      _aimed = RowLine.of(first.context!) ?? first,
      alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
    );
    return true;
  }

  /// 止まっていた部品が消えたとき、この列に残る。残れるところがなければfalse。
  bool stay() {
    final home = widget.home;
    if (home == null || !focusable(home)) return enter();
    home.requestFocus();
    return true;
  }

  /// 止まるところが変わるたびに、前のところが消えて（押せなくなって）移ったのかを見る。
  static void _moved() {
    final last = _last,
        from = _from,
        now = FocusManager.instance.primaryFocus,
        at = _columns.where((c) => c._node.hasFocus).firstOrNull;
    _last = now;
    _from = at;
    final aimed = _aimed;
    _aimed = null;
    if (last == null ||
        now == aimed ||
        last == FocusManager.instance.rootScope ||
        last.parent != null && last.canRequestFocus) {
      return;
    }
    if (from != null && from != at) {
      // ダイアログなどが開いて移ったときは、そちらに任せる。
      final scope = from._node.enclosingScope;
      if (now != scope && now?.enclosingScope != scope) return;
      if (from.stay() || at == null && _columns.any((c) => c.stay())) return;
    }
    if (at != null) leaveMark();
  }

  @override
  void initState() {
    super.initState();
    if (_columns.isEmpty) {
      _last = FocusManager.instance.primaryFocus;
      FocusManager.instance.addListener(_moved);
    }
    _columns.add(this);
  }

  @override
  void dispose() {
    _columns.remove(this);
    if (_from == this) _from = null;
    if (_columns.isEmpty) {
      _last = _aimed = null;
      FocusManager.instance.removeListener(_moved);
    }
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: _node,
    includeSemantics: false,
    child: FocusTraversalGroup(policy: _policy, child: widget.child),
  );

  /// [from]から[direction]の隣へ移る。
  bool _step(
    FocusNode from,
    TraversalDirection direction,
    TraversalRequestFocusCallback request,
  ) {
    // 同じ行の丸と文は、上の端がほぼそろっている。
    const slop = 8.0;
    // 見出しや札を通っている間は、その前にいた縦の並びを覚えておく。
    final kept = _goalAt == from ? _goal : null;
    final here = from.rect,
        goal = kept ?? here.left,
        others = [
          for (final n in _node.traversalDescendants)
            if (n != from && n.context != null) (n, n.rect),
        ];
    (FocusNode, Rect)? nearest(double x, Iterable<(FocusNode, Rect)> found) =>
        found.isEmpty
        ? null
        : found.reduce(
            (a, b) => (a.$2.left - x).abs() <= (b.$2.left - x).abs() ? a : b,
          );

    /// 行の中のものは、同じ縦の並びだけを相手にする（丸から下へ進んで「やらない」に、文から進んで丸に止まらないように）。
    /// 見出しや札から行へ移るときは、丸ではなく文に止まる。
    bool inLine(FocusNode node, Rect rect) {
      final line = RowLine.of(node.context!);
      return line == null ||
          (kept == null && RowLine.of(from.context!) == null
              ? node == line
              : rect.left - slop <= goal && goal < rect.right - slop);
    }

    final (FocusNode, Rect)? next;
    switch (direction) {
      case TraversalDirection.up || TraversalDirection.down:
        final down = direction == TraversalDirection.down;
        final ahead = others.where(
          (n) =>
              (down
                  ? n.$2.top > here.top + slop
                  : n.$2.top < here.top - slop) &&
              inLine(n.$1, n.$2),
        );
        final line = ahead.isEmpty
            ? 0.0
            : ahead.map((n) => n.$2.top).reduce(down ? math.min : math.max);
        next = nearest(
          goal,
          ahead.where((n) => (n.$2.top - line).abs() <= slop),
        );
        if (next != null) {
          _goalAt = next.$1;
          _goal = RowLine.of(next.$1.context!) == null ? goal : next.$2.left;
        }
      case TraversalDirection.left || TraversalDirection.right:
        final right = direction == TraversalDirection.right;
        next = nearest(
          here.left,
          others.where(
            (n) =>
                n.$2.top < here.bottom &&
                n.$2.bottom > here.top &&
                (right
                    ? n.$2.left > here.left + slop
                    : n.$2.left < here.left - slop),
          ),
        );
        if (next == null) (right ? widget.toRight : widget.toLeft)?.call();
    }
    if (next == null) return false;
    request(
      next.$1,
      alignmentPolicy:
          direction == TraversalDirection.up ||
              direction == TraversalDirection.left
          ? ScrollPositionAlignmentPolicy.keepVisibleAtStart
          : ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
    );
    return true;
  }
}

/// Tabと矢印で止まったところを、必ず見えるところまで送る（画面全体を包む）。
///
/// Flutterは、進む向きの先に隠れているものだけを送る。そのままでは、ひと回りして戻ったときや、マウスで送った後に、上に隠れたままの
/// ところへ止まる。
class StopsInView extends StatelessWidget {
  const StopsInView({super.key, required this.child});
  final Widget child;
  static final _policy = ReadingOrderTraversalPolicy(
    requestFocusCallback: stop,
  );

  /// [node]に止めて、見えるところまで送る。
  static void stop(
    FocusNode node, {
    ScrollPositionAlignmentPolicy? alignmentPolicy,
    double? alignment,
    Duration? duration,
    Curve? curve,
  }) {
    FocusTraversalPolicy.defaultTraversalRequestFocusCallback(
      node,
      alignmentPolicy: alignmentPolicy,
      alignment: alignment,
      duration: duration,
      curve: curve,
    );
    final other = switch (alignmentPolicy) {
      ScrollPositionAlignmentPolicy.keepVisibleAtEnd =>
        ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      ScrollPositionAlignmentPolicy.keepVisibleAtStart =>
        ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      _ => null,
    };
    if (other == null) return;
    Scrollable.ensureVisible(node.context!, alignmentPolicy: other);
  }

  @override
  Widget build(BuildContext context) =>
      FocusTraversalGroup(policy: _policy, child: child);
}

/// 矢印では、列（[FocusColumn]）の中を動く。
mixin _InColumn on FocusTraversalPolicy {
  @override
  bool inDirection(FocusNode currentNode, TraversalDirection direction) =>
      currentNode.context?.findAncestorStateOfType<FocusColumnState>()?._step(
        currentNode,
        direction,
        requestFocusCallback,
      ) ??
      super.inDirection(currentNode, direction);
}

class _ColumnPolicy extends ReadingOrderTraversalPolicy with _InColumn {
  _ColumnPolicy() : super(requestFocusCallback: StopsInView.stop);

  /// 読む順に並べる。
  Iterable<FocusNode> inOrder(Iterable<FocusNode> nodes) {
    final stops = nodes.toList();
    return stops.isEmpty ? stops : sortDescendants(stops, stops.first);
  }
}

class _TurnPolicy extends OrderedTraversalPolicy with _InColumn {
  _TurnPolicy()
    : super(secondary: _ColumnPolicy(), requestFocusCallback: StopsInView.stop);
}

/// 中を、見た目の上下ではなく、[FocusTurns.turn]で付けた順に、Tabで回る。欄に止まっている間だけ出る手がかりを、間にある札より先に
/// 回るときなどに使う（札へ移ると手がかりが消えるので、見た目の順では、キーボードから届かない）。
class FocusTurns extends StatelessWidget {
  const FocusTurns({super.key, required this.child});
  final Widget child;
  static final _policy = _TurnPolicy();

  /// [child]を、[at]の小さい順に回る。
  static Widget turn(double at, {Key? key, required Widget child}) =>
      FocusTraversalOrder(key: key, order: NumericFocusOrder(at), child: child);

  @override
  Widget build(BuildContext context) =>
      FocusTraversalGroup(policy: _policy, child: child);
}

/// 1つの区画。Tabでは1回だけ止まり、中は矢印で動く（長い一覧を、Tabで1行ずつ送らせないため）。
///
/// 前に止まっていたところを覚えておき、Tabで戻ってきたときは、そこから続ける。
class FocusBlock extends StatefulWidget {
  const FocusBlock({
    super.key,
    this.whole = true,
    this.chosen,
    required this.child,
  });

  /// falseの間は、区画にまとめず、中のものにTabで1つずつ（中の区画では、区画ごとに）止まる。
  final bool whole;

  /// 1つを選ぶ並びで、いま選んであるものか。Tabで来たときは、前に止まっていたところより先に、ここへ止まる。
  final bool Function(FocusNode node)? chosen;
  final Widget child;

  @override
  State<FocusBlock> createState() => _FocusBlockState();
}

class _FocusBlockState extends State<FocusBlock> {
  /// 最後に止まっていたところ。
  FocusNode? last;
  late final FocusTraversalPolicy _one = _OneStopPolicy(this),
      _each = _ColumnPolicy();

  @override
  Widget build(BuildContext context) => FocusTraversalGroup(
    policy: widget.whole ? _one : _each,
    child: widget.child,
  );
}

class _OneStopPolicy extends _ColumnPolicy {
  _OneStopPolicy(this.block);
  final _FocusBlockState block;

  /// [descendants]は、この区画の止まれるところ。中に別の区画（や、部品が作るまとまり）があるときは、その中身の代わりに、まとまりが
  /// 1つずつ入っている。まとまりを落とすと、外から着けなくなり、中にいるときはTabで出られなくなる。
  @override
  Iterable<FocusNode> sortDescendants(
    Iterable<FocusNode> descendants,
    FocusNode currentNode,
  ) {
    final stops = [
      for (final node in super.sortDescendants(descendants, currentNode))
        if (node == currentNode ||
            node.canRequestFocus && !node.skipTraversal ||
            node.traversalDescendants.isNotEmpty)
          node,
    ];
    if (stops.isEmpty) return const [];
    final at = stops.contains(currentNode)
        ? currentNode
        : stops.where(currentNode.ancestors.contains).firstOrNull;
    if (at != null) return [block.last = at];
    final last = block.last, chosen = block.widget.chosen;
    return [
      (chosen == null ? null : stops.where(chosen).firstOrNull) ??
          (stops.contains(last) ? last! : stops.first),
    ];
  }
}

/// 入力欄を包み、欄の中で動けるところがないとき（空のとき・先頭での上と左・終わりでの下と右）は、矢印を隣へ移るのに使う。
/// 包まないと、矢印で来た欄から矢印で出られない。
class ArrowsLeaveField extends StatelessWidget {
  const ArrowsLeaveField({
    super.key,
    required this.controller,
    this.onDown,
    required this.child,
  });
  final TextEditingController controller;

  /// 下へ出るときの行き先（見た目のすぐ下ではないところへ移すとき）。falseを返したら、すぐ下へ移る。
  final bool Function()? onDown;
  final Widget child;

  KeyEventResult _move(KeyEvent event) {
    final keys = HardwareKeyboard.instance,
        value = controller.value,
        text = value.text;
    if (event is KeyUpEvent ||
        // 書いた文の端まで押し続けて来たときは、そこで止める。
        text.isNotEmpty &&
            (event is KeyRepeatEvent ||
                value.composing.isValid ||
                !value.selection.isValid ||
                !value.selection.isCollapsed) ||
        keys.isShiftPressed ||
        keys.isMetaPressed ||
        keys.isControlPressed ||
        keys.isAltPressed) {
      return KeyEventResult.ignored;
    }
    final to = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowUp => TraversalDirection.up,
      LogicalKeyboardKey.arrowDown => TraversalDirection.down,
      LogicalKeyboardKey.arrowLeft => TraversalDirection.left,
      LogicalKeyboardKey.arrowRight => TraversalDirection.right,
      _ => null,
    };
    if (to == null) return KeyEventResult.ignored;
    if (text.isNotEmpty) {
      final back = to == TraversalDirection.up || to == TraversalDirection.left;
      if (value.selection.extentOffset != (back ? 0 : text.length)) {
        return KeyEventResult.ignored;
      }
    }
    if (to != TraversalDirection.down || !(onDown?.call() ?? false)) {
      FocusManager.instance.primaryFocus?.focusInDirection(to);
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    includeSemantics: false,
    onKeyEvent: (_, event) => _move(event),
    child: child,
  );
}

/// 一覧の1行。[node]は、行の文（押すと中身が開く）に止まるためのフォーカス。
///
/// 丸を押した後と、止まっていた部品が消えた後（[FocusColumn]）は、ここへ移す。押せなくなった丸に残すと、前に止まっていた別の行の
/// 丸へ戻り、次のEnterでその行まで片付けてしまう。
class RowLine extends InheritedWidget {
  const RowLine({super.key, required this.node, required super.child});
  final FocusNode node;

  /// [context]がある行の文。行の外ならnull。
  static FocusNode? of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<RowLine>()?.node;

  @override
  bool updateShouldNotify(RowLine old) => old.node != node;
}

/// いま画面にあって、止まれるところか。画面から外れたものへ移そうとすると、次に出てきたときに止まってしまい、書いている途中の欄から
/// 入力を奪う（Flutterは、外れている間の指示を覚えておく）。
bool focusable(FocusNode node) =>
    node.parent != null &&
    (node.context?.mounted ?? false) &&
    node.canRequestFocus;

/// [node]に止める。止まっていた部品が同時に消えても、[FocusColumn]は行き先を選び直さない。
///
/// もう止まっているときは、いったん外してから止め直す。カードが替わるときのように、止まっている[node]を別の部品へ付け替えると、
/// Flutterはその部品に「止まった」と知らせないので、枠が出ず、欄なら文字を受け取れないままになる。
void stopAt(FocusNode node) {
  FocusColumnState._aimed = node;
  if (!node.hasPrimaryFocus) {
    node.requestFocus();
    return;
  }
  node.unfocus();
  scheduleMicrotask(() {
    if (!focusable(node)) return;
    FocusColumnState._aimed = node;
    node.requestFocus();
  });
}

/// [part]の中の、いちばん上の左端に止まる。止まれるところがなければfalse。
bool stopInside(FocusNode part) {
  final first = _ColumnPolicy().inOrder(part.traversalDescendants).firstOrNull;
  if (first == null) return false;
  stopAt(first);
  return true;
}

/// 行の丸や「やらない」に止まっていたら、同じ行の文へ移す（自分で移ったのではなく、前にいた別の行へ戻されたとき）。
void leaveMark() {
  final now = FocusManager.instance.primaryFocus,
      context = now?.context,
      line = context == null ? null : RowLine.of(context);
  if (line != null && line != now) line.requestFocus();
}

import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// 画面の1つの列（まん中の一覧・右の欄）。
///
/// 矢印は、この中だけを動く。上下は同じ縦の並び（丸は丸、文は文）へ、左右は同じ行の隣へ移る。
/// 左右の端でさらに押したときは、[toLeft]・[toRight]で隣の列へ移る。
class FocusColumn extends StatefulWidget {
  const FocusColumn({
    super.key,
    this.toLeft,
    this.toRight,
    required this.child,
  });
  final VoidCallback? toLeft, toRight;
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

  /// この列のどこかに止まっているか。
  bool get hasFocus => _node.hasFocus;

  /// この列の先頭へ移る。止まれるところがなければ何もしない。
  void enter() {
    final first = _policy.first(_node.traversalDescendants);
    if (first != null) _policy.requestFocusCallback(first);
  }

  @override
  void dispose() {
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
    final here = from.rect,
        others = [
          for (final n in _node.traversalDescendants)
            if (n != from && n.context != null) (n, n.rect),
        ];
    FocusNode? nearest(Iterable<(FocusNode, Rect)> found) => found.isEmpty
        ? null
        : found
              .reduce(
                (a, b) =>
                    (a.$2.left - here.left).abs() <=
                        (b.$2.left - here.left).abs()
                    ? a
                    : b,
              )
              .$1;
    final FocusNode? next;
    switch (direction) {
      case TraversalDirection.up || TraversalDirection.down:
        final down = direction == TraversalDirection.down;
        final ahead = others.where(
          (n) => down ? n.$2.top > here.top + slop : n.$2.top < here.top - slop,
        );
        final line = ahead.isEmpty
            ? 0.0
            : ahead.map((n) => n.$2.top).reduce(down ? math.min : math.max);
        next = nearest(ahead.where((n) => (n.$2.top - line).abs() <= slop));
      case TraversalDirection.left || TraversalDirection.right:
        final right = direction == TraversalDirection.right;
        next = nearest(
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
      next,
      alignmentPolicy:
          direction == TraversalDirection.up ||
              direction == TraversalDirection.left
          ? ScrollPositionAlignmentPolicy.keepVisibleAtStart
          : ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
    );
    return true;
  }
}

class _ColumnPolicy extends ReadingOrderTraversalPolicy {
  /// 読む順の先頭。
  FocusNode? first(Iterable<FocusNode> nodes) {
    final stops = nodes.toList();
    return stops.isEmpty ? null : sortDescendants(stops, stops.first).first;
  }

  @override
  bool inDirection(FocusNode currentNode, TraversalDirection direction) =>
      currentNode.context?.findAncestorStateOfType<FocusColumnState>()?._step(
        currentNode,
        direction,
        requestFocusCallback,
      ) ??
      super.inDirection(currentNode, direction);
}

/// 1つの区画。Tabでは1回だけ止まり、中は矢印で動く（長い一覧を、Tabで1行ずつ送らせないため）。
///
/// 前に止まっていたところを覚えておき、Tabで戻ってきたときは、そこから続ける。
class FocusBlock extends StatefulWidget {
  const FocusBlock({super.key, required this.child});
  final Widget child;

  @override
  State<FocusBlock> createState() => _FocusBlockState();
}

class _FocusBlockState extends State<FocusBlock> {
  /// 最後に止まっていたところ。
  FocusNode? last;
  late final _policy = _OneStopPolicy(this);

  @override
  Widget build(BuildContext context) =>
      FocusTraversalGroup(policy: _policy, child: widget.child);
}

class _OneStopPolicy extends _ColumnPolicy {
  _OneStopPolicy(this.block);
  final _FocusBlockState block;

  @override
  Iterable<FocusNode> sortDescendants(
    Iterable<FocusNode> descendants,
    FocusNode currentNode,
  ) {
    final stops = [
      for (final node in super.sortDescendants(descendants, currentNode))
        if (node == currentNode || node.canRequestFocus && !node.skipTraversal)
          node,
    ];
    if (stops.isEmpty) return const [];
    if (stops.contains(currentNode)) return [block.last = currentNode];
    final last = block.last;
    return [last != null && stops.contains(last) ? last : stops.first];
  }
}

/// この中の丸を押した後に、止まる場所を移す先（同じ行の文）。
///
/// 片付けて押せなくなった丸に残すと、前に止まっていた別の行の丸へ戻り、次のEnterでその行まで片付けてしまう。
class FocusAfterPress extends InheritedWidget {
  const FocusAfterPress({super.key, required this.node, required super.child});
  final FocusNode node;

  static FocusNode? of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<FocusAfterPress>()?.node;

  @override
  bool updateShouldNotify(FocusAfterPress old) => old.node != node;
}

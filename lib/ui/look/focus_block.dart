import 'package:flutter/widgets.dart';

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

class _OneStopPolicy extends ReadingOrderTraversalPolicy {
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

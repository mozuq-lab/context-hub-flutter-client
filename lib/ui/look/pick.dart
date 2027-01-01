import 'package:flutter/material.dart';

import 'focus_block.dart';
import 'look.dart';
import 'tap.dart';

/// 押すと、中身を右の欄（狭い画面では下から出る面）に出すもの。「記録」の一覧の1件など、印と日付の列を持たないものに使う。
///
/// 選んでいる間・重ねている間・キーボードで止まっている間の見え方は、一覧の行（`HubRow`）と同じにする。
class HubPick extends StatefulWidget {
  const HubPick({
    super.key,
    required this.onTap,
    required this.label,
    required this.focusNode,
    required this.padding,
    required this.child,
    this.selected = false,
    this.end,
  });
  final VoidCallback? onTap;

  /// 読み上げの名前（中の文字の代わりに読む）。
  final String label;
  final FocusNode focusNode;

  /// 地の端から中身までの余白。
  final EdgeInsets padding;
  final Widget child;

  /// 右の欄に中身を出しているか。
  final bool selected;

  /// 右端に置く、別に押せるもの（小さな絵など）。
  final Widget? end;

  @override
  State<HubPick> createState() => _HubPickState();
}

class _HubPickState extends State<HubPick> {
  bool hovered = false;

  /// 止まっているフォーカスを付け替えられても、Flutterは知らせないので、受け取ったときに確かめる。
  late bool focused = widget.focusNode.hasFocus;

  @override
  void didUpdateWidget(HubPick old) {
    super.didUpdateWidget(old);
    if (old.focusNode != widget.focusNode) focused = widget.focusNode.hasFocus;
  }

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context),
        w = widget,
        radius = Radius.circular(look.r1);
    final main = Semantics(
      container: true,
      button: w.onTap != null,
      selected: w.selected,
      label: w.label,
      child: InkWell(
        onTap: w.onTap,
        focusNode: w.focusNode,
        onFocusChange: (value) => setState(() => focused = value),
        borderRadius: BorderRadius.all(radius),
        hoverColor: Colors.transparent,
        focusColor: Colors.transparent,
        child: ExcludeSemantics(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: look.touch ? 48 : 36),
            child: Padding(padding: w.padding, child: w.child),
          ),
        ),
      ),
    );
    return RowLine(
      node: w.focusNode,
      child: MouseRegion(
        onEnter: (_) => setState(() => hovered = true),
        onExit: (_) => setState(() => hovered = false),
        child: ClipRRect(
          borderRadius: w.selected
              ? BorderRadius.horizontal(
                  left: const Radius.circular(3),
                  right: radius,
                )
              : BorderRadius.all(radius),
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.all(radius),
              border: focused && keyboardMoves
                  ? Border.all(color: look.acc, width: 2)
                  : null,
            ),
            child: Material(
              color: w.selected
                  ? look.sel
                  : hovered && w.onTap != null
                  ? look.hover
                  : Colors.transparent,
              child: Stack(
                children: [
                  w.end == null
                      ? main
                      : Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(child: main),
                            w.end!,
                          ],
                        ),
                  if (w.selected)
                    Positioned(
                      left: 0,
                      top: 0,
                      bottom: 0,
                      width: 3,
                      child: ColoredBox(color: look.acc),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

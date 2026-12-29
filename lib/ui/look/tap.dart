import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'look.dart';

/// キーボードで動かしている間か（指で押している間は、いる場所の枠を出さない）。
bool get keyboardMoves =>
    FocusManager.instance.highlightMode == FocusHighlightMode.traditional;

/// 少しの間だけ、続けて押した分を受けないための印。1件を片付けて一覧がずれると、同じところに別の1件のボタンが来るので、
/// 続けて押した2回目がそれに当たらないようにする。
class PressHold {
  Timer? _timer;
  bool _held = false;

  /// いま押した分を受けるか。受けたら、続けて押した分は受けない。
  bool take() {
    if (_held) return false;
    hold();
    return true;
  }

  /// いまから少しの間、受けない。
  void hold() {
    _held = true;
    _timer?.cancel();
    _timer = Timer(time, () => _held = false);
  }

  bool get held => _held;

  /// 受けない時間。
  static const time = Duration(milliseconds: 600);

  void dispose() => _timer?.cancel();
}

/// 押し続けたキーの繰り返しでは押さない（続けて出てきた別のものまで、答えたり片付けたりしないように）。
/// 中に入力欄は置かない（欄の中で押し続けたスペースも止まる）。
class PressOnce extends StatelessWidget {
  const PressOnce({super.key, required this.child});
  final Widget child;

  static final _once = <ShortcutActivator, Intent>{
    for (final key in [
      LogicalKeyboardKey.enter,
      LogicalKeyboardKey.numpadEnter,
      LogicalKeyboardKey.space,
    ]) ...{
      SingleActivator(key, includeRepeats: false): const ActivateIntent(),
      SingleActivator(key): const DoNothingIntent(),
    },
  };

  @override
  Widget build(BuildContext context) =>
      Shortcuts(shortcuts: _once, includeSemantics: false, child: child);
}

/// 押せる範囲。
///
/// 読み上げでは1つの部品になり、隣と混ざらない。[label]を渡すと、中の文字の代わりに[label]だけを読む
/// （`Semantics`の`excludeSemantics`で外から囲むと、止まっている印まで読み上げから消えるので、消すのは中の見た目だけにする）。
/// キーボードで止まったときは、一覧の行と同じ太さの枠で、いる場所を示す。
class HubTap extends StatefulWidget {
  const HubTap({
    super.key,
    required this.onTap,
    required this.radius,
    required this.child,
    this.label,
    this.header = false,
    this.oneOf = false,
    this.selected,
    this.checked,
    this.expanded,
    this.focusNode,
  });
  final VoidCallback? onTap;

  /// 止まる場所を外から決めるためのフォーカス。
  final FocusNode? focusNode;

  /// 角の丸み。
  final double radius;
  final Widget child;

  /// 読み上げの名前。
  final String? label;

  /// 見出しか。いくつかから1つを選ぶものか。
  final bool header, oneOf;
  final bool? selected, checked, expanded;

  @override
  State<HubTap> createState() => _HubTapState();
}

class _HubTapState extends State<HubTap> {
  /// 止まっている[HubTap.focusNode]を付け替えられても、Flutterは知らせないので、受け取ったときに確かめる。
  late bool focused = widget.focusNode?.hasFocus ?? false;

  @override
  void didUpdateWidget(HubTap old) {
    super.didUpdateWidget(old);
    if (old.focusNode != widget.focusNode) {
      focused = widget.focusNode?.hasFocus ?? false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(widget.radius);
    return Semantics(
      container: true,
      button: true,
      header: widget.header ? true : null,
      enabled: widget.onTap != null,
      selected: widget.selected,
      checked: widget.checked,
      expanded: widget.expanded,
      inMutuallyExclusiveGroup: widget.oneOf ? true : null,
      label: widget.label,
      child: InkWell(
        onTap: widget.onTap,
        focusNode: widget.focusNode,
        onFocusChange: (value) => setState(() => focused = value),
        borderRadius: radius,
        child: ExcludeSemantics(
          excluding: widget.label != null,
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: radius,
              border: focused && keyboardMoves
                  ? Border.all(color: HubLook.of(context).acc, width: 2)
                  : null,
            ),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

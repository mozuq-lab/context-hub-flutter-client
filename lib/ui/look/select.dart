import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'icons.dart';
import 'look.dart';
import 'marks.dart';
import 'tap.dart';
import 'text_width.dart';

/// 選ぶ欄の1つ。[key]は、開いた一覧の行の鍵。
typedef HubOption<T> = ({T value, String label, Key? key});

/// 枠の付いた、小さな選ぶ欄（プロジェクト・期日など）。いま選んでいるものだけを出し、押すと一覧を開く。
///
/// 幅は、選んでいるものの長さに合わせる（[widest]まで。[expand]なら、置いたところの幅いっぱい）。一覧は、いちばん長い名前に合わせる。
class HubSelect<T> extends StatefulWidget {
  const HubSelect({
    super.key,
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
    this.shown,
    this.icon,
    this.expand = false,
    this.widest = 184,
    this.focusNode,
  });

  /// 何を選ぶ欄か（読み上げに使う）。
  final String label;
  final T value;
  final List<HubOption<T>> options;

  /// 選んだとき。nullなら、選び直せない。
  final ValueChanged<T>? onChanged;

  /// 閉じているときに出す短い言い方。渡さなければ、選んでいるものの名前。
  final String? shown;

  /// 左に置く印。
  final HubIcons? icon;
  final bool expand;

  /// 文字が標準の大きさのときの、いちばん広い幅。
  final double widest;
  final FocusNode? focusNode;

  /// 印と文の間・文の右の下向きの印・左右の余白。
  static const _gap = 8.0, _arrow = 14.0, _edge = 11.0;

  /// [shown]を出しているときの、切れずに収まる幅。
  static double widthOf(BuildContext context, String shown, {HubIcons? icon}) =>
      (textWidth(context, shown, HubLook.of(context).bodyStyle) +
              (icon == null ? 0 : 18 + _gap) +
              6 +
              _arrow +
              _edge * 2)
          // 端数で文字の終わりが切れないよう、切り上げる。
          .ceilToDouble() +
      2;

  @override
  State<HubSelect<T>> createState() => _HubSelectState<T>();
}

class _HubSelectState<T> extends State<HubSelect<T>> {
  FocusNode? _own;
  FocusNode get _node =>
      widget.focusNode ?? (_own ??= FocusNode(debugLabel: 'select'));
  bool _focused = false;

  void _moved() => setState(() => _focused = _node.hasFocus);

  @override
  void initState() {
    super.initState();
    _node.addListener(_moved);
  }

  @override
  void didUpdateWidget(HubSelect<T> old) {
    super.didUpdateWidget(old);
    if (old.focusNode == widget.focusNode) return;
    (old.focusNode ?? _own)?.removeListener(_moved);
    _node.addListener(_moved);
    _focused = _node.hasFocus;
  }

  @override
  void dispose() {
    _node.removeListener(_moved);
    _own?.dispose();
    super.dispose();
  }

  /// 一覧の、文の左右の余白（Flutterの選ぶ欄が付ける幅）と、いちばん広い幅。
  static const _menuInset = 32.0, _menuWidest = 380.0;

  @override
  Widget build(BuildContext context) {
    final w = widget,
        look = HubLook.of(context),
        scale = MediaQuery.textScalerOf(context).scale(10) / 10,
        found = w.options.indexWhere((o) => o.value == w.value),
        shown = w.shown ?? (found < 0 ? '' : w.options[found].label),
        can = w.onChanged != null,
        style = look.bodyStyle.copyWith(
          height: 1.4,
          color: can ? look.ink : look.mute,
        );
    const gap = HubSelect._gap,
        arrow = HubSelect._arrow,
        edge = HubSelect._edge;
    // Flutterの選ぶ欄は、文字の高さ（24より小さければ24）に、上下の余白を足した高さになる。
    final line = math.max(
      24.0,
      MediaQuery.textScalerOf(context).scale(look.body * 1.4),
    );
    final pad = math.max(4.0, ((look.touch ? 48 : 32) - line) / 2);
    final name = Row(
      children: [
        if (w.icon case final icon?) ...[
          HubIcon(icon, size: 18, color: can ? look.sub : look.mute),
          const SizedBox(width: gap),
        ],
        Expanded(
          child: Text(
            shown,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: style,
          ),
        ),
      ],
    );
    final menu = w.options.fold(
      0.0,
      (widest, o) =>
          math.max(widest, textWidth(context, o.label, look.rowStyle)),
    );
    final field = DropdownButtonHideUnderline(
      child: DropdownButton<int>(
        value: found < 0 ? null : found,
        focusNode: _node,
        isExpanded: true,
        isDense: true,
        itemHeight: null,
        style: style,
        borderRadius: BorderRadius.circular(look.r1),
        dropdownColor: look.card,
        focusColor: Colors.transparent,
        padding: EdgeInsets.fromLTRB(edge, pad, edge, pad),
        menuWidth: math.min(
          math.max(menu + _menuInset + 4, 140),
          math.min(
            _menuWidest * math.max(1, scale),
            MediaQuery.sizeOf(context).width - 24,
          ),
        ),
        iconSize: arrow,
        icon: Padding(
          padding: const EdgeInsets.only(left: 6),
          child: RotatedBox(
            quarterTurns: 1,
            child: HubIcon(
              HubIcons.forward,
              size: arrow,
              color: can ? look.sub : look.mute,
            ),
          ),
        ),
        selectedItemBuilder: (_) => [for (final _ in w.options) name],
        items: [
          for (final (i, o) in w.options.indexed)
            DropdownMenuItem(
              key: o.key,
              value: i,
              child: Text(
                o.label,
                overflow: TextOverflow.ellipsis,
                style: look.rowStyle,
              ),
            ),
        ],
        onChanged: can
            ? (i) {
                if (i != null) w.onChanged!(w.options[i].value);
              }
            : null,
      ),
    );
    final box = Semantics(
      container: true,
      label: w.label,
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(look.r1),
          border: _focused && keyboardMoves
              ? Border.all(color: look.acc, width: 2)
              : Border.all(color: can ? look.ring : look.line2),
        ),
        child: field,
      ),
    );
    if (w.expand) return box;
    return SizedBox(
      width: math.min(
        HubSelect.widthOf(context, shown, icon: w.icon),
        w.widest * math.max(1, scale),
      ),
      child: box,
    );
  }
}

/// 押すと、付けたり外したりする1行。[note]は、下に小さく添える説明。
class HubCheck extends StatelessWidget {
  const HubCheck(
    this.title, {
    super.key,
    required this.value,
    required this.onChanged,
    this.note,
  });
  final String title;
  final bool value;

  /// 押したとき。nullなら、変えられない。
  final ValueChanged<bool>? onChanged;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context);
    return HubTap(
      onTap: onChanged == null ? null : () => onChanged!(!value),
      radius: look.r1,
      checked: value,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: look.touch ? 48 : 32),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            crossAxisAlignment: note == null
                ? CrossAxisAlignment.center
                : CrossAxisAlignment.start,
            children: [
              Padding(
                // 印の中心を、文の1行目の中心にそろえる。
                padding: EdgeInsets.only(top: note == null ? 0 : 1),
                child: Opacity(
                  opacity: onChanged == null ? .5 : 1,
                  child: SquareMark(value),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: look.bodyStyle.copyWith(
                        color: onChanged == null ? look.mute : null,
                      ),
                    ),
                    if (note case final note?)
                      Text(note, style: look.noteStyle),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

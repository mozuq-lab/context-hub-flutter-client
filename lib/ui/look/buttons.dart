import 'package:flutter/material.dart';

import 'focus_block.dart';
import 'icons.dart';
import 'look.dart';
import 'phrase_text.dart';

/// 押せる文字。地も枠も付けず、下線だけで押せることを示す。
class HubLink extends StatelessWidget {
  const HubLink(
    this.label, {
    super.key,
    required this.onPressed,
    this.size,
    this.color,
    this.semanticLabel,
    this.focusNode,
  });
  final String label;
  final VoidCallback? onPressed;
  final double? size;
  final Color? color;
  final String? semanticLabel;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context);
    final style = look.bodyStyle.copyWith(
      fontSize: size ?? look.body,
      height: 1.5,
      color: onPressed == null ? look.mute : color ?? look.ink,
    );
    return Semantics(
      button: true,
      enabled: onPressed != null,
      label: semanticLabel,
      excludeSemantics: semanticLabel != null,
      onTap: semanticLabel == null ? null : onPressed,
      child: InkWell(
        onTap: onPressed,
        focusNode: focusNode,
        borderRadius: BorderRadius.circular(4),
        child: ConstrainedBox(
          // 指で押す端末では、押せる高さを48より小さくしない。
          constraints: BoxConstraints(minHeight: look.touch ? 48 : 28),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            widthFactor: 1,
            heightFactor: 1,
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    color: onPressed == null ? look.line2 : look.thread,
                    width: 1.5,
                  ),
                ),
              ),
              child: Text(label, style: style),
            ),
          ),
        ),
      ),
    );
  }
}

/// 節の見出し。右に件数や操作を置ける。
class HubSection extends StatelessWidget {
  const HubSection(
    this.title, {
    super.key,
    this.count,
    this.note,
    this.trailing,
    this.size,
    this.onPressed,
  });
  final String title;

  /// 見出しの隣に小さく出す件数。
  final int? count;

  /// 見出しの隣に小さく出す補足。
  final String? note;
  final Widget? trailing;
  final double? size;

  /// 押せる見出し（プロジェクトの画面を開くなど）。
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context);
    final text = Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Flexible(child: PhraseText(title, style: look.sectionStyle(size))),
        if (count != null) ...[
          const SizedBox(width: 10),
          Text('$count', style: look.numberStyle),
        ],
        if (note != null) ...[
          const SizedBox(width: 10),
          Flexible(child: Text(note!, style: look.noteStyle)),
        ],
      ],
    );
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: look.touch ? 32 : 28),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              button: onPressed != null,
              child: onPressed == null
                  ? text
                  : Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: InkWell(
                        onTap: onPressed,
                        borderRadius: BorderRadius.circular(6),
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            minHeight: look.touch ? 48 : 28,
                          ),
                          child: Align(
                            alignment: AlignmentDirectional.centerStart,
                            widthFactor: 1,
                            heightFactor: 1,
                            child: text,
                          ),
                        ),
                      ),
                    ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// いくつかから1つを選ぶ切り替え。
class HubSegments<T> extends StatelessWidget {
  const HubSegments({
    super.key,
    required this.label,
    required this.values,
    required this.selected,
    required this.onChanged,
    this.name,
    this.expand = false,
  });

  /// 何を選ぶものか（読み上げに使う）。
  final String label;
  final List<(T, String)> values;
  final T selected;
  final ValueChanged<T>? onChanged;

  /// 選択肢の鍵の頭に付ける名前（`<名前>-<選択肢の番号>`）。
  final String? name;

  /// 幅いっぱいに広げるか。
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context),
        dark = Theme.of(context).brightness == Brightness.dark;
    Widget segment(int i, T value, String text) {
      final on = value == selected;
      return Semantics(
        inMutuallyExclusiveGroup: true,
        selected: on,
        button: true,
        child: InkWell(
          key: name == null ? null : Key('$name-$i'),
          onTap: onChanged == null ? null : () => onChanged!(value),
          borderRadius: BorderRadius.circular(look.r1),
          // 押せる範囲は、選んだ側の地のまわりの余白まで含める。
          child: Padding(
            padding: const EdgeInsets.all(2),
            child: Ink(
              decoration: BoxDecoration(
                color: on ? (dark ? const Color(0xff343745) : look.card) : null,
                borderRadius: BorderRadius.circular(look.r1 - 2),
                boxShadow: on && !dark
                    ? const [
                        BoxShadow(
                          color: Color(0x24141628),
                          blurRadius: 2,
                          offset: Offset(0, 1),
                        ),
                      ]
                    : null,
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: look.touch ? 44 : 28),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 13,
                    vertical: 2,
                  ),
                  child: Center(
                    widthFactor: 1,
                    heightFactor: 1,
                    child: Text(
                      text,
                      maxLines: 1,
                      style: look.bodyStyle.copyWith(
                        height: 1.4,
                        color: on ? look.ink : look.sub,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: label,
      child: FocusBlock(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: look.hover,
            borderRadius: BorderRadius.circular(look.r1),
          ),
          // 選んだ側の地は、この面の上に描く（外の面に描くと、下の地に隠れる）。
          child: Material(
            type: MaterialType.transparency,
            child: Row(
              mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
              children: [
                for (final (i, (value, text)) in values.indexed)
                  expand
                      ? Expanded(child: segment(i, value, text))
                      : Flexible(child: segment(i, value, text)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 押すと中身を開く1行。右向きの印が、開くと下を向く。
class HubFold extends StatelessWidget {
  const HubFold(
    this.title, {
    super.key,
    this.tapKey,
    this.note,
    this.late = false,
    required this.open,
    required this.onChanged,
    this.children = const [],
  });
  final String title;

  /// 見出しの行（押すところ）の鍵。
  final Key? tapKey;

  /// 右に小さく出す補足（「20日前・3件」など）。
  final String? note;

  /// 手当てが要るもの（補足を朱で示す）。
  final bool late, open;
  final ValueChanged<bool> onChanged;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context), touch = look.touch;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          button: true,
          expanded: open,
          child: InkWell(
            key: tapKey,
            onTap: () => onChanged(!open),
            borderRadius: BorderRadius.circular(look.r1),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: touch ? 48 : 36),
              // 印の中心と文の頭を、丸の付いた行にそろえる。
              child: Padding(
                padding: touch
                    ? const EdgeInsets.fromLTRB(16, 10, 14, 10)
                    : const EdgeInsets.fromLTRB(12, 5, 10, 5),
                child: Row(
                  children: [
                    RotatedBox(
                      quarterTurns: open ? 1 : 0,
                      child: HubIcon(
                        HubIcons.forward,
                        size: 16,
                        color: look.sub,
                      ),
                    ),
                    SizedBox(width: touch ? 16 : 14),
                    Expanded(child: PhraseText(title, style: look.rowStyle)),
                    if (note != null) ...[
                      const SizedBox(width: 12),
                      Flexible(
                        flex: 0,
                        child: Text(
                          note!,
                          textAlign: TextAlign.end,
                          style: look.numberStyle.copyWith(
                            color: late ? look.shu : null,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
        if (open) ...children,
      ],
    );
  }
}

/// 右の欄の操作。印の下に小さな文字を添える。
class HubOperation extends StatelessWidget {
  const HubOperation({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.selected = false,
    this.semanticLabel,
  });

  /// 上に置く印。
  final Widget icon;
  final String label;
  final VoidCallback? onPressed;

  /// 開いている操作、または選んでいる状態か。
  final bool selected;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context),
        radius = BorderRadius.circular(look.r1),
        color = onPressed == null
            ? look.mute
            : selected
            ? look.acc
            : look.ink;
    return Semantics(
      button: true,
      enabled: onPressed != null,
      selected: selected,
      label: semanticLabel ?? label,
      excludeSemantics: true,
      onTap: onPressed,
      child: Material(
        color: selected ? look.sel : look.card,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: selected ? look.acc : look.line2),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: look.touch ? 62 : 58),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 6),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconTheme(
                    data: IconThemeData(
                      color: onPressed == null
                          ? look.mute
                          : selected
                          ? look.acc
                          : look.sub,
                      size: 20,
                    ),
                    child: icon,
                  ),
                  const SizedBox(height: 4),
                  PhraseText(
                    label,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: look.noteStyle.copyWith(color: color, height: 1.3),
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

/// 淡い地の注意書き。中に押せる文字を並べられる。
class HubNote extends StatelessWidget {
  const HubNote({super.key, required this.children, this.late = false});
  final List<Widget> children;

  /// 失敗や遅れのように、手当てが要るものか。
  final bool late;

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: late ? look.shuBg : look.sel,
        borderRadius: BorderRadius.circular(look.r2),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: children,
          ),
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';

import 'focus_block.dart';
import 'icons.dart';
import 'look.dart';
import 'phrase_text.dart';
import 'tap.dart';
import 'text_width.dart';

/// 押せる文字。地も枠も付けず、下線だけで押せることを示す。
class HubLink extends StatelessWidget {
  const HubLink(
    this.label, {
    super.key,
    required this.onPressed,
    this.size,
    this.color,
    this.semanticLabel,
    this.expanded,
    this.focusNode,
  });
  final String label;
  final VoidCallback? onPressed;
  final double? size;
  final Color? color;
  final FocusNode? focusNode;

  /// 押すと開け閉めするものなら、いま開いているか（読み上げ用。ほかではnull）。
  final bool? expanded;

  /// 読み上げの名前。見えている文字で始める（声で押すときに、見えている文字を言えば届くように）。
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context);
    return HubTap(
      onTap: onPressed,
      focusNode: focusNode,
      radius: 4,
      label: semanticLabel,
      expanded: expanded,
      child: ConstrainedBox(
        // 指で押す端末では、押せる高さを48より小さくしない。短い語（「答える」など）でも、幅を48より小さくしない。
        constraints: look.touch
            ? const BoxConstraints(minWidth: 48, minHeight: 48)
            : const BoxConstraints(minHeight: 28),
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
            child: Text(
              label,
              style: look.bodyStyle.copyWith(
                fontSize: size ?? look.body,
                height: 1.5,
                color: onPressed == null ? look.mute : color ?? look.ink,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 節の見出し。
class HubSection extends StatelessWidget {
  const HubSection(
    this.title, {
    super.key,
    this.count,
    this.note,
    this.size,
    this.onPressed,
    this.trailing,
  });
  final String title;

  /// 文字の大きさ。渡さなければ17。
  final double? size;

  /// 右端に置くもの（押せる文字など）。
  final Widget? trailing;

  /// 見出しの隣に小さく出す件数。
  final int? count;

  /// 見出しの隣に小さく出す補足。
  final String? note;

  /// 押せる見出し（プロジェクトの画面を開くなど）。
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context);
    final name = Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Flexible(child: PhraseText(title, style: look.sectionStyle(size))),
        if (count != null) ...[
          const SizedBox(width: 10),
          Text('$count', style: look.numberStyle),
        ],
      ],
    );
    // 補足は、見出しの隣に入りきらなければ、途中で折り返さずに下の行へ送る。
    final text = note == null
        ? name
        : Wrap(
            spacing: 10,
            crossAxisAlignment: WrapCrossAlignment.end,
            children: [
              name,
              Padding(
                // 大きさの違う文字の、下の線をそろえる。
                padding: const EdgeInsets.only(bottom: 1),
                child: Text(note!, style: look.noteStyle),
              ),
            ],
          );
    final head = ConstrainedBox(
      constraints: BoxConstraints(minHeight: look.touch ? 32 : 28),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        widthFactor: trailing == null ? null : 1,
        heightFactor: 1,
        child: onPressed == null
            ? Semantics(header: true, child: text)
            : HubTap(
                onTap: onPressed,
                radius: 6,
                header: true,
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: look.touch ? 48 : 28),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    widthFactor: 1,
                    heightFactor: 1,
                    child: text,
                  ),
                ),
              ),
      ),
    );
    // 右端のものは、見出しと1行に並ばなければ、下の行へ送る。
    return trailing == null
        ? head
        : SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              children: [head, trailing!],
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
      return HubTap(
        key: name == null ? null : Key('$name-$i'),
        onTap: onChanged == null ? null : () => onChanged!(value),
        radius: look.r1,
        oneOf: true,
        selected: on,
        // 押せる範囲は、選んだ側の地のまわりの余白まで含める。
        child: Padding(
          padding: const EdgeInsets.all(2),
          child: Ink(
            decoration: BoxDecoration(
              color: on ? look.raised : null,
              borderRadius: BorderRadius.circular(look.r1 - 2),
              boxShadow: on && !dark
                  ? [
                      BoxShadow(
                        color: HubLook.shade.withValues(alpha: .14),
                        blurRadius: 2,
                        offset: const Offset(0, 1),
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
                  // 入りきらないときは、切らずに小さくする（件数が途中で切れると、別の数に見えるため）。
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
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
        chosen: (node) =>
            node.context?.findAncestorWidgetOfExactType<HubTap>()?.selected ??
            false,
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
    this.focusNode,
    this.note,
    this.late = false,
    this.head = false,
    this.quiet = false,
    this.seen = false,
    required this.open,
    required this.onChanged,
    this.children = const [],
  });
  final String title;

  /// 節の見出しとして出すか（「記録」の月など。見出しの大きさにし、左右を本文の端にそろえる）。
  final bool head;

  /// 控えめに、灰色の小さめの文字で出すか（書いている文の下に添えるもの）。
  final bool quiet;

  /// 見出しの行（押すところ）の鍵と、そこに止まるためのフォーカス。
  final Key? tapKey;
  final FocusNode? focusNode;

  /// 右に小さく出す補足（「20日前・3件」など）。
  final String? note;

  /// 見終えたもの（補足の前に、済んだ印を付ける）。
  final bool seen;

  /// 手当てが要るもの（補足を朱で示す）。
  final bool late, open;
  final ValueChanged<bool> onChanged;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context),
        touch = look.touch,
        scale = MediaQuery.textScalerOf(context).scale(10) / 10;
    final text = PhraseText(
          title,
          style: head
              ? look.sectionStyle()
              : quiet
              ? look.bodyStyle.copyWith(color: look.sub)
              : look.rowStyle,
        ),
        style = look.numberStyle.copyWith(color: late ? look.shu : null),
        small = note == null
            ? null
            : !seen
            ? Text(note!, style: style)
            : Text.rich(
                TextSpan(
                  children: [
                    WidgetSpan(
                      alignment: PlaceholderAlignment.middle,
                      child: Padding(
                        padding: const EdgeInsets.only(right: 5),
                        child: HubIcon(
                          HubIcons.check,
                          size: 15,
                          color: look.acc,
                        ),
                      ),
                    ),
                    TextSpan(text: note),
                  ],
                ),
                style: style,
              );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        HubTap(
          key: tapKey,
          focusNode: focusNode,
          onTap: () => onChanged(!open),
          radius: look.r1,
          header: head,
          expanded: open,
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
                    child: HubIcon(HubIcons.forward, size: 16, color: look.sub),
                  ),
                  SizedBox(width: touch ? 16 : 14),
                  Expanded(
                    child: small == null
                        ? text
                        : LayoutBuilder(
                            // 幅が狭いときと文字を大きくしたときは、補足が見出しの場所を取らないよう、下に置く。
                            builder: (context, box) =>
                                box.maxWidth < 260 * scale
                                ? Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [text, small],
                                  )
                                : Row(
                                    children: [
                                      Expanded(child: text),
                                      const SizedBox(width: 12),
                                      small,
                                    ],
                                  ),
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (open) ...children,
      ],
    );
  }
}

/// 押すとほかのところを開く1行。右端に、件数などの小さな補足と、右向きの印を置く。
///
/// 続けて並べるときは、間に細い線を引く（[ruled]）。左右は、丸の付いた行と同じ幅だけはみ出させる。押せない間（[onPressed]が
/// null）は、文を薄くして、印を出さない。
class HubLine extends StatelessWidget {
  const HubLine(
    this.title, {
    super.key,
    required this.onPressed,
    this.note,
    this.below,
    this.ruled = false,
    this.semanticLabel,
    this.focusNode,
  });
  final String title;
  final VoidCallback? onPressed;
  final FocusNode? focusNode;

  /// 右に小さく出す補足（「3件」など。幅の半分に入らなければ、題の下に回す）と、題の下に添える1行。
  final String? note, below;

  /// 上に細い線を引くか。
  final bool ruled;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context), over = look.touch ? 14.0 : 10.0;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: ruled ? Border(top: BorderSide(color: look.line)) : null,
      ),
      child: HubTap(
        onTap: onPressed,
        focusNode: focusNode,
        radius: look.r1,
        label: semanticLabel,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: look.touch ? 50 : 40),
          child: Padding(
            padding: EdgeInsets.fromLTRB(over, 7, over, 7),
            child: LayoutBuilder(
              builder: (context, box) {
                final aside =
                    note != null &&
                    textWidth(context, note!, look.numberStyle) <=
                        box.maxWidth / 2;
                return Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          PhraseText(
                            title,
                            style: onPressed == null
                                ? look.rowStyle.copyWith(color: look.mute)
                                : look.rowStyle,
                          ),
                          if (note != null && !aside)
                            Text(note!, style: look.numberStyle),
                          if (below != null)
                            PhraseText(below!, style: look.noteStyle),
                        ],
                      ),
                    ),
                    if (aside) ...[
                      const SizedBox(width: 12),
                      Text(note!, style: look.numberStyle),
                    ],
                    if (onPressed != null) ...[
                      const SizedBox(width: 10),
                      HubIcon(HubIcons.forward, size: 15, color: look.sub),
                    ],
                  ],
                );
              },
            ),
          ),
        ),
      ),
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
    return Material(
      color: selected ? look.sel : look.card,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: selected ? look.acc : look.line2),
      ),
      clipBehavior: Clip.antiAlias,
      child: HubTap(
        onTap: onPressed,
        radius: look.r1,
        selected: selected,
        label: semanticLabel ?? label,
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

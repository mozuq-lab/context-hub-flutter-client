import 'package:flutter/material.dart';

import 'focus_block.dart';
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
          // 指で押す端末では、押せる高さを44より小さくしない。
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
          borderRadius: BorderRadius.circular(8),
          child: Ink(
            decoration: BoxDecoration(
              color: on ? (dark ? const Color(0xff343745) : look.card) : null,
              borderRadius: BorderRadius.circular(8),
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
              constraints: BoxConstraints(
                minHeight: look.smallButtonHeight - 4,
              ),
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
            child: Padding(
              padding: const EdgeInsets.all(2),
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
      ),
    );
  }
}

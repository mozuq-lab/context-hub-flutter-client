import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'look/buttons.dart';
import 'look/field_name.dart';
import 'look/icons.dart';
import 'look/look.dart';
import 'look/tap.dart';
import 'look/text_width.dart';
import 'notice_box.dart';
import 'parts.dart' show Utf16LengthLimit;
import 'write_frame.dart';

/// 「書く」の大きな欄。枠は付けず、書いたところまで下へ伸びる（入りきらない分は、面ごと送る）。
class WriteField extends StatelessWidget {
  const WriteField({
    super.key,
    required this.name,
    required this.label,
    required this.controller,
    required this.focusNode,
    required this.hint,
    this.own = true,
    this.small = false,
    this.readOnly = false,
    this.limit,
    this.onDone,
  });

  /// 書き込むところの鍵。
  final Key name;

  /// 書いた後に、読み上げで何の欄かを伝える名前。
  final String label;
  final TextEditingController controller;
  final FocusNode focusNode;

  /// 何も書いていないときの案内。
  final String hint;

  /// 自分の言葉として、明朝で書くか。
  final bool own;

  /// ひと回り小さい文字にするか（はじめから長い文が入っているとき）。
  final bool small;
  final bool readOnly;

  /// 書ける長さ（UTF-16の単位）。渡さなければ、ここでは止めない。
  final int? limit;

  /// 改行を入れずに、1つの文だけを書く欄にするときの、確定（Return）を押したときの操作。
  final VoidCallback? onDone;

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context),
        size = small ? look.large : look.title,
        style = own
            ? look.ownStyle(size).copyWith(height: 1.9)
            : look.rowStyle.copyWith(fontSize: size, height: 1.8),
        one = onDone != null;
    return FieldName(
      label,
      controller: controller,
      child: TextField(
        key: name,
        controller: controller,
        focusNode: focusNode,
        readOnly: readOnly,
        minLines: one
            ? 2
            : WriteFrame.isWhole(context)
            ? 3
            : 5,
        maxLines: null,
        keyboardType: one ? TextInputType.text : TextInputType.multiline,
        textInputAction: one ? TextInputAction.done : null,
        onSubmitted: one ? (_) => onDone!() : null,
        style: style,
        inputFormatters: [
          if (one) FilteringTextInputFormatter.singleLineFormatter,
          if (limit case final max?) Utf16LengthLimit(max),
        ],
        decoration: InputDecoration(
          isCollapsed: true,
          filled: false,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          hintText: hint,
          hintMaxLines: 3,
          hintStyle: style.copyWith(color: look.mute),
        ),
      ),
    );
  }
}

/// 書く欄の終わりへ移る（もう書いているところなら、そのまま）。
void writeOn(TextEditingController text, FocusNode focus) {
  if (!focus.hasFocus) {
    text.selection = TextSelection.collapsed(offset: text.text.length);
  }
  focus.requestFocus();
}

/// 下の帯の「ほか」。[open]は、開いているか。
WriteTool moreTool(
  BuildContext context, {
  required bool open,
  required VoidCallback? onPressed,
}) => (
  width: math.max(
    HubLook.of(context).touch ? 48 : 0,
    textWidth(context, 'ほか', HubLook.of(context).bodyStyle),
  ),
  build: (_) => HubLink(
    'ほか',
    key: const Key('write-more'),
    expanded: open,
    onPressed: onPressed,
  ),
);

/// 書いた長さが上限（[max]）に近づいたときだけ出す文字数。上限を超えていたら、[over]も添えて朱で出す。
class WriteCount extends StatelessWidget {
  const WriteCount(this.controller, {super.key, required this.max, this.over});
  final TextEditingController controller;
  final int max;
  final String? over;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final length = controller.text.length, look = HubLook.of(context);
      if (length <= max * 7 ~/ 8) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text(
          '$length / $max文字${length > max && over != null ? '。$over' : ''}',
          style: look.noteStyle.copyWith(color: length > max ? look.shu : null),
        ),
      );
    },
  );
}

/// 書く面の中の、短い知らせ。[action]は、続けて置く押せる文字。
///
/// ふつうは、灰色の小さな文で添える。[boxed]なら、見落とさないよう淡い地に置く（操作の結果など）。[late]は、直してほしいことや、
/// 手当ての要ること。
class WriteNote extends StatelessWidget {
  const WriteNote(this.text, {super.key, this.action, this.top = 0})
    : boxed = false,
      late = false;
  const WriteNote.boxed(
    this.text, {
    super.key,
    this.late = false,
    this.action,
    this.top = 12,
  }) : boxed = true;
  final String text;
  final bool boxed, late;
  final ({Key key, String label, VoidCallback? onPressed})? action;

  /// 上に空けるところ。
  final double top;

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context);
    if (boxed) {
      return Padding(
        padding: EdgeInsets.only(top: top),
        child: NoticeBox(text, error: late, live: true, action: action),
      );
    }
    final words = Text(text, style: look.noteStyle);
    return Padding(
      padding: EdgeInsets.only(top: top),
      child: switch (action) {
        final action? => Wrap(
          spacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            words,
            HubLink(
              action.label,
              key: action.key,
              size: look.small,
              onPressed: action.onPressed,
            ),
          ],
        ),
        _ => words,
      },
    );
  }
}

/// 書く欄が[as]のままの間だけ出す知らせ（前の内容を戻したことなど。書き始めたら引っ込める）。
class UntilWritten extends StatelessWidget {
  const UntilWritten(
    this.controller, {
    super.key,
    required this.as,
    required this.child,
  });
  final TextEditingController controller;
  final String? as;
  final Widget child;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) =>
        controller.text == as ? child : const SizedBox.shrink(),
  );
}

/// 前に書いた文や、何について書くのかを、左に線を引いて見せる。
class WriteQuote extends StatelessWidget {
  const WriteQuote({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      border: BorderDirectional(
        start: BorderSide(color: HubLook.of(context).thread, width: 2),
      ),
    ),
    padding: const EdgeInsetsDirectional.only(start: 14),
    child: child,
  );
}

/// 「ほか」で選んだものを、閉じている間も見せる札。押すと外せる。
class WriteTag extends StatelessWidget {
  const WriteTag(this.label, {super.key, required this.onRemove});
  final String label;

  /// 外す。nullなら、外せない。
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context), high = look.touch ? 48.0 : 30.0;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: look.hover,
        borderRadius: BorderRadius.circular(look.r1),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  11,
                  4,
                  onRemove == null ? 11 : 0,
                  4,
                ),
                child: Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: look.bodyStyle.copyWith(height: 1.4),
                ),
              ),
            ),
            if (onRemove case final remove?)
              HubTap(
                onTap: remove,
                radius: look.r1,
                label: '「$label」を外す',
                child: SizedBox(
                  width: look.touch ? 44 : 28,
                  height: high,
                  child: Center(
                    child: HubIcon(HubIcons.close, size: 14, color: look.sub),
                  ),
                ),
              )
            else
              SizedBox(height: high),
          ],
        ),
      ),
    );
  }
}

/// [WriteTag]を、欄の下に並べる。
class WriteTags extends StatelessWidget {
  const WriteTags(this.tags, {super.key, this.top = 10});
  final List<Widget> tags;

  /// 上に空けるところ。
  final double top;

  @override
  Widget build(BuildContext context) => tags.isEmpty
      ? const SizedBox.shrink()
      : Padding(
          padding: EdgeInsets.only(top: top),
          child: Wrap(spacing: 8, runSpacing: 8, children: tags),
        );
}

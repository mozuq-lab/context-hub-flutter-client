import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'look.dart';
import 'text_width.dart';

/// 文[child]の右に、操作や短い様子[ends]を置く行。
///
/// 文字が大きいか欄が狭くて、文の1行に[_fewest]文字の幅が残らないときは、文の下に置く（1行に数文字ずつ折り返して、行が縦に
/// 長くならないように）。
class EndsRow extends StatelessWidget {
  const EndsRow({
    super.key,
    required this.ends,
    required this.labels,
    required this.child,
    this.lead,
    this.leadWidth = 0,
  });
  final List<Widget> ends;

  /// [ends]に出している文字（幅を測るのに使う）。
  final List<String> labels;
  final Widget child;

  /// 文の前に置くもの（番号・項目の名前）と、その幅（文との間も含める）。文と一緒に動かして、1行目の高さをそろえる。
  final Widget? lead;
  final double leadWidth;

  static const _fewest = 8, _gap = 14.0;

  Widget _led(Widget words) => lead == null
      ? words
      : Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: leadWidth, child: lead),
            Expanded(child: words),
          ],
        );

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context);
    return LayoutBuilder(
      builder: (context, box) {
        final small = look.bodyStyle.copyWith(fontSize: look.small),
            widest = labels.fold(
              look.touch ? 48.0 : 0.0,
              (w, label) => math.max(w, textWidth(context, label, small)),
            ),
            least = textWidth(context, '文' * _fewest, look.bodyStyle);
        return ends.isNotEmpty &&
                box.maxWidth - leadWidth - _gap - widest < least
            ? _led(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    child,
                    Wrap(
                      spacing: _gap,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: ends,
                    ),
                  ],
                ),
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    // 押すもの（HubLink）は、文字より高い範囲のまん中に文字を置く。文の側も同じ高さにして、短い文でも文字の高さをそろえる。
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: ends.every((end) => end is Text)
                            ? 0
                            : look.touch
                            ? 48
                            : 28,
                      ),
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        heightFactor: 1,
                        child: _led(child),
                      ),
                    ),
                  ),
                  if (ends.isNotEmpty) ...[
                    const SizedBox(width: _gap),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: ends,
                    ),
                  ],
                ],
              );
      },
    );
  }
}

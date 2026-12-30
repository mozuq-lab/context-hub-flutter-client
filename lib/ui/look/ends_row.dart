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
  });
  final List<Widget> ends;

  /// [ends]に出している文字（幅を測るのに使う）。
  final List<String> labels;
  final Widget child;

  static const _fewest = 8, _gap = 14.0;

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
        return ends.isNotEmpty && box.maxWidth - _gap - widest < least
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  child,
                  Wrap(
                    spacing: _gap,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: ends,
                  ),
                ],
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: child),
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

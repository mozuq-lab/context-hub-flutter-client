import 'package:flutter/widgets.dart';

/// [text]を1行で書いたときの幅（端末の文字の大きさを当てる）。
double textWidth(BuildContext context, String text, TextStyle? style) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}

/// [span]が、幅[width]の中で[lines]行までに収まるか（端末の文字の大きさを当てる）。
bool textFits(
  BuildContext context,
  InlineSpan span,
  double width, {
  required int lines,
}) {
  final painter = TextPainter(
    text: TextSpan(style: DefaultTextStyle.of(context).style, children: [span]),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: lines,
  )..layout(maxWidth: width);
  final fits = !painter.didExceedMaxLines;
  painter.dispose();
  return fits;
}

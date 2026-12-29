import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'icons.dart';
import 'look.dart';

/// 丸の印（やること）の状態。
enum RingState {
  /// 自分のやること（実線の丸）。
  own,

  /// AIがメモから拾った候補（点線の丸）。
  candidate,

  /// 取りかかり中（半分塗り）。
  doing,

  /// 連絡待ち・順番待ち・任せたもの（中に二本線）。
  waiting,

  /// 期日が過ぎたもの（朱の線）。
  late,

  /// 完了を送った直後（塗らずに✓だけ。反映されるまで）。
  sent,

  /// 完了したもの（塗り）。
  done,

  /// いつかやる・休ませているもの（薄い線）。
  resting,
}

/// ひし形の印（決めること）の状態。
enum DiamondState { own, candidate, late, done }

final _half = svgPath('M10 4.4a5.6 5.6 0 0 0 0 11.2z');
final _bars = svgPath('M8 7.2v5.6M12 7.2v5.6');
final _ringCheck = svgPath('M6.4 10.3l2.5 2.5 4.8-5');
final _diamond = svgPath('M10 1.2L18.8 10 10 18.8 1.2 10z');
final _diamondCheck = svgPath('M6.8 10.2l2.3 2.3 4.2-4.6');
final _bang = svgPath('M10 6.2v4.6M10 13.6v.1');
final _squareCheck = svgPath('M6.2 10.3l2.6 2.6 5-5.4');

Paint _line(Color color, double width) => Paint()
  ..color = color
  ..style = PaintingStyle.stroke
  ..strokeWidth = width
  ..strokeCap = StrokeCap.round
  ..strokeJoin = StrokeJoin.round;

/// 丸の印だけを描く。押せる丸は[RingButton]。
class RingMark extends StatelessWidget {
  const RingMark(this.state, {super.key, this.size, this.hovered = false});
  final RingState state;
  final double? size;

  /// 重ねている間は、押すと完了になることを✓で示す。
  final bool hovered;

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context);
    return SizedBox.square(
      dimension: size ?? look.ringSize,
      child: CustomPaint(painter: _RingPainter(state, look, hovered)),
    );
  }
}

class _RingPainter extends CustomPainter {
  const _RingPainter(this.state, this.look, this.hovered);
  final RingState state;
  final HubLook look;
  final bool hovered;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 20);
    const center = Offset(10, 10), radius = 8.0;
    final filled = state == RingState.done;
    final color = hovered && !filled
        ? look.acc
        : switch (state) {
            RingState.doing || RingState.sent => look.acc,
            RingState.late => look.shu,
            RingState.done => look.btn,
            RingState.resting => look.line2,
            _ => look.ring,
          };
    if (filled) canvas.drawCircle(center, radius, Paint()..color = color);
    final stroke = _line(color, state == RingState.resting ? 2 : 1.6);
    if (state == RingState.candidate && !hovered) {
      // 点線は、円周を8つの短い線に分ける（3.3の線と2.984の空き）。
      stroke.strokeCap = StrokeCap.butt;
      final rect = Rect.fromCircle(center: center, radius: radius);
      for (var i = 0; i < 8; i++) {
        canvas.drawArc(rect, i * math.pi / 4, 3.3 / radius, false, stroke);
      }
    } else {
      canvas.drawCircle(center, radius, stroke);
    }
    if (state == RingState.doing) {
      canvas.drawPath(_half, Paint()..color = look.acc);
    }
    if (state == RingState.waiting && !hovered) {
      canvas.drawPath(_bars, _line(look.ring, 1.8));
    }
    final check =
        filled ||
        state == RingState.sent ||
        hovered &&
            const [
              RingState.own,
              RingState.late,
              RingState.waiting,
              RingState.resting,
            ].contains(state);
    if (check) {
      canvas.drawPath(_ringCheck, _line(filled ? look.onBtn : look.acc, 2));
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.state != state || old.hovered != hovered || old.look != look;
}

/// 押せる丸の印。Macでは36×36、Androidでは48×48の範囲を押せる。
class RingButton extends StatefulWidget {
  const RingButton({
    super.key,
    required this.state,
    required this.label,
    required this.onPressed,
    this.focusNode,
  });
  final RingState state;

  /// 押すと何が起きるか（読み上げと、重ねたときの案内に使う）。
  final String label;
  final VoidCallback? onPressed;
  final FocusNode? focusNode;

  @override
  State<RingButton> createState() => _RingButtonState();
}

class _RingButtonState extends State<RingButton> {
  bool hovered = false;

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context), box = look.ringBox;
    return Tooltip(
      message: widget.label,
      excludeFromSemantics: true,
      child: Semantics(
        button: true,
        enabled: widget.onPressed != null,
        label: widget.label,
        excludeSemantics: true,
        onTap: widget.onPressed,
        child: InkResponse(
          onTap: widget.onPressed,
          focusNode: widget.focusNode,
          onHover: (value) => setState(() => hovered = value),
          radius: box.shortestSide / 2,
          containedInkWell: false,
          highlightShape: BoxShape.circle,
          hoverColor: Colors.transparent,
          child: SizedBox.fromSize(
            size: box,
            child: Center(
              child: RingMark(
                widget.state,
                hovered: hovered && widget.onPressed != null,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// ひし形の印（決めること）。押せない印で、行を押すと中身が開く。
class DiamondMark extends StatelessWidget {
  const DiamondMark(this.state, {super.key, this.size});
  final DiamondState state;
  final double? size;

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context);
    return SizedBox.square(
      dimension: size ?? look.ringSize,
      child: CustomPaint(painter: _DiamondPainter(state, look)),
    );
  }
}

class _DiamondPainter extends CustomPainter {
  const _DiamondPainter(this.state, this.look);
  final DiamondState state;
  final HubLook look;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 20);
    final done = state == DiamondState.done;
    final color = switch (state) {
      DiamondState.late => look.shu,
      DiamondState.done => look.btn,
      _ => look.ring,
    };
    if (done) canvas.drawPath(_diamond, Paint()..color = color);
    final stroke = _line(color, 1.6);
    if (state == DiamondState.candidate) {
      stroke.strokeCap = StrokeCap.butt;
      // 角が線の途中に来るよう、最初の線の半分から始める（1辺12.445を 5.2・2・3.245・2 に分ける）。
      const dashes = [5.2, 2.0, 3.245, 2.0];
      for (final metric in _diamond.computeMetrics()) {
        var at = -2.6, i = 0;
        while (at < metric.length) {
          final end = at + dashes[i % 4];
          if (i.isEven) {
            canvas.drawPath(
              metric.extractPath(math.max(0, at), math.min(end, metric.length)),
              stroke,
            );
          }
          at = end;
          i++;
        }
      }
    } else {
      canvas.drawPath(_diamond, stroke);
    }
    if (state == DiamondState.late) {
      canvas.drawPath(_bang, _line(look.shu, 2));
    }
    if (done) canvas.drawPath(_diamondCheck, _line(look.onBtn, 2));
  }

  @override
  bool shouldRepaint(_DiamondPainter old) =>
      old.state != state || old.look != look;
}

/// 四角の印（まとめて選ぶもの）。
class SquareMark extends StatelessWidget {
  const SquareMark(this.selected, {super.key, this.size});
  final bool selected;
  final double? size;

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context);
    return SizedBox.square(
      dimension: size ?? look.ringSize,
      child: CustomPaint(painter: _SquarePainter(selected, look)),
    );
  }
}

class _SquarePainter extends CustomPainter {
  const _SquarePainter(this.selected, this.look);
  final bool selected;
  final HubLook look;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 20);
    final box = RRect.fromRectAndRadius(
      const Rect.fromLTWH(2, 2, 16, 16),
      const Radius.circular(4.5),
    );
    if (selected) canvas.drawRRect(box, Paint()..color = look.btn);
    canvas.drawRRect(box, _line(selected ? look.btn : look.ring, 1.6));
    if (selected) canvas.drawPath(_squareCheck, _line(look.onBtn, 2));
  }

  @override
  bool shouldRepaint(_SquarePainter old) =>
      old.selected != selected || old.look != look;
}

/// 反映待ちの小さな矢印。行の右端に置く。
class PendingMark extends StatelessWidget {
  const PendingMark({super.key, this.label = '反映待ち'});
  final String label;

  @override
  Widget build(BuildContext context) => HubIcon(
    HubIcons.up,
    size: 14,
    stroke: 2,
    color: HubLook.of(context).sub,
    label: label,
  );
}

/// もとのメモとのつながり。[head]（やることの文など）の印から、[sources]のメモへ線を引く。
///
/// 線は、もとのメモが分かっているときだけ引く。AIが読んだ元の文が分からないものには使わない。
class SourceThread extends StatelessWidget {
  const SourceThread({
    super.key,
    required this.mark,
    required this.head,
    required this.sources,
    this.markHeight = 26,
  });

  final Widget mark, head;
  final List<Widget> sources;

  /// 印を縦の中央に置く高さ（[head]の1行目の高さ）。
  final double markHeight;

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context), arm = look.touch ? 17.5 : 14.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CustomPaint(
          painter: _StemPainter(
            look.thread,
            from: markHeight / 2 + 13,
            draw: sources.isNotEmpty,
          ),
          child: Padding(
            padding: EdgeInsets.only(bottom: sources.isEmpty ? 0 : 14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 20,
                  height: markHeight,
                  child: Center(child: mark),
                ),
                const SizedBox(width: 12),
                Expanded(child: head),
              ],
            ),
          ),
        ),
        for (final (i, source) in sources.indexed)
          CustomPaint(
            painter: _ArmPainter(
              look.thread,
              arm: arm,
              last: i == sources.length - 1,
            ),
            child: Padding(
              padding: EdgeInsets.only(
                left: 32,
                bottom: i == sources.length - 1 ? 0 : (look.touch ? 12 : 10),
              ),
              child: source,
            ),
          ),
      ],
    );
  }
}

/// 印の下から次のメモまでの縦の線。
class _StemPainter extends CustomPainter {
  const _StemPainter(this.color, {required this.from, required this.draw});
  final Color color;
  final double from;
  final bool draw;

  @override
  void paint(Canvas canvas, Size size) {
    if (!draw || size.height <= from) return;
    canvas.drawLine(
      Offset(10, from),
      Offset(10, size.height),
      _line(color, 1.5)..strokeCap = StrokeCap.butt,
    );
  }

  @override
  bool shouldRepaint(_StemPainter old) =>
      old.color != color || old.from != from || old.draw != draw;
}

/// 縦の線から、メモの1行目へ折れる線。最後のメモでなければ、縦の線も下まで続ける。
class _ArmPainter extends CustomPainter {
  const _ArmPainter(this.color, {required this.arm, required this.last});
  final Color color;
  final double arm;
  final bool last;

  @override
  void paint(Canvas canvas, Size size) {
    const bend = 11.0;
    final paint = _line(color, 1.5)..strokeCap = StrokeCap.butt;
    canvas.drawPath(
      Path()
        ..moveTo(10, 0)
        ..lineTo(10, arm - bend)
        ..arcToPoint(
          Offset(10 + bend, arm),
          radius: const Radius.circular(bend),
          clockwise: false,
        )
        ..lineTo(24.5, arm),
      paint,
    );
    if (!last) {
      canvas.drawLine(const Offset(10, 0), Offset(10, size.height), paint);
    }
  }

  @override
  bool shouldRepaint(_ArmPainter old) =>
      old.color != color || old.arm != arm || old.last != last;
}

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'focus_block.dart';
import 'icons.dart';
import 'look.dart';
import 'tap.dart';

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

  /// 次の回を待つ定例・見直す日まで休ませているもの（細い線）。
  resting,
}

/// ひし形の印（決めること）の状態。
enum DiamondState {
  /// 自分で足した問い（実線）。
  own,

  /// AIがメモから拾った問い（点線）。
  candidate,

  /// 期日が過ぎたもの（朱の線と「！」）。
  late,

  /// 解決を送った直後（塗らずに✓だけ。反映されるまで）。
  sent,
}

final _half = svgPath('M10 4.4a5.6 5.6 0 0 0 0 11.2z');
final _bars = svgPath('M8 7.2v5.6M12 7.2v5.6');
final _ringCheck = svgPath('M6.4 10.3l2.5 2.5 4.8-5');
final _diamond = svgPath('M10 1.2L18.8 10 10 18.8 1.2 10z');
final _diamondCheck = svgPath('M6.8 10.2l2.3 2.3 4.2-4.6');
final _bang = svgPath('M10 6.2v4.6M10 13.6v.1');

Paint _line(Color color, double width) => Paint()
  ..color = color
  ..style = PaintingStyle.stroke
  ..strokeWidth = width
  ..strokeCap = StrokeCap.round
  ..strokeJoin = StrokeJoin.round;

/// 丸の印だけを描く。押せる丸は[RingButton]。
class RingMark extends StatelessWidget {
  const RingMark(this.state, {super.key, this.hovered = false});
  final RingState state;

  /// 重ねている間は、押すと完了になることを✓で示す。
  final bool hovered;

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context);
    return SizedBox.square(
      dimension: look.ringSize,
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
    final color = hovered
        ? look.acc
        : switch (state) {
            RingState.doing || RingState.sent => look.acc,
            RingState.late => look.shu,
            _ => look.ring,
          };
    // 休ませているものは、色を薄くすると見えなくなるので、線を細くするだけにする。
    final stroke = _line(color, state == RingState.resting ? 1.1 : 1.6);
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
    if (state == RingState.sent ||
        hovered &&
            const [
              RingState.own,
              RingState.late,
              RingState.waiting,
              RingState.resting,
            ].contains(state)) {
      canvas.drawPath(_ringCheck, _line(look.acc, 2));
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
  });
  final RingState state;

  /// 押すと何が起きるか（読み上げと、重ねたときの案内に使う）。
  final String label;
  final VoidCallback? onPressed;

  @override
  State<RingButton> createState() => _RingButtonState();
}

class _RingButtonState extends State<RingButton> {
  bool hovered = false, focused = false;

  /// 押し続けたキーの繰り返しでは押さない（続けて別の行まで片付けないように）。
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

  void _press() {
    // 片付けると押せなくなるので、同じ行の文へ移してから行う。
    if (focused) RowLine.of(context)?.requestFocus();
    widget.onPressed!();
  }

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context), box = look.ringBox;
    return Tooltip(
      message: widget.label,
      excludeFromSemantics: true,
      child: Semantics(
        container: true,
        button: true,
        enabled: widget.onPressed != null,
        label: widget.label,
        child: Shortcuts(
          shortcuts: _once,
          child: InkResponse(
            onTap: widget.onPressed == null ? null : _press,
            onHover: (value) => setState(() => hovered = value),
            onFocusChange: (value) => setState(() => focused = value),
            radius: box.shortestSide / 2,
            containedInkWell: false,
            highlightShape: BoxShape.circle,
            hoverColor: Colors.transparent,
            child: Container(
              width: box.width,
              height: box.height,
              alignment: Alignment.center,
              foregroundDecoration: focused && keyboardMoves
                  ? BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: look.acc, width: 2),
                    )
                  : null,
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
  const DiamondMark(this.state, {super.key});
  final DiamondState state;

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context);
    return SizedBox.square(
      dimension: look.ringSize,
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
    final stroke = _line(switch (state) {
      DiamondState.late => look.shu,
      DiamondState.sent => look.acc,
      _ => look.ring,
    }, 1.6);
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
    if (state == DiamondState.sent) {
      canvas.drawPath(_diamondCheck, _line(look.acc, 2));
    }
  }

  @override
  bool shouldRepaint(_DiamondPainter old) =>
      old.state != state || old.look != look;
}

/// 四角の印（まとめて選ぶもの）。
class SquareMark extends StatelessWidget {
  const SquareMark(this.on, {super.key});

  /// 選んでいるか。
  final bool on;

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context);
    return SizedBox.square(
      dimension: look.ringSize,
      child: CustomPaint(painter: _SquarePainter(on, look)),
    );
  }
}

class _SquarePainter extends CustomPainter {
  const _SquarePainter(this.on, this.look);
  final bool on;
  final HubLook look;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 20);
    final box = RRect.fromRectAndRadius(
      const Rect.fromLTWH(2, 2, 16, 16),
      const Radius.circular(4.5),
    );
    if (!on) {
      canvas.drawRRect(box, _line(look.ring, 1.6));
      return;
    }
    canvas
      ..drawRRect(box, Paint()..color = look.btn)
      ..drawPath(
        Path()
          ..moveTo(6.2, 10.3)
          ..relativeLineTo(2.6, 2.6)
          ..relativeLineTo(5, -5.4),
        _line(look.onBtn, 1.9),
      );
  }

  @override
  bool shouldRepaint(_SquarePainter old) => old.on != on || old.look != look;
}

/// AIがまとめた文の印（藍の点）。
class AiMark extends StatelessWidget {
  const AiMark({super.key});

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context);
    return SizedBox.square(
      dimension: look.ringSize,
      child: Center(
        child: SizedBox.square(
          dimension: look.ringSize * .4,
          child: DecoratedBox(
            decoration: BoxDecoration(color: look.acc, shape: BoxShape.circle),
          ),
        ),
      ),
    );
  }
}

/// 失敗や遅れのように、手当てが要ることを示す印（朱の丸に「!」）。言葉と一緒に置き、印だけでは読み上げない。
class AlertMark extends StatelessWidget {
  const AlertMark({super.key});

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context);
    return ExcludeSemantics(
      child: Container(
        width: 16,
        height: 16,
        alignment: Alignment.center,
        decoration: BoxDecoration(shape: BoxShape.circle, color: look.shu),
        child: Text(
          '!',
          textScaler: TextScaler.noScaling,
          style: TextStyle(
            fontFamily: hubGothic,
            fontSize: 11,
            height: 1,
            fontWeight: FontWeight.w600,
            color: look.bg,
          ),
        ),
      ),
    );
  }
}

/// 反映待ちの小さな矢印。行の右端に置く（読み上げは、行の名前に入れる）。
class PendingMark extends StatelessWidget {
  const PendingMark({super.key});

  @override
  Widget build(BuildContext context) =>
      HubIcon(HubIcons.up, size: 14, stroke: 2, color: HubLook.of(context).sub);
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

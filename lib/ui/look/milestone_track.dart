import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'look.dart';
import 'tap.dart';
import 'text_width.dart';

/// 線の上に置く節目。[days]は今日からの日数、[next]は次に越える節目か、[spoken]は読み上げる文。
typedef TrackPoint = ({
  Key key,
  String title,
  String when,
  int days,
  bool next,
  String spoken,
});

/// 節目を、今日からの日数の位置に置いた線。左の端が今日、右の端が最後の節目。
///
/// 名前が重なるとき、日付の順に並んでいないとき、今日より先の節目がないときは、代わりに[list]（1行に1つずつ並べたもの）を出す。
class MilestoneTrack extends StatelessWidget {
  const MilestoneTrack({
    super.key,
    required this.points,
    required this.onTap,
    required this.list,
  });

  final List<TrackPoint> points;

  /// 節目を押したときの操作（どの節目でも同じ）。nullなら押せない。
  final VoidCallback? onTap;
  final Widget list;

  static const _dot = 10.0, _gap = 14.0, _today = '今日';

  /// 節目ごとの、丸の中心と、名前を書く場所。線に並べられなければnull。
  List<({double at, double left, double width})>? _places(
    BuildContext context,
    HubLook look,
    double room,
  ) {
    final last = points.last.days;
    if (last <= 0) return null;
    // 「今日」の文字は、指で使う端末では線の上に、ほかでは線の下に置く。
    var from = look.touch
        ? 0.0
        : textWidth(context, _today, _todayStyle(look)) + _gap;
    var day = 0;
    final places = <({double at, double left, double width})>[];
    for (final (i, p) in points.indexed) {
      if (p.days < day) return null;
      day = p.days;
      final width =
              math.max(
                textWidth(context, p.title, _titleStyle(look, p)),
                textWidth(context, p.when, look.noteStyle),
              ) +
              1,
          end = i == points.length - 1,
          // 今日の印と重ならないところから始める。
          at = end
              ? room - _dot / 2
              : math.max(room * .04, room * p.days / last),
          // 名前は丸の真下に置き、線の端や隣の名前に当たる分だけずらす。
          left = end
              ? room - width
              : math.max(from, at - width / 2);
      if (left < from || left > at - _dot / 2 || left + width > room) {
        return null;
      }
      from = left + width + _gap;
      places.add((at: at, left: left, width: width));
    }
    return places;
  }

  static TextStyle _todayStyle(HubLook look) =>
      look.noteStyle.copyWith(color: look.acc);

  static TextStyle _titleStyle(HubLook look, TrackPoint p) =>
      look.noteStyle.copyWith(
        color: look.ink,
        fontWeight: p.next ? FontWeight.w600 : FontWeight.w400,
      );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final look = HubLook.of(context),
          places = _places(context, look, box.maxWidth);
      if (places == null) return list;
      final line = MediaQuery.textScalerOf(context).scale(look.small) * 1.5,
          // 線の高さと、名前を書き始める高さ。
          y = look.touch
              ? line + 8
              : 10.0,
          below = y + 12,
          height = below + line * 2 + 4;
      return SizedBox(
        height: height,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              child: CustomPaint(painter: _TrackPainter(look, y)),
            ),
            Positioned(
              left: 0,
              top: look.touch ? 0 : below,
              child: Text(_today, style: _todayStyle(look)),
            ),
            for (final (i, p) in points.indexed)
              Positioned(
                left: places[i].left - _pad,
                width: places[i].width + _pad * 2,
                top: 0,
                bottom: 0,
                child: HubTap(
                  key: p.key,
                  onTap: onTap,
                  label: p.spoken,
                  radius: 6,
                  child: Stack(
                    children: [
                      Positioned(
                        left: places[i].at - _dot / 2 - places[i].left + _pad,
                        top: y - _dot / 2,
                        child: MilestoneDot(next: p.next),
                      ),
                      Positioned(
                        left: _pad,
                        right: _pad,
                        top: below,
                        child: Column(
                          crossAxisAlignment: i == points.length - 1
                              ? CrossAxisAlignment.end
                              : CrossAxisAlignment.center,
                          children: [
                            Text(
                              p.title,
                              maxLines: 1,
                              softWrap: false,
                              style: _titleStyle(look, p),
                            ),
                            Text(
                              p.when,
                              maxLines: 1,
                              softWrap: false,
                              style: look.noteStyle,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );

  static const _pad = 4.0;
}

/// 節目の丸。次に越える節目は藍で塗る。
class MilestoneDot extends StatelessWidget {
  const MilestoneDot({super.key, required this.next});
  final bool next;

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context);
    return Container(
      width: MilestoneTrack._dot,
      height: MilestoneTrack._dot,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: next ? look.acc : look.bg,
        border: Border.all(color: next ? look.acc : look.ring, width: 1.6),
      ),
    );
  }
}

class _TrackPainter extends CustomPainter {
  const _TrackPainter(this.look, this.y);
  final HubLook look;
  final double y;

  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()
      ..color = look.line2
      ..strokeWidth = 2;
    canvas
      ..drawLine(Offset(0, y), Offset(size.width, y), line)
      ..drawLine(Offset(1, y - 7), Offset(1, y + 7), line..color = look.acc);
  }

  @override
  bool shouldRepaint(_TrackPainter old) => old.look != look || old.y != y;
}

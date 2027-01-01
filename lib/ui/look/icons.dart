import 'package:flutter/material.dart';
import 'package:path_parsing/path_parsing.dart';

/// 線で描く印。20×20の枠に、太さ1.6の線で描く。
enum HubIcons {
  pen(
    'M4 16l.8-3.4L13.4 4a1.6 1.6 0 0 1 2.3 0l.3.3a1.6 1.6 0 0 1 0 2.3L7.4 15.2 4 16z',
  ),
  refresh('M16.5 8A6.8 6.8 0 1 0 16 13M16.5 3.5V8H12'),
  find('M13.8 8.8a5 5 0 1 1-10 0 5 5 0 1 1 10 0zM12.6 12.6l4 4'),
  close('M5.4 5.4l9.2 9.2M14.6 5.4l-9.2 9.2'),
  plus('M10 4.6v10.8M4.6 10h10.8'),
  back('M12 4.6L6.6 10l5.4 5.4'),
  forward('M8 4.6l5.4 5.4L8 15.4'),
  calendar('M3.6 5h12.8v11.4H3.6zM3.6 8.6h12.8M7 3.2v3M13 3.2v3'),
  look(
    'M5 3.6v6.6M5 13.6v2.8M10 3.6v1.6M10 8.6v7.8M15 3.6v7.2M15 14.2v2.2'
    'M3 13.6h4M8 5.2h4M13 10.8h4',
  ),
  check('M17 10a7 7 0 1 1-14 0 7 7 0 1 1 14 0zM6.8 10.2l2.3 2.3 4.2-4.6'),
  more('M4.8 10h.01M10 10h.01M15.2 10h.01', stroke: 2.6),
  up('M10 16V4.6M5.4 9L10 4.4 14.6 9'),
  sun(
    'M13.4 10a3.4 3.4 0 1 1-6.8 0 3.4 3.4 0 1 1 6.8 0z'
    'M10 2.6v1.8M10 15.6v1.8M2.6 10h1.8M15.6 10h1.8M4.8 4.8l1.2 1.2'
    'M14 14l1.2 1.2M15.2 4.8L14 6M6 14l-1.2 1.2',
  ),
  review('M10 2.4L17.6 10 10 17.6 2.4 10zM7.2 10.1l2.1 2.1 3.6-4'),
  next(
    'M7.4 5.6a2.2 2.2 0 1 1-4.4 0 2.2 2.2 0 1 1 4.4 0z'
    'M7.4 14.2a2.2 2.2 0 1 1-4.4 0 2.2 2.2 0 1 1 4.4 0z'
    'M10.6 5.6h6M10.6 14.2h6',
  ),
  record('M4.4 3.4h8.2l3 3v10.2H4.4zM7.2 8.4h5.6M7.2 11.6h5.6'),
  project('M3.4 5.6h4.4l1.6 1.8h7.2v8.4H3.4z'),
  copy('M7 7.2V3.8h9.2V13h-3.4M3.8 7.2H13v9H3.8z'),
  pin('M7.2 3.4h5.6l-.7 5.2 2.5 2.7H5.4l2.5-2.7zM10 11.3v5.3'),
  help(
    'M17 10a7 7 0 1 1-14 0 7 7 0 1 1 14 0z'
    'M8 8a2.1 2.1 0 0 1 4.1.7c0 1.4-2.1 2.1-2.1 2.1M10 13.5h.01',
  ),
  link(
    'M8.4 10.8a3.5 3.5 0 0 0 5.2.4l2-2a3.5 3.5 0 0 0-4.9-4.9l-1.2 1.1'
    'M11.6 9.2a3.5 3.5 0 0 0-5.2-.4l-2 2a3.5 3.5 0 0 0 4.9 4.9l1.2-1.1',
  ),
  clip(
    'M15.9 9.3l-6.2 6.2a3.6 3.6 0 0 1-5.1-5.1l6.6-6.6a2.4 2.4 0 0 1 3.4 3.4'
    'l-6.6 6.6a1.2 1.2 0 0 1-1.7-1.7l6-6',
  );

  const HubIcons(this.data, {this.stroke = 1.6});
  final String data;
  final double stroke;

  static final _paths = <HubIcons, Path>{};
  Path get path => _paths[this] ??= svgPath(data);
}

/// SVGのパスの文字列を[Path]にする。
Path svgPath(String data) {
  final path = Path();
  writeSvgPathDataToPath(data, _PathSink(path));
  return path;
}

class _PathSink extends PathProxy {
  _PathSink(this.path);
  final Path path;

  @override
  void close() => path.close();

  @override
  void cubicTo(
    double x1,
    double y1,
    double x2,
    double y2,
    double x3,
    double y3,
  ) => path.cubicTo(x1, y1, x2, y2, x3, y3);

  @override
  void lineTo(double x, double y) => path.lineTo(x, y);

  @override
  void moveTo(double x, double y) => path.moveTo(x, y);
}

/// [HubIcons]の印を1つ描く。色と大きさは、渡さなければ[IconTheme]に合わせる。
class HubIcon extends StatelessWidget {
  const HubIcon(
    this.icon, {
    super.key,
    this.size,
    this.color,
    this.stroke,
    this.label,
  });

  final HubIcons icon;
  final double? size;
  final Color? color;

  /// 線の太さ（20×20の枠での値）。
  final double? stroke;

  /// 読み上げる名前。隣の文字で分かるときは渡さない。
  final String? label;

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context), side = size ?? 20;
    final mark = SizedBox.square(
      dimension: side,
      child: CustomPaint(
        painter: _IconPainter(
          icon,
          color ?? theme.color ?? const Color(0xff000000),
          stroke ?? icon.stroke,
        ),
      ),
    );
    return label == null
        ? ExcludeSemantics(child: mark)
        : Semantics(label: label, image: true, child: mark);
  }
}

class _IconPainter extends CustomPainter {
  const _IconPainter(this.icon, this.color, this.stroke);
  final HubIcons icon;
  final Color color;
  final double stroke;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 20);
    canvas.drawPath(
      icon.path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_IconPainter old) =>
      old.icon != icon || old.color != color || old.stroke != stroke;
}

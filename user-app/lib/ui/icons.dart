import 'package:flutter/material.dart';
import 'package:path_parsing/path_parsing.dart';

/// The line icons of the booking prototype (files/booking/), 24 by 24.
enum Ic {
  back('M15 18l-6-6 6-6'),
  chevron('M9 18l6-6-6-6'),
  down('M6 9l6 6 6-6'),
  shield('M12 3l8 3v6c0 5-3.5 8-8 9-4.5-1-8-4-8-9V6z'),
  clock('M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM12 7v5l3 2'),
  calendar('M4 6h16v14H4zM4 10h16M9 3v4M15 3v4'),
  check('M5 12l5 5 9-10'),
  close('M6 6l12 12M18 6L6 18'),
  refresh('M20 11a8 8 0 1 0-2.3 5.7M20 4v7h-7'),
  wallet('M3 7h16v12H3zM3 7l12-4v4M16 13h.01'),
  info('M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM12 11v6M12 7.5h.01'),
  bell('M6 16v-5a6 6 0 0 1 12 0v5l2 2H4zM10 21h4'),
  heart('M12 20s-7-4.5-7-10a4 4 0 0 1 7-2.5A4 4 0 0 1 19 10c0 5.5-7 10-7 10z'),
  home('M4 11l8-7 8 7v9H4z'),
  book('M5 4h11a3 3 0 0 1 3 3v13H8a3 3 0 0 1-3-3zM5 17a3 3 0 0 1 3-3h11'),
  users('M9 11a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM2 21a7 7 0 0 1 14 0M16 3a4 4 0 0 1 0 8M22 21a7 7 0 0 0-4-6.3'),
  graduation('M2 9l10-5 10 5-10 5zM6 11v5c3 2 9 2 12 0v-5'),
  briefcase('M3 8h18v12H3zM8 8V5h8v3M3 13h18'),
  user('M12 12a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM4 21a8 8 0 0 1 16 0'),
  alert('M12 3l10 18H2zM12 10v5M12 18h.01'),
  lock('M6 11h12v10H6zM8 11V8a4 4 0 0 1 8 0v3'),
  star('M12 3l2.8 5.8 6.2.9-4.5 4.4 1 6.3L12 17.5 6.5 20.4l1-6.3L3 9.7l6.2-.9z'),
  video('M3 7h12v10H3zM15 10l6-3v10l-6-3'),
  doc('M6 3h9l4 4v14H6zM14 3v5h5M9 13h7M9 17h7'),
  search('M11 18a7 7 0 1 0 0-14 7 7 0 0 0 0 14zM21 21l-5-5'),
  message('M4 5h16v11H9l-5 4z'),
  sort('M4 7h11M4 12h7M4 17h4M18 5v14M15 16l3 3 3-3'),
  // In the same style, for screens the prototype doesn't have.
  phone('M5 4h4l2 5-2.5 1.5a11 11 0 0 0 5 5L15 13l5 2v4a2 2 0 0 1-2 2A16 16 0 0 1 3 6a2 2 0 0 1 2-2z'),
  videoOff('M3 7h12v10H3zM15 10l6-3v10l-6-3M3 3l18 18'),
  logout('M10 4H5v16h5M15 8l4 4-4 4M19 12H9'),
  globe('M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM3 12h18M12 3c5 5 5 13 0 18M12 3c-5 5-5 13 0 18'),
  face('M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM8.5 14.5a4.5 4.5 0 0 0 7 0M9 9.5h.01M15 9.5h.01');

  const Ic(this.d);

  final String d;
}

class AppIcon extends StatelessWidget {
  const AppIcon(this.icon, {super.key, this.size, this.color});

  final Ic icon;
  final double? size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    return CustomPaint(
      size: Size.square(size ?? theme.size ?? 22),
      painter: _IconPainter(icon, color ?? theme.color ?? const Color(0xFF1F2A33)),
    );
  }
}

class _IconPainter extends CustomPainter {
  const _IconPainter(this.icon, this.color);

  final Ic icon;
  final Color color;

  static final _paths = <Ic, Path>{};

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24);
    canvas.drawPath(
      _paths[icon] ??= svgPath(icon.d),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_IconPainter old) => old.icon != icon || old.color != color;
}

/// The path of an SVG `d` attribute.
Path svgPath(String d) {
  final proxy = _Proxy();
  writeSvgPathDataToPath(d, proxy);
  return proxy.path;
}

class _Proxy extends PathProxy {
  final path = Path();

  @override
  void moveTo(double x, double y) => path.moveTo(x, y);

  @override
  void lineTo(double x, double y) => path.lineTo(x, y);

  @override
  void cubicTo(double x1, double y1, double x2, double y2, double x3, double y3) => path.cubicTo(x1, y1, x2, y2, x3, y3);

  @override
  void close() => path.close();
}

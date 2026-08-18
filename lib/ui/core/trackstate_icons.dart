import 'package:flutter/material.dart';

enum TrackStateIconGlyph {
  logo,
  dashboard,
  board,
  search,
  hierarchy,
  settings,
  issue,
  epic,
  story,
  subtask,
  sync,
  gitBranch,
  comment,
  attachment,
  link,
  user,
  repository,
  folder,
  plus,
  moon,
  sun,
  warning,
  chevronDown,
  chevronUp,
  chevronLeft,
  chevronRight,
}

class TrackStateIcon extends StatelessWidget {
  const TrackStateIcon(
    this.glyph, {
    super.key,
    this.size = 20,
    this.color,
    this.filled = false,
    this.semanticLabel,
  });

  final TrackStateIconGlyph glyph;
  final double size;
  final Color? color;
  final bool filled;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final icon = CustomPaint(
      size: Size.square(size),
      painter: _TrackStateIconPainter(
        glyph: glyph,
        color: color ?? Theme.of(context).colorScheme.onSurface,
        filled: filled,
      ),
    );
    if (semanticLabel == null) return icon;
    return Semantics(label: semanticLabel, image: true, child: icon);
  }
}

typedef _GlyphPaint = void Function(
  Canvas canvas,
  double s,
  Paint paint,
  Paint fillPaint,
);

class _TrackStateIconPainter extends CustomPainter {
  const _TrackStateIconPainter({
    required this.glyph,
    required this.color,
    required this.filled,
  });

  final TrackStateIconGlyph glyph;
  final Color color;
  final bool filled;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    final paint = Paint()
      ..color = color
      ..strokeWidth = s * .08
      ..style = filled ? PaintingStyle.fill : PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final fillPaint = Paint()..color = color;

    _glyphPainters[glyph]!(canvas, s, paint, fillPaint);
  }

  static final Map<TrackStateIconGlyph, _GlyphPaint> _glyphPainters = {
    TrackStateIconGlyph.logo: _paintLogo,
    TrackStateIconGlyph.dashboard: _paintDashboard,
    TrackStateIconGlyph.board: _paintBoard,
    TrackStateIconGlyph.search: _paintSearch,
    TrackStateIconGlyph.hierarchy: _paintHierarchy,
    TrackStateIconGlyph.settings: _paintSettings,
    TrackStateIconGlyph.epic: _paintEpic,
    TrackStateIconGlyph.story: _paintStory,
    TrackStateIconGlyph.subtask: _paintSubtask,
    TrackStateIconGlyph.sync: _paintSync,
    TrackStateIconGlyph.gitBranch: _paintGitBranch,
    TrackStateIconGlyph.comment: _paintComment,
    TrackStateIconGlyph.attachment: _paintAttachment,
    TrackStateIconGlyph.link: _paintLink,
    TrackStateIconGlyph.user: _paintUser,
    TrackStateIconGlyph.repository: _paintRepository,
    TrackStateIconGlyph.folder: _paintFolder,
    TrackStateIconGlyph.plus: _paintPlus,
    TrackStateIconGlyph.moon: _paintMoon,
    TrackStateIconGlyph.sun: _paintSun,
    TrackStateIconGlyph.issue: _paintIssue,
    TrackStateIconGlyph.warning: _paintWarning,
    TrackStateIconGlyph.chevronDown: _paintChevronDown,
    TrackStateIconGlyph.chevronUp: _paintChevronUp,
    TrackStateIconGlyph.chevronLeft: _paintChevronLeft,
    TrackStateIconGlyph.chevronRight: _paintChevronRight,
  };

  static void _paintLogo(Canvas canvas, double s, Paint paint, Paint fillPaint) {
    final path = Path()
      ..moveTo(s * .5, s * .08)
      ..lineTo(s * .86, s * .28)
      ..lineTo(s * .86, s * .72)
      ..lineTo(s * .5, s * .92)
      ..lineTo(s * .14, s * .72)
      ..lineTo(s * .14, s * .28)
      ..close();
    canvas.drawPath(path, paint);
    canvas.drawLine(
      Offset(s * .5, s * .28),
      Offset(s * .5, s * .68),
      paint,
    );
    canvas.drawLine(
      Offset(s * .32, s * .38),
      Offset(s * .5, s * .48),
      paint,
    );
    canvas.drawLine(
      Offset(s * .68, s * .38),
      Offset(s * .5, s * .48),
      paint,
    );
  }

  static void _paintDashboard(Canvas canvas, double s, Paint paint, Paint fillPaint) {
    for (final rect in [
      Rect.fromLTWH(s * .12, s * .14, s * .28, s * .28),
      Rect.fromLTWH(s * .6, s * .14, s * .28, s * .2),
      Rect.fromLTWH(s * .12, s * .6, s * .28, s * .26),
      Rect.fromLTWH(s * .6, s * .52, s * .28, s * .34),
    ]) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(s * .06)),
        paint,
      );
    }
  }

  static void _paintBoard(Canvas canvas, double s, Paint paint, Paint fillPaint) {
    for (final x in [.16, .42, .68]) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(s * x, s * .14, s * .18, s * .72),
          Radius.circular(s * .05),
        ),
        paint,
      );
    }
  }

  static void _paintSearch(Canvas canvas, double s, Paint paint, Paint fillPaint) {
    canvas.drawCircle(Offset(s * .43, s * .43), s * .24, paint);
    canvas.drawLine(
      Offset(s * .62, s * .62),
      Offset(s * .84, s * .84),
      paint,
    );
  }

  static void _paintHierarchy(Canvas canvas, double s, Paint paint, Paint fillPaint) {
    canvas.drawCircle(Offset(s * .28, s * .2), s * .08, paint);
    canvas.drawCircle(Offset(s * .7, s * .5), s * .08, paint);
    canvas.drawCircle(Offset(s * .7, s * .82), s * .08, paint);
    canvas.drawLine(
      Offset(s * .28, s * .28),
      Offset(s * .28, s * .82),
      paint,
    );
    canvas.drawLine(
      Offset(s * .28, s * .5),
      Offset(s * .62, s * .5),
      paint,
    );
    canvas.drawLine(
      Offset(s * .28, s * .82),
      Offset(s * .62, s * .82),
      paint,
    );
  }

  static void _paintSettings(Canvas canvas, double s, Paint paint, Paint fillPaint) {
    canvas.drawCircle(Offset(s * .5, s * .5), s * .16, paint);
    for (var i = 0; i < 6; i++) {
      final a = i * 1.047;
      canvas.drawLine(
        Offset(s * (.5 + .27 * cos(a)), s * (.5 + .27 * sin(a))),
        Offset(s * (.5 + .38 * cos(a)), s * (.5 + .38 * sin(a))),
        paint,
      );
    }
  }

  static void _paintEpic(Canvas canvas, double s, Paint paint, Paint fillPaint) {
    final path = Path()
      ..moveTo(s * .56, s * .08)
      ..lineTo(s * .28, s * .56)
      ..lineTo(s * .5, s * .56)
      ..lineTo(s * .44, s * .92)
      ..lineTo(s * .74, s * .42)
      ..lineTo(s * .52, s * .42)
      ..close();
    canvas.drawPath(path, paint);
  }

  static void _paintStory(Canvas canvas, double s, Paint paint, Paint fillPaint) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(s * .22, s * .12, s * .56, s * .76),
        Radius.circular(s * .08),
      ),
      paint,
    );
    canvas.drawLine(
      Offset(s * .34, s * .32),
      Offset(s * .66, s * .32),
      paint,
    );
    canvas.drawLine(
      Offset(s * .34, s * .5),
      Offset(s * .62, s * .5),
      paint,
    );
  }

  static void _paintSubtask(Canvas canvas, double s, Paint paint, Paint fillPaint) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(s * .18, s * .18, s * .24, s * .24),
        Radius.circular(s * .04),
      ),
      paint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(s * .58, s * .58, s * .24, s * .24),
        Radius.circular(s * .04),
      ),
      paint,
    );
    canvas.drawLine(Offset(s * .42, s * .3), Offset(s * .7, s * .3), paint);
    canvas.drawLine(Offset(s * .7, s * .3), Offset(s * .7, s * .58), paint);
  }

  static void _paintSync(Canvas canvas, double s, Paint paint, Paint fillPaint) {
    canvas.drawArc(
      Rect.fromLTWH(s * .18, s * .18, s * .64, s * .64),
      -.3,
      4.6,
      false,
      paint,
    );
    canvas.drawLine(
      Offset(s * .78, s * .25),
      Offset(s * .82, s * .48),
      paint,
    );
    canvas.drawLine(
      Offset(s * .78, s * .25),
      Offset(s * .56, s * .28),
      paint,
    );
  }

  static void _paintGitBranch(Canvas canvas, double s, Paint paint, Paint fillPaint) {
    canvas.drawCircle(Offset(s * .3, s * .22), s * .09, paint);
    canvas.drawCircle(Offset(s * .3, s * .78), s * .09, paint);
    canvas.drawCircle(Offset(s * .72, s * .5), s * .09, paint);
    canvas.drawLine(
      Offset(s * .3, s * .31),
      Offset(s * .3, s * .69),
      paint,
    );
    canvas.drawLine(Offset(s * .3, s * .5), Offset(s * .63, s * .5), paint);
  }

  static void _paintComment(Canvas canvas, double s, Paint paint, Paint fillPaint) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(s * .14, s * .18, s * .72, s * .52),
        Radius.circular(s * .08),
      ),
      paint,
    );
    canvas.drawLine(
      Offset(s * .34, s * .7),
      Offset(s * .24, s * .88),
      paint,
    );
  }

  static void _paintAttachment(Canvas canvas, double s, Paint paint, Paint fillPaint) {
    canvas.drawArc(
      Rect.fromLTWH(s * .22, s * .18, s * .5, s * .66),
      .7,
      4.9,
      false,
      paint,
    );
    canvas.drawLine(
      Offset(s * .5, s * .32),
      Offset(s * .34, s * .62),
      paint,
    );
  }

  static void _paintLink(Canvas canvas, double s, Paint paint, Paint fillPaint) {
    canvas.drawArc(
      Rect.fromLTWH(s * .12, s * .28, s * .38, s * .3),
      1.2,
      4,
      false,
      paint,
    );
    canvas.drawArc(
      Rect.fromLTWH(s * .5, s * .42, s * .38, s * .3),
      -2,
      4,
      false,
      paint,
    );
  }

  static void _paintUser(Canvas canvas, double s, Paint paint, Paint fillPaint) {
    canvas.drawCircle(Offset(s * .5, s * .34), s * .16, paint);
    canvas.drawArc(
      Rect.fromLTWH(s * .22, s * .54, s * .56, s * .36),
      3.3,
      3.1,
      false,
      paint,
    );
  }

  static void _paintRepository(Canvas canvas, double s, Paint paint, Paint fillPaint) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(s * .18, s * .16, s * .64, s * .68),
        Radius.circular(s * .08),
      ),
      paint,
    );
    canvas.drawLine(
      Offset(s * .18, s * .34),
      Offset(s * .82, s * .34),
      paint,
    );
    canvas.drawCircle(Offset(s * .3, s * .25), s * .03, fillPaint);
    canvas.drawLine(
      Offset(s * .32, s * .54),
      Offset(s * .66, s * .54),
      paint,
    );
    canvas.drawLine(
      Offset(s * .32, s * .68),
      Offset(s * .58, s * .68),
      paint,
    );
  }

  static void _paintFolder(Canvas canvas, double s, Paint paint, Paint fillPaint) {
    final path = Path()
      ..moveTo(s * .14, s * .32)
      ..lineTo(s * .38, s * .32)
      ..lineTo(s * .46, s * .22)
      ..lineTo(s * .84, s * .22)
      ..lineTo(s * .78, s * .78)
      ..lineTo(s * .18, s * .78)
      ..close();
    canvas.drawPath(path, paint);
  }

  static void _paintPlus(Canvas canvas, double s, Paint paint, Paint fillPaint) {
    canvas.drawLine(
      Offset(s * .5, s * .18),
      Offset(s * .5, s * .82),
      paint,
    );
    canvas.drawLine(
      Offset(s * .18, s * .5),
      Offset(s * .82, s * .5),
      paint,
    );
  }

  static void _paintMoon(Canvas canvas, double s, Paint paint, Paint fillPaint) {
    canvas.drawCircle(Offset(s * .5, s * .5), s * .34, fillPaint);
    canvas.drawCircle(
      Offset(s * .62, s * .38),
      s * .32,
      Paint()
        ..color = const Color(0x00000000)
        ..blendMode = BlendMode.clear,
    );
  }

  static void _paintSun(Canvas canvas, double s, Paint paint, Paint fillPaint) {
    canvas.drawCircle(Offset(s * .5, s * .5), s * .18, paint);
    for (var i = 0; i < 8; i++) {
      final a = i * .785;
      canvas.drawLine(
        Offset(s * (.5 + .28 * cos(a)), s * (.5 + .28 * sin(a))),
        Offset(s * (.5 + .42 * cos(a)), s * (.5 + .42 * sin(a))),
        paint,
      );
    }
  }

  static void _paintIssue(Canvas canvas, double s, Paint paint, Paint fillPaint) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(s * .18, s * .18, s * .64, s * .64),
        Radius.circular(s * .1),
      ),
      paint,
    );
    canvas.drawCircle(Offset(s * .36, s * .4), s * .03, paint);
    canvas.drawLine(
      Offset(s * .48, s * .4),
      Offset(s * .66, s * .4),
      paint,
    );
    canvas.drawLine(
      Offset(s * .34, s * .6),
      Offset(s * .66, s * .6),
      paint,
    );
  }

  static void _paintWarning(Canvas canvas, double s, Paint paint, Paint fillPaint) {
    final path = Path()
      ..moveTo(s * .5, s * .12)
      ..lineTo(s * .16, s * .82)
      ..lineTo(s * .84, s * .82)
      ..close();
    canvas.drawPath(path, paint);
    canvas.drawLine(
      Offset(s * .5, s * .34),
      Offset(s * .5, s * .62),
      paint,
    );
    canvas.drawCircle(Offset(s * .5, s * .72), s * .05, paint);
  }

  static void _paintChevronDown(Canvas canvas, double s, Paint paint, Paint fillPaint) {
    final path = Path()
      ..moveTo(s * .28, s * .38)
      ..lineTo(s * .5, s * .62)
      ..lineTo(s * .72, s * .38);
    canvas.drawPath(path, paint);
  }

  static void _paintChevronUp(Canvas canvas, double s, Paint paint, Paint fillPaint) {
    final path = Path()
      ..moveTo(s * .28, s * .62)
      ..lineTo(s * .5, s * .38)
      ..lineTo(s * .72, s * .62);
    canvas.drawPath(path, paint);
  }

  static void _paintChevronLeft(Canvas canvas, double s, Paint paint, Paint fillPaint) {
    final path = Path()
      ..moveTo(s * .62, s * .28)
      ..lineTo(s * .38, s * .5)
      ..lineTo(s * .62, s * .72);
    canvas.drawPath(path, paint);
  }

  static void _paintChevronRight(Canvas canvas, double s, Paint paint, Paint fillPaint) {
    final path = Path()
      ..moveTo(s * .38, s * .28)
      ..lineTo(s * .62, s * .5)
      ..lineTo(s * .38, s * .72);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _TrackStateIconPainter oldDelegate) =>
      oldDelegate.glyph != glyph ||
      oldDelegate.color != color ||
      oldDelegate.filled != filled;
}

double cos(double radians) => _cos(radians);
double sin(double radians) => _sin(radians);

double _cos(double x) {
  const pi2 = 6.283185307179586;
  x = x % pi2;
  var term = 1.0;
  var sum = 1.0;
  for (var i = 1; i < 8; i++) {
    term *= -x * x / ((2 * i - 1) * (2 * i));
    sum += term;
  }
  return sum;
}

double _sin(double x) {
  const pi2 = 6.283185307179586;
  x = x % pi2;
  var term = x;
  var sum = x;
  for (var i = 1; i < 8; i++) {
    term *= -x * x / ((2 * i) * (2 * i + 1));
    sum += term;
  }
  return sum;
}

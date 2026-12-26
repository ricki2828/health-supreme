// The little chart on a Today tile: the last days' readings as dots, the
// 7-night average as a line, your usual as a soft band, today as the lime dot.
// White on the tile's own colour. Drawn from [HsTileWeek]; no data of its own.
library;

import 'package:flutter/material.dart';

import '../theme/supreme_theme.dart';
import 'today_week.dart';

class HsTileSpark extends StatelessWidget {
  const HsTileSpark({
    super.key,
    required this.week,
    this.height = 44,
    this.settling = false,
  });

  /// Today can still move: its end of the line is dashed and its mark hollow.
  final bool settling;
  final HsTileWeek week;
  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    width: double.infinity,
    child: ExcludeSemantics(child: CustomPaint(painter: _SparkPainter(week, settling))),
  );
}

class _SparkPainter extends CustomPainter {
  _SparkPainter(this.w, this.settling);
  final HsTileWeek w;
  final bool settling;

  @override
  void paint(Canvas canvas, Size size) {
    final n = w.dots.length;
    if (n < 2) return;
    final vals = <double>[
      for (final l in [w.dots, w.line7, w.bandLo, w.bandHi])
        for (final v in l) ?v,
    ];
    if (vals.isEmpty) return;
    var lo = vals.reduce((a, b) => a < b ? a : b);
    var hi = vals.reduce((a, b) => a > b ? a : b);
    if (hi - lo < 1e-6) {
      hi += 1;
      lo -= 1;
    }
    const padX = 6.0, padY = 6.0;
    double x(int i) => padX + (size.width - 2 * padX) * i / (n - 1);
    double y(double v) =>
        padY + (size.height - 2 * padY) * (1 - (v - lo) / (hi - lo));

    // The usual: one soft polygon per unbroken stretch.
    final band = Paint()..color = Colors.white.withValues(alpha: 0.28);
    var start = -1;
    void flush(int end) {
      if (start < 0 || end <= start) {
        start = -1;
        return;
      }
      final path = Path()..moveTo(x(start), y(w.bandHi[start]!));
      for (var i = start + 1; i <= end; i++) {
        path.lineTo(x(i), y(w.bandHi[i]!));
      }
      for (var i = end; i >= start; i--) {
        path.lineTo(x(i), y(w.bandLo[i]!));
      }
      canvas.drawPath(path..close(), band);
      start = -1;
    }

    for (var i = 0; i < n; i++) {
      if (w.bandLo[i] != null && w.bandHi[i] != null) {
        if (start < 0) start = i;
      } else {
        flush(i - 1);
      }
    }
    flush(n - 1);

    final dot = Paint()..color = Colors.white.withValues(alpha: 0.65);
    for (var i = 0; i < n; i++) {
      final v = w.dots[i];
      if (v != null) canvas.drawCircle(Offset(x(i), y(v)), 1.8, dot);
    }

    final line = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final before = n > 1 ? w.line7[n - 2] : null, end = w.line7[n - 1];
    final open = settling && end != null;
    if (open && before != null) {
      final a = Offset(x(n - 2), y(before)), b = Offset(x(n - 1), y(end));
      canvas.drawLine(a, Offset.lerp(a, b, .4)!, line);
    }
    Path? run;
    for (var i = 0; i < n; i++) {
      final v = open && i == n - 1 ? null : w.line7[i];
      if (v == null) {
        if (run != null) canvas.drawPath(run, line);
        run = null;
      } else if (run == null) {
        run = Path()..moveTo(x(i), y(v));
      } else {
        run.lineTo(x(i), y(v));
      }
    }
    if (run != null) canvas.drawPath(run, line);

    // The lime dot is the end of the line (the week's average), as on the trend
    // page; last night stays a plain dot.
    for (var i = n - 1; i >= 0; i--) {
      final v = w.line7[i];
      if (v == null) continue;
      final c = Offset(x(i), y(v));
      if (open) {
        canvas.drawCircle(
          c,
          4.5,
          Paint()
            ..color = SupremeColors.glintAmber
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.5,
        );
        break;
      }
      canvas.drawCircle(c, 5.5, Paint()..color = SupremeColors.glintLime);
      canvas.drawCircle(
        c,
        5.5,
        Paint()
          ..color = SupremeColors.ink900
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
      break;
    }
  }

  @override
  bool shouldRepaint(_SparkPainter old) => old.w != w || old.settling != settling;
}

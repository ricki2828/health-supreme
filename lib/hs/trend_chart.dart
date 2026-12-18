// The trend chart (spec v2.1 section 10): the 7-night average as a line, your
// usual as a band that moves with it, each night as a dot (up to 90 days),
// dashed where a night is missing, drag to read any night. Data in, nothing
// out: no repo, no AppState, so a fixture can drive it and the same widget
// serves every measure. The rule that makes the line and band is
// trend_rule.dart; this file only draws them.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;

import '../theme/supreme_theme.dart';
import '../ui2/theme.dart';
import 'trend_rule.dart' show TrendBand;

/// JetBrains Mono, used for kickers and small labels only.
const String kHsMono = 'JetBrains Mono';

TextStyle hsMonoLabel(Color color) => TextStyle(
  fontFamily: kHsMono,
  fontFamilyFallback: const ['Plus Jakarta Sans', 'Manrope'],
  fontSize: 10.5,
  height: 1,
  fontWeight: FontWeight.w500,
  letterSpacing: 10.5 * .14,
  color: color,
);

/// The mono label for the live zone screen: 14 sp, so it is never smaller on
/// a coloured background than the picture asks.
TextStyle hsZoneLabel(Color color) => hsMonoLabel(
  color,
).copyWith(fontSize: 14, fontWeight: FontWeight.w600, letterSpacing: 14 * .1);

const double _pad = 14;

/// The slot nearest [x] that holds a value, or null when nothing does.
/// Slots are one per calendar day; a missing night is null, never zero.
/// [left] and [right] are the plot's insets inside [width].
int? hsSnapSlot(
  List<double?> slots,
  double x,
  double width, {
  double left = _pad,
  double right = _pad,
}) {
  if (slots.isEmpty) return null;
  final span = width - left - right;
  final raw = slots.length == 1
      ? 0
      : ((x - left) / span * (slots.length - 1)).round();
  final at = raw.clamp(0, slots.length - 1);
  for (var d = 0; d < slots.length; d++) {
    if (at - d >= 0 && slots[at - d] != null) return at - d;
    if (at + d < slots.length && slots[at + d] != null) return at + d;
  }
  return null;
}

/// The stretches of slots that have a usual, each as the slot indexes to
/// draw. A slot with none ends the stretch. Past 180 days one slot in 14 is
/// drawn (counting back from today), and a stretch is still ended by any slot
/// with none between two drawn ones.
List<List<int>> hsBandRuns(List<TrendBand?> bands) {
  final days = bands.length;
  final runs = <List<int>>[];
  var cur = <int>[];
  for (var i = 0; i < days; i++) {
    if (bands[i] == null) {
      if (cur.isNotEmpty) runs.add(cur);
      cur = <int>[];
      continue;
    }
    if (days <= 180 || (days - 1 - i) % 14 == 0) cur.add(i);
  }
  if (cur.isNotEmpty) runs.add(cur);
  return runs;
}

/// Does moving the cursor from [prev] to [next] earn a haptic tick? One tick
/// per move that crosses a data point whose value differs; none when the
/// value under the cursor is unchanged.
bool hsTicks(List<double?> slots, int? prev, int next) {
  if (prev == null || prev == next) return false;
  final step = next > prev ? 1 : -1;
  double? last = slots[prev];
  for (var i = prev + step; i != next + step; i += step) {
    final v = slots[i];
    if (v != null && v != last) return true;
  }
  return false;
}

/// The chart. [raw], [line] and [bands] are one entry per calendar night of the
/// window, oldest first, ending today; null is "no reading" (a dash, never zero).
class HsTrendChart extends StatelessWidget {
  const HsTrendChart({
    super.key,
    required this.raw,
    required this.line,
    required this.bands,
    required this.color,
    this.onFlood = true,
    this.selected,
    this.onSelect,
    this.onTick,
    this.yLabel,
    this.xLabel,
    this.readingLabel,
    this.compact = false,
    this.height = 210,
    this.imported = const [],
    this.seams = const [],
    this.avg30,
    this.endsToday = true,
  });

  /// The long moving average, drawn over the line when not null.
  final List<double?>? avg30;

  /// False when the range ends before today: the last date is then written
  /// out rather than "Today".
  final bool endsToday;

  /// Per slot: the line there is another vendor's imported nights. Empty: none.
  final List<bool> imported;

  /// Slots where the source of the nights changes. Empty: none.
  final List<int> seams;

  /// Each night's own reading (the dots, and where the line turns dashed).
  final List<double?> raw;

  /// The headline (7-night average) at each night: the line and the cursor.
  final List<double?> line;

  /// Your usual at each night.
  final List<TrendBand?> bands;

  /// The measure's colour: the card's fill when [onFlood], the ink when not.
  final Color color;
  final bool onFlood;
  final int? selected;
  final ValueChanged<int>? onSelect;

  /// Defaults to a light haptic tick. Injectable so a test can count them.
  final VoidCallback? onTick;

  /// How a value reads on the axis, and the date a slot stands for.
  final String Function(double)? yLabel;
  final String Function(int slot)? xLabel;

  /// What a screen reader says for a night: its date and reading.
  final String Function(int slot)? readingLabel;

  /// The list's strip: no axis, no labels, no cursor, not draggable.
  final bool compact;
  final double height;

  static const double _left = 34, _right = 10, _cLeft = 2, _cRight = 6;

  void _pick(int? i, List<double?> l) {
    if (i == null) return;
    if (i != selected) {
      if (hsTicks(l, selected ?? l.length - 1, i)) {
        (onTick ?? HapticFeedback.selectionClick).call();
      }
      onSelect?.call(i);
    }
  }

  /// The next night with a reading, [dir] steps from the cursor, or null.
  int? _step(int dir) {
    final from = selected ?? line.length - 1;
    for (var i = from + dir; i >= 0 && i < line.length; i += dir) {
      if (line[i] != null) return i;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final p = P.of(context);
    final scale = (MediaQuery.textScalerOf(context).scale(10) / 10).clamp(
      1.0,
      1.5,
    );
    final left = compact ? _cLeft : _left * scale;
    final right = compact ? _cRight : _right;
    final tx = onFlood ? Colors.white : p.ink2;
    return LayoutBuilder(
      builder: (c, box) {
        final w = box.maxWidth;
        void at(Offset o) =>
            _pick(hsSnapSlot(line, o.dx, w, left: left, right: right), line);
        final paint = SizedBox(
          width: w,
          height: height * (compact ? 1 : (1 + (scale - 1) * .35)),
          child: CustomPaint(
            painter: _TrendPainter(
              raw: raw,
              line: line,
              bands: bands,
              imported: imported,
              seams: seams,
              avg30: avg30,
              endsToday: endsToday,
              color: color,
              onFlood: onFlood,
              selected: selected,
              compact: compact,
              left: left,
              right: right,
              labelColor: tx,
              labelSize: 10 * scale,
              yLabel: yLabel,
              xLabel: xLabel,
              cardEdge: p.card,
            ),
          ),
        );
        if (compact) return paint;
        // A touch alone selects nothing: a vertical scroll that starts on the
        // chart must not move the cursor. A finished tap or a horizontal drag does.
        final now =
            selected != null && selected! >= 0 && selected! < line.length
            ? selected!
            : line.length - 1;
        void step(int dir) {
          final i = _step(dir);
          if (i != null) _pick(i, line);
        }

        // The gesture detector adds scroll and tap actions to the node, and
        // Android's screen reader runs those before increase/decrease; the
        // node says only what the chart can do: read, and step.
        return GestureDetector(
          excludeFromSemantics: true,
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) => at(d.localPosition),
          onHorizontalDragStart: (d) => at(d.localPosition),
          onHorizontalDragUpdate: (d) => at(d.localPosition),
          child: Semantics(
            // Its own stop: without this the chart's label, value and steps
            // fold into the headline text above it.
            container: true,
            label: 'Trend chart',
            hint: 'Swipe up or down to step through the nights.',
            value: line.isEmpty ? null : readingLabel?.call(now),
            increasedValue: _step(1) == null
                ? null
                : readingLabel?.call(_step(1)!),
            decreasedValue: _step(-1) == null
                ? null
                : readingLabel?.call(_step(-1)!),
            onIncrease: _step(1) == null ? null : () => step(1),
            onDecrease: _step(-1) == null ? null : () => step(-1),
            child: paint,
          ),
        );
      },
    );
  }
}

/// The pieces of the line, newest first: from slot, to slot, and whether it is
/// dashed (a night at either end has no reading). One piece a night, or a week
/// past 180 days; a week holding a night with no line of its own is a gap, as
/// it is in the shorter ranges.
List<(int, int, bool)> hsLineSegments(List<double?> line, List<double?> raw) {
  final days = line.length, g = days > 180 ? 7 : 1;
  return [
    for (var i = days - 1; i - g >= 0; i -= g)
      if (!line.getRange(i - g, i + 1).any((v) => v == null))
        (i - g, i, g == 1 && (raw[i] == null || raw[i - 1] == null)),
  ];
}

class _TrendPainter extends CustomPainter {
  _TrendPainter({
    required this.raw,
    required this.line,
    required this.bands,
    required this.imported,
    required this.seams,
    required this.avg30,
    required this.endsToday,
    required this.color,
    required this.onFlood,
    required this.selected,
    required this.compact,
    required this.left,
    required this.right,
    required this.labelColor,
    required this.labelSize,
    required this.yLabel,
    required this.xLabel,
    required this.cardEdge,
  });

  final List<double?> raw, line;
  final List<TrendBand?> bands;
  final List<bool> imported;
  final List<int> seams;
  final List<double?>? avg30;
  final bool endsToday;
  final Color color, labelColor, cardEdge;
  final bool onFlood, compact;
  final int? selected;
  final double left, right, labelSize;
  final String Function(double)? yLabel;
  final String Function(int)? xLabel;

  @override
  void paint(Canvas canvas, Size size) {
    final days = raw.length;
    if (days == 0) return;
    final w = size.width, h = size.height;
    final top = compact ? 8.0 : 26.0;
    final base = h - (compact ? 6.0 : 22.0 * (labelSize / 10));
    final dots = days <= 90;
    final ink = onFlood ? Colors.white : color;

    // The value range: the line, the band, and the dots when they are drawn.
    final vals = <double>[
      for (final v in line) ?v,
      for (final v in avg30 ?? const <double?>[]) ?v,
      for (final b in bands) ...?(b == null ? null : [b.lo, b.hi]),
      if (dots)
        for (final v in raw) ?v,
    ];
    if (vals.isEmpty) return;
    var lo = vals.reduce(math.min), hi = vals.reduce(math.max);
    final pad = (hi - lo) * .08;
    final room = pad == 0 ? 1.0 : pad;
    lo -= room;
    hi += room;
    double x(int i) => days == 1
        ? (left + w - right) / 2
        : left + i * (w - left - right) / (days - 1);
    double y(double v) => base - (v - lo) / (hi - lo) * (base - top);

    // Gridlines and the value axis.
    if (!compact) {
      for (final t in const [.1, .5, .9]) {
        final v = lo + (hi - lo) * t;
        canvas.drawLine(
          Offset(left, y(v)),
          Offset(w - right, y(v)),
          Paint()
            ..color = labelColor.withValues(alpha: .18)
            ..strokeWidth = 1,
        );
        _text(
          canvas,
          yLabel?.call(v) ?? v.round().toString(),
          Offset(left - 5, y(v)),
          align: _Align.end,
          middle: true,
        );
      }
    }

    // Your usual, as it was at each night, one shape per stretch that HAS a
    // usual: nothing is shaded across a stretch with none.
    for (final run in hsBandRuns(bands)) {
      final up = [for (final i in run) Offset(x(i), y(bands[i]!.hi))];
      final dn = [for (final i in run) Offset(x(i), y(bands[i]!.lo))];
      if (up.length < 2) continue;
      final path = Path()..moveTo(up.first.dx, up.first.dy);
      for (final o in up.skip(1)) {
        path.lineTo(o.dx, o.dy);
      }
      for (final o in dn.reversed) {
        path.lineTo(o.dx, o.dy);
      }
      path.close();
      canvas.drawPath(
        path,
        Paint()..color = ink.withValues(alpha: onFlood ? .24 : .14),
      );
    }

    // Where the source of the nights changes: a dotted rule between the last
    // night of one source and the first of the next. The line is not drawn
    // across it, and nothing on one side is read against the other.
    bool imp(int i) => i >= 0 && i < imported.length && imported[i];
    if (days > 1) {
      final half = (w - left - right) / (days - 1) / 2;
      for (final s in seams) {
        if (s <= 0 || s >= days) continue;
        _dashed(
          canvas,
          Offset(x(s) - half, compact ? top : top - 6),
          Offset(x(s) - half, base),
          Paint()
            ..color = labelColor.withValues(alpha: .7)
            ..strokeWidth = 1.5,
          on: 2,
          off: 3,
        );
      }
    }

    // Each night. An imported night is a ring, the band's own a dot.
    if (dots) {
      final r = days <= 30 ? (compact ? 1.6 : 2.8) : 1.6;
      final dp = Paint()..color = ink.withValues(alpha: onFlood ? .62 : .4);
      final ring = Paint()
        ..color = ink.withValues(alpha: onFlood ? .8 : .6)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2;
      for (var i = 0; i < days; i++) {
        final v = raw[i];
        if (v == null) continue;
        canvas.drawCircle(Offset(x(i), y(v)), r, imp(i) ? ring : dp);
      }
    }

    // The line: one segment a night (a week past 180 days); dashed where the
    // night at either end has no reading.
    final solid = Paint()
      ..color = ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = compact ? 2.6 : 3.6
      ..strokeCap = StrokeCap.round;
    final dashed = Paint()
      ..color = ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = compact ? 2.6 : 3.6;
    final importedLine = Paint()
      ..color = ink.withValues(alpha: .55)
      ..style = PaintingStyle.stroke
      ..strokeWidth = compact ? 2.6 : 3.6
      ..strokeCap = StrokeCap.round;
    final importedDashed = Paint()
      ..color = importedLine.color
      ..style = PaintingStyle.stroke
      ..strokeWidth = dashed.strokeWidth;
    for (final (from, to, miss) in hsLineSegments(line, raw)) {
      // Never joined across a change of source.
      if (imp(from) != imp(to)) continue;
      final pa = Offset(x(from), y(line[from]!));
      final pb = Offset(x(to), y(line[to]!));
      final isImp = imp(to);
      if (miss) {
        _dashed(canvas, pa, pb, isImp ? importedDashed : dashed, on: 3, off: 3);
      } else {
        canvas.drawLine(pa, pb, isImp ? importedLine : solid);
      }
    }

    // The 30-night average, over everything else: thinner and dashed, so it
    // reads as a second line beside the 7-night one, and a gap ends it.
    final long = avg30;
    if (long != null && long.length == days) {
      final lp = Paint()
        ..color = onFlood ? SupremeColors.glintLime : color
        ..style = PaintingStyle.stroke
        ..strokeWidth = compact ? 1.6 : 2.4
        ..strokeCap = StrokeCap.round;
      for (var i = 1; i < days; i++) {
        final a = long[i - 1], b = long[i];
        // Never joined across a change of source, as the line is not.
        if (a == null || b == null || imp(i - 1) != imp(i)) continue;
        _dashed(
          canvas,
          Offset(x(i - 1), y(a)),
          Offset(x(i), y(b)),
          lp,
          on: 7,
          off: 4,
        );
      }
    }

    // The cursor: the night read, today unless dragged.
    final now = selected != null && selected! >= 0 && selected! < days
        ? selected!
        : days - 1;
    final nv = line[now];
    if (nv != null) {
      if (!compact) {
        _dashed(
          canvas,
          Offset(x(now), top - 6),
          Offset(x(now), base),
          Paint()
            ..color = ink.withValues(alpha: .7)
            ..strokeWidth = 1.5,
          on: 2,
          off: 4,
        );
      }
      final c = Offset(x(now), y(nv));
      final rad = compact ? 4.5 : 7.0;
      canvas.drawCircle(
        c,
        rad,
        Paint()..color = onFlood ? SupremeColors.glintLime : color,
      );
      canvas.drawCircle(
        c,
        rad,
        Paint()
          ..color = onFlood ? SupremeColors.ink900 : cardEdge
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }

    // Three dates along the bottom, the last always "Today".
    if (!compact) {
      // A custom range can be a single night, so the three labels are the
      // first, the middle and the last night, and a middle that lands on
      // either end (1 or 2 nights) is left out rather than printed on top.
      final idx = days == 7
          ? [0, 3, 6]
          : [0, ((days - 1) / 2).round(), days - 1];
      for (var j = 0; j < 3; j++) {
        final i = idx[j].clamp(0, days - 1);
        if (j == 1 && (i == idx[0] || i == idx[2])) continue;
        if (j == 2 && idx[2] == idx[0]) continue;
        _text(
          canvas,
          j == 2 && endsToday ? 'Today' : (xLabel?.call(i) ?? ''),
          Offset(x(i), h - 5),
          align: const [_Align.start, _Align.middle, _Align.end][j],
          bottom: true,
        );
      }
    }
  }

  void _dashed(
    Canvas canvas,
    Offset a,
    Offset b,
    Paint paint, {
    double on = 4,
    double off = 4,
  }) {
    final len = (b - a).distance;
    if (len == 0) return;
    final dir = (b - a) / len;
    for (var d = 0.0; d < len; d += on + off) {
      canvas.drawLine(a + dir * d, a + dir * math.min(d + on, len), paint);
    }
  }

  void _text(
    Canvas canvas,
    String t,
    Offset at, {
    _Align align = _Align.start,
    bool middle = false,
    bool bottom = false,
  }) {
    if (t.isEmpty) return;
    final tp = TextPainter(
      text: TextSpan(
        text: t,
        style: hsMonoLabel(
          labelColor,
        ).copyWith(fontSize: labelSize, letterSpacing: labelSize * .04),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final dx = switch (align) {
      _Align.start => at.dx,
      _Align.middle => at.dx - tp.width / 2,
      _Align.end => at.dx - tp.width,
    };
    final dy = middle
        ? at.dy - tp.height / 2
        : bottom
        ? at.dy - tp.height
        : at.dy;
    tp.paint(canvas, Offset(dx, dy));
  }

  @override
  bool shouldRepaint(_TrendPainter o) =>
      !identical(o.raw, raw) ||
      !identical(o.line, line) ||
      !identical(o.bands, bands) ||
      !identical(o.imported, imported) ||
      !identical(o.seams, seams) ||
      !identical(o.avg30, avg30) ||
      o.endsToday != endsToday ||
      o.selected != selected ||
      o.color != color ||
      o.onFlood != onFlood ||
      o.labelSize != labelSize ||
      o.labelColor != labelColor;
}

enum _Align { start, middle, end }

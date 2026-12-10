// The sprint-look trend chart (spec v2.1 section 10): scrub, your usual band,
// dashed gaps, draw-on. Data in, nothing out: no repo, no AppState, so a
// fixture can drive it and the same widget can serve any metric.
library;

import 'dart:math' as math;
import 'dart:ui' show PathMetric;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show SchedulerBinding;
import 'package:flutter/services.dart' show HapticFeedback;

import '../ui2/theme.dart';
import '../ui2/trend.dart' show UsualRange;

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

const double _pad = 14, _bottom = 26, _top = 12;

/// The slot nearest [x] that holds a value, or null when nothing does.
/// Slots are one per calendar day; a missing night is null, never zero.
int? hsSnapSlot(List<double?> slots, double x, double width) {
  if (slots.isEmpty) return null;
  final span = width - 2 * _pad;
  final raw = slots.length == 1
      ? 0
      : ((x - _pad) / span * (slots.length - 1)).round();
  final at = raw.clamp(0, slots.length - 1);
  for (var d = 0; d < slots.length; d++) {
    if (at - d >= 0 && slots[at - d] != null) return at - d;
    if (at + d < slots.length && slots[at + d] != null) return at + d;
  }
  return null;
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

class HsTrendChart extends StatefulWidget {
  const HsTrendChart({
    super.key,
    required this.slots,
    required this.color,
    this.band,
    this.selected,
    this.onSelect,
    this.onTick,
    this.startLabel = '',
    this.height = 230,
  });

  /// One slot per calendar day, oldest first, ending today. Null = no reading.
  final List<double?> slots;
  final UsualRange? band;
  final Color color;
  final int? selected;
  final ValueChanged<int>? onSelect;

  /// Defaults to a light haptic tick. Injectable so a test can count them.
  final VoidCallback? onTick;
  final String startLabel;
  final double height;

  @override
  State<HsTrendChart> createState() => _HsTrendChartState();
}

class _HsTrendChartState extends State<HsTrendChart>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _draw = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1000),
  );
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
  );
  bool _reduce = false, _started = false, _resumed = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _resumed =
        SchedulerBinding.instance.lifecycleState != AppLifecycleState.paused &&
        SchedulerBinding.instance.lifecycleState !=
            AppLifecycleState.inactive &&
        SchedulerBinding.instance.lifecycleState != AppLifecycleState.hidden;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduce = MediaQuery.disableAnimationsOf(context);
    if (_reduce) {
      // Reduce motion: the final state at once, and no ticker runs.
      _draw.value = 1;
      _pulse.stop();
    } else if (!_started) {
      _started = true;
      _draw.forward(from: 0);
    }
    _syncPulse();
  }

  @override
  void didUpdateWidget(HsTrendChart old) {
    super.didUpdateWidget(old);
    // A new range draws on again; moving the cursor does not.
    if (!identical(old.slots, widget.slots)) {
      _last = null; // a new range: the old cursor slot means nothing
      if (!_reduce) _draw.forward(from: 0);
      _syncPulse();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    _resumed = s == AppLifecycleState.resumed;
    _syncPulse();
  }

  void _syncPulse() {
    // Only the 'now' halo pulses; without a reading today there is none.
    if (_reduce ||
        !_resumed ||
        widget.slots.isEmpty ||
        widget.slots.last == null) {
      _pulse.stop();
    } else if (!_pulse.isAnimating) {
      _pulse.repeat();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _draw.dispose();
    _pulse.dispose();
    super.dispose();
  }

  int? _last;

  void _pick(Offset local, double width) {
    final i = hsSnapSlot(widget.slots, local.dx, width);
    if (i == null) return;
    if (i != widget.selected) {
      if (hsTicks(widget.slots, _last ?? widget.selected, i)) {
        (widget.onTick ?? HapticFeedback.selectionClick).call();
      }
      widget.onSelect?.call(i);
    }
    _last = i;
  }

  @override
  Widget build(BuildContext context) {
    final p = P.of(context);
    return LayoutBuilder(
      builder: (c, box) {
        final w = box.maxWidth;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => _pick(d.localPosition, w),
          onHorizontalDragStart: (d) => _pick(d.localPosition, w),
          onHorizontalDragUpdate: (d) => _pick(d.localPosition, w),
          child: Semantics(
            label: 'Trend chart. Drag to read each night.',
            child: SizedBox(
              width: w,
              height: widget.height,
              child: AnimatedBuilder(
                animation: Listenable.merge([_draw, _pulse]),
                builder: (c, _) => CustomPaint(
                  painter: _TrendPainter(
                    slots: widget.slots,
                    band: widget.band,
                    color: widget.color,
                    selected: widget.selected,
                    draw: Curves.easeOutCubic.transform(_draw.value),
                    pulse: _pulse.value,
                    animatePulse: !_reduce && _resumed,
                    ink: p.ink,
                    card: p.card,
                    label: hsMonoLabel(p.ink3),
                    startLabel: widget.startLabel,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _TrendPainter extends CustomPainter {
  _TrendPainter({
    required this.slots,
    required this.band,
    required this.color,
    required this.selected,
    required this.draw,
    required this.pulse,
    required this.animatePulse,
    required this.ink,
    required this.card,
    required this.label,
    required this.startLabel,
  });

  final List<double?> slots;
  final UsualRange? band;
  final Color color, ink, card;
  final int? selected;
  final double draw, pulse;
  final bool animatePulse;
  final TextStyle label;
  final String startLabel;

  @override
  void paint(Canvas canvas, Size size) {
    final vals = [for (final v in slots) ?v];
    if (vals.isEmpty) return;
    var lo = vals.reduce(math.min), hi = vals.reduce(math.max);
    final b = band;
    if (b != null) {
      lo = math.min(lo, b.lo);
      hi = math.max(hi, b.hi);
    }
    final room = (hi - lo) == 0 ? 1.0 : (hi - lo) * .12;
    lo -= room;
    hi += room;
    final w = size.width, h = size.height;
    final base = h - _bottom;
    double x(int i) => slots.length == 1
        ? w / 2
        : _pad + i * (w - 2 * _pad) / (slots.length - 1);
    double y(double v) => base - (v - lo) / (hi - lo) * (base - _top);

    // Your usual range, shaded behind the line.
    if (b != null) {
      final r = RRect.fromLTRBR(
        _pad,
        y(b.hi),
        w - _pad,
        y(b.lo),
        const Radius.circular(8),
      );
      canvas.drawRRect(r, Paint()..color = color.withValues(alpha: .16));
      _text(
        canvas,
        'YOUR USUAL RANGE',
        Offset(w - _pad - 4, y(b.lo) - 6),
        right: true,
        up: true,
      );
    }

    // Runs of consecutive readings; gaps are bridged with a dashed line.
    final runs = <List<int>>[];
    for (var i = 0; i < slots.length; i++) {
      if (slots[i] == null) continue;
      if (runs.isNotEmpty && runs.last.last == i - 1) {
        runs.last.add(i);
      } else {
        runs.add([i]);
      }
    }
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final dash = Paint()
      ..color = color.withValues(alpha: .55)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    final solid = Path(), fill = Path();
    for (final r in runs) {
      if (r.length == 1) {
        canvas.drawCircle(
          Offset(x(r.first), y(slots[r.first]!)),
          2.5,
          Paint()..color = color,
        );
        continue;
      }
      final path = Path()..moveTo(x(r.first), y(slots[r.first]!));
      for (final i in r.skip(1)) {
        path.lineTo(x(i), y(slots[i]!));
      }
      solid.addPath(path, Offset.zero);
      fill
        ..moveTo(x(r.first), base)
        ..lineTo(x(r.first), y(slots[r.first]!));
      for (final i in r.skip(1)) {
        fill.lineTo(x(i), y(slots[i]!));
      }
      fill
        ..lineTo(x(r.last), base)
        ..close();
    }
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, 0, w * draw, h));
    canvas.drawPath(
      fill,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color.withValues(alpha: .30), color.withValues(alpha: 0)],
        ).createShader(Rect.fromLTWH(0, _top, w, base - _top)),
    );
    for (final PathMetric m in solid.computeMetrics()) {
      canvas.drawPath(m.extractPath(0, m.length), line);
    }
    for (var k = 0; k + 1 < runs.length; k++) {
      _dashed(
        canvas,
        Offset(x(runs[k].last), y(slots[runs[k].last]!)),
        Offset(x(runs[k + 1].first), y(slots[runs[k + 1].first]!)),
        dash,
      );
    }
    canvas.restore();

    // The 'now' point pulses (2.4 s loop); still under reduce motion.
    final lastI = slots.lastIndexWhere((v) => v != null);
    if (lastI == slots.length - 1) {
      final c = Offset(x(lastI), y(slots[lastI]!));
      final t = animatePulse ? math.sin(pulse * math.pi) : 0.0;
      canvas.drawCircle(
        c,
        4 + 5 * t,
        Paint()..color = color.withValues(alpha: 1 - .8 * t),
      );
      canvas.drawCircle(c, 4, Paint()..color = color);
    }

    final s = selected;
    if (s != null && s >= 0 && s < slots.length && slots[s] != null) {
      final cx = x(s);
      _dashed(
        canvas,
        Offset(cx, 10),
        Offset(cx, base),
        Paint()
          ..color = ink.withValues(alpha: .25)
          ..strokeWidth = 1.5,
        on: 3,
        off: 4,
      );
      final c = Offset(cx, y(slots[s]!));
      canvas.drawCircle(c, 6, Paint()..color = card);
      canvas.drawCircle(
        c,
        6,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3,
      );
    }
    _text(canvas, startLabel, Offset(_pad, h - 6), up: true);
    _text(canvas, 'TODAY', Offset(w - _pad, h - 6), right: true, up: true);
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
    bool right = false,
    bool up = false,
  }) {
    if (t.isEmpty) return;
    final tp = TextPainter(
      text: TextSpan(text: t, style: label),
      textDirection: TextDirection.ltr,
    )..layout();
    canvas.drawLabel(tp, at, right: right, up: up);
  }

  @override
  bool shouldRepaint(_TrendPainter o) =>
      !identical(o.slots, slots) ||
      o.band != band ||
      o.selected != selected ||
      o.draw != draw ||
      o.pulse != pulse ||
      o.color != color ||
      o.animatePulse != animatePulse ||
      o.startLabel != startLabel;
}

extension on Canvas {
  void drawLabel(
    TextPainter tp,
    Offset at, {
    required bool right,
    required bool up,
  }) => tp.paint(
    this,
    Offset(right ? at.dx - tp.width : at.dx, up ? at.dy - tp.height : at.dy),
  );
}

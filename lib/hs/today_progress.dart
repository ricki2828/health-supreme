// Today, layout A (spec v2.1 section 10): the Progress score, a two-tone
// sentence, an inset week grid with a white today pill, and one row per part
// with a draw-on sparkline. Everything is drawn from [HsProgressView]; the
// widget never reads the repository (the host below does).
library;

import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';

import '../ui2/screens/home_screen.dart' show denseDays, repoOf, valuesOf;
import '../ui2/revision.dart';
import '../ui2/screens/metric_detail.dart' show MetricData;
import '../ui2/theme.dart';
import '../ui2/trend.dart' show usualRangeFor;
import 'progress_inputs.dart';
import 'progress_view.dart';
import 'trend_chart.dart' show hsMonoLabel;

const Color _inkCard = Color(0xFF111318),
    _inkSoft = Color(0xFF7B808C),
    _soft = Color(0xFF9A9EA8);
const Color _lime = Color(0xFFC6F24E);

/// Text variants of the part colours (spec section 5), for kickers on white.
const Map<String, Color> _kicker = {
  'recovery': Color(0xFF7A5FD6),
  'load': Color(0xFF557800),
  'health': Color(0xFF12799F),
};
const Map<String, Color> _fill = {
  'recovery': Color(0xFFB79CFF),
  'load': Color(0xFFC6F24E),
  'health': Color(0xFF6FD6FF),
};
const Map<String, Color> _line = {
  'recovery': Color(0xFF7A5FD6),
  'load': Color(0xFF557800),
  'health': Color(0xFF12799F),
};

class HsTodayProgress extends StatefulWidget {
  const HsTodayProgress({super.key, required this.view});
  final HsProgressView view;

  @override
  State<HsTodayProgress> createState() => _HsTodayProgressState();
}

class _HsTodayProgressState extends State<HsTodayProgress>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _c.value = 1; // reduce motion: the final state at once
    } else if (!_started) {
      _started = true;
      _c.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  /// 0..1 over the part of the timeline from [a] to [b].
  double _t(double a, double b, [Curve curve = Curves.easeOutCubic]) =>
      curve.transform(((_c.value - a) / (b - a)).clamp(0.0, 1.0));

  Widget _enter(int i, Widget child) {
    final t = _t(i * .08, i * .08 + .33);
    return Opacity(
      opacity: t,
      child: Transform.translate(offset: Offset(0, 10 * (1 - t)), child: child),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = P.of(context);
    final v = widget.view;
    return AnimatedBuilder(
      animation: _c,
      builder: (c, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _enter(0, _hero(p, v)),
          const SizedBox(height: S.x3),
          _enter(1, _parts(p, v)),
        ],
      ),
    );
  }

  BoxDecoration _card(P p) => BoxDecoration(
    color: p.card,
    borderRadius: BorderRadius.circular(28),
    boxShadow: kLedgerShadowCard,
  );

  Widget _hero(P p, HsProgressView v) {
    // Today's number, else the last real one: muted, aged, never with a delta.
    final old = v.progress.score == null ? v.last : null;
    final of = old ?? v.progress;
    final score = of.score;
    final shown = score == null ? null : (score * _t(0, .6)).round();
    final age = old == null ? null : _age(v.lastDaysAgo!);
    final d = old == null ? v.delta : null;
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 22),
      decoration: _card(p),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: Text('PROGRESS', style: hsMonoLabel(p.ink3))),
              Text(_dateLine(v.today), style: hsMonoLabel(p.ink3)),
            ],
          ),
          const SizedBox(height: S.x2),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Semantics(
                    label: score == null
                        ? 'Progress, no number yet'
                        : 'Progress $score out of 100'
                              '${age == null ? '' : ', $age'}',
                    child: ExcludeSemantics(
                      child: Text(
                        shown?.toString() ?? '–',
                        style: F.n48.copyWith(
                          fontSize: 104,
                          height: .92,
                          fontWeight: FontWeight.w800,
                          color: shown == null || old != null ? p.ink3 : p.ink,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (d != null) ...[const SizedBox(width: 10), _chip(p, d)],
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '${age == null ? '' : '${age.toUpperCase()} · '}'
            '${of.parts} OF ${of.of} PARTS',
            style: hsMonoLabel(p.ink3),
          ),
          const SizedBox(height: S.x3),
          _sentence(p, v),
          const SizedBox(height: 16),
          _grid(v),
        ],
      ),
    );
  }

  String _age(int days) => days == 1 ? 'yesterday' : '$days days ago';

  String _dateLine(DateTime d) {
    const wd = ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'];
    const mo = [
      'JAN',
      'FEB',
      'MAR',
      'APR',
      'MAY',
      'JUN',
      'JUL',
      'AUG',
      'SEP',
      'OCT',
      'NOV',
      'DEC',
    ];
    return '${wd[d.weekday - 1]} ${d.day} ${mo[d.month - 1]}';
  }

  Widget _chip(P p, int d) => Container(
    padding: const EdgeInsets.fromLTRB(7, 5, 11, 5),
    decoration: BoxDecoration(
      color: _lime,
      borderRadius: BorderRadius.circular(999),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          d < 0
              ? Icons.keyboard_arrow_down_rounded
              : Icons.keyboard_arrow_up_rounded,
          size: 18,
          color: const Color(0xFF14161B),
        ),
        Text(
          d == 0 ? '0' : (d > 0 ? '+$d' : '–${d.abs()}'),
          style: F.n24.copyWith(fontSize: 17, color: const Color(0xFF14161B)),
        ),
      ],
    ),
  );

  Widget _sentence(P p, HsProgressView v) {
    final base = TextStyle(
      fontFamily: '.SF Pro Text',
      fontFamilyFallback: const ['Schibsted Grotesk', 'Manrope'],
      fontSize: 22,
      height: 1.28,
      letterSpacing: -.2,
    );
    return Text.rich(
      TextSpan(
        children: [
          for (final s in v.sentence) ...[
            if (s.dot != null)
              // A glyph, not a widget: a WidgetSpan can be left at the end of a line,
              // away from its words. The no-break space keeps dot and word together.
              TextSpan(
                text: '\u25CF\u00A0',
                style: base.copyWith(color: Color(s.dot!), fontSize: 20),
              ),
            TextSpan(
              text: s.text,
              style: base.copyWith(
                fontWeight: s.key ? FontWeight.w600 : FontWeight.w500,
                color: s.key ? p.ink : _soft,
              ),
            ),
          ],
        ],
      ),
    );
  }

  // The inset ink card: at most one per screen (spec section 10).
  Widget _grid(HsProgressView v) {
    const rowH = 38.0, headH = 26.0, labelW = 76.0, countW = 46.0;
    return Container(
      decoration: BoxDecoration(
        color: _inkCard,
        borderRadius: BorderRadius.circular(22),
      ),
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
      child: LayoutBuilder(
        builder: (c, box) {
          final col = (box.maxWidth - labelW - countW) / 7;
          final height = headH + rowH * v.grid.length;
          return SizedBox(
            height: height,
            child: Stack(
              children: [
                // Today: a white pill, 36 wide, full height, cutting through the grid.
                Positioned(
                  left: labelW + col * 6 + col / 2 - 18,
                  top: 0,
                  bottom: 0,
                  width: 36,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(18),
                    ),
                  ),
                ),
                Column(
                  children: [
                    SizedBox(
                      height: headH,
                      child: Row(
                        children: [
                          const SizedBox(width: labelW),
                          for (var i = 0; i < 7; i++)
                            SizedBox(
                              width: col,
                              child: Center(
                                child: Text(
                                  v.weekdays[i],
                                  style: hsMonoLabel(
                                    i == 6 ? const Color(0xFF14161B) : _inkSoft,
                                  ),
                                ),
                              ),
                            ),
                          const SizedBox(width: countW),
                        ],
                      ),
                    ),
                    for (final r in v.grid)
                      SizedBox(
                        height: rowH,
                        child: Row(
                          children: [
                            SizedBox(
                              width: labelW,
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  r.label,
                                  maxLines: 1,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ),
                            for (var i = 0; i < 7; i++)
                              SizedBox(
                                width: col,
                                child: Center(
                                  child: r.days[i]
                                      ? Container(
                                          width: 20,
                                          height: 20,
                                          decoration: BoxDecoration(
                                            color: Color(r.fill),
                                            shape: BoxShape.circle,
                                          ),
                                        )
                                      : Container(
                                          width: 20,
                                          height: 20,
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            border: Border.all(
                                              color: i == 6
                                                  ? const Color(0xFFC9CCD3)
                                                  : const Color(0xFF3B3F4A),
                                              width: 2,
                                            ),
                                          ),
                                        ),
                                ),
                              ),
                            SizedBox(
                              width: countW,
                              child: Align(
                                alignment: Alignment.centerRight,
                                child: Text.rich(
                                  TextSpan(
                                    children: [
                                      TextSpan(
                                        text: '${r.count}',
                                        style: F.n24.copyWith(
                                          fontSize: 20,
                                          color: Colors.white,
                                        ),
                                      ),
                                      TextSpan(
                                        text: '/7',
                                        style: F.cap.copyWith(
                                          fontSize: 12,
                                          color: _inkSoft,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _parts(P p, HsProgressView v) => Container(
    padding: const EdgeInsets.all(18),
    decoration: _card(p),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'WHAT MAKES THE ${v.progress.score ?? '–'}',
          style: hsMonoLabel(p.ink3),
        ),
        const SizedBox(height: 6),
        for (var i = 0; i < v.rows.length; i++) _row(p, v.rows[i], i),
      ],
    ),
  );

  Widget _row(P p, HsPartRow r, int i) {
    final s = r.score;
    final frac = s == null ? 0.0 : (s / 100).clamp(0.0, 1.0);
    final grow = _t(.1 + i * .06, .75 + i * .06);
    final draw = _t(.2 + i * .06, .85 + i * .06, Curves.easeOut);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 11),
      decoration: i == 0
          ? null
          : BoxDecoration(
              border: Border(top: BorderSide(color: p.line)),
            ),
      child: Row(
        children: [
          SizedBox(
            width: 86,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(r.label.toUpperCase(), style: hsMonoLabel(_kicker[r.id]!)),
                const SizedBox(height: 4),
                Text(
                  s == null ? '–' : s.round().toString(),
                  style: F.n34.copyWith(fontSize: 30, color: p.ink),
                ),
              ],
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: Container(
                    height: 10,
                    color: p.card2,
                    alignment: Alignment.centerLeft,
                    child: FractionallySizedBox(
                      widthFactor: frac * grow,
                      child: Container(color: _fill[r.id]),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(r.sub, style: F.cap.copyWith(fontSize: 12, color: p.ink2)),
              ],
            ),
          ),
          const SizedBox(width: 12),
          CustomPaint(
            size: const Size(54, 26),
            painter: _Spark(r.spark, _line[r.id]!, draw),
          ),
        ],
      ),
    );
  }
}

class _Spark extends CustomPainter {
  _Spark(this.v, this.color, this.t);
  final List<double?> v;
  final Color color;
  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    final vals = [for (final x in v) ?x];
    if (vals.length < 2) return;
    final lo = vals.reduce(math.min), hi = vals.reduce(math.max);
    final span = hi - lo == 0 ? 1.0 : hi - lo;
    Offset at(int i) => Offset(
      i * size.width / (v.length - 1),
      size.height - 3 - (v[i]! - lo) / span * (size.height - 6),
    );
    final path = Path();
    var pen = false;
    for (var i = 0; i < v.length; i++) {
      if (v[i] == null) {
        pen = false;
        continue;
      }
      final o = at(i);
      pen ? path.lineTo(o.dx, o.dy) : path.moveTo(o.dx, o.dy);
      pen = true;
    }
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, 0, size.width * t, size.height));
    canvas.drawPath(path, paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Spark o) =>
      o.t != t || o.color != color || !identical(o.v, v);
}

/// The stored series behind Progress; null without a repository.
Future<HsProgressSeries?> hsReadProgressSeries(BuildContext context) async {
  final repo = repoOf(context);
  if (repo == null) return null;
  final failed = <String>{};
  Future<(List<double?>, MetricData?)> one(String key) async {
    try {
      final d = await MetricData.load(repo, key);
      // Far back, so "the last real number" is not cut off at a few weeks.
      return (denseDays(d.series, 400), d);
    } catch (_) {
      failed.add(key);
      return (const <double?>[], null);
    }
  }

  final [rec, strain, rhr, hrv, sleep] = await Future.wait([
    for (final k in ['readiness', 'strain', 'resting_hr', 'hrv', 'sleep'])
      one(k),
  ]);
  return HsProgressSeries(
    failed: failed,
    recovery: rec.$1,
    strain: strain.$1,
    rhr: rhr.$1,
    hrv: hrv.$1,
    sleepMin: sleep.$1,
    rhrBand: rhr.$2 == null
        ? null
        : usualRangeFor(
            'resting_hr',
            valuesOf(rhr.$2!.series),
            rhr.$2!.baselines,
          ),
    hrvBand: hrv.$2 == null
        ? null
        : usualRangeFor('hrv', valuesOf(hrv.$2!.series), hrv.$2!.baselines),
  );
}

/// Loads the stored series and shows the card, or nothing while there is
/// nothing to show. The numbers come only from what the hub already stores.
class HsTodayProgressHost extends StatefulWidget {
  const HsTodayProgressHost({super.key, this.series, this.loader});

  /// For tests and goldens.
  final HsProgressSeries? series;

  /// For tests: stands in for the repository read.
  final Future<HsProgressSeries?> Function()? loader;

  @override
  State<HsTodayProgressHost> createState() => _HsTodayProgressHostState();
}

class _HsTodayProgressHostState extends State<HsTodayProgressHost>
    with RevisionReload {
  HsProgressSeries? _s;

  /// When the shown series was read, and when the newest read was asked for.
  late DateTime _readAt, _askedAt;
  late final AppLifecycleListener _life;

  @override
  void initState() {
    super.initState();
    _s = widget.series;
    _readAt = _askedAt = clock.now();
    _life = AppLifecycleListener(onResume: reload);
    if (_s == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    }
  }

  @override
  void dispose() {
    _life.dispose();
    super.dispose();
  }

  @override
  bool get revisionReloads => widget.series == null;

  @override
  void reload() {
    if (widget.series == null) _load();
  }

  Future<void> _load() async {
    // A queued frame callback can land after the card has gone.
    if (!mounted) return;
    final token = beginRead(#progress);
    _askedAt = clock.now();
    final at = _askedAt;
    final s = await (widget.loader ?? () => hsReadProgressSeries(context))();
    if (s == null || !stillNewest(#progress, token)) return;
    setState(() {
      _s = s;
      _readAt = at;
    });
  }

  static DateTime _day(DateTime t) => DateTime(t.year, t.month, t.day);

  @override
  Widget build(BuildContext context) {
    final s = _s;
    if (s == null) return const SizedBox.shrink();
    // The slots are dated from the read, so a new day needs a new read.
    final now = clock.now();
    if (widget.series == null && _day(now) != _day(_askedAt)) {
      _askedAt = now;
      WidgetsBinding.instance.addPostFrameCallback((_) => reload());
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: S.x3),
      child: HsTodayProgress(view: hsProgressViewOf(s, _readAt)),
    );
  }
}

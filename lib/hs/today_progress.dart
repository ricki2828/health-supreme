// Today's one hero: the Progress number and one line saying what it means.
// Drawn from [HsProgressView]; the widget never reads the repository (the host
// below does).
library;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';

import '../data/local_repository.dart';
import '../theme/supreme_theme.dart';
import '../ui2/screens/home_screen.dart' show denseDays, repoOf, valuesOf;
import '../ui2/revision.dart';
import '../ui2/screens/metric_detail.dart' show MetricData;
import '../ui2/theme.dart';
import '../ui2/trend.dart' show usualRangeFor;
import 'progress_inputs.dart';
import 'progress_view.dart';
import 'trend_chart.dart' show hsMonoLabel;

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
    duration: const Duration(milliseconds: 900),
  );
  bool _started = false, _open = false;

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

  @override
  Widget build(BuildContext context) {
    final p = P.of(context);
    final v = widget.view;
    final score = v.progress.score;
    final d = v.delta;
    return Container(
      padding: const EdgeInsets.all(SupremeShapes.heroPad),
      decoration: BoxDecoration(
        color: p.dark ? p.card : SupremeColors.healthSoft,
        borderRadius: BorderRadius.circular(SupremeShapes.rLg),
        border: Border.all(color: SupremeColors.health.withValues(alpha: 0.18)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: Text('PROGRESS', style: hsMonoLabel(p.ink2))),
              Text(_dateLine(v.today), style: hsMonoLabel(p.ink2)),
            ],
          ),
          const SizedBox(height: S.x2),
          Row(
            children: [
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Semantics(
                    label: score == null
                        ? 'Progress, no number yet'
                        : 'Progress $score out of 100',
                    child: ExcludeSemantics(
                      child: AnimatedBuilder(
                        animation: _c,
                        builder: (c, _) => Text(
                          score == null
                              ? '—'
                              : '${(score * Curves.easeOutCubic.transform(_c.value)).round()}',
                          style: F.n48.copyWith(
                            fontSize: 104,
                            height: .92,
                            fontWeight: FontWeight.w800,
                            color: p.ink,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (d != null && d != 0) ...[const SizedBox(width: 10), _chip(d)],
            ],
          ),
          const SizedBox(height: S.x3),
          Text(
            v.line,
            style: F.cap.copyWith(
              fontSize: 16,
              height: 1.35,
              fontWeight: FontWeight.w600,
              color: p.ink,
            ),
          ),
          const SizedBox(height: S.x2),
          Semantics(
            button: true,
            expanded: _open,
            child: GestureDetector(
              key: const ValueKey('hs-progress-parts'),
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _open = !_open),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Load and Health',
                        style: F.cap.copyWith(color: p.ink2),
                      ),
                    ),
                    Icon(
                      _open ? Icons.expand_less : Icons.expand_more,
                      color: p.ink2,
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_open) ...[
            _part(p, 'LOAD', v.progress.load, v.loadSub),
            _part(p, 'HEALTH', v.progress.health, v.healthSub),
          ],
        ],
      ),
    );
  }

  Widget _part(P p, String label, double? score, String sub) => Padding(
    padding: const EdgeInsets.only(top: S.x2),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 86,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: hsMonoLabel(p.ink2)),
              Text(
                score == null ? '—' : '${score.round()}',
                style: F.n34.copyWith(fontSize: 30, color: p.ink),
              ),
            ],
          ),
        ),
        Expanded(
          child: Text(sub, style: F.cap.copyWith(color: p.ink2)),
        ),
      ],
    ),
  );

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

  Widget _chip(int d) => Container(
    padding: const EdgeInsets.fromLTRB(7, 5, 11, 5),
    decoration: BoxDecoration(
      color: SupremeColors.glintLime,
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
          color: SupremeColors.ink900,
        ),
        Text(
          d > 0 ? '+$d' : '–${d.abs()}',
          style: F.n24.copyWith(fontSize: 17, color: SupremeColors.ink900),
        ),
      ],
    ),
  );
}

/// The stored series behind Progress; null without a repository.
Future<HsProgressSeries?> hsReadProgressSeries(BuildContext context) async {
  final repo = repoOf(context);
  return repo == null ? null : hsProgressSeriesOf(repo);
}

/// The same read without a screen, for the score sent to the server.
Future<HsProgressSeries> hsProgressSeriesOf(LocalRepository repo) async {
  final failed = <String>{};
  Future<(List<double?>, MetricData?)> one(String key) async {
    try {
      final d = await MetricData.load(repo, key);
      return (denseDays(d.series, 40), d);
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

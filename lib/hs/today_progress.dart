// Today's one hero: the Progress number and one line saying what it means.
// Drawn from [HsProgressView]; the widget never reads the repository (the host
// below does).
library;

import 'dart:async' show Timer;
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:supreme_kit/supreme_kit.dart' show LaneIcons;
import '../ui2/kit_icon.dart';
import 'package:supreme_visuals/supreme_visuals.dart';

import '../data/day_label.dart' show calendarDaysBetween, dayLabelOf, todayLabel;
import '../data/db.dart' show LocalDb;
import '../data/local_repository.dart';
import '../data/series_codec.dart';
import '../theme/hs_visual_look.dart';
import '../theme/supreme_theme.dart';
import '../ui2/sleep_ring_model.dart' show SleepStageMin;
import '../ui2/screens/home_screen.dart' show ChartPoint, denseDays, repoOf, valuesOf;
import 'trend_measure.dart' show hsSpanOf;
import '../ui2/revision.dart';
import '../ui2/screens/metric_detail.dart' show MetricData;
import '../ui2/theme.dart';
import '../ui2/trend.dart' show usualRangeFor;
import 'progress_inputs.dart';
import 'caps_text.dart';
import 'progress_view.dart';
import 'simple_parts.dart';
import 'today_usual.dart';
import 'today_usual_view.dart'
    show
        HsHomeToday,
        HsNight,
        HsStrainWeek,
        hsUsualViewOf,
        hsYesterdayName,
        kUsualBandMinDays;
import 'trend_chart.dart' show hsMonoLabel;

class HsTodayProgress extends StatefulWidget {
  const HsTodayProgress({super.key, required this.view, this.night});
  final HsProgressView view;

  /// Where last night stands, as Home has it.
  final HsHomeToday? night;

  @override
  State<HsTodayProgress> createState() => _HsTodayProgressState();
}

class _HsTodayProgressState extends State<HsTodayProgress>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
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

  @override
  Widget build(BuildContext context) {
    final v = widget.view;
    final settling = widget.night?.night == HsNight.settling;
    final score = v.progress.score;
    final d = v.delta;
    const white = Colors.white;
    final look = HsVisualLook.hero(context).copyWith(
      ink: white,
      inkMuted: white,
      rail: white.withValues(alpha: 0.28),
      surface: SupremeColors.progress,
      accent: white,
      ghost: white.withValues(alpha: 0.55),
      neutralSoft: white.withValues(alpha: 0.25),
      label: hsMonoLabel(white),
    );
    return Semantics(
      button: true,
      child: HsHeroCard(
      key: const ValueKey('hs-progress-parts'),
      color: SupremeColors.progress,
      onTap: _parts,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text('PROGRESS', style: hsMonoLabel(white))),
              Semantics(
                label: 'Load and Health',
                child: const LaneGlyph(
                  LaneIcons.chevronRight,
                  size: 20,
                  color: white,
                ),
              ),
            ],
          ),
          const SizedBox(height: S.x2),
          // The chip sits right of the number when it fits, under it when not.
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: S.x3,
            runSpacing: S.x2,
            children: [
              FittedBox(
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
                          color: white,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              // No comparison for a number that can still move, as on the tiles.
              if (d != null && d != 0 && !settling)
                Semantics(
                  label:
                      'Progress ${d > 0 ? 'up' : 'down'} ${d.abs()} on a week ago',
                  child: ExcludeSemantics(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: S.x3,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: SupremeColors.glintLime,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: CapsText(
                        '${d > 0 ? '+$d' : '−${d.abs()}'} vs last week',
                        style: F.cap.copyWith(
                          color: SupremeColors.ink900,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: S.x3),
          CapsText(
            settling && score != null
                ? 'Overnight figures still settling.'
                : v.line,
            style: F.title.copyWith(color: white),
          ),
          if (settling && score != null) ...[
            const SizedBox(height: S.x1),
            Text(v.settlingLine, style: F.body.copyWith(color: white)),
          ],
          if (score != null) ...[
            const SizedBox(height: S.x3),
            UsualBandRange(
              value: score.toDouble(),
              low: v.usualLo,
              high: v.usualHi,
              min: 0,
              max: 100,
              building: v.usualAnyScored >= kUsualBandMinDays
                  ? null
                  : 'Building usual · ${v.usualHave}/$kUsualBandMinDays',
              look: look,
              semanticLabel: v.usualLo == null
                  ? 'Progress $score, building your usual'
                  : 'Progress $score; your usual is ${v.usualLo!.round()} to ${v.usualHi!.round()}',
            ),
            if (v.usualLo != null)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                // The band above reads the figures out once, in its label.
                child: ExcludeSemantics(
                  child: SizedBox(
                    width: double.infinity,
                    child: Text(
                      'Usual ${v.usualLo!.round()}–${v.usualHi!.round()}',
                      style: F.cap.copyWith(color: white),
                    ),
                  ),
                ),
              ),
          ],
          if (settling && v.yesterday != null)
            Text(
              '${hsYesterdayName(v.today)} ${v.yesterday}',
              style: F.cap.copyWith(color: white, fontWeight: FontWeight.w700),
            ),
          if (settling) ...[
            Divider(color: white.withValues(alpha: 0.35), height: S.x5),
            HsNightMark(
              night: HsNight.settling,
              text: widget.night!.settlingLine,
              style: F.cap.copyWith(color: white, fontWeight: FontWeight.w700),
            ),
          ],
        ],
      ),
      ),
    );
  }

  /// What the number is made of: Load and Health, and how many parts scored.
  /// These left the card itself; a tap on the card opens them.
  Future<void> _parts() => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    sheetAnimationStyle: sheetMotion(context),
    builder: (c) {
      final p = P.of(c);
      final v = widget.view;
      return SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(S.x5, 0, S.x5, S.x5),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Load and Health', style: F.title.copyWith(color: p.ink)),
              Text(
                '${v.progress.parts} of ${v.progress.of} parts scored',
                style: F.cap.copyWith(color: p.ink2),
              ),
              _part(p, 'LOAD', v.progress.load, v.loadSub),
              _part(p, 'HEALTH', v.progress.health, v.healthSub),
            ],
          ),
        ),
      );
    },
  );

  Widget _part(P p, String label, double? score, String sub) => Padding(
    padding: const EdgeInsets.only(top: S.x4),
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
        Expanded(child: Text(sub, style: F.body.copyWith(color: p.ink))),
      ],
    ),
  );
}

/// The stored series behind Progress; null without a repository.
Future<HsProgressSeries?> hsReadProgressSeries(
  BuildContext context, {
  int? days = kHsScoreDays,
}) async {
  final repo = repoOf(context);
  return repo == null ? null : hsProgressSeriesOf(repo, days: days);
}

/// The read the server's score is made from: [hsProgressSeriesOf] over the days
/// that may be sent ([LocalDb.ownDayIds]) and nothing else. The usual ranges and
/// today's pinned recovery must come from such a day too: on the phone they fall
/// back to the newest day there is, imported or held (D3).
Future<HsProgressSeries> hsServerProgressSeries(LocalRepository repo) async {
  final own = await LocalDb.ownDayIds();
  final today = todayLabel();
  final pinned = own.contains(today) && !await LocalDb.headlinePinIsOwn();
  return hsProgressSeriesOf(
    repo,
    onlyDays: own,
    baselines: (await _ownBaselines(own, today),),
    todayRecovery: pinned
        ? ((await LocalDb.dayResult(today))?['readiness'] as num?)?.toDouble()
        : null,
  );
}

/// The baselines the phone's own fallback would pick (today's row, else the
/// newest night, else the newest day), chosen among [own] alone.
Future<Map<String, dynamic>?> _ownBaselines(Set<String> own, String today) async {
  Map<String, dynamic>? newest;
  for (final id in (own.toList()..sort((a, b) => b.compareTo(a))).take(14)) {
    final b = SeriesCodec.decodePayloadJson(
        (await LocalDb.dayResult(id))?['payload_json']);
    final found = b?['baselines'];
    if (b == null || found is! Map) continue;
    final baselines = found.cast<String, dynamic>();
    final sleep = b['sleep'];
    final acct = sleep is Map ? sleep['accounting'] : null;
    final value = acct is Map ? acct['value'] : null;
    if (id == today || (value is Map && value['tst_sec'] != null)) {
      return baselines;
    }
    newest ??= baselines;
  }
  return newest;
}

/// The score sent to the server reads this many days, and so does Progress.
/// Today's tiles read the whole history ([days] null), like the trend page.
const int kHsScoreDays = 40;

/// The same read without a screen, for the score sent to the server.
/// [days] is 40 for the score sent to the server; null reads every stored day
/// (at least 40), the way the trend page does, so a past day or a long gap says
/// what the trend page says.
///
/// [excludeDays] are day labels left out of every series; with [onlyDays] every
/// other day is. [baselines] replaces the bundle the usual ranges are read from
/// (a record, so "none" is an answer), and [todayRecovery] today's recovery: see
/// [hsServerProgressSeries].
Future<HsProgressSeries> hsProgressSeriesOf(
  LocalRepository repo, {
  int? days = kHsScoreDays,
  Set<String> excludeDays = const {},
  Set<String>? onlyDays,
  (Map<String, dynamic>?,)? baselines,
  double? todayRecovery,
}) async {
  final today = todayLabel();
  final failed = <String>{};
  Future<(List<double?>, MetricData?, List<ChartPoint>)> one(String key) async {
    try {
      final d = await MetricData.load(repo, key);
      // Another vendor's imported nights are not the band's own: not slots here
      // (WHOOP import PR 2), and the days a caller excludes are not read either
      // (PR 3). The span still counts the imported stretch, so its slots stay
      // empty rather than the history shrinking.
      String dayOf(ChartPoint p) =>
          dayLabelOf(DateTime.fromMillisecondsSinceEpoch(p.t * 1000));
      List<ChartPoint> keep(List<ChartPoint> xs) =>
          excludeDays.isEmpty && onlyDays == null
              ? xs
              : [
                  for (final p in xs)
                    if (!excludeDays.contains(dayOf(p)) &&
                        (onlyDays?.contains(dayOf(p)) ?? true))
                      key == 'readiness' &&
                              todayRecovery != null &&
                              dayOf(p) == today
                          ? (t: p.t, v: todayRecovery)
                          : p,
                ];
      final pts = keep(d.ownSeries);
      final span = hsSpanOf(keep(d.series));
      final n = days ?? (span > kHsScoreDays ? span : kHsScoreDays);
      return (denseDays(pts, n), d, pts);
    } catch (_) {
      failed.add(key);
      return (const <double?>[], null, const <ChartPoint>[]);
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
            valuesOf(rhr.$3),
            baselines == null ? rhr.$2!.baselines : baselines.$1,
          ),
    hrvBand: hrv.$2 == null
        ? null
        : usualRangeFor('hrv', valuesOf(hrv.$3),
            baselines == null ? hrv.$2!.baselines : baselines.$1),
  );
}

/// Loads the stored series and shows the card, or nothing while there is
/// nothing to show. The numbers come only from what the hub already stores.
class HsTodayProgressHost extends StatefulWidget {
  const HsTodayProgressHost({
    super.key,
    this.series,
    this.loader,
    this.stages,
    this.onOpen,
    this.onWeek,
    this.today,
    this.home,
    this.onFallback,
    this.back = 0,
  });

  /// Whole days before today this screen is showing: the tiles and the week
  /// are that day's, and there is no Progress hero (none is stored for it).
  final int back;

  /// Today's recovery and sleep as Home's loader has them.
  final HsHomeToday? home;

  /// Told when the usual grid cannot stand in for the old rings and the
  /// resting-HR tile: the read finished with nothing (null, thrown, or no
  /// reading ever). Measures that failed one by one keep their tiles, which say
  /// so.
  /// False while the read is still going, so a slow read does not flash them.
  final ValueChanged<bool>? onFallback;

  /// The day the series ends on, injected only by tests and goldens.
  final DateTime? today;

  /// Last night's stages, for the sleep tile's belt.
  final SleepStageMin? stages;

  /// What a tile of the usual grid opens (Today passes its detail screens).
  final HsUsualOpen? onOpen;

  /// Told the week's strain when it changes (null while there is none), for
  /// the "Strain, last 7 days" door's line under the tiles.
  final ValueChanged<HsStrainWeek?>? onWeek;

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

  /// Redraws once when "final from 07:30" has come.
  Timer? _due;

  void _waitForDue() {
    _due?.cancel();
    _due = null;
    final h = widget.home, at = h?.settlesAt;
    if (h?.settlesText == null || at == null || h!.now != null) return;
    _due = Timer(
      at.difference(clock.now()) + const Duration(seconds: 1),
      () => setState(() {}),
    );
  }
  bool _done = false;

  /// Null until the first build, so the first computed answer is always told
  /// (a Today that comes back from a past day starts with a stale Home).
  bool? _needFallback;
  String? _toldWeek;
  bool _toldAny = false;

  @override
  void initState() {
    super.initState();
    _s = widget.series;
    _done = _s != null;
    _readAt = _askedAt = clock.now();
    _life = AppLifecycleListener(onResume: reload);
    _waitForDue();
    if (_s == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    }
  }

  @override
  void didUpdateWidget(HsTodayProgressHost old) {
    super.didUpdateWidget(old);
    // A new day answers afresh, even with the same words: the screen cleared
    // the old day's week when it switched.
    if (old.back != widget.back) _toldAny = false;
    _waitForDue();
  }

  @override
  void dispose() {
    _due?.cancel();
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
    HsProgressSeries? s;
    try {
      s =
          await (widget.loader ??
              () => hsReadProgressSeries(context, days: null))();
    } catch (_) {
      s = null;
    }
    if (!mounted || !stillNewest(#progress, token)) return;
    setState(() {
      _done = true;
      // A read that came back empty keeps what was shown: it is the last
      // good read, and the grid said so when it was drawn.
      if (s != null) {
        final passed = _s == null ? 0 : calendarDaysBetween(_readAt, at);
        _s = s.keepingFailed(_s, daysPassed: passed < 0 ? 0 : passed);
        _readAt = at;
      }
    });
  }

  static DateTime _day(DateTime t) => DateTime(t.year, t.month, t.day);

  @override
  Widget build(BuildContext context) {
    // The tiles read the whole history up to the day shown, as the trend page
    // does; only Progress (and the score) read its newest 40 days.
    // [widget.back] counts from today, the lists end on the day of the read:
    // past midnight those differ until a new read lands.
    final late = widget.series != null || widget.today != null
        ? 0
        : math.max(0, calendarDaysBetween(_readAt, clock.now()));
    final s = _s?.padded(late).endingBack(widget.back);
    final dayNow =
        widget.today ??
        DateTime(_readAt.year, _readAt.month, _readAt.day + late);
    final today = widget.back == 0
        ? dayNow
        : DateTime(dayNow.year, dayNow.month, dayNow.day - widget.back);
    final need =
        _done &&
        (s == null || hsUsualViewOf(s, today, home: widget.home).isEmpty);
    if (need != _needFallback) {
      _needFallback = need;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => mounted ? widget.onFallback?.call(need) : null,
      );
    }
    final week = s == null
        ? null
        : hsUsualViewOf(s, today, home: widget.home).week;
    final told = week == null
        ? null
        : '${week.weekText}|${week.usualText}|${week.building}';
    if (!_toldAny || told != _toldWeek) {
      _toldAny = true;
      _toldWeek = told;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => mounted ? widget.onWeek?.call(week) : null,
      );
    }
    if (s == null) return const SizedBox.shrink();
    // The slots are dated from the read, so a new day needs a new read.
    final now = clock.now();
    if (widget.series == null && _day(now) != _day(_askedAt)) {
      _askedAt = now;
      WidgetsBinding.instance.addPostFrameCallback((_) => reload());
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.back == 0)
          Padding(
            padding: const EdgeInsets.only(bottom: S.x3),
            child: HsTodayProgress(
              view: hsProgressViewOf(s.lastDays(kHsScoreDays), today),
              night: widget.home,
            ),
          ),
        HsTodayUsualGrid(
          series: s,
          today: today,
          home: widget.home,
          stages: widget.stages,
          onOpen: widget.onOpen,
        ),
      ],
    );
  }
}

// The Sleep page of Health Supreme: last night (or the day's), the stages, the
// last two weeks, FIX TIMES and NAPS, and a short list of doors. The tab and
// the page a past day opens are this one widget. Everything the old screen held
// is still there, behind "More about this night" (SleepDetail, unchanged).
// Reads and corrections are the old screen's: this file only lays them out.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart' as pc;
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

import '../data/day_label.dart' show calendarDaysBetween;
import '../l10n/app_localizations.dart';
import '../state/app_state.dart';
import '../theme/supreme_theme.dart';
import '../theme/theme_switcher.dart' show themedRoute;
import '../ui2/guides/help_entry.dart';
import '../ui2/profile/alarm.dart';
import '../ui2/profile/profile.dart' show ProfileAvatar;
import '../ui2/screens/circadian_detail.dart';
import '../ui2/screens/home_screen.dart'
    show ChartPoint, denseDays, go, hm, prettyDay, repoOf, clockOfTs;
import '../ui2/screens/metric_detail.dart' show chooseDay, detailScaffold;
import '../ui2/screens/naps.dart';
import '../ui2/screens/sleep_detail.dart';
import '../ui2/screens/wellness_screen.dart';
import '../ui2/ui2.dart';
import 'caps_text.dart';
import 'simple_parts.dart';
import 'sleep_card.dart';
import 'trend_chart.dart';
import 'trend_page.dart' show HsTrendPage;
import 'trend_rule.dart';

/// The four stage colours, defined once (strip and bars use only these).
const Map<SleepStage, Color> kSleepStageColors = {
  SleepStage.deep: Color(0xFF1B3FA0),
  SleepStage.light: Color(0xFF7FA4F2),
  SleepStage.rem: Color(0xFF6D3FE0),
  SleepStage.awake: Color(0xFFE86A1C),
};

/// How many nights the chart draws.
const int kSleepChartNights = 14;

/// The usual night as the trend rule has it, and the last two weeks, worked out
/// once for one displayed night.
class HsSleepView {
  HsSleepView(List<ChartPoint> series, String day, this.tonightMin) {
    final asOf = DateTime.tryParse(day) ?? pc.clock.now();
    var len = kSleepChartNights;
    for (final p in series) {
      final behind = calendarDaysBetween(
        DateTime.fromMillisecondsSinceEpoch(p.t * 1000),
        asOf,
      );
      if (behind + 1 > len) len = behind + 1;
    }
    full = denseDays(series, len, asOf: asOf);
    const step = 1.0; // one minute, as the trend rule shows sleep
    final from = full.length - kSleepChartNights;
    final readings = trendReadings(full, from: from, step: step);
    line = [for (final r in readings) r.headline];
    bands = [for (final r in readings) r.usual];
    raw = full.sublist(from);
    usual = readings.last.usual;
    final t = tonightMin;
    if (usual != null && t != null) {
      final v = trendVerdictOf(t, usual!, step: step);
      side = v.side;
      steps = v.steps;
    }
    progress = trendUsualProgress(full, full.length - 1);
  }

  /// The night on screen, in minutes (null when there is none).
  final double? tonightMin;

  /// Every night from the first record to the day, one slot a calendar day.
  late final List<double?> full;

  /// The last [kSleepChartNights] nights: each night, the 7-night line, the band.
  late final List<double?> raw, line;
  late final List<TrendBand?> bands;

  /// Your usual night at this day (the trend rule's band), or null.
  late final TrendBand? usual;

  /// This one night against the usual, in whole minutes (null: no verdict).
  TrendSide? side;
  int steps = 0;
  late final ({int soFar, bool fresh}) progress;

  int get recorded => raw.where((v) => v != null).length;
}

/// A run of one stage in the strip; [stage] null is time nobody watched.
typedef HsStripRun = ({SleepStage? stage, int columns});

/// The night's per-column stages as runs of equal stage.
List<HsStripRun> hsStripRuns(List<SleepStage?> stages) {
  final out = <HsStripRun>[];
  for (final s in stages) {
    if (out.isNotEmpty && out.last.stage == s) {
      out[out.length - 1] = (stage: s, columns: out.last.columns + 1);
    } else {
      out.add((stage: s, columns: 1));
    }
  }
  return out;
}

class HsSleepPage extends StatefulWidget {
  const HsSleepPage({
    super.key,
    this.day,
    this.embedded = false,
    this.data,
    this.loader,
  });

  /// The night to open; null follows the newest.
  final String? day;

  /// The tab's root (avatar in the header) rather than a pushed page (back).
  final bool embedded;

  /// Fixed data (goldens, tests): shown as given, never re-read.
  final SleepData? data;

  /// The read, for tests. Defaults to the repository's.
  final Future<SleepData> Function(String? want)? loader;

  @override
  State<HsSleepPage> createState() => _HsSleepPageState();
}

class _HsSleepPageState extends State<HsSleepPage>
    with RevisionReload, WidgetsBindingObserver {
  /// The night on screen, only ever for [_day] (or the newest when null).
  SleepData? _d;

  /// The last good read of any day: its day list steers the day bar.
  SleepData? _nav;
  String? _day;
  bool _loading = true;
  bool _failed = false;

  int _stamp = _dayNow();

  static int _dayNow() {
    final n = pc.clock.now();
    return n.year * 10000 + n.month * 100 + n.day;
  }

  @override
  bool get revisionReloads => widget.data == null;

  @override
  void reload() => _load();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    sleepCorrectionFailures.addListener(_failuresChanged);
    _day = widget.day;
    if (widget.data != null) {
      _d = _nav = widget.data;
      _loading = false;
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    _armMidnight();
  }

  Timer? _midnight;

  /// The day turns while the page is open and nothing rebuilds it: read again.
  void _armMidnight() {
    _midnight?.cancel();
    final now = pc.clock.now();
    final next = DateTime(now.year, now.month, now.day + 1);
    _midnight = Timer(next.difference(now) + const Duration(seconds: 1), () {
      if (!mounted) return;
      if (_dayNow() != _stamp) {
        _stamp = _dayNow();
        _load();
      }
      _armMidnight();
    });
  }

  @override
  void didUpdateWidget(HsSleepPage old) {
    super.didUpdateWidget(old);
    // Fixed data handed in anew (a golden, a test) replaces what is drawn.
    if (widget.data != null && !identical(widget.data, old.data)) {
      _d = _nav = widget.data;
      _loading = false;
      _failed = false;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    sleepCorrectionFailures.removeListener(_failuresChanged);
    _midnight?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && widget.data == null && mounted) {
      _stamp = _dayNow();
      _load();
      // The timer stood still while the phone slept.
      _armMidnight();
    }
  }

  /// Days whose correction is being worked out again from here.
  final Set<String> _retrying = {};

  /// Try again on a correction that was saved but not worked out: runs the
  /// re-analysis of that night as a correction does (health export included),
  /// once at a time per night, and says so if it fails again. The store is
  /// updated whether or not this page is still open.
  Future<void> _retryCorrection(String day) async {
    if (!_retrying.add(day)) return;
    setState(() {});
    final app = context.read<AppState>();
    final ticket = sleepCorrectionFailures.begin(day, clearNote: false);
    var ok = false;
    try {
      ok = await app.reanalyzeNight(day);
    } catch (_) {
      ok = false;
    }
    if (ok) {
      sleepCorrectionFailures.took(day, ticket);
    } else {
      sleepCorrectionFailures.fail(day, ticket, kSleepNotReworked);
    }
    _retrying.remove(day);
    if (!mounted) return;
    setState(() {});
    await _load();
  }

  /// The night this page pinned for a page it opened, until it lets go.
  String? _pinned;

  /// Pages opened from here and not yet closed.
  int _open = 0;

  /// Let go of a pin this page set, once nothing is owed for that night: the
  /// tab then follows the newest night again.
  void _unpin() {
    final pin = _pinned;
    if (pin == null || _open > 0 || sleepCorrectionFailures.value.containsKey(pin)) return;
    _pinned = null;
    if (_day != pin) return;
    _day = null;
    final latest = (_d ?? _nav)?.latestDay;
    if (latest != null && latest != pin) _load();
  }

  void _failuresChanged() {
    if (!mounted) return;
    setState(() {});
    if (!_failed) _unpin();
  }

  Future<void> _load() async {
    if (!mounted || widget.data != null) return;
    final custom = widget.loader;
    final repo = custom == null ? repoOf(context) : null;
    if (custom == null && repo == null) {
      setState(() => _loading = false);
      return;
    }
    final token = beginRead(#sleep);
    final want = _day;
    try {
      final d = await (custom != null
          ? custom(want)
          : SleepData.load(repo!, want: want, guard: true));
      if (!stillNewest(#sleep, token)) return;
      setState(() {
        _d = d;
        _nav = d;
        _loading = false;
        _failed = false;
        _stamp = _dayNow();
      });
      _unpin();
    } catch (_) {
      if (!stillNewest(#sleep, token)) return;
      // The night already drawn (same day) stays; only the note and the retry
      // say the read failed.
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  void _retry() {
    setState(() {
      _loading = _d == null;
      _failed = false;
    });
    _load();
  }

  /// Another night: nothing of the night left is kept on screen.
  void _goDay(String day) {
    _pinned = null;
    setState(() {
      _day = day == (_d ?? _nav)?.latestDay ? null : day;
      _d = null;
      _loading = true;
      _failed = false;
    });
    _load();
  }

  /// A page opened over this one may have corrected the night. The night is
  /// pinned while it is open (a Not sleep can change which night is newest),
  /// and let go again once it is the newest night.
  Future<void> _push(Widget w, {String? pin}) async {
    // Only a pin set here is let go of here.
    if (pin != null && _day == null) {
      _day = pin;
      _pinned = pin;
    }
    _open++;
    try {
      await Navigator.of(
        context,
      ).push(themedRoute<void>((_) => w, name: w.runtimeType.toString()));
    } finally {
      _open--;
    }
    if (!mounted) return;
    await _load();
    if (mounted && !_failed) _unpin();
  }

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final l = AppLocalizations.of(c);
    if (widget.data == null && _dayNow() != _stamp) {
      _stamp = _dayNow();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _load();
      });
    }
    final nav = _d ?? _nav;
    final shown = _d?.day ?? _day ?? nav?.latestDay;
    final body = <Widget>[
      if (widget.embedded)
        ScreenTitle(
          l?.sleepDetailNavTitle ?? 'Sleep',
          trailing: const ProfileAvatar(accent: C.domSleep),
        )
      else
        NavBar(
          l?.sleepDetailNavTitle ?? 'Sleep',
          onBack: () => Navigator.of(c).maybePop(),
        ),
      if (shown != null) _dayBar(c, p, l, shown, nav?.days ?? const []),
      const SizedBox(height: S.x1),
      ..._content(c, p, l, shown),
    ];
    final list = RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(S.x4, S.x2, S.x4, S.x16),
        children: body,
      ),
    );
    if (widget.embedded) return list;
    return Scaffold(
      backgroundColor: p.bg,
      body: SafeArea(child: list),
    );
  }

  // ── day bar, as on Today ──
  Widget _dayBar(
    BuildContext c,
    P p,
    AppLocalizations? l,
    String shown,
    List<String> days,
  ) {
    final i = days.indexOf(shown);
    final older = days.length < 2
        ? null
        : (i < 0 ? days.first : (i + 1 < days.length ? days[i + 1] : null));
    final newer = i > 0 ? days[i - 1] : null;
    Widget arrow(IconData icon, String label, String? to, Key key) =>
        IconButton(
          key: key,
          tooltip: label,
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          padding: EdgeInsets.zero,
          icon: Icon(icon, size: 22, color: to == null ? p.ink3 : p.ink),
          onPressed: to == null ? null : () => _goDay(to),
        );
    final label = prettyDay(shown, l);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (days.length >= 2)
          arrow(
            LucideIcons.chevronLeft,
            l?.metricDetailPreviousDay ?? 'Previous day',
            older,
            const ValueKey('hs-sleep-day-back'),
          ),
        Flexible(
          child: days.length < 2
              ? Text(label, style: F.cap.copyWith(color: p.ink3))
              : TextButton(
                  key: const ValueKey('hs-sleep-day-pick'),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    foregroundColor: p.ink2,
                    padding: const EdgeInsets.symmetric(horizontal: S.x2),
                  ),
                  onPressed: () async {
                    final picked = await chooseDay(c, days, shown);
                    if (picked != null && picked != shown && mounted) {
                      _goDay(picked);
                    }
                  },
                  child: Text(label, style: F.cap.copyWith(color: p.ink2)),
                ),
        ),
        if (days.length >= 2 && newer != null)
          arrow(
            LucideIcons.chevronRight,
            l?.metricDetailNextDay ?? 'Next day',
            newer,
            const ValueKey('hs-sleep-day-forward'),
          ),
      ],
    );
  }

  List<Widget> _content(
    BuildContext c,
    P p,
    AppLocalizations? l,
    String? shown,
  ) {
    final d = _d;
    if (d == null) {
      if (_loading) {
        return const [
          SizedBox(height: S.x8),
          Center(child: CircularProgressIndicator()),
        ];
      }
      if (_failed) {
        return [
          StatusCard(
            shown == null
                ? (l?.wellnessLoadFailedTitle ?? 'This could not be read')
                : (l?.homeDayLoadFailedTitle(prettyDay(shown, l)) ??
                      '${prettyDay(shown, l)} could not be read'),
            l?.homeLoadFailedBody ??
                'The stored day failed to load. Nothing was deleted — this is a '
                    'read that went wrong, not missing data.',
            fix: l?.homeTryAgain ?? 'Try again',
            icon: LucideIcons.databaseZap,
            onFix: _retry,
          ),
        ];
      }
    }
    final data = d ?? const SleepData();
    return [
      if (_failed) _refreshFailed(p, l),
      if (shown != null && sleepCorrectionFailures.value[shown] != null)
        _correctionFailed(p, l, shown, sleepCorrectionFailures.value[shown]!),
      if (data.hasNight)
        ..._night(c, p, l, data)
      else
        ..._noNight(c, p, l, data),
      ..._actions(c, p, data),
      const SizedBox(height: S.x4),
      _doors(c, l, data),
      if (widget.embedded) const HelpEntry(topic: GuideTopic.sleep),
    ];
  }

  /// A correction that did not take, with a way to try it again.
  Widget _correctionFailed(P p, AppLocalizations? l, String day, String why) =>
      Container(
        key: const ValueKey('hs-sleep-correction-failed'),
        margin: const EdgeInsets.only(bottom: S.x3),
        padding: const EdgeInsets.all(S.x3),
        decoration: _card(p),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l?.sleepDetailCorrectionFailedTitle ??
                  'That correction has not been applied',
              style: F.body.copyWith(color: p.ink, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: S.x1),
            Text(why, style: F.body.copyWith(color: p.ink)),
            _retrying.contains(day)
                ? Text(
                    'Working the night out again…',
                    key: const ValueKey('hs-sleep-correction-working'),
                    style: F.cap.copyWith(color: p.ink3),
                  )
                : TextButton(
                    key: const ValueKey('hs-sleep-correction-retry'),
                    style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                    onPressed: sleepCorrectionCanRetry(why)
                        ? () => _retryCorrection(day)
                        : () => sleepCorrectionFailures.clear(day),
                    child: Text(
                      sleepCorrectionCanRetry(why)
                          ? l?.homeTryAgain ?? 'Try again'
                          : 'OK',
                    ),
                  ),
          ],
        ),
      );

  Widget _refreshFailed(P p, AppLocalizations? l) => Container(
    key: const ValueKey('hs-sleep-refresh-failed'),
    margin: const EdgeInsets.only(bottom: S.x3),
    padding: const EdgeInsets.all(S.x3),
    decoration: _card(p),
    child: Row(
      children: [
        Expanded(
          child: Text(
            'Couldn’t refresh this night. What you see may be old.',
            style: F.body.copyWith(color: p.ink),
          ),
        ),
        TextButton(
          onPressed: _retry,
          style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
          child: Text(l?.homeTryAgain ?? 'Try again'),
        ),
      ],
    ),
  );

  // ── a night ──
  List<Widget> _night(BuildContext c, P p, AppLocalizations? l, SleepData d) {
    final n = d.night;
    final tst = (n['duration_min'] as num?)?.toDouble();
    final view = d.day == null ? null : HsSleepView(d.tstSeries, d.day!, tst);
    return [
      _hero(c, p, l, d, view),
      const SizedBox(height: S.x3),
      _stages(c, p, l, n),
      const SizedBox(height: S.x3),
      _chart(c, p, view, failed: d.sideFailed.contains('sleep')),
    ];
  }

  bool _isLastNight(SleepData d) {
    final day = DateTime.tryParse(d.day ?? '');
    if (day == null) return true;
    return calendarDaysBetween(day, pc.clock.now()) <= 0;
  }

  Widget _hero(
    BuildContext c,
    P p,
    AppLocalizations? l,
    SleepData d,
    HsSleepView? view,
  ) {
    final n = d.night;
    final tst = (n['duration_min'] as num?)?.toDouble();
    final kickerText = _isLastNight(d)
        ? 'LAST NIGHT'
        : 'NIGHT OF ${prettyDay(d.day, l).toUpperCase()}';
    final kickerWords = _isLastNight(d)
        ? 'Last night'
        : 'Night of ${prettyDay(d.day, l)}';
    final String verdict;
    final String say;
    final m = HsSleepMeasure.format;
    final u = view?.usual;
    final seriesFailed = d.sideFailed.contains('sleep');
    if (tst == null || view == null) {
      verdict = '';
      say = '';
    } else if (seriesFailed) {
      verdict = 'USUAL NOT READ';
      say = 'Couldn’t read your other nights, so there is no usual to compare with.';
    } else if (u == null) {
      verdict = 'BUILDING YOUR USUAL';
      say = view.progress.fresh
          ? 'Your usual night appears after $kHsSleepUsualAfter nights. '
                '${view.progress.soFar} so far.'
          : 'Not enough nights before this one for a usual.';
    } else {
      final range = '${m(u.lo)} to ${m(u.hi)}';
      switch (view.side!) {
        case TrendSide.inside:
          verdict = 'A USUAL NIGHT';
          say = 'Your usual night is $range.';
        case TrendSide.below:
          verdict = 'SHORTER THAN USUAL';
          say = '${hm(view.steps)} under your usual night, $range.';
        case TrendSide.above:
          verdict = 'LONGER THAN USUAL';
          say = '${hm(view.steps)} over your usual night, $range.';
      }
    }
    final from = clockOfTs(n['onset_ts'] as num?);
    final to = clockOfTs(n['wake_ts'] as num?);
    final eff = n['efficiency'] as num?;
    final inBed = n['in_bed_min'] as num?;
    final unobserved = d.unobservedMin;
    final partlyWatched = inBed != null && unobserved != null && unobserved > 0;
    final times = [
      if (from.isNotEmpty && to.isNotEmpty) '$from to $to.',
      if (eff != null && !d.sideFailed.contains('unobserved_min'))
        'Asleep ${(eff * 100).round()}% of the time '
            '${partlyWatched ? 'we watched' : 'in bed'}.',
    ].join(' ');
    final allDay = n['total_asleep_min'] as num?;
    final other = sleepOtherMinutes(n['periods']);
    final otherLine = allDay != null && other >= 15
        ? (l?.sleepDetailOtherSleep(hm(other), hm(allDay)) ??
              'Plus ${hm(other)} of other sleep, ${hm(allDay)} in all')
        : null;
    final source = (n['sleep_source'] as String?) ?? 'auto';
    final notes = <String>[
      if (d.provisional && d.day == d.latestDay)
        l?.homeOvernightBuilding ?? 'Last night is still being worked out.',
      if (d.heldOver != null && d.day == d.heldOver)
        l?.homeNothingTodayBody(prettyDay(d.heldOver, l)) ??
            'Last scored night: ${prettyDay(d.heldOver, l)}.',
      if (source == 'manual' || source == 'confirmed')
        l?.sleepDetailWindowMine ?? 'You set this window'
      else if (source == 'auto_fallback')
        l?.sleepDetailWindowFallback ??
            'This window was inferred from heart rate'
      else if (source == 'vendor_staged')
        l?.sleepDetailStagedByRing ?? 'Staged by your device',
    ];
    // The night in its real order, or no strip: totals alone are not a night.
    final runs = hsStripRuns(d.stages);
    final colors = kSleepStageColors;
    const white = Colors.white;
    final spoken = [
      '$kickerWords, ${hm(tst)} asleep.',
      if (verdict.isNotEmpty)
        '${verdict[0]}${verdict.substring(1).toLowerCase()}.',
      if (say.isNotEmpty) say,
      if (times.isNotEmpty) times,
      ?otherLine,
      ...notes,
    ].join(' ');
    return HsHeroCard(
      key: const ValueKey('hs-sleep-hero'),
      color: SupremeColors.sleep,
      semanticLabel: spoken,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(kickerText, style: hsMonoLabel(white)),
          const SizedBox(height: S.x2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: _figure(
              hm(tst),
              F.n48.copyWith(fontSize: 72, height: .95, color: white),
            ),
          ),
          if (verdict.isNotEmpty) ...[
            const SizedBox(height: S.x1),
            CapsText(
              verdict,
              style: F.n34.copyWith(fontSize: 30, height: 1.05, color: white),
            ),
          ],
          if (say.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(say, style: F.body.copyWith(color: white, height: 1.4)),
          ],
          if (times.isNotEmpty) ...[
            const SizedBox(height: S.x2),
            Text(times, style: F.body.copyWith(color: white, height: 1.4)),
          ],
          if (otherLine != null) ...[
            const SizedBox(height: S.x2),
            Text(otherLine, style: F.body.copyWith(color: white, height: 1.4)),
          ],
          for (final note in notes) ...[
            const SizedBox(height: S.x2),
            Text(note, style: F.cap.copyWith(color: white, height: 1.4)),
          ],
          if (runs.isNotEmpty) ...[
            const SizedBox(height: S.x4),
            ExcludeSemantics(
              child: Container(
                height: 38,
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: CustomPaint(
                  key: const ValueKey('hs-sleep-strip'),
                  size: Size.infinite,
                  painter: _StripPainter(runs, colors, p.card2),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Hours and minutes on one line, the minutes mark small.
  static Widget _figure(String text, TextStyle style) {
    final m = RegExp(r'^(.*h.*\d)m$').firstMatch(text);
    if (m == null) {
      return Text(text, style: style, maxLines: 1, softWrap: false);
    }
    return Text.rich(
      TextSpan(
        style: style,
        children: [
          TextSpan(text: m[1]),
          TextSpan(
            text: 'm',
            style: style.copyWith(fontSize: (style.fontSize ?? 72) * 0.5),
          ),
        ],
      ),
      maxLines: 1,
      softWrap: false,
    );
  }

  // ── stages ──
  Widget _stages(
    BuildContext c,
    P p,
    AppLocalizations? l,
    Map<String, dynamic> n,
  ) {
    final rows = sleepStageRows(n);
    if (rows.isEmpty) {
      return StatusCard(
        l?.sleepDetailNoStageSplitTitle ?? 'No stage split for this night',
        l?.sleepDetailNoStageSplitBody ??
            'No beat timing across the whole window.',
        icon: LucideIcons.chartNoAxesColumn,
      );
    }
    const cols = kSleepStageColors;
    final total = rows.fold<double>(0, (a, r) => a + r.minutes);
    final big = MediaQuery.textScalerOf(c).scale(10) / 10 > 1.15;
    final vendor = n['sleep_source'] == 'vendor_staged';
    Widget bar(SleepStageRow r) => ExcludeSemantics(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: SizedBox(
          height: 12,
          child: Stack(
            children: [
              Positioned.fill(child: ColoredBox(color: p.card2)),
              FractionallySizedBox(
                alignment: Alignment.centerLeft,
                widthFactor: total <= 0
                    ? 0
                    : (r.minutes / total).clamp(0.0, 1.0),
                heightFactor: 1,
                child: ColoredBox(
                  key: ValueKey('hs-sleep-bar-${r.stage.name}'),
                  color: cols[r.stage]!,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    Widget row(SleepStageRow r) {
      final name = Text(r.stage.label(l), style: F.body.copyWith(color: p.ink));
      final value = Text(
        r.text,
        textAlign: TextAlign.end,
        maxLines: 1,
        softWrap: false,
        style: F.body.copyWith(color: p.ink, fontWeight: FontWeight.w800),
      );
      return Semantics(
        container: true,
        label: '${r.stage.label(l)}, ${r.text}',
        excludeSemantics: true,
        child: Padding(
          padding: const EdgeInsets.only(bottom: S.x2),
          child: big
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(child: name),
                        const SizedBox(width: S.x2),
                        value,
                      ],
                    ),
                    const SizedBox(height: 4),
                    bar(r),
                  ],
                )
              : Row(
                  children: [
                    SizedBox(width: 52, child: name),
                    const SizedBox(width: S.x2),
                    Expanded(child: bar(r)),
                    const SizedBox(width: S.x2),
                    SizedBox(
                      width: 124,
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: value,
                      ),
                    ),
                  ],
                ),
        ),
      );
    }

    return Container(
      key: const ValueKey('hs-sleep-stages'),
      width: double.infinity,
      padding: const EdgeInsets.all(S.x4),
      decoration: _card(p),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('STAGES', style: hsMonoLabel(p.ink3)),
          const SizedBox(height: S.x3),
          for (final r in rows) row(r),
          Text(
            vendor
                ? 'Stages come from your device.'
                : 'Stages are estimates, so each is a range.',
            style: F.cap.copyWith(color: p.ink3),
          ),
        ],
      ),
    );
  }

  // ── last 14 nights ──
  Widget _chart(BuildContext c, P p, HsSleepView? v, {bool failed = false}) {
    final color = SupremeColors.sleep;
    if (failed) {
      return Container(
        key: const ValueKey('hs-sleep-chart-failed'),
        width: double.infinity,
        padding: const EdgeInsets.all(S.x4),
        decoration: _card(p),
        child: Row(
          children: [
            Expanded(
              child: Text(
                'Couldn’t read the last $kSleepChartNights nights.',
                style: F.body.copyWith(color: p.ink),
              ),
            ),
            TextButton(
              onPressed: _retry,
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              child: const Text('Try again'),
            ),
          ],
        ),
      );
    }
    final recorded = v?.recorded ?? 0;
    final last = v?.raw.last;
    final spoken = v == null || recorded == 0
        ? 'Last $kSleepChartNights nights of sleep, no nights recorded.'
        : 'Last $kSleepChartNights nights of sleep, $recorded recorded'
              '${last == null ? '' : ', the latest ${hm(last)}'}.';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(S.x4, S.x2, S.x4, S.x4),
      decoration: _card(p),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'LAST $kSleepChartNights NIGHTS',
                  style: hsMonoLabel(p.ink3),
                ),
              ),
              TextButton(
                key: const ValueKey('hs-sleep-trend'),
                style: TextButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  foregroundColor: p.ink,
                  padding: const EdgeInsets.symmetric(horizontal: S.x2),
                ),
                onPressed: () => go(c, const HsTrendPage(metricKey: 'sleep')),
                child: Text(
                  'See trend ›',
                  style: F.body.copyWith(
                    color: p.ink,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          if (v == null || recorded == 0)
            Text(
              'No nights to draw yet.',
              style: F.body.copyWith(color: p.ink2),
            )
          else
            Semantics(
              container: true,
              label: spoken,
              excludeSemantics: true,
              child: HsTrendChart(
                key: const ValueKey('hs-sleep-chart'),
                raw: v.raw,
                line: v.line,
                bands: v.bands,
                color: color,
                onFlood: false,
                compact: true,
                height: 64,
              ),
            ),
        ],
      ),
    );
  }

  // ── no night ──
  List<Widget> _noNight(BuildContext c, P p, AppLocalizations? l, SleepData d) {
    final n = d.night;
    final rejected = (n['sleep_source'] as String?) == 'rejected';
    final nap = sleepOtherMinutes(n['periods']);
    return [
      StatusCard(
        rejected
            ? (l?.sleepDetailRejectedTitle ?? 'Marked as not sleep')
            : (l?.sleepDetailNoNightTitle ?? 'No night to show'),
        rejected
            ? (l?.sleepDetailRejectedBody ??
                  'You told us this stretch was not sleep, so nothing is '
                      'scored for it.')
            : (sleepUserWindowEmpty(n, l) ??
                  sleepAutoNightUnrecorded(n, l) ??
                  l?.sleepDetailNoNightBody ??
                  'No stretch of band recordings long enough to score.'),
        fix: rejected
            ? ''
            : (l?.sleepDetailNoNightFix ??
                  'Wear your device overnight and sync in the morning'),
        icon: LucideIcons.moon,
      ),
      if (nap >= 15) ...[
        const SizedBox(height: S.x3),
        Text(
          'Naps this day: ${hm(nap)} asleep.',
          key: const ValueKey('hs-sleep-nap-total'),
          style: F.body.copyWith(color: p.ink),
        ),
      ],
    ];
  }

  // ── FIX TIMES / NAPS ──
  List<Widget> _actions(BuildContext c, P p, SleepData d) {
    final day = d.day;
    if (day == null) return const [];
    final rejected = (d.night['sleep_source'] as String?) == 'rejected';
    // The first button names what this night needs: take back a Not sleep,
    // add a night the band missed, or fix the times of a night.
    final (label, start) = d.hasNight
        ? ('Fix times', null)
        : rejected
        ? ('Undo', 'undo')
        : ('I was asleep', 'asleep');
    Widget pill(String label, Key key, VoidCallback onTap) => Expanded(
      child: Material(
        color: p.card,
        shape: StadiumBorder(side: BorderSide(color: p.line)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: key,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: S.x2,
                  vertical: S.x2,
                ),
                child: CapsText(
                  label,
                  textAlign: TextAlign.center,
                  style: F.title.copyWith(fontSize: 20, color: p.ink),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return [
      const SizedBox(height: S.x3),
      Row(
        children: [
          pill(
            label,
            const ValueKey('hs-sleep-fix'),
            () => _push(
              SleepDetail(day: day, view: SleepView.fix, start: start),
              pin: day,
            ),
          ),
          const SizedBox(width: S.x3),
          pill(
            'Naps',
            const ValueKey('hs-sleep-naps'),
            () => _push(NapsScreen(day: day)),
          ),
        ],
      ),
    ];
  }

  // ── doors ──
  Widget _doors(BuildContext c, AppLocalizations? l, SleepData d) {
    final day = d.day;
    final latest = !_failed && d.isLatestNight;
    return HsDoorList(
      doors: [
        if (latest)
          HsDoor(
            key: const ValueKey('hs-sleep-door-plan'),
            title: 'Sleep plan',
            sub: 'Need, debt and bedtime for tonight',
            onTap: () => go(c, const HsSleepPlanPage()),
          ),
        if (_hasBand(c))
          HsDoor(
            key: const ValueKey('hs-sleep-door-alarm'),
            title: l?.settingsAlarmRowTitle ?? 'Alarm',
            sub:
                l?.settingsAlarmRowSub ??
                'Buzzes on your wrist, on the band’s own clock',
            onTap: () => go(c, const AlarmScreen()),
          ),
        HsDoor(
          key: const ValueKey('hs-sleep-door-clock'),
          title: l?.healthBodyClockTitle ?? 'Body clock',
          sub:
              l?.healthChronotypeJetlagRegularity ??
              'Natural bedtime, weekend shift and schedule consistency',
          onTap: () => go(c, const CircadianDetail()),
        ),
        if (day != null && d.hasNight)
          HsDoor(
            key: const ValueKey('hs-sleep-door-more'),
            title: 'More about this night',
            sub: 'The night through, signals, compare, notes',
            onTap: () => go(
              c,
              SleepDetail(
                day: day,
                view: SleepView.full,
                footer: const [HsSleepSection(detail: true)],
              ),
            ),
          ),
      ],
    );
  }
}

/// The sleep plan (need, debt, bedtime) on a page of its own.
class HsSleepPlanPage extends StatelessWidget {
  const HsSleepPlanPage({super.key});

  @override
  Widget build(BuildContext c) => detailScaffold(c, 'Your sleep plan', [
    // Last night is the page this one was opened from.
    WellnessScreen(
      sleepPlanOnly: true,
      onSeeLastNight: () => Navigator.of(c).maybePop(),
    ),
  ]);
}

/// A band is paired, or there is no AppState above (gallery, goldens).
bool _hasBand(BuildContext c) {
  try {
    return c.select<AppState, bool>((a) => a.isPaired);
  } catch (_) {
    return true;
  }
}

BoxDecoration _card(P p) => BoxDecoration(
  color: p.card,
  borderRadius: BorderRadius.circular(20),
  border: Border.all(color: p.line),
);

/// Nights before the usual night first appears (the trend rule's own count).
const int kHsSleepUsualAfter = kTrendHeadlineNights + kTrendUsualMin;

/// How sleep is written (hours and minutes), the same as the trend page.
class HsSleepMeasure {
  static String format(double v) => hm(v);
}

class _StripPainter extends CustomPainter {
  _StripPainter(this.runs, this.colors, this.gap);
  final List<HsStripRun> runs;
  final Map<SleepStage, Color> colors;
  final Color gap;

  @override
  void paint(Canvas canvas, Size size) {
    final total = runs.fold<int>(0, (a, r) => a + r.columns);
    if (total == 0) return;
    var x = 0.0;
    for (final r in runs) {
      final w = size.width * r.columns / total;
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(x, 0, math.max(w, 1), size.height),
        const Radius.circular(3),
      );
      canvas.drawRRect(
        rect,
        Paint()..color = r.stage == null ? gap : colors[r.stage]!,
      );
      x += w;
    }
  }

  @override
  bool shouldRepaint(_StripPainter old) => true;
}

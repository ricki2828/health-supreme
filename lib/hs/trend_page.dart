// The trend page (spec v2.1 section 10) for the five measures: HRV, resting
// heart rate, sleep, recovery and breathing. One solid-colour card holds the
// number, the verdict and the chart; the rule behind all of it is
// trend_rule.dart, and nothing here changes a score, a finding or a stored
// baseline. A missing night is a dash and a dashed gap, never a zero.
library;

import 'package:clock/clock.dart' as pc;
import 'package:openstrap_analytics/onehz.dart'
    show readinessCompositeMinBaseline, readinessCompositeMinInputs;
import 'package:flutter/material.dart';
import 'package:supreme_kit/supreme_kit.dart' show LaneIcons;
import '../ui2/kit_icon.dart';

import '../hs_flags.dart';
import '../l10n/date_text.dart' show dateCodeOf, localizedDate;
import '../theme/supreme_theme.dart';
import '../ui2/revision.dart';
import '../ui2/screens/home_screen.dart' show go, repoOf;
import '../ui2/screens/metric_detail.dart'
    show MetricData, MetricDetail, specOf;
import '../ui2/screens/readiness_detail.dart' show ReadinessDetail;
import '../ui2/screens/sleep_detail.dart' show SleepDetail;
import '../ui2/loading_cards.dart';
import '../ui2/theme.dart';
import 'caps_text.dart';
import 'dual_horizon.dart';
import 'today_usual_view.dart' show HsUsualKey;
import 'trend_chart.dart';
import 'trend_measure.dart';
import 'trend_rule.dart';
import 'trend_segments.dart';

/// The read behind the page, by measure key. Tests and goldens pass their own.
typedef HsTrendLoader = Future<MetricData> Function(String key);

BoxDecoration _card(P p) => BoxDecoration(
  color: p.card,
  borderRadius: BorderRadius.circular(20),
  border: Border.all(color: p.line),
);

class HsTrendPage extends StatefulWidget {
  /// [data] is for tests and goldens: measure key to its nights. Live, each
  /// measure is read from the repository the first time its pill is on.
  const HsTrendPage({
    super.key,
    this.metricKey = 'hrv',
    this.data,
    this.seed,
    this.loader,
    this.onTick,
  });

  final String metricKey;

  /// Fixed nights (tests, goldens): shown as given, never re-read.
  final Map<String, MetricData>? data;

  /// Nights already read (the list hands its own over): shown at once, then
  /// re-read when a new sync lands or the day turns, like any live page.
  final Map<String, MetricData>? seed;
  final HsTrendLoader? loader;
  final VoidCallback? onTick;

  @override
  State<HsTrendPage> createState() => _HsTrendPageState();
}

class _HsTrendPageState extends State<HsTrendPage>
    with RevisionReload, WidgetsBindingObserver {
  late String _key = kHsTrendKeys.contains(widget.metricKey)
      ? widget.metricKey
      : 'hrv';
  final Map<String, MetricData> _data = {};
  final Set<String> _failed = {}, _loading = {};

  /// Seeded from the list: shown at once, but read again on open.
  final Set<String> _stale = {};

  /// Bumped at every re-read of the whole page (a sync, a new day). A read
  /// that started under an older one is dropped, whichever measure it is for.
  int _gen = 0;
  int _range = -1; // -1 = the default

  /// A range the user picked from the calendar, first and last night; null
  /// until they do. It is the "Custom" button's range, and drives the same
  /// chart as the presets.
  DateTimeRange? _custom;

  /// Draw the 90-night average over the line. Off: just the nights and the
  /// 7-night line, as before.
  bool _avg90 = false;
  int? _pick;
  String? _msg;

  final Map<String, GlobalKey> _pillKeys = {
    for (final k in kHsTrendKeys) k: GlobalKey(),
  };

  /// The calendar day this page's reading was worked out for.
  late int _day = _dayNow();

  static int _dayNow() {
    final n = pc.clock.now();
    return n.year * 10000 + n.month * 100 + n.day;
  }

  @override
  bool get revisionReloads => widget.data == null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _data.addAll(widget.seed ?? const {});
    if (widget.data == null) _stale.addAll(widget.seed?.keys ?? const []);
    _data.addAll(widget.data ?? const {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _ensure(_key);
      _showPill();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Back from the background: the day may have turned.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkDay();
  }

  void _checkDay() {
    if (!mounted || _dayNow() == _day) return;
    _day = _dayNow();
    if (revisionReloads) {
      reload();
    } else {
      setState(() {});
    }
  }

  /// Keep the selected pill whole on screen (Recovery and Breathing sit past
  /// the right edge when the row opens at its start).
  void _showPill() {
    final ctx = _pillKeys[_key]?.currentContext;
    if (ctx != null && ctx.mounted) {
      Scrollable.ensureVisible(ctx, alignment: .5, duration: Duration.zero);
    }
  }

  /// A new sync, or the day turned: read again. The page on screen stays until
  /// the new read lands, and the other measures are read when their pill is on.
  @override
  void reload() {
    _day = _dayNow();
    _gen++;
    _loading.clear();
    _stale.clear();
    _data.removeWhere((k, _) => k != _key);
    _failed.clear();
    _load(_key);
  }

  void _ensure(String key) {
    if (!mounted || _loading.contains(key)) return;
    if (_data.containsKey(key) && !_stale.contains(key)) return;
    _load(key);
  }

  Future<void> _load(String key) async {
    final loader = widget.loader;
    final repo = loader == null ? repoOf(context) : null;
    if (loader == null && repo == null) {
      // Nothing to read from: keep what we were given.
      _stale.remove(key);
      if (!_data.containsKey(key)) {
        setState(() => _data[key] = const MetricData());
      }
      return;
    }
    final token = beginRead(key);
    final gen = _gen;
    _stale.remove(key);
    setState(() {
      _failed.remove(key);
      _loading.add(key);
    });
    try {
      final d = loader != null
          ? await loader(key)
          : await MetricData.load(repo!, key);
      if (gen == _gen && stillNewest(key, token)) {
        setState(() {
          _data[key] = d;
          _loading.remove(key);
        });
      }
    } catch (_) {
      if (gen == _gen && stillNewest(key, token)) {
        setState(() {
          _failed.add(key);
          _loading.remove(key);
        });
      }
    }
  }

  void _choose(String key) {
    if (key == _key) return;
    setState(() {
      _key = key;
      _pick = null;
      _msg = null;
    });
    _ensure(key);
    WidgetsBinding.instance.addPostFrameCallback((_) => _showPill());
  }

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final m = HsMeasure.of(_key);
    final d = _data[_key];
    if (_dayNow() != _day) {
      // Open across midnight: the nights move one place along. Re-read live
      // pages; fixed ones just re-work the view for the new day.
      _day = _dayNow();
      if (revisionReloads) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) reload();
        });
      }
    }
    return Scaffold(
      appBar: AppBar(title: const CapsText('Trends')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(S.x4, S.x1, S.x4, S.x8),
        children: [
          _pills(p),
          const SizedBox(height: S.x3),
          if (_failed.contains(_key) && (d == null || d.series.isEmpty))
            ..._noData(c, p, m, 'Couldn’t load ${m.name}.', retry: true)
          else if (d == null)
            const Padding(
              padding: EdgeInsets.only(top: S.x8),
              child: LoadingCards(),
            )
          else if (d.series.isEmpty)
            ..._noData(c, p, m, _emptyText(m))
          else ...[
            // A re-read that failed must not hide the nights already here.
            if (_failed.contains(_key)) ...[
              _note(p, 'Couldn’t refresh ${m.name}. These nights may be old.'),
              _retry(m),
            ],
            ..._body(c, p, m, d),
          ],
        ],
      ),
    );
  }

  Widget _retry(HsMeasure m) => Align(
    alignment: Alignment.centerLeft,
    child: TextButton(
      onPressed: () => _load(m.key),
      child: const Text('Try again'),
    ),
  );

  /// No nights to draw (none yet, or the read failed): the note, a way to try
  /// again when it failed, and the links that do not need a series.
  List<Widget> _noData(
    BuildContext c,
    P p,
    HsMeasure m,
    String text, {
    bool retry = false,
  }) => [
    _note(p, text),
    if (retry) _retry(m),
    const SizedBox(height: S.x3),
    ..._detailLinks(c, p, m),
    Container(
      padding: const EdgeInsets.symmetric(horizontal: S.x4),
      decoration: _card(p),
      child: _row(
        p,
        'All the detail',
        null,
        onTap: () => go(c, MetricDetail(m.key)),
      ),
    ),
  ];

  /// The one extra link a measure has under its number.
  List<Widget> _detailLinks(BuildContext c, P p, HsMeasure m) => [
    if (m.key == 'readiness')
      _linkCard(
        p,
        'What made up last night’s score',
        () => go(c, const ReadinessDetail()),
      ),
    if (m.key == 'sleep')
      _linkCard(p, 'Last night’s sleep', () => go(c, const SleepDetail())),
  ];

  /// Why there is nothing to draw yet, per measure, in what is true of it.
  static String _emptyText(HsMeasure m) => switch (m.key) {
    'readiness' =>
      'No recovery score yet. It needs $readinessCompositeMinBaseline nights '
          'of readings from at least $readinessCompositeMinInputs of HRV, '
          'resting heart rate and breathing.',
    'hrv' =>
      'No HRV yet. It comes from the beat timing recorded overnight, so it '
          'needs a device that records beats.',
    'resting_hr' =>
      'No resting heart rate yet. It comes from the lowest sleeping heart '
          'rate of a night.',
    'sleep' =>
      'No sleep recorded yet. It appears once a night’s sleep is detected.',
    _ =>
      'No breathing rate yet. It comes from the beat timing recorded '
          'overnight, so it needs a device that records beats.',
  };

  Widget _note(P p, String text) => Container(
    padding: const EdgeInsets.all(S.x5),
    decoration: _card(p),
    child: Text(text, style: F.body.copyWith(color: p.ink2)),
  );

  Widget _pills(P p) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      children: [
        for (final k in kHsTrendKeys) ...[
          Semantics(
            key: _pillKeys[k],
            button: true,
            selected: k == _key,
            label: HsMeasure.of(k).name,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _choose(k),
              child: Container(
                constraints: const BoxConstraints(minHeight: S.tap),
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                decoration: BoxDecoration(
                  color: k == _key ? SupremeColors.ink900 : p.card,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  HsMeasure.of(k).name,
                  style: F.cap.copyWith(
                    fontWeight: FontWeight.w700,
                    fontSize: 13.5,
                    color: k == _key ? Colors.white : p.ink,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 7),
        ],
      ],
    ),
  );

  // The view is rebuilt only when the data or the range changes, so a scrub
  // does not redo the rule for every night.
  HsTrendView? _memo;
  MetricData? _memoData;
  String? _memoKey;
  int _memoDays = -1;
  int _memoDay = -1;

  int _memoEnd = -1;

  HsTrendView _viewOf(HsMeasure m, MetricData d, int days, int endBack) {
    if (_memo == null ||
        !identical(_memoData, d) ||
        _memoKey != m.key ||
        _memoDays != days ||
        _memoEnd != endBack ||
        _memoDay != _day) {
      _memoEnd = endBack;
      _memo = HsTrendView(m, d, days, endBack: endBack);
      _memoData = d;
      _memoKey = m.key;
      _memoDays = days;
      _memoDay = _day;
    }
    return _memo!;
  }

  List<Widget> _body(BuildContext c, P p, HsMeasure m, MetricData d) {
    final span = hsSpanOf(d.series);
    final presets = hsRangesFor(span);
    final ranges = [...presets, (label: 'CUSTOM', days: -1, open: span > 7)];
    var ri = _range >= 0 && _range < ranges.length
        ? _range
        : hsDefaultRange(ranges);
    if (!ranges[ri].open) ri = hsDefaultRange(ranges);
    final custom = ri == presets.length && _custom != null;
    if (ri == presets.length && !custom) ri = hsDefaultRange(ranges);
    final today = pc.clock.now();
    final today0 = DateTime(today.year, today.month, today.day);
    // The custom range as days: how far its last night is behind today, and
    // how many nights it covers. Both are limited to the history, so a range
    // picked before an import was deleted cannot reach past the first night.
    final endBack = custom
        ? hsDaysBetween(_custom!.end, today0).clamp(0, span - 1)
        : 0;
    final days = custom
        ? (hsDaysBetween(_custom!.start, today0) - endBack + 1).clamp(
            1,
            span - endBack,
          )
        : (ranges[ri].days == 0 ? span : ranges[ri].days);
    final v = _viewOf(m, d, days, endBack);
    final last = v.days - 1;
    final sel = (_pick != null && _pick! <= last && v.line[_pick!] != null)
        ? _pick!
        : last;
    final r = v.readings[sel];
    return [
      _hero(c, v, r, sel),
      ..._detailLinks(c, p, m),
      HsRangeSegments(
        ranges: ranges,
        on: ri,
        span: span,
        onOpen: (i) {
          if (i == presets.length) {
            _pickCustom(c, span);
            return;
          }
          setState(() {
            _range = i;
            _pick = null;
            _msg = null;
          });
        },
        onLocked: (t) => setState(() => _msg = t),
      ),
      if (custom)
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, S.x3),
          child: Text(
            // From the nights drawn, not the picked dates: the history may
            // have shrunk since, and the line says what the chart shows.
            '${_dateOf(c, v.days - 1 + v.endBack, year: true)}'
            ' to '
            '${_dateOf(c, v.endBack, year: true)}',
            style: F.cap.copyWith(color: p.ink2),
          ),
        ),
      _avgToggle(p),
      if (_msg != null)
        Semantics(
          liveRegion: true,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, S.x3),
            child: Text(_msg!, style: F.cap.copyWith(color: p.ink2)),
          ),
        ),
      _against(p, v),
      _facts(c, p, v),
    ];
  }

  /// Whether the dates for [v] cross a year, so each must say which.
  bool _yearIn(HsTrendView v) {
    final n = pc.clock.now();
    DateTime at(int back) => DateTime(n.year, n.month, n.day - back);
    return hsAxisNeedsYear(at(v.days - 1 + v.endBack), at(v.endBack));
  }

  /// The calendar, limited to the nights the history covers.
  Future<void> _pickCustom(BuildContext c, int span) async {
    final n = pc.clock.now();
    final last = DateTime(n.year, n.month, n.day);
    final first = DateTime(n.year, n.month, n.day - (span - 1));
    final cur = _custom;
    final got = await showDateRangePicker(
      context: c,
      firstDate: first,
      lastDate: last,
      // Only a range still inside the history: the picker asserts on one that
      // is not (an import deleted since it was chosen).
      initialDateRange:
          cur != null && !cur.start.isBefore(first) && !cur.end.isAfter(last)
          ? cur
          : null,
      helpText: 'Choose a range',
    );
    if (got == null || !mounted) return;
    setState(() {
      _custom = got;
      _range = hsRangesFor(span).length;
      _pick = null;
      _msg = null;
    });
  }

  Widget _avgToggle(P p) => MergeSemantics(
    child: InkWell(
      onTap: () => setState(() => _avg90 = !_avg90),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 0, S.x3),
        child: Row(
          children: [
            Expanded(
              child: Text(
                '90-night average line',
                style: F.cap.copyWith(color: p.ink2),
              ),
            ),
            Switch(
              key: const ValueKey('hs-avg90'),
              value: _avg90,
              onChanged: (v) => setState(() => _avg90 = v),
            ),
          ],
        ),
      ),
    ),
  );

  /// The date [back] days before today. The year is written when the range crosses one ([year]).
  String _dateOf(BuildContext c, int back, {bool year = false}) {
    final n = pc.clock.now();
    return localizedDate(
      DateTime(n.year, n.month, n.day - back),
      dateCodeOf(c),
      pattern: year ? 'd MMM yyyy' : 'd MMM',
    );
  }

  /// The distance outside the usual, from the same whole steps that decided
  /// the verdict (so it can never read "0 bpm over").
  static String _diffText(HsMeasure m, TrendReading r, double raw) =>
      m.diff(r.steps == null ? raw : r.steps! * trendStepFor(m.key));

  Widget _hero(BuildContext c, HsTrendView v, TrendReading r, int sel) {
    final m = v.measure;
    final isNow = sel == v.days - 1 && v.endBack == 0;
    final kicker = isNow
        ? 'LAST $kTrendHeadlineNights NIGHTS, AVERAGE'
        : '$kTrendHeadlineNights NIGHTS TO '
              '${_dateOf(c, v.days - 1 - sel + v.endBack, year: _yearIn(v)).toUpperCase()}';
    final String verdict, say;
    final u = r.usual;
    final h = r.headline;
    if (h == null) {
      verdict = 'NOT ENOUGH NIGHTS';
      say =
          'It needs $kTrendHeadlineMin nights in the last $kTrendHeadlineNights.';
    } else if (u == null) {
      verdict = 'BUILDING YOUR USUAL';
      final pr = v.progressAt(sel);
      say = pr.fresh
          ? 'Your usual appears after $kHsUsualAppearsAfter nights. '
                '${pr.soFar} so far.'
          : 'Not enough nights before this one for a usual.';
    } else {
      final range = '${m.format(u.lo)} to ${m.format(u.hi)}';
      switch (r.side!) {
        case TrendSide.inside:
          verdict = 'IN YOUR USUAL';
          say = 'Usual is $range.';
        case TrendSide.below:
          verdict = 'BELOW YOUR USUAL';
          say = '${_diffText(m, r, u.lo - h)} under your usual $range.';
        case TrendSide.above:
          verdict = 'ABOVE YOUR USUAL';
          say = '${_diffText(m, r, h - u.hi)} over your usual $range.';
      }
    }
    const white = Colors.white;
    return Container(
      margin: const EdgeInsets.only(bottom: S.x3),
      padding: const EdgeInsets.all(S.x5),
      decoration: BoxDecoration(
        color: m.color,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(kicker, style: hsMonoLabel(white)),
          const SizedBox(height: S.x2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  h == null ? '–' : m.format(h),
                  style: F.n48.copyWith(
                    fontSize: 64,
                    height: .95,
                    color: white,
                  ),
                ),
                if (h != null && m.unit.isNotEmpty) ...[
                  const SizedBox(width: 5),
                  Text(
                    m.unit,
                    style: F.n48.copyWith(fontSize: 28, color: white),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 4),
          Text(
            verdict,
            style: F.n34.copyWith(fontSize: 30, height: 1, color: white),
          ),
          const SizedBox(height: 6),
          Text(
            say,
            style: F.body.copyWith(fontSize: 15, height: 1.4, color: white),
          ),
          const SizedBox(height: S.x2),
          HsTrendChart(
            raw: v.raw,
            line: v.line,
            bands: v.bands,
            imported: v.imported,
            seams: v.seams,
            color: m.color,
            selected: _pick == null ? null : sel,
            onTick: widget.onTick,
            yLabel: m.axis,
            avg90: _avg90 ? v.avg90 : null,
            endsToday: v.endBack == 0,
            xLabel: (i) =>
                _dateOf(c, v.days - 1 - i + v.endBack, year: _yearIn(v)),
            readingLabel: (i) {
              final date = _dateOf(
                c,
                v.days - 1 - i + v.endBack,
                year: _yearIn(v),
              );
              if (v.line[i] != null) {
                return '$date, ${m.withUnit(v.line[i]!)} average';
              }
              // A night can have its own reading and still no average yet.
              return v.raw[i] != null
                  ? '$date, ${m.withUnit(v.raw[i]!)}. The average needs '
                        '$kTrendHeadlineMin nights.'
                  : '$date, no reading';
            },
            onSelect: (i) => setState(() => _pick = i),
          ),
        ],
      ),
    );
  }

  Widget _linkCard(P p, String label, VoidCallback onTap) => Container(
    margin: const EdgeInsets.only(bottom: S.x3),
    padding: const EdgeInsets.symmetric(horizontal: S.x4),
    decoration: _card(p),
    child: _row(p, label, null, onTap: onTap),
  );

  /// This week against the one before and against your usual, as bars.
  Widget _against(P p, HsTrendView v) {
    final m = v.measure, now = v.now;
    // Not when the latest nights are an import's: the bars would set an
    // import's week beside the band's own quarter.
    final anchor = v.endBack == 0 && !v.imported.last
        ? v.anchorNow
        : const DualHorizon();
    final rows =
        <({String label, String text, double mid, bool dark, Color fill})>[
          if (now.headline != null)
            (
              label: 'Last $kTrendHeadlineNights nights',
              text: m.format(now.headline!),
              mid: now.headline!,
              dark: true,
              fill: SupremeColors.ink900,
            ),
          if (now.previous != null)
            (
              label: '$kTrendHeadlineNights before that',
              text: m.format(now.previous!),
              mid: now.previous!,
              dark: false,
              fill: p.card2,
            ),
          if (now.usual != null)
            (
              label: 'Your usual',
              text: '${m.format(now.usual!.lo)}–${m.format(now.usual!.hi)}',
              mid: (now.usual!.lo + now.usual!.hi) / 2,
              dark: false,
              fill: m.color.withValues(alpha: .13),
            ),
          if (anchor.anchorMedian != null)
            (
              label: '90-day anchor',
              text: m.format(anchor.anchorMedian!),
              mid: anchor.anchorMedian!,
              dark: false,
              fill: p.card2,
            ),
        ];
    if (rows.isEmpty) return const SizedBox.shrink();
    final mids = [for (final r in rows) r.mid];
    final hi = mids.reduce((a, b) => a > b ? a : b);
    final lo0 = mids.reduce((a, b) => a < b ? a : b);
    final lo = lo0 - (hi - lo0) * .9 - .01;
    double width(double v) => (52 + 46 * (v - lo) / (hi - lo)) / 100;
    return Container(
      margin: const EdgeInsets.only(bottom: S.x3),
      padding: const EdgeInsets.all(S.x4),
      decoration: _card(p),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('THIS WEEK AGAINST BEFORE', style: hsMonoLabel(p.ink2)),
          const SizedBox(height: S.x3),
          for (final r in rows)
            Padding(
              padding: const EdgeInsets.only(bottom: 9),
              child: Row(
                children: [
                  SizedBox(
                    width: 112,
                    child: Text(
                      r.label,
                      style: F.cap.copyWith(fontSize: 13.5, color: p.ink),
                    ),
                  ),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: FractionallySizedBox(
                        widthFactor: width(r.mid),
                        child: Container(
                          height: 30,
                          padding: const EdgeInsets.symmetric(horizontal: 9),
                          alignment: Alignment.centerRight,
                          decoration: BoxDecoration(
                            color: r.fill,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              r.text,
                              style: F.n24.copyWith(
                                fontSize: 18,
                                color: r.dark ? Colors.white : p.ink,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (_anchorLine(m, anchor) case final line?)
            Text(line, style: F.cap.copyWith(color: p.ink2)),
        ],
      ),
    );
  }

  /// The quarter-over-quarter reading, in words: how the last week sits
  /// against the 90 nights before it, even when it is inside the 28-night
  /// usual. Null without an anchor (under [kAnchorMin] nights).
  static String? _anchorLine(HsMeasure m, DualHorizon a) {
    final d = a.deltaVsAnchor;
    final side = a.vsAnchor;
    if (d == null || side == null) return null;
    if (side == TrendSide.inside) {
      return 'Inside your 90-day anchor range.';
    }
    // From the median, the figure the bar above shows. A distance that rounds
    // to nothing is inside, not "0 above".
    final step = trendStepFor(m.key);
    final shown = step == 0 ? d.abs() : trendSteps(d.abs(), step) * step;
    if (shown == 0) return 'Inside your 90-day anchor range.';
    return '${m.diff(shown)} ${side == TrendSide.above ? 'above' : 'below'} '
        'your 90-day anchor.';
  }

  Widget _facts(BuildContext c, P p, HsTrendView v) {
    final m = v.measure;
    final last = v.lastNight;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: S.x4, vertical: 4),
      decoration: _card(p),
      child: Column(
        children: [
          _row(
            p,
            v.endBack == 0 ? 'Last night' : 'Last night shown',
            last == null ? '–' : m.withUnit(last),
          ),
          _row(p, 'Nights recorded', '${v.recorded} of ${v.days}', rule: true),
          _row(
            p,
            'How this is worked out',
            null,
            rule: true,
            onTap: () => go(c, _HowPage(m)),
          ),
          _row(
            p,
            'All the detail',
            null,
            rule: true,
            onTap: () => go(c, MetricDetail(m.key)),
          ),
        ],
      ),
    );
  }

  Widget _row(
    P p,
    String label,
    String? value, {
    bool rule = false,
    VoidCallback? onTap,
  }) {
    final row = Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      constraints: const BoxConstraints(minHeight: S.tap + 8),
      decoration: rule
          ? BoxDecoration(
              border: Border(top: BorderSide(color: p.line)),
            )
          : null,
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: F.body.copyWith(color: p.ink)),
          ),
          if (value != null)
            Text(value, style: F.n24.copyWith(fontSize: 20, color: p.ink))
          else
            LaneGlyph(LaneIcons.chevronRight, color: p.ink),
        ],
      ),
    );
    if (onTap == null) return row;
    return Semantics(
      button: true,
      label: label,
      child: InkWell(onTap: onTap, child: row),
    );
  }
}

/// "How this is worked out": the rule in plain words, then the measure's own
/// method as the metric spec states it.
class _HowPage extends StatelessWidget {
  const _HowPage(this.m);
  final HsMeasure m;

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final spec = specOf(m.key);
    final body = F.body.copyWith(color: p.ink, height: 1.45);
    return Scaffold(
      appBar: AppBar(
        title: const FittedBox(
          fit: BoxFit.scaleDown,
          child: CapsText('How this is worked out'),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(S.x4, S.x2, S.x4, S.x8),
        children: [
          Text('THE RULE', style: hsMonoLabel(p.ink2)),
          const SizedBox(height: S.x2),
          Text(
            'The big number is the average of your last $kTrendHeadlineNights '
            'nights. It needs at least $kTrendHeadlineMin of them recorded; a '
            'night with no reading is left out, never counted as zero.',
            style: body,
          ),
          const SizedBox(height: S.x3),
          Text(
            'Your usual is the middle half of the $kTrendUsualNights nights '
            'before those $kTrendHeadlineNights. It needs at least '
            '$kTrendUsualMin of them, so it first appears at '
            '$kHsUsualAppearsAfter nights.',
            style: body,
          ),
          const SizedBox(height: S.x3),
          Text(
            'It counts as moved when the average sits outside your usual by '
            'more than a quarter of the usual’s width, and by at least one '
            'whole step in the unit shown (1 for most, 0.1 for breathing), so '
            'it never says “0 bpm over”.',
            style: body,
          ),
          const SizedBox(height: S.x3),
          Text(
            'The same rule is worked out for every past night, so the line, '
            'the shaded band and what you read when you drag all agree.',
            style: body,
          ),
          if (spec.method.isNotEmpty) ...[
            const SizedBox(height: S.x6),
            Text(
              'HOW ${m.name.toUpperCase()} IS MEASURED',
              style: hsMonoLabel(p.ink2),
            ),
            const SizedBox(height: S.x2),
            Text(spec.method, style: body),
            if (spec.citation.isNotEmpty) ...[
              const SizedBox(height: S.x2),
              Text(spec.citation, style: F.cap.copyWith(color: p.ink2)),
            ],
          ],
        ],
      ),
    );
  }
}

/// The screen Today's tile for [k] opens.
Widget hsTodayTileScreen(HsUsualKey k, {HsTrendLoader? loader}) => HsTrendPage(
  metricKey: switch (k) {
    HsUsualKey.recovery => 'readiness',
    HsUsualKey.sleep => 'sleep',
    HsUsualKey.hrv => 'hrv',
    HsUsualKey.rhr => 'resting_hr',
  },
  loader: loader,
);

/// The screen a metric row opens: the trend page for the five measures in
/// Health Supreme builds, the upstream detail for everything else (and for
/// upstream builds).
Widget hsMetricScreen(String key, {HsTrendLoader? loader}) =>
    kHsDarkOnly && kHsTrendKeys.contains(key)
    ? HsTrendPage(metricKey: key, loader: loader)
    : MetricDetail(key);

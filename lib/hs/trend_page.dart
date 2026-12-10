// The shared trend page (spec v2.1 section 10), HRV first. The headline number
// follows the cursor; the band is the pipeline's own "usual" (trend.dart), so
// this page cannot disagree with the Recovery breakdown. Missing nights are a
// dashed gap and are never selectable, so the headline never shows a zero.
library;

import 'package:flutter/material.dart';

import '../hs_flags.dart';
import '../ui2/screens/home_screen.dart'
    show ChartPoint, denseDays, daysBehind, repoOf, valuesOf;
import '../ui2/screens/metric_detail.dart' show MetricData, MetricDetail;
import '../ui2/theme.dart';
import '../ui2/trend.dart' show UsualRange, Side, kUsualMinDays, usualRangeFor;
import 'caps_text.dart';
import 'trend_chart.dart';

/// The sprint look's violet for the Recovery family (spec section 5 text variant).
const Color kHsTrendInk = Color(0xFF7A5FD6);
const Color _soft = Color(0xFF9A9EA8);

/// One range button: label and days. ALL has no fixed length (days == 0).
typedef HsRange = ({String label, int days});

/// Ranges this history can honestly fill. 7D always; a longer one appears once
/// there are that many days; ALL appears once history passes the longest one.
List<HsRange> hsRangesFor(int daysAvailable, int span) {
  final out = <HsRange>[(label: '7D', days: 7)];
  for (final r in const [
    (label: '30D', days: 30),
    (label: '90D', days: 90),
    (label: '1Y', days: 365),
  ]) {
    if (daysAvailable >= r.days) out.add(r);
  }
  if (span > out.last.days && span > 7) out.add((label: 'ALL', days: 0));
  return out;
}

/// Days from the oldest stored point to today, inclusive.
int hsSpanOf(List<ChartPoint> pts) {
  var span = 0;
  for (final p in pts) {
    final b = daysBehind(p.t);
    if (b != null && b + 1 > span) span = b + 1;
  }
  return span;
}

class HsTrendPage extends StatefulWidget {
  /// [data] is for tests and goldens; live, it is loaded from the repository.
  const HsTrendPage({
    super.key,
    this.metricKey = 'hrv',
    this.data,
    this.loader,
    this.onTick,
  });
  /// For tests: stands in for the repository read.
  final Future<MetricData> Function()? loader;
  final String metricKey;
  final MetricData? data;
  final VoidCallback? onTick;

  @override
  State<HsTrendPage> createState() => _HsTrendPageState();
}

class _HsTrendPageState extends State<HsTrendPage> {
  MetricData? _d;
  bool _loading = true, _failed = false;
  int _range = -1; // -1 = the default (30D if offered, else the longest)
  int? _pick;

  @override
  void initState() {
    super.initState();
    if (widget.data != null) {
      _d = widget.data;
      _loading = false;
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    }
  }

  Future<void> _load() async {
    final loader = widget.loader;
    final repo = loader == null ? repoOf(context) : null;
    if (loader == null && repo == null) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    try {
      final d = loader != null
          ? await loader()
          : await MetricData.load(repo!, widget.metricKey);
      if (mounted) setState(() => (_d = d, _loading = false));
    } catch (_) {
      if (mounted) setState(() => (_failed = true, _loading = false));
    }
  }

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    return Scaffold(
      appBar: AppBar(title: const CapsText('HRV overnight')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : (_d == null || _d!.series.isEmpty)
          ? Center(
              child: Text(
                _failed
                    ? 'Couldn’t load HRV.'
                    : 'No HRV yet. It appears after your first night.',
                style: F.cap.copyWith(color: p.ink2),
              ),
            )
          : _body(c, p, _d!),
    );
  }

  Widget _body(BuildContext c, P p, MetricData d) {
    final span = hsSpanOf(d.series);
    final ranges = hsRangesFor(d.daysAvailable, span);
    final ri = (_range >= 0 ? _range : _defaultRange(ranges)).clamp(
      0,
      ranges.length - 1,
    );
    final days = ranges[ri].days == 0 ? span : ranges[ri].days;
    final slots = _slotsFor(d, days);
    final band = usualRangeFor(
      widget.metricKey,
      valuesOf(d.series),
      d.baselines,
    );
    final latest = slots.lastIndexWhere((v) => v != null);
    final sel =
        (_pick != null && _pick! < slots.length && slots[_pick!] != null)
        ? _pick!
        : latest;
    final value = sel >= 0 ? slots[sel]! : null;
    final behind = slots.length - 1 - sel;
    final valid = [for (final v in slots) ?v];

    return ListView(
      padding: const EdgeInsets.fromLTRB(S.x4, S.x2, S.x4, S.x6),
      children: [
        Text('TRENDS · HRV OVERNIGHT', style: hsMonoLabel(kHsTrendInk)),
        const SizedBox(height: S.x2),
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  value == null ? '–' : value.round().toString(),
                  style: F.n48.copyWith(
                    fontSize: 92,
                    height: .9,
                    fontWeight: FontWeight.w800,
                    color: p.ink,
                  ),
                ),
              ),
            ),
            const SizedBox(width: S.x2),
            Text(
              _unitLine(behind, value != null).toUpperCase(),
              style: hsMonoLabel(p.ink3),
            ),
          ],
        ),
        const SizedBox(height: S.x2),
        if (value != null) _sentence(p, d, span, slots.length, sel, value, band),
        const SizedBox(height: S.x3),
        _segments(p, ranges, ri),
        const SizedBox(height: S.x3),
        Container(
          padding: const EdgeInsets.fromLTRB(8, 14, 8, 8),
          decoration: BoxDecoration(
            color: p.card,
            borderRadius: R.rLg,
            boxShadow: kLedgerShadowCard,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              HsTrendChart(
                slots: slots,
                band: band,
                color: kHsTrendInk,
                selected: sel < 0 ? null : sel,
                startLabel: _startLabel(days),
                onTick: widget.onTick,
                onSelect: (i) => setState(() => _pick = i),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
                child: Text(
                  band == null
                      ? 'Drag across the line to read each night. A usual range appears after $kUsualMinDays nights. Dashed = nights without a reading.'
                      : 'Drag across the line to read each night. The shaded band is your usual range. Dashed = nights without a reading.',
                  style: F.cap.copyWith(color: p.ink2),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: S.x3),
        Row(
          children: [
            Expanded(
              child: _tile(
                p,
                'AVG',
                valid.isEmpty
                    ? '–'
                    : (valid.reduce((a, b) => a + b) / valid.length)
                          .round()
                          .toString(),
              ),
            ),
            const SizedBox(width: S.x2),
            Expanded(
              child: _tile(
                p,
                'USUAL',
                band == null ? '–' : '${band.lo.round()}–${band.hi.round()}',
              ),
            ),
            const SizedBox(width: S.x2),
            Expanded(
              child: _tile(p, 'COVERAGE', '${valid.length}/${slots.length}'),
            ),
          ],
        ),
        const SizedBox(height: S.x4),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () => Navigator.of(c).push(
              MaterialPageRoute<void>(
                builder: (_) => MetricDetail(widget.metricKey),
              ),
            ),
            child: const CapsText('Details and method'),
          ),
        ),
      ],
    );
  }

  // The same list object until the range or the data changes: the chart
  // redraws on a new list, so rebuilding one per scrub would replay draw-on.
  List<double?>? _memo;
  MetricData? _memoData;
  int _memoDays = -1;

  List<double?> _slotsFor(MetricData d, int days) {
    if (_memo == null || !identical(_memoData, d) || _memoDays != days) {
      _memo = denseDays(d.series, days);
      _memoData = d;
      _memoDays = days;
    }
    return _memo!;
  }

  int _defaultRange(List<HsRange> r) {
    final i = r.indexWhere((x) => x.label == '30D');
    return i >= 0 ? i : r.length - 1;
  }

  String _unitLine(int behind, bool has) {
    if (!has) return 'ms';
    if (behind <= 0) return 'ms · today';
    return behind == 1 ? 'ms · 1 night ago' : 'ms · $behind nights ago';
  }

  // Slot 0 is days - 1 nights back, the same count the headline gives it.
  String _startLabel(int days) => '${days - 1} NIGHTS AGO';

  /// One sentence of computed claims only: the move against the seven readings
  /// before it, and where it sits against your usual range.
  Widget _sentence(
    P p,
    MetricData d,
    int span,
    int shown,
    int sel,
    double value,
    UsualRange? band,
  ) {
    // Counted over the whole history, so the claim does not change with the
    // range on screen.
    final all = denseDays(d.series, span > shown ? span : shown);
    final before = <double>[];
    for (
      var i = all.length - shown + sel - 1;
      i >= 0 && before.length < 7;
      i--
    ) {
      final v = all[i];
      if (v != null) before.add(v);
    }
    final key = TextStyle(
      fontFamily: '.SF Pro Text',
      fontFamilyFallback: const ['Schibsted Grotesk', 'Manrope'],
      fontSize: 19,
      height: 1.3,
      fontWeight: FontWeight.w600,
      color: p.ink,
    );
    final rest = key.copyWith(fontWeight: FontWeight.w500, color: _soft);
    final spans = <InlineSpan>[];
    if (before.length >= 3) {
      final avg = before.reduce((a, b) => a + b) / before.length;
      final diff = (value - avg).round();
      spans.add(
        TextSpan(
          text: diff == 0
              ? 'Level with your last ${before.length} readings'
              : '${diff > 0 ? 'Up' : 'Down'} ${diff.abs()} on your last ${before.length} readings',
          style: key,
        ),
      );
    } else {
      spans.add(
        TextSpan(text: 'Not enough readings yet to show a move', style: key),
      );
    }
    spans.add(
      TextSpan(
        text: band == null
            ? '. A usual range needs $kUsualMinDays nights.'
            : switch (band.side(value)) {
                Side.inside => ', inside your usual range.',
                Side.below => ', below your usual range.',
                Side.above => ', above your usual range.',
              },
        style: rest,
      ),
    );
    return Text.rich(TextSpan(children: spans));
  }

  Widget _segments(P p, List<HsRange> ranges, int on) => Container(
    padding: const EdgeInsets.all(3),
    decoration: BoxDecoration(
      color: p.card2,
      borderRadius: BorderRadius.circular(999),
    ),
    child: Row(
      children: [
        for (var i = 0; i < ranges.length; i++)
          Expanded(
            child: Semantics(
              button: true,
              selected: i == on,
              label: ranges[i].label,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => (_range = i, _pick = null)),
                child: Container(
                  alignment: Alignment.center,
                  padding: const EdgeInsets.symmetric(vertical: 9),
                  decoration: i == on
                      ? BoxDecoration(
                          color: p.card,
                          borderRadius: BorderRadius.circular(999),
                          boxShadow: kLedgerShadowCard,
                        )
                      : null,
                  child: Text(
                    ranges[i].label,
                    style: F.over.copyWith(
                      fontSize: 12.5,
                      color: i == on ? p.ink : p.ink2,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );

  Widget _tile(P p, String k, String v) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: p.card,
      borderRadius: R.rLg,
      boxShadow: kLedgerShadowCard,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(k, style: hsMonoLabel(p.ink3)),
        const SizedBox(height: 6),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(v, style: F.n34.copyWith(color: p.ink)),
        ),
      ],
    ),
  );
}

/// The screen a metric row opens: the sprint trend page for HRV in Health
/// Supreme builds, the upstream detail for everything else (and upstream builds).
Widget hsMetricScreen(String key) =>
    kHsDarkOnly && key == 'hrv' ? const HsTrendPage() : MetricDetail(key);

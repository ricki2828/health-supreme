// Health > Trends: the five measures on one screen, the ones that have moved
// first. Each card is the last 7 nights against your own usual, from the same
// rule as the trend page (trend_rule.dart). Tapping a card opens that page.
library;

import 'package:flutter/material.dart';

import '../ui2/screens/home_screen.dart' show go, repoOf;
import '../ui2/screens/metric_detail.dart' show MetricData;
import '../ui2/theme.dart';
import 'trend_chart.dart';
import 'trend_measure.dart';
import 'trend_page.dart';
import 'trend_rule.dart';

const Color _rest = Color(0xFFB9B5A8);
const Color _locked = Color(0xFF767A84);

class HsTrendsList extends StatefulWidget {
  /// [data] is for tests and goldens (measure key to its nights); live, the
  /// five are read from the repository.
  const HsTrendsList({super.key, this.data, this.loader});

  final Map<String, MetricData>? data;
  final HsTrendLoader? loader;

  @override
  State<HsTrendsList> createState() => _HsTrendsListState();
}

class _HsTrendsListState extends State<HsTrendsList> {
  final Map<String, MetricData> _data = {};
  final Set<String> _failed = {};
  int _range = -1;
  String? _msg;
  final Map<String, HsTrendView> _views = {};

  @override
  void initState() {
    super.initState();
    _data.addAll(widget.data ?? const {});
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadAll());
  }

  Future<void> _loadAll() async {
    final loader = widget.loader;
    final repo = loader == null ? repoOf(context) : null;
    for (final key in kHsTrendKeys) {
      if (!mounted) return;
      if (_data.containsKey(key)) continue;
      if (loader == null && repo == null) {
        setState(() => _data[key] = const MetricData());
        continue;
      }
      try {
        final d = loader != null
            ? await loader(key)
            : await MetricData.load(repo!, key);
        if (mounted) setState(() => _data[key] = d);
      } catch (_) {
        if (mounted) setState(() => _failed.add(key));
      }
    }
  }

  HsTrendView _view(String key, int days) => _views.putIfAbsent(
    '$key|$days|${identityHashCode(_data[key])}',
    () => HsTrendView(HsMeasure.of(key), _data[key]!, days),
  );

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final waiting = [
      for (final k in kHsTrendKeys)
        if (!_data.containsKey(k) && !_failed.contains(k)) k,
    ];
    if (waiting.length == kHsTrendKeys.length) {
      return const Padding(
        padding: EdgeInsets.only(top: S.x8),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    var span = 0;
    for (final d in _data.values) {
      final s = hsSpanOf(d.series);
      if (s > span) span = s;
    }
    final ranges = hsRangesFor(span);
    var ri = _range >= 0 ? _range : hsDefaultRange(ranges);
    if (!ranges[ri].open) ri = hsDefaultRange(ranges);
    final days = ranges[ri].days == 0 ? span : ranges[ri].days;

    final cards = <({String key, HsTrendView? view})>[
      for (final k in kHsTrendKeys)
        if (_data[k] != null && _data[k]!.series.isNotEmpty)
          (key: k, view: _view(k, days))
        else
          (key: k, view: null),
    ];
    bool moved(HsTrendView? v) =>
        v != null &&
        (v.now.side == TrendSide.below || v.now.side == TrendSide.above);
    final judged = cards.where((e) => e.view?.now.side != null).length;
    final movedCount = cards.where((e) => moved(e.view)).length;
    final ordered = [
      ...cards.where((e) => moved(e.view)),
      ...cards.where((e) => !moved(e.view)),
    ];
    final heading = judged == 0
        ? 'BUILDING YOUR USUAL'
        : '$movedCount OF $judged ${movedCount == 1 ? 'HAS' : 'HAVE'} MOVED';
    final sub = judged == 0
        ? 'Your usual appears after $kHsUsualAppearsAfter nights.'
        : 'Last $kTrendHeadlineNights nights against your own usual, the '
              'shaded band.';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _segments(p, ranges, ri, span),
        if (_msg != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, S.x3),
            child: Text(_msg!, style: F.cap.copyWith(color: p.ink2)),
          ),
        const SizedBox(height: S.x2),
        Text(heading, style: F.n34.copyWith(fontSize: 30, color: p.ink)),
        const SizedBox(height: S.x2),
        Text(sub, style: F.body.copyWith(color: p.ink2)),
        const SizedBox(height: S.x3),
        for (final e in ordered) ...[
          _card(c, p, e.key, e.view),
          const SizedBox(height: S.x3),
        ],
      ],
    );
  }

  Widget _segments(P p, List<HsRange> ranges, int on, int span) => Container(
    margin: const EdgeInsets.only(bottom: S.x3),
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
              enabled: ranges[i].open,
              label: ranges[i].label,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() {
                  if (ranges[i].open) {
                    _range = i;
                    _msg = null;
                  } else {
                    _msg = hsLockedText(ranges[i], span);
                  }
                }),
                child: Container(
                  alignment: Alignment.center,
                  constraints: const BoxConstraints(minHeight: S.tap),
                  decoration: i == on
                      ? BoxDecoration(
                          color: p.card,
                          borderRadius: BorderRadius.circular(999),
                        )
                      : null,
                  child: Text(
                    ranges[i].label,
                    style: F.cap.copyWith(
                      fontSize: 13,
                      fontWeight: ranges[i].open
                          ? FontWeight.w700
                          : FontWeight.w500,
                      color: ranges[i].open ? p.ink : _locked,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );

  Widget _card(BuildContext c, P p, String key, HsTrendView? v) {
    final m = HsMeasure.of(key);
    final h = v?.now.headline;
    final String verdict;
    if (v == null) {
      verdict = _failed.contains(key)
          ? 'Couldn’t load ${m.name}'
          : 'No nights yet';
    } else if (h == null) {
      verdict = 'Not enough nights';
    } else if (v.now.side == null) {
      verdict = 'Building your usual';
    } else {
      verdict = switch (v.now.side!) {
        TrendSide.below => 'Below your usual',
        TrendSide.inside => 'In your usual',
        TrendSide.above => 'Above your usual',
      };
    }
    final u = v?.now.usual;
    final isMoved =
        v != null &&
        (v.now.side == TrendSide.below || v.now.side == TrendSide.above);
    return Semantics(
      button: v != null,
      label: '${m.name}, $verdict',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: v == null
            ? null
            : () => go(
                c,
                HsTrendPage(
                  metricKey: key,
                  data: Map.of(_data),
                  loader: widget.loader,
                ),
              ),
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
          decoration: BoxDecoration(
            color: p.card,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: p.line),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 112,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(m.name.toUpperCase(), style: hsMonoLabel(p.ink2)),
                        const SizedBox(height: 6),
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
                                  fontSize: 38,
                                  height: .95,
                                  color: p.ink,
                                ),
                              ),
                              if (h != null && m.unit.isNotEmpty) ...[
                                const SizedBox(width: 4),
                                Text(
                                  m.unit,
                                  style: F.n48.copyWith(
                                    fontSize: 18,
                                    color: p.ink,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: v == null
                        ? const SizedBox(height: 58)
                        : IgnorePointer(
                            child: HsTrendChart(
                              raw: v.raw,
                              line: v.line,
                              bands: v.bands,
                              color: m.color,
                              onFlood: false,
                              compact: true,
                              height: 58,
                            ),
                          ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: isMoved ? m.color : _rest,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      verdict,
                      style: F.cap.copyWith(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: p.ink,
                      ),
                    ),
                  ),
                  if (u != null) ...[
                    const SizedBox(width: S.x2),
                    Expanded(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: Text(
                          'Usual ${m.format(u.lo)}–${m.format(u.hi)}',
                          maxLines: 1,
                          style: F.cap.copyWith(color: p.ink2),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

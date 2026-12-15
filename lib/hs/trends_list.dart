// Health > Trends: the five measures on one screen, the ones that have moved
// first. Each card is the last 7 nights against your own usual, from the same
// rule as the trend page (trend_rule.dart). Tapping a card opens that page.
library;

import 'package:clock/clock.dart' as pc;
import 'package:flutter/material.dart';

import '../ui2/screens/home_screen.dart' show go, repoOf;
import '../ui2/screens/metric_detail.dart' show MetricData;
import '../ui2/revision.dart';
import '../ui2/loading_cards.dart';
import '../ui2/theme.dart';
import 'trend_chart.dart';
import 'trend_measure.dart';
import 'trend_page.dart';
import 'trend_rule.dart';
import 'trend_segments.dart';

const Color _rest = Color(0xFFB9B5A8);

class HsTrendsList extends StatefulWidget {
  /// [data] is for tests and goldens (measure key to its nights); live, the
  /// five are read from the repository.
  const HsTrendsList({super.key, this.data, this.loader, this.rows = false});

  /// Health's one page: five compact rows in one card, not five cards.
  final bool rows;

  final Map<String, MetricData>? data;
  final HsTrendLoader? loader;

  @override
  State<HsTrendsList> createState() => _HsTrendsListState();
}

class _HsTrendsListState extends State<HsTrendsList>
    with RevisionReload, WidgetsBindingObserver {
  final Map<String, MetricData> _data = {};
  final Set<String> _failed = {};

  /// False until all five reads have settled (read or failed): until then the
  /// list shows one steady loading state, never a part-filled count.
  bool _settled = false;
  int _range = -1;
  String? _msg;
  final Map<String, HsTrendView> _views = {};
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
    final given = widget.data;
    if (given != null) {
      _data.addAll(given);
      _settled = true;
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) => reload());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Back from the background: the day may have turned.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || !mounted) return;
    if (_dayNow() == _day) return;
    if (revisionReloads) {
      reload();
    } else {
      setState(() => _day = _dayNow());
    }
  }

  /// A new sync, or the day turned. All five are read together; the list on
  /// screen stays as it is until the last one has settled, then swaps once.
  @override
  void reload() {
    _day = _dayNow();
    _loadAll();
  }

  Future<void> _loadAll() async {
    final loader = widget.loader;
    final repo = loader == null ? repoOf(context) : null;
    final token = beginRead(#all);
    final got = <String, MetricData>{};
    final failed = <String>{};
    await Future.wait([
      for (final key in kHsTrendKeys)
        () async {
          if (loader == null && repo == null) {
            got[key] = const MetricData();
            return;
          }
          try {
            got[key] = loader != null
                ? await loader(key)
                : await MetricData.load(repo!, key);
          } catch (_) {
            failed.add(key);
          }
        }(),
    ]);
    if (!stillNewest(#all, token)) return;
    // A read that fails now keeps the nights already on screen for that
    // measure: one bad re-read must not wipe a good row.
    for (final k in failed.toList()) {
      final old = _data[k];
      // An empty one is not worth keeping: "No nights yet" would stand where
      // the read failed, with no way to try again.
      if (old != null && old.series.isNotEmpty) {
        got[k] = old;
        failed.remove(k);
      }
    }
    setState(() {
      _data
        ..clear()
        ..addAll(got);
      _failed
        ..clear()
        ..addAll(failed);
      _views.clear();
      _settled = true;
    });
  }

  HsTrendView _view(String key, int days) => _views.putIfAbsent(
    '$key|$days|$_day|${identityHashCode(_data[key])}',
    () => HsTrendView(HsMeasure.of(key), _data[key]!, days),
  );

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    if (_dayNow() != _day) {
      _day = _dayNow();
      if (revisionReloads) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) reload();
        });
      }
    }
    if (!_settled) {
      return const Padding(
        padding: EdgeInsets.only(top: S.x8),
        child: LoadingCards(),
      );
    }
    if (widget.rows) return _rowsCard(c, p);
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
        HsRangeSegments(
          ranges: ranges,
          on: ri,
          span: span,
          onOpen: (i) => setState(() {
            _range = i;
            _msg = null;
          }),
          onLocked: (t) => setState(() => _msg = t),
        ),
        if (_msg != null)
          Semantics(
            liveRegion: true,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, S.x3),
              child: Text(_msg!, style: F.cap.copyWith(color: p.ink2)),
            ),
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

  /// The long words for a measure's state, for the cards and for a screen
  /// reader on the rows.
  String _verdict(String key, HsTrendView? v) {
    final m = HsMeasure.of(key);
    final h = v?.now.headline;
    if (v == null) {
      return _failed.contains(key)
          ? 'Couldn’t load ${m.name}'
          : 'No nights yet';
    } else if (h == null) {
      return 'Not enough nights';
    } else if (v.now.side == null) {
      return 'Building your usual';
    }
    return switch (v.now.side!) {
      TrendSide.below => 'Below your usual',
      TrendSide.inside => 'In your usual',
      TrendSide.above => 'Above your usual',
    };
  }

  /// The same state in the few words a row has room for.
  String _short(String key, HsTrendView? v) {
    if (v == null) {
      return _failed.contains(key) ? 'Couldn’t load' : 'No nights yet';
    }
    if (v.now.headline == null) return 'Not enough nights';
    if (v.now.side == null) return 'Building';
    return switch (v.now.side!) {
      TrendSide.below => 'Below',
      TrendSide.inside => 'In usual',
      TrendSide.above => 'Above',
    };
  }

  /// Width of the state column: every row's state text ends on one edge.
  static const double _stateW = 80;
  static const double _labelW = 126;

  /// Health's one page: the five measures as compact rows in one card, the
  /// moved ones first. Same loader, same rule, same page behind each row.
  Widget _rowsCard(BuildContext c, P p) {
    const days = 30;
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
    return Container(
      key: const ValueKey('hs-rows-card'),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
      decoration: BoxDecoration(
        color: p.card,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: p.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    heading,
                    style: F.n34.copyWith(fontSize: 26, color: p.ink),
                  ),
                ),
              ),
              const SizedBox(width: S.x2),
              Text('30 days', style: F.cap.copyWith(color: p.ink2)),
            ],
          ),
          if (judged == 0) ...[
            const SizedBox(height: S.x2),
            Text(
              'Your usual appears after $kHsUsualAppearsAfter nights.',
              style: F.body.copyWith(color: p.ink2),
            ),
          ],
          const SizedBox(height: S.x2),
          for (final e in ordered) _row(c, p, e.key, e.view),
        ],
      ),
    );
  }

  Widget _row(BuildContext c, P p, String key, HsTrendView? v) {
    final m = HsMeasure.of(key);
    final h = v?.now.headline;
    final isMoved =
        v != null &&
        (v.now.side == TrendSide.below || v.now.side == TrendSide.above);
    final value = h == null ? '–' : m.format(h);
    final unit = h != null && m.unit.isNotEmpty ? m.unit : '';
    // A failed row with nothing to show opens nothing; a tap reads again.
    final retry = v == null && _failed.contains(key);
    final VoidCallback? tap = v != null
        ? () => _open(c, key)
        : retry
        ? reload
        : null;
    return Semantics(
      container: true,
      button: tap != null,
      excludeSemantics: true,
      label:
          '${m.name}, $value${unit.isEmpty ? '' : ' $unit'}, '
          '${_verdict(key, v)}${retry ? ', tap to try again' : ''}',
      onTap: tap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: tap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 64),
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: p.line)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              SizedBox(
                width: _labelW,
                child: Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(m.name.toUpperCase(), style: hsMonoLabel(p.ink2)),
                      const SizedBox(height: 4),
                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.end,
                        spacing: 4,
                        children: [
                          Text(
                            value,
                            style: F.n48.copyWith(
                              fontSize: 30,
                              height: 1,
                              color: p.ink,
                            ),
                          ),
                          if (unit.isNotEmpty)
                            Text(
                              unit,
                              style: F.n48.copyWith(fontSize: 15, color: p.ink),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: v == null
                    ? const SizedBox(height: 38)
                    : IgnorePointer(
                        child: HsTrendChart(
                          raw: v.raw,
                          line: v.line,
                          bands: v.bands,
                          imported: v.imported,
                          seams: v.seams,
                          color: m.color,
                          onFlood: false,
                          compact: true,
                          height: 38,
                        ),
                      ),
              ),
              SizedBox(
                width: _stateW,
                child: Text(
                  _short(key, v),
                  key: ValueKey('hs-row-state-$key'),
                  textAlign: TextAlign.end,
                  style: F.cap.copyWith(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: isMoved ? p.on(m.color) : p.ink2,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _open(BuildContext c, String key) => go(
    c,
    HsTrendPage(metricKey: key, seed: Map.of(_data), loader: widget.loader),
  );

  Widget _card(BuildContext c, P p, String key, HsTrendView? v) {
    final m = HsMeasure.of(key);
    final h = v?.now.headline;
    final verdict = _verdict(key, v);
    final u = v?.now.usual;
    final isMoved =
        v != null &&
        (v.now.side == TrendSide.below || v.now.side == TrendSide.above);
    final retry = v == null && _failed.contains(key);
    return Semantics(
      container: true,
      button: v != null || retry,
      label: '${m.name}, $verdict${retry ? ', tap to try again' : ''}',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: v != null
            ? () => go(
                c,
                HsTrendPage(
                  metricKey: key,
                  seed: Map.of(_data),
                  loader: widget.loader,
                ),
              )
            : retry
            ? reload
            : null,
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
                    width: 124,
                    child: Padding(
                      padding: const EdgeInsets.only(right: 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            m.name.toUpperCase(),
                            style: hsMonoLabel(p.ink2),
                          ),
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
                  ),
                  Expanded(
                    child: v == null
                        ? const SizedBox(height: 58)
                        : IgnorePointer(
                            child: HsTrendChart(
                              raw: v.raw,
                              line: v.line,
                              bands: v.bands,
                              imported: v.imported,
                              seams: v.seams,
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

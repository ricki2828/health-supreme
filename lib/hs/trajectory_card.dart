// Health > Trajectory: "am I getting better?" in one card. Fitter, Faster,
// Healthier over the last quarter, each against the 90-night anchor, with one
// plain sentence. Rules in trajectory.dart; this file only reads and draws.
// Every state is words, never colour alone, and nothing is drawn for a
// pillar with too little data except the reason.
library;

import 'package:flutter/material.dart';

import '../ui2/screens/home_screen.dart' show repoOf;
import '../ui2/screens/metric_detail.dart' show MetricData;
import '../ui2/revision.dart';
import '../ui2/theme.dart';
import 'trajectory.dart';
import 'trajectory_data.dart';
import 'trend_page.dart' show HsTrendLoader;

/// The night measures the card reads, from the trend rows' own loader.
const List<String> kTrajectoryKeys = ['resting_hr', 'hrv', 'sleep'];

class HsTrajectoryCard extends StatefulWidget {
  /// [data] / [extras] are for tests and goldens; live, the nights are read
  /// from the repository and the sessions from the local store.
  const HsTrajectoryCard({super.key, this.data, this.loader, this.extras});

  final Map<String, MetricData>? data;
  final HsTrendLoader? loader;
  final TrajectoryExtras? extras;

  @override
  State<HsTrajectoryCard> createState() => _HsTrajectoryCardState();
}

class _HsTrajectoryCardState extends State<HsTrajectoryCard>
    with RevisionReload {
  TrajectoryVerdict? _verdict;

  /// Whether the last read held any night at all (live reads only).
  bool _hasNights = true;

  @override
  bool get revisionReloads => widget.data == null;

  @override
  void initState() {
    super.initState();
    if (widget.data != null) {
      _fromGiven();
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) => reload());
    }
  }

  void _fromGiven() {
    final d = widget.data!;
    _hasNights = kTrajectoryKeys.any(
      (k) => d[k] != null && d[k]!.series.isNotEmpty,
    );
    _verdict = trajectoryVerdict(
      trajectoryInputFrom(d, widget.extras ?? TrajectoryExtras.empty),
    );
  }

  @override
  void didUpdateWidget(HsTrajectoryCard old) {
    super.didUpdateWidget(old);
    if (widget.data != null &&
        (!identical(old.data, widget.data) ||
            !identical(old.extras, widget.extras))) {
      setState(_fromGiven);
    }
  }

  @override
  void reload() {
    _load();
  }

  Future<void> _load() async {
    final loader = widget.loader;
    final repo = loader == null ? repoOf(context) : null;
    if (loader == null && repo == null) return;
    final token = beginRead(#trajectory);
    try {
      final got = <String, MetricData>{};
      await Future.wait([
        for (final k in kTrajectoryKeys)
          () async {
            got[k] = loader != null
                ? await loader(k)
                : await MetricData.load(repo!, k);
          }(),
      ]);
      final extras =
          widget.extras ??
          await loadTrajectoryExtras(
            repo,
            loader: loader == null ? null : (k) => loader(k),
          );
      if (!stillNewest(#trajectory, token) || !mounted) return;
      setState(() {
        _hasNights = got.values.any((m) => m.series.isNotEmpty);
        _verdict = trajectoryVerdict(trajectoryInputFrom(got, extras));
      });
    } catch (_) {
      // A failed read keeps what is on screen; it never paints a guess.
    }
  }

  @override
  Widget build(BuildContext c) {
    final v = _verdict;
    if (v == null || !_hasNights) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: S.x3),
      child: HsTrajectoryView(verdict: v),
    );
  }
}

/// The card for a verdict already worked out (the goldens and tests use this).
class HsTrajectoryView extends StatelessWidget {
  const HsTrajectoryView({super.key, required this.verdict});
  final TrajectoryVerdict verdict;

  static String pillarName(TrajectoryPillarId id) => switch (id) {
    TrajectoryPillarId.fitter => 'Fitter',
    TrajectoryPillarId.faster => 'Faster',
    TrajectoryPillarId.healthier => 'Healthier',
  };

  static String word(TrajectoryDirection d, {bool mixed = false}) =>
      switch (d) {
        TrajectoryDirection.improving => 'Improving',
        TrajectoryDirection.slipping => 'Slipping',
        TrajectoryDirection.steady => mixed ? 'Mixed' : 'Steady',
        TrajectoryDirection.insufficient => 'Not enough yet',
      };

  static String arrow(TrajectoryDirection d, {bool mixed = false}) =>
      switch (d) {
        TrajectoryDirection.improving => '↗',
        TrajectoryDirection.slipping => '↘',
        TrajectoryDirection.steady => mixed ? '↕' : '→',
        TrajectoryDirection.insufficient => '·',
      };

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final v = verdict;
    final headline = v.direction == TrajectoryDirection.insufficient
        ? 'BUILDING YOUR 90 DAYS'
        : switch (v.direction) {
            TrajectoryDirection.improving => 'GETTING BETTER',
            TrajectoryDirection.slipping => 'SLIPPING',
            _ => v.mixed ? 'MIXED SIGNALS' : 'HOLDING STEADY',
          };
    return Semantics(
      container: true,
      child: Container(
        key: const ValueKey('hs-trajectory'),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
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
                      headline,
                      style: F.n34.copyWith(fontSize: 26, color: p.ink),
                    ),
                  ),
                ),
                const SizedBox(width: S.x2),
                Text('90 days', style: F.cap.copyWith(color: p.ink2)),
              ],
            ),
            const SizedBox(height: S.x2),
            Text(v.sentence, style: F.body.copyWith(color: p.ink2)),
            const SizedBox(height: S.x3),
            for (final pl in v.pillars) _Pillar(pl),
          ],
        ),
      ),
    );
  }
}

class _Pillar extends StatelessWidget {
  const _Pillar(this.pillar);
  final TrajectoryPillar pillar;

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final pl = pillar;
    final dir = pl.direction;
    final judged = dir != TrajectoryDirection.insufficient;
    final moved = [
      for (final s in pl.signals)
        if (s.detail != null) '${s.label} ${s.detail}',
    ];
    final sub = !judged
        ? (pl.reason ?? '')
        : moved.isEmpty
        ? 'Inside your 90-day normal'
        : moved.join(' · ');
    final name = HsTrajectoryView.pillarName(pl.id);
    final state = HsTrajectoryView.word(dir, mixed: pl.mixed);
    return Semantics(
      container: true,
      label: '$name: $state. $sub',
      child: ExcludeSemantics(
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: S.x3),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: p.line)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      name,
                      style: F.body.copyWith(
                        color: p.ink,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: S.x2),
                  Flexible(
                    child: Text(
                      '${HsTrajectoryView.arrow(dir, mixed: pl.mixed)} $state',
                      textAlign: TextAlign.end,
                      style: F.body.copyWith(
                        color: judged ? p.ink : p.ink2,
                        fontWeight: judged ? FontWeight.w600 : FontWeight.w400,
                      ),
                    ),
                  ),
                ],
              ),
              if (sub.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(sub, style: F.cap.copyWith(color: p.ink2)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

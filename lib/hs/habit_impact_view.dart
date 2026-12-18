// The habit impact forest plot and personal cliff cards.
//
// Reads a [Ledger] and draws it in the app's own tokens; no statistics here.
// Every row carries both sample sizes and the 95% interval, and the verdict is
// said in words, so a thin row cannot look like a finding.

import 'package:flutter/material.dart';

import '../data/journal_fields.dart' show formatMinuteOfDay;

import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../ui2/ui2.dart';
import 'habit_cliff.dart';
import 'habit_impact.dart';
import 'habit_ledger.dart';

String habitVerdictWord(HabitVerdict v) => switch (v) {
  HabitVerdict.proven => 'Proven',
  HabitVerdict.emerging => 'Emerging',
  HabitVerdict.noClearEffect => 'No clear effect',
  HabitVerdict.tooSoon => 'Too soon',
};

String signedAmount(double v, String unit) {
  final a = v.abs();
  final n = a >= 10 ? a.round().toString() : a.toStringAsFixed(1);
  final sign = v < 0 ? '−' : '+';
  return unit.isEmpty ? '$sign$n' : '$sign$n $unit';
}

String habitRowDetail(LedgerRow r) {
  final e = r.effect;
  if (e.verdict == HabitVerdict.tooSoon || e.delta == null) {
    final raw = '${e.nWith} yes · ${e.nWithout} no';
    final enough = e.nWith >= kHabitMinPerArm && e.nWithout >= kHabitMinPerArm;
    return enough
        ? '$raw · too few comparable days once matched by weekday, strain '
              'and bedtime'
        : '$raw · needs $kHabitMinPerArm logged days on each side';
  }
  final split = '${e.nWithUsed} yes · ${e.nWithoutUsed} no';
  final u = r.outcome.unit;
  return '$split · ${signedAmount(e.delta!, u)} '
      '(${signedAmount(e.ciLow!, u)} to ${signedAmount(e.ciHigh!, u)})';
}

class HabitImpactSection extends StatefulWidget {
  const HabitImpactSection({super.key, required this.ledger});
  final Ledger ledger;

  @override
  State<HabitImpactSection> createState() => _HabitImpactSectionState();
}

class _HabitImpactSectionState extends State<HabitImpactSection> {
  String _outcome = kLedgerOutcomes.first.key;

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final rows = [
      for (final r in widget.ledger.rows)
        if (r.outcome.key == _outcome) r,
    ]..sort(compareRows);
    final cliffs = [
      for (final r in widget.ledger.cliffs)
        if (r.outcome.key == _outcome) r,
    ];
    final outcome = kLedgerOutcomes.firstWhere((o) => o.key == _outcome);
    // One shared scale so whiskers compare across rows.
    var reach = 0.0;
    for (final r in rows) {
      final e = r.effect;
      if (e.ciLow == null) continue;
      reach = [
        reach,
        e.ciLow!.abs(),
        e.ciHigh!.abs(),
      ].reduce((a, b) => a > b ? a : b);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: S.x2,
          runSpacing: S.x2,
          children: [
            for (final o in kLedgerOutcomes)
              ChoiceChip(
                key: Key('habit-outcome-${o.key}'),
                label: Text(o.label),
                selected: o.key == _outcome,
                onSelected: (_) => setState(() => _outcome = o.key),
              ),
          ],
        ),
        const SizedBox(height: S.x3),
        if (rows.isEmpty)
          StatusCard(
            'No yes/no habits to compare yet',
            'Log a few habits for a few weeks and they are compared here '
                'against your ${outcome.label.toLowerCase()}.',
            icon: LucideIcons.scatterChart,
          )
        else
          Surface(
            pad: const EdgeInsets.symmetric(horizontal: S.x4, vertical: S.x2),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final r in rows)
                  _ForestRow(row: r, reach: reach == 0 ? 1 : reach),
              ],
            ),
          ),
        if (rows.isNotEmpty) ...[
          const SizedBox(height: S.x2),
          Text(
            'Each row compares the nights after the days you did it with the '
            'nights after the days you did not, within matching weekday-or-'
            'weekend, prior-day strain and bedtime. A link on your own days, '
            'never a proven cause.',
            style: F.over.copyWith(color: p.ink3, height: 1.5),
          ),
        ],
        if (cliffs.isNotEmpty) ...[
          const SizedBox(height: S.x4),
          for (final k in cliffs) ...[
            _CliffCard(row: k),
            const SizedBox(height: S.x3),
          ],
        ],
      ],
    );
  }
}

class _ForestRow extends StatelessWidget {
  const _ForestRow({required this.row, required this.reach});
  final LedgerRow row;
  final double reach;

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final e = row.effect;
    final quiet =
        e.verdict == HabitVerdict.noClearEffect ||
        e.verdict == HabitVerdict.tooSoon;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: S.x3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: S.x2,
            runSpacing: S.x1,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(row.label, style: F.body.copyWith(color: p.ink)),
              Text(
                habitVerdictWord(e.verdict).toUpperCase(),
                key: Key('habit-verdict-${row.habit}'),
                style: F.over.copyWith(
                  color: quiet ? p.ink3 : p.on(C.domMind),
                  letterSpacing: 0.8,
                ),
              ),
            ],
          ),
          if (e.delta != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: S.x2),
              child: SizedBox(
                height: 20,
                width: double.infinity,
                child: CustomPaint(
                  painter: _WhiskerPainter(
                    low: e.ciLow!,
                    high: e.ciHigh!,
                    mid: e.delta!,
                    reach: reach,
                    track: p.ink3.withValues(alpha: 0.25),
                    ink: quiet ? p.ink3 : p.on(C.domMind),
                  ),
                ),
              ),
            ),
          Text(
            habitRowDetail(row),
            style: F.over.copyWith(color: p.ink3, height: 1.4),
          ),
        ],
      ),
    );
  }
}

class _WhiskerPainter extends CustomPainter {
  _WhiskerPainter({
    required this.low,
    required this.high,
    required this.mid,
    required this.reach,
    required this.track,
    required this.ink,
  });
  final double low, high, mid, reach;
  final Color track, ink;

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height / 2;
    double x(double v) => size.width / 2 + (v / reach) * (size.width / 2 - 6);
    final t = Paint()
      ..color = track
      ..strokeWidth = 1;
    canvas.drawLine(Offset(0, cy), Offset(size.width, cy), t);
    canvas.drawLine(
      Offset(size.width / 2, 2),
      Offset(size.width / 2, size.height - 2),
      t,
    );
    final w = Paint()
      ..color = ink
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(x(low), cy), Offset(x(high), cy), w);
    canvas.drawCircle(Offset(x(mid), cy), 4, Paint()..color = ink);
  }

  @override
  bool shouldRepaint(_WhiskerPainter o) =>
      o.low != low ||
      o.high != high ||
      o.mid != mid ||
      o.reach != reach ||
      o.track != track ||
      o.ink != ink;
}

class _CliffCard extends StatelessWidget {
  const _CliffCard({required this.row});
  final CliffRow row;

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final r = row.result;
    final u = row.outcome.unit;
    final String head, body;
    switch (r.state) {
      case CliffState.tooSoon:
        head = '${row.label}: too soon for a cutoff';
        body =
            '${r.n} days with a time so far; a cutoff needs '
            '$kCliffMinDays, with at least $kCliffMinSide on each side.';
      case CliffState.noCliff:
        head = '${row.label}: no clear cutoff';
        body =
            'No time of day separated your ${row.outcome.label.toLowerCase()} '
            'once every candidate cutoff was accounted for (${r.n} days).';
      case CliffState.cliff:
        final at = formatMinuteOfDay(r.cutoffMin! % 1440);
        head = '${row.label}: your cutoff looks like $at';
        body =
            'After $at your ${row.outcome.label.toLowerCase()} averaged '
            '${signedAmount(r.delta!, u)} against earlier days '
            '(${r.nBefore} earlier · ${r.nAfter} later). '
            'Only the last time each day is logged, so one dose and several look '
            'the same.';
    }
    return Surface(
      key: Key('habit-cliff-${row.habit}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(head, style: F.body.copyWith(color: p.ink)),
          const SizedBox(height: S.x1),
          Text(body, style: F.over.copyWith(color: p.ink3, height: 1.4)),
        ],
      ),
    );
  }
}

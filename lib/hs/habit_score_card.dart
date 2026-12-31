// Daily Habit Score (0-100) Light Ledger card, "Why this score" + 7d/30d trend
// sheet, and upgraded 5-row 1-tap check-in card with auto Sleep/Exercise +
// 1-tap overrides.
//
// Design rules:
// - Light Ledger aesthetic (warm paper #F6F6F2, flat bordered white cards,
//   Barlow Condensed ExtraBold tabular numerals, #1A7842 Green / #C87600 Amber /
//   #C42B2B Red, AA small-text inks).
// - Reduce Motion: honors MediaQuery.disableAnimationsOf(context) via motion().
// - 360dp narrow viewport & high text scale clean: Wrap / Flexible / FittedBox.
library;

import 'package:flutter/material.dart';
import 'package:supreme_kit/supreme_kit.dart' show LaneIcons;

import '../ui2/kit_icon.dart';
import '../ui2/theme.dart' show Motion, P, S, motion;
import 'habit_score_model.dart';

// Locked D4 band colours (Light Ledger AA-tuned inks + soft pills)
const Color kHabitGreen = Color(0xFF1A7842);
const Color kHabitGreenSoft = Color(0xFFEAF6EF);
const Color kHabitAmber = Color(0xFFC87600);
const Color kHabitAmberInk = Color(0xFF8C5200); // >=6.3:1 AA on soft amber pill
const Color kHabitOnAmber = Color(0xFF1B1405); // white on this amber is only 3.4:1
const Color kHabitAmberSoft = Color(0xFFFDF3E1);
const Color kHabitRed = Color(0xFFC42B2B);
const Color kHabitRedSoft = Color(0xFFFCECEC);
const Color kHabitNeutralInk = Color(0xFF565C6B);
const Color kHabitNeutralSoft = Color(0xFFECEAE2);

({Color accent, Color ink, Color soft, String pill}) habitBandStyle(
  HsHabitBand band, {
  required bool provisional,
  required bool unlogged,
  bool highDrag = false,
}) {
  if (unlogged) {
    return (
      accent: kHabitNeutralInk,
      ink: kHabitNeutralInk,
      soft: kHabitNeutralSoft,
      pill: 'NOT LOGGED',
    );
  }
  final base = switch (band) {
    HsHabitBand.green => (
        accent: kHabitGreen,
        ink: kHabitGreen,
        soft: kHabitGreenSoft,
        pill: provisional ? 'GREEN · LIVE' : 'GREEN · ON TRACK',
      ),
    HsHabitBand.amber => (
        accent: kHabitAmber,
        ink: kHabitAmberInk,
        soft: kHabitAmberSoft,
        pill: provisional ? 'AMBER · LIVE' : 'AMBER · MIXED',
      ),
    HsHabitBand.red => (
        accent: kHabitRed,
        ink: kHabitRed,
        soft: kHabitRedSoft,
        pill: highDrag ? 'RED · HIGH DRAG' : (provisional ? 'RED · LIVE' : 'RED · LOW'),
      ),
    HsHabitBand.none => (
        accent: kHabitNeutralInk,
        ink: kHabitNeutralInk,
        soft: kHabitNeutralSoft,
        pill: 'NOT LOGGED',
      ),
  };
  return base;
}

Color habitBandDotColor(HsHabitBand band, {required bool dimmed}) {
  final c = switch (band) {
    HsHabitBand.green => kHabitGreen,
    HsHabitBand.amber => kHabitAmber,
    HsHabitBand.red => kHabitRed,
    HsHabitBand.none => const Color(0xFFB5B2A8),
  };
  return dimmed ? c.withValues(alpha: 0.45) : c;
}

String _dayNum(String iso) => iso.length >= 10 ? iso.substring(8, 10).replaceFirst(RegExp(r'^0'), '') : iso;

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

String _shortDay(String iso) {
  final d = DateTime.tryParse(iso);
  if (d == null) return iso;
  return '${d.day} ${_months[d.month - 1]}';
}

String _dragPct(double mult) => '${((1.0 - mult) * 100).round()}%';

/// Color-coded Daily Habit Score (0-100) card + 14-day dot strip + 7d/30d trend
/// summary + "Why this score" modal sheet.
class HsHabitScoreCard extends StatelessWidget {
  const HsHabitScoreCard({
    super.key,
    required this.snapshot,
    required this.selectedDay,
    this.onSelectDay,
  });

  final HsHabitScoreSnapshot snapshot;
  final String selectedDay;
  final ValueChanged<String>? onSelectDay;

  @override
  Widget build(BuildContext context) {
    final p = P.of(context);
    final dayScore = snapshot.dayOrFallback(selectedDay);
    final style = habitBandStyle(
      dayScore.band,
      provisional: dayScore.isProvisional,
      unlogged: dayScore.isUnlogged,
      highDrag: dayScore.alcoholMult < 0.7,
    );
    final scoreText = dayScore.score == null
        ? '—'
        : (dayScore.isProvisional ? '~${dayScore.score}' : '${dayScore.score}');
    final baseStr = dayScore.baseScore == null ? '—' : '${dayScore.baseScore!.round()}';
    final alcDrag = dayScore.alcoholMult < 0.999;

    return Container(
      key: const ValueKey('hs-habit-score-card'),
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: p.card,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: p.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              Text(
                'HABIT SCORE',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.1,
                  color: p.ink3,
                ),
              ),
              InkWell(
                key: const ValueKey('hs-habit-why-button'),
                onTap: () => showHsHabitScoreWhy(context, snapshot, dayScore),
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 44),
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  child: Align(
                    widthFactor: 1,
                    heightFactor: 1,
                    child: Text(
                      snapshot.avg7d != null
                          ? '7D AVG ${snapshot.avg7d} · WHY ›'
                          : 'WHY THIS SCORE ›',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.4,
                        color: Color(0xFF5D3FD3),
                        ),
                  ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 70, maxWidth: 112),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerStart,
                  child: Semantics(
                    label: dayScore.score == null
                        ? 'Habit score not logged yet'
                        : 'Habit score ${dayScore.score} out of 100, ${dayScore.band.wire}',
                    child: ExcludeSemantics(
                      child: _AnimatedScoreNumeral(
                        score: dayScore.score,
                        displayText: scoreText,
                        color: style.accent,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      key: const ValueKey('hs-habit-band-pill'),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: style.soft,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        style.pill,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.5,
                          color: style.ink,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      dayScore.isUnlogged
                          ? 'Tap Alcohol, Nutrition & Sugar below. Sleep & Exercise auto-fill.'
                          : alcDrag
                              ? 'Base $baseStr/100 · alcohol applied −${_dragPct(dayScore.alcoholMult)} drag (×${dayScore.alcoholMult.toStringAsFixed(2)}).'
                              : dayScore.usedNeutralRest
                                  ? 'Base $baseStr/100 · earned rest neutral (${dayScore.workoutsPrior6d}d/6d).'
                                  : 'Base $baseStr/100 across Exercise, Sleep, Nutrition & Sugar.',
                      style: TextStyle(fontSize: 13, height: 1.35, color: p.ink2),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              _StatBadge(
                label: '7D AVG',
                value: snapshot.avg7d?.toString() ?? '—',
                sub: snapshot.avg7dN > 0 ? '${snapshot.avg7dN}d' : null,
              ),
              _StatBadge(
                label: '30D AVG',
                value: snapshot.avg30d?.toString() ?? '—',
                sub: snapshot.avg30dN > 0 ? '${snapshot.avg30dN}d' : null,
              ),
              _StatBadge(
                label: 'GREEN STREAK',
                value: snapshot.greenStreak == null ? '—' : '${snapshot.greenStreak}d',
              ),
            ],
          ),
          if (snapshot.last14Days.isNotEmpty) ...[
            const SizedBox(height: 12),
            Divider(color: p.line, height: 1),
            const SizedBox(height: 10),
            _FourteenDayStrip(
              points: snapshot.last14Days,
              selectedDay: selectedDay,
              editableDays: snapshot.editableDays,
              onSelectDay: onSelectDay,
            ),
          ],
        ],
      ),
    );
  }
}

class _AnimatedScoreNumeral extends StatelessWidget {
  const _AnimatedScoreNumeral({
    required this.score,
    required this.displayText,
    required this.color,
  });

  final int? score;
  final String displayText;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontFamily: 'Barlow Condensed',
      fontSize: 64,
      height: 0.94,
      fontWeight: FontWeight.w800,
      color: color,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    if (score == null || MediaQuery.disableAnimationsOf(context)) {
      return Text(displayText, key: const ValueKey('hs-habit-score-number'), style: style, maxLines: 1);
    }
    final prefix = displayText.startsWith('~') ? '~' : '';
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: score!.toDouble()),
      duration: motion(context, Motion.slow),
      curve: Curves.easeOutCubic,
      builder: (_, v, _) => Text(
        '$prefix${v.round()}',
        key: const ValueKey('hs-habit-score-number'),
        style: style,
        maxLines: 1,
      ),
    );
  }
}

class _StatBadge extends StatelessWidget {
  const _StatBadge({required this.label, required this.value, this.sub});
  final String label;
  final String value;
  final String? sub;

  @override
  Widget build(BuildContext context) {
    final p = P.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: p.card2,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            '$label ',
            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: p.ink3),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: p.ink,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          if (sub != null)
            Text(
              ' ($sub)',
              style: TextStyle(fontSize: 11, color: p.ink3),
            ),
        ],
      ),
    );
  }
}

class _FourteenDayStrip extends StatelessWidget {
  const _FourteenDayStrip({
    required this.points,
    required this.selectedDay,
    required this.editableDays,
    required this.onSelectDay,
  });

  final List<HsHabitHistoryPoint> points;
  final String selectedDay;
  final List<String> editableDays;
  final ValueChanged<String>? onSelectDay;

  @override
  Widget build(BuildContext context) {
    final p = P.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final showCount = constraints.maxWidth < 300 ? 10 : points.length;
        final visible = points.length > showCount ? points.sublist(points.length - showCount) : points;
        return Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            for (final pt in visible)
              Expanded(
                child: _DayDot(
                  point: pt,
                  selected: pt.day == selectedDay,
                  onTap: editableDays.contains(pt.day) && onSelectDay != null
                      ? () => onSelectDay!(pt.day)
                      : null,
                  ink: p.ink,
                  inkMuted: p.ink3,
                ),
              ),
          ],
        );
      },
    );
  }
}

class _DayDot extends StatelessWidget {
  const _DayDot({
    required this.point,
    required this.selected,
    required this.onTap,
    required this.ink,
    required this.inkMuted,
  });

  final HsHabitHistoryPoint point;
  final bool selected;
  final VoidCallback? onTap;
  final Color ink;
  final Color inkMuted;

  @override
  Widget build(BuildContext context) {
    final dotColor = habitBandDotColor(
      point.band,
      dimmed: point.status == 'incomplete' || point.status == 'unlogged',
    );
    return Semantics(
      button: onTap != null,
      selected: selected,
      label: '${_shortDay(point.day)}, ${point.score == null ? 'not logged' : 'score ${point.score}, ${point.band.wire}'}',
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        key: ValueKey('hs-habit-dot-${point.day}'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 18,
                height: 18,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: selected ? const Color(0xFF5D3FD3) : Colors.transparent,
                    width: 2,
                  ),
                ),
                child: Container(
                  width: 11,
                  height: 11,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: point.score == null ? Colors.transparent : dotColor,
                    border: point.score == null
                        ? Border.all(color: inkMuted, width: 1.5)
                        : null,
                  ),
                ),
              ),
              const SizedBox(height: 3),
              // Smaller rather than cut to one digit.
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  _dayNum(point.day),
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                    color: selected ? ink : inkMuted,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
              ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Modal breakdown sheet showing the 5 pillars, nonlinear alcohol multiplier
/// explanation, and 30-day bar trend.
Future<void> showHsHabitScoreWhy(
  BuildContext context,
  HsHabitScoreSnapshot snapshot,
  HsHabitDayScore dayScore,
) {
  final p = P.of(context);
  final style = habitBandStyle(
    dayScore.band,
    provisional: dayScore.isProvisional,
    unlogged: dayScore.isUnlogged,
    highDrag: dayScore.alcoholMult < 0.7,
  );
  final alcPillar = dayScore.pillar(HsHabitPillarKind.alcohol);
  final heavyAlc = alcPillar.value == 'mod' || alcPillar.value == 'lot';

  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: p.bg,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => SafeArea(
      child: SingleChildScrollView(
        key: const ValueKey('hs-habit-why-sheet'),
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              children: [
                Text(
                  'HABIT SCORE · ${_shortDay(dayScore.day).toUpperCase()}',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 1, color: p.ink3),
                ),
                Text(
                  'FORMULA V${snapshot.formulaV}',
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: p.ink3),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: p.card,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: p.line),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 104),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            dayScore.score?.toString() ?? '—',
                            style: TextStyle(
                              fontFamily: 'Barlow Condensed',
                              fontSize: 56,
                              height: 0.95,
                              fontWeight: FontWeight.w800,
                              color: style.accent,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: style.soft,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                style.pill,
                                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: style.ink),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Base ${dayScore.baseScore?.round() ?? '—'}/100 × ${dayScore.alcoholMult.toStringAsFixed(2)} alcohol multiplier',
                              style: TextStyle(fontSize: 13, color: p.ink2),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (heavyAlc) ...[
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: kHabitRedSoft,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: kHabitRed.withValues(alpha: 0.3)),
                      ),
                      child: Text(
                        alcPillar.value == 'lot'
                            ? 'Why it dropped so fast: 5+ drinks suppresses restorative HRV sleep (about 39 points less) and raises acute cardiovascular strain. Multiplier ×0.30 (−70%), and disrupted strap sleep may also affect tomorrow.'
                            : 'Why it dropped: 3–4 drinks applies a steep nonlinear recovery drag (×0.58, −42%, capping the day at 58 Amber) and can carry over into tomorrow’s strap sleep.',
                        style: const TextStyle(fontSize: 12.5, height: 1.38, color: kHabitRed, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: p.card,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: p.line),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'WHY THIS NUMBER',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 1, color: p.ink3),
                  ),
                  const SizedBox(height: 10),
                  _BreakdownRow(
                    title: 'Exercise',
                    subtitle: dayScore.usedNeutralRest
                        ? 'Earned rest neutral (${dayScore.workoutsPrior6d} workouts / 6d)'
                        : (dayScore.pillar(HsHabitPillarKind.exercise).detail ?? 'Pending'),
                    scoreLabel: dayScore.usedNeutralRest
                        ? 'Neutral'
                        : _ptsLabel(dayScore.parts['exercise'], 30),
                    badge: dayScore.pillar(HsHabitPillarKind.exercise).mode,
                    accent: dayScore.usedNeutralRest ? kHabitNeutralInk : _ptsColor(dayScore.parts['exercise'], 30),
                  ),
                  Divider(color: p.line, height: 16),
                  _BreakdownRow(
                    title: 'Sleep (last night)',
                    subtitle: _sleepWords(dayScore.pillar(HsHabitPillarKind.sleepNight)) ?? 'No strap night',
                    scoreLabel: _ptsLabel(dayScore.parts['sleep'], 28),
                    badge: dayScore.pillar(HsHabitPillarKind.sleepNight).value != null
                        ? 'set by you'
                        : dayScore.pillar(HsHabitPillarKind.sleepNight).mode,
                    accent: _ptsColor(dayScore.parts['sleep'], 28),
                  ),
                  Divider(color: p.line, height: 16),
                  _BreakdownRow(
                    title: 'Nutrition',
                    subtitle: _nutritionWord(dayScore.pillar(HsHabitPillarKind.nutrition).value),
                    scoreLabel: _ptsLabel(dayScore.parts['nutrition'], 24),
                    badge: dayScore.pillar(HsHabitPillarKind.nutrition).mode,
                    accent: _ptsColor(dayScore.parts['nutrition'], 24),
                  ),
                  Divider(color: p.line, height: 16),
                  _BreakdownRow(
                    title: 'Added Sugar',
                    subtitle: _sugarWord(dayScore.pillar(HsHabitPillarKind.sugar).value),
                    scoreLabel: _ptsLabel(dayScore.parts['sugar'], 18),
                    badge: dayScore.pillar(HsHabitPillarKind.sugar).mode,
                    accent: _ptsColor(dayScore.parts['sugar'], 18),
                  ),
                  Divider(color: p.line, height: 16),
                  _BreakdownRow(
                    title: 'Alcohol Multiplier',
                    subtitle: _alcoholWord(alcPillar.value),
                    scoreLabel: '× ${dayScore.alcoholMult.toStringAsFixed(2)}',
                    badge: alcPillar.source ?? alcPillar.mode,
                    accent: dayScore.alcoholMult < 0.7 ? kHabitRed : (dayScore.alcoholMult < 0.99 ? kHabitAmberInk : kHabitGreen),
                  ),
                ],
              ),
            ),
            if (snapshot.last30Days.isNotEmpty) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: p.card,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: p.line),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      spacing: 8,
                      children: [
                        Text(
                          '30-DAY TREND',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 1, color: p.ink3),
                        ),
                        Text(
                          '7d ${snapshot.avg7d ?? '—'} · 30d ${snapshot.avg30d ?? '—'}',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.ink2),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 64,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          for (final pt in snapshot.last30Days)
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 1),
                                child: FractionallySizedBox(
                                  heightFactor: pt.score == null ? 0.08 : (pt.score!.clamp(8, 100) / 100.0),
                                  alignment: Alignment.bottomCenter,
                                  child: Container(
                                    decoration: BoxDecoration(
                                      color: habitBandDotColor(pt.band, dimmed: pt.status != 'final'),
                                      borderRadius: BorderRadius.circular(2),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 12),
            Text(
              'Bands: 75–100 Green · 50–74 Amber · 0–49 Red. Day rolls over at 04:00 local; incomplete past days are excluded from averages and streaks.',
              style: TextStyle(fontSize: 11.5, height: 1.35, color: p.ink3),
            ),
          ],
        ),
      ),
    ),
  );
}

/// The same three bands as the score, for one part of it.
Color _ptsColor(double? pts, int max) => pts == null
    ? kHabitNeutralInk
    : pts >= max * 0.75
        ? kHabitGreen
        : pts >= max * 0.5
            ? kHabitAmberInk
            : kHabitRed;

String _ptsLabel(double? pts, int max) => pts == null ? '— / $max' : '${pts.round()} / $max';

String _nutritionWord(String? v) => switch (v) {
      'clean' => 'Clean whole foods (excl. sweets)',
      'mixed' => 'Mixed meals',
      'poor' => 'Rough / mostly ultra-processed',
      _ => 'Not logged yet',
    };

String _sugarWord(String? v) => switch (v) {
      'none' => 'None (<15g)',
      'little' => 'A little (~15–35g)',
      'lot' => 'A lot (40g+ sweets / drinks)',
      _ => 'Not logged yet',
    };

String _alcoholWord(String? v) => switch (v) {
      'none' => '0 drinks (no drag)',
      'few' => '1–2 drinks (−15% drag)',
      'mod' => '3–4 drinks (−42% drag)',
      'lot' => '5+ drinks (−70% drag)',
      _ => 'Not logged yet',
    };

/// The chip that hands Sleep back to the strap. Never sent: the server gets null.
const String _autoChip = 'auto';

/// Who decides about Sleep: the strap, or his own answer in its place.
String? _sleepWords(HsHabitPillarState s) {
  final slept = s.measuredSleep;
  if (s.value == null) return s.detail ?? (slept == null ? null : '$slept · strap auto');
  return slept == null ? 'Set by you · no strap night' : 'Set by you · strap says $slept';
}

class _BreakdownRow extends StatelessWidget {
  const _BreakdownRow({
    required this.title,
    required this.subtitle,
    required this.scoreLabel,
    required this.badge,
    required this.accent,
  });

  final String title;
  final String subtitle;
  final String scoreLabel;
  final String badge;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final p = P.of(context);
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: p.ink)),
        const SizedBox(height: 2),
        Text(subtitle, style: TextStyle(fontSize: 12, color: p.ink3)),
      ],
    );
    final score = Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 4,
      children: [
        Text(
          scoreLabel,
          style: TextStyle(
            fontFamily: 'Barlow Condensed',
            fontSize: 22,
            fontWeight: FontWeight.w800,
            color: accent,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: p.card2,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            badge,
            style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: p.ink2),
          ),
        ),
      ],
    );
    // Large text leaves no room side by side.
    if (MediaQuery.textScalerOf(context).scale(10) >= 13) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [words, const SizedBox(height: 4), score],
      );
    }
    return Row(children: [Expanded(child: words), const SizedBox(width: 8), score]);
  }
}

/// Upgraded 5-row 1-tap Daily Check-in card:
/// - Today / Yesterday toggle (plus support for editing H-2 / H-3 from the 14d strip)
/// - Alcohol (0 / 1-2 / 3-4 / 5+)
/// - Nutrition (Clean / Mixed / Rough, excl. sweets)
/// - Added Sugar (None / A little / A lot)
/// - Sleep (an Auto chip with the measured hours, then Great / Okay / Poor for an own answer; only Auto when the server lets the night decide)
/// - Exercise (auto Run/Gym/Steps badge + 1-tap Workout / Active / Rest / None override)
class HsHabitCheckinCard extends StatelessWidget {
  const HsHabitCheckinCard({
    super.key,
    required this.snapshot,
    required this.selectedDay,
    required this.onSelectDay,
    required this.onTapPillar,
    this.onCleanDay,
    this.onResetDay,
    this.saving = false,
    this.note,
  });

  final HsHabitScoreSnapshot snapshot;
  final String selectedDay;
  final ValueChanged<String> onSelectDay;
  final void Function(String day, HsHabitPillarKind pillar, String? value) onTapPillar;
  final ValueChanged<String>? onCleanDay;
  final ValueChanged<String>? onResetDay;
  final bool saving;

  /// Said in place of the hint when a press is not saved yet.
  final String? note;

  @override
  Widget build(BuildContext context) {
    final p = P.of(context);
    final dayScore = snapshot.dayOrFallback(selectedDay);
    final isToday = selectedDay == snapshot.todayDay;
    final isYesterday = selectedDay == snapshot.yesterdayDay;
    final alc = dayScore.pillar(HsHabitPillarKind.alcohol);
    final nut = dayScore.pillar(HsHabitPillarKind.nutrition);
    final sug = dayScore.pillar(HsHabitPillarKind.sugar);
    final slp = dayScore.pillar(HsHabitPillarKind.sleepNight);
    final slept = slp.measuredSleep;
    final ex = dayScore.pillar(HsHabitPillarKind.exercise);

    final alcHint = switch (alc.value) {
      'few' => '−15% drag',
      'mod' => '−42% drag',
      'lot' => '−70% drag',
      'none' => '×1.00 clean',
      _ => 'nonlinear drag',
    };

    return Container(
      key: const ValueKey('hs-habit-checkin-card'),
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: p.card,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: p.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              Text(
                isToday || isYesterday
                    ? 'DAILY CHECK-IN'
                    : 'CHECK-IN · ${_shortDay(selectedDay).toUpperCase()}',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 1, color: p.ink3),
              ),
              Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: p.card2,
                  borderRadius: BorderRadius.circular(10),
                ),
                // Smaller rather than cut off when the text is very large.
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _DaySwitchBtn(
                        key: const ValueKey('hs-habit-tab-today'),
                        label: 'TODAY',
                        active: isToday,
                        onTap: () => onSelectDay(snapshot.todayDay),
                      ),
                      _DaySwitchBtn(
                        key: const ValueKey('hs-habit-tab-yesterday'),
                        label: 'YESTERDAY',
                        active: isYesterday,
                        onTap: () => onSelectDay(snapshot.yesterdayDay),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _PillarRow(
            title: 'Alcohol',
            hint: alcHint,
            hintColor: alc.value == 'mod' || alc.value == 'lot' ? kHabitRed : (alc.value == 'few' ? kHabitAmberInk : p.ink3),
            hintSoft: alc.value == 'mod' || alc.value == 'lot' ? kHabitRedSoft : (alc.value == 'few' ? kHabitAmberSoft : null),
            selected: alc.value,
            chips: const [
              ('none', '0', kHabitGreen),
              ('few', '1–2', kHabitAmber),
              ('mod', '3–4', kHabitRed),
              ('lot', '5+', kHabitRed),
            ],
            pillar: HsHabitPillarKind.alcohol,
            onTap: (v) => onTapPillar(selectedDay, HsHabitPillarKind.alcohol, alc.value == v ? null : v),
          ),
          const SizedBox(height: 10),
          _PillarRow(
            title: 'Nutrition',
            hint: 'whole foods (excl. sweets)',
            hintColor: p.ink3,
            selected: nut.value,
            chips: const [
              ('clean', 'Clean', kHabitGreen),
              ('mixed', 'Mixed', kHabitAmber),
              ('poor', 'Rough', kHabitRed),
            ],
            pillar: HsHabitPillarKind.nutrition,
            onTap: (v) => onTapPillar(selectedDay, HsHabitPillarKind.nutrition, nut.value == v ? null : v),
          ),
          const SizedBox(height: 10),
          _PillarRow(
            title: 'Added Sugar',
            hint: 'sweets / sugary drinks',
            hintColor: p.ink3,
            selected: sug.value,
            chips: const [
              ('none', 'None', kHabitGreen),
              ('little', 'A little', kHabitAmber),
              ('lot', 'A lot', kHabitRed),
            ],
            pillar: HsHabitPillarKind.sugar,
            onTap: (v) => onTapPillar(selectedDay, HsHabitPillarKind.sugar, sug.value == v ? null : v),
          ),
          const SizedBox(height: 10),
          _PillarRow(
            title: 'Sleep',
            hint: _sleepWords(slp) ?? 'No strap night',
            hintColor: slp.isAuto ? kHabitGreen : (slp.value != null && slept != null ? kHabitAmberInk : p.ink3),
            hintSoft: slp.isAuto ? kHabitGreenSoft : (slp.value != null && slept != null ? kHabitAmberSoft : null),
            selected: slp.value ?? (slept != null ? _autoChip : null),
            chips: [
              if (slept != null) (_autoChip, 'Auto $slept', _ptsColor(slp.value == null ? slp.points : null, 28)),
              if (slept == null || slp.canSet) ...const [
                ('great', 'Great', kHabitGreen),
                ('okay', 'Okay', kHabitAmber),
                ('poor', 'Poor', kHabitRed),
              ],
            ],
            pillar: HsHabitPillarKind.sleepNight,
            enabled: slept == null || slp.canSet,
            onTap: (v) {
              if (v == _autoChip && slp.value == null) return; // it is automatic already
              onTapPillar(selectedDay, HsHabitPillarKind.sleepNight, v == _autoChip || slp.value == v ? null : v);
            },
          ),
          const SizedBox(height: 10),
          _PillarRow(
            title: 'Exercise',
            hint: ex.detail ?? 'auto',
            hintColor: ex.isAuto ? kHabitGreen : p.ink3,
            hintSoft: ex.isAuto ? kHabitGreenSoft : null,
            selected: ex.value,
            autoHighlight: ex.isAuto ? ex.autoValue : null,
            chips: const [
              ('workout', 'Workout', kHabitGreen),
              ('active', 'Active', kHabitGreen),
              ('rest', 'Rest', kHabitAmber),
              ('none', 'None', kHabitRed),
            ],
            pillar: HsHabitPillarKind.exercise,
            onTap: (v) => onTapPillar(selectedDay, HsHabitPillarKind.exercise, ex.value == v ? null : v),
          ),
          const SizedBox(height: 12),
          Divider(color: p.line, height: 1),
          const SizedBox(height: 10),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 6,
            children: [
              Text(
                saving ? 'Saving…' : note ?? 'Tap a chip to save',
                style: TextStyle(fontSize: 11.5, color: p.ink3),
              ),
              Wrap(
                children: [
                  if (onCleanDay != null)
                    TextButton(
                      key: const ValueKey('hs-habit-clean-day'),
                      onPressed: () => onCleanDay!(selectedDay),
                      style: TextButton.styleFrom(
                        foregroundColor: kHabitGreen,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        minimumSize: const Size(44, 44),
                      ),
                      child: const Text('Clean day', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
                    ),
                  if (onResetDay != null)
                    TextButton(
                      key: const ValueKey('hs-habit-reset-day'),
                      onPressed: () => onResetDay!(selectedDay),
                      style: TextButton.styleFrom(
                        foregroundColor: p.ink3,
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                        minimumSize: const Size(44, 44),
                      ),
                      child: const Text('Reset', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                    ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DaySwitchBtn extends StatelessWidget {
  const _DaySwitchBtn({super.key, required this.label, required this.active, required this.onTap});
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = P.of(context);
    return Semantics(
      button: true,
      selected: active,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: active ? p.card : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            border: active ? Border.all(color: p.line) : null,
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: active ? p.ink : p.ink3,
            ),
          ),
        ),
      ),
    );
  }
}

class _PillarRow extends StatelessWidget {
  const _PillarRow({
    required this.title,
    required this.hint,
    required this.hintColor,
    this.hintSoft,
    required this.selected,
    this.autoHighlight,
    required this.chips,
    required this.pillar,
    this.enabled = true,
    required this.onTap,
  });

  final String title;
  final String hint;
  final Color hintColor;
  final Color? hintSoft;
  final String? selected;
  final String? autoHighlight;
  final List<(String, String, Color)> chips;
  final HsHabitPillarKind pillar;

  /// False: it only tells, there is nothing to press.
  final bool enabled;
  final ValueChanged<String> onTap;

  @override
  Widget build(BuildContext context) {
    final p = P.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 4,
          children: [
            Text(title, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: p.ink)),
            Container(
              padding: hintSoft != null
                  ? const EdgeInsets.symmetric(horizontal: 8, vertical: 2)
                  : EdgeInsets.zero,
              decoration: hintSoft != null
                  ? BoxDecoration(color: hintSoft, borderRadius: BorderRadius.circular(6))
                  : null,
              child: Text(
                hint,
                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: hintColor),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final (value, label, fill) in chips)
              _HabitChip(
                key: ValueKey('hs-habit-chip-${pillar.wire}-$value'),
                title: title,
                label: label,
                selected: selected == value,
                autoMatched: selected == null && autoHighlight == value,
                fillColor: fill,
                onTap: enabled ? () => onTap(value) : null,
              ),
          ],
        ),
      ],
    );
  }
}

class _HabitChip extends StatelessWidget {
  const _HabitChip({
    super.key,
    required this.title,
    required this.label,
    required this.selected,
    required this.autoMatched,
    required this.fillColor,
    required this.onTap,
  });

  /// Which habit it is for, said aloud: two habits have a "None".
  final String title;
  final String label;
  final bool selected;
  final bool autoMatched;
  final Color fillColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = P.of(context);
    final active = selected || autoMatched;
    final bg = selected
        ? fillColor
        : (autoMatched ? fillColor.withValues(alpha: 0.14) : p.card2);
    final fg = selected
        ? (fillColor == kHabitAmber ? kHabitOnAmber : Colors.white)
        : (autoMatched ? (fillColor == kHabitAmber ? kHabitAmberInk : fillColor) : p.ink);
    final border = active ? fillColor : p.line;

    return Semantics(
      button: onTap != null,
      selected: active,
      label: autoMatched ? '$title: $label, filled in automatically' : '$title: $label',
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          constraints: const BoxConstraints(minHeight: 44, minWidth: 64),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: border, width: active ? 1.5 : 1),
          ),
          child: Text.rich(
            TextSpan(
              text: label,
              children: [
                if (autoMatched)
                  WidgetSpan(
                    alignment: PlaceholderAlignment.middle,
                    child: Padding(
                      padding: const EdgeInsetsDirectional.only(start: 4),
                      child: LaneGlyph(LaneIcons.check, size: 14, color: fg),
                    ),
                  ),
              ],
            ),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: fg,
            ),
          ),
        ),
      ),
    );
  }
}

/// Combined Today habit widget managing selected day + saving state.
class HsHabitTodayBundle extends StatefulWidget {
  const HsHabitTodayBundle({
    super.key,
    required this.snapshot,
    required this.onTapPillar,
    this.onCleanDay,
    this.onResetDay,
    this.saving = false,
    this.note,
  });

  final HsHabitScoreSnapshot snapshot;
  final void Function(String day, HsHabitPillarKind pillar, String? value) onTapPillar;
  final ValueChanged<String>? onCleanDay;
  final ValueChanged<String>? onResetDay;
  final bool saving;

  /// Said in place of the hint when a press is not saved yet.
  final String? note;

  @override
  State<HsHabitTodayBundle> createState() => _HsHabitTodayBundleState();
}

class _HsHabitTodayBundleState extends State<HsHabitTodayBundle> {
  String? _selectedDay;

  String get _day {
    final s = _selectedDay;
    if (s != null && widget.snapshot.isEditable(s)) return s;
    return widget.snapshot.todayDay;
  }

  /// Today is kept as "today", not as its date: tomorrow it is another day.
  void _select(String d) => setState(() => _selectedDay = d == widget.snapshot.todayDay ? null : d);

  @override
  Widget build(BuildContext context) {
    final day = _day;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HsHabitScoreCard(
          snapshot: widget.snapshot,
          selectedDay: day,
          onSelectDay: _select,
        ),
        const SizedBox(height: S.x3),
        HsHabitCheckinCard(
          snapshot: widget.snapshot,
          selectedDay: day,
          onSelectDay: _select,
          onTapPillar: widget.onTapPillar,
          onCleanDay: widget.onCleanDay,
          onResetDay: widget.onResetDay,
          saving: widget.saving,
          note: widget.note,
        ),
      ],
    );
  }
}

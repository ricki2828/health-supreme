// Today's usual grid: four tiles that each put today's reading on your own
// usual band, and the week's strain on your usual line. The visuals are the
// shared kit's (packages/supreme_visuals); the figures come from
// today_usual_view.dart. Count-ups play once and honour reduce motion (the kit's
// PlayOnce shows the final figure at once). Every tile reads out as one line.
library;

import 'package:flutter/material.dart';
import 'package:supreme_kit/supreme_kit.dart' show LaneIcons;
import 'package:supreme_visuals/supreme_visuals.dart';

import '../theme/supreme_theme.dart';
import '../ui2/sleep_ring_model.dart' show SleepStageMin;
import '../ui2/kit_icon.dart';
import '../ui2/theme.dart';
import 'progress_inputs.dart';
import 'simple_parts.dart';
import 'today_spark.dart';
import 'today_usual_view.dart';
import 'trend_chart.dart' show hsMonoLabel;

/// A tile's door: the screen its reading opens.
typedef HsUsualOpen = void Function(HsUsualKey key);

class HsTodayUsualGrid extends StatelessWidget {
  const HsTodayUsualGrid({
    super.key,
    required this.series,
    required this.today,
    this.stages,
    this.home,
    this.onOpen,
  });

  final HsProgressSeries series;
  final DateTime today;

  /// Last night's stage minutes, for the sleep tile's belt.
  final SleepStageMin? stages;

  /// Today's recovery and sleep as Home's loader has them (see [HsHomeToday]).
  final HsHomeToday? home;
  final HsUsualOpen? onOpen;

  @override
  Widget build(BuildContext context) {
    final v = hsUsualViewOf(series, today, home: home);
    if (v.isEmpty) return const SizedBox.shrink();
    HsUsualTile t(HsUsualKey k) => v.tiles.firstWhere((e) => e.key == k);
    Widget tile(HsUsualKey k) => _Tile(
      tile: t(k),
      stages: k == HsUsualKey.sleep ? stages : null,
      onTap: onOpen == null ? null : () => onOpen!(k),
    );
    // Past 1.3 a figure like "10h 45m" is wider than half the screen: one tile
    // a row then, so no digit is cut off.
    final wide = MediaQuery.textScalerOf(context).scale(10) > 13.01;
    Widget pair(HsUsualKey a, HsUsualKey b) => wide
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              tile(a),
              const SizedBox(height: S.x3),
              tile(b),
            ],
          )
        : IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: tile(a)),
                const SizedBox(width: S.x3),
                Expanded(child: tile(b)),
              ],
            ),
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        pair(HsUsualKey.recovery, HsUsualKey.sleep),
        const SizedBox(height: S.x3),
        pair(HsUsualKey.hrv, HsUsualKey.rhr),
        const SizedBox(height: S.x3),
      ],
    );
  }
}

/// A figure that counts up once to [value] (the kit's PlayOnce: nothing
/// repeats, and reduced motion gives the final figure at once).
class _CountUp extends StatelessWidget {
  const _CountUp({
    required this.value,
    required this.text,
    required this.format,
    required this.style,
  });
  final double? value;
  final String text;
  final String Function(double) format;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final v = value;
    if (v == null) return _figure(text, style);
    return PlayOnce(
      play: true,
      duration: const Duration(milliseconds: 600),
      builder: (context, t) => _figure(format(v * outCubic(t)), style),
    );
  }
}

/// A figure on one line. Hours and minutes ("7h 18m") keep the minutes mark
/// small, so the figure stays one line at large text.
Widget _figure(String text, TextStyle style) {
  final m = RegExp(r'^(.*h.*\d)m$').firstMatch(text);
  if (m == null) return Text(text, style: style, maxLines: 1, softWrap: false);
  return Text.rich(
    TextSpan(
      style: style,
      children: [
        TextSpan(text: m[1]),
        TextSpan(
          text: 'm',
          style: style.copyWith(fontSize: (style.fontSize ?? 34) * 0.5),
        ),
      ],
    ),
    maxLines: 1,
    softWrap: false,
  );
}

class _Tile extends StatelessWidget {
  const _Tile({required this.tile, required this.onTap, this.stages});
  final HsUsualTile tile;
  final SleepStageMin? stages;
  final VoidCallback? onTap;

  static Color _colour(HsUsualKey k) => switch (k) {
    HsUsualKey.recovery => SupremeColors.recovery,
    HsUsualKey.sleep => SupremeColors.sleep,
    HsUsualKey.hrv => SupremeColors.hrv,
    HsUsualKey.rhr => SupremeColors.restingHr,
  };

  @override
  Widget build(BuildContext context) {
    final t = tile;
    final w = t.week;
    const white = Colors.white;
    final number = F.n34.copyWith(
      fontSize: 34,
      color: white.withValues(alpha: t.provisional ? 0.75 : 1),
    );
    // A read that failed says so in place of the usual line.
    final failed = t.building != null && t.building!.contains("ouldn't");
    final line = w?.line ?? (t.building ?? 'No reading');
    final average = w?.averageLine ?? '';
    // A failed read says so once, in the line; the range stays empty.
    final range = failed ? '' : (w?.range ?? '');
    // With both, two short lines: "7-day average 65", "in usual, 59–69".
    final sits = average.isNotEmpty && _isRange(range);
    final body = HsHeroCard(
      color: _colour(t.key),
      padding: const EdgeInsets.all(S.x4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(t.kicker, style: hsMonoLabel(white), maxLines: 1),
          if (t.nightText.isNotEmpty) ...[
            const SizedBox(height: 2),
            HsNightMark(
              night: t.night,
              text: t.nightText,
              style: F.cap.copyWith(color: white, fontWeight: FontWeight.w700),
            ),
          ],
          const SizedBox(height: S.x2),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Flexible(
                child: _CountUp(
                  value: t.value,
                  text: t.valueText,
                  format: t.format,
                  style: number,
                ),
              ),
              if (t.value != null && t.unit.isNotEmpty) ...[
                const SizedBox(width: 4),
                Text(
                  t.unit,
                  style: F.cap.copyWith(
                    color: white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: S.x2),
          if (w != null && w.hasChart)
            // The open ring is a figure that can still move; with no figure yet
            // the line ends where the last final night left it.
            HsTileSpark(
              week: w,
              settling: t.night == HsNight.settling && t.value != null,
            )
          else
            const SizedBox(height: S.x2),
          const SizedBox(height: S.x2),
          if (t.yesterday case final y?) ...[
            Divider(color: white.withValues(alpha: 0.35), height: S.x3),
            // Wraps as two pieces: neither the day nor the figure is cut.
            SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: 4,
                children: [
                  Text(y.label, style: F.cap.copyWith(color: white)),
                  Text(
                    y.text,
                    style: F.cap.copyWith(
                      color: white,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ),
          ],
          // The average first: the verdict is about it, not about the big
          // number, which is one night.
          if (average.isNotEmpty)
            Text(
              average,
              style: F.cap.copyWith(color: white, fontWeight: FontWeight.w700),
            ),
          if (sits)
            _rangeLine(range, F.cap.copyWith(color: white), '${w!.words},')
          else ...[
            Text(
              line,
              style: F.body.copyWith(color: white, fontWeight: FontWeight.w700),
            ),
            if (range.isNotEmpty)
              _rangeLine(range, F.cap.copyWith(color: white)),
          ],
        ],
      ),
    );
    return Semantics(
      container: true,
      button: onTap != null,
      onTap: onTap,
      label: [
        t.head.isEmpty ? t.semantic : t.head,
        if (stages != null &&
            stages!.deep != null &&
            stages!.rem != null &&
            stages!.light != null)
          'stages approximate: deep ${stages!.deep} min, REM ${stages!.rem} min, light ${stages!.light} min',
        // The rule's week only: the old stored band is not read out as well.
        if (w != null)
          [
            if (average.isNotEmpty) average.toLowerCase(),
            w.line.toLowerCase(),
          ].join(', ')
        // A failed read with no number is said once, by the head ("couldn't be
        // read"). With a number the head is the number, so the line is read too.
        else if (t.building != null && !(failed && t.value == null))
          t.building!.toLowerCase(),
        if (range.isNotEmpty) range.toLowerCase(),
      ].join(', '),
      excludeSemantics: true,
      child: onTap == null
          ? body
          : GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onTap,
              child: body,
            ),
    );
  }
}

/// Settling is amber with a clock, settled is lime with a tick: words and
/// shape as well as colour.
class HsNightMark extends StatelessWidget {
  const HsNightMark({
    super.key,
    required this.night,
    required this.text,
    required this.style,
  });
  final HsNight night;
  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.only(top: 1),
        child: LaneGlyph(
          night == HsNight.settled ? LaneIcons.checkCircle : LaneIcons.clock,
          size: 16,
          color: night == HsNight.settled
              ? SupremeColors.glintLime
              : SupremeColors.glintAmber,
        ),
      ),
      const SizedBox(width: 4),
      Flexible(child: Text(text, style: style)),
    ],
  );
}

const _usualLead = 'Usual ';

/// A range ("Usual 59–69"), not what the usual still needs.
bool _isRange(String range) =>
    range.startsWith(_usualLead) && !range.startsWith('Usual after');

/// "Usual 6h 58m–7h 45m", or [lead] in place of "Usual": if it must wrap, it
/// breaks after the lead, never in the range.
Widget _rangeLine(String range, TextStyle style, [String lead = 'Usual']) {
  if (!_isRange(range)) return Text(range, style: style);
  return Wrap(
    spacing: 4,
    children: [
      Text(lead, style: style),
      // Spaces inside each end stay together; a long range may break after the dash.
      Text(
        range.substring(_usualLead.length).replaceAll(' ', '\u00A0'),
        style: style,
      ),
    ],
  );
}

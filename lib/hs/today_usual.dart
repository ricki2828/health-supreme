// Today's usual grid: four tiles that each put today's reading on your own
// usual band, and the week's strain on your usual line. The visuals are the
// shared kit's (packages/supreme_visuals); the figures come from
// today_usual_view.dart. Count-ups play once and honour reduce motion (the kit's
// PlayOnce shows the final figure at once). Every tile reads out as one line.
library;

import 'package:flutter/material.dart';
import 'package:supreme_visuals/supreme_visuals.dart';

import '../theme/hs_visual_look.dart';
import '../ui2/sleep_ring_model.dart' show SleepStageMin;
import '../ui2/theme.dart';
import 'progress_inputs.dart';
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
    this.onOpenStrain,
  });

  final HsProgressSeries series;
  final DateTime today;

  /// Last night's stage minutes, for the sleep tile's belt.
  final SleepStageMin? stages;

  /// Today's recovery and sleep as Home's loader has them (see [HsHomeToday]).
  final HsHomeToday? home;
  final HsUsualOpen? onOpen;
  final VoidCallback? onOpenStrain;

  @override
  Widget build(BuildContext context) {
    final v = hsUsualViewOf(series, today, home: home);
    if (v.isEmpty) return const SizedBox.shrink();
    final look = HsVisualLook.card(context);
    HsUsualTile t(HsUsualKey k) => v.tiles.firstWhere((e) => e.key == k);
    Widget tile(HsUsualKey k) => _Tile(
      tile: t(k),
      look: look,
      stages: k == HsUsualKey.sleep ? stages : null,
      onTap: onOpen == null ? null : () => onOpen!(k),
    );
    Widget pair(HsUsualKey a, HsUsualKey b) => IntrinsicHeight(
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
        _WeekCard(week: v.week, look: look, onTap: onOpenStrain),
        const SizedBox(height: S.x3),
      ],
    );
  }
}

BoxDecoration _cardBox(P p) => BoxDecoration(
  color: p.card,
  borderRadius: BorderRadius.circular(20),
  border: Border.all(color: p.line),
);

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
    if (v == null) return Text(text, style: style);
    return PlayOnce(
      play: true,
      duration: const Duration(milliseconds: 600),
      builder: (context, t) => Text(format(v * outCubic(t)), style: style),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    required this.tile,
    required this.look,
    required this.stages,
    required this.onTap,
  });
  final HsUsualTile tile;
  final VisualLook look;
  final SleepStageMin? stages;
  final VoidCallback? onTap;

  static List<(double, Color)>? _belt(SleepStageMin? s) {
    if (s == null || s.deep == null || s.rem == null || s.light == null) {
      return null;
    }
    final out = [
      (s.deep!.toDouble(), C.indigo),
      (s.rem!.toDouble(), C.purple),
      (s.light!.toDouble(), C.sky),
      (s.awake?.toDouble() ?? 0, C.orange),
    ];
    return out.fold(0.0, (a, e) => a + e.$1) > 0 ? out : null;
  }

  @override
  Widget build(BuildContext context) {
    final p = P.of(context);
    final t = tile;
    final belt = _belt(stages);
    final number = F.n34.copyWith(
      fontSize: 34,
      color: t.provisional ? p.ink3 : p.ink,
    );
    final body = Container(
      padding: const EdgeInsets.all(S.x4),
      decoration: _cardBox(p),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(t.kicker, style: hsMonoLabel(p.ink2), maxLines: 1),
          const SizedBox(height: S.x2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                _CountUp(
                  value: t.value,
                  text: t.valueText,
                  format: t.format,
                  style: number,
                ),
                if (t.value != null && t.unit.isNotEmpty) ...[
                  const SizedBox(width: 4),
                  Text(t.unit, style: F.cap.copyWith(color: p.ink2)),
                ],
              ],
            ),
          ),
          const SizedBox(height: S.x3),
          UsualBandRange(
            value: t.value,
            low: t.lo,
            high: t.hi,
            min: t.min,
            max: t.max,
            look: look,
          ),
          if (belt != null) ...[
            const SizedBox(height: S.x2),
            EffortBelt(
              weights: [for (final e in belt) e.$1],
              colors: [for (final e in belt) e.$2],
              thickness: 8,
              look: look,
            ),
          ],
          const SizedBox(height: S.x2),
          if (t.provisional)
            Text('Still arriving', style: F.cap.copyWith(color: p.ink3)),
          if (t.deltaText != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: DeltaChip(text: t.deltaText!, tone: t.tone, look: look),
            ),
          if (t.building != null)
            Text(t.building!, style: F.cap.copyWith(color: p.ink3)),
          if (t.usualText.isNotEmpty)
            Text(t.usualText, style: F.cap.copyWith(color: p.ink3)),
          if (t.value == null && t.building == null)
            Text('No reading today', style: F.cap.copyWith(color: p.ink3)),
        ],
      ),
    );
    final stageLine = belt == null
        ? ''
        : ', stages approximate: deep ${stages!.deep} min, REM ${stages!.rem} min, light ${stages!.light} min';
    return Semantics(
      container: true,
      button: onTap != null,
      onTap: onTap,
      label: '${t.semantic}$stageLine',
      child: ExcludeSemantics(
        child: onTap == null
            ? body
            : GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onTap,
                child: body,
              ),
      ),
    );
  }
}

class _WeekCard extends StatelessWidget {
  const _WeekCard({required this.week, required this.look, this.onTap});
  final HsStrainWeek week;
  final VisualLook look;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = P.of(context);
    final w = week;
    final weekValue = double.tryParse(w.weekText);
    final body = Container(
      padding: const EdgeInsets.all(S.x4),
      decoration: _cardBox(p),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '7-DAY STRAIN',
                  style: hsMonoLabel(p.ink2),
                  maxLines: 1,
                ),
              ),
              if (w.chipText != null) DeltaChip(text: w.chipText!, look: look),
            ],
          ),
          const SizedBox(height: S.x2),
          _CountUp(
            value: weekValue,
            text: w.weekText,
            format: (v) => v.toStringAsFixed(1),
            style: F.n34.copyWith(fontSize: 34, color: p.ink),
          ),
          const SizedBox(height: S.x3),
          UsualLineColumns(
            values: w.values,
            usual: w.usualDay,
            usualLabel: w.usualDay == null ? null : 'USUAL',
            highlight: w.values.length - 1,
            labels: w.labels,
            height: 72,
            look: look,
          ),
          const SizedBox(height: S.x2),
          Wrap(
            spacing: S.x3,
            children: [
              if (w.todayText != null)
                Text(w.todayText!, style: F.cap.copyWith(color: p.ink)),
              if (w.building != null)
                Text(w.building!, style: F.cap.copyWith(color: p.ink3))
              else if (w.usualText.isNotEmpty)
                Text(w.usualText, style: F.cap.copyWith(color: p.ink3)),
            ],
          ),
        ],
      ),
    );
    return Semantics(
      container: true,
      button: onTap != null,
      onTap: onTap,
      label: w.semantic,
      child: ExcludeSemantics(
        child: onTap == null
            ? body
            : GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onTap,
                child: body,
              ),
      ),
    );
  }
}

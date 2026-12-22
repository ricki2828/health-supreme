// Parts of the one Activity page: the last-7-days hero and the three start
// buttons. Pure widgets; the data comes from the screen that owns it.
library;

import 'package:flutter/material.dart';
import 'package:supreme_kit/supreme_kit.dart' show LaneIcons;
import '../ui2/kit_icon.dart';

import '../theme/supreme_theme.dart';
import '../ui2/theme.dart';
import 'caps_text.dart';
import 'simple_parts.dart';
import 'trend_chart.dart' show hsMonoLabel;

/// "2h 36" for a long stretch, "36 min" under an hour.
String hsLoadTime(Duration d) {
  final m = d.inMinutes;
  final h = m ~/ 60;
  final r = m % 60;
  return h > 0 ? '${h}h ${r.toString().padLeft(2, '0')}' : '$m min';
}

/// The same figure for a screen reader: "2 hours 36 minutes".
String hsLoadSpoken(Duration d) {
  final m = d.inMinutes;
  final h = m ~/ 60;
  final r = m % 60;
  String unit(int n, String one) => n == 1 ? '$n $one' : '$n ${one}s';
  if (h == 0) return unit(r, 'minute');
  if (r == 0) return unit(h, 'hour');
  return '${unit(h, 'hour')} ${unit(r, 'minute')}';
}

/// Time per day for the seven days ending on [end]'s day, oldest first, today
/// last. A session counts on the day it starts, and time that two rows share
/// (an import over your own session, a kept double) is counted once.
List<Duration> hsDayTimes(
  Iterable<({DateTime start, Duration duration})> spans,
  DateTime end,
) {
  final byDay = List<List<({int s, int e})>>.generate(7, (_) => []);
  for (final s in spans) {
    final slot =
        6 -
        DateTime.utc(end.year, end.month, end.day)
            .difference(DateTime.utc(s.start.year, s.start.month, s.start.day))
            .inDays;
    if (slot < 0 || slot > 6) continue;
    final a = s.start.millisecondsSinceEpoch ~/ 1000;
    byDay[slot].add((s: a, e: a + s.duration.inSeconds));
  }
  return [
    for (final day in byDay)
      () {
        day.sort((x, y) => x.s.compareTo(y.s));
        var total = 0, until = -1 << 62;
        for (final r in day) {
          final from = r.s > until ? r.s : until;
          if (r.e > from) total += r.e - from;
          if (r.e > until) until = r.e;
        }
        return Duration(seconds: total);
      }(),
  ];
}

/// The green card: the last seven days of active time, and one bar per day.
/// [days] holds each day's time, oldest first, today last; [letters] names
/// them. A bar is that day's time against the biggest day; the biggest day is
/// lime and a day with nothing is a thin faint line.
class HsLoadHero extends StatelessWidget {
  const HsLoadHero({super.key, required this.days, required this.letters});
  final List<Duration> days;
  final List<String> letters;

  static const double barMax = 56;
  static const double barMin = 4;

  /// The figure on the card: the seven bars added up.
  static Duration total(List<Duration> days) =>
      days.fold(Duration.zero, (a, b) => a + b);

  @override
  Widget build(BuildContext c) {
    final sum = total(days);
    final biggest = days.fold(Duration.zero, (a, b) => b > a ? b : a);
    final lime = biggest == Duration.zero ? -1 : days.lastIndexOf(biggest);
    const white = Colors.white;
    final label = biggest == Duration.zero
        ? 'Last 7 days: no active time.'
        : 'Last 7 days: ${hsLoadSpoken(sum)}. '
              'Biggest day ${hsLoadSpoken(biggest)}.';
    return HsHeroCard(
      color: SupremeColors.activity,
      semanticLabel: label,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('LOAD, LAST 7 DAYS', style: hsMonoLabel(white)),
          const SizedBox(height: S.x2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              hsLoadTime(sum),
              key: const ValueKey('hs-act-hero-total'),
              style: F.n48.copyWith(
                fontSize: 80,
                height: .92,
                fontWeight: FontWeight.w800,
                color: white,
              ),
            ),
          ),
          const SizedBox(height: S.x4),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              // Gaps between the bars, not inside them: all seven are one width.
              for (var i = 0; i < days.length; i++) ...[
                if (i > 0) const SizedBox(width: S.x2),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        height: barMax,
                        child: Align(
                          alignment: Alignment.bottomCenter,
                          child: Container(
                            key: ValueKey('hs-act-bar-$i'),
                            width: double.infinity,
                            height:
                                biggest == Duration.zero ||
                                    days[i] == Duration.zero
                                ? barMin
                                : barMin +
                                      (barMax - barMin) *
                                          (days[i].inSeconds /
                                              biggest.inSeconds),
                            decoration: BoxDecoration(
                              color: i == lime
                                  ? SupremeColors.glintLime
                                  : days[i] == Duration.zero
                                  ? white.withValues(alpha: .5)
                                  : white,
                              borderRadius: BorderRadius.circular(5),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: S.x2),
                      Text(letters[i], style: hsMonoLabel(white)),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

/// RUN, WEIGHTS and OTHER in one row. When a word would be cut at the reader's
/// text size they wrap: two to a row, then one to a row.
class HsStartButtons extends StatelessWidget {
  const HsStartButtons({
    super.key,
    required this.onRun,
    required this.onWeights,
    required this.onOther,
    required this.runLabel,
    required this.weightsLabel,
    required this.otherLabel,
  });
  final VoidCallback onRun, onWeights, onOther;

  /// What a screen reader says for each (the first two name the app opened).
  final String runLabel, weightsLabel, otherLabel;

  static const double _gap = S.x2;
  static const double _padX = S.x1;
  static const double _arrow = 16;

  static TextStyle _style() =>
      F.title.copyWith(fontSize: 21, color: Colors.white);

  @override
  Widget build(BuildContext c) {
    final scaler = MediaQuery.textScalerOf(c);
    double need(String word, bool arrow) {
      final tp = TextPainter(
        text: TextSpan(text: word.toUpperCase(), style: _style()),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
      )..layout();
      return tp.width + (arrow ? S.x1 + _arrow : 0) + 2 * _padX;
    }

    return LayoutBuilder(
      builder: (c, box) {
        final w = box.maxWidth;
        final widest = [
          need('Run', true),
          need('Weights', true),
          need('Other', false),
        ].reduce((a, b) => a > b ? a : b);
        final third = (w - 2 * _gap) / 3;
        final half = (w - _gap) / 2;
        final per = widest <= third
            ? 3
            : widest <= half
            ? 2
            : 1;
        Widget pill(
          Key k,
          Color color,
          String word,
          bool arrow,
          String spoken,
          VoidCallback tap,
          double width,
        ) => SizedBox(
          width: width,
          child: _Pill(
            key: k,
            color: color,
            word: word,
            arrow: arrow,
            spoken: spoken,
            onTap: tap,
          ),
        );
        final width = per == 3
            ? third
            : per == 2
            ? half
            : w;
        return Wrap(
          spacing: _gap,
          runSpacing: _gap,
          children: [
            pill(
              const ValueKey('hs-act-run'),
              SupremeColors.sleep,
              'Run',
              true,
              runLabel,
              onRun,
              width,
            ),
            pill(
              const ValueKey('hs-act-weights'),
              SupremeColors.progress,
              'Weights',
              true,
              weightsLabel,
              onWeights,
              width,
            ),
            pill(
              const ValueKey('hs-act-other'),
              SupremeColors.ink900,
              'Other',
              false,
              otherLabel,
              onOther,
              per == 2 ? w : width,
            ),
          ],
        );
      },
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({
    super.key,
    required this.color,
    required this.word,
    required this.arrow,
    required this.spoken,
    required this.onTap,
  });
  final Color color;
  final String word, spoken;
  final bool arrow;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext c) => Semantics(
    button: true,
    label: spoken,
    excludeSemantics: true,
    onTap: onTap,
    child: Material(
      color: color,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: HsStartButtons._padX,
              vertical: S.x3,
            ),
            child: Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CapsText(word, style: HsStartButtons._style()),
                  if (arrow) ...[
                    const SizedBox(width: S.x1),
                    const LaneGlyph(
                      LaneIcons.trendUp,
                      size: HsStartButtons._arrow,
                      color: Colors.white,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

// The weigh-in card on Health: the latest weight, its seven-day trend, how old
// it is, and a button to type one in.
//
// The rules for weight in this app (lib/data/journal_fields.dart) still hold,
// with one change Ricki asked for (card b_3e1cd2bc00d8, P1-11): the latest
// reading is shown as a number. There is no change since last time, no arrow,
// no target, no colour that means good or bad, and an old reading only says
// how old it is. It never asks for one.
library;

import 'package:flutter/material.dart';
import 'package:supreme_kit/supreme_kit.dart' show LaneIcons;

import '../compute/inputs/measurement_inputs.dart' show weighings;
import '../data/day_label.dart';
import '../data/db.dart';
import '../data/journal_fields.dart';
import '../ui2/screens/home_screen.dart' show go, prettyDay, repoOf, unitsOf;
import '../ui2/screens/journal_compose.dart'
    show askWeight, kWeightTrendDays, weightByDay, weightTrendPage;
import '../ui2/screens/log_workout.dart' show bumpInsights;
import '../ui2/ui2.dart';
import 'overlay_host.dart';
import 'start.dart' show hsProfileWeightKg;

const Key kHsWeighIn = ValueKey('hs-weigh-in');
const Key kHsWeighInLog = ValueKey('hs-weigh-in-log');

/// A reading older than this many days says how old it is in a badge.
const int kWeighInStaleDays = 7;

/// What a typed weight may be, kg: the range the phone's own readings are held
/// to (vitals_collector.dart).
const double kWeighInMinKg = 20, kWeighInMaxKg = 400;

/// Every weigh-in the app can see, one per local day.
@immutable
class HsWeighIns {
  const HsWeighIns({this.byDay = const {}, this.typedToday, this.profileKg});

  /// Kilograms by `yyyy-MM-dd`: typed, from a paired scale, or from the
  /// phone's health store. The latest of a day stands for it.
  final Map<String, double> byDay;

  /// What was typed for today, for the box to start from.
  final double? typedToday;

  /// The profile's weight: shown when there is no weigh-in, so the figure is
  /// never simply gone.
  final double? profileKg;

  /// The newest day with a reading, never one after [today].
  String? latestDay(String today) {
    String? best;
    for (final d in byDay.keys) {
      if (d.compareTo(today) > 0) continue;
      if (best == null || d.compareTo(best) > 0) best = d;
    }
    return best;
  }
}

typedef HsWeighInLoader = Future<HsWeighIns> Function(DateTime now);

/// The journal, the paired scale and the phone's health store. The last two
/// come through the desk deck's own reader, which leaves out this app's own
/// writes and other people's weighings.
Future<HsWeighIns> hsLoadWeighIns(DateTime now) async {
  final typed = await LocalDb.journalMetricsByDay();
  // Each on its own: a locked health store must not hide what was typed.
  var read = const <({double kg, int atMs})>[];
  try {
    final host = HsOverlayHost.instance.value;
    read = host == null
        ? await weighings()
        : [
            for (final v in await host.bodyReadings())
              if (v.metric == 'weight_kg')
                (kg: v.value, atMs: v.computedAt.millisecondsSinceEpoch),
          ];
  } catch (_) {}
  double? profile;
  try {
    profile = await hsProfileWeightKg();
  } catch (_) {}
  return HsWeighIns(
    byDay: weightByDay(typed, read, nowMs: now.millisecondsSinceEpoch),
    typedToday: typed[dayLabelOf(now)]?['weight_kg']?.value,
    profileKg: profile,
  );
}

class HsWeighInCard extends StatefulWidget {
  const HsWeighInCard({
    super.key,
    this.data,
    this.loader = hsLoadWeighIns,
    this.now = DateTime.now,
  });

  /// Handed in by tests and goldens; nothing is read then.
  final HsWeighIns? data;
  final HsWeighInLoader loader;
  final DateTime Function() now;

  @override
  State<HsWeighInCard> createState() => _HsWeighInCardState();
}

class _HsWeighInCardState extends State<HsWeighInCard>
    with WidgetsBindingObserver, RevisionReload {
  HsWeighIns? _data;
  bool _failed = false;

  @override
  bool get revisionReloads => widget.data == null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    reload();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Stepping on the scale happens while the app is away.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) reload();
  }

  @override
  void reload() {
    if (widget.data == null) _read();
  }

  Future<void> _read() async {
    final token = beginRead(#weighIns);
    try {
      final d = await widget.loader(widget.now());
      if (stillNewest(#weighIns, token)) {
        setState(() => (_data = d, _failed = false));
      }
    } catch (_) {
      // What is on screen stays; only a first read that fails says so.
      if (stillNewest(#weighIns, token)) setState(() => _failed = true);
    }
  }

  Future<void> _log(HsWeighIns d) async {
    final repo = repoOf(context);
    final next = await askWeight(context, unitsOf(context), d.typedToday);
    if (next == null || !mounted) return;
    final kg = next.value;
    if (kg == null && d.typedToday == null) return;
    if (kg != null && (kg < kWeighInMinKg || kg > kWeighInMaxKg)) {
      final u = unitsOf(context);
      String w(double v) => u?.weight(v) ?? '${v.round()} kg';
      _say('Not saved. Enter ${w(kWeighInMinKg)} to ${w(kWeighInMaxKg)}.');
      return;
    }
    final now = widget.now();
    try {
      if (repo == null) throw StateError('no database');
      await repo.editJournalMetrics(dayLabelOf(now), (day) {
        if (kg == null) {
          day.remove('weight_kg');
        } else {
          // With its time, so it stands over a scale reading from earlier today.
          day['weight_kg'] = JournalMetricValue(
            kg,
            atMinuteOfDay: now.hour * 60 + now.minute,
          );
        }
      });
    } catch (_) {
      if (mounted) _say('Not saved. Try again.');
      return;
    }
    if (!mounted) return;
    bumpInsights(context);
    reload();
  }

  void _say(String words) => ScaffoldMessenger.maybeOf(context)
    ?..clearSnackBars()
    ..showSnackBar(SnackBar(content: Text(words)));

  void _openTrend(HsWeighIns d) {
    final now = widget.now();
    final from = dayLabelOf(
      DateTime(now.year, now.month, now.day - (kWeightTrendDays - 1)),
    );
    go(
      context,
      weightTrendPage({
        for (final e in d.byDay.entries)
          if (e.key.compareTo(from) >= 0) e.key: e.value,
      }),
    );
  }

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final u = unitsOf(c);
    final d = widget.data ?? _data;
    final today = dayLabelOf(widget.now());
    String weight(double kg) => u?.weight(kg) ?? '${kg.toStringAsFixed(1)} kg';

    final day = d?.latestDay(today);
    final String? figure;
    var words = '';
    String? badge;
    if (d == null) {
      figure = null;
      words = _failed
          ? 'Could not read your weigh-ins. Tap to try again.'
          : ' ';
    } else if (day != null) {
      figure = weight(d.byDay[day]!);
      final age = calendarDaysBetween(
        DateTime.parse(day),
        DateTime.parse(today),
      );
      final when = switch (age) {
        0 => 'Today',
        1 => 'Yesterday',
        <= 30 => '$age days ago',
        _ => prettyDay(day),
      };
      if (age > kWeighInStaleDays) {
        badge = when;
      } else {
        words = when;
      }
      final trend = weightTrendEwma({
        for (final e in d.byDay.entries)
          if (e.key.compareTo(today) <= 0) e.key: e.value,
      });
      if (trend.length > 1) {
        words = [
          if (words.isNotEmpty) words,
          '7-day trend ${weight(trend[day]!)}',
        ].join(' · ');
      }
    } else if (d.profileKg != null) {
      figure = weight(d.profileKg!);
      words = 'From your profile. No weigh-in yet.';
    } else {
      figure = null;
      words = 'No weigh-in yet';
    }

    final VoidCallback? open = d == null
        ? (_failed ? reload : null)
        : () => _openTrend(d);
    return Material(
      key: kHsWeighIn,
      color: p.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: p.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: open,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: S.x4, vertical: S.x3),
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  button: open != null,
                  label: [
                    'Weigh-in',
                    ?figure,
                    ?badge,
                    if (words.trim().isNotEmpty) words,
                  ].join(', '),
                  excludeSemantics: true,
                  onTap: open,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              'Weigh-in',
                              style: F.head.copyWith(
                                color: p.ink,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                          const SizedBox(width: S.x1),
                          LaneGlyph(
                            LaneIcons.chevronRight,
                            size: 16,
                            color: p.ink3,
                          ),
                        ],
                      ),
                      if (figure != null)
                        Wrap(
                          spacing: S.x2,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(figure, style: F.n24.copyWith(color: p.ink)),
                            if (badge != null)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: S.x2,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: p.card2,
                                  borderRadius: R.rPill,
                                ),
                                child: Text(
                                  badge,
                                  style: F.cap.copyWith(
                                    color: p.ink2,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      if (words.isNotEmpty)
                        Text(words, style: F.body.copyWith(color: p.ink2)),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: S.x3),
              Pressable(
                key: kHsWeighInLog,
                semanticLabel: 'Log a weigh-in',
                onTap: d == null ? null : () => _log(d),
                child: Container(
                  constraints: const BoxConstraints(
                    minHeight: 44,
                    minWidth: 64,
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: S.x4),
                  decoration: BoxDecoration(
                    color: p.card2,
                    borderRadius: R.rPill,
                  ),
                  child: Center(
                    widthFactor: 1,
                    heightFactor: 1,
                    child: Text('LOG', style: F.button.copyWith(color: p.ink)),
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

// The weigh-in card on Health: the latest weight, its seven-day trend, how old
// it is, and a button to type one in.
//
// The rules for weight in this app (lib/data/journal_fields.dart) still hold,
// with one change Ricki asked for (card b_3e1cd2bc00d8, P1-11): the latest
// reading is shown as a number. There is no change since last time, no arrow,
// no target, no colour that means good or bad, and an old reading only says
// how old it is. It never asks for one.
library;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:supreme_kit/supreme_kit.dart' show LaneIcons;

import '../compute/inputs/measurement_inputs.dart' show nearWeight, weighings;
import '../data/day_label.dart';
import '../data/db.dart';
import '../data/journal_fields.dart';
import '../state/units_controller.dart' show UnitsController;
import '../ui2/screens/home_screen.dart' show go, prettyDay, repoOf, unitsOf;
import '../ui2/screens/journal_compose.dart'
    show askWeight, kWeightTrendDays, weightByDay, weightTrendPage;
import '../ui2/screens/log_workout.dart' show bumpInsights;
import '../ui2/ui2.dart';
import 'start.dart' show hsProfileWeightKg;
import 'vitals_collector.dart' show HsPlatformHealthBodySource;

const Key kHsWeighIn = ValueKey('hs-weigh-in');
const Key kHsWeighInLog = ValueKey('hs-weigh-in-log');

/// A reading older than this many days says how old it is in a badge.
const int kWeighInStaleDays = 7;

/// What a typed weight may be, kg: the range the phone's own readings are held
/// to (vitals_collector.dart).
const double kWeighInMinKg = 20, kWeighInMaxKg = 400;

typedef HsWeighing = ({double kg, int atMs});

/// What this app holds itself: the journal, the paired scale, the profile.
typedef HsOwnWeights = ({
  Map<String, Map<String, JournalMetricValue>> typed,
  List<HsWeighing> scale,
  double? profileKg,
});

/// Every weigh-in the app can see, one per local day.
@immutable
class HsWeighIns {
  const HsWeighIns({
    this.byDay = const {},
    this.typed = const {},
    this.profileKg,
  });

  /// [own] with what the [phone]'s health store gave.
  factory HsWeighIns.of(
    HsOwnWeights own,
    List<HsWeighing> phone,
    DateTime now,
  ) => HsWeighIns(
    byDay: weightByDay(
      own.typed,
      // The same weighing can come by both ways.
      hisWeighings({...own.scale, ...phone}, now, own.profileKg),
      nowMs: now.millisecondsSinceEpoch,
    ),
    typed: {
      for (final e in own.typed.entries)
        if (e.value['weight_kg'] case final v?) e.key: v.value,
    },
    profileKg: own.profileKg,
  );

  /// Kilograms by `yyyy-MM-dd`: typed, from a paired scale, or from the
  /// phone's health store. The latest of a day stands for it.
  final Map<String, double> byDay;

  /// The typed ones only, for the box to start from.
  final Map<String, double> typed;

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

Future<HsOwnWeights> hsOwnWeights() async {
  double? profile;
  try {
    profile = await hsProfileWeightKg();
  } catch (_) {}
  return (
    typed: await LocalDb.journalMetricsByDay(),
    scale: await weighings(),
    profileKg: profile,
  );
}

/// Which of [all] are this user's, in time order. A scale weighs whoever steps
/// on it, so they start at the first one near the [profile]'s weight, and
/// [weightByDay] follows the weight from there. None near it: the profile is
/// out of date (nothing updates it from the phone), and they start at the
/// first three in a row that agree. Until there are three they are somebody
/// else's.
List<HsWeighing> hisWeighings(
  Iterable<HsWeighing> all,
  DateTime now,
  double? profile,
) {
  final ws = [
    for (final w in all)
      if (w.kg >= kWeighInMinKg &&
          w.kg <= kWeighInMaxKg &&
          w.atMs <= now.millisecondsSinceEpoch)
        w,
  ]..sort((a, b) => a.atMs.compareTo(b.atMs));
  final near = ws.indexWhere((w) => nearWeight(w.kg, profile));
  if (near >= 0) return ws.sublist(near);
  for (var i = 0; i + 2 < ws.length; i++) {
    if (nearWeight(ws[i + 1].kg, ws[i].kg) &&
        nearWeight(ws[i + 2].kg, ws[i + 1].kg)) {
      return ws.sublist(i);
    }
  }
  return const [];
}

class HsWeighInCard extends StatefulWidget {
  const HsWeighInCard({
    super.key,
    this.data,
    this.own = hsOwnWeights,
    this.phone = _phoneWeights,
    this.now = DateTime.now,
  });

  /// Handed in by tests and goldens; nothing is read then.
  final HsWeighIns? data;
  final Future<HsOwnWeights> Function() own;

  /// The health store's weights, or null when it gave nothing.
  final Future<List<HsWeighing>?> Function(DateTime now) phone;
  final DateTime Function() now;

  static Future<List<HsWeighing>?> _phoneWeights(DateTime now) =>
      HsPlatformHealthBodySource().readWeights(now);

  @override
  State<HsWeighInCard> createState() => _HsWeighInCardState();
}

class _HsWeighInCardState extends State<HsWeighInCard>
    with WidgetsBindingObserver, RevisionReload {
  HsOwnWeights? _own;
  bool _failed = false;

  /// What the phone last gave while this card was up. A read that gives
  /// nothing changes neither the figure nor the trend, it only says so.
  List<HsWeighing>? _phone;
  bool _phoneSilent = false;

  @override
  bool get revisionReloads => widget.data == null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    reload();
    _readPhone();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Stepping on the scale happens while the app is away.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    reload();
    _readPhone();
  }

  @override
  void reload() {
    if (widget.data == null) _readOwn();
  }

  // Apart from [_readPhone]: what this app holds never waits for the phone, and
  // the phone is asked when the card comes up, not after every change in here.
  Future<void> _readOwn() async {
    final token = beginRead(#ownWeights);
    try {
      final own = await widget.own();
      if (stillNewest(#ownWeights, token)) {
        setState(() => (_own = own, _failed = false));
      }
    } catch (_) {
      // What is on screen stays.
      if (stillNewest(#ownWeights, token)) setState(() => _failed = true);
    }
  }

  Future<void> _readPhone() async {
    if (widget.data != null) return;
    final token = beginRead(#phoneWeights);
    List<HsWeighing>? got;
    try {
      got = await widget.phone(widget.now());
    } catch (_) {}
    if (!stillNewest(#phoneWeights, token)) return;
    setState(() {
      _phone = got ?? _phone;
      _phoneSilent = got == null;
    });
  }

  /// [u] comes from the build: [unitsOf] answers null outside one, and a
  /// typed pound would be stored as a kilogram.
  Future<void> _log(HsWeighIns d, UnitsController? u) async {
    final repo = repoOf(context);
    // The day the box was opened on: saved after midnight, it is still that
    // evening's weight.
    final at = widget.now();
    final day = dayLabelOf(at);
    final before = d.typed[day];
    final next = await askWeight(context, u, before);
    if (next == null || !mounted) return;
    final kg = next.value;
    // Untouched: a new time would put an old figure over a later scale one.
    if (kg == before) return;
    if (kg != null && (kg < kWeighInMinKg || kg > kWeighInMaxKg)) {
      // Whole pounds that are inside the same limits.
      final range = u?.isImperial ?? false ? '45 to 881 lb' : '20 to 400 kg';
      _say('Not saved. Enter $range.');
      return;
    }
    try {
      if (repo == null) throw StateError('no database');
      await repo.editJournalMetrics(day, (m) {
        if (kg == null) {
          m.remove('weight_kg');
        } else {
          // With its time, so it stands over a scale reading from earlier today.
          m['weight_kg'] = JournalMetricValue(
            kg,
            atMinuteOfDay: at.hour * 60 + at.minute,
          );
        }
      });
    } catch (_) {
      if (mounted) _say('Not saved. Try again.');
      return;
    }
    if (!mounted) return;
    // Every tab reads again, this card with them (RevisionReload).
    bumpInsights(context);
  }

  void _say(String words) => ScaffoldMessenger.maybeOf(context)
    ?..clearSnackBars()
    ..showSnackBar(SnackBar(content: Text(words)));

  void _openTrend(HsWeighIns d) {
    go(context, weightTrendPage(_trendDays(d)));
  }

  /// The days the trend is made from, the same for the card and its page.
  Map<String, double> _trendDays(HsWeighIns d) {
    final now = widget.now();
    final from = dayLabelOf(
      DateTime(now.year, now.month, now.day - (kWeightTrendDays - 1)),
    );
    final today = dayLabelOf(now);
    return {
      for (final e in d.byDay.entries)
        if (e.key.compareTo(from) >= 0 && e.key.compareTo(today) <= 0)
          e.key: e.value,
    };
  }

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final u = unitsOf(c);
    final own = _own;
    final d =
        widget.data ??
        (own == null
            ? null
            : HsWeighIns.of(own, _phone ?? const [], widget.now()));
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
        // The day alone would make last year's look recent.
        _ when day.substring(0, 4) == today.substring(0, 4) => prettyDay(day),
        _ => '${prettyDay(day)} ${day.substring(0, 4)}',
      };
      if (age > kWeighInStaleDays) {
        badge = when;
      } else {
        words = when;
      }
      final trend = weightTrendEwma(_trendDays(d));
      if (trend.length > 1 && trend.containsKey(day)) {
        words = [
          if (words.isNotEmpty) words,
          '7-day trend ${weight(trend[day]!)}',
        ].join(' · ');
      }
    } else if (d.profileKg != null) {
      figure = weight(d.profileKg!);
      words = 'From your profile. No weigh-in found.';
    } else {
      figure = null;
      words = 'No weigh-in found';
    }
    final store = defaultTargetPlatform == TargetPlatform.iOS
        ? 'Apple Health'
        : 'Health Connect';
    final note = switch (0) {
      _ when d == null || widget.data != null => null,
      _ when _failed => 'Could not read them again',
      _ when _phoneSilent => 'No weight from $store',
      _ when _phone == null => 'Checking $store',
      _ => null,
    };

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
                    ?note,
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
                      if (note != null)
                        Text(note, style: F.cap.copyWith(color: p.ink3)),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: S.x3),
              Pressable(
                key: kHsWeighInLog,
                semanticLabel: 'Log a weigh-in',
                onTap: d == null ? null : () => _log(d, u),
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

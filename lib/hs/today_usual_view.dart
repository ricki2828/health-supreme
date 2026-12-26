// What Today's usual grid says, as data (pure Dart, no widgets): four tiles
// that each put today's reading on your own usual, and the 7 days of strain
// on your usual line. Every figure comes from the stored series Progress
// already reads. Usual = the stored band for HRV and resting HR (the pipeline's
// centre ± spread) and the middle half of your last 28 days for recovery,
// sleep and Progress. A missing reading is a dash, a missing usual is
// "building", an unreadable series is "Couldn't read": never a made-up band.
library;

import 'package:clock/clock.dart';
import 'package:supreme_visuals/supreme_visuals.dart' show DeltaTone, signed;

import '../ui2/trend.dart' show Side, UsualRange;
import 'progress_inputs.dart';
import 'progress_score.dart' show kProgressLoadMinDays;
import '../state/clock_format.dart' show formatClockOf;
import 'today_week.dart';

enum HsUsualKey { recovery, sleep, hrv, rhr }

/// Last night's figures: they can still move, or they are final. [unknown] is
/// a past day, or no night to speak of: then nothing is said.
enum HsNight { unknown, settling, settled }

/// From the pipeline's own word (`recoveryStateOf`). A final night that may be
/// only part of one ([confirmed] false) shows its figures and claims nothing.
HsNight hsNightOf(String? recoveryState, {bool confirmed = false}) =>
    switch (recoveryState) {
  'night_in_progress' || 'provisional' => HsNight.settling,
  'final' when confirmed => HsNight.settled,
  _ => HsNight.unknown,
};

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

/// "Wed": the day before [today], by the calendar (never 24 h back).
String hsYesterdayName(DateTime today) =>
    _weekdays[DateTime(today.year, today.month, today.day - 1).weekday - 1];

/// Days of history a usual needs before it is drawn (the stored bands use 14
/// nights too).
const int kUsualBandMinDays = 14;

/// The middle half of [values] (the quartiles), or null under
/// [kUsualBandMinDays] of them. Returns the band, its median and how many
/// values there were.
({UsualRange? band, double? median, int have}) hsQuartileBand(
  Iterable<double> values,
) {
  final w = values.toList()..sort();
  if (w.length < kUsualBandMinDays) {
    return (band: null, median: null, have: w.length);
  }
  double q(double f) {
    final x = (w.length - 1) * f;
    final i = x.floor();
    final j = x.ceil();
    return w[i] + (w[j] - w[i]) * (x - i);
  }

  return (band: UsualRange(q(.25), q(.75)), median: q(.5), have: w.length);
}

/// Your own usual for a series: the middle half of the last 28 days before
/// today. Null under [kUsualBandMinDays] readings; `have` says how many there
/// are, for the "building" line.
({UsualRange? band, double? median, int have}) hsOwnUsual(List<double?> s) =>
    hsQuartileBand(hsWindow(s, 1, 28));

class HsUsualTile {
  const HsUsualTile({
    required this.key,
    required this.kicker,
    required this.value,
    required this.valueText,
    required this.format,
    required this.unit,
    required this.lo,
    required this.hi,
    required this.min,
    required this.max,
    required this.building,
    required this.deltaText,
    required this.tone,
    required this.usualText,
    required this.semantic,
    this.provisional = false,
    this.night = HsNight.unknown,
    this.nightText = '',
    this.yesterday,
    this.week,
    this.head = '',
  });
  final HsUsualKey key;
  final String kicker;

  /// Today's reading, or null (a dash, never a zero).
  final double? value;
  final String valueText, unit;

  /// How the count-up writes a figure on its way to [value].
  final String Function(double) format;
  final double? lo, hi;
  final double min, max;

  /// "Building usual · 9/14" while the usual has too few days.
  final String? building;

  /// "+4 ms": the reading against the middle of your usual; null with no
  /// reading or no usual.
  final String? deltaText;
  final DeltaTone tone;

  /// "Usual 46–58 ms", or empty while building.
  final String usualText;

  /// One line saying every figure, for the screen reader.
  final String semantic;

  /// Today's night is still arriving (the number can move): drawn quiet, no
  /// delta.
  final bool provisional;

  /// Whether this figure can still move, and the tile's words for it:
  /// "Settling · 07:30", "Settling", "Settled", or empty.
  final HsNight night;
  final String nightText;

  /// Yesterday's figure ("Wed", "66"), beside a figure that is
  /// marked; null when yesterday has none.
  final ({String label, String text})? yesterday;

  /// The week against your usual, from the trend rule: what the tile writes.
  final HsTileWeek? week;

  /// What the screen reader hears first: the measure and its reading, no
  /// verdict (the week line says where it sits, once).
  final String head;
}

/// Today's recovery, sleep, resting HR and strain as Home's own loader gives them. The loader
/// refuses a held-over night and flags a provisional one, so where Home
/// supplies this the tiles say what the old rings said (a dash, or a quiet
/// number), not what the stored series' last slot holds.
class HsHomeToday {
  const HsHomeToday({
    this.recovery,
    this.sleepMin,
    this.rhr,
    this.hrv,
    this.strain,
    this.recoveryProvisional = false,
    this.sleepProvisional = false,
    this.night = HsNight.unknown,
    this.settlesAt,
    this.now,
  });
  final double? recovery, sleepMin, rhr, hrv, strain;
  final bool recoveryProvisional, sleepProvisional;

  /// Where last night stands.
  final HsNight night;

  /// The earliest moment the figures can be final, and the time now (tests
  /// and goldens; else the clock, so it is right at every redraw).
  final DateTime? settlesAt, now;

  /// "07:30" while that moment is still to come. Past it only a strap sync is
  /// missing, and no clock time would be true.
  String? get settlesText =>
      night != HsNight.settling ||
          settlesAt == null ||
          !(now ?? clock.now()).isBefore(settlesAt!)
      ? null
      : formatClockOf(settlesAt!);

  /// The top card's words for a night that is not final yet.
  String get settlingLine => settlesText != null
      ? 'Still settling · final from $settlesText'
      : settlesAt != null
      ? 'Still settling · final after the next strap sync'
      : 'Still settling';
}

class HsStrainWeek {
  const HsStrainWeek({
    required this.values,
    required this.labels,
    required this.usualDay,
    required this.weekText,
    required this.chipText,
    required this.usualText,
    required this.building,
    required this.semantic,
    this.todayText,
  });

  /// Today's strain so far ("Today 11.4 so far"), apart from the total: today
  /// is still building. Null with no reading.
  final String? todayText;

  /// The seven complete days before today, oldest first (Progress's Load
  /// reads the same days: today is still building); a day with no reading is
  /// 0 (a ghost rail), not a quiet day.
  final List<double> values;
  final List<String> labels;

  /// Your usual day's strain (usual week / 7), or null while building.
  final double? usualDay;

  /// A week's strain from those days: the mean of the days with a reading
  /// times 7 (a day with no strap is not a zero day), "64.2", or '—'.
  final String weekText;

  /// "88% of usual", or null.
  final String? chipText;
  final String usualText;
  final String? building;
  final String semantic;
}

class HsUsualView {
  const HsUsualView({required this.tiles, required this.week});
  final List<HsUsualTile> tiles;
  final HsStrainWeek week;

  /// Nothing recorded in any of the five series: the grid stays away. A read
  /// that failed is not "nothing recorded": the tiles stay and say so.
  bool get isEmpty =>
      tiles.every((t) => t.value == null && t.lo == null) &&
      week.values.every((v) => v == 0) &&
      !tiles.any((t) => t.building?.contains("ouldn't") ?? false);
}

String _hm(double min) {
  final m = min.round();
  return '${m ~/ 60}h ${(m % 60).toString().padLeft(2, '0')}m';
}

String _int(double v) => v.round().toString();

HsUsualView hsUsualViewOf(
  HsProgressSeries s,
  DateTime today, {
  HsHomeToday? home,
}) {
  double? last(List<double?> v) =>
      v.isEmpty || v.last == null || !v.last!.isFinite ? null : v.last;

  HsUsualTile tile(
    HsUsualKey key,
    String kicker,
    List<double?> series, {
    required String unit,
    required String Function(double) fmt,
    required String Function(double) deltaFmt,
    UsualRange? stored,
    bool lowerIsBetter = false,
    double? floor,
    double? ceil,
    String Function(double)? bandFmt,
    String? bandUnit,
    String name = '',
    required String failedKey,
    required String trendKey,
    ({double? v, bool provisional})? given,
  }) {
    final own = hsOwnUsual(series);
    final band = stored ?? own.band;
    final centre = stored?.usual ?? own.median;
    final v = given != null ? given.v : last(series);
    final provisional = given?.provisional ?? false;
    final failedNow = s.failed.contains(failedKey) && series.isEmpty;
    final night = failedNow || home == null
        ? HsNight.unknown
        : provisional
        ? HsNight.settling
        // A final night with no reading here has nothing to call settled.
        // Nor has HRV while its series may still hold the unfinished one.
        : home.night == HsNight.settled &&
              (v == null || (key == HsUsualKey.hrv && home.hrv == null))
        ? HsNight.unknown
        : home.night;
    final nightText = switch (night) {
      HsNight.settling =>
        home?.settlesText == null ? 'Settling' : 'Settling · ${home!.settlesText}',
      HsNight.settled => 'Settled',
      HsNight.unknown => '',
    };
    final before = night == HsNight.unknown || series.length < 2
        ? null
        : series[series.length - 2];
    final yesterday = before == null || !before.isFinite
        ? null
        : (
            label: hsYesterdayName(today),
            text: '${fmt(before)}${unit.isEmpty ? '' : ' $unit'}',
          );
    final failed = s.failed.contains(failedKey) && series.isEmpty;
    final present = hsWindow(series, 0, 28);
    // The scale covers the month, the band and today, padded a little, so a
    // dot never sits on the very end.
    final all = [...present, ?band?.lo, ?band?.hi];
    var lo = all.isEmpty ? 0.0 : all.reduce((a, b) => a < b ? a : b);
    var hi = all.isEmpty ? 1.0 : all.reduce((a, b) => a > b ? a : b);
    final pad = (hi - lo) * .12 + 1e-6;
    lo -= pad;
    hi += pad;
    if (floor != null && lo < floor) lo = floor;
    if (ceil != null && hi > ceil) hi = ceil;

    String? building;
    if (failed) {
      // Home may still hold today's number: only the usual is missing then.
      building = v != null ? "Usual couldn't be read" : "Couldn't read";
    } else if (band == null) {
      building = 'Building usual · ${own.have}/$kUsualBandMinDays';
    }
    String? deltaText;
    var tone = DeltaTone.neutral;
    if (v != null && band != null && centre != null && !provisional) {
      final d = v - centre;
      deltaText =
          '${signed(deltaFmt(d.abs()), d.roundToDouble() == 0 ? 0 : d)}${unit.isEmpty ? '' : ' $unit'}';
      tone = switch (band.side(v)) {
        Side.inside => DeltaTone.neutral,
        Side.above => lowerIsBetter ? DeltaTone.worse : DeltaTone.better,
        Side.below => lowerIsBetter ? DeltaTone.better : DeltaTone.worse,
      };
    }
    final fb = bandFmt ?? fmt;
    final u = bandUnit ?? unit;
    final usualText = band == null
        ? ''
        : 'Usual ${fb(band.lo) == fb(band.hi) ? fb(band.lo) : '${fb(band.lo)}–${fb(band.hi)}'}${u.isEmpty ? '' : ' $u'}';
    final valueText = v == null ? '—' : fmt(v);
    final head = [
      name.isEmpty ? kicker.toLowerCase() : name,
      v == null
          ? (failed ? "couldn't be read" : 'no reading')
          : '$valueText${unit.isEmpty ? '' : ' $unit'}',
      if (night == HsNight.settling)
        home?.settlesText == null
            ? 'still settling'
            : 'still settling, final from ${home!.settlesText}'
      else if (night == HsNight.settled)
        'settled',
      if (yesterday != null)
        '${yesterday.label.toLowerCase()} ${yesterday.text}',
    ].join(', ');
    final semantic = [
      head,
      if (deltaText != null)
        '$deltaText against your usual, ${tone == DeltaTone.neutral ? 'inside your range' : (tone == DeltaTone.better ? 'better than usual' : 'worse than usual')}'
      else if (building != null)
        building.toLowerCase(),
      if (usualText.isNotEmpty) usualText.toLowerCase(),
    ].join(', ');
    return HsUsualTile(
      key: key,
      kicker: kicker,
      value: v,
      valueText: valueText,
      format: fmt,
      unit: unit,
      lo: band?.lo,
      hi: band?.hi,
      min: lo,
      max: hi,
      building: building,
      deltaText: deltaText,
      tone: tone,
      usualText: usualText,
      semantic: semantic,
      head: head,
      provisional: provisional,
      night: night,
      nightText: nightText,
      yesterday: yesterday,
      week: series.isEmpty
          ? null
          : hsTileWeekOf(
              trendKey,
              // No figure while it settles: the line and the average leave the
              // unfinished one out too.
              night == HsNight.settling && v == null
                  ? [...series.take(series.length - 1), null]
                  : series,
            ),
    );
  }

  final tiles = [
    tile(
      HsUsualKey.recovery,
      'RECOVERY',
      s.recovery,
      unit: '',
      fmt: _int,
      deltaFmt: _int,
      floor: 0,
      ceil: 100,
      name: 'recovery',
      failedKey: 'readiness',
      trendKey: 'readiness',
      given: home == null
          ? null
          : (v: home.recovery, provisional: home.recoveryProvisional),
    ),
    tile(
      HsUsualKey.sleep,
      'SLEEP',
      s.sleepMin,
      unit: '',
      bandUnit: 'h',
      fmt: _hm,
      deltaFmt: (d) => d.round() >= 60 ? _hm(d) : '${d.round()}m',
      bandFmt: (m) => (m / 60).toStringAsFixed(1),
      floor: 0,
      name: 'sleep',
      failedKey: 'sleep',
      trendKey: 'sleep',
      given: home == null
          ? null
          : (v: home.sleepMin, provisional: home.sleepProvisional),
    ),
    tile(
      HsUsualKey.hrv,
      'HRV',
      s.hrv,
      unit: 'ms',
      fmt: _int,
      deltaFmt: _int,
      stored: s.hrvBand,
      floor: 0,
      bandFmt: _int,
      name: 'overnight HRV',
      failedKey: 'hrv',
      trendKey: 'hrv',
      // The stored series already holds the unfinished night's HRV: it must
      // not stand there as this morning's.
      given: home?.night == HsNight.settling
          ? (v: last(s.hrv), provisional: true)
          : home?.night == HsNight.settled && home?.hrv != null
          ? (v: home!.hrv, provisional: false)
          : null,
    ),
    tile(
      HsUsualKey.rhr,
      'RESTING HR',
      s.rhr,
      unit: 'bpm',
      fmt: _int,
      deltaFmt: _int,
      stored: s.rhrBand,
      lowerIsBetter: true,
      floor: 0,
      bandFmt: _int,
      name: 'resting heart rate',
      failedKey: 'resting_hr',
      trendKey: 'resting_hr',
      given: home == null ? null : (v: home.rhr, provisional: false),
    ),
  ];

  // Strain: the seven complete days before today as columns (today is still
  // building, and Progress's Load reads the same days), on your usual day.
  final n = s.strain.length;
  double? day(int back) =>
      n - 1 - back >= 0 &&
          s.strain[n - 1 - back] != null &&
          s.strain[n - 1 - back]!.isFinite
      ? s.strain[n - 1 - back]
      : null;
  final vals = <double>[for (var i = 7; i >= 1; i--) day(i) ?? 0];
  const initials = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
  final labels = [
    for (var i = 7; i >= 1; i--)
      // Calendar arithmetic: subtracting 24 h lands on the wrong date from
      // midnight (or just after it) across a clock change.
      initials[DateTime(today.year, today.month, today.day - i).weekday - 1],
  ];
  final week = hsWeeklyStrain(s.strain, 1);
  final usualWeek = hsUsualWeeklyStrain(s.strain, 1);
  final present28 = hsWindow(s.strain, 1, 28).length;
  final todayStrain = home != null ? home.strain : day(0);
  final todayText = todayStrain == null
      ? null
      : 'Today ${todayStrain.toStringAsFixed(1)} so far';
  final strainFailed = s.failed.contains('strain') && s.strain.isEmpty;
  final pct = week != null && usualWeek != null && usualWeek > 0
      ? (week / usualWeek * 100).round()
      : null;
  final weekText = week == null ? '—' : week.toStringAsFixed(1);
  final chip = pct == null ? null : '$pct% of usual';
  final usualText = usualWeek == null
      ? ''
      : 'Usual ${usualWeek.toStringAsFixed(1)}';
  final building = strainFailed
      ? "Couldn't read"
      : usualWeek == null
      ? 'Building usual · $present28/$kProgressLoadMinDays'
      : null;
  final strain = HsStrainWeek(
    values: vals,
    labels: labels,
    usualDay: usualWeek == null ? null : usualWeek / 7,
    weekText: weekText,
    chipText: chip,
    usualText: usualText,
    building: building,
    todayText: todayText,
    semantic: [
      '7-day strain',
      ?todayText,
      week == null
          ? (strainFailed ? "couldn't be read" : 'not enough days yet')
          : weekText,
      ?chip,
      if (usualText.isNotEmpty) usualText.toLowerCase(),
      ?building?.toLowerCase(),
    ].join(', '),
  );
  return HsUsualView(tiles: tiles, week: strain);
}

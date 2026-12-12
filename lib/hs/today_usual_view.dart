// What Today's usual grid says, as data (pure Dart, no widgets): four tiles
// that each put today's reading on your own usual, and the 7 days of strain
// on your usual line. Every figure comes from the stored series Progress
// already reads; a missing reading is a dash and a missing usual is "building",
// never a made-up band.
library;

import 'package:supreme_visuals/supreme_visuals.dart' show DeltaTone, signed;

import '../ui2/trend.dart' show Side, UsualRange;
import 'progress_inputs.dart';
import 'progress_score.dart' show kProgressLoadMinDays;

enum HsUsualKey { recovery, sleep, hrv, rhr }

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
  });

  /// Seven days, oldest first, today last; a day with no reading is 0 (a
  /// ghost rail), not a quiet day.
  final List<double> values;
  final List<String> labels;

  /// Your usual day's strain (usual week / 7), or null while building.
  final double? usualDay;

  /// The week's strain so far, "64.2", or '—'.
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

  /// Nothing recorded in any of the five series: the grid stays away.
  bool get isEmpty =>
      tiles.every((t) => t.value == null && t.lo == null) &&
      week.values.every((v) => v == 0);
}

String _hm(double min) {
  final m = min.round();
  return '${m ~/ 60}h ${(m % 60).toString().padLeft(2, '0')}m';
}

String _int(double v) => v.round().toString();

HsUsualView hsUsualViewOf(HsProgressSeries s, DateTime today) {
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
  }) {
    final own = hsOwnUsual(series);
    final band = stored ?? own.band;
    final centre = stored?.usual ?? own.median;
    final v = last(series);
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
    if (band == null) {
      building = 'Building usual · ${own.have}/$kUsualBandMinDays';
    }
    String? deltaText;
    var tone = DeltaTone.neutral;
    if (v != null && band != null && centre != null) {
      final d = v - centre;
      deltaText = signed(deltaFmt(d.abs()), d.roundToDouble() == 0 ? 0 : d);
      tone = switch (band.side(v)) {
        Side.inside => DeltaTone.neutral,
        Side.above => lowerIsBetter ? DeltaTone.worse : DeltaTone.better,
        Side.below => lowerIsBetter ? DeltaTone.better : DeltaTone.worse,
      };
    }
    final fb = bandFmt ?? fmt;
    final usualText = band == null
        ? ''
        : 'Usual ${fb(band.lo)}–${fb(band.hi)}${(bandUnit ?? unit).isEmpty ? '' : ' ${bandUnit ?? unit}'}';
    final valueText = v == null ? '—' : fmt(v);
    final semantic = [
      name.isEmpty ? kicker.toLowerCase() : name,
      v == null
          ? 'no reading today'
          : '$valueText${unit.isEmpty ? '' : ' $unit'}',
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
    ),
    tile(
      HsUsualKey.hrv,
      'OVERNIGHT HRV',
      s.hrv,
      unit: 'ms',
      fmt: _int,
      deltaFmt: _int,
      stored: s.hrvBand,
      floor: 0,
      bandFmt: _int,
      name: 'overnight HRV',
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
    ),
  ];

  // Strain: the last 7 days as columns, on your usual day.
  final n = s.strain.length;
  final vals = <double>[
    for (var i = 6; i >= 0; i--)
      n - 1 - i >= 0 &&
              s.strain[n - 1 - i] != null &&
              s.strain[n - 1 - i]!.isFinite
          ? s.strain[n - 1 - i]!
          : 0,
  ];
  const initials = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
  final labels = [
    for (var i = 6; i >= 0; i--)
      initials[today.subtract(Duration(days: i)).weekday - 1],
  ];
  final week = hsWeeklyStrain(s.strain, 0);
  final usualWeek = hsUsualWeeklyStrain(s.strain, 0);
  final present28 = hsWindow(s.strain, 0, 28).length;
  final pct = week != null && usualWeek != null && usualWeek > 0
      ? (week / usualWeek * 100).round()
      : null;
  final weekText = week == null ? '—' : week.toStringAsFixed(1);
  final chip = pct == null ? null : '$pct% of usual';
  final usualText = usualWeek == null
      ? ''
      : 'Usual ${usualWeek.toStringAsFixed(1)}';
  final building = usualWeek == null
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
    semantic: [
      '7-day strain',
      week == null ? 'not enough days yet' : weekText,
      ?chip,
      if (usualText.isNotEmpty) usualText.toLowerCase(),
      ?building?.toLowerCase(),
    ].join(', '),
  );
  return HsUsualView(tiles: tiles, week: strain);
}

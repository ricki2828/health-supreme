// Signal coverage and midpoint consistency for the last seven nights. Reads
// what Edge scored (or the heart-rate-only night when it scored none); nothing
// here is sent anywhere or logged.
library;

import 'package:flutter/foundation.dart';

import 'collector.dart';
import 'overnight_nights.dart';

const int kHsSleepNights = 7;

/// Fewer midpoints than this and no spread is shown.
const int kHsMinSpreadNights = 4;

/// Below this a night is flagged and left out of the consistency strip.
const double kHsLowCoverage = 60;

class HsNight {
  const HsNight(this.day, {this.coveragePct, this.midMin, this.thin = false});
  final String day;

  /// A heart-rate-only night too short or patchy to be sent as measured.
  final bool thin;

  bool get low =>
      thin || (coveragePct != null && coveragePct! < kHsLowCoverage);

  /// Null when there is no night, or today's has not settled.
  final double? coveragePct;

  /// Minutes after local midnight.
  final int? midMin;
}

/// The shortest stretch of the clock holding every midpoint, so 23:50 and 00:20
/// are 30 minutes apart.
({int spreadMin, int startMin}) hsClockSpread(List<int> mids) {
  final s = [...mids]..sort();
  var gap = s.first + 1440 - s.last, start = s.first;
  for (var i = 1; i < s.length; i++) {
    if (s[i] - s[i - 1] > gap) {
      gap = s[i] - s[i - 1];
      start = s[i];
    }
  }
  return (spreadMin: 1440 - gap, startMin: start);
}

class HsSleepModel extends ChangeNotifier {
  HsSleepModel({required this.days, required this.hrNight, required this.now});

  /// Set by startHsOverlay; null (and nothing drawn) in upstream's tests.
  static final ValueNotifier<HsSleepModel?> instance = ValueNotifier(null);

  final HsDaySource days;
  final Future<HrOnlyNight?> Function(String day) hrNight;
  final DateTime Function() now;

  /// Oldest first; empty until the first load.
  List<HsNight> nights = const [];

  /// Decoding a day is costly: kept until Edge scores it again.
  final Map<String, (String, HsNight?)> _edge = {};
  Future<void>? _running;
  Future<void>? _next;
  int _epoch = 0;

  /// A burst of calls costs one more pass, not one each.
  Future<void> load() => _next ??= _running = (_running ?? Future<void>.value())
      .then((_) {
        _next = null;
        return _load();
      })
      .catchError((_) {});

  /// "Delete everything": drop what was read.
  void clear() {
    _epoch++;
    _edge.clear();
    nights = const [];
    notifyListeners();
  }

  Future<void> _load() async {
    final epoch = _epoch;
    final at = now(), today = hsDay(at);
    final meta = {
      for (final r in await days.recent(kHsSleepNights + 1))
        '${r['day_id']}': r,
    };
    final out = <HsNight>[];
    for (var back = kHsSleepNights - 1; back >= 0; back--) {
      final id = hsDay(at, back);
      HsNight? night;
      if (meta[id] case final m?) {
        // Today's can settle without being rescored, so it is never kept.
        final stamp = '${m['computed_at']}';
        final held = _edge[id];
        if (id != today && held != null && held.$1 == stamp) {
          night = held.$2;
        } else {
          final row = await days.day(id);
          if (row != null && hsEdgeHasNight(row)) {
            final x = hsMeasuredFromDay(row, today: today, now: at);
            night = HsNight(
              id,
              coveragePct: x?.coveragePct,
              midMin: x?.sleepMidMin,
            );
          }
          if (id != today) _edge[id] = (stamp, night);
        }
      }
      // Today's heart-rate-only night waits until noon, as the upload does.
      out.add(
        night ??
            (id == today && at.hour < 12
                ? HsNight(id)
                : await _fromHeartRate(id)),
      );
    }
    if (epoch != _epoch) return;
    nights = out;
    notifyListeners();
  }

  /// Thin nights included, so they show as low and do not just vanish.
  Future<HsNight> _fromHeartRate(String day) async {
    HrOnlyNight? n;
    try {
      n = await hrNight(day);
    } catch (_) {}
    if (n == null) return HsNight(day);
    final mid = DateTime.fromMillisecondsSinceEpoch(
      (n.onsetSec + n.offsetSec) ~/ 2 * 1000,
    );
    return HsNight(
      day,
      coveragePct: n.coveragePct,
      midMin: mid.hour * 60 + mid.minute,
      thin: !n.sendable,
    );
  }

  /// Midpoints good enough to compare, by day.
  Map<String, int> get mids => {
    for (final n in nights)
      if (n.midMin != null && n.coveragePct != null && !n.low) n.day: n.midMin!,
  };
}

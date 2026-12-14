// Approximate nights from heart rate alone (standard Heart Rate service).
//
// Edge's own scorer needs wrist motion, so a night with none never scores
// there. This is a weaker, separate reading: no sleep stages, kept in files
// Edge's derivation never reads, and only for days Edge scored no night.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:openstrap_analytics/onehz.dart' as ana;

import '../data/day_label.dart';
import 'overnight_policy.dart';

const String kHrOnlyLabel = 'approximate (heart rate only)';

/// One Heart Rate Measurement notification, stamped on arrival.
class HrSample {
  final int sec;
  final int hr;
  final List<int> rrMs;
  const HrSample(this.sec, this.hr, [this.rrMs = const []]);
}

class HrOnlyNight {
  final int onsetSec;
  final int offsetSec;

  /// Lowest five-minute average heart rate.
  final int rhr;

  /// Median five-minute RMSSD, for display only: not yet checked against a
  /// motion-scored night, so it is not to be uploaded.
  final double? hrvMs;
  /// Share with a heart rate of the span from onset to offset; an end that is a
  /// dropout is stretched to the capture window, so it cannot flatter.
  final double coveragePct;

  /// Seconds with a heart rate between onset and offset.
  final int hrSec;

  const HrOnlyNight({
    required this.onsetSec,
    required this.offsetSec,
    required this.rhr,
    required this.hrvMs,
    required this.coveragePct,
    required this.hrSec,
  });

  Map<String, Object?> _toJson() => {
    'on': onsetSec,
    'off': offsetSec,
    'rhr': rhr,
    'hrv': hrvMs,
    'cov': coveragePct,
    'hr_sec': hrSec,
  };

  static HrOnlyNight? _fromJson(Map<Object?, Object?>? j) => j == null
      ? null
      : HrOnlyNight(
          onsetSec: j['on'] as int,
          offsetSec: j['off'] as int,
          rhr: j['rhr'] as int,
          hrvMs: (j['hrv'] as num?)?.toDouble(),
          coveragePct: (j['cov'] as num).toDouble(),
          hrSec: j['hr_sec'] as int,
        );

  /// A thinner or shorter night is shown, but not sent as measured.
  bool get sendable => coveragePct >= 60 && hrSec >= 4.5 * 3600;
}

const int _blockSec = 300;

/// A dropout this long does not end the night when heart rate on both sides
/// still reads as sleep. Its seconds count as missing.
const int _bridgeDropoutSec = 3 * 3600;

/// The night in the capture window [fromSec, toSec) of [samples], or null when
/// there is no convincing heart-rate dip. [wakingHr] anchors the dip; without
/// it the highest tenth of the window's samples does.
HrOnlyNight? hrOnlyNightFrom(
  List<HrSample> samples, {
  required int fromSec,
  required int toSec,
  List<double>? wakingHr,
}) {
  final bySec = <int, HrSample>{
    for (final s in samples)
      if (s.hr > 0 && s.sec >= fromSec && s.sec < toSec) s.sec: s,
  };
  if (bySec.isEmpty) return null;
  final secs = bySec.keys.toList()..sort();
  final hr = [for (final t in secs) bySec[t]!.hr.toDouble()];
  var baseline = wakingHr;
  if (baseline == null) {
    final sorted = [...hr]..sort();
    baseline = sorted.sublist((sorted.length * 9) ~/ 10);
  }
  final window = ana.hrLedSleepWindow(
    hr,
    secs,
    hrBaseline: baseline,
    maxSampleGapSec: _bridgeDropoutSec,
  );
  if (window == null) return null;
  final from = window.onsetSec, to = window.offsetSec;

  final blocks = <int, List<HrSample>>{};
  for (final t in secs) {
    if (t < from || t >= to) continue;
    (blocks[(t - from) ~/ _blockSec] ??= []).add(bySec[t]!);
  }
  double? lowest;
  final rmssds = <double>[];
  for (final block in blocks.values) {
    if (block.length >= _blockSec ~/ 2) {
      final mean = block.fold<int>(0, (a, s) => a + s.hr) / block.length;
      lowest = lowest == null ? mean : math.min(lowest, mean);
    }
    final r = _rmssd([for (final s in block) ...s.rrMs]);
    if (r != null) rmssds.add(r);
  }
  if (lowest == null) return null;
  rmssds.sort();
  return HrOnlyNight(
    onsetSec: from,
    offsetSec: to,
    rhr: lowest.round(),
    hrvMs: rmssds.isEmpty ? null : rmssds[rmssds.length ~/ 2],
    // An end with no data beside it was cut by a dropout, not by waking.
    coveragePct: hrCoveragePct(
      secs,
      _anyData(secs, from - _edgeSec, from) ? from : fromSec,
      _anyData(secs, to, to + _edgeSec) ? to : toSec,
    ),
    hrSec: secs.where((t) => t >= from && t < to).length,
  );
}

const int _edgeSec = 600;

/// Whether at least a minute of [fromSec, toSec) has data.
bool _anyData(List<int> secs, int fromSec, int toSec) =>
    secs.where((t) => t >= fromSec && t < toSec).length >= 60;

/// RMSSD over successive beats, skipping impossible intervals and jumps of
/// more than a fifth (missed or doubled beats). Null under 60 usable pairs.
double? _rmssd(List<int> rr) {
  var sum = 0.0;
  var n = 0;
  for (var i = 1; i < rr.length; i++) {
    final a = rr[i - 1], b = rr[i];
    if (a < 300 || a > 2000 || b < 300 || b > 2000) continue;
    if ((b - a).abs() > a / 5) continue;
    sum += (b - a) * (b - a);
    n++;
  }
  return n < 60 ? null : math.sqrt(sum / n);
}

/// Overnight samples on disk, one file per wake date.
class OvernightStore {
  OvernightStore(this.dir);
  final Directory dir;

  /// The wake date of a sample: evenings belong to the next morning.
  static String dayOf(int sec) {
    final t = DateTime.fromMillisecondsSinceEpoch(sec * 1000);
    return dayLabelOf(
      t.hour >= 18 ? DateTime(t.year, t.month, t.day + 1, 12) : t,
    );
  }

  File _file(String day) => File('${dir.path}/hr-$day.jsonl');

  Future<void> add(List<HrSample> samples) async {
    final byDay = <String, StringBuffer>{};
    for (final s in samples) {
      (byDay[dayOf(s.sec)] ??= StringBuffer()).writeln(
        jsonEncode([s.sec, s.hr, ...s.rrMs]),
      );
    }
    if (byDay.isEmpty) return;
    await dir.create(recursive: true);
    for (final e in byDay.entries) {
      // The leading newline closes any line a killed process left half written.
      await _file(e.key).writeAsString(
        '\n${e.value}',
        mode: FileMode.append,
        flush: true,
      );
    }
  }

  Future<List<HrSample>> read(String day) async {
    final f = _file(day);
    if (!await f.exists()) return const [];
    final out = <HrSample>[];
    for (final line in await f.readAsLines()) {
      if (line.isEmpty) continue;
      try {
        final v = (jsonDecode(line) as List).cast<int>();
        out.add(HrSample(v[0], v[1], v.sublist(2)));
      } catch (_) {
        // A half-written line costs one second, not the night.
      }
    }
    return out;
  }

  /// The day's night. Scoring a full night is slow and the uploader asks for
  /// every day it may send, so the answer is kept beside the samples until the
  /// file grows.
  Future<HrOnlyNight?> night(String day, OvernightWindow window) async {
    final f = _file(day);
    if (!await f.exists()) return null;
    final (fromSec, toSec) = overnightSpan(day, window);
    final length = '${await f.length()}|$fromSec|$toSec';
    final cache = File('${dir.path}/night-$day.json');
    try {
      final j = jsonDecode(await cache.readAsString()) as Map;
      if (j['length'] == length) {
        return HrOnlyNight._fromJson(j['night'] as Map?);
      }
    } catch (_) {
      // No cache yet, or a damaged one.
    }
    final samples = await read(day);
    final night = await Isolate.run(
      () => hrOnlyNightFrom(samples, fromSec: fromSec, toSec: toSec),
    );
    await cache.writeAsString(
      jsonEncode({'length': length, 'night': night?._toJson()}),
    );
    return night;
  }
}

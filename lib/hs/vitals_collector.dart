// Collects daily vitals for `POST /v1/overlay/vitals`:
// - recovery and strain (with today's strain target only) from days this app
//   measured itself, up to 183 days back;
// - weight_kg and body_fat_pct from Health Connect (last 30 days by default, or
//   up to 183 days when READ_HEALTH_DATA_HISTORY is allowed, only when read
//   permission is already granted) and paired scales (`weighings()`),
//   filtered for own-source echoes and household members.
//
// Nothing here logs or prints a health value.
library;

import 'dart:convert';
import 'dart:io' show Platform;

import 'package:health/health.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../compute/derivation_engine.dart' show overnightSettled;
import '../compute/inputs/measurement_inputs.dart'
    show nearWeight, weighingChain;
import '../data/day_label.dart' show dayLabelOf;
import '../data/db.dart' show LocalDb;
import '../health/health_rhr_seed.dart' show isOwnHealthSample;
import 'collector.dart';
import 'vitals_upload.dart';

/// Health store types read for desk vitals.
const List<HealthDataType> kHsVitalsHealthTypes = [
  HealthDataType.WEIGHT,
  HealthDataType.BODY_FAT_PERCENTAGE,
];

/// Default Health Connect third-party read window (Android caps reads at 30
/// days unless `READ_HEALTH_DATA_HISTORY` is allowed).
const int kHsVitalsHealthDays = 30;

/// Whether Android Health Connect's >30-day history read is supported and
/// allowed on this phone. Always [unavailable] on iOS and unsupported phones.
enum HsHealthHistoryStatus {
  unavailable,
  notAllowed,
  allowed,
}

/// How close in time a weight reading from the same source counts as belonging
/// to the same weighing as a body-fat reading.
const int _kBodyFatPairWindowMs = 5 * 60 * 1000;

/// Today's strain target bounds from the cross-day rollup, or null.
typedef HsStrainTarget = ({double low, double high, DateTime? computedAt});
typedef HsStrainTargetSource = Future<HsStrainTarget?> Function(String day);

/// Today's own pinned readiness headline, or null.
typedef HsRecoveryPinSource = Future<int?> Function(String day);

/// User's current profile weight in kg, or null when unknown.
typedef HsProfileWeightSource = Future<double?> Function();

/// Paired-scale weighings `(kg, atMs)` over history.
typedef HsScaleWeighingsSource =
    Future<List<({double kg, int atMs})>> Function();

/// Batch scalar reader (`LocalDb.recentDayScalars` shape) for past days.
typedef HsDayScalarsSource = Future<List<Map<String, dynamic>>> Function(
  int limit,
  List<String> keys,
);

/// Non-prompting reader of weight and body fat from the platform health store.
abstract interface class HsHealthBodySource {
  bool get isApple;

  /// Returns up to `windowDays` of weight/body-fat points when permission is
  /// already granted (30 days by default, or 183 on Android when Health Connect
  /// history access is allowed), plus this app's package/bundle id so own
  /// writes can be excluded. Missing permission, locked store, or any error
  /// returns empty.
  Future<({List<HealthDataPoint> points, String ownApp, int windowDays})> read(
    DateTime now,
  );
}

/// What the phone's health store answered about weight, and since when.
typedef HsPhoneWeights = ({
  List<({double kg, int atMs})> weights,
  DateTime from,
});

/// How far back weights are asked for where the store allows it: ten years.
const int _kWeightHistoryDays = 3650;

/// Platform implementation over `health` + `PackageInfo`.
class HsPlatformHealthBodySource implements HsHealthBodySource {
  HsPlatformHealthBodySource({
    Health? health,
    bool? isApple,
    Future<String> Function()? packageName,
  }) : _health = health ?? Health(),
       _isApple = isApple ?? (Platform.isIOS || Platform.isMacOS),
       _packageName = packageName ?? _defaultPackageName;

  final Health _health;
  final bool _isApple;
  final Future<String> Function() _packageName;

  @override
  bool get isApple => _isApple;

  static Future<String> _defaultPackageName() async =>
      (await PackageInfo.fromPlatform()).packageName;

  /// Asks for READ access to weight and body fat. Called only when the user
  /// switches "Send to my desk deck" on. Returns true when at least one of the
  /// two types is granted. Never throws.
  Future<bool> requestPermission() async {
    try {
      await _health.configure();
      const perms = [HealthDataAccess.READ, HealthDataAccess.READ];
      final already = await _health.hasPermissions(
        kHsVitalsHealthTypes,
        permissions: perms,
      );
      if (already == true) return true;
      final granted = await _health.requestAuthorization(
        kHsVitalsHealthTypes,
        permissions: perms,
      );
      if (granted) return true;
      for (final t in kHsVitalsHealthTypes) {
        if (await _hasRead(t)) return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Non-prompting check of whether READ access is granted for at least one of
  /// weight or body fat. Never throws.
  Future<bool> hasBodyPermission() async {
    try {
      await _health.configure();
      for (final t in kHsVitalsHealthTypes) {
        if (await _hasRead(t)) return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Non-prompting check of Android Health Connect's `READ_HEALTH_DATA_HISTORY`
  /// support and grant state. Always [HsHealthHistoryStatus.unavailable] on iOS
  /// or when the check fails. Never throws.
  Future<HsHealthHistoryStatus> historyStatus() async {
    if (_isApple) return HsHealthHistoryStatus.unavailable;
    try {
      await _health.configure();
      if (!await _health.isHealthConnectAvailable()) {
        return HsHealthHistoryStatus.unavailable;
      }
      if (!await _health.isHealthDataHistoryAvailable()) {
        return HsHealthHistoryStatus.unavailable;
      }
      return await _health.isHealthDataHistoryAuthorized()
          ? HsHealthHistoryStatus.allowed
          : HsHealthHistoryStatus.notAllowed;
    } catch (_) {
      return HsHealthHistoryStatus.unavailable;
    }
  }

  /// Asks Android Health Connect for `READ_HEALTH_DATA_HISTORY` when supported
  /// and not already granted. No-op (returns false) on iOS and unsupported
  /// phones. Never throws.
  Future<bool> requestHistoryPermission() async {
    if (_isApple) return false;
    try {
      await _health.configure();
      if (!await _health.isHealthConnectAvailable()) return false;
      if (!await _health.isHealthDataHistoryAvailable()) return false;
      if (await _health.isHealthDataHistoryAuthorized()) return true;
      return await _health.requestHealthDataHistoryAuthorization();
    } catch (_) {
      return false;
    }
  }

  Future<bool> _hasRead(HealthDataType type) async {
    try {
      final ok = await _health.hasPermissions(
        [type],
        permissions: const [HealthDataAccess.READ],
      );
      return ok == true || (_isApple && ok == null);
    } catch (_) {
      return false;
    }
  }

  Future<bool> _hasHistoryRead() async {
    if (_isApple) return false;
    try {
      if (!await _health.isHealthConnectAvailable()) return false;
      if (!await _health.isHealthDataHistoryAvailable()) return false;
      return await _health.isHealthDataHistoryAuthorized();
    } catch (_) {
      return false;
    }
  }

  /// Every weight the phone's store will hand over, for the weigh-in card, and
  /// [HsPhoneWeights.from]: how far back it was asked. Null when it gave no
  /// answer: not allowed, locked, an error, or nothing at all, which
  /// the plugin cannot tell from an error.
  /// This app's own writes are left out. Never prompts, never throws.
  Future<HsPhoneWeights?> readWeights(DateTime now) async {
    try {
      await _health.configure();
      if (!await _hasRead(HealthDataType.WEIGHT)) return null;
      final ownApp = await _packageName();
      if (ownApp.isEmpty) return null;
      final from = now.subtract(
        Duration(
          days: _isApple || await _hasHistoryRead()
              ? _kWeightHistoryDays
              : kHsVitalsHealthDays,
        ),
      );
      final points = await _health.getHealthDataFromTypes(
        types: const [HealthDataType.WEIGHT],
        startTime: from,
        endTime: now,
      );
      // Not a word about why: the plugin turns a failed read into an empty
      // list on Android, and iOS does the same with a refused one.
      if (points.isEmpty) return null;
      return (
        from: from,
        weights: [
          for (final p in points)
            if (p.type == HealthDataType.WEIGHT &&
                !isOwnHealthSample(p.sourceId, p.sourceName, ownApp))
              if (p.value case final NumericHealthValue v)
                (
                  kg: v.numericValue.toDouble(),
                  atMs: p.dateTo.millisecondsSinceEpoch,
                ),
        ],
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Future<({List<HealthDataPoint> points, String ownApp, int windowDays})> read(
    DateTime now,
  ) async {
    const empty = (
      points: <HealthDataPoint>[],
      ownApp: '',
      windowDays: kHsVitalsHealthDays,
    );
    try {
      await _health.configure();
      final types = <HealthDataType>[];
      for (final t in kHsVitalsHealthTypes) {
        if (await _hasRead(t)) types.add(t);
      }
      if (types.isEmpty) return empty;
      final ownApp = await _packageName();
      // Without our own package/bundle id we cannot filter out our own
      // exported weighings, so read nothing from the health store.
      if (ownApp.isEmpty) return empty;
      final windowDays = !_isApple && await _hasHistoryRead()
          ? kHsVitalsMaxDays
          : kHsVitalsHealthDays;
      final points = await _health.getHealthDataFromTypes(
        types: types,
        startTime: now.subtract(Duration(days: windowDays)),
        endTime: now,
      );
      return (points: points, ownApp: ownApp, windowDays: windowDays);
    } catch (_) {
      return empty;
    }
  }
}

Map<String, dynamic>? _decodePayloadMap(Object? payloadJson) {
  if (payloadJson is! String || payloadJson.isEmpty) return null;
  try {
    final decoded = jsonDecode(payloadJson);
    return decoded is Map ? decoded.cast<String, dynamic>() : null;
  } catch (_) {
    return null;
  }
}

List<HsVital> _vitalsFromPastScalars({
  required String day,
  required int computedAtMs,
  required Object? rowReadiness,
  required Map<String, dynamic>? scalars,
}) {
  num? n(Object? v) => v is num && v.isFinite ? v : null;
  final computedAt = DateTime.fromMillisecondsSinceEpoch(
    computedAtMs,
    isUtc: true,
  );
  final out = <HsVital>[];
  final rec = (n(rowReadiness) ?? n(scalars?['readiness']))?.toDouble();
  if (rec != null && rec >= 0 && rec <= 100) {
    out.add(
      HsVital(day: day, metric: 'recovery', value: rec, computedAt: computedAt),
    );
  }
  final strain = n(scalars?['strain'])?.toDouble();
  if (strain != null && strain >= 0 && strain <= 21) {
    out.add(
      HsVital(
        day: day,
        metric: 'strain',
        value: strain,
        computedAt: computedAt,
      ),
    );
  }
  return out;
}

/// Extract recovery and strain for one stored `day_result` row.
///
/// Imported, skipped and partial days return empty. Today's recovery is held
/// until the night settles by the exact `overnightSettled` rule `collector.dart`
/// uses. Strain target (`low`, `high`) is attached ONLY for [today]; older days
/// always go without a target. Never invents null tombstones.
List<HsVital> hsVitalsFromDay(
  Map<String, dynamic> row, {
  required String today,
  required DateTime now,
  int? todayRecoveryPin,
  HsStrainTarget? todayStrainTarget,
}) {
  final day = row['day_id'];
  final computedAtMs = row['computed_at'];
  if (day is! String || computedAtMs is! num) return const [];
  if (row['skipped'] == 1 || row['partial'] == 1 || row['imported'] == 1) {
    return const [];
  }
  // Plain jsonDecode: no intra-day curves are read here, so avoid expanding
  // compact SeriesCodec curves on the UI isolate.
  final payload = _decodePayloadMap(row['payload_json']);
  if (payload == null || payload['imported'] == true) return const [];

  Map<Object?, Object?>? map(Object? v) => v is Map ? v : null;
  num? n(Object? v) => v is num && v.isFinite ? v : null;

  final computedAt = DateTime.fromMillisecondsSinceEpoch(
    computedAtMs.toInt(),
    isUtc: true,
  );
  final scalars = map(payload['scalars']);
  final out = <HsVital>[];

  final sleep = map(payload['sleep']);
  final window = map(map(sleep?['window'])?['value']);
  final offset = n(window?['offset_ms']);
  final edge = n(payload['data_edge_sec']);
  final settled =
      day != today ||
      (offset != null &&
          edge != null &&
          overnightSettled(
            sleepOffsetSec: offset ~/ 1000,
            dataEdgeSec: edge.toInt(),
            nowSec: now.millisecondsSinceEpoch ~/ 1000,
          ));

  if (settled) {
    final rec = day == today && todayRecoveryPin != null
        ? todayRecoveryPin.toDouble()
        : (n(row['readiness']) ?? n(scalars?['readiness']))?.toDouble();
    if (rec != null && rec >= 0 && rec <= 100) {
      out.add(
        HsVital(
          day: day,
          metric: 'recovery',
          value: rec,
          computedAt: computedAt,
        ),
      );
    }
  }

  final strain = n(scalars?['strain'])?.toDouble();
  if (strain != null && strain >= 0 && strain <= 21) {
    double? lo, hi;
    var strainAt = computedAt;
    if (day == today && todayStrainTarget != null) {
      final tLo = todayStrainTarget.low;
      final tHi = todayStrainTarget.high;
      if (tLo.isFinite && tHi.isFinite && tLo >= 0 && tHi <= 21 && tLo <= tHi) {
        lo = tLo;
        hi = tHi;
        final tAt = todayStrainTarget.computedAt;
        if (tAt != null && tAt.isAfter(strainAt)) strainAt = tAt;
      }
    }
    out.add(
      HsVital(
        day: day,
        metric: 'strain',
        value: strain,
        low: lo,
        high: hi,
        computedAt: strainAt,
      ),
    );
  }

  return out;
}

/// Extract daily `weight_kg` and `body_fat_pct` from Health Connect points
/// (last [healthDays] days: 30 by default, up to 183 when history is allowed)
/// and paired-scale weighings (up to 183 days back), newest reading per local
/// day.
///
/// - Leaves out readings this app wrote itself (`isOwnHealthSample`).
/// - Filters weights through the existing household rule (`nearWeight` against
///   [profileWeightKg] when known, then `weighingChain`).
/// - Body fat is kept only from a reading whose own same-source weight passed
///   or that has no weight beside it.
/// - Scales body fat units per platform as `health_profile_import.dart` does
///   (HealthKit sends a 0-1 fraction; Health Connect sends 0-100 percentage).
List<HsVital> hsVitalsFromBody({
  required List<HealthDataPoint> healthPoints,
  required String ownApp,
  required bool isApple,
  required DateTime now,
  List<({double kg, int atMs})> scaleWeighings = const [],
  double? profileWeightKg,
  int healthDays = kHsVitalsHealthDays,
}) {
  final today = hsDay(now);
  final oldest = hsDay(now, kHsVitalsMaxDays);
  final nowMs = now.millisecondsSinceEpoch;
  final hcDays = healthDays.clamp(0, kHsVitalsMaxDays);
  final hcStartMs = now
      .subtract(Duration(days: hcDays))
      .millisecondsSinceEpoch;
  final near =
      profileWeightKg != null && profileWeightKg.isFinite && profileWeightKg > 0
      ? profileWeightKg
      : null;

  final hcRawWeights =
      <({double kg, int atMs, String sourceId, String sourceName})>[];
  final hcBodyFats =
      <({double pct, int atMs, String sourceId, String sourceName})>[];

  if (ownApp.isNotEmpty) {
    for (final p in healthPoints) {
      if (isOwnHealthSample(p.sourceId, p.sourceName, ownApp)) continue;
      final v = p.value;
      if (v is! NumericHealthValue) continue;
      final atMs = p.dateTo.millisecondsSinceEpoch;
      if (atMs > nowMs || atMs < hcStartMs) continue;
      if (p.type == HealthDataType.WEIGHT) {
        hcRawWeights.add((
          kg: v.numericValue.toDouble(),
          atMs: atMs,
          sourceId: p.sourceId,
          sourceName: p.sourceName,
        ));
      } else if (p.type == HealthDataType.BODY_FAT_PERCENTAGE) {
        final raw = v.numericValue.toDouble();
        if (!raw.isFinite) continue;
        // Fixed per platform (matching health_profile_import.dart):
        // HealthKit reports a fraction (0-1); Health Connect reports 0-100%.
        final pct = ((isApple ? raw * 100 : raw) * 10).round() / 10;
        if (pct < 2 || pct > 70) continue;
        hcBodyFats.add((
          pct: pct,
          atMs: atMs,
          sourceId: p.sourceId,
          sourceName: p.sourceName,
        ));
      }
    }
  }

  final candidates = <({double kg, int atMs})>[
    for (final w in scaleWeighings)
      if (w.kg.isFinite &&
          w.kg >= 20 &&
          w.kg <= 400 &&
          w.atMs <= nowMs &&
          nearWeight(w.kg, near))
        w,
    for (final w in hcRawWeights)
      if (w.kg.isFinite && w.kg >= 20 && w.kg <= 400 && nearWeight(w.kg, near))
        (kg: w.kg, atMs: w.atMs),
  ];
  final passedWeights = weighingChain(candidates).toSet();

  final hcWeightsChecked = [
    for (final w in hcRawWeights)
      (
        atMs: w.atMs,
        sourceId: w.sourceId,
        sourceName: w.sourceName,
        passed:
            w.kg.isFinite &&
            w.kg >= 20 &&
            w.kg <= 400 &&
            passedWeights.contains((kg: w.kg, atMs: w.atMs)),
      ),
  ];

  final passedBodyFats = <({double pct, int atMs})>[];
  for (final bf in hcBodyFats) {
    int? minDist;
    var allClosestPassed = true;
    for (final w in hcWeightsChecked) {
      if (w.sourceId != bf.sourceId || w.sourceName != bf.sourceName) continue;
      final dist = (w.atMs - bf.atMs).abs();
      if (dist > _kBodyFatPairWindowMs) continue;
      if (minDist == null || dist < minDist) {
        minDist = dist;
        allClosestPassed = w.passed;
      } else if (dist == minDist) {
        allClosestPassed = allClosestPassed && w.passed;
      }
    }
    if (minDist == null || allClosestPassed) {
      passedBodyFats.add((pct: bf.pct, atMs: bf.atMs));
    }
  }

  final weightByDay = <String, ({double kg, int atMs})>{};
  for (final w in passedWeights) {
    final day = dayLabelOf(DateTime.fromMillisecondsSinceEpoch(w.atMs));
    if (day.compareTo(oldest) < 0 || day.compareTo(today) > 0) continue;
    final cur = weightByDay[day];
    if (cur == null || w.atMs >= cur.atMs) weightByDay[day] = w;
  }

  final fatByDay = <String, ({double pct, int atMs})>{};
  for (final bf in passedBodyFats) {
    final day = dayLabelOf(DateTime.fromMillisecondsSinceEpoch(bf.atMs));
    if (day.compareTo(oldest) < 0 || day.compareTo(today) > 0) continue;
    final cur = fatByDay[day];
    if (cur == null || bf.atMs >= cur.atMs) fatByDay[day] = bf;
  }

  return [
    for (final e in weightByDay.entries)
      HsVital(
        day: e.key,
        metric: 'weight_kg',
        value: e.value.kg,
        computedAt: DateTime.fromMillisecondsSinceEpoch(
          e.value.atMs,
          isUtc: true,
        ),
      ),
    for (final e in fatByDay.entries)
      HsVital(
        day: e.key,
        metric: 'body_fat_pct',
        value: e.value.pct,
        computedAt: DateTime.fromMillisecondsSinceEpoch(
          e.value.atMs,
          isUtc: true,
        ),
      ),
  ];
}

/// Reads all four owned vitals on demand. Each source fails independently so a
/// locked health store or unreadable day never crashes or stops the rest.
class HsVitalsCollector {
  HsVitalsCollector({
    this.days,
    this.dayScalars,
    this.strainTarget,
    this.recoveryPin,
    this.profileWeightKg,
    this.scaleWeighings,
    this.healthBody,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final HsDaySource? days;
  final HsDayScalarsSource? dayScalars;
  final HsStrainTargetSource? strainTarget;
  final HsRecoveryPinSource? recoveryPin;
  final HsProfileWeightSource? profileWeightKg;
  final HsScaleWeighingsSource? scaleWeighings;
  final HsHealthBodySource? healthBody;
  final DateTime Function() _now;

  /// Cache of past days already decoded at their current `computed_at`, so
  /// repeated collects do not re-read past days' scalars or rows.
  final Map<String, ({int computedAt, List<HsVital> items})> _dayCache = {};

  Future<List<HsVital>> collect() async {
    final now = _now();
    final today = hsDay(now);
    final oldest = hsDay(now, kHsVitalsMaxDays);
    final out = <HsVital>[];

    await _collectDays(out, now: now, today: today, oldest: oldest);
    await _collectBody(out, now: now);
    return out;
  }

  /// Weight and body fat only: no day of the band is read.
  Future<List<HsVital>> collectBody() async {
    final out = <HsVital>[];
    await _collectBody(out, now: _now());
    return out;
  }

  Future<void> _collectDays(
    List<HsVital> out, {
    required DateTime now,
    required String today,
    required String oldest,
  }) async {
    final src = days;
    if (src == null) return;
    const queryLimit = kHsVitalsMaxDays + 16;

    Set<String>? own;
    if (src is HsSendableDays) {
      try {
        own = await LocalDb.ownDayIds(limit: queryLimit);
      } catch (_) {
        return;
      }
    }

    final List<Map<String, dynamic>> meta;
    try {
      meta = await src.recent(queryLimit);
    } catch (_) {
      return;
    }

    int? pin;
    HsStrainTarget? target;
    final hasToday = meta.any((r) => r['day_id'] == today);
    if (hasToday) {
      try {
        pin = await recoveryPin?.call(today);
      } catch (_) {}
      try {
        target = await strainTarget?.call(today);
      } catch (_) {}
    }

    _dayCache.removeWhere((d, _) => d.compareTo(oldest) < 0 || d == today);

    // On the real DB path (`HsSendableDays`) or when a batch scalar reader is
    // provided, read past days in one SQLite/off-isolate query so cold launch
    // never fetches or decodes up to 183 full day bundles on the UI isolate.
    final HsDayScalarsSource? scalarsReader =
        dayScalars ?? (own != null ? LocalDb.recentDayScalars : null);
    Map<String, Map<String, dynamic>>? pastScalars;
    if (scalarsReader != null) {
      final needPast = meta.any((r) {
        final id = r['day_id'];
        final at = r['computed_at'];
        if (id is! String || at is! num || id == today) return false;
        if (id.compareTo(oldest) < 0 || id.compareTo(today) > 0) return false;
        if (r['skipped'] == 1 || r['partial'] == 1 || r['imported'] == 1) {
          return false;
        }
        if (own != null && !own.contains(id)) return false;
        final cached = _dayCache[id];
        return cached == null || cached.computedAt != at.toInt();
      });
      if (needPast) {
        try {
          final rows = await scalarsReader(queryLimit, const [
            'readiness',
            'strain',
          ]);
          pastScalars = {
            for (final s in rows)
              if (s['day_id'] is String) s['day_id'] as String: s,
          };
        } catch (_) {
          // Leave pastScalars null so today can still be collected.
        }
      }
    }

    for (final r in meta) {
      final id = r['day_id'];
      final at = r['computed_at'];
      if (id is! String || at is! num) continue;
      if (id.compareTo(oldest) < 0 || id.compareTo(today) > 0) continue;
      if (r['skipped'] == 1 || r['partial'] == 1 || r['imported'] == 1) {
        continue;
      }
      if (own != null && !own.contains(id)) continue;

      final atInt = at.toInt();
      if (id != today) {
        final cached = _dayCache[id];
        if (cached != null && cached.computedAt == atInt) {
          out.addAll(cached.items);
          continue;
        }
        if (scalarsReader != null) {
          if (pastScalars == null) continue;
          final items = _vitalsFromPastScalars(
            day: id,
            computedAtMs: atInt,
            rowReadiness: r['readiness'],
            scalars: pastScalars[id],
          );
          _dayCache[id] = (computedAt: atInt, items: items);
          out.addAll(items);
          continue;
        }
      }

      try {
        final row = own != null
            ? await LocalDb.dayResult(id)
            : await src.day(id);
        if (row == null) continue;
        final items = hsVitalsFromDay(
          row,
          today: today,
          now: now,
          todayRecoveryPin: id == today ? pin : null,
          todayStrainTarget: id == today ? target : null,
        );
        if (id != today) {
          _dayCache[id] = (computedAt: atInt, items: items);
        }
        out.addAll(items);
      } catch (_) {
        // An unreadable day does not stop the rest.
      }
    }
  }

  Future<void> _collectBody(List<HsVital> out, {required DateTime now}) async {
    if (healthBody == null && scaleWeighings == null) return;

    double? profileKg;
    if (profileWeightKg != null) {
      try {
        profileKg = await profileWeightKg!();
      } catch (_) {
        // Fail closed: continuing with profileKg == null would make nearWeight
        // accept another household member's readings.
        return;
      }
    }

    var scale = const <({double kg, int atMs})>[];
    if (scaleWeighings != null) {
      try {
        scale = await scaleWeighings!();
      } catch (_) {}
    }

    var hcPoints = const <HealthDataPoint>[];
    var ownApp = '';
    var isApple = false;
    var healthDays = kHsVitalsHealthDays;
    final hb = healthBody;
    if (hb != null) {
      isApple = hb.isApple;
      try {
        final read = await hb.read(now);
        hcPoints = read.points;
        ownApp = read.ownApp;
        healthDays = read.windowDays;
      } catch (_) {}
    }

    if (scale.isEmpty && hcPoints.isEmpty) return;

    out.addAll(
      hsVitalsFromBody(
        healthPoints: hcPoints,
        ownApp: ownApp,
        isApple: isApple,
        now: now,
        scaleWeighings: scale,
        profileWeightKg: profileKg,
        healthDays: healthDays,
      ),
    );
  }
}

// Turns Edge's scored days into measured uploads (A2). Read-only over Edge's
// tables: no scoring code is touched. Values are health data: nothing is logged,
// and the ledger holds only dates and timestamps.
library;

import 'dart:convert';
import 'dart:io';

import '../compute/derivation_engine.dart' show overnightSettled;
import '../data/db.dart';
import '../data/series_codec.dart';
import 'upload_queue.dart';
import 'atomic_file.dart';

/// Days older than this are never sent, backfill included.
const int kHsMaxBackfillDays = 35;

abstract interface class HsDaySource {
  /// Newest first: `day_id`, `computed_at`, `skipped`, `partial`.
  Future<List<Map<String, dynamic>>> recent(int limit);

  /// The full `day_result` row.
  Future<Map<String, dynamic>?> day(String dayId);
}

class HsLocalDays implements HsDaySource {
  const HsLocalDays();

  @override
  Future<List<Map<String, dynamic>>> recent(int limit) =>
      LocalDb.recentDayResultsMeta(limit);

  @override
  Future<Map<String, dynamic>?> day(String dayId) => LocalDb.dayResult(dayId);
}

/// [HsLocalDays] for everything that is SENT. A day an import could have moved
/// is held like an imported one ([LocalDb.ownDayIds]); a new score has a new
/// `computed_at`, so it is read again. The phone's own screens and its sleep
/// model keep [HsLocalDays].
class HsSendableDays extends HsLocalDays {
  const HsSendableDays();

  @override
  Future<Map<String, dynamic>?> day(String dayId) async {
    final row = await super.day(dayId);
    if (row == null || row['imported'] == 1) return row;
    return (await LocalDb.ownDayIds(day: dayId)).contains(dayId)
        ? row
        : {...row, 'imported': 1};
  }

  /// How many of the last [kHsMaxBackfillDays] calendar days have figures that
  /// are not sent now. A skipped or half-scored day has none yet.
  static Future<int> heldCount([DateTime? now]) async {
    final own = await LocalDb.ownDayIds();
    final from = hsDay(now ?? DateTime.now(), kHsMaxBackfillDays - 1);
    return [
      for (final r in await LocalDb.recentDayResultsMeta(kHsMaxBackfillDays))
        if ('${r['day_id']}'.compareTo(from) >= 0 &&
            r['skipped'] != 1 &&
            r['partial'] != 1 &&
            !own.contains(r['day_id']))
          r,
    ].length;
  }
}

/// `yyyy-mm-dd`, [back] calendar days before [now].
String hsDay(DateTime now, [int back = 0]) {
  final d = DateTime(now.year, now.month, now.day - back);
  return '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';
}

/// An approximate night from outside Edge's scoring (night values and
/// `coveragePct`; `computedAt` stable per night), or null. Used only for a day
/// Edge scored no night: Edge always wins.
typedef HsApproxNight = Future<HsMeasured?> Function(String day);

DateTime _deviceLocal(int ms) => DateTime.fromMillisecondsSinceEpoch(ms);

/// One strap day as an upload, or null when there is nothing honest to send.
///
/// Edge's `day_id` is the date of the wake that opens the day, so the night
/// values belong to the night ENDING that morning. Today's night goes only once
/// Edge's own rule says it is settled at [now]: mid-sync the window ends at the
/// newest record. Steps go only for a day before [today] whose row was computed
/// after that day ended. Imported (another vendor's), skipped and half-derived rows
/// are never sent.
HsMeasured? hsMeasuredFromDay(
  Map<String, dynamic> row, {
  required String today,
  required DateTime now,
  DateTime Function(int ms) local = _deviceLocal,
}) {
  final day = row['day_id'];
  final computedAt = row['computed_at'];
  if (day is! String || computedAt is! num) return null;
  if (row['skipped'] == 1 || row['partial'] == 1 || row['imported'] == 1) return null;
  final payload = SeriesCodec.decodePayloadJson(row['payload_json']);
  if (payload == null || payload['imported'] == true) return null;

  // An absent metric's `value` is a string, so every level is type-checked.
  Map<Object?, Object?>? map(Object? v) => v is Map ? v : null;
  num? n(Object? v) => v is num && v.isFinite ? v : null;
  final sleep = map(payload['sleep']);
  final window = map(map(sleep?['window'])?['value']);
  final acct = map(map(sleep?['accounting'])?['value']);
  final scalars = map(payload['scalars']);

  final onset = n(window?['onset_ms']), offset = n(window?['offset_ms']);
  final inBed = n(acct?['in_bed_sec']), observed = n(acct?['observed_in_bed_sec']);
  final tst = n(acct?['tst_sec']);
  // Edge's observed share of the window. Unknown means no night at all: a
  // zero would claim we watched none of it.
  final edge = n(payload['data_edge_sec']);
  final held = day == today &&
      (offset == null ||
          edge == null ||
          !overnightSettled(
            sleepOffsetSec: offset ~/ 1000,
            dataEdgeSec: edge.toInt(),
            nowSec: now.millisecondsSinceEpoch ~/ 1000,
          ));
  final coverage = held || onset == null || offset == null || offset <= onset ||
          inBed == null || inBed <= 0 || observed == null
      ? null
      : 100.0 * observed / inBed;
  final night = coverage != null;
  final rhr = night ? n(row['rhr']) ?? n(scalars?['rhr']) : null;
  final hrv = night ? n(row['rmssd']) ?? n(scalars?['rmssd']) : null;
  final mid = night ? local(((onset! + offset!) / 2).round()) : null;
  final date = DateTime.tryParse(day);
  final dayOver = date != null &&
      day.compareTo(today) < 0 &&
      computedAt >= DateTime(date.year, date.month, date.day + 1).millisecondsSinceEpoch;
  // Steps an importer banked carry the band's own label, on every phone that
  // ever imported any, so a count resting on them cannot be told from one the
  // band made. The strap's chip counter, the phone and another wearable can.
  final stepSources = map(map(payload['steps'])?['by_source']);
  final steps = dayOver && stepSources?['strap'] == null
      ? n(scalars?['steps'])
      : null;
  if (!night && steps == null) return null;

  return HsMeasured(
    day: day,
    source: 'strap',
    computedAt: DateTime.fromMillisecondsSinceEpoch(computedAt.toInt(), isUtc: true),
    coveragePct: coverage,
    rhr: rhr?.round(),
    hrvMs: hrv?.toDouble(),
    sleepMin: night && tst != null ? (tst / 60).round() : null,
    sleepMidMin: mid == null ? null : mid.hour * 60 + mid.minute,
    steps: steps?.round(),
  );
}

/// Whether Edge found a night in this row, sent yet or not (still settling,
/// partial, imported): an approximate night must not stand in for it.
bool hsEdgeHasNight(Map<String, dynamic> row) {
  final sleep = SeriesCodec.decodePayloadJson(row['payload_json'])?['sleep'];
  final window = sleep is Map ? sleep['window'] : null;
  final value = window is Map ? window['value'] : null;
  return value is Map && value['onset_ms'] is num;
}

/// What has been sent, and from which day on. Without a backfill, only days
/// from the link day are ever sent.
class HsCollector {
  HsCollector({required this.days, required this.now, this.file, this.approx});

  final HsApproxNight? approx;

  final HsDaySource days;
  final DateTime Function() now;

  /// Null keeps the ledger in memory (tests).
  final File? file;

  String? _since;
  int _offer = 0;

  /// The server's gate is off: nothing is queued until it answers again.
  bool _off = false;

  /// Bumped by anything that changes what may be sent: a collect in flight
  /// stops instead of queueing under the old answer.
  int _epoch = 0;
  final Map<String, String> _sent = {};
  bool _loaded = false;
  /// Null until used: a future made in the constructor would belong to the
  /// caller's zone, and a widget test's never completes under `runAsync`.
  Future<void>? _running;

  /// Nights the one-time backfill would send; 0 when nothing is on offer.
  int get offer => _offer;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final f = file;
      if (f == null || !await f.exists()) return;
      final j = jsonDecode(await f.readAsString()) as Map;
      _since = j['since'] as String?;
      _offer = (j['offer'] as num?)?.toInt() ?? 0;
      _off = j['off'] == true;
      _sent.addAll(Map<String, String>.from(j['sent'] as Map));
    } catch (_) {
      // A damaged ledger starts again from today: never a silent backfill.
      _since = null;
      _offer = 0;
      _off = false;
      _sent.clear();
    }
  }

  /// The queue file was lost: what it held must go again.
  Future<void> forgetSent() async {
    await load();
    _sent.clear();
    await _persist();
  }

  final _writer = HsAtomicWriter();

  Future<void> _persist() => _writer.run(_persistNow);

  Future<void> _persistNow() async {
    final f = file;
    if (f == null) return;
    if (_since == null) {
      await hsDelete(f);
      return;
    }
    await hsReplace(f, jsonEncode({'since': _since, 'offer': _offer, 'off': _off, 'sent': _sent}));
  }

  String get _oldest => hsDay(now(), kHsMaxBackfillDays - 1);

  Future<List<Map<String, dynamic>>> _window(String from) async {
    final today = hsDay(now());
    return [
      for (final r in await days.recent(kHsMaxBackfillDays))
        if (r['day_id'] case final String d
            when d.compareTo(from) >= 0 && d.compareTo(today) <= 0)
          r,
    ];
  }

  /// A new link: from today on, and offer the earlier nights once.
  Future<void> begin() async {
    await load();
    _epoch++;
    _since = hsDay(now());
    _off = false;
    _sent.clear();
    var nights = 0;
    final rows = {for (final r in await _window(_oldest)) r['day_id'] as String};
    // Today goes either way, so it is not part of the offer.
    for (var back = 1; back < kHsMaxBackfillDays; back++) {
      final id = hsDay(now(), back);
      final row = rows.contains(id) ? await days.day(id) : null;
      final scored = row != null &&
          hsMeasuredFromDay(row, today: _since!, now: now())?.coveragePct != null;
      if (scored) nights++;
    }
    _offer = nights;
    await _persist();
  }

  /// The runner's answer to the offer.
  Future<void> answer({required bool send}) async {
    if (_offer == 0) return;
    _epoch++;
    if (send) _since = _oldest;
    _offer = 0;
    await _persist();
  }

  /// Forget the link: the next one asks again.
  Future<void> reset() async {
    await load();
    _epoch++;
    _since = null;
    _offer = 0;
    _off = false;
    _sent.clear();
    await _persist();
  }

  /// The server said the overlay is off: nothing earlier is ever sent for this
  /// link unless the runner links again.
  /// Synchronous: nothing more is queued from this moment. [gateOff] saves it.
  void stop() {
    _epoch++;
    _off = true;
  }

  Future<void> gateOff() async {
    _epoch++;
    await load();
    _since = hsDay(now());
    _offer = 0;
    _off = true;
    _sent.clear();
    await _persist();
  }

  /// The server answers again: from that day on, never the days in between.
  Future<void> gateOn() async {
    await load();
    if (!_off) return;
    _since = hsDay(now());
    _off = false;
    await _persist();
  }

  /// Queues every day that is new or recomputed since it was last queued.
  /// Calls run one after another, so one made after an answer sees it.
  Future<void> collect(HsUploadQueue queue) {
    final previous = _running;
    final next = previous == null
        ? _collect(queue)
        : previous.then((_) => _collect(queue));
    _running = next.catchError((_) {});
    return next;
  }

  Future<void> _collect(HsUploadQueue queue) async {
    await load();
    // One queued before an unlink must not write a ledger back.
    if (_off || queue.token() == null) return;
    // Linked before this collector existed: the same as a first link.
    if (_since == null) await begin();
    final today = hsDay(now()), since = _since!, epoch = _epoch;
    final from = since.compareTo(_oldest) > 0 ? since : _oldest;
    var changed = false;
    final rows = {for (final r in await _window(from)) r['day_id'] as String: r};
    for (var back = 0; back < kHsMaxBackfillDays; back++) {
      final id = hsDay(now(), back);
      if (id.compareTo(from) < 0) break;
      final meta = rows[id];
      final extra = await approx?.call(id);
      if (meta == null && extra == null) continue;
      // A finished day is sent again once, now with its steps.
      final stamp = '${meta?['computed_at']}|${id.compareTo(today) < 0}'
          '${extra == null ? '' : '|${extra.computedAt.toUtc().toIso8601String()}'}';
      if (_sent[id] == stamp) continue;
      final row = meta == null ? null : await days.day(id);
      var m = row == null ? null : hsMeasuredFromDay(row, today: today, now: now());
      if (extra != null && (row == null || !hsEdgeHasNight(row))) m = _merged(extra, m);
      if (epoch != _epoch) break;
      if (m == null) {
        // Nothing to send until the row changes; do not decode it every tick.
        // Not today: its night is only waiting to settle.
        if (id == today) continue;
      } else if (!await queue.addMeasured(m)) {
        break;
      }
      _sent[id] = stamp;
      changed = true;
    }
    // Unlinked or reset while reading: write nothing back.
    if (changed && epoch == _epoch) await _persist();
  }

  /// One body per day and source: the approximate night keeps Edge's steps.
  HsMeasured _merged(HsMeasured night, HsMeasured? edge) => HsMeasured(
        day: night.day,
        source: night.source,
        computedAt: edge != null && edge.computedAt.isAfter(night.computedAt)
            ? edge.computedAt
            : night.computedAt,
        coveragePct: night.coveragePct,
        rhr: night.rhr,
        hrvMs: night.hrvMs,
        sleepMin: night.sleepMin,
        sleepMidMin: night.sleepMidMin,
        steps: edge?.steps ?? night.steps,
      );
}

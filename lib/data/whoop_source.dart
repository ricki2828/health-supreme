// Where an imported WHOOP workout is recognised. Imported WHOOP history stays
// in this app (D3): every outbound path (Health Connect, intervals.icu, the HS
// server) asks this before it reads a session, and the zone display asks it
// because WHOOP's zone minutes are binned by WHOOP's own zones.
library;

import 'day_label.dart';

/// `sessions.source` the WHOOP importer stamps.
const String kWhoopSessionSource = 'whoop';

/// The id prefix the importer gives every workout it writes.
const String kWhoopSessionIdPrefix = 'whoop_';

/// True for a workout the WHOOP importer wrote: its `source` stamp, or the id
/// prefix (belt and braces: an edit that rewrote `source` must not turn it
/// into an exportable row).
bool isWhoopImportedSession(Map<String, Object?> row) =>
    row['source'] == kWhoopSessionSource ||
    '${row['id'] ?? ''}'.startsWith(kWhoopSessionIdPrefix);

/// `sessions.source` of the cloud importer (no screen starts it now, but a
/// database brought over from the upstream app can hold such rows).
const String kCloudSessionSource = 'cloud';

/// True for a workout ANY importer wrote: nothing the engine works out for a
/// band day may come from it.
bool isImportedSession(Map<String, Object?> row) =>
    isWhoopImportedSession(row) || row['source'] == kCloudSessionSource;

/// True when [v] names a day in [days]: a YYYY-MM-DD label anywhere in a
/// string, or a unix time (seconds or milliseconds) that falls on one, at any
/// depth of a decoded JSON tree, map keys included.
bool namesImportedDay(Object? v, Set<String> days) {
  if (days.isEmpty) return false;
  if (v is String) {
    for (final m in _dayLabel.allMatches(v)) {
      if (days.contains(m[0])) return true;
    }
    return false;
  }
  if (v is num) {
    final ms = v >= 1e9 && v < 4e9
        ? v * 1000
        : (v >= 1e12 && v < 4e12 ? v : null);
    return ms != null &&
        days.contains(
            dayLabelOf(DateTime.fromMillisecondsSinceEpoch(ms.toInt())));
  }
  if (v is Map) {
    return v.entries.any((e) =>
        namesImportedDay('${e.key}', days) || namesImportedDay(e.value, days));
  }
  if (v is List) return v.any((e) => namesImportedDay(e, days));
  return false;
}

final _dayLabel = RegExp(r'\d{4}-\d{2}-\d{2}');

/// [json] (a decoded JSON tree) with every part that names a day in [days]
/// taken out, so imported WHOOP nights cannot be told apart by date: a list
/// element that names one anywhere inside it goes whole (a per-night row), a
/// map entry whose key or leaf value is dated goes, and maps and lists otherwise
/// keep their shape. Aggregates (averages, counts) stay.
Object? scrubImportedDays(Object? json, Set<String> days) {
  if (days.isEmpty) return json;
  if (json is List) {
    return [
      for (final e in json)
        if (!namesImportedDay(e, days)) e,
    ];
  }
  if (json is Map) {
    return <String, Object?>{
      for (final e in json.entries.where(
          (e) => !namesImportedDay('${e.key}', days)))
        if (e.value is Map || e.value is List)
          '${e.key}': scrubImportedDays(e.value, days)
        else if (!namesImportedDay(e.value, days))
          '${e.key}': e.value,
    };
  }
  return namesImportedDay(json, days) ? null : json;
}

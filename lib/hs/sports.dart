// What the server says about planning runs around other sports. Everything here
// is off, and the app as it was, until a reply carries `caps.coach_sports`.
library;

import 'package:flutter/foundation.dart';

import 'timeline.dart';

/// The kinds every server takes.
const Set<String> kHsPlainKinds = {'hockey', 'walk', 'cycle', 'padel', 'other'};

/// Taken only with `caps.coach_sports`.
const Set<String> kHsCoachKinds = {'gym', 'swim', 'football'};

/// [hsKindOf], also telling a swim and football from "other".
String hsSportOf(String edgeType) {
  final kind = hsKindOf(edgeType);
  if (kind != 'other') return kind;
  final t = edgeType.toLowerCase();
  if (t.contains('swim')) return 'swim';
  if (t.contains('football')) return 'football';
  if (const {'kettlebell', 'crossfit', 'functional'}.contains(t)) return 'gym';
  return 'other';
}

/// The kind sent for [sport]; a run has no kind of its own there.
String hsWireKind(String sport, {required bool coach}) =>
    kHsPlainKinds.contains(sport) || (coach && kHsCoachKinds.contains(sport)) ? sport : 'other';

/// [body] as a server without `coach_sports` takes it; null when it already is.
Map<String, Object?>? hsPlainActivity(Map<String, Object?> body) {
  final known = kHsPlainKinds.contains(body['kind']);
  if (known && !body.containsKey('hard') && !body.containsKey('legs')) return null;
  return {...body, 'kind': known ? body['kind'] : 'other'}
    ..remove('hard')
    ..remove('legs');
}

/// One fixed day, as `GET /v1/overlay` gives it and the PUT takes it.
@immutable
class HsFixedDay {
  const HsFixedDay({
    required this.id,
    required this.weekday,
    required this.time,
    required this.title,
    this.match = false,
    this.kind,
    this.hard,
    this.legs,
    this.missed = const {},
  });

  /// `[a-z0-9]{1,12}`, without the server's `fx-`.
  final String id;

  /// 0 is Monday.
  final int weekday;

  /// `HH:mm`.
  final String time;
  final String title;
  final bool match;
  final String? kind;
  final bool? hard, legs;

  /// Dates (`yyyy-MM-dd`) answered with "No".
  final Set<String> missed;

  /// The id of this day's slot in a week, on [date].
  String slotOn(DateTime date) => 'fx-$id-${hsDayDigits(date)}';

  DateTime startOn(DateTime date) =>
      DateTime(date.year, date.month, date.day, int.parse(time.substring(0, 2)), int.parse(time.substring(3)));

  Map<String, Object?> toJson() => {
        'slot_id': id,
        'weekday': weekday,
        'time': time,
        'title': title,
        'match': match,
        'kind': ?kind,
        'hard': ?hard,
        if (kind == 'gym') 'legs': ?legs,
      };

  static final _time = RegExp(r'^([01][0-9]|2[0-3]):[0-5][0-9]$');

  static HsFixedDay? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['slot_id'], day = j['weekday'], time = j['time'], title = j['title'];
    final kind = j['kind'], hard = j['hard'], legs = j['legs'], missed = j['missed'];
    if (id is! String || day is! int || day < 0 || day > 6 || time is! String || !_time.hasMatch(time) || title is! String) {
      return null;
    }
    return HsFixedDay(
      id: id,
      weekday: day,
      time: time,
      title: title,
      match: j['match'] == true,
      kind: kind is String ? kind : null,
      hard: hard is bool ? hard : null,
      legs: legs is bool ? legs : null,
      missed: {if (missed is List) for (final d in missed) '$d'},
    );
  }
}

String hsDayDigits(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}${d.month.toString().padLeft(2, '0')}${d.day.toString().padLeft(2, '0')}';

/// The fixed days in a `GET /v1/overlay` reply. Null when it has none to give
/// OR one of them cannot be read: saving replaces them all, so a list that may
/// be short must never be saved.
List<HsFixedDay>? hsFixedDays(Object? reply) {
  final list = reply is Map ? reply['fixed_slots'] : null;
  if (list is! List) return null;
  final days = [for (final s in list) ?HsFixedDay.fromJson(s)];
  return days.length == list.length ? days : null;
}

/// What the last reply for this link said. In memory only: until a reply is in
/// after a start, everything is as without the capability.
class HsSports {
  bool on = false;

  /// A reply has said on or off since this start.
  bool known = false;
  List<HsFixedDay> fixed = const [];

  void read(Map reply) {
    known = true;
    final caps = reply['caps'];
    on = caps is Map && caps['coach_sports'] == true;
    fixed = on ? hsFixedDays(reply) ?? const [] : const [];
  }

  /// The server just refused a sport: it is off there.
  void refused() {
    clear();
    known = true;
  }

  void clear() {
    known = on = false;
    fixed = const [];
  }
}

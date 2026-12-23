// The five heart-rate zone colours and names, in ONE place (Ledger zone ramp, light:
// Z3 is #BE8500), and the rules the live screen paints them with.
// Pure Dart: no Flutter widgets, so it can sit under lib/ui2/theme.dart.
import 'dart:ui' show Color;

const List<Color> kHsZoneColors = [
  Color(0xFF2F6DB5),
  Color(0xFF2E9E5B),
  Color(0xFFBE8500),
  Color(0xFFE86A1C),
  Color(0xFFD6283B),
];

/// The five zones' names, zone 1 first: Run Supreme's words, so one word means
/// one effort in both apps (run-solo lib/theme/zones.dart; the owner's choice,
/// card b_12ede96f2764). Words only: what is stored is the zone number.
/// [localizedText] maps them to the user's language.
const List<String> kHsZoneNames = ['Easy', 'Steady', 'Tempo', 'Hard', 'Max'];

const Color kHsZoneInk = Color(0xFF111317);
const Color kHsZoneWhite = Color(0xFFFFFFFF);

/// Ink for BIG text only (at least 19 px bold or 24 px regular). Ink on zone 5
/// measures 3.75:1, which is enough for that size and no smaller.
Color hsZoneBigInk(int zone) => zone == 1 ? kHsZoneWhite : kHsZoneInk;

/// Ink for any text: white on zones 1 and 5 (5.28:1 and 4.98:1), ink on 2 to 4
/// (5.4:1 or better).
Color hsZoneSmallInk(int zone) =>
    (zone == 1 || zone == 5) ? kHsZoneWhite : kHsZoneInk;

/// A zone must hold this long (wall time) before the colour changes.
const Duration kHsZoneHold = Duration(seconds: 3);

/// Zone changes are spoken at most this often.
const Duration kHsZoneAnnounceGap = Duration(seconds: 30);

/// The zone the colour shows, from the live reading. [update] is called on
/// each tick with wall time. Plain (null) is immediate and total: no heart
/// rate, a stale one (the app hands null) or no zone gives null at once.
class ZoneHold {
  int? shown;
  int? _cand;
  DateTime? _since;

  static int? valid(int? hr, int? zone) =>
      (hr != null && zone != null && zone >= 1 && zone <= 5) ? zone : null;

  int? update(DateTime now, {int? hr, int? zone}) {
    final live = valid(hr, zone);
    if (live == null) {
      shown = null;
      _cand = null;
      _since = null;
      return null;
    }
    if (live == shown) {
      _cand = null;
      _since = null;
      return shown;
    }
    if (_cand != live) {
      _cand = live;
      _since = now;
    }
    if (now.difference(_since!) >= kHsZoneHold) {
      shown = live;
      _cand = null;
      _since = null;
    }
    return shown;
  }
}

/// Decides whether a held-zone change is spoken.
class ZoneAnnouncer {
  DateTime? _last;
  int? _lastZone;

  bool shouldSpeak(DateTime now, int? zone) {
    if (zone == null || zone == _lastZone) return false;
    final last = _last;
    if (last != null && now.difference(last) < kHsZoneAnnounceGap) return false;
    _last = now;
    _lastZone = zone;
    return true;
  }
}

// The desk deck's figures for the home-screen widget (`GET /v1/overlay/tiles`).
//
// The server sends ready tiles; this keeps the last reply for the widget process
// and never reads the figures itself. The widget works out "today" and dates when
// it draws, so an old reply is never shown as today's.
import 'dart:async';
import 'dart:convert';

import 'package:supreme_overlay/supreme_overlay.dart';

const String kHsTilesPath = '/v1/overlay/tiles';

/// Whether [body] is a reply the widget can draw.
bool hsTilesUsable(String body) {
  try {
    final j = jsonDecode(body);
    return j is Map && j['v'] == 1 && j['made_at'] is int && j['tiles'] is List && (j['tiles'] as List).isNotEmpty;
  } on FormatException {
    return false;
  }
}

class HsDeckTiles {
  HsDeckTiles({
    required this.get,
    required this.save,
    DateTime Function()? now,
    this.gap = const Duration(minutes: 2),
  }) : _now = now ?? DateTime.now;

  /// One signed-in GET; null when there is no answer.
  final Future<OverlayReply?> Function(String path) get;

  /// Hands the reply to the widget; null takes everything off it.
  final Future<void> Function(String? json) save;
  final DateTime Function() _now;

  /// At most one call in this time. A call asked for sooner is made at its end,
  /// so the last upload always reaches the widget.
  final Duration gap;

  DateTime? _last;
  Timer? _later;
  int _link = 0;

  Future<void> refresh() async {
    final last = _last;
    if (last != null) {
      final wait = gap - _now().difference(last);
      if (wait > Duration.zero && wait <= gap) {
        _later ??= Timer(wait, () {
          _later = null;
          unawaited(refresh());
        });
        return;
      }
    }
    _last = _now();
    final link = _link;
    final r = await get(kHsTilesPath);
    // Unlinked while the call was in the air: nothing may come back.
    if (link != _link || r == null || r.status != 200 || !hsTilesUsable(r.body)) return;
    await save(r.body);
  }

  /// The link is gone: so are the figures.
  Future<void> clear() async {
    _link++;
    _later?.cancel();
    _later = null;
    _last = null;
    await save(null);
  }
}

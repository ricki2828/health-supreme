// Typed deep links (deep_links_v1, contract: docs of HS 2030 Wave 2A slice 1).
//
// A link opens a screen. It never starts a recording, never writes anything and
// never trusts a parameter: every one is matched against a closed set or a
// range, and whatever does not match is ignored (the app opens on Home).
//
//   healthsupreme://today
//   healthsupreme://session/{id}              id: ^[A-Za-z0-9_-]{8,64}$
//   healthsupreme://trajectory?pillar=fitter|faster|healthier
//   runsupreme://start?workout=&hr_cap=&strain_cap=&source=hs   (built here,
//                                              opened by Run Supreme)
//
// The native side (MainActivity) hands over the URL of an incoming VIEW intent
// and nothing else; this file does all the judging.
library;

import 'dart:async';

import 'package:flutter/services.dart';

enum HsLinkKind {
  /// Not one of ours (another scheme, or unreadable): no navigation at all.
  none,

  /// Today. Also what any unknown host, path or parameter falls back to.
  home,
  session,
  trajectory,
}

class HsLink {
  const HsLink(this.kind, {this.id, this.pillar});

  final HsLinkKind kind;

  /// A valid session id, only for [HsLinkKind.session].
  final String? id;

  /// fitter, faster or healthier, only for [HsLinkKind.trajectory], and only
  /// when valid.
  final String? pillar;

  static const none = HsLink(HsLinkKind.none);
  static const home = HsLink(HsLinkKind.home);
}

/// A link longer than this is not read.
const int kHsLinkMaxLength = 2048;

const String kHsLinkScheme = 'healthsupreme';
const Set<String> kHsPillars = {'fitter', 'faster', 'healthier'};
final RegExp _idPattern = RegExp(r'^[A-Za-z0-9_-]{8,64}$');

/// Never throws. [raw] is exactly what the intent carried.
HsLink hsParseDeepLink(String? raw) {
  try {
    if (raw == null || raw.isEmpty || raw.length > kHsLinkMaxLength) return HsLink.none;
    final uri = Uri.parse(raw);
    if (uri.scheme != kHsLinkScheme) return HsLink.none;
    // A host that carries a login or a port is not one of ours.
    if (uri.userInfo.isNotEmpty || uri.hasPort) return HsLink.home;
    switch (uri.host) {
      case 'session':
        final seg = uri.pathSegments;
        if (seg.length == 1 && _idPattern.hasMatch(seg.single)) {
          return HsLink(HsLinkKind.session, id: seg.single);
        }
        return HsLink.home;
      case 'trajectory':
        if (uri.pathSegments.isNotEmpty && !(uri.pathSegments.length == 1 && uri.pathSegments.single.isEmpty)) {
          return HsLink.home;
        }
        final all = uri.queryParametersAll['pillar'];
        final pillar = all != null && all.length == 1 && kHsPillars.contains(all.single) ? all.single : null;
        return HsLink(HsLinkKind.trajectory, pillar: pillar);
      default:
        return HsLink.home;
    }
  } catch (_) {
    // Ours but unreadable: Home. Anything else: no navigation.
    return raw != null && raw.toLowerCase().startsWith('$kHsLinkScheme:') ? HsLink.home : HsLink.none;
  }
}

// ── Run Supreme: runsupreme://start ──────────────────────────────────────────

const Set<String> kHsRunWorkouts = {'easy', 'tempo', 'long', 'free'};
const int kHsRunHrCapMin = 90, kHsRunHrCapMax = 220;
const double kHsRunStrainCapMax = 21;

/// What Run Supreme reads out of a `runsupreme://start` link: the same rules, so
/// a link built here and one parsed here agree. Each field is null when absent
/// or invalid.
class HsRunStart {
  const HsRunStart({this.workout, this.hrCap, this.strainCap, this.fromHs = false});
  final String? workout;
  final int? hrCap;
  final double? strainCap;
  final bool fromHs;
}

/// Null unless [raw] is a `runsupreme://start` link.
HsRunStart? hsParseRunStart(String raw) {
  try {
    if (raw.length > kHsLinkMaxLength) return null;
    final uri = Uri.parse(raw);
    if (uri.scheme != 'runsupreme' || uri.host != 'start') return null;
    if (uri.userInfo.isNotEmpty || uri.hasPort) return null;
    final seg = uri.pathSegments;
    if (seg.isNotEmpty && !(seg.length == 1 && seg.single.isEmpty)) return null;
    String? one(String k) {
      final all = uri.queryParametersAll[k];
      return all != null && all.length == 1 ? all.single : null;
    }

    final w = one('workout');
    final hrText = one('hr_cap');
    final hr = hrText != null && RegExp(r'^[0-9]{1,3}$').hasMatch(hrText) ? int.parse(hrText) : null;
    final sText = one('strain_cap');
    final s = sText != null && RegExp(r'^[0-9]{1,2}(\.[0-9]{1,3})?$').hasMatch(sText) ? double.parse(sText) : null;
    return HsRunStart(
      workout: w != null && kHsRunWorkouts.contains(w) ? w : null,
      hrCap: hr != null && hr >= kHsRunHrCapMin && hr <= kHsRunHrCapMax ? hr : null,
      strainCap: s != null && s >= 0 && s <= kHsRunStrainCapMax ? s : null,
      fromHs: one('source') == 'hs',
    );
  } catch (_) {
    return null;
  }
}

/// A `runsupreme://start` link. A value outside the receiver's rules is left
/// out rather than sent for the receiver to drop. The user still taps Go: the
/// link only fills the Start screen in.
String hsRunStartUrl({String? workout, int? hrCap, double? strainCap}) {
  final q = <String>[];
  if (workout != null && kHsRunWorkouts.contains(workout)) q.add('workout=$workout');
  if (hrCap != null && hrCap >= kHsRunHrCapMin && hrCap <= kHsRunHrCapMax) q.add('hr_cap=$hrCap');
  if (strainCap != null && strainCap.isFinite && strainCap >= 0 && strainCap <= kHsRunStrainCapMax) {
    // + 0.0: -0.0 would print as "-0.0", which the receiver refuses.
    q.add('strain_cap=${(strainCap + 0.0).toStringAsFixed(1)}');
  }
  q.add('source=hs');
  return 'runsupreme://start?${q.join('&')}';
}

// ── Arrival from Android ─────────────────────────────────────────────────────

const String kHsLinkChannelName = 'openstrap/deep_link';

/// Links arrive from `MainActivity` (a cold start, or a link while running).
/// Native keeps only the newest URL until Dart takes it, so a link that came
/// before the shell was up is not lost and is never replayed.
class HsDeepLinks {
  HsDeepLinks._();

  static const MethodChannel _channel = MethodChannel(kHsLinkChannelName);
  static void Function(HsLink link)? _listener;

  /// Calls [onLink] for each link, including one that is already waiting.
  /// [onLink] is not called for [HsLinkKind.none]. Replaces an earlier listener.
  static void listen(void Function(HsLink link) onLink) {
    _listener = onLink;
    Future<void> take() async {
      try {
        final raw = await _channel.invokeMethod<String>('take');
        final link = hsParseDeepLink(raw);
        if (link.kind != HsLinkKind.none && _listener == onLink) onLink(link);
      } catch (_) {}
    }

    _channel.setMethodCallHandler((call) async {
      if (call.method == 'poke') await take();
    });
    unawaited(take());
  }

  /// Stops listening, unless a newer shell has called [listen] since: a replaced
  /// shell's dispose runs after its successor's initState.
  /// "Delete everything": a link still waiting natively is dropped. Never throws.
  static Future<void> clear() async {
    try {
      await _channel.invokeMethod<void>('clear');
    } catch (_) {}
  }

  static void stop(void Function(HsLink link) onLink) {
    if (_listener != onLink) return;
    _listener = null;
    _channel.setMethodCallHandler(null);
  }
}

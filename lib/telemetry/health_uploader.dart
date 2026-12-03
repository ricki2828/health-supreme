// health_uploader.dart — OPT-IN contribution of the FULL local .db (raw + derived)
// to the companion backend. Heavy, so it runs at most once/day and only under good
// conditions (the cadence design): consent ON + Wi-Fi + charging + >24h since the
// last upload. The .db is gzipped before sending; the server keeps only the latest
// per device, so storage stays bounded. Entirely best-effort — never throws into
// the caller (the derive/BLE path).

import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:shared_preferences/shared_preferences.dart';


/// Compile-time gate for the whole health-data-contribution feature (this
/// upload path + the "Contribute my health data" toggle in Settings and
/// onboarding). Defaults OFF, same convention as [kSideloadOtaEnabled] in
/// update_service.dart.
///
/// Two-tier by release channel (see docs/privacy.html's "GitHub releases"
/// section, the user-facing policy): OFF for any official App Store/Play
/// Store submission (once that pipeline exists it must pass
/// `ENABLE_HEALTH_DATA_CONTRIBUTION=false` explicitly), ON for the GitHub
/// Releases build (.github/workflows/build.yml, both android + ios jobs) —
/// but "ON" here only means the feature EXISTS in that binary; actual
/// upload additionally requires the user to explicitly flip the in-app
/// toggle ("Contribute my health data", Settings › Privacy), which defaults
/// off. That row is hidden when this flag is false EXCEPT when the pref is
/// already true — an install that consented under an older build must be
/// able to withdraw it, and a hidden toggle is not a withdrawable consent.
/// Uploading someone's entire raw + derived health history to a
/// backend is by far the biggest privacy/compliance surface this app could
/// have, so keep the App Store/Play Store channel's "we do not collect
/// your health data" promise (docs/privacy.html) true by construction of
/// the CI config, not contingent on nobody flipping this default later.
///
/// This flag exists purely because the code is open source: an independent
/// developer compiling their OWN build from this repo can also opt in and
/// point it at a backend of their own choosing. That is their build and
/// their responsibility, not something our privacy policy governs.
///   flutter build apk --dart-define=ENABLE_HEALTH_DATA_CONTRIBUTION=true
const bool kHealthDataContributionEnabled = bool.fromEnvironment(
  'ENABLE_HEALTH_DATA_CONTRIBUTION',
  defaultValue: false,
);

class HealthUploader {
  HealthUploader._();
  static final HealthUploader instance = HealthUploader._();

  static const String _kLastUpload = 'health_upload_last_ts'; // unix sec

  /// Anchors stamped on the upload (AppState sets these).
  String? deviceId;
  String? userId;
  int consentVersion = 1;

  /// When a full-.db upload last actually happened, or null if never.
  ///
  /// Someone switching this off is owed the answer to "what did you already
  /// send?", and a settings toggle that cannot answer it is asking them to
  /// take the app's word for it.
  Future<DateTime?> lastUploadAt() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final sec = prefs.getInt(_kLastUpload) ?? 0;
      return sec == 0 ? null : DateTime.fromMillisecondsSinceEpoch(sec * 1000);
    } catch (_) {
      return null;
    }
  }

  /// Health Supreme: the database upload is removed. Never sends anything.
  Future<bool> maybeUpload({required bool consented}) async => false;

  /// Gzip [path] and hash the result off the UI isolate. The file is
  /// streamed through the encoder, so the raw database is never held in
  /// memory whole, and the result comes back without a copy.
  @visibleForTesting
  static Future<(Uint8List, String)> gzipFile(String path) =>
      Isolate.run(() async {
        final out = BytesBuilder(copy: false);
        await File(path).openRead().transform(gzip.encoder).forEach(out.add);
        final gz = out.takeBytes();
        return (gz, sha256.convert(gz).toString());
      });
}

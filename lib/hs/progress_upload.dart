// The daily Progress score on its way to the server (stub).
library;

import 'dart:io';

import 'package:supreme_overlay/supreme_overlay.dart';

import 'progress_score.dart';

class HsProgressQueue {
  HsProgressQueue({
    required this.transport,
    required this.token,
    required this.onUnauthorized,
    this.file,
  });

  final OverlayTransport transport;
  final String? Function() token;
  final Future<void> Function() onUnauthorized;
  final File? file;

  int get length => 0;

  Future<void> load() async {}
  Future<void> add(String day, HsProgress p, DateTime computedAt) async {}
  Future<void> flush() async {}
}

// Whole-file writes for the hub's small JSON files: the app can be killed
// half-way through one.
import 'dart:io';

/// Writes one file's replacements one at a time: a temp file beside it, then a
/// rename, so a torn write leaves the old content.
class HsAtomicWriter {
  // Dropped again once idle: a future kept across zones (a widget test's fake
  // one) would never run its callbacks.
  Future<void>? _tail;

  Future<void> run(Future<void> Function() job) {
    final prev = _tail;
    final next = prev == null ? job() : prev.then((_) => job());
    // A failed write must not poison the next one.
    final guard = next.catchError((_) {});
    _tail = guard;
    guard.whenComplete(() {
      if (identical(_tail, guard)) _tail = null;
    });
    return next;
  }
}

Future<void> hsReplace(File f, String text) async {
  final tmp = File('${f.path}.tmp');
  await tmp.writeAsString(text, flush: true);
  await tmp.rename(f.path);
}

/// [f] and any half-written copy of it.
Future<void> hsDelete(File f) async {
  for (final x in [File('${f.path}.tmp'), f]) {
    if (await x.exists()) await x.delete();
  }
}

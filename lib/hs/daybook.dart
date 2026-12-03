// Daybook: free-text day notes. They stay in one file on this phone: not in
// Edge's database (which is exported whole), not backed up, never sent.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Known from startup, so "Delete everything" can remove it without waiting.
Directory? hsDaybookRoot;

Future<Directory> hsDaybookDir() async => hsDaybookRoot ??=
    Directory('${(await getApplicationSupportDirectory()).path}/hs_daybook');

/// "Delete everything" only; switching off or unlinking keeps the notes.
void hsDeleteDaybook() {
  try {
    final dir = hsDaybookRoot;
    if (dir != null && dir.existsSync()) dir.deleteSync(recursive: true);
  } catch (_) {}
}

class HsDaybook {
  HsDaybook(this.dir);
  final Directory dir;

  /// Day id to note.
  final Map<String, String> notes = {};

  File get _file => File('${dir.path}/notes.json');

  Future<void> load() async {
    notes.clear();
    if (!await _file.exists()) return;
    try {
      final j = jsonDecode(await _file.readAsString()) as Map;
      for (final e in j.entries) {
        notes['${e.key}'] = '${e.value}';
      }
    } on FormatException {
      // Set aside, never overwritten.
      await _file.rename('${_file.path}.bad');
    } on TypeError {
      await _file.rename('${_file.path}.bad');
    }
  }

  /// An empty note removes the day.
  Future<void> save(String day, String text) async {
    final next = {...notes};
    final t = text.trim();
    t.isEmpty ? next.remove(day) : next[day] = t;
    await dir.create(recursive: true);
    final tmp = File('${_file.path}.tmp');
    await tmp.writeAsString(jsonEncode(next), flush: true);
    await tmp.rename(_file.path);
    notes
      ..clear()
      ..addAll(next);
  }
}

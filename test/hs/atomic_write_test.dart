// The app can be killed half-way through a write. The queue and the sent
// ledger must then still hold what they held before.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/collector.dart';
import 'package:openstrap_edge/hs/upload_queue.dart';
import 'package:supreme_overlay/supreme_overlay.dart';

import 'hs_fakes.dart';

/// Writes half of what it is given, then dies.
class _TornFile implements File {
  _TornFile(this.real);
  final File real;

  @override
  String get path => real.path;
  @override
  Future<bool> exists() => real.exists();
  @override
  Future<String> readAsString({Encoding encoding = utf8}) =>
      real.readAsString(encoding: encoding);
  @override
  Future<FileSystemEntity> delete({bool recursive = false}) =>
      real.delete(recursive: recursive);
  @override
  Future<File> writeAsString(String contents,
      {FileMode mode = FileMode.write,
      Encoding encoding = utf8,
      bool flush = false}) async {
    await real.writeAsString(contents.substring(0, contents.length ~/ 2));
    throw FileSystemException('torn write', real.path);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Every File made inside [body] tears on write.
Future<void> _torn(Future<void> Function() body) {
  final root = Zone.current;
  return IOOverrides.runZoned(
    body,
    createFile: (p) => _TornFile(root.run(() => File(p))),
  );
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('hs_atomic'));
  tearDown(() => dir.deleteSync(recursive: true));

  HsUploadQueue queue(File f) => HsUploadQueue(
        transport: FakeServer(),
        token: () => 'tok',
        onUnauthorized: () async {},
        file: f,
      );

  test('a torn write leaves the queued uploads readable', () async {
    final path = '${dir.path}/uploads.json';
    await queue(File(path)).addActivity({'op_id': 'first'});
    await _torn(() async {
      final q = queue(File(path));
      await q.load();
      await expectLater(
          q.addActivity({'op_id': 'second'}), throwsA(isA<FileSystemException>()));
    });
    final after = queue(File(path));
    await after.load();
    expect(after.damaged, isFalse);
    expect(after.pendingActivities.map((b) => b['op_id']), ['first']);
  });

  test('a torn write leaves the sent ledger as it was', () async {
    final path = '${dir.path}/upload_ledger.json';
    final old = jsonEncode({
      'since': '2026-11-20',
      'offer': 3,
      'off': false,
      'sent': {'k': 'v'},
    });
    File(path).writeAsStringSync(old);
    await _torn(() async {
      final c = HsCollector(
          days: FakeDays.nights(0), now: () => kNow, file: File(path));
      await expectLater(c.forgetSent(), throwsA(isA<FileSystemException>()));
    });
    expect(File(path).readAsStringSync(), old);
  });

  test('two quick adds are both kept', () async {
    final path = '${dir.path}/uploads.json';
    final q = queue(File(path));
    await Future.wait([
      q.addActivity({'op_id': 'a'}),
      q.addActivity({'op_id': 'b'}),
    ]);
    final after = queue(File(path));
    await after.load();
    expect(after.length, 2);
  });
}

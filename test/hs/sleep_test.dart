import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/collector.dart';
import 'package:openstrap_edge/hs/daybook.dart';
import 'package:openstrap_edge/hs/overnight_nights.dart';
import 'package:openstrap_edge/hs/sleep_card.dart';
import 'package:openstrap_edge/hs/sleep_model.dart';
import 'package:openstrap_edge/ui2/theme.dart';

class _NoDays implements HsDaySource {
  @override
  Future<List<Map<String, dynamic>>> recent(int limit) async => [];
  @override
  Future<Map<String, dynamic>?> day(String dayId) async => null;
}

HrOnlyNight night(DateTime onset, double coverage) => HrOnlyNight(
      onsetSec: onset.millisecondsSinceEpoch ~/ 1000,
      offsetSec: onset.add(const Duration(hours: 8)).millisecondsSinceEpoch ~/ 1000,
      rhr: 52,
      hrvMs: null,
      coveragePct: coverage,
      hrSec: 7 * 3600,
    );

class _Week extends HsSleepModel {
  _Week()
      : super(days: _NoDays(), hrNight: (_) async => null, now: DateTime.now) {
    nights = const [
      HsNight('2026-11-21', coveragePct: 95, midMin: 170),
      HsNight('2026-11-22', coveragePct: 91, midMin: 232),
      HsNight('2026-11-23', coveragePct: 90, midMin: 190),
      HsNight('2026-11-24', coveragePct: 87, midMin: 178),
    ];
  }
  @override
  Future<void> load() async {}
}

void main() {
  testWidgets('the sleep card is two numbers, with no night chart', (t) async {
    await t.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      home: Scaffold(body: ListView(children: [HsSleepCard(model: _Week())])),
    ));
    expect(find.text('87%'), findsOneWidget);
    expect(find.textContaining('Midpoint spread'), findsOneWidget);
    expect(find.textContaining('Earliest'), findsNothing);
  });

  testWidgets('the Sleep tab card adds earliest and latest midpoint', (t) async {
    await t.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      home: Scaffold(
          body: ListView(children: [HsSleepCard(model: _Week(), detail: true)])),
    ));
    expect(find.text('Earliest 02:50, latest 03:52'), findsOneWidget);
  });

  test('midpoints either side of midnight are close', () {
    final s = hsClockSpread([23 * 60 + 50, 20, 0]);
    expect(s.spreadMin, 30);
    expect(s.startMin, 23 * 60 + 50);
    expect(hsClockSpread([200]).spreadMin, 0);
    expect(hsClockSpread([180, 240, 210]).spreadMin, 60);
  });

  test('a thin night shows its coverage but is not compared', () async {
    final m = HsSleepModel(
      days: _NoDays(),
      hrNight: (day) async => switch (day) {
        '2026-11-24' => night(DateTime(2026, 11, 23, 23), 41),
        '2026-11-23' => night(DateTime(2026, 11, 22, 23), 90),
        _ => null,
      },
      now: () => DateTime(2026, 11, 24, 13),
    );
    await m.load();
    expect(m.nights, hasLength(7));
    expect(m.nights.last.coveragePct, 41);
    expect(m.mids, {'2026-11-23': 180});
    expect(m.nights.first.coveragePct, isNull);
  });

  test('before noon today has no heart-rate-only night', () async {
    final m = HsSleepModel(
      days: _NoDays(),
      hrNight: (day) async => night(DateTime(2026, 11, 23, 23), 90),
      now: () => DateTime(2026, 11, 24, 8),
    );
    await m.load();
    expect(m.nights.last.coveragePct, isNull);
  });

  test('saves close together lose neither note', () async {
    final dir = Directory.systemTemp.createTempSync('daybook');
    addTearDown(() => dir.deleteSync(recursive: true));
    final book = HsDaybook(dir);
    await Future.wait([book.save('2026-11-23', 'one'), book.save('2026-11-24', 'two')]);
    final again = HsDaybook(dir);
    await again.load();
    expect(again.notes, {'2026-11-23': 'one', '2026-11-24': 'two'});
  });

  test('notes are saved, reloaded, removed when emptied and deleted', () async {
    final root = Directory.systemTemp.createTempSync('daybook');
    addTearDown(() => root.existsSync() ? root.deleteSync(recursive: true) : null);
    final dir = Directory('${root.path}/hs_daybook');
    final a = HsDaybook(dir);
    await a.save('2026-11-24', '  legs heavy ');
    final b = HsDaybook(dir);
    await b.load();
    expect(b.notes, {'2026-11-24': 'legs heavy'});
    await b.save('2026-11-24', '');
    await a.load();
    expect(a.notes, isEmpty);
    hsDaybookRoot = dir;
    hsDeleteDaybook();
    hsDaybookRoot = null;
    expect(dir.existsSync(), isFalse);
  });

  test('an unreadable notes file is set aside, not overwritten', () async {
    final dir = Directory.systemTemp.createTempSync('daybook');
    addTearDown(() => dir.deleteSync(recursive: true));
    File('${dir.path}/notes.json').writeAsStringSync('{broken');
    final book = HsDaybook(dir);
    await book.load();
    await book.save('2026-11-24', 'new');
    final aside = dir.listSync().whereType<File>().where((f) => f.path.contains('.bad-'));
    expect(aside.single.readAsStringSync(), '{broken');
  });

  // The database is exported whole, so the notes must never reach it.
  test('the daybook has no way into the database or the network', () {
    for (final f in ['lib/hs/daybook.dart', 'lib/hs/daybook_screen.dart']) {
      final imports = File(f).readAsLinesSync().where((l) => l.startsWith('import ')).join('\n');
      for (final banned in ['../data/', 'sqflite', 'upload_queue', 'package:http']) {
        expect(imports, isNot(contains(banned)), reason: f);
      }
    }
  });

  // The daybook's directory is Android's internal files dir (domain "file").
  test('backup and device transfer take no files', () {
    expect(File('android/app/src/main/AndroidManifest.xml').readAsStringSync(),
        contains('android:allowBackup="false"'));
    final rules = File('android/app/src/main/res/xml/data_extraction_rules.xml').readAsStringSync();
    for (final section in ['cloud-backup', 'device-transfer']) {
      final body = rules.split('<$section>')[1].split('</$section>').first;
      expect(body, contains('<exclude domain="file" />'), reason: section);
      expect(body, isNot(contains('<include')), reason: section);
    }
  });
}

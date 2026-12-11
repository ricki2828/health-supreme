// Run by the CI "goldens" job: the activity timeline.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/activities.dart';
import 'package:openstrap_edge/hs/activity_screen.dart';
import 'package:openstrap_edge/ui2/theme.dart';

import '../support/bundled_fonts.dart';

class _None implements HsSessionSource {
  @override
  Future<List<Map<String, dynamic>>> since(DateTime from) async => [];
}

class _Rows implements HsSessionSource {
  @override
  Future<List<Map<String, dynamic>>> since(DateTime from) async => [
    for (final (days, type, strain) in [
      (1, 'hockey', 16.4),
      (3, 'walking', 4.2),
    ])
      {
        'status': 'done',
        'start_ts':
            DateTime(2026, 11, 24 - days, 11).millisecondsSinceEpoch ~/ 1000,
        'end_ts':
            DateTime(2026, 11, 24 - days, 12, 18).millisecondsSinceEpoch ~/
            1000,
        'type': type,
        'strain': strain,
      },
  ];
}

void main() {
  setUpAll(loadFonts);

  for (final (name, size, scale) in [
    ('activity_empty', const Size(412, 915), 1.0),
    ('activity_empty_360', const Size(360, 800), 1.0),
    ('activity_empty_360_x13', const Size(360, 800), 1.3),
  ]) {
    testWidgets(name, (t) async {
      t.view.physicalSize = size * 2;
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      final model = HsActivities(
        host: null,
        strap: _None(),
        now: () => DateTime(2026, 11, 24, 20),
      );
      await t.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildTheme(Brightness.light),
          builder: (c, child) => MediaQuery(
            data: MediaQuery.of(c)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: HsActivityScreen(model: model),
        ),
      );
      await t.pumpAndSettle();
      await t.runAsync(
        () => precacheImage(
          const AssetImage('assets/art/health_cloud_rest.webp'),
          t.element(find.byType(Scaffold)),
        ),
      );
      await t.pumpAndSettle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/$name.png'),
      );
    });
  }

  for (final scale in [1.0, 1.3]) {
    final suffix = scale == 1 ? '' : '_x13';
    testWidgets('timeline$suffix', (t) async {
      t.view.physicalSize = const Size(412 * 2, 915 * 2);
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      final model = HsActivities(
        host: null,
        strap: _Rows(),
        now: () => DateTime(2026, 11, 24, 20),
      );
      await t.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildTheme(Brightness.light),
          builder: (c, child) => MediaQuery(
            data: MediaQuery.of(c)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: HsActivityScreen(model: model),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('LOAD, LAST 7 DAYS'), findsOneWidget);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/activity$suffix.png'),
      );
    });
  }
}

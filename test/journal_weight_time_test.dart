// A weight typed in the journal carries the time it was typed: without one, or
// with the old one, an earlier scale reading of the day would stand over the
// correction.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/journal_fields.dart';
import 'package:openstrap_edge/data/local_repository.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/ui2/screens/journal_compose.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Repo extends LocalRepository {
  Map<String, JournalMetricValue> metrics = {
    'weight_kg': const JournalMetricValue(73, atMinuteOfDay: 1),
  };

  @override
  Future<List<JournalFieldSpec>> getJournalFields() async => [
    ...kJournalFields.where((f) => f.key == 'weight_kg'),
  ];
  @override
  Future<Map<String, JournalMetricValue>> getJournalMetrics(String _) async => {
    ...metrics,
  };
  @override
  Future<void> postJournalMetrics(
    String _,
    Map<String, JournalMetricValue> values,
  ) async => metrics = {...values};
  @override
  Future<List<Map<String, dynamic>>> getJournal({String range = '30d'}) async =>
      const [];
  @override
  Future<void> postJournal(String _, List<String> t, String note) async {}
}

void main() {
  late int told;
  Future<JournalMetricValue> save(WidgetTester t, List<String> typed) async {
    SharedPreferences.setMockInitialValues({});
    t.view.physicalSize = const Size(390 * 3, 2400 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final app = AppState.forTesting();
    addTearDown(app.dispose);
    final before = app.insightsRevision.value;
    final repo = _Repo();
    app.repo = repo;
    await t.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.light),
        home: ChangeNotifierProvider<AppState>.value(
          value: app,
          child: const Scaffold(body: JournalCompose()),
        ),
      ),
    );
    await t.pumpAndSettle();
    for (final text in typed) {
      await t.tap(find.text('Change'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(EditableText).last, text);
      await t.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.textContaining(
            RegExp(r'^save$', caseSensitive: false),
          ),
        ),
      );
      await t.pumpAndSettle();
    }
    // The Ledger look, on in the shipped build, writes its buttons in capitals.
    await t.tap(
      find.textContaining(RegExp(r'^save$', caseSensitive: false)).first,
    );
    await t.pumpAndSettle();
    told = app.insightsRevision.value - before;
    return repo.metrics['weight_kg']!;
  }

  testWidgets('a correction carries the time it was made', (t) async {
    int minute() => DateTime.now().hour * 60 + DateTime.now().minute;
    final before = minute();
    final w = await save(t, ['72']);
    expect(w.value, 72);
    // Or the card on Health would go on showing the old one.
    expect(told, 1);
    expect(w.atMinuteOfDay, anyOf(before, minute()));
  });

  testWidgets('put back as it was, it keeps its own time', (t) async {
    expect(
      await save(t, ['72', '73']),
      const JournalMetricValue(73, atMinuteOfDay: 1),
    );
    expect(told, 0);
  });
}

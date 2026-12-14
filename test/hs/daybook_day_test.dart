// The Daybook opened from a past day writes about that day, not today.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs/daybook.dart';
import 'package:openstrap_edge/hs/daybook_screen.dart';
import 'package:openstrap_edge/ui2/theme.dart';

/// In memory: real file reads do not finish under the test's clock.
class _Book extends HsDaybook {
  _Book(Map<String, String> first) : super(Directory('unused')) {
    notes.addAll(first);
  }

  @override
  Future<void> load() async {}

  @override
  Future<void> save(String day, String text) async => notes[day] = text.trim();
}

void main() {
  Future<_Book> open(WidgetTester t, String? day) async {
    final book = _Book({'2026-11-24': 'Today stays.'});
    await t.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.light),
        home: HsDaybookScreen(
          book: book,
          day: day,
          now: () => DateTime(2026, 11, 24, 20),
        ),
      ),
    );
    await t.pumpAndSettle();
    return book;
  }

  testWidgets('a past day without a note is written under its own date', (
    t,
  ) async {
    final book = await open(t, '2026-11-22');
    expect(t.widget<TextField>(find.byType(TextField)).controller!.text, '');
    await t.enterText(find.byType(TextField), 'Late dinner');
    await t.tap(find.byType(FilledButton));
    await t.pumpAndSettle();
    expect(book.notes, {
      '2026-11-24': 'Today stays.',
      '2026-11-22': 'Late dinner',
    });
  });

  testWidgets('with no day it is today', (t) async {
    await open(t, null);
    expect(
      t.widget<TextField>(find.byType(TextField)).controller!.text,
      'Today stays.',
    );
  });
}

// Icons are the Lanes kit's (packages/supreme_kit). What still names another
// set is counted here and may only go down: a count above its number fails.
// After removing some, lower the number.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Most of the LucideIcons left are values KitIcon already draws as Lanes; the
/// rest have no drawing yet (see laneIcons in lib/ui2/kit_icon.dart).
const _limits = {'LucideIcons.': 851, 'Icons.': 0, 'Icon(': 4, 'LaneIcon(': 0};

final _patterns = {
  'LucideIcons.': RegExp(r'\bLucideIcons\.\w'),
  'Icons.': RegExp(r'\bIcons\.\w'),
  'Icon(': RegExp(r'(?<![\w.])Icon\('),
  // LaneGlyph and KitIcon draw it at the old glyph's optical size.
  'LaneIcon(': RegExp(r'\bLaneIcon\('),
};

/// The map itself, and the one place that falls back to a plain Icon.
const _exempt = 'lib/ui2/kit_icon.dart';

int _count(RegExp pattern, String source) => pattern
    .allMatches(source.replaceAll(RegExp(r'^\s*//.*$', multiLine: true), ''))
    .length;

void main() {
  test('the counter sees code, not comments or the kit\'s own names', () {
    final icons = _patterns['Icons.']!, drawn = _patterns['Icon(']!;
    expect(_count(icons, 'Icon(Icons.add);\n  // Icons.add\n'), 1);
    expect(_count(icons, 'LaneIcon(LaneIcons.plus); LucideIcons.x'), 0);
    expect(_count(drawn, 'Icon(a); LaneIcon(b); KitIcon(c)'), 1);
  });

  for (final MapEntry(key: name, value: limit) in _limits.entries) {
    test('$name outside the kit: $limit at most', () {
      final found = <String, int>{};
      var files = 0;
      for (final file in Directory('lib').listSync(recursive: true)) {
        if (file is! File || !file.path.endsWith('.dart')) continue;
        if (file.path == _exempt) continue;
        files++;
        final n = _count(_patterns[name]!, file.readAsStringSync());
        if (n > 0) found[file.path] = n;
      }
      expect(files, greaterThan(100), reason: 'found the code');
      expect(
        found.values.fold(0, (a, b) => a + b),
        lessThanOrEqualTo(limit),
        reason: 'Use LaneGlyph, or KitIcon for a glyph the kit lacks. '
            'Where they are: $found',
      );
    });
  }
}

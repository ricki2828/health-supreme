// The zone colour's rules that need no screen: the hold, the announcement gap,
// and the contrast of every text colour on every zone colour. Synthetic only.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/hs_zone_colors.dart';
import 'package:openstrap_edge/ui2/theme.dart';

void main() {
  final t0 = DateTime(2026, 10, 1, 8);
  DateTime at(int s) => t0.add(Duration(seconds: s));

  group('ZoneHold', () {
    test('the five colours are the Ledger ramp', () {
      expect(
        kHsZoneColors.map((c) => c.toARGB32().toRadixString(16)).toList(),
        ['ff2f6db5', 'ff2e9e5b', 'ffbe8500', 'ffe86a1c', 'ffd6283b'],
      );
    });

    test('a zone touched for 2 s changes nothing, held for 3 s it does', () {
      final h = ZoneHold();
      expect(h.update(at(0), hr: 120, zone: 2), isNull);
      expect(h.update(at(2), hr: 120, zone: 2), isNull, reason: '2 s');
      expect(h.update(at(3), hr: 120, zone: 2), 2, reason: '3 s');
      // Zone 3 touched for 2 s, back to 2: still 2, and the clock restarts.
      expect(h.update(at(4), hr: 140, zone: 3), 2);
      expect(h.update(at(6), hr: 140, zone: 3), 2);
      expect(h.update(at(7), hr: 120, zone: 2), 2);
      expect(h.update(at(8), hr: 140, zone: 3), 2, reason: 'restarted at 8');
      expect(h.update(at(10), hr: 140, zone: 3), 2);
      expect(h.update(at(11), hr: 140, zone: 3), 3);
    });

    test('no heart rate, a stale one or no zone is plain at once', () {
      final h = ZoneHold()..update(at(0), hr: 150, zone: 4);
      h.update(at(3), hr: 150, zone: 4);
      expect(h.shown, 4);
      expect(h.update(at(4), hr: null, zone: 4), isNull);
      h.update(at(5), hr: 150, zone: 4);
      h.update(at(8), hr: 150, zone: 4);
      expect(h.shown, 4);
      expect(h.update(at(9), hr: 150, zone: null), isNull);
      expect(h.update(at(10), hr: 150, zone: 0), isNull);
      expect(h.update(at(11), hr: 150, zone: 6), isNull);
    });

    test('after a drop the first fresh reading waits 3 s, as at the start', () {
      final h = ZoneHold();
      h.update(at(0), hr: 150, zone: 4);
      h.update(at(3), hr: 150, zone: 4);
      h.update(at(4), hr: null, zone: null);
      expect(h.update(at(5), hr: 150, zone: 4), isNull);
      expect(h.update(at(7), hr: 150, zone: 4), isNull);
      expect(h.update(at(8), hr: 150, zone: 4), 4);
    });
  });

  test('zone changes are spoken at most once every 30 s', () {
    final a = ZoneAnnouncer();
    expect(a.shouldSpeak(at(0), 2), isTrue);
    expect(a.shouldSpeak(at(5), 3), isFalse);
    expect(a.shouldSpeak(at(29), 3), isFalse);
    expect(a.shouldSpeak(at(30), 3), isTrue);
    expect(a.shouldSpeak(at(31), 3), isFalse, reason: 'same zone');
    expect(a.shouldSpeak(at(70), null), isFalse);
  });

  group('contrast', () {
    for (var z = 1; z <= 5; z++) {
      final bg = kHsZoneColors[z - 1];
      test('zone $z: small text clears 4.5:1, big text 3:1', () {
        expect(P.contrast(hsZoneSmallInk(z), bg), greaterThanOrEqualTo(4.5));
        expect(P.contrast(hsZoneBigInk(z), bg), greaterThanOrEqualTo(3.0));
      });
      test('zone $z: skinned surfaces keep the small ink at 4.5:1', () {
        final p = P(false, supreme: true, zone: z);
        expect(p.bg, bg);
        for (final ink in [
          p.ink,
          p.ink2,
          p.ink3,
          p.on(const Color(0xFFD6283B)),
        ]) {
          expect(P.contrast(ink, bg), greaterThanOrEqualTo(4.5));
          // Over a translucent card the ink must still clear 4.5.
          final card = Color.alphaBlend(p.card, bg);
          expect(P.contrast(ink, card), greaterThanOrEqualTo(4.5));
          // The route pill and the pool chips: wash behind, solved ink on it.
          final wash = Color.alphaBlend(p.wash(const Color(0xFF2E9E5B)), bg);
          expect(P.contrast(p.on(const Color(0xFF2E9E5B)), wash),
              greaterThanOrEqualTo(4.5));
          final card2 = Color.alphaBlend(p.card2, bg);
          expect(P.contrast(ink, card2), greaterThanOrEqualTo(4.5));
        }
        expect(P.contrast(p.big, bg), greaterThanOrEqualTo(3.0));
        // Pause, stop and the round buttons: the pale pill, its own ink.
        final pill = Color.alphaBlend(p.pill, bg);
        expect(P.contrast(p.onPill, pill), greaterThanOrEqualTo(4.5),
            reason: 'ink on the pill in zone $z');
        // The plain screen's pill and ink are the usual card and ink.
        final plain = P(false, supreme: true);
        expect(plain.onPill, plain.ink);
        expect(plain.pill, plain.card2);
        // Filled buttons: white on the dark fill.
        expect(
          P.contrast(p.inkOnFill, p.fill(const Color(0xFF2E9E5B))),
          greaterThanOrEqualTo(4.5),
        );
      });
    }

    test('ink is not used for small text on zone 5 (3.75:1) or zone 1', () {
      expect(P.contrast(kHsZoneInk, kHsZoneColors[4]), lessThan(4.5));
      expect(P.contrast(kHsZoneInk, kHsZoneColors[0]), lessThan(4.5));
      expect(hsZoneSmallInk(5), kHsZoneWhite);
      expect(hsZoneSmallInk(1), kHsZoneWhite);
      expect(hsZoneBigInk(5), kHsZoneInk);
    });

    test('print the figures', () {
      for (var z = 1; z <= 5; z++) {
        // ignore: avoid_print
        print(
          'zone $z small ${P.contrast(hsZoneSmallInk(z), kHsZoneColors[z - 1]).toStringAsFixed(2)} '
          'big ${P.contrast(hsZoneBigInk(z), kHsZoneColors[z - 1]).toStringAsFixed(2)}',
        );
      }
    });
  });
}

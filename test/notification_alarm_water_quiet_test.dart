import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/notify/notification_center.dart';
import 'package:openstrap_edge/notify/notification_event.dart';
import 'package:openstrap_edge/notify/notification_prefs.dart';

void main() {
  group('alarm not confirmed cannot be dropped', () {
    final e = NotificationCenter.alarmLatchFailedEvent(1750000000, '2026-06-27');

    test('with Band alerts off', () {
      const p = NotificationPrefs(deviceEnabled: false, quietEnabled: false);
      expect(p.shouldFireOs(e, 12 * 60), isTrue);
    });
    test('in quiet hours without the critical override', () {
      const p = NotificationPrefs(criticalOverridesQuiet: false);
      expect(p.shouldFireOs(e, 2 * 60), isTrue);
    });
    test('with the reminders switch off', () {
      const p = NotificationPrefs(remindersEnabled: false, quietEnabled: false);
      expect(p.shouldFireOs(e, 12 * 60), isTrue);
    });
    test('an ordinary band alert still obeys Band alerts off', () {
      const p = NotificationPrefs(deviceEnabled: false, quietEnabled: false);
      const other = NotificationEvent(
        dedupeKey: '2026-06-27:battery',
        category: NotifCategory.device,
        priority: NotifPriority.critical,
        title: 't',
        body: 'b',
        date: '2026-06-27',
      );
      expect(p.shouldFireOs(other, 12 * 60), isFalse);
    });
  });

  // AppState needs the whole plugin stack, so this pins the call site by source
  // (as alarm_test.dart does): the alert must be the event tested above.
  test('AppState emits the alarm-class event, not one of its own', () {
    final src = File('lib/state/app_state.dart').readAsStringSync();
    final start = src.indexOf('Future<void> _notifyAlarmLatchFailed(');
    expect(start, isNonNegative);
    final body = src.substring(start, src.indexOf('\n  }', start));
    expect(body,
        contains('NotificationCenter.alarmLatchFailedEvent(epoch, todayLabel())'));
    expect(body, isNot(contains('NotificationEvent(')));
  });

  group('water slots stay out of quiet hours', () {
    NotificationPrefs prefs(int start, int end) => NotificationPrefs(
          waterEnabled: true,
          waterIntervalMin: 120,
          quietStartMin: start,
          quietEndMin: end,
        );

    test('non-wrapping window: no slot inside it', () {
      final p = prefs(30, 9 * 60); // 00:30-09:00
      final s = NotificationCenter.waterSlotMinutes(p);
      expect(s, isNot(contains(8 * 60)));
      expect(s.where(p.inQuietHours), isEmpty);
      expect(s, isNotEmpty);
    });
    test('quiet hours covering the whole day window: nothing', () {
      expect(NotificationCenter.waterSlotMinutes(prefs(7 * 60, 23 * 60)),
          isEmpty);
    });
    test('wrapping window is unchanged', () {
      final s = NotificationCenter.waterSlotMinutes(prefs(22 * 60, 7 * 60));
      expect(s.first, 7 * 60);
      expect(s.last, 21 * 60);
    });
    test('empty window (start == end) keeps the day default', () {
      final s = NotificationCenter.waterSlotMinutes(prefs(9 * 60, 9 * 60));
      expect(s.first, 8 * 60);
    });
  });
}

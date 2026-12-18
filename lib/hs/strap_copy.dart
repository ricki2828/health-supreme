// An accepted detection that Run or Gym had already recorded: ask, and on yes
// remove the workout and the one health-store record written for it.
library;

import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/material.dart';

import '../data/db.dart';
import 'activity_changed.dart';
import 'sibling_reconcile.dart';
import '../health/health_export.dart';
import '../ui2/ui2.dart';

/// Deletes the local workout, then its exercise session in the health store.
/// On Android that is the only record written per workout; heart rate, steps
/// and energy are the day's own and are left alone. The store only lets an app
/// delete what it wrote, and does nothing while Health sync is off.
///
/// The window is the saved row's own to the second, as the record was written;
/// the list rounds to whole minutes.
Future<void> hsRemoveStrapCopy(
  String id, {
  required Future<void> Function(String id) deleteLocal,
}) async {
  Map<String, dynamic>? row;
  try {
    row = await LocalDb.session(id);
  } catch (_) {
    // The removal still happens; only the health record is left.
  }
  final start = (row?['start_ts'] as num?)?.toInt();
  final end = (row?['end_ts'] as num?)?.toInt();
  await deleteLocal(id);
  if (start == null || end == null) return;
  try {
    // The delete is by time range, so it is skipped where another of our
    // workouts would lose its record with it.
    final others = await (await LocalDb.instance).query(
      'sessions',
      columns: ['id'],
      where: 'id != ? AND start_ts < ? AND (end_ts IS NULL OR end_ts > ?)',
      whereArgs: [id, end, start],
      limit: 1,
    );
    if (others.isEmpty) await HealthExporter.deleteWorkoutWindow(start, end);
  } catch (_) {
    // The workout is gone; a leftover health record is not worth an alarm.
  }
}

class HsDoubleCard extends StatelessWidget {
  const HsDoubleCard({super.key, required this.onRemove, required this.onKeep});
  final VoidCallback onRemove, onKeep;

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    return Surface(
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Looks like a double', style: F.body.copyWith(color: p.ink, fontWeight: FontWeight.w600)),
        const SizedBox(height: S.x1),
        Text('You also saved this as a strap workout.', style: F.cap.copyWith(color: p.ink3, height: 1.5)),
        const SizedBox(height: S.x3),
        BigButton('Remove strap copy', soft: true, onTap: onRemove),
        const SizedBox(height: S.x2),
        BigButton('Keep both', soft: true, onTap: onKeep),
      ]),
    );
  }
}

/// Hidden-copy notices the person has dismissed (ids).
const String kHsHiddenAckPref = 'hs_hidden_ack';

Future<Set<String>> hsDismissedHidden() async =>
    {...?(await SharedPreferences.getInstance()).getStringList(kHsHiddenAckPref)};

Future<void> hsDismissHidden(String id) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setStringList(kHsHiddenAckPref, {...?prefs.getStringList(kHsHiddenAckPref), id}.toList());
}

/// Shows a hidden workout again, and no later pass hides it: the choice is kept
/// on the session itself ([hsKeepSessionBoth]), so it also survives a restore.
Future<void> hsShowHidden(String id) async {
  await hsKeepSessionBoth(await LocalDb.instance, id);
  hsActivityChanged.value++;
}

/// A strap workout hidden because Run or Gym recorded the same time.
class HsHiddenCard extends StatelessWidget {
  const HsHiddenCard({super.key, required this.onShow, this.start, this.onDismiss});
  final VoidCallback onShow;

  /// Which workout (shown as day and time), and a way to say "fine, leave it".
  final DateTime? start;
  final VoidCallback? onDismiss;

  static String when(DateTime t) {
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    String two(int n) => n.toString().padLeft(2, '0');
    return '${days[t.weekday - 1]} ${two(t.hour)}:${two(t.minute)}';
  }

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    return Surface(
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(start == null ? 'Hid a duplicate' : 'Hid a duplicate · ${when(start!)}', style: F.body.copyWith(color: p.ink, fontWeight: FontWeight.w600)),
        const SizedBox(height: S.x1),
        Text('Run or Gym recorded this workout, so your strap\'s copy is hidden. Its heart rate is kept.',
            style: F.cap.copyWith(color: p.ink3, height: 1.5)),
        const SizedBox(height: S.x3),
        BigButton('Show it again', soft: true, onTap: onShow),
        if (onDismiss != null) ...[
          const SizedBox(height: S.x2),
          BigButton('Got it', soft: true, onTap: onDismiss!),
        ],
      ]),
    );
  }
}

/// A workout you logged yourself, over a session Run or Gym recorded.
class HsManualCard extends StatelessWidget {
  const HsManualCard({super.key, required this.onRemove, required this.onKeep, this.start});
  final VoidCallback onRemove, onKeep;

  /// Which workout ("Remove mine" deletes it).
  final DateTime? start;

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    return Surface(
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(start == null ? 'Run or Gym has this one too' : 'Run or Gym has this one too · ${HsHiddenCard.when(start!)}', style: F.body.copyWith(color: p.ink, fontWeight: FontWeight.w600)),
        const SizedBox(height: S.x1),
        Text('You logged a workout at the same time. Both are still counted.',
            style: F.cap.copyWith(color: p.ink3, height: 1.5)),
        const SizedBox(height: S.x3),
        BigButton('Remove mine', soft: true, onTap: onRemove),
        const SizedBox(height: S.x2),
        BigButton('Keep both', soft: true, onTap: onKeep),
      ]),
    );
  }
}

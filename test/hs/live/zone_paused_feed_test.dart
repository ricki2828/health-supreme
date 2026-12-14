// A paused session keeps showing the heart rate it has NOW, in its zone.
// The tick stops setting `currentHr` while paused (nothing is counted), so the
// live feed must take the zone from the reading itself. Synthetic data only.
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_analytics/onehz.dart' as ana;
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/state/prefs.dart';
import 'package:openstrap_edge/ui2/activity/catalogue.dart';
import 'package:openstrap_edge/ui2/activity/live.dart';
import 'package:openstrap_edge/ui2/screens/workout_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'paused: the number and zone follow the reading; nothing is counted',
    () async {
      SharedPreferences.setMockInitialValues({});
      await Prefs.ensureLoaded();
      final app = AppState.forTesting();
      addTearDown(app.dispose);
      addTearDown(LiveDraft.clear);
      int now() => DateTime.now().millisecondsSinceEpoch;
      void reading(int? hr, {int ageMs = 0}) {
        app.device.connection = 'connected';
        app.device.liveHr = hr;
        app.device.liveHrAt = hr == null ? null : now() - ageMs;
      }

      final w = LiveWorkoutState(
        startTime: DateTime.now().subtract(const Duration(minutes: 5)),
        targetKcal: 300,
        workoutId: 'w1',
        type: 'run',
        zoneSet: ana.HeartRateZones.zonesFromMaxHr(190),
      );
      app.activeWorkout = w;
      final draft = LiveDraft.begin(activityByName('running')!);

      // Earlier, unpaused readings: something has been counted, so "nothing
      // is added while paused" below is a real check and not 0 == 0.
      for (var i = 0; i < 5; i++) {
        reading(140);
        app.debugTickWorkout();
      }
      expect(w.zoneSeconds.fold<num>(0, (a, b) => a + b), greaterThan(0));
      draft.setPaused(true);

      reading(163);
      app.debugTickWorkout();
      final z163 = w.zoneSet!.zoneNumber(163.0);
      expect(z163, greaterThan(0));
      var f = liveFeedOf(app);
      expect(f.hr, 163);
      expect(f.zone, z163);

      final zonesBefore = List.of(w.zoneSeconds);
      final strainBefore = w.strain;
      final kcalBefore = w.caloriesOrNull;

      reading(125);
      app.debugTickWorkout();
      f = liveFeedOf(app);
      final z125 = w.zoneSet!.zoneNumber(125.0);
      expect(f.hr, 125, reason: 'the number follows while paused');
      expect(f.zone, z125, reason: 'and so does the zone');
      expect(z125, isNot(z163));

      expect(w.zoneSeconds, zonesBefore, reason: 'nothing added to zone time');
      expect(w.strain, strainBefore);
      expect(w.caloriesOrNull, kcalBefore);

      // The strap lost during the pause: plain after the same age limit.
      reading(125, ageMs: 60 * 1000);
      f = liveFeedOf(app);
      expect(f.hr, isNull);
      expect(f.zone, isNull);
    },
  );
}

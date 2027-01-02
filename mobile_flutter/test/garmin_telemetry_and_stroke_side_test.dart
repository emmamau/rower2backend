import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/features/race/models/live_racer_metric.dart';
import 'package:rower_race_mobile/features/race/widgets/stroke_animation_controller.dart';

void main() {
  group('Garmin watch telemetry & stroke alternation', () {
    test('stepStrokeCycle never double-flips sideIndex when progress wraps before strokeCount packet arrives', () {
      var cycle = const StrokeCycleState(progress: 0.96, sideIndex: 0, lastStrokeCount: 0);

      // Frame wraps progress past 1.0 at 30 SPM (2.0s cycle -> dt=0.05s advances 0.025, two frames wrap)
      cycle = stepStrokeCycle(
        current: cycle,
        spm: 30,
        watts: 180,
        isActive: true,
        dt: 0.05,
        strokeCount: 0,
      );
      cycle = stepStrokeCycle(
        current: cycle,
        spm: 30,
        watts: 180,
        isActive: true,
        dt: 0.05,
        strokeCount: 0,
      );
      expect(cycle.sideIndex, 1);

      // Delayed telemetry packet for stroke 1 arrives right after wrap:
      // sideIndex must stay 1 (not double-flip back to 0)
      cycle = stepStrokeCycle(
        current: cycle,
        spm: 30,
        watts: 180,
        isActive: true,
        dt: 0.016,
        strokeCount: 1,
      );
      expect(cycle.sideIndex, 1);

      // Stroke 2 arrives -> switches cleanly to side 0
      cycle = stepStrokeCycle(
        current: cycle,
        spm: 30,
        watts: 180,
        isActive: true,
        dt: 0.016,
        strokeCount: 2,
      );
      expect(cycle.sideIndex, 0);
    });

    test('stepStrokeCycle alternates sides smoothly in continuous SPM mode (Garmin watch)', () {
      var cycle = const StrokeCycleState();
      final seenSides = <int>{};

      // Simulate 4 seconds at 24 SPM (2.5s/stroke) with dt=0.05s
      for (int i = 0; i < 80; i++) {
        cycle = stepStrokeCycle(
          current: cycle,
          spm: 24,
          watts: 170,
          isActive: true,
          dt: 0.05,
          strokeCount: null,
        );
        seenSides.add(cycle.sideIndex);
      }

      expect(seenSides, containsAll([0, 1]));
    });

    test('LiveRacerMetric.fromMap parses HTTP leaderboard fallback fields including lastHeartRate', () {
      final racer = LiveRacerMetric.fromMap({
        'userId': 'u1',
        'userName': 'Manu',
        'lane': 1,
        'netDistance': 420.5,
        'lastPower': 215,
        'lastStrokeRate': 26.0,
        'lastPace': 116,
        'lastHeartRate': 148,
        'status': 'in_progress',
      });

      expect(racer.dist, 421);
      expect(racer.watts, 215);
      expect(racer.spm, 26.0);
      expect(racer.split, 116);
      expect(racer.heartRate, 148);
    });
  });
}

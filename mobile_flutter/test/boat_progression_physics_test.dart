import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/features/race/widgets/boat_progression_physics.dart';

void main() {
  group('computeFtmsTargetSpeedMs', () {
    test('returns 0 for finished, completed, or abandoned status', () {
      expect(
        computeFtmsTargetSpeedMs(
          watts: 200,
          split: 120,
          spm: 28,
          speedMs: 4.2,
          status: 'finished',
          isBot: false,
        ),
        0.0,
      );
      expect(
        computeFtmsTargetSpeedMs(
          watts: 200,
          split: 120,
          spm: 28,
          speedMs: 4.2,
          status: 'abandoned',
          isBot: false,
        ),
        0.0,
      );
    });

    test('prefers valid speedMs over watts and split', () {
      expect(
        computeFtmsTargetSpeedMs(
          watts: 200,
          split: 120,
          spm: 28,
          speedMs: 4.5,
          status: 'in_progress',
          isBot: false,
        ),
        4.5,
      );
    });

    test('computes speed from watts when speedMs is absent', () {
      final speed = computeFtmsTargetSpeedMs(
        watts: 224, // (224 / 2.8)^(1/3) = 80^(1/3) ~ 4.3089
        split: 120,
        spm: 26,
        status: 'in_progress',
        isBot: false,
      );
      expect(speed, closeTo(4.3089, 0.01));
    });
  });

  group('smoothExp', () {
    test('is frame-rate independent', () {
      final singleStep = smoothExp(0.0, 10.0, 0.032, 6.5);
      final half1 = smoothExp(0.0, 10.0, 0.016, 6.5);
      final half2 = smoothExp(half1, 10.0, 0.016, 6.5);
      expect(half2, closeTo(singleStep, 1e-9));
    });
  });

  group('stepBoatProgression', () {
    test('advances monotonically and smoothly between discrete packets', () {
      var dist = 100.0;
      var speed = 4.0;
      const packetDist = 100.0;

      // Simulate 30 frames (0.5s) at 60 FPS with no new packet
      final deltas = <double>[];
      for (int i = 0; i < 30; i++) {
        final step = stepBoatProgression(
          currentDisplayDist: dist,
          targetPacketDist: packetDist,
          currentSpeedMs: speed,
          targetSpeedMs: 4.0,
          watts: 180,
          splitSec: 125,
          spm: 26,
          status: 'in_progress',
          isBot: false,
          isRaceActive: true,
          targetRaceDistance: 2000.0,
          timeSincePacketSec: i * (1.0 / 60.0),
          dt: 1.0 / 60.0,
        );
        expect(step.displayDist, greaterThanOrEqualTo(dist));
        deltas.add(step.displayDist - dist);
        dist = step.displayDist;
        speed = step.currentSpeedMs;
      }

      // Should advance ~2.0m over 0.5s at ~4 m/s
      expect(dist, closeTo(102.0, 0.2));
      // Frame-to-frame deltas should be smooth (no sudden stall)
      expect(deltas.last, greaterThan(0.05));
    });

    test('never moves backward even if displayDist is ahead of packetDist', () {
      final step = stepBoatProgression(
        currentDisplayDist: 105.0,
        targetPacketDist: 100.0,
        currentSpeedMs: 4.0,
        targetSpeedMs: 0.0,
        watts: 0,
        splitSec: 120,
        spm: 0,
        status: 'in_progress',
        isBot: false,
        isRaceActive: true,
        targetRaceDistance: 2000.0,
        timeSincePacketSec: 1.0,
        dt: 0.016,
      );
      expect(step.displayDist, greaterThanOrEqualTo(105.0));
    });

    test('decelerates smoothly after 4s of packet silence', () {
      var speed = 4.5;
      var dist = 200.0;
      for (int i = 0; i < 60; i++) {
        final step = stepBoatProgression(
          currentDisplayDist: dist,
          targetPacketDist: 200.0,
          currentSpeedMs: speed,
          targetSpeedMs: 4.5,
          watts: 220,
          splitSec: 115,
          spm: 28,
          status: 'in_progress',
          isBot: false,
          isRaceActive: true,
          targetRaceDistance: 2000.0,
          timeSincePacketSec: 5.5 + i * 0.016,
          dt: 0.016,
        );
        dist = step.displayDist;
        speed = step.currentSpeedMs;
      }
      expect(speed, lessThan(2.5));
    });

    test('caps pre-finish distance until packet confirms finish', () {
      final step = stepBoatProgression(
        currentDisplayDist: 1999.9,
        targetPacketDist: 1999.0,
        currentSpeedMs: 4.5,
        targetSpeedMs: 4.5,
        watts: 220,
        splitSec: 115,
        spm: 28,
        status: 'in_progress',
        isBot: false,
        isRaceActive: true,
        targetRaceDistance: 2000.0,
        timeSincePacketSec: 0.5,
        dt: 0.05,
      );
      expect(step.displayDist, lessThanOrEqualTo(1999.8));
    });
  });
}

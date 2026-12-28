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

    test('reconciles smoothly toward server distance if displayDist overshot packetDist', () {
      var dist = 105.0;
      var speed = 4.0;
      for (int i = 0; i < 120; i++) {
        final step = stepBoatProgression(
          currentDisplayDist: dist,
          targetPacketDist: 100.0,
          currentSpeedMs: speed,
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
        dist = step.displayDist;
        speed = step.currentSpeedMs;
      }
      expect(dist, lessThan(105.0));
      expect(dist, closeTo(100.0, 0.5));
    });

    test('two clients with different network latencies converge to bounded gap', () {
      // Client A: 50ms latency, Client B: 450ms latency + dropped packet
      var distA = 0.0;
      var speedA = 0.0;
      var distB = 0.0;
      var speedB = 0.0;
      const serverSpeed = 4.0;

      for (int sec = 1; sec <= 20; sec++) {
        final serverDist = sec * serverSpeed;
        // Client A receives every tick; Client B drops tick 5 and 12
        final packetDistB = (sec == 5 || sec == 12) ? (sec - 1) * serverSpeed : serverDist;
        final ageA = 0.05;
        final ageB = (sec == 5 || sec == 12) ? 1.45 : 0.45;

        for (int f = 0; f < 60; f++) {
          final stepA = stepBoatProgression(
            currentDisplayDist: distA,
            targetPacketDist: serverDist,
            currentSpeedMs: speedA,
            targetSpeedMs: serverSpeed,
            watts: 180,
            splitSec: 125,
            spm: 26,
            status: 'in_progress',
            isBot: false,
            isRaceActive: true,
            targetRaceDistance: 2000.0,
            timeSincePacketSec: ageA + f * (1.0 / 60.0),
            dt: 1.0 / 60.0,
          );
          distA = stepA.displayDist;
          speedA = stepA.currentSpeedMs;

          final stepB = stepBoatProgression(
            currentDisplayDist: distB,
            targetPacketDist: packetDistB,
            currentSpeedMs: speedB,
            targetSpeedMs: serverSpeed,
            watts: 180,
            splitSec: 125,
            spm: 26,
            status: 'in_progress',
            isBot: false,
            isRaceActive: true,
            targetRaceDistance: 2000.0,
            timeSincePacketSec: ageB + f * (1.0 / 60.0),
            dt: 1.0 / 60.0,
          );
          distB = stepB.displayDist;
          speedB = stepB.currentSpeedMs;
        }
        expect((distA - distB).abs(), lessThan(5.0));
      }
      expect((distA - 80.0).abs(), lessThan(5.0));
      expect((distB - 80.0).abs(), lessThan(5.0));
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

    test('locks immediately at exact targetRaceDistance with 0 speed on finished status', () {
      final step = stepBoatProgression(
        currentDisplayDist: 1996.4,
        targetPacketDist: 1998.0,
        currentSpeedMs: 4.3,
        targetSpeedMs: 4.3,
        watts: 215,
        splitSec: 116,
        spm: 27,
        status: 'finished',
        isBot: false,
        isRaceActive: true,
        targetRaceDistance: 2000.0,
        timeSincePacketSec: 0.2,
        dt: 0.016,
      );
      expect(step.displayDist, 2000.0);
      expect(step.currentSpeedMs, 0.0);
    });

    test('coasts smoothly with natural deceleration near finish line when watch stops emitting, without crossing until API confirms', () {
      var dist = 1985.0; // >= 95% of 2000m
      var speed = 4.0;
      const packetDist = 1985.0;

      // Simulate 3.5s of packet silence at 20 FPS
      for (int i = 0; i < 70; i++) {
        final t = i * 0.05;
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
          timeSincePacketSec: t,
          dt: 0.05,
        );
        expect(step.displayDist, greaterThanOrEqualTo(dist));
        expect(step.displayDist, lessThanOrEqualTo(1999.8));
        dist = step.displayDist;
        speed = step.currentSpeedMs;
      }

      // Boat should have coasted beyond the 0.85s cap (~3.4m) while decelerating
      expect(dist, greaterThan(packetDist + 4.0));
      expect(dist, lessThan(2000.0));
      expect(speed, lessThan(4.0));
    });

    test('applies responsive launch boost off 0m and tapers cleanly to 0 at 18m', () {
      // Invariant: must stay strictly at 0m before race starts
      expect(
        computeLaunchBoostFactor(
          currentDisplayDist: 0.0,
          targetSpeedMs: 4.0,
          isRaceActive: false,
          status: 'waiting',
        ),
        0.0,
      );
      expect(
        computeLaunchBoostFactor(
          currentDisplayDist: 0.0,
          targetSpeedMs: 4.0,
          isRaceActive: true,
          status: 'in_progress',
        ),
        1.0,
      );
      expect(
        computeLaunchBoostFactor(
          currentDisplayDist: 9.0,
          targetSpeedMs: 4.0,
          isRaceActive: true,
          status: 'in_progress',
        ),
        closeTo(0.5, 1e-6),
      );
      expect(
        computeLaunchBoostFactor(
          currentDisplayDist: 18.0,
          targetSpeedMs: 4.0,
          isRaceActive: true,
          status: 'in_progress',
        ),
        0.0,
      );

      // Launch from dead stop (0m, 0 m/s) with first stroke packet (4.0 m/s):
      // kayak must reach > 3.5 m/s within 0.25s instead of creeping sluggishly.
      var dist = 0.0;
      var speed = 0.0;
      for (int i = 0; i < 15; i++) {
        final step = stepBoatProgression(
          currentDisplayDist: dist,
          targetPacketDist: 5.0,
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
        dist = step.displayDist;
        speed = step.currentSpeedMs;
      }
      expect(speed, greaterThan(3.5));
      expect(dist, greaterThan(0.8));
    });
  });
}

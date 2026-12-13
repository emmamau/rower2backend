import 'dart:math' as math;
import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/features/race/widgets/regatta_3d_boat_renderer.dart';

void main() {
  group('PaddleTipKinematics', () {
    test('plonge franchement sous la surface au drive et ressort au recovery', () {
      double minYRight = double.infinity;
      double maxYRight = double.negativeInfinity;
      double minYLeft = double.infinity;
      double maxYLeft = double.negativeInfinity;

      for (int i = 0; i < 120; i++) {
        final phase = (i / 120.0) * math.pi * 2.0;
        final tips = computePaddleTips(
          strokePhase: phase,
          bobY: 0.0,
          isAbandoned: false,
        );
        minYRight = math.min(minYRight, tips.tipYRight);
        maxYRight = math.max(maxYRight, tips.tipYRight);
        minYLeft = math.min(minYLeft, tips.tipYLeft);
        maxYLeft = math.max(maxYLeft, tips.tipYLeft);
      }

      expect(minYRight, lessThan(-0.15));
      expect(maxYRight, greaterThan(1.0));
      expect(minYLeft, lessThan(-0.15));
      expect(maxYLeft, greaterThan(1.0));
    });

    test('détecte l immersion opposée entre pale droite et pale gauche', () {
      final rightDrive = computePaddleTips(
        strokePhase: math.pi * 0.5,
        bobY: 0.0,
        isAbandoned: false,
      );
      expect(rightDrive.rightSubmerged, isTrue);
      expect(rightDrive.leftSubmerged, isFalse);

      final leftDrive = computePaddleTips(
        strokePhase: math.pi * 1.5,
        bobY: 0.0,
        isAbandoned: false,
      );
      expect(leftDrive.leftSubmerged, isTrue);
      expect(leftDrive.rightSubmerged, isFalse);
    });
  });

  group('Water Particle Pooling', () {
    test('WaterRippleParticle s active, vieillit et se désactive proprement', () {
      final p = WaterRippleParticle();
      expect(p.active, isFalse);

      p.reset(
        x: 10.0,
        z: 1.5,
        maxAge: 0.8,
        startRadius: 0.14,
        endRadius: 1.0,
        strength: 0.9,
      );
      expect(p.active, isTrue);

      p.step(0.4);
      expect(p.active, isTrue);
      expect(p.age, closeTo(0.4, 1e-6));

      p.step(0.5);
      expect(p.active, isFalse);
    });

    test('SplashDropParticle suit une trajectoire balistique et se désactive à y <= 0', () {
      final d = SplashDropParticle();
      d.reset(
        x: 5.0,
        y: 0.04,
        z: 1.0,
        vx: -0.4,
        vy: 1.8,
        vz: 0.6,
        maxAge: 1.0,
        size: 0.05,
      );
      expect(d.active, isTrue);

      for (int i = 0; i < 60; i++) {
        d.step(0.016);
      }
      expect(d.active, isFalse);
    });
  });
}

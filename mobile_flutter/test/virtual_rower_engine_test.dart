import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/features/ble/services/virtual_rower_engine.dart';

void main() {
  group('VirtualRowerEngine', () {
    test('triggerStroke increases strokeCount and propels kayak forward on tick', () {
      final engine = VirtualRowerEngine();
      final t0 = DateTime(2026, 1, 1, 12, 0, 0);

      engine.triggerStroke(targetWatts: 220, now: t0);
      expect(engine.strokeCount, 1);
      expect(engine.speedMs, greaterThan(2.0));

      final metrics = engine.tick(1.0, now: t0.add(const Duration(seconds: 1)));
      expect(metrics.totalDistance, greaterThanOrEqualTo(2));
      expect(metrics.instantPower, greaterThan(0));
      expect(metrics.isMoving, isTrue);
    });

    test('water drag decelerates speed when no strokes are triggered', () {
      final engine = VirtualRowerEngine();
      final t0 = DateTime(2026, 1, 1, 12, 0, 0);

      engine.triggerStroke(targetWatts: 250, now: t0);
      final initialSpeed = engine.speedMs;

      for (int i = 1; i <= 10; i++) {
        engine.tick(0.5, now: t0.add(Duration(milliseconds: i * 500)));
      }
      expect(engine.speedMs, lessThan(initialSpeed * 0.5));
    });

    test('AutoRowPace defines expected SPM and intervals', () {
      expect(AutoRowPace.slow.spm, 18);
      expect(AutoRowPace.medium.spm, 24);
      expect(AutoRowPace.fast.spm, 30);
      expect(AutoRowPace.fast.strokeInterval.inMilliseconds, 2000);
    });
  });
}

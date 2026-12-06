import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/features/race/widgets/stroke_wave_background.dart';

void main() {
  group('StrokeWaveEngine Tests', () {
    test('Déclenche une impulsion monte/descend sur chaque coup FTMS même sans chute de force', () {
      final engine = StrokeWaveEngine();

      // Coup 1 en FTMS : instantForce reste constante (watts * 2.4)
      engine.updateTelemetry(
        instantForce: 480.0,
        instantPower: 200,
        strokeWork: 500.0,
        strokeCount: 1,
        strokeRate: 24.0,
        isActive: true,
      );
      expect(engine.isPulseActive, isTrue);

      // Phase de tirage (~0.5s) -> la vague monte fortement
      for (int i = 0; i < 30; i++) {
        engine.step(0.016);
      }
      final double peakHeight = engine.heightRatio;
      expect(peakHeight, greaterThan(0.55));

      // Phase de récupération (~1.8s plus tard) -> la vague retombe nettement
      for (int i = 0; i < 110; i++) {
        engine.step(0.016);
      }
      expect(engine.heightRatio, lessThan(peakHeight * 0.45));

      // Coup 2 (même si saut de strokeCount > 1) -> relance immédiatement une impulsion
      engine.updateTelemetry(
        instantForce: 480.0,
        instantPower: 200,
        strokeWork: 500.0,
        strokeCount: 3,
        strokeRate: 24.0,
        isActive: true,
      );
      expect(engine.isPulseActive, isTrue);
      for (int i = 0; i < 25; i++) {
        engine.step(0.016);
      }
      expect(engine.heightRatio, greaterThan(0.50));
    });

    test('Ne bloque jamais à haute cadence (38 SPM) et écrase la vague précédente', () {
      final engine = StrokeWaveEngine();

      engine.updateTelemetry(
        instantForce: 600.0,
        instantPower: 250,
        strokeWork: 400.0,
        strokeCount: 1,
        strokeRate: 38.0,
        isActive: true,
      );
      for (int i = 0; i < 25; i++) {
        engine.step(0.016);
      }
      expect(engine.heightRatio, greaterThan(0.65));

      // Nouveau coup 0.6s plus tard (avant la fin de l'impulsion précédente)
      engine.updateTelemetry(
        instantForce: 600.0,
        instantPower: 250,
        strokeWork: 400.0,
        strokeCount: 2,
        strokeRate: 38.0,
        isActive: true,
      );
      expect(engine.isPulseActive, isTrue);
      expect(engine.prevOpacity, greaterThan(0.5));
      expect(engine.prevHeightRatio, greaterThan(0.5));
    });

    test('Échelle dynamique max(250, maxSessionWatts) distingue 120 W de 260 W sans saturation', () {
      final engine = StrokeWaveEngine();

      // Effort modéré : 120 W (échelle 250 W -> ratio ~0.48)
      engine.updateTelemetry(
        instantForce: 288.0,
        instantPower: 120,
        strokeWork: 360.0,
        strokeCount: 1,
        strokeRate: 20.0,
        isActive: true,
      );
      for (int i = 0; i < 30; i++) {
        engine.step(0.016);
      }
      final double moderateHeight = engine.heightRatio;

      // Effort soutenu : 260 W (échelle s'adapte à 260 W -> ratio ~1.0)
      engine.updateTelemetry(
        instantForce: 624.0,
        instantPower: 260,
        strokeWork: 520.0,
        strokeCount: 2,
        strokeRate: 28.0,
        isActive: true,
      );
      for (int i = 0; i < 30; i++) {
        engine.step(0.016);
      }
      final double strongHeight = engine.heightRatio;

      expect(engine.sessionMaxWatts, equals(260.0));
      expect(strongHeight, greaterThan(moderateHeight + 0.25));
      expect(strongHeight, lessThanOrEqualTo(1.0));
    });

    test('Retombe à 0 lorsque la session devient inactive', () {
      final engine = StrokeWaveEngine();

      engine.updateTelemetry(
        instantForce: 500.0,
        instantPower: 220,
        strokeWork: 450.0,
        strokeCount: 1,
        strokeRate: 24.0,
        isActive: true,
      );
      for (int i = 0; i < 25; i++) {
        engine.step(0.016);
      }
      expect(engine.heightRatio, greaterThan(0.4));

      engine.updateTelemetry(
        instantForce: 0.0,
        instantPower: 0,
        strokeWork: 0.0,
        strokeCount: 1,
        strokeRate: 0.0,
        isActive: false,
      );
      for (int i = 0; i < 120; i++) {
        engine.step(0.016);
      }
      expect(engine.heightRatio, lessThan(0.05));
    });
  });
}

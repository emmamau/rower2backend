import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/features/ble/models/rowing_metrics.dart';
import 'package:rower_race_mobile/features/ble/services/rowing_metrics_stabilizer.dart';

void main() {
  group('RowingMetricsStabilizer Tests', () {
    test('Maintient les métriques entre deux coups de rame (anti-scintillement 3,8s)', () {
      final stabilizer = RowingMetricsStabilizer(holdDurationMs: 3800);

      // Coup actif à t = 1000ms
      final active = stabilizer.stabilize(
        const RowingMetrics(
          instantPower: 220,
          instantPace: 115,
          strokeRate: 26.0,
          totalDistance: 100,
          strokeCount: 10,
          instantForce: 620.0,
          strokeWork: 410.0,
          isMoving: true,
        ),
        nowMs: 1000,
      );
      expect(active.instantPower, equals(220));
      expect(active.strokeRate, equals(26.0));
      expect(active.instantForce, equals(620.0));

      // Phase de récupération à t = 2200ms : la poulie envoie 0W / 0 force / 0 SPM
      final recovery = stabilizer.stabilize(
        const RowingMetrics(
          instantPower: 0,
          instantPace: 0,
          strokeRate: 0.0,
          totalDistance: 100,
          strokeCount: 10,
          instantForce: 0.0,
          strokeWork: 410.0,
          isMoving: false,
        ),
        nowMs: 2200,
      );
      expect(recovery.instantPower, equals(220));
      expect(recovery.instantPace, equals(115));
      expect(recovery.strokeRate, equals(26.0));
      expect(recovery.instantForce, equals(0.0)); // La force retombe pour la vague
      expect(recovery.isMoving, isTrue);

      // Après 4s d'arrêt complet (t = 5000ms) -> retour à 0
      final idle = stabilizer.checkIdleTimeout(recovery, nowMs: 5000);
      expect(idle, isNotNull);
      expect(idle!.instantPower, equals(0));
      expect(idle.strokeRate, equals(0.0));
      expect(idle.isMoving, isFalse);
    });

    test('Corrige une cadence SmartRow doublée en croisant avec l\'intervalle réel entre coups', () {
      final stabilizer = RowingMetricsStabilizer();

      // Coup 1 à t = 1000ms
      stabilizer.stabilize(
        const RowingMetrics(
          instantPower: 180,
          strokeRate: 50.0, // Doublée (réel ~25 SPM)
          strokeCount: 1,
          totalDistance: 10,
        ),
        nowMs: 1000,
      );

      // Coup 2 à t = 3400ms (delta 2400ms -> 25.0 SPM réel)
      final s2 = stabilizer.stabilize(
        const RowingMetrics(
          instantPower: 185,
          strokeRate: 50.0,
          strokeCount: 2,
          totalDistance: 20,
        ),
        nowMs: 3400,
      );

      expect(s2.strokeRate, closeTo(25.0, 0.5));
    });

    test('Corrige une cadence trop élevée dès le premier coup et écarte les pics > 25%', () {
      final stabilizer = RowingMetricsStabilizer();

      // Coup 1 à t = 1000ms avec cadence doublée à 46.0 SPM (sans historique -> 23.0)
      final s1 = stabilizer.stabilize(
        const RowingMetrics(
          instantPower: 170,
          strokeRate: 46.0,
          strokeCount: 1,
          totalDistance: 8,
        ),
        nowMs: 1000,
      );
      expect(s1.strokeRate, equals(23.0));

      // Coup 2 à t = 3500ms (delta 2500ms -> 24.0 SPM réel), trame indique 38.0 SPM
      final s2 = stabilizer.stabilize(
        const RowingMetrics(
          instantPower: 180,
          strokeRate: 38.0,
          strokeCount: 2,
          totalDistance: 17,
        ),
        nowMs: 3500,
      );
      expect(s2.strokeRate, closeTo(24.0, 0.5));
    });
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/features/ble/models/rowing_metrics.dart';
import 'package:rower_race_mobile/features/ble/services/rowing_metrics_stabilizer.dart';

void main() {
  group('RowingMetricsStabilizer Tests', () {
    test('Maintient les métriques entre deux coups de rame (anti-scintillement 4,5s)', () {
      final stabilizer = RowingMetricsStabilizer(holdDurationMs: 4500);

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

      // Phase de récupération à t = 3500ms : la poulie envoie 0W / 0 force / 0 SPM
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
        nowMs: 3500,
      );
      expect(recovery.instantPower, equals(220));
      expect(recovery.instantPace, equals(115));
      expect(recovery.strokeRate, equals(26.0));
      expect(recovery.instantForce, equals(0.0)); // La force retombe pour la vague
      expect(recovery.isMoving, isTrue);

      // Après 4,5s d'arrêt complet (t = 5600ms) -> retour à 0
      final idle = stabilizer.checkIdleTimeout(recovery, nowMs: 5600);
      expect(idle, isNotNull);
      expect(idle!.instantPower, equals(0));
      expect(idle.strokeRate, equals(0.0));
      expect(idle.isMoving, isFalse);
    });

    test('Fait confiance au SPM natif et applique une moyenne glissante sur 3 coups', () {
      final stabilizer = RowingMetricsStabilizer(spmSmoothingWindow: 3);

      // Même avec des timestamps BLE bruités (delta 600ms puis 3100ms), on utilise les SPM natifs
      final s1 = stabilizer.stabilize(
        const RowingMetrics(
          instantPower: 180,
          strokeRate: 24.0,
          strokeCount: 1,
          totalDistance: 10,
        ),
        nowMs: 1000,
      );
      expect(s1.strokeRate, equals(24.0));

      // Paquet intermédiaire avec même strokeCount -> ne pollue pas le tampon
      final mid = stabilizer.stabilize(
        const RowingMetrics(
          instantPower: 180,
          strokeRate: 0.0,
          strokeCount: 1,
          totalDistance: 12,
        ),
        nowMs: 1400,
      );
      expect(mid.strokeRate, equals(24.0));

      final s2 = stabilizer.stabilize(
        const RowingMetrics(
          instantPower: 200,
          strokeRate: 26.0,
          strokeCount: 2,
          totalDistance: 20,
        ),
        nowMs: 1600, // delta BLE bruité de 600ms
      );
      expect(s2.strokeRate, equals(25.0)); // (24 + 26) / 2

      final s3 = stabilizer.stabilize(
        const RowingMetrics(
          instantPower: 230,
          strokeRate: 28.0,
          strokeCount: 3,
          totalDistance: 30,
        ),
        nowMs: 4700, // delta BLE bruité de 3100ms
      );
      expect(s3.strokeRate, equals(26.0)); // (24 + 26 + 28) / 3

      // Accélération sur le 4e coup : la fenêtre glisse sur [26, 28, 32] -> 28.7
      final s4 = stabilizer.stabilize(
        const RowingMetrics(
          instantPower: 280,
          strokeRate: 32.0,
          strokeCount: 4,
          totalDistance: 41,
        ),
        nowMs: 6500,
      );
      expect(s4.strokeRate, equals(28.7));
    });

    test('Préserve les sprints natifs (42-45 SPM) et ignore uniquement les trames corrompues (>60 SPM)', () {
      final stabilizer = RowingMetricsStabilizer(spmSmoothingWindow: 1);

      final sprint = stabilizer.stabilize(
        const RowingMetrics(
          instantPower: 380,
          strokeRate: 44.0,
          strokeCount: 1,
          totalDistance: 12,
        ),
        nowMs: 1000,
      );
      expect(sprint.strokeRate, equals(44.0));

      // Trame BLE corrompue à 95 SPM -> ignorée, on garde 44.0
      final corrupted = stabilizer.stabilize(
        const RowingMetrics(
          instantPower: 380,
          strokeRate: 95.0,
          strokeCount: 2,
          totalDistance: 24,
        ),
        nowMs: 2200,
      );
      expect(corrupted.strokeRate, equals(44.0));
    });

    test('Retombe à 0 W et isMoving=false si distance et coups stagnent >= 4.5s malgré watts/SPM répétés', () {
      final stabilizer = RowingMetricsStabilizer(holdDurationMs: 4500);

      // Rame active à t = 1000ms (distance et coups progressent)
      final active = stabilizer.stabilize(
        const RowingMetrics(
          instantPower: 210,
          instantPace: 118,
          strokeRate: 25.0,
          totalDistance: 120,
          strokeCount: 12,
          isMoving: true,
        ),
        nowMs: 1000,
      );
      expect(active.instantPower, equals(210));
      expect(active.isMoving, isTrue);

      // L'utilisateur s'arrête mais le rameur BLE répète les derniers 210W/25SPM avec distance/coups figés à t=6000ms (> 4.5s)
      final stale = stabilizer.stabilize(
        const RowingMetrics(
          instantPower: 210,
          instantPace: 118,
          strokeRate: 25.0,
          totalDistance: 120,
          strokeCount: 12,
          isMoving: true,
        ),
        nowMs: 6000,
      );
      expect(stale.instantPower, equals(0));
      expect(stale.instantPace, equals(0));
      expect(stale.strokeRate, equals(0.0));
      expect(stale.isMoving, isFalse);
    });
  });
}

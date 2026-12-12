import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/features/ble/services/garmin_pairing_service.dart';
import 'package:rower_race_mobile/features/race/models/live_racer_metric.dart';

void main() {
  group('GarminPairingState', () {
    test('formats countdown mm:ss and tracks active code', () {
      const empty = GarminPairingState();
      expect(empty.isPaired, isFalse);
      expect(empty.hasActiveCode, isFalse);
      expect(empty.formattedCountdown, '00:00');

      const pending = GarminPairingState(
        pairingCode: 'K8F2M',
        expiresInSeconds: 599,
      );
      expect(pending.hasActiveCode, isTrue);
      expect(pending.formattedCountdown, '09:59');

      final paired = pending.copyWith(
        isPaired: true,
        clearPairingCode: true,
        deviceToken: 'dev-tok-123',
        deviceId: 'fenix7',
      );
      expect(paired.isPaired, isTrue);
      expect(paired.hasActiveCode, isFalse);
      expect(paired.deviceToken, 'dev-tok-123');
      expect(paired.deviceId, 'fenix7');
    });
  });

  group('LiveRacerMetric Garmin telemetry parsing', () {
    test('parses telemetrySource garmin with watts, spm, split, dist, heartRate', () {
      final metric = LiveRacerMetric.fromMap({
        'lane': 2,
        'userId': 'user_42',
        'name': 'Emma',
        'exactDist': 345.6,
        'split': 118,
        'watts': 215,
        'spm': 28.5,
        'heartRate': 152,
        'status': 'in_progress',
        'telemetrySource': 'garmin',
      });

      expect(metric.telemetrySource, 'garmin');
      expect(metric.watts, 215);
      expect(metric.spm, 28.5);
      expect(metric.split, 118);
      expect(metric.dist, 346);
      expect(metric.heartRate, 152);

      final merged = metric.copyWith(
        dist: 400,
        exactDist: 400.0,
        status: 'finished',
      );
      expect(merged.telemetrySource, 'garmin');
      expect(merged.isFinished, isTrue);
      expect(merged.isAbandoned, isFalse);
    });
  });
}

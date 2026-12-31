import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/features/ble/models/rowing_metrics.dart';
import 'package:rower_race_mobile/features/ble/services/ble_ftms_broadcaster_service.dart';
import 'package:rower_race_mobile/features/ble/services/ble_ftms_decoder.dart';
import 'package:rower_race_mobile/features/ble/services/ble_ftms_encoder.dart';
import 'package:rower_race_mobile/features/race/models/race_session_state.dart';

void main() {
  group('BleFtmsEncoder', () {
    test('encodes RowingMetrics into 19-byte FTMS 0x2AD1 frame and round-trips through BleFtmsDecoder', () {
      const metrics = RowingMetrics(
        instantPower: 215,
        avgPower: 198,
        instantPace: 118,
        avgPace: 122,
        strokeRate: 28.5,
        avgStrokeRate: 27.0,
        totalDistance: 1542,
        strokeCount: 146,
        elapsedTime: 365,
      );

      final bytes = BleFtmsEncoder.encodeRowerData(metrics);
      expect(bytes.length, equals(BleFtmsEncoder.frameLength));
      expect(bytes.length, lessThanOrEqualTo(20));

      // Vérifie les flags 0x087E en little-endian
      expect(bytes[0], equals(0x7E));
      expect(bytes[1], equals(0x08));

      final decoder = BleFtmsDecoder();
      final decoded = decoder.decode(bytes);

      expect(decoded.instantPower, equals(215));
      expect(decoded.avgPower, equals(198));
      expect(decoded.instantPace, equals(118));
      expect(decoded.avgPace, equals(122));
      expect(decoded.strokeRate, closeTo(28.5, 0.01));
      expect(decoded.avgStrokeRate, closeTo(27.0, 0.01));
      expect(decoded.totalDistance, equals(1542));
      expect(decoded.strokeCount, equals(146));
      expect(decoded.elapsedTime, equals(365));
    });

    test('uses 0xFFFF sentinel for unavailable pace and clamps out-of-range values', () {
      const metrics = RowingMetrics(
        instantPower: 0,
        avgPower: 0,
        instantPace: 0,
        avgPace: 0,
        strokeRate: 0.0,
        avgStrokeRate: 0.0,
        totalDistance: 20000000, // > uint24 max
        strokeCount: 70000, // > uint16 max
        elapsedTime: 70000, // > uint16 max
      );

      final bytes = BleFtmsEncoder.encodeRowerData(metrics);
      expect(bytes.length, equals(19));

      // Instant pace = 0xFFFF à l'offset 9..10
      expect(bytes[9], equals(0xFF));
      expect(bytes[10], equals(0xFF));
      // Avg pace = 0xFFFF à l'offset 11..12
      expect(bytes[11], equals(0xFF));
      expect(bytes[12], equals(0xFF));

      // Distance clampée à 0xFFFFFF (16777215)
      expect(bytes[6], equals(0xFF));
      expect(bytes[7], equals(0xFF));
      expect(bytes[8], equals(0xFF));
    });

    test('encodes and decodes FTMS Training Status (0x2AD3) lifecycle frames cleanly', () {
      for (final lifecycle in FtmsRaceLifecycleState.values) {
        final bytes = BleFtmsEncoder.encodeTrainingStatus(
          lifecycleState: lifecycle,
          targetDistance: 2000,
          rank: 3,
        );
        expect(bytes.length, equals(BleFtmsEncoder.trainingStatusFrameLength));
        expect(bytes.length, lessThanOrEqualTo(20));
        expect(bytes[0], equals(0x00));
        expect(bytes[1], equals(lifecycle.ftmsTrainingStatusByte));
        expect(bytes[2], equals(lifecycle.code));

        final decoded = BleFtmsEncoder.decodeTrainingStatus(bytes);
        expect(decoded.lifecycleState, equals(lifecycle));
        expect(decoded.targetDistance, equals(2000));
        expect(decoded.rank, equals(3));
      }
    });

    test('maps Flutter RaceSessionState phases to FtmsRaceLifecycleState accurately', () {
      expect(
        BleFtmsBroadcasterService.resolveLifecycleState(
          const RaceSessionState(phase: RacePhase.lobbyWaiting),
        ),
        equals(FtmsRaceLifecycleState.waiting),
      );
      expect(
        BleFtmsBroadcasterService.resolveLifecycleState(
          const RaceSessionState(phase: RacePhase.countdown15s),
        ),
        equals(FtmsRaceLifecycleState.countdown),
      );
      expect(
        BleFtmsBroadcasterService.resolveLifecycleState(
          const RaceSessionState(phase: RacePhase.racing),
        ),
        equals(FtmsRaceLifecycleState.racing),
      );
      expect(
        BleFtmsBroadcasterService.resolveLifecycleState(
          const RaceSessionState(
            phase: RacePhase.solo,
            offlineStatus: OfflineSessionStatus.paused,
          ),
        ),
        equals(FtmsRaceLifecycleState.paused),
      );
      expect(
        BleFtmsBroadcasterService.resolveLifecycleState(
          const RaceSessionState(phase: RacePhase.finished),
        ),
        equals(FtmsRaceLifecycleState.finished),
      );
      expect(
        BleFtmsBroadcasterService.resolveLifecycleState(
          const RaceSessionState(phase: RacePhase.abandoned),
        ),
        equals(FtmsRaceLifecycleState.abandoned),
      );
    });
  });
}

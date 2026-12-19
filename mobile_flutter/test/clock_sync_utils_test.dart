import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/core/network/clock_sync_utils.dart';

void main() {
  group('clock_sync_utils', () {
    test('computeClockOffsetSample estimates server clock offset with RTT/2', () {
      // Client clock is 2000 ms behind server; RTT is 60 ms
      const clientSentAt = 100000;
      const serverTimeMs = 102030;
      const clientReceivedAt = 100060;

      final sample = computeClockOffsetSample(
        clientSentAt: clientSentAt,
        serverTimeMs: serverTimeMs,
        clientReceivedAt: clientReceivedAt,
      );

      expect(sample.rttMs, 60);
      expect(sample.offsetMs, 2000);
    });

    test('computeMedianClockOffsetMs rejects network spike outliers', () {
      expect(computeMedianClockOffsetMs([1995, 2002, 2450]), 2002);
      expect(computeMedianClockOffsetMs([-510, -500]), -505);
      expect(computeMedianClockOffsetMs([]), 0);
    });

    test('computeDeterministicCountdownSeconds and elapsed match across skewed clocks', () {
      const serverStartMs = 1765024200000;
      // Terminal A: local clock is 2000 ms behind server (offset = +2000)
      // Terminal B: local clock is 1500 ms ahead of server (offset = -1500)
      const trueServerNowAtTMinus2500 = serverStartMs - 2500;
      final localNowA = trueServerNowAtTMinus2500 - 2000;
      final localNowB = trueServerNowAtTMinus2500 + 1500;

      final syncedNowA = computeSyncedServerNowMs(2000, localNowMs: localNowA);
      final syncedNowB = computeSyncedServerNowMs(-1500, localNowMs: localNowB);

      expect(syncedNowA, trueServerNowAtTMinus2500);
      expect(syncedNowB, trueServerNowAtTMinus2500);
      expect(computeDeterministicCountdownSeconds(serverStartMs, syncedNowA), 3);
      expect(computeDeterministicCountdownSeconds(serverStartMs, syncedNowB), 3);

      // Exactly at GO!
      expect(computeDeterministicCountdownSeconds(serverStartMs, serverStartMs), 0);
      expect(computeDeterministicElapsedSeconds(serverStartMs, serverStartMs), 0);

      // 42.9 seconds into the race
      expect(computeDeterministicElapsedSeconds(serverStartMs, serverStartMs + 42900), 42);
    });

    test('computeClockOffsetSample clamps negative RTT to zero', () {
      final sample = computeClockOffsetSample(
        clientSentAt: 100500,
        serverTimeMs: 102000,
        clientReceivedAt: 100400,
      );
      expect(sample.rttMs, 0);
      expect(sample.offsetMs, 1600);
    });

    test('extractTimingFromPayload prioritizes startAtServerMs and serverNowMs', () {
      final result = extractTimingFromPayload(
        {
          'startAtServerMs': 1765024200000,
          'serverNowMs': 1765024140000,
          'secondsRemaining': 55,
          'race': {
            'startTime': '2026-12-19T15:00:00.000Z',
          },
        },
        syncedServerNowMs: 1765024100000,
        fallbackCountdownSec: 55,
      );

      expect(result.serverNowMs, 1765024140000);
      expect(result.startAtServerMs, 1765024200000);
    });

    test('extractTimingFromPayload falls back to UTC ISO startTime when startAtServerMs is missing', () {
      final iso = '2026-12-19T16:00:00.000Z';
      final expectedMs = DateTime.parse(iso).toUtc().millisecondsSinceEpoch;
      final result = extractTimingFromPayload(
        {
          'race': {'startTime': iso},
        },
        syncedServerNowMs: expectedMs - 10000,
      );

      expect(result.serverNowMs, isNull);
      expect(result.startAtServerMs, expectedMs);
    });

    test('extractTimingFromPayload handles post_race_pause using pause remaining seconds', () {
      const serverNow = 1765024100000;
      final result = extractTimingFromPayload(
        {
          'isPostRacePause': true,
          'serverNowMs': serverNow,
          'startAtServerMs': serverNow - 180000,
          'pauseRemainingSeconds': 12,
        },
        syncedServerNowMs: serverNow - 5000,
        preferCountdownWhenPostRacePause: true,
      );

      expect(result.serverNowMs, serverNow);
      expect(result.startAtServerMs, serverNow + 12000);
      expect(computeDeterministicCountdownSeconds(result.startAtServerMs!, serverNow), 12);
    });
  });
}

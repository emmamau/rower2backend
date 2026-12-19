import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/features/account/models/coaching_analytics.dart';

void main() {
  test('handles 0 and 1 race safely without NaN', () {
    final empty = CoachingAnalyticsResult.compute(
      summary: const {},
      rawActivities: const [],
    );

    expect(empty.totalRacesCount, 0);
    expect(empty.validRacesCount, 0);
    expect(empty.hasEnoughDataForTrend, isFalse);
    expect(empty.trend, CoachingTrend.insufficient);
    expect(empty.trendDeltaPct, isNull);
    expect(empty.paceCvPct, isNull);
    expect(empty.consistencyLevel, PacingConsistency.insufficient);
    expect(empty.finishRatePct, isNull);
    expect(empty.winRatePct, isNull);
    expect(empty.podiumRatePct, isNull);
    expect(empty.distanceRecords, isEmpty);
    expect(empty.fallbackSession, isNull);

    final single = CoachingAnalyticsResult.compute(
      summary: const {
        'totalRaces': 1,
        'totalWins': 1,
        'podiums': 1,
        'totalDistanceMeters': 2000,
      },
      rawActivities: const [
        {
          'createdAt': '2026-12-10T10:00:00.000Z',
          'targetDistance': 2000,
          'netDistance': 2000,
          'elapsedTime': 500,
          'avgPace': 125,
          'avgPower': 185,
          'avgStrokeRate': 26,
          'finalRank': 1,
          'status': 'finished',
        },
      ],
    );

    expect(single.validRacesCount, 1);
    expect(single.hasEnoughDataForTrend, isFalse);
    expect(single.trend, CoachingTrend.insufficient);
    expect(single.winRatePct, 100);
    expect(single.podiumRatePct, 100);
    expect(single.finishRatePct, 100);
    expect(single.distanceRecords.length, 1);
    expect(single.distanceRecords.first.bestPaceSec, 125);
    expect(single.distanceRecords.first.gapToBestSec, 0);
  });

  test('parity fixture: matches frontend calculations exactly', () {
    final result = CoachingAnalyticsResult.compute(
      summary: const {
        'totalRaces': 6,
        'totalWins': 2,
        'podiums': 4,
        'totalDistanceMeters': 22000,
        'avgPowerWatts': 190,
      },
      rawActivities: const [
        {'createdAt': '2026-12-01T10:00:00.000Z', 'targetDistance': 2000, 'netDistance': 2000, 'elapsedTime': 540, 'avgPace': 135, 'avgPower': 170, 'avgStrokeRate': 25, 'finalRank': 5, 'status': 'finished'},
        {'createdAt': '2026-12-02T10:00:00.000Z', 'targetDistance': 2000, 'netDistance': 2000, 'elapsedTime': 536, 'avgPace': 134, 'avgPower': 175, 'avgStrokeRate': 25, 'finalRank': 4, 'status': 'finished'},
        {'createdAt': '2026-12-03T10:00:00.000Z', 'targetDistance': 1000, 'netDistance': 1000, 'elapsedTime': 266, 'avgPace': 133, 'avgPower': 180, 'avgStrokeRate': 26, 'finalRank': 3, 'status': 'finished'},
        {'createdAt': '2026-12-10T10:00:00.000Z', 'targetDistance': 2000, 'netDistance': 2000, 'elapsedTime': 512, 'avgPace': 128, 'avgPower': 200, 'avgStrokeRate': 26, 'finalRank': 2, 'status': 'finished'},
        {'createdAt': '2026-12-11T10:00:00.000Z', 'targetDistance': 1000, 'netDistance': 1000, 'elapsedTime': 252, 'avgPace': 126, 'avgPower': 210, 'avgStrokeRate': 27, 'finalRank': 1, 'status': 'finished'},
        {'createdAt': '2026-12-12T10:00:00.000Z', 'targetDistance': 2000, 'netDistance': 2000, 'elapsedTime': 500, 'avgPace': 125, 'avgPower': 205, 'avgStrokeRate': 27, 'finalRank': 1, 'status': 'finished'},
      ],
    );

    expect(result.hasEnoughDataForTrend, isTrue);
    expect(result.trend, CoachingTrend.improving);
    expect(result.trendDeltaPct, 2.9);
    expect(result.consistencyLevel, PacingConsistency.high);
    expect(result.paceCvPct, 3.1);
    expect(result.winRatePct, 33);
    expect(result.podiumRatePct, 67);
    expect(result.finishRatePct, 100);
    expect(result.avgPowerWatts, 190);
    expect(result.avgStrokeRate, 26);

    expect(result.distanceRecords.length, 2);
    expect(result.distanceRecords[0].distanceM, 1000);
    expect(result.distanceRecords[0].bestPaceSec, 126);
    expect(result.distanceRecords[1].distanceM, 2000);
    expect(result.distanceRecords[1].bestPaceSec, 125);

    final strengthCodes = result.strengths.map((s) => s.code).toList();
    expect(strengthCodes, contains('COACH_INSIGHT_TREND_UP'));
    expect(strengthCodes, contains('COACH_INSIGHT_PACE_STEADY'));
    expect(strengthCodes, contains('COACH_INSIGHT_PODIUM_STRONG'));
    expect(strengthCodes, contains('COACH_INSIGHT_RELIABLE'));
    expect(result.fallbackSession?.focusCode, 'COACH_FOCUS_SPEED');
  });

  test('detects declining trend, low consistency, and DNF finish rate', () {
    final result = CoachingAnalyticsResult.compute(
      summary: const {'totalRaces': 6, 'totalWins': 0, 'podiums': 0},
      rawActivities: const [
        {'createdAt': '2026-12-01T10:00:00.000Z', 'targetDistance': 2000, 'netDistance': 2000, 'elapsedTime': 440, 'avgPace': 110, 'avgPower': 115, 'avgStrokeRate': 34, 'status': 'finished'},
        {'createdAt': '2026-12-02T10:00:00.000Z', 'targetDistance': 2000, 'netDistance': 2000, 'elapsedTime': 460, 'avgPace': 115, 'avgPower': 120, 'avgStrokeRate': 34, 'status': 'finished'},
        {'createdAt': '2026-12-03T10:00:00.000Z', 'targetDistance': 2000, 'netDistance': 600, 'elapsedTime': 180, 'avgPace': 150, 'avgPower': 110, 'avgStrokeRate': 34, 'status': 'dnf'},
        {'createdAt': '2026-12-10T10:00:00.000Z', 'targetDistance': 2000, 'netDistance': 2000, 'elapsedTime': 560, 'avgPace': 140, 'avgPower': 118, 'avgStrokeRate': 34, 'status': 'finished'},
        {'createdAt': '2026-12-11T10:00:00.000Z', 'targetDistance': 2000, 'netDistance': 2000, 'elapsedTime': 580, 'avgPace': 145, 'avgPower': 116, 'avgStrokeRate': 34, 'status': 'finished'},
        {'createdAt': '2026-12-12T10:00:00.000Z', 'targetDistance': 2000, 'netDistance': 2000, 'elapsedTime': 600, 'avgPace': 150, 'avgPower': 112, 'avgStrokeRate': 34, 'status': 'finished'},
      ],
    );

    expect(result.dnfCount, 1);
    expect(result.validRacesCount, 5);
    expect(result.finishRatePct, 83);
    expect(result.trend, CoachingTrend.declining);
    expect(result.consistencyLevel, PacingConsistency.low);

    final impCodes = result.improvements.map((i) => i.code).toList();
    expect(impCodes, contains('COACH_INSIGHT_TREND_DOWN'));
    expect(impCodes, contains('COACH_INSIGHT_PACE_IRREGULAR'));
    expect(impCodes, contains('COACH_INSIGHT_FINISH_RATE'));
    expect(impCodes, contains('COACH_INSIGHT_PODIUM_LOW'));
    expect(result.fallbackSession?.focusCode, 'COACH_FOCUS_PACING');
  });
}

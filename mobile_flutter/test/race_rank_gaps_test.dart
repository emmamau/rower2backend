import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/features/race/controllers/race_controller.dart';
import 'package:rower_race_mobile/features/race/models/live_racer_metric.dart';

LiveRacerMetric _racer(
  String userId,
  double exactDist, {
  String status = 'in_progress',
  int? elapsedTime,
}) {
  return LiveRacerMetric(
    lane: 1,
    userId: userId,
    name: userId,
    dist: exactDist.round(),
    exactDist: exactDist,
    split: 120,
    watts: 200,
    spm: 28,
    status: status,
    elapsedTime: elapsedTime,
  );
}

void main() {
  group('computeLiveRankAndGaps', () {
    test('returns defaults when racers list is empty', () {
      final res = computeLiveRankAndGaps(const [], 'me');
      expect(res.myRank, 1);
      expect(res.totalRacers, 1);
      expect(res.distToLeader, 0);
      expect(res.distToPrev, 0);
      expect(res.distToNext, 0);
    });

    test('computes rank and gaps when user is in the middle of the pack', () {
      final racers = [
        _racer('bot1', 420.4),
        _racer('me', 395.0),
        _racer('leader', 450.2),
        _racer('bot2', 360.0),
      ];

      final res = computeLiveRankAndGaps(racers, 'ME');
      expect(res.myRank, 3);
      expect(res.totalRacers, 4);
      expect(res.distToLeader, 55);
      expect(res.distToPrev, 25);
      expect(res.distToNext, 35);
    });

    test('computes rank 1 and zero ahead gaps when leading', () {
      final racers = [
        _racer('me', 500.0),
        _racer('bot1', 488.0),
      ];

      final res = computeLiveRankAndGaps(racers, 'me');
      expect(res.myRank, 1);
      expect(res.totalRacers, 2);
      expect(res.distToLeader, 0);
      expect(res.distToPrev, 0);
      expect(res.distToNext, 12);
    });

    test('computes zero behind gap when last', () {
      final racers = [
        _racer('bot1', 510.0),
        _racer('me', 490.0),
      ];

      final res = computeLiveRankAndGaps(racers, 'me');
      expect(res.myRank, 2);
      expect(res.totalRacers, 2);
      expect(res.distToLeader, 20);
      expect(res.distToPrev, 20);
      expect(res.distToNext, 0);
    });

    test('breaks ties among finishers by ascending elapsedTime (bot faster than player)', () {
      final racers = [
        _racer('manu', 2000.0, status: 'finished', elapsedTime: 584), // 09:44
        _racer('bot_regulier', 2000.0, status: 'finished', elapsedTime: 580), // 09:40
      ];

      final res = computeLiveRankAndGaps(racers, 'manu');
      expect(res.myRank, 2);
      expect(res.totalRacers, 2);
    });

    test('ranks solo finisher 1 of 1', () {
      final racers = [
        _racer('manu', 2000.0, status: 'finished', elapsedTime: 480),
      ];

      final res = computeLiveRankAndGaps(racers, 'manu');
      expect(res.myRank, 1);
      expect(res.totalRacers, 1);
    });

    test('ranks abandoned racers after finishers and active racers', () {
      final racers = [
        _racer('dnf_guy', 1500.0, status: 'abandoned'),
        _racer('active_guy', 1200.0, status: 'in_progress'),
        _racer('finisher_2', 2000.0, status: 'finished', elapsedTime: 460),
        _racer('finisher_1', 2000.0, status: 'finished', elapsedTime: 445),
      ];

      expect(computeLiveRankAndGaps(racers, 'finisher_1').myRank, 1);
      expect(computeLiveRankAndGaps(racers, 'finisher_2').myRank, 2);
      expect(computeLiveRankAndGaps(racers, 'active_guy').myRank, 3);
      expect(computeLiveRankAndGaps(racers, 'dnf_guy').myRank, 4);
    });
  });

  group('end-of-race helpers', () {
    test('computeEffectiveAvgPaceSeconds computes pace from distance and elapsed time', () {
      // 2000m in 584s (09:44) => 146s/500m (02:26/500m)
      expect(
        computeEffectiveAvgPaceSeconds(elapsedSeconds: 584, distanceMeters: 2000),
        146,
      );
      expect(
        computeEffectiveAvgPaceSeconds(
          elapsedSeconds: 0,
          distanceMeters: 0,
          fallbackAvgPace: 132,
        ),
        132,
      );
      expect(
        computeEffectiveAvgPaceSeconds(elapsedSeconds: 0, distanceMeters: 2000),
        0,
      );
    });

    test('parseDurationStringToSeconds parses mm:ss and hh:mm:ss', () {
      expect(parseDurationStringToSeconds('09:44'), 584);
      expect(parseDurationStringToSeconds('1:02:03'), 3723);
      expect(parseDurationStringToSeconds('--:--'), 0);
      expect(parseDurationStringToSeconds(null), 0);
    });
  });
}

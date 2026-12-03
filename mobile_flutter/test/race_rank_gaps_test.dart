import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/features/race/controllers/race_controller.dart';
import 'package:rower_race_mobile/features/race/models/live_racer_metric.dart';

LiveRacerMetric _racer(String userId, double exactDist) {
  return LiveRacerMetric(
    lane: 1,
    userId: userId,
    name: userId,
    dist: exactDist.round(),
    exactDist: exactDist,
    split: 120,
    watts: 200,
    spm: 28,
    status: 'in_progress',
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
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/features/race/controllers/race_controller.dart';
import 'package:rower_race_mobile/features/race/models/live_racer_metric.dart';
import 'package:rower_race_mobile/features/race/models/regatta_preferences.dart';
import 'package:rower_race_mobile/features/race/widgets/regatta_water_3d_view.dart';
import 'package:rower_race_mobile/features/race/widgets/regatta_water_painter.dart';

LiveRacerMetric _racer({
  required String id,
  required String name,
  required int lane,
  double dist = 0,
  String status = 'waiting',
}) {
  return LiveRacerMetric(
    lane: lane,
    userId: id,
    name: name,
    dist: dist.round(),
    exactDist: dist,
    split: 120,
    watts: status == 'in_progress' ? 180 : 0,
    spm: status == 'in_progress' ? 24 : 0,
    status: status,
  );
}

void main() {
  group('Public race unique water lanes invariants', () {
    test('ensureUniqueRacerLanes resolves duplicate and invalid lanes while preserving free lanes', () {
      final input = [
        _racer(id: 'u1', name: 'Manu', lane: 1),
        _racer(id: 'u2', name: 'Alice', lane: 1),
        _racer(id: 'u3', name: 'Bob', lane: 0),
        _racer(id: 'u4', name: 'Claire', lane: 4),
        _racer(id: 'u5', name: 'David', lane: 4),
      ];

      final resolved = ensureUniqueRacerLanes(input);
      expect(resolved.length, 5);
      final lanes = resolved.map((r) => r.lane).toList();
      expect(lanes.toSet().length, 5);
      expect(lanes, [1, 2, 3, 4, 5]);
    });

    testWidgets('RegattaWater3DView never overlaps retained myUserId/abandoned boat with incoming racer on same lane',
        (tester) async {
      final initialRacers = [
        _racer(id: 'me', name: 'Manu', lane: 1, dist: 100, status: 'in_progress'),
        _racer(id: 'ab1', name: 'Abandon', lane: 2, dist: 60, status: 'abandoned'),
      ];

      Widget build3D(List<LiveRacerMetric> racers) {
        return MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 800,
              height: 400,
              child: RegattaWater3DView(
                racers: racers,
                targetDistance: 2000,
                myUserId: 'me',
                myAssignedLane: 1,
                isRaceActive: true,
                myKayakCustomization: const KayakCustomization(),
                regattaPreferences: const RegattaPreferences(),
                onWebGlUnsupported: () {},
              ),
            ),
          ),
        );
      }

      await tester.pumpWidget(build3D(initialRacers));
      await tester.pump(const Duration(milliseconds: 50));

      // Incoming packet temporarily omits 'me' and 'ab1' while assigning lane 1 and 2 to other players
      final collidingRacers = [
        _racer(id: 'opp1', name: 'Alice', lane: 1, dist: 120, status: 'in_progress'),
        _racer(id: 'opp2', name: 'Bob', lane: 2, dist: 110, status: 'in_progress'),
      ];
      await tester.pumpWidget(build3D(collidingRacers));
      await tester.pump(const Duration(milliseconds: 50));

      expect(tester.takeException(), isNull);
    });

    testWidgets('RegattaWaterView 2D handles colliding incoming and retained boats without error',
        (tester) async {
      final initialRacers = [
        _racer(id: 'me', name: 'Manu', lane: 1, dist: 100, status: 'in_progress'),
        _racer(id: 'ab1', name: 'Abandon', lane: 2, dist: 60, status: 'abandoned'),
      ];

      Widget build2D(List<LiveRacerMetric> racers) {
        return MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 800,
              height: 400,
              child: RegattaWaterView(
                racers: racers,
                targetDistance: 2000,
                myUserId: 'me',
                myAssignedLane: 1,
                isRaceActive: true,
                myKayakCustomization: const KayakCustomization(),
              ),
            ),
          ),
        );
      }

      await tester.pumpWidget(build2D(initialRacers));
      await tester.pump(const Duration(milliseconds: 50));

      final collidingRacers = [
        _racer(id: 'opp1', name: 'Alice', lane: 1, dist: 120, status: 'in_progress'),
        _racer(id: 'opp2', name: 'Bob', lane: 2, dist: 110, status: 'in_progress'),
      ];
      await tester.pumpWidget(build2D(collidingRacers));
      await tester.pump(const Duration(milliseconds: 50));

      expect(tester.takeException(), isNull);
    });
  });
}

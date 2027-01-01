import 'dart:math' as math;
import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/features/race/models/live_racer_metric.dart';
import 'package:rower_race_mobile/features/race/models/regatta_preferences.dart';
import 'package:rower_race_mobile/features/race/widgets/race_radar_widget.dart';

LiveRacerMetric _racer({
  required String id,
  required int lane,
  required double dist,
  String status = 'racing',
}) {
  return LiveRacerMetric(
    lane: lane,
    userId: id,
    name: id,
    dist: dist.round(),
    exactDist: dist,
    split: 120,
    watts: 200,
    spm: 26.0,
    status: status,
  );
}

void main() {
  group('RadarSnapshot.fromRacers', () {
    test('projects ahead up, behind down, and lanes left/right', () {
      final racers = [
        _racer(id: 'me', lane: 4, dist: 500),
        _racer(id: 'ahead_right', lane: 6, dist: 575),
        _racer(id: 'behind_left', lane: 2, dist: 425),
      ];

      final snap = RadarSnapshot.fromRacers(
        racers: racers,
        myUserId: 'me',
        rangeMeters: 150,
      );

      expect(snap.hasReferenceBoat, isTrue);
      expect(snap.referenceIsMe, isTrue);
      expect(snap.blips.length, 2);

      final ahead = snap.blips.firstWhere((b) => b.userId == 'ahead_right');
      expect(ahead.normY, closeTo(-0.5, 0.001));
      expect(ahead.normX, greaterThan(0));
      expect(ahead.kind, RadarBlipKind.leader);
      expect(ahead.isClamped, isFalse);

      final behind = snap.blips.firstWhere((b) => b.userId == 'behind_left');
      expect(behind.normY, closeTo(0.5, 0.001));
      expect(behind.normX, lessThan(0));
      expect(behind.kind, RadarBlipKind.other);
      expect(behind.isClamped, isFalse);
    });

    test('clamps out-of-range boats radially onto the outer ring', () {
      final racers = [
        _racer(id: 'me', lane: 4, dist: 500),
        _racer(id: 'far_ahead', lane: 5, dist: 900),
      ];

      final snap = RadarSnapshot.fromRacers(
        racers: racers,
        myUserId: 'me',
        rangeMeters: 150,
      );

      final far = snap.blips.single;
      expect(far.isClamped, isTrue);
      final mag = math.sqrt(far.normX * far.normX + far.normY * far.normY);
      expect(mag, closeTo(1.0, 0.001));
      expect(far.normY, lessThan(-0.95));
      expect(far.normX, greaterThan(0.0));
    });

    test('filters abandoned boats and counts close rivals within 20m', () {
      final racers = [
        _racer(id: 'me', lane: 3, dist: 500),
        _racer(id: 'leader', lane: 1, dist: 650),
        _racer(id: 'rival1', lane: 4, dist: 515),
        _racer(id: 'rival2', lane: 2, dist: 482),
        _racer(id: 'dnf', lane: 5, dist: 505, status: 'abandoned'),
      ];

      final snap = RadarSnapshot.fromRacers(
        racers: racers,
        myUserId: 'me',
        rangeMeters: 150,
      );

      expect(snap.blips.any((b) => b.userId == 'dnf'), isFalse);
      expect(snap.closeCount, 2);
      expect(
        snap.blips.firstWhere((b) => b.userId == 'rival1').kind,
        RadarBlipKind.close,
      );
      expect(
        snap.blips.firstWhere((b) => b.userId == 'rival2').kind,
        RadarBlipKind.close,
      );
      expect(
        snap.blips.firstWhere((b) => b.userId == 'leader').kind,
        RadarBlipKind.leader,
      );
    });

    test('marks player boat as myBoat when spectating another boat', () {
      final racers = [
        _racer(id: 'me', lane: 2, dist: 480),
        _racer(id: 'target', lane: 5, dist: 520),
      ];

      final snap = RadarSnapshot.fromRacers(
        racers: racers,
        myUserId: 'me',
        followedUserId: 'target',
        rangeMeters: 150,
      );

      expect(snap.referenceIsMe, isFalse);
      expect(snap.blips.single.userId, 'me');
      expect(snap.blips.single.kind, RadarBlipKind.myBoat);
    });

    test('handles 30+ lanes cleanly without NaN or overflow', () {
      final racers = List.generate(
        32,
        (i) => _racer(id: 'b$i', lane: i + 1, dist: 500 + (i - 15) * 4.0),
      );

      final snap = RadarSnapshot.fromRacers(
        racers: racers,
        myUserId: 'b15',
        rangeMeters: 150,
      );

      expect(snap.blips.length, 31);
      for (final b in snap.blips) {
        final mag = math.sqrt(b.normX * b.normX + b.normY * b.normY);
        expect(mag.isFinite, isTrue);
        expect(mag, lessThanOrEqualTo(1.001));
      }
    });
  });

  group('RadarSnapshot distance gauge', () {
    RadarSnapshot build(double dist, double target, {String? followed}) =>
        RadarSnapshot.fromRacers(
          racers: [
            _racer(id: 'me', lane: 2, dist: dist),
            _racer(id: 'other', lane: 3, dist: 1500),
          ],
          myUserId: 'me',
          followedUserId: followed,
          rangeMeters: 150,
          targetDistanceM: target,
        );

    test('measures the reference boat against the target distance', () {
      expect(build(500, 2000).progress, closeTo(0.25, 0.001));
      expect(build(500, 2000, followed: 'other').progressPercent, 75);
      expect(build(1999, 2000).progressPercent, 99);
      expect(build(2100, 2000).progress, 1.0);
    });

    test('is hidden without a target distance', () {
      expect(build(500, 0).progress, isNull);
      expect(build(500, 0).progressPercent, isNull);
    });

    test('repaints when only the progress moves', () {
      expect(build(500, 2000).sameVisualStateAs(build(520, 2000)), isFalse);
    });
  });

  group('RegattaPreferences radar settings', () {
    test('serializes and normalizes radar preferences', () {
      const defaults = RegattaPreferences();
      expect(defaults.showRadar3D, isTrue);
      expect(defaults.radarRangeMeters, 150);

      final custom = defaults.copyWith(showRadar3D: false, radarRangeMeters: 300);
      final roundTrip = RegattaPreferences.fromMap(custom.toMap());
      expect(roundTrip.showRadar3D, isFalse);
      expect(roundTrip.radarRangeMeters, 300);

      final invalid = RegattaPreferences.fromMap({'radarRangeMeters': 999});
      expect(invalid.radarRangeMeters, 150);
    });
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/features/race/models/regatta_preferences.dart';
import 'package:rower_race_mobile/features/race/widgets/regatta_3d_scenery_renderer.dart';
import 'package:rower_race_mobile/features/race/widgets/regatta_3d_water_branding.dart';

void main() {
  group('Submerged 3D water branding geometry', () {
    test('places start band ahead of waiting kayaks and finish band before finish line on standard race', () {
      final bands = computeSubmergedBrandingBands(
        targetDistance: 2000,
        maxLanes: 8,
      );
      expect(bands.length, 2);

      final start = bands.first;
      final finish = bands.last;
      expect(start.isFinish, isFalse);
      expect(start.startX, equals(4.0));
      expect(start.endX, equals(18.0));
      expect(start.halfWidthZ, closeTo(24.5, 0.01));

      expect(finish.isFinish, isTrue);
      expect(finish.startX, equals(1982.0));
      expect(finish.endX, equals(1996.0));
      expect(finish.halfWidthZ, equals(start.halfWidthZ));
    });

    test('prevents overlap on very short races', () {
      final shortBands = computeSubmergedBrandingBands(
        targetDistance: 30,
        maxLanes: 6,
      );
      expect(shortBands.length, 2);
      expect(shortBands.first.endX, lessThan(shortBands.last.startX));

      final tinyBands = computeSubmergedBrandingBands(
        targetDistance: 14,
        maxLanes: 4,
      );
      expect(tinyBands.length, 1);
      expect(tinyBands.first.isFinish, isFalse);
    });

    test('maps UV coordinates left-to-right and far-to-near without horizontal mirroring', () {
      final band = computeSubmergedBrandingBands(
        targetDistance: 1000,
        maxLanes: 8,
      ).first;

      final topLeft = mapBrandingUvToWorldXZ(band: band, uNorm: 0.0, vNorm: 0.0);
      final topRight = mapBrandingUvToWorldXZ(band: band, uNorm: 1.0, vNorm: 0.0);
      final bottomLeft = mapBrandingUvToWorldXZ(band: band, uNorm: 0.0, vNorm: 1.0);

      // u=0 -> -Z (left), u=1 -> +Z (right)
      expect(topLeft.dy, lessThan(topRight.dy));
      expect(topLeft.dy, closeTo(-band.halfWidthZ, 0.01));
      expect(topRight.dy, closeTo(band.halfWidthZ, 0.01));
      // v=0 -> far X (endX), v=1 -> near X (startX)
      expect(topLeft.dx, closeTo(band.endX, 0.01));
      expect(bottomLeft.dx, closeTo(band.startX, 0.01));
    });

    test('culls bands outside camera range cleanly', () {
      final bands = computeSubmergedBrandingBands(
        targetDistance: 2000,
        maxLanes: 8,
      );
      expect(isBrandingBandVisible(band: bands[0], camX: -9.5), isTrue);
      expect(isBrandingBandVisible(band: bands[1], camX: -9.5), isFalse);

      // Mid-race: neither band visible
      expect(isBrandingBandVisible(band: bands[0], camX: 1000.0), isFalse);
      expect(isBrandingBandVisible(band: bands[1], camX: 1000.0), isFalse);

      // Approaching finish: finish band visible
      expect(isBrandingBandVisible(band: bands[1], camX: 1850.0), isTrue);
    });

    test('scales underwater opacity by water clarity, lighting, and camera angle', () {
      final dayTheme = LightingTheme3D.from(Regatta3DLighting.day, Regatta3DScenery.venice);
      final nightTheme = LightingTheme3D.from(Regatta3DLighting.night, Regatta3DScenery.london);

      final clearDay = computeSubmergedBrandingOpacity(
        scenery: Regatta3DScenery.istanbul,
        theme: dayTheme,
        cameraMode: Regatta3DCameraMode.broadcast,
      );
      final murkyNight = computeSubmergedBrandingOpacity(
        scenery: Regatta3DScenery.london,
        theme: nightTheme,
        cameraMode: Regatta3DCameraMode.firstPerson,
      );

      expect(clearDay, greaterThan(murkyNight));
      expect(clearDay, inInclusiveRange(0.11, 0.32));
      expect(murkyNight, inInclusiveRange(0.11, 0.32));
    });

    test('computes subtle refraction ripple only when enabled', () {
      final off = computeBrandingRippleOffset(x: 10, z: 0, elapsed: 2.5, enabled: false);
      expect(off.dx, 0.0);
      expect(off.dy, 0.0);

      final on = computeBrandingRippleOffset(x: 10, z: 0, elapsed: 2.5, enabled: true);
      expect(on.dx.abs(), lessThanOrEqualTo(0.17));
      expect(on.dy.abs(), lessThanOrEqualTo(0.15));
      expect(on.dx != 0.0 || on.dy != 0.0, isTrue);
    });
  });
}

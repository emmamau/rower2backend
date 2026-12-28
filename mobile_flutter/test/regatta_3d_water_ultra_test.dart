import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/features/race/models/regatta_preferences.dart';
import 'package:rower_race_mobile/features/race/widgets/regatta_3d_boat_renderer.dart';
import 'package:rower_race_mobile/features/race/widgets/regatta_3d_scenery_renderer.dart';
import 'package:rower_race_mobile/features/race/widgets/regatta_3d_water_ultra_renderer.dart';

ProjectFn _makeTestProjector(Size size, Vec3 camPos, Vec3 camLook) {
  final forward = (camLook - camPos).normalized();
  final right = forward.cross(const Vec3(0, 1, 0)).normalized();
  final up = right.cross(forward).normalized();
  final focal = (size.height * 0.5) / math.tan(58.0 * math.pi / 360.0);
  return (Vec3 p) {
    final d = p - camPos;
    final cz = d.dot(forward);
    if (cz <= 0.35) return null;
    final scale = focal / cz;
    return Proj3D(
      Offset(size.width * 0.5 + d.dot(right) * scale, size.height * 0.5 - d.dot(up) * scale),
      cz,
      scale,
    );
  };
}

void main() {
  group('WaterOpticalProfile3D per-city characteristics', () {
    test('provides valid optical profiles for every city and lighting preset', () {
      for (final scenery in Regatta3DScenery.values) {
        for (final lighting in const [
          Regatta3DLighting.day,
          Regatta3DLighting.morning,
          Regatta3DLighting.sunset,
          Regatta3DLighting.night,
        ]) {
          final theme = LightingTheme3D.from(lighting, scenery);
          final profile = WaterOpticalProfile3D.forScenery(scenery, theme);
          expect(profile.clarity, inInclusiveRange(0.25, 0.95));
          expect(profile.bankShadowStrength, inInclusiveRange(0.25, 0.70));
          expect(profile.bankShadowWidthM, greaterThan(2.5));
          expect(profile.mirrorStrength, inInclusiveRange(0.50, 1.00));
          expect(profile.chopAmplitude, inInclusiveRange(0.45, 1.50));
          expect(profile.reflectionPalette, isNotEmpty);
          expect(profile.nightLampPalette, isNotEmpty);
        }
      }
    });

    test('differentiates clear waters (Venice/Istanbul/Nature) from silty/harbor waters (PhnomPenh/London)', () {
      final dayVenice = WaterOpticalProfile3D.forScenery(
        Regatta3DScenery.venice,
        LightingTheme3D.from(Regatta3DLighting.day, Regatta3DScenery.venice),
      );
      final dayIstanbul = WaterOpticalProfile3D.forScenery(
        Regatta3DScenery.istanbul,
        LightingTheme3D.from(Regatta3DLighting.day, Regatta3DScenery.istanbul),
      );
      final dayLondon = WaterOpticalProfile3D.forScenery(
        Regatta3DScenery.london,
        LightingTheme3D.from(Regatta3DLighting.day, Regatta3DScenery.london),
      );
      final dayMekong = WaterOpticalProfile3D.forScenery(
        Regatta3DScenery.phnomPenh,
        LightingTheme3D.from(Regatta3DLighting.day, Regatta3DScenery.phnomPenh),
      );
      final dayDelft = WaterOpticalProfile3D.forScenery(
        Regatta3DScenery.delft,
        LightingTheme3D.from(Regatta3DLighting.day, Regatta3DScenery.delft),
      );
      final dayNY = WaterOpticalProfile3D.forScenery(
        Regatta3DScenery.newYork,
        LightingTheme3D.from(Regatta3DLighting.day, Regatta3DScenery.newYork),
      );

      expect(dayVenice.clarity, greaterThan(dayLondon.clarity));
      expect(dayIstanbul.clarity, greaterThan(dayMekong.clarity));
      expect(dayDelft.mirrorStrength, greaterThan(dayNY.mirrorStrength));
      expect(dayNY.chopAmplitude, greaterThan(dayDelft.chopAmplitude));
    });
  });

  group('Regatta3DWaterUltraRenderer & Ultra boat shadows/reflections', () {
    test('renders Ultra water surface cleanly across all 10 cities and lighting modes', () {
      const size = Size(844, 390);
      const camPos = Vec3(40.0, 5.4, 0.0);
      const camLook = Vec3(95.0, 0.4, 0.0);
      final project = _makeTestProjector(size, camPos, camLook);

      for (final scenery in Regatta3DScenery.values) {
        for (final lighting in const [
          Regatta3DLighting.day,
          Regatta3DLighting.sunset,
          Regatta3DLighting.night,
        ]) {
          final theme = LightingTheme3D.from(lighting, scenery);
          final recorder = ui.PictureRecorder();
          final canvas = Canvas(recorder, Offset.zero & size);
          final sunProj = project(camPos + theme.sunDir * 800);

          final renderer = Regatta3DWaterUltraRenderer(
            scenery: scenery,
            theme: theme,
            project: project,
            camPos: camPos,
            maxLanes: 6,
            elapsed: 12.4,
          );
          renderer.drawUltraWaterSurface(canvas, size, size.height * 0.40, sunProj);
          final picture = recorder.endRecording();
          expect(picture, isNotNull);
          picture.dispose();
        }
      }
    });

    test('renders Ultra kayak directional shadow, hull reflection, and translucent wake', () {
      const size = Size(844, 390);
      const camPos = Vec3(32.0, 4.8, 0.0);
      const camLook = Vec3(70.0, 0.4, 0.0);
      final project = _makeTestProjector(size, camPos, camLook);
      final theme = LightingTheme3D.from(Regatta3DLighting.sunset, Regatta3DScenery.venice);
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder, Offset.zero & size);

      final boatRenderer = Regatta3DBoatRenderer(
        project: project,
        theme: theme,
        quality: Regatta3DQuality.ultra,
        elapsed: 5.2,
        perfThrottled: false,
      );
      final headAnchor = boatRenderer.drawKayak3D(
        canvas,
        x: 48.0,
        z: 0.0,
        bob: 0.02,
        speedMs: 4.1,
        watts: 190,
        strokePhase: 0.35,
        driveSurge: 0.4,
        isMe: true,
        isAbandoned: false,
        isBlinking: false,
        opacity: 1.0,
        kayak: const KayakCustomization(),
        depth: 16.0,
      );
      expect(headAnchor, isNotNull);
      final picture = recorder.endRecording();
      picture.dispose();
    });
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/features/race/models/regatta_preferences.dart';
import 'package:rower_race_mobile/features/race/widgets/regatta_3d_scenery_renderer.dart';
import 'package:rower_race_mobile/features/race/widgets/regatta_3d_ultra_pipeline.dart';

LightingTheme3D _dayTheme() => const LightingTheme3D(
      skyTop: Color(0xFF0A4D8C),
      skyMid: Color(0xFF3E92CC),
      skyHorizon: Color(0xFFAAD8F0),
      fogColor: Color(0xFFB8DFF2),
      sunColor: Color(0xFFFFF3C4),
      sunDir: Vec3(0.45, 0.78, -0.42),
      waterDeep: Color(0xFF062C49),
      waterShallow: Color(0xFF146C94),
      mountainColor: Color(0xFF355C7D),
      treeDark: Color(0xFF1B4D2E),
      treeLight: Color(0xFF3A7D44),
      isNight: false,
      isSunset: false,
      lightFactor: 1.0,
    );

void main() {
  group('Ultra3DDrsController (55/58 FPS hysteresis)', () {
    test('scales down below 55 FPS and recovers gradually above 58 FPS', () {
      final drs = Ultra3DDrsController();
      expect(drs.resolutionScale, 1.0);

      // Sustained 46 FPS load (~21.7 ms/frame) for 1.6s -> must step down
      for (int i = 0; i < 75; i++) {
        drs.update(dtRawSec: 1.0 / 46.0, isUltraActive: true);
      }
      expect(drs.resolutionScale, lessThan(0.95));
      expect(drs.resolutionScale, greaterThanOrEqualTo(Ultra3DDrsController.minScale));

      final reducedScale = drs.resolutionScale;

      // Sustained 60 FPS for 4.0s -> must recover smoothly toward 1.0
      for (int i = 0; i < 240; i++) {
        drs.update(dtRawSec: 1.0 / 60.0, isUltraActive: true);
      }
      expect(drs.resolutionScale, greaterThan(reducedScale));
    });

    test('immediately resets to 1.0 outside ULTRA mode', () {
      final drs = Ultra3DDrsController();
      for (int i = 0; i < 80; i++) {
        drs.update(dtRawSec: 1.0 / 42.0, isUltraActive: true);
      }
      expect(drs.resolutionScale, lessThan(1.0));

      drs.update(dtRawSec: 1.0 / 60.0, isUltraActive: false);
      expect(drs.resolutionScale, 1.0);
    });
  });

  group('Ultra3DResourceController lazy isolation', () {
    test('never activates or loads shaders in eco or balanced modes', () {
      final ctrl = Ultra3DResourceController();
      expect(ctrl.syncQuality(Regatta3DQuality.eco), isFalse);
      expect(ctrl.isActive, isFalse);
      expect(ctrl.isLoaded, isFalse);

      expect(ctrl.syncQuality(Regatta3DQuality.balanced), isFalse);
      expect(ctrl.isActive, isFalse);
      expect(ctrl.isLoaded, isFalse);
    });

    test('releases resources cleanly when leaving ULTRA mode', () {
      final ctrl = Ultra3DResourceController();
      ctrl.release();
      expect(ctrl.isActive, isFalse);
      expect(ctrl.isShaderReady, isFalse);
    });
  });

  group('2-Cascade CSM, Manual 3-Level LOD, Frustum Culling', () {
    test('CSM enforces max 2 cascades in ULTRA and none outside ULTRA', () {
      expect(
        resolveUltraShadowCascade(depthM: 20.0, isUltraActive: false, drsScale: 1.0),
        UltraShadowCascade.none,
      );
      expect(
        resolveUltraShadowCascade(depthM: 20.0, isUltraActive: true, drsScale: 1.0),
        UltraShadowCascade.near,
      );
      expect(
        resolveUltraShadowCascade(depthM: 65.0, isUltraActive: true, drsScale: 1.0),
        UltraShadowCascade.mid,
      );
      expect(
        resolveUltraShadowCascade(depthM: 120.0, isUltraActive: true, drsScale: 1.0),
        UltraShadowCascade.none,
      );
    });

    test('Manual 3-level LOD keeps player at LOD0 and tiers distant boats', () {
      expect(
        resolveManualLod3D(depthM: 150.0, quality: Regatta3DQuality.eco, isPlayerBoat: true),
        0,
      );
      expect(
        resolveManualLod3D(depthM: 20.0, quality: Regatta3DQuality.ultra),
        0,
      );
      expect(
        resolveManualLod3D(depthM: 70.0, quality: Regatta3DQuality.ultra),
        1,
      );
      expect(
        resolveManualLod3D(depthM: 140.0, quality: Regatta3DQuality.ultra),
        2,
      );
    });

    test('FrustumCuller3D rejects null, out-of-depth, and off-screen projections', () {
      const culler = FrustumCuller3D(viewportWidth: 800, viewportHeight: 400);
      expect(culler.isProjectedVisible(null), isFalse);
      expect(culler.isProjectedVisible(const Proj3D(Offset(400, 200), 0.1, 10)), isFalse);
      expect(culler.isProjectedVisible(const Proj3D(Offset(400, 200), 300.0, 2)), isFalse);
      expect(culler.isProjectedVisible(const Proj3D(Offset(-100, 200), 40.0, 10)), isFalse);
      expect(culler.isProjectedVisible(const Proj3D(Offset(400, 200), 40.0, 10)), isTrue);
    });
  });

  group('Exponential Height Fog & Mobile PBR BRDF', () {
    test('Height Fog is denser at water level than on tall monuments at same depth', () {
      const base = Color(0xFF102030);
      const fog = Color(0xFFE0F0FF);
      final lowFog = applyExponentialHeightFog(
        baseColor: base,
        fogColor: fog,
        depthM: 120.0,
        heightY: 0.1,
        isNight: false,
      );
      final highFog = applyExponentialHeightFog(
        baseColor: base,
        fogColor: fog,
        depthM: 120.0,
        heightY: 28.0,
        isNight: false,
      );
      // Higher luminance on low water-level object due to stronger bright fog blend
      expect(lowFog.computeLuminance(), greaterThan(highFog.computeLuminance()));
    });

    test('MobilePbrBrdf responds to sun direction and baked AO', () {
      final theme = _dayTheme();
      const albedo = Color(0xFF00B8D4);
      final sunFacing = MobilePbrBrdf.shadeSurface(
        albedo: albedo,
        normal: theme.sunDir,
        viewDir: const Vec3(-0.7, 0.5, 0.2),
        theme: theme,
        bakedAo: 1.0,
      );
      final occluded = MobilePbrBrdf.shadeSurface(
        albedo: albedo,
        normal: theme.sunDir,
        viewDir: const Vec3(-0.7, 0.5, 0.2),
        theme: theme,
        bakedAo: 0.45,
      );
      final backFacing = MobilePbrBrdf.shadeSurface(
        albedo: albedo,
        normal: Vec3(-theme.sunDir.x, -theme.sunDir.y, -theme.sunDir.z),
        viewDir: const Vec3(-0.7, 0.5, 0.2),
        theme: theme,
        bakedAo: 1.0,
      );
      expect(sunFacing.computeLuminance(), greaterThan(occluded.computeLuminance()));
      expect(sunFacing.computeLuminance(), greaterThan(backFacing.computeLuminance()));
    });
  });
}

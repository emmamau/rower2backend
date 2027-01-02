import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/features/race/models/live_racer_metric.dart';
import 'package:rower_race_mobile/features/race/models/regatta_preferences.dart';
import 'package:rower_race_mobile/features/race/widgets/regatta_3d_scenery_renderer.dart';
import 'package:rower_race_mobile/features/race/widgets/regatta_water_3d_view.dart';

void main() {
  group('Regatta 3D night sky rendering', () {
    test('drawNightSkyExtras clamps star twinkle opacity to [0.0, 1.0] across elapsed times', () {
      final theme = LightingTheme3D.from(
        Regatta3DLighting.night,
        Regatta3DScenery.paris,
      );
      expect(theme.isNight, isTrue);

      for (final quality in Regatta3DQuality.values) {
        for (final elapsed in const [0.0, 0.05, 0.5, 1.25, 2.7, 5.1]) {
          final recorder = ui.PictureRecorder();
          final canvas = Canvas(recorder);
          final renderer = Regatta3DSceneryRenderer(
            scenery: Regatta3DScenery.paris,
            quality: quality,
            theme: theme,
            project: (_) => null,
            camPos: const Vec3(0, 4, -10),
            maxLanes: 6,
            elapsed: elapsed,
          );
          renderer.drawNightSkyExtras(canvas, const Size(800, 400), 160.0);
          final picture = recorder.endRecording();
          picture.dispose();
        }
      }
    });

    testWidgets('RegattaWater3DView paints cleanly under forced night lighting', (tester) async {
      final racers = [
        LiveRacerMetric(
          lane: 1,
          userId: 'me',
          name: 'Manu',
          dist: 100,
          exactDist: 100,
          split: 120,
          watts: 180,
          spm: 24,
          status: 'in_progress',
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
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
                regattaPreferences: const RegattaPreferences(
                  lighting3D: Regatta3DLighting.night,
                ),
                onWebGlUnsupported: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));

      expect(tester.takeException(), isNull);
    });
  });
}

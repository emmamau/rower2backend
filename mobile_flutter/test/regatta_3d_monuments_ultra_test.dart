import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/features/race/models/regatta_preferences.dart';
import 'package:rower_race_mobile/features/race/widgets/regatta_3d_scenery_renderer.dart';

/// Caméra placée à [camX], regardant vers les x croissants.
Proj3D? Function(Vec3) _projectorFrom(double camX) {
  return (Vec3 p) {
    final depth = p.x - camX;
    if (depth < 1.0) return null;
    final scale = 320.0 / depth;
    return Proj3D(Offset(200 + p.z * scale, 100 - (p.y - 3.6) * scale), depth, scale);
  };
}

void main() {
  for (final lighting in [Regatta3DLighting.day, Regatta3DLighting.night]) {
    test('tous les monuments Ultra se dessinent (${lighting.name})', () {
      for (final scenery in Regatta3DScenery.values) {
        // La caméra avance pour rencontrer chaque monument et chaque pont.
        for (double camX = -10; camX < 1300; camX += 45) {
          final renderer = Regatta3DSceneryRenderer(
            scenery: scenery,
            quality: Regatta3DQuality.ultra,
            theme: LightingTheme3D.from(lighting, scenery),
            project: _projectorFrom(camX),
            camPos: Vec3(camX, 3.6, 0),
            maxLanes: 4,
            elapsed: camX / 30,
          );
          final recorder = ui.PictureRecorder();
          final canvas = Canvas(recorder);
          final items = <RenderItem3D>[];

          renderer.drawHorizonBackdrop(canvas, const Size(400, 240), 100);
          renderer.drawGroundAndBanks(canvas, const Size(400, 240), 100);
          renderer.collectSceneryItems(items);
          for (final item in items) {
            item.draw(canvas);
          }

          recorder.endRecording().dispose();
        }
      }
    });
  }
}

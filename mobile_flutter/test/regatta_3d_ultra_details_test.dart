import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/features/race/widgets/regatta_3d_ultra_details.dart';

void main() {
  test('ultra details paint without throwing', () {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    const size = Size(400, 240);
    const base = Offset(100, 200);

    Ultra3DDetails.roundTree(canvas,
        base: base,
        height: 60,
        light: Colors.green,
        dark: Colors.teal,
        trunk: Colors.brown,
        sunSide: 1,
        sway: 0.5);
    Ultra3DDetails.pineTree(canvas,
        base: base,
        top: const Offset(100, 140),
        height: 60,
        foliage: Colors.green,
        trunk: Colors.brown,
        sunSide: -1,
        sway: 0);
    Ultra3DDetails.spectator(canvas,
        foot: base,
        height: 24,
        shirt: Colors.red,
        skin: Colors.orange,
        cheer: 0.5,
        sunSide: 1);
    Ultra3DDetails.pylonFinish(
        canvas, base, const Offset(100, 100), 8, Colors.cyan);
    Ultra3DDetails.sunRays(
        canvas, size, const Offset(300, 40), 100, Colors.yellow, 1);
    Ultra3DDetails.vignette(canvas, size, isNight: false);

    recorder.endRecording().dispose();
  });

  test('checkered skips cells that cannot be projected', () {
    final recorder = ui.PictureRecorder();
    var calls = 0;
    Ultra3DDetails.checkered(
      Canvas(recorder),
      at: (u, v) {
        calls++;
        return u > 0.5 ? null : Offset(u * 100, v * 10);
      },
      columns: 4,
      rows: 2,
      light: Colors.white,
      dark: Colors.black,
    );

    expect(calls, 4 * 2 * 4);
    recorder.endRecording().dispose();
  });
}

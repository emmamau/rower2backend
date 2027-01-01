import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Détails réservés à la qualité ULTRA. Fonctions de dessin en coordonnées écran :
/// les couleurs reçues sont déjà ombrées et embrumées par l'appelant.
class Ultra3DDetails {
  const Ultra3DDetails._();

  static Color lighten(Color c, double t) => Color.lerp(c, Colors.white, t)!;
  static Color darken(Color c, double t) => Color.lerp(c, Colors.black, t)!;

  static void _groundShadow(Canvas canvas, Offset foot, double width, double opacity) {
    canvas.drawOval(
      Rect.fromCenter(
        center: foot.translate(width * 0.12, 1.0),
        width: width,
        height: math.max(1.6, width * 0.24),
      ),
      Paint()..color = Colors.black.withOpacity(opacity),
    );
  }

  static void _trunk(Canvas canvas, Offset base, double height, double width, Color color) {
    final path = Path()
      ..moveTo(base.dx - width * 0.62, base.dy)
      ..lineTo(base.dx - width * 0.28, base.dy - height)
      ..lineTo(base.dx + width * 0.28, base.dy - height)
      ..lineTo(base.dx + width * 0.62, base.dy)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
    canvas.drawLine(
      base.translate(width * 0.16, -1),
      base.translate(width * 0.08, -height),
      Paint()
        ..color = lighten(color, 0.22)
        ..strokeWidth = math.max(0.6, width * 0.18),
    );
  }

  /// Feuillu à frondaison en grappes, éclairé du côté du soleil (`sunSide` = ±1).
  static void roundTree(
    Canvas canvas, {
    required Offset base,
    required double height,
    required Color light,
    required Color dark,
    required Color trunk,
    required double sunSide,
    required double sway,
  }) {
    _groundShadow(canvas, base, height * 0.62, 0.20);
    _trunk(canvas, base, height * 0.52, (height * 0.11).clamp(1.2, 5.0), trunk);

    final crown = base.translate(sway, -height * 0.68);
    const lobes = [
      [-0.22, 0.08, 0.20],
      [0.22, 0.07, 0.20],
      [0.0, -0.14, 0.24],
      [-0.12, -0.04, 0.23],
      [0.13, -0.05, 0.22],
      [0.0, 0.08, 0.24],
    ];
    final paint = Paint()..color = dark;
    for (final l in lobes) {
      canvas.drawCircle(crown.translate(l[0] * height, l[1] * height), l[2] * height, paint);
    }
    paint.color = light;
    for (final l in lobes.take(5)) {
      canvas.drawCircle(
        crown.translate(l[0] * height + sunSide * height * 0.05, l[1] * height - height * 0.05),
        l[2] * height * 0.70,
        paint,
      );
    }
    paint.color = lighten(light, 0.22).withOpacity(0.70);
    canvas.drawCircle(crown.translate(sunSide * height * 0.10, -height * 0.20), height * 0.09, paint);
    canvas.drawCircle(crown.translate(sunSide * height * 0.20, -height * 0.05), height * 0.06, paint);
  }

  /// Sapin à trois étages, une moitié éclairée et l'autre à l'ombre.
  static void pineTree(
    Canvas canvas, {
    required Offset base,
    required Offset top,
    required double height,
    required Color foliage,
    required Color trunk,
    required double sunSide,
    required double sway,
  }) {
    _trunk(canvas, base, height * 0.32, (height * 0.11).clamp(1.2, 6.0), trunk);
    final lit = Paint()..color = lighten(foliage, 0.13);
    final shade = Paint()..color = darken(foliage, 0.16);
    const tiers = [
      [0.20, 0.64, 0.36],
      [0.40, 0.82, 0.28],
      [0.60, 1.00, 0.19],
    ];
    for (var i = 0; i < tiers.length; i++) {
      final tier = tiers[i];
      final bottomY = base.dy - height * tier[0];
      final apex = Offset(
        base.dx + (top.dx - base.dx) * tier[1] + sway * tier[1],
        base.dy - height * tier[1],
      );
      for (final side in [-1.0, 1.0]) {
        final half = Path()
          ..moveTo(apex.dx, apex.dy)
          ..lineTo(base.dx + side * height * tier[2], bottomY)
          ..quadraticBezierTo(
            base.dx + side * height * tier[2] * 0.45,
            bottomY + height * 0.045,
            apex.dx,
            bottomY,
          )
          ..close();
        canvas.drawPath(half, side == sunSide ? lit : shade);
      }
    }
  }

  /// Spectateur avec jambes, buste ombré, cheveux et bras qui encouragent.
  static void spectator(
    Canvas canvas, {
    required Offset foot,
    required double height,
    required Color shirt,
    required Color skin,
    required double cheer,
    required double sunSide,
  }) {
    final h = height;
    final w = h * 0.34;
    _groundShadow(canvas, foot, w * 1.5, 0.22);

    final hip = foot.translate(0, -h * 0.38);
    final shoulderY = foot.dy - h * 0.70;
    final legs = Paint()
      ..color = darken(shirt, 0.62)
      ..strokeWidth = math.max(1.0, w * 0.28)
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(hip.translate(-w * 0.18, 0), foot.translate(-w * 0.28, 0), legs);
    canvas.drawLine(hip.translate(w * 0.18, 0), foot.translate(w * 0.28, 0), legs);

    final torso = Path()
      ..moveTo(foot.dx - w * 0.52, shoulderY)
      ..lineTo(foot.dx + w * 0.52, shoulderY)
      ..lineTo(foot.dx + w * 0.34, hip.dy)
      ..lineTo(foot.dx - w * 0.34, hip.dy)
      ..close();
    canvas.drawPath(torso, Paint()..color = shirt);
    canvas.drawLine(
      Offset(foot.dx + sunSide * w * 0.34, shoulderY + 1),
      Offset(foot.dx + sunSide * w * 0.22, hip.dy),
      Paint()
        ..color = lighten(shirt, 0.28)
        ..strokeWidth = math.max(0.8, w * 0.16),
    );

    final armY = shoulderY + h * (0.16 - 0.34 * cheer);
    final arm = Paint()
      ..color = shirt
      ..strokeWidth = math.max(1.0, w * 0.22)
      ..strokeCap = StrokeCap.round;
    final hand = Paint()..color = skin;
    for (final side in [-1.0, 1.0]) {
      final end = Offset(foot.dx + side * w * 1.02, armY);
      canvas.drawLine(Offset(foot.dx + side * w * 0.46, shoulderY + 1), end, arm);
      canvas.drawCircle(end, math.max(0.7, w * 0.13), hand);
    }

    final head = Offset(foot.dx, shoulderY - h * 0.14);
    final r = math.max(1.4, w * 0.40);
    canvas.drawCircle(head, r, hand);
    canvas.drawArc(
      Rect.fromCircle(center: head, radius: r * 1.08),
      math.pi,
      math.pi,
      false,
      Paint()..color = darken(shirt, 0.70),
    );
  }

  /// Damier en perspective : `at(u, v)` projette un point du rectangle (0..1).
  static void checkered(
    Canvas canvas, {
    required Offset? Function(double u, double v) at,
    required int columns,
    required int rows,
    required Color light,
    required Color dark,
  }) {
    final paint = Paint();
    for (var col = 0; col < columns; col++) {
      for (var row = 0; row < rows; row++) {
        final a = at(col / columns, row / rows);
        final b = at((col + 1) / columns, row / rows);
        final c = at((col + 1) / columns, (row + 1) / rows);
        final d = at(col / columns, (row + 1) / rows);
        if (a == null || b == null || c == null || d == null) continue;
        paint.color = (col + row).isEven ? light : dark;
        canvas.drawPath(
          Path()
            ..moveTo(a.dx, a.dy)
            ..lineTo(b.dx, b.dy)
            ..lineTo(c.dx, c.dy)
            ..lineTo(d.dx, d.dy)
            ..close(),
          paint,
        );
      }
    }
  }

  /// Volume d'un mât d'arche : arête éclairée et sphère sommitale.
  static void pylonFinish(Canvas canvas, Offset foot, Offset top, double width, Color color) {
    canvas.drawLine(
      foot.translate(-width * 0.24, 0),
      top.translate(-width * 0.24, 0),
      Paint()
        ..color = Colors.white.withOpacity(0.34)
        ..strokeWidth = math.max(0.8, width * 0.20),
    );
    final radius = math.max(2.0, width * 0.72);
    canvas.drawCircle(
      top,
      radius,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.35, -0.4),
          colors: [lighten(color, 0.65), color, darken(color, 0.45)],
          stops: const [0.0, 0.55, 1.0],
        ).createShader(Rect.fromCircle(center: top, radius: radius)),
    );
  }

  /// Rayons de soleil discrets, limités au ciel.
  static void sunRays(Canvas canvas, Size size, Offset sun, double horizonY, Color color, double time) {
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, 0, size.width, horizonY));
    final length = size.width * 0.55;
    final paint = Paint()
      ..shader = RadialGradient(
        colors: [color.withOpacity(0.16), color.withOpacity(0.0)],
      ).createShader(Rect.fromCircle(center: sun, radius: length));
    for (var i = 0; i < 11; i++) {
      final angle = i * (math.pi * 2 / 11) + math.sin(time * 0.12) * 0.12;
      canvas.drawPath(
        Path()
          ..moveTo(sun.dx, sun.dy)
          ..lineTo(sun.dx + math.cos(angle - 0.05) * length, sun.dy + math.sin(angle - 0.05) * length)
          ..lineTo(sun.dx + math.cos(angle + 0.05) * length, sun.dy + math.sin(angle + 0.05) * length)
          ..close(),
        paint,
      );
    }
    canvas.restore();
  }

  /// Assombrissement doux des bords, pour donner de la profondeur à toute la scène.
  static void vignette(Canvas canvas, Size size, {required bool isNight}) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          radius: 0.95,
          colors: [
            Colors.transparent,
            Colors.transparent,
            Colors.black.withOpacity(isNight ? 0.30 : 0.18),
          ],
          stops: const [0.0, 0.62, 1.0],
        ).createShader(rect),
    );
  }
}

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/buoy_hunt_engine.dart';

/// Plan d'eau en perspective : le kayak est fixe, les balises arrivent vers lui.
class BuoyWaterPainter extends CustomPainter {
  /// Distance affichée (lissée) dans le niveau.
  final double distance;
  final List<BuoyState> buoys;

  /// Avancement 0..1 de l'animation de chaque balise résolue.
  final Map<int, double> resolved;

  /// Horloge d'ondulation, en secondes.
  final double time;
  final bool inZone;

  BuoyWaterPainter({
    required this.distance,
    required this.buoys,
    required this.resolved,
    required this.time,
    required this.inZone,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final horizon = size.height * 0.22;
    final boatY = size.height * 0.80;
    final centerX = size.width / 2;

    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.width, horizon),
      Paint()..color = const Color(0xFF16233D),
    );
    final water = Rect.fromLTWH(0, horizon, size.width, size.height - horizon);
    canvas.drawRect(
      water,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF0B4F6C), Color(0xFF062A45)],
        ).createShader(water),
    );

    // Vaguelettes défilant avec la distance.
    final wave = Paint()
      ..color = Colors.white.withOpacity(0.12)
      ..strokeWidth = 2;
    for (var i = 0; i < 14; i++) {
      final d = (i * 4 - distance) % 56;
      final scale = _scale(d);
      final y = horizon + (boatY - horizon) * scale;
      final sway = math.sin(time * 1.6 + i) * 12;
      for (final side in const [-1.0, 1.0]) {
        final x = centerX + side * size.width * 0.34 * scale + sway;
        canvas.drawLine(Offset(x - 18 * scale, y), Offset(x + 18 * scale, y), wave);
      }
    }

    // Balises, des plus lointaines aux plus proches.
    for (var i = buoys.length - 1; i >= 0; i--) {
      final state = buoys[i];
      final progress = resolved[i] ?? 0.0;
      if (state != BuoyState.pending && progress >= 1) continue;
      final ahead = state == BuoyState.pending ? BuoyHuntEngine.buoyPosition(i) - distance : 0.0;
      if (ahead > 60) continue;
      final scale = _scale(math.max(0.0, ahead));
      final bob = math.sin(time * 3 + i) * 3 * scale;
      final base = Offset(centerX, horizon + (boatY - horizon) * scale + bob);

      if (state == BuoyState.caught) {
        _paintCatch(canvas, base, progress);
      } else {
        _paintBuoy(canvas, base, scale, state == BuoyState.sunk ? progress : 0);
      }
    }

    _paintKayak(canvas, Offset(centerX, boatY + 18));
  }

  double _scale(double ahead) => 14 / (14 + ahead);

  void _paintBuoy(Canvas canvas, Offset base, double scale, double sinking) {
    final radius = 26 * scale;
    final opacity = 1 - sinking;
    final center = base + Offset(0, -radius + sinking * radius * 4);
    canvas.drawCircle(
      center,
      radius,
      Paint()..color = (sinking > 0 ? Colors.blueGrey : Colors.orange).withOpacity(opacity),
    );
    canvas.drawRect(
      Rect.fromCenter(center: center, width: radius * 2, height: radius * 0.45),
      Paint()..color = Colors.white.withOpacity(opacity),
    );
    if (sinking > 0) {
      canvas.drawOval(
        Rect.fromCenter(center: base, width: 90 * sinking, height: 28 * sinking),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = Colors.white.withOpacity(opacity * 0.6),
      );
    }
  }

  void _paintCatch(Canvas canvas, Offset base, double progress) {
    final paint = Paint()..color = const Color(0xFFFFD54A).withOpacity(1 - progress);
    for (var i = 0; i < 10; i++) {
      final angle = i * math.pi / 5;
      final reach = 20 + 60 * progress;
      canvas.drawCircle(
        base + Offset(math.cos(angle) * reach, math.sin(angle) * reach - 30 * progress),
        5 * (1 - progress) + 1,
        paint,
      );
    }
  }

  void _paintKayak(Canvas canvas, Offset center) {
    final hull = Path()
      ..moveTo(center.dx, center.dy - 52)
      ..quadraticBezierTo(center.dx + 24, center.dy, center.dx, center.dy + 40)
      ..quadraticBezierTo(center.dx - 24, center.dy, center.dx, center.dy - 52);
    canvas.drawPath(hull, Paint()..color = inZone ? const Color(0xFF22C55E) : const Color(0xFFEF4444));
    canvas.drawCircle(center, 9, Paint()..color = Colors.white);
    final swing = math.sin(time * 4) * 10;
    canvas.drawLine(
      center + Offset(-46, swing),
      center + Offset(46, -swing),
      Paint()
        ..color = Colors.white70
        ..strokeWidth = 3,
    );
  }

  @override
  bool shouldRepaint(BuoyWaterPainter oldDelegate) => true;
}

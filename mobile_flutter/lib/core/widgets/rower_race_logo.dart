import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Icône circulaire officielle RowerRace basée sur `assets/images/rowerrace-logo.png`.
class RowerRaceBrandIcon extends StatelessWidget {
  final double size;

  const RowerRaceBrandIcon({
    super.key,
    this.size = 20,
  });

  @override
  Widget build(BuildContext context) {
    return ClipOval(
      child: Image.asset(
        'assets/images/rowerrace-logo.png',
        width: size,
        height: size,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
        semanticLabel: 'RowerRace',
      ),
    );
  }
}

/// Logo vectoriel Rower Race fidèle à l'en-tête du frontweb.
class RowerRaceLogo extends StatelessWidget {
  final double size;
  final bool showTitle;
  final double fontSize;

  const RowerRaceLogo({
    super.key,
    this.size = 34,
    this.showTitle = true,
    this.fontSize = 18,
  });

  @override
  Widget build(BuildContext context) {
    final emblem = SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _RowerRaceLogoPainter(),
      ),
    );

    if (!showTitle) return emblem;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        emblem,
        const SizedBox(width: 10),
        ShaderMask(
          blendMode: BlendMode.srcIn,
          shaderCallback: (bounds) => const LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: [
              Color(0xFF00E5FF),
              Color(0xFF6EE7B7),
              Color(0xFFFACC15),
              Color(0xFFFB923C),
              Color(0xFFF43F5E),
            ],
            stops: [0.0, 0.25, 0.5, 0.75, 1.0],
          ).createShader(bounds),
          child: Text(
            'ROWER RACE',
            style: TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w900,
              fontSize: fontSize,
              letterSpacing: 0.8,
            ),
          ),
        ),
      ],
    );
  }
}

class _RowerRaceLogoPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 100.0;
    canvas.save();
    canvas.scale(s, s);

    // 1. Cercle de fond + bordure dégradée cyan -> rose
    const center = Offset(50, 50);
    canvas.drawCircle(
      center,
      46,
      Paint()..color = const Color(0xFF080E1E),
    );
    canvas.drawCircle(
      center,
      46,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF00F0FF), Color(0xFFFF0055)],
        ).createShader(const Rect.fromLTWH(4, 4, 92, 92)),
    );

    // 2. Vague d'eau cyan
    final wavePath = Path()
      ..moveTo(16, 64)
      ..cubicTo(34, 58, 66, 58, 84, 64);
    canvas.drawPath(
      wavePath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round
        ..color = const Color(0xCC00F0FF),
    );

    // 3. Coque du kayak dégradée rose -> orange -> jaune
    final hullPath = Path()
      ..moveTo(12, 50)
      ..cubicTo(24, 43, 76, 43, 88, 50)
      ..cubicTo(76, 57, 24, 57, 12, 50)
      ..close();
    canvas.drawPath(
      hullPath,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [
            Color(0xFFFF0055),
            Color(0xFFFF6600),
            Color(0xFFFFE600),
          ],
          stops: [0.0, 0.5, 1.0],
        ).createShader(const Rect.fromLTWH(12, 43, 76, 14)),
    );

    // 4. Cockpit sombre bordé jaune
    final cockpitRect = Rect.fromCenter(center: const Offset(50, 50), width: 18, height: 7);
    canvas.drawOval(cockpitRect, Paint()..color = const Color(0xFF060913));
    canvas.drawOval(
      cockpitRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = const Color(0xFFFFE600),
    );

    // 5. Tête du rameur
    canvas.drawCircle(const Offset(50, 33), 5, Paint()..color = const Color(0xFF00F0FF));
    canvas.drawCircle(
      const Offset(50, 33),
      5,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = Colors.white,
    );

    // 6. Pagaie double
    canvas.drawLine(
      const Offset(28, 26),
      const Offset(72, 74),
      Paint()
        ..color = Colors.white
        ..strokeWidth = 3.5
        ..strokeCap = StrokeCap.round,
    );

    final bladePaint = Paint()..color = const Color(0xFFFF0055);
    _drawRotatedOval(canvas, const Offset(26, 24), 12, 6, -35 * math.pi / 180, bladePaint);
    _drawRotatedOval(canvas, const Offset(74, 76), 12, 6, -35 * math.pi / 180, bladePaint);

    // 7. Étoile jaune au sommet
    final starPath = Path()
      ..moveTo(50, 14)
      ..lineTo(52, 19)
      ..lineTo(57, 20)
      ..lineTo(53, 23)
      ..lineTo(54, 28)
      ..lineTo(50, 25)
      ..lineTo(46, 28)
      ..lineTo(47, 23)
      ..lineTo(43, 20)
      ..lineTo(48, 19)
      ..close();
    canvas.drawPath(starPath, Paint()..color = const Color(0xFFFFE600));

    canvas.restore();
  }

  void _drawRotatedOval(Canvas canvas, Offset center, double w, double h, double angleRad, Paint paint) {
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(angleRad);
    canvas.drawOval(Rect.fromCenter(center: Offset.zero, width: w, height: h), paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

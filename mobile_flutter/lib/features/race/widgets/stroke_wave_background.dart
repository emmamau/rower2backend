import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

/// Graphique de fond fluide représentant la force instantanée (hauteur)
/// et le travail du coup de rame (largeur).
/// La jauge revient progressivement à 0 entre chaque coup et la vague
/// précédente est écrasée de manière fluide par le nouveau coup de rame.
class StrokeWaveBackground extends StatefulWidget {
  final double instantForce;
  final double strokeWork;
  final int strokeCount;
  final bool isActive;

  const StrokeWaveBackground({
    super.key,
    required this.instantForce,
    required this.strokeWork,
    required this.strokeCount,
    required this.isActive,
  });

  @override
  State<StrokeWaveBackground> createState() => _StrokeWaveBackgroundState();
}

class _StrokeWaveBackgroundState extends State<StrokeWaveBackground>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  Duration _lastTick = Duration.zero;

  double _currentHeight = 0.0; // 0..1 (force)
  double _currentWidth = 0.35; // 0.22..0.96 (travail)
  double _prevHeight = 0.0; // Vague précédente en train d'être écrasée
  double _prevWidth = 0.35;
  double _prevOpacity = 0.0;

  double _phase = 0.0;
  int _lastStrokeCount = 0;
  double _lastForce = 0.0;

  @override
  void initState() {
    super.initState();
    _lastStrokeCount = widget.strokeCount;
    _lastForce = widget.instantForce;
    _ticker = createTicker(_onTick)..start();
  }

  @override
  void didUpdateWidget(covariant StrokeWaveBackground oldWidget) {
    super.didUpdateWidget(oldWidget);

    final bool newStrokeDetected = widget.strokeCount > _lastStrokeCount ||
        (widget.instantForce > 60 && _lastForce <= 30);

    if (newStrokeDetected && widget.isActive) {
      // L'ancienne vague est capturée puis écrasée par la nouvelle
      if (_currentHeight > 0.04) {
        _prevHeight = _currentHeight;
        _prevWidth = _currentWidth;
        _prevOpacity = 0.85;
      }
    }

    _lastStrokeCount = widget.strokeCount;
    _lastForce = widget.instantForce;
  }

  void _onTick(Duration elapsed) {
    final dt = _lastTick == Duration.zero
        ? 0.016
        : ((elapsed - _lastTick).inMicroseconds / 1000000.0).clamp(0.001, 0.05);
    _lastTick = elapsed;

    _phase += dt * 2.2;
    if (_phase > math.pi * 200) {
      _phase -= math.pi * 200;
    }

    final double targetH = widget.isActive
        ? (widget.instantForce / 750.0).clamp(0.0, 1.0)
        : 0.0;
    final double targetW = widget.strokeWork > 0
        ? (0.24 + (widget.strokeWork / 650.0) * 0.72).clamp(0.24, 0.96)
        : 0.32;

    // Montée rapide sur le tirage, retour progressif vers 0 entre chaque coup
    final double hRate = targetH > _currentHeight ? 11.0 : 1.55;
    _currentHeight += (targetH - _currentHeight) * (1.0 - math.exp(-hRate * dt));
    if (_currentHeight < 0.002 && targetH == 0.0) {
      _currentHeight = 0.0;
    }

    _currentWidth += (targetW - _currentWidth) * (1.0 - math.exp(-5.0 * dt));

    // Écrasement progressif de la vague précédente par la nouvelle vague
    if (_prevOpacity > 0.0) {
      _prevHeight *= math.exp(-3.4 * dt);
      _prevOpacity = (_prevOpacity - dt * 1.9).clamp(0.0, 1.0);
    }

    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: CustomPaint(
        painter: _StrokeWavePainter(
          heightRatio: _currentHeight,
          widthRatio: _currentWidth,
          prevHeightRatio: _prevHeight,
          prevWidthRatio: _prevWidth,
          prevOpacity: _prevOpacity,
          phase: _phase,
        ),
        size: Size.infinite,
      ),
    );
  }
}

class _StrokeWavePainter extends CustomPainter {
  final double heightRatio;
  final double widthRatio;
  final double prevHeightRatio;
  final double prevWidthRatio;
  final double prevOpacity;
  final double phase;

  _StrokeWavePainter({
    required this.heightRatio,
    required this.widthRatio,
    required this.prevHeightRatio,
    required this.prevWidthRatio,
    required this.prevOpacity,
    required this.phase,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    // 1. Onde ambiante très légère au bas de l'écran (effet d'incrustation)
    _drawAmbientBaseWave(canvas, size);

    // 2. Vague précédente en cours d'écrasement
    if (prevOpacity > 0.02 && prevHeightRatio > 0.01) {
      _drawBellWave(
        canvas,
        size,
        hRatio: prevHeightRatio,
        wRatio: prevWidthRatio,
        fillOpacity: 0.08 * prevOpacity,
        strokeOpacity: 0.14 * prevOpacity,
        phaseShift: phase * 0.8 + 1.2,
      );
    }

    // 3. Vague instantanée active (Force = hauteur, Travail = largeur)
    if (heightRatio > 0.005) {
      _drawBellWave(
        canvas,
        size,
        hRatio: heightRatio,
        wRatio: widthRatio,
        fillOpacity: 0.18,
        strokeOpacity: 0.32,
        phaseShift: phase,
      );
    }
  }

  void _drawAmbientBaseWave(Canvas canvas, Size size) {
    final path = Path();
    final baseY = size.height * 0.94;
    path.moveTo(0, size.height);
    path.lineTo(0, baseY);

    const steps = 40;
    for (int i = 0; i <= steps; i++) {
      final t = i / steps;
      final x = t * size.width;
      final ripple = math.sin(t * math.pi * 3.0 + phase * 0.6) * 6.0 +
          math.cos(t * math.pi * 5.0 - phase * 0.4) * 3.0;
      path.lineTo(x, baseY + ripple);
    }
    path.lineTo(size.width, size.height);
    path.close();

    final paint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          const Color(0xFF00F0FF).withOpacity(0.06),
          const Color(0xFF0055AA).withOpacity(0.02),
        ],
      ).createShader(Rect.fromLTWH(0, baseY - 12, size.width, size.height - baseY + 12));

    canvas.drawPath(path, paint);
  }

  void _drawBellWave(
    Canvas canvas,
    Size size, {
    required double hRatio,
    required double wRatio,
    required double fillOpacity,
    required double strokeOpacity,
    required double phaseShift,
  }) {
    final maxWaveH = size.height * 0.78 * hRatio;
    final halfWidth = (size.width * wRatio) * 0.5;
    final centerX = size.width * 0.5;
    final sigma = math.max(halfWidth * 0.44, 24.0);

    final path = Path();
    path.moveTo(0, size.height);

    const steps = 72;
    final List<Offset> crestPoints = <Offset>[];

    for (int i = 0; i <= steps; i++) {
      final t = i / steps;
      final x = t * size.width;
      final dx = x - centerX;
      // Enveloppe gaussienne : plus le travail est élevé, plus la cloche est large
      final envelope = math.exp(-(dx * dx) / (2.0 * sigma * sigma));
      final ripple = 1.0 + 0.055 * math.sin(t * math.pi * 6.0 + phaseShift);
      final h = maxWaveH * envelope * ripple;
      final y = size.height - h;
      crestPoints.add(Offset(x, y));
      path.lineTo(x, y);
    }

    path.lineTo(size.width, size.height);
    path.close();

    final fillPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          const Color(0xFF00F0FF).withOpacity(fillOpacity),
          const Color(0xFF0088FF).withOpacity(fillOpacity * 0.45),
          const Color(0xFF003366).withOpacity(0.02),
        ],
      ).createShader(Rect.fromLTWH(0, size.height - maxWaveH, size.width, maxWaveH));

    canvas.drawPath(path, fillPaint);

    // Ligne de crête lumineuse très discrète
    final crestPath = Path();
    if (crestPoints.isNotEmpty) {
      crestPath.moveTo(crestPoints.first.dx, crestPoints.first.dy);
      for (int i = 1; i < crestPoints.length; i++) {
        crestPath.lineTo(crestPoints[i].dx, crestPoints[i].dy);
      }
    }
    final strokePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..color = const Color(0xFF00F0FF).withOpacity(strokeOpacity);

    canvas.drawPath(crestPath, strokePaint);
  }

  @override
  bool shouldRepaint(covariant _StrokeWavePainter oldDelegate) {
    return oldDelegate.heightRatio != heightRatio ||
        oldDelegate.widthRatio != widthRatio ||
        oldDelegate.prevHeightRatio != prevHeightRatio ||
        oldDelegate.prevOpacity != prevOpacity ||
        oldDelegate.phase != phase;
  }
}

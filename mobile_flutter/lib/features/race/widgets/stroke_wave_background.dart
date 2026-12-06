import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

/// Moteur de calcul pur pour le graphique de force/puissance en arrière-plan du Cockpit.
/// - Déclenche une impulsion non bloquante à chaque nouveau coup de rame (même à 32-40+ SPM
///   ou en cas de saut de strokeCount > 1).
/// - Normalise dynamiquement la hauteur sur `max(250, maxSessionWatts)` afin qu'un effort
///   modéré (120 W) se distingue nettement d'un effort soutenu (250 W+).
/// - Gère à la fois les sources avec courbe de force temps réel (SmartRow) et les sources
///   uniquement puissance/coups (FTMS, rameur virtuel).
class StrokeWaveEngine extends ChangeNotifier {
  static const double minScaleWatts = 250.0;
  static const double maxScaleWattsCap = 1200.0;
  static const double minScaleForce = 600.0;
  static const double maxScaleForceCap = 1400.0;

  double _currentHeight = 0.0; // 0..1
  double _currentWidth = 0.36; // 0.24..0.96
  double _prevHeight = 0.0;
  double _prevWidth = 0.36;
  double _prevOpacity = 0.0;
  double _phase = 0.0;

  // État d'impulsion par coup de rame
  bool _pulseActive = false;
  double _pulseElapsed = 0.0;
  double _pulseDuration = 2.0;
  double _pulsePeakHeight = 0.0;
  double _timeSinceLastTrigger = 99.0;
  bool _lastTriggerWasForceCatch = false;

  // Échelle dynamique de session
  double _sessionMaxWatts = minScaleWatts;
  double _sessionMaxForce = minScaleForce;

  // Suivi des entrées télémétriques
  int _lastStrokeCount = 0;
  double _lastForce = 0.0;
  double _instantForce = 0.0;
  int _instantPower = 0;
  double _strokeWork = 0.0;
  double _strokeRate = 0.0;
  bool _isActive = false;
  bool _hasEverSeenStrokeIncrement = false;
  bool _hasDynamicForceCurve = false;

  double get heightRatio => _currentHeight;
  double get widthRatio => _currentWidth;
  double get prevHeightRatio => _prevHeight;
  double get prevWidthRatio => _prevWidth;
  double get prevOpacity => _prevOpacity;
  double get phase => _phase;
  double get sessionMaxWatts => _sessionMaxWatts;
  bool get isPulseActive => _pulseActive;

  void resetSessionScale() {
    _sessionMaxWatts = minScaleWatts;
    _sessionMaxForce = minScaleForce;
    _hasEverSeenStrokeIncrement = false;
    _hasDynamicForceCurve = false;
  }

  /// Met à jour les métriques courantes et déclenche une nouvelle impulsion
  /// dès qu'un coup de rame est détecté (sans jamais bloquer sur le cycle précédent).
  void updateTelemetry({
    required double instantForce,
    required int instantPower,
    required double strokeWork,
    required int strokeCount,
    required double strokeRate,
    required bool isActive,
  }) {
    final bool wasInactive = !_isActive;
    _instantForce = instantForce;
    _instantPower = instantPower;
    _strokeWork = strokeWork;
    _strokeRate = strokeRate;
    _isActive = isActive;

    // Réinitialisation propre si nouvelle session / re-tare
    if (strokeCount < _lastStrokeCount || (wasInactive && isActive && strokeCount == 0)) {
      _lastStrokeCount = strokeCount;
      if (strokeCount == 0 && instantPower <= 0 && instantForce <= 0) {
        resetSessionScale();
      }
    }

    // Mise à jour de l'échelle dynamique de session
    if (isActive && instantPower > 0) {
      final double clampedW = instantPower.toDouble().clamp(0.0, maxScaleWattsCap);
      if (clampedW > _sessionMaxWatts) {
        _sessionMaxWatts = clampedW;
      }
    }
    if (isActive && instantForce > 0) {
      final double clampedF = instantForce.clamp(0.0, maxScaleForceCap);
      if (clampedF > _sessionMaxForce) {
        _sessionMaxForce = clampedF;
      }
    }

    // Détection d'une vraie courbe de force temps réel (ex: SmartRow qui retombe < 40 entre deux coups)
    if (isActive && instantPower > 20 && instantForce <= 25.0) {
      _hasDynamicForceCurve = true;
    }

    final int dStrokes = strokeCount > _lastStrokeCount ? strokeCount - _lastStrokeCount : 0;
    final bool strokeIncremented = dStrokes > 0;
    final bool forceCatchDetected =
        isActive && instantForce > 55.0 && _lastForce <= 25.0;

    if (strokeIncremented) {
      _hasEverSeenStrokeIncrement = true;
    }

    if (isActive) {
      final double effortRatio = _computeEffortRatio();
      if (strokeIncremented) {
        // Si une attaque de force SmartRow vient tout juste de lancer l'impulsion (< 0.45s),
        // on ajuste simplement le pic au lieu de doubler visuellement le même coup.
        if (_pulseActive &&
            _lastTriggerWasForceCatch &&
            _timeSinceLastTrigger < 0.45 &&
            dStrokes == 1) {
          _pulsePeakHeight = math.max(_pulsePeakHeight, math.max(effortRatio, 0.22));
          _lastTriggerWasForceCatch = false;
        } else {
          _triggerStrokePulse(effortRatio, fromForceCatch: false);
        }
      } else if (forceCatchDetected && _timeSinceLastTrigger >= 0.45) {
        _triggerStrokePulse(effortRatio, fromForceCatch: true);
      } else if (_pulseActive && _pulseElapsed < _pulseDuration * 0.35) {
        // Pendant la montée du coup, suivre un éventuel pic de puissance/force plus élevé
        _pulsePeakHeight = math.max(_pulsePeakHeight, effortRatio);
      }
    }

    _lastStrokeCount = strokeCount;
    _lastForce = instantForce;
  }

  double _computeEffortRatio() {
    final double powerRatio = _instantPower > 0
        ? (_instantPower / _sessionMaxWatts).clamp(0.0, 1.0)
        : 0.0;
    final double forceRatio = _instantForce > 0.0
        ? (_instantForce / _sessionMaxForce).clamp(0.0, 1.0)
        : 0.0;

    if (_hasDynamicForceCurve && forceRatio > 0.0) {
      return math.max(powerRatio, forceRatio);
    }
    if (powerRatio > 0.0) {
      return powerRatio;
    }
    return forceRatio;
  }

  void _triggerStrokePulse(double effortRatio, {required bool fromForceCatch}) {
    // Capture l'onde courante pour l'écraser en douceur derrière la nouvelle
    if (_currentHeight > 0.04) {
      _prevHeight = _currentHeight;
      _prevWidth = _currentWidth;
      _prevOpacity = 0.85;
    }

    // Durée du cycle adaptée à la cadence (gère sans blocage de 14 à 45+ SPM)
    final double cycleSec = _strokeRate > 10.0
        ? (60.0 / _strokeRate).clamp(1.15, 3.2)
        : 2.0;

    _pulseActive = true;
    _pulseElapsed = 0.0;
    _pulseDuration = cycleSec;
    _pulsePeakHeight = effortRatio.clamp(0.18, 1.0);
    _timeSinceLastTrigger = 0.0;
    _lastTriggerWasForceCatch = fromForceCatch;
  }

  /// Avance la simulation d'animation de [dt] secondes (appelé à 60 fps par le Ticker).
  void step(double dt) {
    final double safeDt = dt.clamp(0.001, 0.05);

    _phase += safeDt * 2.2;
    if (_phase > math.pi * 200) {
      _phase -= math.pi * 200;
    }
    _timeSinceLastTrigger = math.min(_timeSinceLastTrigger + safeDt, 99.0);

    double targetH = 0.0;

    if (_isActive) {
      final double effortRatio = _computeEffortRatio();

      if (_pulseActive) {
        _pulseElapsed += safeDt;
        final double progress = (_pulseElapsed / _pulseDuration).clamp(0.0, 1.0);
        const double attackFrac = 0.24;

        double envelope;
        if (progress < attackFrac) {
          // Montée franche et organique sur la phase de tirage (drive)
          final double u = progress / attackFrac;
          envelope = math.sin(u * math.pi * 0.5);
        } else {
          // Retour fluide vers la glisse sur la phase de récupération (recovery)
          final double u = (progress - attackFrac) / (1.0 - attackFrac);
          envelope = math.pow(1.0 - u, 1.85).toDouble();
        }

        // Si la source fournit une vraie force temps réel (SmartRow) pendant le tirage,
        // l'enveloppe ne bride jamais la hauteur réelle.
        final double liveForceRatio = _hasDynamicForceCurve
            ? (_instantForce / _sessionMaxForce).clamp(0.0, 1.0)
            : 0.0;

        targetH = math.max(_pulsePeakHeight * envelope, liveForceRatio);

        if (progress >= 1.0) {
          _pulseActive = false;
        }
      } else if (effortRatio > 0.0) {
        if (!_hasEverSeenStrokeIncrement && _timeSinceLastTrigger > 1.2) {
          // Mode continu fluide pour sources sans strokeCount (pulsation douce au rythme de la cadence)
          final double freqHz = _strokeRate > 10.0 ? (_strokeRate / 60.0) : 0.45;
          final double wave = 0.55 + 0.45 * math.sin(_phase * freqHz * 2.0);
          targetH = (effortRatio * wave).clamp(0.0, 1.0);
        } else if (_hasDynamicForceCurve && _instantForce > 15.0) {
          targetH = (_instantForce / _sessionMaxForce).clamp(0.0, 1.0);
        } else {
          // Entre deux coups : glisse résiduelle très légère avant le coup suivant
          targetH = effortRatio * 0.08;
        }
      }
    } else {
      _pulseActive = false;
      targetH = 0.0;
    }

    final double effectiveWork = _strokeWork > 0.0
        ? _strokeWork
        : (_instantPower > 0 && _strokeRate > 8.0
            ? (_instantPower * 60.0) / _strokeRate
            : _instantPower * 2.2);

    final double targetW = effectiveWork > 0.0
        ? (0.26 + (effectiveWork / 650.0) * 0.68).clamp(0.26, 0.94)
        : 0.34;

    // Suivi réactif en montée, retour fluide en descente
    final double hRate = targetH > _currentHeight ? 14.0 : 4.2;
    _currentHeight += (targetH - _currentHeight) * (1.0 - math.exp(-hRate * safeDt));
    if (_currentHeight < 0.002 && targetH == 0.0) {
      _currentHeight = 0.0;
    }

    _currentWidth += (targetW - _currentWidth) * (1.0 - math.exp(-5.5 * safeDt));

    // Écrasement progressif de la vague précédente par la nouvelle vague
    if (_prevOpacity > 0.0) {
      _prevHeight *= math.exp(-3.6 * safeDt);
      _prevOpacity = (_prevOpacity - safeDt * 2.1).clamp(0.0, 1.0);
    }

    notifyListeners();
  }
}

/// Graphique de fond fluide représentant l'effort de chaque coup de rame
/// (hauteur proportionnelle à la puissance/force normalisée dynamiquement,
/// largeur proportionnelle au travail du coup).
/// Isolé dans un [RepaintBoundary] avec [CustomPainter] écoutant [StrokeWaveEngine]
/// afin d'éviter tout `setState` sur la page Cockpit à 60 fps.
class StrokeWaveBackground extends StatefulWidget {
  final double instantForce;
  final int instantPower;
  final double strokeWork;
  final int strokeCount;
  final double strokeRate;
  final bool isActive;

  const StrokeWaveBackground({
    super.key,
    required this.instantForce,
    this.instantPower = 0,
    required this.strokeWork,
    required this.strokeCount,
    this.strokeRate = 0.0,
    required this.isActive,
  });

  @override
  State<StrokeWaveBackground> createState() => _StrokeWaveBackgroundState();
}

class _StrokeWaveBackgroundState extends State<StrokeWaveBackground>
    with SingleTickerProviderStateMixin {
  late final StrokeWaveEngine _engine;
  late final Ticker _ticker;
  Duration _lastTick = Duration.zero;

  @override
  void initState() {
    super.initState();
    _engine = StrokeWaveEngine();
    _syncEngine();
    _ticker = createTicker(_onTick)..start();
  }

  @override
  void didUpdateWidget(covariant StrokeWaveBackground oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncEngine();
  }

  void _syncEngine() {
    _engine.updateTelemetry(
      instantForce: widget.instantForce,
      instantPower: widget.instantPower,
      strokeWork: widget.strokeWork,
      strokeCount: widget.strokeCount,
      strokeRate: widget.strokeRate,
      isActive: widget.isActive,
    );
  }

  void _onTick(Duration elapsed) {
    final double dt = _lastTick == Duration.zero
        ? 0.016
        : ((elapsed - _lastTick).inMicroseconds / 1000000.0).clamp(0.001, 0.05);
    _lastTick = elapsed;
    _engine.step(dt);
  }

  @override
  void dispose() {
    _ticker.dispose();
    _engine.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: IgnorePointer(
        child: CustomPaint(
          painter: _StrokeWavePainter(engine: _engine),
          size: Size.infinite,
        ),
      ),
    );
  }
}

class _StrokeWavePainter extends CustomPainter {
  final StrokeWaveEngine engine;

  _StrokeWavePainter({required this.engine}) : super(repaint: engine);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    final double phase = engine.phase;
    final double heightRatio = engine.heightRatio;
    final double widthRatio = engine.widthRatio;
    final double prevHeightRatio = engine.prevHeightRatio;
    final double prevWidthRatio = engine.prevWidthRatio;
    final double prevOpacity = engine.prevOpacity;

    // 1. Onde ambiante très légère au bas de l'écran (effet d'incrustation)
    _drawAmbientBaseWave(canvas, size, phase);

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

    // 3. Vague instantanée active (Effort = hauteur, Travail = largeur)
    if (heightRatio > 0.005) {
      _drawBellWave(
        canvas,
        size,
        hRatio: heightRatio,
        wRatio: widthRatio,
        fillOpacity: 0.17,
        strokeOpacity: 0.30,
        phaseShift: phase,
      );
    }
  }

  void _drawAmbientBaseWave(Canvas canvas, Size size, double phase) {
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
    return oldDelegate.engine != engine;
  }
}

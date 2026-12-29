import '../models/rowing_metrics.dart';

/// Stabilise les métriques BLE entre les coups de rame (anti-scintillement 4,5 s)
/// et lisse la cadence (SPM) native de la source sur les N derniers coups valides
/// (tampon circulaire, 3 coups par défaut) sans recalculer le SPM à partir des
/// intervalles de réception BLE bruités.
class RowingMetricsStabilizer {
  /// Plafond physique au-delà duquel une trame SPM est considérée corrompue.
  static const double maxValidSpm = 60.0;

  final int holdDurationMs;
  int _spmSmoothingWindow;

  int? _lastActiveMs;
  int? _lastProgressMs;
  bool _hasSeenNativeProgress = false;
  int _lastObservedStrokeCount = 0;
  int _lastObservedDistance = 0;
  double _lastRawSpm = 0.0;
  int? _lastFallbackSampleMs;

  int _heldPower = 0;
  int _heldPace = 0;
  double _heldSpm = 0.0;

  final List<double> _spmWindowBuffer = <double>[];

  RowingMetricsStabilizer({
    this.holdDurationMs = 4500,
    int spmSmoothingWindow = 3,
  }) : _spmSmoothingWindow = spmSmoothingWindow.clamp(1, 10);

  int get spmSmoothingWindow => _spmSmoothingWindow;

  set spmSmoothingWindow(int value) {
    final int next = value.clamp(1, 10);
    _spmSmoothingWindow = next;
    while (_spmWindowBuffer.length > _spmSmoothingWindow) {
      _spmWindowBuffer.removeAt(0);
    }
    if (_spmWindowBuffer.isNotEmpty) {
      _heldSpm = _computeSmoothedSpm();
    }
  }

  void reset() {
    _lastActiveMs = null;
    _lastProgressMs = null;
    _hasSeenNativeProgress = false;
    _lastObservedStrokeCount = 0;
    _lastObservedDistance = 0;
    _lastRawSpm = 0.0;
    _lastFallbackSampleMs = null;
    _heldPower = 0;
    _heldPace = 0;
    _heldSpm = 0.0;
    _spmWindowBuffer.clear();
  }

  double _computeSmoothedSpm() {
    if (_spmWindowBuffer.isEmpty) return 0.0;
    double sum = 0.0;
    for (final double v in _spmWindowBuffer) {
      sum += v;
    }
    final double avg = sum / _spmWindowBuffer.length;
    return double.parse(avg.toStringAsFixed(1));
  }

  void _pushSpmSample(double spm) {
    _spmWindowBuffer.add(spm);
    while (_spmWindowBuffer.length > _spmSmoothingWindow) {
      _spmWindowBuffer.removeAt(0);
    }
  }

  /// Stabilise une nouvelle trame décodée à l'instant [nowMs] (epoch ms).
  RowingMetrics stabilize(RowingMetrics raw, {int? nowMs}) {
    final int ts = nowMs ?? DateTime.now().millisecondsSinceEpoch;

    // 1. Suivi de progression des coups et de la distance
    if (raw.strokeCount < _lastObservedStrokeCount) {
      // Réinitialisation matérielle / re-tare détectée
      _spmWindowBuffer.clear();
      _lastObservedStrokeCount = raw.strokeCount;
      _lastFallbackSampleMs = null;
    }

    final int dStrokes = raw.strokeCount > _lastObservedStrokeCount
        ? raw.strokeCount - _lastObservedStrokeCount
        : 0;
    final bool strokeProgressed = dStrokes > 0;
    final bool distanceProgressed = raw.totalDistance > _lastObservedDistance;

    _lastObservedStrokeCount = raw.strokeCount;
    _lastObservedDistance = raw.totalDistance;

    if (strokeProgressed || distanceProgressed) {
      _hasSeenNativeProgress = true;
      _lastProgressMs = ts;
    }

    // 2. Priorité stricte à la cadence native de la source (rejet uniquement si <= 0 ou > 60 SPM)
    final bool isValidNativeSpm =
        raw.strokeRate > 0.0 && raw.strokeRate <= maxValidSpm;

    if (isValidNativeSpm) {
      if (strokeProgressed) {
        _pushSpmSample(raw.strokeRate);
        _lastFallbackSampleMs = ts;
      } else if (_spmWindowBuffer.isEmpty) {
        _pushSpmSample(raw.strokeRate);
        _lastFallbackSampleMs = ts;
      } else if (raw.strokeCount == 0 &&
          raw.strokeRate != _lastRawSpm &&
          (_lastFallbackSampleMs == null || (ts - _lastFallbackSampleMs!) >= 900)) {
        // Fallback pour les sources FTMS qui n'incrémentent pas strokeCount
        _pushSpmSample(raw.strokeRate);
        _lastFallbackSampleMs = ts;
      }
      _lastRawSpm = raw.strokeRate;
    }

    final double smoothedSpm = _computeSmoothedSpm();

    // 3. Détection d'activité réelle sur ce paquet (tolère les trames partielles :
    //    watts seuls, allure seule, cadence seule, distance seule ou coups seuls).
    //    Garde-fou matériel : si le rameur fournit distance/coups natifs et qu'aucun des deux
    //    n'a progressé depuis >= holdDurationMs (et force <= 15 N), le rameur est à l'arrêt même
    //    s'il répète encore sa dernière puissance/cadence figée.
    final bool hasActivePower = raw.instantPower > 0;
    final bool hasActivePace = raw.instantPace > 0 && raw.instantPace < 600;
    final bool hasActiveForce = raw.instantForce > 15.0;
    final bool hasActiveSpm = isValidNativeSpm && raw.strokeRate >= 8.0;
    if (hasActiveForce) {
      _lastProgressMs = ts;
    }
    final bool staleWithoutProgress = _hasSeenNativeProgress &&
        !strokeProgressed &&
        !distanceProgressed &&
        !hasActiveForce &&
        _lastProgressMs != null &&
        (ts - _lastProgressMs!) >= holdDurationMs;

    final bool isActivelyRowing = !staleWithoutProgress &&
        (hasActivePower ||
            hasActivePace ||
            hasActiveForce ||
            hasActiveSpm ||
            strokeProgressed ||
            distanceProgressed);

    if (isActivelyRowing) {
      _lastActiveMs = ts;
      if (raw.instantPower > 0) {
        _heldPower = raw.instantPower;
      }
      if (raw.instantPace > 0 && raw.instantPace < 600) {
        _heldPace = raw.instantPace;
      }
      if (smoothedSpm > 0.0) {
        _heldSpm = smoothedSpm;
      }
    } else if (!staleWithoutProgress &&
        isValidNativeSpm &&
        _lastActiveMs != null &&
        (ts - _lastActiveMs!) < holdDurationMs &&
        smoothedSpm > 0.0) {
      _heldSpm = smoothedSpm;
    }

    // 4. Maintien anti-scintillement entre les coups (phase de récupération)
    final bool withinHold = !staleWithoutProgress &&
        _lastActiveMs != null &&
        (ts - _lastActiveMs!) < holdDurationMs;

    int finalPower = raw.instantPower;
    int finalPace = raw.instantPace;
    double finalSpm = smoothedSpm;
    bool finalMoving = raw.isMoving;

    if (withinHold) {
      if (finalPower <= 0 && _heldPower > 0) {
        finalPower = _heldPower;
      }
      if (finalPace <= 0 && _heldPace > 0) {
        finalPace = _heldPace;
      }
      if (finalSpm <= 0.0 && _heldSpm > 0.0) {
        finalSpm = _heldSpm;
      }
      if (finalPower > 0 || finalSpm > 0.0 || finalPace > 0 || raw.isMoving || isActivelyRowing) {
        finalMoving = true;
      }
    } else if (!isActivelyRowing) {
      _heldPower = 0;
      _heldPace = 0;
      _heldSpm = 0.0;
      _spmWindowBuffer.clear();
      _lastFallbackSampleMs = null;
      finalPower = 0;
      finalPace = 0;
      finalSpm = 0.0;
      finalMoving = false;
    }

    // Dérivation de travail si absent en mode FTMS avec cadence lissée
    double finalWork = raw.strokeWork;
    if (finalWork <= 0.0 && finalPower > 0 && finalSpm > 0.0) {
      finalWork = (finalPower * 60.0) / finalSpm;
    }

    return raw.copyWith(
      instantPower: finalPower,
      instantPace: finalPace,
      strokeRate: finalSpm,
      isMoving: finalMoving,
      strokeWork: finalWork,
    );
  }

  /// Vérifie à 1 Hz si le délai de maintien est expiré pour remettre à 0 à l'arrêt.
  RowingMetrics? checkIdleTimeout(RowingMetrics current, {int? nowMs}) {
    final int ts = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    if (_lastActiveMs != null && (ts - _lastActiveMs!) < holdDurationMs) {
      return null;
    }
    if (current.instantPower == 0 &&
        current.instantPace == 0 &&
        current.strokeRate == 0.0 &&
        current.instantForce == 0.0 &&
        !current.isMoving) {
      return null;
    }
    _heldPower = 0;
    _heldPace = 0;
    _heldSpm = 0.0;
    _spmWindowBuffer.clear();
    _lastFallbackSampleMs = null;
    return current.copyWith(
      instantPower: 0,
      instantPace: 0,
      strokeRate: 0.0,
      instantForce: 0.0,
      isMoving: false,
    );
  }
}

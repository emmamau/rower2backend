import '../models/rowing_metrics.dart';

/// Stabilise les métriques BLE entre les coups de rame (anti-scintillement 3,8s)
/// et corrige les cadences (SPM) aberrantes ou doublées en croisant avec l'intervalle réel des coups.
class RowingMetricsStabilizer {
  final int holdDurationMs;

  int? _lastActiveMs;
  int? _lastStrokeTimestampMs;
  int _lastObservedStrokeCount = 0;
  int _lastObservedDistance = 0;

  int _heldPower = 0;
  int _heldPace = 0;
  double _heldSpm = 0.0;
  double? _smoothedMeasuredSpm;

  RowingMetricsStabilizer({this.holdDurationMs = 3800});

  void reset() {
    _lastActiveMs = null;
    _lastStrokeTimestampMs = null;
    _lastObservedStrokeCount = 0;
    _lastObservedDistance = 0;
    _heldPower = 0;
    _heldPace = 0;
    _heldSpm = 0.0;
    _smoothedMeasuredSpm = null;
  }

  /// Stabilise une nouvelle trame décodée à l'instant [nowMs] (epoch ms).
  RowingMetrics stabilize(RowingMetrics raw, {int? nowMs}) {
    final int ts = nowMs ?? DateTime.now().millisecondsSinceEpoch;

    // 1. Mesure de cadence réelle par intervalle entre coups de rame
    final int dStrokes = raw.strokeCount > _lastObservedStrokeCount
        ? raw.strokeCount - _lastObservedStrokeCount
        : 0;
    final bool strokeProgressed = dStrokes > 0;
    final bool distanceProgressed = raw.totalDistance > _lastObservedDistance;

    if (strokeProgressed) {
      if (_lastStrokeTimestampMs != null && dStrokes <= 3) {
        final int dtMs = ts - _lastStrokeTimestampMs!;
        if (dtMs >= 1100 && dtMs <= 6000) {
          final double measured = (dStrokes * 60000.0) / dtMs;
          if (measured >= 8.0 && measured <= 46.0) {
            _smoothedMeasuredSpm = _smoothedMeasuredSpm == null
                ? measured
                : (_smoothedMeasuredSpm! * 0.55) + (measured * 0.45);
          }
        }
      }
      _lastStrokeTimestampMs = ts;
    }

    _lastObservedStrokeCount = raw.strokeCount;
    _lastObservedDistance = raw.totalDistance;

    // 2. Correction de cadence si valeur SmartRow/FTMS aberrante ou ~2x trop élevée
    double correctedSpm = raw.strokeRate;
    if (correctedSpm > 0.0) {
      if (_smoothedMeasuredSpm != null) {
        final double ref = _smoothedMeasuredSpm!;
        final bool isMuchHigher =
            correctedSpm > ref * 1.25 && (correctedSpm - ref) > 4.0;
        if (correctedSpm > 45.0 || isMuchHigher) {
          correctedSpm = double.parse(ref.clamp(8.0, 46.0).toStringAsFixed(1));
        }
      } else if (correctedSpm > 42.0) {
        // Sans historique d'intervalle encore disponible : divise par 2 si plausible (ex: 48 -> 24 SPM)
        final double halved = correctedSpm / 2.0;
        correctedSpm = halved >= 12.0 && halved <= 42.0
            ? double.parse(halved.toStringAsFixed(1))
            : 42.0;
      }
    }

    // 3. Détection d'activité réelle sur ce paquet
    final bool hasActivePower = raw.instantPower > 0;
    final bool hasActiveForce = raw.instantForce > 15.0;
    final bool isActivelyRowing =
        hasActivePower || hasActiveForce || strokeProgressed || distanceProgressed;

    if (isActivelyRowing) {
      _lastActiveMs = ts;
      if (raw.instantPower > 0) {
        _heldPower = raw.instantPower;
      }
      if (raw.instantPace > 0 && raw.instantPace < 600) {
        _heldPace = raw.instantPace;
      }
      if (correctedSpm > 0.0) {
        _heldSpm = correctedSpm;
      }
    }

    // 4. Maintien anti-scintillement entre les coups (phase de récupération)
    final bool withinHold =
        _lastActiveMs != null && (ts - _lastActiveMs!) < holdDurationMs;

    int finalPower = raw.instantPower;
    int finalPace = raw.instantPace;
    double finalSpm = correctedSpm;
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
      if (finalPower > 0 || finalSpm > 0.0) {
        finalMoving = true;
      }
    } else if (!isActivelyRowing) {
      _heldPower = 0;
      _heldPace = 0;
      _heldSpm = 0.0;
      finalPower = 0;
      finalPace = 0;
      finalSpm = 0.0;
      finalMoving = false;
    }

    // Dérivation de travail si absent en mode FTMS avec cadence corrigée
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
    return current.copyWith(
      instantPower: 0,
      instantPace: 0,
      strokeRate: 0.0,
      instantForce: 0.0,
      isMoving: false,
    );
  }
}

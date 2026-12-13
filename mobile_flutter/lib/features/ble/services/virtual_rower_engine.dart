import 'dart:math' as math;
import '../models/rowing_metrics.dart';

enum AutoRowPace {
  slow(spm: 18, targetWatts: 140, label: 'Lent', i18nKey: 'virtual_pace_slow'),
  medium(spm: 24, targetWatts: 220, label: 'Moyen', i18nKey: 'virtual_pace_medium'),
  fast(spm: 30, targetWatts: 310, label: 'Rapide', i18nKey: 'virtual_pace_fast');

  final int spm;
  final int targetWatts;
  final String label;
  final String i18nKey;

  const AutoRowPace({
    required this.spm,
    required this.targetWatts,
    required this.label,
    required this.i18nKey,
  });

  Duration get strokeInterval => Duration(milliseconds: (60000 / spm).round());
}

/// Moteur physique du rameur virtuel (Mode Test) :
/// Simule les coups de rame (impulsion + glisse sur l'eau) et produit des RowingMetrics réalistes.
class VirtualRowerEngine {
  double _speedMs = 0.0;
  double _distanceM = 0.0;
  int _strokeCount = 0;
  double _elapsedSec = 0.0;
  double _totalWorkJoules = 0.0;
  double _strokeRateSpm = 0.0;
  DateTime? _lastStrokeAt;
  final List<double> _recentIntervalsSec = <double>[];

  double get speedMs => _speedMs;
  double get distanceMeters => _distanceM;
  int get strokeCount => _strokeCount;

  /// Déclenche un coup de rame manuel ou automatique avec une impulsion réaliste.
  void triggerStroke({int targetWatts = 220, DateTime? now}) {
    final ts = now ?? DateTime.now();
    _strokeCount += 1;

    if (_lastStrokeAt != null) {
      final dt = ts.difference(_lastStrokeAt!).inMilliseconds / 1000.0;
      if (dt >= 0.8 && dt <= 6.0) {
        _recentIntervalsSec.add(dt);
        if (_recentIntervalsSec.length > 4) {
          _recentIntervalsSec.removeAt(0);
        }
        final avgInterval =
            _recentIntervalsSec.reduce((a, b) => a + b) / _recentIntervalsSec.length;
        _strokeRateSpm = (60.0 / avgInterval).clamp(12.0, 42.0);
      } else {
        _recentIntervalsSec.clear();
        _strokeRateSpm = 20.0;
      }
    } else {
      _strokeRateSpm = 20.0;
    }
    _lastStrokeAt = ts;

    // Formule Concept2 : P = 2.80 * v^3  =>  v = (P / 2.80)^(1/3)
    final targetSpeed = math.pow(targetWatts.clamp(60, 600) / 2.80, 1.0 / 3.0).toDouble();
    // Impulsion progressive vers la vitesse cible
    _speedMs = math.max(_speedMs, targetSpeed * 0.82);
    _speedMs = (_speedMs * 0.35 + targetSpeed * 0.65).clamp(0.0, 7.0);
  }

  /// Avance la simulation physique de [dtSeconds] (ex: 0.25s) et retourne les métriques.
  RowingMetrics tick(double dtSeconds, {DateTime? now}) {
    if (dtSeconds <= 0) return currentMetrics();
    final ts = now ?? DateTime.now();

    _elapsedSec += dtSeconds;

    // Glisse et traînée hydrodynamique entre les coups de rame
    final sinceLastStroke = _lastStrokeAt == null
        ? 99.0
        : ts.difference(_lastStrokeAt!).inMilliseconds / 1000.0;

    if (sinceLastStroke > 0.6) {
      // Décélération naturelle sur l'eau
      _speedMs *= math.exp(-0.48 * dtSeconds);
      if (_speedMs < 0.15) {
        _speedMs = 0.0;
      }
    }

    if (sinceLastStroke > 4.5) {
      _strokeRateSpm = 0.0;
    }

    _distanceM += _speedMs * dtSeconds;

    final instantPower = _speedMs > 0.2
        ? (2.80 * _speedMs * _speedMs * _speedMs).round().clamp(0, 800)
        : 0;
    _totalWorkJoules += instantPower * dtSeconds;

    return currentMetrics(instantPower: instantPower);
  }

  RowingMetrics currentMetrics({int? instantPower}) {
    final watts = instantPower ??
        (_speedMs > 0.2 ? (2.80 * _speedMs * _speedMs * _speedMs).round().clamp(0, 800) : 0);
    final paceSec = _speedMs > 0.25 ? (500.0 / _speedMs).round().clamp(60, 999) : 0;
    final avgPower = _elapsedSec > 1.0 ? (_totalWorkJoules / _elapsedSec).round() : watts;
    final avgSpeed = _elapsedSec > 1.0 ? (_distanceM / _elapsedSec) : _speedMs;
    final avgPace = avgSpeed > 0.25 ? (500.0 / avgSpeed).round().clamp(60, 999) : paceSec;

    final double instantForce = watts > 0
        ? (watts * 2.4).clamp(0.0, 1200.0)
        : 0.0;
    final double strokeWork = (watts > 0 && _strokeRateSpm > 0.0)
        ? (watts * 60.0) / _strokeRateSpm
        : 0.0;

    return RowingMetrics(
      instantPower: watts,
      avgPower: avgPower,
      instantPace: paceSec,
      avgPace: avgPace,
      strokeRate: double.parse(_strokeRateSpm.toStringAsFixed(1)),
      avgStrokeRate: double.parse(_strokeRateSpm.toStringAsFixed(1)),
      totalDistance: _distanceM.round(),
      strokeCount: _strokeCount,
      elapsedTime: _elapsedSec.round(),
      calories: (_totalWorkJoules / 1000.0).round(),
      isMoving: _speedMs > 0.25,
      instantForce: instantForce,
      strokeWork: strokeWork,
    );
  }

  void reset() {
    _speedMs = 0.0;
    _distanceM = 0.0;
    _strokeCount = 0;
    _elapsedSec = 0.0;
    _totalWorkJoules = 0.0;
    _strokeRateSpm = 0.0;
    _lastStrokeAt = null;
    _recentIntervalsSec.clear();
  }
}

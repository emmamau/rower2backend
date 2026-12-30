import 'dart:math' as math;

import 'race_session_state.dart';
import 'regatta_preferences.dart';

/// Échantillon de télémétrie instantanée (Puissance, Allure, Cadence, Cardio)
/// capturé pour un coup de rame durant la course.
class StrokePowerSample {
  final int strokeNumber;
  final int watts;
  final int paceSec; // Secondes / 500m (0 si indisponible)
  final double spm; // Cadence (coups / min)
  final int heartRate; // Cardio (BPM, 0 si indisponible)
  final int elapsedSeconds;
  final int timestampMs;

  const StrokePowerSample({
    required this.strokeNumber,
    required this.watts,
    this.paceSec = 0,
    this.spm = 0.0,
    this.heartRate = 0,
    required this.elapsedSeconds,
    required this.timestampMs,
  });

  /// Retourne la valeur numérique exploitable pour la métrique demandée,
  /// ou `null` si la donnée est absente/invalide pour ce coup de rame.
  double? valueForMetric(RegattaMetricKey metric) {
    switch (metric) {
      case RegattaMetricKey.power:
        return watts > 0 ? watts.toDouble() : null;
      case RegattaMetricKey.pace:
        return (paceSec > 0 && paceSec < 600) ? paceSec.toDouble() : null;
      case RegattaMetricKey.spm:
        return spm > 0 ? spm : null;
      case RegattaMetricKey.heartRate:
        return heartRate > 0 ? heartRate.toDouble() : null;
      default:
        return null;
    }
  }
}

/// Alias sémantique pour l'échantillon multi-métriques par coup de rame.
typedef StrokeTelemetrySample = StrokePowerSample;

/// Suit l'évolution coup de rame par coup de rame des métriques instantanées
/// (Puissance, Allure /500m, Cadence SPM, Cardio BPM) sur la course active,
/// avec repli temporel basé sur la cadence pour les sources qui n'incrémentent
/// pas `strokeCount`.
class StrokePowerHistoryTracker {
  final int maxStoredStrokes;
  final List<StrokePowerSample> _samples = <StrokePowerSample>[];

  String _trackedRaceId = '';
  RacePhase? _lastPhase;
  int _lastObservedStrokeCount = 0;
  int _syntheticStrokeCounter = 0;
  int _pendingPeakWatts = 0;
  int _pendingBestPaceSec = 0;
  double _pendingPeakSpm = 0.0;
  int _pendingHeartRate = 0;
  int? _lastFallbackRecordMs;

  StrokePowerHistoryTracker({this.maxStoredStrokes = 200});

  List<StrokePowerSample> get allSamples => List.unmodifiable(_samples);

  int get totalStrokesRecorded => _samples.length;

  int? get latestWatts => _samples.isEmpty ? null : _samples.last.watts;

  void reset() {
    _samples.clear();
    _lastObservedStrokeCount = 0;
    _syntheticStrokeCounter = 0;
    _pendingPeakWatts = 0;
    _pendingBestPaceSec = 0;
    _pendingPeakSpm = 0.0;
    _pendingHeartRate = 0;
    _lastFallbackRecordMs = null;
  }

  /// Synchronise le cycle de vie de course afin de repartir à zéro à chaque
  /// nouvelle course ou réinitialisation du salon.
  void syncRaceContext({
    required String raceId,
    required RacePhase phase,
  }) {
    final normalizedId = raceId.trim();
    if (_trackedRaceId.isNotEmpty &&
        normalizedId.isNotEmpty &&
        normalizedId != _trackedRaceId) {
      reset();
    } else if (_lastPhase != null &&
        (_lastPhase == RacePhase.racing ||
            _lastPhase == RacePhase.solo ||
            _lastPhase == RacePhase.finished ||
            _lastPhase == RacePhase.abandoned) &&
        (phase == RacePhase.lobbyWaiting ||
            phase == RacePhase.countdown15s ||
            phase == RacePhase.idle)) {
      reset();
    }
    if (normalizedId.isNotEmpty) {
      _trackedRaceId = normalizedId;
    }
    _lastPhase = phase;
  }

  /// Ingère une nouvelle lecture de télémétrie et ajoute un point lorsqu'un
  /// nouveau coup de rame est détecté (ou synthétisé en mode repli).
  /// Retourne `true` si un nouveau coup a été ajouté à l'historique.
  bool recordMetrics({
    required int instantPower,
    int instantPace = 0,
    required int strokeCount,
    required double strokeRate,
    int heartRate = 0,
    required int elapsedSeconds,
    int? timestampMs,
  }) {
    final nowMs = timestampMs ?? DateTime.now().millisecondsSinceEpoch;
    final safeWatts = instantPower > 0 ? instantPower : 0;
    final safePace = (instantPace > 0 && instantPace < 600) ? instantPace : 0;
    final safeSpm = strokeRate > 0 ? strokeRate : 0.0;
    final safeHr = heartRate > 0 ? heartRate : 0;
    final safeStrokeCount = strokeCount > 0 ? strokeCount : 0;

    // Réinitialisation matérielle / re-tare détectée
    if (safeStrokeCount > 0 && safeStrokeCount < _lastObservedStrokeCount) {
      reset();
    }

    if (safeWatts > _pendingPeakWatts) {
      _pendingPeakWatts = safeWatts;
    }
    if (safePace > 0 &&
        (_pendingBestPaceSec == 0 || safePace < _pendingBestPaceSec)) {
      _pendingBestPaceSec = safePace;
    }
    if (safeSpm > _pendingPeakSpm) {
      _pendingPeakSpm = safeSpm;
    }
    if (safeHr > 0) {
      _pendingHeartRate = safeHr;
    }

    final hasAnySignal = safeWatts > 0 ||
        safePace > 0 ||
        safeSpm > 0 ||
        safeHr > 0 ||
        _pendingPeakWatts > 0 ||
        _pendingBestPaceSec > 0 ||
        _pendingPeakSpm > 0 ||
        _pendingHeartRate > 0;

    // Mode nominal : la source incrémente strokeCount à chaque coup de rame
    if (safeStrokeCount > _lastObservedStrokeCount) {
      final delta = (safeStrokeCount - _lastObservedStrokeCount).clamp(1, 3);
      final repWatts =
          safeWatts > 0 ? math.max(safeWatts, _pendingPeakWatts) : _pendingPeakWatts;
      final repPace = _pendingBestPaceSec > 0 ? _pendingBestPaceSec : safePace;
      final repSpm = safeSpm > 0 ? safeSpm : _pendingPeakSpm;
      final repHr = safeHr > 0 ? safeHr : _pendingHeartRate;

      _lastObservedStrokeCount = safeStrokeCount;
      _lastFallbackRecordMs = nowMs;

      if (hasAnySignal) {
        for (int i = delta - 1; i >= 0; i--) {
          final strokeNum = safeStrokeCount - i;
          _pushSample(
            StrokePowerSample(
              strokeNumber: strokeNum,
              watts: repWatts,
              paceSec: repPace,
              spm: repSpm,
              heartRate: repHr,
              elapsedSeconds: elapsedSeconds < 0 ? 0 : elapsedSeconds,
              timestampMs: nowMs,
            ),
          );
        }
        _pendingPeakWatts = safeWatts;
        _pendingBestPaceSec = safePace;
        _pendingPeakSpm = safeSpm;
        _pendingHeartRate = safeHr;
        return true;
      }
      _pendingPeakWatts = 0;
      _pendingBestPaceSec = 0;
      _pendingPeakSpm = 0.0;
      _pendingHeartRate = 0;
      return false;
    }

    // Mode repli : strokeCount n'a jamais progressé (== 0), on échantillonne au rythme SPM
    if (_lastObservedStrokeCount == 0 &&
        safeStrokeCount == 0 &&
        (safeWatts > 0 || safePace > 0 || safeSpm > 0 || safeHr > 0)) {
      final intervalMs = safeSpm > 0
          ? (60000.0 / safeSpm).round().clamp(1200, 3500)
          : 2000;
      if (_lastFallbackRecordMs == null ||
          (nowMs - _lastFallbackRecordMs!) >= intervalMs) {
        _syntheticStrokeCounter += 1;
        final repWatts = math.max(safeWatts, _pendingPeakWatts);
        final repPace = _pendingBestPaceSec > 0 ? _pendingBestPaceSec : safePace;
        final repSpm = safeSpm > 0 ? safeSpm : _pendingPeakSpm;
        final repHr = safeHr > 0 ? safeHr : _pendingHeartRate;

        _lastFallbackRecordMs = nowMs;
        _pushSample(
          StrokePowerSample(
            strokeNumber: _syntheticStrokeCounter,
            watts: repWatts,
            paceSec: repPace,
            spm: repSpm,
            heartRate: repHr,
            elapsedSeconds: elapsedSeconds < 0 ? 0 : elapsedSeconds,
            timestampMs: nowMs,
          ),
        );
        _pendingPeakWatts = safeWatts;
        _pendingBestPaceSec = safePace;
        _pendingPeakSpm = safeSpm;
        _pendingHeartRate = safeHr;
        return true;
      }
    }

    return false;
  }

  void _pushSample(StrokePowerSample sample) {
    _samples.add(sample);
    while (_samples.length > maxStoredStrokes) {
      _samples.removeAt(0);
    }
  }

  /// Retourne uniquement les [windowStrokes] derniers coups de rame.
  List<StrokePowerSample> recentStrokes(int windowStrokes) {
    final safeWindow = windowStrokes <= 0 ? 1 : windowStrokes;
    if (_samples.length <= safeWindow) {
      return List.unmodifiable(_samples);
    }
    return List.unmodifiable(_samples.sublist(_samples.length - safeWindow));
  }

  /// Moyenne des Watts sur les [windowStrokes] derniers coups.
  int? windowAverageWatts(int windowStrokes) {
    final avg = windowAverageForMetric(RegattaMetricKey.power, windowStrokes);
    return avg?.round();
  }

  /// Pic de Watts sur les [windowStrokes] derniers coups.
  int? windowPeakWatts(int windowStrokes) {
    final slice = recentStrokes(windowStrokes);
    if (slice.isEmpty) return null;
    int peak = 0;
    for (final s in slice) {
      if (s.watts > peak) peak = s.watts;
    }
    return peak > 0 ? peak : null;
  }

  /// Moyenne de la métrique [metric] sur les [windowStrokes] derniers coups.
  double? windowAverageForMetric(RegattaMetricKey metric, int windowStrokes) {
    final slice = recentStrokes(windowStrokes);
    double sum = 0.0;
    int count = 0;
    for (final s in slice) {
      final v = s.valueForMetric(metric);
      if (v != null) {
        sum += v;
        count += 1;
      }
    }
    if (count == 0) return null;
    return sum / count;
  }

  /// Dernière valeur enregistrée pour [metric] dans l'historique.
  double? latestValueForMetric(RegattaMetricKey metric) {
    for (int i = _samples.length - 1; i >= 0; i--) {
      final v = _samples[i].valueForMetric(metric);
      if (v != null) return v;
    }
    return null;
  }
}

import 'dart:math' as math;

import 'race_session_state.dart';

/// Échantillon de puissance instantanée associé à un coup de rame durant la course.
class StrokePowerSample {
  final int strokeNumber;
  final int watts;
  final int elapsedSeconds;
  final int timestampMs;

  const StrokePowerSample({
    required this.strokeNumber,
    required this.watts,
    required this.elapsedSeconds,
    required this.timestampMs,
  });
}

/// Suit l'évolution de la puissance instantanée coup de rame par coup de rame
/// sur la course active, avec repli temporel basé sur la cadence (SPM) pour
/// les sources FTMS/montre qui n'incrémentent pas `strokeCount`.
class StrokePowerHistoryTracker {
  final int maxStoredStrokes;
  final List<StrokePowerSample> _samples = <StrokePowerSample>[];

  String _trackedRaceId = '';
  RacePhase? _lastPhase;
  int _lastObservedStrokeCount = 0;
  int _syntheticStrokeCounter = 0;
  int _pendingPeakWatts = 0;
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
    required int strokeCount,
    required double strokeRate,
    required int elapsedSeconds,
    int? timestampMs,
  }) {
    final nowMs = timestampMs ?? DateTime.now().millisecondsSinceEpoch;
    final safeWatts = instantPower > 0 ? instantPower : 0;
    final safeStrokeCount = strokeCount > 0 ? strokeCount : 0;

    // Réinitialisation matérielle / re-tare détectée
    if (safeStrokeCount > 0 && safeStrokeCount < _lastObservedStrokeCount) {
      reset();
    }

    if (safeWatts > _pendingPeakWatts) {
      _pendingPeakWatts = safeWatts;
    }

    // Mode nominal : la source incrémente strokeCount à chaque coup de rame
    if (safeStrokeCount > _lastObservedStrokeCount) {
      final delta = (safeStrokeCount - _lastObservedStrokeCount).clamp(1, 3);
      final representativeWatts =
          safeWatts > 0 ? math.max(safeWatts, _pendingPeakWatts) : _pendingPeakWatts;
      _lastObservedStrokeCount = safeStrokeCount;
      _lastFallbackRecordMs = nowMs;

      if (representativeWatts > 0) {
        for (int i = delta - 1; i >= 0; i--) {
          final strokeNum = safeStrokeCount - i;
          _pushSample(
            StrokePowerSample(
              strokeNumber: strokeNum,
              watts: representativeWatts,
              elapsedSeconds: elapsedSeconds < 0 ? 0 : elapsedSeconds,
              timestampMs: nowMs,
            ),
          );
        }
        _pendingPeakWatts = safeWatts;
        return true;
      }
      _pendingPeakWatts = 0;
      return false;
    }

    // Mode repli : strokeCount n'a jamais progressé (== 0), on échantillonne au rythme SPM
    if (_lastObservedStrokeCount == 0 && safeStrokeCount == 0 && safeWatts > 0) {
      final intervalMs = strokeRate > 0
          ? (60000.0 / strokeRate).round().clamp(1200, 3500)
          : 2000;
      if (_lastFallbackRecordMs == null ||
          (nowMs - _lastFallbackRecordMs!) >= intervalMs) {
        _syntheticStrokeCounter += 1;
        final representativeWatts = math.max(safeWatts, _pendingPeakWatts);
        _lastFallbackRecordMs = nowMs;
        _pushSample(
          StrokePowerSample(
            strokeNumber: _syntheticStrokeCounter,
            watts: representativeWatts,
            elapsedSeconds: elapsedSeconds < 0 ? 0 : elapsedSeconds,
            timestampMs: nowMs,
          ),
        );
        _pendingPeakWatts = safeWatts;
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
    final slice = recentStrokes(windowStrokes);
    if (slice.isEmpty) return null;
    final sum = slice.fold<int>(0, (acc, s) => acc + s.watts);
    return (sum / slice.length).round();
  }

  /// Pic de Watts sur les [windowStrokes] derniers coups.
  int? windowPeakWatts(int windowStrokes) {
    final slice = recentStrokes(windowStrokes);
    if (slice.isEmpty) return null;
    int peak = 0;
    for (final s in slice) {
      if (s.watts > peak) peak = s.watts;
    }
    return peak;
  }
}

import 'package:flutter/material.dart';

enum MetricTrend {
  up,
  down,
  stable,
}

typedef EffortEvaluation = ({
  MetricTrend wattsTrend,
  MetricTrend spmTrend,
  MetricTrend paceTrend,
  EffortZone zone,
});

enum EffortZone {
  rest,
  z1Recovery,
  z2Endurance,
  z3Tempo,
  z4Threshold,
  z5Sprint,
}

EffortZone classifyEffortZone(int watts) {
  if (watts <= 0) return EffortZone.rest;
  if (watts < 110) return EffortZone.z1Recovery;
  if (watts < 170) return EffortZone.z2Endurance;
  if (watts < 230) return EffortZone.z3Tempo;
  if (watts < 300) return EffortZone.z4Threshold;
  return EffortZone.z5Sprint;
}

Color effortZoneColor(EffortZone zone) {
  switch (zone) {
    case EffortZone.rest:
      return Colors.white38;
    case EffortZone.z1Recovery:
      return const Color(0xFF38BDF8); // Bleu clair
    case EffortZone.z2Endurance:
      return const Color(0xFF22C55E); // Vert
    case EffortZone.z3Tempo:
      return const Color(0xFFFACC15); // Jaune
    case EffortZone.z4Threshold:
      return const Color(0xFFF97316); // Orange
    case EffortZone.z5Sprint:
      return const Color(0xFFEF4444); // Rouge
  }
}

String effortZoneCode(EffortZone zone) {
  switch (zone) {
    case EffortZone.rest:
      return 'Z0';
    case EffortZone.z1Recovery:
      return 'Z1';
    case EffortZone.z2Endurance:
      return 'Z2';
    case EffortZone.z3Tempo:
      return 'Z3';
    case EffortZone.z4Threshold:
      return 'Z4';
    case EffortZone.z5Sprint:
      return 'Z5';
  }
}

/// Calcule une tendance simple à partir d'un delta entre la moyenne récente et la valeur courante.
/// Si [invert] est vrai (ex: allure en sec/500m), une baisse numérique est une progression (up).
MetricTrend computeMetricTrend(
  double current,
  double baseline, {
  required double threshold,
  bool invert = false,
}) {
  if (current <= 0 || baseline <= 0) return MetricTrend.stable;
  final rawDelta = current - baseline;
  final effectiveDelta = invert ? -rawDelta : rawDelta;
  if (effectiveDelta >= threshold) return MetricTrend.up;
  if (effectiveDelta <= -threshold) return MetricTrend.down;
  return MetricTrend.stable;
}

class _TelemetrySample {
  final int timestampMs;
  final int watts;
  final double spm;
  final int paceSec;

  const _TelemetrySample({
    required this.timestampMs,
    required this.watts,
    required this.spm,
    required this.paceSec,
  });
}

/// Suit l'évolution récente de Cadence / Watts / Allure sur une fenêtre glissante (~4s)
/// pour fournir des indicateurs de tendance simples sans graphique complexe.
class MetricTrendTracker {
  final Duration window;
  final List<_TelemetrySample> _samples = [];

  MetricTrendTracker({this.window = const Duration(seconds: 4)});

  void addSample({
    required int watts,
    required double spm,
    required int paceSec,
    int? timestampMs,
  }) {
    final now = timestampMs ?? DateTime.now().millisecondsSinceEpoch;
    _samples.add(
      _TelemetrySample(
        timestampMs: now,
        watts: watts,
        spm: spm,
        paceSec: paceSec,
      ),
    );
    final cutoff = now - window.inMilliseconds;
    while (_samples.isNotEmpty && _samples.first.timestampMs < cutoff) {
      _samples.removeAt(0);
    }
  }

  void reset() => _samples.clear();

  EffortEvaluation evaluate({
    required int currentWatts,
    required double currentSpm,
    required int currentPaceSec,
  }) {
    final zone = classifyEffortZone(currentWatts);
    if (_samples.length < 2) {
      return (
        wattsTrend: MetricTrend.stable,
        spmTrend: MetricTrend.stable,
        paceTrend: MetricTrend.stable,
        zone: zone,
      );
    }

    // Moyenne de la première moitié de la fenêtre comme référence
    final splitIdx = (_samples.length / 2).ceil();
    final baselineSamples = _samples.take(splitIdx).toList();

    final validWatts = baselineSamples.where((s) => s.watts > 0).toList();
    final avgWatts = validWatts.isEmpty
        ? 0.0
        : validWatts.fold<int>(0, (acc, s) => acc + s.watts) / validWatts.length;

    final validSpm = baselineSamples.where((s) => s.spm > 0).toList();
    final avgSpm = validSpm.isEmpty
        ? 0.0
        : validSpm.fold<double>(0, (acc, s) => acc + s.spm) / validSpm.length;

    final validPace =
        baselineSamples.where((s) => s.paceSec > 0 && s.paceSec < 600).toList();
    final avgPace = validPace.isEmpty
        ? 0.0
        : validPace.fold<int>(0, (acc, s) => acc + s.paceSec) / validPace.length;

    return (
      wattsTrend: computeMetricTrend(
        currentWatts.toDouble(),
        avgWatts,
        threshold: 8.0,
      ),
      spmTrend: computeMetricTrend(
        currentSpm,
        avgSpm,
        threshold: 1.5,
      ),
      paceTrend: computeMetricTrend(
        currentPaceSec > 0 && currentPaceSec < 600 ? currentPaceSec.toDouble() : 0.0,
        avgPace,
        threshold: 2.0,
        invert: true,
      ),
      zone: zone,
    );
  }
}

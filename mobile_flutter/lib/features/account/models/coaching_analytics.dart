import 'dart:math' as math;

const int coachingMinRacesForTrend = 3;
const double coachingTrendThresholdPct = 1.5;
const double coachingCvHighMaxPct = 4.0;
const double coachingCvLowMinPct = 8.0;

enum CoachingTrend {
  improving,
  steady,
  declining,
  insufficient,
}

enum PacingConsistency {
  high,
  moderate,
  low,
  insufficient,
}

class CoachingInsightItem {
  final String code;
  final Map<String, dynamic>? params;

  const CoachingInsightItem({
    required this.code,
    this.params,
  });
}

class DistanceRecord {
  final int distanceM;
  final int count;
  final double bestPaceSec;
  final double avgPaceSec;
  final int bestTimeSec;
  final int? avgPowerWatts;
  final double gapToBestSec;

  const DistanceRecord({
    required this.distanceM,
    required this.count,
    required this.bestPaceSec,
    required this.avgPaceSec,
    required this.bestTimeSec,
    required this.avgPowerWatts,
    required this.gapToBestSec,
  });
}

class CoachingSessionTarget {
  final String focusCode;
  final int recommendedDistanceM;
  final int durationMin;
  final int? targetPowerWatts;
  final int? targetPaceSec;
  final int? targetSpm;

  const CoachingSessionTarget({
    required this.focusCode,
    required this.recommendedDistanceM,
    required this.durationMin,
    required this.targetPowerWatts,
    required this.targetPaceSec,
    required this.targetSpm,
  });
}

/// Résultat du moteur d'analyse Coaching côté client.
/// Parité stricte de formules et de seuils avec `frontend/src/app/utils/coaching-analytics.util.ts`.
class CoachingAnalyticsResult {
  final int totalRacesCount;
  final int validRacesCount;
  final int dnfCount;
  final int? finishRatePct;
  final int? winRatePct;
  final int? podiumRatePct;
  final bool hasEnoughDataForTrend;
  final CoachingTrend trend;
  final double? trendDeltaPct;
  final double? recentAvgPaceSec;
  final double? overallAvgPaceSec;
  final double? bestPaceSec;
  final int? avgPowerWatts;
  final int? avgStrokeRate;
  final int? avgHeartRateBpm;
  final double? paceCvPct;
  final PacingConsistency consistencyLevel;
  final List<DistanceRecord> distanceRecords;
  final List<CoachingInsightItem> strengths;
  final List<CoachingInsightItem> improvements;
  final CoachingSessionTarget? fallbackSession;

  const CoachingAnalyticsResult({
    required this.totalRacesCount,
    required this.validRacesCount,
    required this.dnfCount,
    required this.finishRatePct,
    required this.winRatePct,
    required this.podiumRatePct,
    required this.hasEnoughDataForTrend,
    required this.trend,
    required this.trendDeltaPct,
    required this.recentAvgPaceSec,
    required this.overallAvgPaceSec,
    required this.bestPaceSec,
    required this.avgPowerWatts,
    required this.avgStrokeRate,
    required this.avgHeartRateBpm,
    required this.paceCvPct,
    required this.consistencyLevel,
    required this.distanceRecords,
    required this.strengths,
    required this.improvements,
    required this.fallbackSession,
  });

  String get trendKey {
    switch (trend) {
      case CoachingTrend.improving:
        return 'IMPROVING';
      case CoachingTrend.steady:
        return 'STEADY';
      case CoachingTrend.declining:
        return 'DECLINING';
      case CoachingTrend.insufficient:
        return 'INSUFFICIENT';
    }
  }

  static double _d(dynamic value) {
    if (value is num && value.isFinite) return value.toDouble();
    final parsed = double.tryParse(value?.toString().trim() ?? '');
    return (parsed != null && parsed.isFinite) ? parsed : 0.0;
  }

  static int _i(dynamic value) => _d(value).round();

  static double _round1(double value) => (value * 10.0).round() / 10.0;

  static bool isDnfStatus(dynamic status) {
    final s = (status ?? '').toString().toLowerCase().trim();
    return s == 'dnf' || s == 'abandoned' || s == 'cancelled' || s == 'quit';
  }

  static int _parseTimestamp(Map<String, dynamic> act) {
    final raw = (act['createdAt'] ?? act['date'] ?? act['updatedAt'])?.toString();
    if (raw == null || raw.isEmpty) return 0;
    final dt = DateTime.tryParse(raw);
    return dt?.millisecondsSinceEpoch ?? 0;
  }

  static double _extractActivityPace(Map<String, dynamic> act) {
    final rawPace = _d(act['avgPace'] ?? act['avgPaceSec']);
    if (rawPace > 0) return rawPace;
    final dist = _d(act['netDistance'] ?? act['distanceMeters'] ?? act['distance']);
    final dur = _d(act['elapsedTime'] ?? act['durationSeconds'] ?? act['duration']);
    if (dist > 0 && dur > 0) return (dur * 500.0) / dist;
    return 0.0;
  }

  factory CoachingAnalyticsResult.compute({
    Map<String, dynamic>? summary,
    List<dynamic>? rawActivities,
  }) {
    final safeSummary = summary ?? const <String, dynamic>{};
    final list = <Map<String, dynamic>>[
      if (rawActivities != null)
        for (final item in rawActivities)
          if (item is Map) Map<String, dynamic>.from(item),
    ];

    list.sort((a, b) => _parseTimestamp(b).compareTo(_parseTimestamp(a)));

    var dnfCount = 0;
    var winsFromList = 0;
    var podiumsFromList = 0;
    var totalDistFromList = 0;
    var sumPower = 0.0;
    var powerCount = 0;
    var sumSpm = 0.0;
    var spmCount = 0;
    var sumHr = 0.0;
    var hrCount = 0;

    final validPaces = <double>[];
    final distanceBuckets = <int, _DistanceBucket>{};

    for (final act in list) {
      if (isDnfStatus(act['status'])) {
        dnfCount++;
        continue;
      }

      final dist = _i(act['netDistance'] ?? act['distanceMeters'] ?? act['distance']);
      final dur = _d(act['elapsedTime'] ?? act['durationSeconds'] ?? act['duration']);
      final pace = _extractActivityPace(act);
      final pwr = _d(act['avgPower'] ?? act['avgPowerWatts']);
      final spm = _d(act['avgStrokeRate'] ?? act['strokeRate']);
      final hr = _d(act['avgHeartRate'] ?? act['heartRate']);
      final rank = _i(act['finalRank'] ?? act['rank'] ?? act['position']);
      final targetRaw = _i(act['targetDistance']);
      final targetDist = targetRaw > 0
          ? targetRaw
          : (dist > 0 ? ((dist / 100.0).round() * 100) : 0);

      if (dist > 0) totalDistFromList += dist;
      if (pace > 0) validPaces.add(pace);
      if (pwr > 0) {
        sumPower += pwr;
        powerCount++;
      }
      if (spm > 0) {
        sumSpm += spm;
        spmCount++;
      }
      if (hr > 0) {
        sumHr += hr;
        hrCount++;
      }
      if (rank == 1) winsFromList++;
      if (rank >= 1 && rank <= 3) podiumsFromList++;

      if (targetDist > 0 && (pace > 0 || dur > 0)) {
        final bucket = distanceBuckets.putIfAbsent(targetDist, () => _DistanceBucket());
        if (pace > 0) bucket.paces.add(pace);
        if (dur > 0) bucket.times.add(dur);
        if (pwr > 0) bucket.powers.add(pwr);
      }
    }

    final summaryTotalRaces = _i(safeSummary['totalRaces']);
    final totalRacesCount = summaryTotalRaces > list.length ? summaryTotalRaces : list.length;
    final validRacesCount = validPaces.length;
    final summaryWins = _i(safeSummary['totalWins']);
    final totalWins = summaryWins > 0 ? summaryWins : winsFromList;
    final summaryPodiums = _i(safeSummary['podiums']);
    final podiums = summaryPodiums > 0 ? summaryPodiums : podiumsFromList;

    final finishRatePct = list.isNotEmpty
        ? (((list.length - dnfCount) * 100.0) / list.length).round().clamp(0, 100)
        : null;
    final winRatePct = totalRacesCount > 0
        ? ((totalWins * 100.0) / totalRacesCount).round().clamp(0, 100)
        : null;
    final podiumRatePct = totalRacesCount > 0
        ? ((podiums * 100.0) / totalRacesCount).round().clamp(0, 100)
        : null;

    final overallAvgPaceSec = validPaces.isNotEmpty
        ? validPaces.reduce((a, b) => a + b) / validPaces.length
        : null;
    final bestPaceFromList = validPaces.isNotEmpty ? validPaces.reduce(math.min) : 0.0;
    final summaryBestPace = _d(safeSummary['bestPaceSec']);
    final bestPaceSec = summaryBestPace > 0 && bestPaceFromList > 0
        ? math.min(summaryBestPace, bestPaceFromList)
        : (summaryBestPace > 0
            ? summaryBestPace
            : (bestPaceFromList > 0 ? bestPaceFromList : null));

    final hasEnoughDataForTrend = validRacesCount >= coachingMinRacesForTrend;
    double? recentAvgPaceSec;
    var trend = CoachingTrend.insufficient;
    double? trendDeltaPct;

    if (hasEnoughDataForTrend && overallAvgPaceSec != null && overallAvgPaceSec > 0) {
      final recentSlice = validPaces.sublist(0, coachingMinRacesForTrend);
      recentAvgPaceSec = recentSlice.reduce((a, b) => a + b) / recentSlice.length;
      final rawDelta = ((overallAvgPaceSec - recentAvgPaceSec) / overallAvgPaceSec) * 100.0;
      trendDeltaPct = _round1(rawDelta);
      if (trendDeltaPct >= coachingTrendThresholdPct) {
        trend = CoachingTrend.improving;
      } else if (trendDeltaPct <= -coachingTrendThresholdPct) {
        trend = CoachingTrend.declining;
      } else {
        trend = CoachingTrend.steady;
      }
    }

    double? paceCvPct;
    var consistencyLevel = PacingConsistency.insufficient;
    if (validPaces.length >= coachingMinRacesForTrend &&
        overallAvgPaceSec != null &&
        overallAvgPaceSec > 0) {
      final variance = validPaces
              .map((p) => (p - overallAvgPaceSec) * (p - overallAvgPaceSec))
              .reduce((a, b) => a + b) /
          validPaces.length;
      final stdDev = math.sqrt(variance);
      paceCvPct = _round1((stdDev / overallAvgPaceSec) * 100.0);
      if (paceCvPct <= coachingCvHighMaxPct) {
        consistencyLevel = PacingConsistency.high;
      } else if (paceCvPct > coachingCvLowMinPct) {
        consistencyLevel = PacingConsistency.low;
      } else {
        consistencyLevel = PacingConsistency.moderate;
      }
    }

    final summaryAvgPower = _i(safeSummary['avgPowerWatts']);
    final avgPowerWatts = summaryAvgPower > 0
        ? summaryAvgPower
        : (powerCount > 0 ? (sumPower / powerCount).round() : null);
    final avgStrokeRate = spmCount > 0 ? (sumSpm / spmCount).round() : null;
    final summaryAvgHr = _i(safeSummary['avgHeartRateBpm']);
    final avgHeartRateBpm = summaryAvgHr > 0
        ? summaryAvgHr
        : (hrCount > 0 ? (sumHr / hrCount).round() : null);

    final sortedDistances = distanceBuckets.keys.toList()..sort();
    final distanceRecords = sortedDistances.map((distanceM) {
      final b = distanceBuckets[distanceM]!;
      final bestPace = b.paces.isNotEmpty ? b.paces.reduce(math.min) : 0.0;
      final avgPace = b.paces.isNotEmpty
          ? b.paces.reduce((a, c) => a + c) / b.paces.length
          : 0.0;
      final bestTime = b.times.isNotEmpty
          ? b.times.reduce(math.min)
          : (bestPace > 0 ? (bestPace * distanceM) / 500.0 : 0.0);
      final avgPower = b.powers.isNotEmpty
          ? (b.powers.reduce((a, c) => a + c) / b.powers.length).round()
          : null;
      final gapToBest = bestPace > 0 && avgPace > 0 ? _round1(avgPace - bestPace) : 0.0;
      return DistanceRecord(
        distanceM: distanceM,
        count: math.max(b.paces.length, b.times.length),
        bestPaceSec: _round1(bestPace),
        avgPaceSec: _round1(avgPace),
        bestTimeSec: bestTime.round(),
        avgPowerWatts: avgPower,
        gapToBestSec: gapToBest,
      );
    }).toList();

    final strengths = <CoachingInsightItem>[];
    final improvements = <CoachingInsightItem>[];

    if (trend == CoachingTrend.improving && trendDeltaPct != null) {
      strengths.add(CoachingInsightItem(
        code: 'COACH_INSIGHT_TREND_UP',
        params: {'pct': trendDeltaPct.abs()},
      ));
    } else if (trend == CoachingTrend.declining && trendDeltaPct != null) {
      improvements.add(CoachingInsightItem(
        code: 'COACH_INSIGHT_TREND_DOWN',
        params: {'pct': trendDeltaPct.abs()},
      ));
    }

    if (consistencyLevel == PacingConsistency.high && paceCvPct != null) {
      strengths.add(CoachingInsightItem(
        code: 'COACH_INSIGHT_PACE_STEADY',
        params: {'cv': paceCvPct},
      ));
    } else if (consistencyLevel == PacingConsistency.low && paceCvPct != null) {
      improvements.add(CoachingInsightItem(
        code: 'COACH_INSIGHT_PACE_IRREGULAR',
        params: {'cv': paceCvPct},
      ));
    }

    if (dnfCount > 0 && finishRatePct != null && finishRatePct < 90) {
      improvements.add(CoachingInsightItem(
        code: 'COACH_INSIGHT_FINISH_RATE',
        params: {'dnf': dnfCount, 'pct': finishRatePct},
      ));
    } else if (validRacesCount >= 5 && dnfCount == 0) {
      strengths.add(CoachingInsightItem(
        code: 'COACH_INSIGHT_RELIABLE',
        params: {'count': validRacesCount},
      ));
    }

    if (podiumRatePct != null && totalRacesCount >= coachingMinRacesForTrend) {
      if (podiumRatePct >= 40) {
        strengths.add(CoachingInsightItem(
          code: 'COACH_INSIGHT_PODIUM_STRONG',
          params: {'pct': podiumRatePct},
        ));
      } else if (podiumRatePct < 15) {
        improvements.add(CoachingInsightItem(
          code: 'COACH_INSIGHT_PODIUM_LOW',
          params: {'pct': podiumRatePct},
        ));
      }
    }

    if (avgPowerWatts != null) {
      if (avgPowerWatts >= 180) {
        strengths.add(CoachingInsightItem(
          code: 'COACH_INSIGHT_POWER_HIGH',
          params: {'watts': avgPowerWatts},
        ));
      } else if (avgPowerWatts < 130) {
        improvements.add(CoachingInsightItem(
          code: 'COACH_INSIGHT_POWER_BUILD',
          params: {'watts': avgPowerWatts},
        ));
      }
    }

    if (avgStrokeRate != null) {
      if (avgStrokeRate >= 22 && avgStrokeRate <= 30) {
        strengths.add(CoachingInsightItem(
          code: 'COACH_INSIGHT_SPM_BALANCED',
          params: {'spm': avgStrokeRate},
        ));
      } else if (avgStrokeRate > 32) {
        improvements.add(CoachingInsightItem(
          code: 'COACH_INSIGHT_SPM_HIGH',
          params: {'spm': avgStrokeRate},
        ));
      } else if (avgStrokeRate < 20) {
        improvements.add(CoachingInsightItem(
          code: 'COACH_INSIGHT_SPM_LOW',
          params: {'spm': avgStrokeRate},
        ));
      }
    }

    final summaryTotalDist = _i(safeSummary['totalDistanceMeters']);
    final totalDistMeters = math.max(summaryTotalDist, totalDistFromList);
    if (totalDistMeters >= 20000) {
      strengths.add(CoachingInsightItem(
        code: 'COACH_INSIGHT_VOLUME_SOLID',
        params: {'km': _round1(totalDistMeters / 1000.0)},
      ));
    }

    CoachingSessionTarget? fallbackSession;
    if (overallAvgPaceSec != null && overallAvgPaceSec > 0) {
      var focusCode = 'COACH_FOCUS_THRESHOLD';
      var targetPaceFactor = 1.03;
      var recommendedDistanceM = 2000;
      int? targetSpm = avgStrokeRate != null ? avgStrokeRate.clamp(22, 28) : 24;

      if (consistencyLevel == PacingConsistency.low) {
        focusCode = 'COACH_FOCUS_PACING';
        targetPaceFactor = 1.04;
        recommendedDistanceM = 2000;
        targetSpm = 24;
      } else if (trend == CoachingTrend.declining) {
        focusCode = 'COACH_FOCUS_AEROBIC';
        targetPaceFactor = 1.08;
        recommendedDistanceM = 3000;
        targetSpm = 21;
      } else if (trend == CoachingTrend.improving) {
        focusCode = 'COACH_FOCUS_SPEED';
        targetPaceFactor = 0.98;
        recommendedDistanceM = 1000;
        targetSpm = avgStrokeRate != null ? (avgStrokeRate + 1).clamp(26, 30) : 28;
      }

      final targetPaceSec = (overallAvgPaceSec * targetPaceFactor).round();
      final durationMin = math.max(5, (((targetPaceSec * recommendedDistanceM) / 500.0) / 60.0).round());
      final targetPowerWatts = avgPowerWatts != null
          ? (avgPowerWatts / (targetPaceFactor * targetPaceFactor)).round()
          : null;

      fallbackSession = CoachingSessionTarget(
        focusCode: focusCode,
        recommendedDistanceM: recommendedDistanceM,
        durationMin: durationMin,
        targetPowerWatts: targetPowerWatts,
        targetPaceSec: targetPaceSec,
        targetSpm: targetSpm,
      );
    }

    return CoachingAnalyticsResult(
      totalRacesCount: totalRacesCount,
      validRacesCount: validRacesCount,
      dnfCount: dnfCount,
      finishRatePct: finishRatePct,
      winRatePct: winRatePct,
      podiumRatePct: podiumRatePct,
      hasEnoughDataForTrend: hasEnoughDataForTrend,
      trend: trend,
      trendDeltaPct: trendDeltaPct,
      recentAvgPaceSec: recentAvgPaceSec != null ? _round1(recentAvgPaceSec) : null,
      overallAvgPaceSec: overallAvgPaceSec != null ? _round1(overallAvgPaceSec) : null,
      bestPaceSec: bestPaceSec != null ? _round1(bestPaceSec) : null,
      avgPowerWatts: avgPowerWatts,
      avgStrokeRate: avgStrokeRate,
      avgHeartRateBpm: avgHeartRateBpm,
      paceCvPct: paceCvPct,
      consistencyLevel: consistencyLevel,
      distanceRecords: distanceRecords,
      strengths: strengths.take(4).toList(),
      improvements: improvements.take(4).toList(),
      fallbackSession: fallbackSession,
    );
  }
}

class _DistanceBucket {
  final List<double> paces = <double>[];
  final List<double> times = <double>[];
  final List<double> powers = <double>[];
}

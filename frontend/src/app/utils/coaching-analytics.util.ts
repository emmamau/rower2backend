export type CoachingTrend = 'improving' | 'steady' | 'declining' | 'insufficient';
export type PacingConsistency = 'high' | 'moderate' | 'low' | 'insufficient';

export interface CoachingInsightItem {
  code: string;
  params?: Record<string, string | number>;
}

export interface DistanceRecord {
  distanceM: number;
  count: number;
  bestPaceSec: number;
  avgPaceSec: number;
  bestTimeSec: number;
  avgPowerWatts: number | null;
  gapToBestSec: number;
}

export interface CoachingSessionTarget {
  focusCode: string;
  recommendedDistanceM: number;
  durationMin: number;
  targetPowerWatts: number | null;
  targetPaceSec: number | null;
  targetSpm: number | null;
}

export interface CoachingAnalyticsResult {
  totalRacesCount: number;
  validRacesCount: number;
  dnfCount: number;
  finishRatePct: number | null;
  winRatePct: number | null;
  podiumRatePct: number | null;
  hasEnoughDataForTrend: boolean;
  trend: CoachingTrend;
  trendDeltaPct: number | null;
  recentAvgPaceSec: number | null;
  overallAvgPaceSec: number | null;
  bestPaceSec: number | null;
  avgPowerWatts: number | null;
  avgStrokeRate: number | null;
  avgHeartRateBpm: number | null;
  paceCvPct: number | null;
  consistencyLevel: PacingConsistency;
  distanceRecords: DistanceRecord[];
  strengths: CoachingInsightItem[];
  improvements: CoachingInsightItem[];
  fallbackSession: CoachingSessionTarget | null;
}

export const COACHING_MIN_RACES_FOR_TREND = 3;
export const COACHING_TREND_THRESHOLD_PCT = 1.5;
export const COACHING_CV_HIGH_MAX_PCT = 4.0;
export const COACHING_CV_LOW_MIN_PCT = 8.0;

function finiteNumber(value: unknown): number {
  if (typeof value === 'number') return Number.isFinite(value) ? value : 0;
  if (typeof value === 'string') {
    const parsed = Number(value.trim());
    return Number.isFinite(parsed) ? parsed : 0;
  }
  return 0;
}

function finiteInt(value: unknown): number {
  return Math.round(finiteNumber(value));
}

function round1(value: number): number {
  return Math.round(value * 10) / 10;
}

export function isDnfStatus(status: unknown): boolean {
  const s = String(status ?? '').toLowerCase().trim();
  return s === 'dnf' || s === 'abandoned' || s === 'cancelled' || s === 'quit';
}

function parseTimestamp(act: Record<string, any>): number {
  const raw = act['createdAt'] ?? act['date'] ?? act['updatedAt'];
  if (!raw) return 0;
  const ms = new Date(String(raw)).getTime();
  return Number.isFinite(ms) ? ms : 0;
}

function extractActivityPace(act: Record<string, any>): number {
  const rawPace = finiteNumber(act['avgPace'] ?? act['avgPaceSec']);
  if (rawPace > 0) return rawPace;
  const dist = finiteNumber(act['netDistance'] ?? act['distanceMeters'] ?? act['distance']);
  const dur = finiteNumber(act['elapsedTime'] ?? act['durationSeconds'] ?? act['duration']);
  if (dist > 0 && dur > 0) return (dur * 500) / dist;
  return 0;
}

export function computeCoachingInsights(
  summary: Record<string, any> | null | undefined,
  rawActivities: unknown[] | null | undefined
): CoachingAnalyticsResult {
  const safeSummary = summary && typeof summary === 'object' ? summary : {};
  const list = Array.isArray(rawActivities)
    ? rawActivities.filter((a): a is Record<string, any> => Boolean(a && typeof a === 'object'))
    : [];

  // Tri de la plus récente à la plus ancienne
  const sorted = [...list].sort((a, b) => parseTimestamp(b) - parseTimestamp(a));

  let dnfCount = 0;
  let winsFromList = 0;
  let podiumsFromList = 0;
  let totalDistFromList = 0;
  let sumPower = 0;
  let powerCount = 0;
  let sumSpm = 0;
  let spmCount = 0;
  let sumHr = 0;
  let hrCount = 0;

  const validPaces: number[] = [];
  const distanceBuckets = new Map<
    number,
    {
      paces: number[];
      times: number[];
      powers: number[];
    }
  >();

  for (const act of sorted) {
    const dnf = isDnfStatus(act['status']);
    if (dnf) {
      dnfCount++;
      continue;
    }

    const dist = finiteInt(act['netDistance'] ?? act['distanceMeters'] ?? act['distance']);
    const dur = finiteNumber(act['elapsedTime'] ?? act['durationSeconds'] ?? act['duration']);
    const pace = extractActivityPace(act);
    const pwr = finiteNumber(act['avgPower'] ?? act['avgPowerWatts']);
    const spm = finiteNumber(act['avgStrokeRate'] ?? act['strokeRate']);
    const hr = finiteNumber(act['avgHeartRate'] ?? act['heartRate']);
    const rank = finiteInt(act['finalRank'] ?? act['rank'] ?? act['position']);
    const targetDist = finiteInt(act['targetDistance']) || (dist > 0 ? Math.round(dist / 100) * 100 : 0);

    if (dist > 0) totalDistFromList += dist;
    if (pace > 0) validPaces.push(pace);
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
    if (rank === 1) winsFromList++;
    if (rank >= 1 && rank <= 3) podiumsFromList++;

    if (targetDist > 0 && (pace > 0 || dur > 0)) {
      let bucket = distanceBuckets.get(targetDist);
      if (!bucket) {
        bucket = { paces: [], times: [], powers: [] };
        distanceBuckets.set(targetDist, bucket);
      }
      if (pace > 0) bucket.paces.push(pace);
      if (dur > 0) bucket.times.push(dur);
      if (pwr > 0) bucket.powers.push(pwr);
    }
  }

  const totalRacesCount = Math.max(finiteInt(safeSummary['totalRaces']), sorted.length);
  const validRacesCount = validPaces.length;
  const totalWins = finiteInt(safeSummary['totalWins']) > 0 ? finiteInt(safeSummary['totalWins']) : winsFromList;
  const podiums = finiteInt(safeSummary['podiums']) > 0 ? finiteInt(safeSummary['podiums']) : podiumsFromList;

  const finishRatePct =
    sorted.length > 0
      ? Math.max(0, Math.min(100, Math.round(((sorted.length - dnfCount) * 100) / sorted.length)))
      : null;
  const winRatePct =
    totalRacesCount > 0 ? Math.max(0, Math.min(100, Math.round((totalWins * 100) / totalRacesCount))) : null;
  const podiumRatePct =
    totalRacesCount > 0 ? Math.max(0, Math.min(100, Math.round((podiums * 100) / totalRacesCount))) : null;

  const overallAvgPaceSec =
    validPaces.length > 0 ? validPaces.reduce((acc, p) => acc + p, 0) / validPaces.length : null;
  const bestPaceFromList = validPaces.length > 0 ? Math.min(...validPaces) : 0;
  const summaryBestPace = finiteNumber(safeSummary['bestPaceSec']);
  const bestPaceSec =
    summaryBestPace > 0 && bestPaceFromList > 0
      ? Math.min(summaryBestPace, bestPaceFromList)
      : summaryBestPace > 0
        ? summaryBestPace
        : bestPaceFromList > 0
          ? bestPaceFromList
          : null;

  const hasEnoughDataForTrend = validRacesCount >= COACHING_MIN_RACES_FOR_TREND;
  let recentAvgPaceSec: number | null = null;
  let trend: CoachingTrend = 'insufficient';
  let trendDeltaPct: number | null = null;

  if (hasEnoughDataForTrend && overallAvgPaceSec !== null && overallAvgPaceSec > 0) {
    const recentSlice = validPaces.slice(0, COACHING_MIN_RACES_FOR_TREND);
    recentAvgPaceSec = recentSlice.reduce((acc, p) => acc + p, 0) / recentSlice.length;
    // Delta positif = allure plus rapide (meilleure)
    const rawDelta = ((overallAvgPaceSec - recentAvgPaceSec) / overallAvgPaceSec) * 100;
    trendDeltaPct = round1(rawDelta);
    if (trendDeltaPct >= COACHING_TREND_THRESHOLD_PCT) {
      trend = 'improving';
    } else if (trendDeltaPct <= -COACHING_TREND_THRESHOLD_PCT) {
      trend = 'declining';
    } else {
      trend = 'steady';
    }
  }

  let paceCvPct: number | null = null;
  let consistencyLevel: PacingConsistency = 'insufficient';
  if (validPaces.length >= COACHING_MIN_RACES_FOR_TREND && overallAvgPaceSec !== null && overallAvgPaceSec > 0) {
    const variance =
      validPaces.reduce((acc, p) => acc + (p - overallAvgPaceSec) * (p - overallAvgPaceSec), 0) /
      validPaces.length;
    const stdDev = Math.sqrt(variance);
    paceCvPct = round1((stdDev / overallAvgPaceSec) * 100);
    if (paceCvPct <= COACHING_CV_HIGH_MAX_PCT) {
      consistencyLevel = 'high';
    } else if (paceCvPct > COACHING_CV_LOW_MIN_PCT) {
      consistencyLevel = 'low';
    } else {
      consistencyLevel = 'moderate';
    }
  }

  const avgPowerWatts =
    finiteInt(safeSummary['avgPowerWatts']) > 0
      ? finiteInt(safeSummary['avgPowerWatts'])
      : powerCount > 0
        ? Math.round(sumPower / powerCount)
        : null;
  const avgStrokeRate = spmCount > 0 ? Math.round(sumSpm / spmCount) : null;
  const avgHeartRateBpm =
    finiteInt(safeSummary['avgHeartRateBpm']) > 0
      ? finiteInt(safeSummary['avgHeartRateBpm'])
      : hrCount > 0
        ? Math.round(sumHr / hrCount)
        : null;

  const distanceRecords: DistanceRecord[] = [...distanceBuckets.entries()]
    .sort(([a], [b]) => a - b)
    .map(([distanceM, b]) => {
      const bestPace = b.paces.length > 0 ? Math.min(...b.paces) : 0;
      const avgPace = b.paces.length > 0 ? b.paces.reduce((s, v) => s + v, 0) / b.paces.length : 0;
      const bestTime =
        b.times.length > 0
          ? Math.min(...b.times)
          : bestPace > 0
            ? (bestPace * distanceM) / 500
            : 0;
      const avgPower =
        b.powers.length > 0 ? Math.round(b.powers.reduce((s, v) => s + v, 0) / b.powers.length) : null;
      const gapToBest = bestPace > 0 && avgPace > 0 ? round1(avgPace - bestPace) : 0;
      return {
        distanceM,
        count: Math.max(b.paces.length, b.times.length),
        bestPaceSec: round1(bestPace),
        avgPaceSec: round1(avgPace),
        bestTimeSec: Math.round(bestTime),
        avgPowerWatts: avgPower,
        gapToBestSec: gapToBest,
      };
    });

  const strengths: CoachingInsightItem[] = [];
  const improvements: CoachingInsightItem[] = [];

  if (trend === 'improving' && trendDeltaPct !== null) {
    strengths.push({ code: 'COACH_INSIGHT_TREND_UP', params: { pct: Math.abs(trendDeltaPct) } });
  } else if (trend === 'declining' && trendDeltaPct !== null) {
    improvements.push({ code: 'COACH_INSIGHT_TREND_DOWN', params: { pct: Math.abs(trendDeltaPct) } });
  }

  if (consistencyLevel === 'high' && paceCvPct !== null) {
    strengths.push({ code: 'COACH_INSIGHT_PACE_STEADY', params: { cv: paceCvPct } });
  } else if (consistencyLevel === 'low' && paceCvPct !== null) {
    improvements.push({ code: 'COACH_INSIGHT_PACE_IRREGULAR', params: { cv: paceCvPct } });
  }

  if (dnfCount > 0 && finishRatePct !== null && finishRatePct < 90) {
    improvements.push({ code: 'COACH_INSIGHT_FINISH_RATE', params: { dnf: dnfCount, pct: finishRatePct } });
  } else if (validRacesCount >= 5 && dnfCount === 0) {
    strengths.push({ code: 'COACH_INSIGHT_RELIABLE', params: { count: validRacesCount } });
  }

  if (podiumRatePct !== null && totalRacesCount >= COACHING_MIN_RACES_FOR_TREND) {
    if (podiumRatePct >= 40) {
      strengths.push({ code: 'COACH_INSIGHT_PODIUM_STRONG', params: { pct: podiumRatePct } });
    } else if (podiumRatePct < 15) {
      improvements.push({ code: 'COACH_INSIGHT_PODIUM_LOW', params: { pct: podiumRatePct } });
    }
  }

  if (avgPowerWatts !== null) {
    if (avgPowerWatts >= 180) {
      strengths.push({ code: 'COACH_INSIGHT_POWER_HIGH', params: { watts: avgPowerWatts } });
    } else if (avgPowerWatts < 130) {
      improvements.push({ code: 'COACH_INSIGHT_POWER_BUILD', params: { watts: avgPowerWatts } });
    }
  }

  if (avgStrokeRate !== null) {
    if (avgStrokeRate >= 22 && avgStrokeRate <= 30) {
      strengths.push({ code: 'COACH_INSIGHT_SPM_BALANCED', params: { spm: avgStrokeRate } });
    } else if (avgStrokeRate > 32) {
      improvements.push({ code: 'COACH_INSIGHT_SPM_HIGH', params: { spm: avgStrokeRate } });
    } else if (avgStrokeRate < 20) {
      improvements.push({ code: 'COACH_INSIGHT_SPM_LOW', params: { spm: avgStrokeRate } });
    }
  }

  const totalDistMeters = Math.max(finiteInt(safeSummary['totalDistanceMeters']), totalDistFromList);
  if (totalDistMeters >= 20000) {
    strengths.push({ code: 'COACH_INSIGHT_VOLUME_SOLID', params: { km: round1(totalDistMeters / 1000) } });
  }

  let fallbackSession: CoachingSessionTarget | null = null;
  if (overallAvgPaceSec !== null && overallAvgPaceSec > 0) {
    let focusCode = 'COACH_FOCUS_THRESHOLD';
    let targetPaceFactor = 1.03;
    let recommendedDistanceM = 2000;
    let targetSpm: number | null = avgStrokeRate !== null ? Math.min(28, Math.max(22, avgStrokeRate)) : 24;

    if (consistencyLevel === 'low') {
      focusCode = 'COACH_FOCUS_PACING';
      targetPaceFactor = 1.04;
      recommendedDistanceM = 2000;
      targetSpm = 24;
    } else if (trend === 'declining') {
      focusCode = 'COACH_FOCUS_AEROBIC';
      targetPaceFactor = 1.08;
      recommendedDistanceM = 3000;
      targetSpm = 21;
    } else if (trend === 'improving') {
      focusCode = 'COACH_FOCUS_SPEED';
      targetPaceFactor = 0.98;
      recommendedDistanceM = 1000;
      targetSpm = avgStrokeRate !== null ? Math.min(30, Math.max(26, avgStrokeRate + 1)) : 28;
    }

    const targetPaceSec = Math.round(overallAvgPaceSec * targetPaceFactor);
    const durationMin = Math.max(5, Math.round(((targetPaceSec * recommendedDistanceM) / 500) / 60));
    const targetPowerWatts =
      avgPowerWatts !== null ? Math.round(avgPowerWatts / (targetPaceFactor * targetPaceFactor)) : null;

    fallbackSession = {
      focusCode,
      recommendedDistanceM,
      durationMin,
      targetPowerWatts,
      targetPaceSec,
      targetSpm,
    };
  }

  return {
    totalRacesCount,
    validRacesCount,
    dnfCount,
    finishRatePct,
    winRatePct,
    podiumRatePct,
    hasEnoughDataForTrend,
    trend,
    trendDeltaPct,
    recentAvgPaceSec: recentAvgPaceSec !== null ? round1(recentAvgPaceSec) : null,
    overallAvgPaceSec: overallAvgPaceSec !== null ? round1(overallAvgPaceSec) : null,
    bestPaceSec: bestPaceSec !== null ? round1(bestPaceSec) : null,
    avgPowerWatts,
    avgStrokeRate,
    avgHeartRateBpm,
    paceCvPct,
    consistencyLevel,
    distanceRecords,
    strengths: strengths.slice(0, 4),
    improvements: improvements.slice(0, 4),
    fallbackSession,
  };
}

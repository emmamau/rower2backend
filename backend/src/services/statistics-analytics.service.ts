import { Op } from "sequelize";
import db from "../models";
import lastRaceTraceService from "./last-race-trace.service";
import userStore from "./user-store.service";

const Activities = db.activities;
const Users = db.users;

export interface PeriodAggregate {
  periodKey: string;
  label: string;
  racesCount: number;
  totalDistanceMeters: number;
  totalDurationSeconds: number;
  totalCaloriesKcal: number;
  totalWorkKj: number;
  avgPowerWatts: number;
  avgSpeedKmh: number;
  avgPaceSec: number;
  avgHeartRateBpm: number;
  avgStrokeRate: number;
}

export interface CategoryBenchmark {
  league: string;
  ageGroup: string | null;
  gender: string | null;
  filterDemographic: boolean;
  sampleSizePlayers: number;
  userMetrics: {
    avgPowerWatts: number;
    avgPaceSec: number;
    avgSpeedKmh: number;
    avgHeartRateBpm: number;
    avgStrokeRate: number;
    avgCaloriesPerRace: number;
    avgWorkKjPerRace: number;
    weeklyDistanceMeters: number;
  };
  categoryAvg: {
    avgPowerWatts: number;
    avgPaceSec: number;
    avgSpeedKmh: number;
    avgHeartRateBpm: number;
    avgStrokeRate: number;
    avgCaloriesPerRace: number;
    avgWorkKjPerRace: number;
    weeklyDistanceMeters: number;
  };
  categoryTop10: {
    avgPowerWatts: number;
    avgPaceSec: number;
    avgSpeedKmh: number;
  };
  percentiles: {
    power: number;
    pace: number;
    distance: number;
  };
}

export interface CoachingInsight {
  code: string;
  params?: Record<string, string | number>;
}

export interface CoachingReport {
  readinessScore: number;
  loadTrend: "increasing" | "steady" | "decreasing" | "detraining";
  weeklyLoadRatio: number;
  lastRaceAnalysis: {
    pacingStrategy: "negative_split" | "even_split" | "positive_split" | "insufficient_data";
    splitDeltaSec: number;
    powerStabilityPct: number;
    cardiacDriftPct: number | null;
    dominantZone: "Z1_RECOVERY" | "Z2_ENDURANCE" | "Z3_TEMPO" | "Z4_THRESHOLD" | "Z5_VO2MAX";
  } | null;
  strengths: CoachingInsight[];
  improvements: CoachingInsight[];
  nextSession: {
    focusCode: string;
    targetPowerWatts: number;
    targetPaceSec: number;
    targetSpm: number;
    targetHrMin: number;
    targetHrMax: number;
    recommendedDistanceM: number;
    durationMin: number;
  };
}

function getField(obj: any, key: string): any {
  if (!obj) return undefined;
  return typeof obj.get === "function" ? obj.get(key) : obj[key];
}

function getIsoWeekKey(date: Date): { key: string; label: string } {
  const d = new Date(Date.UTC(date.getFullYear(), date.getMonth(), date.getDate()));
  const dayNum = d.getUTCDay() || 7;
  d.setUTCDate(d.getUTCDate() + 4 - dayNum);
  const yearStart = new Date(Date.UTC(d.getUTCFullYear(), 0, 1));
  const weekNo = Math.ceil((((d.getTime() - yearStart.getTime()) / 86400000) + 1) / 7);
  const ww = String(weekNo).padStart(2, "0");
  return { key: `${d.getUTCFullYear()}-W${ww}`, label: `S${ww}` };
}

function getAgeGroup(birthYear?: number | null): string | null {
  if (!birthYear || birthYear < 1920 || birthYear > new Date().getFullYear()) return null;
  const age = new Date().getFullYear() - birthYear;
  if (age < 23) return "<23";
  if (age < 30) return "23-29";
  if (age < 40) return "30-39";
  if (age < 50) return "40-49";
  if (age < 60) return "50-59";
  return "60+";
}

function computeWorkKj(act: any): number {
  const stored = Number(getField(act, "totalWorkKj")) || 0;
  if (stored > 0) return stored;
  const pwr = Number(getField(act, "avgPower") || getField(act, "lastPower")) || 0;
  const sec = Number(getField(act, "elapsedTime")) || 0;
  return Number(((pwr * sec) / 1000).toFixed(1));
}

function computeCalories(act: any): number {
  const stored = Number(getField(act, "totalEnergy")) || 0;
  if (stored > 0) return stored;
  const kj = computeWorkKj(act);
  const sec = Number(getField(act, "elapsedTime")) || 0;
  if (kj <= 0 && sec <= 0) return 0;
  return Math.round(kj + (sec / 3600) * 300);
}

function computeSpeedKmh(act: any): number {
  const stored = Number(getField(act, "avgSpeedKmh")) || 0;
  if (stored > 0) return stored;
  const pace = Number(getField(act, "avgPace") || getField(act, "lastPace")) || 0;
  if (pace > 0) return Number(((500 / pace) * 3.6).toFixed(1));
  const dist = Number(getField(act, "netDistance")) || 0;
  const sec = Number(getField(act, "elapsedTime")) || 0;
  if (dist > 0 && sec > 0) return Number(((dist / sec) * 3.6).toFixed(1));
  return 0;
}

export function buildPeriodAggregates(activities: any[]): {
  weekly: PeriodAggregate[];
  monthly: PeriodAggregate[];
  annual: PeriodAggregate[];
} {
  type Acc = {
    label: string;
    racesCount: number;
    dist: number;
    sec: number;
    kcal: number;
    kj: number;
    pwrSum: number;
    pwrCnt: number;
    spdSum: number;
    spdCnt: number;
    paceSum: number;
    paceCnt: number;
    hrSum: number;
    hrCnt: number;
    spmSum: number;
    spmCnt: number;
  };

  const add = (map: Map<string, Acc>, key: string, label: string, act: any) => {
    let acc = map.get(key);
    if (!acc) {
      acc = {
        label,
        racesCount: 0,
        dist: 0,
        sec: 0,
        kcal: 0,
        kj: 0,
        pwrSum: 0,
        pwrCnt: 0,
        spdSum: 0,
        spdCnt: 0,
        paceSum: 0,
        paceCnt: 0,
        hrSum: 0,
        hrCnt: 0,
        spmSum: 0,
        spmCnt: 0,
      };
      map.set(key, acc);
    }
    acc.racesCount++;
    acc.dist += Number(getField(act, "netDistance")) || 0;
    acc.sec += Number(getField(act, "elapsedTime")) || 0;
    acc.kcal += computeCalories(act);
    acc.kj += computeWorkKj(act);

    const pwr = Number(getField(act, "avgPower") || getField(act, "lastPower")) || 0;
    if (pwr > 0) { acc.pwrSum += pwr; acc.pwrCnt++; }

    const spd = computeSpeedKmh(act);
    if (spd > 0) { acc.spdSum += spd; acc.spdCnt++; }

    const pace = Number(getField(act, "avgPace") || getField(act, "lastPace")) || 0;
    if (pace > 0) { acc.paceSum += pace; acc.paceCnt++; }

    const hr = Number(getField(act, "avgHeartRate") || getField(act, "lastHeartRate")) || 0;
    if (hr > 0) { acc.hrSum += hr; acc.hrCnt++; }

    const spm = Number(getField(act, "avgStrokeRate") || getField(act, "lastStrokeRate")) || 0;
    if (spm > 0) { acc.spmSum += spm; acc.spmCnt++; }
  };

  const wMap = new Map<string, Acc>();
  const mMap = new Map<string, Acc>();
  const yMap = new Map<string, Acc>();

  for (const act of activities) {
    const rawDate = getField(act, "createdAt") || getField(act, "updatedAt") || Date.now();
    const d = new Date(rawDate);
    if (Number.isNaN(d.getTime())) continue;

    const wk = getIsoWeekKey(d);
    add(wMap, wk.key, wk.label, act);

    const mm = String(d.getMonth() + 1).padStart(2, "0");
    const mKey = `${d.getFullYear()}-${mm}`;
    add(mMap, mKey, `${mm}/${String(d.getFullYear()).slice(-2)}`, act);

    const yKey = `${d.getFullYear()}`;
    add(yMap, yKey, yKey, act);
  }

  const finalize = (map: Map<string, Acc>, limit: number): PeriodAggregate[] => {
    return Array.from(map.entries())
      .sort(([a], [b]) => a.localeCompare(b))
      .slice(-limit)
      .map(([periodKey, a]) => ({
        periodKey,
        label: a.label,
        racesCount: a.racesCount,
        totalDistanceMeters: Math.round(a.dist),
        totalDurationSeconds: Math.round(a.sec),
        totalCaloriesKcal: Math.round(a.kcal),
        totalWorkKj: Number(a.kj.toFixed(1)),
        avgPowerWatts: a.pwrCnt > 0 ? Math.round(a.pwrSum / a.pwrCnt) : 0,
        avgSpeedKmh: a.spdCnt > 0 ? Number((a.spdSum / a.spdCnt).toFixed(1)) : 0,
        avgPaceSec: a.paceCnt > 0 ? Math.round(a.paceSum / a.paceCnt) : 0,
        avgHeartRateBpm: a.hrCnt > 0 ? Math.round(a.hrSum / a.hrCnt) : 0,
        avgStrokeRate: a.spmCnt > 0 ? Number((a.spmSum / a.spmCnt).toFixed(1)) : 0,
      }));
  };

  return {
    weekly: finalize(wMap, 12),
    monthly: finalize(mMap, 12),
    annual: finalize(yMap, 10),
  };
}

export async function buildCategoryComparison(
  user: any,
  userActivities: any[],
  filterDemographic: boolean
): Promise<CategoryBenchmark> {
  const league = String(user.currentLeague || user.league || "BRONZE").toUpperCase();
  const userBirthYear = user.birthYear || user.anneeNaissance || null;
  const userAgeGroup = getAgeGroup(userBirthYear);
  const userGender = user.gender || user.sexe || null;

  const summarizePlayer = (acts: any[]) => {
    let pwrSum = 0, pwrCnt = 0;
    let paceSum = 0, paceCnt = 0;
    let spdSum = 0, spdCnt = 0;
    let hrSum = 0, hrCnt = 0;
    let spmSum = 0, spmCnt = 0;
    let kcalSum = 0, kjSum = 0;
    let recentDist = 0;
    const fourWeeksAgo = Date.now() - 28 * 86400000;

    for (const a of acts) {
      const pwr = Number(getField(a, "avgPower") || getField(a, "lastPower")) || 0;
      if (pwr > 0) { pwrSum += pwr; pwrCnt++; }
      const pace = Number(getField(a, "avgPace") || getField(a, "lastPace")) || 0;
      if (pace > 0) { paceSum += pace; paceCnt++; }
      const spd = computeSpeedKmh(a);
      if (spd > 0) { spdSum += spd; spdCnt++; }
      const hr = Number(getField(a, "avgHeartRate") || getField(a, "lastHeartRate")) || 0;
      if (hr > 0) { hrSum += hr; hrCnt++; }
      const spm = Number(getField(a, "avgStrokeRate") || getField(a, "lastStrokeRate")) || 0;
      if (spm > 0) { spmSum += spm; spmCnt++; }
      kcalSum += computeCalories(a);
      kjSum += computeWorkKj(a);

      const dt = new Date(getField(a, "createdAt") || getField(a, "updatedAt") || 0).getTime();
      if (dt >= fourWeeksAgo) {
        recentDist += Number(getField(a, "netDistance")) || 0;
      }
    }

    const n = Math.max(1, acts.length);
    return {
      avgPowerWatts: pwrCnt > 0 ? Math.round(pwrSum / pwrCnt) : 0,
      avgPaceSec: paceCnt > 0 ? Math.round(paceSum / paceCnt) : 0,
      avgSpeedKmh: spdCnt > 0 ? Number((spdSum / spdCnt).toFixed(1)) : 0,
      avgHeartRateBpm: hrCnt > 0 ? Math.round(hrSum / hrCnt) : 0,
      avgStrokeRate: spmCnt > 0 ? Number((spmSum / spmCnt).toFixed(1)) : 0,
      avgCaloriesPerRace: Math.round(kcalSum / n),
      avgWorkKjPerRace: Number((kjSum / n).toFixed(1)),
      weeklyDistanceMeters: Math.round(recentDist / 4),
    };
  };

  const userMetrics = summarizePlayer(userActivities);

  // Gather peer users in the same league (and optional demographic filter)
  let peerUsers: any[] = [];
  try {
    const rows = await Users.findAll({
      where: {
        currentLeague: league,
        isRevoked: { [Op.ne]: true },
      },
      attributes: ["id", "login", "watchUserId", "currentLeague", "gender", "sexe", "birthYear", "anneeNaissance"],
      limit: 200,
    });
    peerUsers = rows.map((r) => r.get({ plain: true }));
  } catch {
    peerUsers = (await userStore.getAllUsers?.()) || [];
    peerUsers = peerUsers.filter((u) => String(u.currentLeague || "BRONZE").toUpperCase() === league);
  }

  if (filterDemographic) {
    peerUsers = peerUsers.filter((u) => {
      if (userGender && (u.gender || u.sexe) && (u.gender || u.sexe) !== userGender) return false;
      if (userAgeGroup && getAgeGroup(u.birthYear || u.anneeNaissance) !== userAgeGroup) return false;
      return true;
    });
  }

  // Batch-fetch peer activities in a single query to avoid N+1 roundtrips
  const peerCandidateIds = new Set<string>();
  for (const peer of peerUsers) {
    if (peer.id === user.id) continue;
    if (peer.id) peerCandidateIds.add(String(peer.id));
    if (peer.login) peerCandidateIds.add(String(peer.login));
    if (peer.watchUserId) peerCandidateIds.add(String(peer.watchUserId));
  }

  const actsByUserId = new Map<string, any[]>();
  if (peerCandidateIds.size > 0) {
    try {
      const batchedActs = await Activities.findAll({
        where: {
          userId: { [Op.in]: Array.from(peerCandidateIds) },
          isBot: false,
        },
        attributes: [
          "id",
          "userId",
          "avgPower",
          "lastPower",
          "avgPace",
          "lastPace",
          "avgSpeedKmh",
          "avgHeartRate",
          "lastHeartRate",
          "avgStrokeRate",
          "lastStrokeRate",
          "totalEnergy",
          "elapsedTime",
          "netDistance",
          "createdAt",
          "updatedAt",
        ],
        order: [["createdAt", "DESC"]],
        limit: Math.min(5000, peerUsers.length * 50),
      });
      for (const act of batchedActs) {
        const uid = String(getField(act, "userId") || "");
        if (!uid) continue;
        let list = actsByUserId.get(uid);
        if (!list) {
          list = [];
          actsByUserId.set(uid, list);
        }
        if (list.length < 50) {
          list.push(act);
        }
      }
    } catch {
      // Fallback to in-memory store below if DB is unavailable
    }
  }

  const peerSummaries: ReturnType<typeof summarizePlayer>[] = [];
  for (const peer of peerUsers) {
    if (peer.id === user.id) {
      if (userActivities.length > 0) peerSummaries.push(userMetrics);
      continue;
    }
    let peerActs: any[] = [];
    const seenIds = new Set<string>();
    for (const candidateId of [peer.id, peer.login, peer.watchUserId]) {
      if (!candidateId) continue;
      const found = actsByUserId.get(String(candidateId));
      if (found) {
        for (const a of found) {
          const aid = String(getField(a, "id") || "");
          if (!aid || !seenIds.has(aid)) {
            if (aid) seenIds.add(aid);
            peerActs.push(a);
          }
        }
      }
    }
    if (peerActs.length === 0 && actsByUserId.size === 0) {
      peerActs = userStore.findActivitiesForUser(peer.id, [peer.login || "", peer.watchUserId || ""]);
    }
    if (peerActs.length > 50) {
      peerActs = peerActs.slice(0, 50);
    }
    if (peerActs.length > 0) {
      peerSummaries.push(summarizePlayer(peerActs));
    }
  }

  // Fallback baseline if league has very few active human players yet
  if (peerSummaries.length < 2) {
    const baseline = league === "GOLD"
      ? { pwr: 235, pace: 112, spd: 16.1, hr: 158, spm: 28, kcal: 160, kj: 140, wk: 18000 }
      : league === "SILVER"
        ? { pwr: 185, pace: 123, spd: 14.6, hr: 152, spm: 26, kcal: 130, kj: 110, wk: 11000 }
        : { pwr: 145, pace: 135, spd: 13.3, hr: 145, spm: 24, kcal: 105, kj: 85, wk: 6000 };

    return {
      league,
      ageGroup: userAgeGroup,
      gender: userGender,
      filterDemographic,
      sampleSizePlayers: Math.max(1, peerSummaries.length),
      userMetrics,
      categoryAvg: {
        avgPowerWatts: baseline.pwr,
        avgPaceSec: baseline.pace,
        avgSpeedKmh: baseline.spd,
        avgHeartRateBpm: baseline.hr,
        avgStrokeRate: baseline.spm,
        avgCaloriesPerRace: baseline.kcal,
        avgWorkKjPerRace: baseline.kj,
        weeklyDistanceMeters: baseline.wk,
      },
      categoryTop10: {
        avgPowerWatts: Math.round(baseline.pwr * 1.18),
        avgPaceSec: Math.round(baseline.pace * 0.92),
        avgSpeedKmh: Number((baseline.spd * 1.09).toFixed(1)),
      },
      percentiles: {
        power: userMetrics.avgPowerWatts > 0 ? Math.min(99, Math.max(5, Math.round((userMetrics.avgPowerWatts / (baseline.pwr * 1.2)) * 80))) : 50,
        pace: userMetrics.avgPaceSec > 0 ? Math.min(99, Math.max(5, Math.round((baseline.pace / userMetrics.avgPaceSec) * 60))) : 50,
        distance: userMetrics.weeklyDistanceMeters > 0 ? Math.min(99, Math.max(5, Math.round((userMetrics.weeklyDistanceMeters / (baseline.wk * 1.3)) * 75))) : 50,
      },
    };
  }

  const avgOf = (vals: number[]) => {
    const valid = vals.filter((v) => v > 0);
    return valid.length > 0 ? valid.reduce((s, v) => s + v, 0) / valid.length : 0;
  };

  const sortedPowers = peerSummaries.map((p) => p.avgPowerWatts).filter((v) => v > 0).sort((a, b) => b - a);
  const sortedPaces = peerSummaries.map((p) => p.avgPaceSec).filter((v) => v > 0).sort((a, b) => a - b);
  const sortedSpeeds = peerSummaries.map((p) => p.avgSpeedKmh).filter((v) => v > 0).sort((a, b) => b - a);
  const sortedDists = peerSummaries.map((p) => p.weeklyDistanceMeters).sort((a, b) => b - a);

  const top10Idx = (len: number) => Math.max(0, Math.floor(len * 0.1));
  const percentileOfHigher = (val: number, sortedDesc: number[]) => {
    if (!val || sortedDesc.length === 0) return 50;
    const below = sortedDesc.filter((v) => v <= val).length;
    return Math.min(99, Math.max(1, Math.round((below / sortedDesc.length) * 100)));
  };
  const percentileOfLower = (val: number, sortedAsc: number[]) => {
    if (!val || sortedAsc.length === 0) return 50;
    const slower = sortedAsc.filter((v) => v >= val).length;
    return Math.min(99, Math.max(1, Math.round((slower / sortedAsc.length) * 100)));
  };

  return {
    league,
    ageGroup: userAgeGroup,
    gender: userGender,
    filterDemographic,
    sampleSizePlayers: peerSummaries.length,
    userMetrics,
    categoryAvg: {
      avgPowerWatts: Math.round(avgOf(peerSummaries.map((p) => p.avgPowerWatts))),
      avgPaceSec: Math.round(avgOf(peerSummaries.map((p) => p.avgPaceSec))),
      avgSpeedKmh: Number(avgOf(peerSummaries.map((p) => p.avgSpeedKmh)).toFixed(1)),
      avgHeartRateBpm: Math.round(avgOf(peerSummaries.map((p) => p.avgHeartRateBpm))),
      avgStrokeRate: Number(avgOf(peerSummaries.map((p) => p.avgStrokeRate)).toFixed(1)),
      avgCaloriesPerRace: Math.round(avgOf(peerSummaries.map((p) => p.avgCaloriesPerRace))),
      avgWorkKjPerRace: Number(avgOf(peerSummaries.map((p) => p.avgWorkKjPerRace)).toFixed(1)),
      weeklyDistanceMeters: Math.round(avgOf(peerSummaries.map((p) => p.weeklyDistanceMeters))),
    },
    categoryTop10: {
      avgPowerWatts: sortedPowers[top10Idx(sortedPowers.length)] || userMetrics.avgPowerWatts,
      avgPaceSec: sortedPaces[top10Idx(sortedPaces.length)] || userMetrics.avgPaceSec,
      avgSpeedKmh: sortedSpeeds[top10Idx(sortedSpeeds.length)] || userMetrics.avgSpeedKmh,
    },
    percentiles: {
      power: percentileOfHigher(userMetrics.avgPowerWatts, sortedPowers),
      pace: percentileOfLower(userMetrics.avgPaceSec, sortedPaces),
      distance: percentileOfHigher(userMetrics.weeklyDistanceMeters, sortedDists),
    },
  };
}

export function buildCoachingReport(
  user: any,
  activities: any[],
  weeklyAggregates: PeriodAggregate[],
  lastRace: Awaited<ReturnType<typeof lastRaceTraceService.getLastRaceTrace>>,
  benchmark: CategoryBenchmark
): CoachingReport {
  const now = Date.now();
  const sevenDaysAgo = now - 7 * 86400000;
  const twentyEightDaysAgo = now - 28 * 86400000;

  let dist7d = 0;
  let dist28d = 0;
  for (const act of activities) {
    const dt = new Date(getField(act, "createdAt") || getField(act, "updatedAt") || 0).getTime();
    const d = Number(getField(act, "netDistance")) || 0;
    if (dt >= sevenDaysAgo) dist7d += d;
    if (dt >= twentyEightDaysAgo) dist28d += d;
  }

  const avgWeekly28d = dist28d / 4;
  const weeklyLoadRatio = avgWeekly28d > 0 ? Number((dist7d / avgWeekly28d).toFixed(2)) : (dist7d > 0 ? 1.2 : 0);

  let loadTrend: CoachingReport["loadTrend"] = "steady";
  if (dist7d === 0 && avgWeekly28d > 0) loadTrend = "detraining";
  else if (weeklyLoadRatio >= 1.2) loadTrend = "increasing";
  else if (weeklyLoadRatio > 0 && weeklyLoadRatio <= 0.75) loadTrend = "decreasing";

  let readinessScore = 72;
  if (loadTrend === "steady") readinessScore = 84;
  else if (loadTrend === "increasing" && weeklyLoadRatio <= 1.45) readinessScore = 78;
  else if (loadTrend === "increasing") readinessScore = 62; // high acute load
  else if (loadTrend === "decreasing") readinessScore = 75;
  else if (loadTrend === "detraining") readinessScore = 58;

  // Analyze last race trace
  let lastRaceAnalysis: CoachingReport["lastRaceAnalysis"] = null;
  const strengths: CoachingInsight[] = [];
  const improvements: CoachingInsight[] = [];

  if (lastRace && lastRace.samples.length >= 4) {
    const mid = Math.floor(lastRace.samples.length / 2);
    const firstHalf = lastRace.samples.slice(0, mid);
    const secondHalf = lastRace.samples.slice(mid);

    const avgVal = (arr: typeof firstHalf, fn: (s: (typeof firstHalf)[0]) => number) => {
      const valid = arr.map(fn).filter((v) => v > 0);
      return valid.length > 0 ? valid.reduce((a, b) => a + b, 0) / valid.length : 0;
    };

    const pace1 = avgVal(firstHalf, (s) => s.pace);
    const pace2 = avgVal(secondHalf, (s) => s.pace);
    const splitDeltaSec = pace1 > 0 && pace2 > 0 ? Number((pace2 - pace1).toFixed(1)) : 0;

    let pacingStrategy: NonNullable<CoachingReport["lastRaceAnalysis"]>["pacingStrategy"] = "even_split";
    if (splitDeltaSec <= -1.5) pacingStrategy = "negative_split";
    else if (splitDeltaSec >= 2.0) pacingStrategy = "positive_split";

    const powers = lastRace.samples.map((s) => s.p).filter((p) => p > 0);
    let powerStabilityPct = 85;
    if (powers.length >= 3) {
      const meanP = powers.reduce((a, b) => a + b, 0) / powers.length;
      const variance = powers.reduce((a, b) => a + (b - meanP) ** 2, 0) / powers.length;
      const cv = meanP > 0 ? (Math.sqrt(variance) / meanP) * 100 : 15;
      powerStabilityPct = Math.max(10, Math.min(99, Math.round(100 - cv)));
    }

    const hr1 = avgVal(firstHalf, (s) => s.hr);
    const hr2 = avgVal(secondHalf, (s) => s.hr);
    const p1 = avgVal(firstHalf, (s) => s.p);
    const p2 = avgVal(secondHalf, (s) => s.p);
    let cardiacDriftPct: number | null = null;
    if (hr1 > 0 && hr2 > 0 && p1 > 0 && p2 > 0) {
      const ratio1 = hr1 / p1;
      const ratio2 = hr2 / p2;
      cardiacDriftPct = Number((((ratio2 - ratio1) / ratio1) * 100).toFixed(1));
    }

    const avgHr = lastRace.avgHeartRate || Math.round(avgVal(lastRace.samples, (s) => s.hr));
    const birthYear = user.birthYear || user.anneeNaissance;
    const estMaxHr = birthYear ? Math.max(150, 208 - Math.round(0.7 * (new Date().getFullYear() - birthYear))) : 190;
    const hrRatio = avgHr > 0 ? avgHr / estMaxHr : 0.78;
    let dominantZone: NonNullable<CoachingReport["lastRaceAnalysis"]>["dominantZone"] = "Z3_TEMPO";
    if (hrRatio < 0.65) dominantZone = "Z1_RECOVERY";
    else if (hrRatio < 0.75) dominantZone = "Z2_ENDURANCE";
    else if (hrRatio < 0.84) dominantZone = "Z3_TEMPO";
    else if (hrRatio < 0.92) dominantZone = "Z4_THRESHOLD";
    else dominantZone = "Z5_VO2MAX";

    lastRaceAnalysis = {
      pacingStrategy,
      splitDeltaSec,
      powerStabilityPct,
      cardiacDriftPct,
      dominantZone,
    };

    if (pacingStrategy === "negative_split" || pacingStrategy === "even_split") {
      strengths.push({ code: "COACH_STRENGTH_PACING", params: { delta: Math.abs(splitDeltaSec) } });
    } else {
      improvements.push({ code: "COACH_IMPROVE_POSITIVE_SPLIT", params: { delta: splitDeltaSec } });
    }

    if (powerStabilityPct >= 82) {
      strengths.push({ code: "COACH_STRENGTH_STABILITY", params: { pct: powerStabilityPct } });
    } else {
      improvements.push({ code: "COACH_IMPROVE_STABILITY", params: { pct: powerStabilityPct } });
    }

    if (cardiacDriftPct !== null && cardiacDriftPct > 8) {
      improvements.push({ code: "COACH_IMPROVE_CARDIAC_DRIFT", params: { pct: cardiacDriftPct } });
    }
  }

  // Category & macro strengths/improvements
  if (benchmark.userMetrics.avgPowerWatts > benchmark.categoryAvg.avgPowerWatts && benchmark.categoryAvg.avgPowerWatts > 0) {
    strengths.push({
      code: "COACH_STRENGTH_POWER_CAT",
      params: {
        watts: benchmark.userMetrics.avgPowerWatts,
        catWatts: benchmark.categoryAvg.avgPowerWatts,
        league: benchmark.league,
      },
    });
  } else if (benchmark.categoryAvg.avgPowerWatts > 0) {
    improvements.push({
      code: "COACH_IMPROVE_POWER_GAP",
      params: {
        gap: benchmark.categoryAvg.avgPowerWatts - benchmark.userMetrics.avgPowerWatts,
        league: benchmark.league,
      },
    });
  }

  if (weeklyAggregates.length >= 3) {
    strengths.push({ code: "COACH_STRENGTH_CONSISTENCY", params: { weeks: weeklyAggregates.length } });
  }
  if (loadTrend === "detraining" || loadTrend === "decreasing") {
    improvements.push({ code: "COACH_IMPROVE_VOLUME_DROP" });
  }

  // Next session recommendation
  const baseWatts = benchmark.userMetrics.avgPowerWatts || benchmark.categoryAvg.avgPowerWatts || 160;
  const basePace = benchmark.userMetrics.avgPaceSec || benchmark.categoryAvg.avgPaceSec || 130;
  const birthYear = user.birthYear || user.anneeNaissance;
  const estMaxHr = birthYear ? Math.max(150, 208 - Math.round(0.7 * (new Date().getFullYear() - birthYear))) : 190;

  let focusCode = "COACH_FOCUS_THRESHOLD";
  let targetPowerWatts = Math.round(baseWatts * 1.03);
  let targetPaceSec = Math.max(85, Math.round(basePace * 0.98));
  let targetSpm = 26;
  let targetHrMin = Math.round(estMaxHr * 0.80);
  let targetHrMax = Math.round(estMaxHr * 0.88);
  let recommendedDistanceM = 2000;
  let durationMin = 20;

  if (lastRaceAnalysis?.cardiacDriftPct && lastRaceAnalysis.cardiacDriftPct > 8) {
    focusCode = "COACH_FOCUS_AEROBIC_BASE";
    targetPowerWatts = Math.round(baseWatts * 0.82);
    targetPaceSec = Math.round(basePace * 1.06);
    targetSpm = 21;
    targetHrMin = Math.round(estMaxHr * 0.65);
    targetHrMax = Math.round(estMaxHr * 0.75);
    recommendedDistanceM = 5000;
    durationMin = 25;
  } else if (lastRaceAnalysis?.pacingStrategy === "positive_split") {
    focusCode = "COACH_FOCUS_NEGATIVE_SPLIT";
    targetPowerWatts = baseWatts;
    targetPaceSec = basePace;
    targetSpm = 24;
    recommendedDistanceM = 2000;
    durationMin = 15;
  } else if (loadTrend === "increasing" && weeklyLoadRatio > 1.35) {
    focusCode = "COACH_FOCUS_ACTIVE_RECOVERY";
    targetPowerWatts = Math.round(baseWatts * 0.72);
    targetPaceSec = Math.round(basePace * 1.12);
    targetSpm = 19;
    targetHrMin = Math.round(estMaxHr * 0.60);
    targetHrMax = Math.round(estMaxHr * 0.70);
    recommendedDistanceM = 3000;
    durationMin = 18;
  }

  return {
    readinessScore,
    loadTrend,
    weeklyLoadRatio,
    lastRaceAnalysis,
    strengths: strengths.slice(0, 3),
    improvements: improvements.slice(0, 3),
    nextSession: {
      focusCode,
      targetPowerWatts,
      targetPaceSec,
      targetSpm,
      targetHrMin,
      targetHrMax,
      recommendedDistanceM,
      durationMin,
    },
  };
}

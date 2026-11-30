const test = require("node:test");
const assert = require("node:assert/strict");

const lastRaceTraceService = require("../dist/services/last-race-trace.service").default;
const {
  buildPeriodAggregates,
  buildCategoryComparison,
  buildCoachingReport,
} = require("../dist/services/statistics-analytics.service");

test("LastRaceTraceService keeps only the last finished race trace per user", async () => {
  const userId = "test_sub_user_trace_1";

  // Race 1
  lastRaceTraceService.recordTick({
    raceId: "RACE_1",
    userId,
    elapsedSec: 1,
    distanceM: 5,
    powerWatts: 180,
    paceSec: 125,
    speedKmh: 14.4,
    strokeRate: 24,
    heartRate: 140,
    isFinished: false,
  });
  lastRaceTraceService.recordTick({
    raceId: "RACE_1",
    userId,
    elapsedSec: 10,
    distanceM: 50,
    powerWatts: 200,
    paceSec: 120,
    speedKmh: 15.0,
    strokeRate: 26,
    heartRate: 155,
    isFinished: true,
  });
  await lastRaceTraceService.finalizeLastRaceTrace({
    raceId: "RACE_1",
    userId,
    targetDistance: 50,
    netDistance: 50,
    elapsedTime: 10,
    avgPower: 190,
    avgPace: 122,
    avgSpeedKmh: 14.7,
    avgStrokeRate: 25,
  });

  // Race 2 overwrites Race 1
  lastRaceTraceService.recordTick({
    raceId: "RACE_2",
    userId,
    elapsedSec: 1,
    distanceM: 6,
    powerWatts: 220,
    paceSec: 116,
    speedKmh: 15.5,
    strokeRate: 28,
    heartRate: 150,
    isFinished: false,
  });
  const totals = lastRaceTraceService.recordTick({
    raceId: "RACE_2",
    userId,
    elapsedSec: 12,
    distanceM: 60,
    powerWatts: 240,
    paceSec: 112,
    speedKmh: 16.1,
    strokeRate: 30,
    heartRate: 170,
    isFinished: true,
  });
  assert.equal(totals.avgHeartRate, 160);
  assert.equal(totals.maxHeartRate, 170);
  assert.ok(totals.totalWorkKj > 0);
  assert.ok(totals.totalEnergy > 0);

  await lastRaceTraceService.finalizeLastRaceTrace({
    raceId: "RACE_2",
    userId,
    targetDistance: 60,
    netDistance: 60,
    elapsedTime: 12,
    avgPower: 230,
    avgPace: 114,
    avgSpeedKmh: 15.8,
    avgStrokeRate: 29,
  });

  const stored = await lastRaceTraceService.getLastRaceTrace(userId);
  assert.ok(stored);
  assert.equal(stored.activityId, "RACE_2");
  assert.equal(stored.samples.length, 2);
});

test("buildPeriodAggregates, buildCategoryComparison, and buildCoachingReport produce coherent analytics", async () => {
  const now = Date.now();
  const activities = [
    {
      id: "a1",
      createdAt: new Date(now - 2 * 86400000),
      netDistance: 2000,
      elapsedTime: 480,
      avgPower: 200,
      avgPace: 120,
      avgSpeedKmh: 15.0,
      avgStrokeRate: 26,
      avgHeartRate: 158,
      totalEnergy: 136,
      totalWorkKj: 96,
    },
    {
      id: "a2",
      createdAt: new Date(now - 40 * 86400000),
      netDistance: 2000,
      elapsedTime: 500,
      avgPower: 185,
      avgPace: 125,
      avgSpeedKmh: 14.4,
      avgStrokeRate: 25,
      avgHeartRate: 154,
      totalEnergy: 134,
      totalWorkKj: 92.5,
    },
  ];

  const aggs = buildPeriodAggregates(activities);
  assert.ok(aggs.weekly.length >= 2);
  assert.ok(aggs.monthly.length >= 1);
  assert.equal(aggs.annual.length >= 1, true);

  const user = { id: "u_coach", currentLeague: "SILVER", birthYear: 1990, gender: "M" };
  const benchmark = await buildCategoryComparison(user, activities, false);
  assert.equal(benchmark.league, "SILVER");
  assert.ok(benchmark.categoryAvg.avgPowerWatts > 0);

  const lastTrace = {
    userId: "u_coach",
    activityId: "RACE_LAST",
    raceDate: new Date(),
    targetDistance: 2000,
    netDistance: 2000,
    elapsedTime: 480,
    avgPower: 200,
    avgPace: 120,
    avgSpeedKmh: 15.0,
    avgStrokeRate: 26,
    avgHeartRate: 158,
    maxHeartRate: 174,
    totalEnergy: 136,
    totalWorkKj: 96,
    samples: [
      { t: 60, d: 250, p: 195, v: 14.8, pace: 122, spm: 25, hr: 145, kcal: 16, kj: 11.7 },
      { t: 180, d: 750, p: 198, v: 14.9, pace: 121, spm: 26, hr: 155, kcal: 48, kj: 35.6 },
      { t: 300, d: 1250, p: 205, v: 15.2, pace: 118, spm: 27, hr: 164, kcal: 84, kj: 61.5 },
      { t: 480, d: 2000, p: 215, v: 15.5, pace: 116, spm: 28, hr: 174, kcal: 136, kj: 96.0 },
    ],
  };

  const coaching = buildCoachingReport(user, activities, aggs.weekly, lastTrace, benchmark);
  assert.ok(coaching.readinessScore >= 0 && coaching.readinessScore <= 100);
  assert.equal(coaching.lastRaceAnalysis.pacingStrategy, "negative_split");
  assert.ok(coaching.nextSession.targetPowerWatts > 0);
});

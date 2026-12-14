const test = require("node:test");
const assert = require("node:assert/strict");

const db = require("../dist/models").default;
const userStore = require("../dist/services/user-store.service").default;
const JwtService = require("../dist/services/jwt.service").default;
const {
  getUserParticipatedActivities,
  resolveRequestUserId,
} = require("../dist/services/user-history.service");
const { getRaceHistory } = require("../dist/controllers/race.controller");
const { getAll: getActivityHistory } = require("../dist/controllers/activity.controller");
const { getUserProfile, getUserStatistics } = require("../dist/controllers/user.controller");

const mockRes = () => {
  const res = {
    statusCode: 200,
    body: null,
    status(code) {
      this.statusCode = code;
      return this;
    },
    json(payload) {
      this.body = payload;
      return this;
    },
  };
  return res;
};

test("resolveRequestUserId extracts userId from Bearer JWT or query/params", () => {
  const token = JwtService.sign({ userId: "usr_jwt_123" });
  const reqWithJwt = {
    headers: { authorization: `Bearer ${token}` },
    params: {},
    query: {},
  };
  assert.equal(resolveRequestUserId(reqWithJwt), "usr_jwt_123");

  const reqWithQuery = {
    headers: {},
    params: {},
    query: { userId: "usr_query_456" },
  };
  assert.equal(resolveRequestUserId(reqWithQuery), "usr_query_456");

  const reqAnon = { headers: {}, params: {}, query: {} };
  assert.equal(resolveRequestUserId(reqAnon), null);
});

test("getRaceHistory and getActivityHistory return [] for anonymous/guest visitors", async () => {
  const res1 = mockRes();
  await getRaceHistory({ headers: {}, params: {}, query: {} }, res1);
  assert.equal(res1.statusCode, 200);
  assert.deepEqual(res1.body, []);

  const res2 = mockRes();
  await getRaceHistory({ headers: {}, params: {}, query: { userId: "guest" } }, res2);
  assert.equal(res2.statusCode, 200);
  assert.deepEqual(res2.body, []);

  const res3 = mockRes();
  await getActivityHistory({ headers: {}, params: {}, query: {} }, res3);
  assert.equal(res3.statusCode, 200);
  assert.deepEqual(res3.body, []);
});

test("User history filters strictly by user (including watchUserId), excludes 0m/waiting, and respects subscription limits", async () => {
  const now = Date.now();
  const daysAgo = (d) => new Date(now - d * 24 * 60 * 60 * 1000);

  const freeUserId = "hist_free_user_1";
  const freeWatchId = "watch_free_1";
  const subUserId = "hist_sub_user_2";
  const otherUserId = "hist_other_user_3";

  userStore.cacheUser({
    id: freeUserId,
    name: "FreeRower",
    login: "free@example.com",
    watchUserId: freeWatchId,
    isSubscriber: false,
    subscriptionTier: "free",
    isAdmin: false,
    totalRaces: 0,
    totalWins: 0,
    podiums: 0,
    points: 0,
    bestRank: 0,
    lastRank: 0,
    createdAt: new Date(),
    updatedAt: new Date(),
  });

  userStore.cacheUser({
    id: subUserId,
    name: "ProRower",
    login: "pro@example.com",
    isSubscriber: true,
    subscriptionTier: "club_elite",
    isAdmin: false,
    totalRaces: 0,
    totalWins: 0,
    podiums: 0,
    points: 0,
    bestRank: 0,
    lastRank: 0,
    createdAt: new Date(),
    updatedAt: new Date(),
  });

  // Stub DB findAll to avoid requiring a live PostgreSQL instance in unit tests
  const origActFindAll = db.activities.findAll;
  const origRaceFindAll = db.races.findAll;
  db.activities.findAll = async () => [];
  db.races.findAll = async () => [];

  try {
    // Free user: 1 recent race via main ID, 1 recent race via watchUserId, 1 old race (15 days ago), 1 waiting 0m race
    userStore.recordActivity({
      id: "RACE_FREE_1_" + freeUserId,
      activityId: "RACE_FREE_1",
      userId: freeUserId,
      userName: "FreeRower",
      isBot: false,
      raceMode: "race",
      targetDistance: 2000,
      netDistance: 2000,
      elapsedTime: 420,
      status: "finished",
      createdAt: daysAgo(1),
      updatedAt: daysAgo(1),
    });
    userStore.recordActivity({
      id: "RACE_FREE_WATCH_" + freeWatchId,
      activityId: "RACE_FREE_WATCH",
      userId: freeWatchId,
      userName: "FreeRower",
      isBot: false,
      raceMode: "solo",
      targetDistance: 1000,
      netDistance: 850,
      elapsedTime: 210,
      status: "stopped",
      createdAt: daysAgo(0.1),
      updatedAt: daysAgo(0.1),
    });
    userStore.recordActivity({
      id: "RACE_FREE_OLD_" + freeUserId,
      activityId: "RACE_FREE_OLD",
      userId: freeUserId,
      userName: "FreeRower",
      isBot: false,
      raceMode: "race",
      targetDistance: 2000,
      netDistance: 2000,
      elapsedTime: 430,
      status: "finished",
      createdAt: daysAgo(15),
      updatedAt: daysAgo(15),
    });
    userStore.recordActivity({
      id: "RACE_FREE_ZERO_" + freeUserId,
      activityId: "RACE_FREE_ZERO",
      userId: freeUserId,
      userName: "FreeRower",
      isBot: false,
      raceMode: "race",
      targetDistance: 2000,
      netDistance: 0,
      elapsedTime: 0,
      status: "waiting",
      createdAt: daysAgo(0.05),
      updatedAt: daysAgo(0.05),
    });

    // Other user's race (must NEVER appear in freeUser or subUser history)
    userStore.recordActivity({
      id: "RACE_OTHER_" + otherUserId,
      activityId: "RACE_OTHER",
      userId: otherUserId,
      userName: "OtherRower",
      isBot: false,
      raceMode: "race",
      targetDistance: 2000,
      netDistance: 2000,
      elapsedTime: 400,
      status: "finished",
      createdAt: daysAgo(0.2),
      updatedAt: daysAgo(0.2),
    });

    // Subscriber: 35 races (some > 10 days ago, all must be returned without 10/15/30 cap)
    for (let i = 0; i < 35; i++) {
      userStore.recordActivity({
        id: `RACE_SUB_${i}_${subUserId}`,
        activityId: `RACE_SUB_${i}`,
        userId: subUserId,
        userName: "ProRower",
        isBot: false,
        raceMode: i % 2 === 0 ? "race" : "solo",
        targetDistance: 2000,
        netDistance: 2000,
        elapsedTime: 410 + i,
        status: "finished",
        createdAt: daysAgo(i),
        updatedAt: daysAgo(i),
      });
    }

    // 1. Verify Free user history
    const freeHist = await getUserParticipatedActivities(freeUserId);
    assert.equal(freeHist.isSubscriber, false);
    assert.equal(freeHist.historyDaysLimit, 10);
    assert.equal(freeHist.totalRacesAvailable, 3); // 2 recent + 1 old (0m waiting excluded)
    assert.equal(freeHist.olderRacesLocked, 1);
    assert.equal(freeHist.activities.length, 2);
    assert.equal(freeHist.activities[0].activityId, "RACE_FREE_WATCH"); // Most recent first
    assert.equal(freeHist.activities[1].activityId, "RACE_FREE_1");

    // 2. Verify Subscriber history (no 10-day limit, no 10/15/30 cap)
    const subHist = await getUserParticipatedActivities(subUserId);
    assert.equal(subHist.isSubscriber, true);
    assert.equal(subHist.historyDaysLimit, null);
    assert.equal(subHist.totalRacesAvailable, 35);
    assert.equal(subHist.olderRacesLocked, 0);
    assert.equal(subHist.activities.length, 35);

    // 3. Verify GET /api/race/history for free user
    const raceHistRes = mockRes();
    await getRaceHistory({ headers: {}, params: {}, query: { userId: freeUserId } }, raceHistRes);
    assert.equal(raceHistRes.statusCode, 200);
    assert.equal(raceHistRes.body.length, 2);
    assert.deepEqual(
      raceHistRes.body.map((r) => r.race.id),
      ["RACE_FREE_WATCH", "RACE_FREE_1"]
    );

    // 4. Verify GET /api/race/history for subscriber returns all 35
    const subRaceHistRes = mockRes();
    await getRaceHistory({ headers: {}, params: {}, query: { userId: subUserId } }, subRaceHistRes);
    assert.equal(subRaceHistRes.statusCode, 200);
    assert.equal(subRaceHistRes.body.length, 35);

    // 5. Verify GET /api/user/profile/:userId for subscriber returns all 35 (no limit: 10)
    const profileRes = mockRes();
    await getUserProfile({ params: { userId: subUserId }, query: {}, headers: {} }, profileRes);
    assert.equal(profileRes.statusCode, 200);
    assert.equal(profileRes.body.history.length, 35);

    // 6. Verify GET /api/user/statistics/:userId for free user
    const statsRes = mockRes();
    await getUserStatistics({ params: { userId: freeUserId }, query: {}, headers: {} }, statsRes);
    assert.equal(statsRes.statusCode, 200);
    assert.equal(statsRes.body.historyDaysLimit, 10);
    assert.equal(statsRes.body.olderRacesLocked, 1);
    assert.equal(statsRes.body.activities.length, 2);

    // Verify canonical + backward-compatible fields and summary coherence
    const [latestAct, prevAct] = statsRes.body.activities;
    assert.equal(latestAct.netDistance, 850);
    assert.equal(latestAct.distanceMeters, 850);
    assert.equal(latestAct.elapsedTime, 210);
    assert.equal(latestAct.durationSeconds, 210);
    assert.equal(latestAct.raceMode, "solo");
    assert.equal(latestAct.avgPace, Math.round((210 * 500) / 850));

    assert.equal(prevAct.netDistance, 2000);
    assert.equal(prevAct.distanceMeters, 2000);
    assert.equal(prevAct.elapsedTime, 420);
    assert.equal(prevAct.durationSeconds, 420);
    assert.equal(prevAct.raceMode, "race");
    assert.equal(prevAct.avgPace, 105);

    assert.equal(statsRes.body.summary.totalDistanceMeters, 2850);
    assert.equal(statsRes.body.summary.totalDurationSeconds, 630);
    assert.equal(statsRes.body.summary.bestPaceSec, 105);
  } finally {
    db.activities.findAll = origActFindAll;
    db.races.findAll = origRaceFindAll;
    userStore.purgeUserActivities(freeUserId, [freeWatchId]);
    userStore.purgeUserActivities(subUserId);
    userStore.purgeUserActivities(otherUserId);
  }
});

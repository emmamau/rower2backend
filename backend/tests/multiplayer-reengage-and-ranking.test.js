const test = require('node:test');
const assert = require('node:assert/strict');

const { RaceManager } = require('../dist/services/race-manager.service');
const { TelemetryController } = require('../dist/controllers/telemetry.controller');
const userStore = require('../dist/services/user-store.service').default;
const db = require('../dist/models').default;

test.after(async () => {
  if (db?.sequelize?.close) {
    await db.sequelize.close().catch(() => {});
  }
});

function createMockRes() {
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
}

test('1. Immediate start (countdownSeconds: 0) sets participants READY/in_progress and joinPrivateRace clears abandoned state on re-engage', async () => {
  const raceManager = RaceManager.getInstance();
  const race = raceManager.createPrivateRace({
    title: 'Multiplayer Immediate Start & Re-engage',
    targetDistance: 1000,
    hostUserId: 'host_multi_1',
    hostUserName: 'HostMulti',
    maxParticipants: 4,
    requireApproval: false,
  });

  const joinHost = raceManager.joinPrivateRace(race.id, 'host_multi_1', 'HostMulti', undefined, {
    viaPin: true,
    ready: true,
    bypassApproval: true,
  });
  assert.ok(!('error' in joinHost));

  const joinGuest = raceManager.joinPrivateRace(race.id, 'guest_multi_2', 'GuestMulti', undefined, {
    viaPin: true,
    ready: true,
    bypassApproval: true,
  });
  assert.ok(!('error' in joinGuest));

  const startRes = raceManager.startOrResetPrivateRace(race.id, {
    hostUserId: 'host_multi_1',
    countdownSeconds: 0,
  });
  assert.ok(!('error' in startRes));
  assert.equal(race.status, 'RUNNING');

  const guestP = race.participants.get('guest_multi_2');
  assert.equal(guestP.ready, true);
  assert.equal(guestP.connectionState, 'READY');
  assert.equal(guestP.status, 'in_progress');

  // Simulate inactivity DNF marking
  guestP.status = 'abandoned';
  userStore.recordActivity({
    id: `${race.id}_guest_multi_2`,
    activityId: race.id,
    userId: 'guest_multi_2',
    userName: 'GuestMulti',
    status: 'abandoned',
    isDnf: true,
    netDistance: 100,
    currentDistance: 100,
    targetDistance: 1000,
    isBot: false,
  });

  // Re-engage via joinPrivateRace while race is RUNNING
  const reengage = raceManager.joinPrivateRace(race.id, 'guest_multi_2', 'GuestMulti', undefined, {
    viaPin: true,
    ready: true,
    bypassApproval: true,
  });
  assert.ok(!('error' in reengage));
  const reactivatedP = race.participants.get('guest_multi_2');
  assert.equal(reactivatedP.status, 'in_progress');
  assert.equal(reactivatedP.hasLeft, false);

  const reactivatedAct = userStore.findActivityById(`${race.id}_guest_multi_2`);
  assert.equal(reactivatedAct.status, 'in_progress');
  assert.equal(reactivatedAct.isDnf, false);
});

test('2. Active rowing telemetry auto-resumes an inactivity-abandoned participant and includes them in final ranking', async () => {
  const raceManager = RaceManager.getInstance();
  const race = raceManager.createPrivateRace({
    title: 'Multiplayer Auto-Resume & Ranking',
    targetDistance: 500,
    hostUserId: 'host_multi_3',
    hostUserName: 'HostThree',
    maxParticipants: 4,
    requireApproval: false,
  });

  raceManager.joinPrivateRace(race.id, 'host_multi_3', 'HostThree', undefined, {
    viaPin: true,
    ready: true,
    bypassApproval: true,
  });
  raceManager.joinPrivateRace(race.id, 'racer_multi_4', 'RacerFour', undefined, {
    viaPin: true,
    ready: true,
    bypassApproval: true,
  });

  raceManager.startOrResetPrivateRace(race.id, {
    hostUserId: 'host_multi_3',
    countdownSeconds: 0,
  });

  // Simulate inactivity DNF on racer_multi_4
  const p4 = race.participants.get('racer_multi_4');
  p4.status = 'abandoned';
  p4.hasLeft = false;
  userStore.recordActivity({
    id: `${race.id}_racer_multi_4`,
    activityId: race.id,
    userId: 'racer_multi_4',
    userName: 'RacerFour',
    status: 'abandoned',
    isDnf: true,
    netDistance: 50,
    currentDistance: 50,
    targetDistance: 500,
    elapsedTime: 15,
    isBot: false,
  });

  // Send active rowing telemetry (should auto-resume instead of 403)
  const req1 = {
    body: {
      raceId: race.id,
      userId: 'racer_multi_4',
      userName: 'RacerFour',
      elapsedTime: 18,
      metrics: {
        distanceM: 70,
        powerWatts: 220,
        strokeRate: 28,
        splitSec: 112,
      },
      source: 'ftms',
      clientId: 'ftms_client_4',
    },
    headers: {},
    originalUrl: '/api/telemetry',
  };
  const res1 = createMockRes();
  await TelemetryController.ingestTelemetry(req1, res1);
  assert.equal(res1.statusCode, 200);
  assert.equal(p4.status, 'in_progress');

  // Finish the race for racer_multi_4 and host_multi_3
  const reqFinish = {
    body: {
      raceId: race.id,
      userId: 'racer_multi_4',
      userName: 'RacerFour',
      status: 'completed',
      elapsedTime: 110,
      metrics: {
        distanceM: 500,
        powerWatts: 230,
        strokeRate: 30,
        splitSec: 110,
      },
      source: 'ftms',
      clientId: 'ftms_client_4',
    },
    headers: {},
    originalUrl: '/api/telemetry',
  };
  const resFinish = createMockRes();
  await TelemetryController.ingestTelemetry(reqFinish, resFinish);
  assert.equal(resFinish.statusCode, 200);

  userStore.recordActivity({
    id: `${race.id}_host_multi_3`,
    activityId: race.id,
    userId: 'host_multi_3',
    userName: 'HostThree',
    status: 'finished',
    netDistance: 500,
    currentDistance: 500,
    targetDistance: 500,
    elapsedTime: 105,
    isBot: false,
  });

  await raceManager.finishPrivateRace(race, 'completed');
  assert.ok(Array.isArray(race.finalRanking));
  const racerEntry = race.finalRanking.find((e) => e.userId === 'racer_multi_4');
  assert.ok(racerEntry, 'Re-engaged racer must appear in finalRanking');
  assert.equal(racerEntry.status, 'finished');
  assert.ok(racerEntry.rank >= 1, 'Re-engaged racer must have a valid rank >= 1');
});

test('3. Garmin PIN-engaged player with pre-start seq advances immediately on first stroke after RUNNING start', async () => {
  const raceManager = RaceManager.getInstance();
  const race = raceManager.createPrivateRace({
    title: 'Garmin PIN Start Movement Test',
    targetDistance: 1000,
    hostUserId: 'host_pin_1',
    hostUserName: 'HostPin',
    maxParticipants: 4,
    requireApproval: false,
  });

  raceManager.joinPrivateRace(race.id, 'host_pin_1', 'HostPin', undefined, {
    viaPin: true,
    ready: true,
    bypassApproval: true,
    deviceId: 'garmin_dev_1',
  });
  raceManager.joinPrivateRace(race.id, 'guest_pin_2', 'GuestPin', undefined, {
    viaPin: true,
    ready: true,
    bypassApproval: true,
  });

  // Simulate pre-start telemetry seq recorded on participant before _model.startWorkout()
  const hostP = race.participants.get('host_pin_1');
  hostP.activeTelemetrySource = 'garmin';
  hostP.activeTelemetryClientId = 'garmin_dev_1';
  hostP.lastTelemetrySeq = 12;

  const startRes = raceManager.startOrResetPrivateRace(race.id, {
    hostUserId: 'host_pin_1',
    countdownSeconds: 0,
  });
  assert.ok(!('error' in startRes));
  assert.equal(race.status, 'RUNNING');
  assert.equal(hostP.lastTelemetrySeq, undefined);

  // First stroke after start with seq = 1 (and even if a second client has seq = 1 while at 0m)
  const reqBoost = {
    body: {
      raceId: race.id,
      userId: 'host_pin_1',
      userName: 'HostPin',
      deviceId: 'garmin_dev_1',
      seq: 1,
      elapsedTime: 2,
      metrics: {
        distanceM: 6,
        powerWatts: 210,
        strokeRate: 28,
        splitSec: 114,
      },
      source: 'garmin',
    },
    headers: {},
    originalUrl: '/boost',
  };
  const resBoost = createMockRes();
  await TelemetryController.ingestTelemetry(reqBoost, resBoost);
  assert.equal(resBoost.statusCode, 200);
  assert.notEqual(resBoost.body.stalePacket, true);
  assert.ok(resBoost.body.normDistM > 0, 'Kayak must advance immediately from starting line');
});

test('4. Web room reopen (viaPin: false) preserves watch pinValidated & ready so organizer stays on starting line and 2 kayaks suffice to start', async () => {
  const raceManager = RaceManager.getInstance();
  const race = raceManager.createPrivateRace({
    title: 'Multiplayer Host Pin Preserved',
    targetDistance: 1000,
    hostUserId: 'host_pin_keep_1',
    hostUserName: 'HostKeep',
    maxParticipants: 6,
    requireApproval: false,
  });

  // 1. Organizer validates PIN on Garmin watch
  const watchJoin = raceManager.joinPrivateRace(race.id, 'host_pin_keep_1', 'HostKeep', undefined, {
    viaPin: true,
    ready: true,
    bypassApproval: true,
    deviceId: 'garmin_host_keep',
  });
  assert.ok(!('error' in watchJoin));
  assert.equal(race.participants.get('host_pin_keep_1').pinValidated, true);
  assert.equal(race.participants.get('host_pin_keep_1').ready, true);

  // 2. Organizer's browser reopens the room (openOnly -> viaPin: false)
  const webReopen = raceManager.joinPrivateRace(race.id, 'host_pin_keep_1', 'HostKeep', undefined, {
    viaPin: false,
    bypassApproval: false,
  });
  assert.ok(!('error' in webReopen));
  const hostAfter = race.participants.get('host_pin_keep_1');
  assert.equal(hostAfter.pinValidated, true, 'Web reopen must never reset pinValidated to false');
  assert.equal(hostAfter.ready, true, 'Web reopen must never reset ready to false');
  assert.equal(hostAfter.connectionState, 'READY');

  // 3. Organizer remains visible in toLiveMetrics at 0m before start
  const live = RaceManager.toLiveMetrics(
    [{ userId: 'host_pin_keep_1', userName: 'HostKeep', netDistance: 0, lastPower: 0, lastStrokeRate: 0, status: 'waiting' }],
    race
  );
  assert.equal(live.length, 1, 'Organizer kayak must stay visible on the starting line at 0m');

  // 4. Engaging just 1 other player (2 kayaks total) is enough to start with countdownSeconds: 15
  const guestJoin = raceManager.joinPrivateRace(race.id, 'guest_pin_keep_2', 'GuestKeep', undefined, {
    viaPin: true,
    ready: true,
    bypassApproval: true,
  });
  assert.ok(!('error' in guestJoin));
  const startRes = raceManager.startOrResetPrivateRace(race.id, {
    hostUserId: 'host_pin_keep_1',
    countdownSeconds: 15,
  });
  assert.ok(!('error' in startRes), `Expected 2 kayaks to suffice for start, got: ${startRes.error || ''}`);
  assert.equal(race.status, 'COUNTDOWN');
});

test('5. Watch session elapsedTime reset after RUNNING start never freezes distance integration and avoids initial jump', async () => {
  const raceManager = RaceManager.getInstance();
  const race = raceManager.createPrivateRace({
    title: 'Multiplayer Elapsed Reset Safety',
    targetDistance: 1000,
    hostUserId: 'host_el_1',
    hostUserName: 'HostEl',
    maxParticipants: 4,
    requireApproval: false,
  });

  raceManager.joinPrivateRace(race.id, 'host_el_1', 'HostEl', undefined, {
    viaPin: true,
    ready: true,
    bypassApproval: true,
    deviceId: 'garmin_el_1',
  });
  raceManager.joinPrivateRace(race.id, 'guest_el_2', 'GuestEl', undefined, {
    viaPin: true,
    ready: true,
    bypassApproval: true,
  });

  raceManager.startOrResetPrivateRace(race.id, {
    hostUserId: 'host_el_1',
    countdownSeconds: 0,
  });
  // Simulate start 1 second ago so sinceStartSec is ~1s
  race.startAtServerMs = Date.now() - 1000;
  race.startedAt = new Date(race.startAtServerMs);

  // First RUNNING packet carries a large watch session timer (305s) -> should NOT teleport 41m
  const req0 = {
    body: {
      raceId: race.id,
      userId: 'host_el_1',
      userName: 'HostEl',
      deviceId: 'garmin_el_1',
      seq: 1,
      elapsedTime: 305,
      metrics: { distanceM: 4, powerWatts: 200, strokeRate: 24, splitSec: 115 },
      source: 'garmin',
    },
    headers: {},
    originalUrl: '/boost',
  };
  const res0 = createMockRes();
  await TelemetryController.ingestTelemetry(req0, res0);
  assert.equal(res0.statusCode, 200);
  assert.ok(res0.body.normDistM > 0 && res0.body.normDistM <= 15, `Expected realistic initial distance, got ${res0.body.normDistM}`);
  const d0 = res0.body.normDistM;

  // Simulate 1s between packets so wallDelta is deterministic (~1s)
  const hostElP = race.participants.get('host_el_1');
  if (hostElP && hostElP.lastTelemetryAtMs) {
    hostElP.lastTelemetryAtMs -= 1000;
  }

  // Next packet: watch session timer resets to 1s (< 305s) -> must NOT freeze!
  const req1 = {
    body: {
      raceId: race.id,
      userId: 'host_el_1',
      userName: 'HostEl',
      deviceId: 'garmin_el_1',
      seq: 2,
      elapsedTime: 1,
      metrics: { distanceM: 8, powerWatts: 200, strokeRate: 24, splitSec: 115 },
      source: 'garmin',
    },
    headers: {},
    originalUrl: '/boost',
  };
  const res1 = createMockRes();
  await TelemetryController.ingestTelemetry(req1, res1);
  assert.equal(res1.statusCode, 200);
  assert.ok(res1.body.normDistM > d0, `Expected distance to advance after elapsedTime reset (${res1.body.normDistM} > ${d0})`);
  const d1 = res1.body.normDistM;

  // Subsequent packet with elapsedTime: 2 -> continues advancing
  const req2 = {
    body: {
      raceId: race.id,
      userId: 'host_el_1',
      userName: 'HostEl',
      deviceId: 'garmin_el_1',
      seq: 3,
      elapsedTime: 2,
      metrics: { distanceM: 12, powerWatts: 200, strokeRate: 24, splitSec: 115 },
      source: 'garmin',
    },
    headers: {},
    originalUrl: '/boost',
  };
  const res2 = createMockRes();
  await TelemetryController.ingestTelemetry(req2, res2);
  assert.equal(res2.statusCode, 200);
  assert.ok(res2.body.normDistM > d1, `Expected distance to continue advancing (${res2.body.normDistM} > ${d1})`);
});

test('6. Admin host (adminAsSpectator: true) who enters PIN on Garmin watch switches to active racer, stays on lane on BLE ready, starts with 2 kayaks, and advances on telemetry', async () => {
  const raceManager = RaceManager.getInstance();
  const race = raceManager.createPrivateRace({
    title: 'Admin Multiplayer PIN Engagement',
    targetDistance: 1000,
    hostUserId: 'ManuAdmin',
    hostUserName: 'Manu',
    maxParticipants: 6,
    requireApproval: false,
    adminAsSpectator: true,
  });

  // Initially admin is spectator (not in participants)
  assert.equal(race.adminAsSpectator, true);
  assert.equal(race.participants.has('ManuAdmin'), false);

  // Another player joins first and takes Lane 1
  const guestJoin = raceManager.joinPrivateRace(race.id, 'lea_01', 'Lea', undefined, {
    viaPin: true,
    ready: true,
    bypassApproval: true,
  });
  assert.ok(!('error' in guestJoin));
  assert.equal(guestJoin.lane, 1);

  // Admin host enters room PIN on Garmin watch -> must switch to active racer on Lane 2!
  const adminWatchJoin = raceManager.joinPrivateRace(race.id, 'ManuAdmin', 'Manu', undefined, {
    viaPin: true,
    isDeviceAuthenticated: true,
    ready: false,
    bypassApproval: true,
    deviceId: 'garmin_manu_1',
  });
  assert.ok(!('error' in adminWatchJoin));
  assert.equal(adminWatchJoin.lane, 2);
  assert.equal(race.adminAsSpectator, false);
  assert.equal(race.participants.has('ManuAdmin'), true);
  assert.equal(race.participants.get('ManuAdmin').pinValidated, true);

  // Watch pairs to BLE rower and notifies READY -> ManuAdmin stays in participants & live leaderboard!
  const readyRes = raceManager.setParticipantReadyStatus(race.id, 'ManuAdmin', true);
  assert.ok(!('error' in readyRes));
  assert.equal(readyRes.participant.userId, 'ManuAdmin');
  assert.equal(readyRes.participant.ready, true);

  const mergedRows = await raceManager.getMergedRaceActivities(race.id);
  const liveMetrics = RaceManager.toLiveMetrics(mergedRows, race);
  assert.ok(liveMetrics.some((m) => m.userId === 'ManuAdmin'), 'Admin host must remain visible in live leaderboard after BLE ready');

  // 2 kayaks total (ManuAdmin + lea_01) suffice to start with countdownSeconds: 15
  const startCd = raceManager.startOrResetPrivateRace(race.id, {
    hostUserId: 'ManuAdmin',
    countdownSeconds: 15,
  });
  assert.ok(!('error' in startCd), `Expected 2 kayaks to suffice, got: ${startCd.error || ''}`);

  // Start immediately and send telemetry from admin's Garmin watch -> must NOT return 403 and must advance!
  raceManager.startOrResetPrivateRace(race.id, { hostUserId: 'ManuAdmin', countdownSeconds: 0 });
  const reqBoost = {
    body: {
      raceId: race.id,
      userId: 'ManuAdmin',
      userName: 'Manu',
      deviceId: 'garmin_manu_1',
      seq: 1,
      elapsedTime: 2,
      metrics: { distanceM: 8, powerWatts: 220, strokeRate: 28, splitSec: 112 },
      source: 'garmin',
    },
    headers: {},
    originalUrl: '/boost',
  };
  const resBoost = createMockRes();
  await TelemetryController.ingestTelemetry(reqBoost, resBoost);
  assert.equal(resBoost.statusCode, 200);
  assert.ok(resBoost.body.normDistM > 0, `Admin kayak must advance from starting line, got ${resBoost.body.normDistM}`);
});

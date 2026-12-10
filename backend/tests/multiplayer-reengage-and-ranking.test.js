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

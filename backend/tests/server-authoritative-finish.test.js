const test = require('node:test');
const assert = require('node:assert/strict');

const { RaceManager } = require('../dist/services/race-manager.service');
const { TelemetryController } = require('../dist/controllers/telemetry.controller');
const { SocketGateway } = require('../dist/websocket/socket.gateway');
const socketGateway = SocketGateway.getInstance();
const userStore = require('../dist/services/user-store.service').default;
const db = require('../dist/models').default;

test.after(async () => {
  if (db?.sequelize?.close) {
    await db.sequelize.close().catch(() => {});
  }
});

function createMockRes() {
  return {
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
}

test('Server ignores premature client finish flag when distance < targetDistance and emits player_finished exactly once at targetDistance', async () => {
  const raceManager = RaceManager.getInstance();
  const race = raceManager.createPrivateRace({
    title: 'Strict Finish Authority Test',
    targetDistance: 500,
    hostUserId: 'host_strict_finish',
    maxDurationMinutes: 15,
  });

  const raceId = race.id;
  const userId = 'garmin_strict_user_1';
  race.status = 'RUNNING';
  race.startedAt = new Date(Date.now() - 60 * 1000);
  race.participants.set(userId, {
    userId,
    userName: 'Garmin Strict',
    status: 'in_progress',
    exactDistance: 0,
    lane: 1,
    isBot: false,
    hasLeft: false,
    activeTelemetrySource: 'garmin',
    lastGarminAtMs: Date.now(),
  });

  const emittedFinished = [];
  const originalBroadcast = socketGateway.broadcastPlayerFinished.bind(socketGateway);
  socketGateway.broadcastPlayerFinished = (rId, payload) => {
    emittedFinished.push({ raceId: rId, payload });
  };

  try {
    // 1. Seed initial in-progress telemetry at 450m
    userStore.recordActivity({
      id: `${raceId}_${userId}`,
      activityId: raceId,
      userId,
      userName: 'Garmin Strict',
      status: 'in_progress',
      netDistance: 450,
      exactDistance: 450,
      currentDistance: 450,
      targetDistance: 500,
      elapsedTime: 100,
      lastPower: 200,
      lastPace: 120,
      lastStrokeRate: 28,
      lastStrokeCount: 40,
      isBot: false,
      update: async () => {},
    });

    // 2. Client sends premature finish ("completed" + finished: true) while server distance is still ~455m (< 500m)
    const req1 = {
      originalUrl: '/boost',
      path: '/boost',
      headers: {},
      body: {
        raceId,
        activityId: raceId,
        userId,
        userName: 'Garmin Strict',
        status: 'completed',
        finished: true,
        targetDistance: 500,
        currentDistance: 500,
        elapsedTime: 101,
        instantPower: 200,
        instantPace: 120,
        strokeRate: 28,
        strokeCount: 41,
        deviceName: 'Garmin Fenix 7',
      },
    };
    const res1 = createMockRes();
    await TelemetryController.ingestTelemetry(req1, res1);

    assert.equal(res1.statusCode, 200);
    assert.equal(res1.body.isFinished, false, 'Server must NOT finish when official distance < targetDistance');
    assert.ok(res1.body.normDistM < 500, `Expected normDistM < 500, got ${res1.body.normDistM}`);
    assert.equal(emittedFinished.length, 0, 'player_finished must NOT be emitted prematurely');

    // 3. Athlete continues rowing until server official distance crosses 500m
    // (send incremental ticks respecting Concept2 speed integration)
    const req2a = {
      originalUrl: '/boost',
      path: '/boost',
      headers: {},
      body: {
        raceId,
        activityId: raceId,
        userId,
        userName: 'Garmin Strict',
        status: 'in_progress',
        targetDistance: 500,
        currentDistance: 495,
        elapsedTime: 110,
        instantPower: 220,
        instantPace: 117,
        strokeRate: 30,
        strokeCount: 46,
        deviceName: 'Garmin Fenix 7',
      },
    };
    await TelemetryController.ingestTelemetry(req2a, createMockRes());

    const req2 = {
      originalUrl: '/boost',
      path: '/boost',
      headers: {},
      body: {
        raceId,
        activityId: raceId,
        userId,
        userName: 'Garmin Strict',
        status: 'in_progress',
        targetDistance: 500,
        currentDistance: 510,
        elapsedTime: 115,
        instantPower: 220,
        instantPace: 117,
        strokeRate: 30,
        strokeCount: 48,
        deviceName: 'Garmin Fenix 7',
      },
    };
    const res2 = createMockRes();
    await TelemetryController.ingestTelemetry(req2, res2);

    assert.equal(res2.statusCode, 200);
    assert.equal(res2.body.isFinished, true, 'Server MUST finish once official distance >= targetDistance');
    assert.equal(res2.body.normDistM, 500);
    assert.equal(emittedFinished.length, 1, 'player_finished must be emitted once');
    assert.equal(emittedFinished[0].raceId, raceId);
    assert.equal(emittedFinished[0].payload.userId, userId);
    assert.equal(emittedFinished[0].payload.elapsedTime, 115);

    // 4. Subsequent packet after official finish must NOT emit player_finished a second time
    const req3 = {
      originalUrl: '/boost',
      path: '/boost',
      headers: {},
      body: {
        raceId,
        activityId: raceId,
        userId,
        userName: 'Garmin Strict',
        status: 'completed',
        targetDistance: 500,
        currentDistance: 510,
        elapsedTime: 116,
        instantPower: 180,
        instantPace: 125,
        strokeRate: 26,
        strokeCount: 49,
        deviceName: 'Garmin Fenix 7',
      },
    };
    const res3 = createMockRes();
    await TelemetryController.ingestTelemetry(req3, res3);

    assert.equal(res3.statusCode, 200);
    assert.equal(res3.body.isFinished, true);
    assert.equal(emittedFinished.length, 1, 'player_finished must NOT be emitted more than once');
  } finally {
    socketGateway.broadcastPlayerFinished = originalBroadcast;
  }
});

test('leaveRoom does NOT auto-finish a Garmin player at 98% of targetDistance', async () => {
  const raceManager = RaceManager.getInstance();
  const race = raceManager.createPrivateRace({
    title: 'No Near Finish Auto Leave',
    targetDistance: 500,
    hostUserId: 'host_leave_98',
    maxDurationMinutes: 15,
  });

  const raceId = race.id;
  const userId = 'garmin_leave_98_user';
  race.status = 'RUNNING';
  race.startedAt = new Date(Date.now() - 60 * 1000);
  race.participants.set(userId, {
    userId,
    userName: 'Garmin 98',
    status: 'in_progress',
    exactDistance: 492,
    lane: 1,
    isBot: false,
    hasLeft: false,
    activeTelemetrySource: 'garmin',
    lastGarminAtMs: Date.now(),
  });

  userStore.recordActivity({
    id: `${raceId}_${userId}`,
    activityId: raceId,
    userId,
    userName: 'Garmin 98',
    status: 'in_progress',
    netDistance: 492,
    exactDistance: 492,
    targetDistance: 500,
    elapsedTime: 110,
    isBot: false,
    update: async () => {},
  });

  const emittedFinished = [];
  const originalBroadcast = socketGateway.broadcastPlayerFinished.bind(socketGateway);
  socketGateway.broadcastPlayerFinished = (rId, payload) => {
    emittedFinished.push({ raceId: rId, payload });
  };

  try {
    raceManager.leavePrivateRace(raceId, userId);
    const participant = race.participants.get(userId);
    assert.notEqual(participant?.status, 'finished', 'Garmin player leaving at 98% must NOT be marked finished');
    assert.equal(emittedFinished.length, 0, 'player_finished must NOT be emitted when leaving at 98%');
  } finally {
    socketGateway.broadcastPlayerFinished = originalBroadcast;
  }
});

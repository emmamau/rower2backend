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

test('End-of-race chrono matches live salon wall-clock (startAtServerMs) despite delayed start, network gaps, duplicate packets, and freezes permanently after finish', async () => {
  const raceManager = RaceManager.getInstance();
  const race = raceManager.createPrivateRace({
    title: 'Chrono Coherence Test',
    targetDistance: 500,
    hostUserId: 'chrono_host_1',
    gameMode: 'multi',
    maxDurationMinutes: 15,
  });

  const raceId = race.id;
  const userId = 'chrono_racer_1';
  // Simulate race officially started 180 seconds ago on server wall-clock
  const officialStartMs = Date.now() - 180 * 1000;
  race.status = 'RUNNING';
  race.startedAt = new Date(officialStartMs);
  race.startAtServerMs = officialStartMs;
  race.participants.set(userId, {
    userId,
    userName: 'ChronoRacer',
    status: 'in_progress',
    exactDistance: 492,
    lane: 1,
    isBot: false,
    hasLeft: false,
    ready: true,
    pinValidated: true,
  });

  userStore.recordActivity({
    id: `${raceId}_${userId}`,
    activityId: raceId,
    userId,
    userName: 'ChronoRacer',
    status: 'in_progress',
    netDistance: 492,
    exactDistance: 492,
    currentDistance: 492,
    targetDistance: 500,
    // Deliberately drifted cumulative client elapsed (e.g. due to 25s pause/network gap)
    elapsedTime: 142,
    exactElapsedSec: 142,
    lastTelemetryAtMs: Date.now() - 25000,
    lastPower: 200,
    lastPace: 120,
    lastStrokeRate: 28,
    isBot: false,
    update: async () => {},
  });

  const emittedFinished = [];
  const origBroadcastFinished = socketGateway.broadcastPlayerFinished.bind(socketGateway);
  socketGateway.broadcastPlayerFinished = (rId, payload) => {
    emittedFinished.push({ raceId: rId, payload });
  };

  try {
    // 1. Packet before crossing finish (same-second duplicate shouldn't drift) -> elapsedTime must match ~180s wall-clock, NOT 142s or 152s
    const reqMid = {
      originalUrl: '/boost',
      path: '/boost',
      headers: {},
      body: {
        raceId,
        activityId: raceId,
        userId,
        userName: 'ChronoRacer',
        status: 'in_progress',
        targetDistance: 500,
        currentDistance: 496,
        elapsedTime: 143,
        instantPower: 200,
        instantPace: 120,
        strokeRate: 28,
        strokeCount: 60,
      },
    };
    const resMid = createMockRes();
    await TelemetryController.ingestTelemetry(reqMid, resMid);

    assert.equal(resMid.statusCode, 200);
    assert.equal(resMid.body.isFinished, false);
    assert.ok(
      resMid.body.elapsedTime >= 180 && resMid.body.elapsedTime <= 182,
      `Expected live persisted elapsedTime ~180s matching salon wall-clock, got ${resMid.body.elapsedTime}`
    );

    // 2. Crossing finish line -> emitted player_finished & stored elapsedTime must match live salon wall-clock (~180s)
    const reqFinish = {
      originalUrl: '/boost',
      path: '/boost',
      headers: {},
      body: {
        raceId,
        activityId: raceId,
        userId,
        userName: 'ChronoRacer',
        status: 'in_progress',
        targetDistance: 500,
        currentDistance: 505,
        elapsedTime: 145,
        instantPower: 220,
        instantPace: 117,
        strokeRate: 30,
        strokeCount: 62,
      },
    };
    const resFinish = createMockRes();
    await TelemetryController.ingestTelemetry(reqFinish, resFinish);

    assert.equal(resFinish.statusCode, 200);
    assert.equal(resFinish.body.isFinished, true);
    assert.equal(emittedFinished.length, 1);
    const officialFinishSec = emittedFinished[0].payload.elapsedTime;
    assert.ok(
      officialFinishSec >= 180 && officialFinishSec <= 182,
      `Expected finish elapsedTime ~180s matching salon chrono, got ${officialFinishSec}`
    );
    assert.equal(resFinish.body.elapsedTime, officialFinishSec);

    // 3. Simulate late final sync packet arriving 12 seconds later (e.g. watch FIT save):
    //    finish chrono MUST stay permanently frozen at officialFinishSec!
    race.startAtServerMs = officialStartMs - 12000; // simulate 12s elapsed since finish
    const reqLateSync = {
      originalUrl: '/boost',
      path: '/boost',
      headers: {},
      body: {
        raceId,
        activityId: raceId,
        userId,
        userName: 'ChronoRacer',
        status: 'completed',
        finished: true,
        targetDistance: 500,
        currentDistance: 500,
        elapsedTime: 195,
        instantPower: 0,
        instantPace: 0,
        strokeRate: 0,
        strokeCount: 62,
      },
    };
    const resLate = createMockRes();
    await TelemetryController.ingestTelemetry(reqLateSync, resLate);

    assert.equal(resLate.statusCode, 200);
    assert.equal(resLate.body.isFinished, true);
    assert.equal(
      resLate.body.elapsedTime,
      officialFinishSec,
      'Late post-finish sync packet must NOT overwrite frozen official finish chrono'
    );
    const storedAct = userStore.findActivityById(`${raceId}_${userId}`);
    assert.equal(
      storedAct?.elapsedTime,
      officialFinishSec,
      'Stored activity elapsedTime must remain frozen at official finish chrono'
    );
  } finally {
    socketGateway.broadcastPlayerFinished = origBroadcastFinished;
  }
});

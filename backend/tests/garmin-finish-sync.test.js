const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const express = require('express');
const cors = require('cors');

const initRoutes = require('../dist/routes/index').default;
const socketGateway = require('../dist/websocket/socket.gateway').default;
const raceManager = require('../dist/services/race-manager.service').default;
const userStore = require('../dist/services/user-store.service').default;

function createTestServer() {
  return new Promise((resolve) => {
    const app = express();
    const server = http.createServer(app);
    socketGateway.init(server);

    app.use(cors());
    app.use(express.json());
    app.use(express.urlencoded({ extended: true }));
    initRoutes(app);

    server.listen(0, '127.0.0.1', () => {
      const addr = server.address();
      const port = typeof addr === 'object' && addr ? addr.port : 0;
      const baseUrl = `http://127.0.0.1:${port}`;
      resolve({
        baseUrl,
        close: () => new Promise((res) => server.close(res)),
      });
    });
  });
}

test('Garmin Solo 500m Finish: /boost finished=true at 497m snaps to 500m, locks finished, and leavePrivateRace never marks DNF', async () => {
  process.env.NODE_ENV = 'test';
  const { baseUrl, close } = await createTestServer();

  try {
    const userId = `garmin_solo_${Date.now()}`;
    const deviceId = `fenix7_solo_${Date.now()}`;

    // Pair watch via PIN to obtain a valid deviceToken
    const resCode = await fetch(`${baseUrl}/api/garmin/pairing-code`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ userId }),
    });
    assert.equal(resCode.status, 200);
    const { pairingCode } = await resCode.json();

    const resPair = await fetch(`${baseUrl}/api/garmin/pair`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ pairingCode, deviceId }),
    });
    assert.equal(resPair.status, 200);
    const { deviceToken } = await resPair.json();

    const created = raceManager.createPrivateRace({
      title: 'Solo 500m Garmin',
      hostUserId: userId,
      hostUserName: 'GarminTester',
      targetDistance: 500,
    });
    const race = created.race || created;
    const raceId = race.id;
    race.status = 'RUNNING';
    race.startedAt = new Date(Date.now() - 110000);
    race.startAtServerMs = race.startedAt.getTime();
    if (race.participants) {
      race.participants.set(userId, {
        userId,
        userName: 'GarminTester',
        lane: 1,
        ready: true,
        isPaired: true,
        deviceToken,
        activeTelemetrySource: 'garmin',
        joinedAt: new Date(Date.now() - 120000),
      });
    }

    // Seed in-memory activity at 497m / 500m (just before finish)
    userStore.recordActivity({
      id: `${raceId}_${userId}`,
      activityId: raceId,
      userId,
      userName: 'GarminTester',
      targetDistance: 500,
      currentDistance: 497,
      netDistance: 497,
      exactDistance: 497,
      exactElapsedSec: 110,
      lastClientElapsedSec: 110,
      lastTelemetryAtMs: Date.now() - 1000,
      lastRowedAtMs: Date.now() - 1000,
      elapsedTime: 110,
      lastPower: 210,
      lastPace: 118,
      lastStrokeRate: 28,
      status: 'in_progress',
    });

    // 1. Watch sends final packet with finished=true
    const resFinal = await fetch(`${baseUrl}/boost`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'x-garmin-signature': 'CIQ_OFFICIAL_ROWER_V1',
        Authorization: `Bearer ${deviceToken}`,
      },
      body: JSON.stringify({
        raceId,
        userId,
        userName: 'GarminTester',
        raceMode: 'race',
        status: 'completed',
        finished: true,
        targetDistance: 500,
        seq: 55,
        elapsedTime: 112,
        currentDistance: 500,
        instantPower: 210,
        instantPace: 118,
        strokeRate: 28,
        deviceToken,
        deviceId,
        metrics: {
          distanceM: 500,
          splitSec: 118,
          powerWatts: 210,
          strokeRate: 28,
        },
      }),
    });
    assert.equal(resFinal.status, 200);
    const dataFinal = await resFinal.json();
    assert.equal(dataFinal.normDistM, 500);
    assert.equal(dataFinal.isFinished, true);

    const p = race.participants.get(userId);
    assert.equal(p.status, 'finished');

    // 2. Even if leavePrivateRace is called afterwards, participant stays finished and is NOT marked abandoned
    const leaveRes = raceManager.leavePrivateRace(raceId, userId);
    assert.equal(leaveRes.success, true);
    const actAfterLeave = userStore.findActivityById(`${raceId}_${userId}`);
    assert.equal(actAfterLeave.status, 'finished');
    assert.notEqual(actAfterLeave.isDnf, true);
  } finally {
    await close();
  }
});

test('Garmin >= 98% Near-Finish Grace: leavePrivateRace promotes 497m/500m Garmin player to finished instead of DNF', async () => {
  process.env.NODE_ENV = 'test';
  const userId = `garmin_grace_${Date.now()}`;
  const created = raceManager.createPrivateRace({
    title: 'Solo 500m Grace',
    hostUserId: userId,
    hostName: 'GraceTester',
    targetDistance: 500,
  });
  const race = created.race || created;
  const raceId = race.id;
  race.status = 'RUNNING';
  race.startedAt = new Date(Date.now() - 120000);
  const nowMs = Date.now();
  race.participants.set(userId, {
    userId,
    userName: 'GraceTester',
    lane: 1,
    ready: true,
    isPaired: true,
    activeTelemetrySource: 'garmin',
    lastGarminAtMs: nowMs - 1000,
    lastRowedAtMs: nowMs - 1000,
    exactDistance: 497,
    joinedAt: new Date(nowMs - 125000),
  });
  userStore.recordActivity({
    id: `${raceId}_${userId}`,
    activityId: raceId,
    userId,
    userName: 'GraceTester',
    targetDistance: 500,
    netDistance: 497,
    exactDistance: 497,
    lastRowedAtMs: nowMs - 1000,
    lastTelemetryAtMs: nowMs - 1000,
    status: 'in_progress',
  });

  // Calling leavePrivateRace without forceAbandon promotes >= 98% Garmin player to finished
  const leaveRes = raceManager.leavePrivateRace(raceId, userId);
  assert.equal(leaveRes.success, true);
  assert.equal(race.participants.get(userId).status, 'finished');
  const act = userStore.findActivityById(`${raceId}_${userId}`);
  assert.equal(act.status, 'finished');
  assert.equal(act.netDistance, 500);
  assert.equal(act.isDnf, false);
});

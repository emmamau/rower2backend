const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const express = require('express');

const initTelemetryRoutes = require('../dist/routes/telemetry.routes').default;
const initRaceRoutes = require('../dist/routes/race.routes').default;
const initRoomRoutes = require('../dist/routes/room.routes').default;

function createTestServer() {
  const app = express();
  app.use(express.json());
  initTelemetryRoutes(app);
  initRaceRoutes(app);
  initRoomRoutes(app);
  const server = http.createServer(app);
  return new Promise((resolve) => {
    server.listen(0, '127.0.0.1', () => {
      resolve({
        baseUrl: `http://127.0.0.1:${server.address().port}`,
        close: () => new Promise((r) => server.close(r)),
      });
    });
  });
}

test('1. Solo race defaults to "first_stroke" start mode and waits in LOBBY without countdown', async () => {
  const { baseUrl, close } = await createTestServer();
  try {
    const hostId = `solo_user_${Date.now()}`;
    const createRes = await fetch(`${baseUrl}/api/v1/races/private`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        isSolo: true,
        targetDistance: 2000,
        hostUserId: hostId,
        hostUserName: 'SoloRower',
      }),
    });
    assert.equal(createRes.status, 201);
    const created = await createRes.json();

    assert.equal(created.race.isSolo, true);
    assert.equal(created.race.botStartMode, 'first_stroke', 'Solo race should default to first_stroke start mode');
    assert.equal(created.race.internalStatus, 'LOBBY', 'Solo race must wait in LOBBY for the first stroke');
  } finally {
    await close();
  }
});

test('2. Solo race in "first_stroke" mode immediately starts (RUNNING) upon receiving first telemetry stroke', async () => {
  const { baseUrl, close } = await createTestServer();
  try {
    const hostId = `solo_telem_${Date.now()}`;
    const createRes = await fetch(`${baseUrl}/api/v1/races/private`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        isSolo: true,
        targetDistance: 1000,
        hostUserId: hostId,
        hostUserName: 'SoloStrokeRower',
        botStartMode: 'first_stroke',
      }),
    });
    assert.equal(createRes.status, 201);
    const created = await createRes.json();
    const raceId = created.race.id;

    // Send first stroke telemetry
    const telemRes = await fetch(`${baseUrl}/api/v1/telemetry`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        userId: hostId,
        raceId,
        userName: 'SoloStrokeRower',
        netDistance: 12,
        power: 210,
        strokeRate: 28,
        pace: 118,
      }),
    });
    assert.equal(telemRes.status, 200);

    // Verify race transitioned to RUNNING
    const checkRes = await fetch(`${baseUrl}/api/v1/races/private/${raceId}`);
    assert.equal(checkRes.status, 200);
    const checkData = await checkRes.json();
    assert.equal(checkData.race.internalStatus, 'RUNNING', 'Race internalStatus must transition to RUNNING on first stroke');
    assert.ok(checkData.race.startTime, 'startTime timestamp must be set');
  } finally {
    await close();
  }
});

test('3. Solo race can switch between "first_stroke" and "countdown" mode via /start', async () => {
  const { baseUrl, close } = await createTestServer();
  try {
    const hostId = `solo_switch_${Date.now()}`;
    const createRes = await fetch(`${baseUrl}/api/v1/races/private`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        isSolo: true,
        targetDistance: 2000,
        hostUserId: hostId,
        hostUserName: 'SwitchRower',
        botStartMode: 'countdown',
      }),
    });
    assert.equal(createRes.status, 201);
    const created = await createRes.json();
    const raceId = created.race.id;

    // Switch to first_stroke
    const startRes1 = await fetch(`${baseUrl}/api/v1/races/private/${raceId}/start`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        hostUserId: hostId,
        botStartMode: 'first_stroke',
      }),
    });
    assert.equal(startRes1.status, 200);
    const data1 = await startRes1.json();
    assert.equal(data1.race.botStartMode, 'first_stroke');
    assert.equal(data1.race.internalStatus, 'LOBBY');

    // Launch countdown of 10s
    const startRes2 = await fetch(`${baseUrl}/api/v1/races/private/${raceId}/start`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        hostUserId: hostId,
        countdownSeconds: 10,
        botStartMode: 'countdown',
      }),
    });
    assert.equal(startRes2.status, 200);
    const data2 = await startRes2.json();
    assert.equal(data2.race.internalStatus, 'COUNTDOWN');
  } finally {
    await close();
  }
});

test('4. Bot duel defaults to "first_stroke", stays in LOBBY after PIN join & idle telemetry, and starts countdown on Démarrer button', async () => {
  const { baseUrl, close } = await createTestServer();
  try {
    const hostId = `duel_bot_user_${Date.now()}`;
    const createRes = await fetch(`${baseUrl}/api/v1/races/private`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        isBotDuel: true,
        targetDistance: 2000,
        hostUserId: hostId,
        hostUserName: 'DuelTester',
      }),
    });
    assert.equal(createRes.status, 201);
    const created = await createRes.json();
    assert.equal(created.race.isBotDuel, true);
    assert.equal(created.race.botStartMode, 'first_stroke');
    assert.equal(created.race.internalStatus, 'LOBBY');

    const pinCode = created.race.pinCode;
    const raceId = created.race.id;

    // 1. Join via PIN without rowing
    const joinRes = await fetch(`${baseUrl}/api/rooms/join`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        code: pinCode,
        pin: pinCode,
        userId: hostId,
        userName: 'DuelTester',
        ready: false,
      }),
    });
    const joinData = await joinRes.json();
    assert.equal(joinRes.status, 200, `joinRoom failed: ${JSON.stringify(joinData)}`);
    assert.equal(joinData.botStartMode, 'first_stroke');
    assert.equal(joinData.internalStatus, 'LOBBY');

    // 2. Send idle telemetry with status=in_progress and 0 metrics -> must NOT start race
    const idleTelemRes = await fetch(`${baseUrl}/api/v1/telemetry`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        userId: hostId,
        raceId,
        userName: 'DuelTester',
        status: 'in_progress',
        netDistance: 0,
        power: 0,
        strokeRate: 0,
        strokeCount: 0,
      }),
    });
    const idleTelemBody = await idleTelemRes.text();
    assert.equal(idleTelemRes.status, 200, `idleTelem failed: ${idleTelemBody}`);

    const checkLobbyRes = await fetch(`${baseUrl}/api/v1/races/private/${raceId}`);
    const checkLobby = await checkLobbyRes.json();
    assert.equal(checkLobby.race.internalStatus, 'LOBBY', 'Race must remain in LOBBY when no stroke was rowed');

    // 3. Click "Démarrer" button -> must trigger 15s COUNTDOWN and switch botStartMode to countdown
    const startBtnRes = await fetch(`${baseUrl}/api/rooms/${raceId}/start`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        hostUserId: hostId,
        countdownSeconds: 15,
      }),
    });
    assert.equal(startBtnRes.status, 200);
    const startBtnData = await startBtnRes.json();
    assert.equal(startBtnData.race.internalStatus, 'COUNTDOWN');
    assert.equal(startBtnData.race.botStartMode, 'countdown');

    // 4. Telemetry during COUNTDOWN must NOT bypass countdown
    await fetch(`${baseUrl}/api/v1/telemetry`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        userId: hostId,
        raceId,
        userName: 'DuelTester',
        netDistance: 5,
        power: 150,
        strokeRate: 24,
      }),
    });
    const checkCountdownRes = await fetch(`${baseUrl}/api/v1/races/private/${raceId}`);
    const checkCountdown = await checkCountdownRes.json();
    assert.equal(checkCountdown.race.internalStatus, 'COUNTDOWN', 'Race must stay in COUNTDOWN until countdown finishes');
  } finally {
    await close();
  }
});

test('5. Regression: ready: true via /status (e.g. garmin_wrist) MUST NOT start a first_stroke race before an actual stroke', async () => {
  const { baseUrl, close } = await createTestServer();
  try {
    const hostId = `wrist_reg_${Date.now()}`;
    const createRes = await fetch(`${baseUrl}/api/v1/races/private`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        isBotDuel: true,
        targetDistance: 2000,
        hostUserId: hostId,
        hostUserName: 'WristRower',
      }),
    });
    assert.equal(createRes.status, 201);
    const created = await createRes.json();
    const raceId = created.race.id;
    const pinCode = created.race.pinCode;

    // 1. Validate PIN -> kayak assigned to lane 1, race stays in LOBBY
    const joinRes = await fetch(`${baseUrl}/api/rooms/join`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        code: pinCode,
        pin: pinCode,
        userId: hostId,
        userName: 'WristRower',
        viaPin: true,
        ready: false,
      }),
    });
    assert.equal(joinRes.status, 200);
    const joinData = await joinRes.json();
    assert.equal(joinData.lane, 1, 'Player kayak must be displayed on lane 1 upon PIN validation');
    assert.equal(joinData.internalStatus, 'LOBBY');
    assert.equal(joinData.botStartMode, 'first_stroke');

    // 2. Send ready: true from garmin_wrist without rowing -> race MUST stay in LOBBY
    const statusRes = await fetch(`${baseUrl}/api/rooms/${raceId}/status`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        userId: hostId,
        ready: true,
        source: 'garmin_wrist',
        ftmsEstimated: true,
      }),
    });
    assert.equal(statusRes.status, 200);

    const checkAfterReadyRes = await fetch(`${baseUrl}/api/v1/races/private/${raceId}`);
    const checkAfterReady = await checkAfterReadyRes.json();
    assert.equal(checkAfterReady.race.internalStatus, 'LOBBY', 'ready: true must NOT start a first_stroke race');

    // 3. Send actual stroke telemetry -> NOW race MUST transition to RUNNING
    const telemRes = await fetch(`${baseUrl}/api/v1/telemetry`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        userId: hostId,
        raceId,
        userName: 'WristRower',
        netDistance: 8,
        power: 180,
        strokeRate: 26,
      }),
    });
    assert.equal(telemRes.status, 200);

    const checkAfterStrokeRes = await fetch(`${baseUrl}/api/v1/races/private/${raceId}`);
    const checkAfterStroke = await checkAfterStrokeRes.json();
    assert.equal(checkAfterStroke.race.internalStatus, 'RUNNING', 'First real stroke must transition race to RUNNING');
  } finally {
    await close();
  }
});

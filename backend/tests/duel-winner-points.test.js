const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const express = require('express');

const initTelemetryRoutes = require('../dist/routes/telemetry.routes').default;
const initRaceRoutes = require('../dist/routes/race.routes').default;
const initRoomRoutes = require('../dist/routes/room.routes').default;
const userStore = require('../dist/services/user-store.service').default;
const raceManager = require('../dist/services/race-manager.service').default;
const socketGateway = require('../dist/websocket/socket.gateway').default;
const platformSettingsService = require('../dist/services/platform-settings.service').default;
const JwtService = require('../dist/services/jwt.service').default;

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

async function seedUser({ id, login, points = 0, totalWins = 0, isTester = true }) {
  await userStore.createUser({
    id,
    login,
    name: login,
    email: `${login.toLowerCase()}@test.local`,
    passwordHash: 'hash',
    isSubscriber: true,
    subscriptionTier: 'club',
    isAdmin: false,
    isTester,
    points,
    totalCareerPoints: points,
    totalWins,
  });
  return JwtService.sign({ userId: id, login, role: 'USER' });
}

async function sendTelemetry(baseUrl, jwt, payload) {
  const res = await fetch(`${baseUrl}/api/v1/telemetry`, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      Authorization: `Bearer ${jwt}`,
      'x-device-id': `dev_${payload.userId}`,
    },
    body: JSON.stringify({
      raceMode: 'race',
      status: 'in_progress',
      targetDistance: 100,
      timestamp: Date.now(),
      deviceId: `dev_${payload.userId}`,
      source: payload.isSimulated ? 'simulator' : 'ble_ftms',
      clientId: `sock_${payload.userId}`,
      ...payload,
      metrics: {
        distanceM: payload.currentDistance,
        splitSec: payload.instantPace,
        powerWatts: payload.instantPower,
        strokeRate: payload.strokeRate,
        spm: payload.strokeRate,
        heartRate: 145,
      },
    }),
  });
  assert.equal(res.status, 200);
  return res.json();
}

test('Duel 1v1 real players: winner receives duel points BEFORE player_finished broadcast and leaderboard exposes points immediately', async () => {
  const { baseUrl, close } = await createTestServer();
  const events = [];
  const origBroadcast = socketGateway.broadcastPlayerFinished.bind(socketGateway);
  socketGateway.broadcastPlayerFinished = (raceId, payload) => {
    events.push({ raceId, payload, memActs: userStore.findActivitiesByRaceId(raceId) });
    return origBroadcast(raceId, payload);
  };

  try {
    const ts = Date.now();
    const p1Id = `usr_duel_p1_${ts}`;
    const p2Id = `usr_duel_p2_${ts}`;
    const p1Jwt = await seedUser({ id: p1Id, login: `Winner_${ts}`, points: 50, totalWins: 1 });
    const p2Jwt = await seedUser({ id: p2Id, login: `RunnerUp_${ts}`, points: 50, totalWins: 1 });

    const created = raceManager.createPrivateRace({
      title: `Duel Points ${ts}`,
      targetDistance: 100,
      maxParticipants: 2,
      hostUserId: p1Id,
      hostUserName: `Winner_${ts}`,
      startMode: 'manual',
      requireApproval: false,
      isDuel1v1: true,
      gameMode: 'duel_1v1',
      hostParticipates: true,
    });
    const raceId = created.id;

    await fetch(`${baseUrl}/api/rooms/join`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${p2Jwt}` },
      body: JSON.stringify({ code: created.code, userId: p2Id, userName: `RunnerUp_${ts}` }),
    });
    created.status = 'RUNNING';
    created.startedAt = new Date(Date.now() - 35000);
    created.startAtServerMs = created.startedAt.getTime();
    for (const part of created.participants.values()) {
      part.pinValidated = true;
      part.connectionState = 'CONNECTED';
    }

    // Both players row mid-race (~42m and ~38m)
    await sendTelemetry(baseUrl, p1Jwt, {
      raceId, userId: p1Id, userName: `Winner_${ts}`, seq: 1,
      elapsedTime: 10, elapsedTimeMs: 10000, currentDistance: 42,
      instantPower: 220, instantPace: 117, strokeRate: 28, spm: 28, isSimulated: false,
    });
    await sendTelemetry(baseUrl, p2Jwt, {
      raceId, userId: p2Id, userName: `RunnerUp_${ts}`, seq: 1,
      elapsedTime: 10, elapsedTimeMs: 10000, currentDistance: 36,
      instantPower: 150, instantPace: 132, strokeRate: 25, spm: 25, isSimulated: false,
    });

    // Advance player 1 to ~84m then finish >= 100m
    await sendTelemetry(baseUrl, p1Jwt, {
      raceId, userId: p1Id, userName: `Winner_${ts}`, seq: 2,
      elapsedTime: 20, elapsedTimeMs: 20000, currentDistance: 84,
      instantPower: 220, instantPace: 117, strokeRate: 28, spm: 28, isSimulated: false,
    });
    const p1FinBody = await sendTelemetry(baseUrl, p1Jwt, {
      raceId, userId: p1Id, userName: `Winner_${ts}`, seq: 3,
      elapsedTime: 30, elapsedTimeMs: 30000, currentDistance: 120,
      instantPower: 220, instantPace: 117, strokeRate: 29, spm: 29, isSimulated: false,
    });
    assert.equal(p1FinBody.isFinished, true);
    assert.equal(p1FinBody.pointsEarned, 40, 'Duel 1v1 winner must earn 40 points (10 base + 10 beaten + 20 podium)');

    // Verify player_finished fired AFTER points were persisted in memory and includes pointsEarned
    const p1Ev = events.find((e) => e.payload.userId === p1Id);
    assert.ok(p1Ev, 'player_finished must be emitted for winner');
    assert.equal(p1Ev.payload.pointsEarned, 40, 'player_finished event must carry winner pointsEarned');
    const p1MemAtEvent = p1Ev.memActs.find((a) => a.userId === p1Id);
    assert.equal(p1MemAtEvent?.pointsEarned, 40, 'userStore must already have pointsEarned before broadcastPlayerFinished');

    // Player 2 finishes second
    await sendTelemetry(baseUrl, p2Jwt, {
      raceId, userId: p2Id, userName: `RunnerUp_${ts}`, seq: 2,
      elapsedTime: 20, elapsedTimeMs: 20000, currentDistance: 72,
      instantPower: 150, instantPace: 132, strokeRate: 25, spm: 25, isSimulated: false,
    });
    const p2FinBody = await sendTelemetry(baseUrl, p2Jwt, {
      raceId, userId: p2Id, userName: `RunnerUp_${ts}`, seq: 3,
      elapsedTime: 30, elapsedTimeMs: 30000, currentDistance: 110,
      instantPower: 150, instantPace: 132, strokeRate: 26, spm: 26, isSimulated: false,
    });
    assert.equal(p2FinBody.isFinished, true);
    assert.equal(p2FinBody.pointsEarned, 10, 'Duel 1v1 2nd place must earn 10 participation points');

    // Check GET /api/races/:id/leaderboard
    const lbRes = await fetch(`${baseUrl}/api/races/${raceId}/leaderboard`);
    assert.equal(lbRes.status, 200);
    const lbBody = await lbRes.json();
    const row1 = lbBody.leaderboard.find((e) => e.userId === p1Id);
    const row2 = lbBody.leaderboard.find((e) => e.userId === p2Id);
    assert.equal(row1.points, 40);
    assert.equal(row1.pointsEarned, 40);
    assert.equal(row1.isSimulated, false);
    assert.equal(row2.points, 10);
    assert.equal(row2.pointsEarned, 10);
    assert.equal(row2.isSimulated, false);
  } finally {
    socketGateway.broadcastPlayerFinished = origBroadcast;
    await close();
  }
});

test('Duel 1v1 Mode Test winner: leaderboard explicitly exposes isSimulated=true, points=0, and real 2nd place keeps +10 pts', async () => {
  const { baseUrl, close } = await createTestServer();
  const prevTestMode = platformSettingsService.isTestModeEnabled();
  await platformSettingsService.setTestModeEnabled(true);

  try {
    const ts = Date.now() + 1;
    const simId = `usr_sim_win_${ts}`;
    const realId = `usr_real_2nd_${ts}`;
    const simJwt = await seedUser({ id: simId, login: `SimWin_${ts}`, isTester: true });
    const realJwt = await seedUser({ id: realId, login: `Real2nd_${ts}`, isTester: false });

    const created = raceManager.createPrivateRace({
      title: `Duel Sim ${ts}`,
      targetDistance: 100,
      maxParticipants: 2,
      hostUserId: simId,
      hostUserName: `SimWin_${ts}`,
      startMode: 'manual',
      requireApproval: false,
      isDuel1v1: true,
      gameMode: 'duel_1v1',
      hostParticipates: true,
    });
    const raceId = created.id;

    await fetch(`${baseUrl}/api/rooms/join`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${realJwt}` },
      body: JSON.stringify({ code: created.code, userId: realId, userName: `Real2nd_${ts}` }),
    });
    created.status = 'RUNNING';
    created.startedAt = new Date(Date.now() - 35000);
    created.startAtServerMs = created.startedAt.getTime();
    for (const part of created.participants.values()) {
      part.pinValidated = true;
      part.connectionState = 'CONNECTED';
    }

    // Both row; simId finishes 1st in Mode Test (isSimulated: true)
    await sendTelemetry(baseUrl, simJwt, {
      raceId, userId: simId, userName: `SimWin_${ts}`, seq: 1,
      elapsedTime: 10, elapsedTimeMs: 10000, currentDistance: 45,
      instantPower: 260, instantPace: 110, strokeRate: 30, spm: 30, isSimulated: true,
    });
    await sendTelemetry(baseUrl, realJwt, {
      raceId, userId: realId, userName: `Real2nd_${ts}`, seq: 1,
      elapsedTime: 10, elapsedTimeMs: 10000, currentDistance: 36,
      instantPower: 150, instantPace: 132, strokeRate: 25, spm: 25, isSimulated: false,
    });
    await sendTelemetry(baseUrl, simJwt, {
      raceId, userId: simId, userName: `SimWin_${ts}`, seq: 2,
      elapsedTime: 20, elapsedTimeMs: 20000, currentDistance: 90,
      instantPower: 260, instantPace: 110, strokeRate: 30, spm: 30, isSimulated: true,
    });
    const simFin = await sendTelemetry(baseUrl, simJwt, {
      raceId, userId: simId, userName: `SimWin_${ts}`, seq: 3,
      elapsedTime: 25, elapsedTimeMs: 25000, currentDistance: 115,
      instantPower: 260, instantPace: 110, strokeRate: 30, spm: 30, isSimulated: true,
    });
    assert.equal(simFin.isFinished, true);
    assert.equal(simFin.pointsEarned, 0);

    await sendTelemetry(baseUrl, realJwt, {
      raceId, userId: realId, userName: `Real2nd_${ts}`, seq: 2,
      elapsedTime: 20, elapsedTimeMs: 20000, currentDistance: 72,
      instantPower: 150, instantPace: 132, strokeRate: 25, spm: 25, isSimulated: false,
    });
    const realFin = await sendTelemetry(baseUrl, realJwt, {
      raceId, userId: realId, userName: `Real2nd_${ts}`, seq: 3,
      elapsedTime: 30, elapsedTimeMs: 30000, currentDistance: 110,
      instantPower: 150, instantPace: 132, strokeRate: 26, spm: 26, isSimulated: false,
    });
    assert.equal(realFin.isFinished, true);
    assert.equal(realFin.pointsEarned, 10);

    const lbRes = await fetch(`${baseUrl}/api/races/${raceId}/leaderboard`);
    assert.equal(lbRes.status, 200);
    const lbBody = await lbRes.json();
    const row1 = lbBody.leaderboard.find((e) => e.userId === simId);
    const row2 = lbBody.leaderboard.find((e) => e.userId === realId);
    assert.equal(row1.isSimulated, true, 'Simulated winner must be flagged isSimulated=true in leaderboard');
    assert.equal(row1.points, 0, 'Simulated winner earns 0 league points');
    assert.match(row1.pointsBreakdown || '', /Mode Test/i);
    assert.equal(row2.isSimulated, false);
    assert.equal(row2.points, 10, 'Real 2nd place player still receives +10 duel participation points');
  } finally {
    await platformSettingsService.setTestModeEnabled(prevTestMode);
    await close();
  }
});

const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const express = require('express');

const raceController = require('../dist/controllers/race.controller');
const initRoomRoutes = require('../dist/routes/room.routes').default;
const initTelemetryRoutes = require('../dist/routes/telemetry.routes').default;
const raceManager = require('../dist/services/race-manager.service').default;
const db = require('../dist/models').default;

test.after(async () => {
  if (db?.sequelize?.close) {
    await db.sequelize.close().catch(() => {});
  }
});

function createTestServer() {
  const app = express();
  app.use(express.json());
  app.get('/api/race/next', raceController.getNextRace);
  app.post('/api/race/join', raceController.joinRace);
  initRoomRoutes(app);
  initTelemetryRoutes(app);
  const server = http.createServer(app);
  return new Promise((resolve) => {
    server.listen(0, '127.0.0.1', () => {
      const addr = server.address();
      resolve({
        server,
        baseUrl: `http://127.0.0.1:${addr.port}`,
        close: () => new Promise((resClose) => server.close(resClose)),
      });
    });
  });
}

test('Course publique: entrée puis sortie avant départ via POST /api/rooms/leave libère immédiatement la place', async () => {
  const { baseUrl, close } = await createTestServer();
  const prevMax = raceManager.publicMaxPlayers;
  try {
    raceManager.publicMaxPlayers = 1;
    const race = await raceManager.tickPublicRace();
    race.maxParticipants = 1;
    race.status = 'LOBBY';
    if (race.participants) race.participants.clear();

    const user1 = 'pub_leave_u1_' + Date.now();
    const user2 = 'pub_leave_u2_' + Date.now();

    const joinRes1 = await fetch(`${baseUrl}/api/race/join`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        userId: user1,
        userName: 'KayakOne',
        deviceId: 'dev_u1_' + Date.now(),
        action: 'join',
      }),
    });
    assert.equal(joinRes1.status, 200);
    const joinBody1 = await joinRes1.json();
    assert.equal(joinBody1.success, true);
    const raceId = joinBody1.raceId;

    // La place unique est occupée : un 2e joueur est refusé (409)
    const joinFullRes = await fetch(`${baseUrl}/api/race/join`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        userId: user2,
        userName: 'KayakTwo',
        deviceId: 'dev_u2_' + Date.now(),
        action: 'join',
      }),
    });
    assert.equal(joinFullRes.status, 409);

    // Le 1er joueur quitte la course publique
    const leaveRes = await fetch(`${baseUrl}/api/rooms/leave`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        roomId: raceId,
        code: raceId,
        userId: user1,
        forceAbandon: false,
      }),
    });
    assert.equal(leaveRes.status, 200);
    const leaveBody = await leaveRes.json();
    assert.equal(leaveBody.success, true);

    // Vérification immédiate côté RaceManager et GET /api/race/next
    const publicRace = raceManager.getRaceById(raceId);
    assert.equal(publicRace.participants.has(user1), false);

    const nextRes = await fetch(`${baseUrl}/api/race/next`);
    assert.equal(nextRes.status, 200);
    const nextBody = await nextRes.json();
    const stillEngaged = (nextBody.race?.participants || []).some((p) => p.userId === user1);
    assert.equal(stillEngaged, false, 'Le kayak sorti ne doit plus apparaître dans GET /api/race/next');

    // La place libérée doit immédiatement redevenir disponible pour un autre joueur
    const joinRes2 = await fetch(`${baseUrl}/api/race/join`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        userId: user2,
        userName: 'KayakTwo',
        deviceId: 'dev_u2_retry_' + Date.now(),
        action: 'join',
      }),
    });
    assert.equal(joinRes2.status, 200);
    const joinBody2 = await joinRes2.json();
    assert.equal(joinBody2.success, true);
  } finally {
    raceManager.publicMaxPlayers = prevMax;
    await close();
  }
});

test('Course publique: abandon explicite via /boost retire le kayak de participants et buildPublicRacePayload exclut hasLeft/abandoned', async () => {
  const { baseUrl, close } = await createTestServer();
  try {
    const race = await raceManager.tickPublicRace();
    race.status = 'LOBBY';
    if (race.participants) race.participants.clear();

    const userA = 'pub_ab_a_' + Date.now();
    const userB = 'pub_ab_b_' + Date.now();

    const joinRes = await fetch(`${baseUrl}/api/race/join`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        userId: userA,
        userName: 'AbandonRacer',
        deviceId: 'dev_ab_' + Date.now(),
        action: 'join',
      }),
    });
    assert.equal(joinRes.status, 200);
    const { raceId } = await joinRes.json();

    // Simule un participant resté en statut abandoned (ex. timeout inactivité)
    const managed = raceManager.getRaceById(raceId);
    managed.status = 'RUNNING';
    managed.participants.set(userB, {
      userId: userB,
      userName: 'InactiveRacer',
      joinedAt: new Date(),
      lane: 2,
      status: 'abandoned',
      hasLeft: false,
    });

    // Abandon explicite du userA via /api/v1/telemetry
    const boostRes = await fetch(`${baseUrl}/api/v1/telemetry`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        raceId,
        userId: userA,
        userName: 'AbandonRacer',
        status: 'abandoned',
        targetDistance: managed.targetDistance || 1000,
        currentDistance: 0,
        elapsedTime: 5,
      }),
    });
    assert.equal(boostRes.status, 200);
    assert.equal(managed.participants.has(userA), false, 'Abandon explicite doit retirer le kayak de participants');

    const payload = await raceController.buildPublicRacePayload();
    const returnedIds = (payload.race?.participants || []).map((p) => p.userId);
    assert.equal(returnedIds.includes(userA), false, 'userA ne doit plus être dans buildPublicRacePayload');
    assert.equal(returnedIds.includes(userB), false, 'userB (abandoned) ne doit plus être dans buildPublicRacePayload');
  } finally {
    await close();
  }
});

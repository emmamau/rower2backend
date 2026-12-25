const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const express = require('express');

const initTelemetryRoutes = require('../dist/routes/telemetry.routes').default;
const initRaceRoutes = require('../dist/routes/race.routes').default;
const initRoomRoutes = require('../dist/routes/room.routes').default;
const raceManager = require('../dist/services/race-manager.service').default;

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

test('Duel 1v1 scheduled room started early exposes startedAt and startAtServerMs in private race payload', async () => {
  const { baseUrl, close } = await createTestServer();
  try {
    const hostId = `duel_early_host_${Date.now()}`;
    const guestId = `duel_early_guest_${Date.now()}`;
    const futureScheduledDate = new Date(Date.now() + 2 * 60 * 60 * 1000);

    const race = raceManager.createPrivateRace({
      title: 'Duel 1v1 Early Start Test',
      targetDistance: 2000,
      hostUserId: hostId,
      hostUserName: 'Manu',
      isDuel1v1: true,
      gameMode: 'duel_1v1',
      startMode: 'scheduled',
      scheduledStartTime: futureScheduledDate,
      requireApproval: false,
    });
    const raceId = race.id;

    // GET room payload while in LOBBY: startedAt must be undefined
    const lobbyRes = await fetch(`${baseUrl}/api/v1/races/private/${raceId}`);
    assert.equal(lobbyRes.status, 200);
    const lobbyPayload = await lobbyRes.json();
    assert.equal(lobbyPayload.race.internalStatus, 'LOBBY');
    assert.equal(lobbyPayload.startedAt, undefined, 'startedAt must be undefined while in LOBBY');
    assert.equal(lobbyPayload.race.startedAt, undefined, 'race.startedAt must be undefined while in LOBBY');

    // Engage both duelists via PIN so 2 kayaks are on water
    for (const [uid, uname] of [[hostId, 'Manu'], [guestId, 'Manu67']]) {
      const joinRes = await fetch(`${baseUrl}/api/rooms/join`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          code: race.pinCode,
          pin: race.pinCode,
          userId: uid,
          userName: uname,
        }),
      });
      assert.equal(joinRes.status, 200);
    }

    // Organizer starts the scheduled Duel 1v1 early (before scheduledStartTime)
    const startRes = await fetch(`${baseUrl}/api/v1/races/private/${raceId}/start`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ hostUserId: hostId, countdownSeconds: 0 }),
    });
    assert.equal(startRes.status, 200, 'Early start of scheduled duel_1v1 should succeed');
    const started = await startRes.json();

    assert.equal(started.race.internalStatus, 'RUNNING');
    assert.equal(started.status, 'in_progress');
    assert.ok(typeof started.startedAt === 'string' && !Number.isNaN(Date.parse(started.startedAt)), 'top-level startedAt must be a valid ISO timestamp when RUNNING');
    assert.ok(typeof started.race.startedAt === 'string' && !Number.isNaN(Date.parse(started.race.startedAt)), 'race.startedAt must be a valid ISO timestamp when RUNNING');
    assert.ok(typeof started.startAtServerMs === 'number' && started.startAtServerMs <= Date.now() + 1000, 'startAtServerMs must reflect actual start time, not future scheduledStartTime');

    // Polling GET /api/v1/races/private/:id must also preserve startedAt
    const pollRes = await fetch(`${baseUrl}/api/v1/races/private/${raceId}`);
    assert.equal(pollRes.status, 200);
    const polled = await pollRes.json();

    assert.equal(polled.race.internalStatus, 'RUNNING');
    assert.equal(polled.startedAt, started.startedAt);
    assert.equal(polled.race.startedAt, started.race.startedAt);
    assert.ok(typeof polled.startAtServerMs === 'number' && polled.startAtServerMs <= Date.now() + 1000);
  } finally {
    await close();
  }
});

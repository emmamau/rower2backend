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

test('Invariant: solo and duel_bot strictly lock to first_stroke, never leak 24h timer, and ignore /start countdown', async () => {
  const { baseUrl, close } = await createTestServer();
  try {
    for (const mode of [
      { label: 'solo', body: { isSolo: true, botStartMode: 'countdown' } },
      { label: 'duel_bot', body: { isBotDuel: true, botStartMode: 'countdown', botMaxPace: 130 } },
    ]) {
      const hostId = `inv_${mode.label}_${Date.now()}`;
      const createRes = await fetch(`${baseUrl}/api/v1/races/private`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          ...mode.body,
          targetDistance: 2000,
          hostUserId: hostId,
          hostUserName: 'Emma',
        }),
      });
      assert.equal(createRes.status, 201, `${mode.label} creation should succeed`);
      const created = await createRes.json();

      assert.equal(created.race.botStartMode, 'first_stroke', `${mode.label} must force first_stroke`);
      assert.equal(created.race.internalStatus, 'LOBBY');
      assert.equal(created.secondsRemaining, 0, `${mode.label} must not expose 24h secondsRemaining`);
      assert.equal(created.startAtServerMs, undefined, `${mode.label} must not expose startAtServerMs`);
      assert.equal(created.race.startTime, undefined, `${mode.label} must not leak 24h lobbyEndsAt in startTime`);

      // Attempt to force countdown via /start must be ignored and keep LOBBY + first_stroke
      const startRes = await fetch(`${baseUrl}/api/v1/races/private/${created.race.id}/start`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ hostUserId: hostId, countdownSeconds: 15, botStartMode: 'countdown' }),
      });
      assert.equal(startRes.status, 200);
      const started = await startRes.json();
      assert.equal(started.race.internalStatus, 'LOBBY', `${mode.label} must stay in LOBBY without countdown`);
      assert.equal(started.race.botStartMode, 'first_stroke');
      assert.equal(started.secondsRemaining, 0);

      // First telemetry stroke starts the race immediately
      const telemRes = await fetch(`${baseUrl}/api/v1/telemetry`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          userId: hostId,
          raceId: created.race.id,
          userName: 'Emma',
          netDistance: 8,
          power: 190,
          strokeRate: 26,
          pace: 122,
        }),
      });
      assert.equal(telemRes.status, 200);

      const afterStrokeRes = await fetch(`${baseUrl}/api/v1/races/private/${created.race.id}`);
      const afterStroke = await afterStrokeRes.json();
      assert.equal(afterStroke.race.internalStatus, 'RUNNING', `${mode.label} must start on first stroke`);
    }
  } finally {
    await close();
  }
});

const raceManager = require('../dist/services/race-manager.service').default;

test('Invariant: multiplayer manual room does not leak 24h timer while waiting, and starts with 15s countdown on organizer trigger', async () => {
  const { baseUrl, close } = await createTestServer();
  try {
    const hostId = `inv_multi_host_${Date.now()}`;
    const guestId = `inv_multi_guest_${Date.now()}`;

    const race = raceManager.createPrivateRace({
      title: 'Multi Invariant Room',
      targetDistance: 2000,
      hostUserId: hostId,
      hostUserName: 'HostMulti',
      startMode: 'manual',
      requireApproval: false,
    });
    const raceId = race.id;

    // GET room payload while waiting for host: no 24h timer leak
    const getRes = await fetch(`${baseUrl}/api/v1/races/private/${raceId}`);
    assert.equal(getRes.status, 200);
    const created = await getRes.json();

    assert.equal(created.race.internalStatus, 'LOBBY');
    assert.equal(created.secondsRemaining, 0);
    assert.equal(created.startAtServerMs, undefined);
    assert.equal(created.race.startTime, undefined);

    // Engage both host and second player via PIN so 2 kayaks are on water
    const hostJoinRes = await fetch(`${baseUrl}/api/rooms/join`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        code: race.pinCode,
        pin: race.pinCode,
        userId: hostId,
        userName: 'HostMulti',
      }),
    });
    assert.equal(hostJoinRes.status, 200);

    const joinRes = await fetch(`${baseUrl}/api/rooms/join`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        code: race.pinCode,
        pin: race.pinCode,
        userId: guestId,
        userName: 'GuestMulti',
      }),
    });
    assert.equal(joinRes.status, 200);

    // Organizer triggers manual start -> mandatory 15s countdown
    const startRes = await fetch(`${baseUrl}/api/v1/races/private/${raceId}/start`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ hostUserId: hostId, countdownSeconds: 15 }),
    });
    assert.equal(startRes.status, 200);
    const started = await startRes.json();
    assert.equal(started.race.internalStatus, 'COUNTDOWN');
    assert.ok(started.secondsRemaining >= 14 && started.secondsRemaining <= 15);
    assert.ok(started.startAtServerMs > Date.now());
  } finally {
    await close();
  }
});

test('Invariant: human duel (duel_player / duel_1v1) allows early 15s start without Garmin PIN once 2 kayaks are engaged and exposes both at 0m', async () => {
  const { baseUrl, close } = await createTestServer();
  try {
    const hostId = `inv_duel_host_${Date.now()}`;
    const guestId = `inv_duel_guest_${Date.now()}`;
    const futureScheduled = new Date(Date.now() + 2 * 60 * 60 * 1000); // +2h

    const race = raceManager.createPrivateRace({
      title: 'Duel Humain Early Start',
      targetDistance: 2000,
      hostUserId: hostId,
      hostUserName: 'AliceWeb',
      mode: 'duel_player',
      startMode: 'scheduled',
      scheduledStartTime: futureScheduled,
      requireApproval: false,
      hostParticipates: true,
    });

    assert.equal(race.isDuel1v1, true, 'duel_player alias must resolve to isDuel1v1=true');
    assert.equal(race.gameMode, 'duel_1v1');
    assert.equal(race.botStartMode, 'countdown');

    // Only 1 kayak engaged -> start must fail with 409
    const earlyFailRes = await fetch(`${baseUrl}/api/v1/races/private/${race.id}/start`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ hostUserId: hostId, countdownSeconds: 15 }),
    });
    assert.equal(earlyFailRes.status, 409, 'Starting with only 1 kayak must return 409');

    // Second player joins via room code ONLY (no Garmin watch PIN -> viaPin=false)
    const joinRes = await fetch(`${baseUrl}/api/rooms/join`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        code: race.code,
        userId: guestId,
        userName: 'BobMobile',
        openOnly: false,
        ready: false,
      }),
    });
    assert.equal(joinRes.status, 200);

    // Both players must be present in merged race activities / live metrics at 0m without PENDING_PIN filtering
    const mergedActs = await raceManager.getMergedRaceActivities(race.id);
    const liveMetrics = raceManager.constructor.toLiveMetrics(mergedActs, race);
    assert.equal(liveMetrics.length, 2, 'Both engaged human kayaks must appear in liveMetrics without watch PIN');
    assert.ok(liveMetrics.every((m) => m.dist === 0), 'Both kayaks must start at 0m');

    // Organizer triggers early start (>5min before scheduled time) -> 200 & 15s COUNTDOWN
    const startRes = await fetch(`${baseUrl}/api/v1/races/private/${race.id}/start`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ hostUserId: hostId, countdownSeconds: 15 }),
    });
    assert.equal(startRes.status, 200, 'Early start with 2 engaged kayaks without PIN must succeed');
    const started = await startRes.json();
    assert.equal(started.race.internalStatus, 'COUNTDOWN');
    assert.ok(started.secondsRemaining >= 14 && started.secondsRemaining <= 15);
  } finally {
    await close();
  }
});

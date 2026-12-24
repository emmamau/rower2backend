const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const express = require('express');

const initRaceRoutes = require('../dist/routes/race.routes').default;
const raceManagerModule = require('../dist/services/race-manager.service');
const raceManager = raceManagerModule.default;
const { isWaitingForHost } = raceManagerModule;

function createTestServer() {
  const app = express();
  app.use(express.json());
  initRaceRoutes(app);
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

test('Public race cycle: chains 2+ consecutive public races with exact admin inter-race delay and zero involuntary re-engagement', async () => {
  const { baseUrl, close } = await createTestServer();

  // Save original config to restore in finally
  const prevEnabled = raceManager.isPublicRaceEnabled;
  const prevDelaySec = raceManager.publicInterRaceDelaySec;
  const prevLobbyWaitMin = raceManager.adminPublicRaceConfig.lobbyWaitMinutes;
  const prevBotCount = raceManager.adminPublicRaceConfig.defaultBotsCount;
  const prevDistance = raceManager.adminPublicRaceConfig.targetDistance;

  try {
    raceManager.isPublicRaceEnabled = true;
    raceManager.publicInterRaceDelaySec = 45; // Sub-minute exact seconds configured by admin
    raceManager.adminPublicRaceConfig.lobbyWaitMinutes = 1;
    raceManager.adminPublicRaceConfig.defaultBotsCount = 0;
    raceManager.adminPublicRaceConfig.targetDistance = 500;
    raceManager.publicRaceDistanceM = 500;

    // 1) Initialize Race 1
    const race1 = await raceManager.initNextPublicRace();
    assert.equal(race1.type, 'PUBLIC_HOURLY');
    assert.equal(race1.status, 'LOBBY');
    assert.equal(race1.autoStart, true, 'Public race must have autoStart = true');
    assert.equal(isWaitingForHost(race1), false, 'Public race must never be waitingForHost');

    const nextRes1 = await fetch(`${baseUrl}/api/race/next`);
    assert.equal(nextRes1.status, 200);
    const nextPayload1 = await nextRes1.json();
    assert.equal(nextPayload1.race.id, race1.id);
    assert.equal(nextPayload1.race.internalStatus, 'LOBBY');
    assert.ok(
      nextPayload1.secondsRemaining >= 43 && nextPayload1.secondsRemaining <= 45,
      `Expected ~45s inter-race delay, got ${nextPayload1.secondsRemaining}`
    );
    assert.ok(
      typeof nextPayload1.startAtServerMs === 'number' && nextPayload1.startAtServerMs > Date.now(),
      'Public race in LOBBY must expose authoritative startAtServerMs'
    );

    // 2) Explicitly join Race 1 with a human player
    const player1Id = `pub_cycle_p1_${Date.now()}`;
    const joinRes1 = await fetch(`${baseUrl}/api/race/join`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        userId: player1Id,
        userName: 'AlicePublic',
        action: 'join',
      }),
    });
    assert.equal(joinRes1.status, 200);

    // 3) Advance Race 1 into COUNTDOWN (<= 15s) then RUNNING
    race1.lobbyEndsAt = new Date(Date.now() + 10_000);
    await raceManager.tickPublicRace();
    assert.equal(race1.status, 'COUNTDOWN');

    race1.lobbyEndsAt = new Date(Date.now() - 1000);
    race1.startAtServerMs = Date.now() - 1000;
    await raceManager.tickPublicRace();
    assert.equal(race1.status, 'RUNNING');

    // 4) Finish Race 1 -> Race 2 must open automatically in LOBBY with 45s countdown
    await raceManager.finishRace(race1.id, false, 'completed');

    const race2 = raceManager.getCurrentPublicRace();
    assert.ok(race2, 'Race 2 must be created automatically after Race 1 completes');
    assert.notEqual(race2.id, race1.id, 'Race 2 must have a fresh raceId');
    assert.equal(race2.status, 'LOBBY');
    assert.equal(race2.autoStart, true);
    assert.equal(isWaitingForHost(race2), false);

    // Verify zero involuntary re-engagement of previous participants
    const race2Humans = Array.from((race2.participants || new Map()).values()).filter((p) => !p.isBot);
    assert.equal(race2Humans.length, 0, 'Previous player must NOT be auto-engaged in Race 2');

    const nextRes2 = await fetch(`${baseUrl}/api/race/next`);
    assert.equal(nextRes2.status, 200);
    const nextPayload2 = await nextRes2.json();
    assert.equal(nextPayload2.race.id, race2.id);
    assert.equal(nextPayload2.race.internalStatus, 'LOBBY');
    assert.ok(
      nextPayload2.secondsRemaining >= 43 && nextPayload2.secondsRemaining <= 45,
      `Expected ~45s inter-race delay for Race 2, got ${nextPayload2.secondsRemaining}`
    );
    assert.ok(
      typeof nextPayload2.startAtServerMs === 'number' && nextPayload2.startAtServerMs > Date.now(),
      'Race 2 in LOBBY must expose authoritative startAtServerMs'
    );

    // 5) Explicitly join Race 2 with another player, start it, and finish by timeout -> Race 3 opens
    const player2Id = `pub_cycle_p2_${Date.now()}`;
    const joinRes2 = await fetch(`${baseUrl}/api/race/join`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        userId: player2Id,
        userName: 'BobPublic',
        action: 'join',
      }),
    });
    assert.equal(joinRes2.status, 200);

    race2.lobbyEndsAt = new Date(Date.now() - 1000);
    race2.startAtServerMs = Date.now() - 1000;
    await raceManager.tickPublicRace();
    assert.equal(race2.status, 'RUNNING');

    await raceManager.finishRace(race2.id, true, 'timeout');

    const race3 = raceManager.getCurrentPublicRace();
    assert.ok(race3, 'Race 3 must be created automatically after Race 2 finishes');
    assert.notEqual(race3.id, race2.id);
    assert.equal(race3.status, 'LOBBY');
    assert.equal(race3.autoStart, true);
    const race3Timing = raceManager.getRaceTiming(race3);
    assert.ok(race3Timing.secondsUntilStart >= 43 && race3Timing.secondsUntilStart <= 45);
    assert.ok(typeof race3Timing.startAtServerMs === 'number' && race3Timing.startAtServerMs > Date.now());
    const race3Humans = Array.from((race3.participants || new Map()).values()).filter((p) => !p.isBot);
    assert.equal(race3Humans.length, 0, 'Race 3 must start with 0 engaged humans');
  } finally {
    raceManager.isPublicRaceEnabled = prevEnabled;
    raceManager.publicInterRaceDelaySec = prevDelaySec;
    raceManager.adminPublicRaceConfig.lobbyWaitMinutes = prevLobbyWaitMin;
    raceManager.adminPublicRaceConfig.defaultBotsCount = prevBotCount;
    raceManager.adminPublicRaceConfig.targetDistance = prevDistance;
    await close();
  }
});

test('Public race cycle: empty lobby silently resets into a fresh LOBBY with countdown', async () => {
  const prevEnabled = raceManager.isPublicRaceEnabled;
  const prevDelaySec = raceManager.publicInterRaceDelaySec;
  const prevBotCount = raceManager.adminPublicRaceConfig.defaultBotsCount;

  try {
    raceManager.isPublicRaceEnabled = true;
    raceManager.publicInterRaceDelaySec = 30;
    raceManager.adminPublicRaceConfig.defaultBotsCount = 0;

    const emptyRace = await raceManager.initNextPublicRace();
    const emptyRaceId = emptyRace.id;
    emptyRace.lobbyEndsAt = new Date(Date.now() - 1000);

    await raceManager.tickPublicRace();

    assert.equal(emptyRace.status, 'ABANDONED');
    const nextRace = raceManager.getCurrentPublicRace();
    assert.ok(nextRace);
    assert.notEqual(nextRace.id, emptyRaceId);
    assert.equal(nextRace.status, 'LOBBY');
    assert.equal(nextRace.autoStart, true);
    const timing = raceManager.getRaceTiming(nextRace);
    assert.ok(timing.secondsUntilStart >= 28 && timing.secondsUntilStart <= 30);
    assert.ok(typeof timing.startAtServerMs === 'number' && timing.startAtServerMs > Date.now());
  } finally {
    raceManager.isPublicRaceEnabled = prevEnabled;
    raceManager.publicInterRaceDelaySec = prevDelaySec;
    raceManager.adminPublicRaceConfig.defaultBotsCount = prevBotCount;
  }
});

const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('http');
const { io: ioClient } = require('../../frontend/node_modules/socket.io-client');

const { RaceManager } = require('../dist/services/race-manager.service');
const { TelemetryController } = require('../dist/controllers/telemetry.controller');
const { SocketGateway } = require('../dist/websocket/socket.gateway');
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

test('Human 1v1 duel: when Player 1 finishes (even with legacy seq <= lastTelemetrySeq on completed packet), Player 2 immediately receives race:player_finished and finished status in race:leaderboard_update', async () => {
  const server = http.createServer();
  const socketGateway = SocketGateway.getInstance();
  socketGateway.init(server);

  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const port = server.address().port;
  const baseUrl = `http://127.0.0.1:${port}`;

  const raceManager = RaceManager.getInstance();
  const race = raceManager.createPrivateRace({
    title: 'Duel 1v1 Finish Sync Test',
    targetDistance: 500,
    hostUserId: 'duel_p1',
    isDuel1v1: true,
    gameMode: 'duel_1v1',
    maxDurationMinutes: 15,
  });

  const raceId = race.id;
  const p1 = 'duel_p1';
  const p2 = 'duel_p2';
  const startMs = Date.now() - 110 * 1000;
  race.status = 'RUNNING';
  race.startedAt = new Date(startMs);
  race.startAtServerMs = startMs;
  race.participants.set(p1, {
    userId: p1,
    userName: 'Alice',
    status: 'in_progress',
    exactDistance: 494,
    lane: 1,
    ready: true,
    pinValidated: true,
    activeTelemetrySource: 'ftms',
    activeTelemetryClientId: 'p1_client',
    lastTelemetrySeq: 220, // Simulates ~220 high-freq telemetry packets sent during race
    lastTelemetryAtMs: Date.now() - 1000,
    lastRowedAtMs: Date.now() - 1000,
    lastClientElapsedSec: 109,
  });
  race.participants.set(p2, {
    userId: p2,
    userName: 'Bob',
    status: 'in_progress',
    exactDistance: 420,
    lane: 2,
    ready: true,
    pinValidated: true,
    activeTelemetrySource: 'ftms',
    activeTelemetryClientId: 'p2_client',
    lastTelemetrySeq: 210,
    lastTelemetryAtMs: Date.now() - 1000,
    lastRowedAtMs: Date.now() - 1000,
    lastClientElapsedSec: 109,
  });

  userStore.recordActivity({
    id: `${raceId}_${p1}`,
    activityId: raceId,
    userId: p1,
    userName: 'Alice',
    status: 'in_progress',
    netDistance: 494,
    exactDistance: 494,
    currentDistance: 494,
    targetDistance: 500,
    elapsedTime: 109,
    exactElapsedSec: 109,
    lastClientElapsedSec: 109,
    lastTelemetryAtMs: Date.now() - 1000,
    lastPower: 220,
    lastPace: 117,
    lastStrokeRate: 28,
    isBot: false,
    update: async () => {},
  });
  userStore.recordActivity({
    id: `${raceId}_${p2}`,
    activityId: raceId,
    userId: p2,
    userName: 'Bob',
    status: 'in_progress',
    netDistance: 420,
    exactDistance: 420,
    currentDistance: 420,
    targetDistance: 500,
    elapsedTime: 109,
    exactElapsedSec: 109,
    lastClientElapsedSec: 109,
    lastTelemetryAtMs: Date.now() - 1000,
    lastPower: 180,
    lastPace: 125,
    lastStrokeRate: 25,
    isBot: false,
    update: async () => {},
  });

  const sockP2 = ioClient(baseUrl, { transports: ['websocket'], forceNew: true });
  const p2FinishedEvents = [];
  const p2LeaderboardEvents = [];

  try {
    await new Promise((resolve, reject) => {
      const t = setTimeout(() => reject(new Error('Socket P2 connect timeout')), 5000);
      sockP2.on('connect', () => {
        clearTimeout(t);
        sockP2.emit('identify', p2);
        sockP2.emit('join_race', { raceId, userId: p2 });
        setTimeout(resolve, 100);
      });
    });

    sockP2.on('race:player_finished', (ev) => p2FinishedEvents.push(ev));
    sockP2.on('race:leaderboard_update', (ev) => p2LeaderboardEvents.push(ev));

    // Player 1 crosses 500m and sends final packet with legacy seq = strokeCount (48 < lastTelemetrySeq 220)
    const reqFinish = {
      originalUrl: '/boost',
      path: '/boost',
      headers: {},
      body: {
        raceId,
        activityId: raceId,
        userId: p1,
        userName: 'Alice',
        status: 'completed',
        finished: true,
        targetDistance: 500,
        seq: 48, // Regression check: MUST NOT be dropped as stalePacket!
        elapsedTime: 111,
        elapsedTimeMs: 111000,
        currentDistance: 500,
        instantPower: 220,
        instantPace: 117,
        strokeRate: 28,
        source: 'ftms',
        clientId: 'p1_client',
      },
    };
    const resFinish = createMockRes();
    await TelemetryController.ingestTelemetry(reqFinish, resFinish);

    assert.equal(resFinish.statusCode, 200);
    assert.equal(resFinish.body.accepted, true, 'Final completed packet must NOT be rejected as stalePacket');
    assert.equal(resFinish.body.isFinished, true, 'Player 1 must be marked finished');
    assert.equal(resFinish.body.normDistM, 500);

    // Wait briefly for WebSocket delivery to Player 2
    await new Promise((resolve) => setTimeout(resolve, 150));

    // 1. Player 2 MUST have received race:player_finished for Player 1
    const finForP1 = p2FinishedEvents.find((e) => e.raceId === raceId && e.userId === p1);
    assert.ok(finForP1, 'Player 2 must immediately receive race:player_finished for Player 1');
    assert.equal(finForP1.distance, 500);
    assert.ok(finForP1.elapsedTime >= 110, `Expected official elapsedTime >= 110s, got ${finForP1.elapsedTime}`);

    // 2. Player 2 MUST have received race:leaderboard_update with Player 1 at 500m & status='finished'
    const lastLb = p2LeaderboardEvents[p2LeaderboardEvents.length - 1];
    assert.ok(lastLb, 'Player 2 must receive race:leaderboard_update');
    const p1InLb = lastLb.leaderboard.find((m) => m.userId === p1);
    assert.ok(p1InLb, 'Player 1 must be present in leaderboard');
    assert.equal(p1InLb.status, 'finished', 'Player 1 status in Player 2 leaderboard must be finished');
    assert.equal(p1InLb.dist, 500, 'Player 1 dist in Player 2 leaderboard must be 500m');
    assert.equal(p1InLb.exactDist, 500, 'Player 1 exactDist in Player 2 leaderboard must be 500m');
    assert.ok(p1InLb.elapsedTime >= 110, 'Player 1 official finish elapsedTime must be included');
  } finally {
    sockP2.disconnect();
    await new Promise((resolve) => server.close(resolve));
  }
});

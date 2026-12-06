const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const express = require('express');
const { io: ioClient } = require('../../frontend/node_modules/socket.io-client');

const { RaceManager } = require('../dist/services/race-manager.service');
const { SocketGateway } = require('../dist/websocket/socket.gateway');
const initRoomRoutes = require('../dist/routes/room.routes').default;
const initTelemetryRoutes = require('../dist/routes/telemetry.routes').default;
const db = require('../dist/models').default;

test.after(async () => {
  if (db?.sequelize?.close) {
    await db.sequelize.close().catch(() => {});
  }
});

function createRealtimeTestServer() {
  const app = express();
  app.use(express.json());
  initTelemetryRoutes(app);
  initRoomRoutes(app);
  const server = http.createServer(app);
  const socketGateway = SocketGateway.getInstance();
  const io = socketGateway.init(server);

  return new Promise((resolve) => {
    server.listen(0, '127.0.0.1', () => {
      const addr = server.address();
      resolve({
        server,
        io,
        baseUrl: `http://127.0.0.1:${addr.port}`,
        close: () =>
          new Promise((resClose) => {
            io.close(() => {
              server.close(() => resClose());
            });
          }),
      });
    });
  });
}

test('Clock sync (clock:ping -> clock:pong) and authoritative startAtServerMs exact start (< 100ms precision)', async () => {
  const { baseUrl, close } = await createRealtimeTestServer();
  const raceManager = RaceManager.getInstance();
  let clientWeb;
  let clientFlutter;

  try {
    clientWeb = ioClient(baseUrl, { transports: ['websocket'], forceNew: true });
    clientFlutter = ioClient(baseUrl, { transports: ['websocket'], forceNew: true });

    await Promise.all([
      new Promise((res) => clientWeb.on('connect', res)),
      new Promise((res) => clientFlutter.on('connect', res)),
    ]);

    // 1. Verify clock:ping -> clock:pong on both clients (3 rapid pings)
    const run3Pings = (sock, simulatedSkewMs) =>
      new Promise((resolve) => {
        const offsets = [];
        const handler = (pong) => {
          const clientReceivedAt = Date.now() + simulatedSkewMs;
          const rtt = Math.max(0, clientReceivedAt - pong.clientSentAt);
          const estimatedServerNow = pong.serverTimeMs + rtt / 2;
          const offset = estimatedServerNow - clientReceivedAt;
          offsets.push(offset);
          if (offsets.length === 3) {
            sock.off('clock:pong', handler);
            offsets.sort((a, b) => a - b);
            resolve(Math.round(offsets[1]));
          }
        };
        sock.on('clock:pong', handler);
        for (let i = 0; i < 3; i++) {
          setTimeout(() => {
            sock.emit('clock:ping', { clientSentAt: Date.now() + simulatedSkewMs });
          }, i * 30);
        }
      });

    // Simulate Web clock +1800ms ahead, Flutter clock -2200ms behind (4s raw clock skew!)
    const [offsetWeb, offsetFlutter] = await Promise.all([
      run3Pings(clientWeb, +1800),
      run3Pings(clientFlutter, -2200),
    ]);

    assert.ok(Math.abs(offsetWeb - -1800) < 50, `Expected Web offset ~ -1800ms, got ${offsetWeb}`);
    assert.ok(Math.abs(offsetFlutter - +2200) < 50, `Expected Flutter offset ~ +2200ms, got ${offsetFlutter}`);

    // 2. Create private race and join both clients
    const race = raceManager.createPrivateRace({
      title: 'Sync Exact Start Test',
      targetDistance: 500,
      hostUserId: 'sync_host_1',
      requireApproval: false,
      hostParticipates: true,
    });

    raceManager.joinPrivateRace(race.code, 'sync_host_1', 'HostWeb', undefined, {
      ready: true,
      viaPin: true,
    });
    raceManager.joinPrivateRace(race.code, 'sync_guest_2', 'GuestFlutter', undefined, {
      ready: true,
      viaPin: true,
    });

    clientWeb.emit('join_race', { raceId: race.id, userId: 'sync_host_1' });
    clientFlutter.emit('join_race', { raceId: race.id, userId: 'sync_guest_2' });
    await new Promise((r) => setTimeout(r, 50));

    // Listen for COUNTDOWN and RUNNING events on both terminals
    let webCountdownPayload = null;
    let flutterCountdownPayload = null;
    let runningAtMs = null;

    const countdownDone = Promise.all([
      new Promise((res) => {
        clientWeb.on('race:status_change', (ev) => {
          if (ev.raceId === race.id && ev.status === 'COUNTDOWN' && !webCountdownPayload) {
            webCountdownPayload = ev;
            res();
          }
        });
      }),
      new Promise((res) => {
        clientFlutter.on('race:status_change', (ev) => {
          if (ev.raceId === race.id && ev.status === 'COUNTDOWN' && !flutterCountdownPayload) {
            flutterCountdownPayload = ev;
            res();
          }
        });
      }),
    ]);

    const runningDone = new Promise((res) => {
      clientWeb.on('race:status_change', (ev) => {
        if (ev.raceId === race.id && ev.status === 'RUNNING' && runningAtMs === null) {
          runningAtMs = Date.now();
          res(ev);
        }
      });
    });

    // Trigger 2-second countdown
    const startRes = raceManager.startOrResetPrivateRace(race.id, {
      hostUserId: 'sync_host_1',
      countdownSeconds: 2,
      isAdmin: true,
    });
    assert.ok(!('error' in startRes), `Unexpected start error: ${startRes.error}`);

    await countdownDone;

    // Both clients must receive the exact same authoritative startAtServerMs
    assert.equal(typeof webCountdownPayload.startAtServerMs, 'number');
    assert.equal(webCountdownPayload.startAtServerMs, flutterCountdownPayload.startAtServerMs);
    assert.equal(typeof webCountdownPayload.serverNowMs, 'number');

    const startAtServerMs = webCountdownPayload.startAtServerMs;

    // Compute synced remainingMs on both skewed clients at the exact same instant
    const trueNow = Date.now();
    const webSyncedNow = (trueNow + 1800) + offsetWeb;
    const flutterSyncedNow = (trueNow - 2200) + offsetFlutter;
    const deltaBetweenClientsMs = Math.abs(
      (startAtServerMs - webSyncedNow) - (startAtServerMs - flutterSyncedNow)
    );
    assert.ok(
      deltaBetweenClientsMs < 100,
      `Expected < 100ms sync delta between Web and Flutter, got ${deltaBetweenClientsMs}ms`
    );

    // 3. Reconnecting client via HTTP GET /api/v1/races/private/:id receives the exact same startAtServerMs
    const roomResp = await fetch(`${baseUrl}/api/v1/races/private/${encodeURIComponent(race.code)}`);
    assert.equal(roomResp.status, 200);
    const roomJson = await roomResp.json();
    assert.equal(roomJson.startAtServerMs, startAtServerMs);
    assert.equal(typeof roomJson.serverNowMs, 'number');

    // 4. Anti-false-start: telemetry sent BEFORE startAtServerMs must be ignored (dist = 0, status stays COUNTDOWN)
    const preStartBoost = await fetch(`${baseUrl}/api/v1/telemetry`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        raceId: race.id,
        userId: 'sync_host_1',
        userName: 'HostWeb',
        distance: 45,
        powerWatts: 250,
        strokeRate: 30,
        elapsedTime: 3,
      }),
    });
    assert.equal(preStartBoost.status, 200);
    assert.equal(race.status, 'COUNTDOWN', 'Race must NOT switch to RUNNING before startAtServerMs');

    // 5. Wait for exact server transition to RUNNING at startAtServerMs
    const runningEvent = await runningDone;
    assert.equal(race.status, 'RUNNING');
    assert.equal(runningEvent.startAtServerMs, startAtServerMs);
    const transitionErrorMs = Math.abs(runningAtMs - startAtServerMs);
    assert.ok(
      transitionErrorMs < 150,
      `Expected server RUNNING transition near startAtServerMs, delta was ${transitionErrorMs}ms`
    );
  } finally {
    if (clientWeb) clientWeb.disconnect();
    if (clientFlutter) clientFlutter.disconnect();
    await close();
  }
});

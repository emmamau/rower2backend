const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const express = require('express');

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

function createTestServer() {
  const app = express();
  app.use(express.json());
  initTelemetryRoutes(app);
  initRoomRoutes(app);
  const server = http.createServer(app);
  return new Promise((resolve) => {
    server.listen(0, '127.0.0.1', () => {
      const addr = server.address();
      resolve({
        server,
        baseUrl: `http://127.0.0.1:${addr.port}`,
        close: () =>
          new Promise((resClose) => {
            server.close(() => resClose());
          }),
      });
    });
  });
}

test('Scenario 1 & 2: Flutter + Web multi-terminal in same room, closing Web tab keeps kayak active until finish & in final ranking', async () => {
  const { baseUrl, close } = await createTestServer();
  const raceManager = RaceManager.getInstance();
  const socketGateway = SocketGateway.getInstance();

  try {
    const race = raceManager.createPrivateRace({
      title: 'Multi-Terminal Regatta',
      targetDistance: 500,
      hostUserId: 'player_multi_1',
      requireApproval: false,
    });

    // Simulate Flutter + Web sockets joined in the same room for player_multi_1
    raceManager.joinPrivateRace(race.code, 'player_multi_1', 'Alice', undefined, {
      ready: true,
      socketId: 'flutter_sock_1',
    });
    raceManager.joinPrivateRace(race.code, 'player_multi_1', 'Alice', undefined, {
      ready: true,
      socketId: 'web_sock_1',
    });
    socketGateway.bindSocketToRoomUser(race.id, 'player_multi_1', 'flutter_sock_1');
    socketGateway.bindSocketToRoomUser(race.id, 'player_multi_1', 'web_sock_1');

    // Second participant so race stays active
    raceManager.joinPrivateRace(race.code, 'player_multi_2', 'Bob', undefined, {
      ready: true,
      socketId: 'bob_sock_1',
    });

    race.status = 'RUNNING';
    race.startedAt = new Date(Date.now() - 2000);

    // Flutter sends active FTMS telemetry
    const res1 = await fetch(`${baseUrl}/api/v1/telemetry`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        raceId: race.id,
        userId: 'player_multi_1',
        source: 'ftms',
        clientId: 'flutter_sock_1',
        elapsedTime: 5,
        metrics: { distanceM: 25, powerWatts: 220, splitSec: 112, strokeRate: 28 },
      }),
    });
    assert.equal(res1.status, 200);
    const d1 = await res1.json();
    assert.equal(d1.accepted, true);
    assert.equal(d1.isReadOnlyViewer, false);
    assert.equal(d1.activeTelemetrySource, 'ftms');

    // Web tab closes & calls leaveRoom with its socketId (without forceAbandon)
    const leaveRes = await fetch(`${baseUrl}/api/rooms/${race.code}/leave`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        userId: 'player_multi_1',
        socketId: 'web_sock_1',
      }),
    });
    assert.equal(leaveRes.status, 200);
    const leaveData = await leaveRes.json();
    assert.equal(leaveData.success, true);
    assert.equal(leaveData.detachedOnly, true);
    assert.equal(race.participants.has('player_multi_1'), true);

    // Flutter continues rowing until finish
    const resFinish = await fetch(`${baseUrl}/api/v1/telemetry`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        raceId: race.id,
        userId: 'player_multi_1',
        source: 'ftms',
        clientId: 'flutter_sock_1',
        status: 'finished',
        elapsedTime: 110,
        metrics: { distanceM: 500, powerWatts: 230, splitSec: 110, strokeRate: 30 },
      }),
    });
    assert.equal(resFinish.status, 200);
    const dFin = await resFinish.json();
    assert.equal(dFin.accepted, true);
    assert.equal(dFin.isFinished, true);

    // Finish the race and verify player_multi_1 is in finalRanking
    await raceManager.finishPrivateRace(race, 'test_completed');
    assert.ok(Array.isArray(race.finalRanking));
    const aliceRank = race.finalRanking.find((r) => r.userId === 'player_multi_1');
    assert.ok(aliceRank, 'player_multi_1 must appear in finalRanking');
    assert.equal(aliceRank.rank, 1);

    raceManager.closePrivateRace(race.id, 'player_multi_1');
  } finally {
    await close();
  }
});

test('Scenario 3: Garmin watch has Priority 1 over Flutter FTMS and Web BLE without overwriting distance/watts', async () => {
  const { baseUrl, close } = await createTestServer();
  const raceManager = RaceManager.getInstance();

  try {
    const race = raceManager.createPrivateRace({
      title: 'Garmin Priority Room',
      targetDistance: 1000,
      hostUserId: 'player_garmin_1',
      requireApproval: false,
    });

    raceManager.joinPrivateRace(race.code, 'player_garmin_1', 'Charlie', undefined, { ready: true });
    race.status = 'RUNNING';
    race.startedAt = new Date(Date.now() - 2000);

    // 1. Garmin sends active telemetry
    const garminRes = await fetch(`${baseUrl}/api/v1/telemetry`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        raceId: race.id,
        userId: 'player_garmin_1',
        source: 'garmin',
        clientId: 'garmin_watch_99',
        elapsedTime: 10,
        metrics: { distanceM: 50, powerWatts: 250, splitSec: 108, strokeRate: 30 },
      }),
    });
    assert.equal(garminRes.status, 200);
    const gData = await garminRes.json();
    assert.equal(gData.accepted, true);
    assert.equal(gData.activeTelemetrySource, 'garmin');

    // 2. Flutter FTMS attempts to send conflicting/zero telemetry -> rejected as read-only viewer
    const flutterRes = await fetch(`${baseUrl}/api/v1/telemetry`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        raceId: race.id,
        userId: 'player_garmin_1',
        source: 'ftms',
        clientId: 'flutter_mobile_1',
        elapsedTime: 10,
        metrics: { distanceM: 0, powerWatts: 0, splitSec: 0, strokeRate: 0 },
      }),
    });
    assert.equal(flutterRes.status, 200);
    const fData = await flutterRes.json();
    assert.equal(fData.accepted, false);
    assert.equal(fData.isReadOnlyViewer, true);
    assert.equal(fData.activeTelemetrySource, 'garmin');

    // 3. Web BLE attempts to send conflicting telemetry -> also rejected as read-only viewer
    const webRes = await fetch(`${baseUrl}/api/v1/telemetry`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        raceId: race.id,
        userId: 'player_garmin_1',
        source: 'web_ble',
        clientId: 'web_tab_1',
        elapsedTime: 11,
        metrics: { distanceM: 12, powerWatts: 100, splitSec: 140, strokeRate: 20 },
      }),
    });
    assert.equal(webRes.status, 200);
    const wData = await webRes.json();
    assert.equal(wData.accepted, false);
    assert.equal(wData.isReadOnlyViewer, true);
    assert.equal(wData.activeTelemetrySource, 'garmin');

    // Verify participant distance was NOT overwritten by Web/Flutter
    const p = race.participants.get('player_garmin_1');
    assert.ok(p.exactDistance >= 40, `Expected Garmin distance preserved, got ${p.exactDistance}`);

    raceManager.closePrivateRace(race.id, 'player_garmin_1');
  } finally {
    await close();
  }
});

test('Scenario 4: Second FTMS client is locked out while first FTMS client is active, and progressed DNF player stays in finalRanking', async () => {
  const { baseUrl, close } = await createTestServer();
  const raceManager = RaceManager.getInstance();

  try {
    const race = raceManager.createPrivateRace({
      title: 'FTMS Lock & DNF Room',
      targetDistance: 1000,
      hostUserId: 'player_ftms_1',
      requireApproval: false,
    });

    raceManager.joinPrivateRace(race.code, 'player_ftms_1', 'Dana', undefined, { ready: true });
    raceManager.joinPrivateRace(race.code, 'player_ftms_2', 'Eve', undefined, { ready: true });
    race.status = 'RUNNING';
    race.startedAt = new Date(Date.now() - 2000);

    // First FTMS client locks source
    const resA = await fetch(`${baseUrl}/api/v1/telemetry`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        raceId: race.id,
        userId: 'player_ftms_1',
        source: 'ftms',
        clientId: 'flutter_primary',
        elapsedTime: 8,
        metrics: { distanceM: 40, powerWatts: 200, splitSec: 115, strokeRate: 26 },
      }),
    });
    assert.equal((await resA.json()).accepted, true);

    // Second FTMS client for same user is rejected as read-only
    const resB = await fetch(`${baseUrl}/api/v1/telemetry`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        raceId: race.id,
        userId: 'player_ftms_1',
        source: 'web_ble',
        clientId: 'web_secondary',
        elapsedTime: 8,
        metrics: { distanceM: 5, powerWatts: 90, splitSec: 150, strokeRate: 18 },
      }),
    });
    const dB = await resB.json();
    assert.equal(dB.accepted, false);
    assert.equal(dB.isReadOnlyViewer, true);

    // Dana explicitly abandons after progressing -> stays in finalRanking as DNF
    const abandonRes = await fetch(`${baseUrl}/api/rooms/${race.code}/leave`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        userId: 'player_ftms_1',
        forceAbandon: true,
      }),
    });
    assert.equal(abandonRes.status, 200);

    await raceManager.finishPrivateRace(race, 'test_completed');
    const danaRank = race.finalRanking.find((r) => r.userId === 'player_ftms_1');
    assert.ok(danaRank, 'Progressed DNF player must remain in finalRanking');
    assert.equal(danaRank.status, 'abandoned');
    assert.ok(danaRank.netDistance > 0, `Expected preserved distance > 0, got ${danaRank.netDistance}`);

    raceManager.closePrivateRace(race.id, 'player_ftms_1');
  } finally {
    await close();
  }
});

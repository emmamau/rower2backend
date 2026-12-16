const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const express = require('express');

const { RaceManager } = require('../dist/services/race-manager.service');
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
        baseUrl: `http://127.0.0.1:${addr.port}`,
        close: () => new Promise((resClose) => server.close(() => resClose())),
      });
    });
  });
}

test('FTMS telemetry via /api/v1/telemetry works without Garmin deviceToken and takes priority over Garmin', async () => {
  const { baseUrl, close } = await createTestServer();
  const raceManager = RaceManager.getInstance();
  const userId = 'ftms_priority_user_1';
  let raceId;

  try {
    const race = raceManager.createPrivateRace({
      title: 'FTMS Priority Test',
      targetDistance: 500,
      hostUserId: userId,
      hostUserName: 'FTMS_Tester',
      requireApproval: false,
      hostParticipates: true,
    });
    assert.ok(race, 'race should be created in RaceManager');
    raceId = race.id;
    race.status = 'RUNNING';
    race.startAtServerMs = Date.now() - 2000;

    // 1. Garmin packet arrives first
    const garminRes1 = await fetch(`${baseUrl}/api/v1/telemetry`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        raceId,
        userId,
        userName: 'FTMS_Tester',
        source: 'garmin',
        seq: 1,
        elapsedTime: 2,
        currentDistance: 10,
        instantPower: 150,
        strokeRate: 24,
        metrics: { distanceM: 10, powerWatts: 150, strokeRate: 24, splitSec: 130 },
      }),
    });
    assert.equal(garminRes1.status, 200);
    const garminBody1 = await garminRes1.json();
    assert.equal(garminBody1.isReadOnlyViewer, false);
    assert.equal(garminBody1.activeTelemetrySource, 'garmin');

    // 2. Player connects FTMS rower in Flutter (no deviceToken) -> FTMS takes priority over Garmin
    const ftmsRes = await fetch(`${baseUrl}/api/v1/telemetry`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        raceId,
        userId,
        userName: 'FTMS_Tester',
        source: 'ftms',
        clientId: 'flutter_client_1',
        seq: 2,
        elapsedTime: 4,
        currentDistance: 25,
        instantPower: 220,
        strokeRate: 28,
        metrics: { distanceM: 25, powerWatts: 220, strokeRate: 28, splitSec: 115 },
      }),
    });
    assert.equal(ftmsRes.status, 200);
    const ftmsBody = await ftmsRes.json();
    assert.equal(ftmsBody.isReadOnlyViewer, false);
    assert.equal(ftmsBody.activeTelemetrySource, 'ftms');
    assert.ok(
      ftmsBody.normDistM > garminBody1.normDistM,
      `Expected normDistM (${ftmsBody.normDistM}) > garminBody1.normDistM (${garminBody1.normDistM})`
    );

    // 3. Subsequent Garmin packet yields to active FTMS rower
    const garminRes2 = await fetch(`${baseUrl}/api/v1/telemetry`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        raceId,
        userId,
        userName: 'FTMS_Tester',
        source: 'garmin',
        seq: 3,
        elapsedTime: 5,
        currentDistance: 30,
        instantPower: 160,
        strokeRate: 24,
        metrics: { distanceM: 30, powerWatts: 160, strokeRate: 24, splitSec: 128 },
      }),
    });
    assert.equal(garminRes2.status, 200);
    const garminBody2 = await garminRes2.json();
    assert.equal(garminBody2.isReadOnlyViewer, true);
    assert.equal(garminBody2.activeTelemetrySource, 'ftms');
  } finally {
    if (raceId) {
      raceManager.closePrivateRace(raceId, userId);
    }
    await close();
  }
});

const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const express = require('express');

const { RaceManager } = require('../dist/services/race-manager.service');
const pairingService = require('../dist/services/pairing.service').default;
const userStore = require('../dist/services/user-store.service').default;
const initWatchRoutes = require('../dist/routes/watch.routes').default;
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
  initWatchRoutes(app);
  initRoomRoutes(app);
  initTelemetryRoutes(app);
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

test('GET /api/watch/active-private-room: detects open private room for paired watch, hides once joined or left/finished', async () => {
  const { baseUrl, close } = await createTestServer();
  const raceManager = RaceManager.getInstance();

  const userId = 'watch_auto_user_1';
  const deviceId = 'GARMIN_AUTO_DEV_1';

  await userStore.createUser({
    id: userId,
    login: userId,
    name: 'Emma Auto',
    email: 'emma_auto@example.com',
    passwordHash: 'hash',
    isSubscriber: true,
    subscriptionTier: 'club_elite',
  });

  const codeRes = await pairingService.createPairingCode(userId);
  const pairRes = await pairingService.pairDevice(codeRes.pairingCode, deviceId);
  assert.equal(pairRes.success, true);
  assert.ok(pairRes.deviceToken);
  const deviceToken = pairRes.deviceToken;

  try {
    // 1. No token -> hasPrivateRoom: false
    const resNoAuth = await fetch(`${baseUrl}/api/watch/active-private-room`);
    const dataNoAuth = await resNoAuth.json();
    assert.equal(resNoAuth.status, 200);
    assert.equal(dataNoAuth.hasPrivateRoom, false);

    // 2. Paired watch, no open private room -> hasPrivateRoom: false
    const resEmpty = await fetch(`${baseUrl}/api/watch/active-private-room`, {
      headers: { Authorization: `Bearer ${deviceToken}` },
    });
    const dataEmpty = await resEmpty.json();
    assert.equal(resEmpty.status, 200);
    assert.equal(dataEmpty.hasPrivateRoom, false);

    // 3. Create a private room and open it in openOnly mode (as Web/Flutter does)
    const created = raceManager.createPrivateRace({
      hostUserId: 'host_auto_organizer',
      title: 'Salon Auto Connect',
      targetDistance: 500,
      pinCode: '4321',
      requireApproval: false,
    });
    assert.ok(created);

    const openRes = await fetch(`${baseUrl}/api/rooms/join`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        code: created.code,
        userId,
        openOnly: true,
      }),
    });
    assert.equal(openRes.status, 200);

    // 4. Watch polls /api/watch/active-private-room -> detects room + PIN
    const resDetected = await fetch(`${baseUrl}/api/watch/active-private-room`, {
      headers: { Authorization: `Bearer ${deviceToken}` },
    });
    const dataDetected = await resDetected.json();
    assert.equal(resDetected.status, 200);
    assert.equal(dataDetected.hasPrivateRoom, true);
    assert.equal(dataDetected.roomId, created.id);
    assert.equal(dataDetected.pin, created.pinCode);
    assert.equal(dataDetected.roomName, 'Salon Auto Connect');
    assert.equal(dataDetected.distance, 500);

    // 5. Watch joins with 1-click using existing POST /api/rooms/join
    const watchJoinRes = await fetch(`${baseUrl}/api/rooms/join`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'x-garmin-signature': 'CIQ_OFFICIAL_ROWER_V1',
        Authorization: `Bearer ${deviceToken}`,
      },
      body: JSON.stringify({
        pin: dataDetected.pin,
        code: dataDetected.pin,
        userId,
        deviceToken,
      }),
    });
    const watchJoinData = await watchJoinRes.json();
    assert.equal(watchJoinRes.status, 200);
    assert.equal(watchJoinData.success, true);

    // 6. Now watch is engaged -> hasPrivateRoom becomes false
    const resAfterJoin = await fetch(`${baseUrl}/api/watch/active-private-room`, {
      headers: { Authorization: `Bearer ${deviceToken}` },
    });
    const dataAfterJoin = await resAfterJoin.json();
    assert.equal(resAfterJoin.status, 200);
    assert.equal(dataAfterJoin.hasPrivateRoom, false);

    // 7. User leaves room -> association cleaned
    const leaveRes = await fetch(`${baseUrl}/api/rooms/leave`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        code: created.id,
        userId,
      }),
    });
    assert.equal(leaveRes.status, 200);

    const resAfterLeave = await fetch(`${baseUrl}/api/watch/active-private-room`, {
      headers: { Authorization: `Bearer ${deviceToken}` },
    });
    const dataAfterLeave = await resAfterLeave.json();
    assert.equal(resAfterLeave.status, 200);
    assert.equal(dataAfterLeave.hasPrivateRoom, false);

    // 8. Re-open and finish race -> association cleaned on race end
    raceManager.setUserActivePrivateRoom([userId], created);
    await raceManager.finishRace(created.id, false, 'completed');

    const resAfterFinish = await fetch(`${baseUrl}/api/watch/active-private-room`, {
      headers: { Authorization: `Bearer ${deviceToken}` },
    });
    const dataAfterFinish = await resAfterFinish.json();
    assert.equal(resAfterFinish.status, 200);
    assert.equal(dataAfterFinish.hasPrivateRoom, false);

    // 9. Short room code (4-8 chars) opened WITHOUT pin or openOnly (e.g. mobile/web)
    //    must STILL be detectable by the paired watch (no false viaPin / watchEngaged).
    const shortRoom = raceManager.createPrivateRace({
      hostUserId: userId,
      title: 'Salon Montre Seule',
      targetDistance: 1000,
      pinCode: '9876',
      requireApproval: false,
    });
    assert.ok(shortRoom);

    const mobileJoinRes = await fetch(`${baseUrl}/api/rooms/join`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        code: shortRoom.code,
        userId,
      }),
    });
    assert.equal(mobileJoinRes.status, 200);

    const resShortDetected = await fetch(`${baseUrl}/api/watch/active-private-room`, {
      headers: { Authorization: `Bearer ${deviceToken}` },
    });
    const dataShortDetected = await resShortDetected.json();
    assert.equal(resShortDetected.status, 200);
    assert.equal(dataShortDetected.hasPrivateRoom, true);
    assert.equal(dataShortDetected.roomId, shortRoom.id);
    assert.equal(dataShortDetected.pin, shortRoom.pinCode);

    // 10. Web registerLane (POST /api/v1/races/private/:id/join with registerLane: true)
    //     keeps room visible for paired watch until the watch itself joins with its deviceToken.
    const webLaneRoom = raceManager.createPrivateRace({
      hostUserId: userId,
      title: 'Salon Web Ligne',
      targetDistance: 2000,
      pinCode: '5678',
      requireApproval: false,
    });
    assert.ok(webLaneRoom);

    const webLaneRes = await fetch(`${baseUrl}/api/v1/races/private/${webLaneRoom.code}/join`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        userId,
        userName: 'Emma Auto',
        registerLane: true,
      }),
    });
    assert.equal(webLaneRes.status, 200);

    const resWebLaneDetected = await fetch(`${baseUrl}/api/watch/active-private-room`, {
      headers: { Authorization: `Bearer ${deviceToken}` },
    });
    const dataWebLaneDetected = await resWebLaneDetected.json();
    assert.equal(resWebLaneDetected.status, 200);
    assert.equal(dataWebLaneDetected.hasPrivateRoom, true);
    assert.equal(dataWebLaneDetected.roomId, webLaneRoom.id);
    assert.equal(dataWebLaneDetected.pin, webLaneRoom.pinCode);

    // Le téléphone rejoint en transmettant le jeton de la montre : la montre doit toujours voir le salon
    const phoneJoinRes = await fetch(`${baseUrl}/api/rooms/join`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', 'x-client-platform': 'mobile' },
      body: JSON.stringify({ code: webLaneRoom.code, userId, deviceToken }),
    });
    assert.equal(phoneJoinRes.status, 200);

    const resAfterPhoneJoin = await fetch(`${baseUrl}/api/watch/active-private-room`, {
      headers: { Authorization: `Bearer ${deviceToken}` },
    });
    assert.equal((await resAfterPhoneJoin.json()).hasPrivateRoom, true);

    // Once the watch actually joins with its deviceToken, hasPrivateRoom turns false
    const watchJoinWebLaneRes = await fetch(`${baseUrl}/api/rooms/join`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'x-garmin-signature': 'CIQ_OFFICIAL_ROWER_V1',
        Authorization: `Bearer ${deviceToken}`,
      },
      body: JSON.stringify({
        pin: webLaneRoom.pinCode,
        code: webLaneRoom.pinCode,
        userId,
        deviceToken,
      }),
    });
    assert.equal(watchJoinWebLaneRes.status, 200);

    const resAfterWebLaneWatchJoin = await fetch(`${baseUrl}/api/watch/active-private-room`, {
      headers: { Authorization: `Bearer ${deviceToken}` },
    });
    const dataAfterWebLaneWatchJoin = await resAfterWebLaneWatchJoin.json();
    assert.equal(resAfterWebLaneWatchJoin.status, 200);
    assert.equal(dataAfterWebLaneWatchJoin.hasPrivateRoom, false);
  } finally {
    await close();
  }
});

const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const express = require('express');

const raceManager = require('../dist/services/race-manager.service').default;
const initRoomRoutes = require('../dist/routes/room.routes').default;
const initGarminRoutes = require('../dist/routes/garmin.routes').default;
const initSessionRoutes = require('../dist/routes/session.routes').default;
const initTelemetryRoutes = require('../dist/routes/telemetry.routes').default;
const userStore = require('../dist/services/user-store.service').default;
const socketGateway = require('../dist/websocket/socket.gateway').default;
const db = require('../dist/models').default;

test.before(async () => {
  await userStore.createUser({
    id: 'usr_multi_term',
    login: 'multi_term_player',
    name: 'MultiTermPlayer',
    isSubscriber: true,
  });
});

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
  initGarminRoutes(app);
  initSessionRoutes(app);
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

test('1. Entering PIN on watch makes race the immediate default race across terminals, and switching PIN to another race replaces it and frees previous lane', async () => {
  const { baseUrl, close } = await createTestServer();
  const capturedUpdates = [];
  const origBroadcastPrivate = socketGateway.broadcastPrivateRoomUpdate.bind(socketGateway);
  const origBroadcast = socketGateway.broadcast.bind(socketGateway);

  socketGateway.broadcastPrivateRoomUpdate = (raceId, data) => {
    capturedUpdates.push({ type: 'private_update', raceId, data });
    return origBroadcastPrivate(raceId, data);
  };
  socketGateway.broadcast = (event, data) => {
    capturedUpdates.push({ type: event, data });
    return origBroadcast(event, data);
  };

  try {
    // 1. Create two private races A and B
    const raceA = raceManager.createPrivateRace({
      title: 'Course A PIN',
      targetDistance: 2000,
      maxParticipants: 4,
      hostUserId: 'other_host_a',
      hostUserName: 'HostA',
    });

    const raceB = raceManager.createPrivateRace({
      title: 'Course B PIN',
      targetDistance: 1000,
      maxParticipants: 4,
      hostUserId: 'other_host_b',
      hostUserName: 'HostB',
    });

    // 2. Player enters Race A's PIN on their watch
    const claimARes = await fetch(`${baseUrl}/api/session/claim`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        code: raceA.pinCode,
        deviceId: 'GARMIN_MULTI_TERM_01',
        playerName: 'MultiTermPlayer',
      }),
    });
    assert.equal(claimARes.status, 200);
    const claimAData = await claimARes.json();
    assert.equal(claimAData.success, true);
    assert.equal(claimAData.roomId, raceA.id);
    const playerUserId = claimAData.userId;
    const deviceToken = claimAData.deviceToken;

    // 3. Both Terminal 1 (queried by userId) and Terminal 2 (queried by deviceToken) get Race A as default active race
    const term1ResA = await fetch(`${baseUrl}/api/v1/races/my-active?userId=${encodeURIComponent(playerUserId)}`);
    const term1DataA = await term1ResA.json();
    assert.ok(term1DataA.activeRoom, 'Terminal 1 must receive Race A as activeRoom');
    assert.equal(term1DataA.activeRoom.race.id, raceA.id);
    assert.equal(term1DataA.activeRoom.isDefaultRace, true);
    assert.equal(term1DataA.activeRoom.isPinValidatedOnWatch, true);
    assert.equal(term1DataA.activeRoom.isAwaitingWatchPin, false);
    assert.equal(term1DataA.activeRoom.hasPlayerJoinedWaterLane, true);

    const term2ResA = await fetch(`${baseUrl}/api/v1/races/my-active?deviceToken=${encodeURIComponent(deviceToken)}`);
    const term2DataA = await term2ResA.json();
    assert.ok(term2DataA.activeRoom, 'Terminal 2 must receive Race A as activeRoom');
    assert.equal(term2DataA.activeRoom.race.id, raceA.id);

    // 4. Player now enters Race B's PIN on the same watch while Race A is still in LOBBY
    const claimBRes = await fetch(`${baseUrl}/api/session/claim`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        code: raceB.pinCode,
        deviceId: 'GARMIN_MULTI_TERM_01',
        playerName: 'MultiTermPlayer',
      }),
    });
    assert.equal(claimBRes.status, 200);
    const claimBData = await claimBRes.json();
    assert.equal(claimBData.success, true);
    assert.equal(claimBData.roomId, raceB.id);

    // 5. Race A's lane for this player must be freed automatically
    assert.equal(
      raceA.participants.has(playerUserId),
      false,
      'Player lane in unstarted Race A must be freed when entering Race B PIN'
    );

    // 6. All terminals now immediately get Race B as the default race
    const term1ResB = await fetch(`${baseUrl}/api/v1/races/my-active?userId=${encodeURIComponent(claimBData.userId)}`);
    const term1DataB = await term1ResB.json();
    assert.ok(term1DataB.activeRoom, 'Terminal 1 must now receive Race B as activeRoom');
    assert.equal(term1DataB.activeRoom.race.id, raceB.id);
    assert.equal(term1DataB.activeRoom.isPinValidatedOnWatch, true);

    const term2ResB = await fetch(`${baseUrl}/api/v1/races/my-active?deviceToken=${encodeURIComponent(claimBData.deviceToken)}`);
    const term2DataB = await term2ResB.json();
    assert.ok(term2DataB.activeRoom, 'Terminal 2 must now receive Race B as activeRoom');
    assert.equal(term2DataB.activeRoom.race.id, raceB.id);

    // 7. When player leaves Race B from one terminal, PARTICIPANT_LEFT is broadcast with userId & deviceToken and activeRoom becomes null on all terminals
    capturedUpdates.length = 0;
    const leaveRes = await fetch(`${baseUrl}/api/rooms/leave`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        code: raceB.id,
        userId: claimBData.userId,
      }),
    });
    assert.equal(leaveRes.status, 200);

    const leftBroadcast = capturedUpdates.find(
      (u) => u.type === 'private_update' && u.raceId === raceB.id && u.data?.type === 'PARTICIPANT_LEFT'
    );
    assert.ok(leftBroadcast, 'PARTICIPANT_LEFT WebSocket event must be broadcast to sync all terminals');
    assert.equal(leftBroadcast.data.userId, claimBData.userId);
    assert.equal(leftBroadcast.data.deviceToken, claimBData.deviceToken);

    const term1AfterLeave = await (await fetch(`${baseUrl}/api/v1/races/my-active?userId=${encodeURIComponent(claimBData.userId)}`)).json();
    const term2AfterLeave = await (await fetch(`${baseUrl}/api/v1/races/my-active?deviceToken=${encodeURIComponent(claimBData.deviceToken)}`)).json();
    assert.equal(term1AfterLeave.activeRoom, null, 'Terminal 1 must return to default public race (activeRoom: null)');
    assert.equal(term2AfterLeave.activeRoom, null, 'Terminal 2 must return to default public race (activeRoom: null)');
  } finally {
    socketGateway.broadcastPrivateRoomUpdate = origBroadcastPrivate;
    socketGateway.broadcast = origBroadcast;
    await close();
  }
});

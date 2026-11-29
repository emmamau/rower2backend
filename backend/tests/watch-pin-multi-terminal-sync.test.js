const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const express = require('express');

const raceManager = require('../dist/services/race-manager.service').default;
const initRoomRoutes = require('../dist/routes/room.routes').default;
const initGarminRoutes = require('../dist/routes/garmin.routes').default;
const initSessionRoutes = require('../dist/routes/session.routes').default;
const initTelemetryRoutes = require('../dist/routes/telemetry.routes').default;
const initRaceRoutes = require('../dist/routes/race.routes').default;
const pairingService = require('../dist/services/pairing.service').default;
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
  await userStore.createUser({
    id: 'usr_host_multi',
    login: 'HostMulti',
    name: 'HostMulti',
    isSubscriber: true,
  });
  await userStore.createUser({
    id: 'usr_player2_multi',
    login: 'Player2Multi',
    name: 'Player2Multi',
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
  initRaceRoutes(app);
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

test('2. Multiplayer room with requireApproval=true: kayaks engaged via watch PIN stay persisted in participants and leaderboard across 12s HTTP polls', async () => {
  const { baseUrl, close } = await createTestServer();
  try {
    // 1. Host creates a multiplayer private race (requireApproval defaults to true in multi mode)
    const multiRace = raceManager.createPrivateRace({
      title: 'Régate Multi PIN Persistence',
      targetDistance: 2000,
      maxParticipants: 4,
      gameMode: 'multi',
      hostUserId: 'HostMulti',
      hostUserName: 'HostMulti',
      requireApproval: true,
    });
    assert.equal(multiRace.requireApproval, true, 'Multiplayer room defaults to requireApproval=true');

    // 2. Host enters the room PIN on Watch 1 (with lowercase userId to also verify case-insensitive host seat resolution)
    const hostPair = await pairingService.pairDeviceDirectly('hostmulti', 'GARMIN_HOST_MULTI_01');
    const hostJoinRes = await fetch(`${baseUrl}/api/rooms/join`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        code: multiRace.pinCode,
        deviceToken: hostPair.deviceToken,
      }),
    });
    assert.equal(hostJoinRes.status, 200);
    const hostJoinData = await hostJoinRes.json();
    assert.equal(hostJoinData.success, true);
    assert.equal(hostJoinData.lane, 1, 'Host must be placed on Lane 1 (reusing initial PENDING_PIN seat)');
    assert.ok(!hostJoinData.pending, 'Host PIN entry must never be pending');

    // 3. Player 2 (paired watch) enters the room PIN via /api/rooms/join
    const p2Pair = await pairingService.pairDeviceDirectly('Player2Multi', 'GARMIN_P2_MULTI_02');
    const p2JoinRes = await fetch(`${baseUrl}/api/rooms/join`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        code: multiRace.pinCode,
        deviceToken: p2Pair.deviceToken,
      }),
    });
    assert.equal(p2JoinRes.status, 200);
    const p2JoinData = await p2JoinRes.json();
    assert.equal(p2JoinData.success, true);
    assert.equal(p2JoinData.lane, 2, 'Player 2 must be assigned Lane 2');
    assert.ok(!p2JoinData.pending, 'Player 2 joining with valid room PIN must bypass approval queue');

    // 4. Player 3 (guest watch) enters the room PIN via /api/session/claim
    const p3ClaimRes = await fetch(`${baseUrl}/api/session/claim`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        code: multiRace.pinCode,
        deviceId: 'GARMIN_P3_MULTI_03',
        playerName: 'Guest3Multi',
      }),
    });
    assert.equal(p3ClaimRes.status, 200);
    const p3ClaimData = await p3ClaimRes.json();
    assert.equal(p3ClaimData.success, true);
    assert.equal(p3ClaimData.lane, 3, 'Player 3 must be assigned Lane 3');

    // 5. Simulate the 10-15s HTTP safety sync polls: GET /api/v1/races/private/:code and GET /api/races/:id/leaderboard
    const roomPollRes = await fetch(`${baseUrl}/api/v1/races/private/${encodeURIComponent(multiRace.code)}`);
    assert.equal(roomPollRes.status, 200);
    const roomPollData = await roomPollRes.json();
    const roomParts = roomPollData.race.participants || [];
    assert.equal(roomParts.length, 3, 'All 3 players must be present in race.participants (none trapped in pendingParticipants)');
    assert.equal((roomPollData.race.pendingParticipants || []).length, 0, 'pendingParticipants must be empty for PIN holders');

    for (const expectedLane of [1, 2, 3]) {
      const p = roomParts.find((x) => Number(x.lane) === expectedLane);
      assert.ok(p, `Participant on lane ${expectedLane} must exist in GET /api/v1/races/private/:code`);
      assert.equal(p.pinValidated, true, `Participant on lane ${expectedLane} must have pinValidated=true`);
      assert.notEqual(p.connectionState, 'PENDING_PIN', `Participant on lane ${expectedLane} must not be PENDING_PIN`);
    }

    const lbPollRes = await fetch(`${baseUrl}/api/races/${encodeURIComponent(multiRace.id)}/leaderboard`);
    assert.equal(lbPollRes.status, 200);
    const lbPollData = await lbPollRes.json();
    const lbList = lbPollData.leaderboard || [];
    assert.equal(lbList.length, 3, 'GET /api/races/:id/leaderboard must return all 3 engaged kayaks');

    for (const item of lbList) {
      const matchingPart = roomParts.find((p) => p.userId.toLowerCase() === item.userId.toLowerCase());
      assert.ok(matchingPart, `Leaderboard racer ${item.userId} must match a validated participant in roomParts so the 12s poll never filters it out`);
      assert.equal(matchingPart.pinValidated, true);
    }
  } finally {
    await close();
  }
});

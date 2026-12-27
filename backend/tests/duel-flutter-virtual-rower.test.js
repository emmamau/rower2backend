const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const express = require('express');

const initTelemetryRoutes = require('../dist/routes/telemetry.routes').default;
const initRaceRoutes = require('../dist/routes/race.routes').default;
const initRoomRoutes = require('../dist/routes/room.routes').default;
const initSessionRoutes = require('../dist/routes/session.routes').default;
const userStore = require('../dist/services/user-store.service').default;
const pairingService = require('../dist/services/pairing.service').default;
const raceManager = require('../dist/services/race-manager.service').default;
const platformSettingsService = require('../dist/services/platform-settings.service').default;
const JwtService = require('../dist/services/jwt.service').default;

function createTestServer() {
  const app = express();
  app.use(express.json());
  initTelemetryRoutes(app);
  initRaceRoutes(app);
  initRoomRoutes(app);
  initSessionRoutes(app);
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

async function seedTesterUser({ id, login, name, isTester = true }) {
  await userStore.createUser({
    id,
    login,
    name,
    email: `${login.toLowerCase()}@test.local`,
    passwordHash: 'hash',
    isSubscriber: true,
    subscriptionTier: 'club',
    isAdmin: false,
    isTester,
  });
  return JwtService.sign({ userId: id, login, role: 'USER' });
}

test('Duel 1v1 + Flutter Mode Test: legacy guest_cockpit deviceToken + valid JWT advances kayak and never returns 403', async () => {
  const { baseUrl, close } = await createTestServer();
  const prevTestMode = platformSettingsService.isTestModeEnabled();
  await platformSettingsService.setTestModeEnabled(true);

  try {
    const ts = Date.now();
    const hostId = `usr_duel_host_${ts}`;
    const hostLogin = `HostDuel_${ts}`;
    const challengerId = `usr_duel_flutter_${ts}`;
    const challengerLogin = `FlutterTester_${ts}`;

    const hostJwt = await seedTesterUser({ id: hostId, login: hostLogin, name: hostLogin, isTester: true });
    const flutterJwt = await seedTesterUser({ id: challengerId, login: challengerLogin, name: challengerLogin, isTester: true });

    // 1. Créer un salon duel 1v1 (2 joueurs humains, exactement comme duel.service.ts)
    const createdRace = raceManager.createPrivateRace({
      title: `Duel 1v1 ${ts}`,
      targetDistance: 2000,
      maxParticipants: 2,
      hostUserId: hostId,
      hostUserName: hostLogin,
      startMode: 'manual',
      requireApproval: false,
      isDuel1v1: true,
      gameMode: 'duel_1v1',
      hostParticipates: true,
    });
    const raceId = createdRace.id;
    const roomCode = createdRace.code;

    // 2. Simuler un ancien deviceToken Flutter auto-provisionné en guest_cockpit (guest_xxxxx)
    const legacyGuestPairing = await pairingService.pairGuestDirect(
      `guest_legacy_${ts}`,
      `dev_flutter_${ts}`,
      { guestName: challengerLogin, userName: challengerLogin }
    );
    const legacyGuestDeviceToken = legacyGuestPairing.deviceToken;

    // 3. Le joueur Flutter rejoint le duel via POST /api/rooms/join avec JWT + legacy guest deviceToken
    const joinRes = await fetch(`${baseUrl}/api/rooms/join`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: `Bearer ${flutterJwt}`,
        'X-Device-Token': legacyGuestDeviceToken,
        'x-device-id': `dev_flutter_${ts}`,
      },
      body: JSON.stringify({
        code: roomCode,
        userId: challengerId,
        userName: challengerLogin,
        deviceToken: legacyGuestDeviceToken,
        openOnly: false,
        ready: false,
      }),
    });
    assert.equal(joinRes.status, 200, 'Flutter joinRoom must succeed');
    const joined = await joinRes.json();
    assert.equal(joined.userId, challengerId, 'joinRoom must preserve authenticated JWT userId and never downgrade to guest_*');

    // 4. Démarrer la course en RUNNING
    const race = raceManager.getRaceById(raceId);
    assert.ok(race, 'Duel race must exist');
    assert.ok(race.participants.has(challengerId), 'Participant map must keep authenticated challengerId');
    assert.equal(race.participants.has(`guest_legacy_${ts}`), false, 'Participant map must not contain legacy guest_* id');

    const startMs = Date.now() - 2000;
    race.status = 'RUNNING';
    race.startedAt = new Date(startMs);
    race.startAtServerMs = startMs;

    // 5. Envoyer la télémétrie FTMS simulée (Mode Test) comme Flutter : Authorization: Bearer <JWT> + body.deviceToken
    const t1 = await fetch(`${baseUrl}/api/v1/telemetry`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: `Bearer ${flutterJwt}`,
        'x-device-id': `dev_flutter_${ts}`,
      },
      body: JSON.stringify({
        raceId,
        userId: challengerId,
        userName: challengerLogin,
        raceMode: 'race',
        status: 'in_progress',
        targetDistance: 2000,
        seq: 1,
        timestamp: Date.now(),
        elapsedTime: 2,
        elapsedTimeMs: 2000,
        currentDistance: 12,
        instantPower: 220,
        instantPace: 117,
        strokeRate: 28,
        spm: 28,
        deviceToken: legacyGuestDeviceToken,
        deviceId: `dev_flutter_${ts}`,
        source: 'simulator',
        clientId: `sock_flutter_${ts}`,
        isSimulated: true,
        metrics: { distanceM: 12, splitSec: 117, powerWatts: 220, strokeRate: 28, spm: 28, heartRate: 145 },
      }),
    });
    assert.equal(t1.status, 200, 'Simulated FTMS telemetry packet #1 must return 200 (not 403 not_engaged / NOT_A_TESTER)');
    const d1 = await t1.json();
    assert.notEqual(d1.accepted, false, 'Packet #1 must be accepted');
    assert.ok((d1.normDistM || 0) > 0, `Expected normDistM > 0 after packet #1, got ${d1.normDistM}`);

    const t2 = await fetch(`${baseUrl}/api/v1/telemetry`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: `Bearer ${flutterJwt}`,
        'x-device-id': `dev_flutter_${ts}`,
      },
      body: JSON.stringify({
        raceId,
        userId: challengerId,
        userName: challengerLogin,
        raceMode: 'race',
        status: 'in_progress',
        targetDistance: 2000,
        seq: 2,
        timestamp: Date.now() + 1000,
        elapsedTime: 4,
        elapsedTimeMs: 4000,
        currentDistance: 24,
        instantPower: 220,
        instantPace: 117,
        strokeRate: 28,
        spm: 28,
        deviceToken: legacyGuestDeviceToken,
        deviceId: `dev_flutter_${ts}`,
        source: 'simulator',
        clientId: `sock_flutter_${ts}`,
        isSimulated: true,
        metrics: { distanceM: 24, splitSec: 117, powerWatts: 220, strokeRate: 28, spm: 28, heartRate: 148 },
      }),
    });
    assert.equal(t2.status, 200);
    const d2 = await t2.json();
    assert.ok((d2.normDistM || 0) > (d1.normDistM || 0), 'Kayak distance must keep advancing on server');

    const participant = race.participants.get(challengerId);
    assert.ok((participant?.exactDistance || 0) > 0, 'Participant exactDistance must advance on server');
    assert.ok((participant?.lastRowedAtMs || 0) > startMs, 'Participant lastRowedAtMs must be refreshed so inactivity watchdog never abandons player');

    const lbRes = await fetch(`${baseUrl}/api/races/${raceId}/leaderboard`);
    assert.equal(lbRes.status, 200);
    const lbData = await lbRes.json();
    const list = lbData.leaderboard || lbData;
    const myRow = list.find((r) => r.userId === challengerId);
    assert.ok(myRow, 'Flutter player must appear in duel leaderboard under canonical userId');
    const rowDist = Number(myRow.netDistance ?? myRow.dist ?? myRow.exactDist ?? 0);
    assert.ok(rowDist > 0, `Leaderboard kayak distance must be > 0, got ${rowDist}`);
  } finally {
    await platformSettingsService.setTestModeEnabled(prevTestMode);
    await close();
  }
});

test('Duel 1v1 + Flutter Mode Test: Garmin-paired deviceToken (keyed by login) + JWT (keyed by usr_id) stays unified and advances', async () => {
  const { baseUrl, close } = await createTestServer();
  const prevTestMode = platformSettingsService.isTestModeEnabled();
  await platformSettingsService.setTestModeEnabled(true);

  try {
    const ts = Date.now() + 1;
    const hostId = `usr_duel_host2_${ts}`;
    const hostLogin = `HostDuel2_${ts}`;
    const playerId = `usr_duel_garmin_${ts}`;
    const playerLogin = `GarminTester_${ts}`;

    const hostJwt = await seedTesterUser({ id: hostId, login: hostLogin, name: hostLogin, isTester: true });
    const playerJwt = await seedTesterUser({ id: playerId, login: playerLogin, name: playerLogin, isTester: true });

    const createdRace = raceManager.createPrivateRace({
      title: `Duel 1v1 Garmin ${ts}`,
      targetDistance: 2000,
      maxParticipants: 2,
      hostUserId: hostId,
      hostUserName: hostLogin,
      startMode: 'manual',
      requireApproval: false,
      isDuel1v1: true,
      gameMode: 'duel_1v1',
      hostParticipates: true,
    });
    const raceId = createdRace.id;

    // Appairage Garmin existant indexé par login (comme pairingService.pairDevice le produit)
    const paired = await pairingService.pairDeviceDirectly(playerLogin, `GARMIN_WATCH_${ts}`);

    const joinRes = await fetch(`${baseUrl}/api/rooms/join`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: `Bearer ${playerJwt}`,
        'X-Device-Token': paired.deviceToken,
      },
      body: JSON.stringify({
        code: createdRace.code,
        userId: playerId,
        userName: playerLogin,
        deviceToken: paired.deviceToken,
        openOnly: false,
        ready: false,
      }),
    });
    assert.equal(joinRes.status, 200);
    const joined = await joinRes.json();
    assert.equal(joined.userId, playerId, 'Same-account Garmin pairing must preserve JWT userId in duel');

    const race = raceManager.getRaceById(raceId);
    const startMs = Date.now() - 2000;
    race.status = 'RUNNING';
    race.startedAt = new Date(startMs);
    race.startAtServerMs = startMs;

    const telemRes = await fetch(`${baseUrl}/api/v1/telemetry`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: `Bearer ${playerJwt}`,
      },
      body: JSON.stringify({
        raceId,
        userId: playerId,
        userName: playerLogin,
        seq: 1,
        elapsedTime: 2,
        elapsedTimeMs: 2000,
        currentDistance: 10,
        instantPower: 210,
        instantPace: 119,
        strokeRate: 26,
        deviceToken: paired.deviceToken,
        source: 'simulator',
        clientId: `sock_flutter2_${ts}`,
        isSimulated: true,
      }),
    });
    assert.equal(telemRes.status, 200);
    const telem = await telemRes.json();
    assert.ok((telem.normDistM || 0) > 0, 'Simulated telemetry with Garmin-paired login token must advance');
  } finally {
    await platformSettingsService.setTestModeEnabled(prevTestMode);
    await close();
  }
});

test('Security & Session Code: non-tester is still rejected with 403 NOT_A_TESTER, and /api/session/code honors JWT', async () => {
  const { baseUrl, close } = await createTestServer();
  const prevTestMode = platformSettingsService.isTestModeEnabled();
  await platformSettingsService.setTestModeEnabled(true);

  try {
    const ts = Date.now() + 2;
    const nonTesterId = `usr_nontester_${ts}`;
    const nonTesterLogin = `NonTester_${ts}`;
    const nonTesterJwt = await seedTesterUser({
      id: nonTesterId,
      login: nonTesterLogin,
      name: nonTesterLogin,
      isTester: false,
    });

    // POST /api/session/code avec JWT doit automatiquement lier au compte membre (jamais guest_cockpit)
    const codeRes = await fetch(`${baseUrl}/api/session/code`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: `Bearer ${nonTesterJwt}`,
      },
      body: JSON.stringify({ type: 'guest_cockpit', playerName: nonTesterLogin }),
    });
    assert.equal(codeRes.status, 200);
    const codeData = await codeRes.json();
    assert.equal(codeData.userId, nonTesterId, '/api/session/code must extract userId from Bearer JWT');
    assert.equal(codeData.type, 'account_link');

    // Un compte non-testeur reste strictement bloqué en 403 NOT_A_TESTER en mode simulé
    const race = raceManager.createPrivateRace({
      title: `Duel 1v1 NonTester ${ts}`,
      targetDistance: 2000,
      maxParticipants: 2,
      hostUserId: nonTesterId,
      hostUserName: nonTesterLogin,
      startMode: 'manual',
      requireApproval: false,
      isDuel1v1: true,
      gameMode: 'duel_1v1',
      hostParticipates: true,
    });
    race.status = 'RUNNING';
    race.startedAt = new Date(Date.now() - 1000);
    race.startAtServerMs = Date.now() - 1000;

    const telemRes = await fetch(`${baseUrl}/api/v1/telemetry`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${nonTesterJwt}` },
      body: JSON.stringify({
        raceId: race.id,
        userId: nonTesterId,
        seq: 1,
        elapsedTime: 2,
        elapsedTimeMs: 2000,
        currentDistance: 10,
        instantPower: 200,
        strokeRate: 25,
        source: 'simulator',
        isSimulated: true,
      }),
    });
    assert.equal(telemRes.status, 403);
    const body = await telemRes.json();
    assert.equal(body.error, 'NOT_A_TESTER');
  } finally {
    await platformSettingsService.setTestModeEnabled(prevTestMode);
    await close();
  }
});

test('Duel 1v1 invariants: /api/rooms/join hides 24h lobbyEndsAt, /status honors JWT over guest deviceToken, elapsedTimeMs=0 never freezes kayak, and stale opponent deviceToken cannot hijack JWT telemetry', async () => {
  const { baseUrl, close } = await createTestServer();
  const prevTestMode = platformSettingsService.isTestModeEnabled();
  await platformSettingsService.setTestModeEnabled(true);

  try {
    const ts = Date.now() + 3;
    const hostId = `usr_duel_host3_${ts}`;
    const hostLogin = `HostDuel3_${ts}`;
    const p2Id = `usr_duel_p2_${ts}`;
    const p2Login = `FlutterP2_${ts}`;

    await seedTesterUser({ id: hostId, login: hostLogin, name: hostLogin, isTester: true });
    const p2Jwt = await seedTesterUser({ id: p2Id, login: p2Login, name: p2Login, isTester: true });

    const race = raceManager.createPrivateRace({
      title: `Duel 1v1 Deep Fix ${ts}`,
      targetDistance: 2000,
      maxParticipants: 2,
      hostUserId: hostId,
      hostUserName: hostLogin,
      startMode: 'manual',
      requireApproval: false,
      isDuel1v1: true,
      gameMode: 'duel_1v1',
      hostParticipates: true,
    });

    const guestPairing = await pairingService.pairGuestDirect(
      `guest_status_${ts}`,
      `dev_p2_${ts}`,
      { guestName: p2Login, userName: p2Login }
    );
    const hostPairing = await pairingService.pairDeviceDirectly(hostId, `WATCH_HOST_${ts}`);

    // 1. /api/rooms/join on manual duel must NOT leak 24h lobbyEndsAt and must expose waitingForHost=true, autoStart=false
    const joinRes = await fetch(`${baseUrl}/api/rooms/join`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: `Bearer ${p2Jwt}`,
        'X-Device-Token': guestPairing.deviceToken,
      },
      body: JSON.stringify({
        code: race.code,
        userId: p2Id,
        userName: p2Login,
        deviceToken: guestPairing.deviceToken,
        ready: false,
      }),
    });
    assert.equal(joinRes.status, 200);
    const joinData = await joinRes.json();
    assert.equal(joinData.userId, p2Id);
    assert.equal(joinData.waitingForHost, true, 'Manual duel joinRoom must expose waitingForHost=true');
    assert.equal(joinData.autoStart, false, 'Manual duel joinRoom must expose autoStart=false');
    assert.equal(joinData.lobbyEndsAt, undefined, 'Manual duel joinRoom must never leak +24h lobbyEndsAt');
    assert.equal(joinData.startAtServerMs, undefined, 'Manual duel joinRoom must not expose startAtServerMs while waiting');

    // 2. /api/rooms/:roomId/status with JWT + legacy guest deviceToken must NOT fail with 403
    const statusRes = await fetch(`${baseUrl}/api/rooms/${race.id}/status`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: `Bearer ${p2Jwt}`,
        'X-Device-Token': guestPairing.deviceToken,
      },
      body: JSON.stringify({
        ready: true,
        userId: p2Id,
        deviceToken: guestPairing.deviceToken,
      }),
    });
    assert.equal(statusRes.status, 200, '/api/rooms/:roomId/status must honor JWT over legacy guest deviceToken');
    const statusData = await statusRes.json();
    assert.equal(statusData.userId, p2Id);
    assert.equal(statusData.lobbyEndsAt, undefined, 'Manual duel /status must not leak +24h lobbyEndsAt while in LOBBY');

    // 3. Start race and send packets with elapsedTimeMs=0 + stale host deviceToken -> must credit p2Id AND advance distance
    const startMs = Date.now() - 3000;
    race.status = 'RUNNING';
    race.startedAt = new Date(startMs);
    race.startAtServerMs = startMs;

    const p1 = await fetch(`${baseUrl}/api/v1/telemetry`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: `Bearer ${p2Jwt}`,
      },
      body: JSON.stringify({
        raceId: race.id,
        userId: p2Id,
        userName: p2Login,
        seq: 1,
        elapsedTime: 0,
        elapsedTimeMs: 0,
        currentDistance: 10,
        instantPower: 220,
        instantPace: 117,
        strokeRate: 26,
        deviceToken: hostPairing.deviceToken,
        source: 'simulator',
        clientId: `sock_p2_${ts}`,
        isSimulated: true,
      }),
    });
    assert.equal(p1.status, 200);
    const d1 = await p1.json();
    assert.ok((d1.normDistM || 0) > 0, `First packet with elapsedTimeMs=0 must advance, got ${d1.normDistM}`);

    // Wait 120ms so wallDelta > 0.05s, then send second packet also with elapsedTimeMs=0
    await new Promise((r) => setTimeout(r, 150));
    const p2 = await fetch(`${baseUrl}/api/v1/telemetry`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: `Bearer ${p2Jwt}`,
      },
      body: JSON.stringify({
        raceId: race.id,
        userId: p2Id,
        userName: p2Login,
        seq: 2,
        elapsedTime: 0,
        elapsedTimeMs: 0,
        currentDistance: 20,
        instantPower: 220,
        instantPace: 117,
        strokeRate: 26,
        deviceToken: hostPairing.deviceToken,
        source: 'simulator',
        clientId: `sock_p2_${ts}`,
        isSimulated: true,
      }),
    });
    assert.equal(p2.status, 200);
    const d2 = await p2.json();
    const p2Part = race.participants.get(p2Id);
    const hostPart = race.participants.get(hostId);
    assert.ok(
      (p2Part?.exactDistance || 0) > (d1.normDistM || 0) - 0.5 && (p2Part?.exactDistance || 0) > 2,
      `p2 exactDistance must keep advancing even when elapsedTimeMs=0, got ${p2Part?.exactDistance}`
    );
    assert.equal(
      hostPart?.exactDistance || 0,
      0,
      'Host kayak must NOT be hijacked by p2 sending stale host deviceToken alongside p2 JWT'
    );
  } finally {
    await platformSettingsService.setTestModeEnabled(prevTestMode);
    await close();
  }
});

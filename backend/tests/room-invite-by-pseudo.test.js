const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const express = require('express');

const initTelemetryRoutes = require('../dist/routes/telemetry.routes').default;
const initRoomRoutes = require('../dist/routes/room.routes').default;
const initUserRoutes = require('../dist/routes/user.routes').default;
const db = require('../dist/models').default;
const emailService = require('../dist/services/email.service').default;
const pushNotificationService = require('../dist/services/push-notification.service').default;
const socketGateway = require('../dist/websocket/socket.gateway').default;
const { RaceManager } = require('../dist/services/race-manager.service');
const userStore = require('../dist/services/user-store.service').default;
const JwtService = require('../dist/services/jwt.service').default;

const raceManager = RaceManager.getInstance();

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
  initUserRoutes(app);
  const server = http.createServer(app);
  return new Promise((resolve) => {
    server.listen(0, '127.0.0.1', () => {
      const addr = server.address();
      resolve({
        server,
        baseUrl: `http://127.0.0.1:${addr.port}`,
        close: () => new Promise((resClose) => server.close(() => resClose())),
      });
    });
  });
}

function seedUser(overrides) {
  const now = new Date();
  const user = {
    id: overrides.id,
    login: overrides.login || overrides.id,
    name: overrides.name || overrides.login || overrides.id,
    email: overrides.email,
    country: overrides.country || 'France',
    language: overrides.language || 'fr',
    isSubscriber: Boolean(overrides.isSubscriber),
    subscriptionTier: overrides.subscriptionTier || 'free',
    subscriptionStatus: overrides.isSubscriber ? 'active' : 'none',
    isConfirmed: true,
    totalRaces: 0,
    totalWins: 0,
    podiums: 0,
    points: overrides.points || 0,
    currentLeague: overrides.currentLeague || 'BRONZE',
    bestRank: 0,
    lastRank: 0,
    isAdmin: Boolean(overrides.isAdmin),
    isRevoked: Boolean(overrides.isRevoked),
    createdAt: now,
    updatedAt: now,
  };
  userStore.cacheUser(user);
  return user;
}

test('1. GET /api/users/search requires auth and never exposes email', async () => {
  const { baseUrl, close } = await createTestServer();
  const suffix = Date.now().toString(36);
  const host = seedUser({
    id: `host_srch_${suffix}`,
    login: `HostSearch_${suffix}`,
    name: `Host Search ${suffix}`,
    email: `host_${suffix}@example.com`,
    isSubscriber: true,
    subscriptionTier: 'club_elite',
  });
  const target = seedUser({
    id: `rower_srch_${suffix}`,
    login: `AlphaRower_${suffix}`,
    name: `Alpha Display ${suffix}`,
    email: `secret_alpha_${suffix}@example.com`,
    currentLeague: 'GOLD',
    country: 'Belgique',
  });
  seedUser({
    id: `revoked_srch_${suffix}`,
    login: `AlphaRevoked_${suffix}`,
    name: `Alpha Revoked ${suffix}`,
    email: `revoked_${suffix}@example.com`,
    isRevoked: true,
  });
  seedUser({
    id: `bot_srch_${suffix}`,
    login: `AlphaBot_${suffix}`,
    name: `Alpha Bot ${suffix}`,
  });

  const token = JwtService.sign({ userId: host.id, login: host.login });

  try {
    // Unauthenticated -> 401
    const unauth = await fetch(`${baseUrl}/api/users/search?q=Alpha`);
    assert.equal(unauth.status, 401);

    // Too short query -> empty array
    const shortRes = await fetch(`${baseUrl}/api/users/search?q=a`, {
      headers: { Authorization: `Bearer ${token}` },
    });
    assert.equal(shortRes.status, 200);
    const shortBody = await shortRes.json();
    assert.equal(shortBody.success, true);
    assert.deepEqual(shortBody.users, []);

    // Case-insensitive search on login, excludes self/revoked/bots, hides email
    const res = await fetch(`${baseUrl}/api/users/search?q=${encodeURIComponent(`alpharower_${suffix}`)}`, {
      headers: { Authorization: `Bearer ${token}` },
    });
    assert.equal(res.status, 200);
    const body = await res.json();
    assert.equal(body.success, true);
    assert.equal(body.users.length, 1);
    assert.equal(body.users[0].id, target.id);
    assert.equal(body.users[0].login, target.login);
    assert.equal(body.users[0].name, target.name);
    assert.equal(body.users[0].currentLeague, 'GOLD');
    assert.equal(body.users[0].country, 'Belgique');
    assert.equal('email' in body.users[0], false, 'email MUST NOT be exposed');

    // Search matching self should exclude host
    const selfRes = await fetch(`${baseUrl}/api/users/search?q=${encodeURIComponent(`hostsearch_${suffix}`)}`, {
      headers: { Authorization: `Bearer ${token}` },
    });
    const selfBody = await selfRes.json();
    assert.equal(selfBody.users.length, 0);

    // Search matching display name (case-insensitive)
    const nameRes = await fetch(`${baseUrl}/api/users/search?q=${encodeURIComponent(`alpha display ${suffix}`)}`, {
      headers: { Authorization: `Bearer ${token}` },
    });
    const nameBody = await nameRes.json();
    assert.equal(nameBody.users.length, 1);
    assert.equal(nameBody.users[0].id, target.id);
  } finally {
    await close();
  }
});

test('2. POST /api/rooms supports mixed pseudo/userId/email, deduplicates, handles no-email users, and rejects invalid/self invites', async () => {
  const { baseUrl, close } = await createTestServer();
  const suffix = Date.now().toString(36);

  const host = seedUser({
    id: `host_mix_${suffix}`,
    login: `HostMix_${suffix}`,
    name: `Host Mix`,
    email: `hostmix_${suffix}@example.com`,
    isSubscriber: true,
    subscriptionTier: 'club_elite',
    isAdmin: true,
  });
  const playerWithEmail = seedUser({
    id: `p_email_${suffix}`,
    login: `PseudoWithEmail_${suffix}`,
    name: `Player With Email`,
    email: `pemail_${suffix}@example.com`,
  });
  const playerNoEmail = seedUser({
    id: `p_noemail_${suffix}`,
    login: `PseudoNoEmail_${suffix}`,
    name: `Player No Email`,
    email: undefined,
  });

  const sentEmails = [];
  const sentPushes = [];
  const sentSockets = [];

  const origSendEmail = emailService.sendRoomInvitationEmail;
  const origSendPush = pushNotificationService.sendToUsers;
  const origEmitUser = socketGateway.emitToUser;

  emailService.sendRoomInvitationEmail = async (opts) => {
    sentEmails.push(opts);
    return true;
  };
  pushNotificationService.sendToUsers = async (userIds, payload) => {
    sentPushes.push({ userIds, payload });
    return { sent: userIds.length, failed: 0 };
  };
  socketGateway.emitToUser = (userId, event, data) => {
    sentSockets.push({ userId, event, data });
    return true;
  };

  try {
    // Unknown pseudo -> 400 UNKNOWN_INVITEE_USERNAME and NO room created
    const beforeCount = raceManager.getAllActivePrivateRaces().filter((r) => r.hostUserId === host.id).length;
    const unknownRes = await fetch(`${baseUrl}/api/rooms`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        title: 'Should Fail',
        targetDistance: 2000,
        hostUserId: host.id,
        hostUserName: host.name,
        maxParticipants: 6,
        invitees: [`totally_unknown_user_${suffix}`],
      }),
    });
    assert.equal(unknownRes.status, 400);
    const unknownBody = await unknownRes.json();
    assert.equal(unknownBody.code, 'UNKNOWN_INVITEE_USERNAME');
    assert.deepEqual(unknownBody.unknownUsers, [`totally_unknown_user_${suffix}`]);
    const afterUnknownCount = raceManager.getAllActivePrivateRaces().filter((r) => r.hostUserId === host.id).length;
    assert.equal(afterUnknownCount, beforeCount, 'No orphan room should be created on unknown pseudo');

    // Self-invite -> 400 SELF_INVITE_NOT_ALLOWED
    const selfRes = await fetch(`${baseUrl}/api/rooms`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        title: 'Self Fail',
        targetDistance: 2000,
        hostUserId: host.id,
        hostUserName: host.name,
        maxParticipants: 6,
        invitees: [host.login],
      }),
    });
    assert.equal(selfRes.status, 400);
    const selfBody = await selfRes.json();
    assert.equal(selfBody.code, 'SELF_INVITE_NOT_ALLOWED');

    // Valid mixed invitees with duplicate (same user by pseudo AND email) + user without email + external email
    const externalEmail = `external_${suffix}@example.com`;
    const createRes = await fetch(`${baseUrl}/api/rooms`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        title: `Mixed Invite Room ${suffix}`,
        targetDistance: 2000,
        hostUserId: host.id,
        hostUserName: host.name,
        maxParticipants: 8,
        adminAsSpectator: false,
        invitees: [
          playerWithEmail.login,
          playerWithEmail.email, // duplicate of playerWithEmail!
          playerNoEmail.login,
          externalEmail,
        ],
      }),
    });
    assert.equal(createRes.status, 201);
    const createBody = await createRes.json();
    assert.ok(createBody.invitations, 'Response should contain invitations summary');
    assert.equal(createBody.invitations.count, 3, 'Should deduplicate playerWithEmail (pseudo + email = 1)');

    // Emails: playerWithEmail + externalEmail (NOT playerNoEmail)
    assert.equal(sentEmails.length, 2);
    assert.ok(sentEmails.some((e) => e.to === playerWithEmail.email));
    assert.ok(sentEmails.some((e) => e.to === externalEmail));

    // Pushes & sockets: playerWithEmail (once!) + playerNoEmail
    assert.equal(sentPushes.length, 2);
    const pushedIds = sentPushes.flatMap((p) => p.userIds);
    assert.ok(pushedIds.includes(playerWithEmail.id));
    assert.ok(pushedIds.includes(playerNoEmail.id));

    assert.equal(sentSockets.length, 2);
    assert.ok(sentSockets.some((s) => s.userId === playerWithEmail.id && s.event === 'room:invitation_received'));
    assert.ok(sentSockets.some((s) => s.userId === playerNoEmail.id && s.event === 'room:invitation_received'));

    // Post-creation POST /api/rooms/:identifier/invite with pseudo
    sentEmails.length = 0;
    sentPushes.length = 0;
    sentSockets.length = 0;
    const roomCode = createBody.code || createBody.roomCode || createBody.race?.code || createBody.id;
    const inviteRes = await fetch(`${baseUrl}/api/rooms/${encodeURIComponent(roomCode)}/invite`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        hostUserId: host.id,
        invitees: [playerNoEmail.login, playerWithEmail.email],
      }),
    });
    assert.equal(inviteRes.status, 200);
    const inviteBody = await inviteRes.json();
    assert.equal(inviteBody.success, true);
    assert.equal(inviteBody.count, 2);
    assert.equal(sentEmails.length, 1);
    assert.equal(sentEmails[0].to, playerWithEmail.email);
    assert.equal(sentPushes.length, 2);
  } finally {
    emailService.sendRoomInvitationEmail = origSendEmail;
    pushNotificationService.sendToUsers = origSendPush;
    socketGateway.emitToUser = origEmitUser;
    await close();
  }
});

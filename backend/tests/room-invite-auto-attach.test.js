const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const express = require('express');

const initTelemetryRoutes = require('../dist/routes/telemetry.routes').default;
const initRoomRoutes = require('../dist/routes/room.routes').default;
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
    points: 0,
    currentLeague: 'BRONZE',
    bestRank: 0,
    lastRank: 0,
    isAdmin: Boolean(overrides.isAdmin),
    isRevoked: false,
    createdAt: now,
    updatedAt: now,
  };
  userStore.cacheUser(user);
  return user;
}

test('1. Invitation d un utilisateur existant par e-mail (casse mixte) rattache le salon et apparait dans sa liste', async () => {
  const { baseUrl, close } = await createTestServer();
  const suffix = Date.now().toString(36) + '_1';
  const host = seedUser({
    id: `host_${suffix}`,
    login: `Host_${suffix}`,
    name: `Host ${suffix}`,
    email: `host_${suffix}@example.com`,
    isSubscriber: true,
    subscriptionTier: 'club_elite',
  });
  const guest = seedUser({
    id: `guest_${suffix}`,
    login: `Guest_${suffix}`,
    name: `Guest ${suffix}`,
    email: `guest.mixed_${suffix}@example.com`,
  });

  const sentEmails = [];
  const origSendRoomInv = emailService.sendRoomInvitationEmail.bind(emailService);
  const origPush = pushNotificationService.sendToUsers.bind(pushNotificationService);
  const origEmit = socketGateway.emitToUser.bind(socketGateway);
  emailService.sendRoomInvitationEmail = async (opts) => {
    sentEmails.push(opts);
    return { success: true, messageId: 'mock-email-1' };
  };
  pushNotificationService.sendToUsers = async () => ({ sent: 0 });
  socketGateway.emitToUser = () => {};

  try {
    // Création du salon avec invitation par e-mail en majuscules/mixtes
    const createRes = await fetch(`${baseUrl}/api/v1/races/private`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        title: `Salon Email ${suffix}`,
        targetDistance: 2000,
        maxParticipants: 6,
        hostUserId: host.id,
        hostUserName: host.name,
        invitees: [`GUEST.MIXED_${suffix}@EXAMPLE.COM`],
      }),
    });
    assert.equal(createRes.status, 201);
    const created = await createRes.json();
    assert.ok(created.race?.id);
    assert.equal(created.invitations?.count, 1);

    // Vérifier que l'e-mail a bien été envoyé
    assert.equal(sentEmails.length, 1);
    assert.equal(sentEmails[0].to, `guest.mixed_${suffix}@example.com`);

    // Vérifier que le salon apparaît dans la liste des salons privés de l'invité
    const listRes = await fetch(`${baseUrl}/api/v1/races/private?userId=${encodeURIComponent(guest.id)}`);
    assert.equal(listRes.status, 200);
    const listBody = await listRes.json();
    assert.equal(listBody.success, true);
    const found = listBody.races.find((r) => r.race.id === created.race.id);
    assert.ok(found, 'Le salon doit apparaître dans la liste de l utilisateur invité');
    assert.equal(found.myRole, 'invited');
    assert.equal(found.isInvited, true);
    assert.equal(found.invitationStatus, 'INVITED');

    // Vérifier que l'organisateur continue de voir son salon normalement
    const hostListRes = await fetch(`${baseUrl}/api/v1/races/private?userId=${encodeURIComponent(host.id)}`);
    assert.equal(hostListRes.status, 200);
    const hostListBody = await hostListRes.json();
    const hostFound = hostListBody.races.find((r) => r.race.id === created.race.id);
    assert.ok(hostFound, 'Le salon doit apparaître dans la liste de l organisateur');
    assert.equal(hostFound.myRole, 'host');
    assert.equal(hostFound.isInvited, false);
    assert.equal(hostFound.invitationStatus, null);

    // Vérifier également /api/v1/races/user-enrolled
    const enrolledRes = await fetch(`${baseUrl}/api/v1/races/user-enrolled?userId=${encodeURIComponent(guest.id)}`);
    assert.equal(enrolledRes.status, 200);
    const enrolledBody = await enrolledRes.json();
    const enrolledFound = enrolledBody.enrolledRaces.find((r) => r.race.id === created.race.id);
    assert.ok(enrolledFound, 'Le salon doit apparaître dans user-enrolled');
    assert.equal(enrolledFound.role, 'invited');
  } finally {
    emailService.sendRoomInvitationEmail = origSendRoomInv;
    pushNotificationService.sendToUsers = origPush;
    socketGateway.emitToUser = origEmit;
    await close();
  }
});

test('2. Invitation par login (insensible a la casse) rattache le salon, autorise l acces direct et permet le detachement', async () => {
  const { baseUrl, close } = await createTestServer();
  const suffix = Date.now().toString(36) + '_2';
  const host = seedUser({
    id: `host_${suffix}`,
    login: `Host_${suffix}`,
    name: `Host ${suffix}`,
    email: `host_${suffix}@example.com`,
    isSubscriber: true,
    subscriptionTier: 'club_elite',
  });
  const guest = seedUser({
    id: `player_${suffix}`,
    login: `RowChampion_${suffix}`,
    name: `Row Champion ${suffix}`,
    email: `champion_${suffix}@example.com`,
  });

  const sentEmails = [];
  const origSendRoomInv = emailService.sendRoomInvitationEmail.bind(emailService);
  const origPush = pushNotificationService.sendToUsers.bind(pushNotificationService);
  const origEmit = socketGateway.emitToUser.bind(socketGateway);
  emailService.sendRoomInvitationEmail = async (opts) => {
    sentEmails.push(opts);
    return { success: true, messageId: 'mock-email-2' };
  };
  pushNotificationService.sendToUsers = async () => ({ sent: 0 });
  socketGateway.emitToUser = () => {};

  try {
    // Création du salon avec requireApproval = true (par défaut)
    const createRes = await fetch(`${baseUrl}/api/v1/races/private`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        title: `Salon Login ${suffix}`,
        targetDistance: 2000,
        maxParticipants: 6,
        hostUserId: host.id,
        hostUserName: host.name,
        requireApproval: true,
      }),
    });
    assert.equal(createRes.status, 201);
    const created = await createRes.json();

    // Invitation ultérieure via login en minuscules
    const invRes = await fetch(`${baseUrl}/api/rooms/${encodeURIComponent(created.code)}/invite`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        hostUserId: host.id,
        invitees: [`rowchampion_${suffix}`],
      }),
    });
    assert.equal(invRes.status, 200);
    const invBody = await invRes.json();
    assert.equal(invBody.success, true);
    assert.equal(invBody.count, 1);
    assert.equal(sentEmails.length, 1);

    // Le salon apparaît dans la liste de l'invité
    const listRes = await fetch(`${baseUrl}/api/v1/races/private?userId=${encodeURIComponent(guest.login)}`);
    assert.equal(listRes.status, 200);
    const listBody = await listRes.json();
    const found = listBody.races.find((r) => r.race.id === created.race.id);
    assert.ok(found);
    assert.equal(found.myRole, 'invited');

    // L'invité rejoint via /api/rooms/join avec JWT : il contourne requireApproval car il est invité
    const guestToken = JwtService.sign({ userId: guest.id, login: guest.login });
    const joinRes = await fetch(`${baseUrl}/api/rooms/join`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: `Bearer ${guestToken}`,
      },
      body: JSON.stringify({
        code: created.code,
        userId: guest.id,
        userName: guest.name,
      }),
    });
    assert.equal(joinRes.status, 200);
    const joinBody = await joinRes.json();
    assert.equal(joinBody.success, true);
    assert.notEqual(joinBody.pending, true, 'Un joueur explicitement invité ne doit pas rester bloqué en pending');

    // Si un second invité retire le salon de sa liste via /api/rooms/leave, il est détaché proprement
    const guest2 = seedUser({
      id: `player2_${suffix}`,
      login: `Player2_${suffix}`,
      email: `player2_${suffix}@example.com`,
    });
    await fetch(`${baseUrl}/api/rooms/${encodeURIComponent(created.code)}/invite`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ hostUserId: host.id, invitees: [guest2.login] }),
    });
    const leaveRes = await fetch(`${baseUrl}/api/rooms/leave`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ code: created.code, userId: guest2.id }),
    });
    assert.equal(leaveRes.status, 200);

    const listAfterLeave = await fetch(`${baseUrl}/api/v1/races/private?userId=${encodeURIComponent(guest2.id)}`);
    const listAfterBody = await listAfterLeave.json();
    assert.equal(listAfterBody.races.some((r) => r.race.id === created.race.id), false);
  } finally {
    emailService.sendRoomInvitationEmail = origSendRoomInv;
    pushNotificationService.sendToUsers = origPush;
    socketGateway.emitToUser = origEmit;
    await close();
  }
});

test('3. Idempotence : re-inviter un utilisateur deja rattache ne cree pas de doublon et envoie l e-mail', async () => {
  const { baseUrl, close } = await createTestServer();
  const suffix = Date.now().toString(36) + '_3';
  const host = seedUser({
    id: `host_${suffix}`,
    login: `Host_${suffix}`,
    email: `host_${suffix}@example.com`,
    isSubscriber: true,
    subscriptionTier: 'club_elite',
  });
  const guest = seedUser({
    id: `player_${suffix}`,
    login: `PlayerIdem_${suffix}`,
    email: `playeridem_${suffix}@example.com`,
  });

  const sentEmails = [];
  const origSendRoomInv = emailService.sendRoomInvitationEmail.bind(emailService);
  const origPush = pushNotificationService.sendToUsers.bind(pushNotificationService);
  const origEmit = socketGateway.emitToUser.bind(socketGateway);
  emailService.sendRoomInvitationEmail = async (opts) => {
    sentEmails.push(opts);
    return { success: true, messageId: 'mock-email-3' };
  };
  pushNotificationService.sendToUsers = async () => ({ sent: 0 });
  socketGateway.emitToUser = () => {};

  try {
    const createRes = await fetch(`${baseUrl}/api/v1/races/private`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        title: `Salon Idempotent ${suffix}`,
        targetDistance: 2000,
        maxParticipants: 6,
        hostUserId: host.id,
        invitees: [guest.email],
      }),
    });
    assert.equal(createRes.status, 201);
    const created = await createRes.json();

    // Deuxième invitation du même joueur (via login cette fois)
    const inv2Res = await fetch(`${baseUrl}/api/rooms/${encodeURIComponent(created.code)}/invite`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        hostUserId: host.id,
        invitees: [guest.login],
      }),
    });
    assert.equal(inv2Res.status, 200);
    assert.equal(sentEmails.length, 2);

    const raceState = raceManager.findPrivateRace(created.race.id);
    assert.ok(raceState?.invitedUsers);
    assert.equal(raceState.invitedUsers.size, 1, 'Aucun doublon ne doit exister dans invitedUsers');

    const listRes = await fetch(`${baseUrl}/api/v1/races/private?userId=${encodeURIComponent(guest.id)}`);
    const listBody = await listRes.json();
    const occurrences = listBody.races.filter((r) => r.race.id === created.race.id);
    assert.equal(occurrences.length, 1);
  } finally {
    emailService.sendRoomInvitationEmail = origSendRoomInv;
    pushNotificationService.sendToUsers = origPush;
    socketGateway.emitToUser = origEmit;
    await close();
  }
});

test('4. Invitation d un e-mail inconnu : aucune erreur, e-mail envoye normalement, aucun rattachement fantome', async () => {
  const { baseUrl, close } = await createTestServer();
  const suffix = Date.now().toString(36) + '_4';
  const host = seedUser({
    id: `host_${suffix}`,
    login: `Host_${suffix}`,
    email: `host_${suffix}@example.com`,
    isSubscriber: true,
    subscriptionTier: 'club_elite',
  });

  const sentEmails = [];
  const origSendRoomInv = emailService.sendRoomInvitationEmail.bind(emailService);
  emailService.sendRoomInvitationEmail = async (opts) => {
    sentEmails.push(opts);
    return { success: true, messageId: 'mock-email-4' };
  };

  try {
    const unknownEmail = `inconnu_${suffix}@nowhere.test`;
    const createRes = await fetch(`${baseUrl}/api/v1/races/private`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        title: `Salon Externe ${suffix}`,
        targetDistance: 2000,
        maxParticipants: 6,
        hostUserId: host.id,
        invitees: [unknownEmail],
      }),
    });
    assert.equal(createRes.status, 201);
    const created = await createRes.json();
    assert.equal(created.invitations?.count, 1);
    assert.equal(sentEmails.length, 1);
    assert.equal(sentEmails[0].to, unknownEmail);

    const raceState = raceManager.findPrivateRace(created.race.id);
    assert.equal(raceState?.invitedUsers?.size || 0, 0);
  } finally {
    emailService.sendRoomInvitationEmail = origSendRoomInv;
    await close();
  }
});

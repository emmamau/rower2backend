const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const express = require('express');

const raceManager = require('../dist/services/race-manager.service').default;
const userStore = require('../dist/services/user-store.service').default;
const subscriptionPlanService = require('../dist/services/subscription-plan.service').default;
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
  initRoomRoutes(app);
  initTelemetryRoutes(app);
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

test('1. Offre 30 joueurs : création, join de 30 humains (+ bots) et rejet du 31e', async () => {
  const { baseUrl, close } = await createTestServer();
  const originalGetLimits = subscriptionPlanService.getLimitsForTier.bind(subscriptionPlanService);

  try {
    // Simuler une offre configurée en base à 30 joueurs max et 5 bots max
    subscriptionPlanService.getLimitsForTier = async () => ({
      code: 'CLUB_ELITE',
      name: 'Club / Élite 30',
      maxBots: 5,
      maxDistance: 10000,
      maxParticipants: 30,
      maxConcurrentRooms: 10,
      maxWeeklyRooms: 20,
      canCreateDuel1v1: true,
      canScheduleRaces: true,
      priceMonthly: 8.99,
      priceYearly: 89.99,
      isActive: true,
    });

    const hostId = `host_offer30_${Date.now()}`;
    await userStore.createUser({
      id: hostId,
      login: hostId,
      name: 'Organisateur 30',
      email: `${hostId}@test.com`,
      subscriptionTier: 'club_elite',
      isSubscriber: true,
    });

    // Vérifier /limits
    const limitsRes = await fetch(`${baseUrl}/api/v1/races/private/limits?hostUserId=${hostId}`);
    assert.equal(limitsRes.status, 200);
    const limitsBody = await limitsRes.json();
    assert.equal(limitsBody.maxParticipants, 30);

    // Créer un salon multi-joueurs de 30 places + 3 bots
    const createRes = await fetch(`${baseUrl}/api/v1/races/private`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'x-enforce-watch-pairing': 'false',
      },
      body: JSON.stringify({
        title: 'Régate Offre 30',
        targetDistance: 2000,
        maxParticipants: 30,
        botCount: 3,
        hostUserId: hostId,
        hostUserName: 'Organisateur 30',
        mode: 'multi',
        requireApproval: false,
      }),
    });
    assert.equal(createRes.status, 201);
    const created = await createRes.json();
    const roomCode = created.code;
    assert.equal(created.race.maxParticipants, 30);

    const race = raceManager.findPrivateRace(roomCode);
    assert.ok(race);
    assert.equal(race.organizerCapacity, 30);

    // L'hôte occupe déjà 1 place humaine ; 29 autres humains doivent pouvoir rejoindre (total 30 humains)
    for (let i = 2; i <= 30; i++) {
      const uid = `rower30_${Date.now()}_${i}`;
      const joinRes = await fetch(`${baseUrl}/api/rooms/join`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          code: roomCode,
          userId: uid,
          userName: `Rameur ${i}`,
          viaPin: true,
        }),
      });
      assert.equal(joinRes.status, 200, `Le joueur ${i}/30 doit pouvoir rejoindre`);
      const joinBody = await joinRes.json();
      assert.equal(joinBody.success, true);
      assert.ok(joinBody.lane >= 1);
    }

    assert.equal(raceManager.getEngagedHumanCount(race), 30);

    // Le 31e humain doit être rejeté (409)
    const join31Res = await fetch(`${baseUrl}/api/rooms/join`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        code: roomCode,
        userId: `rower30_${Date.now()}_31`,
        userName: 'Rameur 31',
        viaPin: true,
      }),
    });
    assert.equal(join31Res.status, 409, 'Le 31e joueur humain doit être rejeté');
  } finally {
    subscriptionPlanService.getLimitsForTier = originalGetLimits;
    await close();
  }
});

test('2. Admin : capacité non bridée à 20 lors du join et invitations cohérentes (bots non déduits)', async () => {
  const { baseUrl, close } = await createTestServer();
  const originalGetLimits = subscriptionPlanService.getLimitsForTier.bind(subscriptionPlanService);

  try {
    // Offre associée au compte admin inférieure à 30 (ex: 10) -> l'admin doit quand même avoir >= 30
    subscriptionPlanService.getLimitsForTier = async () => ({
      code: 'CLUB_ELITE',
      name: 'Club / Élite',
      maxBots: 5,
      maxDistance: 10000,
      maxParticipants: 10,
      maxConcurrentRooms: 5,
      maxWeeklyRooms: 10,
      canCreateDuel1v1: true,
      canScheduleRaces: true,
      priceMonthly: 8.99,
      priceYearly: 89.99,
      isActive: true,
    });

    const adminId = `admin_cap_${Date.now()}`;
    await userStore.createUser({
      id: adminId,
      login: adminId,
      name: 'Admin Cap',
      email: `${adminId}@test.com`,
      isAdmin: true,
      subscriptionTier: 'club_elite',
      isSubscriber: true,
    });

    const limitsRes = await fetch(`${baseUrl}/api/v1/races/private/limits?hostUserId=${adminId}`);
    assert.equal(limitsRes.status, 200);
    const limitsBody = await limitsRes.json();
    assert.equal(limitsBody.maxParticipants, 30);

    // Création par l'admin en spectateur avec 30 places et 5 bots
    const createRes = await fetch(`${baseUrl}/api/v1/races/private`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'x-enforce-watch-pairing': 'false',
      },
      body: JSON.stringify({
        title: 'Régate Admin 30',
        targetDistance: 2000,
        maxParticipants: 30,
        botCount: 5,
        hostUserId: adminId,
        hostUserName: 'Admin Cap',
        mode: 'multi',
        adminAsSpectator: true,
        hostParticipates: false,
        requireApproval: false,
      }),
    });
    assert.equal(createRes.status, 201);
    const created = await createRes.json();
    const roomCode = created.code;
    assert.equal(created.race.adminAsSpectator, true);
    assert.equal(created.race.hostParticipates, false);

    // 25 joueurs humains doivent pouvoir rejoindre (auparavant bloqué à 20 dans room.controller.ts)
    for (let i = 1; i <= 25; i++) {
      const joinRes = await fetch(`${baseUrl}/api/rooms/join`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          code: roomCode,
          userId: `admin_racer_${Date.now()}_${i}`,
          userName: `Athlète ${i}`,
          viaPin: true,
        }),
      });
      assert.equal(joinRes.status, 200, `Le joueur ${i}/25 doit pouvoir rejoindre un salon Admin de 30`);
    }

    // Invitations e-mail : admin spectateur peut inviter 30 personnes (bots non déduits, hôte spectateur non déduit)
    const emails30 = Array.from({ length: 30 }, (_, idx) => `invite${idx + 1}@example.com`);
    const inviteOkRes = await fetch(`${baseUrl}/api/rooms/${roomCode}/invite`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        hostUserId: adminId,
        emails: emails30,
      }),
    });
    assert.equal(inviteOkRes.status, 200);
    const inviteOkBody = await inviteOkRes.json();
    assert.equal(inviteOkBody.count, 30);

    // 31 invitations -> rejetées avec maxAllowed = 30
    const emails31 = [...emails30, 'invite31@example.com'];
    const inviteOverRes = await fetch(`${baseUrl}/api/rooms/${roomCode}/invite`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        hostUserId: adminId,
        emails: emails31,
      }),
    });
    assert.equal(inviteOverRes.status, 403);
    const inviteOverBody = await inviteOverRes.json();
    assert.equal(inviteOverBody.code, 'INVITE_QUOTA_EXCEEDED');
    assert.equal(inviteOverBody.maxAllowed, 30);
  } finally {
    subscriptionPlanService.getLimitsForTier = originalGetLimits;
    await close();
  }
});

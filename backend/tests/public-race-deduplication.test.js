const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const express = require('express');

const raceController = require('../dist/controllers/race.controller');
const raceManager = require('../dist/services/race-manager.service').default;
const db = require('../dist/models').default;

const Activities = db.activities;

function createTestServer() {
  const app = express();
  app.use(express.json());
  app.post('/api/race/join', raceController.joinRace);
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

test('Dédoublonnage de coureurs en course publique et conservation du login Garmin', async () => {
  const { baseUrl, close } = await createTestServer();
  try {
    const deviceId = 'GARMIN_FENIX7_' + Math.random().toString(36).substring(2, 8);
    const garminLogin = 'Marc_Row42';

    // 1ère tentative : l'utilisateur anonyme se connecte avec un ID temporaire guest_temp_1
    const res1 = await fetch(`${baseUrl}/api/race/join`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        userId: 'guest_temp_1',
        userName: garminLogin,
        deviceId: deviceId,
        action: 'join'
      })
    });

    assert.equal(res1.status, 200);
    const body1 = await res1.json();
    assert.equal(body1.success, true);
    const raceId = body1.raceId;

    // Vérifier que le participant est bien enregistré avec son login Garmin
    const publicRace = raceManager.getRaceById(raceId);
    assert.ok(publicRace);
    const p1 = publicRace.participants.get('guest_temp_1');
    assert.ok(p1, 'Le participant 1 doit exister dans la course');
    assert.equal(p1.userName, garminLogin, 'Le login Garmin configuré doit être préservé');

    // 2ème tentative : le même joueur tente à nouveau avec un nouvel ID temporaire (ex. retry ou reconnexion)
    const res2 = await fetch(`${baseUrl}/api/race/join`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        userId: 'guest_temp_2',
        userName: garminLogin,
        deviceId: deviceId,
        action: 'join'
      })
    });

    assert.equal(res2.status, 200);
    const body2 = await res2.json();
    assert.equal(body2.success, true);

    // VÉRIFICATION DÉDOUBLONNAGE : Le joueur ne doit PAS occuper 2 lignes d'eau !
    const hasOld = publicRace.participants.has('guest_temp_1');
    const hasNew = publicRace.participants.has('guest_temp_2');

    assert.equal(hasOld, false, "L'ancienne ligne d'eau de guest_temp_1 doit avoir été libérée");
    assert.equal(hasNew, true, "La nouvelle ligne d'eau doit appartenir à guest_temp_2");

    // Vérifier en base que l'ancienne activité n'est plus active si la base est connectée
    try {
      const oldAct = await Activities.findByPk(`${raceId}_guest_temp_1`);
      if (oldAct) {
        assert.equal(oldAct.status, 'abandoned', "L'ancienne activité doit être marquée abandoned pour libérer la ligne");
      }
    } catch {
      // Tolérance DB locale déconnectée
    }
  } finally {
    await close();
  }
});

test('Sélection de Course Publique depuis une montre appairée diffuse immédiatement le leaderboard et race:public_participant_joined, et pré-inscrit pour la prochaine course si RUNNING', async () => {
  const socketGateway = require('../dist/websocket/socket.gateway').default;
  const pairingService = require('../dist/services/pairing.service').default;
  const { baseUrl, close } = await createTestServer();

  const capturedLeaderboards = [];
  const capturedEvents = [];
  const origLb = socketGateway.broadcastLeaderboard.bind(socketGateway);
  const origBroadcast = socketGateway.broadcast.bind(socketGateway);
  socketGateway.broadcastLeaderboard = (rId, lb) => {
    capturedLeaderboards.push({ rId, lb });
    return origLb(rId, lb);
  };
  socketGateway.broadcast = (ev, data) => {
    capturedEvents.push({ ev, data });
    return origBroadcast(ev, data);
  };

  try {
    // 1. Créer une nouvelle course publique en LOBBY
    const pubRace = await raceManager.initNextPublicRace(15);
    const paired = await pairingService.pairDeviceDirectly('emma_paired_pub', 'WATCH_PUB_777');

    // 2. La montre appairée choisit "Course publique" (POST /api/race/join avec action: "join")
    const resJoin = await fetch(`${baseUrl}/api/race/join`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        userId: 'emma_paired_pub',
        userName: 'emma_paired_pub',
        deviceId: 'WATCH_PUB_777',
        deviceToken: paired.deviceToken,
        action: 'join'
      })
    });
    assert.equal(resJoin.status, 200);
    const dataJoin = await resJoin.json();
    assert.equal(dataJoin.success, true);
    assert.ok(dataJoin.lane >= 1, 'Une ligne d eau doit être attribuée');

    // Vérifier que broadcastLeaderboard a bien été appelé même si la DB SQL est hors-ligne
    const lbForRace = capturedLeaderboards.filter(x => x.rId === pubRace.id);
    assert.ok(lbForRace.length > 0, 'broadcastLeaderboard doit être émis immédiatement lors de l engagement en course publique');
    const latestLb = lbForRace[lbForRace.length - 1].lb;
    const playerInLb = latestLb.find(m => m.userId === 'emma_paired_pub');
    assert.ok(playerInLb, 'Le kayak de la montre appairée doit figurer dans le leaderboard diffusé au plan d eau');
    assert.equal(playerInLb.lane, dataJoin.lane);

    // Vérifier que l'événement race:public_participant_joined est diffusé pour basculer le front web en vue Régate
    const joinedEvent = capturedEvents.find(x => x.ev === 'race:public_participant_joined' && x.data?.userId === 'emma_paired_pub');
    assert.ok(joinedEvent, 'race:public_participant_joined doit être émis');
    assert.equal(joinedEvent.data.lane, dataJoin.lane);
    assert.equal(joinedEvent.data.deviceToken, paired.deviceToken);

    // 3. Passer la course en RUNNING : un nouveau joueur qui choisit "Course publique" (action: "join") est pré-inscrit (wait_next) et engagé automatiquement au prochain lobby
    pubRace.status = 'RUNNING';
    pubRace.startedAt = new Date();
    const paired2 = await pairingService.pairDeviceDirectly('lucas_wait_next', 'WATCH_PUB_888');
    const resWait = await fetch(`${baseUrl}/api/race/join`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        userId: 'lucas_wait_next',
        userName: 'lucas_wait_next',
        deviceId: 'WATCH_PUB_888',
        deviceToken: paired2.deviceToken,
        action: 'join'
      })
    });
    assert.equal(resWait.status, 200);
    const dataWait = await resWait.json();
    assert.equal(dataWait.action, 'wait_next', 'Si la course est en cours, action="join" doit pré-inscrire le joueur en wait_next');

    // 4. Ouverture du prochain lobby public -> lucas_wait_next doit être automatiquement engagé sur une ligne d'eau !
    const nextPubRace = await raceManager.initNextPublicRace(15);
    assert.equal(nextPubRace.participants.has('lucas_wait_next'), true, 'Le joueur pré-inscrit doit être engagé automatiquement sur le nouveau lobby public');
    const autoJoinedEv = capturedEvents.find(x => x.ev === 'race:public_participant_joined' && x.data?.userId === 'lucas_wait_next' && x.data?.raceId === nextPubRace.id);
    assert.ok(autoJoinedEv, 'race:public_participant_joined doit être émis à l ouverture du nouveau lobby pour le joueur pré-inscrit');
  } finally {
    socketGateway.broadcastLeaderboard = origLb;
    socketGateway.broadcast = origBroadcast;
    await close();
  }
});

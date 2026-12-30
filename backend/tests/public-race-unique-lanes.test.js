const test = require('node:test');
const assert = require('node:assert/strict');

const raceManagerModule = require('../dist/services/race-manager.service');
const raceManager = raceManagerModule.default;
const { RaceManager } = raceManagerModule;

test('Public race assigns strictly unique lanes across bots, multiple humans, case-insensitive rejoins, and /boost arrivals', async () => {
  // Initialiser une nouvelle course publique propre avec 1 bot
  raceManager.updatePublicRaceConfig({ defaultBotsCount: 1, maxParticipants: 10 });
  const race = await raceManager.initNextPublicRace();
  assert.ok(race && race.id, 'public race should be initialized');

  // 3 joueurs humains rejoignent la course publique
  assert.equal(raceManager.notifyPlayerJoinedPublic('Manu', 'Manu', 'dev-1', 'tok-1', true), true);
  assert.equal(raceManager.notifyPlayerJoinedPublic('Alice', 'Alice', 'dev-2', 'tok-2', true), true);
  assert.equal(raceManager.notifyPlayerJoinedPublic('Bob', 'Bob', 'dev-3', 'tok-3', true), true);

  // Reconnexion avec casse différente pour Manu -> ne doit pas créer un doublon ni voler une autre ligne
  assert.equal(raceManager.notifyPlayerJoinedPublic('manu', 'Manu', 'dev-1', 'tok-1', true), true);

  // Un 4e joueur arrive directement par télémétrie /boost (ensurePublicParticipantLane)
  const lane4 = raceManager.ensurePublicParticipantLane('Charlie', 'Charlie', 'dev-4', 'tok-4', true, race);
  assert.ok(lane4 >= 1, 'lane4 must be >= 1');

  const activeParticipants = Array.from(race.participants.values()).filter((p) => !p.hasLeft && p.status !== 'abandoned');
  assert.equal(activeParticipants.length, 5, '1 bot + 4 unique humans expected');

  const lanes = activeParticipants.map((p) => p.lane);
  const uniqueLanes = new Set(lanes);
  assert.equal(uniqueLanes.size, activeParticipants.length, `All lanes must be unique, got: ${lanes.join(', ')}`);
  for (const l of lanes) {
    assert.ok(Number.isInteger(l) && l >= 1, `Lane must be integer >= 1, got ${l}`);
  }
});

test('Running public race does not reuse an abandoned player lane and toLiveMetrics guarantees unique lanes', () => {
  const fakeRace = {
    id: 'RACE_TEST_UNIQUE_LANES',
    title: 'Test Public',
    type: 'PUBLIC_HOURLY',
    status: 'RUNNING',
    autoStart: true,
    targetDistance: 2000,
    maxParticipants: 10,
    maxDurationMinutes: 55,
    lobbyEndsAt: new Date(),
    participants: new Map([
      ['p1', { userId: 'p1', userName: 'Player1', joinedAt: new Date(), lane: 1, status: 'abandoned' }],
      ['p2', { userId: 'p2', userName: 'Player2', joinedAt: new Date(), lane: 2, status: 'in_progress' }],
    ]),
    createdAt: new Date(),
  };

  // Un 3e joueur ne doit pas recevoir la ligne 1 (occupée par p1 abandonné pendant la course active)
  const laneP3 = raceManager.ensurePublicParticipantLane('p3', 'Player3', 'dev-3', 'tok-3', true, fakeRace);
  assert.notEqual(laneP3, 1, 'Lane 1 of abandoned player must not be reused while race is RUNNING');
  assert.notEqual(laneP3, 2, 'Lane 2 of active player must not be reused');
  assert.equal(laneP3, 3);

  // Même si deux lignes d'activité arrivent avec la même lane=1, toLiveMetrics garantit des lignes uniques
  const rows = [
    { userId: 'p2', userName: 'Player2', lane: 1, status: 'in_progress', netDistance: 350, exactDistance: 350 },
    { userId: 'p3', userName: 'Player3', lane: 1, status: 'in_progress', netDistance: 300, exactDistance: 300 },
    { userId: 'p1', userName: 'Player1', lane: 1, status: 'abandoned', netDistance: 120, exactDistance: 120 },
  ];
  const metrics = RaceManager.toLiveMetrics(rows, fakeRace);
  const metricLanes = metrics.map((m) => m.lane);
  assert.equal(new Set(metricLanes).size, metrics.length, `toLiveMetrics must emit strictly unique lanes, got: ${metricLanes.join(', ')}`);
});

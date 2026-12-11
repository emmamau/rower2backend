const test = require('node:test');
const assert = require('node:assert/strict');

const raceManager = require('../dist/services/race-manager.service').default;
const { RaceManager } = require('../dist/services/race-manager.service');
const userStore = require('../dist/services/user-store.service').default;

test('Public race assigns strictly unique lanes across bots and humans (no duplicate lanes)', async () => {
  const pubRace = await raceManager.initNextPublicRace();
  assert.ok(pubRace && pubRace.id, 'Public race should be initialized');

  const ok1 = raceManager.notifyPlayerJoinedPublic('usr_lane_a', 'Lea', 'dev_a', 'tok_a', true);
  const ok2 = raceManager.notifyPlayerJoinedPublic('usr_lane_b', 'Lucas', 'dev_b', 'tok_b', true);
  const ok3 = raceManager.notifyPlayerJoinedPublic('usr_lane_c', 'Emma', 'dev_c', 'tok_c', true);
  assert.equal(ok1, true);
  assert.equal(ok2, true);
  assert.equal(ok3, true);

  const l1 = pubRace.participants.get('usr_lane_a').lane;
  const l2 = pubRace.participants.get('usr_lane_b').lane;
  const l3 = pubRace.participants.get('usr_lane_c').lane;

  const participantLanes = Array.from(pubRace.participants.values()).map((p) => p.lane);
  assert.equal(new Set(participantLanes).size, participantLanes.length, `All participant lanes must be unique, got: ${participantLanes.join(', ')}`);
  assert.equal(new Set([l1, l2, l3]).size, 3);

  // Even if two participants somehow had colliding lanes, toLiveMetrics must deduplicate them
  pubRace.participants.get('usr_lane_b').lane = l1;
  const rows = [
    { id: `${pubRace.id}_usr_lane_a`, userId: 'usr_lane_a', userName: 'Lea', status: 'waiting', netDistance: 0, isBot: false },
    { id: `${pubRace.id}_usr_lane_b`, userId: 'usr_lane_b', userName: 'Lucas', status: 'waiting', netDistance: 0, isBot: false },
    { id: `${pubRace.id}_usr_lane_c`, userId: 'usr_lane_c', userName: 'Emma', status: 'waiting', netDistance: 0, isBot: false },
  ];
  const metrics = RaceManager.toLiveMetrics(rows, pubRace);
  const metricLanes = metrics.map((m) => m.lane);
  assert.equal(new Set(metricLanes).size, 3, `toLiveMetrics must guarantee unique lanes, got: ${metricLanes.join(', ')}`);
});

test('Frozen kayak with 0 strokes and refreshed updatedAt is marked abandoned (DNF) after admin inactivityAbandonPublicMs', async () => {
  const originalInactivityPublicMs = raceManager.inactivityAbandonPublicMs;
  raceManager.inactivityAbandonPublicMs = 30 * 1000; // 30s admin setting

  try {
    const startedAt = new Date(Date.now() - 45 * 1000); // started 45s ago
    const race = {
      id: 'RACE_TEST_INACTIVITY',
      title: 'Test Public Inactivity',
      type: 'PUBLIC_HOURLY',
      status: 'RUNNING',
      targetDistance: 2000,
      maxParticipants: 10,
      maxDurationMinutes: 20,
      startedAt,
      participants: new Map([
        ['usr_frozen_1', { userId: 'usr_frozen_1', userName: 'FrozenKayak', joinedAt: new Date(startedAt.getTime() - 10000), lane: 1 }],
        ['usr_active_2', { userId: 'usr_active_2', userName: 'ActiveKayak', joinedAt: new Date(startedAt.getTime() - 10000), lane: 2, lastRowedAtMs: Date.now() - 5000 }],
      ]),
    };

    const frozenRow = {
      id: 'RACE_TEST_INACTIVITY_usr_frozen_1',
      activityId: race.id,
      userId: 'usr_frozen_1',
      userName: 'FrozenKayak',
      status: 'waiting', // still waiting, never rowed
      isBot: false,
      lastRowedAtMs: 0,
      updatedAt: new Date(), // refreshed by 0W heartbeat!
      get(k) { return this[k]; },
    };

    const activeRow = {
      id: 'RACE_TEST_INACTIVITY_usr_active_2',
      activityId: race.id,
      userId: 'usr_active_2',
      userName: 'ActiveKayak',
      status: 'in_progress',
      isBot: false,
      lastRowedAtMs: Date.now() - 5000,
      updatedAt: new Date(),
      get(k) { return this[k]; },
    };

    userStore.recordActivity(frozenRow);
    userStore.recordActivity(activeRow);

    await raceManager.markInactiveParticipantsAbandoned(race, [frozenRow, activeRow], new Date());

    assert.equal(frozenRow.status, 'abandoned', 'Frozen kayak with 0 strokes must be marked abandoned after admin timeout');
    assert.equal(frozenRow.isDnf, true);
    assert.equal(race.participants.get('usr_frozen_1').status, 'abandoned');
    assert.equal(activeRow.status, 'in_progress', 'Active kayak must remain in_progress');
  } finally {
    raceManager.inactivityAbandonPublicMs = originalInactivityPublicMs;
  }
});

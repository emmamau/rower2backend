const test = require('node:test');
const assert = require('node:assert/strict');
const { RaceManager } = require('../dist/services/race-manager.service');
const { TelemetryController } = require('../dist/controllers/telemetry.controller');

test('Bug 1: toLiveMetrics deduplicates same userId (case-insensitive) and keeps highest distance / active metrics', () => {
  const rows = [
    {
      get: (k) => ({
        userId: 'Manu67',
        userName: 'Manu67',
        netDistance: 0,
        exactDistance: 0,
        lastPower: 0,
        lastStrokeRate: 0,
        lastPace: 120,
        status: 'waiting',
        isBot: false,
      }[k]),
    },
    {
      get: (k) => ({
        userId: 'manu67',
        userName: 'Manu67',
        netDistance: 259,
        exactDistance: 259,
        lastPower: 220,
        lastStrokeRate: 28,
        lastPace: 112,
        status: 'in_progress',
        isBot: false,
      }[k]),
    },
  ];

  const metrics = RaceManager.toLiveMetrics(rows, null);
  assert.equal(metrics.length, 1, 'Expected strictly 1 kayak per userId');
  assert.equal(metrics[0].dist, 259, 'Expected deduplicated kayak to keep highest distance');
  assert.equal(metrics[0].watts, 220, 'Expected deduplicated kayak to keep active watts');
});

test('Bug 2: startOrResetPrivateRace rejects guest, anonymous, and non-organizer admin on strict early start', () => {
  const rm = RaceManager.getInstance();
  const created = rm.createPrivateRace({
    title: 'Duel Manu67 vs Manu',
    targetDistance: 2000,
    hostUserId: 'manu67_id',
    hostUserName: 'Manu67',
    maxParticipants: 4,
  });

  // Guest attempt
  const guestAttempt = rm.startOrResetPrivateRace(created.id, {
    hostUserId: 'manu_guest_id',
    isAdmin: false,
    countdownSeconds: 15,
  });
  assert.equal(guestAttempt.statusCode, 403, 'Guest must be rejected with 403');

  // Admin who is NOT the organizer must also be rejected on early start
  const adminGuestAttempt = rm.startOrResetPrivateRace(created.id, {
    hostUserId: 'other_admin_id',
    isAdmin: true,
    countdownSeconds: 15,
  });
  assert.equal(adminGuestAttempt.statusCode, 403, 'Non-organizer admin must be rejected with 403');

  // Anonymous attempt must be rejected
  const anonAttempt = rm.startOrResetPrivateRace(created.id, {
    hostUserId: 'anonymous',
    isAdmin: false,
    countdownSeconds: 15,
  });
  assert.equal(anonAttempt.statusCode, 403, 'Anonymous must be rejected with 403');

  // HostName-only spoofing attempt must be rejected
  const nameSpoofAttempt = rm.startOrResetPrivateRace(created.id, {
    hostUserId: 'Manu67',
    isAdmin: false,
    countdownSeconds: 15,
  });
  assert.equal(nameSpoofAttempt.statusCode, 403, 'Spoofing hostUserName must be rejected with 403');

  rm.closePrivateRace(created.id, 'manu67_id', true);
});

test('Bug 3: ingestTelemetry rejects missing explicit raceId (no silent fallback to public race)', async () => {
  let statusCode = 0;
  let bodyOut = null;
  const req = {
    body: {
      userId: 'manu_guest_id',
      metrics: { distanceM: 120, powerWatts: 180, strokeRate: 26 },
    },
    headers: {},
    originalUrl: '/api/v1/telemetry',
    path: '/telemetry',
  };
  const res = {
    status(code) {
      statusCode = code;
      return this;
    },
    json(payload) {
      bodyOut = payload;
      return this;
    },
  };

  await TelemetryController.ingestTelemetry(req, res);
  assert.equal(statusCode, 400, 'Missing raceId must be rejected with 400');
  assert.equal(bodyOut?.success, false);
});

test('Doublon/Identite: guest sharing hostUserName is not merged with organizer and keeps separate lane', () => {
  const rm = RaceManager.getInstance();
  const created = rm.createPrivateRace({
    title: 'Duel Homonyme',
    targetDistance: 2000,
    hostUserId: 'manu67_org_uid',
    hostUserName: 'Manu67',
    maxParticipants: 4,
  });

  const orgJoin = rm.joinPrivateRace(created.id, 'manu67_org_uid', 'Manu67', 'FR', {
    viaPin: true,
    isDeviceAuthenticated: true,
  });
  assert.ok(!('error' in orgJoin), 'Organizer join should succeed');

  // Guest joins with a different userId but exact same display name
  const guestJoin = rm.joinPrivateRace(created.id, 'manu_guest_uid', 'Manu67', 'FR', {
    viaPin: true,
    isDeviceAuthenticated: true,
  });
  assert.ok(!('error' in guestJoin), 'Guest join should succeed');
  assert.notEqual(guestJoin.lane, orgJoin.lane, 'Guest must get a distinct lane');
  assert.equal(created.participants.size, 2, 'Strictly 2 participants in race');

  const rows = [
    {
      get: (k) => ({
        userId: 'manu67_org_uid',
        userName: 'Manu67',
        netDistance: 0,
        exactDistance: 0,
        lastPower: 0,
        lastStrokeRate: 0,
        lastPace: 120,
        status: 'in_progress',
        isBot: false,
      }[k]),
    },
    {
      get: (k) => ({
        userId: 'manu_guest_uid',
        userName: 'Manu67',
        netDistance: 120,
        exactDistance: 120,
        lastPower: 195,
        lastStrokeRate: 26,
        lastPace: 118,
        status: 'in_progress',
        isBot: false,
      }[k]),
    },
  ];

  const live = RaceManager.toLiveMetrics(rows, created);
  assert.equal(live.length, 2, 'toLiveMetrics must keep both distinct userIds');
  const orgMetric = live.find((m) => m.userId === 'manu67_org_uid');
  const guestMetric = live.find((m) => m.userId === 'manu_guest_uid');
  assert.equal(orgMetric.dist, 0, 'Organizer distance must remain 0');
  assert.equal(guestMetric.dist, 120, 'Guest distance must be 120');

  rm.closePrivateRace(created.id, 'manu67_org_uid', true);
});

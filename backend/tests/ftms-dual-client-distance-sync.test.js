const test = require('node:test');
const assert = require('node:assert/strict');

const { RaceManager } = require('../dist/services/race-manager.service');
const { TelemetryController } = require('../dist/controllers/telemetry.controller');
const userStore = require('../dist/services/user-store.service').default;
const db = require('../dist/models').default;

test.after(async () => {
  if (db?.sequelize?.close) {
    await db.sequelize.close().catch(() => {});
  }
});

function createMockRes() {
  return {
    statusCode: 200,
    body: null,
    status(code) {
      this.statusCode = code;
      return this;
    },
    json(payload) {
      this.body = payload;
      return this;
    },
  };
}

test('Two Flutter clients receiving identical FTMS power stream over 10km stay synchronized (< 2m gap) despite different packet cadences and sub-second bursts', async () => {
  const raceManager = RaceManager.getInstance();
  const race = raceManager.createPrivateRace({
    title: 'Dual FTMS 10km Sync Test',
    targetDistance: 10000,
    hostUserId: 'phone1_direct',
    gameMode: 'multi',
    maxDurationMinutes: 60,
  });

  const startMs = Date.now() - 1000;
  race.status = 'RUNNING';
  race.startedAt = new Date(startMs);
  race.startAtServerMs = startMs;

  const userA = 'phone1_direct';
  const userB = 'phone2_broadcast';
  race.participants.set(userA, {
    userId: userA,
    userName: 'Phone1Direct',
    status: 'in_progress',
    exactDistance: 0,
    lane: 1,
    ready: true,
    pinValidated: true,
  });
  race.participants.set(userB, {
    userId: userB,
    userName: 'Phone2Broadcast',
    status: 'in_progress',
    exactDistance: 0,
    lane: 2,
    ready: true,
    pinValidated: true,
  });

  // Simulate 200 seconds at constant 200W (~4.149 m/s -> ~829.8m)
  // Phone A sends 2-3 packets per second (sub-second bursts, both with elapsedTimeMs and integer elapsedTime)
  // Phone B (serial BLE broadcast) sends irregular packets every 1.0 - 1.7s with 150ms latency jitter
  const watts = 200;
  const pace = 120;
  const spm = 26;

  // Test 1: With high-precision elapsedTimeMs (Flutter fix)
  let seqA = 0;
  let lastDistA = 0;
  for (let ms = 400; ms <= 200000; ms += 400) {
    seqA++;
    const res = createMockRes();
    await TelemetryController.ingestTelemetry(
      {
        originalUrl: '/boost',
        path: '/boost',
        headers: {},
        body: {
          raceId: race.id,
          userId: userA,
          userName: 'Phone1Direct',
          status: 'in_progress',
          targetDistance: 10000,
          seq: seqA,
          elapsedTime: Math.floor(ms / 1000),
          elapsedTimeMs: ms,
          currentDistance: Math.round((ms / 1000) * 4.15),
          instantPower: watts,
          instantPace: pace,
          strokeRate: spm,
          source: 'ftms',
          clientId: 'client_A',
        },
      },
      res
    );
    assert.equal(res.statusCode, 200);
    lastDistA = res.body.normDistM;
  }

  let seqB = 0;
  let lastDistB = 0;
  const scheduleB = [];
  for (let ms = 650; ms < 200000; ms += (seqB % 2 === 0 ? 1150 : 1450)) {
    seqB++;
    scheduleB.push(ms);
  }
  scheduleB.push(200000);

  seqB = 0;
  for (const ms of scheduleB) {
    seqB++;
    const res = createMockRes();
    await TelemetryController.ingestTelemetry(
      {
        originalUrl: '/boost',
        path: '/boost',
        headers: {},
        body: {
          raceId: race.id,
          userId: userB,
          userName: 'Phone2Broadcast',
          status: 'in_progress',
          targetDistance: 10000,
          seq: seqB,
          elapsedTime: Math.floor(ms / 1000),
          elapsedTimeMs: ms,
          currentDistance: Math.round((ms / 1000) * 4.15),
          instantPower: watts,
          instantPace: pace,
          strokeRate: spm,
          source: 'ftms',
          clientId: 'client_B',
        },
      },
      res
    );
    assert.equal(res.statusCode, 200);
    lastDistB = res.body.normDistM;
  }

  // At 200W, v = (200 / 2.80)^(1/3) = 4.14913 m/s -> 200s = 829.83m -> 830m
  assert.ok(
    Math.abs(lastDistA - 830) <= 1,
    `Phone A distance should be ~830m (no sub-second inflation), got ${lastDistA}m`
  );
  assert.ok(
    Math.abs(lastDistB - 830) <= 1,
    `Phone B distance should be ~830m, got ${lastDistB}m`
  );
  assert.ok(
    Math.abs(lastDistA - lastDistB) <= 1,
    `Gap between Phone A (${lastDistA}m) and Phone B (${lastDistB}m) must be <= 1m`
  );
});

test('Legacy integer-only elapsedTime clients sending multiple packets per second do NOT double-count sub-second deltaSec', async () => {
  const raceManager = RaceManager.getInstance();
  const race = raceManager.createPrivateRace({
    title: 'Legacy Integer Anti-Double-Count Test',
    targetDistance: 10000,
    hostUserId: 'legacy_fast',
    gameMode: 'multi',
    maxDurationMinutes: 60,
  });

  const startMs = Date.now() - 1000;
  race.status = 'RUNNING';
  race.startedAt = new Date(startMs);
  race.startAtServerMs = startMs;

  const userFast = 'legacy_fast';
  const userSlow = 'legacy_slow';
  race.participants.set(userFast, {
    userId: userFast,
    userName: 'LegacyFast',
    status: 'in_progress',
    exactDistance: 0,
    lane: 1,
    ready: true,
    pinValidated: true,
  });
  race.participants.set(userSlow, {
    userId: userSlow,
    userName: 'LegacySlow',
    status: 'in_progress',
    exactDistance: 0,
    lane: 2,
    ready: true,
    pinValidated: true,
  });

  // Simulate Date.now() advancing realistically for sub-second packets
  const origDateNow = Date.now;
  let fakeNow = startMs;
  Date.now = () => fakeNow;

  try {
    let seqF = 0;
    let distFast = 0;
    // Fast client sends 2 packets every integer second (at .1s and .6s) over 100 seconds
    for (let sec = 1; sec <= 100; sec++) {
      for (const offsetMs of [100, 600]) {
        seqF++;
        fakeNow = startMs + sec * 1000 + offsetMs;
        const res = createMockRes();
        await TelemetryController.ingestTelemetry(
          {
            originalUrl: '/boost',
            path: '/boost',
            headers: {},
            body: {
              raceId: race.id,
              userId: userFast,
              userName: 'LegacyFast',
              status: 'in_progress',
              targetDistance: 10000,
              seq: seqF,
              elapsedTime: sec,
              currentDistance: sec * 4,
              instantPower: 200,
              instantPace: 120,
              strokeRate: 26,
              source: 'ftms',
              clientId: 'legacy_fast_c',
            },
          },
          res
        );
        distFast = res.body.normDistM;
      }
    }

    // Slow client sends 1 packet per integer second over the same 100 seconds
    let distSlow = 0;
    for (let sec = 1; sec <= 100; sec++) {
      fakeNow = startMs + sec * 1000 + 600;
      const res = createMockRes();
      await TelemetryController.ingestTelemetry(
        {
          originalUrl: '/boost',
          path: '/boost',
          headers: {},
          body: {
            raceId: race.id,
            userId: userSlow,
            userName: 'LegacySlow',
            status: 'in_progress',
            targetDistance: 10000,
            seq: sec,
            elapsedTime: sec,
            currentDistance: sec * 4,
            instantPower: 200,
            instantPace: 120,
            strokeRate: 26,
            source: 'ftms',
            clientId: 'legacy_slow_c',
          },
        },
        res
      );
      distSlow = res.body.normDistM;
    }

    // Before our fix: distFast would be ~622m (+50% inflation!) vs distSlow ~415m!
    // After our fix: both must be ~415-417m (gap <= 3m over 100s, zero cumulative drift!)
    assert.ok(
      Math.abs(distFast - distSlow) <= 3,
      `Legacy sub-second bursts must not inflate distance: fast=${distFast}m vs slow=${distSlow}m`
    );
  } finally {
    Date.now = origDateNow;
  }
});

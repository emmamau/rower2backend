const test = require('node:test');
const assert = require('node:assert/strict');

const { RaceManager } = require('../dist/services/race-manager.service');
const { TelemetryController } = require('../dist/controllers/telemetry.controller');
const { SocketGateway } = require('../dist/websocket/socket.gateway');
const socketGateway = SocketGateway.getInstance();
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

test('Hot path ingestTelemetry handles 50 concurrent racers without Activities.findAll storm and throttles WS broadcasts', async () => {
  const raceManager = RaceManager.getInstance();
  const race = raceManager.createPrivateRace({
    title: 'Load Optimization 50 Racers',
    targetDistance: 2000,
    hostUserId: 'host_load_opt',
    maxDurationMinutes: 20,
    maxParticipants: 100,
  });
  const raceId = race.id;
  race.status = 'RUNNING';
  race.startedAt = new Date(Date.now() - 10_000);
  race.startAtServerMs = Date.now() - 10_000;

  const origFindAll = db.activities.findAll;
  const origFindByPk = db.activities.findByPk;
  let findAllCalls = 0;
  let findByPkCalls = 0;

  db.activities.findAll = async (opts) => {
    if (opts?.where?.activityId === raceId) {
      findAllCalls += 1;
    }
    return [];
  };
  db.activities.findByPk = async (pk) => {
    if (pk && String(pk).startsWith(`${raceId}_`)) {
      findByPkCalls += 1;
    }
    return null;
  };

  const emittedEvents = [];
  const prevIo = socketGateway.io;
  socketGateway.io = {
    to(room) {
      return {
        emit(event, payload) {
          emittedEvents.push({ room, event, payload });
        },
      };
    },
    emit(event, payload) {
      emittedEvents.push({ room: '*', event, payload });
    },
  };
  socketGateway.clearRaceSequence(raceId);

  try {
    // Seed 50 racers in RAM (simulating already-started race after 1st packet)
    const count = 50;
    for (let i = 1; i <= count; i++) {
      const uid = `load_racer_${i}`;
      race.participants.set(uid, {
        userId: uid,
        userName: `Racer ${i}`,
        country: 'France',
        status: 'in_progress',
        exactDistance: 50,
        lane: i,
        isBot: false,
        hasLeft: false,
        ready: true,
        activeTelemetrySource: 'garmin',
        activeTelemetryClientId: `dev_${i}`,
        lastTelemetrySeq: 1,
        lastClientElapsedSec: 12,
        lastElapsedSec: 12,
        lastTelemetryAtMs: Date.now() - 2000,
      });
      userStore.recordActivity({
        id: `${raceId}_${uid}`,
        activityId: raceId,
        userId: uid,
        userName: `Racer ${i}`,
        country: 'France',
        status: 'in_progress',
        netDistance: 50,
        exactDistance: 50,
        currentDistance: 50,
        targetDistance: 2000,
        elapsedTime: 12,
        lastPower: 220,
        lastPace: 117,
        lastStrokeRate: 28,
        isBot: false,
      });
      // Mark as freshly flushed so intermediate tick does not trigger DB flush
      TelemetryController.lastActivityDbFlushMs?.set?.(`${raceId}_${uid}`, Date.now());
    }

    // Reset counters right before the 50-racer hot-path burst (ignores any setup/background calls)
    findAllCalls = 0;
    findByPkCalls = 0;

    const t0 = Date.now();
    // Send 50 concurrent telemetry packets (1 per racer)
    const responses = await Promise.all(
      Array.from({ length: count }, async (_, idx) => {
        const i = idx + 1;
        const uid = `load_racer_${i}`;
        const req = {
          originalUrl: '/api/garmin/boost',
          path: '/api/garmin/boost',
          headers: {},
          body: {
            raceId,
            userId: uid,
            userName: `Racer ${i}`,
            country: 'France',
            deviceId: `dev_${i}`,
            seq: 2,
            elapsedTime: 14.5,
            elapsedTimeMs: 14500,
            currentDistance: 62,
            instantPower: 220,
            instantPace: 117,
            strokeRate: 28,
            status: 'in_progress',
            targetDistance: 2000,
          },
        };
        const res = createMockRes();
        await TelemetryController.ingestTelemetry(req, res);
        return res;
      })
    );
    const elapsedMs = Date.now() - t0;

    for (const r of responses) {
      assert.equal(r.statusCode, 200);
      assert.equal(r.body.accepted, true);
      assert.equal(r.body.tot, count);
      assert.ok(r.body.normDistM > 50, `Expected progress > 50m, got ${r.body.normDistM}`);
    }

    // Zero full-table Activities.findAll() scans during in_progress hot path
    assert.equal(findAllCalls, 0, `Expected 0 Activities.findAll calls during in_progress, got ${findAllCalls}`);
    // Zero Activities.findByPk() reads on cached in-memory activities
    assert.equal(findByPkCalls, 0, `Expected 0 Activities.findByPk calls on hot path, got ${findByPkCalls}`);
    // 50 concurrent packets should coalesce into 1 leading WS broadcast immediately (not 50!)
    const lbEmits = emittedEvents.filter((e) => e.event === 'race:leaderboard_update');
    assert.ok(lbEmits.length <= 2, `Expected throttled WS broadcasts <= 2, got ${lbEmits.length}`);
    // Must complete very fast (< 1000ms total for 50 concurrent requests)
    assert.ok(elapsedMs < 1000, `Expected 50 packets < 1000ms, took ${elapsedMs}ms`);
  } finally {
    db.activities.findAll = origFindAll;
    db.activities.findByPk = origFindByPk;
    socketGateway.clearRaceSequence(raceId);
    socketGateway.io = prevIo;
  }
});

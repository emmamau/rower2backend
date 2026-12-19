import test from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const { RaceManager } = require('../dist/services/race-manager.service.js');
const { SocketGateway } = require('../dist/websocket/socket.gateway.js');

function makeRow(data) {
  return {
    ...data,
    get(key) {
      return data[key];
    },
  };
}

test('RaceManager.toLiveMetrics preserves explicit 0 watts/spm and exposes finishedAtMs and playerSeq', () => {
  const finishTime1 = new Date('2026-12-19T12:00:00.120Z');
  const finishTime2 = new Date('2026-12-19T12:00:00.480Z');

  const race = {
    id: 'race_sync_3p',
    type: 'PRIVATE_INVITE',
    status: 'RUNNING',
    targetDistance: 1000,
    participants: new Map([
      ['u1', { userId: 'u1', userName: 'Alice', lane: 1, ready: true, connectionState: 'READY', lastTelemetrySeq: 14 }],
      ['u2', { userId: 'u2', userName: 'Bob', lane: 2, ready: true, connectionState: 'READY', lastTelemetrySeq: 19 }],
      ['u3', { userId: 'u3', userName: 'Chloe', lane: 3, ready: true, connectionState: 'READY', lastTelemetrySeq: 11 }],
    ]),
  };

  const rows = [
    makeRow({
      userId: 'u2',
      userName: 'Bob',
      netDistance: 1000,
      exactDistance: 1000,
      lastPower: 0,
      avgPower: 250,
      lastStrokeRate: 0,
      avgStrokeRate: 30,
      lastPace: 112,
      status: 'finished',
      elapsedTime: 224,
      finishedAt: finishTime2,
    }),
    makeRow({
      userId: 'u1',
      userName: 'Alice',
      netDistance: 1000,
      exactDistance: 1000,
      lastPower: 0,
      avgPower: 260,
      lastStrokeRate: 0,
      avgStrokeRate: 31,
      lastPace: 111,
      status: 'finished',
      elapsedTime: 224,
      finishedAt: finishTime1,
    }),
    makeRow({
      userId: 'u3',
      userName: 'Chloe',
      netDistance: 740,
      exactDistance: 740.3,
      // Explicitly stopped rowing: must NOT fall back to avgPower/avgStrokeRate
      lastPower: 0,
      avgPower: 210,
      lastStrokeRate: 0,
      avgStrokeRate: 27,
      lastPace: 120,
      status: 'in_progress',
      elapsedTime: 224,
    }),
  ];

  const sorted = RaceManager.sortRanking(rows);
  assert.equal(sorted[0].get('userId'), 'u1', 'Earlier finishedAtMs must win tie-break within same second');
  assert.equal(sorted[1].get('userId'), 'u2');
  assert.equal(sorted[2].get('userId'), 'u3');

  const live = RaceManager.toLiveMetrics(sorted, race);
  assert.equal(live.length, 3);
  assert.equal(live[0].userId, 'u1');
  assert.equal(live[0].finishedAtMs, finishTime1.getTime());
  assert.equal(live[0].playerSeq, 14);
  assert.equal(live[0].speedMs, 0);

  assert.equal(live[1].userId, 'u2');
  assert.equal(live[1].finishedAtMs, finishTime2.getTime());
  assert.equal(live[1].playerSeq, 19);

  // Stopped player must report 0 watts, 0 spm, 0 speedMs (no ghost extrapolation)
  assert.equal(live[2].userId, 'u3');
  assert.equal(live[2].watts, 0);
  assert.equal(live[2].spm, 0);
  assert.equal(live[2].speedMs, 0);
  assert.equal(live[2].playerSeq, 11);
});

test('SocketGateway broadcasts 3-player updates and player_finished with finishedAtMs to room', () => {
  const gateway = SocketGateway.getInstance();
  const emits = [];
  gateway.io = {
    to(room) {
      return {
        emit(event, payload) {
          emits.push({ room, event, payload });
        },
      };
    },
    emit(event, payload) {
      emits.push({ room: '*', event, payload });
    },
  };
  gateway.clearRaceSequence('race_multi_broadcast');

  const finishMs = Date.now();
  gateway.broadcastLeaderboard('race_multi_broadcast', [
    { lane: 1, userId: 'u1', name: 'P1', dist: 500, exactDist: 500, speedMs: 4.2, split: 119, watts: 210, spm: 28, status: 'in_progress', playerSeq: 5 },
    { lane: 2, userId: 'u2', name: 'P2', dist: 495, exactDist: 495, speedMs: 4.1, split: 121, watts: 200, spm: 27, status: 'in_progress', playerSeq: 6 },
    { lane: 3, userId: 'u3', name: 'P3', dist: 490, exactDist: 490, speedMs: 4.0, split: 124, watts: 190, spm: 26, status: 'in_progress', playerSeq: 4 },
  ]);
  gateway.broadcastPlayerFinished('race_multi_broadcast', {
    userId: 'u1',
    userName: 'P1',
    rank: 1,
    elapsedTime: 120,
    finishedAtMs: finishMs,
    distance: 1000,
    telemetrySource: 'ftms',
  });

  const lbEvent = emits.find((e) => e.room === 'race:race_multi_broadcast' && e.event === 'race:leaderboard_update');
  const finEvent = emits.find((e) => e.room === 'race:race_multi_broadcast' && e.event === 'race:player_finished');

  assert.ok(lbEvent);
  assert.equal(lbEvent.payload.leaderboard.length, 3);
  assert.equal(lbEvent.payload.leaderboard[2].playerSeq, 4);
  assert.ok(finEvent);
  assert.equal(finEvent.payload.finishedAtMs, finishMs);
  assert.equal(finEvent.payload.elapsedTime, 120);
  assert.equal(finEvent.payload.userId, 'u1');
});

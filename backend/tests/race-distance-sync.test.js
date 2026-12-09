import test from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const { SocketGateway } = require('../dist/websocket/socket.gateway.js');

test('SocketGateway: broadcastLeaderboard assigns monotonic seq per race and join_race emits snapshot', async () => {
  const gateway = SocketGateway.getInstance();
  const roomEmits = [];
  const socketEmits = [];

  // Mock Socket.IO server
  const fakeIo = {
    to(room) {
      return {
        emit(event, payload) {
          roomEmits.push({ room, event, payload });
        },
      };
    },
    emit(event, payload) {
      roomEmits.push({ room: '*', event, payload });
    },
  };
  gateway.io = fakeIo;
  gateway.clearRaceSequence('race-sync-1');

  const leaderboard1 = [
    { lane: 1, userId: 'u1', name: 'Alice', dist: 120.5, exactDist: 120.5, speedMs: 4.1, split: 122, watts: 200, spm: 28, status: 'in_progress' },
    { lane: 2, userId: 'u2', name: 'Bob', dist: 118.2, exactDist: 118.2, speedMs: 4.0, split: 125, watts: 190, spm: 27, status: 'in_progress' },
  ];

  gateway.broadcastLeaderboard('race-sync-1', leaderboard1);
  gateway.broadcastLeaderboard('race-sync-1', leaderboard1);

  const raceUpdates = roomEmits.filter((e) => e.room === 'race:race-sync-1' && e.event === 'race:leaderboard_update');
  assert.equal(raceUpdates.length, 2);
  assert.equal(raceUpdates[0].payload.seq, 1);
  assert.equal(raceUpdates[1].payload.seq, 2);
  assert.ok(raceUpdates[1].payload.timestamp >= raceUpdates[0].payload.timestamp);

  // Register snapshot provider and simulate join_race reconnect
  gateway.registerRaceSnapshotProvider(async (raceId) => {
    if (raceId !== 'race-sync-1') return null;
    return {
      status: 'RUNNING',
      statusDetails: { targetDistance: 1000, startAtServerMs: Date.now() - 30000 },
      leaderboard: leaderboard1,
    };
  });

  const fakeSocket = {
    id: 'sock-reconnect-1',
    connected: true,
    emit(event, payload) {
      socketEmits.push({ event, payload });
    },
  };

  await gateway.emitJoinSnapshot(fakeSocket, 'race-sync-1');
  const statusSnap = socketEmits.find((e) => e.event === 'race:status_change');
  const lbSnap = socketEmits.find((e) => e.event === 'race:leaderboard_update');

  assert.ok(statusSnap, 'join_race must emit race:status_change snapshot');
  assert.equal(statusSnap.payload.status, 'RUNNING');
  assert.ok(lbSnap, 'join_race must emit race:leaderboard_update snapshot');
  assert.equal(lbSnap.payload.seq, 2);
  assert.equal(lbSnap.payload.leaderboard.length, 2);
  assert.equal(lbSnap.payload.leaderboard[0].exactDist, 120.5);
});

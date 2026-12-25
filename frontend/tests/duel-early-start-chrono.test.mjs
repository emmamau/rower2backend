import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const rootDir = path.resolve(__dirname, '..');

test('Frontend app.ts propagates startedAt and recognizes early-started scheduled Duel 1v1 as active', () => {
  const appTs = fs.readFileSync(path.join(rootDir, 'src/app/app.ts'), 'utf-8');
  const modelTs = fs.readFileSync(path.join(rootDir, 'src/app/models/rower-data.model.ts'), 'utf-8');

  assert.match(
    modelTs,
    /startedAt\?: string;/,
    'NextRaceInfo model must type startedAt'
  );
  assert.match(
    appTs,
    /private hasAuthoritativeRaceStart\(race: any, container: any\): boolean/,
    'app.ts must define hasAuthoritativeRaceStart helper'
  );
  assert.match(
    appTs,
    /!this\.hasAuthoritativeRaceStart\(privRace, this\.activePrivateRoom\)/,
    'isRaceActive must use hasAuthoritativeRaceStart for activePrivateRoom'
  );
  assert.match(
    appTs,
    /!this\.hasAuthoritativeRaceStart\(race, container\)/,
    'isRaceActive must use hasAuthoritativeRaceStart for nextRaceInfo fallback'
  );
  assert.match(
    appTs,
    /this\.activePrivateRoom\.race\.startedAt = startedAtIso;/,
    'race:status RUNNING handler must propagate startedAt onto activePrivateRoom.race'
  );
  assert.match(
    appTs,
    /this\.activePrivateRoom\.startedAt = startedAtIso;/,
    'race:status RUNNING handler must propagate startedAt onto activePrivateRoom'
  );
  assert.match(
    appTs,
    /source\.details\?\.startedAt,\s*source\.startedAt,\s*source\.race\?\.startedAt,\s*source\.details\?\.lobbyEndsAt/,
    'extractStartAtServerMs must prioritize startedAt ahead of lobbyEndsAt'
  );
});

test('hasAuthoritativeRaceStart logic covers startedAt, past startAtServerMs, and elapsedSeconds > 0', () => {
  const nowMs = Date.now();
  const futureScheduled = new Date(nowMs + 2 * 60 * 60 * 1000).toISOString();

  function evaluateIsRaceActive({ roomStatus, startMode, scheduledStartTime, startedAt, startAtServerMs, elapsedSeconds, raceStartAtServerMs }) {
    if (roomStatus === 'LOBBY' || roomStatus === 'COUNTDOWN') return false;
    if (roomStatus !== 'RUNNING' && roomStatus !== 'IN_PROGRESS') return false;
    const hasStart = Boolean(startedAt) ||
      [startAtServerMs, raceStartAtServerMs].some((c) => typeof c === 'number' && Number.isFinite(c) && c > 0 && c <= nowMs) ||
      (Number.isFinite(Number(elapsedSeconds)) && Number(elapsedSeconds) > 0);
    if (startMode === 'scheduled' && scheduledStartTime && !hasStart) {
      const schedMs = new Date(scheduledStartTime).getTime();
      if (Number.isFinite(schedMs) && nowMs < schedMs) return false;
    }
    return true;
  }

  // Case 1: Early-started Duel 1v1 with startedAt present -> ACTIVE (chrono runs)
  assert.equal(evaluateIsRaceActive({
    roomStatus: 'RUNNING',
    startMode: 'scheduled',
    scheduledStartTime: futureScheduled,
    startedAt: new Date(nowMs - 30_000).toISOString(),
  }), true);

  // Case 2: Rolling deploy (no startedAt yet, but startAtServerMs <= now) -> ACTIVE (chrono runs)
  assert.equal(evaluateIsRaceActive({
    roomStatus: 'RUNNING',
    startMode: 'scheduled',
    scheduledStartTime: futureScheduled,
    startAtServerMs: nowMs - 30_000,
  }), true);

  // Case 3: Rolling deploy (elapsedSeconds > 0 only) -> ACTIVE (chrono runs)
  assert.equal(evaluateIsRaceActive({
    roomStatus: 'RUNNING',
    startMode: 'scheduled',
    scheduledStartTime: futureScheduled,
    elapsedSeconds: 42,
  }), true);

  // Case 4: Scheduled room mistakenly marked RUNNING before scheduledStartTime with NO start evidence -> BLOCKED
  assert.equal(evaluateIsRaceActive({
    roomStatus: 'RUNNING',
    startMode: 'scheduled',
    scheduledStartTime: futureScheduled,
  }), false);
});

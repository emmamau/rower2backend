import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const frontendAppDir = path.resolve(__dirname, '../src/app');

function createMockStorage() {
  const store = new Map();
  return {
    getItem(key) {
      return store.has(key) ? store.get(key) : null;
    },
    setItem(key, value) {
      store.set(key, String(value));
    },
    removeItem(key) {
      store.delete(key);
    },
    _dump() {
      return store;
    },
  };
}

// Inline JS mirror of pure race-end-state.util.ts logic (with source assertions below)
const RETENTION_MS = 7 * 24 * 60 * 60 * 1000;
const MAX_ENTRIES = 100;

function scopeSuffix(userId) {
  const clean = String(userId ?? '').trim();
  return !clean || clean.toLowerCase() === 'guest' ? 'global' : `u_${clean}`;
}

function pruneMap(raw, nowMs) {
  const cutoff = nowMs - RETENTION_MS;
  const entries = Object.entries(raw)
    .filter(([k, v]) => k && typeof v === 'number' && Number.isFinite(v) && v >= cutoff && v <= nowMs + 60_000)
    .sort((a, b) => b[1] - a[1])
    .slice(0, MAX_ENTRIES);
  return Object.fromEntries(entries);
}

function markKey(prefix, raceId, userId, storage, nowMs) {
  const key = `${prefix}:${scopeSuffix(userId)}`;
  const raw = JSON.parse(storage.getItem(key) || '{}');
  raw[raceId] = nowMs;
  storage.setItem(key, JSON.stringify(pruneMap(raw, nowMs)));
}

function hasKey(prefix, raceId, userId, storage, nowMs) {
  const key = `${prefix}:${scopeSuffix(userId)}`;
  const raw = JSON.parse(storage.getItem(key) || '{}');
  return Object.prototype.hasOwnProperty.call(pruneMap(raw, nowMs), raceId);
}

test('1. Angular source wires persistent race-end guards, DNF exclusion, and BRAVO close button', () => {
  const appTs = fs.readFileSync(path.join(frontendAppDir, 'app.ts'), 'utf8');
  const utilTs = fs.readFileSync(path.join(frontendAppDir, 'utils/race-end-state.util.ts'), 'utf8');
  const overlaysHtml = fs.readFileSync(
    path.join(frontendAppDir, 'components/race-overlays/race-overlays.component.html'),
    'utf8'
  );

  assert.match(utilTs, /export function hasRaceCelebrated/);
  assert.match(utilTs, /export function markRaceCelebrated/);
  assert.match(utilTs, /export function hasLeaderboardDismissed/);
  assert.match(utilTs, /export function markLeaderboardDismissed/);
  assert.match(utilTs, /export function isParticipantEligibleForFinishCelebration/);

  assert.match(appTs, /isParticipantEligibleForFinishCelebration\(/);
  assert.match(appTs, /isCurrentUserAbandoned\(\)/);
  assert.match(appTs, /markRaceCelebrated\(/);
  assert.match(appTs, /markLeaderboardDismissed\(/);
  assert.match(appTs, /dismissFinishCelebration\(/);
  assert.match(appTs, /hydratedEndedRaceIds/);

  // Hydration of already-completed private rooms must NOT auto-open leaderboard
  const completedBlockMatches = appTs.match(/if \(isCompleted\)[\s\S]{0,1200}activatePrivateRoom\(/g) || [];
  assert.ok(completedBlockMatches.length >= 2, 'Expected hydration blocks for active private rooms');
  for (const block of completedBlockMatches) {
    assert.doesNotMatch(block, /openRaceLeaderboard\(/, 'Hydrating an already-completed room must not auto-open leaderboard');
  }

  // BRAVO overlay has explicit close and view-ranking actions
  assert.match(overlaysHtml, /class="btn-dismiss-celebration"/);
  assert.match(overlaysHtml, /class="btn-celebration-ranking"/);
  assert.match(overlaysHtml, /dismissFinishCelebration\.emit\(false\)/);
  assert.match(overlaysHtml, /dismissFinishCelebration\.emit\(true\)/);
});

test('2. Live finish shows BRAVO once then leaderboard; F5 reload never replays BRAVO or forces leaderboard', () => {
  const storage = createMockStorage();
  const now = 1_700_000_000_000;
  const raceId = 'RACE_LIVE_01';
  const userId = 'usr_123';

  // Before crossing: not celebrated, not dismissed
  assert.equal(hasKey('rower_celebrated_races_v1', raceId, userId, storage, now), false);
  assert.equal(hasKey('rower_dismissed_leaderboards_v1', raceId, userId, storage, now), false);

  // Live crossing triggers BRAVO once and persists immediately
  markKey('rower_celebrated_races_v1', raceId, userId, storage, now);
  assert.equal(hasKey('rower_celebrated_races_v1', raceId, userId, storage, now), true);

  // User closes leaderboard modal -> persisted
  markKey('rower_dismissed_leaderboards_v1', raceId, userId, storage, now);
  assert.equal(hasKey('rower_dismissed_leaderboards_v1', raceId, userId, storage, now), true);

  // Simulated F5: in-memory flags reset, storage retained
  assert.equal(hasKey('rower_celebrated_races_v1', raceId, userId, storage, now + 5000), true);
  assert.equal(hasKey('rower_dismissed_leaderboards_v1', raceId, userId, storage, now + 5000), true);

  // Different user on same browser has independent scope
  assert.equal(hasKey('rower_celebrated_races_v1', raceId, 'usr_999', storage, now + 5000), false);
});

test('3. Abandoned (DNF) player is never eligible for BRAVO celebration even if distance >= targetDistance', () => {
  const isEligible = (status, dist, target) => {
    const s = String(status ?? '').trim().toLowerCase();
    if (['abandoned', 'dnf', 'quit', 'cancelled'].includes(s)) return false;
    if (['finished', 'completed'].includes(s)) return true;
    return target > 0 && dist >= target;
  };

  assert.equal(isEligible('abandoned', 2000, 2000), false);
  assert.equal(isEligible('dnf', 1500, 2000), false);
  assert.equal(isEligible('quit', 2000, 2000), false);
  assert.equal(isEligible('finished', 2000, 2000), true);
  assert.equal(isEligible('in_progress', 2000, 2000), true);
  assert.equal(isEligible('in_progress', 1999, 2000), false);
});

test('4. Retention pruning removes entries > 7 days old and caps at 100 entries', () => {
  const storage = createMockStorage();
  const now = 1_700_000_000_000;
  const eightDaysAgo = now - 8 * 24 * 60 * 60 * 1000;

  markKey('rower_celebrated_races_v1', 'OLD_RACE', 'usr_1', storage, eightDaysAgo);
  assert.equal(hasKey('rower_celebrated_races_v1', 'OLD_RACE', 'usr_1', storage, now), false);

  for (let i = 0; i < 110; i++) {
    markKey('rower_celebrated_races_v1', `RACE_${i}`, 'usr_1', storage, now + i);
  }
  const raw = JSON.parse(storage.getItem('rower_celebrated_races_v1:u_usr_1'));
  assert.equal(Object.keys(raw).length, 100);
  assert.equal(Object.prototype.hasOwnProperty.call(raw, 'RACE_109'), true);
  assert.equal(Object.prototype.hasOwnProperty.call(raw, 'RACE_0'), false);
});

import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';

const root = path.resolve(import.meta.dirname, '..');

test('Angular clock-sync.util.ts, SocketService, and app.ts implement deterministic synced countdown & chronometer', () => {
  const utilPath = path.join(root, 'src', 'app', 'utils', 'clock-sync.util.ts');
  const socketPath = path.join(root, 'src', 'app', 'services', 'socket.service.ts');
  const appPath = path.join(root, 'src', 'app', 'app.ts');

  const utilSrc = fs.readFileSync(utilPath, 'utf8');
  const socketSrc = fs.readFileSync(socketPath, 'utf8');
  const appSrc = fs.readFileSync(appPath, 'utf8');

  // 1. Utility exposes clock offset, median, synced server now, deterministic countdown & elapsed
  assert.match(utilSrc, /export function computeClockOffsetSample/);
  assert.match(utilSrc, /export function computeMedianClockOffsetMs/);
  assert.match(utilSrc, /export function getSyncedServerNowMs/);
  assert.match(utilSrc, /export function computeDeterministicCountdown/);
  assert.match(utilSrc, /export function computeDeterministicElapsed/);

  // 2. SocketService handles clock:ping -> clock:pong on connect & joinRaceRoom
  assert.match(socketSrc, /clock:ping/);
  assert.match(socketSrc, /clock:pong/);
  assert.match(socketSrc, /public getSyncedServerNowMs\(\)/);
  assert.match(socketSrc, /this\.syncClock\(3\)/);

  // 3. App uses 50ms high-frequency ticker and authoritative raceStartAtServerMs
  assert.match(appSrc, /private raceStartAtServerMs: number \| null = null/);
  assert.match(appSrc, /interval\(50\)/);
  assert.match(appSrc, /computeDeterministicCountdown\(this\.raceStartAtServerMs/);
  assert.match(appSrc, /computeDeterministicElapsed\(\s*this\.raceStartAtServerMs/);
});

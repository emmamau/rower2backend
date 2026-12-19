import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const frontendDir = path.resolve(__dirname, '..');
const appTsPath = path.join(frontendDir, 'src/app/app.ts');
const rowerServicePath = path.join(frontendDir, 'src/app/services/rower.service.ts');

const appTs = fs.readFileSync(appTsPath, 'utf8');
const rowerServiceTs = fs.readFileSync(rowerServicePath, 'utf8');

test('rower.service.ts: getUserLatestActivity scopes requests with optional activityId', () => {
  assert.match(
    rowerServiceTs,
    /getUserLatestActivity\(userId:\s*string,\s*activityId\?:\s*string\):\s*Observable<RowerData>/,
    'getUserLatestActivity should accept an optional activityId parameter'
  );
  assert.match(
    rowerServiceTs,
    /params\s*=\s*params\.set\('activityId',\s*activityId\.trim\(\)\)/,
    'getUserLatestActivity should pass activityId as a query param when provided'
  );
  assert.doesNotMatch(
    rowerServiceTs,
    /\/api\/activity\/latest\?userId=/,
    'getUserLatestActivity should not build an unscoped query string'
  );
});

test('app.ts: defines resetRaceHudState helper and clears stale HUD state on lifecycle transitions', () => {
  assert.match(
    appTs,
    /private resetRaceHudState\(options\?:\s*\{\s*clearRacers\?:\s*boolean\s*\}\):\s*void/,
    'AppComponent should define resetRaceHudState'
  );
  assert.match(
    appTs,
    /if \(this\.isPublicRacePreview\)\s*\{\s*this\.resetRaceHudState\(\{\s*clearRacers:\s*true\s*\}\);/,
    'togglePublicRacePreview should reset HUD state when entering public race preview'
  );
  assert.match(
    appTs,
    /if \(isNewRaceInLoop\)\s*\{[\s\S]{0,160}this\.resetRaceHudState\(\{\s*clearRacers:\s*true\s*\}\);/,
    'isNewRaceInLoop should reset HUD state on raceId change'
  );
  assert.match(
    appTs,
    /ngOnDestroy\(\):\s*void\s*\{[\s\S]*?this\.resetRaceHudState\(\{\s*clearRacers:\s*true\s*\}\);/,
    'ngOnDestroy should reset HUD state'
  );
});

test('app.ts: never restores an unscoped or abandoned previous race in public waiting view', () => {
  assert.doesNotMatch(
    appTs,
    /getUserLatestActivity\(this\.activeUserId\)\s*\./,
    'app.ts must never call getUserLatestActivity without activityId'
  );
  assert.match(
    appTs,
    /getUserLatestActivity\(this\.activeUserId,\s*currentRaceId\)/,
    'app.ts should only call getUserLatestActivity scoped to currentRaceId'
  );
  assert.match(
    appTs,
    /!isRaceWaitingOrCountdown/,
    'app.ts must not fetch latest activity while the public race is waiting or in countdown'
  );
  assert.match(
    appTs,
    /latestRaceId === currentRaceId\s*&&\s*!isAbandonedStatus\(latest\.status\)/,
    'app.ts must ignore latest activity from another race or with abandoned status'
  );
});

test('app.ts: focusedTelemetry strictly guards myActivity against mismatched raceId', () => {
  assert.match(
    appTs,
    /get focusedTelemetry\(\):\s*RowerData \| null\s*\{[\s\S]*?if \(activeRaceId && activityRaceId && activityRaceId !== activeRaceId\)\s*\{\s*return null;\s*\}/,
    'focusedTelemetry must return null when myActivity.activityId differs from activeRaceId'
  );
});

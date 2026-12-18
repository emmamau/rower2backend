import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import { fileURLToPath } from 'node:url';
import ts from 'typescript';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const frontendDir = path.resolve(__dirname, '..');

function loadTranspiledModule(relPath) {
  const fullPath = path.resolve(frontendDir, relPath);
  const source = fs.readFileSync(fullPath, 'utf8');
  const transpiled = ts.transpileModule(source, {
    compilerOptions: {
      module: ts.ModuleKind.CommonJS,
      target: ts.ScriptTarget.ES2022,
      strict: true,
    },
  });
  const moduleObj = { exports: {} };
  const fn = new vm.Script(
    `(function(exports, module) { ${transpiled.outputText} })`,
    { filename: path.basename(relPath) }
  ).runInThisContext();
  fn(moduleObj.exports, moduleObj);
  return moduleObj.exports;
}

const {
  ACTIVE_ROOM_STORAGE_KEYS,
  isRoomClosedOrInvalid,
  isRoomCompleted,
  isRoomActive,
  purgeActiveRoomStorage,
} = loadTranspiledModule('src/app/utils/room-validation.util.ts');

test('room-validation.util: classifies closed/invalid, completed, and active rooms accurately', () => {
  assert.equal(isRoomClosedOrInvalid(null), true);
  assert.equal(isRoomClosedOrInvalid({ status: 'WAITING' }), true); // missing race.id
  for (const status of ['STOPPED', 'CANCELLED', 'ABANDONED', 'CLOSED', 'DELETED', 'EXPIRED']) {
    assert.equal(isRoomClosedOrInvalid({ status, race: { id: 'PRIV_1', status: 'WAITING' } }), true);
    assert.equal(isRoomClosedOrInvalid({ status: 'WAITING', race: { id: 'PRIV_1', status } }), true);
  }

  for (const status of ['COMPLETED', 'FINISHED', 'finished']) {
    const payload = { status, race: { id: 'PRIV_2', status } };
    assert.equal(isRoomClosedOrInvalid(payload), false);
    assert.equal(isRoomCompleted(payload), true);
    assert.equal(isRoomActive(payload), false);
  }

  for (const status of ['WAITING', 'COUNTDOWN', 'RUNNING', 'IN_PROGRESS']) {
    const payload = { status, race: { id: 'PRIV_3', status } };
    assert.equal(isRoomClosedOrInvalid(payload), false);
    assert.equal(isRoomCompleted(payload), false);
    assert.equal(isRoomActive(payload), true);
  }
});

test('room-validation.util: purgeActiveRoomStorage removes active room keys', () => {
  const store = new Map([
    ['rower_active_private_room_id', 'PRIV_123'],
    ['rower_active_private_room_code', 'abc-def-ghi'],
    ['rower_user_id', 'u_1'],
  ]);
  purgeActiveRoomStorage({
    removeItem: (k) => store.delete(k),
  });
  for (const key of ACTIVE_ROOM_STORAGE_KEYS) {
    assert.equal(store.has(key), false);
  }
  assert.equal(store.get('rower_user_id'), 'u_1');
});

test('app.routes.ts and private-room.guard.ts protect /r/:code and /salon/:code with replaceUrl redirect', () => {
  const routesSrc = fs.readFileSync(path.resolve(frontendDir, 'src/app/app.routes.ts'), 'utf8');
  const guardSrc = fs.readFileSync(path.resolve(frontendDir, 'src/app/guards/private-room.guard.ts'), 'utf8');

  assert.match(routesSrc, /path:\s*'r\/:code'[\s\S]*?canActivate:\s*\[privateRoomGuard\]/);
  assert.match(routesSrc, /path:\s*'salon\/:code'[\s\S]*?canActivate:\s*\[privateRoomGuard\]/);
  assert.match(guardSrc, /new RedirectCommand\(router\.createUrlTree\(\['\/'\]\),\s*\{\s*replaceUrl:\s*true\s*\}\)/);
  assert.match(guardSrc, /isRoomClosedOrInvalid\(room\)/);
  assert.match(guardSrc, /isRoomCompleted\(room\)/);
  assert.match(guardSrc, /purgeActiveRoomStorage\(\)/);
});

test('rower.service.ts applies no-store headers and cache-buster on room and race status endpoints', () => {
  const serviceSrc = fs.readFileSync(path.resolve(frontendDir, 'src/app/services/rower.service.ts'), 'utf8');
  assert.match(serviceSrc, /'Cache-Control',\s*'no-store, no-cache, must-revalidate'/);
  assert.match(serviceSrc, /\.set\('_t',\s*String\(Date\.now\(\)\)\)/);
  for (const methodName of [
    'getNextRace',
    'getPrivateRace',
    'getRaceByPin',
    'getMyActiveRace',
    'listPrivateRaces',
    'getRaceLeaderboard',
  ]) {
    const fnIdx = serviceSrc.indexOf(`${methodName}(`);
    assert.ok(fnIdx !== -1, `Expected ${methodName} in RowerService`);
    const slice = serviceSrc.slice(fnIdx, fnIdx + 700);
    assert.match(slice, /getNoCacheHeaders/, `${methodName} should use getNoCacheHeaders`);
    assert.match(slice, /withCacheBuster/, `${methodName} should use withCacheBuster`);
  }
});

test('app.ts clears transient UI on init, skips completed auto-restore on /, and revalidates on pageshow/visibilitychange', () => {
  const appSrc = fs.readFileSync(path.resolve(frontendDir, 'src/app/app.ts'), 'utf8');
  assert.match(appSrc, /ngOnInit\(\):\s*void\s*\{\s*this\.clearTransientRaceEndUi\(\)/);
  assert.match(appSrc, /window\.addEventListener\('pageshow',\s*this\.pageshowListener\)/);
  assert.match(appSrc, /document\.addEventListener\('visibilitychange',\s*this\.resumeVisibilityListener\)/);
  assert.match(appSrc, /window\.removeEventListener\('pageshow',\s*this\.pageshowListener\)/);
  assert.match(appSrc, /document\.removeEventListener\('visibilitychange',\s*this\.resumeVisibilityListener\)/);
  assert.match(appSrc, /if\s*\(active\s*&&\s*!isRoomClosedOrInvalid\(active\)\s*&&\s*!isRoomCompleted\(active\)\)/);
  assert.match(appSrc, /if\s*\(!isPreview\s*&&\s*!isRoomCompleted\(room\)\s*&&\s*!isRoomClosedOrInvalid\(room\)\s*&&\s*room\?\.race\?\.id\)/);
});

test('private-room-manager.component.ts filters out closed/invalid rooms when refreshing saved salons', () => {
  const mgrSrc = fs.readFileSync(
    path.resolve(frontendDir, 'src/app/components/private-room-manager/private-room-manager.component.ts'),
    'utf8'
  );
  assert.match(mgrSrc, /const serverRaces = \(res\?\.races \|\| \[\]\)\.filter\(\(item\) => !isRoomClosedOrInvalid\(item\)\)/);
});

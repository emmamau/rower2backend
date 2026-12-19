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
  SCHEDULED_ROOM_GRACE_MS,
  AUTO_JOIN_SCHEDULED_GRACE_MS,
  ACCEPTED_DUEL_GRACE_MS,
  isRoomClosedOrInvalid,
  isRoomCompleted,
  isRoomActive,
  isPrivateRoomObsolete,
  isRoomEligibleForAutoJoin,
  isDuelChallengeObsolete,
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

test('rower.service.ts applies cache-buster without disallowed CORS request headers on room and race status endpoints', () => {
  const serviceSrc = fs.readFileSync(path.resolve(frontendDir, 'src/app/services/rower.service.ts'), 'utf8');
  assert.doesNotMatch(serviceSrc, /\.set\('Cache-Control'/);
  assert.doesNotMatch(serviceSrc, /\.set\('Pragma'/);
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
  assert.match(appSrc, /if\s*\(active\s*&&\s*!isRoomClosedOrInvalid\(active\)\s*&&\s*!isRoomCompleted\(active\)\s*&&\s*isRoomEligibleForAutoJoin\(active\)\)/);
  assert.match(appSrc, /if\s*\(!isPreview\s*&&\s*!isRoomCompleted\(room\)\s*&&\s*!isRoomClosedOrInvalid\(room\)\s*&&\s*room\?\.race\?\.id\)/);
});

test('private-room-manager.component.ts filters out obsolete rooms and triggers auto-cleanup when refreshing', () => {
  const mgrSrc = fs.readFileSync(
    path.resolve(frontendDir, 'src/app/components/private-room-manager/private-room-manager.component.ts'),
    'utf8'
  );
  assert.match(mgrSrc, /const serverRaces = \(res\?\.races \|\| \[\]\)\.filter\(\(item\) => !isPrivateRoomObsolete\(item\)\)/);
  assert.match(mgrSrc, /triggerAutoCleanup\(\)/);
  assert.match(mgrSrc, /isDuelChallengeObsolete/);
});

test('room-validation.util: isPrivateRoomObsolete and isDuelChallengeObsolete enforce purge and guard rules', () => {
  const nowMs = Date.UTC(2026, 5, 1, 12, 0, 0);

  // Terminal room statuses -> obsolete
  for (const status of ['FINISHED', 'COMPLETED', 'CLOSED', 'CANCELLED', 'ABANDONED', 'STOPPED', 'EXPIRED', 'ARCHIVED']) {
    assert.equal(isPrivateRoomObsolete({ status, race: { id: 'R1', status } }, nowMs), true);
  }

  // Permanent room -> NEVER obsolete even if completed or old scheduledStartTime
  assert.equal(
    isPrivateRoomObsolete(
      {
        status: 'COMPLETED',
        isPermanent: true,
        scheduledStartTime: new Date(nowMs - 10 * 60 * 60 * 1000).toISOString(),
        race: { id: 'PERM_1', status: 'finished' },
      },
      nowMs
    ),
    false
  );

  // Active RUNNING / COUNTDOWN -> NEVER obsolete
  assert.equal(
    isPrivateRoomObsolete(
      {
        status: 'RUNNING',
        scheduledStartTime: new Date(nowMs - 5 * 60 * 60 * 1000).toISOString(),
        race: { id: 'RUN_1', status: 'in_progress' },
      },
      nowMs
    ),
    false
  );

  // Future or within-grace scheduled WAITING room -> kept
  assert.equal(
    isPrivateRoomObsolete(
      {
        status: 'WAITING',
        startMode: 'scheduled',
        scheduledStartTime: new Date(nowMs + 60 * 60 * 1000).toISOString(),
        race: { id: 'FUT_1', status: 'waiting' },
      },
      nowMs
    ),
    false
  );
  assert.equal(
    isPrivateRoomObsolete(
      {
        status: 'WAITING',
        startMode: 'scheduled',
        scheduledStartTime: new Date(nowMs - (SCHEDULED_ROOM_GRACE_MS - 60000)).toISOString(),
        race: { id: 'GRACE_1', status: 'waiting' },
      },
      nowMs
    ),
    false
  );

  // Overdue scheduled WAITING room (> 2h past scheduledStartTime) -> obsolete
  assert.equal(
    isPrivateRoomObsolete(
      {
        status: 'WAITING',
        startMode: 'scheduled',
        scheduledStartTime: new Date(nowMs - (SCHEDULED_ROOM_GRACE_MS + 60000)).toISOString(),
        race: { id: 'OLD_1', status: 'waiting' },
      },
      nowMs
    ),
    true
  );

  // Duels: terminal statuses -> obsolete
  for (const status of ['FINISHED', 'COMPLETED', 'CANCELLED', 'DECLINED', 'REFUSED', 'EXPIRED', 'FORFEIT']) {
    assert.equal(isDuelChallengeObsolete({ status, slotStart: new Date(nowMs + 3600000).toISOString() }, nowMs), true);
  }

  // Pending duel with past slotStart -> obsolete; future slotStart -> kept
  assert.equal(
    isDuelChallengeObsolete({ status: 'PENDING', slotStart: new Date(nowMs - 1000).toISOString() }, nowMs),
    true
  );
  assert.equal(
    isDuelChallengeObsolete({ status: 'PENDING', slotStart: new Date(nowMs + 3600000).toISOString() }, nowMs),
    false
  );

  // Accepted duel within grace -> kept; past slotEnd + 30m -> obsolete
  assert.equal(
    isDuelChallengeObsolete(
      {
        status: 'ACCEPTED',
        slotStart: new Date(nowMs - 3600000).toISOString(),
        slotEnd: new Date(nowMs - (ACCEPTED_DUEL_GRACE_MS - 60000)).toISOString(),
      },
      nowMs
    ),
    false
  );
  assert.equal(
    isDuelChallengeObsolete(
      {
        status: 'ACCEPTED',
        slotStart: new Date(nowMs - 3600000).toISOString(),
        slotEnd: new Date(nowMs - (ACCEPTED_DUEL_GRACE_MS + 60000)).toISOString(),
      },
      nowMs
    ),
    true
  );
});

test('room-validation.util: isRoomEligibleForAutoJoin rejects overdue private and permanent rooms while allowing live/future ones', () => {
  const scheduledAt = Date.UTC(2026, 5, 1, 20, 0, 0); // 20:00 UTC

  // 1. Future scheduled private room -> eligible
  assert.equal(
    isRoomEligibleForAutoJoin(
      {
        status: 'WAITING',
        startMode: 'scheduled',
        scheduledStartTime: new Date(scheduledAt).toISOString(),
        race: { id: 'PRIV_FUT', status: 'WAITING' },
      },
      scheduledAt - 30 * 60 * 1000
    ),
    true
  );

  // 2. Future scheduled permanent room -> eligible
  assert.equal(
    isRoomEligibleForAutoJoin(
      {
        status: 'WAITING',
        startMode: 'scheduled',
        isPermanent: true,
        permanentRoomId: 'perm_1',
        scheduledStartTime: new Date(scheduledAt).toISOString(),
        race: { id: 'PERM_FUT', status: 'WAITING', isPermanent: true, permanentRoomId: 'perm_1' },
      },
      scheduledAt - 10 * 60 * 1000
    ),
    true
  );

  // 3. Within 5-minute grace period -> still eligible
  assert.equal(
    isRoomEligibleForAutoJoin(
      {
        status: 'WAITING',
        startMode: 'scheduled',
        isPermanent: true,
        scheduledStartTime: new Date(scheduledAt).toISOString(),
        race: { id: 'PERM_GRACE', status: 'WAITING', isPermanent: true },
      },
      scheduledAt + (AUTO_JOIN_SCHEDULED_GRACE_MS - 1000)
    ),
    true
  );

  // 4. Overdue private room (20:00 start, 21:30 now) -> rejected
  assert.equal(
    isRoomEligibleForAutoJoin(
      {
        status: 'WAITING',
        startMode: 'scheduled',
        scheduledStartTime: new Date(scheduledAt).toISOString(),
        race: { id: 'PRIV_LATE', status: 'WAITING' },
      },
      scheduledAt + 90 * 60 * 1000
    ),
    false
  );

  // 5. Overdue permanent room (20:00 start, 21:30 now) -> rejected for auto-join,
  //    while isPrivateRoomObsolete() still keeps it in the room list
  const overduePermanent = {
    status: 'WAITING',
    startMode: 'scheduled',
    isPermanent: true,
    permanentRoomId: 'perm_1',
    scheduledStartTime: new Date(scheduledAt).toISOString(),
    race: { id: 'PERM_LATE', status: 'WAITING', isPermanent: true, permanentRoomId: 'perm_1' },
  };
  assert.equal(isRoomEligibleForAutoJoin(overduePermanent, scheduledAt + 90 * 60 * 1000), false);
  assert.equal(isPrivateRoomObsolete(overduePermanent, scheduledAt + 90 * 60 * 1000), false);

  // 6. Overdue timestamp stored in race.scheduledStartTimeEpoch -> rejected
  assert.equal(
    isRoomEligibleForAutoJoin(
      {
        status: 'LOBBY',
        isPermanent: true,
        race: { id: 'PERM_EPOCH', status: 'LOBBY', scheduledStartTimeEpoch: scheduledAt },
      },
      scheduledAt + AUTO_JOIN_SCHEDULED_GRACE_MS + 1
    ),
    false
  );

  // 7. Live RUNNING / IN_PROGRESS / COUNTDOWN room past scheduledStartTime -> still eligible
  for (const status of ['RUNNING', 'IN_PROGRESS', 'COUNTDOWN']) {
    assert.equal(
      isRoomEligibleForAutoJoin(
        {
          status,
          startMode: 'scheduled',
          isPermanent: true,
          scheduledStartTime: new Date(scheduledAt).toISOString(),
          race: { id: 'PERM_LIVE', status },
        },
        scheduledAt + 90 * 60 * 1000
      ),
      true
    );
  }
});

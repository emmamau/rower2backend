import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import { fileURLToPath } from 'node:url';
import ts from 'typescript';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const utilTsPath = path.resolve(__dirname, '../src/app/utils/room-creation-prefs.util.ts');
const componentTsPath = path.resolve(__dirname, '../src/app/components/private-room-manager/private-room-manager.component.ts');
const componentHtmlPath = path.resolve(__dirname, '../src/app/components/private-room-manager/private-room-manager.component.html');

function loadTranspiledPrefsUtil() {
  const source = fs.readFileSync(utilTsPath, 'utf8');
  const transpiled = ts.transpileModule(source, {
    compilerOptions: {
      module: ts.ModuleKind.CommonJS,
      target: ts.ScriptTarget.ES2022,
      strict: true
    }
  });
  const moduleObj = { exports: {} };
  const fn = new vm.Script(
    `(function(exports, module) { ${transpiled.outputText} })`,
    { filename: 'room-creation-prefs.util.js' }
  ).runInThisContext();
  fn(moduleObj.exports, moduleObj);
  return moduleObj.exports;
}

const {
  getRoomCreationPrefsKey,
  loadRoomCreationPrefs,
  saveRoomCreationModePrefs,
  resolveRestoredModePrefs,
  formatLocalDateTimeInput
} = loadTranspiledPrefsUtil();

function createMemoryStorage() {
  const map = new Map();
  return {
    getItem(key) {
      return map.has(key) ? map.get(key) : null;
    },
    setItem(key, value) {
      map.set(key, String(value));
    }
  };
}

test('loadRoomCreationPrefs returns empty store when no history exists', () => {
  const storage = createMemoryStorage();
  const loaded = loadRoomCreationPrefs('user_42', storage);
  assert.deepEqual(loaded, { modes: {} });
  assert.equal(getRoomCreationPrefsKey(''), 'rower_room_creation_prefs_v1:anonymous');
  assert.equal(getRoomCreationPrefsKey('  User_42 '), 'rower_room_creation_prefs_v1:user_42');
});

test('saveRoomCreationModePrefs stores distinct settings per mode and isolates per user', () => {
  const storage = createMemoryStorage();

  saveRoomCreationModePrefs(
    'alice',
    'duel_1v1',
    {
      roomTitle: 'Duel rapide',
      targetDistance: 5000,
      duelTargetLogin: 'bob',
      duelSlotDurationMinutes: 90
    },
    storage
  );

  saveRoomCreationModePrefs(
    'alice',
    'multi',
    {
      roomTitle: 'Régate du soir',
      targetDistance: 2000,
      maxParticipants: 6,
      startMode: 'manual',
      invitees: [
        { kind: 'user', value: 'u_bob', label: 'bob', league: 'GOLD' },
        { kind: 'email', value: 'claire@example.com', label: 'claire@example.com' }
      ]
    },
    storage
  );

  saveRoomCreationModePrefs(
    'charlie',
    'solo',
    { targetDistance: 1000, soloStartMode: 'countdown' },
    storage
  );

  const aliceStore = loadRoomCreationPrefs('alice', storage);
  assert.equal(aliceStore.lastGameMode, 'multi');
  assert.equal(aliceStore.modes.duel_1v1.duelTargetLogin, 'bob');
  assert.equal(aliceStore.modes.duel_1v1.targetDistance, 5000);
  assert.equal(aliceStore.modes.multi.maxParticipants, 6);
  assert.equal(aliceStore.modes.multi.invitees.length, 2);

  const charlieStore = loadRoomCreationPrefs('charlie', storage);
  assert.equal(charlieStore.lastGameMode, 'solo');
  assert.equal(charlieStore.modes.solo.soloStartMode, 'countdown');
  assert.equal(charlieStore.modes.duel_1v1, undefined);
});

test('resolveRestoredModePrefs resets past scheduledDateTime to manual and future default', () => {
  const now = new Date(2026, 11, 16, 14, 0, 0);
  const pastLocal = formatLocalDateTimeInput(new Date(now.getTime() - 30 * 60 * 1000));
  const futureLocal = formatLocalDateTimeInput(new Date(now.getTime() + 90 * 60 * 1000));

  const pastResolved = resolveRestoredModePrefs(
    { startMode: 'scheduled', scheduledDateTime: pastLocal, targetDistance: 2000 },
    now
  );
  assert.equal(pastResolved.startMode, 'manual');
  assert.ok(new Date(pastResolved.scheduledDateTime).getTime() > now.getTime());

  const futureResolved = resolveRestoredModePrefs(
    { startMode: 'scheduled', scheduledDateTime: futureLocal, targetDistance: 2000 },
    now
  );
  assert.equal(futureResolved.startMode, 'scheduled');
  assert.equal(futureResolved.scheduledDateTime, futureLocal);
});

test('resolveRestoredModePrefs resets past duelSlotStartLocal to a future slot', () => {
  const now = new Date(2026, 11, 16, 14, 0, 0);
  const pastDuel = formatLocalDateTimeInput(new Date(now.getTime() - 60 * 60 * 1000));
  const futureDuel = formatLocalDateTimeInput(new Date(now.getTime() + 3 * 60 * 60 * 1000));

  const pastResolved = resolveRestoredModePrefs({ duelSlotStartLocal: pastDuel }, now);
  assert.ok(new Date(pastResolved.duelSlotStartLocal).getTime() > now.getTime());

  const futureResolved = resolveRestoredModePrefs({ duelSlotStartLocal: futureDuel }, now);
  assert.equal(futureResolved.duelSlotStartLocal, futureDuel);
});

test('PrivateRoomManagerComponent integrates room creation persistence and clear invitees action', () => {
  const tsSource = fs.readFileSync(componentTsPath, 'utf8');
  const htmlSource = fs.readFileSync(componentHtmlPath, 'utf8');

  assert.match(tsSource, /restoreRoomCreationPrefs/);
  assert.match(tsSource, /persistCurrentModePrefs/);
  assert.match(tsSource, /clearCreateInvitees/);
  assert.match(htmlSource, /clearCreateInvitees\(\)/);
  assert.match(htmlSource, /INVITE_CLEAR_LIST/);
});

test('friendsOnly preference persists and all 4 web search views expose the filter toggle', () => {
  const storage = createMemoryStorage();
  saveRoomCreationModePrefs(
    'alice',
    'duel_1v1',
    { duelTargetLogin: 'bob', friendsOnly: true },
    storage
  );
  saveRoomCreationModePrefs(
    'alice',
    'multi',
    { maxParticipants: 6, friendsOnly: true },
    storage
  );

  const loaded = loadRoomCreationPrefs('alice', storage);
  assert.equal(loaded.modes.duel_1v1.friendsOnly, true);
  assert.equal(loaded.modes.multi.friendsOnly, true);

  const resolvedWithoutFlag = resolveRestoredModePrefs({ targetDistance: 2000 });
  assert.equal(resolvedWithoutFlag.friendsOnly, undefined);

  const tsSource = fs.readFileSync(componentTsPath, 'utf8');
  const htmlSource = fs.readFileSync(componentHtmlPath, 'utf8');
  assert.match(tsSource, /setDuelFindFriendsOnly/);
  assert.match(tsSource, /setCreateFriendsOnly/);
  assert.match(tsSource, /setDuelInviteFriendsOnly/);
  assert.match(tsSource, /setMultiFriendsOnly/);

  const toggleMatches = htmlSource.match(/priv-player-filter-toggle/g) || [];
  assert.equal(toggleMatches.length, 4, 'All 4 Duel 1v1 and Multi search/invite views must render the filter toggle');
  assert.match(htmlSource, /INVITE_FRIEND_BADGE/);
  assert.match(htmlSource, /INVITE_NO_FRIEND_FOUND/);
  assert.match(htmlSource, /INVITE_ALREADY_SELECTED/);
});

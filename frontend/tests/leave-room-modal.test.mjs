import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const rootDir = path.resolve(__dirname, '..');

// Charge la logique pure depuis leave-modal.util.ts (sans types TS) pour la tester en exécution réelle
function loadLeaveModalUtil() {
  const tsSource = fs.readFileSync(
    path.join(rootDir, 'src/app/utils/leave-modal.util.ts'),
    'utf-8'
  );
  const jsSource = tsSource
    .replace(/export type LeaveModalMode =[\s\S]*?;/m, '')
    .replace(/export interface LeaveModalStateInput \{[\s\S]*?\}/m, '')
    .replace(/export function resolveLeaveModalMode\(input: LeaveModalStateInput\): LeaveModalMode/g, 'function resolveLeaveModalMode(input)')
    .replace(/export function canShowTemporaryExitOption\(input: LeaveModalStateInput\): boolean/g, 'function canShowTemporaryExitOption(input)');

  const factory = new Function(`${jsSource}; return { resolveLeaveModalMode, canShowTemporaryExitOption };`);
  return factory();
}

test('resolveLeaveModalMode: temporary exit is allowed ONLY in private room waiting lobby', () => {
  const { resolveLeaveModalMode, canShowTemporaryExitOption } = loadLeaveModalUtil();

  // 1. Salon privé en attente de départ (lobby)
  assert.equal(
    resolveLeaveModalMode({ isPrivateRoom: true, isAbandoned: false, isRaceStartedOrCountdown: false }),
    'private_waiting'
  );
  assert.equal(
    canShowTemporaryExitOption({ isPrivateRoom: true, isAbandoned: false, isRaceStartedOrCountdown: false }),
    true
  );

  // 2. Salon privé course démarrée (EN COURS ou décompte 15s)
  assert.equal(
    resolveLeaveModalMode({ isPrivateRoom: true, isAbandoned: false, isRaceStartedOrCountdown: true }),
    'private_started'
  );
  assert.equal(
    canShowTemporaryExitOption({ isPrivateRoom: true, isAbandoned: false, isRaceStartedOrCountdown: true }),
    false
  );

  // 3. Salon privé DNF (utilisateur abandonné)
  assert.equal(
    resolveLeaveModalMode({ isPrivateRoom: true, isAbandoned: true, isRaceStartedOrCountdown: true }),
    'abandoned_dnf'
  );
  assert.equal(
    canShowTemporaryExitOption({ isPrivateRoom: true, isAbandoned: true, isRaceStartedOrCountdown: false }),
    false
  );

  // 4. Course publique démarrée
  assert.equal(
    resolveLeaveModalMode({ isPrivateRoom: false, isAbandoned: false, isRaceStartedOrCountdown: true }),
    'public_started'
  );
  assert.equal(
    canShowTemporaryExitOption({ isPrivateRoom: false, isAbandoned: false, isRaceStartedOrCountdown: true }),
    false
  );

  // 5. Course publique DNF
  assert.equal(
    resolveLeaveModalMode({ isPrivateRoom: false, isAbandoned: true, isRaceStartedOrCountdown: true }),
    'abandoned_dnf'
  );
  assert.equal(
    canShowTemporaryExitOption({ isPrivateRoom: false, isAbandoned: true, isRaceStartedOrCountdown: true }),
    false
  );
});

test('Angular template & component guard temporary exit strictly to private_waiting', () => {
  const appHtml = fs.readFileSync(path.join(rootDir, 'src/app/app.html'), 'utf-8');
  const appTs = fs.readFileSync(path.join(rootDir, 'src/app/app.ts'), 'utf-8');

  // Le bouton Sortir temporairement n'apparaît qu'une seule fois, dans la branche private_waiting
  const closeViewMatches = appHtml.match(/confirmCloseViewOnly\(\)/g) || [];
  assert.equal(closeViewMatches.length, 1, 'confirmCloseViewOnly() must appear exactly once in app.html');

  const waitingBlockMatch = appHtml.match(/@else if \(leaveModalMode === 'private_waiting'\) \{([\s\S]*?)\} @else if \(leaveModalMode === 'private_started'\)/);
  assert.ok(waitingBlockMatch, 'app.html must have a private_waiting branch followed by private_started');
  assert.match(waitingBlockMatch[1], /confirmCloseViewOnly\(\)/, 'private_waiting branch must contain temporary exit button');

  const startedBlockMatch = appHtml.match(/@else if \(leaveModalMode === 'private_started'\) \{([\s\S]*?)\} @else \{/);
  assert.ok(startedBlockMatch, 'app.html must have a private_started branch');
  assert.doesNotMatch(startedBlockMatch[1], /confirmCloseViewOnly\(\)/, 'private_started branch must NOT contain temporary exit button');
  assert.match(startedBlockMatch[1], /LEAVE_MODAL_RUNNING_PRIVATE_DESC/);

  // Garde défensive côté TypeScript
  assert.match(appTs, /if \(!this\.canLeaveTemporarilyInModal\)\s*\{\s*return;\s*\}/);
  assert.match(appTs, /roomStatus === 'COUNTDOWN'/);
  assert.match(appTs, /pubStatus === 'COUNTDOWN'/);
});

test('Angular i18n locales define all running/public leave modal keys without temporary-exit text in running messages', () => {
  const locales = ['fr', 'en', 'de', 'es', 'it', 'pt'];
  const requiredKeys = [
    'LEAVE_MODAL_TITLE',
    'LEAVE_MODAL_DESC',
    'LEAVE_MODAL_CLOSE_VIEW_BTN',
    'LEAVE_MODAL_ABANDON_ALL_BTN',
    'LEAVE_MODAL_RUNNING_PRIVATE_DESC',
    'LEAVE_MODAL_RUNNING_PUBLIC_DESC',
    'LEAVE_MODAL_ABANDON_PUBLIC_BTN',
    'LEAVE_MODAL_ABANDONED_DESC',
    'LEAVE_MODAL_STAY_BTN',
    'LEAVE_MODAL_QUIT_PERMANENTLY_BTN',
  ];
  const forbiddenTempWords = /temporairement|temporarily|vorübergehend|temporalmente|temporaneamente|temporariamente/i;

  for (const lang of locales) {
    const content = fs.readFileSync(
      path.join(rootDir, `src/app/i18n/locales/${lang}.ts`),
      'utf-8'
    );
    for (const key of requiredKeys) {
      assert.match(content, new RegExp(`'${key}':\\s*'[^']+'`), `Missing ${key} in ${lang}.ts`);
    }
    const privRunning = content.match(/'LEAVE_MODAL_RUNNING_PRIVATE_DESC':\s*'([^']+)'/);
    const pubRunning = content.match(/'LEAVE_MODAL_RUNNING_PUBLIC_DESC':\s*'([^']+)'/);
    assert.ok(privRunning && !forbiddenTempWords.test(privRunning[1]), `${lang}.ts LEAVE_MODAL_RUNNING_PRIVATE_DESC must not mention temporary exit`);
    assert.ok(pubRunning && !forbiddenTempWords.test(pubRunning[1]), `${lang}.ts LEAVE_MODAL_RUNNING_PUBLIC_DESC must not mention temporary exit`);
  }
});

import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import { fileURLToPath } from 'node:url';
import ts from 'typescript';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const frontendSrc = path.resolve(__dirname, '../src');

function loadTranspiledOrientationUtil() {
  const source = fs.readFileSync(path.join(frontendSrc, 'app/utils/orientation-lock.util.ts'), 'utf8');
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
    { filename: 'orientation-lock.util.js' }
  ).runInThisContext();
  fn(moduleObj.exports, moduleObj);
  return moduleObj.exports;
}

const {
  OrientationLockController,
  detectViewportOrientation,
  resolveRegattaVerticalPortrait,
} = loadTranspiledOrientationUtil();

test('1. OrientationLockController starts unlocked (auto-rotation active by default) and never auto-locks on reapply', async () => {
  let viewport = { width: 390, height: 844 };
  const lockCalls = [];
  let unlockCalls = 0;
  let docAttr = null;

  const ctrl = new OrientationLockController({
    getViewportSize: () => viewport,
    matchesLandscapeMedia: () => viewport.width > viewport.height,
    nativeLock: async (o) => { lockCalls.push(o); },
    nativeUnlock: () => { unlockCalls++; },
    setDocumentLockAttr: (o) => { docAttr = o; },
  });

  const initial = ctrl.getSnapshot();
  assert.equal(initial.isLocked, false);
  assert.equal(initial.lockedOrientation, null);
  assert.equal(initial.currentOrientation, 'portrait');
  assert.equal(lockCalls.length, 0);

  // Entering fullscreen / immersive mode while unlocked must NEVER force a lock
  await ctrl.reapplyIfLocked();
  assert.equal(lockCalls.length, 0);
  assert.equal(ctrl.getSnapshot().isLocked, false);
  assert.equal(docAttr, null);

  // Natural rotation from portrait -> landscape is detected automatically
  viewport = { width: 844, height: 390 };
  const changed = ctrl.syncCurrentOrientation();
  assert.equal(changed, true);
  assert.equal(ctrl.getSnapshot().currentOrientation, 'landscape');
  assert.equal(unlockCalls, 0);
});

test('2. Toggling lock freezes current orientation, preserves it across immersive reapply, and second click unlocks', async () => {
  let viewport = { width: 844, height: 390 };
  const lockCalls = [];
  let unlockCalls = 0;
  let docAttr = null;

  const ctrl = new OrientationLockController({
    getViewportSize: () => viewport,
    matchesLandscapeMedia: () => viewport.width > viewport.height,
    nativeLock: async (o) => { lockCalls.push(o); },
    nativeUnlock: () => { unlockCalls++; },
    setDocumentLockAttr: (o) => { docAttr = o; },
  });

  // First click: locks on current orientation (landscape)
  const locked = await ctrl.toggle();
  assert.equal(locked.isLocked, true);
  assert.equal(locked.lockedOrientation, 'landscape');
  assert.equal(locked.isNativeLockActive, true);
  assert.deepEqual(lockCalls, ['landscape']);
  assert.equal(docAttr, 'landscape');

  // Reapply during fullscreen/immersive transition preserves the exact locked orientation
  const reapplied = await ctrl.reapplyIfLocked();
  assert.equal(reapplied.isLocked, true);
  assert.equal(reapplied.lockedOrientation, 'landscape');
  assert.deepEqual(lockCalls, ['landscape', 'landscape']);

  // Second click: unlocks and restores auto-rotation
  const unlocked = await ctrl.toggle();
  assert.equal(unlocked.isLocked, false);
  assert.equal(unlocked.lockedOrientation, null);
  assert.equal(unlocked.isNativeLockActive, false);
  assert.equal(unlockCalls, 1);
  assert.equal(docAttr, null);
});

test('3. Graceful fallback when native screen.orientation.lock() is unsupported or blocked (iOS Safari)', async () => {
  let viewport = { width: 390, height: 844 };
  let docAttr = null;

  const ctrl = new OrientationLockController({
    getViewportSize: () => viewport,
    matchesLandscapeMedia: () => viewport.width > viewport.height,
    nativeLock: async () => { throw new Error('NotSupportedError'); },
    nativeUnlock: () => { throw new Error('NotSupportedError'); },
    setDocumentLockAttr: (o) => { docAttr = o; },
  });

  const locked = await ctrl.toggle();
  assert.equal(locked.isLocked, true);
  assert.equal(locked.lockedOrientation, 'portrait');
  assert.equal(locked.isNativeLockActive, false);
  assert.equal(docAttr, 'portrait');

  // Even if the viewport rotates on iOS Safari without native API, canvas honors lockedOrientation
  assert.equal(
    resolveRegattaVerticalPortrait({
      viewportWidth: 844,
      viewportHeight: 390,
      canvasWidth: 844,
      canvasHeight: 340,
      lockedOrientation: locked.lockedOrientation,
    }),
    true
  );

  // Unlocking does not throw even if nativeUnlock throws, and restores natural landscape detection
  const unlocked = await ctrl.toggle();
  assert.equal(unlocked.isLocked, false);
  assert.equal(unlocked.lockedOrientation, null);
  assert.equal(docAttr, null);

  assert.equal(
    resolveRegattaVerticalPortrait({
      viewportWidth: 844,
      viewportHeight: 390,
      canvasWidth: 844,
      canvasHeight: 340,
      lockedOrientation: unlocked.lockedOrientation,
    }),
    false
  );
  assert.equal(
    resolveRegattaVerticalPortrait({
      viewportWidth: 390,
      viewportHeight: 844,
      canvasWidth: 390,
      canvasHeight: 620,
      lockedOrientation: unlocked.lockedOrientation,
    }),
    true
  );
});

test('4. detectViewportOrientation prioritizes live viewport dimensions over stale screen.orientation.type', () => {
  const orientation = detectViewportOrientation({
    getViewportSize: () => ({ width: 390, height: 844 }),
    matchesLandscapeMedia: () => false,
    getScreenOrientationType: () => 'landscape-primary',
  });
  assert.equal(orientation, 'portrait');
});

test('5. Angular templates, CSS, TS, and all 6 locales expose the mobile orientation lock button and remove forced landscape lock', () => {
  const appTs = fs.readFileSync(path.join(frontendSrc, 'app/app.ts'), 'utf8');
  const appHtml = fs.readFileSync(path.join(frontendSrc, 'app/app.html'), 'utf8');
  const appCss = fs.readFileSync(path.join(frontendSrc, 'app/app.css'), 'utf8');
  const regattaHtml = fs.readFileSync(
    path.join(frontendSrc, 'app/components/regatta-view/regatta-view.component.html'),
    'utf8'
  );
  const cockpitHtml = fs.readFileSync(
    path.join(frontendSrc, 'app/components/cockpit-view/cockpit-view.component.html'),
    'utf8'
  );
  const raceOverlaysHtml = fs.readFileSync(
    path.join(frontendSrc, 'app/components/race-overlays/race-overlays.component.html'),
    'utf8'
  );

  // No forced lockLandscape() calls left in app.ts
  assert.doesNotMatch(appTs, /lockLandscape\s*\(/, 'app.ts must no longer force landscape orientation');
  assert.match(appTs, /toggleOrientationLock\(\): Promise<void>/);
  assert.match(appTs, /orientationLockService\.reapplyIfLocked\(\)/);

  // Obsolete rotate notice removed from race-overlays
  assert.doesNotMatch(raceOverlaysHtml, /class="orientation-rotate-notice"/);

  // Button wired in app.html, regatta-view and cockpit-view (mobile/tablet only)
  assert.match(appHtml, /\[isOrientationLocked\]="isOrientationLocked"/);
  assert.match(appHtml, /\[lockedOrientation\]="lockedOrientation"/);
  assert.match(appHtml, /\(toggleOrientationLockRequest\)="toggleOrientationLock\(\)"/);
  assert.match(regattaHtml, /class="btn-orientation-lock"/);
  assert.match(regattaHtml, /\*ngIf="isMobileOrTablet"/);
  assert.match(regattaHtml, /\[lockedOrientation\]="lockedOrientation"/);
  assert.match(cockpitHtml, /class="btn-orientation-lock/);

  // CSS styles both states, sticky right cluster on portrait, and hides button on desktop
  assert.match(appCss, /\.btn-orientation-lock\s*\{/);
  assert.match(appCss, /\.btn-orientation-lock\.is-locked\s*\{/);
  assert.match(appCss, /@media \(hover: hover\) and \(pointer: fine\) and \(min-width: 1025px\)\s*\{\s*\.btn-orientation-lock\s*\{\s*display:\s*none\s*!important;/);

  // All 6 locales include the new orientation lock keys
  const requiredKeys = [
    'ORIENTATION_LOCK_TIP',
    'ORIENTATION_UNLOCK_TIP',
    'ORIENTATION_LOCK_LABEL_AUTO',
    'ORIENTATION_LOCK_LABEL_LOCKED',
    'ORIENTATION_LOCKED_LANDSCAPE_TITLE',
    'ORIENTATION_LOCKED_PORTRAIT_TITLE',
    'ORIENTATION_LOCKED_HINT',
    'ORIENTATION_UNLOCKED_AUTO_TITLE',
    'ORIENTATION_UNLOCKED_AUTO_DESC',
  ];
  for (const lang of ['fr', 'en', 'de', 'es', 'it', 'pt']) {
    const content = fs.readFileSync(path.join(frontendSrc, `app/i18n/locales/${lang}.ts`), 'utf8');
    for (const key of requiredKeys) {
      assert.match(content, new RegExp(`'${key}':`), `Missing ${key} in ${lang}.ts`);
    }
  }
});

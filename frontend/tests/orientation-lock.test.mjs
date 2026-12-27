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
  detectOrientationFromGravity,
  detectOrientationFromEuler,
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

  // Entering fullscreen / immersive mode while unlocked engages full-sensor 'any' (never forces landscape!)
  await ctrl.reapplyIfLocked();
  assert.deepEqual(lockCalls, ['any']);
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

  // Second click: unlocks, engages full-sensor 'any' auto-rotation, and clears lock state
  const unlocked = await ctrl.toggle();
  assert.equal(unlocked.isLocked, false);
  assert.equal(unlocked.lockedOrientation, null);
  assert.equal(unlocked.isNativeLockActive, false);
  assert.deepEqual(lockCalls, ['landscape', 'landscape', 'any']);
  assert.equal(docAttr, null);
  assert.equal(unlockCalls, 0);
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

  // enterFullscreen upgrades pseudo-fullscreen -> native fullscreen on user gesture
  assert.match(appTs, /async enterFullscreen\(\): Promise<void>\s*\{\s*if \(typeof document === 'undefined'\) return;\s*if \(this\.checkNativeFullscreen\(\)\) return;/);
  assert.match(appTs, /window\.addEventListener\('click',\s*this\.userInteractionWakeLockHandler,\s*\{\s*capture:\s*true,\s*passive:\s*true\s*\}\)/);
  assert.match(appTs, /window\.addEventListener\('touchend',\s*this\.userInteractionWakeLockHandler,\s*\{\s*capture:\s*true,\s*passive:\s*true\s*\}\)/);
  assert.match(appTs, /enterNativeFullscreenForOrientationLock\(\): Promise<boolean>/);
  assert.match(appTs, /enteredFullscreenForHomeLock = true;/);
  const appHeaderHtml = fs.readFileSync(
    path.join(frontendSrc, 'app/components/app-header/app-header.component.html'),
    'utf8'
  );
  assert.match(appHeaderHtml, /class="btn-orientation-lock/);

  // PWA manifest declares orientation: any and is linked from index.html
  const manifestJson = JSON.parse(
    fs.readFileSync(path.resolve(frontendSrc, '../public/manifest.webmanifest'), 'utf8')
  );
  assert.equal(manifestJson.orientation, 'any');
  const indexHtml = fs.readFileSync(path.join(frontendSrc, 'index.html'), 'utf8');
  assert.match(indexHtml, /<link rel="manifest" href="\/manifest\.webmanifest">/);
});

test('6. Gravity and Euler sensor detectors identify portrait/landscape across hand-held and rower-mount tilts', () => {
  // Upright portrait (vertical and 35-deg hand-held tilt)
  assert.equal(detectOrientationFromGravity(0.4, 9.5, 1.5), 'portrait');
  assert.equal(detectOrientationFromGravity(0.8, 5.5, 8.0), 'portrait');
  // Sideways landscape (vertical and 35-deg hand-held / rower console tilt)
  assert.equal(detectOrientationFromGravity(9.4, 0.8, 1.8), 'landscape');
  assert.equal(detectOrientationFromGravity(-5.4, 0.9, 8.0), 'landscape');
  // Flat on table -> ignored (null)
  assert.equal(detectOrientationFromGravity(0.5, 0.6, 9.7), null);
  // 45-degree diagonal deadzone -> ignored (null)
  assert.equal(detectOrientationFromGravity(5.0, 5.2, 4.0), null);

  // Euler fallback (including gentle 35-deg tilt)
  assert.equal(detectOrientationFromEuler(72, 5), 'portrait');
  assert.equal(detectOrientationFromEuler(10, 75), 'landscape');
  assert.equal(detectOrientationFromEuler(12, 35), 'landscape');
  assert.equal(detectOrientationFromEuler(5, 8), null);
});

test('7. Sensor-driven auto-rotation rotates automatically even when OS auto-rotate is off, and stops when locked', async () => {
  let viewport = { width: 390, height: 844 }; // OS stays portrait-locked
  const lockCalls = [];

  const ctrl = new OrientationLockController({
    getViewportSize: () => viewport,
    matchesLandscapeMedia: () => viewport.width > viewport.height,
    nativeLock: async (o) => {
      lockCalls.push(o);
      if (o.startsWith('landscape')) {
        viewport = { width: 844, height: 390 };
      } else if (o.startsWith('portrait')) {
        viewport = { width: 390, height: 844 };
      }
    },
    nativeUnlock: () => {},
  });

  // First sensor tick starts debounce (must NOT rotate immediately)
  assert.equal(await ctrl.handleSensorOrientation('landscape', 1000), false);
  assert.equal(lockCalls.length, 0);

  // After >= 280ms steady landscape tilt -> automatically rotates via screen.orientation.lock('landscape')
  assert.equal(await ctrl.handleSensorOrientation('landscape', 1350), true);
  assert.deepEqual(lockCalls, ['landscape']);
  assert.equal(ctrl.getSnapshot().currentOrientation, 'landscape');

  // Rotate phone back upright -> after 280ms steady portrait + cooldown -> rotates back to portrait
  assert.equal(await ctrl.handleSensorOrientation('portrait', 2000), false);
  assert.equal(await ctrl.handleSensorOrientation('portrait', 2350), true);
  assert.deepEqual(lockCalls, ['landscape', 'portrait']);
  assert.equal(ctrl.getSnapshot().currentOrientation, 'portrait');

  // Lock orientation in portrait -> tilting sideways must NOT rotate anymore!
  await ctrl.toggle();
  assert.equal(ctrl.getSnapshot().isLocked, true);
  assert.equal(await ctrl.handleSensorOrientation('landscape', 3000), false);
  assert.equal(await ctrl.handleSensorOrientation('landscape', 3500), false);
  assert.equal(ctrl.getSnapshot().currentOrientation, 'portrait');
  assert.deepEqual(lockCalls, ['landscape', 'portrait', 'portrait']);

  // Unlock while phone is physically sideways -> calls lock('any') + aligns immediately to landscape!
  await ctrl.toggle();
  assert.equal(ctrl.getSnapshot().isLocked, false);
  assert.equal(ctrl.getSnapshot().currentOrientation, 'landscape');
  assert.deepEqual(lockCalls, ['landscape', 'portrait', 'portrait', 'any', 'landscape']);
});

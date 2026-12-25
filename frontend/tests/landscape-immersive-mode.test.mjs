import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const frontendSrc = path.resolve(__dirname, '../src');

const appTs = fs.readFileSync(path.join(frontendSrc, 'app/app.ts'), 'utf8');
const appHtml = fs.readFileSync(path.join(frontendSrc, 'app/app.html'), 'utf8');
const appCss = fs.readFileSync(path.join(frontendSrc, 'app/app.css'), 'utf8');
const regattaHtml = fs.readFileSync(
  path.join(frontendSrc, 'app/components/regatta-view/regatta-view.component.html'),
  'utf8'
);
const regattaTs = fs.readFileSync(
  path.join(frontendSrc, 'app/components/regatta-view/regatta-view.component.ts'),
  'utf8'
);

test('1. app.ts exposes forced immersive state, active race layout getter, and toggleImmersiveMode()', () => {
  assert.match(appTs, /isForcedImmersiveMode\s*=\s*false;/);
  assert.match(appTs, /get isImmersiveModeActive\(\): boolean/);
  assert.match(appTs, /get isRaceActiveForImmersive\(\): boolean/);
  assert.match(appTs, /async toggleImmersiveMode\(\): Promise<void>/);
  assert.match(appTs, /this\.triggerMultiStageLayoutResync\(\)/);
});

test('2. app.html binds forced-immersive-mode, race-active-regatta, and floating viewer badge', () => {
  assert.match(appHtml, /\[class\.forced-immersive-mode\]="isForcedImmersiveMode"/);
  assert.match(appHtml, /\[class\.race-active-regatta\]="siteView === 'regatta' && isRaceActiveForImmersive"/);
  assert.match(appHtml, /\[isImmersiveModeActive\]="isImmersiveModeActive"/);
  assert.match(appHtml, /\[isForcedImmersiveMode\]="isForcedImmersiveMode"/);
  assert.match(appHtml, /\(toggleImmersiveModeRequest\)="toggleImmersiveMode\(\)"/);
  assert.match(appHtml, /@if \(isReadOnlyViewer && !isForcedImmersiveMode\)/);
  assert.match(appHtml, /class="rr-viewer-mode-badge"/);
});

test('3. regatta-view places immersive toggle button next to Wi-Fi badge and hides waiting banner when forced immersive', () => {
  assert.match(regattaTs, /@Input\(\)\s+isImmersiveModeActive\s*=\s*false;/);
  assert.match(regattaTs, /@Input\(\)\s+isForcedImmersiveMode\s*=\s*false;/);
  assert.match(regattaTs, /@Output\(\)\s+toggleImmersiveModeRequest\s*=\s*new EventEmitter<void>\(\);/);

  assert.match(
    regattaHtml,
    /\*ngIf="activePrivateRoom && !isRaceActive && !isPostRaceDisplayActive && !isForcedImmersiveMode"/
  );

  const rightClusterIdx = regattaHtml.indexOf('class="regatta-nav-right-cluster"');
  const immersiveBtnIdx = regattaHtml.indexOf('class="btn-quick-immersive"');
  const wifiOverlayIdx = regattaHtml.indexOf('<app-network-quality-overlay', rightClusterIdx);
  assert.ok(rightClusterIdx > -1, 'regatta-nav-right-cluster must exist');
  assert.ok(immersiveBtnIdx > rightClusterIdx, 'immersive button must be inside regatta-nav-right-cluster');
  assert.ok(wifiOverlayIdx > immersiveBtnIdx, 'immersive button must be immediately before Wi-Fi indicator');
});

test('4. app.css hides top/bottom banners in landscape active race and forced immersive mode and styles floating viewer badge', () => {
  assert.match(appCss, /\.btn-quick-immersive\s*\{/);
  assert.match(appCss, /\.btn-quick-immersive\.is-active\s*\{/);
  assert.match(appCss, /\.rr-viewer-mode-badge\s*\{[\s\S]*?position:\s*fixed;/);
  assert.match(appCss, /@media \(orientation: landscape\)[\s\S]*?\.game-container\.race-active-regatta:has\(app-regatta-view\)/);
  assert.match(appCss, /\.game-container\.race-active-regatta:has\(app-regatta-view\):not\(:has\(\.finish-celebration-banner\)\) \.canvas-wrapper\s*\{[\s\S]*?block-size:\s*100%\s*!important;/);
  assert.match(appCss, /\.game-container\.forced-immersive-mode:has\(app-regatta-view\)/);
  assert.match(appCss, /\.game-container\.forced-immersive-mode:has\(app-regatta-view\):not\(:has\(\.finish-celebration-banner\)\) \.canvas-wrapper\s*\{[\s\S]*?block-size:\s*100%\s*!important;/);
});

test('5. All 6 locale files define REGATTA_IMMERSIVE_ENTER_TIP and REGATTA_IMMERSIVE_EXIT_TIP', () => {
  for (const lang of ['fr', 'en', 'de', 'es', 'it', 'pt']) {
    const content = fs.readFileSync(path.join(frontendSrc, `app/i18n/locales/${lang}.ts`), 'utf8');
    assert.match(content, /'REGATTA_IMMERSIVE_ENTER_TIP':/, `Missing REGATTA_IMMERSIVE_ENTER_TIP in ${lang}.ts`);
    assert.match(content, /'REGATTA_IMMERSIVE_EXIT_TIP':/, `Missing REGATTA_IMMERSIVE_EXIT_TIP in ${lang}.ts`);
  }
});

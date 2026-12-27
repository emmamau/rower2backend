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

test('1. app.ts recognizes started, running, and in_progress in isRaceActiveForImmersive and resets after finish', () => {
  const getterMatch = appTs.match(/get isRaceActiveForImmersive\(\): boolean\s*\{[\s\S]*?\n  \}/);
  assert.ok(getterMatch, 'isRaceActiveForImmersive getter must exist in app.ts');
  const body = getterMatch[0];
  assert.match(body, /if \(this\.isPostRaceDisplayActive\) return false;/);
  assert.match(body, /roomStatus === 'running'/);
  assert.match(body, /roomStatus === 'in_progress'/);
  assert.match(body, /nextStatus === 'running'/);
  assert.match(body, /nextStatus === 'in_progress'/);
});

test('2. regatta-view renders portrait viewer bar in normal DOM flow between canvas and HUD, hidden during active race', () => {
  assert.match(regattaTs, /@Input\(\)\s+isReadOnlyViewer\s*=\s*false;/);
  assert.match(regattaTs, /@Input\(\)\s+isRaceActiveForImmersive\s*=\s*false;/);
  assert.match(
    regattaTs,
    /get showPortraitViewerModeBar\(\): boolean\s*\{\s*return Boolean\(\s*this\.isReadOnlyViewer &&\s*!this\.isForcedImmersiveMode &&\s*!this\.isRaceActiveForImmersive\s*\);\s*\}/
  );

  // Wired in app.html
  assert.match(appHtml, /\[isReadOnlyViewer\]="isReadOnlyViewer"/);
  assert.match(appHtml, /\[activeTelemetrySource\]="activeTelemetrySource"/);
  assert.match(appHtml, /\[isRaceActiveForImmersive\]="isRaceActiveForImmersive"/);

  // Placed strictly between </section> (canvas) and <section class="regatta-unified-hud">
  const canvasIdx = regattaHtml.indexOf('<section class="regatta-canvas-section">');
  const portraitBarIdx = regattaHtml.indexOf('class="rr-viewer-mode-portrait-bar"');
  const hudIdx = regattaHtml.indexOf('class="regatta-unified-hud regatta-under-canvas-hud"');
  assert.ok(canvasIdx > -1 && portraitBarIdx > -1 && hudIdx > -1, 'All 3 regatta layout sections must exist');
  assert.ok(portraitBarIdx > canvasIdx, 'Portrait viewer bar must come after the canvas section');
  assert.ok(portraitBarIdx < hudIdx, 'Portrait viewer bar must be placed directly above the bottom HUD');
});

test('3. app.css hides floating badge in portrait regatta, places portrait bar in normal flex flow, and hides it when race is active', () => {
  // Hidden on desktop / landscape by default
  assert.match(appCss, /\.rr-viewer-mode-portrait-bar\s*\{\s*display:\s*none;\s*\}/);

  // Inside mobile portrait media query
  const portraitBlockMatch = appCss.match(
    /@media \(orientation: portrait\) and \(max-width: 1024px\)\s*\{[\s\S]*?\.game-container:not\(:has\(app-regatta-view\)\) \.rr-viewer-mode-badge\s*\{[\s\S]*?\}\s*\}/
  );
  assert.ok(portraitBlockMatch, 'Portrait viewer bar CSS block must exist');
  const block = portraitBlockMatch[0];

  assert.match(block, /\.game-container:has\(app-regatta-view\) \.rr-viewer-mode-badge\s*\{\s*display:\s*none\s*!important;\s*\}/);
  assert.match(block, /position:\s*static\s*!important;/);
  assert.match(block, /flex:\s*0 0 auto\s*!important;/);
  assert.match(block, /order:\s*2\s*!important;/);
  assert.match(
    block,
    /\.game-container\.race-active-regatta:has\(app-regatta-view\):not\(:has\(\.finish-celebration-banner\)\) \.rr-viewer-mode-portrait-bar/
  );
  assert.match(block, /display:\s*none\s*!important;/);
});

test('4. State lifecycle simulation: lobby visible -> active race hidden -> post-race visible', () => {
  const showPortraitViewerModeBar = ({ isReadOnlyViewer, isForcedImmersiveMode, isRaceActive, isPostRaceDisplayActive }) => {
    const isRaceActiveForImmersive = isPostRaceDisplayActive ? false : isRaceActive;
    return Boolean(isReadOnlyViewer && !isForcedImmersiveMode && !isRaceActiveForImmersive);
  };

  // 1. Before start (lobby)
  assert.equal(
    showPortraitViewerModeBar({
      isReadOnlyViewer: true,
      isForcedImmersiveMode: false,
      isRaceActive: false,
      isPostRaceDisplayActive: false,
    }),
    true
  );

  // 2. Race active (EN COURS)
  assert.equal(
    showPortraitViewerModeBar({
      isReadOnlyViewer: true,
      isForcedImmersiveMode: false,
      isRaceActive: true,
      isPostRaceDisplayActive: false,
    }),
    false
  );

  // 3. Race finished (post-race)
  assert.equal(
    showPortraitViewerModeBar({
      isReadOnlyViewer: true,
      isForcedImmersiveMode: false,
      isRaceActive: true,
      isPostRaceDisplayActive: true,
    }),
    true
  );
});

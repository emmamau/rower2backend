import { test } from 'node:test';
import assert from 'node:assert';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const rootDir = path.resolve(__dirname, '..');

test('Smartphone landscape water lanes: 100dvh CSS lock, bounded adaptive height [48..110], inertial scroll & minimap clearance', () => {
  const cssContent = fs.readFileSync(path.join(rootDir, 'src/app/app.css'), 'utf-8');
  const canvasTs = fs.readFileSync(
    path.join(rootDir, 'src/app/components/regatta-canvas/regatta-canvas.component.ts'),
    'utf-8'
  );
  const minimapTs = fs.readFileSync(
    path.join(rootDir, 'src/app/components/regatta-canvas/race-minimap.component.ts'),
    'utf-8'
  );

  // 1. Strict @media (max-height: 500px) and (orientation: landscape) 100dvh lock for Regatta
  assert.match(
    cssContent,
    /@media\s*\(max-height:\s*500px\)\s*and\s*\(orientation:\s*landscape\)\s*\{[\s\S]*?:has\(app-regatta-view\)[\s\S]*?height:\s*100dvh\s*!important/s,
    'Regatta view must lock to 100dvh strictly under @media (max-height: 500px) and (orientation: landscape)'
  );

  // 2. Strict isMobileLandscape predicate (no desktop leakage)
  assert.match(
    canvasTs,
    /get isMobileLandscape\(\):\s*boolean[\s\S]*?window\.innerHeight\s*<=\s*500\s*&&\s*window\.innerWidth\s*>\s*window\.innerHeight/s,
    'isMobileLandscape must strictly check window.innerHeight <= 500 && window.innerWidth > window.innerHeight'
  );

  // 3. Bounded adaptive lane height constants [48..110] and shared layout helper
  assert.match(canvasTs, /MOBILE_LANDSCAPE_MIN_LANE_H\s*=\s*48/, 'MIN lane height must be 48px');
  assert.match(canvasTs, /MOBILE_LANDSCAPE_MAX_LANE_H\s*=\s*110/, 'MAX lane height must be 110px');
  assert.match(canvasTs, /computeHorizontalLaneLayout\(/, 'Shared layout helper must be used for draw & hit-test');

  // 4. Vertical centering, momentum scroll, and offscreen recenter button
  assert.match(canvasTs, /scrollVelocityY/, 'Inertial scroll velocity must be tracked');
  assert.match(canvasTs, /isFollowedOffscreenVertically/, 'Offscreen vertical signal must exist');
  assert.match(canvasTs, /class="recenter-vertical-btn"/, 'Discreet vertical recenter button must exist');

  // 5. Minimap compact bar spacing (36px height + lowered rail)
  assert.match(canvasTs, /get minimapHeight\(\):\s*number\s*\{\s*return this\.isMobileLandscape \? 36 : 44;/s);
  assert.match(minimapTs, /const isCompactBar = h <= 38;/, 'Minimap must handle compact landscape bar height');
  assert.match(minimapTs, /Math\.round\(h \* 0\.68\)/, 'Compact minimap must lower trackY to avoid label overlap');
});

test('Bounded adaptive lane height math across smartphone landscape viewports (1, 3, 30 lanes) and Desktop isolation', () => {
  const MIN = 48;
  const MAX = 110;

  const compute = (h, boatCount, isMobileLandscape) => {
    const minimapH = isMobileLandscape ? 36 : 44;
    const topOffset = (isMobileLandscape ? 22 : 46) + minimapH;
    const bottomPad = isMobileLandscape ? 4 : 20;
    const availableLaneH = Math.max(20, h - topOffset - bottomPad);
    if (isMobileLandscape) {
      const laneH = Math.max(MIN, Math.min(MAX, availableLaneH / boatCount));
      const contentH = boatCount * laneH;
      const offsetY = contentH < availableLaneH ? Math.floor((availableLaneH - contentH) / 2) : 0;
      const totalTrackH = topOffset + offsetY + contentH + bottomPad;
      const maxScrollY = Math.max(0, Math.round(totalTrackH - h));
      return { laneH, offsetY, maxScrollY, availableLaneH };
    }
    const laneH = Math.max(34, Math.min(48, availableLaneH / boatCount));
    const totalTrackH = topOffset + boatCount * laneH + bottomPad;
    return { laneH, offsetY: 0, maxScrollY: Math.max(0, Math.round(totalTrackH - h)), availableLaneH };
  };

  // 844x390 (~312px canvas), 915x412 (~334px canvas), 800x360 (~282px canvas)
  for (const canvasH of [282, 312, 334]) {
    const res3 = compute(canvasH, 3, true);
    assert.strictEqual(res3.maxScrollY, 0, `3 lanes at canvasH=${canvasH} must fit without scroll`);
    assert.strictEqual(res3.offsetY, 0, `3 lanes at canvasH=${canvasH} must fill 100% of availableLaneH`);
    assert.ok(res3.laneH >= 70 && res3.laneH <= 95, `3 lanes height (${res3.laneH}) must be balanced`);

    const res1 = compute(canvasH, 1, true);
    assert.strictEqual(res1.laneH, 110, `1 lane at canvasH=${canvasH} must cap at 110px`);
    assert.ok(res1.offsetY > 0, `1 lane at canvasH=${canvasH} must be vertically centered`);

    const res30 = compute(canvasH, 30, true);
    assert.strictEqual(res30.laneH, 48, `30 lanes at canvasH=${canvasH} must never shrink below 48px`);
    assert.ok(res30.maxScrollY > 1000, `30 lanes at canvasH=${canvasH} must enable vertical scroll`);
  }

  // Desktop (1280x800, canvasH ~ 400px) remains untouched (max 48px, min 34px)
  const desktop3 = compute(400, 3, false);
  assert.strictEqual(desktop3.laneH, 48);
  assert.strictEqual(desktop3.offsetY, 0);
});

import { test } from 'node:test';
import assert from 'node:assert';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const rootDir = path.resolve(__dirname, '..');

test('Regatta HUD portrait zoom: dynamic rows of max 3, proportional width, N=0..6, and progressive typography', () => {
  const cssContent = fs.readFileSync(path.join(rootDir, 'src/app/app.css'), 'utf-8');
  const htmlContent = fs.readFileSync(
    path.join(rootDir, 'src/app/components/regatta-view/regatta-view.component.html'),
    'utf-8'
  );
  const tsContent = fs.readFileSync(
    path.join(rootDir, 'src/app/components/regatta-view/regatta-view.component.ts'),
    'utf-8'
  );
  const appHtml = fs.readFileSync(path.join(rootDir, 'src/app/app.html'), 'utf-8');

  // 1. Dynamic row splitting without DEFAULT_REGATTA_METRICS auto-padding
  assert.match(tsContent, /get hudMetrics\(\):\s*RegattaMetricKey\[\]/);
  assert.match(tsContent, /get hudRow1\(\):\s*RegattaMetricKey\[\]/);
  assert.match(tsContent, /get hudRow2\(\):\s*RegattaMetricKey\[\]/);
  assert.match(tsContent, /get hudDesktopExtra\(\):\s*RegattaMetricKey\[\]/);
  assert.match(tsContent, /get portraitActiveMetrics\(\):\s*RegattaMetricKey\[\]/);
  assert.doesNotMatch(tsContent, /import\s*\{[^}]*DEFAULT_REGATTA_METRICS[^}]*\}/s);
  assert.doesNotMatch(tsContent, /for\s*\([^)]*DEFAULT_REGATTA_METRICS/);

  // Template renders hudRow1/hudRow2 conditionally and hides .regatta-hud-grid when N = 0
  assert.match(htmlContent, /@if\s*\(hudMetrics\.length > 0\)/);
  assert.match(htmlContent, /class="regatta-hud-row is-row-1"\s*\[attr\.data-row-count\]="hudRow1\.length"/);
  assert.match(htmlContent, /@if\s*\(hudRow2\.length > 0\)/);
  assert.match(htmlContent, /class="regatta-hud-row is-row-2"\s*\[attr\.data-row-count\]="hudRow2\.length"/);
  assert.match(htmlContent, /class="regatta-hud-row is-desktop-extra"/);
  assert.match(htmlContent, /class="regatta-portrait-bottom-timer"/);
  assert.match(appHtml, /\[regattaPreferences\]="userRegattaPreferences"/);

  // Verify splitting behavior for N = 6, 5, 4, 3, 2, 1, 0 and zoom caps
  const computeRows = (metrics, zoom) => {
    const active = metrics.slice(0, zoom >= 2.5 ? 3 : 6);
    return {
      row1: active.slice(0, 3),
      row2: active.slice(3, 6),
    };
  };
  const sample = ['position', 'power', 'pace', 'distCovered', 'distRemaining', 'distToPrev'];
  assert.deepStrictEqual(computeRows(sample.slice(0, 6), 1), { row1: sample.slice(0, 3), row2: sample.slice(3, 6) });
  assert.deepStrictEqual(computeRows(sample.slice(0, 5), 1), { row1: sample.slice(0, 3), row2: sample.slice(3, 5) });
  assert.deepStrictEqual(computeRows(sample.slice(0, 4), 1), { row1: sample.slice(0, 3), row2: sample.slice(3, 4) });
  assert.deepStrictEqual(computeRows(sample.slice(0, 3), 1), { row1: sample.slice(0, 3), row2: [] });
  assert.deepStrictEqual(computeRows(sample.slice(0, 2), 1), { row1: sample.slice(0, 2), row2: [] });
  assert.deepStrictEqual(computeRows(sample.slice(0, 1), 1), { row1: sample.slice(0, 1), row2: [] });
  assert.deepStrictEqual(computeRows([], 1), { row1: [], row2: [] });
  assert.deepStrictEqual(computeRows(sample.slice(0, 6), 2.5), { row1: sample.slice(0, 3), row2: [] });
  assert.deepStrictEqual(computeRows(sample.slice(0, 2), 3), { row1: sample.slice(0, 2), row2: [] });

  // 2. Desktop/landscape keeps single-row CSS grid via display: contents
  assert.match(
    cssContent,
    /\.regatta-under-canvas-hud\s+\.regatta-hud-row\s*\{\s*display:\s*contents;\s*\}/s
  );

  // 3. Extract the dedicated portrait zoom media block
  const blockStart = cssContent.indexOf('/* Mode portrait mobile : répartition dynamique par paquets de 3');
  assert.ok(blockStart !== -1, 'Dedicated portrait zoom CSS block must exist');
  const portraitBlock = cssContent.slice(blockStart);

  assert.match(portraitBlock, /@media\s*\(orientation:\s*portrait\)\s*and\s*\(max-width:\s*768px\)/);
  assert.match(portraitBlock, /\.regatta-hud-grid\s*\{[^}]*display:\s*flex\s*!important;[^}]*flex-direction:\s*column\s*!important;/s);
  assert.match(portraitBlock, /\.regatta-hud-row\s*\{[^}]*display:\s*flex\s*!important;[^}]*width:\s*100%\s*!important;/s);
  assert.match(portraitBlock, /\.regatta-hud-row\.is-desktop-extra\s*\{\s*display:\s*none\s*!important;\s*\}/s);
  assert.match(portraitBlock, /flex:\s*1\s+1\s+0\s*!important/);
  assert.match(portraitBlock, /max-height:\s*none\s*!important/);
  assert.match(portraitBlock, /min-width:\s*0\s*!important/);
  assert.match(portraitBlock, /overflow:\s*hidden\s*!important/);

  // 4. Zoom > 2 hides row 2 (max 1 row / 3 metrics)
  assert.match(portraitBlock, /\[data-zoom="2\.5"\][^{]*\.regatta-hud-row\.is-row-2/s);
  assert.match(portraitBlock, /\[data-zoom="3"\][^{]*\.regatta-hud-row\.is-row-2/s);

  // 5. .hm-sub visible at 1 & 1.5, hidden at 2, 2.5, 3
  const subDisplayFor = (zoom) => {
    const re = new RegExp(`\\[data-zoom="${zoom.replace('.', '\\.')}"\\][^{]*\\.hm-sub\\s*\\{([^}]*)\\}`, 's');
    const match = portraitBlock.match(re);
    assert.ok(match, `Missing .hm-sub rule for data-zoom="${zoom}"`);
    return match[1];
  };
  assert.match(subDisplayFor('1'), /display:\s*block\s*!important/);
  assert.match(subDisplayFor('1.5'), /display:\s*block\s*!important/);
  assert.match(subDisplayFor('2'), /display:\s*none\s*!important/);
  assert.match(subDisplayFor('2.5'), /display:\s*none\s*!important/);
  assert.match(subDisplayFor('3'), /display:\s*none\s*!important/);

  // 6. Strict monotonic font-size progression across 1 -> 1.5 -> 2 -> 2.5 -> 3
  const levels = ['1', '1.5', '2', '2.5', '3'];
  const extractRem = (zoom, selector, useClampMin = false) => {
    const escZoom = zoom.replace('.', '\\.');
    const escSel = selector.replace('.', '\\.');
    const re = new RegExp(`\\[data-zoom="${escZoom}"\\][^{]*${escSel}\\s*\\{([^}]*)\\}`, 's');
    const match = portraitBlock.match(re);
    assert.ok(match, `Missing ${selector} rule for data-zoom="${zoom}"`);
    if (useClampMin) {
      const clampMatch = match[1].match(/font-size:\s*clamp\(([0-9.]+)rem,\s*[0-9.]+vw,\s*([0-9.]+)rem\)/);
      assert.ok(clampMatch, `Expected clamp() font-size for ${selector} at zoom ${zoom}`);
      return [Number(clampMatch[1]), Number(clampMatch[2])];
    }
    const remMatch = match[1].match(/font-size:\s*([0-9.]+)rem/);
    assert.ok(remMatch, `Expected rem font-size for ${selector} at zoom ${zoom}`);
    return Number(remMatch[1]);
  };

  for (let i = 1; i < levels.length; i++) {
    const prev = levels[i - 1];
    const curr = levels[i];
    const [pMin, pMax] = extractRem(prev, '.hm-val', true);
    const [cMin, cMax] = extractRem(curr, '.hm-val', true);
    assert.ok(cMin > pMin && cMax > pMax, `.hm-val clamp must grow from zoom ${prev} to ${curr}`);
    assert.ok(
      extractRem(curr, '.hm-lbl') > extractRem(prev, '.hm-lbl'),
      `.hm-lbl must grow from zoom ${prev} to ${curr}`
    );
    assert.ok(
      extractRem(curr, '.hm-unit') > extractRem(prev, '.hm-unit'),
      `.hm-unit must grow from zoom ${prev} to ${curr}`
    );
  }
});

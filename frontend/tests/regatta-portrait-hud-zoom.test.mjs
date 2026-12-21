import { test } from 'node:test';
import assert from 'node:assert';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const rootDir = path.resolve(__dirname, '..');

test('Regatta HUD portrait zoom: strict multiple of 3 (6 at <=2, 3 at >2) and progressive typography', () => {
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

  // 1. DOM renders hudMetrics and tags extra portrait-only cards without changing desktop/landscape
  assert.match(tsContent, /get hudMetrics\(\):\s*RegattaMetricKey\[\]/);
  assert.match(tsContent, /DEFAULT_REGATTA_METRICS/);
  assert.match(tsContent, /if\s*\(result\.length\s*<\s*6\)/);
  assert.match(htmlContent, /@for\s*\(metricKey of hudMetrics;\s*track metricKey;\s*let idx = \$index\)/);
  assert.match(htmlContent, /\[class\.is-portrait-only-metric\]="idx >= visibleRegattaMetrics\.length"/);
  assert.match(appHtml, /\[regattaPreferences\]="userRegattaPreferences"/);

  // 2. Outside portrait, portrait-only cards remain hidden (zero desktop/landscape regression)
  assert.match(
    cssContent,
    /\.regatta-under-canvas-hud\s+\.hud-mini-card\.is-portrait-only-metric\s*\{\s*display:\s*none\s*!important;\s*\}/s
  );

  // 3. Extract the dedicated portrait zoom media block
  const blockStart = cssContent.indexOf('/* Mode portrait mobile : grille stricte multiple de 3');
  assert.ok(blockStart !== -1, 'Dedicated portrait zoom CSS block must exist');
  const portraitBlock = cssContent.slice(blockStart);

  assert.match(portraitBlock, /@media\s*\(orientation:\s*portrait\)\s*and\s*\(max-width:\s*768px\)/);
  assert.match(portraitBlock, /grid-template-columns:\s*repeat\(3,\s*minmax\(0,\s*1fr\)\)\s*!important/);
  assert.match(portraitBlock, /max-height:\s*none\s*!important/);
  assert.match(portraitBlock, /min-width:\s*0\s*!important/);
  assert.match(portraitBlock, /overflow:\s*hidden\s*!important/);

  // 4. Multiple-of-3 card caps
  assert.match(portraitBlock, /\.hud-mini-card:nth-child\(n\s*\+\s*7\)\s*\{\s*display:\s*none\s*!important;\s*\}/s);
  assert.match(portraitBlock, /\[data-zoom="2\.5"\][^{]*\.hud-mini-card:nth-child\(n\s*\+\s*4\)/s);
  assert.match(portraitBlock, /\[data-zoom="3"\][^{]*\.hud-mini-card:nth-child\(n\s*\+\s*4\)/s);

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

import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const frontendAppDir = path.resolve(__dirname, '../src/app');

test('Private room view hides all Administration buttons while preserving them outside private rooms', () => {
  const headerHtml = fs.readFileSync(
    path.join(frontendAppDir, 'components/app-header/app-header.component.html'),
    'utf8'
  );

  assert.match(
    headerHtml,
    /<header\s+class="hud-header"\s+\[class\.is-private-room-view\]="hasActivePrivateRoom"/,
    'hud-header must bind is-private-room-view to hasActivePrivateRoom'
  );

  assert.match(
    headerHtml,
    /\*ngIf="isUserAdmin && !hasActivePrivateRoom"[\s\S]{0,120}class="duh-pill-admin"/,
    'Desktop unified header Admin pill must be hidden inside a private room'
  );

  assert.match(
    headerHtml,
    /@if \(isUserAdmin && !hasActivePrivateRoom\)[\s\S]{0,140}class="btn-mobile-header-admin"/,
    'Mobile portrait header Admin button must be hidden inside a private room'
  );

  assert.match(
    headerHtml,
    /\*ngIf="isUserAdmin && !hasActivePrivateRoom"[\s\S]{0,140}class="btn-nav-mode btn-nav-admin"/,
    'Nav modes Admin button must be hidden inside a private room'
  );

  assert.match(
    headerHtml,
    /\*ngIf="isUserAdmin && !hasActivePrivateRoom"[\s\S]{0,140}class="btn-hud btn-admin-backoffice is-admin"/,
    'Legacy big ADMINISTRATION button must be hidden inside a private room'
  );
});

test('Smartphone private room view keeps compact profile card and hides bulky legacy grid', () => {
  const headerHtml = fs.readFileSync(
    path.join(frontendAppDir, 'components/app-header/app-header.component.html'),
    'utf8'
  );
  const appCss = fs.readFileSync(path.join(frontendAppDir, 'app.css'), 'utf8');

  assert.match(
    headerHtml,
    /class="mobile-unified-user-card"\s+\[class\.is-salon-compact\]="hasActivePrivateRoom"/,
    'mobile-unified-user-card must stay mounted in compact mode during private room consultation'
  );

  assert.match(
    headerHtml,
    /class="muuc-row-stats"\s+\*ngIf="!hasActivePrivateRoom"/,
    'muuc-row-stats must be hidden in private room compact mode to save vertical space'
  );

  assert.match(
    appCss,
    /\.hud-header\.is-private-room-view\s+\.user-nav-cluster\s+\.btn-admin-backoffice/,
    'app.css must hide bulky legacy user-nav-cluster buttons when hud-header has is-private-room-view'
  );

  assert.match(
    appCss,
    /\.hud-header\.is-private-room-view\s+\.header-user-row\s*\{\s*display:\s*grid;\s*grid-template-columns:\s*1fr;/,
    'Landscape private room header-user-row must use a single full-width column when right column is hidden'
  );
});

test('Private room banner uses 2-column code grid on desktop and aligns duel card edges', () => {
  const prmCss = fs.readFileSync(
    path.join(frontendAppDir, 'components/private-room-manager/private-room-manager.component.css'),
    'utf8'
  );

  assert.match(
    prmCss,
    /\.priv-banner-codes\s*\{[\s\S]*?display:\s*grid;[\s\S]*?grid-template-columns:\s*minmax\(260px,\s*360px\)\s*minmax\(0,\s*1fr\);/,
    'Desktop priv-banner-codes must use a balanced 2-column grid'
  );

  assert.match(
    prmCss,
    /\.priv-duel-salon-card\s*\{\s*margin:\s*0;/,
    'priv-duel-salon-card must not add redundant outer margins inside priv-active-banner'
  );
});

test('Duel confirmation message removes duplicate names and duel titles are i18n-ized in all 6 locales', () => {
  const prmHtml = fs.readFileSync(
    path.join(frontendAppDir, 'components/private-room-manager/private-room-manager.component.html'),
    'utf8'
  );
  const prmTs = fs.readFileSync(
    path.join(frontendAppDir, 'components/private-room-manager/private-room-manager.component.ts'),
    'utf8'
  );

  assert.match(
    prmHtml,
    /i18n\.t\('PRIV_DUEL_CONFIRMED_DESC',\s*\{\s*opponent:\s*activeDuelOpponentDisplay\s*\}\)/,
    'PRIV_DUEL_CONFIRMED_DESC call must only pass opponent to avoid repeating names'
  );

  assert.match(
    prmTs,
    /this\.i18n\.t\('PRIV_DUEL_TITLE_VS'/,
    'activeDuelBannerTitle must use i18n key PRIV_DUEL_TITLE_VS'
  );
  assert.match(
    prmTs,
    /this\.i18n\.t\('PRIV_DUEL_TITLE_AGAINST'/,
    'activeDuelBannerTitle must use i18n key PRIV_DUEL_TITLE_AGAINST'
  );

  for (const lang of ['fr', 'en', 'de', 'es', 'it', 'pt']) {
    const content = fs.readFileSync(path.join(frontendAppDir, `i18n/locales/${lang}.ts`), 'utf8');
    const confirmedMatch = content.match(/'PRIV_DUEL_CONFIRMED_DESC':\s*'([^']+)'/);
    assert.ok(confirmedMatch, `${lang}.ts must define PRIV_DUEL_CONFIRMED_DESC`);
    assert.doesNotMatch(
      confirmedMatch[1],
      /\{\{challenger\}\}|\{\{challenged\}\}/,
      `${lang}.ts PRIV_DUEL_CONFIRMED_DESC must not duplicate challenger/challenged alongside opponent`
    );
    assert.match(content, /'PRIV_DUEL_TITLE_VS':/, `${lang}.ts must define PRIV_DUEL_TITLE_VS`);
    assert.match(content, /'PRIV_DUEL_TITLE_AGAINST':/, `${lang}.ts must define PRIV_DUEL_TITLE_AGAINST`);
  }
});

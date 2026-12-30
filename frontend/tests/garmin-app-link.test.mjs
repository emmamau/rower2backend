import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const frontendRoot = path.resolve(__dirname, '..');

test('Home dashboard and watch guidance modal include Garmin Connect IQ app installation link', () => {
  const homeHtml = fs.readFileSync(
    path.join(frontendRoot, 'src/app/components/home-dashboard/home-dashboard.component.html'),
    'utf8'
  );
  const modalHtml = fs.readFileSync(
    path.join(frontendRoot, 'src/app/components/modals/legal-terms-modal/legal-terms-modal.component.html'),
    'utf8'
  );

  for (const [name, html] of [
    ['home-dashboard.component.html', homeHtml],
    ['legal-terms-modal.component.html', modalHtml],
  ]) {
    assert.match(html, /i18n\.t\('GARMIN_APP_URL'\)/, `${name} must bind GARMIN_APP_URL`);
    assert.match(html, /i18n\.t\('GARMIN_APP_INSTALL_LINK_TEXT'\)/, `${name} must display GARMIN_APP_INSTALL_LINK_TEXT`);
    assert.match(html, /target="_blank"/, `${name} Garmin app link should open in a new tab`);
    assert.match(html, /rel="noopener noreferrer"/, `${name} Garmin app link should set rel="noopener noreferrer"`);
  }
});

test('All 7 locales define GARMIN_APP_URL and GARMIN_APP_INSTALL_LINK_TEXT', () => {
  const expectedLocales = {
    fr: 'fr-FR',
    en: 'en-US',
    de: 'de-DE',
    es: 'es-ES',
    it: 'it-IT',
    pt: 'pt-PT',
    nl: 'nl-NL',
  };

  for (const [lang, garminLocale] of Object.entries(expectedLocales)) {
    const content = fs.readFileSync(
      path.join(frontendRoot, `src/app/i18n/locales/${lang}.ts`),
      'utf8'
    );
    const expectedUrl = `https://apps.garmin.com/${garminLocale}/apps/1a93aebb-cb01-4d7c-8f10-9c3ccead7734`;
    assert.ok(
      content.includes(`'GARMIN_APP_URL': '${expectedUrl}'`),
      `locales/${lang}.ts must define GARMIN_APP_URL=${expectedUrl}`
    );
    assert.match(
      content,
      /'GARMIN_APP_INSTALL_LINK_TEXT':\s*'.+'/,
      `locales/${lang}.ts must define non-empty GARMIN_APP_INSTALL_LINK_TEXT`
    );
  }
});

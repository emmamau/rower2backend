import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const frontendRoot = path.resolve(__dirname, '..');

const GARMIN_APP_ID = '1a93aebb-cb01-4d7c-8f10-9c3ccead7734';
const EXPECTED_LOCALES = {
  fr: { garminLocale: 'fr-FR', ogLocale: 'fr_FR', nonConnected: /non connect/i, rules: /règles du jeu/i },
  en: { garminLocale: 'en-US', ogLocale: 'en_US', nonConnected: /non-connected/i, rules: /game rules/i },
  de: { garminLocale: 'de-DE', ogLocale: 'de_DE', nonConnected: /nicht vernetz/i, rules: /spielregeln/i },
  es: { garminLocale: 'es-ES', ogLocale: 'es_ES', nonConnected: /no conectad/i, rules: /reglas del juego/i },
  it: { garminLocale: 'it-IT', ogLocale: 'it_IT', nonConnected: /non conness/i, rules: /regole del gioco/i },
  pt: { garminLocale: 'pt-PT', ogLocale: 'pt_PT', nonConnected: /não conectad/i, rules: /regras do jogo/i },
};

test('index.html exposes non-connected rower FTMS Garmin app, store URL, and game rules in meta and JSON-LD', () => {
  const indexHtml = fs.readFileSync(path.join(frontendRoot, 'src/index.html'), 'utf8');

  assert.match(indexHtml, /non connect/i, 'index.html must mention non-connected rowers');
  assert.match(indexHtml, /rowerrace\.com/i, 'index.html must reference rowerrace.com Garmin app');
  assert.match(indexHtml, /FTMS/i, 'index.html must mention FTMS estimation');
  assert.match(indexHtml, /règles du jeu|barème des points/i, 'index.html must mention game rules/scoring');

  const ldMatch = indexHtml.match(/<script type="application\/ld\+json">([\s\S]*?)<\/script>/);
  assert.ok(ldMatch, 'index.html must contain JSON-LD structured data');
  const jsonLd = JSON.parse(ldMatch[1]);
  const appNode = jsonLd['@graph'].find((node) => node['@type'] === 'WebApplication');
  const faqNode = jsonLd['@graph'].find((node) => node['@type'] === 'FAQPage');

  assert.ok(appNode, 'JSON-LD must include WebApplication node');
  assert.equal(appNode.downloadUrl, `https://apps.garmin.com/fr-FR/apps/${GARMIN_APP_ID}`);
  assert.equal(appNode.installUrl, `https://apps.garmin.com/fr-FR/apps/${GARMIN_APP_ID}`);
  assert.ok(faqNode && faqNode.mainEntity.length >= 5, 'JSON-LD FAQPage must include compatibility and rules Q&A');
  assert.ok(
    faqNode.mainEntity.some((q) => /non connect/i.test(q.name)),
    'FAQPage must include a question about non-connected rowers'
  );
  assert.ok(
    faqNode.mainEntity.some((q) => /règles du jeu/i.test(q.name)),
    'FAQPage must include a question about game rules'
  );
});

test('All 6 locales define SEO meta keys mentioning non-connected Garmin FTMS and game rules', () => {
  const requiredKeys = [
    'SEO_META_TITLE',
    'SEO_META_DESCRIPTION',
    'SEO_META_KEYWORDS',
    'SEO_OG_LOCALE',
    'SEO_OG_DESCRIPTION',
    'SEO_TWITTER_DESCRIPTION',
    'SEO_IMAGE_ALT',
  ];

  for (const [lang, spec] of Object.entries(EXPECTED_LOCALES)) {
    const content = fs.readFileSync(
      path.join(frontendRoot, `src/app/i18n/locales/${lang}.ts`),
      'utf8'
    );
    for (const key of requiredKeys) {
      assert.match(content, new RegExp(`'${key}':\\s*'.+'`), `locales/${lang}.ts must define ${key}`);
    }
    assert.ok(
      content.includes(`'SEO_OG_LOCALE': '${spec.ogLocale}'`),
      `locales/${lang}.ts must set SEO_OG_LOCALE to ${spec.ogLocale}`
    );
    const metaDescMatch = content.match(/'SEO_META_DESCRIPTION':\s*'((?:\\'|[^'])*)'/);
    assert.ok(metaDescMatch, `locales/${lang}.ts must have parsable SEO_META_DESCRIPTION`);
    assert.match(metaDescMatch[1], spec.nonConnected, `locales/${lang}.ts SEO_META_DESCRIPTION must mention non-connected rowers`);
    assert.match(metaDescMatch[1], /FTMS/i, `locales/${lang}.ts SEO_META_DESCRIPTION must mention FTMS`);
    assert.match(metaDescMatch[1], /rowerrace\.com/i, `locales/${lang}.ts SEO_META_DESCRIPTION must mention rowerrace.com`);

    const leadMatch = content.match(/'SEO_LEAD':\s*'((?:\\'|[^'])*)'/);
    assert.ok(leadMatch, `locales/${lang}.ts must have parsable SEO_LEAD`);
    assert.match(leadMatch[1], spec.rules, `locales/${lang}.ts SEO_LEAD must mention game rules`);
  }
});

test('seo-footer.component.html covers all 6 languages with localized Garmin store links, non-connected mode, and game rules', () => {
  const html = fs.readFileSync(
    path.join(frontendRoot, 'src/app/components/seo-footer/seo-footer.component.html'),
    'utf8'
  );

  for (const [lang, spec] of Object.entries(EXPECTED_LOCALES)) {
    const url = `https://apps.garmin.com/${spec.garminLocale}/apps/${GARMIN_APP_ID}`;
    const occurrences = html.split(url).length - 1;
    assert.ok(occurrences >= 2, `seo-footer (${lang}) should link to ${url} in both card and FAQ (found ${occurrences})`);
    assert.match(html, new RegExp(`lang="${lang}"`), `seo-footer must contain article for lang="${lang}"`);
  }
});

test('app.ts syncs dynamic SEO meta tags and document title with the active language', () => {
  const appTs = fs.readFileSync(path.join(frontendRoot, 'src/app/app.ts'), 'utf8');
  assert.match(appTs, /import\s+\{[^}]*syncDocumentSeoMeta[^}]*\}\s+from\s+'\.\/utils\/seo\.utils'/);
  assert.match(appTs, /syncDocumentSeoMeta\(\{/);
  assert.match(appTs, /document\.title\s*=\s*this\.i18n\.t\('SEO_META_TITLE'\)/);
});

test('seo-features-grid uses balanced responsive columns for 6 cards (3 desktop / 2 tablet / 1 mobile)', () => {
  const css = fs.readFileSync(path.join(frontendRoot, 'src/app/app.css'), 'utf8');
  assert.match(css, /\.seo-features-grid\s*\{[\s\S]*?grid-template-columns:\s*repeat\(3,\s*minmax\(0,\s*1fr\)\)/);
  assert.match(css, /@media\s*\(max-width:\s*960px\)\s*\{[\s\S]*?\.seo-features-grid\s*\{[\s\S]*?grid-template-columns:\s*repeat\(2,\s*minmax\(0,\s*1fr\)\)/);
  assert.match(css, /@media\s*\(max-width:\s*639px\)\s*\{[\s\S]*?\.seo-features-grid\s*\{[\s\S]*?grid-template-columns:\s*1fr/);
});

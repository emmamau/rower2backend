import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const frontendRoot = path.resolve(__dirname, '..');

const GARMIN_APP_ID = '1a93aebb-cb01-4d7c-8f10-9c3ccead7734';
const PLAY_STORE_URL = 'https://play.google.com/store/apps/details?id=com.rowerrace.appmobile';
const EXPECTED_LOCALES = {
  fr: {
    garminLocale: 'fr-FR',
    ogLocale: 'fr_FR',
    nonConnected: /non connect/i,
    rules: /règles du jeu/i,
    rowerVocab: /rameur/i,
    ergVocab: /ergom[èe]tre/i,
    sportVocab: /sport|cardio|fitness/i,
  },
  en: {
    garminLocale: 'en-US',
    ogLocale: 'en_US',
    nonConnected: /non-connected/i,
    rules: /game rules/i,
    rowerVocab: /rowing machine|indoor rowing/i,
    ergVocab: /ergometer|\berg\b/i,
    sportVocab: /sport|cardio|fitness/i,
  },
  de: {
    garminLocale: 'de-DE',
    ogLocale: 'de_DE',
    nonConnected: /nicht vernetz/i,
    rules: /spielregeln/i,
    rowerVocab: /ruderger[äa]t|indoor-rudern/i,
    ergVocab: /ruderergometer|ergometer/i,
    sportVocab: /rudersport|sport|cardio|fitness/i,
  },
  es: {
    garminLocale: 'es-ES',
    ogLocale: 'es_ES',
    nonConnected: /no conectad/i,
    rules: /reglas del juego/i,
    rowerVocab: /m[áa]quina de remo|remo indoor/i,
    ergVocab: /erg[óo]metro/i,
    sportVocab: /deporte|cardio|fitness/i,
  },
  it: {
    garminLocale: 'it-IT',
    ogLocale: 'it_IT',
    nonConnected: /non conness/i,
    rules: /regole del gioco/i,
    rowerVocab: /vogatore|canottaggio indoor/i,
    ergVocab: /remoergometro|ergometro/i,
    sportVocab: /sport|cardio|fitness/i,
  },
  pt: {
    garminLocale: 'pt-PT',
    ogLocale: 'pt_PT',
    nonConnected: /não conectad/i,
    rules: /regras do jogo/i,
    rowerVocab: /m[áa]quina de remo|remo indoor/i,
    ergVocab: /erg[óô]metro/i,
    sportVocab: /desporto|esporte|cardio|fitness/i,
  },
  nl: {
    garminLocale: 'nl-NL',
    ogLocale: 'nl_NL',
    nonConnected: /niet-verbonden/i,
    rules: /spelregels/i,
    rowerVocab: /roeitrainer|indoor roeien/i,
    ergVocab: /ergometer|\bergo\b/i,
    sportVocab: /sport|cardio|fitness/i,
  },
};

test('index.html exposes indoor rowing, ergometer, sport vocabulary, store URLs, JSON-LD, og:locale:alternate and noscript', () => {
  const indexHtml = fs.readFileSync(path.join(frontendRoot, 'src/index.html'), 'utf8');

  assert.match(indexHtml, /rameur indoor/i, 'index.html must mention indoor rowing machine');
  assert.match(indexHtml, /ergom[èe]tre/i, 'index.html must mention ergometer');
  assert.match(indexHtml, /sport/i, 'index.html must mention sport');
  assert.match(indexHtml, /cardio/i, 'index.html must mention cardio');
  assert.match(indexHtml, /fitness/i, 'index.html must mention fitness');
  assert.match(indexHtml, /non connect/i, 'index.html must mention non-connected rowers');
  assert.match(indexHtml, /rowerrace\.com/i, 'index.html must reference rowerrace.com');
  assert.match(indexHtml, /FTMS/i, 'index.html must mention FTMS');
  assert.match(indexHtml, /règles du jeu|barème des points/i, 'index.html must mention game rules/scoring');
  assert.match(indexHtml, /<noscript>[\s\S]*RowerRace[\s\S]*<\/noscript>/i, 'index.html must include crawlable noscript fallback');

  for (const ogLocale of ['en_US', 'de_DE', 'es_ES', 'it_IT', 'pt_PT', 'nl_NL']) {
    assert.ok(
      indexHtml.includes(`<meta property="og:locale:alternate" content="${ogLocale}">`),
      `index.html must include og:locale:alternate for ${ogLocale}`
    );
  }

  const ldMatch = indexHtml.match(/<script type="application\/ld\+json">([\s\S]*?)<\/script>/);
  assert.ok(ldMatch, 'index.html must contain JSON-LD structured data');
  const jsonLd = JSON.parse(ldMatch[1]);
  const siteNode = jsonLd['@graph'].find((node) => node['@type'] === 'WebSite');
  const appNode = jsonLd['@graph'].find((node) => node['@type'] === 'WebApplication');
  const faqNode = jsonLd['@graph'].find((node) => node['@type'] === 'FAQPage');

  assert.ok(siteNode && Array.isArray(siteNode.inLanguage) && siteNode.inLanguage.length === 7, 'JSON-LD must include multilingual WebSite node');
  assert.ok(appNode, 'JSON-LD must include WebApplication node');
  assert.deepEqual(appNode.downloadUrl, [PLAY_STORE_URL, `https://apps.garmin.com/fr-FR/apps/${GARMIN_APP_ID}`]);
  assert.deepEqual(appNode.installUrl, [PLAY_STORE_URL, `https://apps.garmin.com/fr-FR/apps/${GARMIN_APP_ID}`]);
  assert.ok(Array.isArray(appNode.availableLanguage) && appNode.availableLanguage.length === 7, 'WebApplication must declare all 7 availableLanguage codes');
  assert.match(appNode.keywords, /ergom[èe]tre/i, 'WebApplication JSON-LD keywords must include ergometer');
  assert.ok(Array.isArray(appNode.featureList) && appNode.featureList.length >= 4, 'WebApplication JSON-LD must expose featureList');
  assert.ok(faqNode && faqNode.mainEntity.length >= 6, 'JSON-LD FAQPage must include compatibility and rules Q&A');
  assert.ok(
    faqNode.mainEntity.some((q) => /non connect/i.test(q.name)),
    'FAQPage must include a question about non-connected rowers'
  );
  assert.ok(
    faqNode.mainEntity.some((q) => /règles du jeu/i.test(q.name)),
    'FAQPage must include a question about game rules'
  );
});

test('All 6 locales define SEO meta keys with indoor rowing, ergometer, sport, FTMS, non-connected and rules vocabulary', () => {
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

    const metaTitleMatch = content.match(/'SEO_META_TITLE':\s*'((?:\\'|[^'])*)'/);
    assert.ok(metaTitleMatch, `locales/${lang}.ts must have parsable SEO_META_TITLE`);
    assert.match(metaTitleMatch[1], spec.ergVocab, `locales/${lang}.ts SEO_META_TITLE must mention ergometer`);

    const metaDescMatch = content.match(/'SEO_META_DESCRIPTION':\s*'((?:\\'|[^'])*)'/);
    assert.ok(metaDescMatch, `locales/${lang}.ts must have parsable SEO_META_DESCRIPTION`);
    assert.match(metaDescMatch[1], spec.nonConnected, `locales/${lang}.ts SEO_META_DESCRIPTION must mention non-connected rowers`);
    assert.match(metaDescMatch[1], /FTMS/i, `locales/${lang}.ts SEO_META_DESCRIPTION must mention FTMS`);
    assert.match(metaDescMatch[1], /rowerrace\.com/i, `locales/${lang}.ts SEO_META_DESCRIPTION must mention rowerrace.com`);
    assert.match(metaDescMatch[1], spec.rowerVocab, `locales/${lang}.ts SEO_META_DESCRIPTION must mention rowing machine / indoor rowing`);
    assert.match(metaDescMatch[1], spec.ergVocab, `locales/${lang}.ts SEO_META_DESCRIPTION must mention ergometer`);
    assert.match(metaDescMatch[1], spec.sportVocab, `locales/${lang}.ts SEO_META_DESCRIPTION must mention sport/cardio/fitness`);

    const metaKeywordsMatch = content.match(/'SEO_META_KEYWORDS':\s*'((?:\\'|[^'])*)'/);
    assert.ok(metaKeywordsMatch, `locales/${lang}.ts must have parsable SEO_META_KEYWORDS`);
    assert.match(metaKeywordsMatch[1], spec.rowerVocab, `locales/${lang}.ts SEO_META_KEYWORDS must include indoor rowing machine terms`);
    assert.match(metaKeywordsMatch[1], spec.ergVocab, `locales/${lang}.ts SEO_META_KEYWORDS must include ergometer terms`);
    assert.match(metaKeywordsMatch[1], /Hyrox/i, `locales/${lang}.ts SEO_META_KEYWORDS must include Hyrox`);
    assert.match(metaKeywordsMatch[1], /CrossFit/i, `locales/${lang}.ts SEO_META_KEYWORDS must include CrossFit`);
    assert.match(metaKeywordsMatch[1], /2000m/i, `locales/${lang}.ts SEO_META_KEYWORDS must include 2000m`);

    const leadMatch = content.match(/'SEO_LEAD':\s*'((?:\\'|[^'])*)'/);
    assert.ok(leadMatch, `locales/${lang}.ts must have parsable SEO_LEAD`);
    assert.match(leadMatch[1], spec.rules, `locales/${lang}.ts SEO_LEAD must mention game rules`);
  }
});

test('seo-footer.component.html covers all 6 languages with localized store links, ergometer/indoor rowing topics, and FAQ', () => {
  const html = fs.readFileSync(
    path.join(frontendRoot, 'src/app/components/seo-footer/seo-footer.component.html'),
    'utf8'
  );

  for (const [lang, spec] of Object.entries(EXPECTED_LOCALES)) {
    const url = `https://apps.garmin.com/${spec.garminLocale}/apps/${GARMIN_APP_ID}`;
    assert.ok(html.includes(url), `seo-footer (${lang}) must link directly to ${url}`);
    const articleMatch = html.match(new RegExp(`<article[^>]*lang="${lang}"[^>]*>([\\s\\S]*?)<\\/article>`));
    assert.ok(articleMatch, `seo-footer must contain article for lang="${lang}"`);
    const articleBody = articleMatch[1];
    assert.match(articleBody, spec.rowerVocab, `seo-footer (${lang}) must mention rowing machine / indoor rowing`);
    assert.match(articleBody, spec.ergVocab, `seo-footer (${lang}) must mention ergometer`);
    assert.match(articleBody, spec.sportVocab, `seo-footer (${lang}) must mention sport/cardio/fitness`);
    assert.match(articleBody, /class="seo-topics-list"/, `seo-footer (${lang}) must include semantic topics list`);
    assert.ok(articleBody.includes(`[href]="i18n.t('GARMIN_APP_URL')"`), `seo-footer (${lang}) FAQ must link to GARMIN_APP_URL`);
  }
});

test('sitemap.xml and manifest.webmanifest expose reciprocal hreflang links and sports/fitness metadata', () => {
  const sitemap = fs.readFileSync(path.join(frontendRoot, 'public/sitemap.xml'), 'utf8');
  const manifest = JSON.parse(fs.readFileSync(path.join(frontendRoot, 'public/manifest.webmanifest'), 'utf8'));

  for (const lang of Object.keys(EXPECTED_LOCALES)) {
    const occurrences = sitemap.split(`hreflang="${lang}"`).length - 1;
    assert.ok(occurrences >= 8, `sitemap.xml must include reciprocal hreflang="${lang}" on root and all 7 language URLs (found ${occurrences})`);
  }
  assert.ok(Array.isArray(manifest.categories) && manifest.categories.includes('sports') && manifest.categories.includes('fitness'));
  assert.match(manifest.description, /ergom[èe]tre/i, 'manifest description must mention ergometer');
  assert.match(manifest.description, /rameur indoor/i, 'manifest description must mention indoor rowing');
});

test('app.ts and seo.utils.ts sync dynamic SEO meta tags, canonical URL, JSON-LD keywords and document title', () => {
  const appTs = fs.readFileSync(path.join(frontendRoot, 'src/app/app.ts'), 'utf8');
  const seoUtilsTs = fs.readFileSync(path.join(frontendRoot, 'src/app/utils/seo.utils.ts'), 'utf8');
  assert.match(appTs, /import\s+\{[^}]*syncDocumentSeoMeta[^}]*\}\s+from\s+'\.\/utils\/seo\.utils'/);
  assert.match(appTs, /syncDocumentSeoMeta\(\{/);
  assert.match(appTs, /canonicalUrl/);
  assert.match(appTs, /document\.title\s*=\s*this\.i18n\.t\('SEO_META_TITLE'\)/);
  assert.match(seoUtilsTs, /export function setCanonicalLink/);
  assert.match(seoUtilsTs, /appNode\.keywords\s*=\s*options\.keywords/);
});

test('seo-features-grid uses balanced responsive columns for 6 cards (3 desktop / 2 tablet / 1 mobile)', () => {
  const css = fs.readFileSync(path.join(frontendRoot, 'src/app/components/seo-footer/seo-footer.component.css'), 'utf8');
  assert.match(css, /\.seo-features-grid\s*\{[\s\S]*?grid-template-columns:\s*repeat\(3,\s*minmax\(0,\s*1fr\)\)/);
  assert.match(css, /@media\s*\(max-width:\s*960px\)\s*\{[\s\S]*?\.seo-features-grid\s*\{[\s\S]*?grid-template-columns:\s*repeat\(2,\s*minmax\(0,\s*1fr\)\)/);
  assert.match(css, /@media\s*\(max-width:\s*639px\)\s*\{[\s\S]*?\.seo-features-grid\s*\{[\s\S]*?grid-template-columns:\s*1fr/);
});

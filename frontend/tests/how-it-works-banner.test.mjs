import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);

const frontendRoot = path.resolve(__dirname, '..');
const infographicsDir = path.resolve(frontendRoot, 'public/infographics');
const appHtmlPath = path.resolve(frontendRoot, 'src/app/app.html');
const bannerDir = path.resolve(frontendRoot, 'src/app/components/how-it-works-banner');
const bannerTsPath = path.join(bannerDir, 'how-it-works-banner.component.ts');
const bannerHtmlPath = path.join(bannerDir, 'how-it-works-banner.component.html');
const bannerCssPath = path.join(bannerDir, 'how-it-works-banner.component.css');

const LANGS = ['fr', 'en', 'de', 'es', 'it', 'pt', 'nl'];

test('How-it-works assets: all 7 languages have optimized banner and HD WebP variants alongside JPG fallbacks', () => {
  for (const lang of LANGS) {
    const jpgPath = path.join(infographicsDir, `how-it-works-${lang}.jpg`);
    const bannerWebpPath = path.join(infographicsDir, `how-it-works-${lang}-banner.webp`);
    const hdWebpPath = path.join(infographicsDir, `how-it-works-${lang}-hd.webp`);

    assert.ok(fs.existsSync(jpgPath), `Missing JPG fallback for ${lang}`);
    assert.ok(fs.existsSync(bannerWebpPath), `Missing banner WebP for ${lang}`);
    assert.ok(fs.existsSync(hdWebpPath), `Missing HD WebP for ${lang}`);

    const jpgSize = fs.statSync(jpgPath).size;
    const bannerSize = fs.statSync(bannerWebpPath).size;
    const hdSize = fs.statSync(hdWebpPath).size;

    assert.ok(bannerSize < jpgSize * 0.25, `Banner WebP for ${lang} should be much smaller than JPG`);
    assert.ok(hdSize < jpgSize * 0.5, `HD WebP for ${lang} should be much smaller than JPG`);
  }
});

test('How-it-works visibility: shown only on home view and hidden when a private room or race is active', () => {
  const appHtml = fs.readFileSync(appHtmlPath, 'utf8');
  assert.match(
    appHtml,
    /@if\s*\(\s*siteView === 'home'\s*&&\s*!activePrivateRoom\s*&&\s*!isRaceActive\s*&&\s*!isPostRaceDisplayActive\s*&&\s*!isMobileFullscreenOnly\s*\)\s*\{\s*<app-how-it-works-banner/,
    'app-how-it-works-banner should only render on home view without active private room or active race'
  );
});

test('How-it-works component: uses <picture> WebP + lazy mount on expand + zoomable HD lightbox', () => {
  const html = fs.readFileSync(bannerHtmlPath, 'utf8');
  const ts = fs.readFileSync(bannerTsPath, 'utf8');
  const css = fs.readFileSync(bannerCssPath, 'utf8');

  // Lazy mount when expanded
  assert.match(html, /@if\s*\(hasBeenExpanded \|\| !isCollapsed\)/, 'Banner image should only mount when expanded');
  assert.match(html, /<picture class="hiw-picture">/, 'Banner should use <picture> for WebP delivery');
  assert.match(html, /infographicBannerWebpSrc/, 'Banner should reference WebP banner source');
  assert.match(html, /width="1440"[\s\S]*?height="617"/, 'Banner image should declare 21:9 1440x617 dimensions');
  assert.match(html, /loading="lazy"/, 'Banner image should use lazy loading');

  // Store links (Google Play Android app + Garmin Connect IQ)
  assert.match(html, /https:\/\/play\.google\.com\/store\/apps\/details\?id=com\.rowerrace\.appmobile/, 'Banner should link to Google Play Android app');
  assert.match(html, /GARMIN_APP_URL/, 'Banner should link to localized Garmin Connect IQ app');

  // Zoomable HD lightbox
  assert.match(html, /infographicHdWebpSrc/, 'Lightbox should reference HD WebP source');
  assert.match(html, /width="2720"[\s\S]*?height="1166"/, 'Lightbox image should declare 21:9 2720x1166 dimensions');
  assert.match(html, /toggleLightboxZoom\(\)/, 'Lightbox should expose zoom toggle');
  assert.match(html, /INFOGRAPHIC_ZOOM_IN/, 'Lightbox should use INFOGRAPHIC_ZOOM_IN i18n key');
  assert.match(html, /INFOGRAPHIC_ZOOM_OUT/, 'Lightbox should use INFOGRAPHIC_ZOOM_OUT i18n key');

  // Auto-collapse rules in TS
  assert.match(ts, /if\s*\(this\.isPaired \|\| this\.isWatchConfirmed\)/, 'Should auto-collapse when watch is paired');
  assert.match(ts, /\(max-width: 640px\) and \(orientation: portrait\)/, 'Should auto-collapse on mobile portrait');
  assert.match(ts, /isLightboxZoomed\s*=\s*false/, 'Should manage lightbox zoom state');

  // Native 21:9 (3061/1312) ratio and mobile zoom CSS
  assert.match(css, /aspect-ratio:\s*3061\s*\/\s*1312/, 'CSS should enforce native 21:9 (3061/1312) aspect ratio');
  assert.doesNotMatch(css, /1024\s*\/\s*438/, 'Obsolete 1024/438 aspect ratio should be removed');
  assert.match(css, /\.hiw-lightbox-image\.is-zoomed/, 'CSS should define zoomed lightbox image styles');
});

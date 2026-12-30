import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const require = createRequire(import.meta.url);
const ts = require(path.resolve(__dirname, '../node_modules/typescript'));

async function createI18nRuntime({ savedLang = null, browserLang = 'fr-FR', browserLanguages = null, search = '' } = {}) {
  const servicePath = path.resolve(__dirname, '../src/app/services/i18n.service.ts');
  const storage = new Map();
  if (savedLang) {
    storage.set('rower_app_lang', savedLang);
  }

  const localStorageMock = {
    getItem: (k) => (storage.has(k) ? storage.get(k) : null),
    setItem: (k, v) => storage.set(k, String(v)),
    removeItem: (k) => storage.delete(k)
  };

  const moduleCache = new Map();

  function compileAndLoad(tsFilePath) {
    const resolved = path.resolve(tsFilePath);
    if (moduleCache.has(resolved)) {
      return moduleCache.get(resolved).exports;
    }

    // Rewrite dynamic import('../i18n/locales/xx') to Promise.resolve(require('../i18n/locales/xx')) for VM execution
    const source = fs
      .readFileSync(resolved, 'utf8')
      .replace(/import\((['"][^'"]+['"])\)/g, 'Promise.resolve(require($1))');

    const transpiled = ts.transpileModule(source, {
      compilerOptions: {
        module: ts.ModuleKind.CommonJS,
        target: ts.ScriptTarget.ES2022,
        experimentalDecorators: true,
        esModuleInterop: true
      }
    }).outputText;

    const mod = { exports: {} };
    moduleCache.set(resolved, mod);

    const localRequire = (specifier) => {
      if (specifier === '@angular/core') {
        return {
          Injectable: () => (target) => target,
          signal: (initial) => {
            let value = initial;
            const fn = () => value;
            fn.set = (next) => {
              value = next;
            };
            return fn;
          }
        };
      }
      if (specifier.startsWith('.')) {
        const base = path.resolve(path.dirname(resolved), specifier);
        if (fs.existsSync(`${base}.ts`)) {
          return compileAndLoad(`${base}.ts`);
        }
        if (fs.existsSync(path.join(base, 'index.ts'))) {
          return compileAndLoad(path.join(base, 'index.ts'));
        }
      }
      throw new Error(`Unexpected import "${specifier}" from ${resolved}`);
    };

    const fn = new vm.Script(
      `(function(exports, require, module, __filename, __dirname, localStorage, navigator, window) {\n${transpiled}\n})`,
      { filename: resolved }
    ).runInThisContext();

    fn(
      mod.exports,
      localRequire,
      mod,
      resolved,
      path.dirname(resolved),
      localStorageMock,
      { language: browserLang, languages: browserLanguages || [browserLang] },
      { location: { search } }
    );

    return mod.exports;
  }

  const { I18nService } = compileAndLoad(servicePath);
  const service = new I18nService();
  await service.init();
  return { service, storage };
}

test('Dutch (nl) auto-detection handles nl, nl-NL, nl-BE, navigator.languages, and ?lang=nl', async () => {
  for (const tag of ['nl', 'nl-NL', 'nl-BE']) {
    const { service } = await createI18nRuntime({ browserLang: tag });
    assert.equal(service.getCurrentLang(), 'nl', `Expected nl for browserLang=${tag}`);
    assert.equal(service.isAutoLanguage(), true);
    assert.equal(service.getIntlLocale(), 'nl-NL');
    assert.equal(service.t('BTN_PRIVATE_ROOMS'), 'Privékamers');
  }

  const multi = await createI18nRuntime({
    browserLang: 'en-US',
    browserLanguages: ['nl-BE', 'en-US']
  });
  assert.equal(multi.service.getCurrentLang(), 'nl');

  const query = await createI18nRuntime({
    savedLang: 'fr',
    browserLang: 'fr-FR',
    search: '?lang=nl'
  });
  assert.equal(query.service.getCurrentLang(), 'nl');
  assert.equal(query.service.isAutoLanguage(), false);
});

test('Dutch (nl) manual selection, resetToAutoLanguage, ordinals, countdowns, and error translation', async () => {
  const { service, storage } = await createI18nRuntime({ browserLang: 'nl-NL' });
  assert.equal(service.languages.length, 7);
  assert.ok(service.languages.some((l) => l.code === 'nl' && l.label === 'Nederlands' && l.flag === '🇳🇱'));

  // Dutch countdowns and ordinals
  assert.equal(service.formatDetailedCountdown(2 * 86400 + 5 * 3600 + 120), '2d 5u');
  assert.equal(service.formatDetailedCountdown(3665), '1u 1m');
  assert.equal(service.formatDetailedCountdown(4 * 60 + 9), '4m 9s');
  assert.equal(service.formatRankOrdinal(1), '1e');
  assert.equal(service.formatRankOrdinal(2), '2e');
  assert.equal(service.formatRankOrdinal(3), '3e');
  assert.equal(service.formatRankOrdinal(4), '4e');

  // Interpolation & error translation
  assert.equal(
    service.t('ADMIN_PAGINATION_INFO', { page: 2, totalPages: 5, total: 42 }),
    'Pagina 2 van 5 (42 gebruikers)'
  );
  assert.equal(
    service.translateError({ error: { message: 'Salon introuvable' } }),
    'Privékamer niet gevonden of verlopen.'
  );

  // Manual override to English, then reset back to Auto (nl-NL)
  service.setLang('en');
  await service.ensureLocaleLoaded('en');
  assert.equal(service.getCurrentLang(), 'en');
  assert.equal(service.isAutoLanguage(), false);
  assert.equal(storage.get('rower_app_lang'), 'en');

  const resolved = service.resetToAutoLanguage();
  assert.equal(resolved, 'nl');
  assert.equal(service.getCurrentLang(), 'nl');
  assert.equal(service.isAutoLanguage(), true);
  assert.equal(storage.has('rower_app_lang'), false);
});

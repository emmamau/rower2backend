import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import { fileURLToPath } from 'node:url';
import ts from 'typescript';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const frontendAppDir = path.resolve(__dirname, '../src/app');

function loadTranspiledLegalLinkUtil() {
  const source = fs.readFileSync(path.join(frontendAppDir, 'utils/legal-link.util.ts'), 'utf8');
  const transpiled = ts.transpileModule(source, {
    compilerOptions: {
      module: ts.ModuleKind.CommonJS,
      target: ts.ScriptTarget.ES2022,
      strict: true
    }
  });
  const moduleObj = { exports: {} };
  const fn = new vm.Script(
    `(function(exports, module) { ${transpiled.outputText} })`,
    { filename: 'legal-link.util.js' }
  ).runInThisContext();
  fn(moduleObj.exports, moduleObj);
  return moduleObj.exports;
}

const {
  normalizeSupportedLang,
  extractQueryLang,
  extractLegalRouteFromLocation,
  buildLegalPageUrl
} = loadTranspiledLegalLinkUtil();

test('1. app.routes.ts declares direct CGU / terms / legal routes with optional :lang', () => {
  const routesContent = fs.readFileSync(path.join(frontendAppDir, 'app.routes.ts'), 'utf8');
  for (const routePath of [
    'cgu',
    'cgu/:lang',
    'terms',
    'terms/:lang',
    'legal',
    'legal/:lang',
    'conditions-generales-utilisation',
    'conditions-generales'
  ]) {
    assert.ok(
      routesContent.includes(`'${routePath}'`),
      `app.routes.ts must declare direct route '${routePath}'`
    );
  }
});

test('2. legal-link.util parses direct CGU paths, aliases, query params, and language tags', () => {
  assert.equal(normalizeSupportedLang('EN'), 'en');
  assert.equal(normalizeSupportedLang('fr-FR'), 'fr');
  assert.equal(normalizeSupportedLang('nl-NL'), 'nl');
  assert.equal(normalizeSupportedLang('nl-BE'), 'nl');
  assert.equal(normalizeSupportedLang('jp'), null);

  assert.equal(extractQueryLang('?foo=bar&lang=de'), 'de');
  assert.equal(extractQueryLang('?lang=nl'), 'nl');
  assert.equal(extractQueryLang('?lang=invalid'), null);

  assert.deepEqual(extractLegalRouteFromLocation('/cgu', ''), {
    isLegalPage: true,
    lang: null,
    baseSlug: 'cgu',
    hasPathLang: false
  });

  assert.deepEqual(extractLegalRouteFromLocation('/cgu/en/', ''), {
    isLegalPage: true,
    lang: 'en',
    baseSlug: 'cgu',
    hasPathLang: true
  });

  assert.deepEqual(extractLegalRouteFromLocation('/CGU', '?lang=es'), {
    isLegalPage: true,
    lang: 'es',
    baseSlug: 'cgu',
    hasPathLang: false
  });

  assert.deepEqual(extractLegalRouteFromLocation('/terms/it', ''), {
    isLegalPage: true,
    lang: 'it',
    baseSlug: 'terms',
    hasPathLang: true
  });

  assert.deepEqual(extractLegalRouteFromLocation('/legal', '?lang=pt'), {
    isLegalPage: true,
    lang: 'pt',
    baseSlug: 'legal',
    hasPathLang: false
  });

  assert.deepEqual(extractLegalRouteFromLocation('/cgu/nl', ''), {
    isLegalPage: true,
    lang: 'nl',
    baseSlug: 'cgu',
    hasPathLang: true
  });

  assert.deepEqual(extractLegalRouteFromLocation('/conditions-generales-utilisation/de', ''), {
    isLegalPage: true,
    lang: 'de',
    baseSlug: 'conditions-generales-utilisation',
    hasPathLang: true
  });

  assert.deepEqual(extractLegalRouteFromLocation('/cgu/unknown', '?lang=fr'), {
    isLegalPage: true,
    lang: 'fr',
    baseSlug: 'cgu',
    hasPathLang: false
  });

  assert.deepEqual(extractLegalRouteFromLocation('/r/abc-def-ghi', ''), {
    isLegalPage: false,
    lang: null,
    baseSlug: 'cgu',
    hasPathLang: false
  });

  assert.deepEqual(extractLegalRouteFromLocation('/', '?lang=en'), {
    isLegalPage: false,
    lang: 'en',
    baseSlug: 'cgu',
    hasPathLang: false
  });
});

test('3. buildLegalPageUrl preserves slug and path-vs-query language format', () => {
  assert.equal(buildLegalPageUrl('en', '/cgu'), '/cgu?lang=en');
  assert.equal(buildLegalPageUrl('de', '/cgu/fr'), '/cgu/de');
  assert.equal(buildLegalPageUrl('es', '/terms/en', '#rgpd'), '/terms/es#rgpd');
  assert.equal(buildLegalPageUrl('it', '/legal'), '/legal?lang=it');
  assert.equal(buildLegalPageUrl('fr', '/'), '/cgu?lang=fr');
});

test('4. LegalTermsModalComponent provides standalone mode and direct language selector for all 6 languages', () => {
  const modalHtml = fs.readFileSync(
    path.join(frontendAppDir, 'components/modals/legal-terms-modal/legal-terms-modal.component.html'),
    'utf8'
  );
  const modalTs = fs.readFileSync(
    path.join(frontendAppDir, 'components/modals/legal-terms-modal/legal-terms-modal.component.ts'),
    'utf8'
  );

  assert.ok(modalTs.includes('isLegalTermsPage'), 'Component must accept isLegalTermsPage input');
  assert.ok(modalTs.includes('languageChange'), 'Component must emit languageChange');
  assert.ok(modalTs.includes('selectLanguage('), 'Component must expose selectLanguage');
  assert.ok(modalTs.includes('directLegalUrl'), 'Component must expose directLegalUrl');

  assert.ok(modalHtml.includes('legal-standalone-overlay'), 'Template must style standalone overlay mode');
  assert.ok(modalHtml.includes('legal-lang-bar'), 'Template must render language selector bar inside CGU document');
  assert.ok(modalHtml.includes('selectLanguage(item.code)'), 'Template must allow clicking each language button');
  assert.ok(modalHtml.includes('[attr.lang]="i18n.getCurrentLang()"'), 'Document article must set lang attribute');
  assert.ok(modalHtml.includes('LEGAL_BACK_HOME'), 'Template must include back-to-home label in standalone mode');

  for (const lang of ['fr', 'en', 'de', 'es', 'it', 'pt', 'nl']) {
    const localeContent = fs.readFileSync(path.join(frontendAppDir, `i18n/locales/${lang}.ts`), 'utf8');
    for (const key of ['LEGAL_BACK_HOME', 'LEGAL_PAGE_LANG_LABEL', 'LEGAL_DIRECT_LINK_LABEL']) {
      assert.ok(localeContent.includes(`'${key}'`), `Locale ${lang}.ts must define key ${key}`);
    }
  }
});

test('5. app.ts and app.html wire direct CGU routing and protect chosen language from profile overwrite', () => {
  const appTs = fs.readFileSync(path.join(frontendAppDir, 'app.ts'), 'utf8');
  const appHtml = fs.readFileSync(path.join(frontendAppDir, 'app.html'), 'utf8');

  assert.ok(appTs.includes('extractLegalRouteFromLocation'), 'app.ts must call extractLegalRouteFromLocation');
  assert.ok(appTs.includes('this.isLegalTermsPage = true'), 'app.ts must activate standalone CGU page state');
  assert.ok(appTs.includes('hasExplicitUrlLanguage'), 'app.ts must preserve explicit URL or CGU language');
  assert.ok(appTs.includes('buildLegalPageUrl'), 'app.ts must update URL when switching language on CGU page');

  assert.ok(appHtml.includes('[isLegalTermsPage]="isLegalTermsPage"'), 'app.html must bind isLegalTermsPage');
  assert.ok(appHtml.includes('(languageChange)="changeLanguage($event)"'), 'app.html must bind languageChange');
  assert.ok(appHtml.includes('(closeLegalTermsRequest)="closeLegalTerms()"'), 'app.html must bind closeLegalTerms()');
});

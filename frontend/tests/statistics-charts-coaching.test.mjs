import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import { fileURLToPath } from 'node:url';
import ts from 'typescript';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const rootDir = path.resolve(__dirname, '..');
const modalTsPath = path.join(rootDir, 'src/app/components/modals/statistics-modal/statistics-modal.component.ts');
const modalHtmlPath = path.join(rootDir, 'src/app/components/modals/statistics-modal/statistics-modal.component.html');
const i18nServicePath = path.join(rootDir, 'src/app/services/i18n.service.ts');
const localesDir = path.join(rootDir, 'src/app/i18n/locales');

function loadLocaleDict(lang) {
  const source = fs.readFileSync(path.join(localesDir, `${lang}.ts`), 'utf8');
  const transpiled = ts.transpileModule(source, {
    compilerOptions: {
      module: ts.ModuleKind.CommonJS,
      target: ts.ScriptTarget.ES2022,
      strict: false,
    },
  });
  const moduleObj = { exports: {} };
  const fn = new vm.Script(
    `(function(exports, module) { ${transpiled.outputText} })`,
    { filename: `${lang}.js` }
  ).runInThisContext();
  fn(moduleObj.exports, moduleObj);
  return moduleObj.exports[lang];
}

function loadI18nServiceInstance(lang, dict) {
  const source = fs.readFileSync(i18nServicePath, 'utf8');
  const transpiled = ts.transpileModule(source, {
    compilerOptions: {
      module: ts.ModuleKind.CommonJS,
      target: ts.ScriptTarget.ES2022,
      experimentalDecorators: true,
    },
  });
  const moduleObj = { exports: {} };
  const fakeRequire = (spec) => {
    if (spec === '@angular/core') {
      return {
        Injectable: () => (cls) => cls,
        signal: (initial) => {
          let value = initial;
          const s = () => value;
          s.set = (next) => {
            value = next;
          };
          return s;
        },
      };
    }
    if (spec === '../i18n/locales/fr') {
      return { fr: loadLocaleDict('fr') };
    }
    throw new Error(`Unexpected require: ${spec}`);
  };
  const fn = new vm.Script(
    `(function(exports, require, module) { ${transpiled.outputText} })`,
    { filename: 'i18n.service.js' }
  ).runInThisContext();
  fn(moduleObj.exports, fakeRequire, moduleObj);

  const svc = new moduleObj.exports.I18nService();
  svc.translations[lang] = dict;
  svc.currentLangSignal.set(lang);
  return svc;
}

test('StatisticsModalComponent wires Chart.js, tabs, category filter, and coaching UI', () => {
  const tsSrc = fs.readFileSync(modalTsPath, 'utf8');
  const html = fs.readFileSync(modalHtmlPath, 'utf8');

  assert.match(tsSrc, /from 'chart\.js'/);
  assert.match(tsSrc, /aggregatesCanvas/);
  assert.match(tsSrc, /lastRacePowerHrCanvas/);
  assert.match(tsSrc, /lastRaceSpeedPaceCanvas/);
  assert.match(tsSrc, /lastRaceEnergyWorkCanvas/);
  assert.match(tsSrc, /categoryCompareCanvas/);

  assert.match(html, /STATS_TAB_OVERVIEW/);
  assert.match(html, /STATS_TAB_LAST_RACE/);
  assert.match(html, /STATS_TAB_CATEGORY/);
  assert.match(html, /STATS_TAB_COACHING/);
  assert.match(html, /STATS_PERIOD_WEEKLY/);
  assert.match(html, /STATS_PERIOD_MONTHLY/);
  assert.match(html, /STATS_PERIOD_ANNUAL/);
  assert.match(html, /COACH_NEXT_SESSION_TITLE/);
  assert.match(html, /RACE_COL_POINTS/);
  assert.match(html, /getActivityPoints\(act\)/);
  assert.match(tsSrc, /getActivityPoints\(act: any\): number/);
});

test('I18nService.t interpolates all {param} and {{param}} placeholders across statistics & coaching keys in all 6 languages', () => {
  const sampleCalls = [
    ['STATS_LOCKED_COUNT', { count: 7 }],
    ['COACH_WEEKLY_RATIO', { ratio: 1.25 }],
    ['COACH_TREND_DELTA', { pct: '+3.4' }],
    ['COACH_INSIGHT_TREND_UP', { pct: 3.4 }],
    ['COACH_INSIGHT_TREND_DOWN', { pct: 2.8 }],
    ['COACH_INSIGHT_PACE_STEADY', { cv: 2.1 }],
    ['COACH_INSIGHT_PACE_IRREGULAR', { cv: 9.5 }],
    ['COACH_INSIGHT_PODIUM_STRONG', { pct: 67 }],
    ['COACH_INSIGHT_PODIUM_LOW', { pct: 10 }],
    ['COACH_INSIGHT_POWER_HIGH', { watts: 215 }],
    ['COACH_INSIGHT_POWER_BUILD', { watts: 118 }],
    ['COACH_INSIGHT_SPM_BALANCED', { spm: 26 }],
    ['COACH_INSIGHT_SPM_HIGH', { spm: 34 }],
    ['COACH_INSIGHT_SPM_LOW', { spm: 18 }],
    ['COACH_INSIGHT_FINISH_RATE', { dnf: 2, pct: 80 }],
    ['COACH_INSIGHT_RELIABLE', { count: 12 }],
    ['COACH_INSIGHT_VOLUME_SOLID', { km: 42.5 }],
    ['COACH_STRENGTH_PACING', { delta: 1.2 }],
    ['COACH_IMPROVE_POSITIVE_SPLIT', { delta: 3.6 }],
    ['COACH_STRENGTH_STABILITY', { pct: 91 }],
    ['COACH_IMPROVE_STABILITY', { pct: 74 }],
    ['COACH_IMPROVE_CARDIAC_DRIFT', { pct: 11.4 }],
    ['COACH_STRENGTH_POWER_CAT', { league: 'Or', watts: 215, catWatts: 188 }],
    ['COACH_IMPROVE_POWER_GAP', { gap: 19, league: 'Argent' }],
    ['COACH_STRENGTH_CONSISTENCY', { weeks: 4 }],
  ];

  for (const lang of ['fr', 'en', 'de', 'es', 'it', 'pt']) {
    const dict = loadLocaleDict(lang);
    const svc = loadI18nServiceInstance(lang, dict);

    for (const [key, params] of sampleCalls) {
      const rendered = svc.t(key, params);
      assert.notEqual(rendered, key, `[${lang}] ${key} must resolve to a translated string`);
      assert.doesNotMatch(
        rendered,
        /\{[^}]+\}/,
        `[${lang}] ${key} still contains an uninterpolated placeholder: "${rendered}"`
      );
      for (const val of Object.values(params)) {
        assert.ok(
          rendered.includes(String(val)),
          `[${lang}] ${key} must include interpolated value "${val}", got: "${rendered}"`
        );
      }
    }
  }
});

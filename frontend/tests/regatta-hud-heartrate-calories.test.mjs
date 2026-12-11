import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const rootDir = path.resolve(__dirname, '..');
const require = createRequire(import.meta.url);
const ts = require(path.resolve(rootDir, 'node_modules/typescript'));

function loadUserModelModule() {
  const filePath = path.join(rootDir, 'src/app/models/user.model.ts');
  const source = fs.readFileSync(filePath, 'utf-8');
  const transpiled = ts.transpileModule(source, {
    compilerOptions: {
      module: ts.ModuleKind.CommonJS,
      target: ts.ScriptTarget.ES2022,
    },
  }).outputText;

  const mod = { exports: {} };
  const fn = new vm.Script(
    `(function(exports, require, module) {\n${transpiled}\n})`,
    { filename: filePath }
  ).runInThisContext();
  fn(mod.exports, () => ({}), mod);
  return mod.exports;
}

test('Frontend user.model.ts exposes heartRate and calories in catalog and sanitizeRegattaPreferences', () => {
  const userModel = loadUserModelModule();
  const keys = userModel.REGATTA_METRICS_CATALOG.map((m) => m.key);

  assert.ok(keys.includes('heartRate'), 'REGATTA_METRICS_CATALOG must include heartRate');
  assert.ok(keys.includes('calories'), 'REGATTA_METRICS_CATALOG must include calories');
  assert.ok(userModel.VALID_REGATTA_METRIC_KEYS.includes('heartRate'));
  assert.ok(userModel.VALID_REGATTA_METRIC_KEYS.includes('calories'));

  const sanitized = userModel.sanitizeRegattaPreferences({
    zoomLevel: 2,
    selectedMetrics: ['position', 'heartRate', 'calories', 'power'],
    myLaneMetrics: ['heartRate', 'calories'],
    myHeaderMetric: 'heartRate',
    opponentLaneMetrics: ['calories', 'pace'],
    opponentHeaderMetric: 'calories',
    watermarkMetric: 'heartRate',
  });

  assert.deepEqual(sanitized.selectedMetrics, ['position', 'heartRate', 'calories', 'power']);
  assert.deepEqual(sanitized.myLaneMetrics, ['heartRate', 'calories']);
  assert.equal(sanitized.myHeaderMetric, 'heartRate');
  assert.deepEqual(sanitized.opponentLaneMetrics, ['calories', 'pace']);
  assert.equal(sanitized.opponentHeaderMetric, 'calories');
  assert.equal(sanitized.watermarkMetric, 'heartRate');
});

test('Backend model, controller, and race-manager support heartRate and calories metrics', () => {
  const backendModel = fs.readFileSync(path.join(rootDir, '../backend/src/models/user.model.ts'), 'utf-8');
  assert.match(backendModel, /'heartRate'/);
  assert.match(backendModel, /'calories'/);

  const backendController = fs.readFileSync(path.join(rootDir, '../backend/src/controllers/user.controller.ts'), 'utf-8');
  assert.match(backendController, /"heartRate"/);
  assert.match(backendController, /"calories"/);

  const raceManager = fs.readFileSync(path.join(rootDir, '../backend/src/services/race-manager.service.ts'), 'utf-8');
  assert.match(raceManager, /getVal\("totalEnergy"\)/);
  assert.match(raceManager, /heartRate,\s*\r?\n\s*calories,/);
});

test('RegattaViewComponent, RegattaCanvasComponent, SocketService, and App sync and format heartRate and calories', () => {
  const regattaViewTs = fs.readFileSync(path.join(rootDir, 'src/app/components/regatta-view/regatta-view.component.ts'), 'utf-8');
  assert.match(regattaViewTs, /heartRate:\s*'METRIC_SHORT_HEARTRATE'/);
  assert.match(regattaViewTs, /calories:\s*'METRIC_SHORT_CALORIES'/);
  assert.match(regattaViewTs, /case\s+'heartRate':/);
  assert.match(regattaViewTs, /case\s+'calories':/);

  const regattaViewHtml = fs.readFileSync(path.join(rootDir, 'src/app/components/regatta-view/regatta-view.component.html'), 'utf-8');
  assert.match(regattaViewHtml, /\[class\.hud-hr\]="metric\.key === 'heartRate'"/);
  assert.match(regattaViewHtml, /\[class\.hud-calories\]="metric\.key === 'calories'"/);

  const canvasTs = fs.readFileSync(path.join(rootDir, 'src/app/components/regatta-canvas/regatta-canvas.component.ts'), 'utf-8');
  assert.match(canvasTs, /heartRate\?:\s*number;/);
  assert.match(canvasTs, /calories\?:\s*number;/);
  assert.match(canvasTs, /case\s+'heartRate':/);
  assert.match(canvasTs, /case\s+'calories':/);

  const socketTs = fs.readFileSync(path.join(rootDir, 'src/app/services/socket.service.ts'), 'utf-8');
  assert.match(socketTs, /calories\?:\s*number;/);

  const appTs = fs.readFileSync(path.join(rootDir, 'src/app/app.ts'), 'utf-8');
  assert.match(appTs, /calories:\s*r\.totalEnergy/);
  assert.match(appTs, /r\.totalEnergy\s*=\s*m\.calories/);
  assert.match(appTs, /this\.myActivity\.totalEnergy\s*=\s*myMetric\.calories/);
});

test('All 6 i18n locales define cardio and calories regatta metric keys', () => {
  const locales = ['fr', 'en', 'de', 'es', 'it', 'pt'];
  const requiredKeys = [
    'METRIC_SHORT_HEARTRATE',
    'METRIC_SHORT_CALORIES',
    'REGATTA_METRIC_NAME_HEARTRATE',
    'REGATTA_METRIC_NAME_CALORIES',
  ];

  for (const locale of locales) {
    const content = fs.readFileSync(path.join(rootDir, `src/app/i18n/locales/${locale}.ts`), 'utf-8');
    for (const key of requiredKeys) {
      assert.match(content, new RegExp(`'${key}':\\s*'[^']+'`), `${locale}.ts must define ${key}`);
    }
  }
});

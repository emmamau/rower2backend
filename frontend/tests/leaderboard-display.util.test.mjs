import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import { fileURLToPath } from 'node:url';
import ts from 'typescript';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const utilTsPath = path.resolve(__dirname, '../src/app/utils/leaderboard-display.util.ts');
const regattaViewHtmlPath = path.resolve(__dirname, '../src/app/components/regatta-view/regatta-view.component.html');
const regattaViewTsPath = path.resolve(__dirname, '../src/app/components/regatta-view/regatta-view.component.ts');
const appTsPath = path.resolve(__dirname, '../src/app/app.ts');
const regattaCanvasTsPath = path.resolve(__dirname, '../src/app/components/regatta-canvas/regatta-canvas.component.ts');

function loadTranspiledUtil() {
  const source = fs.readFileSync(utilTsPath, 'utf8');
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
    { filename: 'leaderboard-display.util.js' }
  ).runInThisContext();
  fn(moduleObj.exports, moduleObj);
  return moduleObj.exports;
}

const {
  compareRacersForRanking,
  formatLeaderboardDuration,
  formatLeaderboardPrimaryValue,
  formatLeaderboardGapValue,
  isRacerFinished,
  isRacerAbandoned
} = loadTranspiledUtil();

test('formatLeaderboardDuration formats mm:ss, hh:mm:ss and falls back to --:--', () => {
  assert.equal(formatLeaderboardDuration(undefined), '--:--');
  assert.equal(formatLeaderboardDuration(null), '--:--');
  assert.equal(formatLeaderboardDuration(0), '--:--');
  assert.equal(formatLeaderboardDuration(-5), '--:--');
  assert.equal(formatLeaderboardDuration(65), '01:05');
  assert.equal(formatLeaderboardDuration(432), '07:12');
  assert.equal(formatLeaderboardDuration(3912), '1:05:12');
});

test('formatLeaderboardPrimaryValue switches from distance to final time when FINISHED and preserves DNF', () => {
  assert.equal(formatLeaderboardPrimaryValue({ dist: 1245, status: 'racing' }, 2000), '1245m');
  assert.equal(formatLeaderboardPrimaryValue({ dist: 2000, status: 'finished', elapsedTime: 402 }, 2000), '06:42');
  assert.equal(formatLeaderboardPrimaryValue({ dist: 2000, status: 'finished', elapsedTime: 3912 }, 2000), '1:05:12');
  assert.equal(formatLeaderboardPrimaryValue({ dist: 2000, status: 'finished', elapsedTime: 0 }, 2000), '--:--');
  assert.equal(formatLeaderboardPrimaryValue({ dist: 2000, status: 'finished' }, 2000), '--:--');
  assert.equal(formatLeaderboardPrimaryValue({ dist: 900, status: 'abandoned', elapsedTime: 210 }, 2000), 'DNF');
  assert.equal(isRacerFinished({ dist: 2000, status: 'finished' }, 2000), true);
  assert.equal(isRacerAbandoned({ dist: 900, status: 'abandoned' }), true);
});

test('formatLeaderboardGapValue formats leader, time gaps, distance gaps, and DNF', () => {
  const leader = { userId: 'u1', dist: 2000, status: 'finished', elapsedTime: 400 };
  const fin2 = { userId: 'u2', dist: 2000, status: 'finished', elapsedTime: 412 };
  const finLong = { userId: 'u3', dist: 2000, status: 'finished', elapsedTime: 475 };
  const finNoTime = { userId: 'u4', dist: 2000, status: 'finished' };
  const racing = { userId: 'u5', dist: 1500, split: 120, status: 'racing' };
  const dnf = { userId: 'u6', dist: 800, status: 'abandoned' };

  assert.equal(formatLeaderboardGapValue(leader, leader, 0, '1er', 2000), '1er');
  assert.equal(formatLeaderboardGapValue(fin2, leader, 1, '1er', 2000), '+12s');
  assert.equal(formatLeaderboardGapValue(finLong, leader, 2, '1er', 2000), '+1:15');
  assert.equal(formatLeaderboardGapValue(finNoTime, leader, 3, '1er', 2000), '--');
  assert.equal(formatLeaderboardGapValue(racing, leader, 4, '1er', 2000), '-500m (+120.0s)');
  assert.equal(formatLeaderboardGapValue(dnf, leader, 5, '1er', 2000), '');
});

test('compareRacersForRanking orders finished by ascending time, racing by descending dist, abandoned last', () => {
  const racers = [
    { userId: 'dnf', dist: 1950, status: 'abandoned', elapsedTime: 300 },
    { userId: 'race_slow', dist: 1100, status: 'racing' },
    { userId: 'fin_no_time', dist: 2000, status: 'finished' },
    { userId: 'fin_slow', dist: 2000, status: 'finished', elapsedTime: 420 },
    { userId: 'race_fast', dist: 1600, status: 'racing' },
    { userId: 'fin_fast', dist: 2000, status: 'finished', elapsedTime: 395 }
  ];

  const ordered = [...racers].sort((a, b) => compareRacersForRanking(a, b, 2000)).map((r) => r.userId);
  assert.deepEqual(ordered, ['fin_fast', 'fin_slow', 'fin_no_time', 'race_fast', 'race_slow', 'dnf']);
});

test('Web components wire the shared floating leaderboard helpers', () => {
  const html = fs.readFileSync(regattaViewHtmlPath, 'utf8');
  const viewTs = fs.readFileSync(regattaViewTsPath, 'utf8');
  const appTs = fs.readFileSync(appTsPath, 'utf8');
  const canvasTs = fs.readFileSync(regattaCanvasTsPath, 'utf8');

  assert.match(html, /formatRacerPrimaryValue\(racer\)/);
  assert.match(html, /formatRacerGap\(racer, sortedLiveMetrics\[0\], rank\)/);
  assert.match(viewTs, /leaderboard-display\.util/);
  assert.match(appTs, /compareRacersForRanking/);
  assert.match(canvasTs, /compareRacersForRanking/);
});

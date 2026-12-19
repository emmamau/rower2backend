import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import { fileURLToPath } from 'node:url';
import ts from 'typescript';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const utilTsPath = path.resolve(__dirname, '../src/app/utils/coaching-analytics.util.ts');

function loadCoachingUtil() {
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
    { filename: 'coaching-analytics.util.js' }
  ).runInThisContext();
  fn(moduleObj.exports, moduleObj);
  return moduleObj.exports;
}

const { computeCoachingInsights } = loadCoachingUtil();

test('handles 0 and 1 race safely without NaN', () => {
  const empty = computeCoachingInsights({}, []);
  assert.equal(empty.totalRacesCount, 0);
  assert.equal(empty.validRacesCount, 0);
  assert.equal(empty.hasEnoughDataForTrend, false);
  assert.equal(empty.trend, 'insufficient');
  assert.equal(empty.trendDeltaPct, null);
  assert.equal(empty.paceCvPct, null);
  assert.equal(empty.consistencyLevel, 'insufficient');
  assert.equal(empty.finishRatePct, null);
  assert.equal(empty.winRatePct, null);
  assert.equal(empty.podiumRatePct, null);
  assert.equal(empty.distanceRecords.length, 0);
  assert.equal(empty.fallbackSession, null);

  const single = computeCoachingInsights(
    { totalRaces: 1, totalWins: 1, podiums: 1, totalDistanceMeters: 2000 },
    [
      {
        createdAt: '2026-12-10T10:00:00.000Z',
        targetDistance: 2000,
        netDistance: 2000,
        elapsedTime: 500,
        avgPace: 125,
        avgPower: 185,
        avgStrokeRate: 26,
        finalRank: 1,
        status: 'finished'
      }
    ]
  );
  assert.equal(single.validRacesCount, 1);
  assert.equal(single.hasEnoughDataForTrend, false);
  assert.equal(single.trend, 'insufficient');
  assert.equal(single.winRatePct, 100);
  assert.equal(single.podiumRatePct, 100);
  assert.equal(single.finishRatePct, 100);
  assert.equal(single.distanceRecords.length, 1);
  assert.equal(single.distanceRecords[0].bestPaceSec, 125);
  assert.equal(single.distanceRecords[0].gapToBestSec, 0);
});

test('parity fixture: detects improving trend, high consistency, distance records, and insights', () => {
  const result = computeCoachingInsights(
    {
      totalRaces: 6,
      totalWins: 2,
      podiums: 4,
      totalDistanceMeters: 22000,
      avgPowerWatts: 190
    },
    [
      // Older slower races
      { createdAt: '2026-12-01T10:00:00.000Z', targetDistance: 2000, netDistance: 2000, elapsedTime: 540, avgPace: 135, avgPower: 170, avgStrokeRate: 25, finalRank: 5, status: 'finished' },
      { createdAt: '2026-12-02T10:00:00.000Z', targetDistance: 2000, netDistance: 2000, elapsedTime: 536, avgPace: 134, avgPower: 175, avgStrokeRate: 25, finalRank: 4, status: 'finished' },
      { createdAt: '2026-12-03T10:00:00.000Z', targetDistance: 1000, netDistance: 1000, elapsedTime: 266, avgPace: 133, avgPower: 180, avgStrokeRate: 26, finalRank: 3, status: 'finished' },
      // Recent faster races
      { createdAt: '2026-12-10T10:00:00.000Z', targetDistance: 2000, netDistance: 2000, elapsedTime: 512, avgPace: 128, avgPower: 200, avgStrokeRate: 26, finalRank: 2, status: 'finished' },
      { createdAt: '2026-12-11T10:00:00.000Z', targetDistance: 1000, netDistance: 1000, elapsedTime: 252, avgPace: 126, avgPower: 210, avgStrokeRate: 27, finalRank: 1, status: 'finished' },
      { createdAt: '2026-12-12T10:00:00.000Z', targetDistance: 2000, netDistance: 2000, elapsedTime: 500, avgPace: 125, avgPower: 205, avgStrokeRate: 27, finalRank: 1, status: 'finished' }
    ]
  );

  // overall avg = (135+134+133+128+126+125)/6 = 130.1667
  // recent 3 avg = (125+126+128)/3 = 126.3333
  // delta = ((130.1667 - 126.3333) / 130.1667)*100 = 2.9%
  assert.equal(result.hasEnoughDataForTrend, true);
  assert.equal(result.trend, 'improving');
  assert.equal(result.trendDeltaPct, 2.9);
  assert.equal(result.consistencyLevel, 'high');
  assert.equal(result.paceCvPct, 3.1);
  assert.equal(result.winRatePct, 33);
  assert.equal(result.podiumRatePct, 67);
  assert.equal(result.finishRatePct, 100);
  assert.equal(result.avgPowerWatts, 190);
  assert.equal(result.avgStrokeRate, 26);

  assert.equal(result.distanceRecords.length, 2);
  assert.equal(result.distanceRecords[0].distanceM, 1000);
  assert.equal(result.distanceRecords[0].bestPaceSec, 126);
  assert.equal(result.distanceRecords[1].distanceM, 2000);
  assert.equal(result.distanceRecords[1].bestPaceSec, 125);

  const strengthCodes = result.strengths.map((s) => s.code);
  assert.ok(strengthCodes.includes('COACH_INSIGHT_TREND_UP'));
  assert.ok(strengthCodes.includes('COACH_INSIGHT_PACE_STEADY'));
  assert.ok(strengthCodes.includes('COACH_INSIGHT_PODIUM_STRONG'));
  assert.ok(strengthCodes.includes('COACH_INSIGHT_RELIABLE'));
  assert.equal(result.fallbackSession?.focusCode, 'COACH_FOCUS_SPEED');
});

test('detects declining trend, low consistency, and DNF finish rate', () => {
  const result = computeCoachingInsights(
    { totalRaces: 6, totalWins: 0, podiums: 0 },
    [
      { createdAt: '2026-12-01T10:00:00.000Z', targetDistance: 2000, netDistance: 2000, elapsedTime: 440, avgPace: 110, avgPower: 115, avgStrokeRate: 34, status: 'finished' },
      { createdAt: '2026-12-02T10:00:00.000Z', targetDistance: 2000, netDistance: 2000, elapsedTime: 460, avgPace: 115, avgPower: 120, avgStrokeRate: 34, status: 'finished' },
      { createdAt: '2026-12-03T10:00:00.000Z', targetDistance: 2000, netDistance: 600, elapsedTime: 180, avgPace: 150, avgPower: 110, avgStrokeRate: 34, status: 'dnf' },
      { createdAt: '2026-12-10T10:00:00.000Z', targetDistance: 2000, netDistance: 2000, elapsedTime: 560, avgPace: 140, avgPower: 118, avgStrokeRate: 34, status: 'finished' },
      { createdAt: '2026-12-11T10:00:00.000Z', targetDistance: 2000, netDistance: 2000, elapsedTime: 580, avgPace: 145, avgPower: 116, avgStrokeRate: 34, status: 'finished' },
      { createdAt: '2026-12-12T10:00:00.000Z', targetDistance: 2000, netDistance: 2000, elapsedTime: 600, avgPace: 150, avgPower: 112, avgStrokeRate: 34, status: 'finished' }
    ]
  );

  assert.equal(result.dnfCount, 1);
  assert.equal(result.validRacesCount, 5);
  assert.equal(result.finishRatePct, 83);
  assert.equal(result.trend, 'declining');
  assert.equal(result.consistencyLevel, 'low');
  const impCodes = result.improvements.map((i) => i.code);
  assert.ok(impCodes.includes('COACH_INSIGHT_TREND_DOWN'));
  assert.ok(impCodes.includes('COACH_INSIGHT_PACE_IRREGULAR'));
  assert.ok(impCodes.includes('COACH_INSIGHT_FINISH_RATE'));
  assert.ok(impCodes.includes('COACH_INSIGHT_PODIUM_LOW'));
  assert.equal(result.fallbackSession?.focusCode, 'COACH_FOCUS_PACING');
});

import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';

const modalTsPath = path.resolve('src/app/components/modals/statistics-modal/statistics-modal.component.ts');
const modalHtmlPath = path.resolve('src/app/components/modals/statistics-modal/statistics-modal.component.html');

test('StatisticsModalComponent wires Chart.js, tabs, category filter, and coaching UI', () => {
  const ts = fs.readFileSync(modalTsPath, 'utf8');
  const html = fs.readFileSync(modalHtmlPath, 'utf8');

  assert.match(ts, /from 'chart\.js'/);
  assert.match(ts, /aggregatesCanvas/);
  assert.match(ts, /lastRacePowerHrCanvas/);
  assert.match(ts, /lastRaceSpeedPaceCanvas/);
  assert.match(ts, /lastRaceEnergyWorkCanvas/);
  assert.match(ts, /categoryCompareCanvas/);

  assert.match(html, /STATS_TAB_OVERVIEW/);
  assert.match(html, /STATS_TAB_LAST_RACE/);
  assert.match(html, /STATS_TAB_CATEGORY/);
  assert.match(html, /STATS_TAB_COACHING/);
  assert.match(html, /STATS_PERIOD_WEEKLY/);
  assert.match(html, /STATS_PERIOD_MONTHLY/);
  assert.match(html, /STATS_PERIOD_ANNUAL/);
  assert.match(html, /COACH_NEXT_SESSION_TITLE/);
});

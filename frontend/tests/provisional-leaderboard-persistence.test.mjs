import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const rootDir = path.resolve(__dirname, '..');
const appTs = fs.readFileSync(path.join(rootDir, 'src/app/app.ts'), 'utf8');
const appHtml = fs.readFileSync(path.join(rootDir, 'src/app/app.html'), 'utf8');

// 1. Persists & restores regatta floating provisional leaderboard state (both open and closed)
assert.match(
  appTs,
  /localStorage\.getItem\(['"]rower_regatta_lb_open['"]\)/,
  'app.ts must restore rower_regatta_lb_open from localStorage on init',
);
assert.match(
  appTs,
  /localStorage\.setItem\(['"]rower_regatta_lb_open['"],\s*open\s*\?\s*['"]true['"]\s*:\s*['"]false['"]\)/,
  'app.ts must persist both activation (true) and deactivation (false) of rower_regatta_lb_open',
);
assert.match(
  appTs,
  /toggleRegattaLeaderboard\(\):\s*void\s*\{[\s\S]*?this\.setRegattaLeaderboardOpen\(!this\.isRegattaLeaderboardOpen\)/,
  'toggleRegattaLeaderboard must route through setRegattaLeaderboardOpen',
);
assert.match(
  appTs,
  /closeRegattaLeaderboard\(\):\s*void\s*\{[\s\S]*?this\.setRegattaLeaderboardOpen\(false\)/,
  'closeRegattaLeaderboard must persist closed state via setRegattaLeaderboardOpen(false)',
);
assert.match(
  appHtml,
  /\(closeRegattaLeaderboardRequest\)="closeRegattaLeaderboard\(\)"/,
  'app.html close button must call closeRegattaLeaderboard() so deactivation is persisted',
);

// 2. Also persists cockpit floating leaderboard collapsed state and regatta floating position
assert.match(
  appTs,
  /localStorage\.setItem\(['"]rower_cockpit_lb_collapsed['"]/,
  'app.ts must persist cockpit floating leaderboard collapsed state',
);
assert.match(
  appTs,
  /localStorage\.setItem\(['"]rower_regatta_lb_pos_x['"]/,
  'app.ts must persist regatta floating leaderboard position',
);

console.log('OK: provisional leaderboard persistence verified for Angular web');

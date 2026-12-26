import { test } from 'node:test';
import assert from 'node:assert';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const rootDir = path.resolve(__dirname, '..');

test('Web Angular invariants: player kayak immediately visible at 0m on room entry across all modes', () => {
  const appTs = fs.readFileSync(path.join(rootDir, 'src/app/app.ts'), 'utf-8');
  assert.match(
    appTs,
    /if \(!p\.userId \|\| \(p as any\)\.hasLeft \|\| \(p as any\)\.status === 'abandoned'\) continue;/,
    'activatePrivateRoom must immediately render all non-abandoned participants at 0m without PENDING_PIN filtering'
  );
  assert.match(
    appTs,
    /!isPreview && !adminAsSpectator && this\.activeUserId && !this\.liveMetricsList\.some\(m => m\.userId === this\.activeUserId\)/,
    'activatePrivateRoom must guarantee immediate local player kayak presence at 0m on room entry'
  );
  assert.match(
    appTs,
    /if \(isSolo \|\| isBotDuel\) return false;/,
    'canShowPrivateStartButton / canStartRace must forbid manual countdown start on solo and duel_bot'
  );
  assert.match(
    appTs,
    /get canShowPrivateStartButton\(\): boolean/,
    'App must expose canShowPrivateStartButton so the organizer sees the start button (disabled at 1/2, active at 2/2) for human duels'
  );
});

test('Web Angular invariants: waiting banner timer hidden on solo/duel_bot and before 15s countdown', () => {
  const regattaTs = fs.readFileSync(
    path.join(rootDir, 'src/app/components/regatta-view/regatta-view.component.ts'),
    'utf-8'
  );
  const regattaHtml = fs.readFileSync(
    path.join(rootDir, 'src/app/components/regatta-view/regatta-view.component.html'),
    'utf-8'
  );

  assert.match(
    regattaTs,
    /get shouldShowPrivateBannerTimer\(\): boolean/,
    'RegattaViewComponent must guard waiting banner timer with shouldShowPrivateBannerTimer'
  );
  assert.match(
    regattaHtml,
    /class="rwb-timer-pill" \*ngIf="shouldShowPrivateBannerTimer"/,
    'Collapsed private banner timer pill must be guarded by shouldShowPrivateBannerTimer'
  );
  assert.match(
    regattaHtml,
    /class="rwb-countdown-badge" \*ngIf="shouldShowPrivateBannerTimer"/,
    'Expanded private banner countdown badge must be guarded by shouldShowPrivateBannerTimer'
  );
});

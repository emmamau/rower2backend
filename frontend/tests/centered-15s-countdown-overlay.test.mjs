import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import { fileURLToPath } from 'node:url';
import ts from 'typescript';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const rootDir = path.resolve(__dirname, '..');

function loadTranspiledUtil(relPath) {
  const fullPath = path.join(rootDir, relPath);
  const source = fs.readFileSync(fullPath, 'utf8');
  const transpiled = ts.transpileModule(source, {
    compilerOptions: {
      module: ts.ModuleKind.CommonJS,
      target: ts.ScriptTarget.ES2022,
      strict: true,
    },
  });
  const moduleObj = { exports: {} };
  const fn = new vm.Script(
    `(function(exports, module) { ${transpiled.outputText} })`,
    { filename: path.basename(relPath) }
  ).runInThisContext();
  fn(moduleObj.exports, moduleObj);
  return moduleObj.exports;
}

const {
  isFirstStrokePrivateRoom,
  shouldShowCenteredPreStartCountdown,
} = loadTranspiledUtil('src/app/utils/countdown-overlay.util.ts');

test('Centered 15s->4s countdown activates for duel 1v1, multiplayer, public race, and permanent admin room', () => {
  const scenarios = [
    {
      name: 'duel_1v1 (duel contre un autre joueur)',
      activePrivateRoom: { gameMode: 'duel_1v1', isDuel1v1: true, race: { status: 'COUNTDOWN' } },
    },
    {
      name: 'multiplayer (salon privé multijoueur)',
      activePrivateRoom: { gameMode: 'multi', race: { status: 'COUNTDOWN' } },
    },
    {
      name: 'permanent admin room (salon permanent administrateur)',
      activePrivateRoom: { gameMode: 'multi', isPermanent: true, pinCode: '9999', race: { status: 'COUNTDOWN', isPermanent: true } },
    },
    {
      name: 'public race (course publique programmée ou déclenchée)',
      activePrivateRoom: null,
    },
  ];

  for (const scenario of scenarios) {
    for (const view of ['regatta', 'cockpit']) {
      // Hidden above 15s (e.g. 16s, 120s)
      assert.equal(
        shouldShowCenteredPreStartCountdown({
          isAnyModalOpen: false,
          is3sCountdown: false,
          isPreStartCountdown: true,
          countdownSeconds: 16,
          siteView: view,
          activePrivateRoom: scenario.activePrivateRoom,
        }),
        false,
        `${scenario.name} (${view}): must stay hidden at 16s`
      );

      // Visible second by second from 15 down to 4
      for (let sec = 15; sec >= 4; sec--) {
        assert.equal(
          shouldShowCenteredPreStartCountdown({
            isAnyModalOpen: false,
            is3sCountdown: false,
            isPreStartCountdown: true,
            countdownSeconds: sec,
            siteView: view,
            activePrivateRoom: scenario.activePrivateRoom,
          }),
          true,
          `${scenario.name} (${view}): must be visible at ${sec}s`
        );
      }

      // Hands off cleanly to Phase 2 (3, 2, 1, GO!) at <= 3s
      for (let sec = 3; sec >= 0; sec--) {
        assert.equal(
          shouldShowCenteredPreStartCountdown({
            isAnyModalOpen: false,
            is3sCountdown: false,
            isPreStartCountdown: true,
            countdownSeconds: sec,
            siteView: view,
            activePrivateRoom: scenario.activePrivateRoom,
          }),
          false,
          `${scenario.name} (${view}): must hand off to 3-2-1-GO! at ${sec}s`
        );
      }
    }

    // Hidden on home dashboard and when a modal is open or 3s overlay is active
    assert.equal(
      shouldShowCenteredPreStartCountdown({
        isAnyModalOpen: false,
        is3sCountdown: false,
        isPreStartCountdown: true,
        countdownSeconds: 10,
        siteView: 'home',
        activePrivateRoom: scenario.activePrivateRoom,
      }),
      false,
      `${scenario.name}: must not cover home dashboard`
    );
    assert.equal(
      shouldShowCenteredPreStartCountdown({
        isAnyModalOpen: true,
        is3sCountdown: false,
        isPreStartCountdown: true,
        countdownSeconds: 10,
        siteView: 'regatta',
        activePrivateRoom: scenario.activePrivateRoom,
      }),
      false,
      `${scenario.name}: must stay hidden while a modal is open`
    );
    assert.equal(
      shouldShowCenteredPreStartCountdown({
        isAnyModalOpen: false,
        is3sCountdown: true,
        isPreStartCountdown: true,
        countdownSeconds: 4,
        siteView: 'regatta',
        activePrivateRoom: scenario.activePrivateRoom,
      }),
      false,
      `${scenario.name}: must never overlap 3-2-1-GO! overlay`
    );
  }
});

test('Solo and bot duel (first-stroke) NEVER show the centered 15s->4s countdown', () => {
  const firstStrokeRooms = [
    { gameMode: 'solo', isSolo: true, botStartMode: 'first_stroke' },
    { gameMode: 'bot_duel', isBotDuel: true, botStartMode: 'first_stroke' },
    { race: { gameMode: 'duel_bot', botStartMode: 'first_stroke' } },
    { race: { isSolo: true } },
    { race: { isBotDuel: true } },
  ];

  for (const room of firstStrokeRooms) {
    assert.equal(isFirstStrokePrivateRoom(room), true);
    for (let sec = 15; sec >= 1; sec--) {
      assert.equal(
        shouldShowCenteredPreStartCountdown({
          isAnyModalOpen: false,
          is3sCountdown: false,
          isPreStartCountdown: true,
          countdownSeconds: sec,
          siteView: 'regatta',
          activePrivateRoom: room,
        }),
        false,
        `First-stroke room must never show centered countdown at ${sec}s`
      );
    }
  }
});

test('Angular template, bindings, and CSS wire centered non-blocking 15s->4s overlay alongside preserved 3-2-1-GO!', () => {
  const appHtml = fs.readFileSync(path.join(rootDir, 'src/app/app.html'), 'utf8');
  const overlaysHtml = fs.readFileSync(
    path.join(rootDir, 'src/app/components/race-overlays/race-overlays.component.html'),
    'utf8'
  );
  const overlaysTs = fs.readFileSync(
    path.join(rootDir, 'src/app/components/race-overlays/race-overlays.component.ts'),
    'utf8'
  );
  const appCss = fs.readFileSync(path.join(rootDir, 'src/app/app.css'), 'utf8');

  // 1. app.html binds numeric countdownSeconds to <app-race-overlays>
  assert.match(appHtml, /\[countdownSeconds\]="countdownSeconds"/);

  // 2. RaceOverlaysComponent exposes @Input() countdownSeconds and showCenteredPreStartCountdown
  assert.match(overlaysTs, /@Input\(\)\s+countdownSeconds\s*=\s*0;/);
  assert.match(overlaysTs, /get\s+showCenteredPreStartCountdown\(\)\s*:\s*boolean/);

  // 3. Existing 3-2-1-GO! overlay is strictly preserved
  assert.match(overlaysHtml, /<div class="three-sec-overlay" \*ngIf="is3sCountdown && !isAnyModalOpen">/);
  assert.match(overlaysHtml, /class="three-sec-number" \[class\.is-go\]="threeSecondsCount <= 0"/);

  // 4. Phase 1 centered overlay uses showCenteredPreStartCountdown and renders integer seconds
  assert.match(
    overlaysHtml,
    /<div[\s\S]*?class="prestart-countdown-overlay"[\s\S]*?\*ngIf="showCenteredPreStartCountdown"[\s\S]*?@for \(sec of \[countdownSeconds\]; track sec\)/
  );

  // 5. CSS centers overlay non-blockingly, adapts to portrait/landscape, respects reduced-motion,
  // and does NOT hide .prestart-countdown-overlay on mobile regatta view
  assert.match(
    appCss,
    /\.prestart-countdown-overlay\s*\{[\s\S]*?pointer-events:\s*none;[\s\S]*?justify-content:\s*center;[\s\S]*?align-items:\s*center;/
  );
  assert.match(appCss, /font-variant-numeric:\s*tabular-nums;/);
  assert.match(appCss, /@media\s*\(prefers-reduced-motion:\s*no-preference\)\s*\{[\s\S]*?\.prestart-countdown-number/);
  assert.match(appCss, /@media\s*\(max-height:\s*460px\)\s*and\s*\(orientation:\s*landscape\)\s*\{[\s\S]*?\.prestart-countdown-number/);
  assert.doesNotMatch(
    appCss,
    /\.game-container:has\(app-regatta-view\)\s*\.prestart-countdown-overlay\s*,?[\s\S]*?display:\s*none/
  );
});

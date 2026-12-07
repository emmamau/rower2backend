import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const frontendAppDir = path.resolve(__dirname, '../src/app');

test('1. account-modal.component.html hides login and register tabs when a user is already authenticated', () => {
  const html = fs.readFileSync(
    path.join(frontendAppDir, 'components/modals/account-modal/account-modal.component.html'),
    'utf8'
  );
  const tabsBar = html.slice(html.indexOf('modal-tabs-bar'), html.indexOf('<!-- Feedback banners -->'));

  assert.match(
    tabsBar,
    /@if\s*\(!isSubscriber\s*&&\s*!isUserAdmin\s*&&\s*!isRegisteredUser\s*&&\s*!isIdentified\)\s*\{\s*<button[\s\S]*?accountModalTab === 'login'[\s\S]*?accountModalTab === 'register'/,
    'Les onglets Connexion et Inscription doivent être masqués tant qu’un compte est connecté'
  );
});

test('2. submitAccountLogin isolates guest migration and resets stale Garmin pairing / active room from previous account', () => {
  const appTs = fs.readFileSync(path.join(frontendAppDir, 'app.ts'), 'utf8');
  const startIdx = appTs.indexOf('submitAccountLogin(): void');
  const endIdx = appTs.indexOf('submitAccountRegister(): void', startIdx);
  const block = appTs.slice(startIdx, endIdx);

  assert.ok(
    block.includes('wasGuestSession') && block.includes('!this.isIdentified && !this.isRegisteredUser'),
    'submitAccountLogin ne doit transmettre guestUserId/deviceToken que si la session précédente était une vraie session invité'
  );

  assert.ok(
    block.includes("localStorage.removeItem('rower_device_token')") &&
      block.includes("localStorage.removeItem('rower_is_paired')") &&
      block.includes('this.deviceToken = \'\''),
    'submitAccountLogin doit purger rower_device_token et isPaired si le compte connecté n’a pas de montre appairée'
  );
});

test('3. autoResolveMyPublicKayak never overwrites activeUserId when a registered account is connected', () => {
  const appTs = fs.readFileSync(path.join(frontendAppDir, 'app.ts'), 'utf8');
  const startIdx = appTs.indexOf('private autoResolveMyPublicKayak(): void');
  const endIdx = appTs.indexOf('get topThreeLiveRacers()', startIdx);
  const block = appTs.slice(startIdx, endIdx);

  assert.ok(
    block.includes('!isConnectedToAccount && !matched && isSoloOrBotRoom'),
    'Le fallback kayaks[0] en salon solo/bot ne doit jamais s’appliquer pour écraser un compte connecté par un autre joueur'
  );
  assert.ok(
    block.includes('if (!isConnectedToAccount && this.activeUserId !== matched.userId)'),
    'autoResolveMyPublicKayak ne doit jamais réécrire activeUserId ni rower_user_id lorsqu’un compte enregistré est connecté'
  );
});

test('4. loadUserProfile rejects foreign deviceToken pairing belonging to another account', () => {
  const appTs = fs.readFileSync(path.join(frontendAppDir, 'app.ts'), 'utf8');
  const startIdx = appTs.indexOf('loadUserProfile(): void');
  const endIdx = appTs.indexOf('loadLeagueStandings(', startIdx);
  const block = appTs.slice(startIdx, endIdx);

  assert.ok(
    block.includes('isForeignAccountPairing'),
    'loadUserProfile doit détecter et purger tout deviceToken local rattaché à un autre compte que celui connecté'
  );
});

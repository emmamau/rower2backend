import { inject } from '@angular/core';
import { CanActivateFn, Router } from '@angular/router';

/**
 * Redirige proprement les URLs Android App Links (/app/...) vers leurs routes web équivalentes
 * sur rowerrace.com lorsque le lien est ouvert depuis un navigateur (PC ou téléphone sans l'app),
 * tout en préservant l'ensemble des paramètres de requête (email, token, duelInviteToken, etc.).
 */
export const appDeepLinkRedirectGuard: CanActivateFn = (route) => {
  const router = inject(Router);
  const segments = route.url.map((s) => s.path);
  const queryParams = { ...route.queryParams };

  // /app/r/:code -> /r/:code
  if (segments[0] === 'r' && segments[1]) {
    delete queryParams['pin'];
    return router.createUrlTree(['/r', segments[1]], { queryParams });
  }

  // /app/duels/:challengeId -> /r/:code?duelChallenge=:challengeId (si code présent) ou /
  if (segments[0] === 'duels' && segments[1]) {
    const code = typeof queryParams['code'] === 'string' ? queryParams['code'].trim() : '';
    const challengeId = segments[1];
    delete queryParams['code'];
    delete queryParams['pin'];
    if (code) {
      return router.createUrlTree(['/r', code], {
        queryParams: { ...queryParams, duelChallenge: challengeId },
      });
    }
    return router.createUrlTree(['/'], {
      queryParams: { ...queryParams, duelChallenge: challengeId },
    });
  }

  // /app/reset-password?token=... -> /reset-password?token=...
  if (segments[0] === 'reset-password') {
    return router.createUrlTree(['/reset-password'], { queryParams });
  }

  // /app/home, /app/duels, /app/account, /app/subscription, /app/leaderboard, /app/** -> /
  delete queryParams['pin'];
  return router.createUrlTree(['/'], { queryParams });
};

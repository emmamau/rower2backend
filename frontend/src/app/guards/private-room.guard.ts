import { inject } from '@angular/core';
import { CanActivateFn, RedirectCommand, Router } from '@angular/router';
import { catchError, map, of } from 'rxjs';
import { RowerService } from '../services/rower.service';
import {
  isRoomClosedOrInvalid,
  isRoomCompleted,
  purgeActiveRoomStorage,
} from '../utils/room-validation.util';

/**
 * Valide auprès du backend qu'un salon (/r/:code ou /salon/:code) existe et n'est pas fermé/annulé
 * avant d'afficher la vue.
 * - Salon fermé, annulé, abandonné ou introuvable (404) : purge le stockage local et redirige vers '/' (replaceUrl: true).
 * - Salon terminé (COMPLETED/FINISHED) : purge les clés d'auto-restauration mais autorise '/r/:code' pour afficher le classement final.
 * - Lien d'invitation duel (?duelInviteToken=... ou ?duelChallenge=...) : laisse AppComponent gérer le flux d'invitation.
 */
export const privateRoomGuard: CanActivateFn = (route) => {
  if (typeof window === 'undefined') {
    return true;
  }

  const queryParams = route.queryParams || {};
  if (queryParams['duelInviteToken'] || queryParams['inviteToken'] || queryParams['duelChallenge']) {
    return true;
  }

  const code = String(route.paramMap.get('code') ?? '').trim();
  const router = inject(Router);
  if (!code) {
    purgeActiveRoomStorage();
    return new RedirectCommand(router.createUrlTree(['/']), { replaceUrl: true });
  }

  const rowerService = inject(RowerService);
  return rowerService.getPrivateRace(code).pipe(
    map((room) => {
      if (isRoomClosedOrInvalid(room)) {
        purgeActiveRoomStorage();
        return new RedirectCommand(router.createUrlTree(['/']), { replaceUrl: true });
      }
      if (isRoomCompleted(room)) {
        purgeActiveRoomStorage();
      }
      return true;
    }),
    catchError(() => {
      purgeActiveRoomStorage();
      return of(new RedirectCommand(router.createUrlTree(['/']), { replaceUrl: true }));
    })
  );
};

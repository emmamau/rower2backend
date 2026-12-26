export type LeaveModalMode =
  | 'abandoned_dnf'
  | 'private_waiting'
  | 'private_started'
  | 'public_started';

export interface LeaveModalStateInput {
  isPrivateRoom: boolean;
  isAbandoned: boolean;
  isRaceStartedOrCountdown: boolean;
}

/**
 * Résout l'état de la modale « Quitter le salon / la course ? ».
 * Le bouton « Sortir temporairement » n'est autorisé QUE dans le mode `private_waiting`
 * (salon privé en attente de départ, avant le décompte 15s et hors DNF).
 */
export function resolveLeaveModalMode(input: LeaveModalStateInput): LeaveModalMode {
  if (input.isAbandoned) {
    return 'abandoned_dnf';
  }
  if (input.isPrivateRoom) {
    return input.isRaceStartedOrCountdown ? 'private_started' : 'private_waiting';
  }
  return 'public_started';
}

export function canShowTemporaryExitOption(input: LeaveModalStateInput): boolean {
  return resolveLeaveModalMode(input) === 'private_waiting';
}

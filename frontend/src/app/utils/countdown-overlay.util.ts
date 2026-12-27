export interface CenteredPreStartCountdownParams {
  isAnyModalOpen: boolean;
  is3sCountdown: boolean;
  isPreStartCountdown: boolean;
  countdownSeconds: number;
  siteView: 'home' | 'regatta' | 'cockpit';
  activePrivateRoom?: any;
}

/**
 * Retourne true si le salon privé actif est un mode "départ au premier coup de rame"
 * (solo ou duel contre bot), qui ne doit JAMAIS afficher de décompte pré-départ 15s..4s.
 */
export function isFirstStrokePrivateRoom(room: any): boolean {
  if (!room) return false;
  const race = room.race || room;
  const mode = String(race?.gameMode || room?.gameMode || '').trim().toLowerCase();
  const isSolo = Boolean(race?.isSolo || room?.isSolo || mode === 'solo');
  const isBotDuel = Boolean(
    race?.isBotDuel ||
    room?.isBotDuel ||
    mode === 'bot_duel' ||
    mode === 'duel_bot'
  );
  const startMode = String(race?.botStartMode || room?.botStartMode || '').trim().toLowerCase();
  return isSolo || isBotDuel || startMode === 'first_stroke';
}

/**
 * Détermine si le décompte centré discret Phase 1 (15s -> 4s) doit être affiché.
 *
 * - S'applique à tous les salons / courses à décompte (duel 1v1, multijoueur, course publique,
 *   salon permanent administrateur) lorsqu'on est sur la vue régate ou cockpit.
 * - Strictement limité à la fenêtre 15..4 secondes : à partir de 3s, la Phase 2 (3, 2, 1, GO!)
 *   prend le relais sans chevauchement.
 * - Jamais affiché pour les modes solo et duel contre bot (départ au 1er coup de rame).
 */
export function shouldShowCenteredPreStartCountdown(params: CenteredPreStartCountdownParams): boolean {
  if (params.isAnyModalOpen) return false;
  if (params.is3sCountdown) return false;
  if (!params.isPreStartCountdown) return false;
  if (params.siteView === 'home') return false;
  if (isFirstStrokePrivateRoom(params.activePrivateRoom)) return false;

  const sec = Math.trunc(Number(params.countdownSeconds));
  return Number.isFinite(sec) && sec >= 4 && sec <= 15;
}

export interface LeaderboardRacerLike {
  userId?: string;
  dist?: number;
  exactDist?: number;
  split?: number;
  status?: string;
  elapsedTime?: number;
  finishedAtMs?: number;
}

export function isRacerAbandoned(racer?: LeaderboardRacerLike | null): boolean {
  return racer?.status === 'abandoned';
}

export function isRacerFinished(
  racer?: LeaderboardRacerLike | null,
  targetDistance = 0
): boolean {
  if (!racer || isRacerAbandoned(racer)) return false;
  if (racer.status === 'finished' || racer.status === 'completed') return true;
  const dist = Number(racer.exactDist ?? racer.dist ?? 0);
  return targetDistance > 0 && Number.isFinite(dist) && dist >= targetDistance;
}

/**
 * Comparateur canonique de classement instantané :
 * 1. Non-abandonnés avant abandonnés (DNF)
 * 2. Arrivés (FINISHED) avant en course
 * 3. Parmi les arrivés : temps final croissant (`elapsedTime` puis `finishedAtMs`)
 * 4. Sinon : distance décroissante
 */
export function compareRacersForRanking(
  a: LeaderboardRacerLike,
  b: LeaderboardRacerLike,
  targetDistance = 0
): number {
  const abA = isRacerAbandoned(a);
  const abB = isRacerAbandoned(b);
  if (abA !== abB) return abA ? 1 : -1;

  const finA = isRacerFinished(a, targetDistance);
  const finB = isRacerFinished(b, targetDistance);
  if (finA !== finB) return finA ? -1 : 1;

  if (finA && finB) {
    const ta = typeof a.elapsedTime === 'number' && Number.isFinite(a.elapsedTime) && a.elapsedTime > 0 ? a.elapsedTime : 0;
    const tb = typeof b.elapsedTime === 'number' && Number.isFinite(b.elapsedTime) && b.elapsedTime > 0 ? b.elapsedTime : 0;
    const fa = typeof a.finishedAtMs === 'number' && Number.isFinite(a.finishedAtMs) && a.finishedAtMs > 0 ? a.finishedAtMs : 0;
    const fb = typeof b.finishedAtMs === 'number' && Number.isFinite(b.finishedAtMs) && b.finishedAtMs > 0 ? b.finishedAtMs : 0;

    if (ta > 0 && tb > 0 && ta !== tb) return ta - tb;
    if (fa > 0 && fb > 0 && fa !== fb) return fa - fb;
    if ((ta > 0) !== (tb > 0)) return ta > 0 ? -1 : 1;
    if ((fa > 0) !== (fb > 0)) return fa > 0 ? -1 : 1;
  }

  const distA = Number(a.exactDist ?? a.dist ?? 0);
  const distB = Number(b.exactDist ?? b.dist ?? 0);
  return (Number.isFinite(distB) ? distB : 0) - (Number.isFinite(distA) ? distA : 0);
}

/**
 * Formate une durée en secondes au format `mm:ss` (ou `hh:mm:ss` si >= 1 h).
 * Retourne `--:--` si absente, nulle ou invalide.
 */
export function formatLeaderboardDuration(seconds?: number | null): string {
  const sec = typeof seconds === 'number' && Number.isFinite(seconds) ? Math.floor(seconds) : 0;
  if (sec <= 0) return '--:--';
  const h = Math.floor(sec / 3600);
  const m = Math.floor((sec % 3600) / 60);
  const s = sec % 60;
  const sStr = s < 10 ? `0${s}` : String(s);
  if (h > 0) {
    const mStr = m < 10 ? `0${m}` : String(m);
    return `${h}:${mStr}:${sStr}`;
  }
  const mStr = m < 10 ? `0${m}` : String(m);
  return `${mStr}:${sStr}`;
}

/**
 * Formate un écart de temps en `+Xs` (ou `+m:ss` si >= 60 s).
 */
export function formatLeaderboardTimeGap(diffSeconds: number): string {
  const safe = Number.isFinite(diffSeconds) && diffSeconds > 0 ? Math.floor(diffSeconds) : 0;
  if (safe < 60) return `+${safe}s`;
  const m = Math.floor(safe / 60);
  const s = safe % 60;
  return `+${m}:${s < 10 ? '0' : ''}${s}`;
}

/**
 * Valeur principale du classement instantané intégré dans la ligne d'eau :
 * - `DNF` si abandonné
 * - temps final (`mm:ss` / `hh:mm:ss`, sinon `--:--`) si arrivé
 * - distance parcourue (`1245m`) si encore en course
 */
export function formatLeaderboardPrimaryValue(
  racer: LeaderboardRacerLike,
  targetDistance = 0
): string {
  if (isRacerAbandoned(racer)) return 'DNF';
  if (isRacerFinished(racer, targetDistance)) {
    return formatLeaderboardDuration(racer.elapsedTime);
  }
  const dist = Number(racer.dist ?? 0);
  return `${Number.isFinite(dist) ? Math.round(dist) : 0}m`;
}

/**
 * Écart affiché dans la colonne de droite du classement instantané.
 */
export function formatLeaderboardGapValue(
  racer: LeaderboardRacerLike,
  leader: LeaderboardRacerLike | undefined,
  rankIndex: number,
  leaderLabel: string,
  targetDistance = 0
): string {
  if (isRacerAbandoned(racer)) return '';
  if (!leader || rankIndex === 0 || (racer.userId && racer.userId === leader.userId)) {
    return leaderLabel;
  }
  if (isRacerFinished(racer, targetDistance)) {
    const leaderTime = typeof leader.elapsedTime === 'number' && Number.isFinite(leader.elapsedTime) ? leader.elapsedTime : 0;
    const racerTime = typeof racer.elapsedTime === 'number' && Number.isFinite(racer.elapsedTime) ? racer.elapsedTime : 0;
    if (isRacerFinished(leader, targetDistance) && leaderTime > 0 && racerTime > 0) {
      return formatLeaderboardTimeGap(racerTime - leaderTime);
    }
    return '--';
  }
  const distDiff = Math.round((leader.dist || 0) - (racer.dist || 0));
  if (distDiff <= 0) return leaderLabel;
  let label = `-${distDiff}m`;
  if (racer.split && racer.split > 0 && racer.split < 600) {
    const secDiff = ((distDiff * racer.split) / 500).toFixed(1);
    label += ` (+${secDiff}s)`;
  }
  return label;
}

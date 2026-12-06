/**
 * Utilitaires de synchronisation d'horloge (Clock Sync) et de calcul déterministe
 * du compte à rebours et du chrono de course basés sur un timestamp serveur absolu.
 */

export interface ClockSyncSample {
  rttMs: number;
  offsetMs: number;
}

/**
 * Calcule le RTT et le décalage d'horloge à partir d'un aller-retour clock:ping / clock:pong :
 * - rtt = clientReceivedAt - clientSentAt
 * - estimatedServerNow = serverTimeMs + (rtt / 2)
 * - clockOffsetMs = estimatedServerNow - clientReceivedAt
 */
export function computeClockOffsetSample(
  clientSentAt: number,
  serverTimeMs: number,
  clientReceivedAt: number
): ClockSyncSample {
  const rttMs = Math.max(0, clientReceivedAt - clientSentAt);
  const estimatedServerNow = serverTimeMs + rttMs / 2;
  const offsetMs = estimatedServerNow - clientReceivedAt;
  return { rttMs, offsetMs };
}

/**
 * Retourne la médiane des décalages d'horloge mesurés (résistant aux pics de latence réseau).
 */
export function computeMedianClockOffsetMs(samples: number[]): number {
  if (!samples || samples.length === 0) return 0;
  const sorted = [...samples].sort((a, b) => a - b);
  const mid = Math.floor(sorted.length / 2);
  if (sorted.length % 2 === 1) {
    return Math.round(sorted[mid]);
  }
  return Math.round((sorted[mid - 1] + sorted[mid]) / 2);
}

/**
 * Retourne l'instant serveur synchronisé courant (ms) : Date.now() + clockOffsetMs.
 */
export function getSyncedServerNowMs(clockOffsetMs: number, localNowMs: number = Date.now()): number {
  return localNowMs + (Number.isFinite(clockOffsetMs) ? clockOffsetMs : 0);
}

/**
 * Calcule le temps restant (ms) et le chiffre de compte à rebours affiché (5, 4, 3, 2, 1, 0).
 */
export function computeDeterministicCountdown(
  startAtServerMs: number,
  syncedServerNowMs: number
): { remainingMs: number; countdownSeconds: number; isStarted: boolean } {
  const remainingMs = startAtServerMs - syncedServerNowMs;
  if (remainingMs <= 0) {
    return { remainingMs: 0, countdownSeconds: 0, isStarted: true };
  }
  return {
    remainingMs,
    countdownSeconds: Math.ceil(remainingMs / 1000),
    isStarted: false,
  };
}

/**
 * Calcule le temps écoulé depuis le départ autoritaire (ms et secondes entières), sans dérive.
 */
export function computeDeterministicElapsed(
  startAtServerMs: number,
  syncedServerNowMs: number
): { elapsedMs: number; elapsedSeconds: number } {
  const elapsedMs = Math.max(0, syncedServerNowMs - startAtServerMs);
  return {
    elapsedMs,
    elapsedSeconds: Math.floor(elapsedMs / 1000),
  };
}

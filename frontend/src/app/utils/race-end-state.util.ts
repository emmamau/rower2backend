export interface RaceEndStorageLike {
  getItem(key: string): string | null;
  setItem(key: string, value: string): void;
  removeItem?(key: string): void;
}

const CELEBRATED_KEY_PREFIX = 'rower_celebrated_races_v1';
const DISMISSED_LB_KEY_PREFIX = 'rower_dismissed_leaderboards_v1';
const RETENTION_MS = 7 * 24 * 60 * 60 * 1000; // 7 days
const MAX_ENTRIES = 100;

function getDefaultStorage(): RaceEndStorageLike | null {
  try {
    if (typeof localStorage !== 'undefined') {
      return localStorage;
    }
  } catch {
    // Ignore storage access errors (SSR / restricted WebView)
  }
  return null;
}

function normalizeScopeSuffix(userId?: string | null): string {
  const clean = String(userId ?? '').trim();
  if (!clean || clean.toLowerCase() === 'guest') {
    return 'global';
  }
  return `u_${clean}`;
}

function buildStorageKey(prefix: string, userId?: string | null): string {
  return `${prefix}:${normalizeScopeSuffix(userId)}`;
}

function pruneMap(
  raw: Record<string, unknown>,
  nowMs: number
): Record<string, number> {
  const cutoff = nowMs - RETENTION_MS;
  const entries: Array<[string, number]> = [];
  for (const [k, v] of Object.entries(raw)) {
    if (!k) continue;
    const ts = typeof v === 'number' && Number.isFinite(v) ? v : 0;
    if (ts >= cutoff && ts <= nowMs + 60_000) {
      entries.push([k, ts]);
    }
  }
  entries.sort((a, b) => b[1] - a[1]);
  const limited = entries.slice(0, MAX_ENTRIES);
  const out: Record<string, number> = {};
  for (const [k, ts] of limited) {
    out[k] = ts;
  }
  return out;
}

function readPrunedMap(
  key: string,
  storage: RaceEndStorageLike | null,
  nowMs: number
): Record<string, number> {
  if (!storage) return {};
  try {
    const rawText = storage.getItem(key);
    if (!rawText) return {};
    const parsed = JSON.parse(rawText);
    if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) {
      return {};
    }
    return pruneMap(parsed as Record<string, unknown>, nowMs);
  } catch {
    return {};
  }
}

function writeMapEntry(
  key: string,
  raceId: string,
  storage: RaceEndStorageLike | null,
  nowMs: number
): void {
  if (!storage || !raceId) return;
  try {
    const map = readPrunedMap(key, storage, nowMs);
    map[raceId] = nowMs;
    const pruned = pruneMap(map, nowMs);
    storage.setItem(key, JSON.stringify(pruned));
  } catch {
    // Ignore quota / privacy mode errors
  }
}

function hasMapEntry(
  key: string,
  raceId: string,
  storage: RaceEndStorageLike | null,
  nowMs: number
): boolean {
  if (!storage || !raceId) return false;
  const map = readPrunedMap(key, storage, nowMs);
  return Object.prototype.hasOwnProperty.call(map, raceId);
}

export function hasRaceCelebrated(
  raceId?: string | null,
  userId?: string | null,
  storage: RaceEndStorageLike | null = getDefaultStorage(),
  nowMs: number = Date.now()
): boolean {
  const cleanId = String(raceId ?? '').trim();
  if (!cleanId) return false;
  return hasMapEntry(buildStorageKey(CELEBRATED_KEY_PREFIX, userId), cleanId, storage, nowMs);
}

export function markRaceCelebrated(
  raceId?: string | null,
  userId?: string | null,
  storage: RaceEndStorageLike | null = getDefaultStorage(),
  nowMs: number = Date.now()
): void {
  const cleanId = String(raceId ?? '').trim();
  if (!cleanId) return;
  writeMapEntry(buildStorageKey(CELEBRATED_KEY_PREFIX, userId), cleanId, storage, nowMs);
}

export function hasLeaderboardDismissed(
  raceId?: string | null,
  userId?: string | null,
  storage: RaceEndStorageLike | null = getDefaultStorage(),
  nowMs: number = Date.now()
): boolean {
  const cleanId = String(raceId ?? '').trim();
  if (!cleanId) return false;
  return hasMapEntry(buildStorageKey(DISMISSED_LB_KEY_PREFIX, userId), cleanId, storage, nowMs);
}

export function markLeaderboardDismissed(
  raceId?: string | null,
  userId?: string | null,
  storage: RaceEndStorageLike | null = getDefaultStorage(),
  nowMs: number = Date.now()
): void {
  const cleanId = String(raceId ?? '').trim();
  if (!cleanId) return;
  writeMapEntry(buildStorageKey(DISMISSED_LB_KEY_PREFIX, userId), cleanId, storage, nowMs);
}

const ABANDONED_STATUSES = new Set(['abandoned', 'dnf', 'quit', 'cancelled']);
const FINISHED_STATUSES = new Set(['finished', 'completed']);

export function isAbandonedStatus(status?: string | null): boolean {
  return ABANDONED_STATUSES.has(String(status ?? '').trim().toLowerCase());
}

export function isParticipantEligibleForFinishCelebration(
  status?: string | null,
  dist: number = 0,
  targetDistance: number = 0
): boolean {
  if (isAbandonedStatus(status)) return false;
  const normalized = String(status ?? '').trim().toLowerCase();
  if (FINISHED_STATUSES.has(normalized)) return true;
  return targetDistance > 0 && dist >= targetDistance;
}

export function isRaceAlreadyEndedStatus(status?: string | null): boolean {
  const normalized = String(status ?? '').trim().toUpperCase();
  return (
    normalized === 'COMPLETED' ||
    normalized === 'FINISHED' ||
    normalized === 'STOPPED' ||
    normalized === 'POST_RACE_PAUSE' ||
    normalized === 'CLOSED' ||
    normalized === 'CANCELLED' ||
    normalized === 'ABANDONED'
  );
}

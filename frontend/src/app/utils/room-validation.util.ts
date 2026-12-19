import { PrivateRacePayload } from '../models/rower-data.model';

export const ACTIVE_ROOM_STORAGE_KEYS = [
  'rower_active_private_room_id',
  'rower_active_private_room_code',
] as const;

export const DISMISSED_ROOMS_STORAGE_KEY = 'rower_dismissed_private_room_ids';

function getDefaultStorage(): Storage | null {
  try {
    return typeof localStorage !== 'undefined' ? localStorage : null;
  } catch {
    return null;
  }
}

function readDismissedRoomIds(storage?: Pick<Storage, 'getItem'> | null): Set<string> {
  const target = storage ?? getDefaultStorage();
  if (!target) return new Set<string>();
  try {
    const raw = target.getItem(DISMISSED_ROOMS_STORAGE_KEY);
    if (!raw) return new Set<string>();
    const parsed = JSON.parse(raw);
    if (!Array.isArray(parsed)) return new Set<string>();
    return new Set(parsed.map((v) => String(v ?? '').trim()).filter(Boolean));
  } catch {
    return new Set<string>();
  }
}

function writeDismissedRoomIds(ids: Set<string>, storage?: Pick<Storage, 'setItem' | 'removeItem'> | null): void {
  const target = storage ?? getDefaultStorage();
  if (!target) return;
  try {
    if (ids.size === 0) {
      target.removeItem(DISMISSED_ROOMS_STORAGE_KEY);
    } else {
      target.setItem(DISMISSED_ROOMS_STORAGE_KEY, JSON.stringify(Array.from(ids)));
    }
  } catch {
    // Ignore storage access errors (SSR / restricted WebView)
  }
}

export function markPrivateRoomDismissed(
  roomId?: string | null,
  roomCode?: string | null,
  storage?: Pick<Storage, 'getItem' | 'setItem' | 'removeItem'> | null
): void {
  const cleanId = String(roomId ?? '').trim();
  const cleanCode = String(roomCode ?? '').trim().toUpperCase();
  if (!cleanId && !cleanCode) return;
  const ids = readDismissedRoomIds(storage);
  if (cleanId) ids.add(cleanId);
  if (cleanCode) ids.add(`code:${cleanCode}`);
  writeDismissedRoomIds(ids, storage);
}

export function clearPrivateRoomDismissed(
  roomId?: string | null,
  roomCode?: string | null,
  storage?: Pick<Storage, 'getItem' | 'setItem' | 'removeItem'> | null
): void {
  const cleanId = String(roomId ?? '').trim();
  const cleanCode = String(roomCode ?? '').trim().toUpperCase();
  if (!cleanId && !cleanCode) return;
  const ids = readDismissedRoomIds(storage);
  let changed = false;
  if (cleanId && ids.delete(cleanId)) changed = true;
  if (cleanCode && ids.delete(`code:${cleanCode}`)) changed = true;
  if (changed) {
    writeDismissedRoomIds(ids, storage);
  }
}

export function isPrivateRoomDismissed(
  room?: PrivateRacePayload | { race?: { id?: string | null; code?: string | null } | null; code?: string | null } | null,
  storage?: Pick<Storage, 'getItem'> | null
): boolean {
  if (!room) return false;
  const ids = readDismissedRoomIds(storage);
  if (ids.size === 0) return false;
  const cleanId = String(room.race?.id ?? '').trim();
  const cleanCode = String(room.code ?? room.race?.code ?? '').trim().toUpperCase();
  return Boolean((cleanId && ids.has(cleanId)) || (cleanCode && ids.has(`code:${cleanCode}`)));
}

const CLOSED_OR_INVALID_ROOM_STATUSES = new Set([
  'STOPPED',
  'CANCELLED',
  'ABANDONED',
  'CLOSED',
  'DELETED',
  'EXPIRED',
  'ARCHIVED',
]);

export const SCHEDULED_ROOM_GRACE_MS = 2 * 60 * 60 * 1000; // 2 hours
export const AUTO_JOIN_SCHEDULED_GRACE_MS = 5 * 60 * 1000; // 5 minutes
export const ACCEPTED_DUEL_GRACE_MS = 30 * 60 * 1000; // 30 minutes
export const DEFAULT_OPEN_BEFORE_START_MINUTES = 30;
export const MIN_OPEN_BEFORE_START_MINUTES = 5;
export const MAX_OPEN_BEFORE_START_MINUTES = 1440;

export type PermanentRoomWindowState = 'before_window' | 'open' | 'locked';

export interface PermanentRoomWindowEvaluation {
  openBeforeStartMinutes: number;
  opensAtMs: number;
  lockedAtMs: number;
  state: PermanentRoomWindowState;
  isBeforeWindow: boolean;
  isOpen: boolean;
  isLocked: boolean;
}

/**
 * Formate une durée d'ouverture en minutes : "30 min", "1h", "1h 30min".
 */
export function formatOpenWindowMinutes(minutes: number | null | undefined): string {
  const safe = Math.max(0, Math.round(Number(minutes) || 0));
  const h = Math.floor(safe / 60);
  const m = safe % 60;
  if (h === 0) return `${m} min`;
  if (m === 0) return `${h}h`;
  return `${h}h ${String(m).padStart(2, '0')}min`;
}

/**
 * Normalise `openBeforeStartMinutes` (défaut 30 min si absent ou invalide).
 */
export function normalizeOpenBeforeStartMinutes(raw: unknown): number {
  if (raw === null || raw === undefined || raw === '') {
    return DEFAULT_OPEN_BEFORE_START_MINUTES;
  }
  const n = Number(raw);
  if (!Number.isFinite(n) || !Number.isInteger(n) || n < MIN_OPEN_BEFORE_START_MINUTES || n > MAX_OPEN_BEFORE_START_MINUTES) {
    return DEFAULT_OPEN_BEFORE_START_MINUTES;
  }
  return n;
}

/**
 * Calcule l'état de la fenêtre d'ouverture d'un salon permanent (aligné avec le backend).
 * - `opensAt` = `nextStartAt`
 * - `lockedAt` = `opensAt + openBeforeStartMinutes * 60 * 1000`
 */
export function computePermanentRoomWindow(
  opensAtInput?: Date | string | number | null,
  openBeforeStartMinutesRaw?: number | null,
  nowMs: number = Date.now(),
  raceStatus?: string | null
): PermanentRoomWindowEvaluation {
  const openBeforeStartMinutes = normalizeOpenBeforeStartMinutes(openBeforeStartMinutesRaw);
  const opensAtMs = toTimestampMs(opensAtInput);
  const hasValidOpensAt = !Number.isNaN(opensAtMs);
  const lockedAtMs = hasValidOpensAt
    ? opensAtMs + openBeforeStartMinutes * 60 * 1000
    : Number.NaN;

  const status = normalizeRoomStatus(raceStatus);
  if (
    status === 'COUNTDOWN' ||
    status === 'RUNNING' ||
    status === 'IN_PROGRESS' ||
    COMPLETED_ROOM_STATUSES.has(status) ||
    CLOSED_OR_INVALID_ROOM_STATUSES.has(status)
  ) {
    return {
      openBeforeStartMinutes,
      opensAtMs,
      lockedAtMs,
      state: 'locked',
      isBeforeWindow: false,
      isOpen: false,
      isLocked: true,
    };
  }

  if (!hasValidOpensAt || nowMs < opensAtMs) {
    return {
      openBeforeStartMinutes,
      opensAtMs,
      lockedAtMs,
      state: 'before_window',
      isBeforeWindow: true,
      isOpen: false,
      isLocked: false,
    };
  }

  if (nowMs >= lockedAtMs) {
    return {
      openBeforeStartMinutes,
      opensAtMs,
      lockedAtMs,
      state: 'locked',
      isBeforeWindow: false,
      isOpen: false,
      isLocked: true,
    };
  }

  return {
    openBeforeStartMinutes,
    opensAtMs,
    lockedAtMs,
    state: 'open',
    isBeforeWindow: false,
    isOpen: true,
    isLocked: false,
  };
}

/**
 * Mappe un code d'erreur API de salon permanent (nouveaux codes + rétrocompatibilité)
 * vers un message lisible côté front.
 */
export function resolvePermanentRoomErrorMessage(errorCode?: string | null, fallback?: string): string {
  const code = String(errorCode ?? '').trim().toUpperCase();
  switch (code) {
    case 'ROOM_NOT_OPEN_YET':
    case 'PERMANENT_ROOM_LOCKED':
      return fallback || 'Ce salon n\'est pas encore ouvert.';
    case 'ROOM_LOCKED_STARTED':
    case 'PERMANENT_ROOM_IN_PROGRESS':
      return fallback || 'La fenêtre d\'inscription est fermée ou la course a déjà démarré.';
    case 'PERMANENT_ROOM_DISABLED':
      return fallback || 'Ce salon permanent est temporairement désactivé.';
    case 'PERMANENT_ROOM_FULL':
      return fallback || 'Ce salon permanent est complet.';
    default:
      return fallback || '';
  }
}

const TERMINAL_DUEL_STATUSES = new Set([
  'FINISHED',
  'COMPLETED',
  'CANCELLED',
  'DECLINED',
  'REFUSED',
  'EXPIRED',
  'FORFEIT',
]);

const COMPLETED_ROOM_STATUSES = new Set([
  'COMPLETED',
  'FINISHED',
]);

const ACTIVE_ROOM_STATUSES = new Set([
  'WAITING',
  'LOBBY',
  'SCHEDULED',
  'PRE_START',
  'READY',
  'COUNTDOWN',
  'RUNNING',
  'IN_PROGRESS',
]);

export function normalizeRoomStatus(status?: string | null): string {
  return String(status ?? '').trim().toUpperCase();
}

export function isRoomClosedOrInvalid(room?: PrivateRacePayload | null): boolean {
  if (!room || !room.race?.id) return true;
  const topStatus = normalizeRoomStatus(room.status);
  const raceStatus = normalizeRoomStatus(room.race?.status);
  const internalStatus = normalizeRoomStatus((room as any).internalStatus);
  return (
    CLOSED_OR_INVALID_ROOM_STATUSES.has(topStatus) ||
    CLOSED_OR_INVALID_ROOM_STATUSES.has(raceStatus) ||
    CLOSED_OR_INVALID_ROOM_STATUSES.has(internalStatus)
  );
}

export function isRoomCompleted(room?: PrivateRacePayload | null): boolean {
  if (!room || !room.race?.id) return false;
  if (isRoomClosedOrInvalid(room)) return false;
  const topStatus = normalizeRoomStatus(room.status);
  const raceStatus = normalizeRoomStatus(room.race?.status);
  const internalStatus = normalizeRoomStatus((room as any).internalStatus);
  return (
    COMPLETED_ROOM_STATUSES.has(topStatus) ||
    COMPLETED_ROOM_STATUSES.has(raceStatus) ||
    COMPLETED_ROOM_STATUSES.has(internalStatus)
  );
}

export function isRoomActive(room?: PrivateRacePayload | null): boolean {
  if (!room || !room.race?.id) return false;
  if (isRoomClosedOrInvalid(room) || isRoomCompleted(room)) return false;
  const topStatus = normalizeRoomStatus(room.status);
  const raceStatus = normalizeRoomStatus(room.race?.status);
  if (!topStatus && !raceStatus) return false;
  return (
    ACTIVE_ROOM_STATUSES.has(topStatus) ||
    ACTIVE_ROOM_STATUSES.has(raceStatus) ||
    (!topStatus && !raceStatus)
  );
}

export function purgeActiveRoomStorage(storage?: Pick<Storage, 'removeItem'> | null): void {
  const target = storage ?? (typeof localStorage !== 'undefined' ? localStorage : null);
  if (!target) return;
  try {
    for (const key of ACTIVE_ROOM_STORAGE_KEYS) {
      target.removeItem(key);
    }
  } catch {
    // Ignore storage access errors (SSR / restricted WebView)
  }
}

function toTimestampMs(value?: Date | string | number | null): number {
  if (value === null || value === undefined || value === '') return Number.NaN;
  const ms =
    typeof value === 'number'
      ? value
      : value instanceof Date
        ? value.getTime()
        : new Date(value).getTime();
  return Number.isFinite(ms) ? ms : Number.NaN;
}

export interface RoomObsolescenceInput {
  status?: string | null;
  internalStatus?: string | null;
  startMode?: string | null;
  scheduledStartTime?: Date | string | null;
  scheduledStartTimeEpoch?: number | null;
  isPermanent?: boolean | null;
  permanentRoomId?: string | null;
  race?: {
    id?: string | null;
    status?: string | null;
    startMode?: string | null;
    startTime?: Date | string | null;
    scheduledStartTime?: Date | string | null;
    scheduledStartTimeEpoch?: number | null;
    isPermanent?: boolean | null;
    permanentRoomId?: string | null;
  } | null;
}

function isRoomLiveOrCountdown(room: PrivateRacePayload | RoomObsolescenceInput): boolean {
  const topStatus = normalizeRoomStatus(room.status);
  const raceStatus = normalizeRoomStatus(room.race?.status);
  const internalStatus = normalizeRoomStatus((room as RoomObsolescenceInput).internalStatus);
  return (
    topStatus === 'RUNNING' ||
    topStatus === 'IN_PROGRESS' ||
    topStatus === 'COUNTDOWN' ||
    raceStatus === 'RUNNING' ||
    raceStatus === 'IN_PROGRESS' ||
    raceStatus === 'COUNTDOWN' ||
    internalStatus === 'RUNNING' ||
    internalStatus === 'IN_PROGRESS' ||
    internalStatus === 'COUNTDOWN'
  );
}

export function resolveRoomScheduledStartMs(
  room?: PrivateRacePayload | RoomObsolescenceInput | null
): number {
  if (!room) return Number.NaN;
  const input = room as RoomObsolescenceInput;
  const isScheduled = input.startMode === 'scheduled' || input.race?.startMode === 'scheduled';
  const raw =
    input.scheduledStartTime ??
    input.race?.scheduledStartTime ??
    input.scheduledStartTimeEpoch ??
    input.race?.scheduledStartTimeEpoch ??
    (isScheduled ? input.race?.startTime : undefined);
  return toTimestampMs(raw);
}

/**
 * Détermine si un salon privé (y compris un salon permanent) est éligible à une
 * proposition de reconnexion / jointure automatique.
 *
 * Contrairement à `isPrivateRoomObsolete` (qui conserve les salons permanents
 * dans la liste des salons disponibles pour les prochaines occurrences), cette
 * fonction rejette toute occurrence dont l'heure de départ prévue + marge de grâce
 * (5 min) est dépassée, sauf si la course est réellement en cours ou en décompte.
 */
export function isRoomEligibleForAutoJoin(
  room?: PrivateRacePayload | RoomObsolescenceInput | null,
  nowMs: number = Date.now(),
  graceMs: number = AUTO_JOIN_SCHEDULED_GRACE_MS
): boolean {
  if (!room || !room.race?.id) return false;
  if (isRoomClosedOrInvalid(room as PrivateRacePayload) || isRoomCompleted(room as PrivateRacePayload)) {
    return false;
  }
  if (isRoomLiveOrCountdown(room)) {
    return true;
  }
  const scheduledMs = resolveRoomScheduledStartMs(room);
  if (!Number.isNaN(scheduledMs) && nowMs > scheduledMs + graceMs) {
    return false;
  }
  return true;
}

export function isPrivateRoomObsolete(
  room?: PrivateRacePayload | RoomObsolescenceInput | null,
  nowMs: number = Date.now()
): boolean {
  if (!room || !room.race?.id) return true;
  if (
    room.isPermanent ||
    room.permanentRoomId ||
    (room.race as { isPermanent?: boolean | null; permanentRoomId?: string | null }).isPermanent ||
    (room.race as { isPermanent?: boolean | null; permanentRoomId?: string | null }).permanentRoomId
  ) {
    return false;
  }

  const topStatus = normalizeRoomStatus(room.status);
  const raceStatus = normalizeRoomStatus(room.race?.status);
  const internalStatus = normalizeRoomStatus((room as RoomObsolescenceInput).internalStatus);
  if (
    topStatus === 'RUNNING' ||
    topStatus === 'IN_PROGRESS' ||
    topStatus === 'COUNTDOWN' ||
    raceStatus === 'RUNNING' ||
    raceStatus === 'IN_PROGRESS' ||
    raceStatus === 'COUNTDOWN' ||
    internalStatus === 'RUNNING' ||
    internalStatus === 'COUNTDOWN'
  ) {
    return false;
  }

  if (
    CLOSED_OR_INVALID_ROOM_STATUSES.has(topStatus) ||
    CLOSED_OR_INVALID_ROOM_STATUSES.has(raceStatus) ||
    CLOSED_OR_INVALID_ROOM_STATUSES.has(internalStatus) ||
    COMPLETED_ROOM_STATUSES.has(topStatus) ||
    COMPLETED_ROOM_STATUSES.has(raceStatus) ||
    COMPLETED_ROOM_STATUSES.has(internalStatus)
  ) {
    return true;
  }

  const scheduledRaw =
    room.scheduledStartTime ||
    (room.startMode === 'scheduled' ? room.race?.startTime : undefined);
  const scheduledMs = toTimestampMs(scheduledRaw);
  if (!Number.isNaN(scheduledMs) && nowMs > scheduledMs + SCHEDULED_ROOM_GRACE_MS) {
    return true;
  }

  return false;
}

export function isDuelChallengeObsolete(
  duel?: {
    status?: string | null;
    slotStart?: string | Date | null;
    slotEnd?: string | Date | null;
    expiresAt?: string | Date | null;
  } | null,
  nowMs: number = Date.now()
): boolean {
  if (!duel) return true;
  const status = normalizeRoomStatus(duel.status);
  if (TERMINAL_DUEL_STATUSES.has(status)) {
    return true;
  }

  if (status === 'PENDING' || status === 'WAITING') {
    const slotStartMs = toTimestampMs(duel.slotStart);
    const expiresAtMs = toTimestampMs(duel.expiresAt);
    if (!Number.isNaN(slotStartMs) && nowMs >= slotStartMs) {
      return true;
    }
    if (!Number.isNaN(expiresAtMs) && nowMs >= expiresAtMs) {
      return true;
    }
    return false;
  }

  if (status === 'ACCEPTED') {
    const slotEndMs = toTimestampMs(duel.slotEnd);
    if (!Number.isNaN(slotEndMs) && nowMs > slotEndMs + ACCEPTED_DUEL_GRACE_MS) {
      return true;
    }
  }

  return false;
}

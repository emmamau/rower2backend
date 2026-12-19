import { PrivateRacePayload } from '../models/rower-data.model';

export const ACTIVE_ROOM_STORAGE_KEYS = [
  'rower_active_private_room_id',
  'rower_active_private_room_code',
] as const;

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
export const ACCEPTED_DUEL_GRACE_MS = 30 * 60 * 1000; // 30 minutes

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

function toTimestampMs(value?: Date | string | null): number {
  if (!value) return Number.NaN;
  const ms = value instanceof Date ? value.getTime() : new Date(value).getTime();
  return Number.isFinite(ms) ? ms : Number.NaN;
}

export interface RoomObsolescenceInput {
  status?: string | null;
  internalStatus?: string | null;
  startMode?: string | null;
  scheduledStartTime?: Date | string | null;
  isPermanent?: boolean | null;
  permanentRoomId?: string | null;
  race?: {
    id?: string | null;
    status?: string | null;
    startTime?: Date | string | null;
    isPermanent?: boolean | null;
    permanentRoomId?: string | null;
  } | null;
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

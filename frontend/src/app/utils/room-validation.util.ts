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

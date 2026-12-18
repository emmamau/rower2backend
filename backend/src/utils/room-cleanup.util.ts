/**
 * Shared obsolescence rules for private rooms and 1v1 duels.
 * Keeps backend cleanup, Web filtering, and Flutter filtering aligned.
 */

export const SCHEDULED_ROOM_GRACE_MS = 2 * 60 * 60 * 1000; // 2 hours
export const ACCEPTED_DUEL_GRACE_MS = 30 * 60 * 1000; // 30 minutes

export const TERMINAL_ROOM_STATUSES = new Set<string>([
  "FINISHED",
  "COMPLETED",
  "CLOSED",
  "CANCELLED",
  "ABANDONED",
  "STOPPED",
  "EXPIRED",
  "ARCHIVED",
  "DELETED",
]);

export const TERMINAL_DUEL_STATUSES = new Set<string>([
  "FINISHED",
  "COMPLETED",
  "CANCELLED",
  "DECLINED",
  "REFUSED",
  "EXPIRED",
  "FORFEIT",
]);

export interface RoomObsolescenceInput {
  status?: string | null;
  isPermanent?: boolean | null;
  permanentRoomId?: string | null;
  scheduledStartTime?: Date | string | null;
}

export interface DuelObsolescenceInput {
  status?: string | null;
  slotStart?: Date | string | null;
  slotEnd?: Date | string | null;
  expiresAt?: Date | string | null;
}

function toTimestampMs(value?: Date | string | null): number {
  if (!value) return Number.NaN;
  const ms = value instanceof Date ? value.getTime() : new Date(value).getTime();
  return Number.isFinite(ms) ? ms : Number.NaN;
}

/**
 * Returns true when a private room is terminal or its scheduled start is
 * overdue past the grace period. Never purges permanent rooms or active races.
 */
export function isPrivateRoomObsolete(
  room: RoomObsolescenceInput,
  nowMs: number = Date.now()
): boolean {
  if (room.isPermanent || room.permanentRoomId) {
    return false;
  }

  const normalizedStatus = String(room.status || "").trim().toUpperCase();
  if (normalizedStatus === "RUNNING" || normalizedStatus === "COUNTDOWN") {
    return false;
  }

  if (TERMINAL_ROOM_STATUSES.has(normalizedStatus)) {
    return true;
  }

  if (normalizedStatus === "LOBBY" || normalizedStatus === "WAITING" || !normalizedStatus) {
    const scheduledMs = toTimestampMs(room.scheduledStartTime);
    if (!Number.isNaN(scheduledMs) && nowMs > scheduledMs + SCHEDULED_ROOM_GRACE_MS) {
      return true;
    }
  }

  return false;
}

/**
 * Returns true when a 1v1 duel challenge is terminal, an expired pending invite,
 * or an accepted duel whose slotEnd passed beyond the grace period.
 */
export function isDuelChallengeObsolete(
  duel: DuelObsolescenceInput,
  nowMs: number = Date.now()
): boolean {
  const normalizedStatus = String(duel.status || "").trim().toUpperCase();

  if (TERMINAL_DUEL_STATUSES.has(normalizedStatus)) {
    return true;
  }

  if (normalizedStatus === "PENDING" || normalizedStatus === "WAITING") {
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

  if (normalizedStatus === "ACCEPTED") {
    const slotEndMs = toTimestampMs(duel.slotEnd);
    if (!Number.isNaN(slotEndMs) && nowMs > slotEndMs + ACCEPTED_DUEL_GRACE_MS) {
      return true;
    }
  }

  return false;
}

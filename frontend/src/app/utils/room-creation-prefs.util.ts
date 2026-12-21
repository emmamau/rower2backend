export type RoomCreationGameMode = 'solo' | 'bot_duel' | 'duel_1v1' | 'multi';

export interface SavedInviteEntry {
  kind: 'user' | 'email' | 'pseudo';
  value: string;
  label: string;
  league?: string;
}

export interface RoomCreationModePrefs {
  roomTitle?: string;
  targetDistance?: number;
  // Solo
  soloStartMode?: 'first_stroke' | 'countdown';
  // Bot Duel
  botMaxPace?: number;
  isCustomBotPace?: boolean;
  customBotPaceText?: string;
  coachModeEnabled?: boolean;
  coachModeType?: 'ghost' | 'plan';
  selectedCoachPlanId?: string;
  // Duel 1v1
  duelTargetLogin?: string;
  duelSlotStartLocal?: string;
  duelSlotDurationMinutes?: number;
  duelFilterLeague?: string;
  duelFilterGender?: string;
  selectedTimezone?: string;
  // Multi
  maxParticipants?: number;
  startMode?: 'manual' | 'scheduled';
  scheduledDateTime?: string;
  multiBotCount?: number;
  botMinPace?: number;
  isCustomBotMinPace?: boolean;
  customBotMinPaceText?: string;
  isCustomBotMaxPace?: boolean;
  customBotMaxPaceText?: string;
  requireApproval?: boolean;
  includeCalendarInvite?: boolean;
  invitees?: SavedInviteEntry[];
  friendsOnly?: boolean;
}

export interface RoomCreationPrefsStore {
  lastGameMode?: RoomCreationGameMode;
  modes: Partial<Record<RoomCreationGameMode, RoomCreationModePrefs>>;
}

export interface StorageLike {
  getItem(key: string): string | null;
  setItem(key: string, value: string): void;
}

const ROOM_CREATION_PREFS_PREFIX = 'rower_room_creation_prefs_v1:';
const VALID_MODES: ReadonlySet<string> = new Set(['solo', 'bot_duel', 'duel_1v1', 'multi']);

export function getRoomCreationPrefsKey(userId?: string | null): string {
  const normalized = String(userId || '').trim().toLowerCase() || 'anonymous';
  return `${ROOM_CREATION_PREFS_PREFIX}${normalized}`;
}

export function formatLocalDateTimeInput(date: Date): string {
  const pad = (n: number) => String(n).padStart(2, '0');
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}T${pad(date.getHours())}:${pad(date.getMinutes())}`;
}

export function isFutureLocalDateTime(localDateTime: string | undefined | null, now: Date = new Date()): boolean {
  if (!localDateTime || typeof localDateTime !== 'string') return false;
  const parsed = new Date(localDateTime);
  if (Number.isNaN(parsed.getTime())) return false;
  return parsed.getTime() > now.getTime();
}

export function getDefaultScheduledDateTimeLocal(now: Date = new Date()): string {
  return formatLocalDateTimeInput(new Date(now.getTime() + 60 * 60 * 1000));
}

export function getDefaultDuelSlotLocalFrom(now: Date = new Date()): string {
  const d = new Date(now.getTime() + 2 * 60 * 60 * 1000);
  d.setSeconds(0, 0);
  return formatLocalDateTimeInput(d);
}

export function loadRoomCreationPrefs(
  userId?: string | null,
  storage?: StorageLike | null
): RoomCreationPrefsStore {
  const store = storage ?? (typeof localStorage !== 'undefined' ? localStorage : null);
  if (!store) return { modes: {} };
  try {
    const raw = store.getItem(getRoomCreationPrefsKey(userId));
    if (!raw) return { modes: {} };
    const parsed = JSON.parse(raw);
    if (!parsed || typeof parsed !== 'object') return { modes: {} };
    const lastGameMode = VALID_MODES.has(parsed.lastGameMode) ? (parsed.lastGameMode as RoomCreationGameMode) : undefined;
    const rawModes = parsed.modes && typeof parsed.modes === 'object' ? parsed.modes : {};
    const modes: Partial<Record<RoomCreationGameMode, RoomCreationModePrefs>> = {};
    for (const key of VALID_MODES) {
      const m = key as RoomCreationGameMode;
      if (rawModes[m] && typeof rawModes[m] === 'object') {
        modes[m] = rawModes[m] as RoomCreationModePrefs;
      }
    }
    return { lastGameMode, modes };
  } catch {
    return { modes: {} };
  }
}

export function saveRoomCreationModePrefs(
  userId: string | null | undefined,
  mode: RoomCreationGameMode,
  prefs: RoomCreationModePrefs,
  storage?: StorageLike | null
): RoomCreationPrefsStore {
  const store = storage ?? (typeof localStorage !== 'undefined' ? localStorage : null);
  const current = loadRoomCreationPrefs(userId, store);
  const next: RoomCreationPrefsStore = {
    lastGameMode: mode,
    modes: {
      ...current.modes,
      [mode]: sanitizeModePrefs(prefs)
    }
  };
  if (store) {
    try {
      store.setItem(getRoomCreationPrefsKey(userId), JSON.stringify(next));
    } catch {
      // Ignore storage quota / private mode errors
    }
  }
  return next;
}

export function sanitizeModePrefs(prefs: RoomCreationModePrefs): RoomCreationModePrefs {
  const cleanInvitees: SavedInviteEntry[] | undefined = Array.isArray(prefs.invitees)
    ? prefs.invitees
        .filter((e) => e && typeof e.value === 'string' && e.value.trim().length > 0)
        .map((e) => ({
          kind: e.kind === 'user' || e.kind === 'email' ? e.kind : 'pseudo',
          value: e.value.trim(),
          label: (e.label || e.value).trim(),
          ...(e.league ? { league: String(e.league).trim() } : {})
        }))
    : undefined;

  return {
    ...prefs,
    ...(cleanInvitees !== undefined ? { invitees: cleanInvitees } : {})
  };
}

/**
 * Normalizes restored preferences for a specific mode, ensuring past dates are never
 * restored as-is.
 */
export function resolveRestoredModePrefs(
  prefs: RoomCreationModePrefs | undefined,
  now: Date = new Date()
): RoomCreationModePrefs | null {
  if (!prefs) return null;
  const resolved: RoomCreationModePrefs = { ...prefs };

  if (resolved.startMode === 'scheduled') {
    if (!isFutureLocalDateTime(resolved.scheduledDateTime, now)) {
      resolved.startMode = 'manual';
      resolved.scheduledDateTime = getDefaultScheduledDateTimeLocal(now);
    }
  } else if (resolved.scheduledDateTime && !isFutureLocalDateTime(resolved.scheduledDateTime, now)) {
    resolved.scheduledDateTime = getDefaultScheduledDateTimeLocal(now);
  }

  if (resolved.duelSlotStartLocal && !isFutureLocalDateTime(resolved.duelSlotStartLocal, now)) {
    resolved.duelSlotStartLocal = getDefaultDuelSlotLocalFrom(now);
  }

  if (Array.isArray(resolved.invitees)) {
    resolved.invitees = resolved.invitees.map((e) => ({ ...e }));
  }

  return resolved;
}

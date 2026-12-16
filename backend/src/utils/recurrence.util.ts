export type PermanentRecurrenceMode = "weekly" | "interval_days";

export interface RecurrenceSchedule {
  recurrenceMode: PermanentRecurrenceMode;
  weekdays?: number[];       // 0 = Sunday .. 6 = Saturday
  intervalDays?: number | null;
  timeOfDay: string;         // "HH:mm"
  anchorDate?: string | null; // "YYYY-MM-DD"
  timezone?: string;         // IANA timezone, default "Europe/Paris"
}

export const PERMANENT_PIN_REGEX = /^[A-Z0-9]{5}$/;
export const DEFAULT_PERMANENT_TIMEZONE = "Europe/Paris";
export const PERMANENT_ROOM_MAX_PARTICIPANTS = 100;
export const PERMANENT_ROOM_START_COUNTDOWN_SECONDS = 15;

/**
 * Normalise et valide un code PIN permanent : strictement 5 caractères alphanumériques (A-Z, 0-9).
 */
export function normalizeAndValidatePermanentPin(raw: unknown): string | null {
  const cleaned = String(raw ?? "").trim().toUpperCase().replace(/\s+/g, "");
  if (!PERMANENT_PIN_REGEX.test(cleaned)) {
    return null;
  }
  return cleaned;
}

/**
 * Vérifie qu'une heure au format "HH:mm" est valide.
 */
export function parseTimeOfDay(raw: unknown): { hour: number; minute: number; normalized: string } | null {
  const clean = String(raw ?? "").trim();
  const match = /^(\d{1,2}):(\d{2})$/.exec(clean);
  if (!match) return null;
  const hour = Number(match[1]);
  const minute = Number(match[2]);
  if (!Number.isInteger(hour) || !Number.isInteger(minute) || hour < 0 || hour > 23 || minute < 0 || minute > 59) {
    return null;
  }
  return {
    hour,
    minute,
    normalized: `${String(hour).padStart(2, "0")}:${String(minute).padStart(2, "0")}`,
  };
}

/**
 * Vérifie qu'un fuseau horaire IANA est reconnu par Node Intl.
 */
export function normalizeTimezone(raw?: unknown): string {
  const candidate = String(raw ?? "").trim() || DEFAULT_PERMANENT_TIMEZONE;
  try {
    new Intl.DateTimeFormat("en-US", { timeZone: candidate }).format(new Date());
    return candidate;
  } catch {
    return DEFAULT_PERMANENT_TIMEZONE;
  }
}

/**
 * Extrait { year, month (1-12), day (1-31), hour, minute, second, weekday (0=Sun..6=Sat) }
 * d'un instant UTC dans le fuseau horaire donné.
 */
function getZonedParts(date: Date, timeZone: string): {
  year: number;
  month: number;
  day: number;
  hour: number;
  minute: number;
  second: number;
  weekday: number;
} {
  const formatter = new Intl.DateTimeFormat("en-US", {
    timeZone,
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
    hour: "2-digit",
    minute: "2-digit",
    second: "2-digit",
    weekday: "short",
    hourCycle: "h23",
  });
  const parts = formatter.formatToParts(date);
  const map: Record<string, string> = {};
  for (const part of parts) {
    map[part.type] = part.value;
  }
  const weekdayMap: Record<string, number> = {
    Sun: 0,
    Mon: 1,
    Tue: 2,
    Wed: 3,
    Thu: 4,
    Fri: 5,
    Sat: 6,
  };
  return {
    year: Number(map.year),
    month: Number(map.month),
    day: Number(map.day),
    hour: Number(map.hour === "24" ? "0" : map.hour),
    minute: Number(map.minute),
    second: Number(map.second),
    weekday: weekdayMap[map.weekday] ?? 0,
  };
}

/**
 * Convertit une date/heure locale murale (year, month 1-12, day, hour, minute) dans `timeZone`
 * en timestamp Date UTC exact (gère les changements d'heure été/hiver DST).
 */
export function zonedWallTimeToUtc(
  year: number,
  month: number,
  day: number,
  hour: number,
  minute: number,
  timeZone: string
): Date {
  // Estimation initiale en UTC
  const utcGuess = Date.UTC(year, month - 1, day, hour, minute, 0, 0);
  const parts1 = getZonedParts(new Date(utcGuess), timeZone);
  const tzAsUtc1 = Date.UTC(parts1.year, parts1.month - 1, parts1.day, parts1.hour, parts1.minute, parts1.second, 0);
  const offsetMs1 = tzAsUtc1 - utcGuess;
  const candidate1 = utcGuess - offsetMs1;

  // Seconde passe pour stabiliser autour d'une transition DST
  const parts2 = getZonedParts(new Date(candidate1), timeZone);
  const tzAsUtc2 = Date.UTC(parts2.year, parts2.month - 1, parts2.day, parts2.hour, parts2.minute, parts2.second, 0);
  const offsetMs2 = tzAsUtc2 - candidate1;
  return new Date(utcGuess - offsetMs2);
}

/**
 * Ajoute `deltaDays` jours calendaires à une date locale (YYYY, MM, DD).
 */
function addCalendarDays(year: number, month: number, day: number, deltaDays: number): { year: number; month: number; day: number } {
  const d = new Date(Date.UTC(year, month - 1, day + deltaDays));
  return {
    year: d.getUTCFullYear(),
    month: d.getUTCMonth() + 1,
    day: d.getUTCDate(),
  };
}

/**
 * Parse "YYYY-MM-DD".
 */
function parseIsoDate(raw?: string | null): { year: number; month: number; day: number } | null {
  if (!raw) return null;
  const match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(String(raw).trim());
  if (!match) return null;
  const year = Number(match[1]);
  const month = Number(match[2]);
  const day = Number(match[3]);
  if (month < 1 || month > 12 || day < 1 || day > 31) return null;
  return { year, month, day };
}

/**
 * Calcule la prochaine occurrence strictement après `afterDate` (par défaut `new Date()`).
 */
export function computeNextOccurrence(schedule: RecurrenceSchedule, afterDate: Date = new Date()): Date {
  const tz = normalizeTimezone(schedule.timezone);
  const parsedTime = parseTimeOfDay(schedule.timeOfDay) || { hour: 10, minute: 0, normalized: "10:00" };
  const afterMs = afterDate.getTime();
  const localNow = getZonedParts(afterDate, tz);

  if (schedule.recurrenceMode === "interval_days") {
    const interval = Math.max(1, Math.min(365, Math.floor(Number(schedule.intervalDays) || 7)));
    const anchor = parseIsoDate(schedule.anchorDate) || {
      year: localNow.year,
      month: localNow.month,
      day: localNow.day,
    };
    const anchorUtcDay = Date.UTC(anchor.year, anchor.month - 1, anchor.day);
    const nowUtcDay = Date.UTC(localNow.year, localNow.month - 1, localNow.day);
    const dayDiff = Math.floor((nowUtcDay - anchorUtcDay) / (24 * 60 * 60 * 1000));

    let k = dayDiff <= 0 ? 0 : Math.floor(dayDiff / interval);
    for (let safety = 0; safety < 1000; safety++) {
      const targetDay = addCalendarDays(anchor.year, anchor.month, anchor.day, k * interval);
      const candidate = zonedWallTimeToUtc(
        targetDay.year,
        targetDay.month,
        targetDay.day,
        parsedTime.hour,
        parsedTime.minute,
        tz
      );
      if (candidate.getTime() > afterMs) {
        return candidate;
      }
      k += 1;
    }
    return new Date(afterMs + interval * 24 * 60 * 60 * 1000);
  }

  // Mode 'weekly' : jours de la semaine (0=Dim..6=Sam)
  const validDays = Array.from(
    new Set(
      (Array.isArray(schedule.weekdays) ? schedule.weekdays : [0])
        .map((d) => Number(d))
        .filter((d) => Number.isInteger(d) && d >= 0 && d <= 6)
    )
  ).sort((a, b) => a - b);
  const days = validDays.length > 0 ? validDays : [0];

  for (let delta = 0; delta <= 14; delta++) {
    const weekday = (localNow.weekday + delta) % 7;
    if (!days.includes(weekday)) continue;
    const targetDay = addCalendarDays(localNow.year, localNow.month, localNow.day, delta);
    const candidate = zonedWallTimeToUtc(
      targetDay.year,
      targetDay.month,
      targetDay.day,
      parsedTime.hour,
      parsedTime.minute,
      tz
    );
    if (candidate.getTime() > afterMs) {
      return candidate;
    }
  }

  // Fallback de sécurité : +7 jours
  const fallbackDay = addCalendarDays(localNow.year, localNow.month, localNow.day, 7);
  return zonedWallTimeToUtc(fallbackDay.year, fallbackDay.month, fallbackDay.day, parsedTime.hour, parsedTime.minute, tz);
}

/**
 * Formate une date pour affichage humain dans le fuseau horaire du salon.
 */
export function formatOccurrenceDisplay(date: Date | null | undefined, timezone?: string, locale = "fr-FR"): string {
  if (!date || Number.isNaN(date.getTime())) return "";
  const tz = normalizeTimezone(timezone);
  try {
    return new Intl.DateTimeFormat(locale, {
      timeZone: tz,
      weekday: "long",
      day: "numeric",
      month: "long",
      year: "numeric",
      hour: "2-digit",
      minute: "2-digit",
    }).format(date);
  } catch {
    return date.toISOString();
  }
}

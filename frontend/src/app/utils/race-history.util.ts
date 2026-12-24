export interface RaceHistoryPodiumEntry {
  userId?: string;
  userName?: string;
  netDistance?: number | string | null;
  elapsedTime?: number | string | null;
  avgSpeedKmh?: number | string | null;
  status?: string | null;
  finalRank?: number | null;
}

export interface PodiumSummaryLabels {
  abandoned: string;
  notFinished: string;
}

/**
 * Formats a race date/time according to the active BCP 47 locale (e.g. FR: "23/12/2026 à 18:10").
 */
export function formatRaceDateTime(
  value: string | number | Date | null | undefined,
  intlLocale: string,
  atWord: string
): string {
  if (!value) return '';
  const date = value instanceof Date ? value : new Date(value);
  if (Number.isNaN(date.getTime())) return '';

  const locale = intlLocale || 'fr-FR';
  const datePart = new Intl.DateTimeFormat(locale, {
    day: '2-digit',
    month: '2-digit',
    year: 'numeric'
  }).format(date);
  const timePart = new Intl.DateTimeFormat(locale, {
    hour: '2-digit',
    minute: '2-digit'
  }).format(date);

  const separator = atWord ? ` ${atWord} ` : ' ';
  return `${datePart}${separator}${timePart}`;
}

/**
 * A participant qualifies as a true finisher (eligible for a medal) only when:
 * - their status is explicitly 'finished'
 * - and their recorded netDistance reaches the race targetDistance (when targetDistance > 0).
 */
export function isPodiumFinisher(
  entry: RaceHistoryPodiumEntry | null | undefined,
  targetDistance?: number | string | null
): boolean {
  if (!entry) return false;
  const status = String(entry.status || '').toLowerCase().trim();
  if (status !== 'finished') return false;

  const target = Number(targetDistance) || 0;
  if (target <= 0) return true;

  const dist = Number(entry.netDistance) || 0;
  return Math.round(dist) >= target;
}

export function getPodiumRankIcon(
  entry: RaceHistoryPodiumEntry | null | undefined,
  targetDistance: number | string | null | undefined,
  index: number
): string {
  if (!isPodiumFinisher(entry, targetDistance)) {
    return '❌';
  }
  if (index === 0) return '🥇';
  if (index === 1) return '🥈';
  if (index === 2) return '🥉';
  return `#${index + 1}`;
}

/**
 * Formats an elapsed time in seconds as MM:SS (or H:MM:SS when >= 1 hour).
 */
export function formatPodiumDuration(elapsedSeconds?: number | string | null): string | null {
  const sec = Number(elapsedSeconds);
  if (!Number.isFinite(sec) || sec <= 0) return null;

  const total = Math.round(sec);
  const hours = Math.floor(total / 3600);
  const mins = Math.floor((total % 3600) / 60);
  const secs = total % 60;
  const pad = (n: number) => (n < 10 ? `0${n}` : String(n));

  if (hours > 0) {
    return `${hours}:${pad(mins)}:${pad(secs)}`;
  }
  return `${mins}:${pad(secs)}`;
}

/**
 * Formats average /500m pace from elapsedTime & netDistance (fallback to avgSpeedKmh).
 */
export function formatPodiumPace500m(entry: RaceHistoryPodiumEntry | null | undefined): string | null {
  if (!entry) return null;

  const elapsed = Number(entry.elapsedTime);
  const dist = Number(entry.netDistance);
  let paceSec = 0;

  if (Number.isFinite(elapsed) && elapsed > 0 && Number.isFinite(dist) && dist > 0) {
    paceSec = (elapsed / dist) * 500;
  } else {
    const speedKmh = Number(entry.avgSpeedKmh);
    if (Number.isFinite(speedKmh) && speedKmh > 0) {
      const speedMs = speedKmh / 3.6;
      paceSec = 500 / speedMs;
    }
  }

  if (!Number.isFinite(paceSec) || paceSec <= 0 || paceSec > 3600) return null;

  const rounded = Math.round(paceSec);
  const mins = Math.floor(rounded / 60);
  const secs = rounded % 60;
  return `${mins}:${secs < 10 ? '0' : ''}${secs}/500m`;
}

/**
 * Builds the concise performance/status summary displayed on each race history card row:
 * - Finisher with time: "40:15 · 2:00/500m" (or "40:15" if pace unavailable)
 * - Finisher without time: "10000 m"
 * - Abandoned: "Abandonné"
 * - Other incomplete (dnf, out_of_time, netDistance < targetDistance): "Non terminé (33 m)"
 */
export function formatPodiumSummary(
  entry: RaceHistoryPodiumEntry | null | undefined,
  targetDistance: number | string | null | undefined,
  labels: PodiumSummaryLabels
): string {
  if (!entry) return '';

  const dist = Math.max(0, Math.round(Number(entry.netDistance) || 0));

  if (isPodiumFinisher(entry, targetDistance)) {
    const duration = formatPodiumDuration(entry.elapsedTime);
    if (duration) {
      const pace = formatPodiumPace500m(entry);
      return pace ? `${duration} · ${pace}` : duration;
    }
    return `${dist} m`;
  }

  const status = String(entry.status || '').toLowerCase().trim();
  if (status === 'abandoned') {
    return labels.abandoned;
  }
  return `${labels.notFinished} (${dist} m)`;
}

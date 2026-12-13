export type ParsedRoomIdentifier =
  | { valid: true; kind: 'code' | 'pin' | 'raceId'; value: string }
  | { valid: false; reason: 'empty' | 'invalid_format' };

/**
 * Normalizes a 9-letter Meet-style salon code into "xxx-xxx-xxx".
 */
export function normalizeSalonCode(raw: string): string | null {
  const cleaned = raw.trim().toLowerCase().replace(/[\s_-]+/g, '');
  if (/^[a-z]{9}$/.test(cleaned)) {
    return `${cleaned.slice(0, 3)}-${cleaned.slice(3, 6)}-${cleaned.slice(6, 9)}`;
  }
  return null;
}

/**
 * Parses any user-supplied private salon identifier:
 * - Meet-style salon code ("krm-wzx-qpl", "KRMWZXQPL", "krm wzx qpl")
 * - 4-digit Garmin PIN ("4829", "4 8 2 9")
 * - Direct private race ID ("PRIV_krmwzxqpl")
 * - Full or relative share URL ("https://.../r/krm-wzx-qpl", "/salon/krm-wzx-qpl", "/?room=...", "/?pin=4829")
 * - Full multi-line invitation message containing a "/r/xxx-xxx-xxx" link
 */
export function parseRoomInviteInput(raw: string): ParsedRoomIdentifier {
  if (!raw || typeof raw !== 'string') {
    return { valid: false, reason: 'empty' };
  }

  const trimmed = raw.trim();
  if (!trimmed) {
    return { valid: false, reason: 'empty' };
  }

  // 1. Check if text contains a /r/<code-or-id> or /salon/<code-or-id> path (handles full URLs and pasted invite messages)
  const pathMatch = trimmed.match(/\/(?:r|salon)\/([a-zA-Z0-9_-]{4,32})(?:[/?#]|$|\s)/i);
  if (pathMatch && pathMatch[1]) {
    const extracted = classifySimpleToken(pathMatch[1]);
    if (extracted) {
      return extracted;
    }
    return { valid: false, reason: 'invalid_format' };
  }

  // 2. Check URL or query string parameters (?room=..., ?salon=..., ?code=..., ?pin=...)
  if (trimmed.includes('?') || trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
    try {
      const urlObj = trimmed.startsWith('http://') || trimmed.startsWith('https://')
        ? new URL(trimmed)
        : new URL(trimmed.startsWith('/') ? trimmed : `/${trimmed}`, 'https://rowerrace.local');

      const pathSegs = urlObj.pathname.split('/').filter(Boolean);
      if (pathSegs.length >= 2 && (pathSegs[0].toLowerCase() === 'r' || pathSegs[0].toLowerCase() === 'salon')) {
        const tokenFromPath = classifySimpleToken(decodeURIComponent(pathSegs[1]));
        if (tokenFromPath) return tokenFromPath;
        return { valid: false, reason: 'invalid_format' };
      }

      const paramCandidate =
        urlObj.searchParams.get('room') ??
        urlObj.searchParams.get('salon') ??
        urlObj.searchParams.get('code') ??
        urlObj.searchParams.get('pin');

      if (paramCandidate !== null) {
        if (!paramCandidate.trim()) {
          return { valid: false, reason: 'empty' };
        }
        const tokenFromQuery = classifySimpleToken(paramCandidate);
        if (tokenFromQuery) return tokenFromQuery;
        return { valid: false, reason: 'invalid_format' };
      }
    } catch {
      // Fall through to raw token classification
    }
  }

  // 3. Direct token classification (code, PIN, or PRIV_ raceId)
  const direct = classifySimpleToken(trimmed);
  if (direct) {
    return direct;
  }

  return { valid: false, reason: 'invalid_format' };
}

function classifySimpleToken(token: string): Extract<ParsedRoomIdentifier, { valid: true }> | null {
  const clean = token.trim();
  if (!clean) return null;

  // Direct PRIV_ race ID
  if (/^PRIV_[a-zA-Z0-9]{6,24}$/.test(clean)) {
    return { valid: true, kind: 'raceId', value: clean };
  }

  // Meet-style 9-letter code
  const meetCode = normalizeSalonCode(clean);
  if (meetCode) {
    return { valid: true, kind: 'code', value: meetCode };
  }

  // Alphanumeric PIN (4-8 chars, e.g. 5-character watch code)
  const pinCandidate = clean.replace(/\s+/g, '');
  if (/^[a-zA-Z0-9]{4,8}$/.test(pinCandidate)) {
    return { valid: true, kind: 'pin', value: pinCandidate.toUpperCase() };
  }

  return null;
}

/**
 * Inspects browser location (pathname + search) on startup or popstate.
 * Returns null if the URL points to the default public championship.
 */
export function extractRoomFromLocation(pathname: string, search: string): ParsedRoomIdentifier | null {
  const cleanPath = (pathname || '/').trim();
  const segs = cleanPath.split('/').filter(Boolean);

  if (segs.length >= 1 && (segs[0].toLowerCase() === 'r' || segs[0].toLowerCase() === 'salon')) {
    if (segs.length < 2 || !segs[1]) {
      return { valid: false, reason: 'empty' };
    }
    const parsed = classifySimpleToken(decodeURIComponent(segs[1]));
    return parsed || { valid: false, reason: 'invalid_format' };
  }

  if (search && search.length > 1) {
    const params = new URLSearchParams(search);
    const rawParam =
      params.get('room') ??
      params.get('salon') ??
      params.get('code') ??
      params.get('pin');
    if (rawParam !== null) {
      if (!rawParam.trim()) {
        return { valid: false, reason: 'empty' };
      }
      const parsed = classifySimpleToken(rawParam);
      return parsed || { valid: false, reason: 'invalid_format' };
    }
  }

  return null;
}

/**
 * Builds the canonical shareable URL for a private salon code.
 */
export function buildShareableRoomUrl(origin: string, code: string): string {
  const cleanOrigin = (origin || '').trim().replace(/\/+$/, '');
  const normalized = normalizeSalonCode(code) || code.trim();
  return `${cleanOrigin}/r/${encodeURIComponent(normalized)}`;
}

/**
 * Builds canonical shareable room URL without regatta launch parameter.
 */
export function buildRegattaLaunchUrl(origin: string, code: string): string {
  return buildShareableRoomUrl(origin, code);
}

/**
 * Strips any ?mode=regatta parameter from a room URL.
 */
export function withRegattaMode(url: string): string {
  if (!url) return url;
  const hashIdx = url.indexOf('#');
  const base = hashIdx >= 0 ? url.slice(0, hashIdx) : url;
  const hash = hashIdx >= 0 ? url.slice(hashIdx) : '';
  const cleaned = base
    .replace(/([?&])mode=regatta(&|$)/i, (_m, p1, p2) => (p1 === '?' && p2 === '&' ? '?' : p2 ? p1 : ''))
    .replace(/[?&]$/, '');
  return `${cleaned}${hash}`;
}

/**
 * Appends ?email=... to a shareable room link without duplicating parameters.
 */
export function withInvitationEmail(url: string, email?: string): string {
  if (!url || !email) return url;
  const cleanEmail = email.trim().toLowerCase();
  if (!cleanEmail || !cleanEmail.includes('@')) return url;
  if (/[?&]email=/i.test(url)) return url;
  const hashIdx = url.indexOf('#');
  const base = hashIdx >= 0 ? url.slice(0, hashIdx) : url;
  const hash = hashIdx >= 0 ? url.slice(hashIdx) : '';
  return `${base}${base.includes('?') ? '&' : '?'}email=${encodeURIComponent(cleanEmail)}${hash}`;
}

/**
 * Extracts and sanitizes an invitation email from a location query string.
 */
export function extractInvitationEmail(search: string): string | null {
  if (!search) return null;
  try {
    const params = new URLSearchParams(search);
    const email = params.get('email');
    if (email && email.trim() && email.includes('@')) {
      return email.trim().toLowerCase();
    }
  } catch {}
  return null;
}

/**
 * Checks if ?mode=regatta is requested in the search string.
 */
export function isRegattaModeRequested(search: string): boolean {
  if (!search) return false;
  try {
    const params = new URLSearchParams(search);
    return params.get('mode') === 'regatta';
  } catch {
    return false;
  }
}

/**
 * Builds a ready-to-send multi-line invitation message (Web URL + Web Code + Garmin 4-digit PIN).
 */
export function buildRoomInviteMessage(options: {
  headerLabel: string;
  title: string;
  targetDistance: number;
  urlLabel: string;
  shareUrl: string;
  codeLabel: string;
  code: string;
  pinLabel: string;
  pinCode?: string;
  scheduledInfo?: string;
  startLabel?: string;
}): string {
  const lines = [
    `🚣 ${options.headerLabel} « ${options.title} » (${options.targetDistance}m)`
  ];
  if (options.scheduledInfo) {
    lines.push(`📅 ${options.startLabel || 'Départ'} : ${options.scheduledInfo}`);
  }
  lines.push(`🔗 ${options.urlLabel}: ${options.shareUrl}`);
  lines.push(`🔑 ${options.codeLabel}: ${options.code}`);
  if (options.pinCode) {
    lines.push(`⌚ ${options.pinLabel}: ${options.pinCode}`);
  }
  return lines.join('\n');
}

export interface InAppBrowserInfo {
  isInApp: boolean;
  isAndroidInApp: boolean;
  isIosInApp: boolean;
}

/**
 * Detects whether the current page is running inside an In-App Browser (e.g. Gmail, Outlook, Facebook, etc.).
 */
export function detectInAppBrowser(ua = (typeof navigator !== 'undefined' ? (navigator.userAgent || '') : '')): InAppBrowserInfo {
  if (!ua) return { isInApp: false, isAndroidInApp: false, isIosInApp: false };

  const isAndroid = /Android/i.test(ua);
  const isIos = /iPhone|iPad|iPod/i.test(ua);

  // Android WebViews indicate ; wv) or Version/X.X Chrome/X.X
  const isAndroidInApp = isAndroid && (
    /;\s*wv\)/i.test(ua) ||
    /Version\/[0-9.]+\s+Chrome/i.test(ua) ||
    /GSA\/|Gmail|Outlook|Yahoo|FBAN|FBAV|Instagram|Line|Slack/i.test(ua)
  );

  // iOS in-app browsers (WKWebView / UIWebView) in Gmail, Outlook, social apps
  const isIosInApp = isIos && (
    /GSA\/|Gmail|Outlook|Yahoo|FBAN|FBAV|Instagram|Line|Twitter|Slack|MicroMessenger/i.test(ua) ||
    (!/Version\/[0-9.]+\s+(Mobile\/[A-Za-z0-9]+\s+)?Safari/i.test(ua) && /Mobile\/[A-Za-z0-9]+/i.test(ua))
  );

  return {
    isInApp: Boolean(isAndroidInApp || isIosInApp),
    isAndroidInApp: Boolean(isAndroidInApp),
    isIosInApp: Boolean(isIosInApp)
  };
}

/**
 * Generates an Android Intent URL to force open the external browser.
 */
export function buildAndroidIntentUrl(url: string): string {
  if (!url) return '';
  const cleanUrl = url.replace(/^https?:\/\//i, '');
  return `intent://${cleanUrl}#Intent;scheme=https;action=android.intent.action.VIEW;end`;
}

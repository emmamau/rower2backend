/**
 * Détection et résolution centralisée de la plateforme cible d'un utilisateur (Web vs Mobile Flutter).
 */

export type UserPlatform = "web" | "mobile";

/**
 * Durée pendant laquelle une activité mobile récente maintient la cible e-mail en mode mobile (30 jours).
 */
export const MOBILE_ACTIVITY_WINDOW_MS = 30 * 24 * 60 * 60 * 1000;

export interface RequestLikeForPlatform {
  headers?: Record<string, string | string[] | undefined>;
  body?: Record<string, any>;
  query?: Record<string, any>;
}

function getHeaderValue(req: RequestLikeForPlatform | undefined, name: string): string {
  if (!req?.headers) return "";
  const lower = name.toLowerCase();
  const raw = req.headers[lower] ?? req.headers[name];
  if (Array.isArray(raw)) return String(raw[0] || "").trim();
  return raw ? String(raw).trim() : "";
}

/**
 * Détermine la plateforme d'origine d'une requête HTTP entrante.
 * Priorité :
 * 1. En-tête explicite `x-client-platform: mobile` (ou body/query `clientPlatform`).
 * 2. Présence des en-têtes Flutter (`x-flutter-signature` + `x-device-id`).
 * 3. Repli sûr : `'web'`.
 */
export function detectRequestPlatform(req?: RequestLikeForPlatform): UserPlatform {
  if (!req) return "web";

  const explicit = (
    getHeaderValue(req, "x-client-platform") ||
    String(req.body?.clientPlatform || req.query?.clientPlatform || "")
  )
    .trim()
    .toLowerCase();

  if (explicit === "mobile" || explicit === "flutter" || explicit === "android" || explicit === "ios") {
    return "mobile";
  }
  if (explicit === "web") {
    return "web";
  }

  const flutterSig = getHeaderValue(req, "x-flutter-signature") || String(req.body?.flutterSignature || "").trim();
  const deviceId = getHeaderValue(req, "x-device-id") || String(req.body?.deviceId || "").trim();
  if (flutterSig && deviceId) {
    return "mobile";
  }

  return "web";
}

export interface UserPlatformFields {
  registrationPlatform?: UserPlatform | string | null;
  registration_platform?: UserPlatform | string | null;
  lastLoginPlatform?: UserPlatform | string | null;
  last_login_platform?: UserPlatform | string | null;
  lastMobileSeenAt?: Date | string | null;
  last_mobile_seen_at?: Date | string | null;
}

/**
 * Règle centralisée et fiable pour déterminer si les liens d'e-mails d'un utilisateur
 * doivent cibler l'application mobile Flutter (`'mobile'`) ou le front web (`'web'`).
 *
 * Ordre de priorité :
 * 1. Utilisateur absent / invité externe → `fallbackPlatform` (par défaut `'web'`)
 * 2. `lastLoginPlatform === 'mobile'` → `'mobile'`
 * 3. `lastMobileSeenAt` présent et datant de moins de 30 jours → `'mobile'`
 * 4. `registrationPlatform === 'mobile'` et `lastLoginPlatform !== 'web'` → `'mobile'`
 * 5. Préférence web explicite (`lastLoginPlatform === 'web'` ou `registrationPlatform === 'web'`) → `'web'`
 * 6. Aucune préférence connue sur l'utilisateur → `fallbackPlatform` (par défaut `'web'`)
 */
export function resolveUserTargetPlatform(
  user?: UserPlatformFields | null,
  now: Date = new Date(),
  fallbackPlatform: UserPlatform = "web"
): UserPlatform {
  if (!user) return fallbackPlatform;

  const lastLogin = String(user.lastLoginPlatform ?? user.last_login_platform ?? "")
    .trim()
    .toLowerCase();
  if (lastLogin === "mobile") {
    return "mobile";
  }

  const rawLastMobile = user.lastMobileSeenAt ?? user.last_mobile_seen_at;
  if (rawLastMobile) {
    const dt = rawLastMobile instanceof Date ? rawLastMobile : new Date(rawLastMobile);
    if (!Number.isNaN(dt.getTime())) {
      const ageMs = now.getTime() - dt.getTime();
      if (ageMs <= MOBILE_ACTIVITY_WINDOW_MS) {
        return "mobile";
      }
    }
  }

  const regPlatform = String(user.registrationPlatform ?? user.registration_platform ?? "")
    .trim()
    .toLowerCase();
  if (regPlatform === "mobile" && lastLogin !== "web") {
    return "mobile";
  }

  if (lastLogin === "web" || regPlatform === "web") {
    return "web";
  }

  return fallbackPlatform;
}

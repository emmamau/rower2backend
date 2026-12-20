/**
 * Générateur centralisé d'URLs d'action pour tous les e-mails transactionnels et notifications RowerRace.
 *
 * - Mode `web` : URLs HTTPS classiques du front Angular (`https://rowerrace.com/...`).
 * - Mode `mobile` : Android App Links HTTPS (`https://rowerrace.com/app/...`) interceptés par
 *   l'application mobile Flutter, garantissant un repli web automatique sans erreur 404 si l'app
 *   n'est pas installée (PC ou autre terminal).
 */

import { UserPlatform } from "./client-platform.util";
import { normalizeSalonCode } from "./room-link.util";

export type EmailRouteType =
  | "home"
  | "room"
  | "duel_challenge"
  | "duel_invite"
  | "duels"
  | "reset_password"
  | "account"
  | "subscription"
  | "leaderboard"
  | "friends";

export interface EmailActionUrlParams {
  code?: string;
  pin?: string;
  email?: string;
  challengeId?: string;
  inviteToken?: string;
  token?: string;
  tab?: string;
}

function cleanOrigin(origin?: string): string {
  const isProd = process.env.NODE_ENV === "production";
  const fallback = isProd ? "https://rowerrace.com" : "http://localhost:4200";
  const raw = (origin || process.env.FRONTEND_URL || fallback).trim();
  return raw.replace(/\/+$/, "");
}

function appendQuery(baseUrl: string, params: Record<string, string | undefined | null>): string {
  const parts: string[] = [];
  for (const [key, rawVal] of Object.entries(params)) {
    if (rawVal === undefined || rawVal === null) continue;
    const val = String(rawVal).trim();
    if (!val) continue;
    parts.push(`${encodeURIComponent(key)}=${encodeURIComponent(val)}`);
  }
  if (parts.length === 0) return baseUrl;
  return `${baseUrl}${baseUrl.includes("?") ? "&" : "?"}${parts.join("&")}`;
}

function normalizeEmail(email?: string): string | undefined {
  if (!email) return undefined;
  const clean = email.trim().toLowerCase();
  if (!clean || !clean.includes("@")) return undefined;
  return clean;
}

function normalizeCode(code?: string): string | undefined {
  if (!code) return undefined;
  const trimmed = code.trim();
  if (!trimmed) return undefined;
  return normalizeSalonCode(trimmed) || trimmed;
}

/**
 * Construit l'URL d'action d'un e-mail en fonction du type de route et de la plateforme cible.
 */
export function buildEmailActionUrl(
  routeType: EmailRouteType,
  params: EmailActionUrlParams = {},
  targetPlatform: UserPlatform = "web",
  origin?: string
): string {
  const base = cleanOrigin(origin);
  const code = normalizeCode(params.code);
  const pin = params.pin ? params.pin.trim() : undefined;
  const email = normalizeEmail(params.email);
  const challengeId = params.challengeId ? params.challengeId.trim() : undefined;
  const inviteToken = params.inviteToken ? params.inviteToken.trim() : undefined;
  const token = params.token ? params.token.trim() : undefined;
  const tab = params.tab ? params.tab.trim() : undefined;

  if (targetPlatform === "mobile") {
    switch (routeType) {
      case "home":
        return `${base}/app/home`;

      case "room": {
        if (!code) {
          return appendQuery(`${base}/app/duels`, { pin, email });
        }
        return appendQuery(`${base}/app/r/${encodeURIComponent(code)}`, { pin, email });
      }

      case "duel_challenge": {
        if (challengeId) {
          return appendQuery(`${base}/app/duels/${encodeURIComponent(challengeId)}`, {
            code,
            pin,
            email,
          });
        }
        if (code) {
          return appendQuery(`${base}/app/r/${encodeURIComponent(code)}`, {
            pin,
            email,
          });
        }
        return appendQuery(`${base}/app/duels`, { pin, email });
      }

      case "duel_invite": {
        const path = code
          ? `${base}/app/r/${encodeURIComponent(code)}`
          : `${base}/app/duels`;
        return appendQuery(path, {
          duelInviteToken: inviteToken,
          email,
          pin,
        });
      }

      case "duels":
        return appendQuery(`${base}/app/duels`, { code, pin, email });

      case "reset_password":
        return appendQuery(`${base}/app/reset-password`, { token });

      case "account":
        return `${base}/app/account`;

      case "subscription":
        return `${base}/app/subscription`;

      case "leaderboard":
        return `${base}/app/leaderboard`;

      case "friends":
        return appendQuery(`${base}/app/friends`, { tab: tab || "received" });
    }
  }

  // Mode Web classique (https://rowerrace.com/...)
  switch (routeType) {
    case "home":
    case "account":
    case "subscription":
    case "leaderboard":
    case "duels":
      return base;

    case "room": {
      if (!code) return base;
      return appendQuery(`${base}/r/${encodeURIComponent(code)}`, { email });
    }

    case "duel_challenge": {
      const path = code ? `${base}/r/${encodeURIComponent(code)}` : base;
      return appendQuery(path, {
        duelChallenge: challengeId,
        email,
      });
    }

    case "duel_invite": {
      const path = code ? `${base}/r/${encodeURIComponent(code)}` : base;
      return appendQuery(path, {
        duelInviteToken: inviteToken,
        email,
      });
    }

    case "reset_password":
      return appendQuery(`${base}/reset-password`, { token });

    case "friends":
      return appendQuery(base, { friends: tab || "received" });
  }
}

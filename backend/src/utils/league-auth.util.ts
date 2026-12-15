import { Request } from "express";
import JwtService from "../services/jwt.service";
import userStore from "../services/user-store.service";
import { getLeagueByPoints, LeagueTier } from "./league.util";

export interface OptionalUserLeagueResult {
  userId: string | null;
  league: LeagueTier | null;
}

/**
 * Résout de manière optionnelle (sans rejeter les invités) l'utilisateur connecté et sa ligue.
 * Priorité : JWT Bearer > req.user > header x-user-id > query.userId.
 */
export async function resolveOptionalUserLeague(req: Request): Promise<OptionalUserLeagueResult> {
  let candidateId: string | null = null;

  const authHeader = req.headers.authorization;
  if (authHeader && authHeader.startsWith("Bearer ")) {
    const token = authHeader.slice(7).trim();
    if (token) {
      try {
        const check = JwtService.verify(token);
        if (check.valid && check.payload) {
          candidateId = String(check.payload.userId || check.payload.login || "").trim() || null;
        }
      } catch {
        // Ignorer un token invalide et traiter comme invité
      }
    }
  }

  if (!candidateId && (req as any).user) {
    candidateId = String((req as any).user.id || (req as any).user.userId || (req as any).user.login || "").trim() || null;
  }

  if (!candidateId && req.headers["x-user-id"]) {
    candidateId = String(req.headers["x-user-id"]).trim() || null;
  }

  if (!candidateId && req.query.userId && typeof req.query.userId === "string") {
    candidateId = req.query.userId.trim() || null;
  }

  if (!candidateId) {
    return { userId: null, league: null };
  }

  try {
    const user = await userStore.findUser(candidateId);
    if (!user) {
      return { userId: null, league: null };
    }
    const derived = getLeagueByPoints(Number(user.points || 0));
    return { userId: user.id, league: derived.tier };
  } catch {
    return { userId: null, league: null };
  }
}

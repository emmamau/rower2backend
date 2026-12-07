import { Request } from "express";
import { Op } from "sequelize";
import db from "../models";
import JwtService from "./jwt.service";
import userStore, { StoredUser } from "./user-store.service";
import { isEmmaAdminUser } from "./auth.service";
import { SUBSCRIPTION_TIERS, normalizeTier } from "../controllers/subscription.controller";

const Activities = db.activities;

export const getActField = (act: any, field: string): any => {
  if (!act) return undefined;
  return typeof act.get === "function" ? act.get(field) : act[field];
};

/**
 * Résout l'identifiant utilisateur depuis le jeton JWT (Authorization / x-access-token)
 * ou depuis les paramètres de requête / route (`userId`).
 */
export const resolveRequestUserId = (req: Request): string | null => {
  const authHeader = req.headers?.authorization;
  let token = authHeader && authHeader.startsWith("Bearer ")
    ? authHeader.slice(7).trim()
    : null;

  if (!token && req.headers?.["x-access-token"]) {
    token = String(req.headers["x-access-token"]).trim();
  }

  if (token) {
    const verification = JwtService.verify(token);
    if (verification.valid && verification.payload?.userId) {
      return String(verification.payload.userId).trim();
    }
  }

  const paramId = req.params?.userId || req.query?.userId;
  const cleanParam = String(paramId || "").trim();
  return cleanParam || null;
};

export interface UserHistoryResult {
  user: StoredUser | null;
  userIds: string[];
  isSubscriber: boolean;
  subscriptionTier: string;
  historyDaysLimit: number | null;
  totalRacesAvailable: number;
  olderRacesLocked: number;
  activities: any[];
}

/**
 * Récupère toutes les courses/activités effectivement ramées par un utilisateur
 * (distance nette > 0, hors bots, hors inscriptions 'waiting' sans départ),
 * en fusionnant base SQL + cache mémoire et en appliquant la limite de son offre
 * (10 jours pour Gratuit/Découverte, illimité pour Compétiteur / Club Élite).
 */
export const getUserParticipatedActivities = async (rawUserId: string): Promise<UserHistoryResult> => {
  const cleanId = String(rawUserId || "").trim();
  const normalizedLower = cleanId.toLowerCase();
  if (!cleanId || normalizedLower === "anonymous" || normalizedLower === "guest") {
    return {
      user: null,
      userIds: [],
      isSubscriber: false,
      subscriptionTier: "free",
      historyDaysLimit: SUBSCRIPTION_TIERS.free.historyDays,
      totalRacesAvailable: 0,
      olderRacesLocked: 0,
      activities: [],
    };
  }

  let user: StoredUser | null = null;
  try {
    user = await userStore.findUser(cleanId);
  } catch {
    user = null;
  }

  const isEmma = isEmmaAdminUser(user?.id || cleanId, user?.name || "");
  const resolvedTier = normalizeTier(user || "free") || "free";
  const isPaidTier = resolvedTier !== "free" && resolvedTier !== "none" && Boolean(resolvedTier);
  const isSubscriber = Boolean(isEmma || user?.isAdmin || (isPaidTier && (user?.isSubscriber ?? true)));

  const tierCfg = SUBSCRIPTION_TIERS[resolvedTier] || SUBSCRIPTION_TIERS.free;
  const historyDaysLimit: number | null = isSubscriber ? null : (tierCfg.historyDays ?? 10);

  const idSet = new Set<string>([cleanId]);
  if (user?.id) idSet.add(String(user.id).trim());
  if (user?.login) idSet.add(String(user.login).trim());
  if (user?.watchUserId) {
    const cleanWatchId = String(user.watchUserId).trim();
    if (cleanWatchId) {
      const watchOwner = await userStore.findUserByLoginOrId(cleanWatchId);
      const belongsToOther = Boolean(
        watchOwner &&
        user &&
        watchOwner.id !== user.id &&
        (watchOwner.login || "").toLowerCase() !== (user.login || "").toLowerCase()
      );
      if (!belongsToOther) {
        idSet.add(cleanWatchId);
      }
    }
  }
  const userIds = Array.from(idSet).filter(Boolean);

  let dbActivities: any[] = [];
  try {
    dbActivities = await Activities.findAll({
      where: {
        userId: { [Op.in]: userIds },
        isBot: false,
        netDistance: { [Op.gt]: 0 },
        status: { [Op.ne]: "waiting" },
      },
      order: [["createdAt", "DESC"]],
    });
  } catch {
    dbActivities = [];
  }

  const memActivities = userStore
    .findActivitiesForUser(cleanId, userIds)
    .filter((act) => {
      if (getActField(act, "isBot")) return false;
      const dist = Number(getActField(act, "netDistance")) || 0;
      if (dist <= 0) return false;
      const status = String(getActField(act, "status") || "").toLowerCase();
      return status !== "waiting";
    });

  // Fusionner et dédupliquer (priorité aux enregistrements DB qui ont les champs complets)
  const byKey = new Map<string, any>();
  for (const act of dbActivities) {
    const key = String(getActField(act, "id") || `${getActField(act, "activityId")}_${getActField(act, "userId")}`);
    if (key) byKey.set(key, act);
  }
  for (const act of memActivities) {
    const key = String(getActField(act, "id") || `${getActField(act, "activityId")}_${getActField(act, "userId")}`);
    if (key && !byKey.has(key)) {
      byKey.set(key, act);
    }
  }

  const mergedActivities = Array.from(byKey.values()).sort((a, b) => {
    const ta = new Date(getActField(a, "createdAt") || getActField(a, "updatedAt") || 0).getTime();
    const tb = new Date(getActField(b, "createdAt") || getActField(b, "updatedAt") || 0).getTime();
    return tb - ta;
  });

  const totalRacesAvailable = mergedActivities.length;
  let filteredActivities = mergedActivities;
  let olderRacesLocked = 0;

  if (historyDaysLimit !== null) {
    const cutoff = new Date(Date.now() - historyDaysLimit * 24 * 60 * 60 * 1000);
    filteredActivities = mergedActivities.filter((act) => {
      const d = new Date(getActField(act, "createdAt") || getActField(act, "updatedAt") || Date.now());
      return d >= cutoff;
    });
    olderRacesLocked = totalRacesAvailable - filteredActivities.length;
  }

  return {
    user,
    userIds,
    isSubscriber,
    subscriptionTier: user?.subscriptionTier || (isSubscriber ? "competitor" : "free"),
    historyDaysLimit,
    totalRacesAvailable,
    olderRacesLocked,
    activities: filteredActivities,
  };
};

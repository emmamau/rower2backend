import { Request, Response } from "express";
import { Op } from "sequelize";
import db from "../models";
import config from "../config";
import raceManager, { RaceState, RaceManager } from "../services/race-manager.service";
import { isEmmaAdminUser } from "../services/auth.service";
import { SUBSCRIPTION_TIERS } from "./subscription.controller";
import subscriptionPlanService from "../services/subscription-plan.service";
import userStore from "../services/user-store.service";
import { IpGeoService } from "../services/ip-geo.service";
import { generateRealisticBotPace, calculateBotPhysics, getLeagueByPoints, calculateRacePoints } from "../utils/league.util";
import pairingService from "../services/pairing.service";
import socketGateway from "../websocket/socket.gateway";
import platformSettingsService from "../services/platform-settings.service";
import { resolveRequestUserId, getUserParticipatedActivities, getActField } from "../services/user-history.service";

const Activities = db.activities;
const Races = db.races;
const Users = db.users;

/**
 * Course publique unique, pilotée par le RaceManager (source de vérité) :
 * - Lobby (compte à rebours 15 min) -> RUNNING dès qu'au moins un joueur humain est inscrit.
 * - Durée maximale de 55 minutes : à l'échéance la partie se termine automatiquement et le classement
 *   est établi selon la distance parcourue pour ceux qui n'ont pas franchi la ligne.
 * - Si tous les joueurs humains ont abandonné (il ne reste que des bots), la partie se termine et un
 *   nouveau lobby public est ouvert avec son compte à rebours.
 * Les contrôleurs HTTP (montre, web) lisent et alimentent cette même course, il n'existe plus de second
 * cycle de vie concurrent côté base de données.
 */
export async function ensurePublicRaceRow(state: RaceState): Promise<any> {
  try {
    let row = await Races.findByPk(state.id);
    if (!row) {
      row = await Races.create({
        id: state.id,
        title: state.title,
        targetDistance: state.targetDistance,
        startTime: state.startedAt || state.lobbyEndsAt,
        intervalMinutes: config.raceIntervalMinutes || 15,
        maxDurationMinutes: state.maxDurationMinutes || 55,
        status: state.status === "RUNNING" ? "in_progress" : "waiting",
        totalParticipants: 0,
      });
    }
    return row;
  } catch (err) {
    return {
      id: state.id,
      title: state.title,
      targetDistance: state.targetDistance,
      startTime: state.startedAt || state.lobbyEndsAt,
      intervalMinutes: config.raceIntervalMinutes || 15,
      maxDurationMinutes: state.maxDurationMinutes || 55,
      status: state.status === "RUNNING" ? "in_progress" : "waiting",
      totalParticipants: 0,
      update: async () => {},
      toJSON: () => ({ id: state.id })
    };
  }
}

export async function getOrCreateCurrentRace(): Promise<any> {
  const state = await raceManager.tickPublicRace();
  return ensurePublicRaceRow(state);
}

export function formatMinSec(totalSeconds: number): string {
  const s = Math.max(0, Math.floor(totalSeconds));
  return `${Math.floor(s / 60)}m ${s % 60}s`;
}

export function formatRaceStateResponse(race: RaceState, now: Date = new Date()): any {
  const timing = raceManager.getRaceTiming(race, now);
  const isPostRacePause = Boolean(race.pauseEndsAt && race.pauseEndsAt.getTime() > now.getTime());
  const pauseRemaining = isPostRacePause
    ? Math.max(0, Math.ceil((race.pauseEndsAt!.getTime() - now.getTime()) / 1000))
    : 0;

  const apiStatus = isPostRacePause ? "post_race_pause" : mapStateToApiStatus(race.status);

  return {
    race: {
      id: race.id,
      code: race.code,
      pinCode: race.pinCode,
      type: race.type,
      title: race.title,
      targetDistance: race.targetDistance,
      startTime: (race.startedAt || race.lobbyEndsAt).toISOString(),
      startAtServerMs: timing.startAtServerMs,
      serverNowMs: timing.serverNowMs,
      maxDurationMinutes: race.maxDurationMinutes || 55,
      hasBots: Boolean(race.hasBots),
      internalStatus: race.status,
      status: apiStatus,
      totalParticipants: race.totalParticipants || (race.participants ? race.participants.size : 0),
    },
    timing,
    startAtServerMs: timing.startAtServerMs,
    serverNowMs: timing.serverNowMs,
    secondsRemaining: isPostRacePause ? pauseRemaining : timing.secondsUntilStart,
    remainingSeconds: isPostRacePause ? pauseRemaining : timing.remainingSeconds,
    elapsedSeconds: timing.elapsedSeconds,
    maxDurationSeconds: timing.maxDurationSeconds,
    formattedCountdown: formatMinSec(
      isPostRacePause
        ? pauseRemaining
        : (race.status === "RUNNING" ? timing.remainingSeconds : timing.secondsUntilStart)
    ),
    status: apiStatus,
    pinCode: race.pinCode,
    isPostRacePause,
    pauseRemainingSeconds: pauseRemaining,
  };
}

function mapStateToApiStatus(status: RaceState["status"]): string {
  if (status === "RUNNING") return "in_progress";
  if (status === "COMPLETED") return "finished";
  if (status === "ABANDONED") return "cancelled";
  return "waiting";
}

/**
 * Payload commun (web + montre) décrivant la course publique courante, avec le compte à rebours
 * de départ et le temps restant de la partie.
 */
export async function buildPublicRacePayload(): Promise<any> {
  const state = await raceManager.tickPublicRace();
  if (!state) {
    return {
      success: true,
      isSuspended: true,
      isEnabled: false,
      message: "Les courses publiques sont temporairement suspendues",
      race: null,
      secondsRemaining: 0,
      remainingSeconds: 0,
      elapsedSeconds: 0,
      totalParticipants: 0,
      status: "suspended",
      isRaceInProgress: false,
    };
  }
  const row = await ensurePublicRaceRow(state);
  const timing = raceManager.getRaceTiming(state);

  const isPostRacePause = Boolean(state.pauseEndsAt && state.pauseEndsAt.getTime() > Date.now());
  const pauseRemaining = isPostRacePause
    ? Math.max(0, Math.ceil((state.pauseEndsAt!.getTime() - Date.now()) / 1000))
    : 0;

  const apiStatus = isPostRacePause ? "post_race_pause" : mapStateToApiStatus(state.status);

  let count = 0;
  try {
    count = await Activities.count({
      where: { activityId: state.id, status: { [Op.ne]: "abandoned" } },
    });
    await row.update({ totalParticipants: count });
  } catch {
    // Non-blocking fallback when DB offline
  }
  const rawParts = state.participants
    ? Array.from(state.participants.values()).filter((p: any) => !p.hasLeft && p.status !== "abandoned")
    : [];
  const usedPublicLanes = new Set<number>();
  const participantsList = rawParts.map((p: any) => {
    const isBot = Boolean(p.isBot) || String(p.userId || "").startsWith("bot_");
    const isPaired = !isBot && Boolean(
      p.isPaired ||
      p.deviceToken ||
      pairingService.isParticipantPaired({ userId: p.userId, deviceToken: p.deviceToken, deviceId: p.deviceId })
    );
    let safeLane = Number(p.lane) || 0;
    if (safeLane <= 0 || usedPublicLanes.has(safeLane)) {
      safeLane = 1;
      while (usedPublicLanes.has(safeLane)) {
        safeLane++;
      }
      p.lane = safeLane;
    }
    usedPublicLanes.add(safeLane);
    return {
      ...p,
      lane: safeLane,
      isBot,
      isPaired,
    };
  });
  count = Math.max(count, participantsList.length);

  const plainRow = typeof row.toJSON === "function" ? row.toJSON() : row;
  const race = {
    ...plainRow,
    id: state.id,
    type: state.type,
    title: state.title,
    pinCode: state.pinCode,
    targetDistance: state.targetDistance,
    startTime: (state.startedAt || state.lobbyEndsAt).toISOString(),
    startAtServerMs: timing.startAtServerMs,
    serverNowMs: timing.serverNowMs,
    maxDurationMinutes: state.maxDurationMinutes || 55,
    hasBots: Boolean(state.hasBots),
    internalStatus: state.status,
    status: apiStatus,
    totalParticipants: count,
    participants: participantsList,
    overtakeThresholdM: raceManager.overtakeThresholdM,
    inactivityAbandonSec: Math.round(raceManager.getInactivityAbandonMs(state) / 1000),
  };

  return {
    race,
    startAtServerMs: timing.startAtServerMs,
    serverNowMs: timing.serverNowMs,
    overtakeThresholdM: raceManager.overtakeThresholdM,
    inactivityAbandonSec: Math.round(raceManager.getInactivityAbandonMs(state) / 1000),
    secondsRemaining: isPostRacePause ? pauseRemaining : timing.secondsUntilStart,
    remainingSeconds: isPostRacePause ? pauseRemaining : timing.remainingSeconds,
    elapsedSeconds: timing.elapsedSeconds,
    maxDurationSeconds: timing.maxDurationSeconds,
    formattedCountdown: formatMinSec(isPostRacePause ? pauseRemaining : (state.status === "RUNNING" ? timing.remainingSeconds : timing.secondsUntilStart)),
    totalParticipants: count,
    status: apiStatus,
    pinCode: state.pinCode,
    isPostRacePause,
    pauseRemainingSeconds: pauseRemaining,
  };
}

/**
 * GET /api/race/next
 */
export const getNextRace = async (_req: Request, res: Response): Promise<void> => {
  try {
    res.status(200).json(await buildPublicRacePayload());
  } catch (err: unknown) {
    const message = err instanceof Error ? err.message : String(err);
    res.status(500).json({ message: "Erreur récupération prochaine course: " + message });
  }
};

/**
 * POST /api/race/join
 * Quand un joueur se connecte :
 * - Si une course est déjà "in_progress", il peut soit :
 *     * action="join_late" : rejoindre la course en cours et partir après le départ
 *     * action="wait_next" : attendre la fin de la course pour prendre le prochain départ
 *     * action="solo" : ramer en solo
 */
export const joinRace = async (req: Request, res: Response): Promise<void> => {
  try {
    const { userId: rawUserId = "anonymous", userName: rawUserName, action = "join", deviceId: rawDeviceId, deviceToken: bodyDeviceToken } = req.body || {};
    const authHeader = String(req.headers.authorization || "");
    const bearerToken = authHeader.startsWith("Bearer ") ? authHeader.slice(7).trim() : "";
    const headerToken = req.headers["x-device-token"] ? String(req.headers["x-device-token"]).trim() : "";
    const rawToken = bodyDeviceToken ? String(bodyDeviceToken).trim() : (bearerToken || headerToken);

    const state = await raceManager.tickPublicRace();
    const now = new Date();
    const isRunning = state.status === "RUNNING";
    const timing = raceManager.getRaceTiming(state, now);

    // Résolution automatique de l'identité canonique (lien montre appairée <-> compte utilisateur)
    const identity = await pairingService.resolvePairedIdentity({
      userId: rawUserId,
      userName: rawUserName,
      deviceToken: rawToken,
      deviceId: rawDeviceId,
    });
    const userId = identity.userId;
    const cleanUserName = identity.userName;
    const deviceId = identity.deviceId || rawDeviceId;
    const deviceToken = identity.deviceToken || rawToken;

    if (state.pauseEndsAt && state.pauseEndsAt.getTime() > now.getTime()) {
      const pauseRemaining = Math.max(0, Math.ceil((state.pauseEndsAt.getTime() - now.getTime()) / 1000));
      raceManager.enqueuePendingNextPublicParticipant(userId, cleanUserName, deviceId, deviceToken, identity.isPaired);
      try {
        socketGateway.broadcast("race:public_participant_joined", {
          raceId: state.id,
          type: "public",
          isPublicRace: true,
          action: "wait_next",
          status: "PAUSE",
          targetDistance: state.targetDistance || 2000,
          startAtServerMs: state.pauseEndsAt.getTime(),
          secondsRemaining: pauseRemaining,
          userId,
          userName: cleanUserName,
          deviceId,
          deviceToken: deviceToken || undefined,
          isPaired: identity.isPaired,
        });
      } catch {}
      res.status(200).json({
        success: true,
        action: "wait_next",
        userId,
        userName: cleanUserName,
        isPaired: identity.isPaired,
        isPostRacePause: true,
        pauseRemainingSeconds: pauseRemaining,
        secondsRemaining: pauseRemaining,
        formattedCountdown: formatMinSec(pauseRemaining),
        message: `Pause d'après-course en cours (2 minutes). Prochaine épreuve dans ${pauseRemaining}s.`,
      });
      return;
    }

    if (isRunning && action === "wait_next") {
      // La prochaine partie publique démarre après la fin de celle-ci ; on pré-inscrit le joueur et on indique le temps restant
      const nextWaitSec = timing.remainingSeconds + (config.raceIntervalMinutes || 15) * 60;
      raceManager.enqueuePendingNextPublicParticipant(userId, cleanUserName, deviceId, deviceToken, identity.isPaired);
      try {
        socketGateway.broadcast("race:public_participant_joined", {
          raceId: state.id,
          type: "public",
          isPublicRace: true,
          action: "wait_next",
          status: state.status,
          targetDistance: state.targetDistance || 2000,
          startAtServerMs: timing.startAtServerMs,
          secondsRemaining: nextWaitSec,
          userId,
          userName: cleanUserName,
          deviceId,
          deviceToken: deviceToken || undefined,
          isPaired: identity.isPaired,
        });
      } catch {}
      res.status(200).json({
        success: true,
        action: "wait_next",
        userId,
        userName: cleanUserName,
        isPaired: identity.isPaired,
        currentRaceRunning: true,
        remainingSeconds: timing.remainingSeconds,
        secondsRemaining: nextWaitSec,
        formattedCountdown: formatMinSec(nextWaitSec),
        message: "En attente de la fin de la partie en cours.",
      });
      return;
    }

    const actualRaceId = state.id;
    const compositeId = `${actualRaceId}_${userId}`;

    // Vérifier si ce joueur (ou cette même montre physique) est déjà engagé sur la course publique courante
    const existingEngagement = raceManager.verifyPlayerEngaged(state, {
      userId,
      rawUserId,
      deviceToken,
      deviceId,
      userName: cleanUserName,
    });

    // Dès que la course publique est lancée (RUNNING), aucun nouveau joueur non engagé ne peut rejoindre la course en cours :
    // si l'action est "join" (depuis le menu "Course publique" de la montre), pré-inscrire automatiquement pour la prochaine course publique.
    if (isRunning && !existingEngagement.engaged) {
      if (action === "join") {
        const nextWaitSec = timing.remainingSeconds + (config.raceIntervalMinutes || 15) * 60;
        raceManager.enqueuePendingNextPublicParticipant(userId, cleanUserName, deviceId, deviceToken, identity.isPaired);
        try {
          socketGateway.broadcast("race:public_participant_joined", {
            raceId: state.id,
            type: "public",
            isPublicRace: true,
            action: "wait_next",
            status: state.status,
            targetDistance: state.targetDistance || 2000,
            startAtServerMs: timing.startAtServerMs,
            secondsRemaining: nextWaitSec,
            userId,
            userName: cleanUserName,
            deviceId,
            deviceToken: deviceToken || undefined,
            isPaired: identity.isPaired,
          });
        } catch {}
        res.status(200).json({
          success: true,
          action: "wait_next",
          userId,
          userName: cleanUserName,
          isPaired: identity.isPaired,
          deviceToken: deviceToken || undefined,
          currentRaceRunning: true,
          remainingSeconds: timing.remainingSeconds,
          secondsRemaining: nextWaitSec,
          formattedCountdown: formatMinSec(nextWaitSec),
          message: "Course en cours. Pré-inscrit pour le prochain départ.",
        });
        return;
      }
      res.status(409).json({
        success: false,
        error: "La course publique est déjà en cours. Les inscriptions sont fermées.",
        message: "La course publique est déjà en cours. Les inscriptions sont fermées.",
      });
      return;
    }

    const maxAllowed = raceManager.getEffectiveMaxHumanParticipants(state);
    let currentCount = raceManager.getEngagedHumanCount(state);
    try {
      const dbCount = await Activities.count({
        where: { activityId: actualRaceId, status: { [Op.ne]: "abandoned" }, isBot: false },
      });
      currentCount = Math.max(currentCount, dbCount);
    } catch {}

    let existingActivity: any = null;
    try {
      existingActivity = await Activities.findByPk(compositeId);
    } catch {}
    if (!existingActivity) {
      existingActivity = userStore.findActivityById(compositeId);
    }

    const isAlreadyRegistered = Boolean(existingEngagement.engaged || (existingActivity && existingActivity.status !== "abandoned"));

    if (currentCount >= maxAllowed && !isAlreadyRegistered) {
      res.status(409).json({
        success: false,
        error: `La course publique est complète (${maxAllowed} participants maximum).`,
        message: `La course publique est complète (${maxAllowed} participants maximum).`,
      });
      return;
    }

    // Dédoublonnage et enregistrement dans le gestionnaire de course (avec contrôle strict du plafond admin)
    if (!isRunning && (state.status === "LOBBY" || state.status === "COUNTDOWN")) {
      const accepted = raceManager.notifyPlayerJoinedPublic(userId, cleanUserName, deviceId, deviceToken, identity.isPaired);
      if (!accepted && !isAlreadyRegistered) {
        res.status(409).json({
          success: false,
          error: `La course publique est complète (${maxAllowed} participants maximum).`,
          message: `La course publique est complète (${maxAllowed} participants maximum).`,
        });
        return;
      }
    }

    // Garantir une ligne d'eau strictement unique pour ce participant (jamais de fallback aveugle sur 1)
    const assignedLane = raceManager.ensurePublicParticipantLane(
      userId,
      cleanUserName,
      deviceId,
      deviceToken,
      identity.isPaired,
      state
    );

    // Le statut de départ : en attente si en LOBBY/COUNTDOWN, ou in_progress si reconnexion d'un joueur déjà engagé
    const playerStatus = isRunning ? "in_progress" : "waiting";

    let activity = existingActivity;
    if (!activity) {
      const user = await userStore.findUser(String(userId));
      const country = user?.country || user?.pays || (await IpGeoService.resolveCountryFromRequest(req));
      const finalName = cleanUserName || user?.name || `Racer_${String(userId).slice(-4)}`;
      const actRecord = {
        id: compositeId,
        activityId: actualRaceId,
        userId,
        userName: finalName,
        lane: assignedLane,
        country,
        raceMode: "race",
        targetDistance: state.targetDistance || 10000,
        status: playerStatus,
        initialDistance: 0,
        currentDistance: 0,
        netDistance: 0,
        progressPercent: 0,
        lastStrokeRate: 0,
        lastStrokeCount: 0,
        lastPower: 0,
        lastPace: 0,
        lastHeartRate: 0,
        lastResistance: 1,
        avgPower: 0,
        avgPace: 0,
        avgStrokeRate: 0,
        totalStrokes: 0,
        totalEnergy: 0,
        elapsedTime: 0,
        avgSpeedKmh: 0,
        isBot: false,
      };
      userStore.recordActivity(actRecord);

      try {
        activity = await Activities.create(actRecord as any);
      } catch {
        activity = {
          ...actRecord,
          update: async () => {},
          toJSON: () => ({ id: compositeId, userId, userName: finalName, status: playerStatus })
        };
      }
    } else {
      const finalName = cleanUserName || activity.userName || activity.get?.("userName");
      userStore.recordActivity({
        ...(typeof activity.toJSON === "function" ? activity.toJSON() : activity),
        id: compositeId,
        activityId: actualRaceId,
        userId,
        userName: finalName,
        lane: assignedLane,
        status: playerStatus,
      });
      try {
        await activity.update({
          status: playerStatus,
          userName: finalName,
        });
      } catch {}
    }

    // Diffuser immédiatement la liste des kayaks mise à jour (mémoire + DB) aux clients web via WebSocket
    try {
      const rows = await raceManager.getMergedRaceActivities(actualRaceId);
      const activeRows = rows.filter((r: any) => {
        const st = typeof r.get === "function" ? r.get("status") : r.status;
        return st !== "abandoned";
      });
      if (activeRows.length > 0) {
        const sorted = RaceManager.sortRanking(activeRows as any);
        socketGateway.broadcastLeaderboard(actualRaceId, RaceManager.toLiveMetrics(sorted, state));
      }
    } catch {}

    // Notifier instantanément le front web/mobile de l'engagement du kayak sur la course publique
    try {
      socketGateway.broadcast("race:public_participant_joined", {
        raceId: actualRaceId,
        type: "public",
        isPublicRace: true,
        action: "join",
        status: state.status,
        targetDistance: state.targetDistance || 2000,
        startAtServerMs: timing.startAtServerMs,
        secondsRemaining: timing.secondsUntilStart,
        userId,
        userName: cleanUserName,
        lane: assignedLane,
        deviceId,
        deviceToken: deviceToken || undefined,
        isPaired: identity.isPaired,
      });
    } catch {}

    // Inscrire/actualiser l'utilisateur sans données personnelles (uniquement comptes enregistrés permanents, pas d'invité anonyme)
    try {
      const isGuest = !userId || userId === "anonymous" || userId.startsWith("guest_") || userId.startsWith("usr_");
      if (!isGuest) {
        const user = await Users.findByPk(userId);
        if (!user) {
          await Users.create({
            id: userId,
            name: cleanUserName || `Racer_${String(userId).slice(-4)}`,
            totalRaces: 0,
            totalWins: 0,
            podiums: 0,
          });
        }
      }
    } catch {}

    const payload = await buildPublicRacePayload();
    res.status(200).json({
      success: true,
      raceId: actualRaceId,
      userId,
      userName: cleanUserName,
      lane: assignedLane,
      entryAuthorized: true,
      isPaired: identity.isPaired,
      deviceToken: deviceToken || undefined,
      race: payload.race,
      isRaceInProgress: isRunning,
      secondsRemaining: payload.secondsRemaining,
      remainingSeconds: payload.remainingSeconds,
      elapsedSeconds: payload.elapsedSeconds,
      totalParticipants: payload.totalParticipants,
      activity,
    });
  } catch (err: unknown) {
    const message = err instanceof Error ? err.message : String(err);
    res.status(500).json({ message: "Erreur inscription course: " + message });
  }
};

/**
 * GET /api/race/history
 * Visualiser les résultats des précédentes courses auxquelles l'utilisateur a participé,
 * dans les limites de l'offre qu'il a souscrite (10 jours pour Gratuit, illimité pour Abonnés).
 */
export const getRaceHistory = async (req: Request, res: Response): Promise<void> => {
  try {
    const userId = resolveRequestUserId(req);
    if (!userId) {
      res.status(200).json([]);
      return;
    }

    const history = await getUserParticipatedActivities(userId);
    if (history.activities.length === 0) {
      res.status(200).json([]);
      return;
    }

    const seenRaceIds = new Set<string>();
    const orderedUserActivities: any[] = [];
    for (const act of history.activities) {
      const rid = String(getActField(act, "activityId") || "").trim();
      if (!rid || seenRaceIds.has(rid)) continue;
      seenRaceIds.add(rid);
      orderedUserActivities.push(act);
    }

    const raceIds = Array.from(seenRaceIds);
    const raceMap = new Map<string, any>();
    if (raceIds.length > 0) {
      try {
        const races = await Races.findAll({
          where: { id: { [Op.in]: raceIds } },
        });
        for (const r of races) {
          raceMap.set(String(r.get("id")), r);
        }
      } catch {}
    }

    const activitiesByRaceId = new Map<string, any[]>();
    if (raceIds.length > 0) {
      try {
        const allRaceActivities = await Activities.findAll({
          where: {
            activityId: { [Op.in]: raceIds },
            netDistance: { [Op.gt]: 0 },
          },
          order: [
            ["status", "ASC"], // finished avant abandoned
            ["netDistance", "DESC"],
            ["elapsedTime", "ASC"],
          ],
          attributes: ["activityId", "userId", "userName", "netDistance", "elapsedTime", "avgSpeedKmh", "status", "finalRank"],
        });
        for (const act of allRaceActivities) {
          const rid = String(act.get("activityId") || "");
          if (!rid) continue;
          let list = activitiesByRaceId.get(rid);
          if (!list) {
            list = [];
            activitiesByRaceId.set(rid, list);
          }
          list.push(act);
        }
      } catch {}
    }

    const result = orderedUserActivities.map((userAct) => {
      const rid = String(getActField(userAct, "activityId") || "");
      const existingRace = raceMap.get(rid);
      const raceMode = String(getActField(userAct, "raceMode") || "race");
      const race = existingRace || {
        id: rid,
        name: raceMode === "solo" ? "Entraînement Solo" : "Course",
        targetDistance: Number(getActField(userAct, "targetDistance")) || 2000,
        status: String(getActField(userAct, "status") || "finished"),
        startTime: getActField(userAct, "createdAt") || getActField(userAct, "updatedAt") || new Date(),
        raceMode,
      };
      const targetDistance = Number(
        typeof race.get === "function" ? race.get("targetDistance") : race.targetDistance
      ) || 0;
      const isTrueFinisher = (entry: any): boolean => {
        const status = String(getActField(entry, "status") || "").toLowerCase().trim();
        if (status !== "finished") return false;
        const dist = Number(getActField(entry, "netDistance")) || 0;
        return targetDistance <= 0 || Math.round(dist) >= targetDistance;
      };
      const dbPodium = activitiesByRaceId.get(rid);
      const sortedPodium = dbPodium && dbPodium.length > 0
        ? [...dbPodium].sort((a, b) => {
            const aFin = isTrueFinisher(a) ? 0 : 1;
            const bFin = isTrueFinisher(b) ? 0 : 1;
            if (aFin !== bFin) return aFin - bFin;
            if (aFin === 0) {
              const aTime = Number(getActField(a, "elapsedTime")) || Number.MAX_SAFE_INTEGER;
              const bTime = Number(getActField(b, "elapsedTime")) || Number.MAX_SAFE_INTEGER;
              if (aTime !== bTime) return aTime - bTime;
            }
            const aDist = Number(getActField(a, "netDistance")) || 0;
            const bDist = Number(getActField(b, "netDistance")) || 0;
            if (aDist !== bDist) return bDist - aDist;
            const aTime = Number(getActField(a, "elapsedTime")) || Number.MAX_SAFE_INTEGER;
            const bTime = Number(getActField(b, "elapsedTime")) || Number.MAX_SAFE_INTEGER;
            return aTime - bTime;
          }).slice(0, 3)
        : [userAct];
      const podium = sortedPodium;

      const userIsSimulated = Boolean(getActField(userAct, "isSimulated") ?? getActField(userAct, "is_simulated") ?? false);
      const userStatus = String(getActField(userAct, "status") || "finished");
      const userRawPts = getActField(userAct, "pointsEarned") ?? getActField(userAct, "points");
      const userParsedPts = Number(userRawPts);
      const userPointsEarned =
        userIsSimulated || userStatus === "abandoned" || userStatus === "dnf" || userStatus === "out_of_time"
          ? 0
          : (Number.isFinite(userParsedPts) && userParsedPts > 0 ? Math.round(userParsedPts) : 0);
      const userRawBreakdown = String(getActField(userAct, "pointsBreakdown") || "");
      const userPointsBreakdown = userIsSimulated
        ? (userRawBreakdown || "Mode Test (Rameur virtuel) - Hors classement")
        : (userRawBreakdown || undefined);

      return {
        race,
        podium,
        userActivity: {
          activityId: rid,
          userId: getActField(userAct, "userId"),
          userName: getActField(userAct, "userName"),
          netDistance: Number(getActField(userAct, "netDistance")) || 0,
          targetDistance: Number(getActField(userAct, "targetDistance")) || 0,
          elapsedTime: Number(getActField(userAct, "elapsedTime")) || 0,
          avgSpeedKmh: Number(getActField(userAct, "avgSpeedKmh")) || 0,
          status: userStatus,
          finalRank: getActField(userAct, "finalRank"),
          points: userPointsEarned,
          pointsEarned: userPointsEarned,
          pointsBreakdown: userPointsBreakdown,
          isSimulated: userIsSimulated,
          createdAt: getActField(userAct, "createdAt"),
        },
      };
    });

    res.status(200).json(result);
  } catch (err: unknown) {
    const message = err instanceof Error ? err.message : String(err);
    console.error("[getRaceHistory] Error querying DB, returning empty list:", message);
    res.status(200).json([]);
  }
};

/**
 * GET /api/races/:id/leaderboard ou GET /api/race/:id/leaderboard
 * Fournit le classement complet et détaillé d'une session passée
 * (position, pseudos, chronos, allure moyenne /500m, écarts, statut, ligue).
 */
export const getRaceLeaderboard = async (req: Request, res: Response): Promise<void> => {
  try {
    const { id } = req.params;
    const cleanId = String(id || "").trim();
    if (!cleanId) {
      res.status(400).json({ success: false, message: "Identifiant de course requis." });
      return;
    }

    let race: any = null;
    try {
      race = await Races.findByPk(cleanId);
    } catch {
      // Tolérance DB hors-ligne
    }

    let targetDistance = 2000;
    let raceInfo: any = null;

    if (race) {
      targetDistance = (race.get("targetDistance") as number) || 2000;
      raceInfo = {
        id: race.get("id"),
        title: race.get("title"),
        targetDistance,
        status: race.get("status"),
        startTime: race.get("startTime"),
        endedAt: race.get("endedAt"),
      };
    } else {
      const managed = raceManager.getRaceById(cleanId) || raceManager.findPrivateRace(cleanId);
      if (managed) {
        targetDistance = managed.targetDistance || 2000;
        raceInfo = {
          id: managed.id,
          title: managed.title,
          targetDistance,
          status: managed.status,
          startTime: managed.startedAt || managed.createdAt,
          endedAt: managed.endedAt,
        };
      }
    }

    let activities: any[] = [];
    const mergedActsMap = new Map<string, any>();
    const memActs = userStore.findActivitiesByRaceId(cleanId);
    for (const m of memActs) {
      const uid = String(typeof m.get === "function" ? m.get("userId") : m.userId);
      if (uid) mergedActsMap.set(uid, m);
    }
    try {
      const dbActs = await Activities.findAll({
        where: { activityId: cleanId },
      });
      for (const r of dbActs) {
        const uid = String(typeof r.get === "function" ? r.get("userId") : (r as any).userId);
        if (uid) {
          const mem = mergedActsMap.get(uid);
          const rDist = Number((typeof r.get === "function" ? r.get("netDistance") : (r as any).netDistance) || 0);
          const memDist = mem ? Number((typeof mem.get === "function" ? mem.get("netDistance") : mem.netDistance) || 0) : 0;
          if (!mem) {
            mergedActsMap.set(uid, r);
          } else {
            const primary = rDist >= memDist ? r : mem;
            const secondary = rDist >= memDist ? mem : r;
            const getFrom = (obj: any, field: string) => (typeof obj?.get === "function" ? obj.get(field) : obj?.[field]);
            const primaryPts = Number(getFrom(primary, "pointsEarned") ?? getFrom(primary, "points") ?? 0);
            const secondaryPts = Number(getFrom(secondary, "pointsEarned") ?? getFrom(secondary, "points") ?? 0);
            const mergedPts = primaryPts > 0 ? primaryPts : secondaryPts;
            const mergedBreakdown = getFrom(primary, "pointsBreakdown") || getFrom(secondary, "pointsBreakdown");
            const mergedSim = Boolean(
              getFrom(primary, "isSimulated") ?? getFrom(primary, "is_simulated") ??
              getFrom(secondary, "isSimulated") ?? getFrom(secondary, "is_simulated") ?? false
            );
            const mergedEntry: any = {
              get: (field: string) => {
                if (field === "pointsEarned" || field === "points") {
                  return mergedSim ? 0 : (mergedPts > 0 ? mergedPts : getFrom(primary, field));
                }
                if (field === "pointsBreakdown") return mergedBreakdown;
                if (field === "isSimulated" || field === "is_simulated") return mergedSim;
                const v = getFrom(primary, field);
                return v !== undefined && v !== null ? v : getFrom(secondary, field);
              },
            };
            mergedActsMap.set(uid, mergedEntry);
          }
        }
      }
    } catch {
      // Tolérance DB hors-ligne
    }
    activities = Array.from(mergedActsMap.values());

    const managedForParts = raceManager.getRaceById(cleanId) || raceManager.findPrivateRace(cleanId);
    const findManagedParticipant = (uid?: string) => {
      if (!uid || !managedForParts?.participants) return undefined;
      const direct = managedForParts.participants.get(uid);
      if (direct) return direct;
      const lower = String(uid).trim().toLowerCase();
      for (const [k, p] of managedForParts.participants.entries()) {
        if (k.toLowerCase() === lower || (p.userId && p.userId.toLowerCase() === lower)) {
          return p;
        }
      }
      return undefined;
    };
    if (managedForParts && managedForParts.participants) {
      if (managedForParts.type === "PRIVATE_INVITE") {
        activities = activities.filter((a: any) => {
          const uid = typeof a.get === "function" ? a.get("userId") : a.userId;
          const isBot = Boolean(typeof a.get === "function" ? a.get("isBot") : a.isBot) || String(uid || "").startsWith("bot_");
          if (isBot) return true;
          const dist = Number((typeof a.get === "function" ? a.get("netDistance") : a.netDistance) || 0);
          const power = Number((typeof a.get === "function" ? a.get("lastPower") : a.lastPower) || 0);
          const spm = Number((typeof a.get === "function" ? a.get("lastStrokeRate") : a.lastStrokeRate) || 0);
          const elapsed = Number((typeof a.get === "function" ? a.get("elapsedTime") : a.elapsedTime) || 0);
          const st = String((typeof a.get === "function" ? a.get("status") : a.status) || "");
          if (dist > 0 || power > 0 || spm > 0 || elapsed > 0 || st === "finished" || st === "in_progress") return true;
          const pInfo = findManagedParticipant(uid);
          if (pInfo && (pInfo.connectionState === "PENDING_PIN" || pInfo.pinValidated === false)) {
            return false;
          }
          return true;
        });
      }
      const existingLowerIds = new Set(
        activities.map((a: any) => String((typeof a.get === "function" ? a.get("userId") : a.userId) || "").toLowerCase())
      );
      for (const p of managedForParts.participants.values()) {
        const isBot = Boolean((p as any).isBot) || String(p.userId || "").startsWith("bot_");
        if (!isBot && managedForParts.type === "PRIVATE_INVITE" && (p.connectionState === "PENDING_PIN" || p.pinValidated === false)) {
          continue;
        }
        if (p.userId && !existingLowerIds.has(p.userId.toLowerCase())) {
          const fallbackObj: Record<string, any> = {
            id: `${cleanId}_${p.userId}`,
            activityId: cleanId,
            userId: p.userId,
            userName: p.userName || p.userId,
            country: p.country,
            lane: p.lane || 1,
            status: managedForParts.status === "RUNNING" ? "in_progress" : "waiting",
            netDistance: 0,
            currentDistance: 0,
            progressPercent: 0,
            lastPower: 0,
            lastStrokeRate: 0,
            lastPace: 0,
            avgPower: 0,
            avgPace: 0,
            avgStrokeRate: 0,
            elapsedTime: 0,
            isBot,
          };
          fallbackObj.get = (k: string) => fallbackObj[k];
          activities.push(fallbackObj);
          existingLowerIds.add(p.userId.toLowerCase());
        }
      }
    }

    if (!race && !raceInfo) {
      if (activities.length > 0) {
        const first = activities[0];
        targetDistance = (typeof first.get === "function" ? first.get("targetDistance") : first.targetDistance) || 2000;
        raceInfo = {
          id: cleanId,
          title: "Régate officielle",
          targetDistance,
          status: "finished",
          startTime: (typeof first.get === "function" ? first.get("date") : first.date) || new Date(),
        };
      } else {
        res.status(404).json({ success: false, message: "Course introuvable." });
        return;
      }
    }

    const nonAbandoned = activities.filter((a: any) => (typeof a.get === "function" ? a.get("status") : a.status) !== "abandoned");
    const abandoned = activities.filter((a: any) => (typeof a.get === "function" ? a.get("status") : a.status) === "abandoned");
    const sortedActive = RaceManager.sortRanking(nonAbandoned);
    const sortedAll = [...sortedActive, ...abandoned];

    const leaderRow = sortedActive[0] as any;
    const leaderTime = leaderRow && (typeof leaderRow.get === "function" ? leaderRow.get("status") : leaderRow.status) === "finished"
      ? (typeof leaderRow.get === "function" ? leaderRow.get("elapsedTime") : leaderRow.elapsedTime) || 0
      : null;
    const leaderDist = leaderRow ? (typeof leaderRow.get === "function" ? leaderRow.get("netDistance") : leaderRow.netDistance) || 0 : 0;

    const usedLeaderboardLanes = new Set<number>();
    const resolvedLeaderboardLanes: number[] = sortedAll.map((act: any) => {
      const uid = typeof act.get === "function" ? act.get("userId") : act.userId;
      const pInfo = findManagedParticipant(uid);
      const explicitLane = Number(pInfo?.lane) || Number(typeof act.get === "function" ? act.get("lane") : act.lane) || 0;
      if (explicitLane > 0 && !usedLeaderboardLanes.has(explicitLane)) {
        usedLeaderboardLanes.add(explicitLane);
        return explicitLane;
      }
      return 0;
    });
    let nextLeaderboardLane = 1;
    for (let i = 0; i < resolvedLeaderboardLanes.length; i++) {
      if (resolvedLeaderboardLanes[i] <= 0) {
        while (usedLeaderboardLanes.has(nextLeaderboardLane)) {
          nextLeaderboardLane++;
        }
        resolvedLeaderboardLanes[i] = nextLeaderboardLane;
        usedLeaderboardLanes.add(nextLeaderboardLane);
        nextLeaderboardLane++;
      }
    }

    const leaderboard = await Promise.all(
      sortedAll.map(async (act: any, idx: number) => {
        const getVal = (field: string) => (typeof act.get === "function" ? act.get(field) : act[field]);
        const status = getVal("status") || "in_progress";
        const isFinisher = status === "finished";
        const elapsed = Number(getVal("elapsedTime")) || 0;
        const dist = Number(getVal("netDistance")) || 0;
        const rank = Number(getVal("finalRank")) || (idx + 1);
        const isBot = Boolean(getVal("isBot"));
        const rawUserId = getVal("userId") || `athlete_${idx + 1}`;
        const participantInfo = findManagedParticipant(rawUserId);
        const userId = participantInfo?.userId || rawUserId;
        const storedUser = !isBot ? await userStore.findUser(userId) : null;
        const userName = storedUser ? storedUser.login : (participantInfo?.userName || getVal("userName") || userId);
        const isPaired = !isBot && Boolean(
          getVal("isPaired") ||
          participantInfo?.isPaired ||
          participantInfo?.deviceToken ||
          pairingService.isParticipantPaired({ userId, deviceId: getVal("deviceId") || participantInfo?.deviceId, deviceToken: getVal("deviceToken") || participantInfo?.deviceToken }) ||
          Boolean(storedUser)
        );

        // Allure moyenne /500m sécurisée
        let rawPace = Number(getVal("avgPaceSec") ?? getVal("avgPace") ?? getVal("lastPace") ?? 0);
        if (!Number.isFinite(rawPace) || rawPace < 0 || rawPace > 3600) {
          rawPace = 0;
        }
        if (!rawPace && dist > 0 && elapsed > 0) {
          rawPace = Math.round((elapsed / dist) * 500);
        }
        if (!Number.isFinite(rawPace) || rawPace < 0 || rawPace > 3600) {
          rawPace = 0;
        }
        const paceM = Math.floor(rawPace / 60);
        const paceS = Math.floor(rawPace % 60);
        const formattedPace = rawPace > 0 ? `${paceM}'${paceS.toString().padStart(2, "0")}"` : "--:--";

        // Chrono mm:ss sécurisé
        const mins = Number.isFinite(elapsed) && elapsed >= 0 ? Math.floor(elapsed / 60) : 0;
        const secs = Number.isFinite(elapsed) && elapsed >= 0 ? Math.floor(elapsed % 60) : 0;
        const chrono = `${mins.toString().padStart(2, "0")}:${secs.toString().padStart(2, "0")}`;

        // Calcul de l'écart (gap)
        let gap = "--";
        if (status === "abandoned") {
          gap = "Abandon";
        } else if (status === "out_of_time" || status === "dnf") {
          gap = "DNF";
        } else if (idx === 0) {
          gap = isFinisher ? "Vainqueur" : (sortedActive.length > 0 ? "Leader" : "Non classé");
        } else if (isFinisher && Number.isFinite(leaderTime) && leaderTime !== null) {
          const deltaSec = Math.max(0, elapsed - Number(leaderTime));
          const m = Math.floor(deltaSec / 60);
          const s = Math.floor(deltaSec % 60);
          gap = `+${m > 0 ? `${m}m ` : ""}${s.toString().padStart(2, "0")}s`;
        } else if (Number.isFinite(leaderDist) && leaderDist > dist) {
          const deltaM = Math.round(leaderDist - dist);
          gap = `-${deltaM}m`;
        }

        // Ligue du joueur
        let league = null;
        if (!isBot) {
          const pts = storedUser ? storedUser.points || 0 : 0;
          league = getLeagueByPoints(pts);
        }

        const kayak = storedUser?.kayakCustomization || participantInfo?.kayak;

        const isSimulated = Boolean(getVal("isSimulated") ?? getVal("is_simulated") ?? false);

        // Points attribués pour la course (0 si abandon, DNF ou mode Test simulé)
        const rawPoints = getVal("pointsEarned") !== undefined && getVal("pointsEarned") !== null
          ? getVal("pointsEarned")
          : getVal("points");
        const rawBreakdown = String(getVal("pointsBreakdown") || "");
        let earnedPoints = (isSimulated || status === "abandoned" || status === "out_of_time" || status === "dnf")
          ? 0
          : (rawPoints !== undefined && rawPoints !== null ? Number(rawPoints) : calculateRacePoints(rank, sortedAll.length, isFinisher));
        if (!Number.isFinite(earnedPoints) || earnedPoints < 0) {
          earnedPoints = 0;
        }
        const resolvedBreakdown = isSimulated
          ? (rawBreakdown || "Mode Test (Rameur virtuel) - Hors classement")
          : (rawBreakdown || undefined);

        const assignedLane = resolvedLeaderboardLanes[idx] || (idx + 1);
        const resolvedCountry =
          (!isBot ? (storedUser?.country || storedUser?.pays) : undefined) ||
          participantInfo?.country ||
          getVal("country") ||
          undefined;
        const resolvedGender = !isBot
          ? (String(storedUser?.gender || storedUser?.sexe || getVal("gender") || "").trim() || undefined)
          : undefined;
        const rawBirthYear = !isBot
          ? Number(storedUser?.birthYear || storedUser?.anneeNaissance || getVal("birthYear") || 0)
          : 0;
        const curYear = new Date().getFullYear();
        const resolvedBirthYear =
          Number.isInteger(rawBirthYear) && rawBirthYear >= 1900 && rawBirthYear <= curYear
            ? rawBirthYear
            : undefined;
        const resolvedAgeCategory = RaceManager.computeAgeCategoryLabel(resolvedBirthYear, curYear);

        const rawFinishedAt = getVal("finishedAt");
        const finishedAtDate = rawFinishedAt ? new Date(rawFinishedAt) : null;
        const finishedAtMs =
          finishedAtDate && Number.isFinite(finishedAtDate.getTime())
            ? finishedAtDate.getTime()
            : undefined;

        return {
          position: rank,
          userId,
          userName,
          lane: assignedLane,
          isBot,
          isSimulated,
          isEstimated: Boolean(getVal("isEstimated")),
          isPaired,
          ...(resolvedCountry ? { country: resolvedCountry } : {}),
          ...(resolvedGender ? { gender: resolvedGender } : {}),
          ...(resolvedBirthYear ? { birthYear: resolvedBirthYear } : {}),
          ...(resolvedAgeCategory ? { ageCategory: resolvedAgeCategory } : {}),
          status,
          chrono,
          formattedDuration: chrono,
          duration: chrono,
          elapsedTime: Number.isFinite(elapsed) ? elapsed : 0,
          ...(finishedAtMs !== undefined ? { finishedAtMs } : {}),
          avgPace: formattedPace,
          avgPaceSec: rawPace,
          netDistance: Number.isFinite(dist) ? dist : 0,
          gap,
          points: earnedPoints,
          pointsEarned: earnedPoints,
          pointsBreakdown: resolvedBreakdown,
          league,
          kayak,
        };
      })
    );

    res.status(200).json({
      success: true,
      race: raceInfo || { id: cleanId, targetDistance, status: "finished" },
      leaderboard,
    });
  } catch (err: unknown) {
    const message = err instanceof Error ? err.message : String(err);
    res.status(500).json({ success: false, message: "Erreur récupération classement: " + message });
  }
};

/**
 * PUT /api/race/config
 * Dédié au mode administrateur
 */
export const updateRaceConfig = async (req: Request, res: Response): Promise<void> => {
  try {
    const { targetDistance, intervalMinutes, adminUserId } = req.body;

    if (adminUserId) {
      if (String(adminUserId).toLowerCase() !== "admin" && !isEmmaAdminUser(adminUserId)) {
        const user = await userStore.findUser(adminUserId);
        const isAdmin = user ? Boolean(user.isAdmin) : false;
        if (!user || !isAdmin) {
          res.status(403).json({ message: "Action réservée aux administrateurs habilités." });
          return;
        }
      }
    }

    if (targetDistance) config.defaultRaceDistanceMeters = Number(targetDistance);
    if (intervalMinutes) config.raceIntervalMinutes = Number(intervalMinutes);

    // Mettre également à jour la course publique active en attente si présente
    const activeRace = await Races.findOne({
      where: { id: { [Op.notLike]: "PRIV_%" }, status: "waiting" },
      order: [["createdAt", "DESC"]],
    });
    if (activeRace) {
      if (targetDistance) await activeRace.update({ targetDistance: Number(targetDistance) });
      if (intervalMinutes) await activeRace.update({ intervalMinutes: Number(intervalMinutes) });
    }

    res.status(200).json({
      message: "Configuration mise à jour par l'administrateur",
      defaultRaceDistanceMeters: config.defaultRaceDistanceMeters,
      raceIntervalMinutes: config.raceIntervalMinutes,
    });
  } catch (err: unknown) {
    const message = err instanceof Error ? err.message : String(err);
    res.status(500).json({ message: "Erreur mise à jour config: " + message });
  }
};

/**
 * Pool de prénoms variés pour les rameurs virtuels (bots).
 * Chaque bot porte un prénom bien spécifique.
 */
const BOT_FIRSTNAMES = [
  "Lucas", "Thomas", "Alexandre", "Maxime", "Antoine",
  "Nicolas", "Julien", "Romain", "Clément", "Mathieu",
  "Camille", "Léa", "Manon", "Chloé", "Sarah",
  "Emma", "Hugo", "Nathan", "Gabriel", "Arthur",
  "Théo", "Louis", "Raphaël", "Enzo", "Paul",
  "Océane", "Juliette", "Laura", "Marie", "Lucie"
];

/**
 * Équilibrage des Bots (Allures réalistes et distribution asymétrique) :
 * - Plage d'allure : 1 min 50 s / 500 m (110s) à 2 min 45 s / 500 m (165s)
 * - Distribution pondérée :
 *   - 60 % de bots entre 2m20s (140s) et 2m45s (165s) (niveau loisir / modéré)
 *   - 30 % de bots entre 2m05s (125s) et 2m20s (140s) (niveau intermédiaire)
 *   - 10 % de bots rapides entre 1m50s (110s) et 2m05s (125s) (challenge de tête)
 */
function generateTunedBots(playerPoints: number, botCount: number = 3) {
  // Tirage au sort de prénoms uniques
  const shuffledNames = [...BOT_FIRSTNAMES].sort(() => 0.5 - Math.random());
  const selectedBots = [];

  for (let i = 0; i < botCount; i++) {
    const firstName = shuffledNames[i % shuffledNames.length];
    const pace = generateRealisticBotPace();
    const { power, spm } = calculateBotPhysics(pace);

    selectedBots.push({
      id: `bot_${firstName.toLowerCase()}_${Math.floor(Math.random() * 900 + 100)}`,
      name: `${firstName} (Bot)`,
      pace,
      spm,
      power,
    });
  }

  return selectedBots;
}

/**
 * POST /api/race/bots
 * Permet d'ajouter ou activer des bots virtuels quand le joueur est seul (course publique ou salon privé)
 */
export const toggleBots = async (req: Request, res: Response): Promise<void> => {
  try {
    const { enable = true, raceId, botCount = 3, userId, botMinPace, botMaxPace } = req.body;
    const managedPrivate = raceId ? raceManager.findPrivateRace(String(raceId)) : null;

    if (managedPrivate && !raceManager.canManagePrivateRace(managedPrivate, userId)) {
      res.status(403).json({ message: "Seul l'organisateur du salon peut configurer les bots." });
      return;
    }

    if (managedPrivate) {
      if (managedPrivate.status === "RUNNING" || managedPrivate.status === "COUNTDOWN") {
        res.status(409).json({
          success: false,
          error: "Impossible d'ajouter ou de modifier des bots lorsqu'une course est lancée.",
          message: "Impossible d'ajouter ou de modifier des bots lorsqu'une course est lancée."
        });
        return;
      }
      if (managedPrivate.isBotDuel) {
        let isRegisteredUser = false;
        if (userId) {
          const cleanId = String(userId).trim();
          if (cleanId && cleanId !== "anonymous" && !cleanId.startsWith("guest_")) {
            const userObj = await userStore.findUser(cleanId);
            if (userObj) {
              isRegisteredUser = true;
            }
          }
        }
        if (!isRegisteredUser) {
          res.status(403).json({
            success: false,
            message: "En mode duel 1v1 contre un bot, seul un utilisateur inscrit avec un compte peut ajouter ou retirer un bot."
          });
          return;
        }
      }

      if (!enable || Number(botCount) <= 0) {
        await raceManager.updateSalonBots(managedPrivate.id, 0);
        res.status(200).json({
          success: true,
          hasBots: false,
          totalParticipants: managedPrivate.totalParticipants,
          botCount: 0,
          message: "Joueurs virtuels retirés."
        });
        return;
      }

      const hostUser = managedPrivate.hostUserId ? await userStore.findUser(managedPrivate.hostUserId) : null;
      const isHostEmma = managedPrivate.hostUserId ? isEmmaAdminUser(managedPrivate.hostUserId, hostUser?.name) : false;
      const isHostAdmin = Boolean(isHostEmma || hostUser?.isAdmin);
      const hostLimits = await subscriptionPlanService.getLimitsForTier(hostUser || "free");
      const botsAllowed = isHostAdmin ? 20 : (hostLimits.maxBots !== undefined ? hostLimits.maxBots : 1);

      const requestedBots = Math.max(1, Number(botCount) || 1);
      if (!isHostAdmin && !managedPrivate.isBotDuel && requestedBots > botsAllowed) {
        res.status(403).json({
          success: false,
          message: `Votre forfait (${hostLimits.name}) limite le nombre de bots virtuels à ${botsAllowed}.`,
          code: "BOT_LIMIT_EXCEEDED",
          maxAllowedBots: botsAllowed,
          requestedBots
        });
        return;
      }

      const clamped = managedPrivate.isBotDuel ? 1 : Math.min(botsAllowed, requestedBots);
      const finalMin = Number.isFinite(Number(botMinPace)) ? Number(botMinPace) : managedPrivate.botMinPace;
      const finalMax = Number.isFinite(Number(botMaxPace)) ? Number(botMaxPace) : managedPrivate.botMaxPace;

      await raceManager.updateSalonBots(managedPrivate.id, clamped, finalMin, finalMax);

      res.status(200).json({
        success: true,
        hasBots: clamped > 0,
        totalParticipants: managedPrivate.totalParticipants,
        botCount: clamped,
        message: "Joueurs virtuels engagés dans la course !"
      });
      return;
    }

    let race: any = null;
    try {
      race = raceId ? await Races.findByPk(String(raceId)) : await getOrCreateCurrentRace();
    } catch {
      // Tolérance DB hors-ligne (pilotage en mémoire par RaceManager)
    }

    const actualRaceId = race ? String(race.get("id")) : (raceId ? String(raceId) : "RACE_DEFAULT");
    // Course pilotée par le RaceManager (publique courante) : source de vérité de l'état
    const managedRace = raceManager.getRaceById(actualRaceId);
    if (managedRace && managedRace.type === "PUBLIC_HOURLY" && userId) {
      const cleanUid = String(userId).trim();
      const userObj = await userStore.findUser(cleanUid);
      const isAdmin = Boolean(isEmmaAdminUser(cleanUid, userObj?.name) || userObj?.isAdmin);
      const isEngaged = raceManager.verifyPlayerEngaged(managedRace, { userId: cleanUid }).engaged;
      if (!isAdmin && !isEngaged) {
        res.status(403).json({
          success: false,
          error: "Joueur non engagé sur cette course.",
          message: "Joueur non engagé sur cette course.",
        });
        return;
      }
    }
    const targetDist = managedRace?.targetDistance || (race ? (race.get("targetDistance") as number) : 10000) || 10000;
    const isRunning = managedRace ? managedRace.status === "RUNNING" : (race ? race.get("status") === "in_progress" : false);
    const isCountdown = managedRace ? managedRace.status === "COUNTDOWN" : (race ? race.get("status") === "countdown" : false);
    if (isRunning || isCountdown) {
      res.status(409).json({
        success: false,
        error: "Impossible d'ajouter ou de modifier des bots lorsqu'une course est lancée.",
        message: "Impossible d'ajouter ou de modifier des bots lorsqu'une course est lancée."
      });
      return;
    }
    const clampedBotCount = Math.min(12, Math.max(1, Number(botCount) || 3));

    if (enable) {
      let playerPoints = 0;
      if (userId) {
        try {
          const u = await Users.findByPk(userId);
          if (u) {
            playerPoints = (u.get("points") as number) || 0;
          }
        } catch {
          const uMem = await userStore.findUser(userId);
          if (uMem) playerPoints = uMem.points || 0;
        }
      }

      try {
        const existingBots = (await Activities.findAll({ where: { activityId: actualRaceId, isBot: true } })).length;
        const botsToAdd = generateTunedBots(playerPoints, clampedBotCount).slice(0, Math.max(0, clampedBotCount - existingBots));
        for (const b of botsToAdd) {
          const botCompositeId = `${actualRaceId}_${b.id}`;
          let botAct = await Activities.findByPk(botCompositeId);
          if (!botAct) {
            await Activities.create({
              id: botCompositeId,
              activityId: actualRaceId,
              userId: b.id,
              userName: b.name,
              isBot: true,
              raceMode: "race",
              targetDistance: targetDist,
              status: isRunning ? "in_progress" : "waiting",
              initialDistance: 0,
              currentDistance: 0,
              netDistance: 0,
              progressPercent: 0,
              lastStrokeRate: b.spm,
              lastStrokeCount: 0,
              lastPower: b.power,
              lastPace: b.pace,
              lastHeartRate: 155,
              lastResistance: 4,
              avgPower: b.power,
              avgPace: b.pace,
              avgStrokeRate: b.spm,
              totalStrokes: 0,
              totalEnergy: 0,
              elapsedTime: 0,
              avgSpeedKmh: Number(((500 / b.pace) * 3.6).toFixed(1)),
            });
          } else {
            await botAct.update({
              status: isRunning ? "in_progress" : "waiting",
              isBot: true,
            });
          }
        }
        if (race) await race.update({ hasBots: true });
      } catch {
        // Tolérance DB
      }
      if (managedRace) {
        managedRace.hasBots = true;
        managedRace.botCount = clampedBotCount;
      }
    } else {
      try {
        await Activities.destroy({
          where: {
            activityId: actualRaceId,
            isBot: true,
          },
        });
        if (race) await race.update({ hasBots: false });
      } catch {
        // Tolérance DB
      }
      if (managedRace) {
        managedRace.hasBots = false;
        managedRace.botCount = 0;
      }
    }

    let count = 0;
    try {
      count = await Activities.count({
        where: {
          activityId: actualRaceId,
          status: { [Op.ne]: "abandoned" },
        },
      });
      if (race) await race.update({ totalParticipants: count });
    } catch {
      count = managedRace?.participants ? managedRace.participants.size : 1;
    }
    if (managedRace) managedRace.totalParticipants = count;

    res.status(200).json({
      success: true,
      hasBots: Boolean(enable),
      totalParticipants: count,
      message: enable ? "Joueurs virtuels engagés dans la course !" : "Joueurs virtuels retirés.",
    });
  } catch (err: unknown) {
    const message = err instanceof Error ? err.message : String(err);
    res.status(500).json({ message: "Erreur gestion des bots: " + message });
  }
};

/**
 * GET /api/race/admin/config
 * Consultation de la configuration des courses publiques
 */
export const getPublicRaceAdminConfig = async (_req: Request, res: Response): Promise<void> => {
  res.status(200).json({
    success: true,
    config: {
      ...raceManager.adminPublicRaceConfig,
      privateMaxDurationMinutes: raceManager.adminPrivateRaceConfig?.maxDurationMinutes ?? raceManager.adminPublicRaceConfig?.privateMaxDurationMinutes ?? 55,
    },
  });
};

/**
 * PUT /api/race/admin/config
 * Configuration des courses publiques par l'administrateur
 * Nombre et niveau des bots par défaut, nombre max de joueur, durée et distance de la course.
 */
export const updatePublicRaceAdminConfig = async (req: Request, res: Response): Promise<void> => {
  try {
    const {
      userId,
      targetDistance,
      maxParticipants,
      maxDurationMinutes,
      privateMaxDurationMinutes,
      defaultBotsCount,
      defaultBotsPace,
      countdownAfterLastJoinSeconds,
      lobbyWaitMinutes,
    } = req.body || {};

    const user = await userStore.findUser(userId);
    const isEmma = isEmmaAdminUser(userId, user?.name);
    if (!isEmma && !user?.isAdmin) {
      res.status(403).json({ success: false, message: "Action réservée aux administrateurs." });
      return;
    }

    const updated = raceManager.updatePublicRaceConfig({
      targetDistance,
      maxParticipants,
      maxDurationMinutes,
      privateMaxDurationMinutes,
      defaultBotsCount,
      defaultBotsPace,
      countdownAfterLastJoinSeconds,
      lobbyWaitMinutes,
    });

    res.status(200).json({
      success: true,
      message: "Configuration des courses publiques mise à jour avec succès.",
      config: updated,
    });
  } catch (err: unknown) {
    const message = err instanceof Error ? err.message : String(err);
    res.status(500).json({ success: false, message: "Erreur config publique: " + message });
  }
};

/**
 * POST /api/race/stop
 * L'organisateur d'un salon ou l'administrateur peut arrêter la course en direct.
 * Le classement officiel final est immédiatement établi selon la position des coureurs.
 */
export const stopRace = async (req: Request, res: Response): Promise<void> => {
  try {
    const { raceId, userId } = req.body;
    if (!raceId || !userId) {
      res.status(400).json({ success: false, message: "raceId et userId requis pour arrêter la course." });
      return;
    }

    const cleanRaceId = String(raceId).trim();
    const cleanUserId = String(userId).trim();

    const user = await userStore.findUser(cleanUserId);
    const isAdmin = Boolean(
      isEmmaAdminUser(cleanUserId, user?.name) ||
      user?.isAdmin === true ||
      (user as any)?.role === "ADMIN" ||
      (user as any)?.role === "admin"
    );

    const managedPrivate = raceManager.findPrivateRace(cleanRaceId);
    const managedPublic = raceManager.getCurrentPublicRace();
    const isPublicRace = Boolean(managedPublic && managedPublic.id === cleanRaceId);

    // Cas d'une course publique arrêtée par un administrateur (applicable en LOBBY, COUNTDOWN ou RUNNING)
    if (isPublicRace) {
      if (!isAdmin) {
        res.status(403).json({
          success: false,
          message: "Action non autorisée. Seul un administrateur peut arrêter une course publique."
        });
        return;
      }
      console.log(`[RaceController] Admin ${cleanUserId} stopping and resetting public race ${cleanRaceId}`);
      const result = await raceManager.abortAndResetPublicRace("admin_stopped");
      res.status(200).json({
        success: true,
        message: "La course publique a été arrêtée par l'administrateur. Aucun classement n'a été établi et un nouveau cycle a été lancé.",
        ranking: [],
        newRace: result.newRace
      });
      return;
    }

    const targetRace = managedPrivate || (managedPublic && managedPublic.id === cleanRaceId ? managedPublic : raceManager.getRaceById(cleanRaceId));
    if (!targetRace || targetRace.status !== "RUNNING") {
      res.status(409).json({
        success: false,
        message: "Impossible d'arrêter la course : une course ne peut être arrêtée qu'une fois qu'elle est lancée."
      });
      return;
    }

    const isHostOfPrivate = Boolean(
      managedPrivate && raceManager.canManagePrivateRace(managedPrivate, cleanUserId, isAdmin)
    );

    if (!isAdmin && !isHostOfPrivate) {
      res.status(403).json({
        success: false,
        message: "Action non autorisée. Seul l'organisateur du salon ou un administrateur peut arrêter la course."
      });
      return;
    }

    const targetRaceId = managedPrivate
      ? managedPrivate.id
      : (managedPublic && managedPublic.id === cleanRaceId ? managedPublic.id : cleanRaceId);

    console.log(`[RaceController] Stopping race ${targetRaceId} requested by ${cleanUserId} (isAdmin=${isAdmin}, isHost=${isHostOfPrivate})`);
    const ranking = await raceManager.finishRace(targetRaceId, false, "organizer_stopped");

    res.status(200).json({
      success: true,
      message: "La course a été arrêtée. Le classement officiel a été établi selon la position des rameurs.",
      ranking
    });
  } catch (err: unknown) {
    const message = err instanceof Error ? err.message : String(err);
    res.status(500).json({ success: false, message: "Erreur arrêt course: " + message });
  }
};

export const getCanvasMode = async (_req: Request, res: Response): Promise<void> => {
  res.status(200).json({
    success: true,
    raceCanvasMode: raceManager.raceCanvasMode,
    waterBrandingEnabled: platformSettingsService.isWaterBrandingEnabled(),
  });
};

export const getWaterBrandingSettings = async (_req: Request, res: Response): Promise<void> => {
  res.status(200).json({
    success: true,
    waterBrandingEnabled: platformSettingsService.isWaterBrandingEnabled(),
  });
};

export default {
  getCanvasMode,
  getWaterBrandingSettings,
  getNextRace,
  joinRace,
  getRaceHistory,
  getRaceLeaderboard,
  updateRaceConfig,
  toggleBots,
  getPublicRaceAdminConfig,
  updatePublicRaceAdminConfig,
  stopRace,
  formatRaceStateResponse,
  formatMinSec,
};

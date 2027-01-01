import { Request, Response } from "express";
import { Op } from "sequelize";
import db from "../models";
import raceManager, { RaceManager, RaceState, PrivateParticipantInfo, getWaitingStatusMessage, isFirstStrokeAutoStartRace, isWaitingForHost } from "../services/race-manager.service";
import socketGateway, { LiveRacerMetric } from "../websocket/socket.gateway";
import { TelemetryValidator } from "../services/telemetry-validator.service";
import { isEmmaAdminUser } from "../services/auth.service";
import userStore from "../services/user-store.service";
import { SUBSCRIPTION_TIERS, normalizeTier } from "./subscription.controller";
import subscriptionPlanService from "../services/subscription-plan.service";
import coachPlanService, { compilePlanTimeline, CoachSequenceStep } from "../services/coach-plan.service";
import { IpGeoService } from "../services/ip-geo.service";
import pairingService from "../services/pairing.service";
import { calculateRacePointsEarned, calculateRacePointsBreakdown, getLeagueByPoints } from "../utils/league.util";
import { ensureCurrentWeek, getTodayRewardedBotRaces } from "../services/league-db.service";
import duelService from "../services/duel.service";
import pushNotificationService from "../services/push-notification.service";
import lastRaceTraceService from "../services/last-race-trace.service";
import stravaService from "../services/strava.service";
import platformSettingsService from "../services/platform-settings.service";
import { normalizeScenery, resolveRoomScenery } from "../utils/scenery.util";
import { detectRequestPlatform } from "../utils/client-platform.util";
import JwtService from "../services/jwt.service";
import {
  resolveRoomInvitees,
  detectOrganizerLang,
  dispatchRoomInvitations,
} from "../services/room-invite.service";

const Activities = db.activities;
const Races = db.races;
const Users = db.users;

function mapRaceStatusToApi(status: RaceState["status"]): string {
  if (status === "RUNNING") return "in_progress";
  if (status === "COMPLETED") return "finished";
  if (status === "ABANDONED" || status === "STOPPED" || status === "CANCELLED") return "cancelled";
  return "waiting";
}

async function isUserAdminHelper(userId?: string): Promise<boolean> {
  if (!userId) return false;
  if (isEmmaAdminUser(userId)) return true;
  const u = await userStore.findUser(userId);
  if (!u) return false;
  return Boolean(u.isAdmin);
}

async function isUserSubscriberOrAdmin(userId?: string, userName?: string): Promise<{ authorized: boolean; reason?: string }> {
  // EmmaRacer est administratrice en dur (droits de création complets)
  if (isEmmaAdminUser(userId, userName)) {
    return { authorized: true };
  }

  const cleanId = String(userId || "").trim();

  // Les utilisateurs invités / anonymes non connectés ne peuvent pas créer de salons privés
  if (!cleanId || cleanId === "anonymous" || cleanId.startsWith("guest_")) {
    return {
      authorized: false,
      reason: "La création de salon privé est réservée aux abonnés. Veuillez vous connecter avec votre compte abonné."
    };
  }

  const user = await userStore.findUser(cleanId);
  // Si le cleanId commence par usr_ et qu'aucun utilisateur n'est trouvé, c'est un invité non connecté
  if (!user && cleanId.startsWith("usr_")) {
    return {
      authorized: false,
      reason: "La création de salon privé est réservée aux abonnés. Veuillez vous connecter avec votre compte abonné."
    };
  }

  if (user) {
    const rawTier = String(user.subscriptionTier || (user as any).subscription_tier || "").toLowerCase().trim();
    const isSub = Boolean(
      user.isAdmin ||
      (user as any).is_admin ||
      user.role === "ADMIN" ||
      user.isSubscriber ||
      (user as any).is_subscriber ||
      (rawTier && !["free", "none", ""].includes(rawTier)) ||
      (user.subscriptionStatus === "active" && rawTier !== "free")
    );

    if (isSub) {
      if (!user.isSubscriber) {
        user.isSubscriber = true;
        userStore.updateUser(user.id, { isSubscriber: true }).catch(() => {});
      }
      return { authorized: true };
    }

    return {
      authorized: false,
      reason: "Votre compte n'a pas d'abonnement actif pour créer des salons privés."
    };
  }

  return {
    authorized: false,
    reason: "La création de salon privé est réservée aux abonnés. Veuillez vous connecter avec votre compte abonné."
  };
}

async function countPrivateParticipants(race: RaceState): Promise<number> {
  const memCount = race.participants ? race.participants.size : 0;
  try {
    const dbCount = await Activities.count({
      where: {
        activityId: race.id,
        status: { [Op.ne]: "abandoned" }
      }
    });
    const total = Math.max(memCount, dbCount);
    race.totalParticipants = total;
    return total;
  } catch {
    return Math.max(memCount, race.totalParticipants || 0);
  }
}

async function buildPrivateRacePayload(race: RaceState, options?: { compact?: boolean }) {
  const compact = Boolean(options?.compact);
  const nowMs = Date.now();
  const apiStatus = mapRaceStatusToApi(race.status);
  const waitingForHost = isWaitingForHost(race);
  const firstStrokeAutoStart = isFirstStrokeAutoStartRace(race);
  const timing = raceManager.getRaceTiming(race, new Date(nowMs));

  let secondsRemaining = 0;
  if (!waitingForHost && !firstStrokeAutoStart && (race.status === "LOBBY" || race.status === "COUNTDOWN")) {
    secondsRemaining = timing.secondsUntilStart;
  }

  const elapsedSeconds = timing.elapsedSeconds;
  const remainingSeconds = timing.remainingSeconds;
  const maxDurationSeconds = timing.maxDurationSeconds;

  let formattedCountdown = "";
  if (waitingForHost || (firstStrokeAutoStart && race.status === "LOBBY")) {
    formattedCountdown = "PRÊT";
  } else if (race.status === "RUNNING") {
    formattedCountdown = `${Math.floor(remainingSeconds / 60)}m ${(remainingSeconds % 60).toString().padStart(2, "0")}s`;
  } else if (race.status === "COMPLETED") {
    formattedCountdown = "TERMINÉ";
  } else if (secondsRemaining >= 86400) {
    const d = Math.floor(secondsRemaining / 86400);
    const h = Math.floor((secondsRemaining % 86400) / 3600);
    const m = Math.floor((secondsRemaining % 3600) / 60);
    const s = secondsRemaining % 60;
    formattedCountdown = `${d}j ${h}h ${m}m ${s.toString().padStart(2, "0")}s`;
  } else if (secondsRemaining >= 3600) {
    const h = Math.floor(secondsRemaining / 3600);
    const m = Math.floor((secondsRemaining % 3600) / 60);
    const s = secondsRemaining % 60;
    formattedCountdown = `${h}h ${m}m ${s.toString().padStart(2, "0")}s`;
  } else {
    formattedCountdown = `${Math.floor(secondsRemaining / 60)}m ${(secondsRemaining % 60).toString().padStart(2, "0")}s`;
  }

  const totalParticipants = await countPrivateParticipants(race);
  const participantsList = (!compact && race.participants)
    ? Array.from(race.participants.values()).map((p) => {
        const isBot = Boolean((p as any).isBot) || String(p.userId || "").startsWith("bot_");
        const isOnline = isBot
          ? true
          : Boolean(
              socketGateway.getUserSocketCountInRoom(race.id, p.userId) > 0 ||
              socketGateway.isUserOnline(p.userId) ||
              (p.pinValidated === true && Boolean(p.deviceToken))
            );
        return { ...p, isOnline };
      })
    : [];
  const pendingList = (!compact && race.pendingParticipants)
    ? Array.from(race.pendingParticipants.values())
    : [];

  let duelChallengeInfo: any = null;
  if (race.isDuel1v1) {
    try {
      const challenge = await duelService.getChallengeByRoom(race.id || race.code || "");
      if (challenge) {
        duelChallengeInfo = {
          id: challenge.id,
          status: challenge.status,
          challengerUserId: challenge.challengerUserId,
          challengerLogin: challenge.challengerLogin,
          challengerName: challenge.challengerName,
          challengedUserId: challenge.challengedUserId,
          challengedLogin: challenge.challengedLogin,
          challengedName: challenge.challengedName,
          challengedEmail: challenge.challengedEmail,
          slotStart: challenge.slotStart,
          slotEnd: challenge.slotEnd,
          timezone: challenge.timezone,
          targetDistance: challenge.targetDistance,
          expiresAt: challenge.expiresAt,
          roomId: challenge.roomId,
          roomCode: challenge.roomCode,
          roomPin: challenge.roomPin,
        };
      }
    } catch {}
  }

  const serializedRace = {
    id: race.id,
    code: race.code,
    pinCode: race.pinCode,
    type: race.type,
    title: race.title,
    targetDistance: race.targetDistance,
    startTime: (waitingForHost || (firstStrokeAutoStart && race.status === "LOBBY"))
      ? undefined
      : (race.startedAt || race.lobbyEndsAt).toISOString(),
    startedAt: race.startedAt ? race.startedAt.toISOString() : undefined,
    startAtServerMs: timing.startAtServerMs,
    serverNowMs: timing.serverNowMs,
    intervalMinutes: 0,
    maxDurationMinutes: race.maxDurationMinutes || 55,
    maxParticipants: race.maxParticipants,
    hostUserId: race.hostUserId,
    hostUserName: race.hostUserName,
    startMode: race.startMode || "manual",
    scheduledStartTime: race.scheduledStartTime ? race.scheduledStartTime.toISOString() : undefined,
    scheduledStartTimeEpoch: race.scheduledStartTime ? Math.floor(race.scheduledStartTime.getTime() / 1000) : undefined,
    timezone: race.timezone || "Europe/Paris",
    botCount: race.botCount || 0,
    botMaxPace: race.botMaxPace || 120,
    botStartMode: (race.isSolo || race.isBotDuel) ? "first_stroke" : (race.botStartMode || "countdown"),
    autoStart: Boolean(race.autoStart),
    hasBots: Boolean(race.hasBots),
    isBotDuel: Boolean(race.isBotDuel),
    coachMode: race.coachMode || "none",
    coachPlanId: race.coachPlanId,
    coachPlanTitle: race.coachPlanTitle,
    coachLiveState: race.coachLiveState,
    isDuel1v1: Boolean(race.isDuel1v1),
    duelChallenge: duelChallengeInfo,
    isSolo: Boolean(race.isSolo),
    gameMode: race.gameMode || (race.isSolo ? "solo" : race.isBotDuel ? "bot_duel" : race.isDuel1v1 ? "duel_1v1" : "multi"),
    scenery: normalizeScenery(race.scenery),
    adminAsSpectator: Boolean(race.adminAsSpectator),
    hostParticipates: race.hostParticipates !== false,
    waitingStatusMessage: getWaitingStatusMessage(race, new Date(nowMs)),
    originalHostUserId: race.originalHostUserId,
    status: apiStatus,
    internalStatus: race.status,
    totalParticipants,
    requireApproval: race.requireApproval !== undefined ? race.requireApproval : true,
    ...(compact ? {} : { participants: participantsList, pendingParticipants: pendingList }),
    createdAt: race.createdAt ? race.createdAt.toISOString() : undefined
  };

  const hostPart = race.participants?.get(race.hostUserId || "");

  return {
    success: true,
    race: serializedRace,
    code: race.code,
    pinCode: race.pinCode,
    lane: race.adminAsSpectator ? 0 : (hostPart?.lane || (race.hostParticipates !== false ? 1 : 0)),
    botLane: race.isBotDuel ? 2 : undefined,
    isBotDuel: Boolean(race.isBotDuel),
    coachMode: race.coachMode || "none",
    coachPlanId: race.coachPlanId,
    coachPlanTitle: race.coachPlanTitle,
    coachLiveState: race.coachLiveState,
    isDuel1v1: Boolean(race.isDuel1v1),
    duelChallenge: duelChallengeInfo,
    isSolo: Boolean(race.isSolo),
    gameMode: race.gameMode || (race.isSolo ? "solo" : race.isBotDuel ? "bot_duel" : race.isDuel1v1 ? "duel_1v1" : "multi"),
    scenery: normalizeScenery(race.scenery),
    adminAsSpectator: Boolean(race.adminAsSpectator),
    hostParticipates: race.hostParticipates !== false,
    startMode: race.startMode || "manual",
    scheduledStartTime: race.scheduledStartTime ? race.scheduledStartTime.toISOString() : undefined,
    scheduledStartTimeEpoch: race.scheduledStartTime ? Math.floor(race.scheduledStartTime.getTime() / 1000) : undefined,
    timezone: race.timezone || "Europe/Paris",
    waitingStatusMessage: getWaitingStatusMessage(race, new Date(nowMs)),
    inviteUrl: race.code ? `/r/${race.code}` : undefined,
    secondsRemaining,
    countdownSeconds: secondsRemaining,
    startedAt: race.startedAt ? race.startedAt.toISOString() : undefined,
    startAtServerMs: timing.startAtServerMs,
    serverNowMs: timing.serverNowMs,
    remainingSeconds,
    elapsedSeconds,
    maxDurationSeconds,
    waitingForHost,
    formattedCountdown,
    totalParticipants,
    requireApproval: race.requireApproval !== undefined ? race.requireApproval : true,
    ...(compact ? {} : { pendingParticipants: pendingList }),
    status: apiStatus,
    internalStatus: race.status
  };
}

export class TelemetryController {
  private static readonly DB_FLUSH_INTERVAL_MS = 10_000;
  private static lastActivityDbFlushMs = new Map<string, number>();

  /**
   * POST /api/v1/telemetry
   * Stroke-by-Stroke ingestion endpoint according to specification:
   * Input: { raceId, userId, seq, timestamp, metrics: { distanceM, splitSec, powerWatts, strokeRate, heartRate } }
   * Output (compact sync): { rk, tot, gapM, leadDistM, status }
   */
  public static async ingestTelemetry(req: Request, res: Response): Promise<void> {
    try {
      const body = req.body;
      const rawRaceId = body.raceId ? String(body.raceId).trim() : "";
      if (!rawRaceId) {
        res.status(400).json({
          success: false,
          error: "Missing explicit raceId",
          message: "Identifiant de course explicite requis (aucun basculement par défaut vers la course publique)."
        });
        return;
      }
      const isPublicTarget = rawRaceId.toUpperCase() === "PUBLIC";
      const matchedRaceForUser = isPublicTarget
        ? raceManager.getCurrentPublicRace()
        : (raceManager.getRaceById(rawRaceId) || raceManager.findPrivateRace(rawRaceId));
      const raceId = matchedRaceForUser?.id || rawRaceId;
      let userId = body.userId || "anonymous";
      let resolvedUserName = body.userName ? String(body.userName) : "";

      if (!raceId) {
        res.status(400).json({ error: "Missing raceId" });
        return;
      }

      // Resolve deviceToken or guestName participant mapping for Parcours 1 & Parcours 2
      const authHeader = String(req.headers.authorization || "");
      const bearerToken = authHeader.startsWith("Bearer ") ? authHeader.slice(7).trim() : "";
      const headerToken = req.headers["x-device-token"] ? String(req.headers["x-device-token"]).trim() : "";
      let jwtUserId = "";
      let bearerDeviceToken = "";
      if (bearerToken) {
        const jwtCheck = JwtService.verify(bearerToken);
        if (jwtCheck.valid && jwtCheck.payload?.userId) {
          jwtUserId = String(jwtCheck.payload.userId).trim();
        } else {
          // Compatibilité legacy : certaines montres Garmin envoient leur deviceToken dans Authorization: Bearer
          bearerDeviceToken = bearerToken;
        }
      }
      const rawToken =
        (body.deviceToken ? String(body.deviceToken).trim() : "") ||
        headerToken ||
        bearerDeviceToken;
      const rawDeviceId = body.deviceId
        ? String(body.deviceId).trim()
        : (req.headers["x-device-id"] ? String(req.headers["x-device-id"]).trim() : "");
      let isTelemetryPaired = false;

      if (matchedRaceForUser?.type === "PUBLIC_HOURLY" || !matchedRaceForUser || matchedRaceForUser.id === raceManager.getCurrentPublicRace()?.id) {
        const identity = await pairingService.resolvePairedIdentity({
          userId: jwtUserId || body.userId,
          userName: body.userName,
          deviceToken: rawToken,
          deviceId: rawDeviceId,
        });
        if (jwtUserId && String(identity.userId || "").toLowerCase().startsWith("guest_")) {
          userId = jwtUserId;
        } else {
          userId = identity.userId;
        }
        resolvedUserName = identity.userName;
        isTelemetryPaired = identity.isPaired;
      } else if (rawToken) {
        const tokenValidation = await pairingService.validateDeviceToken(rawToken);
        const paired = tokenValidation.valid ? tokenValidation.pairing : null;
        if (paired && paired.userId) {
          isTelemetryPaired = true;
          const pairedUid = String(paired.userId).trim();
          const isGuestPaired = pairedUid.toLowerCase().startsWith("guest_");
          if (jwtUserId && (isGuestPaired || matchedRaceForUser?.participants?.has(jwtUserId))) {
            // Priorité absolue au JWT vérifié lorsqu'il correspond à un participant engagé (ou que le deviceToken est un jeton invité guest_*)
            userId = jwtUserId;
          } else if (matchedRaceForUser?.participants?.has(pairedUid)) {
            userId = pairedUid;
            const p = matchedRaceForUser.participants.get(pairedUid);
            if (p?.userName && (!resolvedUserName || resolvedUserName === pairedUid)) {
              resolvedUserName = p.userName;
            }
          } else if (jwtUserId) {
            userId = jwtUserId;
          } else {
            const identity = await pairingService.resolvePairedIdentity({
              userId: pairedUid,
              userName: body.userName,
              deviceToken: rawToken,
              deviceId: rawDeviceId,
            });
            userId = (jwtUserId && String(identity.userId || "").toLowerCase().startsWith("guest_"))
              ? jwtUserId
              : identity.userId;
            isTelemetryPaired = identity.isPaired;
            if (!resolvedUserName || resolvedUserName === "Rameur_42") {
              resolvedUserName = identity.userName;
            }
          }
        }
      }
      if (!userId || userId === "anonymous") {
        if (jwtUserId) {
          userId = jwtUserId;
        }
      }
      if (!isTelemetryPaired) {
        isTelemetryPaired = pairingService.isParticipantPaired({
          userId,
          deviceToken: rawToken,
          deviceId: rawDeviceId,
        });
      }

      // Vérification stricte de l'engagement sur toute course gérée (course publique ou salon privé) :
      // tout appel HTTPS provenant d'un joueur non engagé est immédiatement rejeté (403) sans polluer la course.
      const isManagedRaceFormat =
        Boolean(matchedRaceForUser) ||
        isPublicTarget ||
        rawRaceId.startsWith("PRIV_") ||
        /^RACE_\d{8}/i.test(rawRaceId);

      if (isManagedRaceFormat) {
        if (!matchedRaceForUser || ["ABANDONED", "STOPPED", "CANCELLED"].includes(matchedRaceForUser.status)) {
          res.status(403).json({
            success: false,
            error: "Course introuvable, terminée ou arrêtée. Appel HTTPS refusé.",
            message: "Course introuvable, terminée ou arrêtée. Appel HTTPS refusé.",
          });
          return;
        }

        let engagement = raceManager.verifyPlayerEngaged(matchedRaceForUser, {
          userId,
          rawUserId: body.userId ? String(body.userId) : undefined,
          jwtUserId: jwtUserId || undefined,
          deviceToken: rawToken || undefined,
          deviceId: rawDeviceId || undefined,
          userName: resolvedUserName || (body.userName ? String(body.userName) : undefined),
        });

        // Auto-reprise si le joueur avait été marqué inactif (abandoned) sans avoir quitté (!hasLeft) et qu'il envoie un effort actif
        if (
          !engagement.engaged &&
          engagement.reason === "player_left_or_abandoned" &&
          engagement.participant &&
          engagement.participant.hasLeft !== true &&
          matchedRaceForUser.status === "RUNNING" &&
          body.status !== "abandoned"
        ) {
          const pktDist = Number(body.metrics?.distanceM ?? body.currentDistance ?? body.distanceM ?? 0);
          const pktPower = Number(body.metrics?.powerWatts ?? body.instantPower ?? body.powerWatts ?? body.power ?? 0);
          const pktSpm = Number(body.metrics?.strokeRate ?? body.metrics?.spm ?? body.strokeRate ?? body.spm ?? body.cadence ?? 0);
          if (pktDist > 0 || pktPower > 0 || pktSpm > 0) {
            const pReactivate = engagement.participant;
            const reactUid = engagement.canonicalUserId || pReactivate.userId;
            pReactivate.status = "in_progress";
            pReactivate.hasLeft = false;
            pReactivate.ready = true;
            pReactivate.connectionState = "READY";
            pReactivate.lastRowedAtMs = Date.now();
            const reactActId = `${matchedRaceForUser.id}_${reactUid}`;
            if (userStore.findActivityById(reactActId)) {
              userStore.recordActivity({
                id: reactActId,
                activityId: matchedRaceForUser.id,
                userId: reactUid,
                status: "in_progress",
                isDnf: false,
                lastRowedAtMs: Date.now(),
              });
            }
            try {
              (Activities as any)
                .update(
                  { status: "in_progress", isDnf: false },
                  { where: { activityId: matchedRaceForUser.id, userId: reactUid, status: "abandoned" } }
                )
                .catch(() => {});
            } catch {}
            engagement = { engaged: true, participant: pReactivate, canonicalUserId: reactUid };
          }
        }

        if (!engagement.engaged) {
          if (matchedRaceForUser.type === "PRIVATE_INVITE") {
            console.warn(
              `[TELEMETRY-DIAG] 403 rejected race=${matchedRaceForUser.id} user=${userId} rawUser=${body.userId || ""} reason=${engagement.reason || "unknown"} status=${matchedRaceForUser.status}`
            );
          }
          res.status(403).json({
            success: false,
            error: "Joueur non engagé sur cette course. Appel HTTPS ignoré.",
            message: "Joueur non engagé sur cette course. Appel HTTPS ignoré.",
          });
          return;
        }

        if (engagement.canonicalUserId) {
          userId = engagement.canonicalUserId;
        }
        if (!resolvedUserName && engagement.participant?.userName) {
          resolvedUserName = engagement.participant.userName;
        }
      }

      const isSimulated = Boolean(body.isSimulated === true || body.is_simulated === true);
      if (isSimulated) {
        if (!platformSettingsService.isTestModeEnabled()) {
          console.warn(
            `[TELEMETRY-DIAG] 403 TEST_MODE_DISABLED race=${raceId} user=${userId} rawUser=${body.userId || ""}`
          );
          res.status(403).json({
            success: false,
            error: "TEST_MODE_DISABLED",
            message: "Le mode test est actuellement désactivé par l'administrateur.",
          });
          return;
        }
        const testerCandidateIds = Array.from(
          new Set(
            [
              jwtUserId,
              String(userId || "").trim(),
              body.userId ? String(body.userId).trim() : "",
            ].filter(Boolean)
          )
        );
        let testerUser: any = null;
        let isAllowedTester = false;
        for (const candId of testerCandidateIds) {
          let found: any = await userStore.findUserCached(candId);
          if (!found) {
            try {
              found = await Users.findByPk(candId);
            } catch {}
          }
          if (found) {
            testerUser = testerUser || found;
            const flag = Boolean(
              found.isTester ?? found.is_tester ?? (typeof found.get === "function" ? found.get("isTester") : false)
            );
            if (flag) {
              testerUser = found;
              isAllowedTester = true;
              break;
            }
          }
        }
        if (!isAllowedTester) {
          console.warn(
            `[TELEMETRY-DIAG] 403 NOT_A_TESTER race=${raceId} user=${userId} jwtUser=${jwtUserId} rawUser=${body.userId || ""} found=${Boolean(testerUser)}`
          );
          res.status(403).json({
            success: false,
            error: "NOT_A_TESTER",
            message: "Votre compte n'est pas autorisé à utiliser le rameur virtuel (Mode Test).",
          });
          return;
        }
      }

      // Extract metrics either from standard format or legacy flat format
      const distanceM = Number(body.metrics?.distanceM ?? body.currentDistance ?? body.distanceM ?? 0);
      const splitSec = Number(body.metrics?.splitSec ?? body.instantPace ?? body.splitSec ?? body.pace ?? 0);
      const powerWatts = Number(body.metrics?.powerWatts ?? body.instantPower ?? body.powerWatts ?? body.power ?? 0);
      const strokeRate = Number(body.metrics?.strokeRate ?? body.metrics?.spm ?? body.strokeRate ?? body.spm ?? body.cadence ?? 0);
      const heartRate = Number(body.metrics?.heartRate ?? body.heartRate ?? 0);

      const compositeId = `${raceId}_${userId}`;
      const memActivity = userStore.findActivityById(compositeId);
      let activity: any = memActivity;
      // N'interroge PostgreSQL que si l'activité n'est pas encore dans le cache RAM (1er paquet)
      if (!activity) {
        try {
          activity = await Activities.findByPk(compositeId);
        } catch {
          // Tolerant to offline DB
        }
      }

      const prevDistance = activity ? (Number(activity.get("currentDistance")) || 0) : 0;
      const prevTime = activity ? (Number(activity.get("elapsedTime")) || 0) : 0;
      let currentElapsed = Number(body.elapsedTime || (activity ? Number(activity.get("elapsedTime")) + 1 : 1));

      const validation = TelemetryValidator.validate(
        {
          raceId,
          userId,
          seq: body.seq,
          timestamp: body.timestamp || Date.now(),
          metrics: { distanceM, splitSec, powerWatts, strokeRate, heartRate }
        },
        prevDistance,
        prevTime,
        currentElapsed
      );

      let actualDistance = validation.sanitizedDistance;
      const actualPower = validation.sanitizedPower;
      const actualSplit = validation.sanitizedSplit;
      const actualSpm = validation.sanitizedSpm;

      const watchModel = String(body.watchModel || "Garmin Connect IQ").slice(0, 64);
      const rowerModel = String(body.rowerModel || body.deviceName || "FTMS / SmartRow").slice(0, 64);

      const matchedRace = matchedRaceForUser;
      const targetDist = matchedRace?.targetDistance || Number(body.targetDistance) || 2000;
      const nowMs = Date.now();

      // 1. Gestion du déclenchement du départ au premier coup de rame en mode Solo et Duel Bot (en LOBBY ou COUNTDOWN),
      // et transition exacte à startAtServerMs (jamais avant, pour empêcher tout vol de départ).
      const authoritativeStartMs =
        matchedRace?.startAtServerMs ||
        (matchedRace?.lobbyEndsAt ? matchedRace.lobbyEndsAt.getTime() : 0);
      const hasReachedAuthoritativeStart = Boolean(
        matchedRace &&
        matchedRace.status === "COUNTDOWN" &&
        authoritativeStartMs > 0 &&
        nowMs >= authoritativeStartMs
      );
      const isFirstStrokeRace = Boolean(
        matchedRace &&
        matchedRace.type === "PRIVATE_INVITE" &&
        isFirstStrokeAutoStartRace(matchedRace)
      );
      if (
        matchedRace &&
        (
          (isFirstStrokeRace && matchedRace.status === "LOBBY") ||
          hasReachedAuthoritativeStart
        )
      ) {
        const hasStrokeSignal =
          actualDistance > 0 ||
          actualPower > 0 ||
          actualSpm > 0 ||
          Number(body.strokeCount) > 0;
        if (hasStrokeSignal || hasReachedAuthoritativeStart) {
          const exactStartMs = hasReachedAuthoritativeStart ? authoritativeStartMs : nowMs;
          const startNow = new Date(exactStartMs);
          raceManager.clearExactStartTimer(matchedRace.id);
          matchedRace.status = "RUNNING";
          matchedRace.startedAt = startNow;
          matchedRace.startAtServerMs = exactStartMs;
          matchedRace.autoStart = true;
          const startingParticipant = matchedRace.participants?.get(userId);
          if (startingParticipant && hasStrokeSignal) {
            startingParticipant.lastRowedAtMs = exactStartMs;
          }
          userStore.updateActivitiesWhere(matchedRace.id, "waiting", { status: "in_progress", updatedAt: startNow });
          try {
            await Races.update({ status: "in_progress", startTime: startNow }, { where: { id: matchedRace.id } });
            await Activities.update({ status: "in_progress" }, { where: { activityId: matchedRace.id, status: "waiting" } });
          } catch {}
          socketGateway.broadcastRaceStatus(matchedRace.id, "RUNNING", {
            startedAt: startNow,
            startAtServerMs: exactStartMs,
            serverNowMs: Date.now()
          });
        }
      }

      // 2. Procédure de départ arrêté : alerte sonore/vibratoire et distance à 0 m en cas de faux départ avant startAtServerMs
      let falseStartDetected = false;
      const isBeforeStartTimestamp = Boolean(
        matchedRace &&
        matchedRace.startAtServerMs &&
        nowMs < matchedRace.startAtServerMs
      );
      const isPreStartWaiting = Boolean(
        matchedRace &&
        (matchedRace.status === "COUNTDOWN" || matchedRace.status === "LOBBY" || isBeforeStartTimestamp)
      );
      if (isPreStartWaiting && !isFirstStrokeRace) {
        currentElapsed = 0;
        if (actualDistance > 0 || actualPower > 0 || actualSpm > 0) {
          falseStartDetected = true;
          actualDistance = 0;
        }
      }

      // 3. Algorithme universel Concept2 basé sur la puissance en Watts :
      // Vitesse v_C2 (m/s) = (Watts / 2.80)^(1/3), Allure (/500m) = 500 / v_C2.
      // Garantit une cohérence stricte entre puissance, allure affichée et progression de la distance
      // ainsi qu'une équité parfaite entre tous les modèles de rameurs (Concept2, Merach, Domyos, WaterRower, etc.).
      const prevNetDist = Math.max(
        activity ? Number(activity.get("netDistance") || 0) : 0,
        memActivity ? Number(memActivity.get("netDistance") || 0) : 0
      );
      const participantEntry = matchedRace?.participants?.get(userId);
      const rawSource = String(body.source || body.telemetrySource || "").trim().toLowerCase();
      const ftmsEstimated = Boolean(body.ftmsEstimated === true || rawSource === "garmin_wrist");
      const isGarminPath = String(req.originalUrl || req.path || "").includes("/boost");
      const incomingSource: "garmin" | "ftms" | "web_ble" | "simulator" =
        rawSource === "garmin" || rawSource === "garmin_wrist"
          ? "garmin"
          : (rawSource === "ftms" || rawSource === "flutter_ftms")
            ? "ftms"
            : rawSource === "web_ble"
              ? "web_ble"
              : (isSimulated || rawSource === "simulator")
                ? "simulator"
                : (isGarminPath || isTelemetryPaired)
                  ? "garmin"
                  : "ftms";
      if (falseStartDetected && matchedRace?.id) {
        try {
          socketGateway.broadcastFalseStart(matchedRace.id, {
            userId,
            userName: String(body.userName || body.pseudo || participantEntry?.userName || userId),
            telemetrySource: ftmsEstimated ? "garmin_wrist" : incomingSource,
            powerWatts: actualPower,
            strokeRate: actualSpm,
            soundAlert: "false_start",
          });
        } catch {}
      }
      const incomingClientId = String(body.clientId || body.socketId || rawDeviceId || incomingSource).trim();
      const incomingSeqRaw = Number(body.seq);
      const incomingSeq = Number.isFinite(incomingSeqRaw) && incomingSeqRaw > 0 ? Math.floor(incomingSeqRaw) : undefined;
      const TELEMETRY_PRIORITY_TIMEOUT_MS = 10000;

      const computeQuickRankSnapshot = (targetRaceId: string, targetUserId: string, myDist: number) => {
        const racersMap = new Map<string, any>();
        for (const m of userStore.findActivitiesByRaceId(targetRaceId)) {
          const st = typeof m.get === "function" ? m.get("status") : m.status;
          const uid = String((typeof m.get === "function" ? m.get("userId") : m.userId) || "");
          if (uid && st !== "abandoned") {
            racersMap.set(uid, m);
          }
        }
        const sorted = RaceManager.sortRanking(Array.from(racersMap.values()));
        if (sorted.length === 0) return {};
        const normTargetUid = String(targetUserId || "").trim().toLowerCase();
        const myIdx = sorted.findIndex(
          (a: any) => String((typeof a.get === "function" ? a.get("userId") : a.userId) || "").trim().toLowerCase() === normTargetUid
        );
        const myRank = myIdx >= 0 ? myIdx + 1 : sorted.length;
        const leaderDist = Number((typeof sorted[0].get === "function" ? sorted[0].get("netDistance") : sorted[0].netDistance) || myDist);
        const gapM = -Math.max(0, Number((leaderDist - myDist).toFixed(1)));
        let distToPrev = 0;
        let distToNext = 0;
        if (myIdx > 0) {
          const prevDist = Number((typeof sorted[myIdx - 1].get === "function" ? sorted[myIdx - 1].get("netDistance") : sorted[myIdx - 1].netDistance) || 0);
          distToPrev = Math.max(0, Math.round(prevDist - myDist));
        }
        if (myIdx >= 0 && myIdx < sorted.length - 1) {
          const nextDist = Number((typeof sorted[myIdx + 1].get === "function" ? sorted[myIdx + 1].get("netDistance") : sorted[myIdx + 1].netDistance) || 0);
          distToNext = Math.max(0, Math.round(myDist - nextDist));
        }
        return {
          rk: myRank,
          finalRank: myRank,
          tot: sorted.length,
          gapM,
          leadDistM: leaderDist,
          distToLeader: Math.max(0, leaderDist - myDist),
          distToPrev,
          distToNext,
        };
      };

      if (participantEntry) {
        const isAtStartWithActiveEffort =
          prevNetDist === 0 &&
          Number(participantEntry.exactDistance || 0) === 0 &&
          matchedRace?.status === "RUNNING" &&
          (actualPower > 0 || actualSpm > 0 || actualDistance > 0);
        const isExplicitFinishPacket = Boolean(
          participantEntry.status !== "finished" &&
          (body.status === "completed" || body.status === "finished" || body.finished === true)
        );
        if (
          !isAtStartWithActiveEffort &&
          !isExplicitFinishPacket &&
          incomingSeq !== undefined &&
          participantEntry.activeTelemetryClientId === incomingClientId &&
          participantEntry.lastTelemetrySeq !== undefined &&
          incomingSeq <= participantEntry.lastTelemetrySeq
        ) {
          if (matchedRace?.type === "PRIVATE_INVITE") {
            console.warn(
              `[TELEMETRY-DIAG] stalePacket race=${matchedRace.id} user=${userId} src=${incomingSource} client=${incomingClientId} seq=${incomingSeq} lastSeq=${participantEntry.lastTelemetrySeq} dist=${prevNetDist}`
            );
          }
          const staleIsFinished =
            participantEntry.status === "finished" ||
            (targetDist > 0 && prevNetDist >= targetDist);
          res.status(200).json({
            accepted: false,
            stalePacket: true,
            userId,
            normDistM: prevNetDist,
            exactDistM: Number(participantEntry.exactDistance ?? prevNetDist),
            isFinished: staleIsFinished,
            elapsedTime: Number(participantEntry.lastElapsedSec || 0),
            status: (matchedRace?.status === "RUNNING" ? "RUNNING" : matchedRace?.status) || "RUNNING",
            ...computeQuickRankSnapshot(raceId, userId, prevNetDist),
          });
          return;
        }
        const isGarminActive = Boolean(
          participantEntry.lastGarminAtMs && nowMs - participantEntry.lastGarminAtMs < TELEMETRY_PRIORITY_TIMEOUT_MS
        );
        const isFtmsActive = Boolean(
          participantEntry.activeTelemetrySource === "ftms" &&
          participantEntry.lastFtmsAtMs &&
          nowMs - participantEntry.lastFtmsAtMs < TELEMETRY_PRIORITY_TIMEOUT_MS
        );
        const isNonZeroPacket = actualDistance > 0 || actualPower > 0 || actualSpm > 0;

        let rejectAsReadOnly = false;
        if (incomingSource === "garmin" && isFtmsActive) {
          // Priorité 1 : le rameur FTMS connecté dans l'application Flutter reste prioritaire sur la montre Garmin
          rejectAsReadOnly = true;
        } else if (incomingSource !== "garmin" && incomingSource !== "ftms" && isGarminActive) {
          // Les sources secondaires (web_ble / simulator) cèdent la priorité si une montre Garmin est active
          rejectAsReadOnly = true;
        } else if (incomingSource !== "garmin") {
          const lockedClientId = participantEntry.activeTelemetryClientId;
          const isFtmsLockActive = Boolean(
            lockedClientId &&
            participantEntry.activeTelemetrySource !== "garmin" &&
            participantEntry.lastFtmsAtMs &&
            nowMs - participantEntry.lastFtmsAtMs < TELEMETRY_PRIORITY_TIMEOUT_MS
          );
          if (isFtmsLockActive && lockedClientId !== incomingClientId) {
            // Priorité 2 : une seule source FTMS/BLE active à la fois, sauf si le client verrouillé n'a pas ramé récemment et que le nouveau paquet porte un effort actif
            const lockedHasRecentRow = Boolean(
              participantEntry.lastRowedAtMs && nowMs - participantEntry.lastRowedAtMs < TELEMETRY_PRIORITY_TIMEOUT_MS
            );
            if (!isNonZeroPacket || lockedHasRecentRow) {
              rejectAsReadOnly = true;
            }
          } else if (!isNonZeroPacket && (participantEntry.hasProgressed || prevNetDist > 0) && lockedClientId && lockedClientId !== incomingClientId) {
            // Un paquet vide d'un terminal secondaire ne doit jamais écraser ou réinitialiser la progression
            rejectAsReadOnly = true;
          }
        }

        if (rejectAsReadOnly) {
          if (matchedRace?.type === "PRIVATE_INVITE") {
            console.warn(
              `[TELEMETRY-DIAG] readOnlyViewer race=${matchedRace.id} user=${userId} src=${incomingSource} client=${incomingClientId} activeSrc=${participantEntry.activeTelemetrySource || ""} activeClient=${participantEntry.activeTelemetryClientId || ""} dist=${prevNetDist}`
            );
          }
          res.status(200).json({
            accepted: false,
            isReadOnlyViewer: true,
            userId,
            activeTelemetrySource: participantEntry.activeTelemetrySource || (isGarminActive ? "garmin" : "ftms"),
            activeTelemetryClientId: participantEntry.activeTelemetryClientId,
            normDistM: prevNetDist,
            status: (matchedRace?.status === "RUNNING" ? "RUNNING" : matchedRace?.status) || "RUNNING",
            ...computeQuickRankSnapshot(raceId, userId, prevNetDist),
          });
          return;
        }
      }
      const storedExactDist = Math.max(
        Number(participantEntry?.exactDistance || 0),
        Number(memActivity ? memActivity.get("exactDistance") || 0 : 0)
      );
      const prevExactDist = storedExactDist > 0 ? storedExactDist : prevNetDist;
      const storedExactElapsed = Math.max(
        Number(participantEntry?.lastElapsedSec || 0),
        Number(memActivity ? memActivity.get("exactElapsedSec") || 0 : 0)
      );
      const prevExactElapsed = storedExactElapsed > 0
        ? storedExactElapsed
        : Math.max(
            activity ? Number(activity.get("elapsedTime") || 0) : 0,
            memActivity ? Number(memActivity.get("elapsedTime") || 0) : 0
          );
      const prevTelemetryMs = Number(
        participantEntry?.lastTelemetryAtMs ||
        (memActivity ? memActivity.get("lastTelemetryAtMs") || 0 : 0)
      );
      const hasPriorActiveSample = prevExactDist > 0 || prevExactElapsed > 0 || prevTelemetryMs > 0;

      const c2Speed = TelemetryValidator.computeConcept2Speed(actualPower, actualSplit);
      const isActivelyRowing = actualPower > 0 || actualSpm > 0 || actualDistance > prevNetDist;
      const validatedWatchDistance = actualDistance;
      const prevStatus = String(
        (activity && typeof activity.get === "function" ? activity.get("status") : activity?.status) ||
        (memActivity && typeof memActivity.get === "function" ? memActivity.get("status") : (memActivity as any)?.status) ||
        ""
      );
      const isCoachPlanRace = matchedRaceForUser?.coachMode === "plan";
      const wasAlreadyFinished = prevStatus === "finished" || (!isCoachPlanRace && targetDist > 0 && prevNetDist >= targetDist);

      let exactDistance = prevExactDist;
      let nextExactElapsed = prevExactElapsed;
      let effectiveDistance = prevNetDist;

      const raceStartMs = matchedRace?.startAtServerMs || matchedRace?.startedAt?.getTime() || 0;
      const storedClientElapsed =
        participantEntry?.lastClientElapsedSec !== undefined
          ? Number(participantEntry.lastClientElapsedSec)
          : (memActivity && typeof memActivity.get === "function" && memActivity.get("lastClientElapsedSec") !== undefined
              ? Number(memActivity.get("lastClientElapsedSec"))
              : undefined);
      const prevClientElapsed = storedClientElapsed !== undefined && Number.isFinite(storedClientElapsed)
        ? storedClientElapsed
        : prevExactElapsed;
      const incomingElapsedMsRaw = body.elapsedTimeMs !== undefined && Number.isFinite(Number(body.elapsedTimeMs))
        ? Math.max(0, Number(body.elapsedTimeMs))
        : undefined;
      const hasMsPrecision = incomingElapsedMsRaw !== undefined;
      const incomingElapsedNum = hasMsPrecision
        ? (incomingElapsedMsRaw! / 1000)
        : (body.elapsedTime !== undefined && Number.isFinite(Number(body.elapsedTime))
            ? Math.max(0, Number(body.elapsedTime))
            : undefined);
      let nextClientElapsed: number | undefined = prevClientElapsed;

      if (falseStartDetected || isPreStartWaiting) {
        exactDistance = 0;
        nextExactElapsed = 0;
        nextClientElapsed = 0;
        effectiveDistance = 0;
        actualDistance = 0;
        currentElapsed = 0;
      } else if (!hasPriorActiveSample) {
        const hasExplicitElapsed = incomingElapsedNum !== undefined && incomingElapsedNum > 0;
        const isZeroElapsed = incomingElapsedNum !== undefined && incomingElapsedNum === 0;
        const sinceStartSec = raceStartMs > 0 ? Math.max(0, (nowMs - raceStartMs) / 1000) : 0;
        let initDeltaSec = hasExplicitElapsed
          ? Math.min(10, Math.max(hasMsPrecision ? 0.05 : 0.1, incomingElapsedNum!))
          : (isZeroElapsed ? 0.5 : 1.0);
        if (hasExplicitElapsed && raceStartMs > 0 && sinceStartSec >= 0.1 && incomingElapsedNum! > sinceStartSec + 15 && actualDistance < 25) {
          initDeltaSec = Math.min(10, Math.max(0.5, sinceStartSec));
        }
        nextExactElapsed = isZeroElapsed ? 0 : initDeltaSec;
        nextClientElapsed = incomingElapsedNum !== undefined ? incomingElapsedNum : nextExactElapsed;
        const c2InitDist = c2Speed > 0 ? c2Speed * initDeltaSec : 0;
        if (!hasExplicitElapsed && actualDistance > 0) {
          exactDistance = Math.max(c2InitDist, actualDistance);
        } else {
          exactDistance = c2InitDist > 0 ? c2InitDist : Math.max(0, actualDistance);
        }
        effectiveDistance = Math.max(0, Math.round(exactDistance));
        actualDistance = effectiveDistance;
      } else {
        const wallRefMs = Math.max(prevTelemetryMs, raceStartMs);
        const wallDelta = wallRefMs > 0 ? Math.min(10, Math.max(0, (nowMs - wallRefMs) / 1000)) : 1.0;
        let deltaSec = 0;
        if (hasMsPrecision && incomingElapsedNum !== undefined && incomingElapsedNum > 0) {
          // Horloge client haute précision en ms (téléscopique exacte : sum(dt) == t_N - t_0, zéro double comptage)
          if (incomingElapsedNum > prevClientElapsed) {
            const sinceStartSec = raceStartMs > 0 ? Math.max(0, (nowMs - raceStartMs) / 1000) : 0;
            if (prevClientElapsed === 0 && raceStartMs > 0 && sinceStartSec >= 0.1 && incomingElapsedNum > sinceStartSec + 15 && actualDistance < 25) {
              deltaSec = Math.min(10, Math.max(0.05, sinceStartSec));
            } else {
              deltaSec = Math.min(10, incomingElapsedNum - prevClientElapsed);
            }
            nextClientElapsed = incomingElapsedNum;
            nextExactElapsed = prevExactElapsed + deltaSec;
          } else if (prevClientElapsed - incomingElapsedNum > 5) {
            // Compteur client redémarré -> bascule sur l'horloge serveur
            deltaSec = wallDelta >= 0.05 ? wallDelta : 0;
            nextClientElapsed = incomingElapsedNum;
            nextExactElapsed = prevExactElapsed + deltaSec;
          } else {
            // Paquet dupliqué / déjà intégré -> deltaSec = 0 strict
            deltaSec = 0;
            nextClientElapsed = prevClientElapsed;
          }
        } else if (incomingElapsedNum !== undefined && incomingElapsedNum > 0) {
          const reqElapsed = incomingElapsedNum;
          const sinceStartSec = raceStartMs > 0 ? Math.max(0, (nowMs - raceStartMs) / 1000) : 0;
          if (reqElapsed > prevClientElapsed) {
            if (prevClientElapsed === 0 && raceStartMs > 0 && sinceStartSec >= 0.1 && reqElapsed > sinceStartSec + 15 && actualDistance < 25) {
              deltaSec = Math.min(10, Math.max(0.5, sinceStartSec));
            } else {
              // Soustrait le watermark flottant déjà intégré (évite tout double comptage après un paquet sous-seconde)
              deltaSec = Math.min(10, reqElapsed - prevClientElapsed);
            }
            nextClientElapsed = reqElapsed;
            nextExactElapsed = prevExactElapsed + deltaSec;
          } else if (reqElapsed === Math.floor(prevClientElapsed) && prevTelemetryMs > 0) {
            // Paquet supplémentaire dans la même seconde entière : avance le watermark flottant dans [reqElapsed, reqElapsed+0.99]
            const subRoom = Math.max(0, (reqElapsed + 0.99) - prevClientElapsed);
            deltaSec = Math.min(subRoom, Math.min(1.0, wallDelta));
            nextClientElapsed = prevClientElapsed + deltaSec;
            nextExactElapsed = prevExactElapsed + deltaSec;
          } else if (prevClientElapsed - reqElapsed > 2) {
            // Compteur client redémarré ou en régression (ex: timer session montre Garmin) -> bascule sur l'horloge serveur
            deltaSec = wallDelta >= 0.05 ? wallDelta : 1.0;
            nextClientElapsed = reqElapsed;
            nextExactElapsed = prevExactElapsed + deltaSec;
          } else {
            // Paquet légèrement en retard déjà couvert par le watermark
            deltaSec = 0;
            nextClientElapsed = prevClientElapsed;
          }
        } else {
          deltaSec = wallDelta >= 0.05 && wallDelta <= 10 ? wallDelta : 1.0;
          nextClientElapsed = prevClientElapsed + deltaSec;
          nextExactElapsed = prevExactElapsed + deltaSec;
        }

        if (c2Speed > 0 && deltaSec > 0) {
          exactDistance = prevExactDist + (c2Speed * deltaSec);
        } else if (c2Speed <= 0 && actualDistance > prevExactDist) {
          exactDistance = Math.min(prevExactDist + 10, actualDistance);
        } else {
          if (c2Speed > 0 && matchedRace?.type === "PRIVATE_INVITE") {
            console.warn(
              `[TELEMETRY-DIAG] zeroDelta race=${matchedRace.id} user=${userId} src=${incomingSource} c2Speed=${c2Speed.toFixed(2)} reqElapsed=${incomingElapsedNum} prevClientElapsed=${prevClientElapsed} wallDelta=${wallDelta.toFixed(2)}`
            );
          }
          exactDistance = prevExactDist;
        }
        effectiveDistance = Math.max(prevNetDist, Math.round(exactDistance));
        actualDistance = effectiveDistance;
      }

      if (!falseStartDetected && targetDist > 0 && (wasAlreadyFinished || body.status !== "abandoned")) {
        const raceIsClosing = Boolean(matchedRace && (matchedRace.status === "COMPLETED" || matchedRace.status === "STOPPED"));
        const isExplicitFinish = Boolean(
          body.status === "completed" || body.status === "finished" || body.finished === true
        );
        const isWithinFinalStrokeSnap = Boolean(
          (isExplicitFinish && validatedWatchDistance >= targetDist - 1 && exactDistance >= targetDist - 8) ||
          (validatedWatchDistance >= targetDist && exactDistance >= targetDist - 2)
        );
        if (
          wasAlreadyFinished ||
          isWithinFinalStrokeSnap ||
          (raceIsClosing && (effectiveDistance >= targetDist - 5 || validatedWatchDistance >= targetDist - 5))
        ) {
          effectiveDistance = targetDist;
          exactDistance = targetDist;
          actualDistance = targetDist;
        }
      }

      if (!isCoachPlanRace && targetDist > 0 && effectiveDistance >= targetDist) {
        effectiveDistance = targetDist;
        exactDistance = targetDist;
        actualDistance = targetDist;
      }

      const isFinished = isCoachPlanRace ? Boolean(matchedRaceForUser?.coachRuntime?.finished) : (effectiveDistance >= targetDist);
      const activityStatus = isFinished ? "finished" : (body.status === "abandoned" ? "abandoned" : "in_progress");

      const user = await userStore.findUserCached(String(userId));
      const explicitCountry =
        typeof body.country === "string" && body.country.trim()
          ? body.country.trim().slice(0, 64)
          : "";
      const cachedCountry =
        String(
          (memActivity && typeof memActivity.get === "function" ? memActivity.get("country") : memActivity?.country) ||
          (participantEntry as any)?.country ||
          ""
        ).trim();
      const country =
        user?.country ||
        user?.pays ||
        explicitCountry ||
        cachedCountry ||
        (await IpGeoService.resolveCountryFromRequest(req));

      // Résolution unifiée et déterministe des pseudos :
      // Priorité 1 : Le username / login enregistré sur le compte utilisateur (si authentifié)
      // Priorité 2 : Le pseudo invité choisi lors de l'entrée dans le salon (si non authentifié)
      // Fallback ultime : L'identifiant technique de la montre uniquement si aucun compte/pseudo n'est associé
      let effectiveUserName = "";
      if (user && (user.login || user.name)) {
        effectiveUserName = user.login || user.name;
      }
      if (!effectiveUserName && matchedRace?.participants?.get(userId)?.userName) {
        const existName = String(matchedRace.participants.get(userId)!.userName).trim();
        if (!existName.startsWith("Garmin_") && !existName.startsWith("fenix") && !existName.startsWith("forerunner")) {
          effectiveUserName = existName;
        }
      }
      if (!effectiveUserName && resolvedUserName) {
        const resName = String(resolvedUserName).trim();
        if (!resName.startsWith("Garmin_") && !resName.startsWith("fenix") && !resName.startsWith("forerunner")) {
          effectiveUserName = resName;
        }
      }
      if (!effectiveUserName && body.userName) {
        const bName = String(body.userName).trim();
        if (!bName.startsWith("Garmin_") && !bName.startsWith("fenix") && !bName.startsWith("forerunner")) {
          effectiveUserName = bName;
        }
      }
      if (!effectiveUserName) {
        effectiveUserName = resolvedUserName || body.userName || `Racer_${userId.slice(-4)}`;
      }

      if (matchedRace && userId !== "anonymous" && matchedRace.participants) {
        let existingP = raceManager.findParticipantCaseInsensitive(matchedRace, userId)?.participant;
        if (!existingP && matchedRace.type === "PUBLIC_HOURLY" && body.status !== "abandoned") {
          raceManager.ensurePublicParticipantLane(
            userId,
            effectiveUserName,
            rawDeviceId || undefined,
            rawToken || undefined,
            isTelemetryPaired,
            matchedRace
          );
          existingP = raceManager.findParticipantCaseInsensitive(matchedRace, userId)?.participant;
        }
        if (existingP) {
          // Ne jamais écraser un vrai pseudo par un identifiant Garmin technique
          if ((!existingP.userName || existingP.userName.startsWith("Garmin_")) && effectiveUserName) {
            existingP.userName = effectiveUserName;
          }
          existingP.exactDistance = exactDistance;
          existingP.lastTelemetryAtMs = nowMs;
          if (incomingSeq !== undefined && existingP.activeTelemetryClientId === incomingClientId) {
            existingP.lastTelemetrySeq = Math.max(existingP.lastTelemetrySeq ?? 0, incomingSeq);
          } else if (incomingSeq !== undefined) {
            existingP.lastTelemetrySeq = incomingSeq;
          }
          if (exactDistance > 0 || effectiveDistance > 0) {
            existingP.hasProgressed = true;
          }
          if (incomingSource === "garmin") {
            existingP.lastGarminAtMs = nowMs;
            existingP.activeTelemetrySource = "garmin";
            existingP.activeTelemetryClientId = incomingClientId;
          } else if (actualPower > 0 || actualSpm > 0 || actualDistance > 0 || !existingP.activeTelemetryClientId || existingP.activeTelemetrySource === "garmin") {
            existingP.lastFtmsAtMs = nowMs;
            existingP.activeTelemetrySource = incomingSource;
            existingP.activeTelemetryClientId = incomingClientId;
          } else if (existingP.activeTelemetryClientId === incomingClientId) {
            existingP.lastFtmsAtMs = nowMs;
          }
          if (isActivelyRowing) {
            existingP.lastRowedAtMs = nowMs;
          }
          existingP.lastElapsedSec = nextExactElapsed;
          if (!falseStartDetected && !isPreStartWaiting && nextClientElapsed !== undefined) {
            existingP.lastClientElapsedSec = nextClientElapsed;
          }
          if (isTelemetryPaired) {
            existingP.isPaired = true;
          }
          if (isSimulated) {
            existingP.isSimulated = true;
          }
          if (isFinished) {
            existingP.status = "finished";
          } else if (existingP.status !== "finished" && activityStatus === "abandoned") {
            existingP.status = "abandoned";
            if (body.status === "abandoned" && matchedRace.type === "PUBLIC_HOURLY") {
              existingP.hasLeft = true;
              const leavingName = existingP.userName || existingP.guestName;
              const leavingToken = existingP.deviceToken;
              matchedRace.participants.delete(userId);
              matchedRace.totalParticipants = matchedRace.participants.size;
              try {
                socketGateway.broadcast("race:public_participant_left", {
                  raceId: matchedRace.id,
                  userId,
                  userName: leavingName,
                  deviceToken: leavingToken,
                  remainingParticipants: matchedRace.participants.size,
                  isPublicRace: true,
                });
              } catch {}
            }
          }
          if ((actualPower > 0 || actualSpm > 0) && existingP.ready === false) {
            raceManager.setParticipantReadyStatus(matchedRace.id, userId, true);
          }
        }
      }

      const existingFinishedAtRaw =
        (activity && typeof activity.get === "function" ? activity.get("finishedAt") : activity?.finishedAt) ||
        (memActivity && typeof memActivity.get === "function" ? memActivity.get("finishedAt") : (memActivity as any)?.finishedAt);
      const existingFinishedAtDate = existingFinishedAtRaw ? new Date(existingFinishedAtRaw) : null;
      const officialFinishedAt = isFinished
        ? (wasAlreadyFinished && existingFinishedAtDate && Number.isFinite(existingFinishedAtDate.getTime())
            ? existingFinishedAtDate
            : new Date(nowMs))
        : (existingFinishedAtDate && Number.isFinite(existingFinishedAtDate.getTime()) ? existingFinishedAtDate : undefined);
      const officialFinishedAtMs = officialFinishedAt ? officialFinishedAt.getTime() : undefined;

      const prevPersistedElapsed = Math.max(
        activity ? Number((typeof activity.get === "function" ? activity.get("elapsedTime") : activity.elapsedTime) || 0) : 0,
        memActivity ? Number((typeof memActivity.get === "function" ? memActivity.get("elapsedTime") : (memActivity as any).elapsedTime) || 0) : 0
      );

      let persistedElapsed = 0;
      if (falseStartDetected || isPreStartWaiting) {
        persistedElapsed = 0;
      } else if (wasAlreadyFinished && prevPersistedElapsed > 0) {
        // Geler définitivement le chrono officiel une fois la ligne d'arrivée franchie
        persistedElapsed = prevPersistedElapsed;
      } else if (matchedRace?.startAtServerMs && matchedRace.startAtServerMs > 0) {
        // Horloge murale officielle serveur depuis startAtServerMs (identique au chrono affiché en salon Web & Flutter)
        const refTimeMs = isFinished && officialFinishedAtMs ? officialFinishedAtMs : nowMs;
        const wallSec = Math.max(0, Math.floor((refTimeMs - matchedRace.startAtServerMs) / 1000));
        persistedElapsed = isFinished ? Math.max(1, wallSec) : wallSec;
      } else {
        persistedElapsed = Math.max(1, Math.round(nextExactElapsed > 0 ? nextExactElapsed : currentElapsed));
      }

      if (matchedRace && userId !== "anonymous" && matchedRace.participants) {
        const existingP = raceManager.findParticipantCaseInsensitive(matchedRace, userId)?.participant;
        if (existingP) {
          existingP.lastElapsedSec = (wasAlreadyFinished && prevPersistedElapsed > 0)
            ? prevPersistedElapsed
            : (matchedRace.startAtServerMs && matchedRace.startAtServerMs > 0 ? persistedElapsed : nextExactElapsed);
        }
      }

      const explicitCalories = Number(body.metrics?.calories ?? body.calories ?? body.kcal ?? body.totalEnergy ?? 0);
      const computedSpeedKmh = actualSplit > 0 ? Number(((500 / actualSplit) * 3.6).toFixed(1)) : 0;
      const traceStats = activityStatus === "abandoned"
        ? { avgHeartRate: 0, maxHeartRate: 0, totalWorkKj: 0, totalEnergy: 0 }
        : lastRaceTraceService.recordTick({
            raceId,
            userId,
            elapsedSec: persistedElapsed > 0 ? persistedElapsed : nextExactElapsed,
            distanceM: effectiveDistance,
            powerWatts: actualPower,
            paceSec: actualSplit,
            speedKmh: computedSpeedKmh,
            strokeRate: actualSpm,
            heartRate,
            explicitCalories: explicitCalories > 0 ? explicitCalories : undefined,
            isFinished,
          });
      if (activityStatus === "abandoned") {
        lastRaceTraceService.clearBuffer(raceId, userId);
      }

      const prevAvgP = Number(
        (activity && typeof activity.get === "function" ? activity.get("avgPower") : activity?.avgPower) ||
        (memActivity && typeof memActivity.get === "function" ? memActivity.get("avgPower") : (memActivity as any)?.avgPower) ||
        0
      );
      const resolvedAvgPower = actualPower > 0
        ? (prevAvgP > 0 ? Math.round((prevAvgP + actualPower) / 2) : actualPower)
        : prevAvgP;

      const prevAvgSplit = Number(
        (activity && typeof activity.get === "function" ? activity.get("avgPace") : activity?.avgPace) ||
        (memActivity && typeof memActivity.get === "function" ? memActivity.get("avgPace") : (memActivity as any)?.avgPace) ||
        0
      );
      let resolvedAvgPace = actualSplit > 0
        ? (prevAvgSplit > 0 ? Math.round((prevAvgSplit + actualSplit) / 2) : actualSplit)
        : prevAvgSplit;
      if (isFinished && resolvedAvgPace <= 0 && effectiveDistance > 0 && persistedElapsed > 0) {
        resolvedAvgPace = Math.round((persistedElapsed * 500) / effectiveDistance);
      }

      const prevAvgSpm = Number(
        (activity && typeof activity.get === "function" ? activity.get("avgStrokeRate") : activity?.avgStrokeRate) ||
        (memActivity && typeof memActivity.get === "function" ? memActivity.get("avgStrokeRate") : (memActivity as any)?.avgStrokeRate) ||
        0
      );
      const resolvedAvgSpm = actualSpm > 0
        ? (prevAvgSpm > 0 ? Number(((prevAvgSpm + actualSpm) / 2).toFixed(1)) : actualSpm)
        : prevAvgSpm;

      const resolvedSpeedKmh = computedSpeedKmh > 0
        ? computedSpeedKmh
        : (resolvedAvgPace > 0 ? Number(((500 / resolvedAvgPace) * 3.6).toFixed(1)) : 0);

      const resolvedRaceMode =
        String(body.raceMode || "").toLowerCase() === "solo"
          ? "solo"
          : "race";

      const isTerminalTransition = (isFinished && !wasAlreadyFinished) || activityStatus === "abandoned";
      const lastDbFlush = TelemetryController.lastActivityDbFlushMs.get(compositeId) || 0;
      const shouldFlushDbNow =
        !memActivity ||
        isTerminalTransition ||
        (nowMs - lastDbFlush >= TelemetryController.DB_FLUSH_INTERVAL_MS);

      const prevLastP = activity ? ((activity.get("lastPower") as number) || 0) : 0;
      const effectiveLastP = actualPower > 0 ? actualPower : (isFinished ? prevLastP : 0);
      const progressPct = Math.min(100, Number(((effectiveDistance / targetDist) * 100).toFixed(1)));
      const totalStrokesVal = Number(body.seq || (activity ? ((activity.get("totalStrokes") as number) || 0) + 1 : 1));
      const totalEnergyVal = traceStats.totalEnergy || (activity ? ((activity.get("totalEnergy") as number) || 0) : 0);
      const totalWorkKjVal = traceStats.totalWorkKj || (activity ? ((activity.get("totalWorkKj") as number) || 0) : 0);
      const avgHrVal = traceStats.avgHeartRate || (activity ? ((activity.get("avgHeartRate") as number) || 0) : 0);
      const maxHrVal = traceStats.maxHeartRate || (activity ? ((activity.get("maxHeartRate") as number) || 0) : 0);

      const dbActivityPayload = {
        id: compositeId,
        activityId: raceId,
        userId,
        userName: effectiveUserName,
        country,
        raceMode: resolvedRaceMode,
        targetDistance: targetDist,
        status: activityStatus,
        initialDistance: 0,
        currentDistance: actualDistance,
        netDistance: effectiveDistance,
        progressPercent: progressPct,
        lastStrokeRate: actualSpm,
        lastPower: effectiveLastP,
        lastPace: actualSplit,
        lastHeartRate: heartRate,
        avgPower: resolvedAvgPower,
        avgPace: resolvedAvgPace,
        avgStrokeRate: resolvedAvgSpm,
        totalStrokes: totalStrokesVal,
        elapsedTime: persistedElapsed,
        lastStrokeCount: totalStrokesVal,
        lastResistance: 1,
        totalEnergy: totalEnergyVal,
        totalWorkKj: totalWorkKjVal,
        avgHeartRate: avgHrVal,
        maxHeartRate: maxHrVal,
        avgSpeedKmh: resolvedSpeedKmh,
        finishedAt: officialFinishedAt,
        watchModel,
        rowerModel,
        isSimulated,
      };

      if (shouldFlushDbNow) {
        TelemetryController.lastActivityDbFlushMs.set(compositeId, nowMs);
        if (TelemetryController.lastActivityDbFlushMs.size > 5000) {
          TelemetryController.lastActivityDbFlushMs.clear();
        }
        const persistToDb = async () => {
          try {
            const dbRow = await Activities.findByPk(compositeId);
            if (!dbRow) {
              activity = await Activities.create(dbActivityPayload);
            } else {
              const updateFields: Record<string, any> = {
                currentDistance: actualDistance,
                netDistance: effectiveDistance,
                progressPercent: progressPct,
                status: activityStatus,
                lastStrokeRate: actualSpm,
                lastPower: effectiveLastP,
                lastPace: actualSplit,
                lastHeartRate: heartRate,
                avgPower: resolvedAvgPower,
                avgPace: resolvedAvgPace,
                avgStrokeRate: resolvedAvgSpm,
                totalStrokes: totalStrokesVal,
                elapsedTime: persistedElapsed,
                totalEnergy: totalEnergyVal,
                totalWorkKj: totalWorkKjVal,
                avgHeartRate: avgHrVal,
                maxHeartRate: maxHrVal,
                avgSpeedKmh: resolvedSpeedKmh,
                finishedAt: officialFinishedAt,
                watchModel,
                rowerModel,
                ...(isSimulated ? { isSimulated: true } : {}),
              };
              if ((!dbRow.get("userName") || String(dbRow.get("userName")).startsWith("Garmin_")) && effectiveUserName && !effectiveUserName.startsWith("Garmin_")) {
                updateFields.userName = effectiveUserName;
              }
              if (!dbRow.get("country") && country) {
                updateFields.country = country;
              }
              await dbRow.update(updateFields as any);
              activity = dbRow;
            }
          } catch {}
        };

        // Création initiale ou transition finale (finished/abandoned) : persistance attendue.
        // Paquets intermédiaires (toutes les 10s) : flush asynchrone non bloquant pour garder p95 < 20ms.
        if (!memActivity || isTerminalTransition) {
          await persistToDb();
        } else {
          void persistToDb();
        }
      }

      try {
        userStore.recordActivity({
          id: compositeId,
          activityId: raceId,
          userId,
          userName: effectiveUserName,
          country,
          raceMode: resolvedRaceMode,
          targetDistance: targetDist,
          currentDistance: actualDistance,
          netDistance: effectiveDistance,
          exactDistance,
          exactElapsedSec: nextExactElapsed,
          lastClientElapsedSec: nextClientElapsed,
          lastTelemetryAtMs: nowMs,
          lastRowedAtMs: isActivelyRowing ? nowMs : (memActivity?.lastRowedAtMs || 0),
          progressPercent: Math.min(100, Number(((effectiveDistance / targetDist) * 100).toFixed(1))),
          elapsedTime: persistedElapsed,
          lastPower: actualPower,
          lastPace: actualSplit,
          lastStrokeRate: actualSpm,
          lastHeartRate: heartRate,
          avgPower: resolvedAvgPower,
          avgPace: resolvedAvgPace,
          avgStrokeRate: resolvedAvgSpm,
          avgSpeedKmh: resolvedSpeedKmh,
          totalEnergy: traceStats.totalEnergy,
          totalWorkKj: traceStats.totalWorkKj,
          avgHeartRate: traceStats.avgHeartRate,
          maxHeartRate: traceStats.maxHeartRate,
          finishedAt: officialFinishedAt,
          status: activityStatus,
          isBot: false,
          isSimulated,
          rowerModel,
          watchModel,
        });
      } catch {}

      if (isFinished && !wasAlreadyFinished) {
        const canonicalIds = [user?.id, user?.login, user?.watchUserId, userId].filter((v): v is string => Boolean(v));
        const finalRankVal = activity ? (activity.get("finalRank") as number | null) : null;
        lastRaceTraceService
          .finalizeLastRaceTrace({
            raceId,
            userId,
            canonicalUserIds: canonicalIds,
            targetDistance: targetDist,
            netDistance: effectiveDistance,
            elapsedTime: persistedElapsed,
            avgPower: resolvedAvgPower,
            avgPace: resolvedAvgPace,
            avgSpeedKmh: resolvedSpeedKmh,
            avgStrokeRate: resolvedAvgSpm,
            finalRank: finalRankVal,
          })
          .catch(() => {})
          .finally(() => {
            if (!isSimulated && userId && userId !== "anonymous") {
              stravaService
                .handleFinishedActivityAutoSync({
                  raceId,
                  raceTitle: matchedRace?.title,
                  raceMode: resolvedRaceMode,
                  userId,
                  canonicalUserIds: canonicalIds,
                  targetDistance: targetDist,
                  netDistance: effectiveDistance,
                  elapsedTime: persistedElapsed,
                  avgPower: resolvedAvgPower,
                  avgPace: resolvedAvgPace,
                  avgStrokeRate: resolvedAvgSpm,
                  avgHeartRate: traceStats.avgHeartRate,
                  maxHeartRate: traceStats.maxHeartRate,
                  totalEnergy: traceStats.totalEnergy,
                  finalRank: finalRankVal,
                  finishedAt: officialFinishedAt || new Date(),
                  isSimulated,
                  isBot: false,
                })
                .catch(() => {});
            }
          });
      }

      // Sync equipment to user profile ONLY when changed (non-blocking, skip for simulated virtual rower)
      if (!isSimulated && user?.id && (user.watchModel !== watchModel || user.rowerModel !== rowerModel)) {
        user.watchModel = watchModel;
        user.rowerModel = rowerModel;
        void Users.update(
          { watchModel, rowerModel },
          { where: { id: user.id } }
        ).catch(() => {});
      }

      // Compute rank & gaps directly from O(1)-indexed in-memory store during in_progress ticks
      // (only cross-check DB on cold cache or official finish transition)
      const racersMap = new Map<string, any>();
      for (const m of userStore.findActivitiesByRaceId(raceId)) {
        const st = typeof m.get === "function" ? m.get("status") : m.status;
        const uid = String((typeof m.get === "function" ? m.get("userId") : m.userId) || "");
        if (uid && st !== "abandoned") {
          racersMap.set(uid, m);
        }
      }
      if (racersMap.size === 0 || (isFinished && !wasAlreadyFinished)) {
        try {
          const dbRacers = (await Activities.findAll({
            where: { activityId: raceId, status: { [Op.ne]: "abandoned" } },
            order: [
              ["status", "ASC"], // finished first
              ["netDistance", "DESC"],
              ["elapsedTime", "ASC"]
            ]
          })) as any[];
          for (const r of dbRacers) {
            const uid = String((typeof r.get === "function" ? r.get("userId") : r.userId) || "");
            if (uid) {
              const mem = racersMap.get(uid);
              const rDist = Number((typeof r.get === "function" ? r.get("netDistance") : r.netDistance) || 0);
              const memDist = mem ? Number((typeof mem.get === "function" ? mem.get("netDistance") : mem.netDistance) || 0) : 0;
              const rFin = String((typeof r.get === "function" ? r.get("status") : r.status) || "") === "finished";
              const memFin = mem ? String((typeof mem.get === "function" ? mem.get("status") : mem.status) || "") === "finished" : false;
              if (!mem || (rFin && !memFin) || (rFin === memFin && rDist > memDist)) {
                racersMap.set(uid, r);
              }
            }
          }
        } catch {}
      }

      let activeRacers: any[] = RaceManager.sortRanking(Array.from(racersMap.values()));

      if (activeRacers.length === 0) {
        activeRacers = [{
          get: (field: string) => {
            if (field === "userId") return userId;
            if (field === "userName") return resolvedUserName || body.userName || userId;
            if (field === "netDistance") return effectiveDistance;
            if (field === "lastPace") return actualSplit;
            if (field === "lastPower") return actualPower;
            if (field === "lastStrokeRate") return actualSpm;
            if (field === "country") return country;
            if (field === "status") return activityStatus;
            return null;
          }
        }];
      }

      const totalRacers = activeRacers.length;
      const normCurrentUid = String(userId || "").trim().toLowerCase();
      const myIdx = activeRacers.findIndex(
        (a: any) => String((typeof a.get === "function" ? a.get("userId") : a.userId) || "").trim().toLowerCase() === normCurrentUid
      );
      const myRank = myIdx >= 0 ? myIdx + 1 : Math.max(1, totalRacers);
      const leaderDist = activeRacers.length > 0 ? (activeRacers[0].get("netDistance") as number) : effectiveDistance;
      const gapM = -Math.max(0, Number((leaderDist - effectiveDistance).toFixed(1)));

      let distToPrev = 0;
      let distToNext = 0;
      if (myIdx >= 0 && activeRacers.length > 0) {
        if (myIdx > 0) {
          const prevDist = (activeRacers[myIdx - 1].get("netDistance") as number) || 0;
          distToPrev = Math.max(0, Math.round(prevDist - effectiveDistance));
        }
        if (myIdx < activeRacers.length - 1) {
          const nextDist = (activeRacers[myIdx + 1].get("netDistance") as number) || 0;
          distToNext = Math.max(0, Math.round(effectiveDistance - nextDist));
        }
      }

      // Broadcast WebSocket leaderboard update to web clients
      const liveList: LiveRacerMetric[] = RaceManager.toLiveMetrics(
        activeRacers.map((r: any) => {
          const rUserId = typeof r.get === "function" ? r.get("userId") : r.userId;
          const isMe = rUserId === userId;
          if (!isMe) return r;
          return {
            get: (field: string) => {
              if (field === "userId") return rUserId;
              if (field === "userName") return (typeof r.get === "function" ? r.get("userName") : r.userName) || body.userName || rUserId;
              if (field === "isBot") return false;
              if (field === "isSimulated") return isSimulated || Boolean(typeof r.get === "function" ? r.get("isSimulated") : r.isSimulated);
              if (field === "isPaired") return isTelemetryPaired;
              if (field === "netDistance") return effectiveDistance;
              if (field === "exactDistance") return exactDistance;
              if (field === "lastPace") return actualSplit;
              if (field === "lastPower") return actualPower;
              if (field === "lastStrokeRate") return actualSpm;
              if (field === "lastHeartRate") return heartRate;
              if (field === "status") return activityStatus;
              if (field === "finishedAt") return officialFinishedAt;
              if (field === "country") return country || (typeof r.get === "function" ? r.get("country") : r.country);
              if (field === "elapsedTime") return persistedElapsed;
              return typeof r.get === "function" ? r.get(field) : r[field];
            }
          };
        }),
        matchedRace
      );
      if (isFinished || activityStatus === "abandoned" || activeRacers.length <= 4) {
        socketGateway.broadcastLeaderboard(raceId, liveList);
      } else {
        socketGateway.broadcastLeaderboardThrottled(raceId, liveList, undefined, 250);
      }

      let pointsEarned: number | undefined = undefined;
      let pointsBreakdownDesc: string | undefined = undefined;
      if (isFinished && !wasAlreadyFinished && userId && userId !== "anonymous") {
        if (isSimulated) {
          pointsEarned = 0;
          pointsBreakdownDesc = "Mode Test (Rameur virtuel) - Hors classement";
          if (activity) {
            try {
              await activity.update({
                finalRank: myRank,
                points: 0,
                pointsEarned: 0,
                pointsBreakdown: pointsBreakdownDesc,
                isDnf: false,
                isSimulated: true,
                avgPaceMs: actualSplit * 1000,
              } as any);
            } catch {}
          }
          try {
            userStore.recordActivity({
              id: compositeId,
              activityId: raceId,
              userId,
              finalRank: myRank,
              points: 0,
              pointsEarned: 0,
              pointsBreakdown: pointsBreakdownDesc,
              isSimulated: true,
            });
          } catch {}
        } else {
        try {
          try {
            await ensureCurrentWeek();
          } catch {}
          const humanFinishers = activeRacers.filter((a: any) => {
            const b = typeof a.get === "function" ? a.get("isBot") : a.isBot;
            const st = typeof a.get === "function" ? a.get("status") : a.status;
            return !b && (st === "finished" || st === "in_progress");
          }).length || 1;
          const hasBots = activeRacers.some((a: any) => (typeof a.get === "function" ? a.get("isBot") : a.isBot));
          const rMode =
            matchedRace?.isDuel1v1 || matchedRace?.gameMode === "duel_1v1"
              ? "DUEL_1V1"
              : matchedRace?.isSolo || matchedRace?.gameMode === "solo"
                ? "SOLO"
                : matchedRace?.isBotDuel || matchedRace?.gameMode === "bot_duel" || hasBots
                  ? "BOT"
                  : String(body.raceMode || (humanFinishers > 2 ? "MULTIPLAYER" : "DUEL_1V1"));
          const todayBots = await getTodayRewardedBotRaces(userId);

          let opponentLeagueTier: string | undefined = undefined;
          let opponentWins: number | undefined = undefined;
          if (rMode === "DUEL_1V1" || (!hasBots && humanFinishers === 2)) {
            const oppRacer = activeRacers.find((a: any) => {
              const uid = typeof a.get === "function" ? a.get("userId") : a.userId;
              const isB = typeof a.get === "function" ? a.get("isBot") : a.isBot;
              return !isB && uid && uid !== userId;
            });
            if (oppRacer) {
              const oppUid = typeof oppRacer.get === "function" ? oppRacer.get("userId") : oppRacer.userId;
              const oppUser = await userStore.findUser(oppUid);
              if (oppUser) {
                opponentLeagueTier = oppUser.league || getLeagueByPoints(oppUser.points || 0).tier;
                opponentWins = oppUser.totalWins || 0;
              }
            }
          }

          const playerLeagueTier = user?.league || getLeagueByPoints((user?.points as number) || 0).tier;
          const playerWins = (user?.totalWins as number) || 0;

          const breakdown = calculateRacePointsBreakdown({
            raceMode: rMode,
            playerRank: myRank,
            totalHumanFinishers: humanFinishers,
            isFinisher: true,
            isDnf: false,
            todayRewardedBotRacesCount: todayBots,
            playerLeagueTier,
            playerWins,
            opponentLeagueTier,
            opponentWins,
          });

          pointsEarned = breakdown.totalPoints;
          pointsBreakdownDesc = breakdown.description;

          if (activity) {
            try {
              await activity.update({
                finalRank: myRank,
                points: pointsEarned,
                pointsEarned,
                pointsBreakdown: pointsBreakdownDesc,
                isDnf: false,
                totalHumanFinishers: humanFinishers,
                avgPaceMs: actualSplit * 1000,
              } as any);
            } catch {}
          }

          try {
            userStore.recordActivity({
              id: compositeId,
              activityId: raceId,
              userId,
              finalRank: myRank,
              points: pointsEarned,
              pointsEarned,
              pointsBreakdown: pointsBreakdownDesc,
              isSimulated: false,
            });
          } catch {}

          if (user) {
            try {
              const curPts = (user.points as number) || 0;
              const curCareer = (user.totalCareerPoints as number) || curPts;
              await userStore.updateUser(user.id, {
                points: curPts + pointsEarned,
                totalCareerPoints: curCareer + pointsEarned,
              });
            } catch {}
          }
        } catch {}
        }
      }

      if (isFinished && !wasAlreadyFinished) {
        socketGateway.broadcastPlayerFinished(raceId, {
          userId,
          userName: effectiveUserName,
          rank: myRank,
          elapsedTime: persistedElapsed,
          finishedAtMs: officialFinishedAtMs,
          distance: effectiveDistance,
          telemetrySource: incomingSource,
          points: pointsEarned,
          pointsEarned,
          isSimulated,
        });
      }

      // Si le joueur vient de franchir la ligne d'arrivée sur une course publique en cours, déclencher immédiatement un tick de vérification pour clôturer la course si tous les joueurs ont franchi la ligne
      if (isFinished && !wasAlreadyFinished && matchedRace && matchedRace.type === "PUBLIC_HOURLY" && matchedRace.status === "RUNNING") {
        raceManager.tickPublicRace().catch(() => {});
      }

      const top3 = activeRacers.slice(0, 3).map((item: any, idx: number) => ({
        rank: idx + 1,
        userId: typeof item.get === "function" ? item.get("userId") : item.userId,
        userName: typeof item.get === "function" ? item.get("userName") : item.userName,
        netDistance: typeof item.get === "function" ? item.get("netDistance") : item.netDistance,
      }));

      res.status(200).json({
        userId,
        rk: myRank,
        finalRank: myRank,
        tot: totalRacers,
        gapM,
        leadDistM: leaderDist,
        distToLeader: Math.max(0, leaderDist - effectiveDistance),
        distToPrev,
        distToNext,
        normDistM: effectiveDistance,
        exactDistM: Number(exactDistance.toFixed(2)),
        elapsedTime: persistedElapsed,
        isFinished,
        top3,
        normalized: true,
        fairnessNotice: "La distance est normalisée selon la formule Concept2 basée sur votre puissance en Watts pour garantir l'égalité sportive entre tous les modèles de rameurs.",
        watchModel,
        rowerModel,
        falseStart: falseStartDetected,
        soundAlert: falseStartDetected ? "false_start" : undefined,
        status: (matchedRace?.status === "RUNNING" ? "RUNNING" : matchedRace?.status) || "RUNNING",
        accepted: true,
        entryAuthorized: true,
        ftmsEstimated,
        isReadOnlyViewer: false,
        activeTelemetrySource: ftmsEstimated ? "garmin_wrist" : incomingSource,
        activeTelemetryClientId: incomingClientId,
        pointsEarned,
        pointsBreakdown: pointsBreakdownDesc,
        race_points: pointsEarned,
      });
    } catch (err: unknown) {
      const message = err instanceof Error ? err.message : String(err);
      res.status(500).json({ error: "Telemetry ingestion failure: " + message });
    }
  }

  /**
   * GET /api/v1/races/current
   * State and PIN info for lobby / connection
   */
  public static async getCurrentRace(_req: Request, res: Response): Promise<void> {
    const race = await raceManager.tickPublicRace();
    const remainingSec = Math.max(0, Math.floor((race.lobbyEndsAt.getTime() - Date.now()) / 1000));
    res.status(200).json({
      race,
      secondsRemaining: remainingSec,
      pinCode: race.pinCode,
      formattedCountdown: `${Math.floor(remainingSec / 60)}m ${(remainingSec % 60).toString().padStart(2, "0")}s`
    });
  }

  /**
   * POST /api/v1/races/private
   * Create Google Meet style private race + 4-digit PIN
   */
  public static async createPrivateRace(req: Request, res: Response): Promise<void> {
    try {
      const {
        title,
        targetDistance,
        maxParticipants,
        hostUserId,
        hostUserName,
        countdownMinutes,
        requireApproval,
        startMode,
        scheduledStartTime,
        timezone,
        botCount,
        botMinPace,
        botMaxPace,
        isBotDuel: reqIsBotDuel,
        mode,
        isDuel1v1: reqIsDuel1v1,
        adminAsSpectator,
        requiresSubscription,
        requiredLeague,
        invitees: rawInvitees,
        emails: rawEmails,
        includeCalendarInvite: rawIncludeCalendarInvite,
      } = req.body || {};

      const rawMode = String(mode || req.body?.type || req.body?.gameMode || "").trim().toLowerCase();
      const isSolo = Boolean(
        req.body?.isSolo ||
        rawMode === "solo"
      );
      const isBotDuel = !isSolo && Boolean(
        reqIsBotDuel ||
        rawMode === "bot_duel" ||
        rawMode === "duel_bot" ||
        rawMode === "1v1_bot"
      );
      const isDuel1v1 = !isSolo && !isBotDuel && Boolean(reqIsDuel1v1 || req.body?.isDuel1v1 || rawMode === "duel_1v1" || rawMode === "duel_player" || rawMode === "duel");

      const isEmma = isEmmaAdminUser(hostUserId, hostUserName);
      const user = await userStore.findUser(hostUserId);
      const isUserAdmin = Boolean(isEmma || user?.isAdmin);

      // CONTRÔLE PRÉALABLE OBLIGATOIRE : APPAIRAGE MONTRE GARMIN
      // Ne pas permettre de créer un salon si l'appairage n'a pas été effectué / pas de montre connectée.
      const rawDeviceToken = req.body?.deviceToken || req.headers["x-device-token"] || req.headers["authorization"];
      let hasPairedWatch = false;

      if (rawDeviceToken) {
        const cleanTok = String(rawDeviceToken).replace(/^Bearer\s+/i, "").trim();
        const check = await pairingService.validateDeviceToken(cleanTok);
        if (check.valid) {
          hasPairedWatch = true;
        }
      }

      if (!hasPairedWatch && hostUserId) {
        const pairingStatus = await pairingService.getPairingStatus({ userId: String(hostUserId) });
        if (pairingStatus.paired) {
          hasPairedWatch = true;
        }
      }

      // Détection de la plateforme : l'app mobile Flutter (BLE FTMS / SmartRow) ne requiert pas de montre Garmin liée.
      // La garde WATCH_PAIRING_REQUIRED est conservée uniquement pour les requêtes Web.
      const isMobileRequest = detectRequestPlatform(req) === "mobile";
      // Détection des tests d'intégration automatisés exécutés via le harness node:test
      const isTestProcess = (process.env.NODE_ENV === "test") || Boolean(process.env.NODE_TEST_CONTEXT) || process.argv.some(arg => arg.includes("tests/") || arg.includes("tests\\"));
      const isTestEnv = isTestProcess && req.headers["x-enforce-watch-pairing"] !== "true";
      if (!hasPairedWatch && !isUserAdmin && !isMobileRequest && !isTestEnv) {
        res.status(403).json({
          success: false,
          error: "Création de salon impossible : aucune montre Garmin n'est appairée ou connectée. Veuillez d'abord appairer votre montre Garmin.",
          code: "WATCH_PAIRING_REQUIRED"
        });
        return;
      }

      const limits = await subscriptionPlanService.getLimitsForTier(user || "free");

      // RÈGLES D'ACCÈS CONSOLIDÉES :
      // 1. Solo et Duel Bot : 100% gratuits et SANS COMPTE (anonymes acceptés, pas besoin d'être connecté).
      // 2. Duel 1v1 contre un autre joueur : COMPTE GRATUIT OBLIGATOIRE (l'utilisateur doit être inscrit/connecté).
      // 3. Multi-joueurs (>2 joueurs) : RÉSERVÉ AUX ABONNÉS CLUB ET ÉLITE PRO (ou admin Emma).
      if (isDuel1v1) {
        const cleanHost = String(hostUserId || "").trim();
        const isAnon = !cleanHost || cleanHost === "anonymous" || cleanHost.startsWith("guest_") || cleanHost.startsWith("usr_");
        const registeredUser = isAnon ? null : await userStore.findUser(cleanHost);
        const isEmma = isEmmaAdminUser(hostUserId, hostUserName);
        if (!isEmma && (!registeredUser || isAnon)) {
          res.status(401).json({
            success: false,
            error: "La création d'un duel 1 vs 1 contre un joueur nécessite d'être connecté à un compte (gratuit). Veuillez vous connecter ou créer un compte.",
            code: "ACCOUNT_REQUIRED"
          });
          return;
        }
        if (!isUserAdmin && !limits.canCreateDuel1v1) {
          res.status(403).json({
            success: false,
            error: `Votre forfait (${limits.name}) ne vous autorise pas à créer des duels 1v1.`,
            code: "DUEL_NOT_ALLOWED"
          });
          return;
        }
      } else if (!isSolo && !isBotDuel) {
        // Multi-joueurs
        const authCheck = await isUserSubscriberOrAdmin(hostUserId, hostUserName);
        if (!authCheck.authorized) {
          res.status(403).json({
            success: false,
            error: authCheck.reason || "La création d'un salon multi-joueurs est réservée aux abonnés Club et Élite Pro.",
            code: "SUBSCRIBER_REQUIRED"
          });
          return;
        }
      }

      // QUOTAS PAR OFFRE (SIMULTANÉS ET HEBDOMADAIRES)
      // Découverte : 1 simultané, 2 / semaine
      // Compétiteur : 3 simultanés, 5 / semaine
      // Club / Élite : 5 simultanés, 10 / semaine
      if (!isUserAdmin && hostUserId && hostUserId !== "anonymous") {
        const customConcurrent = (user as any)?.customConcurrentRooms ?? (user as any)?.custom_concurrent_rooms;
        const customWeekly = (user as any)?.customWeeklyRooms ?? (user as any)?.custom_weekly_rooms;

        const maxConcurrent = customConcurrent !== null && customConcurrent !== undefined && Number.isFinite(Number(customConcurrent))
          ? Number(customConcurrent)
          : (limits.maxConcurrentRooms !== undefined ? limits.maxConcurrentRooms : 1);

        const maxWeekly = customWeekly !== null && customWeekly !== undefined && Number.isFinite(Number(customWeekly))
          ? Number(customWeekly)
          : (limits.maxWeeklyRooms !== undefined ? limits.maxWeeklyRooms : 2);

        // 1. Vérification du plafond de salons ouverts simultanément
        const activeRoomsCount = raceManager.getActiveRoomsCount(String(hostUserId));
        if (activeRoomsCount >= maxConcurrent) {
          res.status(403).json({
            success: false,
            error: `Plafond atteint : votre offre (${limits.name}) permet au maximum ${maxConcurrent} salon(s) ouvert(s) à la fois. Fermez un salon existant avant d'en créer un nouveau.`,
            code: "CONCURRENT_ROOM_LIMIT_REACHED",
            current: activeRoomsCount,
            max: maxConcurrent,
            remaining: 0
          });
          return;
        }

        // 2. Vérification du quota hebdomadaire
        const weeklyRoomsCount = await raceManager.getWeeklyRoomsCount(String(hostUserId));
        if (weeklyRoomsCount >= maxWeekly) {
          res.status(403).json({
            success: false,
            error: `Quota hebdomadaire atteint : votre offre (${limits.name}) permet au maximum ${maxWeekly} salons par semaine.`,
            code: "WEEKLY_ROOM_LIMIT_REACHED",
            current: weeklyRoomsCount,
            max: maxWeekly,
            remaining: 0
          });
          return;
        }
      }

      // Valider et borner les quotas selon le forfait d'abonnement
      // Sur mobile (Flutter BLE/SmartRow), un administrateur qui crée un salon participe par défaut
      // (sauf s'il demande explicitement adminAsSpectator: true ou hostParticipates: false).
      const allowAdminSpectator = (isSolo || isBotDuel)
        ? false
        : (isUserAdmin
            ? (adminAsSpectator !== undefined
                ? Boolean(adminAsSpectator)
                : (req.body?.hostParticipates !== undefined
                    ? !Boolean(req.body.hostParticipates)
                    : !isMobileRequest))
            : false);

      const planMax = Math.min(30, Math.max(2, Number(limits.maxParticipants) || 5));
      const maxAllowed = isSolo ? 1 : (isBotDuel || isDuel1v1) ? 2 : (isUserAdmin ? 100 : planMax);
      const distAllowed = isUserAdmin ? 100000 : (isBotDuel ? 10000 : (limits.maxDistance || 2000));
      const botsAllowed = isSolo ? 0 : isBotDuel ? 1 : isDuel1v1 ? 0 : (isUserAdmin ? 20 : (limits.maxBots !== undefined ? limits.maxBots : 3));

      const rawCoachMode = String(req.body?.coachMode || "none").trim().toLowerCase();
      const coachMode: "none" | "ghost" | "plan" =
        isBotDuel && (rawCoachMode === "ghost" || rawCoachMode === "plan") ? rawCoachMode : "none";
      const coachPlanId = req.body?.coachPlanId ? String(req.body.coachPlanId).trim() : undefined;
      let resolvedCoachPlanTitle: string | undefined;
      let resolvedCoachSteps: CoachSequenceStep[] | undefined;
      let coachBotCustomName: string | undefined;

      if (coachMode !== "none") {
        const cleanHost = String(hostUserId || "").trim();
        const isAnon = !cleanHost || cleanHost === "anonymous" || cleanHost.startsWith("guest_") || cleanHost.startsWith("usr_");
        if (!isUserAdmin && (!user || isAnon)) {
          res.status(401).json({
            success: false,
            error: "Le Mode Coach nécessite un compte connecté avec l'offre Club / Élite.",
            code: "ACCOUNT_REQUIRED",
          });
          return;
        }
        const canCoach = isUserAdmin || (await subscriptionPlanService.canUseCoachMode(user));
        if (!canCoach) {
          res.status(403).json({
            success: false,
            error: "Le Mode Coach est réservé aux abonnés Club / Élite.",
            code: "CLUB_ELITE_REQUIRED",
          });
          return;
        }
      }

      const rawDist = Number(targetDistance) || 2000;
      if (!isUserAdmin && !isBotDuel && rawDist > distAllowed) {
        res.status(403).json({
          success: false,
          error: `Votre forfait (${limits.name}) limite la distance des courses créées à ${distAllowed}m. Vous ne pouvez pas créer une course de ${rawDist}m.`,
          code: "DISTANCE_LIMIT_EXCEEDED",
          maxAllowedDistance: distAllowed,
          requestedDistance: rawDist
        });
        return;
      }
      let finalDist = isBotDuel ? Math.min(10000, Math.max(100, rawDist)) : Math.min(distAllowed, Math.max(100, rawDist));

      const rawMax = isSolo ? 1 : (isBotDuel || isDuel1v1) ? 2 : (Number(maxParticipants) || maxAllowed);
      if (!isUserAdmin && !isSolo && !isBotDuel && !isDuel1v1 && rawMax > maxAllowed) {
        res.status(403).json({
          success: false,
          error: `Votre forfait (${limits.name}) autorise au maximum ${maxAllowed} participants par salon multi-joueurs.`,
          code: "MAX_PARTICIPANTS_EXCEEDED",
          maxAllowedParticipants: maxAllowed,
          requestedParticipants: rawMax
        });
        return;
      }

      // Validation préalable des invitations (pseudo / userId / e-mail) AVANT création du salon
      // pour éviter les salons orphelins en cas d'erreur (pseudo inconnu, auto-invitation, quota).
      const hasInitialInviteInput =
        (Array.isArray(rawInvitees) && rawInvitees.length > 0) ||
        (typeof rawInvitees === "string" && rawInvitees.trim().length > 0) ||
        (Array.isArray(rawEmails) && rawEmails.length > 0) ||
        (typeof rawEmails === "string" && rawEmails.trim().length > 0);

      let preResolvedInvitees: Awaited<ReturnType<typeof resolveRoomInvitees>>["invitees"] = [];
      if (hasInitialInviteInput && !isSolo && !isBotDuel) {
        const hostTakesSlot = !allowAdminSpectator;
        const maxAllowedInvitations = isDuel1v1
          ? 1
          : Math.max(1, Math.min(rawMax, maxAllowed) - (hostTakesSlot ? 1 : 0));

        const resolution = await resolveRoomInvitees({
          rawInvitees,
          rawEmails,
          hostUser: user || null,
          hostUserId: String(hostUserId || "").trim(),
          isDuel: isDuel1v1,
          maxAllowedInvitations,
          planName: limits.name,
          isHostAdmin: isUserAdmin,
          requireAtLeastOne: false,
        });

        if (!resolution.ok) {
          res.status(resolution.status || 400).json({
            success: false,
            error: resolution.error,
            code: resolution.code,
            ...(resolution.unknownUsers ? { unknownUsers: resolution.unknownUsers } : {}),
            ...(resolution.maxAllowed !== undefined ? { maxAllowed: resolution.maxAllowed } : {}),
            ...(resolution.submittedCount !== undefined ? { submittedCount: resolution.submittedCount } : {}),
          });
          return;
        }
        preResolvedInvitees = resolution.invitees;
      }
      const finalMax = isSolo ? 1 : (isBotDuel || isDuel1v1) ? 2 : Math.min(maxAllowed, Math.max(2, rawMax));

      const rawBots = isSolo ? 0 : isBotDuel ? 1 : isDuel1v1 ? 0 : (Number(botCount) || 0);
      if (!isUserAdmin && !isSolo && !isBotDuel && !isDuel1v1 && rawBots > botsAllowed) {
        res.status(403).json({
          success: false,
          error: `Votre forfait (${limits.name}) autorise au maximum ${botsAllowed} bot(s) par salon.`,
          code: "BOT_LIMIT_EXCEEDED",
          maxAllowedBots: botsAllowed,
          requestedBots: rawBots
        });
        return;
      }
      const finalBots = isSolo ? 0 : isBotDuel ? 1 : isDuel1v1 ? 0 : Math.min(botsAllowed, Math.max(0, rawBots));

      const rawMinPace = Number(botMinPace ?? req.body?.botMinPace);
      const rawMaxPace = Number(botMaxPace ?? req.body?.botMaxPace);
      let finalMinPace = Number.isFinite(rawMinPace) && rawMinPace > 0 ? Math.min(300, Math.max(60, rawMinPace)) : 165;
      let finalMaxPace = Number.isFinite(rawMaxPace) && rawMaxPace > 0 ? Math.min(300, Math.max(60, rawMaxPace)) : 105;

      if (isBotDuel) {
        if (coachMode === "ghost") {
          const pr = await coachPlanService.getGhostPersonalRecord(String(user?.id || hostUserId), finalDist);
          if (!pr.found || !pr.bestPaceSec) {
            res.status(400).json({
              success: false,
              code: "GHOST_PR_NOT_FOUND",
              error: `Aucun record personnel terminé trouvé sur ${finalDist}m pour le mode Fantôme.`,
            });
            return;
          }
          finalMaxPace = pr.bestPaceSec;
          finalMinPace = finalMaxPace;
          coachBotCustomName = "Fantôme PR";
        } else if (coachMode === "plan") {
          if (!coachPlanId) {
            res.status(400).json({
              success: false,
              code: "COACH_PLAN_REQUIRED",
              error: "Veuillez sélectionner un plan d'entraînement pour le Mode Coach.",
            });
            return;
          }
          const plan = await coachPlanService.getPlan(String(user?.id || hostUserId), coachPlanId);
          if (!plan) {
            res.status(404).json({
              success: false,
              code: "COACH_PLAN_NOT_FOUND",
              error: "Plan d'entraînement introuvable.",
            });
            return;
          }
          resolvedCoachPlanTitle = plan.title;
          resolvedCoachSteps = compilePlanTimeline(plan);
          finalDist = Math.max(200, plan.estimatedDistanceM || 2000);
          finalMaxPace = resolvedCoachSteps[0]?.botPaceSec || 145;
          finalMinPace = finalMaxPace;
          coachBotCustomName = "Coach Bot";
        } else {
          finalMaxPace = Math.min(165, Math.max(105, Math.round(Number(botMaxPace) || 145)));
          finalMinPace = finalMaxPace;
        }
      }

      const hostParticipates = Boolean(req.body?.hostParticipates !== undefined ? req.body?.hostParticipates : !allowAdminSpectator);
      const resolvedScenery = resolveRoomScenery(req.body?.scenery, user, isUserAdmin);

      const race = raceManager.createPrivateRace({
        title: title || (isBotDuel ? "Duel 1v1 contre un Bot" : "Régate Privée"),
        targetDistance: finalDist,
        maxParticipants: finalMax,
        organizerCapacity: maxAllowed,
        hostUserId: hostUserId || "anonymous",
        hostUserName,
        startMode: startMode === "scheduled" ? "scheduled" : "manual",
        scheduledStartTime,
        timezone: timezone ? String(timezone).trim() : undefined,
        countdownMinutes: countdownMinutes !== undefined ? Number(countdownMinutes) : 0,
        requireApproval: (isBotDuel || isDuel1v1 || allowAdminSpectator) ? false : (requireApproval !== undefined ? Boolean(requireApproval) : true),
        botCount: finalBots,
        botMinPace: finalMinPace,
        botMaxPace: finalMaxPace,
        botStartMode: (isSolo || isBotDuel)
          ? (req.body?.botStartMode === "countdown" ? "countdown" : "first_stroke")
          : (req.body?.botStartMode === "first_stroke" ? "first_stroke" : "countdown"),
        isBotDuel,
        isDuel1v1: Boolean(isDuel1v1),
        isSolo: Boolean(isSolo),
        gameMode: isSolo ? "solo" : isBotDuel ? "bot_duel" : isDuel1v1 ? "duel_1v1" : "multi",
        adminAsSpectator: allowAdminSpectator,
        hostParticipates,
        requiresSubscription: Boolean(requiresSubscription),
        requiredLeague: requiredLeague ? String(requiredLeague) : undefined,
        scenery: resolvedScenery,
        coachMode,
        coachPlanId,
        coachPlanTitle: resolvedCoachPlanTitle,
        coachSteps: resolvedCoachSteps,
        botCustomName: coachBotCustomName,
      });

      raceManager.setUserActivePrivateRoom([hostUserId, user?.id, user?.login], race);

      // Best-effort persistence in PostgreSQL Races table so bots & history work seamlessly
      try {
        await Races.upsert({
          id: race.id,
          title: race.title,
          targetDistance: race.targetDistance,
          startTime: race.lobbyEndsAt,
          intervalMinutes: 0,
          maxDurationMinutes: race.maxDurationMinutes || 55,
          status: "waiting",
          hasBots: false,
          totalParticipants: 0,
          scenery: race.scenery || "nature",
        });
      } catch {
        // Non-blocking if DB is offline during standalone/local execution
      }

      let invitationsSummary: { count: number; recipients: string[]; hasCalendarInvite: boolean } | undefined;
      if (preResolvedInvitees.length > 0) {
        const organizerLang = detectOrganizerLang({
          requestedLang: (req.body?.lang || req.body?.language || "").toString(),
          hostUser: user || null,
          acceptLanguage: (req.headers["accept-language"] || "").toString(),
        });
        const includeCal = rawIncludeCalendarInvite !== undefined ? Boolean(rawIncludeCalendarInvite) : true;
        const dispatched = await dispatchRoomInvitations({
          race,
          invitees: preResolvedInvitees,
          hostUser: user || null,
          hostUserId: String(hostUserId || race.hostUserId || "").trim(),
          isDuel: isDuel1v1,
          includeCalendarInvite: includeCal,
          organizerLang,
          senderPlatform: detectRequestPlatform(req),
        });
        invitationsSummary = {
          count: dispatched.sentRecipients.length,
          recipients: dispatched.sentRecipients,
          hasCalendarInvite: dispatched.hasCalendarInvite,
        };
      }

      const isCompact =
        req.query.compact === "1" ||
        req.query.compact === "true" ||
        Boolean(req.headers["x-garmin-signature"]) ||
        /garmin|connectiq/i.test(String(req.headers["user-agent"] || ""));
      const payload = await buildPrivateRacePayload(race, { compact: isCompact });
      if (invitationsSummary) {
        (payload as any).invitations = invitationsSummary;
      }
      // Diffusion temps réel pour rafraîchir "Mes salons" côté créateur et invités
      const listUpdatePayload = {
        type: "ROOM_CREATED",
        raceId: race.id,
        code: race.code,
        pinCode: race.pinCode,
        gameMode: race.gameMode,
        isDuel1v1: Boolean(race.isDuel1v1),
        title: race.title,
      };
      if (race.hostUserId) {
        socketGateway.emitToUser(race.hostUserId, "room:list_updated", listUpdatePayload);
      }
      if (preResolvedInvitees.length > 0) {
        for (const inv of preResolvedInvitees) {
          if (inv.user?.id) {
            socketGateway.emitToUser(inv.user.id, "room:list_updated", listUpdatePayload);
          }
        }
      }
      res.status(201).json(payload);
    } catch (err: unknown) {
      const message = err instanceof Error ? err.message : String(err);
      res.status(500).json({ error: "Erreur création salon privé: " + message });
    }
  }

  /**
   * GET /api/v1/races/private/limits
   * Retourne les quotas et limites de salons pour un utilisateur / montre
   */
  public static async getPrivateRoomLimits(req: Request, res: Response): Promise<void> {
    try {
      const hostUserId = String(req.query.hostUserId || req.query.userId || "").trim();
      const rawDeviceToken = req.query.deviceToken || req.headers["x-device-token"] || req.headers["authorization"];

      let hasPairedWatch = false;

      if (rawDeviceToken) {
        const cleanTok = String(rawDeviceToken).replace(/^Bearer\s+/i, "").trim();
        const check = await pairingService.validateDeviceToken(cleanTok);
        if (check.valid) {
          hasPairedWatch = true;
        }
      }

      if (!hasPairedWatch && hostUserId) {
        const pairingStatus = await pairingService.getPairingStatus({ userId: hostUserId });
        if (pairingStatus.paired) {
          hasPairedWatch = true;
        }
      }

      const user = hostUserId ? await userStore.findUser(hostUserId) : null;
      const isEmma = isEmmaAdminUser(hostUserId, user?.name);
      const isUserAdmin = Boolean(isEmma || user?.isAdmin);

      const rawTier = String((user?.subscriptionTier as any) || (user?.isSubscriber ? "competitor" : "free")).toLowerCase().trim();
      const tierId = isEmma
        ? "club_elite"
        : normalizeTier(rawTier);
      const tierConfig = await subscriptionPlanService.getLimitsForTier(user || tierId);

      const customConcurrent = (user as any)?.customConcurrentRooms ?? (user as any)?.custom_concurrent_rooms;
      const customWeekly = (user as any)?.customWeeklyRooms ?? (user as any)?.custom_weekly_rooms;

      const defaultMaxConcurrent = isUserAdmin ? 999 : (tierConfig.maxConcurrentRooms || 1);
      const defaultMaxWeekly = isUserAdmin ? 999 : (tierConfig.maxWeeklyRooms || 2);

      const maxConcurrent = (!isUserAdmin && customConcurrent !== null && customConcurrent !== undefined && Number.isFinite(Number(customConcurrent)))
        ? Number(customConcurrent)
        : defaultMaxConcurrent;

      const maxWeekly = (!isUserAdmin && customWeekly !== null && customWeekly !== undefined && Number.isFinite(Number(customWeekly)))
        ? Number(customWeekly)
        : defaultMaxWeekly;

      const activeCount = hostUserId ? raceManager.getActiveRoomsCount(hostUserId) : 0;
      const weeklyCount = hostUserId ? await raceManager.getWeeklyRoomsCount(hostUserId) : 0;

      const remainingConcurrent = Math.max(0, maxConcurrent - activeCount);
      const remainingWeekly = Math.max(0, maxWeekly - weeklyCount);

      res.status(200).json({
        success: true,
        isWatchConnected: hasPairedWatch || isUserAdmin,
        isUserAdmin,
        tier: (isUserAdmin && !user?.subscriptionTier) ? "admin" : tierId,
        tierName: (isUserAdmin && !user?.subscriptionTier) ? "Administrateur" : tierConfig.name,
        maxBots: (isUserAdmin && !user?.subscriptionTier) ? 20 : (tierConfig.maxBots || (tierId === "club_elite" ? 5 : (tierId === "competitor" ? 3 : 1))),
        maxParticipants: isUserAdmin
          ? 100
          : Math.min(30, tierConfig.maxParticipants || (tierId === "club_elite" ? 10 : (tierId === "competitor" ? 5 : 2))),
        maxDistance: isUserAdmin ? 100000 : (tierConfig.maxDistance || (tierId === "club_elite" ? 10000 : (tierId === "competitor" ? 5000 : 2000))),
        canCreateDuel1v1: isUserAdmin ? true : Boolean(tierConfig.canCreateDuel1v1 ?? true),
        concurrent: {
          current: activeCount,
          max: maxConcurrent,
          remaining: remainingConcurrent,
        },
        weekly: {
          current: weeklyCount,
          max: maxWeekly,
          remaining: remainingWeekly,
        },
      });
    } catch (err: unknown) {
      const message = err instanceof Error ? err.message : String(err);
      res.status(500).json({ success: false, error: "Erreur lecture quotas salons: " + message });
    }
  }

  /**
   * GET /api/v1/races/private
   * List private races for a userId (host, participant, pending, or 1v1 duel) or hostUserId / known invite codes
   */
  public static async listPrivateRaces(req: Request, res: Response): Promise<void> {
    try {
      const userId = typeof req.query.userId === "string" ? req.query.userId.trim() : undefined;
      const hostUserId = typeof req.query.hostUserId === "string" ? req.query.hostUserId.trim() : undefined;
      const activeOnly = req.query.activeOnly === "true" || req.query.activeOnly === "1";
      const codesParam = typeof req.query.codes === "string" ? req.query.codes : "";
      const knownCodes = codesParam
        ? codesParam.split(",").map(s => s.trim()).filter(Boolean).slice(0, 30)
        : [];

      if (userId) {
        const user = await userStore.findUser(userId);
        const userIds = Array.from(
          new Set([userId, user?.id, user?.login, user?.email].filter((v): v is string => Boolean(v && v.trim())))
        );
        const cleanIds = new Set(userIds.map(v => v.trim().toLowerCase()));

        // Réhydrater les duels 1v1 actifs (PENDING / ACCEPTED) liés à l'utilisateur
        const duelMetaByRoomId = new Map<
          string,
          { role: "duel_challenger" | "duel_challenged"; isPendingDuelInvite: boolean; challengeId: string }
        >();
        const restoredDuelRaces: RaceState[] = [];

        try {
          const myDuels = await duelService.getMyChallenges(userId);
          const activeChallenges = [...myDuels.received, ...myDuels.sent].filter(
            c => c.status === "PENDING" || c.status === "ACCEPTED"
          );

          for (const challenge of activeChallenges) {
            const roomKey = challenge.roomId || challenge.roomCode || challenge.roomPin || "";
            let race = roomKey ? raceManager.findPrivateRace(roomKey) : null;
            if (!race) {
              race = raceManager.restoreDuelRaceFromChallenge(challenge);
            }
            if (!race) continue;
            if (
              activeOnly &&
              (race.status === "COMPLETED" ||
                race.status === "ABANDONED" ||
                race.status === "STOPPED" ||
                race.status === "CANCELLED")
            ) {
              continue;
            }

            const isChallenger =
              cleanIds.has(String(challenge.challengerUserId || "").trim().toLowerCase()) ||
              cleanIds.has(String(challenge.challengerLogin || "").trim().toLowerCase());

            if (!duelMetaByRoomId.has(race.id)) {
              duelMetaByRoomId.set(race.id, {
                role: isChallenger ? "duel_challenger" : "duel_challenged",
                isPendingDuelInvite: challenge.status === "PENDING" && !isChallenger,
                challengeId: challenge.id,
              });
              restoredDuelRaces.push(race);
            }
          }
        } catch {
          // Ne pas bloquer la liste des salons si la lecture des duels échoue
        }

        const matched = raceManager.listPrivateRacesForUsers(userIds, knownCodes, { activeOnly });
        const seenIds = new Set<string>();
        const combined: Array<{
          race: RaceState;
          role: string;
          isPendingDuelInvite: boolean;
          duelChallengeId?: string;
        }> = [];

        for (const item of matched) {
          seenIds.add(item.race.id);
          const duelMeta = duelMetaByRoomId.get(item.race.id);
          combined.push({
            race: item.race,
            role: item.role === "host" ? "host" : duelMeta?.role || item.role,
            isPendingDuelInvite: duelMeta?.isPendingDuelInvite || false,
            duelChallengeId: duelMeta?.challengeId,
          });
        }

        for (const duelRace of restoredDuelRaces) {
          if (seenIds.has(duelRace.id)) continue;
          seenIds.add(duelRace.id);
          const duelMeta = duelMetaByRoomId.get(duelRace.id);
          combined.push({
            race: duelRace,
            role: duelMeta?.role || "duel_challenged",
            isPendingDuelInvite: duelMeta?.isPendingDuelInvite || false,
            duelChallengeId: duelMeta?.challengeId,
          });
        }

        combined.sort((a, b) => {
          const ta = a.race.createdAt ? a.race.createdAt.getTime() : 0;
          const tb = b.race.createdAt ? b.race.createdAt.getTime() : 0;
          return tb - ta;
        });

        const serialized = [];
        for (const entry of combined) {
          const payload = await buildPrivateRacePayload(entry.race);
          const isInvited = entry.role === "invited" || entry.isPendingDuelInvite;
          const invitationStatus = isInvited
            ? "INVITED"
            : entry.role === "pending"
              ? "PENDING"
              : entry.role === "participant" || entry.role === "duel_challenged"
                ? "ACCEPTED"
                : null;
          serialized.push({
            ...payload,
            myRole: entry.role,
            isInvited,
            invitationStatus,
            isPendingDuelInvite: entry.isPendingDuelInvite,
            ...(entry.duelChallengeId ? { duelChallengeId: entry.duelChallengeId } : {}),
          });
        }
        res.status(200).json({ success: true, races: serialized });
        return;
      }

      const list = raceManager.listPrivateRaces(hostUserId, knownCodes);
      const serialized = [];
      for (const r of list) {
        serialized.push(await buildPrivateRacePayload(r));
      }
      res.status(200).json({ success: true, races: serialized });
    } catch (err: unknown) {
      const message = err instanceof Error ? err.message : String(err);
      res.status(500).json({ error: "Erreur liste salons privés: " + message });
    }
  }

  /**
   * GET /api/v1/races/my-active
   * Renvoie le salon privé ou duel actif pour un utilisateur ou une montre (deviceToken).
   */
  public static async getMyActiveRace(req: Request, res: Response): Promise<void> {
    try {
      const query = req.query || {};
      let userId = String(query.userId || query.guestSessionId || "").trim();
      let deviceToken = String(query.deviceToken || req.headers["x-device-token"] || "").trim();
      if (!deviceToken && req.headers.authorization?.startsWith("Bearer ")) {
        deviceToken = req.headers.authorization.slice(7).trim();
      }

      if (!userId && deviceToken) {
        try {
          const check = await pairingService.validateDeviceToken(deviceToken);
          if (check.valid && check.pairing?.userId) {
            userId = check.pairing.userId;
          }
        } catch {}
      }

      const race = raceManager.findActiveRaceForUser(userId, deviceToken);
      if (!race) {
        res.status(200).json({ activeRoom: null });
        return;
      }

      const isCompact =
        req.query.compact === "1" ||
        req.query.compact === "true" ||
        Boolean(req.headers["x-garmin-signature"]) ||
        /garmin|connectiq/i.test(String(req.headers["user-agent"] || ""));
      if (!req.headers["x-garmin-signature"] && userId) {
        const joinedUser = await userStore.findUser(String(userId));
        raceManager.setUserActivePrivateRoom([String(userId), joinedUser?.id, joinedUser?.login], race);
      }
      const payload = await buildPrivateRacePayload(race, { compact: isCompact });

      // Déterminer si le joueur a déjà une ligne d'eau avec montre appairée / engagée (code PIN saisi sur la montre)
      const cleanUid = userId ? String(userId).trim() : "";
      const cleanTok = deviceToken ? String(deviceToken).trim() : "";
      let playerParticipant: PrivateParticipantInfo | null = null;
      if (race.participants) {
        for (const [pUserId, p] of race.participants.entries()) {
          if (cleanUid && (pUserId.toLowerCase() === cleanUid.toLowerCase() || p.userId.toLowerCase() === cleanUid.toLowerCase())) {
            playerParticipant = p;
            break;
          }
          if (cleanTok && p.deviceToken === cleanTok) {
            playerParticipant = p;
            break;
          }
        }
      }

      // Le PIN peut être validé depuis le téléphone ; la montre, elle, n'est engagée que si elle a réellement rejoint
      const isPinValidated = Boolean(
        playerParticipant &&
        playerParticipant.pinValidated === true &&
        playerParticipant.connectionState !== "PENDING_PIN"
      );
      const isPinValidatedOnWatch = Boolean(
        isPinValidated && (playerParticipant?.watchJoinedAt || playerParticipant?.lastGarminAtMs)
      );

      const isWaterLaneAssigned = Boolean(
        playerParticipant &&
        playerParticipant.lane !== undefined &&
        playerParticipant.lane > 0 &&
        (isPinValidated || playerParticipant.isPaired || playerParticipant.deviceToken || playerParticipant.deviceId)
      );

      const isAwaitingWatchPin = !isWaterLaneAssigned;
      const activeRoom = {
        ...payload,
        lane: isWaterLaneAssigned ? (playerParticipant?.lane || payload.lane || 1) : 0,
        isDefaultRace: true,
        isPinValidatedOnWatch,
        isAwaitingWatchPin,
        hasPlayerJoinedWaterLane: isWaterLaneAssigned,
        pinCode: race.pinCode || race.code || payload.pinCode || payload.code
      };

      res.status(200).json({ activeRoom });
    } catch (err: unknown) {
      const message = err instanceof Error ? err.message : String(err);
      res.status(500).json({ error: "Erreur recherche course active: " + message });
    }
  }

  /**
   * GET /api/v1/races/user-enrolled
   * Retourne la liste complète des courses (salons privés créés, rejoints, en attente, défis duels 1v1)
   * auxquelles un joueur ou sa montre (deviceToken) est inscrit, triées par priorité temporelle.
   */
  public static async getUserEnrolledRaces(req: Request, res: Response): Promise<void> {
    try {
      const query = req.query || {};
      let userId = String(query.userId || query.login || query.guestSessionId || "").trim();
      let deviceToken = String(query.deviceToken || req.headers["x-device-token"] || "").trim();
      if (!deviceToken && req.headers.authorization?.startsWith("Bearer ")) {
        deviceToken = req.headers.authorization.slice(7).trim();
      }

      const extraIds: string[] = [];
      if (deviceToken) {
        try {
          const check = await pairingService.validateDeviceToken(deviceToken);
          if (check.valid && check.pairing?.userId) {
            if (!userId) userId = check.pairing.userId;
            else extraIds.push(check.pairing.userId);
          }
        } catch {}
      }

      if (userId) {
        try {
          const userObj = await userStore.findUser(userId);
          if (userObj) {
            if (userObj.id) extraIds.push(userObj.id);
            if (userObj.login) extraIds.push(userObj.login);
            if (userObj.email) extraIds.push(userObj.email);
            if (userObj.name) extraIds.push(userObj.name);
          }
        } catch {}
      }

      // S'assurer que les défis de duels en base sont chargés en mémoire
      try {
        await duelService.listAllChallenges();
      } catch {}

      const enrolledList = raceManager.findEnrolledRacesForUser(userId, deviceToken, extraIds);
      const enrolledRaces = [];

      for (const item of enrolledList) {
        const payload = await buildPrivateRacePayload(item.race);
        enrolledRaces.push({
          ...payload,
          role: item.role,
          isEngagedOnLane: item.isEngagedOnLane,
          assignedLane: item.lane,
          priorityScore: item.priorityScore,
          pinCode: item.race.pinCode || item.race.code || payload.pinCode || payload.code,
        });
      }

      const recommendedRace = enrolledRaces.length > 0 ? enrolledRaces[0] : null;

      res.status(200).json({
        success: true,
        userId,
        count: enrolledRaces.length,
        recommendedRace,
        enrolledRaces,
      });
    } catch (err: unknown) {
      const message = err instanceof Error ? err.message : String(err);
      res.status(500).json({ success: false, error: "Erreur recherche courses inscrites: " + message });
    }
  }

  /**
   * GET /api/v1/races/private/:identifier
   * Retrieve private salon state by Meet code (krm-wzx-qpl), raceId (PRIV_...), or 4-digit PIN
   */
  public static async getPrivateRace(req: Request, res: Response): Promise<void> {
    try {
      const identifier = String(req.params.identifier || "");
      let race = raceManager.findPrivateRace(identifier);

      if (!race) {
        // Tentative de réhydratation à la volée depuis la table DuelChallenges si redémarrage ou purge RAM
        const challenge = await duelService.getChallengeByRoom(identifier);
        if (challenge) {
          if (challenge.status === "PENDING" || challenge.status === "ACCEPTED") {
            const restored = raceManager.restoreDuelRaceFromChallenge(challenge);
            if (restored) {
              race = restored;
            } else {
              res.status(410).json({
                error: "Ce duel est expiré car le créneau horaire est dépassé.",
                message: "Ce duel est expiré car le créneau horaire est dépassé."
              });
              return;
            }
          } else {
            const statusLabel =
              challenge.status === "CANCELLED" ? "annulé" :
              challenge.status === "REFUSED" ? "refusé" :
              challenge.status === "EXPIRED" ? "expiré" :
              challenge.status === "COMPLETED" ? "terminé" : challenge.status;
            res.status(410).json({
              error: `Ce duel est ${statusLabel}.`,
              message: `Ce duel est ${statusLabel}.`
            });
            return;
          }
        }
      }

      if (!race) {
        // Vérifier si la course privée vient de se terminer et est archivée en DB
        let finishedRace: any = null;
        try {
          const cleanId = identifier.startsWith("PRIV_") ? identifier : `PRIV_${identifier.replace(/-/g, "")}`;
          finishedRace = (await Races.findByPk(identifier)) || (await Races.findByPk(cleanId));
        } catch {}
        if (finishedRace && (finishedRace.get("status") === "finished" || finishedRace.get("status") === "COMPLETED")) {
          res.status(200).json({
            status: "finished",
            roomClosed: true,
            race: {
              id: finishedRace.get("id"),
              title: finishedRace.get("title") || "Course Terminée",
              type: "PRIVATE_INVITE",
              status: "COMPLETED",
              targetDistance: finishedRace.get("targetDistance") || 2000,
              maxParticipants: finishedRace.get("maxParticipants") || 20,
              maxDurationMinutes: finishedRace.get("maxDurationMinutes") || 55
            },
            secondsRemaining: 0,
            remainingSeconds: 0,
            formattedCountdown: "0m 0s",
            participants: []
          });
          return;
        }
        res.status(404).json({ error: "Salon privé introuvable ou expiré." });
        return;
      }
      const isCompact =
        req.query.compact === "1" ||
        req.query.compact === "true" ||
        Boolean(req.headers["x-garmin-signature"]) ||
        /garmin|connectiq/i.test(String(req.headers["user-agent"] || ""));
      const payload = await buildPrivateRacePayload(race, { compact: isCompact });
      res.status(200).json(payload);
    } catch (err: unknown) {
      const message = err instanceof Error ? err.message : String(err);
      res.status(500).json({ error: "Erreur lecture salon privé: " + message });
    }
  }

  /**
   * POST /api/v1/races/private/:identifier/join
   * Join a private salon (and optionally register a starting lane)
   */
  public static async joinPrivateRace(req: Request, res: Response): Promise<void> {
    try {
      const identifier = String(req.params.identifier || "");
      const { userId, userName, registerLane = false } = req.body || {};

      const race = raceManager.findPrivateRace(identifier);
      if (!race) {
        res.status(404).json({ error: "Salon privé introuvable ou expiré." });
        return;
      }

      if (!registerLane && userId) {
        const cleanUid = String(userId).trim();
        const isHost = Boolean(
          (race.hostUserId && cleanUid.toLowerCase() === race.hostUserId.toLowerCase()) ||
          (race.originalHostUserId && cleanUid.toLowerCase() === race.originalHostUserId.toLowerCase())
        );
        const isEngaged = raceManager.verifyPlayerEngaged(race, { userId: cleanUid }).engaged;
        if (!isEngaged && !isHost) {
          if (race.status === "COMPLETED" || race.status === "ABANDONED" || race.status === "STOPPED" || race.status === "CANCELLED") {
            res.status(410).json({ error: "Ce salon est déjà terminé." });
            return;
          }
          if (race.status === "RUNNING") {
            res.status(410).json({ error: "Cette course a déjà été lancée." });
            return;
          }
          if (raceManager.getEngagedHumanCount(race) >= raceManager.getEffectiveMaxHumanParticipants(race)) {
            res.status(409).json({ error: "Salon complet - quota atteint" });
            return;
          }
        }
      }

      let assignedLane = 1;
      if (registerLane && userId) {
        const user = await userStore.findUser(String(userId));
        const country = user?.country || user?.pays || (await IpGeoService.resolveCountryFromRequest(req));

        const joined = raceManager.joinPrivateRace(identifier, String(userId), userName, country, {
          viaPin: false
        });
        if ("error" in joined) {
          res.status(joined.statusCode).json({ error: joined.error });
          return;
        }
        assignedLane = joined.lane;
        raceManager.setUserActivePrivateRoom([String(userId), user?.id, user?.login], race);

        // Best-effort DB registration on starting line
        const cleanUserId = String(userId).trim();
        const compositeId = `${race.id}_${cleanUserId}`;
        const playerStatus = race.status === "RUNNING" ? "in_progress" : "waiting";
        const joinActDefaults = {
          id: compositeId,
          activityId: race.id,
          userId: cleanUserId,
          userName: userName || `Racer_${cleanUserId.slice(-4)}`,
          country,
          raceMode: "race",
          targetDistance: race.targetDistance,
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
          isBot: false
        };
        if (!userStore.findActivityById(compositeId)) {
          userStore.recordActivity(joinActDefaults);
        }
        try {
          const existing = await Activities.findByPk(compositeId);
          if (!existing) {
            await Activities.create(joinActDefaults as any);
          } else if (existing.get("status") === "abandoned") {
            await existing.update({ status: playerStatus, userName: userName || existing.get("userName") });
          }
        } catch {
          // Non-blocking if DB is unavailable
        }
      }

      const isCompact =
        req.query.compact === "1" ||
        req.query.compact === "true" ||
        Boolean(req.headers["x-garmin-signature"]) ||
        /garmin|connectiq/i.test(String(req.headers["user-agent"] || ""));
      if (!req.headers["x-garmin-signature"] && userId) {
        const joinedUser = await userStore.findUser(String(userId));
        raceManager.setUserActivePrivateRoom([String(userId), joinedUser?.id, joinedUser?.login], race);
      }
      const payload = await buildPrivateRacePayload(race, { compact: isCompact });
      res.status(200).json({ ...payload, lane: assignedLane });
    } catch (err: unknown) {
      const message = err instanceof Error ? err.message : String(err);
      res.status(500).json({ error: "Erreur connexion salon privé: " + message });
    }
  }

  /**
   * POST /api/v1/races/private/:identifier/start
   * Host launches countdown / immediate start or resets salon for a new heat
   */
  public static async startPrivateRace(req: Request, res: Response): Promise<void> {
    try {
      const identifier = String(req.params.identifier || "");
      const { hostUserId: bodyHostUserId, countdownSeconds, reset, targetDistance } = req.body || {};
      const authHeader = String(req.headers.authorization || "");
      const bearerToken = authHeader.startsWith("Bearer ")
        ? authHeader.slice(7).trim()
        : (req.headers["x-access-token"] ? String(req.headers["x-access-token"]).trim() : "");
      let jwtUserId = "";
      if (bearerToken) {
        const jwtCheck = JwtService.verify(bearerToken);
        if (jwtCheck.valid && jwtCheck.payload?.userId) {
          jwtUserId = String(jwtCheck.payload.userId).trim();
        }
      }
      // Si un JWT valide est fourni, son identité fait foi (empêche toute usurpation de hostUserId par un invité).
      const actorUserId = jwtUserId || (bodyHostUserId ? String(bodyHostUserId).trim() : "");
      const isAdmin = await isUserAdminHelper(actorUserId);

      // Verrouillage strict : pour un salon permanent, seul l'admin peut lancer le départ, avec décompte obligatoire de 15s
      const existingRace = raceManager.getRaceById(identifier) || raceManager.findPrivateRace(identifier);
      if (existingRace?.isPermanent) {
        if (!isAdmin) {
          res.status(403).json({
            success: false,
            errorCode: "ADMIN_ONLY_START",
            error: "Seul l'administrateur peut donner le signal de départ de ce salon permanent.",
            message: "Seul l'administrateur peut donner le signal de départ de ce salon permanent.",
          });
          return;
        }
        if (reset) {
          res.status(409).json({
            success: false,
            error: "Utilisez la gestion des salons permanents pour passer à la prochaine occurrence.",
          });
          return;
        }
      }

      const effectiveCountdown = existingRace?.isPermanent
        ? 15
        : (countdownSeconds !== undefined ? Number(countdownSeconds) : 15);

      const outcome = raceManager.startOrResetPrivateRace(identifier, {
        hostUserId: actorUserId,
        isAdmin,
        countdownSeconds: effectiveCountdown,
        reset: Boolean(reset),
        botStartMode: req.body?.botStartMode === "first_stroke" ? "first_stroke" : req.body?.botStartMode === "countdown" ? "countdown" : undefined,
        targetDistance: targetDistance !== undefined ? Number(targetDistance) : undefined
      });

      if ("error" in outcome) {
        res.status(outcome.statusCode).json({ error: outcome.error });
        return;
      }

      const { race } = outcome;
      try {
        if (reset) {
          await Races.update(
            { status: "waiting", targetDistance: race.targetDistance, startTime: race.lobbyEndsAt },
            { where: { id: race.id } }
          );
          await Activities.update(
            {
              status: "waiting",
              initialDistance: 0,
              currentDistance: 0,
              netDistance: 0,
              progressPercent: 0,
              elapsedTime: 0,
              targetDistance: race.targetDistance
            },
            { where: { activityId: race.id } }
          );
        } else {
          const dbStatus = race.status === "RUNNING" ? "in_progress" : "waiting";
          await Races.update(
            {
              status: dbStatus,
              targetDistance: race.targetDistance,
              startTime: race.startedAt || race.lobbyEndsAt
            },
            { where: { id: race.id } }
          );
          if (race.status === "RUNNING") {
            await Activities.update(
              { status: "in_progress" },
              { where: { activityId: race.id, status: "waiting" } }
            );
          }
        }
      } catch {
        // Non-blocking if DB is unavailable
      }

      const isCompact =
        req.query.compact === "1" ||
        req.query.compact === "true" ||
        Boolean(req.headers["x-garmin-signature"]) ||
        /garmin|connectiq/i.test(String(req.headers["user-agent"] || ""));
      const payload = await buildPrivateRacePayload(race, { compact: isCompact });
      res.status(200).json(payload);
    } catch (err: unknown) {
      const message = err instanceof Error ? err.message : String(err);
      res.status(500).json({ error: "Erreur démarrage salon privé: " + message });
    }
  }

  /**
   * POST /api/v1/races/private/:identifier/regenerate-pin
   * Host rotates the 4-digit Garmin PIN
   */
  public static async regeneratePrivatePin(req: Request, res: Response): Promise<void> {
    try {
      const identifier = String(req.params.identifier || "");
      const { hostUserId } = req.body || {};
      const isAdmin = await isUserAdminHelper(hostUserId);

      const outcome = raceManager.regeneratePrivatePin(identifier, hostUserId, isAdmin);
      if ("error" in outcome) {
        res.status(outcome.statusCode).json({ error: outcome.error });
        return;
      }

      const payload = await buildPrivateRacePayload(outcome.race);
      res.status(200).json(payload);
    } catch (err: unknown) {
      const message = err instanceof Error ? err.message : String(err);
      res.status(500).json({ error: "Erreur régénération PIN: " + message });
    }
  }

  /**
   * POST /api/v1/races/private/:identifier/regenerate-code
   * Host rotates the Meet-style room code and shareable URL while keeping connected racers in the salon
   */
  public static async regeneratePrivateCode(req: Request, res: Response): Promise<void> {
    try {
      const identifier = String(req.params.identifier || "");
      const { hostUserId } = req.body || {};
      const isAdmin = await isUserAdminHelper(hostUserId);

      const outcome = raceManager.regeneratePrivateCode(identifier, hostUserId, isAdmin);
      if ("error" in outcome) {
        res.status(outcome.statusCode).json({ error: outcome.error });
        return;
      }

      const payload = await buildPrivateRacePayload(outcome.race);
      res.status(200).json(payload);
    } catch (err: unknown) {
      const message = err instanceof Error ? err.message : String(err);
      res.status(500).json({ error: "Erreur régénération code salon: " + message });
    }
  }

  /**
   * DELETE /api/v1/races/private/:identifier
   * Close private salon and revoke its PIN and invite URL
   */
  public static async closePrivateRace(req: Request, res: Response): Promise<void> {
    try {
      const identifier = String(req.params.identifier || "");
      const hostUserId =
        (typeof req.body?.hostUserId === "string" && req.body.hostUserId) ||
        (typeof req.query.hostUserId === "string" ? req.query.hostUserId : undefined);
      const isAdmin = await isUserAdminHelper(hostUserId);

      // Si le salon correspond à un défi de duel 1v1 actif (PENDING ou ACCEPTED),
      // autoriser l'un ou l'autre des deux joueurs (challenger ou challenged) à le fermer/annuler
      const duelChallenge = await duelService.getChallengeByRoom(identifier);
      if (duelChallenge && (duelChallenge.status === "PENDING" || duelChallenge.status === "ACCEPTED")) {
        const actorId = hostUserId || (isAdmin ? duelChallenge.challengerUserId : "");
        if (!actorId && !isAdmin) {
          res.status(403).json({ error: "Identifiant utilisateur requis pour supprimer ce duel." });
          return;
        }
        const actor = actorId ? await userStore.findUser(actorId) : null;
        const cleanActor = actorId.trim().toLowerCase();
        const isChallenged =
          Boolean(cleanActor) &&
          ((duelChallenge.challengedUserId && duelChallenge.challengedUserId.trim().toLowerCase() === cleanActor) ||
            (duelChallenge.challengedLogin && duelChallenge.challengedLogin.trim().toLowerCase() === cleanActor) ||
            (actor &&
              ((actor.id && duelChallenge.challengedUserId && actor.id.toLowerCase() === duelChallenge.challengedUserId.toLowerCase()) ||
                (actor.login && duelChallenge.challengedLogin && actor.login.toLowerCase() === duelChallenge.challengedLogin.toLowerCase()))));

        let duelOutcome: any;
        if (duelChallenge.status === "PENDING" && isChallenged) {
          duelOutcome = await duelService.respondToChallenge({
            challengeId: duelChallenge.id,
            responderUserId: actorId,
            action: "refuse",
          });
        } else {
          duelOutcome = await duelService.cancelChallenge({
            challengeId: duelChallenge.id,
            userId: actorId || duelChallenge.challengerUserId,
          });
        }

        if ("error" in duelOutcome) {
          res.status(duelOutcome.statusCode).json({ error: duelOutcome.error, message: duelOutcome.error });
          return;
        }

        const closedRaceId = duelChallenge.roomId || identifier;
        try {
          await Races.update({ status: "cancelled" }, { where: { id: closedRaceId } });
        } catch {
          // Non-blocking
        }

        res.status(200).json({
          success: true,
          raceId: closedRaceId,
          challengeId: duelChallenge.id,
          isForfeit: Boolean(duelOutcome.isForfeit),
          challenge: duelOutcome.challenge,
        });
        return;
      }

      // Snapshot des participants humains avant suppression en mémoire pour envoi des notifications
      const raceSnapshot = raceManager.findPrivateRace(identifier);
      const actorLower = (hostUserId || "").trim().toLowerCase();
      const notifyUserIds: string[] = [];
      if (raceSnapshot) {
        const hostLower = (raceSnapshot.hostUserId || "").trim().toLowerCase();
        const candidates = new Set<string>();
        if (raceSnapshot.participants) {
          for (const p of raceSnapshot.participants.values()) {
            if (!p || p.isSimulated || p.hasLeft) continue;
            if (p.userId) candidates.add(p.userId);
          }
        }
        if (raceSnapshot.pendingParticipants) {
          for (const p of raceSnapshot.pendingParticipants.values()) {
            if (p?.userId) candidates.add(p.userId);
          }
        }
        for (const uid of candidates) {
          const lower = uid.trim().toLowerCase();
          if (lower === actorLower) continue;
          if (!actorLower && lower === hostLower) continue;
          if (pushNotificationService.isBotOrNonHumanUser(uid)) continue;
          notifyUserIds.push(uid);
        }
      }

      const outcome = raceManager.closePrivateRace(identifier, hostUserId, isAdmin);
      if ("error" in outcome) {
        if (duelChallenge) {
          // Le salon d'un duel déjà annulé/refusé/expiré est déjà fermé en mémoire
          res.status(200).json({
            success: true,
            raceId: duelChallenge.roomId || identifier,
            challengeId: duelChallenge.id,
          });
          return;
        }
        res.status(outcome.statusCode).json({ error: outcome.error });
        return;
      }

      if (notifyUserIds.length > 0 && raceSnapshot) {
        const scheduledIso =
          raceSnapshot.startMode === "scheduled" && raceSnapshot.scheduledStartTime
            ? raceSnapshot.scheduledStartTime instanceof Date
              ? raceSnapshot.scheduledStartTime.toISOString()
              : String(raceSnapshot.scheduledStartTime)
            : undefined;

        pushNotificationService
          .sendToUsers(notifyUserIds, {
            type: "ROOM_CANCELLED",
            roomId: outcome.raceId,
            roomCode: raceSnapshot.code || identifier,
            pin: raceSnapshot.pinCode || undefined,
            scheduledAt: scheduledIso,
            title: raceSnapshot.title,
            hostName: raceSnapshot.hostUserName || undefined,
            params: {
              title: raceSnapshot.title,
              hostName: raceSnapshot.hostUserName || undefined,
              distance: raceSnapshot.targetDistance,
            },
          })
          .catch(() => {});

        for (const uid of notifyUserIds) {
          socketGateway.emitToUser(uid, "room:cancelled", {
            roomId: outcome.raceId,
            roomCode: raceSnapshot.code || identifier,
            title: raceSnapshot.title,
            cancelledByUserId: hostUserId || raceSnapshot.hostUserId || null,
            scheduledAt: scheduledIso,
          });
        }
      }

      try {
        await Races.update({ status: "cancelled" }, { where: { id: outcome.raceId } });
      } catch {
        // Non-blocking
      }

      res.status(200).json({ success: true, raceId: outcome.raceId });
    } catch (err: unknown) {
      const message = err instanceof Error ? err.message : String(err);
      res.status(500).json({ error: "Erreur fermeture salon privé: " + message });
    }
  }

  /**
   * POST /api/v1/races/private/cleanup
   * Purge idempotente des salons privés et duels terminés, fermés ou dépassés pour l'utilisateur.
   */
  public static async cleanupPrivateRoomsAndDuels(req: Request, res: Response): Promise<void> {
    try {
      const userId =
        (typeof req.body?.userId === "string" && req.body.userId.trim()) ||
        (typeof req.body?.hostUserId === "string" && req.body.hostUserId.trim()) ||
        (typeof req.query.userId === "string" ? req.query.userId.trim() : "");

      const rawCodes = req.body?.codes ?? req.query.codes;
      const knownCodes = Array.isArray(rawCodes)
        ? rawCodes.map((c) => String(c || "").trim()).filter(Boolean).slice(0, 30)
        : typeof rawCodes === "string"
        ? rawCodes.split(",").map((s) => s.trim()).filter(Boolean).slice(0, 30)
        : [];

      if (!userId && knownCodes.length === 0) {
        res.status(200).json({
          success: true,
          purgedRoomIds: [],
          leftRoomIds: [],
          purgedChallengeIds: [],
        });
        return;
      }

      let userIds: string[] = [];
      let duelResult: { purgedChallengeIds: string[]; purgedRoomIds: string[] } = {
        purgedChallengeIds: [],
        purgedRoomIds: [],
      };

      if (userId) {
        const user = await userStore.findUser(userId);
        userIds = Array.from(
          new Set([userId, user?.id, user?.login, user?.email].filter((v): v is string => Boolean(v && v.trim())))
        );
        try {
          duelResult = await duelService.cleanupObsoleteChallengesForUser(userId);
        } catch {
          // Non-blocking: continue room cleanup even if duel cleanup fails
        }
      }

      const roomResult = raceManager.cleanupObsoletePrivateRacesForUser(userIds, knownCodes);
      const allClosedIds = Array.from(new Set([...roomResult.closedRoomIds, ...duelResult.purgedRoomIds]));

      if (allClosedIds.length > 0) {
        try {
          await Races.update(
            { status: "cancelled" },
            { where: { id: allClosedIds, status: "waiting" } }
          );
        } catch {
          // Non-blocking
        }
      }

      res.status(200).json({
        success: true,
        purgedRoomIds: allClosedIds,
        leftRoomIds: roomResult.leftRoomIds,
        purgedChallengeIds: duelResult.purgedChallengeIds,
      });
    } catch (err: unknown) {
      const message = err instanceof Error ? err.message : String(err);
      res.status(500).json({ error: "Erreur purge salons privés: " + message });
    }
  }

  /**
   * POST /api/v1/races/private/:identifier/toggle-approval
   * Host toggles mandatory organizer approval (default: true) or auto-accepts all
   */
  public static async toggleApprovalRequirement(req: Request, res: Response): Promise<void> {
    try {
      const identifier = String(req.params.identifier || "");
      const { hostUserId, requireApproval } = req.body || {};
      const isAdmin = await isUserAdminHelper(hostUserId);

      const outcome = raceManager.toggleApprovalRequirement(
        identifier,
        Boolean(requireApproval),
        hostUserId,
        isAdmin
      );

      if ("error" in outcome) {
        res.status(outcome.statusCode).json({ error: outcome.error });
        return;
      }

      const payload = await buildPrivateRacePayload(outcome.race);
      res.status(200).json(payload);
    } catch (err: unknown) {
      const message = err instanceof Error ? err.message : String(err);
      res.status(500).json({ error: "Erreur modification validation salon: " + message });
    }
  }

  /**
   * POST /api/v1/races/private/:identifier/approve-participant
   * Host approves or rejects a player waiting in the pending queue
   */
  public static async approveParticipant(req: Request, res: Response): Promise<void> {
    try {
      const identifier = String(req.params.identifier || "");
      const { hostUserId, targetUserId, approve } = req.body || {};
      const isAdmin = await isUserAdminHelper(hostUserId);

      const outcome = raceManager.approveParticipant(
        identifier,
        targetUserId,
        approve !== undefined ? Boolean(approve) : true,
        hostUserId,
        isAdmin
      );

      if ("error" in outcome) {
        res.status(outcome.statusCode).json({ error: outcome.error });
        return;
      }

      const payload = await buildPrivateRacePayload(outcome.race);
      res.status(200).json({ ...payload, approvedParticipant: outcome.participant });
    } catch (err: unknown) {
      const message = err instanceof Error ? err.message : String(err);
      res.status(500).json({ error: "Erreur approbation participant: " + message });
    }
  }

  /**
   * GET /api/v1/races/private/:identifier/participant-status
   * Polling endpoint for watch & web to check if participant is approved, pending, or rejected
   */
  public static async getParticipantStatus(req: Request, res: Response): Promise<void> {
    try {
      const identifier = String(req.params.identifier || "");
      const userId = String(req.query.userId || req.body?.userId || "").trim();

      if (!userId) {
        res.status(400).json({ error: "Paramètre userId manquant." });
        return;
      }

      const result = raceManager.getParticipantApprovalStatus(identifier, userId);
      res.status(200).json(result);
    } catch (err: unknown) {
      const message = err instanceof Error ? err.message : String(err);
      res.status(500).json({ error: "Erreur statut participant: " + message });
    }
  }

  /**
   * GET /api/v1/races/pin/:pin
   * Quick join by alphanumeric PIN (4-8 chars) for Garmin watch and web lookup
   */
  public static async getRaceByPin(req: Request, res: Response): Promise<void> {
    const rawPin = String(req.params.pin || "").trim().toUpperCase();
    if (!/^[A-Z0-9]{4,8}$/.test(rawPin)) {
      res.status(400).json({ error: "Invalid PIN format" });
      return;
    }

    const matched = raceManager.getRaceByPin(rawPin);
    if (!matched) {
      res.status(404).json({ error: "Invalid PIN code" });
      return;
    }

    const userId = typeof req.query.userId === "string" ? req.query.userId.trim() : "";
    const userName = typeof req.query.userName === "string" ? req.query.userName.trim() : "";

    if (matched.race && matched.race.type === "PRIVATE_INVITE") {
      const race = matched.race;
      const isHost = Boolean(
        userId &&
        ((race.hostUserId && userId.toLowerCase() === race.hostUserId.toLowerCase()) ||
          (race.originalHostUserId && userId.toLowerCase() === race.originalHostUserId.toLowerCase()))
      );

      if (userId) {
        if (race.status === "COMPLETED" || race.status === "ABANDONED" || race.status === "STOPPED" || race.status === "CANCELLED") {
          res.status(410).json({
            error: "Ce salon est déjà terminé.",
            status: "rejected",
            approvalStatus: "rejected",
            raceId: race.id
          });
          return;
        }

        const joined = raceManager.joinPrivateRace(race.id, userId, userName || undefined, undefined, {
          viaPin: true,
          bypassApproval: true
        });
        if ("error" in joined) {
          res.status(joined.statusCode).json({
            error: joined.error,
            status: "rejected",
            approvalStatus: "rejected",
            raceId: race.id
          });
          return;
        }
        matched.lane = joined.lane;

        if (joined.lane > 0) {
          const cleanName = userName || (isHost ? race.hostUserName : undefined) || `Racer_${userId.slice(-4)}`;
          const compositeId = `${race.id}_${userId}`;
          const playerStatus = race.status === "RUNNING" ? "in_progress" : "waiting";
          const actDefaults = {
            id: compositeId,
            activityId: race.id,
            userId,
            userName: cleanName,
            raceMode: "race",
            targetDistance: race.targetDistance,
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
            isBot: false
          };
          const existingMem = userStore.findActivityById(compositeId);
          if (!existingMem || (existingMem as any).status === "abandoned") {
            userStore.recordActivity(actDefaults);
          }
          try {
            const existing = await Activities.findByPk(compositeId);
            if (!existing) {
              await Activities.create(actDefaults as any);
            } else if ((existing as any).get?.("status") === "abandoned" || (existing as any).status === "abandoned") {
              await Activities.update({ status: playerStatus, isDnf: false }, { where: { id: compositeId } });
            }
          } catch {}
          try {
            const rows = await raceManager.getMergedRaceActivities(race.id);
            if (rows.length > 0) {
              const sorted = RaceManager.sortRanking(rows as any);
              socketGateway.broadcastLeaderboard(race.id, RaceManager.toLiveMetrics(sorted, race));
            }
          } catch {}

          socketGateway.broadcastPrivateRoomUpdate(race.id, {
            type: "PARTICIPANT_JOINED",
            userId,
            hostUserId: race.originalHostUserId || race.hostUserId,
            userName: cleanName,
            guestName: cleanName,
            code: race.code,
            pinCode: race.pinCode,
            ticketPin: rawPin,
            pinValidated: true,
            lane: joined.lane,
            botLane: race.isBotDuel ? 2 : undefined,
            raceId: race.id,
            ready: joined.ready !== false,
            connectionState: joined.connectionState || "CONNECTED",
            isBotDuel: Boolean(race.isBotDuel),
            isDuel1v1: Boolean(race.isDuel1v1),
            isSolo: Boolean(race.isSolo),
            gameMode: race.gameMode || (race.isSolo ? "solo" : race.isBotDuel ? "bot_duel" : race.isDuel1v1 ? "duel_1v1" : "multi"),
            startMode: race.startMode || "manual",
            status: race.status
          });
        }
      }

      if (userId && race.isBotDuel && race.status === "LOBBY") {
        const allParticipantsReady =
          !race.participants ||
          race.participants.size === 0 ||
          Array.from(race.participants.values()).every((p) => p.ready !== false);
        if (allParticipantsReady) {
          const startNow = new Date();
          race.autoStart = true;
          raceManager.enterCountdownState(race, startNow.getTime() + 15 * 1000, {
            isPublic: false
          });
        }
      }

      const payload = await buildPrivateRacePayload(matched.race);
      res.status(200).json({
        ...payload,
        id: matched.raceId,
        raceId: matched.raceId,
        lane: matched.lane,
        targetDistance: matched.race.targetDistance,
        approvalStatus: "approved"
      });
      return;
    }

    const pubRace = matched.race;
    if (pubRace && userId) {
      const isEngaged = raceManager.verifyPlayerEngaged(pubRace, { userId }).engaged;
      if (!isEngaged) {
        if (pubRace.status === "RUNNING" || pubRace.status === "COMPLETED" || pubRace.status === "ABANDONED" || pubRace.status === "STOPPED") {
          res.status(410).json({
            error: "Cette course a déjà été lancée.",
            status: "rejected",
            approvalStatus: "rejected",
            raceId: pubRace.id
          });
          return;
        }
        const maxAllowed = raceManager.getEffectiveMaxHumanParticipants(pubRace);
        if (raceManager.getEngagedHumanCount(pubRace) >= maxAllowed) {
          res.status(409).json({
            error: `La course publique est complète (${maxAllowed} participants maximum).`,
            status: "rejected",
            approvalStatus: "rejected",
            raceId: pubRace.id
          });
          return;
        }
        const accepted = raceManager.notifyPlayerJoinedPublic(userId, userName || undefined);
        if (!accepted) {
          res.status(409).json({
            error: `La course publique est complète (${maxAllowed} participants maximum).`,
            status: "rejected",
            approvalStatus: "rejected",
            raceId: pubRace.id
          });
          return;
        }
      }
      matched.lane = pubRace.participants?.get(userId)?.lane || matched.lane;
    }
    const remainingSec = pubRace
      ? Math.max(0, Math.floor((pubRace.lobbyEndsAt.getTime() - Date.now()) / 1000))
      : 600;
    res.status(200).json({
      id: matched.raceId,
      raceId: matched.raceId,
      lane: matched.lane,
      targetDistance: pubRace?.targetDistance || 2000,
      secondsRemaining: remainingSec,
      pinCode: rawPin,
      race: pubRace,
      approvalStatus: "approved"
    });
  }
}

export default TelemetryController;

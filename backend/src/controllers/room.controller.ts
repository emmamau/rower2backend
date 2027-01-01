import { Request, Response } from "express";
import { RaceManager, getWaitingStatusMessage, isFirstStrokeAutoStartRace, isWaitingForHost } from "../services/race-manager.service";
import pairingService from "../services/pairing.service";
import sessionService from "../services/session.service";
import userStore from "../services/user-store.service";
import db from "../models";
import socketGateway from "../websocket/socket.gateway";
import { IpGeoService } from "../services/ip-geo.service";
import { isEmmaAdminUser } from "../services/auth.service";
import { getLeagueByPoints, isLeagueEligible } from "../utils/league.util";
import { SUBSCRIPTION_TIERS } from "./subscription.controller";
import subscriptionPlanService from "../services/subscription-plan.service";
import emailService, { getEmailConfig } from "../services/email.service";
import pushNotificationService from "../services/push-notification.service";
import duelService from "../services/duel.service";
import permanentRoomService from "../services/permanent-room.service";
import { buildShareableRoomUrl } from "../utils/room-link.util";
import { detectRequestPlatform, resolveUserTargetPlatform } from "../utils/client-platform.util";
import {
  resolveRoomInvitees,
  detectOrganizerLang,
  dispatchRoomInvitations,
} from "../services/room-invite.service";
import { normalizeScenery } from "../utils/scenery.util";
import JwtService from "../services/jwt.service";
import {
  CalendarEventParams,
  generateIcsCalendar,
  generateGoogleCalendarUrl,
  generateOutlookCalendarUrl,
} from "../utils/calendar.util";

const Activities = db.activities;
const raceManager = RaceManager.getInstance();

export class RoomController {
  /**
   * POST /api/rooms/join
   * Rejoindre un salon privé par son code d'accès (Meet code, PIN, raceId) et deviceToken (ou userId)
   */
  public static async joinRoom(req: Request, res: Response): Promise<void> {
    try {
      const body = req.body || {};
      const query = req.query || {};

      const rawCode = String(body.code || query.code || body.pin || query.pin || body.roomCode || "").trim();
      let deviceToken = body.deviceToken || query.deviceToken || req.headers["x-device-token"];
      const authHeader = req.headers.authorization;
      const bearerToken = authHeader?.startsWith("Bearer ")
        ? authHeader.slice(7).trim()
        : (req.headers["x-access-token"] ? String(req.headers["x-access-token"]).trim() : "");

      let jwtUserId = "";
      if (bearerToken) {
        const jwtCheck = JwtService.verify(bearerToken);
        if (jwtCheck.valid && jwtCheck.payload?.userId) {
          jwtUserId = String(jwtCheck.payload.userId).trim();
        } else if (!deviceToken) {
          // Compatibilité legacy : certaines montres Garmin envoient le deviceToken dans Authorization: Bearer
          deviceToken = bearerToken;
        }
      }

      if (!rawCode) {
        res.status(400).json({
          success: false,
          error: "Code de salon requis.",
          message: "Code de salon requis."
        });
        return;
      }

      let userId = body.userId || query.userId;
      const bodyUserId = userId ? String(userId).trim() : "";
      let userName = body.userName || query.userName;
      let isDeviceAuthenticated = false;

      if (sessionService.getSessionCodeContext(rawCode)) {
        try {
          const claimed = await sessionService.claimSessionCode(
            rawCode,
            String(body.deviceId || "GARMIN_DEVICE"),
            userName ? String(userName) : null
          );
          res.status(200).json({ ...claimed, success: true });
        } catch (claimErr: any) {
          const codeStatus = claimErr?.statusCode || 400;
          const msg = claimErr instanceof Error ? claimErr.message : String(claimErr);
          res.status(codeStatus).json({ success: false, error: msg, message: msg });
        }
        return;
      }

      // 1. Si un deviceToken est fourni (depuis la montre Garmin ou Flutter), valider le token et récupérer l'utilisateur appairé
      let pairedUserId = "";
      if (deviceToken) {
        const check = await pairingService.validateDeviceToken(String(deviceToken));
        if (!check.valid || !check.pairing) {
          if (jwtUserId) {
            // Utilisateur authentifié par JWT mais jeton de montre expiré/révoqué : on ne bloque pas l'entrée au salon/duel en 401
            console.warn(`[RoomController.joinRoom] deviceToken invalide ignoré car JWT valide pour userId=${jwtUserId}`);
          } else {
            res.status(401).json({
              success: false,
              code: "INVALID_DEVICE_TOKEN",
              error: "deviceToken invalide ou révoqué",
              message: "Authentification requise : Jeton de montre invalide ou expiré."
            });
            return;
          }
        } else {
          isDeviceAuthenticated = true;
          pairedUserId = String(check.pairing.userId || "").trim();
          if (jwtUserId) {
            // Un membre authentifié par JWT conserve toujours son identité canonique :
            // ne jamais rétrograder vers un jeton invité (guest_*), un identifiant montre orphelin
            // ou un jeton résiduel d'un autre compte sur le même appareil.
            userId = jwtUserId;
          } else {
            userId = pairedUserId;
          }
        }
      }

      if (!userId && jwtUserId) {
        userId = jwtUserId;
      }

      if (!userId) {
        userId = "anonymous";
      }

      const openOnly = Boolean(body.openOnly || query.openOnly);
      const hasExplicitPin = Boolean(body.pin || query.pin);
      const viaPin = !openOnly && (hasExplicitPin || isDeviceAuthenticated);

      // 1b. Vérification prioritaire si le code correspond à un salon privé permanent (verrouillage horaire, jauge 100, désactivé)
      const preLookupUser = userId && userId !== "anonymous" ? await userStore.findUser(String(userId)) : null;
      const preIsAdmin = Boolean(preLookupUser?.isAdmin || (userId && isEmmaAdminUser(String(userId), userName || preLookupUser?.name)));
      const permCheck = await permanentRoomService.evaluateJoinAccess(rawCode, String(userId || ""), preIsAdmin);
      if (permCheck.matched) {
        if (!permCheck.allowed) {
          res.status(permCheck.statusCode || 403).json({
            success: false,
            isPermanent: true,
            errorCode: permCheck.errorCode,
            error: permCheck.message,
            message: permCheck.message,
            roomTitle: permCheck.room?.title,
            pinCode: permCheck.room?.pinCode,
            nextStartAt: permCheck.nextStartAt,
            opensAt: permCheck.opensAt,
            lockedAt: permCheck.lockedAt,
            openBeforeStartMinutes: permCheck.openBeforeStartMinutes,
            autoStartEnabled: Boolean(permCheck.room?.autoStartEnabled),
            formattedNextStart: permCheck.formattedNextStart,
            timezone: permCheck.timezone,
            maxParticipants: permCheck.maxParticipants,
            currentParticipants: permCheck.currentParticipants,
          });
          return;
        }
        if (!userId || userId === "anonymous") {
          res.status(401).json({
            success: false,
            isPermanent: true,
            errorCode: "AUTH_REQUIRED",
            error: "Veuillez vous connecter ou créer un compte gratuit pour rejoindre cet événement.",
            message: "Veuillez vous connecter ou créer un compte gratuit pour rejoindre cet événement.",
            roomTitle: permCheck.room?.title,
            pinCode: permCheck.room?.pinCode,
          });
          return;
        }
      }

      // 2. Recherche du salon privé (avec réhydratation automatique si salon de duel persistant)
      let race = permCheck.matched && permCheck.race ? permCheck.race : raceManager.findPrivateRace(rawCode);
      let challenge: any = await duelService.getChallengeByRoom(rawCode);
      if (!race) {
        if (challenge && (challenge.status === "PENDING" || challenge.status === "ACCEPTED")) {
          race = raceManager.restoreDuelRaceFromChallenge(challenge);
        }
      }
      if (!race) {
        res.status(404).json({
          success: false,
          errorCode: "ROOM_NOT_FOUND",
          error: "Salon introuvable ou expiré",
          message: "Salon introuvable ou expiré"
        });
        return;
      }

      let duelChallengeInfo: any = null;
      if (race.isDuel1v1) {
        if (!challenge) {
          challenge = await duelService.getChallengeByRoom(race.id || race.code || "");
        }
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
      }

      // 1. Rejeter tout PIN/salon terminé
      if (race.status === "COMPLETED" || race.status === "ABANDONED" || race.status === "STOPPED" || race.status === "CANCELLED") {
        res.status(410).json({
          success: false,
          errorCode: "ROOM_CLOSED",
          error: "Ce salon est déjà terminé.",
          message: "Ce salon est déjà terminé."
        });
        return;
      }

      const engagement = raceManager.verifyPlayerEngaged(race, {
        userId: String(userId),
        rawUserId: bodyUserId,
        deviceToken: deviceToken ? String(deviceToken) : undefined,
      });
      const alreadyApproved = engagement.engaged;

      // 2. Capacité selon le type d'abonnement du créateur/organisateur
      const hostUser = race.hostUserId ? await userStore.findUser(race.hostUserId) : null;
      const isHostEmma = race.hostUserId ? isEmmaAdminUser(race.hostUserId, hostUser?.name) : false;
      const isHostAdmin = Boolean(hostUser?.isAdmin || isHostEmma);

      const hostTierConfig = hostUser
        ? await subscriptionPlanService.getLimitsForTier(hostUser)
        : null;
      const planMaxParticipants = Math.min(30, Math.max(2, Number(hostTierConfig?.maxParticipants) || (hostUser?.isSubscriber ? 5 : 2)));
      let organizerCapacity = race.organizerCapacity || race.maxParticipants || 100;
      if (race.isPermanent) {
        organizerCapacity = Math.max(2, Math.min(100, Number(race.maxParticipants) || 100));
      } else if (isHostAdmin) {
        organizerCapacity = Math.max(2, Math.min(100, Number(race.maxParticipants) || 100));
      } else if (hostUser) {
        organizerCapacity = planMaxParticipants;
      }

      race.organizerCapacity = organizerCapacity;

      // 3. Profil utilisateur et prérequis éventuels
      const user = (await userStore.findUser(String(userId))) || (bodyUserId ? await userStore.findUser(bodyUserId) : null);
      const sameAccountAsHost = Boolean(
        user &&
        hostUser &&
        (user.id === hostUser.id || (user.login && hostUser.login && user.login.toLowerCase() === hostUser.login.toLowerCase()))
      );
      const isHost = Boolean(
        sameAccountAsHost ||
        (userId && race.hostUserId && String(userId).toLowerCase() === race.hostUserId.toLowerCase()) ||
        (userId && race.originalHostUserId && String(userId).toLowerCase() === race.originalHostUserId.toLowerCase()) ||
        (bodyUserId && race.hostUserId && bodyUserId.toLowerCase() === race.hostUserId.toLowerCase()) ||
        (bodyUserId && race.originalHostUserId && bodyUserId.toLowerCase() === race.originalHostUserId.toLowerCase())
      );

      const engagedHumans = raceManager.getEngagedHumanCount(race);

      if (!alreadyApproved && !isHost && !race.isSolo && !race.isBotDuel && !race.isDuel1v1 && engagedHumans >= organizerCapacity && engagedHumans < (race.maxParticipants || 100)) {
        res.status(409).json({
          success: false,
          errorCode: "ROOM_FULL",
          error: "Capacité maximale atteinte pour ce salon",
          message: "Capacité maximale atteinte pour ce salon"
        });
        return;
      }

      if (race.status === "RUNNING" && !alreadyApproved && !isHost) {
        res.status(410).json({
          success: false,
          errorCode: "RACE_ALREADY_STARTED",
          error: "Cette course a déjà été lancée.",
          message: "Cette course a déjà été lancée."
        });
        return;
      }

      const isEmma = isEmmaAdminUser(String(userId), userName || user?.name);
      const isAdmin = Boolean(user?.isAdmin || isEmma);
      const rawUserTier = String(user?.subscriptionTier || (user as any)?.subscription_tier || "").toLowerCase().trim();
      const isSubscriber = Boolean(
        isAdmin ||
        user?.isSubscriber ||
        (user as any)?.is_subscriber ||
        (rawUserTier && !["free", "none", ""].includes(rawUserTier)) ||
        (user?.subscriptionStatus === "active" && rawUserTier !== "free")
      );
      const userLeague = (user as any)?.league || (user?.points !== undefined ? getLeagueByPoints(user.points).id : "bronze");

      const country = user?.country || user?.pays || (await IpGeoService.resolveCountryFromRequest(req));

      // 1. Contrôle strict créateur pour les duels contre un bot (sauf si saisie du PIN montre par le créateur)
      if (race.isBotDuel && !isHost && !alreadyApproved && !viaPin && !isDeviceAuthenticated) {
        res.status(403).json({
          success: false,
          errorCode: "BOT_DUEL_HOST_ONLY",
          error: "Ce duel contre un bot est réservé à son créateur",
          message: "Ce duel contre un bot est réservé à son créateur"
        });
        return;
      }

      // 1b. Contrôle strict des participants autorisés pour un duel 1v1
      if (race.isDuel1v1 && duelChallengeInfo && !isAdmin && !isHost && !alreadyApproved) {
        const candidateIds = new Set<string>(
          [
            String(userId || "").trim().toLowerCase(),
            bodyUserId.toLowerCase(),
            String(user?.id || "").trim().toLowerCase(),
            String(user?.login || "").trim().toLowerCase(),
          ].filter(Boolean)
        );
        const candidateEmail = String(user?.email || "").trim().toLowerCase();

        const allowedIds = new Set<string>(
          [
            duelChallengeInfo.challengerUserId,
            duelChallengeInfo.challengerLogin,
            duelChallengeInfo.challengedUserId,
            duelChallengeInfo.challengedLogin,
          ]
            .map((v: any) => String(v || "").trim().toLowerCase())
            .filter(Boolean)
        );
        const allowedEmail = String(duelChallengeInfo.challengedEmail || "").trim().toLowerCase();

        const isIdAuthorized = Array.from(candidateIds).some((cid) => allowedIds.has(cid));
        const isEmailAuthorized = Boolean(candidateEmail && allowedEmail && candidateEmail === allowedEmail);

        if (!isIdAuthorized && !isEmailAuthorized) {
          res.status(403).json({
            success: false,
            errorCode: "DUEL_NOT_AUTHORIZED",
            error: "Ce duel est réservé aux participants prévus.",
            message: "Ce duel est réservé aux participants prévus."
          });
          return;
        }
      }

      // 2. Contrôle de prérequis d'abonnement
      if (race.requiresSubscription && !isSubscriber && !isHost && !isAdmin) {
        res.status(403).json({
          success: false,
          errorCode: "SUBSCRIPTION_REQUIRED",
          error: "Abonnement requis pour ce salon",
          message: "Abonnement requis pour ce salon"
        });
        return;
      }

      // 3. Contrôle de prérequis de niveau de ligue
      if (race.requiredLeague && !isHost && !isAdmin) {
        const eligible = isLeagueEligible(userLeague, undefined, race.requiredLeague);
        if (!eligible) {
          res.status(403).json({
            success: false,
            errorCode: "LEAGUE_REQUIRED",
            error: `Niveau de ligue insuffisant pour ce salon (requis : ${race.requiredLeague})`,
            message: `Niveau de ligue insuffisant pour ce salon (requis : ${race.requiredLeague})`
          });
          return;
        }
      }

      const existingPart = race.participants?.get(String(userId)) || (bodyUserId ? race.participants?.get(bodyUserId) : undefined);
      const hasValidatedPinOnWatch = Boolean(
        existingPart &&
        existingPart.pinValidated !== false &&
        existingPart.connectionState !== "PENDING_PIN"
      );

      // Si l'utilisateur demande une ouverture en mode consultation (openOnly) et n'a pas validé son code PIN sur sa montre,
      // ouvrir le salon en mode consultation / attente sans attribuer de couloir de départ ni verrouiller la grille.
      if (openOnly && !hasValidatedPinOnWatch && !viaPin && !isDeviceAuthenticated) {
        if (!alreadyApproved && !isHost && engagedHumans >= raceManager.getEffectiveMaxHumanParticipants(race)) {
          res.status(409).json({
            success: false,
            error: "Salon complet - quota atteint",
            message: "Salon complet - quota atteint"
          });
          return;
        }
        raceManager.setUserActivePrivateRoom([String(userId), bodyUserId, user?.id, user?.login], race);
        res.status(200).json({
          success: true,
          lane: 0,
          spectator: true,
          waitingWatchPin: true,
          raceId: race.id,
          roomId: race.id,
          code: race.code,
          pinCode: race.pinCode,
          title: race.title,
          status: race.status,
          targetDistance: race.targetDistance,
          maxParticipants: race.maxParticipants,
          organizerCapacity,
          isHost,
          isSubscriber,
          requiresSubscription: race.requiresSubscription,
          requiredLeague: race.requiredLeague,
          isBotDuel: race.isBotDuel,
          isDuel1v1: race.isDuel1v1,
          duelChallenge: duelChallengeInfo,
          isSolo: race.isSolo,
          botStartMode: race.botStartMode,
          scenery: normalizeScenery(race.scenery),
          scheduledStartTime: race.scheduledStartTime,
          startMode: race.startMode,
          participants: Array.from(
            new Map(
              Array.from(race.participants?.values() || [])
                .filter((p) => p && p.userId)
                .map((p) => [String(p.userId).trim().toLowerCase(), p])
            ).values()
          ),
          message: "Salon ouvert en mode attente (saisie du code PIN requise sur la montre)."
        });
        return;
      }

      const rawDeviceId = body.deviceId
        ? String(body.deviceId).trim()
        : (req.headers["x-device-id"] ? String(req.headers["x-device-id"]).trim() : undefined);
      const explicitReady = body.ready !== undefined ? Boolean(body.ready) : undefined;
      const isMobileJoin = detectRequestPlatform(req) === "mobile";
      const explicitMobileEngagement = !openOnly && isMobileJoin;
      const joinResult = raceManager.joinPrivateRace(
        rawCode,
        String(userId),
        userName || user?.name,
        country,
        {
          isSubscriber,
          isAdmin,
          userLeague,
          isDeviceAuthenticated,
          viaPin: Boolean(viaPin || hasValidatedPinOnWatch || explicitMobileEngagement),
          bypassApproval: Boolean(viaPin || hasValidatedPinOnWatch || isDeviceAuthenticated),
          sameAccountAsHost,
          fallbackUserId: (pairedUserId && !pairedUserId.toLowerCase().startsWith("guest_") ? pairedUserId : bodyUserId) || undefined,
          ready: explicitReady,
          socketId: body.socketId ? String(body.socketId) : undefined,
          deviceToken: deviceToken ? String(deviceToken) : undefined,
          deviceId: rawDeviceId,
          // Le téléphone envoie lui aussi le jeton de la montre : seule la signature Garmin prouve que la montre a rejoint
          viaWatch: Boolean(req.headers["x-garmin-signature"])
        }
      );

      if ("error" in joinResult) {
        const errText = String(joinResult.error || "");
        let errorCode = "JOIN_FAILED";
        if (joinResult.statusCode === 404) {
          errorCode = "ROOM_NOT_FOUND";
        } else if (joinResult.statusCode === 409) {
          errorCode = "ROOM_FULL";
        } else if (joinResult.statusCode === 410) {
          errorCode = errText.toLowerCase().includes("lancée") ? "RACE_ALREADY_STARTED" : "ROOM_CLOSED";
        } else if (joinResult.statusCode === 403) {
          const lower = errText.toLowerCase();
          if (lower.includes("refusée")) {
            errorCode = "REJECTED_BY_HOST";
          } else if (lower.includes("bot")) {
            errorCode = "BOT_DUEL_HOST_ONLY";
          } else if (lower.includes("solo")) {
            errorCode = "SOLO_HOST_ONLY";
          } else if (lower.includes("abonnement")) {
            errorCode = "SUBSCRIPTION_REQUIRED";
          } else if (lower.includes("ligue")) {
            errorCode = "LEAGUE_REQUIRED";
          }
        }
        res.status(joinResult.statusCode).json({
          success: false,
          errorCode,
          error: joinResult.error,
          message: joinResult.error
        });
        return;
      }

      if (joinResult.pending) {
        res.status(200).json({
          success: true,
          pending: true,
          status: "pending_approval",
          approvalStatus: "pending",
          id: race.id,
          raceId: race.id,
          code: race.code,
          pinCode: race.pinCode,
          lane: joinResult.lane,
          targetDistance: race.targetDistance,
          requireApproval: true,
          message: "En attente de validation par l'hôte"
        });
        return;
      }

      const assignedLane = joinResult.lane;
      const cleanName = userName || user?.name || `Racer_${String(userId).slice(-4)}`;
      if (!isDeviceAuthenticated && !viaPin) {
        raceManager.setUserActivePrivateRoom([String(userId), bodyUserId, user?.id, user?.login], race);
      }

      // 4. Enregistrement en base de données pour la ligne de départ (si compétiteur)
      if (assignedLane > 0) {
        if (race.isBotDuel && race.originalHostUserId && race.originalHostUserId !== String(userId)) {
          userStore.deleteActivityById(`${race.id}_${race.originalHostUserId}`);
          try {
            await Activities.destroy({
              where: { id: `${race.id}_${race.originalHostUserId}` }
            });
          } catch {}
        }
        const compositeId = `${race.id}_${userId}`;
        const playerStatus = race.status === "RUNNING" ? "in_progress" : "waiting";
        const actDefaults = {
          id: compositeId,
          activityId: race.id,
          userId: String(userId),
          userName: cleanName,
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
          const rows = await Activities.findAll({ where: { activityId: race.id } });
          if (rows.length > 0) {
            const sorted = RaceManager.sortRanking(rows as any);
            socketGateway.broadcastLeaderboard(race.id, RaceManager.toLiveMetrics(sorted, race));
          }
        } catch {
          const memRows = userStore.findActivitiesByRaceId(race.id);
          if (memRows.length > 0) {
            const sorted = RaceManager.sortRanking(memRows as any);
            socketGateway.broadcastLeaderboard(race.id, RaceManager.toLiveMetrics(sorted, race));
          }
        }
      }

      const waitingStatusMessage = getWaitingStatusMessage(race);
      const timing = raceManager.getRaceTiming(race, new Date());
      const waitingForHost = isWaitingForHost(race);
      const secondsRemaining = (!waitingForHost && !(isFirstStrokeAutoStartRace(race) && race.status === "LOBBY") && (race.status === "LOBBY" || race.status === "COUNTDOWN"))
        ? timing.secondsUntilStart
        : 0;
      const totalParticipants = (race.participants ? race.participants.size : 1) + (race.botCount || (race.isBotDuel ? 1 : 0));

      // 5. Synchronisation de la console web associée via WebSocket
      socketGateway.broadcastPrivateRoomUpdate(race.id, {
        type: "PARTICIPANT_JOINED",
        userId: String(userId),
        hostUserId: race.originalHostUserId || race.hostUserId,
        userName: cleanName,
        guestName: cleanName,
        deviceToken: deviceToken ? String(deviceToken) : undefined,
        code: race.code,
        pinCode: race.pinCode,
        ticketPin: viaPin ? rawCode.toUpperCase() : undefined,
        pinValidated: Boolean(viaPin || isDeviceAuthenticated),
        watchJoined: Boolean(req.headers["x-garmin-signature"]),
        lane: assignedLane,
        botLane: race.isBotDuel ? 2 : undefined,
        raceId: race.id,
        ready: joinResult.ready !== false,
        connectionState: joinResult.connectionState || (joinResult.ready === false ? "CONNECTED" : "READY"),
        isBotDuel: Boolean(race.isBotDuel),
        coachMode: race.coachMode || "none",
        coachPlanId: race.coachPlanId,
        coachPlanTitle: race.coachPlanTitle,
        coachLiveState: race.coachLiveState,
        isDuel1v1: Boolean(race.isDuel1v1),
        isPermanent: Boolean(race.isPermanent),
        permanentRoomId: race.permanentRoomId,
        openBeforeStartMinutes: race.isPermanent ? (permCheck.openBeforeStartMinutes ?? race.permanentOpenBeforeStartMinutes) : undefined,
        autoStartEnabled: race.isPermanent ? Boolean(permCheck.autoStartEnabled ?? race.permanentAutoStartEnabled) : undefined,
        opensAt: race.isPermanent ? permCheck.opensAt : undefined,
        lockedAt: race.isPermanent ? permCheck.lockedAt : undefined,
        maxParticipants: race.maxParticipants,
        canStartRace: race.isPermanent ? Boolean(isAdmin) : undefined,
        duelChallenge: duelChallengeInfo,
        isSolo: Boolean(race.isSolo),
        gameMode: race.gameMode || (race.isSolo ? "solo" : race.isBotDuel ? "bot_duel" : race.isDuel1v1 ? "duel_1v1" : "multi"),
        botStartMode: race.botStartMode || ((race.isSolo || race.isBotDuel) ? "first_stroke" : "countdown"),
        scenery: normalizeScenery(race.scenery),
        startMode: race.startMode || "manual",
        scheduledStartTime: race.scheduledStartTime ? race.scheduledStartTime.toISOString() : undefined,
        scheduledStartTimeEpoch: race.scheduledStartTime ? Math.floor(race.scheduledStartTime.getTime() / 1000) : undefined,
        timezone: race.timezone || "Europe/Paris",
        status: race.status,
        waitingForHost,
        autoStart: Boolean(race.autoStart),
        secondsRemaining,
        countdownSeconds: secondsRemaining,
        startedAt: race.startedAt ? race.startedAt.toISOString() : undefined,
        startAtServerMs: timing.startAtServerMs,
        lobbyEndsAt: (waitingForHost || (isFirstStrokeAutoStartRace(race) && race.status === "LOBBY"))
          ? undefined
          : (race.lobbyEndsAt ? race.lobbyEndsAt.toISOString() : undefined),
        waitingStatusMessage
      });

      if ((viaPin || isDeviceAuthenticated) && assignedLane > 0) {
        socketGateway.broadcast("session_claimed", {
          code: rawCode.toUpperCase(),
          type: "room_pin",
          mode: "room",
          userId: String(userId),
          playerName: cleanName,
          lane: assignedLane,
          roomId: race.id,
          deviceToken: deviceToken ? String(deviceToken) : undefined,
          roomCode: race.code,
          pinCode: race.pinCode,
        });
      }

      res.status(200).json({
        success: true,
        id: race.id,
        raceId: race.id,
        userId: String(userId),
        code: race.code,
        pinCode: race.pinCode,
        lane: assignedLane,
        botLane: race.isBotDuel ? 2 : undefined,
        targetDistance: race.targetDistance,
        status: race.status === "RUNNING" ? "in_progress" : "waiting",
        internalStatus: race.status,
        alreadyJoined: Boolean(alreadyApproved || joinResult.alreadyJoined),
        ready: joinResult.ready !== false,
        connectionState: joinResult.connectionState || (joinResult.ready === false ? "CONNECTED" : "READY"),
        isBotDuel: Boolean(race.isBotDuel),
        coachMode: race.coachMode || "none",
        coachPlanId: race.coachPlanId,
        coachPlanTitle: race.coachPlanTitle,
        coachLiveState: race.coachLiveState,
        isDuel1v1: Boolean(race.isDuel1v1),
        isPermanent: Boolean(race.isPermanent),
        permanentRoomId: race.permanentRoomId,
        openBeforeStartMinutes: race.isPermanent ? (permCheck.openBeforeStartMinutes ?? race.permanentOpenBeforeStartMinutes) : undefined,
        autoStartEnabled: race.isPermanent ? Boolean(permCheck.autoStartEnabled ?? race.permanentAutoStartEnabled) : undefined,
        opensAt: race.isPermanent ? permCheck.opensAt : undefined,
        lockedAt: race.isPermanent ? permCheck.lockedAt : undefined,
        maxParticipants: race.maxParticipants,
        canStartRace: race.isPermanent ? Boolean(isAdmin) : undefined,
        duelChallenge: duelChallengeInfo,
        isSolo: Boolean(race.isSolo),
        gameMode: race.gameMode || (race.isSolo ? "solo" : race.isBotDuel ? "bot_duel" : race.isDuel1v1 ? "duel_1v1" : "multi"),
        botStartMode: race.botStartMode || ((race.isSolo || race.isBotDuel) ? "first_stroke" : "countdown"),
        scenery: normalizeScenery(race.scenery),
        hasBots: Boolean(race.hasBots || race.isBotDuel),
        totalParticipants,
        waitingForHost,
        autoStart: Boolean(race.autoStart),
        secondsRemaining,
        countdownSeconds: secondsRemaining,
        startedAt: race.startedAt ? race.startedAt.toISOString() : undefined,
        startAtServerMs: timing.startAtServerMs,
        serverNowMs: timing.serverNowMs,
        lobbyEndsAt: (waitingForHost || (isFirstStrokeAutoStartRace(race) && race.status === "LOBBY"))
          ? undefined
          : (race.lobbyEndsAt ? race.lobbyEndsAt.toISOString() : undefined),
        startMode: race.startMode || "manual",
        scheduledStartTime: race.scheduledStartTime ? race.scheduledStartTime.toISOString() : undefined,
        scheduledStartTimeEpoch: race.scheduledStartTime ? Math.floor(race.scheduledStartTime.getTime() / 1000) : undefined,
        timezone: race.timezone || "Europe/Paris",
        waitingStatusMessage,
        title: race.title,
        message: assignedLane > 0
          ? `Entrée validée sur la ligne d'eau ${assignedLane}`
          : "Entrée validée en mode spectateur / régulateur"
      });
    } catch (err: unknown) {
      const message = err instanceof Error ? err.message : String(err);
      res.status(500).json({ success: false, error: message, message });
    }
  }

  /**
   * POST /api/rooms/:roomId/guest-ticket
   * Parcours 2 : Génère un code d'embarquement invité à 5 caractères (valide 10 min)
   * Réserve immédiatement une ligne d'eau libre dans le salon privé
   */
  public static async createGuestTicket(req: Request, res: Response): Promise<void> {
    try {
      const roomId = String(req.params.roomId || req.body?.roomId || "").trim();
      const { guestName, socketId, userId } = req.body || {};

      if (!roomId) {
        res.status(400).json({
          success: false,
          error: "Identifiant de salon requis (roomId).",
          message: "Identifiant de salon requis (roomId)."
        });
        return;
      }

      const country = await IpGeoService.resolveCountryFromRequest(req);
      const outcome = raceManager.createGuestTicket(
        roomId,
        guestName ? String(guestName) : undefined,
        socketId ? String(socketId) : undefined,
        userId ? String(userId) : undefined,
        country
      );

      if ("error" in outcome) {
        res.status(outcome.statusCode).json({
          success: false,
          error: outcome.error,
          message: outcome.error
        });
        return;
      }

      const { ticket, race } = outcome;

      // Créer l'entrée en attente en base de données pour réserver la ligne d'eau
      const compositeId = `${race.id}_${ticket.userId}`;
      const ticketActDefaults = {
        id: compositeId,
        activityId: race.id,
        userId: ticket.userId,
        userName: ticket.guestName,
        country,
        raceMode: "race",
        targetDistance: race.targetDistance,
        status: "waiting",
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
        userStore.recordActivity(ticketActDefaults);
      }
      try {
        const existing = await Activities.findByPk(compositeId);
        if (!existing) {
          await Activities.create(ticketActDefaults as any);
        }
      } catch {}

      res.status(200).json({
        success: true,
        ticketPin: ticket.ticketPin,
        code: ticket.ticketPin,
        pinCode: ticket.ticketPin,
        roomId: race.id,
        raceId: race.id,
        roomCode: race.code,
        guestName: ticket.guestName,
        userId: ticket.userId,
        socketId: ticket.socketId,
        lane: ticket.lane,
        expiresAt: ticket.expiresAt.toISOString(),
        expiresInSeconds: 600,
        message: `Ticket d'embarquement ${ticket.ticketPin} généré (Ligne ${ticket.lane} réservée).`
      });
    } catch (err: unknown) {
      const message = err instanceof Error ? err.message : String(err);
      res.status(500).json({ success: false, error: message, message });
    }
  }

  /**
   * POST /api/rooms/:roomId/status
   * Machine à États BLE : Notification par la montre Garmin que le rameur FTMS/SmartRow est réveillé (ready: true)
   */
  public static async updateParticipantStatus(req: Request, res: Response): Promise<void> {
    try {
      const roomId = String(req.params.roomId || req.body?.roomId || req.body?.raceId || "").trim();
      const body = req.body || {};
      const ready = body.ready !== undefined ? Boolean(body.ready) : true;

      if (!roomId) {
        res.status(400).json({
          success: false,
          error: "Identifiant de salon requis (roomId).",
          message: "Identifiant de salon requis (roomId)."
        });
        return;
      }

      let deviceToken = body.deviceToken || req.headers["x-device-token"];
      let jwtUserId: string | undefined;
      const statusBearer = req.headers.authorization?.startsWith("Bearer ")
        ? req.headers.authorization.slice(7).trim()
        : (req.headers["x-access-token"] ? String(req.headers["x-access-token"]).trim() : "");
      if (statusBearer) {
        const jwtCheck = JwtService.verify(statusBearer);
        if (jwtCheck.valid && jwtCheck.payload?.userId) {
          jwtUserId = String(jwtCheck.payload.userId).trim();
        } else if (!deviceToken) {
          deviceToken = statusBearer;
        }
      }

      let resolvedUserId = jwtUserId || (body.userId ? String(body.userId).trim() : undefined);
      if (deviceToken && !jwtUserId) {
        const check = await pairingService.validateDeviceToken(String(deviceToken));
        if (check.valid && check.pairing) {
          resolvedUserId = check.pairing.userId;
        } else {
          // If not in pairing DB, search participants in the room with matching deviceToken
          const raceObj = raceManager.getRaceById(roomId);
          if (raceObj?.participants) {
            for (const p of raceObj.participants.values()) {
              if (p.deviceToken === deviceToken) {
                resolvedUserId = p.userId;
                break;
              }
            }
          }
        }
      }

      const outcome = raceManager.setParticipantReadyStatus(
        roomId,
        resolvedUserId || (deviceToken ? String(deviceToken) : undefined),
        ready
      );

      if ("error" in outcome) {
        res.status(outcome.statusCode).json({
          success: false,
          error: outcome.error,
          message: outcome.error
        });
        return;
      }

      const { race, participant, countdownTriggered, allReady, waitingStatusMessage } = outcome;
      const ftmsEstimated = Boolean(body.ftmsEstimated === true || String(body.source || "").toLowerCase() === "garmin_wrist");
      const telemetrySource = body.source ? String(body.source).trim() : (ftmsEstimated ? "garmin_wrist" : undefined);
      const entryAuthorized = true;

      // Mettre à jour et diffuser le leaderboard live avec l'état READY (fusion mémoire + SQL + participants)
      try {
        const rows = await raceManager.getMergedRaceActivities(race.id);
        if (rows.length > 0) {
          const sorted = RaceManager.sortRanking(rows as any);
          socketGateway.broadcastLeaderboard(race.id, RaceManager.toLiveMetrics(sorted, race));
        }
      } catch {}

      const timing = raceManager.getRaceTiming(race, new Date());
      const waitingForHost = isWaitingForHost(race);
      const secondsRemaining = (!waitingForHost && !(isFirstStrokeAutoStartRace(race) && race.status === "LOBBY") && (race.status === "LOBBY" || race.status === "COUNTDOWN"))
        ? timing.secondsUntilStart
        : 0;

      const totalParticipants = race.totalParticipants || (race.participants ? race.participants.size : 1);

      res.status(200).json({
        success: true,
        raceId: race.id,
        id: race.id,
        userId: participant?.userId || resolvedUserId,
        lane: participant?.lane || 1,
        totalParticipants,
        ready: Boolean(ready),
        entryAuthorized,
        ftmsEstimated,
        ...(telemetrySource ? { telemetrySource } : {}),
        connectionState: ready ? "READY" : "CONNECTED",
        allReady,
        allHumansReady: allReady,
        countdownTriggered,
        status: race.status === "RUNNING" ? "in_progress" : "waiting",
        internalStatus: race.status,
        waitingForHost,
        autoStart: Boolean(race.autoStart),
        secondsRemaining,
        countdownSeconds: secondsRemaining,
        startedAt: race.startedAt ? race.startedAt.toISOString() : undefined,
        startAtServerMs: timing.startAtServerMs,
        serverNowMs: timing.serverNowMs,
        lobbyEndsAt: (waitingForHost || (isFirstStrokeAutoStartRace(race) && race.status === "LOBBY"))
          ? undefined
          : (race.lobbyEndsAt ? race.lobbyEndsAt.toISOString() : undefined),
        startMode: race.startMode || "manual",
        scheduledStartTime: race.scheduledStartTime ? race.scheduledStartTime.toISOString() : undefined,
        scheduledStartTimeEpoch: race.scheduledStartTime ? Math.floor(race.scheduledStartTime.getTime() / 1000) : undefined,
        timezone: race.timezone || "Europe/Paris",
        waitingStatusMessage: ready
          ? (race.status === "COUNTDOWN"
              ? waitingStatusMessage
              : (race.startMode === "scheduled" && race.scheduledStartTime
                  ? `Rameur prêt - ${waitingStatusMessage}`
                  : "Rameur prêt - En attente du départ"))
          : waitingStatusMessage,
        message: ready
          ? (race.startMode === "scheduled" && race.scheduledStartTime
              ? `Rameur prêt - ${waitingStatusMessage}`
              : "Rameur prêt - En attente du départ")
          : waitingStatusMessage
      });
    } catch (err: unknown) {
      const message = err instanceof Error ? err.message : String(err);
      res.status(500).json({ success: false, error: message, message });
    }
  }
  /**
   * POST /api/rooms/leave
   * Quitter un salon privé et libérer la place/ligne
   */
  public static async leaveRoom(req: Request, res: Response): Promise<void> {
    try {
      const body = req.body || {};
      const query = req.query || {};
      const params = req.params || {};

      const code = String(params.identifier || body.code || query.code || body.pin || query.pin || body.roomId || query.roomId || body.roomCode || "").trim();
      let deviceToken = body.deviceToken || query.deviceToken || req.headers["x-device-token"];
      let jwtUserId = "";
      const leaveBearer = req.headers.authorization?.startsWith("Bearer ")
        ? req.headers.authorization.slice(7).trim()
        : (req.headers["x-access-token"] ? String(req.headers["x-access-token"]).trim() : "");
      if (leaveBearer) {
        const jwtCheck = JwtService.verify(leaveBearer);
        if (jwtCheck.valid && jwtCheck.payload?.userId) {
          jwtUserId = String(jwtCheck.payload.userId).trim();
        } else if (!deviceToken) {
          deviceToken = leaveBearer;
        }
      }

      let userId = body.userId || query.userId || jwtUserId;

      if (!userId && deviceToken) {
        const check = await pairingService.validateDeviceToken(String(deviceToken));
        if (check.valid && check.pairing) {
          userId = check.pairing.userId;
        }
      }

      if (!code) {
        res.status(400).json({
          success: false,
          error: "Identifiant de salon requis.",
          message: "Identifiant de salon requis."
        });
        return;
      }

      if (!userId) {
        res.status(400).json({
          success: false,
          error: "Identifiant d'utilisateur requis.",
          message: "Identifiant d'utilisateur requis."
        });
        return;
      }

      const forceAbandon = body.forceAbandon === true || query.forceAbandon === "true";
      const detachOnly = body.detachOnly === true || query.detachOnly === "true";
      const socketId = body.socketId ? String(body.socketId).trim() : (query.socketId ? String(query.socketId).trim() : undefined);

      const outcome = raceManager.leavePrivateRace(code, String(userId), {
        socketId,
        forceAbandon,
        detachOnly,
      });
      if ("error" in outcome) {
        res.status(outcome.statusCode).json({
          success: false,
          error: outcome.error,
          message: outcome.error
        });
        return;
      }

      if (!outcome.detachedOnly) {
        const leavingUser = await userStore.findUser(String(userId));
        const closedRace = raceManager.findPrivateRace(code);
        raceManager.clearUserActivePrivateRoom(
          [String(userId), leavingUser?.id, leavingUser?.login],
          closedRace?.id
        );
      }

      res.status(200).json({
        success: true,
        roomClosed: outcome.roomClosed,
        remainingParticipants: outcome.remainingParticipants,
        detachedOnly: outcome.detachedOnly ?? false,
      });
    } catch (err: unknown) {
      const message = err instanceof Error ? err.message : String(err);
      res.status(500).json({ success: false, error: message, message });
    }
  }

  /**
   * POST /api/rooms/:identifier/invite
   * Envoi d'invitations par e-mail (duel 1v1 ou régate multijoueur)
   * avec respect strict des quotas d'abonnement et option rendez-vous d'agenda iCalendar.
   */
  public static async inviteToRoom(req: Request, res: Response): Promise<void> {
    try {
      const identifier = String(req.params.identifier || req.body?.identifier || req.body?.code || "").trim();
      const body = req.body || {};
      const hostUserId = String(body.hostUserId || req.query.hostUserId || "").trim();
      const rawInvitees = body.invitees;
      const rawEmails = body.emails || (body.email ? [body.email] : []);
      const includeCalendarInvite = body.includeCalendarInvite !== undefined ? Boolean(body.includeCalendarInvite) : true;

      if (!identifier) {
        res.status(400).json({ success: false, error: "Identifiant ou code de salon requis." });
        return;
      }

      const race = raceManager.findPrivateRace(identifier);
      if (!race) {
        res.status(404).json({ success: false, error: "Salon privé introuvable ou expiré." });
        return;
      }

      if (race.status === "COMPLETED" || race.status === "ABANDONED" || race.status === "STOPPED") {
        res.status(410).json({ success: false, error: "Ce salon est déjà clôturé." });
        return;
      }

      // Vérification des droits : seul l'organisateur (ou admin Emma) peut inviter
      const hostUser = race.hostUserId ? await userStore.findUser(race.hostUserId) : null;
      const isEmma = isEmmaAdminUser(hostUserId, hostUser?.name);
      const isHost = Boolean(
        isEmma ||
        (race.hostUserId && hostUserId && race.hostUserId === hostUserId) ||
        (race.originalHostUserId && hostUserId && race.originalHostUserId === hostUserId)
      );

      if (!isHost) {
        res.status(403).json({ success: false, error: "Seul l'organisateur du salon peut envoyer des invitations." });
        return;
      }

      // Vérification des règles selon le mode de jeu (Duel vs Multi-joueurs)
      const isDuel = Boolean(race.isDuel1v1 || (race as any).gameMode === "duel_1v1" || (race as any).gameMode === "duel");

      let maxAllowedInvitations = 1;
      let planName = "Gratuite";
      let isHostAdmin = Boolean(hostUser?.isAdmin || (race.hostUserId ? isEmmaAdminUser(race.hostUserId, hostUser?.name) : false) || isEmma);

      if (!isDuel) {
        const limits = await subscriptionPlanService.getLimitsForTier(hostUser || "free");
        planName = limits.name;
        const planMax = Math.min(30, Math.max(2, Number(limits.maxParticipants) || 2));
        const maxCapacity = isHostAdmin ? 100 : planMax;
        const hostTakesSlot = Boolean(race.hostParticipates !== false && !race.adminAsSpectator);
        maxAllowedInvitations = Math.max(1, maxCapacity - (hostTakesSlot ? 1 : 0));
      }

      const resolution = await resolveRoomInvitees({
        rawInvitees,
        rawEmails,
        hostUser: hostUser || null,
        hostUserId: race.hostUserId || hostUserId,
        isDuel,
        maxAllowedInvitations,
        planName,
        isHostAdmin,
        requireAtLeastOne: true,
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

      const organizerLang = detectOrganizerLang({
        requestedLang: (req.body.lang || req.body.language || "").toString(),
        hostUser: hostUser || null,
        acceptLanguage: (req.headers["accept-language"] || "").toString(),
      });

      const { sentRecipients, hasCalendarInvite } = await dispatchRoomInvitations({
        race,
        invitees: resolution.invitees,
        hostUser: hostUser || null,
        hostUserId: race.hostUserId || hostUserId,
        isDuel,
        includeCalendarInvite,
        organizerLang,
        identifierFallback: identifier,
        senderPlatform: detectRequestPlatform(req),
      });

      res.status(200).json({
        success: true,
        count: sentRecipients.length,
        recipients: sentRecipients,
        maxAllowed: maxAllowedInvitations,
        hasCalendarInvite,
      });
    } catch (err: unknown) {
      const message = err instanceof Error ? err.message : String(err);
      res.status(500).json({ success: false, error: "Erreur envoi invitations: " + message });
    }
  }

  /**
   * POST /api/rooms/:identifier/push-pin
   * Force la mise à disposition / le renvoi du code PIN d'un salon privé vers la montre Garmin appairée.
   */
  public static async pushPinToWatch(req: Request, res: Response): Promise<void> {
    try {
      const body = req.body || {};
      const query = req.query || {};
      const identifier = String(
        req.params.identifier || body.code || body.roomId || query.code || ""
      ).trim();

      if (!identifier) {
        res.status(400).json({
          success: false,
          code: "ROOM_IDENTIFIER_REQUIRED",
          message: "Identifiant ou code de salon requis.",
        });
        return;
      }

      let deviceToken = String(
        body.deviceToken || query.deviceToken || req.headers["x-device-token"] || ""
      ).trim();
      let pushJwtUserId = "";
      const pushBearer = req.headers.authorization?.startsWith("Bearer ")
        ? req.headers.authorization.slice(7).trim()
        : (req.headers["x-access-token"] ? String(req.headers["x-access-token"]).trim() : "");
      if (pushBearer) {
        const jwtCheck = JwtService.verify(pushBearer);
        if (jwtCheck.valid && jwtCheck.payload?.userId) {
          pushJwtUserId = String(jwtCheck.payload.userId).trim();
        } else if (!deviceToken) {
          deviceToken = pushBearer;
        }
      }
      const rawUserId = String(body.userId || query.userId || pushJwtUserId || "").trim();

      if (!rawUserId && !deviceToken) {
        res.status(400).json({
          success: false,
          code: "NO_WATCH_PAIRED",
          message: "Aucune montre Garmin appairée à ce compte.",
        });
        return;
      }

      // 1. Rechercher le salon privé (avec réhydratation éventuelle pour un duel)
      let race = raceManager.findPrivateRace(identifier);
      if (!race) {
        const challenge = await duelService.getChallengeByRoom(identifier);
        if (challenge && (challenge.status === "PENDING" || challenge.status === "ACCEPTED")) {
          race = raceManager.restoreDuelRaceFromChallenge(challenge);
        }
      }
      if (!race) {
        res.status(404).json({
          success: false,
          code: "ROOM_NOT_FOUND",
          message: "Salon privé introuvable ou expiré.",
        });
        return;
      }

      if (
        race.status === "COMPLETED" ||
        race.status === "ABANDONED" ||
        race.status === "STOPPED" ||
        race.status === "CANCELLED"
      ) {
        res.status(410).json({
          success: false,
          code: "ROOM_CLOSED",
          message: "Ce salon privé est déjà terminé.",
        });
        return;
      }

      // 2. Vérifier l'appairage Garmin pour cet utilisateur / ce deviceToken
      let user = rawUserId ? await userStore.findUser(rawUserId) : null;
      let pairedUserId = "";
      let isPaired = false;

      if (deviceToken) {
        const tokenCheck = await pairingService.validateDeviceToken(deviceToken);
        if (tokenCheck.valid && tokenCheck.pairing) {
          isPaired = true;
          pairedUserId = String(tokenCheck.pairing.userId || "").trim();
        }
      }

      if (!isPaired && (rawUserId || user?.id || user?.login)) {
        const candidates = [rawUserId, user?.id, user?.login].filter(
          (v): v is string => Boolean(v && String(v).trim())
        );
        for (const candidate of candidates) {
          const status = await pairingService.getPairingStatus({ userId: candidate });
          if (status?.paired) {
            isPaired = true;
            pairedUserId = String((status as any).userId || candidate).trim();
            break;
          }
        }
      }

      if (!user && pairedUserId) {
        user = await userStore.findUser(pairedUserId);
      }

      if (!isPaired) {
        res.status(400).json({
          success: false,
          code: "NO_WATCH_PAIRED",
          message: "Aucune montre Garmin appairée à ce compte.",
        });
        return;
      }

      const pin = String(race.pinCode || race.code || "").trim();
      if (!pin) {
        res.status(400).json({
          success: false,
          code: "PIN_MISSING",
          message: "Aucun code PIN actif pour ce salon.",
        });
        return;
      }

      // 3. Mettre à jour / forcer la mise à disposition du salon pour GET /api/watch/active-private-room
      raceManager.setUserActivePrivateRoom(
        [rawUserId, user?.id, user?.login, pairedUserId],
        race
      );

      res.status(200).json({
        success: true,
        roomId: race.id,
        code: race.code,
        pin,
        roomName: race.title || `Salon ${race.code || pin}`,
        distance: Number(race.targetDistance) || 2000,
        status: race.status,
        message: "PIN envoyé à la montre Garmin.",
      });
    } catch (err: unknown) {
      const message = err instanceof Error ? err.message : String(err);
      res.status(500).json({ success: false, message: "Erreur envoi PIN vers la montre: " + message });
    }
  }
}

export default RoomController;

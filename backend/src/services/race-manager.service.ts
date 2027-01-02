import { Op } from "sequelize";
import db from "../models";
import { KayakCustomization } from "../models/user.model";
import socketGateway, { LiveRacerMetric } from "../websocket/socket.gateway";
import config from "../config";
import userStore from "./user-store.service";
import { isEmmaAdminUser } from "./auth.service";
import { calculateRacePoints, calculateRacePointsEarned, calculateRacePointsBreakdown, getLeagueByPoints, generateRealisticBotPace, calculateBotPhysics, isLeagueEligible } from "../utils/league.util";
import { CoachLiveState, CoachSequenceStep } from "./coach-plan.service";
import { ensureCurrentWeek, getTodayRewardedBotRaces } from "./league-db.service";
import { normalizeScenery, SceneryId } from "../utils/scenery.util";
import { isPrivateRoomObsolete } from "../utils/room-cleanup.util";

const Races = db.races;
const Activities = db.activities;
const Users = db.users;

/** Plage d'allure autorisée pour un bot de duel : 1:45 (105 s) à 2:45 (165 s) aux 500 m */
export const BOT_PACE_MIN = 105;
export const BOT_PACE_MAX = 165;

export interface PrivateParticipantInfo {
  userId: string;
  userName: string;
  guestName?: string;
  joinedAt: Date;
  pinClaimedAt?: Date;
  /** Renseigné uniquement quand la montre Garmin a elle-même rejoint le salon. */
  watchJoinedAt?: Date;
  country?: string;
  lane?: number;
  ready?: boolean;
  pinValidated?: boolean;
  connectionState?: "CONNECTED" | "READY" | "PENDING_PIN";
  socketId?: string;
  socketIds?: Set<string>;
  deviceToken?: string;
  deviceId?: string;
  exactDistance?: number;
  lastTelemetryAtMs?: number;
  lastTelemetrySeq?: number;
  lastTelemetryClientTimestampMs?: number;
  lastRowedAtMs?: number;
  lastElapsedSec?: number;
  lastClientElapsedSec?: number;
  lastGarminAtMs?: number;
  lastFtmsAtMs?: number;
  activeTelemetrySource?: "garmin" | "ftms" | "web_ble" | "simulator";
  activeTelemetryClientId?: string;
  hasProgressed?: boolean;
  isPaired?: boolean;
  isSimulated?: boolean;
  kayak?: KayakCustomization;
  hasLeft?: boolean;
  status?: string;
}

let _pairingService: any = null;
function getPairingService(): any {
  if (!_pairingService) {
    try {
      _pairingService = require("./pairing.service").default;
    } catch {
      _pairingService = null;
    }
  }
  return _pairingService;
}

export interface GuestBoardingTicket {
  ticketPin: string;
  roomId: string;
  guestName: string;
  userId: string;
  socketId?: string;
  lane: number;
  expiresAt: Date;
  claimedAt?: Date;
  deviceId?: string;
  deviceToken?: string;
}

export interface InvitedRoomUserInfo {
  userId: string;
  login?: string;
  email?: string;
  userName?: string;
  invitedAt: Date;
}

export interface RaceState {
  id: string;
  code?: string;
  title: string;
  type: "PUBLIC_HOURLY" | "PRIVATE_INVITE";
  status: "LOBBY" | "COUNTDOWN" | "RUNNING" | "COMPLETED" | "ABANDONED" | "STOPPED" | "CANCELLED";
  targetDistance: number;
  maxParticipants: number;
  maxDurationMinutes: number;
  lobbyEndsAt: Date;
  /** Authoritative absolute server timestamp (ms) when the race starts (COUNTDOWN -> RUNNING). */
  startAtServerMs?: number;
  startedAt?: Date;
  endedAt?: Date;
  pauseEndsAt?: Date;
  finalRanking?: RaceRankingEntry[];
  pinCode?: string; // Alphanumeric PIN (5 chars) for Garmin watch & quick join
  hostUserId?: string;
  hostUserName?: string;
  startMode?: "manual" | "scheduled";
  scheduledStartTime?: Date;
  timezone?: string;
  botCount?: number;
  botMinPace?: number;
  botMaxPace?: number;
  /** Mode de départ d'un duel contre un bot : décompte automatique ou attente du premier coup de rame */
  botStartMode?: "countdown" | "first_stroke";
  autoStart?: boolean;
  /** True when the organizer manually launched the race (e.g. early start on a scheduled duel). */
  manualStartTriggered?: boolean;
  hasBots?: boolean;
  isBotDuel?: boolean;
  isDuel1v1?: boolean;
  isSolo?: boolean;
  gameMode?: "solo" | "bot_duel" | "duel_1v1" | "multi";
  adminAsSpectator?: boolean;
  hostParticipates?: boolean;
  originalHostUserId?: string;
  botDuelSeatClaimed?: boolean;
  requiredLeague?: string;
  requiresSubscription?: boolean;
  scenery?: SceneryId;
  organizerCapacity?: number;
  totalParticipants?: number;
  createdAt?: Date;
  requireApproval?: boolean;
  participants?: Map<string, PrivateParticipantInfo>;
  pendingParticipants?: Map<string, PrivateParticipantInfo>;
  invitedUsers?: Map<string, InvitedRoomUserInfo>;
  rejectedParticipants?: Set<string>;
  hostHasLeft?: boolean;
  // Permanent Admin-managed Room
  isPermanent?: boolean;
  permanentRoomId?: string;
  permanentOpenedAt?: Date;
  permanentNextStartAt?: Date;
  permanentTimezone?: string;
  permanentNoShowTimeoutMinutes?: number;
  permanentOpenBeforeStartMinutes?: number;
  permanentAutoStartEnabled?: boolean;
  permanentLockedAt?: Date;
  // Coach Mode (Club / Élite)
  coachMode?: "none" | "ghost" | "plan";
  coachPlanId?: string;
  coachPlanTitle?: string;
  coachSteps?: CoachSequenceStep[];
  coachRuntime?: {
    currentStepIndex: number;
    stepStartedAtMs: number;
    stepStartStrokes: number;
    botExactDist: number;
    lastTickMs: number;
    finished: boolean;
  };
  coachLiveState?: CoachLiveState;
}

export function formatTimezoneAbbr(date: Date, timeZone: string): string {
  try {
    const dtf = new Intl.DateTimeFormat("fr-FR", { timeZone, timeZoneName: "short" });
    const part = dtf.formatToParts(date).find((p) => p.type === "timeZoneName")?.value;
    if (part) return ` ${part}`;
    return timeZone === "UTC" ? " UTC" : "";
  } catch {
    return timeZone === "UTC" ? " UTC" : "";
  }
}

export function parseDateTimeInTimezone(dateInput: Date | string, timeZone: string = "Europe/Paris"): Date {
  if (dateInput instanceof Date) {
    return Number.isFinite(dateInput.getTime()) ? dateInput : new Date();
  }
  if (!dateInput || typeof dateInput !== "string") {
    return new Date();
  }
  const clean = dateInput.trim();
  // If it already contains timezone offset (+HH:MM, -HH:MM or Z)
  if (/([+-]\d{2}:?\d{2}|Z)$/i.test(clean)) {
    const d = new Date(clean);
    if (Number.isFinite(d.getTime())) return d;
  }

  // Naive datetime format: YYYY-MM-DDTHH:mm or YYYY-MM-DD HH:mm
  const match = clean.match(/^(\d{4})-(\d{2})-(\d{2})[T ](\d{2}):(\d{2})(?::(\d{2}))?/);
  if (!match) {
    const d = new Date(clean);
    return Number.isFinite(d.getTime()) ? d : new Date();
  }

  const [_, yStr, mStr, dStr, hStr, minStr, sStr] = match;
  const year = parseInt(yStr, 10);
  const month = parseInt(mStr, 10);
  const day = parseInt(dStr, 10);
  const hour = parseInt(hStr, 10);
  const minute = parseInt(minStr, 10);
  const second = sStr ? parseInt(sStr, 10) : 0;

  try {
    const utcRef = new Date(Date.UTC(year, month - 1, day, hour, minute, second));
    const dtf = new Intl.DateTimeFormat("en-US", {
      timeZone: timeZone || "Europe/Paris",
      hour12: false,
      year: "numeric",
      month: "2-digit",
      day: "2-digit",
      hour: "2-digit",
      minute: "2-digit",
      second: "2-digit"
    });
    const parts = dtf.formatToParts(utcRef);
    const getVal = (type: string) => parseInt(parts.find((p) => p.type === type)?.value || "0", 10);
    const tzYear = getVal("year");
    const tzMonth = getVal("month");
    const tzDay = getVal("day");
    let tzHour = getVal("hour");
    if (tzHour === 24) tzHour = 0;
    const tzMin = getVal("minute");
    const tzSec = getVal("second");

    const tzTimeAsUtc = Date.UTC(tzYear, tzMonth - 1, tzDay, tzHour, tzMin, tzSec);
    const offsetMs = tzTimeAsUtc - utcRef.getTime();

    return new Date(utcRef.getTime() - offsetMs);
  } catch {
    return new Date(clean);
  }
}

export function formatDetailedCountdown(msUntilStart: number): string {
  if (msUntilStart <= 0) return "imminent";
  const totalSec = Math.max(0, Math.ceil(msUntilStart / 1000));
  const days = Math.floor(totalSec / 86400);
  const hours = Math.floor((totalSec % 86400) / 3600);
  const minutes = Math.floor((totalSec % 3600) / 60);
  const seconds = totalSec % 60;

  if (days > 0) {
    return `${days}j ${hours}h ${minutes}m ${seconds}s`;
  }
  if (hours > 0) {
    return `${hours}h ${minutes}m ${seconds}s`;
  }
  if (seconds > 0 && minutes > 0) {
    return `${minutes}m ${seconds < 10 ? "0" : ""}${seconds}s`;
  }
  if (seconds > 0 && minutes === 0) {
    return `${seconds}s`;
  }
  return `${minutes} min`;
}

export function isFirstStrokeAutoStartRace(race?: Partial<RaceState> | null): boolean {
  if (!race) return false;
  return Boolean(race.isSolo || race.isBotDuel);
}

export function isWaitingForHost(race?: Partial<RaceState> | null): boolean {
  if (!race) return false;
  if (race.type === "PUBLIC_HOURLY") return false;
  if (race.status !== "LOBBY" || race.autoStart) return false;
  if (isFirstStrokeAutoStartRace(race)) return false;
  return true;
}

export function getWaitingStatusMessage(race: RaceState, now: Date = new Date()): string {
  if (race.status === "RUNNING") {
    return "Course en cours";
  }
  if (race.status === "COMPLETED" || race.status === "ABANDONED") {
    return "Course terminée";
  }
  if (race.status === "COUNTDOWN") {
    const sec = Math.max(0, Math.ceil((race.lobbyEndsAt.getTime() - now.getTime()) / 1000));
    return `Départ dans ${sec}s`;
  }
  const isScheduledDuel = Boolean(race.isDuel1v1 && race.startMode === "scheduled" && race.scheduledStartTime);
  if (race.isDuel1v1 && !isScheduledDuel) {
    const count = race.participants ? race.participants.size : 0;
    if (count < 2) {
      return "En attente de l'adversaire...";
    }
    const anyNotReady = race.participants
      ? Array.from(race.participants.values()).some((p) => p.ready === false)
      : false;
    if (anyNotReady) {
      return "Adversaire en cours de connexion au rameur...";
    }
    return "Adversaire connecté - Préparez-vous (départ dans 15s)";
  }
  if (race.isSolo) {
    return "Ligne 1 attribuée - Donnez un coup de rame pour démarrer";
  }
  if (race.isBotDuel) {
    const anyNotReady = race.participants
      ? Array.from(race.participants.values()).some((p) => p.ready === false)
      : false;
    if (anyNotReady) {
      return "Ligne 1 attribuée - Donnez un coup de rame pour démarrer";
    }
    return "Donnez un coup de rame pour déclencher le départ contre le bot";
  }
  if (race.startMode === "scheduled" && race.scheduledStartTime) {
    const msUntilStart = race.scheduledStartTime.getTime() - now.getTime();
    const targetTz = race.timezone || "Europe/Paris";

    const timeFmt = new Intl.DateTimeFormat("fr-FR", {
      timeZone: targetTz,
      hour: "2-digit",
      minute: "2-digit"
    });
    const dateFmt = new Intl.DateTimeFormat("fr-FR", {
      timeZone: targetTz,
      weekday: "short",
      day: "numeric",
      month: "short"
    });

    const timeStr = timeFmt.format(race.scheduledStartTime);
    const todayStr = dateFmt.format(now);
    const raceDateStr = dateFmt.format(race.scheduledStartTime);
    const isSameDay = todayStr === raceDateStr;
    const tzLabel = formatTimezoneAbbr(race.scheduledStartTime, targetTz);

    if (msUntilStart <= 0) {
      if (race.isDuel1v1) {
        const engagedHumans = race.participants
          ? Array.from(race.participants.values()).filter(
              (p) =>
                !RaceManager.isBotParticipant(p.userId, p) &&
                !p.hasLeft &&
                p.status !== "abandoned" &&
                p.pinValidated !== false &&
                p.connectionState !== "PENDING_PIN"
            )
          : [];
        if (engagedHumans.length < 2) {
          return `En attente de l'adversaire (prévu à ${timeStr}${tzLabel})`;
        }
        if (engagedHumans.some((p) => p.ready === false)) {
          return `Adversaire en cours de connexion au rameur (prévu à ${timeStr}${tzLabel})`;
        }
      }
      return `Départ imminent (prévu à ${timeStr}${tzLabel})`;
    }

    const durationStr = formatDetailedCountdown(msUntilStart);
    if (isSameDay) {
      return `Départ prévu à ${timeStr}${tzLabel} (dans ${durationStr})`;
    } else {
      return `Départ prévu ${raceDateStr} à ${timeStr}${tzLabel} (dans ${durationStr})`;
    }
  }
  if (race.autoStart && race.lobbyEndsAt) {
    const msUntilStart = race.lobbyEndsAt.getTime() - now.getTime();
    if (msUntilStart > 0) {
      const durationStr = formatDetailedCountdown(msUntilStart);
      return `Départ dans ${durationStr}`;
    }
  }
  if (race.isPermanent && race.permanentAutoStartEnabled && race.permanentLockedAt) {
    const targetTz = race.permanentTimezone || race.timezone || "Europe/Paris";
    const timeStr = new Intl.DateTimeFormat("fr-FR", {
      timeZone: targetTz,
      hour: "2-digit",
      minute: "2-digit",
    }).format(race.permanentLockedAt);
    const tzLabel = formatTimezoneAbbr(race.permanentLockedAt, targetTz);
    const msUntilStart = race.permanentLockedAt.getTime() - now.getTime();
    if (msUntilStart <= 0) {
      return `Départ automatique imminent (prévu à ${timeStr}${tzLabel})`;
    }
    const durationStr = formatDetailedCountdown(msUntilStart);
    return `Départ automatique prévu à ${timeStr}${tzLabel} (dans ${durationStr})`;
  }
  return "En attente du signal de départ de l'organisateur...";
}

export interface RaceTiming {
  /** Seconds before the start (lobby / countdown only, 0 once running). */
  secondsUntilStart: number;
  /** Seconds since the start (0 until the race is running). */
  elapsedSeconds: number;
  /** Seconds left before the automatic end of the game (max duration - elapsed). */
  remainingSeconds: number;
  maxDurationSeconds: number;
  /** Authoritative absolute server timestamp (ms) for race start (when known). */
  startAtServerMs?: number;
  /** Current server wall-clock timestamp (ms) when this timing snapshot was computed. */
  serverNowMs: number;
}

export interface RaceRankingEntry {
  rank: number;
  userId: string;
  userName: string;
  netDistance: number;
  status: string;
  isBot: boolean;
  isSimulated?: boolean;
  points?: number;
  pointsEarned?: number;
  pointsBreakdown?: string;
  isEstimated?: boolean;
  estimatedTime?: number;
}

export interface ActivePrivateRoomInfo {
  roomId: string;
  pin: string;
  roomName: string;
  distance: number;
  status: string;
  updatedAt: Date;
}

export class RaceManager {
  /** A human racer who did not send any data for this long is considered gone. */
  private static readonly HUMAN_INACTIVE_MS = 5 * 60 * 1000;
  /** Un coureur n'ayant plus ramé (inactivité / rupture) depuis 1 minute (60s) est considéré comme ayant abandonné (DNF). */
  public static readonly INACTIVITY_ABANDON_MS = 60 * 1000;
  public static readonly INACTIVITY_ABANDON_SOLO_MS = 120 * 1000;
  /** Délai d'inactivité avant abandon pour courses duel / multi (configurable dynamiquement par l'admin). */
  public inactivityAbandonMs: number = 60 * 1000;
  /** Délai d'inactivité avant abandon pour courses solo / contre un bot (configurable dynamiquement par l'admin). */
  public inactivityAbandonSoloMs: number = 120 * 1000;
  /** Délai d'inactivité avant abandon pour courses publiques (configurable dynamiquement par l'admin). */
  public inactivityAbandonPublicMs: number = 60 * 1000;

  public static isSoloOrBotRace(race?: Partial<RaceState> | null): boolean {
    if (!race) return false;
    return Boolean(
      race.isSolo ||
      race.isBotDuel ||
      race.gameMode === "solo" ||
      race.gameMode === "bot_duel"
    );
  }

  public getInactivityAbandonMs(race?: Partial<RaceState> | null): number {
    if (race?.type === "PUBLIC_HOURLY") {
      return this.inactivityAbandonPublicMs;
    }
    return RaceManager.isSoloOrBotRace(race)
      ? this.inactivityAbandonSoloMs
      : this.inactivityAbandonMs;
  }
  /** Distance minimale de dépassement pour le changement d'eau (configurable dynamiquement par l'admin). */
  public overtakeThresholdM: number = 5;
  public raceCanvasMode: "global_fit" | "follow_camera" = "follow_camera";

  private static instance: RaceManager;
  private currentPublicRace: RaceState | null = null;
  private privateRaces: Map<string, RaceState> = new Map(); // code -> RaceState
  private privateRacesById: Map<string, RaceState> = new Map(); // raceId -> RaceState
  private activePrivateRoomsByUserId: Map<string, ActivePrivateRoomInfo> = new Map(); // normalized userId/login -> active private room
  private pinToRaceMap: Map<string, { raceId: string; lane: number }> = new Map(); // 4-5 chars PIN -> race
  private reservedPins: Set<string> = new Set(); // Permanent admin room PINs (never reassigned)
  private onPermanentRaceFinished?: (permanentRoomId: string, raceId: string, status: string) => void;
  private guestTicketsByPin: Map<string, GuestBoardingTicket> = new Map(); // 5-char ticketPin -> GuestBoardingTicket
  private pendingNextPublicParticipants: Map<string, { userId: string; userName?: string; deviceId?: string; deviceToken?: string; isPaired?: boolean }> = new Map();
  private loopTimer: NodeJS.Timeout | null = null;
  private loopBusy = false;
  private publicTickChain: Promise<void> = Promise.resolve();

  public isPublicRaceEnabled: boolean = true;
  public publicRaceDistanceM: number = 1000;
  public publicMaxDurationSec: number = 600;
  public publicMaxPlayers: number = 6;
  public publicBotCount: number = 2;
  public publicInterRaceDelaySec: number = 120;

  public adminPrivateRaceConfig = {
    maxDurationMinutes: 55,
  };

  public adminPublicRaceConfig = {
    targetDistance: 1000,
    maxParticipants: 6,
    maxDurationMinutes: 10,
    privateMaxDurationMinutes: 55,
    defaultBotsCount: 2,
    defaultBotsPace: 145, // 2:25 / 500m (palier débutant/loisir 2m20s - 2m45s)
    countdownAfterLastJoinSeconds: 15,
    lobbyWaitMinutes: 2,
  };

  private constructor() {
    this.loadPublicRaceSettingsFromDb().catch(() => {});
    socketGateway.registerRaceSnapshotProvider(async (raceId) => {
      const race = this.getRaceById(raceId) || this.findPrivateRace(raceId);
      if (!race) return null;
      const rows = await this.getMergedRaceActivities(race.id);
      const sorted = RaceManager.sortRanking(rows);
      return {
        status: race.status,
        statusDetails: {
          targetDistance: race.targetDistance,
          startAtServerMs: race.startAtServerMs,
          startedAt: race.startedAt,
          lobbyEndsAt: race.lobbyEndsAt,
        },
        leaderboard: RaceManager.toLiveMetrics(sorted, race),
        coachState: race.coachLiveState,
      };
    });
    this.startOrchestratorLoop();
  }

  /**
   * Recharge les paramètres dynamiques depuis la table PostgreSQL public_race_settings
   */
  public async loadPublicRaceSettingsFromDb(): Promise<void> {
    try {
      if (db.publicRaceSettings) {
        const row = await db.publicRaceSettings.findByPk(1);
        if (row) {
          const plain: any = typeof row.toJSON === "function" ? row.toJSON() : row;
          this.isPublicRaceEnabled = Boolean(plain.isEnabled ?? plain.is_enabled ?? true);
          this.publicRaceDistanceM = Number(plain.raceDistanceM ?? plain.race_distance_m ?? 1000);
          this.publicMaxDurationSec = Number(plain.maxDurationSec ?? plain.max_duration_sec ?? 600);
          this.publicMaxPlayers = Number(plain.maxPlayers ?? plain.max_players ?? 6);
          this.publicBotCount = Number(plain.botCount ?? plain.bot_count ?? 2);
          this.publicInterRaceDelaySec = Number(plain.interRaceDelaySec ?? plain.inter_race_delay_sec ?? 120);

          const customOvertake = Number(plain.overtakeThresholdM ?? plain.overtake_threshold_m ?? 5);
          if (!isNaN(customOvertake) && customOvertake >= 1 && customOvertake <= 50) {
            this.overtakeThresholdM = customOvertake;
          }
          const customCanvasMode = String(plain.raceCanvasMode ?? plain.race_canvas_mode ?? "follow_camera");
          if (customCanvasMode === "global_fit" || customCanvasMode === "follow_camera") {
            this.raceCanvasMode = customCanvasMode;
          }
          const customInactivity = Number(plain.inactivityAbandonSec ?? plain.inactivity_abandon_sec ?? 60);
          if (!isNaN(customInactivity) && customInactivity >= 15 && customInactivity <= 600) {
            this.inactivityAbandonMs = customInactivity * 1000;
          }
          const customInactivitySolo = Number(plain.inactivityAbandonSoloSec ?? plain.inactivity_abandon_solo_sec ?? 120);
          if (!isNaN(customInactivitySolo) && customInactivitySolo >= 15 && customInactivitySolo <= 1800) {
            this.inactivityAbandonSoloMs = customInactivitySolo * 1000;
          }
          const customInactivityPublic = Number(plain.inactivityAbandonPublicSec ?? plain.inactivity_abandon_public_sec ?? 60);
          if (!isNaN(customInactivityPublic) && customInactivityPublic >= 15 && customInactivityPublic <= 600) {
            this.inactivityAbandonPublicMs = customInactivityPublic * 1000;
          }

          this.adminPublicRaceConfig.targetDistance = this.publicRaceDistanceM;
          this.adminPublicRaceConfig.maxParticipants = this.publicMaxPlayers;
          this.adminPublicRaceConfig.defaultBotsCount = this.publicBotCount;
          this.adminPublicRaceConfig.maxDurationMinutes = Math.max(1, Math.round(this.publicMaxDurationSec / 60));
          this.adminPublicRaceConfig.lobbyWaitMinutes = Math.max(1, Math.round(this.publicInterRaceDelaySec / 60));

          if (this.currentPublicRace && (this.currentPublicRace.status === "LOBBY" || this.currentPublicRace.status === "COUNTDOWN")) {
            this.currentPublicRace.targetDistance = this.publicRaceDistanceM;
            this.currentPublicRace.maxParticipants = this.publicMaxPlayers;
            this.currentPublicRace.maxDurationMinutes = Math.max(1, Math.round(this.publicMaxDurationSec / 60));
            this.currentPublicRace.botCount = this.publicBotCount;
          }
        }
      }
    } catch (err) {
      // Tolérance DB
    }
  }

  /**
   * Interrupteur maître marche/arrêt des courses publiques
   */
  public async togglePublicRaces(enabled: boolean): Promise<boolean> {
    this.isPublicRaceEnabled = Boolean(enabled);
    try {
      if (db.publicRaceSettings) {
        await db.publicRaceSettings.update({ isEnabled: this.isPublicRaceEnabled }, { where: { id: 1 } });
      }
    } catch {}

    if (!this.isPublicRaceEnabled) {
      console.log("[RaceManager] Courses publiques suspendues par l'administrateur.");
      socketGateway.broadcastRaceStatus("PUBLIC", "PUBLIC_RACES_SUSPENDED", {
        message: "Les courses publiques sont temporairement suspendues",
        isSuspended: true,
        timestamp: Date.now(),
      });
      if (this.currentPublicRace && this.currentPublicRace.status === "LOBBY") {
        this.currentPublicRace.status = "ABANDONED";
        this.currentPublicRace = null;
      }
    } else {
      console.log("[RaceManager] Courses publiques réactivées par l'administrateur.");
      socketGateway.broadcastRaceStatus("PUBLIC", "PUBLIC_RACES_RESUMED", {
        message: "Les courses publiques ont repris.",
        isSuspended: false,
        timestamp: Date.now(),
      });
      if (!this.currentPublicRace || this.currentPublicRace.status === "COMPLETED" || this.currentPublicRace.status === "ABANDONED") {
        await this.initNextPublicRace();
      }
    }
    return this.isPublicRaceEnabled;
  }

  public static getInstance(): RaceManager {
    if (!RaceManager.instance) {
      RaceManager.instance = new RaceManager();
    }
    return RaceManager.instance;
  }

  public static normalizeMeetCode(raw: string): string | null {
    if (!raw || typeof raw !== "string") return null;
    const cleaned = raw.trim().toLowerCase().replace(/[^a-z0-9]/g, "");
    if (/^[a-z]{9}$/.test(cleaned)) {
      return `${cleaned.slice(0, 3)}-${cleaned.slice(3, 6)}-${cleaned.slice(6, 9)}`;
    }
    return null;
  }

  /**
   * Détermine si une entrée de participant correspond à un bot virtuel.
   */
  public static isBotParticipant(userId?: string, participant?: any): boolean {
    const uid = String(userId || participant?.userId || "").trim();
    return Boolean(participant?.isBot) || uid.startsWith("bot_");
  }

  /**
   * Compte strictement les joueurs humains engagés et actifs sur la course (hors bots et hors joueurs ayant quitté/abandonné).
   */
  public getEngagedHumanCount(race?: RaceState | null): number {
    if (!race || !race.participants) return 0;
    let count = 0;
    for (const [uid, p] of race.participants.entries()) {
      if (RaceManager.isBotParticipant(uid, p)) continue;
      if (p.hasLeft === true || p.status === "abandoned") continue;
      count++;
    }
    return count;
  }

  /**
   * Retourne le plafond effectif de joueurs humains autorisés sur la course :
   * - Course publique : configuration fixée par l'administrateur (publicMaxPlayers / adminPublicRaceConfig.maxParticipants)
   * - Salon privé : 1 en Solo, 1 humain en Duel contre un Bot, 2 en Duel 1v1, ou min(maxParticipants, organizerCapacity) en Multi
   */
  public getEffectiveMaxHumanParticipants(race?: RaceState | null): number {
    if (!race) return this.publicMaxPlayers || this.adminPublicRaceConfig.maxParticipants || 6;
    if (race.type === "PUBLIC_HOURLY") {
      return race.maxParticipants || this.publicMaxPlayers || this.adminPublicRaceConfig.maxParticipants || 6;
    }
    if (race.isPermanent) {
      return Math.max(1, Math.min(100, Number(race.maxParticipants) || 100));
    }
    if (race.isSolo || race.gameMode === "solo") return 1;
    if (race.isBotDuel || race.gameMode === "bot_duel") return 1;
    if (race.isDuel1v1 || race.gameMode === "duel_1v1") return 2;
    const roomMax = race.maxParticipants || 8;
    if (race.organizerCapacity && race.organizerCapacity > 0) {
      return Math.min(roomMax, race.organizerCapacity);
    }
    return roomMax;
  }

  /**
   * Vérifie si un joueur (identifié par userId, deviceToken, deviceId ou userName) est légitimement engagé sur la course.
   */
  public verifyPlayerEngaged(
    race: RaceState | null | undefined,
    criteria: {
      userId?: string;
      rawUserId?: string;
      jwtUserId?: string;
      deviceToken?: string;
      deviceId?: string;
      userName?: string;
    }
  ): {
    engaged: boolean;
    participant?: PrivateParticipantInfo;
    canonicalUserId?: string;
    reason?: string;
  } {
    if (!race) {
      return { engaged: false, reason: "race_not_found" };
    }
    if (["ABANDONED", "CANCELLED", "STOPPED"].includes(race.status)) {
      return { engaged: false, reason: "race_closed" };
    }

    const cleanUid = criteria.userId ? String(criteria.userId).trim() : "";
    const cleanRawUid = criteria.rawUserId ? String(criteria.rawUserId).trim() : "";
    const cleanJwtUid = criteria.jwtUserId ? String(criteria.jwtUserId).trim() : "";
    const cleanTok = criteria.deviceToken ? String(criteria.deviceToken).trim() : "";
    const cleanDevId = criteria.deviceId ? String(criteria.deviceId).trim() : "";
    const cleanName = criteria.userName ? String(criteria.userName).trim() : "";

    const candidateLowerIds = new Set<string>();
    const resolvedAccountIds = new Set<string>();
    for (const cid of [cleanUid, cleanRawUid, cleanJwtUid]) {
      if (!cid) continue;
      candidateLowerIds.add(cid.toLowerCase());
      const matchedUser = userStore.findUserSync(cid);
      if (matchedUser) {
        if (matchedUser.id) {
          candidateLowerIds.add(matchedUser.id.toLowerCase());
          resolvedAccountIds.add(matchedUser.id.toLowerCase());
        }
        if (matchedUser.login) {
          candidateLowerIds.add(matchedUser.login.toLowerCase());
        }
      }
    }

    if (race.rejectedParticipants) {
      if (
        (cleanUid && race.rejectedParticipants.has(cleanUid)) ||
        (cleanRawUid && race.rejectedParticipants.has(cleanRawUid)) ||
        (cleanJwtUid && race.rejectedParticipants.has(cleanJwtUid))
      ) {
        return { engaged: false, reason: "rejected" };
      }
    }

    if (race.participants) {
      // 1. Correspondance directe par userId, rawUserId ou jwtUserId
      const direct =
        (cleanUid && race.participants.get(cleanUid)) ||
        (cleanRawUid && race.participants.get(cleanRawUid)) ||
        (cleanJwtUid && race.participants.get(cleanJwtUid));
      if (direct && !RaceManager.isBotParticipant(direct.userId, direct)) {
        if (direct.hasLeft === true || direct.status === "abandoned") {
          return { engaged: false, participant: direct, canonicalUserId: direct.userId, reason: "player_left_or_abandoned" };
        }
        return { engaged: true, participant: direct, canonicalUserId: direct.userId };
      }

      // 2. Correspondance par identifiant/compte canonique (id <-> login), deviceToken ou deviceId
      for (const [uid, p] of race.participants.entries()) {
        if (RaceManager.isBotParticipant(uid, p)) continue;
        const uidLower = uid.toLowerCase();
        const pUidLower = (p.userId || "").toLowerCase();
        let matchUid = candidateLowerIds.has(uidLower) || candidateLowerIds.has(pUidLower);
        if (!matchUid && resolvedAccountIds.size > 0) {
          const partUser = userStore.findUserSync(p.userId) || userStore.findUserSync(uid);
          if (partUser?.id && resolvedAccountIds.has(partUser.id.toLowerCase())) {
            matchUid = true;
          }
        }
        const matchTok = Boolean(cleanTok && p.deviceToken && p.deviceToken === cleanTok);
        const matchDev = Boolean(cleanDevId && p.deviceId && p.deviceId === cleanDevId);

        if (matchUid || matchTok || matchDev) {
          if (p.hasLeft === true || p.status === "abandoned") {
            return { engaged: false, participant: p, canonicalUserId: p.userId, reason: "player_left_or_abandoned" };
          }
          return { engaged: true, participant: p, canonicalUserId: p.userId };
        }
      }

      // 3. En salon privé uniquement : correspondance par pseudo invité exact si le joueur envoie son guestName comme userId avec son token ou sur son siège réservé
      if (race.type === "PRIVATE_INVITE") {
        for (const [uid, p] of race.participants.entries()) {
          if (RaceManager.isBotParticipant(uid, p)) continue;
          const pName = (p.guestName || p.userName || "").trim().toLowerCase();
          if (pName && ((cleanUid && pName === cleanUid.toLowerCase()) || (cleanRawUid && pName === cleanRawUid.toLowerCase()) || (cleanName && pName === cleanName.toLowerCase()))) {
            // S'il y a un token sur le participant, il doit correspondre (ou pas de token exigé)
            if (!p.deviceToken || !cleanTok || p.deviceToken === cleanTok) {
              if (p.hasLeft === true || p.status === "abandoned") {
                return { engaged: false, participant: p, canonicalUserId: p.userId, reason: "player_left_or_abandoned" };
              }
              return { engaged: true, participant: p, canonicalUserId: p.userId };
            }
          }
        }
      }
    }

    if (race.pendingParticipants) {
      if ((cleanUid && race.pendingParticipants.has(cleanUid)) || (cleanRawUid && race.pendingParticipants.has(cleanRawUid))) {
        return { engaged: false, reason: "pending_approval" };
      }
    }

    return { engaged: false, reason: "not_engaged" };
  }

  /**
   * Purge et rejette automatiquement toutes les demandes en attente lorsque la capacité maximale du salon est atteinte.
   */
  public rejectRemainingPendingParticipants(race: RaceState): void {
    if (!race.pendingParticipants || race.pendingParticipants.size === 0) return;
    if (!race.rejectedParticipants) {
      race.rejectedParticipants = new Set();
    }
    for (const pendingUid of Array.from(race.pendingParticipants.keys())) {
      race.pendingParticipants.delete(pendingUid);
      race.rejectedParticipants.add(pendingUid);
      socketGateway.broadcastPrivateRoomUpdate(race.id, {
        type: "PARTICIPANT_REJECTED",
        userId: pendingUid,
        reason: "quota_reached"
      });
    }
  }

  private lastBotDbPersistAt = new Map<string, number>();
  private exactStartTimers = new Map<string, NodeJS.Timeout>();

  public clearExactStartTimer(raceId: string): void {
    const existing = this.exactStartTimers.get(raceId);
    if (existing) {
      clearTimeout(existing);
      this.exactStartTimers.delete(raceId);
    }
  }

  public scheduleExactStart(race: RaceState, isPublic: boolean): void {
    this.clearExactStartTimer(race.id);
    if (race.status !== "COUNTDOWN" || !race.startAtServerMs) return;
    const targetMs = race.startAtServerMs;
    const delayMs = Math.max(0, targetMs - Date.now()) + 5;
    const timer = setTimeout(() => {
      this.exactStartTimers.delete(race.id);
      if (race.status !== "COUNTDOWN") return;
      if (isPublic) {
        if (this.currentPublicRace?.id === race.id) {
          this.tickPublicRace().catch((err) => {
            console.error("[RaceManager] Exact start public tick failed:", err);
          });
        }
      } else {
        this.tickPrivateRaces().catch((err) => {
          console.error("[RaceManager] Exact start private tick failed:", err);
        });
      }
    }, delayMs);
    if (typeof timer.unref === "function") {
      timer.unref();
    }
    this.exactStartTimers.set(race.id, timer);
  }

  public enterCountdownState(
    race: RaceState,
    startAtServerMs: number,
    options?: { isPublic?: boolean; reason?: string; extraDetails?: Record<string, any> }
  ): void {
    const serverNowMs = Date.now();
    const targetStartMs = Math.max(serverNowMs, Math.round(startAtServerMs));
    const countdownSec = Math.max(1, Math.ceil((targetStartMs - serverNowMs) / 1000));
    race.status = "COUNTDOWN";
    race.lobbyEndsAt = new Date(targetStartMs);
    race.startAtServerMs = targetStartMs;
    race.startedAt = undefined;
    const isPublic = options?.isPublic ?? race.type === "PUBLIC_HOURLY";
    this.scheduleExactStart(race, isPublic);
    socketGateway.broadcastRaceStatus(race.id, "COUNTDOWN", {
      lobbyEndsAt: race.lobbyEndsAt,
      startAtServerMs: targetStartMs,
      serverNowMs,
      secondsUntilStart: countdownSec,
      countdownSeconds: countdownSec,
      ...(options?.reason ? { reason: options.reason } : {}),
      ...(options?.extraDetails || {}),
    });
  }

  /**
   * Main state machine ticker running every 1 second.
   * The loop is re-entrancy safe: a slow DB round-trip never overlaps the next tick.
   */
  private startOrchestratorLoop(): void {
    if (this.loopTimer) clearInterval(this.loopTimer);
    this.loopTimer = setInterval(async () => {
      if (this.loopBusy) return;
      this.loopBusy = true;
      try {
        const tasks: Promise<any>[] = [];
        if (this.currentPublicRace || this.isPublicRaceEnabled) {
          tasks.push(
            this.tickPublicRace().catch((err) => {
              console.error("[RaceManager] Error in tickPublicRace:", err);
            })
          );
        }
        tasks.push(
          this.tickPrivateRaces().catch((err) => {
            console.error("[RaceManager] Error in tickPrivateRaces:", err);
          })
        );
        await Promise.all(tasks);
      } catch (err) {
        console.error("[RaceManager] Error in tick:", err);
      } finally {
        this.loopBusy = false;
      }
    }, 1000);
    if (typeof this.loopTimer.unref === "function") {
      this.loopTimer.unref();
    }
  }

  // ---------------------------------------------------------------------------
  // Shared helpers (ranking, timing, bots)
  // ---------------------------------------------------------------------------

  /**
   * Race timing snapshot used by every client (web, watch) to display the countdown before the start
   * and the remaining duration of the game once it is running (max 55 minutes).
   */
  public getRaceTiming(race: RaceState, now: Date = new Date()): RaceTiming {
    const nowMs = now.getTime();
    const maxDurationSeconds = Math.round((race.maxDurationMinutes || 55) * 60);
    let secondsUntilStart = 0;
    let elapsedSeconds = 0;
    let remainingSeconds = maxDurationSeconds;
    let startAtServerMs: number | undefined;

    if (race.status === "LOBBY" || race.status === "COUNTDOWN") {
      const isPublicHourly = race.type === "PUBLIC_HOURLY";
      const isWaitingWithoutCountdown =
        race.status === "LOBBY" &&
        !isPublicHourly &&
        (isFirstStrokeAutoStartRace(race) || !race.autoStart);
      if (isWaitingWithoutCountdown) {
        secondsUntilStart = 0;
      } else {
        const targetMs = race.startAtServerMs || race.lobbyEndsAt.getTime();
        if (race.status === "COUNTDOWN" || race.autoStart || isPublicHourly) {
          startAtServerMs = targetMs;
        }
        secondsUntilStart = Math.max(0, Math.ceil((targetMs - nowMs) / 1000));
      }
    } else if (race.status === "RUNNING") {
      const startMs = race.startedAt ? race.startedAt.getTime() : (race.startAtServerMs || nowMs);
      startAtServerMs = startMs;
      elapsedSeconds = Math.max(0, Math.floor((nowMs - startMs) / 1000));
      remainingSeconds = Math.max(0, maxDurationSeconds - elapsedSeconds);
    } else {
      if (race.pauseEndsAt && race.pauseEndsAt.getTime() > nowMs) {
        secondsUntilStart = Math.max(0, Math.ceil((race.pauseEndsAt.getTime() - nowMs) / 1000));
      }
      if (race.startedAt) {
        startAtServerMs = race.startedAt.getTime();
        const endMs = (race.endedAt || now).getTime();
        elapsedSeconds = Math.max(0, Math.floor((endMs - race.startedAt.getTime()) / 1000));
      }
      remainingSeconds = 0;
    }

    return { secondsUntilStart, elapsedSeconds, remainingSeconds, maxDurationSeconds, startAtServerMs, serverNowMs: nowMs };
  }

  /**
   * Official ranking: racers who crossed the line come first (earliest finish first);
   * everybody else is ranked on the distance covered when the race ends.
   */
  public static sortRanking<T extends { get: (key: string) => any }>(rows: T[]): T[] {
    const toMs = (v: any): number => {
      if (!v) return Number.MAX_SAFE_INTEGER;
      const t = new Date(v).getTime();
      return Number.isFinite(t) ? t : Number.MAX_SAFE_INTEGER;
    };
    return [...rows].sort((a, b) => {
      const aAb = a.get("status") === "abandoned" ? 1 : 0;
      const bAb = b.get("status") === "abandoned" ? 1 : 0;
      if (aAb !== bAb) return aAb - bAb;
      const aFin = a.get("status") === "finished" ? 0 : 1;
      const bFin = b.get("status") === "finished" ? 0 : 1;
      if (aFin !== bFin) return aFin - bFin;
      if (aFin === 0) {
        const byFinish = toMs(a.get("finishedAt")) - toMs(b.get("finishedAt"));
        if (byFinish !== 0) return byFinish;
        return ((a.get("elapsedTime") as number) || 0) - ((b.get("elapsedTime") as number) || 0);
      }
      const byDist = ((b.get("netDistance") as number) || 0) - ((a.get("netDistance") as number) || 0);
      if (byDist !== 0) return byDist;
      return ((a.get("elapsedTime") as number) || 0) - ((b.get("elapsedTime") as number) || 0);
    });
  }

  /**
   * Retourne le timestamp (ms) du dernier coup de rame effectif pour un participant.
   * Si lastRowedAtMs est connu (> 0), les paquets à effort nul qui mettent à jour updatedAt
   * ne réinitialisent pas le compteur d'inactivité.
   */
  public static getLastRowedBaselineMs(
    row: any,
    participant?: PrivateParticipantInfo,
    memAct?: any,
    race?: RaceState | null
  ): number {
    const getVal = (f: string) => (typeof row?.get === "function" ? row.get(f) : row?.[f]);
    const lastRowedMs = Number(
      participant?.lastRowedAtMs ||
      getVal("lastRowedAtMs") ||
      memAct?.lastRowedAtMs ||
      0
    );
    const startMs = race?.startedAt ? race.startedAt.getTime() : 0;
    if (lastRowedMs > 0) {
      return Math.max(lastRowedMs, startMs);
    }
    // Si le joueur n'a jamais donné de coup de rame depuis le départ, ne pas utiliser updatedAt
    // (les paquets heartbeat à 0W rafraîchissent updatedAt sans activité réelle de rame).
    if (race?.status === "RUNNING" && startMs > 0) {
      const joinedMs = participant?.joinedAt ? new Date(participant.joinedAt).getTime() : 0;
      return Math.max(joinedMs, startMs);
    }
    const rawUpdatedAt = getVal("updatedAt");
    const updatedAtMs = rawUpdatedAt ? new Date(rawUpdatedAt).getTime() : 0;
    return Math.max(updatedAtMs, startMs);
  }

  public static computeAgeCategoryLabel(birthYear?: number, currentYear: number = new Date().getFullYear()): string | undefined {
    if (!birthYear || !Number.isInteger(birthYear) || birthYear < 1900 || birthYear > currentYear) {
      return undefined;
    }
    const age = currentYear - birthYear;
    if (age < 19) return "U19";
    if (age <= 29) return "Senior";
    if (age <= 39) return "Master A";
    if (age <= 49) return "Master B";
    if (age <= 59) return "Master C";
    return "Master D+";
  }

  public static toLiveMetrics(sortedRows: any[], race?: RaceState | null): LiveRacerMetric[] {
    const usedLanes = new Set<number>();
    const preassignedLanes = new Map<string, number>();

    if (race?.participants) {
      for (const [uid, p] of race.participants.entries()) {
        if (p.lane && p.lane > 0 && !p.hasLeft && !usedLanes.has(p.lane)) {
          preassignedLanes.set(uid, p.lane);
          preassignedLanes.set(uid.toLowerCase(), p.lane);
          if (p.userId) {
            preassignedLanes.set(p.userId, p.lane);
            preassignedLanes.set(p.userId.toLowerCase(), p.lane);
          }
          usedLanes.add(p.lane);
        }
      }
    }

    // Réserver également les lignes explicites présentes sur les lignes d'activité
    // (ex. joueur abandonné déjà retiré de race.participants) afin qu'aucun autre
    // participant ne puisse se voir attribuer la même ligne.
    for (const r of sortedRows) {
      const getVal = (f: string) => (typeof r.get === "function" ? r.get(f) : r[f]);
      const uid = String(getVal("userId") || "").trim();
      if (!uid) continue;
      const lower = uid.toLowerCase();
      if (preassignedLanes.has(uid) || preassignedLanes.has(lower)) continue;
      const rowLane = Number(getVal("lane") || 0);
      if (rowLane > 0 && !usedLanes.has(rowLane)) {
        preassignedLanes.set(uid, rowLane);
        preassignedLanes.set(lower, rowLane);
        usedLanes.add(rowLane);
      }
    }

    const findParticipantInfo = (uid?: string): PrivateParticipantInfo | undefined => {
      if (!uid || !race?.participants) return undefined;
      const direct = race.participants.get(uid);
      if (direct) return direct;
      const lower = String(uid).trim().toLowerCase();
      for (const [k, p] of race.participants.entries()) {
        if (k.toLowerCase() === lower || (p.userId && p.userId.toLowerCase() === lower)) {
          return p;
        }
      }
      return undefined;
    };

    let nextFreeLane = 1;
    const assignedInMetrics = new Set<number>();
    const allocNextLane = (): number => {
      while (usedLanes.has(nextFreeLane) || assignedInMetrics.has(nextFreeLane)) {
        nextFreeLane++;
      }
      const chosen = nextFreeLane;
      usedLanes.add(chosen);
      assignedInMetrics.add(chosen);
      nextFreeLane++;
      return chosen;
    };

    const filteredRows = sortedRows.filter((r: any) => {
      const getVal = (f: string) => (typeof r.get === "function" ? r.get(f) : r[f]);
      const userId = getVal("userId");
      const isBot = Boolean(getVal("isBot")) || String(userId || "").startsWith("bot_");
      if (isBot) return true;
      if (race && race.type === "PRIVATE_INVITE") {
        const pInfo = findParticipantInfo(userId);
        if (pInfo && (pInfo.hasLeft || pInfo.status === "abandoned")) {
          const statusVal = String(getVal("status") || "").toLowerCase();
          if (statusVal !== "abandoned" && statusVal !== "finished") {
            return false;
          }
        }
      }
      return true;
    });

    const metrics = filteredRows.map((r: any, idx: number) => {
      const getVal = (f: string) => (typeof r.get === "function" ? r.get(f) : r[f]);
      const rawUserId = getVal("userId");
      const participantInfo = findParticipantInfo(rawUserId);
      const userId = participantInfo?.userId || rawUserId;
      const isBot = Boolean(getVal("isBot")) || String(userId || "").startsWith("bot_");

      let lane = preassignedLanes.get(userId) || preassignedLanes.get(String(userId || "").toLowerCase()) || 0;
      if (lane > 0 && assignedInMetrics.has(lane)) {
        lane = 0;
      }
      if (!lane) {
        if (race?.isBotDuel) {
          lane = isBot ? 2 : allocNextLane();
          usedLanes.add(lane);
          assignedInMetrics.add(lane);
        } else if (race) {
          lane = allocNextLane();
        } else {
          lane = idx + 1;
          assignedInMetrics.add(lane);
        }
      } else {
        assignedInMetrics.add(lane);
      }

      if (participantInfo && (!participantInfo.lane || participantInfo.lane <= 0 || participantInfo.lane !== lane)) {
        participantInfo.lane = lane;
      }
      const userObj = !isBot ? (userStore.findUserSync(userId) || (userStore as any).getUserByIdSync?.(userId)) : null;

      // Résolution unifiée et déterministe des pseudos (Fin de l'alternance compte / montre) :
      // Priorité 1 : Le username / login enregistré sur le compte utilisateur (si authentifié)
      // Priorité 2 : Le pseudo invité choisi lors de l'entrée dans le salon (participantInfo?.guestName ou participantInfo?.userName)
      // Fallback ultime : L'identifiant technique de la montre uniquement si aucun nom/compte n'est associé
      let name = "";
      if (userObj && (userObj.login || userObj.name)) {
        name = userObj.login || userObj.name;
      } else if (participantInfo && (participantInfo.guestName || participantInfo.userName)) {
        const pCandidate = String(participantInfo.guestName || participantInfo.userName).trim();
        if (!pCandidate.startsWith("Garmin_") && !pCandidate.startsWith("fenix") && !pCandidate.startsWith("forerunner")) {
          name = pCandidate;
        }
      }

      if (!name) {
        const actName = String(getVal("userName") || "").trim();
        if (actName && !actName.startsWith("Garmin_") && !actName.startsWith("fenix") && !actName.startsWith("forerunner")) {
          name = actName;
        } else {
          name = actName || userId || "Rameur";
        }
      }

      // Figer le pseudo validé dans les métadonnées du participant pour toute la durée de la course
      if (participantInfo && (!participantInfo.userName || participantInfo.userName.startsWith("Garmin_"))) {
        participantInfo.userName = name;
      }

      const rawNetDist = Number(getVal("netDistance"));
      const rawExactDist = Number(getVal("exactDistance") ?? participantInfo?.exactDistance ?? rawNetDist);
      const exactDistVal = Number.isFinite(rawExactDist) && rawExactDist > 0
        ? Math.max(0, Number(rawExactDist.toFixed(2)))
        : (Number.isFinite(rawNetDist) ? Math.max(0, Number(rawNetDist.toFixed(2))) : 0);
      const dist = exactDistVal;
      const rawSplit = Number(getVal("lastPace")) || Number(getVal("avgPace")) || 120;
      const split = Number.isFinite(rawSplit) && rawSplit > 0 ? rawSplit : 120;
      const rawLastWatts = getVal("lastPower");
      const rawWatts =
        rawLastWatts !== undefined && rawLastWatts !== null && Number.isFinite(Number(rawLastWatts))
          ? Number(rawLastWatts)
          : Number(getVal("avgPower")) || 0;
      const watts = Number.isFinite(rawWatts) && rawWatts >= 0 ? rawWatts : 0;
      const rawLastSpm = getVal("lastStrokeRate");
      const rawSpm =
        rawLastSpm !== undefined && rawLastSpm !== null && Number.isFinite(Number(rawLastSpm))
          ? Number(rawLastSpm)
          : Number(getVal("avgStrokeRate")) || 0;
      const spm = Number.isFinite(rawSpm) && rawSpm >= 0 ? rawSpm : 0;
      const heartRate = (getVal("lastHeartRate") as number) || undefined;
      const rawCalories = Number(getVal("totalEnergy"));
      const calories = Number.isFinite(rawCalories) && rawCalories >= 0 ? Math.round(rawCalories) : undefined;
      const country =
        getVal("country") ||
        (!isBot ? (userObj?.country || userObj?.pays) : undefined) ||
        participantInfo?.country ||
        undefined;
      const gender = !isBot
        ? (String(userObj?.gender || userObj?.sexe || getVal("gender") || "").trim() || undefined)
        : undefined;
      const rawBirthYear = !isBot
        ? Number(userObj?.birthYear || userObj?.anneeNaissance || getVal("birthYear") || 0)
        : 0;
      const currentYear = new Date().getFullYear();
      const birthYear =
        Number.isInteger(rawBirthYear) && rawBirthYear >= 1900 && rawBirthYear <= currentYear
          ? rawBirthYear
          : undefined;
      const ageCategory = RaceManager.computeAgeCategoryLabel(birthYear, currentYear);
      const status = getVal("status") || "in_progress";
      const isRacePreStart = Boolean(race && (race.status === "LOBBY" || race.status === "COUNTDOWN"));
      const elapsedTime = isRacePreStart
        ? 0
        : (Number.isFinite(Number(getVal("elapsedTime"))) ? Math.max(0, Number(getVal("elapsedTime"))) : 0);
      const rawSpeedMs = status === "finished"
        ? 0
        : (watts > 0
            ? Math.min(8.33, Math.cbrt(Math.min(1200, watts) / 2.80))
            : (isBot && split >= 60 && split <= 360
                ? 500 / split
                : (spm > 0 && split >= 60 && split <= 360 ? 500 / split : 0)));
      const speedMs = Number(rawSpeedMs.toFixed(3));

      const isParticipantReady = isBot
        ? true
        : (participantInfo?.ready !== undefined ? participantInfo.ready : (watts > 0 || spm > 0 || dist > 0 || true));
      const connectionState: "CONNECTED" | "READY" | "PENDING_PIN" = isBot
        ? "READY"
        : (participantInfo?.connectionState || (participantInfo?.ready === false ? "CONNECTED" : "READY"));

      const isPaired = !isBot && Boolean(
        getVal("isPaired") ||
        participantInfo?.isPaired ||
        participantInfo?.deviceToken ||
        (getPairingService()?.isParticipantPaired?.({
          userId,
          deviceToken: participantInfo?.deviceToken,
          deviceId: participantInfo?.deviceId
        }))
      );

      const kayak = participantInfo?.kayak || userObj?.kayakCustomization;

      let inactivityRemainingSec: number | undefined;
      if (!isBot && race?.status === "RUNNING" && (status === "waiting" || status === "in_progress" || status === "paused")) {
        const memAct = userStore.findActivityById(getVal("id"));
        const baselineMs = RaceManager.getLastRowedBaselineMs(r, participantInfo, memAct, race);
        const thresholdMs = RaceManager.instance?.getInactivityAbandonMs(race) || 60 * 1000;
        const ageMs = baselineMs > 0 ? Math.max(0, Date.now() - baselineMs) : 0;
        inactivityRemainingSec = Number(Math.max(0, (thresholdMs - ageMs) / 1000).toFixed(1));
      }

      const rawFinishedAt = getVal("finishedAt");
      const finishedAtDate = rawFinishedAt ? new Date(rawFinishedAt) : null;
      const finishedAtMs =
        finishedAtDate && Number.isFinite(finishedAtDate.getTime())
          ? finishedAtDate.getTime()
          : undefined;
      const isOnline = isBot
        ? true
        : Boolean(
            (race?.id && socketGateway.getUserSocketCountInRoom(race.id, userId) > 0) ||
            socketGateway.isUserOnline(userId) ||
            (participantInfo?.pinValidated === true && Boolean(participantInfo?.deviceToken))
          );

      return {
        lane,
        userId,
        name,
        dist,
        exactDist: exactDistVal,
        speedMs,
        split,
        watts,
        spm,
        heartRate,
        calories,
        country,
        ...(gender ? { gender } : {}),
        ...(birthYear ? { birthYear } : {}),
        ...(ageCategory ? { ageCategory } : {}),
        status,
        elapsedTime,
        ...(finishedAtMs !== undefined ? { finishedAtMs } : {}),
        ...(participantInfo?.lastTelemetrySeq !== undefined ? { playerSeq: participantInfo.lastTelemetrySeq } : {}),
        ready: isParticipantReady,
        connectionState,
        isOnline,
        isBot,
        isSimulated: Boolean(getVal("isSimulated") ?? getVal("is_simulated") ?? participantInfo?.isSimulated ?? false),
        isPaired,
        kayak,
        inactivityRemainingSec,
        telemetrySource: participantInfo?.activeTelemetrySource,
        activeTelemetryClientId: participantInfo?.activeTelemetryClientId,
      };
    });

    // Dédoublonnage strict par userId canonique (insensible à la casse) :
    // garantit qu'un même utilisateur n'apparaît jamais avec deux kayaks sur le même plan d'eau.
    const dedupMap = new Map<string, LiveRacerMetric>();
    for (const metric of metrics) {
      const key = String(metric.userId || "").trim().toLowerCase();
      if (!key) continue;
      const existing = dedupMap.get(key);
      if (!existing) {
        dedupMap.set(key, metric);
        continue;
      }
      const existingDist = Number(existing.exactDist ?? existing.dist ?? 0);
      const nextDist = Number(metric.exactDist ?? metric.dist ?? 0);
      const existingActive = (existing.watts || 0) > 0 || (existing.spm || 0) > 0 || (existing.speedMs || 0) > 0;
      const nextActive = (metric.watts || 0) > 0 || (metric.spm || 0) > 0 || (metric.speedMs || 0) > 0;
      const existingFin = existing.status === "finished" ? 1 : 0;
      const nextFin = metric.status === "finished" ? 1 : 0;
      const shouldReplace =
        nextFin > existingFin ||
        (nextFin === existingFin && nextDist > existingDist) ||
        (nextFin === existingFin && nextDist === existingDist && nextActive && !existingActive);
      const keptLane = existing.lane > 0 ? existing.lane : metric.lane;
      if (shouldReplace) {
        dedupMap.set(key, { ...metric, lane: keptLane });
      } else if ((!existing.lane || existing.lane <= 0) && metric.lane > 0) {
        dedupMap.set(key, { ...existing, lane: metric.lane });
      }
    }
    return Array.from(dedupMap.values());
  }

  /**
   * Évalue si une course RUNNING doit se clôturer immédiatement :
   * - Tous les participants non-abandonnés ont franchi la ligne d'arrivée -> completed
   * - Tous les humains restants ont fini (il ne reste que des bots en piste, éventuellement après abandon du dernier humain) -> extrapolation des bots + all_humans_finished
   * - Tous les humains ont abandonné / quitté (aucun humain n'a franchi la ligne d'arrivée, il ne reste plus que des bots ou personne) -> clôture immédiate no_active_humans
   */
  public async evaluateRunningRaceCompletion(
    race: RaceState,
    rows: any[],
    isPublic: boolean,
    now: Date = new Date()
  ): Promise<boolean> {
    if (race.status !== "RUNNING") return false;

    const nonAbandoned = rows.filter((act: any) => act.get("status") !== "abandoned");
    const nonAbandonedHumans = nonAbandoned.filter((act: any) => !act.get("isBot"));
    const botsInProgress = nonAbandoned.filter(
      (act: any) =>
        Boolean(act.get("isBot")) &&
        act.get("status") !== "finished" &&
        ((act.get("netDistance") as number) || 0) < race.targetDistance
    );

    const allFinished =
      nonAbandoned.length > 0 &&
      nonAbandoned.every(
        (act: any) =>
          act.get("status") === "finished" ||
          ((act.get("netDistance") as number) || 0) >= race.targetDistance
      );
    if (allFinished) {
      if (isPublic) {
        await this.finishRace(race.id, false, "completed");
      } else {
        await this.finishPrivateRace(race, "completed");
      }
      return true;
    }

    const rowHumanStatusById = new Map<string, string>();
    for (const r of rows) {
      if (!r.get("isBot")) {
        rowHumanStatusById.set(String(r.get("userId") || ""), String(r.get("status") || ""));
      }
    }

    const engagedParticipants = race.participants
      ? Array.from(race.participants.values()).filter(
          (p) =>
            !RaceManager.isBotParticipant(p.userId, p) &&
            !p.hasLeft &&
            p.status !== "abandoned" &&
            p.status !== "finished"
        )
      : [];

    const hasUnfinishedEngagedParticipant = engagedParticipants.some((p) => {
      const st = rowHumanStatusById.get(p.userId);
      return st !== "finished" && st !== "abandoned";
    });

    const unfinishedHumansInRows = nonAbandonedHumans.filter(
      (act: any) =>
        act.get("status") !== "finished" &&
        ((act.get("netDistance") as number) || 0) < race.targetDistance
    );

    if (unfinishedHumansInRows.length > 0 || hasUnfinishedEngagedParticipant) {
      return false;
    }

    const finishedHumans = nonAbandonedHumans.filter(
      (act: any) =>
        act.get("status") === "finished" ||
        ((act.get("netDistance") as number) || 0) >= race.targetDistance
    );

    if (finishedHumans.length > 0) {
      if (botsInProgress.length > 0) {
        console.log(
          `[RaceManager] Plus aucun humain actif sur ${isPublic ? "course publique" : "salon"} ${race.id}. Clôture immédiate avec extrapolation des bots.`
        );
        await this.estimateAndFinishRemainingBots(race, botsInProgress, finishedHumans, now);
        if (isPublic) {
          await this.finishRace(race.id, false, "all_humans_finished");
        } else {
          await this.finishPrivateRace(race, "all_humans_finished");
        }
      } else {
        if (isPublic) {
          await this.finishRace(race.id, false, "completed");
        } else {
          await this.finishPrivateRace(race, "completed");
        }
      }
      return true;
    }

    const hasAnyHumanRow = rows.some((r: any) => !r.get("isBot"));
    const justStarted = race.startedAt ? now.getTime() - race.startedAt.getTime() < 10000 : true;
    if (!isPublic && !hasAnyHumanRow && justStarted) {
      return false;
    }

    console.log(
      `[RaceManager] Plus aucun joueur humain actif sur ${isPublic ? "course publique" : "salon"} ${race.id} (uniquement des bots ou tous abandonnés). Clôture immédiate.`
    );
    if (isPublic) {
      await this.finishRace(race.id, false, "no_active_humans");
    } else {
      await this.finishPrivateRace(race, "no_active_humans");
    }
    return true;
  }

  /**
   * À appeler lorsqu'un joueur humain abandonne ou quitte une course en cours,
   * afin de clôturer immédiatement la course s'il ne reste plus que des bots (et aucun autre humain en course).
   */
  public async checkRaceCompletionAfterAbandon(raceId: string, userId?: string): Promise<boolean> {
    const isPublic = Boolean(this.currentPublicRace && this.currentPublicRace.id === raceId);
    const race = isPublic ? this.currentPublicRace : this.privateRacesById.get(raceId);
    if (!race || race.status !== "RUNNING") return false;

    if (userId && race.participants) {
      const p = race.participants.get(userId);
      if (p && p.status !== "finished") {
        p.status = "abandoned";
      }
    }

    if (race.coachMode === "plan") return false;

    const rows = await this.loadRaceActivities(race.id);
    return this.evaluateRunningRaceCompletion(race, rows, isPublic, new Date());
  }

  public async getMergedRaceActivities(raceId: string): Promise<any[]> {
    return this.loadRaceActivities(raceId);
  }

  private async loadRaceActivities(raceId: string): Promise<any[]> {
    const managed = this.getRaceById(raceId) || this.findPrivateRace(raceId);
    const resolveCanonicalKey = (rawUid?: string): string => {
      const uid = String(rawUid || "").trim();
      if (!uid) return "";
      const lower = uid.toLowerCase();
      if (managed?.participants) {
        for (const [k, p] of managed.participants.entries()) {
          if (k.toLowerCase() === lower || (p.userId && p.userId.toLowerCase() === lower)) {
            return String(p.userId || k).trim().toLowerCase();
          }
        }
      }
      return lower;
    };
    const statusRank = (st: any): number => {
      const s = String(st || "");
      if (s === "finished") return 4;
      if (s === "abandoned") return 3;
      if (s === "in_progress" || s === "paused") return 2;
      if (s === "waiting") return 1;
      return 0;
    };
    const shouldReplaceRow = (existing: any | undefined, candidate: any): boolean => {
      if (!existing) return true;
      const getVal = (obj: any, f: string) => (typeof obj.get === "function" ? obj.get(f) : obj[f]);
      const cDist = Number(getVal(candidate, "netDistance") || 0);
      const eDist = Number(getVal(existing, "netDistance") || 0);
      if (cDist > eDist) return true;
      if (cDist < eDist) return false;
      const cRank = statusRank(getVal(candidate, "status"));
      const eRank = statusRank(getVal(existing, "status"));
      if (cRank > eRank) return true;
      if (cRank < eRank) return false;
      const cPower = Number(getVal(candidate, "lastPower") || 0) + Number(getVal(candidate, "lastStrokeRate") || 0);
      const ePower = Number(getVal(existing, "lastPower") || 0) + Number(getVal(existing, "lastStrokeRate") || 0);
      return cPower >= ePower;
    };

    const mergedMap = new Map<string, any>();
    const memRows = userStore.findActivitiesByRaceId(raceId);
    for (const m of memRows) {
      const uid = String(typeof m.get === "function" ? m.get("userId") : m.userId);
      const key = resolveCanonicalKey(uid);
      if (key && shouldReplaceRow(mergedMap.get(key), m)) {
        mergedMap.set(key, m);
      }
    }
    // En cours de course (RUNNING), le cache RAM userStore contient déjà les positions temps réel :
    // éviter de marteler PostgreSQL par un SELECT * à chaque tick/hydratation.
    const skipDbDuringRunning = Boolean(managed && managed.status === "RUNNING" && memRows.length > 0);
    if (!skipDbDuringRunning) {
      try {
        const rows = (await Activities.findAll({ where: { activityId: raceId } })) as any[];
        if (rows && rows.length > 0) {
          for (const r of rows) {
            const uid = String(typeof r.get === "function" ? r.get("userId") : r.userId);
            const key = resolveCanonicalKey(uid);
            if (key && shouldReplaceRow(mergedMap.get(key), r)) {
              mergedMap.set(key, r);
            }
          }
        }
      } catch {
        // Tolérance DB hors ligne
      }
    }
    if (managed && managed.participants) {
      for (const p of managed.participants.values()) {
        if (!p.userId || p.hasLeft || p.status === "abandoned") continue;
        const isBot = RaceManager.isBotParticipant(p.userId, p);
        const key = resolveCanonicalKey(p.userId);
        if (key && !mergedMap.has(key)) {
          const fallbackAct: Record<string, any> = {
            id: `${raceId}_${p.userId}`,
            activityId: raceId,
            userId: p.userId,
            userName: p.userName || p.guestName || p.userId,
            country: p.country,
            lane: p.lane || 1,
            status: managed.status === "RUNNING" ? "in_progress" : "waiting",
            netDistance: 0,
            currentDistance: 0,
            progressPercent: 0,
            lastPower: 0,
            lastStrokeRate: 0,
            lastPace: isBot ? (managed.botMaxPace || 120) : 0,
            avgPower: 0,
            avgPace: isBot ? (managed.botMaxPace || 120) : 0,
            avgStrokeRate: 0,
            elapsedTime: 0,
            isBot,
          };
          fallbackAct.get = (k: string) => fallbackAct[k];
          mergedMap.set(key, fallbackAct);
        }
      }
    }
    return Array.from(mergedMap.values());
  }

  /**
   * Valide officiellement un participant à l'arrivée (ex: montre Garmin qui coupe juste avant 100 % >= 98 %).
   */
  private async completeParticipantAtFinish(
    race: RaceState,
    row: any,
    participant: PrivateParticipantInfo | undefined,
    uid: string,
    now: Date
  ): Promise<void> {
    const getVal = (f: string) => (typeof row?.get === "function" ? row.get(f) : row?.[f]);
    const targetDist = race.targetDistance || 0;
    const actId = getVal("id") || `${race.id}_${uid}`;
    const memAct = userStore.findActivityById(actId);
    const currentDist = Number(getVal("exactDistance") ?? getVal("netDistance") ?? participant?.exactDistance ?? 0);
    const speedMs = Number(getVal("speed") ?? getVal("lastSpeed") ?? 0);
    const prevElapsed = Number(getVal("elapsedTime") ?? participant?.lastElapsedSec ?? 0);
    const remainingM = Math.max(0, targetDist - currentDist);
    const extraSec = speedMs > 0.5 ? Math.min(5, remainingM / speedMs) : 0;
    const raceStartMs = race.startAtServerMs || (race.startedAt ? race.startedAt.getTime() : 0);
    const lastActiveMs = Math.max(
      Number(participant?.lastRowedAtMs || 0),
      Number(memAct?.lastRowedAtMs || 0),
      Number(participant?.lastTelemetryAtMs || 0),
      Number(memAct?.lastTelemetryAtMs || 0)
    );
    const anchoredMs =
      lastActiveMs > 0 && (raceStartMs <= 0 || lastActiveMs >= raceStartMs)
        ? Math.min(now.getTime(), lastActiveMs + Math.round(extraSec * 1000))
        : now.getTime();
    const finishedAtDate = new Date(anchoredMs);
    const anchoredElapsed =
      raceStartMs > 0
        ? Math.max(1, Math.round((anchoredMs - raceStartMs) / 1000))
        : Math.max(1, Math.round(prevElapsed + extraSec));
    const finalElapsed = Math.max(1, anchoredElapsed);

    if (participant) {
      participant.status = "finished";
      participant.exactDistance = targetDist;
      participant.lastElapsedSec = finalElapsed;
      participant.hasLeft = false;
    }
    if (typeof row?.update === "function") {
      await row.update({
        status: "finished",
        isDnf: false,
        netDistance: targetDist,
        exactDistance: targetDist,
        progressPercent: 100,
        elapsedTime: finalElapsed,
        finishedAt: finishedAtDate,
      } as any);
    } else if (row && typeof row === "object") {
      row.status = "finished";
      row.isDnf = false;
      row.netDistance = targetDist;
      row.exactDistance = targetDist;
      row.elapsedTime = finalElapsed;
      row.finishedAt = finishedAtDate;
    }
    userStore.recordActivity({
      id: actId,
      activityId: race.id,
      userId: uid,
      status: "finished",
      isDnf: false,
      netDistance: targetDist,
      exactDistance: targetDist,
      progressPercent: 100,
      elapsedTime: finalElapsed,
      finishedAt: finishedAtDate,
    });
    try {
      await Activities.update(
        {
          status: "finished",
          isDnf: false,
          netDistance: targetDist,
          exactDistance: targetDist,
          progressPercent: 100,
          elapsedTime: finalElapsed,
          finishedAt: finishedAtDate,
        } as any,
        { where: { activityId: race.id, userId: uid } }
      );
    } catch {}

    socketGateway.broadcastPlayerFinished(race.id, {
      userId: uid,
      userName: String(getVal("userName") || participant?.userName || uid),
      elapsedTime: finalElapsed,
      finishedAtMs: anchoredMs,
      distance: targetDist,
      telemetrySource: participant?.activeTelemetrySource || "garmin",
    });
  }

  /**
   * Détection d'inactivité post-départ (délai paramétrable selon solo/bot, public ou duel/multi)
   * -> passage en Abandon (DNF) pour tout participant humain inactif, y compris s'il n'a jamais donné de coup de rame.
   */
  private async markInactiveParticipantsAbandoned(race: RaceState, rows: any[], now: Date): Promise<void> {
    const inactivityThresholdMs = this.getInactivityAbandonMs(race);
    const NEAR_FINISH_FAST_VALIDATE_MS = 3500;
    for (const row of rows) {
      const getVal = (f: string) => (typeof row?.get === "function" ? row.get(f) : row?.[f]);
      const status = String(getVal("status") || "");
      const uid = String(getVal("userId") || "");
      const participant = race.participants?.get(uid);
      const memAct = userStore.findActivityById(getVal("id"));
      if (participant?.status === "finished" || memAct?.status === "finished") {
        continue;
      }
      if (!getVal("isBot") && (status === "waiting" || status === "in_progress" || status === "paused")) {
        const baselineMs = RaceManager.getLastRowedBaselineMs(row, participant, memAct, race);
        const ageMs = now.getTime() - baselineMs;
        const targetDist = race.targetDistance || Number(getVal("targetDistance") || 0);
        const currentDist = Number(getVal("exactDistance") ?? getVal("netDistance") ?? participant?.exactDistance ?? memAct?.netDistance ?? 0);
        const isGarmin = participant?.activeTelemetrySource === "garmin" || Boolean(participant?.lastGarminAtMs);
        const lastRowedMs = Number(participant?.lastRowedAtMs || memAct?.lastRowedAtMs || 0);

        // Validation rapide (3.5s sans nouveau coup) lorsqu'un rameur actif s'arrête juste devant la ligne
        // (<= 2m sur 500m, <= 0.4% sur distances plus longues, ou >= 99% en Garmin) : évite de bloquer
        // le joueur 1m avant la ligne pendant 60s et de le classer dernier après tous les autres concurrents.
        const finalStrokeBandM = Math.max(2, targetDist * 0.004);
        const inImmediateFinishBand =
          targetDist > 0 &&
          lastRowedMs > 0 &&
          (currentDist >= targetDist - finalStrokeBandM || (isGarmin && currentDist >= targetDist * 0.99));
        if (inImmediateFinishBand && ageMs >= NEAR_FINISH_FAST_VALIDATE_MS) {
          console.log(
            `[RaceManager] Validation rapide fin de course pour ${uid} ` +
            `(serverDistance=${currentDist}m/${targetDist}m, silence=${Math.round(ageMs / 1000)}s, src=${participant?.activeTelemetrySource || "unknown"}) -> FINISHED.`
          );
          await this.completeParticipantAtFinish(race, row, participant, uid, now);
          continue;
        }

        if (ageMs > inactivityThresholdMs) {
          const lastTelMs = Number(participant?.lastGarminAtMs || participant?.lastTelemetryAtMs || memAct?.lastTelemetryAtMs || 0);
          const wasRowingRecently =
            lastRowedMs > 0 &&
            ((lastTelMs > 0 && lastTelMs - lastRowedMs <= 5000) || (now.getTime() - lastRowedMs <= inactivityThresholdMs + 5000));

          const nearFinishGraceRatio = isGarmin ? 0.98 : 0.99;
          if (targetDist > 0 && currentDist >= targetDist * nearFinishGraceRatio && wasRowingRecently) {
            console.log(
              `[RaceManager] Tolérance arrivée >= ${Math.round(nearFinishGraceRatio * 100)}% pour ${uid} ` +
              `(serverDistance=${currentDist}m/${targetDist}m, src=${participant?.activeTelemetrySource || "unknown"}) -> validation FINISHED.`
            );
            await this.completeParticipantAtFinish(race, row, participant, uid, now);
            continue;
          }

          // Grâce réseau bornée (+15s) si le joueur ramait déjà mais n'a momentanément plus de socket dans la salle (micro-coupure / reconnexion)
          const RECONNECT_GRACE_MS = 15 * 1000;
          const activeSockets = socketGateway.getUserSocketCountInRoom(race.id, uid);
          if (lastRowedMs > 0 && activeSockets === 0 && ageMs <= inactivityThresholdMs + RECONNECT_GRACE_MS) {
            console.log(`[RaceManager] Grâce reconnexion réseau pour ${uid} (${Math.round(ageMs / 1000)}s / ${Math.round((inactivityThresholdMs + RECONNECT_GRACE_MS) / 1000)}s) — attente reprise.`);
            continue;
          }

          const dnfReason = lastRowedMs <= 0 ? "never_rowed_after_start" : "inactivity_timeout";
          console.log(
            `[RaceManager] Abandon (DNF) race=${race.id} user=${uid} dnfReason=${dnfReason} ` +
            `serverDistance=${currentDist}m/${targetDist}m inactiveSec=${Math.round(ageMs / 1000)}s ` +
            `thresholdSec=${Math.round(inactivityThresholdMs / 1000)}s`
          );
          if (participant) {
            participant.status = "abandoned";
          }
          if (typeof row?.update === "function") {
            await row.update({ status: "abandoned", isDnf: true, speed: 0, powerWatts: 0, strokeRate: 0 } as any);
          } else if (row && typeof row === "object") {
            row.status = "abandoned";
            row.isDnf = true;
            row.lastPower = 0;
            row.lastStrokeRate = 0;
          }
          userStore.recordActivity({
            id: getVal("id"),
            activityId: race.id,
            userId: uid,
            status: "abandoned",
            isDnf: true,
            lastPower: 0,
            lastStrokeRate: 0,
          });
          try {
            await Activities.update(
              { status: "abandoned", isDnf: true, lastPower: 0, lastStrokeRate: 0 },
              { where: { activityId: race.id, userId: uid } }
            );
          } catch {}
        }
      }
    }
  }

  /**
   * Virtual rowers simulation. The distance is derived from the wall clock (time elapsed since the start of
   * the race, or since the bot joined if later) so it never drifts or freezes if a tick is late.
   */
  private async advanceBots(race: RaceState, rows: any[], now: Date): Promise<number> {
    if (!race.startedAt) {
      race.startedAt = now;
    }
    const startMs = race.startedAt.getTime();
    const target = race.targetDistance || 2000;
    const nowMs = now.getTime();
    const lastPersistMs = this.lastBotDbPersistAt.get(race.id) || 0;
    const shouldPersistInProgress = nowMs - lastPersistMs >= 4000;
    const finishUpdates: Promise<any>[] = [];
    const bgUpdates: Promise<any>[] = [];
    let advanced = 0;

    for (const bot of rows) {
      if (!bot.get("isBot")) continue;
      const status = bot.get("status");
      if (status !== "in_progress" && status !== "waiting") continue;

      const isSalonBot = race.type === "PRIVATE_INVITE" || String(bot.get("userId") || "").startsWith("bot_salon_");
      const createdMs = bot.get("createdAt") ? new Date(bot.get("createdAt")).getTime() : startMs;
      const botStartMs = (isSalonBot || createdMs <= startMs + 1000) ? startMs : createdMs;
      const elapsedSec = Math.max(0, (nowMs - botStartMs) / 1000);
      const elapsedInt = Math.floor(elapsedSec);

      let pace = (bot.get("avgPace") as number) || (bot.get("lastPace") as number) || 120;
      let speedMs = 500 / Math.max(60, pace);
      let exactBotDist = Math.min(target, Number((elapsedSec * speedMs).toFixed(2)));
      let dist = Math.min(target, Math.floor(exactBotDist));
      let finished = exactBotDist >= target || dist >= target;
      let botPower = finished ? 0 : ((bot.get("lastPower") as number) || (bot.get("avgPower") as number) || 180);
      let botSpm = finished ? 0 : ((bot.get("lastStrokeRate") as number) || (bot.get("avgStrokeRate") as number) || 24);
      let botHr = (bot.get("lastHeartRate") as number) || 145;

      // Mode Coach (Plan d'entraînement structuré) : pilotage par phases & cibles
      if (race.coachMode === "plan" && race.coachSteps && race.coachSteps.length > 0 && race.coachRuntime) {
        const rt = race.coachRuntime;
        if (rt.stepStartedAtMs === 0) {
          rt.stepStartedAtMs = botStartMs;
          rt.lastTickMs = botStartMs;
        }
        const dtSec = Math.max(0, (nowMs - rt.lastTickMs) / 1000);
        rt.lastTickMs = nowMs;

        const humanRow = rows.find((r: any) => !r.get("isBot") && r.get("status") !== "abandoned");
        const humanStrokes = humanRow ? Number(humanRow.get("totalStrokes") || humanRow.get("lastStrokeCount") || 0) : 0;

        while (!rt.finished && rt.currentStepIndex < race.coachSteps.length) {
          const cur = race.coachSteps[rt.currentStepIndex];
          const stepDone = cur.criterion === "strokes"
            ? Math.max(0, humanStrokes - rt.stepStartStrokes) >= cur.targetValue
            : (nowMs - rt.stepStartedAtMs) / 1000 >= cur.targetValue;
          if (!stepDone) break;
          rt.currentStepIndex++;
          rt.stepStartedAtMs = nowMs;
          rt.stepStartStrokes = humanStrokes;
          if (rt.currentStepIndex >= race.coachSteps.length) {
            rt.finished = true;
          }
        }

        if (rt.finished) {
          finished = true;
          exactBotDist = Number(rt.botExactDist.toFixed(2));
          dist = Math.floor(exactBotDist);
          botPower = 0;
          botSpm = 0;
          pace = 0;
          race.coachLiveState = {
            mode: "plan",
            planId: race.coachPlanId,
            planTitle: race.coachPlanTitle,
            stepIndex: race.coachSteps.length,
            totalSteps: race.coachSteps.length,
            phaseType: "finished",
            blockIndex: 0,
            blockTotal: 0,
            repIndex: 0,
            repTotal: 0,
            criterion: "duration",
            targetValue: 0,
            remainingValue: 0,
            targetPowerW: null,
            targetSpm: null,
            targetHrBpm: null,
            targetPaceSec: null,
            botPaceSec: 0,
            nextPhase: null,
          };
          if (humanRow && humanRow.get("status") !== "finished") {
            const hUpdates: any = { status: "finished", finishedAt: now };
            if (typeof humanRow.setDataValue === "function") {
              humanRow.setDataValue("status", "finished");
              humanRow.setDataValue("finishedAt", now);
            }
            if (typeof humanRow.update === "function") {
              finishUpdates.push(Promise.resolve(humanRow.update(hUpdates)).catch(() => {}));
            }
          }
        } else {
          const cur = race.coachSteps[rt.currentStepIndex];
          const next = rt.currentStepIndex + 1 < race.coachSteps.length ? race.coachSteps[rt.currentStepIndex + 1] : null;
          pace = cur.botPaceSec;
          const phys = calculateBotPhysics(pace);
          speedMs = phys.speedMs;
          rt.botExactDist += dtSec * speedMs;
          exactBotDist = Number(rt.botExactDist.toFixed(2));
          dist = Math.floor(exactBotDist);
          finished = false;
          botPower = cur.targetPowerW ?? phys.power;
          botSpm = cur.targetSpm ?? phys.spm;
          botHr = cur.targetHrBpm ?? 145;

          const remainingValue = cur.criterion === "strokes"
            ? Math.max(0, cur.targetValue - Math.max(0, humanStrokes - rt.stepStartStrokes))
            : Math.max(0, Math.ceil(cur.targetValue - (nowMs - rt.stepStartedAtMs) / 1000));

          race.coachLiveState = {
            mode: "plan",
            planId: race.coachPlanId,
            planTitle: race.coachPlanTitle,
            stepIndex: cur.index,
            totalSteps: race.coachSteps.length,
            phaseType: cur.phaseType,
            blockIndex: cur.blockIndex,
            blockTotal: cur.blockTotal,
            repIndex: cur.repIndex,
            repTotal: cur.repTotal,
            criterion: cur.criterion,
            targetValue: cur.targetValue,
            remainingValue,
            targetPowerW: cur.targetPowerW,
            targetSpm: cur.targetSpm,
            targetHrBpm: cur.targetHrBpm,
            targetPaceSec: cur.targetPaceSec,
            botPaceSec: cur.botPaceSec,
            nextPhase: next ? {
              phaseType: next.phaseType,
              criterion: next.criterion,
              targetValue: next.targetValue,
              repIndex: next.repIndex,
              repTotal: next.repTotal,
              targetPowerW: next.targetPowerW,
              targetSpm: next.targetSpm,
              targetHrBpm: next.targetHrBpm,
              targetPaceSec: next.targetPaceSec,
            } : null,
          };
        }
      }

      const finishedAtVal = finished ? (bot.get("finishedAt") || now) : bot.get("finishedAt");
      const progressPct = race.coachMode === "plan"
        ? (finished ? 100 : Math.min(99.9, Number(((exactBotDist / Math.max(100, target)) * 100).toFixed(1))))
        : Math.min(100, Number(((exactBotDist / target) * 100).toFixed(1)));
      const avgSpeedKmh = Number((speedMs * 3.6).toFixed(1));
      const finalExactDist = race.coachMode === "plan" ? exactBotDist : (finished ? target : exactBotDist);
      const nextStatus = finished ? "finished" : "in_progress";
      const nextPace = finished ? 0 : pace;

      const updatePayload: any = {
        netDistance: dist,
        currentDistance: dist,
        exactDistance: finalExactDist,
        elapsedTime: elapsedInt,
        progressPercent: progressPct,
        status: nextStatus,
        finishedAt: finishedAtVal,
        lastPower: botPower,
        lastStrokeRate: botSpm,
        lastHeartRate: botHr,
        lastPace: nextPace,
        avgSpeedKmh,
      };

      // Mise à jour immédiate en mémoire pour un broadcast WebSocket 1 Hz sans attendre la DB
      if (typeof bot.setDataValue === "function") {
        for (const [k, v] of Object.entries(updatePayload)) {
          bot.setDataValue(k, v);
        }
      }
      if (typeof (bot as any).exactDistance !== "function") {
        (bot as any).exactDistance = finalExactDist;
      }

      if (typeof bot.update === "function") {
        if (finished) {
          finishUpdates.push(Promise.resolve(bot.update(updatePayload)).catch(() => {}));
        } else if (shouldPersistInProgress) {
          bgUpdates.push(Promise.resolve(bot.update(updatePayload)).catch(() => {}));
        }
      }

      userStore.recordActivity({
        id: bot.get("id") || `${race.id}_${bot.get("userId")}`,
        activityId: race.id,
        userId: bot.get("userId"),
        userName: bot.get("userName"),
        isBot: true,
        netDistance: dist,
        currentDistance: dist,
        exactDistance: finalExactDist,
        elapsedTime: elapsedInt,
        progressPercent: progressPct,
        status: nextStatus,
        lastPower: botPower,
        lastStrokeRate: botSpm,
        lastPace: nextPace,
        avgPace: pace,
        avgPower: botPower,
        avgStrokeRate: botSpm,
        avgSpeedKmh,
      });
      advanced++;
    }

    if (shouldPersistInProgress && bgUpdates.length > 0) {
      this.lastBotDbPersistAt.set(race.id, nowMs);
      // Persistance périodique en parallèle sans bloquer la diffusion WebSocket 1 Hz
      void Promise.allSettled(bgUpdates);
    }
    if (finishUpdates.length > 0) {
      await Promise.allSettled(finishUpdates);
    }
    if (advanced > 0) race.hasBots = true;
    return advanced;
  }

  /**
   * Estime le chrono d'arrivée et positionne le statut des bots restants dès que tous les humains ont franchi la ligne.
   * La durée totale est calculée d'après l'allure du bot (sec/500m) et garantie >= dernier humain.
   */
  private async estimateAndFinishRemainingBots(
    race: RaceState,
    botsInProgress: any[],
    humanFinishers: any[],
    now: Date
  ): Promise<void> {
    const target = race.targetDistance || 2000;
    const startMs = race.startedAt ? race.startedAt.getTime() : now.getTime();
    const maxHumanElapsed = Math.max(
      1,
      ...humanFinishers.map((h: any) => Number(h.get("elapsedTime")) || 0)
    );

    for (const bot of botsInProgress) {
      const pace = Number(bot.get("avgPace") || bot.get("lastPace") || 120);
      const safePace = Math.max(60, Math.min(300, pace));
      const createdMs = bot.get("createdAt") ? new Date(bot.get("createdAt")).getTime() : startMs;
      const isSalonBot = race.type === "PRIVATE_INVITE" || String(bot.get("userId") || "").startsWith("bot_salon_");
      const botStartMs = (isSalonBot || createdMs <= startMs + 1000) ? startMs : createdMs;

      // Durée totale théorique pour parcourir targetDistance à cette allure (en secondes)
      let estimatedElapsed = Math.round((target * safePace) / 500);

      // Le bot arrivant après le dernier humain, son temps estimé doit être >= dernier humain + 1s
      if (estimatedElapsed <= maxHumanElapsed) {
        estimatedElapsed = maxHumanElapsed + 1;
      }

      const estimatedFinishedAt = new Date(botStartMs + estimatedElapsed * 1000);

      try {
        await bot.update({
          status: "finished",
          netDistance: target,
          currentDistance: target,
          progressPercent: 100,
          elapsedTime: estimatedElapsed,
          finishedAt: estimatedFinishedAt,
          lastPower: 0,
          lastStrokeRate: 0,
          lastPace: 0,
          isEstimated: true,
        } as any);
      } catch {
        if (typeof bot.setDataValue === "function") {
          bot.setDataValue("status", "finished");
          bot.setDataValue("netDistance", target);
          bot.setDataValue("currentDistance", target);
          bot.setDataValue("elapsedTime", estimatedElapsed);
          bot.setDataValue("finishedAt", estimatedFinishedAt);
        }
      }

      userStore.recordActivity({
        id: bot.get("id"),
        activityId: race.id,
        userId: bot.get("userId"),
        status: "finished",
        netDistance: target,
        currentDistance: target,
        progressPercent: 100,
        elapsedTime: estimatedElapsed,
        finishedAt: estimatedFinishedAt,
        lastPower: 0,
        lastStrokeRate: 0,
        lastPace: 0,
        isEstimated: true,
      });

      try {
        await Activities.update(
          {
            status: "finished",
            netDistance: target,
            currentDistance: target,
            progressPercent: 100,
            elapsedTime: estimatedElapsed,
            finishedAt: estimatedFinishedAt,
            lastPower: 0,
            lastStrokeRate: 0,
            lastPace: 0,
          },
          { where: { activityId: race.id, userId: bot.get("userId") } }
        );
      } catch {}
    }
  }

  /** Writes finalRank on every non-abandoned racer, calculates points/leagues and returns the official classification. */
  private async finalizeRanking(raceId: string): Promise<RaceRankingEntry[]> {
    await ensureCurrentWeek();
    const raceObj = this.getRaceById(raceId);
    const isCoachPlanSession = raceObj?.coachMode === "plan";
    const rows = await this.loadRaceActivities(raceId);
    const ranked = RaceManager.sortRanking(rows.filter((r: any) => r.get("status") !== "abandoned"));
    const totalParticipants = ranked.length;
    const humanFinishers = ranked.filter((x: any) => !x.get("isBot") && x.get("status") === "finished").length;
    const hasBots = ranked.some((x: any) => x.get("isBot"));
    const result: RaceRankingEntry[] = [];
    for (let i = 0; i < ranked.length; i++) {
      const r = ranked[i];
      const rank = i + 1;
      const isFinisher = r.get("status") === "finished";
      const isBot = r.get("isBot") === true;
      const isSimulated = Boolean(r.get("isSimulated") ?? r.get("is_simulated") ?? false);
      const existingPts = Number(r.get("pointsEarned") || r.get("points") || 0);
      const existingBreakdown = String(r.get("pointsBreakdown") || "");
      const alreadyAwarded = existingPts > 0;
      let pts = 0;
      let breakdownDesc = existingBreakdown || undefined;

      if (isSimulated) {
        pts = 0;
        breakdownDesc = existingBreakdown || "Mode Test (Rameur virtuel) - Hors classement";
      } else if (!isBot && r.get("userId")) {
        if (isCoachPlanSession) {
          pts = 0; // Séance d'entraînement Coach : 0 point de ligue (historique + stats uniquement)
        } else if (alreadyAwarded) {
          // Conserver les points déjà calculés et attribués à l'arrivée (inclut les bonus ligue/palmarès de duel)
          pts = existingPts;
        } else {
          const rawActMode = String(r.get("raceMode") || "").toUpperCase();
          const rMode =
            raceObj?.isDuel1v1 || raceObj?.gameMode === "duel_1v1"
              ? "DUEL_1V1"
              : raceObj?.isSolo || raceObj?.gameMode === "solo"
                ? "SOLO"
                : raceObj?.isBotDuel || raceObj?.gameMode === "bot_duel" || hasBots
                  ? "BOT"
                  : (rawActMode && rawActMode !== "RACE"
                      ? rawActMode
                      : (humanFinishers > 2 ? "MULTIPLAYER" : "DUEL_1V1"));
          const todayBots = await getTodayRewardedBotRaces(r.get("userId"));
          const racerUser = await userStore.findUser(r.get("userId"));
          let opponentLeagueTier: string | undefined = undefined;
          let opponentWins: number | undefined = undefined;
          if (rMode === "DUEL_1V1" || (!hasBots && humanFinishers === 2)) {
            const oppRow = ranked.find((x: any) => !x.get("isBot") && x.get("userId") && x.get("userId") !== r.get("userId"));
            if (oppRow) {
              const oppUser = await userStore.findUser(oppRow.get("userId"));
              if (oppUser) {
                opponentLeagueTier = oppUser.league || getLeagueByPoints(oppUser.points || 0).tier;
                opponentWins = oppUser.totalWins || 0;
              }
            }
          }
          const playerLeagueTier = racerUser?.league || getLeagueByPoints((racerUser?.points as number) || 0).tier;
          const playerWins = (racerUser?.totalWins as number) || 0;
          const breakdown = calculateRacePointsBreakdown({
            raceMode: rMode,
            playerRank: rank,
            totalHumanFinishers: humanFinishers,
            isFinisher,
            isDnf: !isFinisher,
            todayRewardedBotRacesCount: todayBots,
            playerLeagueTier,
            playerWins,
            opponentLeagueTier,
            opponentWins,
          });
          pts = breakdown.totalPoints;
          breakdownDesc = breakdown.description;
        }
      } else if (isBot) {
        pts = calculateRacePoints(rank, totalParticipants, isFinisher);
      }

      try {
        await r.update({
          finalRank: rank,
          points: isSimulated ? 0 : pts,
          pointsEarned: isSimulated ? 0 : pts,
          pointsBreakdown: breakdownDesc,
          isDnf: !isFinisher,
          totalHumanFinishers: humanFinishers,
          avgPaceMs: ((r.get("avgPace") as number) || 0) * 1000,
        } as any);
      } catch {}

      try {
        userStore.recordActivity({
          id: r.get("id") || `${raceId}_${r.get("userId")}`,
          activityId: raceId,
          userId: r.get("userId"),
          finalRank: rank,
          points: isSimulated ? 0 : pts,
          pointsEarned: isSimulated ? 0 : pts,
          pointsBreakdown: breakdownDesc,
          isSimulated,
        });
      } catch {}

      // Mettre à jour les points et le statut de ligue du joueur humain si non déjà comptabilisés (exclu si mode test simulé)
      let resolvedUserName = r.get("userName") || r.get("userId");
      if (!isBot && r.get("userId")) {
        try {
          const u = await userStore.findUser(r.get("userId"));
          if (u) {
            resolvedUserName = u.login || u.name;
            if (!isSimulated) {
              const currentPts = (u.points as number) || 0;
              const currentCareerPts = (u.totalCareerPoints as number) || currentPts;
              const newPts = alreadyAwarded ? currentPts : (currentPts + pts);
              const newCareerPts = alreadyAwarded ? currentCareerPts : (currentCareerPts + pts);
              const league = getLeagueByPoints(newPts);
              const totalWins = (u.totalWins || 0) + (rank === 1 && isFinisher ? 1 : 0);
              const podiums = (u.podiums || 0) + (rank <= 3 && isFinisher ? 1 : 0);
              const bestRank = !u.bestRank || rank < u.bestRank ? rank : u.bestRank;
              await userStore.updateUser(u.id, {
                points: newPts,
                totalCareerPoints: newCareerPts,
                league: league.id,
                totalWins,
                podiums,
                lastRank: rank,
                bestRank,
              });
            }
          }
        } catch {}
      }

      result.push({
        rank,
        userId: r.get("userId"),
        userName: resolvedUserName,
        netDistance: (r.get("netDistance") as number) || 0,
        status: r.get("status"),
        isBot: r.get("isBot") === true,
        isSimulated,
        points: isSimulated ? 0 : pts,
        pointsEarned: isSimulated ? 0 : pts,
        pointsBreakdown: breakdownDesc,
        isEstimated: r.get("isEstimated") === true,
        estimatedTime: r.get("isEstimated") ? ((r.get("elapsedTime") as number) || 0) : undefined
      });
    }

    // Inclusion explicite des abandons (DNF) : 0 points et statut "abandoned"
    const abandoned = rows.filter((r: any) => r.get("status") === "abandoned");
    for (const ab of abandoned) {
      try {
        await ab.update({ finalRank: 0, points: 0, pointsEarned: 0, isDnf: true } as any);
      } catch {}
      result.push({
        rank: 0,
        userId: ab.get("userId"),
        userName: ab.get("userName") || ab.get("userId"),
        netDistance: (ab.get("netDistance") as number) || 0,
        status: "abandoned",
        isBot: ab.get("isBot") === true,
        points: 0
      });
    }
    return result;
  }

  /**
   * Public Rotating Race Lifecycle
   * LOBBY (15 min) -> If >= 1 human participant -> RUNNING (max 55 min) -> COMPLETED -> new LOBBY
   * A running race also ends when every human racer is gone (abandoned / finished / disconnected):
   * remaining virtual rowers never keep a race alive.
   * Calls are serialised so the 1s loop and HTTP requests never run the state machine concurrently.
   */
  public tickPublicRace(): Promise<RaceState> {
    const run = this.publicTickChain.then(() => this.runPublicTick());
    this.publicTickChain = run.then(
      () => undefined,
      () => undefined
    );
    return run;
  }

  private async runPublicTick(): Promise<RaceState> {
    const now = new Date();

    if (!this.isPublicRaceEnabled) {
      if (!this.currentPublicRace || this.currentPublicRace.status === "COMPLETED" || (this.currentPublicRace.status as any) === "POST_RACE_PAUSE" || this.currentPublicRace.status === "ABANDONED") {
        this.currentPublicRace = null;
        return null as any;
      }
    }

    if (!this.currentPublicRace) {
      if (this.isPublicRaceEnabled) {
        await this.initNextPublicRace();
      }
      return this.currentPublicRace!;
    }

    const race = this.currentPublicRace;

    if (race.status === "COMPLETED" || (race.status as any) === "POST_RACE_PAUSE") {
      if (this.isPublicRaceEnabled) {
        await this.initNextPublicRace();
      } else {
        this.currentPublicRace = null;
      }
      return this.currentPublicRace!;
    }

    if (race.status === "LOBBY" || race.status === "COUNTDOWN") {
      const remainingSec = Math.max(0, Math.floor((race.lobbyEndsAt.getTime() - now.getTime()) / 1000));
      const participantHumans = this.getEngagedHumanCount(race);
      const maxPart = this.getEffectiveMaxHumanParticipants(race);

      // Condition 1 : Nombre maxi de coureurs connecté -> déclenchement immédiat du départ
      if (participantHumans >= maxPart && race.status === "LOBBY") {
        console.log(`[RaceManager] Capacité maxi atteinte (${participantHumans}/${maxPart}). Lancement anticipé du départ de la course ${race.id} !`);
        const countdownSec = 15;
        this.enterCountdownState(race, now.getTime() + countdownSec * 1000, {
          isPublic: true,
          reason: "max_participants_reached"
        });
      }
      // Condition 2 : Entrée dans les 15 dernières secondes du timer d'attente prévu (15mn par défaut)
      else if (remainingSec <= 15 && remainingSec > 0 && race.status === "LOBBY") {
        this.enterCountdownState(race, race.lobbyEndsAt.getTime(), {
          isPublic: true
        });
      }

      if (now.getTime() >= race.lobbyEndsAt.getTime()) {
        this.clearExactStartTimer(race.id);
        let humans = 0;
        try {
          const rows = await this.loadRaceActivities(race.id);
          humans = rows.filter(
            (r: any) =>
              !r.get("isBot") &&
              ["waiting", "in_progress", "paused"].includes(r.get("status"))
          ).length;
        } catch (err) {
          console.error("[RaceManager] Unable to count participants:", err);
        }

        const participantHumans = race.participants ? Array.from(race.participants.values()).length : 0;
        if (humans > 0 || participantHumans > 0) {
          const exactStartMs =
            race.startAtServerMs && Math.abs(now.getTime() - race.startAtServerMs) <= 2000
              ? race.startAtServerMs
              : now.getTime();
          race.status = "RUNNING";
          race.startedAt = new Date(exactStartMs);
          race.startAtServerMs = exactStartMs;
          console.log(`[RaceManager] Public Race ${race.id} started with ${Math.max(humans, participantHumans)} racer(s)!`);
          try {
            await Races.update({ status: "in_progress", startTime: race.startedAt }, { where: { id: race.id } });
            await Activities.update(
              { status: "in_progress" },
              { where: { activityId: race.id, status: "waiting" } }
            );
          } catch (err) {
            console.error("[RaceManager] Unable to persist race start:", err);
          }
          socketGateway.broadcastRaceStatus(race.id, "RUNNING", {
            startedAt: race.startedAt,
            startAtServerMs: exactStartMs,
            serverNowMs: Date.now()
          });
        } else {
          console.log(`[RaceManager] 0 human participants in Lobby at expiration. Silent reset.`);
          try {
            await Races.update({ status: "cancelled" }, { where: { id: race.id } });
          } catch (err) {
            console.error("[RaceManager] Unable to cancel empty race:", err);
          }
          if (race.pinCode) {
            this.pinToRaceMap.delete(race.pinCode);
          }
          race.status = "ABANDONED";
          if (this.isPublicRaceEnabled) {
            await this.initNextPublicRace();
          } else {
            this.currentPublicRace = null;
          }
        }
      }
    } else if (race.status === "RUNNING") {
      const startTime = race.startedAt || now;
      const elapsedMinutes = (now.getTime() - startTime.getTime()) / (60 * 1000);

      if (elapsedMinutes >= (race.maxDurationMinutes || 55)) {
        console.log(`[RaceManager] Max duration (${race.maxDurationMinutes || 55}m) reached for race ${race.id}. Finishing.`);
        await this.finishRace(race.id, true, "timeout");
      } else {
        try {
          const rows = await this.loadRaceActivities(race.id);

          await this.markInactiveParticipantsAbandoned(race, rows, now);

          await this.advanceBots(race, rows, now);

          const live = RaceManager.sortRanking(rows);
          if (live.length > 0) {
            socketGateway.broadcastLeaderboard(race.id, RaceManager.toLiveMetrics(live, race));
          }

          if (await this.evaluateRunningRaceCompletion(race, rows, true, now)) {
            return this.currentPublicRace!;
          }
        } catch (err) {
          console.error(`[RaceManager] Public race tick failed for ${race.id}:`, err);
        }
      }
    }

    return this.currentPublicRace!;
  }

  /**
   * Private Salons Lifecycle Ticker (countdown -> RUNNING -> bot simulation -> COMPLETED & TTL cleanup)
   */
  public async tickPrivateRaces(): Promise<void> {
    const now = new Date();
    const ttlMs = 24 * 60 * 60 * 1000;

    for (const race of Array.from(this.privateRacesById.values())) {
      // 1. Si la course est terminée ou clôturée, conservation 24h après la fin pour consultation
      if (["COMPLETED", "STOPPED", "CANCELLED", "ABANDONED"].includes(race.status)) {
        if ((race as any)._finishingPromise) {
          await (race as any)._finishingPromise;
        }
        const finishedAt = race.endedAt || race.createdAt || now;
        if (now.getTime() - finishedAt.getTime() > ttlMs) {
          this.removePrivateRaceInternal(race);
        }
        continue;
      }

      // 2. Si la course est programmée ou en attente : conservation jusqu'à 24h après l'heure prévue (ou 24h après création)
      const referenceTime = (race.startMode === "scheduled" && race.scheduledStartTime && race.scheduledStartTime > (race.createdAt || now))
        ? race.scheduledStartTime
        : (race.createdAt || now);

      if (now.getTime() - referenceTime.getTime() > ttlMs) {
        // Ne pas purger prématurément un salon de duel 1v1 tant que son défi est actif
        if (race.isDuel1v1) {
          continue;
        }
        this.removePrivateRaceInternal(race);
        continue;
      }

      // Course planifiée : déclenchement automatique du compte à rebours 15s avant l'heure prévue
      // Verrouillé par le statut BLE "READY" de tous les compétiteurs connectés (Section 4.2 & 7.3)
      // Si l'organisateur a déclenché un démarrage manuel anticipé, son décompte va à son terme sans être annulé.
      if (
        (race.status === "LOBBY" || race.status === "COUNTDOWN") &&
        race.startMode === "scheduled" &&
        race.scheduledStartTime &&
        !race.manualStartTriggered
      ) {
        const msUntilStart = race.scheduledStartTime.getTime() - now.getTime();
        let allParticipantsReady: boolean;

        const engagedHumansList = race.participants
          ? Array.from(race.participants.values()).filter(
              (p) =>
                !RaceManager.isBotParticipant(p.userId, p) &&
                !p.hasLeft &&
                p.status !== "abandoned" &&
                Boolean(p.lane && p.lane > 0)
            )
          : [];

        if (race.isDuel1v1) {
          allParticipantsReady = engagedHumansList.length === 2;
        } else {
          const hasConnectedParticipants = engagedHumansList.length >= 2;
          const anyConnectedWatchNotReady =
            hasConnectedParticipants &&
            engagedHumansList.some(
              (p) => p.connectionState === "CONNECTED" && p.ready === false
            );
          allParticipantsReady = hasConnectedParticipants && !anyConnectedWatchNotReady;
        }

        // Départ programmé d'un salon multijoueur : si l'heure est atteinte et qu'il y a < 2 vrais joueurs, annuler faute de joueurs
        if (
          !race.isDuel1v1 &&
          !race.isSolo &&
          !race.isBotDuel &&
          !race.isPermanent &&
          msUntilStart <= 0 &&
          engagedHumansList.length < 2
        ) {
          this.clearExactStartTimer(race.id);
          race.status = "CANCELLED";
          race.autoStart = false;
          race.startAtServerMs = undefined;
          race.endedAt = now;
          const notifyIds = new Set<string>();
          if (race.hostUserId) notifyIds.add(race.hostUserId);
          if (race.participants) {
            for (const p of race.participants.values()) {
              if (!RaceManager.isBotParticipant(p.userId, p) && p.userId) {
                notifyIds.add(p.userId);
              }
            }
          }
          userStore.updateActivitiesWhere(race.id, undefined, {
            status: "abandoned",
            isDnf: true,
            updatedAt: now,
          });
          try {
            await Races.update({ status: "cancelled" }, { where: { id: race.id } });
          } catch {}
          const cancelMsg = "Course annulée faute de joueurs (minimum 2 vrais joueurs requis).";
          socketGateway.broadcastRaceStatus(race.id, "CANCELLED", {
            reason: "INSUFFICIENT_PLAYERS",
            message: cancelMsg,
          });
          for (const uid of notifyIds) {
            socketGateway.emitToUser(uid, "room:cancelled", {
              roomId: race.id,
              roomCode: race.code,
              title: race.title,
              reason: "INSUFFICIENT_PLAYERS",
              message: cancelMsg,
            });
          }
          this.removePrivateRaceInternal(race);
          this.clearActivePrivateRoomForRace(race.id);
          continue;
        }

        if (race.status === "COUNTDOWN" && !allParticipantsReady) {
          this.clearExactStartTimer(race.id);
          race.status = "LOBBY";
          race.autoStart = false;
          race.startAtServerMs = undefined;
        } else if (race.status === "LOBBY" && msUntilStart <= 15000 && msUntilStart > 0 && allParticipantsReady) {
          race.autoStart = true;
          this.enterCountdownState(race, race.scheduledStartTime.getTime(), {
            isPublic: false
          });
        } else if (race.isDuel1v1 && race.status === "LOBBY" && msUntilStart <= 0 && allParticipantsReady) {
          // Horaire programmé dépassé et les 2 joueurs sont désormais engagés et prêts -> décompte de 15s (pas de départ brutal à 0s)
          race.autoStart = true;
          this.enterCountdownState(race, now.getTime() + 15 * 1000, {
            isPublic: false,
            reason: "scheduled_duel_overdue_both_players_ready"
          });
        }
      }

      if ((race.status === "COUNTDOWN" || (race.status === "LOBBY" && race.autoStart)) && now >= race.lobbyEndsAt) {
        // En mode programmé (hors démarrage manuel anticipé), départ automatique uniquement si les conditions de présence et READY sont réunies
        if (!race.manualStartTriggered && ((race.status === "LOBBY" && race.autoStart) || race.startMode === "scheduled")) {
          const rows = await this.loadRaceActivities(race.id);
          let canAutoLaunch: boolean;

          if (race.isDuel1v1 && race.startMode === "scheduled") {
            const engagedHumans = race.participants
              ? Array.from(race.participants.values()).filter(
                  (p) =>
                    !RaceManager.isBotParticipant(p.userId, p) &&
                    !p.hasLeft &&
                    p.status !== "abandoned" &&
                    Boolean(p.lane && p.lane > 0)
                )
              : [];
            canAutoLaunch =
              race.status === "COUNTDOWN" &&
              engagedHumans.length === 2;
          } else {
            const engagedHumans = race.participants
              ? Array.from(race.participants.values()).filter(
                  (p) =>
                    !RaceManager.isBotParticipant(p.userId, p) &&
                    !p.hasLeft &&
                    p.status !== "abandoned" &&
                    Boolean(p.lane && p.lane > 0)
                )
              : [];
            const hasEnoughHumans =
              engagedHumans.length >= 2 ||
              rows.filter((r: any) => !r.get("isBot") && ["waiting", "in_progress"].includes(r.get("status"))).length >= 2;
            const anyConnectedWatchNotReady =
              engagedHumans.some(
                (p) => p.connectionState === "CONNECTED" && p.ready === false
              );
            canAutoLaunch = hasEnoughHumans && !anyConnectedWatchNotReady;
          }

          if (!canAutoLaunch) {
            // Pas encore assez de participants ou au moins un rameur en veille (CONNECTED), on laisse le lobby ouvert
            if (race.startMode === "scheduled") {
              race.status = "LOBBY";
            }
            continue;
          }
        }

        this.clearExactStartTimer(race.id);
        const exactStartMs =
          race.startAtServerMs && Math.abs(now.getTime() - race.startAtServerMs) <= 2000
            ? race.startAtServerMs
            : now.getTime();
        const startDate = new Date(exactStartMs);
        race.status = "RUNNING";
        race.startedAt = startDate;
        race.startAtServerMs = exactStartMs;
        if (race.participants) {
          for (const p of race.participants.values()) {
            p.ready = true;
            p.connectionState = "READY";
            p.lastTelemetrySeq = undefined;
            p.lastClientElapsedSec = undefined;
          }
        }
        userStore.updateActivitiesWhere(race.id, "waiting", { status: "in_progress", updatedAt: startDate });
        try {
          await Races.update({ status: "in_progress", startTime: startDate }, { where: { id: race.id } });
          await Activities.update(
            { status: "in_progress" },
            { where: { activityId: race.id, status: "waiting" } }
          );
          const startRows = await this.loadRaceActivities(race.id);
          await this.advanceBots(race, startRows, startDate);
          const liveStart = RaceManager.sortRanking(startRows);
          if (liveStart.length > 0) {
            socketGateway.broadcastLeaderboard(race.id, RaceManager.toLiveMetrics(liveStart, race));
          }
        } catch (err) {
          console.error("[RaceManager] Unable to persist private race start:", err);
        }
        socketGateway.broadcastRaceStatus(race.id, "RUNNING", {
          startedAt: startDate,
          startAtServerMs: exactStartMs,
          serverNowMs: Date.now()
        });
      } else if (race.status === "RUNNING") {
        const startTime = race.startedAt || now;
        const elapsedMinutes = (now.getTime() - startTime.getTime()) / (60 * 1000);

        if (elapsedMinutes >= (race.maxDurationMinutes || 55)) {
          await this.finishPrivateRace(race, "timeout");
          continue;
        }

        try {
          const rows = await this.loadRaceActivities(race.id);

          await this.markInactiveParticipantsAbandoned(race, rows, now);

          await this.advanceBots(race, rows, now);

          const live = RaceManager.sortRanking(rows);
          if (live.length > 0) {
            socketGateway.broadcastLeaderboard(race.id, RaceManager.toLiveMetrics(live, race), race.coachLiveState);
          }

          if (race.coachMode === "plan") {
            if (race.coachRuntime?.finished) {
              await this.finishPrivateRace(race, "coach_plan_completed");
              continue;
            }
          } else if (await this.evaluateRunningRaceCompletion(race, rows, false, now)) {
            continue;
          }
        } catch (err) {
          console.error(`[RaceManager] Private race tick failed for ${race.id}:`, err);
        }
      }
    }
  }

  public async finishPrivateRace(race: RaceState, reason: string): Promise<void> {
    if ((race as any)._finishingPromise) {
      await (race as any)._finishingPromise;
      return;
    }
    if (race.status === "COMPLETED" || race.status === "STOPPED" || race.status === "CANCELLED") return;
    const promise = this._doFinishPrivateRace(race, reason);
    (race as any)._finishingPromise = promise;
    try {
      await promise;
    } finally {
      delete (race as any)._finishingPromise;
    }
  }

  private async _doFinishPrivateRace(race: RaceState, reason: string): Promise<void> {
    const isStopped = reason === "organizer_stopped" || reason === "stopped";
    const isCancelled = reason === "cancelled" || reason === "aborted";
    race.status = isStopped ? "STOPPED" : (isCancelled ? "CANCELLED" : "COMPLETED");
    race.endedAt = new Date();
    let ranking: RaceRankingEntry[] = [];

    // Sauvegarde d'équité : tout rameur actif à moins de 5m de la ligne d'arrivée au moment de la clôture
    // est promu automatiquement au statut "finished" avec la distance cible exacte.
    if (!isStopped && !isCancelled && race.targetDistance > 0) {
      const snapThreshold = Math.max(0, race.targetDistance - 5);
      const closeActivities = userStore.findActivitiesByRaceId(race.id).filter(
        (a: any) => ["in_progress", "waiting", "paused"].includes(a.status) && Number(a.netDistance || a.currentDistance || 0) >= snapThreshold
      );
      const raceStartMs = race.startAtServerMs || (race.startedAt ? race.startedAt.getTime() : 0);
      const closeNowMs = race.endedAt.getTime();
      for (const a of closeActivities) {
        const pInfo = race.participants?.get(a.userId);
        const lastActiveMs = Math.max(
          Number(pInfo?.lastRowedAtMs || 0),
          Number(a.lastRowedAtMs || 0),
          Number(pInfo?.lastTelemetryAtMs || 0),
          Number(a.lastTelemetryAtMs || 0)
        );
        const anchoredMs =
          lastActiveMs > 0 && (raceStartMs <= 0 || lastActiveMs >= raceStartMs)
            ? Math.min(closeNowMs, lastActiveMs)
            : closeNowMs;
        const anchoredDate = new Date(anchoredMs);
        const anchoredElapsed =
          raceStartMs > 0
            ? Math.max(1, Math.round((anchoredMs - raceStartMs) / 1000))
            : Math.max(1, Number(a.elapsedTime || 1));
        a.status = "finished";
        a.netDistance = race.targetDistance;
        a.currentDistance = race.targetDistance;
        a.exactDistance = race.targetDistance;
        a.progressPercent = 100;
        a.elapsedTime = anchoredElapsed;
        a.finishedAt = anchoredDate;
        try {
          await Activities.update(
            {
              status: "finished",
              netDistance: race.targetDistance,
              currentDistance: race.targetDistance,
              progressPercent: 100,
              elapsedTime: anchoredElapsed,
              finishedAt: anchoredDate,
            } as any,
            { where: { id: a.id } }
          );
        } catch {}
      }
    }

    userStore.updateActivitiesWhere(race.id, ["in_progress", "waiting", "paused"], { status: "out_of_time" });
    try {
      await Activities.update(
        { status: "out_of_time" },
        { where: { activityId: race.id, status: { [Op.in]: ["in_progress", "waiting", "paused"] } } }
      );
    } catch { /* ignore when DB offline */ }
    try {
      ranking = await this.finalizeRanking(race.id);
    } catch (err) {
      console.error(`[RaceManager] Unable to finalise private race ${race.id}:`, err);
    }
    try {
      const dbStatus = isStopped ? "stopped" : (isCancelled ? "cancelled" : "finished");
      await Races.update({ status: dbStatus }, { where: { id: race.id } });
    } catch { /* ignore when DB offline */ }
    race.finalRanking = ranking;
    if (race.isDuel1v1 && ranking.length > 0) {
      try {
        const duelSvc = require("./duel.service").default;
        if (duelSvc && typeof duelSvc.resolveDuelByRoomId === "function") {
          await duelSvc.resolveDuelByRoomId(race.id, ranking);
        }
      } catch {}
    }
    if (race.status !== "COMPLETED") {
      this.removePrivateRaceInternal(race, race.status);
      socketGateway.broadcastRaceStatus(race.id, race.status, { reason, ranking, roomClosed: true });
    } else {
      if (race.pinCode) {
        this.pinToRaceMap.delete(race.pinCode.toUpperCase());
      }
      socketGateway.broadcastRaceStatus(race.id, "COMPLETED", { reason, ranking, roomClosed: false });
    }
  }

  /**
   * Initializes the next scheduled public race (new lobby with its countdown so players have time to connect)
   */
  public async initNextPublicRace(delayMinutes?: number): Promise<RaceState> {
    const now = new Date();
    const delaySec =
      typeof delayMinutes === "number" && Number.isFinite(delayMinutes) && delayMinutes > 0
        ? Math.round(delayMinutes * 60)
        : (Number.isFinite(this.publicInterRaceDelaySec) && this.publicInterRaceDelaySec > 0
            ? Math.round(this.publicInterRaceDelaySec)
            : (this.adminPublicRaceConfig.lobbyWaitMinutes || config.raceIntervalMinutes || 15) * 60);
    const intervalMin = Math.max(1, Math.round(delaySec / 60));
    const lobbyEndsAt = new Date(now.getTime() + delaySec * 1000);
    let raceId = `RACE_${lobbyEndsAt.toISOString().replace(/[-:T.]/g, "").slice(0, 14)}`;
    if ((this.currentPublicRace && this.currentPublicRace.id === raceId) || this.getRaceById(raceId)) {
      raceId = `${raceId}_${Math.floor(Math.random() * 900 + 100)}`;
    }
    const pin = this.generateUniquePinCode();

    const title = `Régate Publique ${lobbyEndsAt.getHours().toString().padStart(2, "0")}h${lobbyEndsAt.getMinutes().toString().padStart(2, "0")}`;
    const targetDistance = this.adminPublicRaceConfig.targetDistance || this.publicRaceDistanceM || 2000;
    const maxParticipants = this.adminPublicRaceConfig.maxParticipants || this.publicMaxPlayers || 6;
    const maxDurationMinutes = this.adminPublicRaceConfig.maxDurationMinutes || 55;

    try {
      await Races.create({
        id: raceId,
        title,
        targetDistance,
        startTime: lobbyEndsAt,
        intervalMinutes: intervalMin,
        maxDurationMinutes,
        status: "waiting",
        totalParticipants: 0,
        hasBots: this.adminPublicRaceConfig.defaultBotsCount > 0
      });
    } catch (err) {
      console.error(`[RaceManager] Unable to persist public race ${raceId}:`, err);
    }

    if (this.currentPublicRace?.pinCode) {
      this.pinToRaceMap.delete(this.currentPublicRace.pinCode);
    }

    this.currentPublicRace = {
      id: raceId,
      title,
      type: "PUBLIC_HOURLY",
      status: "LOBBY",
      autoStart: true,
      targetDistance,
      maxParticipants,
      maxDurationMinutes,
      lobbyEndsAt,
      pinCode: pin,
      hasBots: this.adminPublicRaceConfig.defaultBotsCount > 0,
      participants: new Map(),
      createdAt: now
    };

    this.pinToRaceMap.set(pin, { raceId, lane: 1 });

    // Injecter automatiquement les bots configurés pour la course publique
    if (this.adminPublicRaceConfig.defaultBotsCount > 0) {
      await this.ensureDefaultPublicBots(
        raceId,
        this.adminPublicRaceConfig.defaultBotsCount,
        this.adminPublicRaceConfig.defaultBotsPace,
        targetDistance
      ).catch(() => {});
    }

    // Engager automatiquement les joueurs pré-inscrits qui attendaient la fin de la course précédente
    if (this.pendingNextPublicParticipants.size > 0) {
      const pendingEntries = Array.from(this.pendingNextPublicParticipants.values());
      this.pendingNextPublicParticipants.clear();
      for (const pending of pendingEntries) {
        const accepted = this.notifyPlayerJoinedPublic(
          pending.userId,
          pending.userName,
          pending.deviceId,
          pending.deviceToken,
          pending.isPaired
        );
        if (accepted) {
          const assignedLane = this.getPublicParticipantLane(pending.userId) || 1;
          const compositeId = `${raceId}_${pending.userId}`;
          const finalName = pending.userName || `Racer_${String(pending.userId).slice(-4)}`;
          const actRecord = {
            id: compositeId,
            activityId: raceId,
            userId: pending.userId,
            userName: finalName,
            lane: assignedLane,
            raceMode: "race",
            targetDistance,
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
            isBot: false,
            isPaired: Boolean(pending.isPaired),
          };
          userStore.recordActivity(actRecord);
          Activities.create(actRecord as any).catch(() => {});
          const startAtServerMs = lobbyEndsAt.getTime();
          const secondsRemaining = Math.max(0, Math.ceil((startAtServerMs - Date.now()) / 1000));
          socketGateway.broadcast("race:public_participant_joined", {
            raceId,
            type: "public",
            isPublicRace: true,
            action: "join",
            fromPendingQueue: true,
            status: "LOBBY",
            targetDistance,
            startAtServerMs,
            secondsRemaining,
            userId: pending.userId,
            userName: finalName,
            lane: assignedLane,
            deviceId: pending.deviceId,
            deviceToken: pending.deviceToken,
            isPaired: Boolean(pending.isPaired),
          });
        }
      }
    }

    console.log(`[RaceManager] New Public Race scheduled: ${raceId} | PIN: ${pin} | Target: ${targetDistance}m | Lobby until: ${lobbyEndsAt.toISOString()}`);
    socketGateway.broadcastRaceStatus(raceId, "LOBBY", { lobbyEndsAt });
    try {
      const initRows = await this.loadRaceActivities(raceId);
      const sortedInit = RaceManager.sortRanking(initRows);
      socketGateway.broadcastLeaderboard(raceId, RaceManager.toLiveMetrics(sortedInit, this.currentPublicRace));
    } catch {}
    return this.currentPublicRace;
  }

  /**
   * Arrêt d'urgence de la course publique en direct par l'administrateur :
   * - Arrête immédiatement tous les participants
   * - Annule les activités sans aucun classement ni attribution de points
   * - Vide la course de ses participants
   * - Clôture la course en base (statut 'stopped')
   * - Redémarre un nouveau cycle avec un nouveau salon d'attente (lobby)
   */
  public async abortAndResetPublicRace(reason: string = "admin_stopped"): Promise<{
    success: boolean;
    oldRaceId: string | null;
    newRace: RaceState | null;
  }> {
    const oldRace = this.currentPublicRace;
    const oldRaceId = oldRace?.id || null;

    if (oldRace) {
      console.log(`[RaceManager] Arrêt immédiat de la course publique ${oldRaceId} par l'administrateur (${reason}).`);
      oldRace.status = "STOPPED";
      oldRace.endedAt = new Date();
      delete oldRace.pauseEndsAt;
      oldRace.finalRanking = [];

      // Annuler les activités en mémoire et en DB sans attribuer de points
      userStore.updateActivitiesWhere(oldRace.id, ["in_progress", "waiting", "paused"], {
        status: "abandoned",
        isDnf: true,
        lastPower: 0,
        lastStrokeRate: 0,
      });

      try {
        await Activities.update(
          { status: "abandoned", isDnf: true, lastPower: 0, lastStrokeRate: 0 },
          {
            where: {
              activityId: oldRace.id,
              status: { [Op.in]: ["in_progress", "waiting", "paused"] }
            }
          }
        );
      } catch (err) {
        console.error(`[RaceManager] Erreur annulation activités DB pour ${oldRace.id}:`, err);
      }

      try {
        await Races.update({ status: "stopped" }, { where: { id: oldRace.id } });
      } catch (err) {
        console.error(`[RaceManager] Erreur mise à jour statut course DB pour ${oldRace.id}:`, err);
      }

      if (oldRace.pinCode) {
        this.pinToRaceMap.delete(oldRace.pinCode);
      }

      // Vider tous les participants
      if (oldRace.participants) {
        oldRace.participants.clear();
      }

      // Diffuser l'arrêt immédiat sans classement
      socketGateway.broadcastRaceStatus(oldRace.id, "STOPPED", {
        reason: "admin_stopped_public",
        message: "Course arrêtée par l'administrateur. Aucun classement n'est retenu.",
        hasRanking: false,
        ranking: [],
        pauseSeconds: 0,
        isPublic: true
      });

      socketGateway.broadcast("race:public_stopped", {
        raceId: oldRace.id,
        message: "Course arrêtée par l'administrateur. Aucun classement n'est retenu.",
        timestamp: Date.now()
      });
    }

    this.currentPublicRace = null;
    let newRace: RaceState | null = null;
    if (this.isPublicRaceEnabled) {
      newRace = await this.initNextPublicRace();
      if (newRace && oldRaceId && newRace.id === oldRaceId) {
        newRace.id = `${newRace.id}_${Math.floor(Math.random() * 900 + 100)}`;
      }
      console.log(`[RaceManager] Nouveau cycle de course publique relancé : ${newRace?.id} (lobby jusqu'à ${newRace?.lobbyEndsAt?.toISOString()})`);
    }

    return {
      success: true,
      oldRaceId,
      newRace
    };
  }

  public enqueuePendingNextPublicParticipant(
    userId: string,
    userName?: string,
    deviceId?: string,
    deviceToken?: string,
    isPaired?: boolean
  ): void {
    if (!userId || userId === "anonymous") return;
    this.pendingNextPublicParticipants.set(userId, {
      userId,
      userName,
      deviceId,
      deviceToken,
      isPaired,
    });
  }

  public findParticipantCaseInsensitive(
    race: RaceState | null | undefined,
    userId: string
  ): { key: string; participant: PrivateParticipantInfo } | null {
    if (!race?.participants || !userId) return null;
    const direct = race.participants.get(userId);
    if (direct) return { key: userId, participant: direct };
    const targetLower = String(userId).trim().toLowerCase();
    if (!targetLower) return null;
    for (const [k, p] of race.participants.entries()) {
      if (k.trim().toLowerCase() === targetLower || String(p.userId || "").trim().toLowerCase() === targetLower) {
        return { key: k, participant: p };
      }
    }
    return null;
  }

  public getPublicParticipantLane(userId: string, race?: RaceState | null): number {
    const targetRace = race || this.currentPublicRace;
    const found = this.findParticipantCaseInsensitive(targetRace, userId);
    return found?.participant?.lane && found.participant.lane > 0 ? found.participant.lane : 0;
  }

  public allocateUniqueLaneForRace(
    race: RaceState,
    userId: string,
    preferredLane?: number
  ): number {
    const targetLower = String(userId || "").trim().toLowerCase();
    const usedLanes = new Set<number>();
    const preserveAbandonedLanes = race.status === "RUNNING";

    if (race.participants) {
      for (const [k, p] of race.participants.entries()) {
        const kLower = k.trim().toLowerCase();
        const pLower = String(p.userId || "").trim().toLowerCase();
        if (kLower === targetLower || pLower === targetLower) continue;
        const isInactive = Boolean(p.hasLeft) || (!preserveAbandonedLanes && p.status === "abandoned");
        if (p.lane && p.lane > 0 && !isInactive) {
          usedLanes.add(p.lane);
        }
      }
    }
    if (race.pendingParticipants) {
      for (const [k, p] of race.pendingParticipants.entries()) {
        if (k.trim().toLowerCase() === targetLower) continue;
        if (p.lane && p.lane > 0) usedLanes.add(p.lane);
      }
    }
    for (const act of userStore.findActivitiesByRaceId(race.id)) {
      const actUidLower = String(act?.userId || "").trim().toLowerCase();
      const actLane = Number(act?.lane || 0);
      const actAbandoned = act?.status === "abandoned";
      if (actUidLower && actUidLower !== targetLower && actLane > 0 && (!actAbandoned || preserveAbandonedLanes)) {
        usedLanes.add(actLane);
      }
    }

    let assignedLane = preferredLane && preferredLane > 0 ? preferredLane : 0;
    if (!assignedLane || usedLanes.has(assignedLane)) {
      assignedLane = 1;
      while (usedLanes.has(assignedLane)) {
        assignedLane++;
      }
    }
    return assignedLane;
  }

  public ensurePublicParticipantLane(
    userId: string,
    userName?: string,
    deviceId?: string,
    deviceToken?: string,
    isPaired?: boolean,
    race?: RaceState | null
  ): number {
    const targetRace = race || this.currentPublicRace;
    if (!targetRace || !userId || userId === "anonymous") return 1;
    if (!targetRace.participants) {
      targetRace.participants = new Map();
    }
    const found = this.findParticipantCaseInsensitive(targetRace, userId);
    const existing = found?.participant;
    const assignedLane = this.allocateUniqueLaneForRace(targetRace, userId, existing?.lane);
    if (existing) {
      existing.lane = assignedLane;
      if (found && found.key !== userId) {
        targetRace.participants.delete(found.key);
        targetRace.participants.set(userId, { ...existing, userId, lane: assignedLane });
      }
      return assignedLane;
    }
    const cleanName = userName && userName.trim().length > 0 && userName.trim() !== "Rameur_42"
      ? userName.trim()
      : `Racer_${userId.slice(-4)}`;
    targetRace.participants.set(userId, {
      userId,
      userName: cleanName,
      joinedAt: new Date(),
      lane: assignedLane,
      deviceId: deviceId ? String(deviceId).trim() : undefined,
      deviceToken: deviceToken ? String(deviceToken).trim() : undefined,
      isPaired: Boolean(isPaired),
    });
    return assignedLane;
  }

  public notifyPlayerJoinedPublic(userId: string, userName?: string, deviceId?: string, deviceToken?: string, isPaired?: boolean): boolean {
    if (!this.currentPublicRace || !userId) return false;
    if (this.currentPublicRace.status === "LOBBY" || this.currentPublicRace.status === "COUNTDOWN") {
      if (!this.currentPublicRace.participants) {
        this.currentPublicRace.participants = new Map();
      }

      // DÉDOUBLONNAGE STRICT : Éviter qu'un joueur ou une même montre n'occupe 2 lignes d'eau
      const cleanDeviceId = deviceId ? String(deviceId).trim() : undefined;
      const cleanDeviceToken = deviceToken ? String(deviceToken).trim() : undefined;
      const cleanName = userName && userName.trim().length > 0 && userName.trim() !== "Rameur_42"
        ? userName.trim()
        : `Racer_${userId.slice(-4)}`;
      const targetLower = String(userId).trim().toLowerCase();

      let freedLane: number | undefined;
      // Recherche d'un éventuel doublon antérieur pour cette même montre physique ou ce même utilisateur (insensible à la casse)
      for (const [existingId, p] of Array.from(this.currentPublicRace.participants.entries())) {
        const sameUidIgnoreCase = existingId !== userId && existingId.trim().toLowerCase() === targetLower;
        if (existingId !== userId) {
          const matchDevice = Boolean(cleanDeviceId && p.deviceId && p.deviceId === cleanDeviceId);
          const matchToken = Boolean(cleanDeviceToken && p.deviceToken && p.deviceToken === cleanDeviceToken);
          // Si même utilisateur (casse différente), même montre physique ou même token de session/device
          if (sameUidIgnoreCase || matchDevice || matchToken) {
            console.log(`[RaceManager] Détection tentative multiple pour montre ${cleanDeviceId || existingId}. Remplacement de ${existingId} par ${userId}`);
            freedLane = p.lane;
            this.currentPublicRace.participants.delete(existingId);
            userStore.deleteActivityById(`${this.currentPublicRace.id}_${existingId}`);
            // Libération asynchrone de l'ancienne activité en DB
            Activities.update(
              { status: "abandoned" },
              { where: { activityId: this.currentPublicRace.id, userId: existingId } }
            ).catch(() => {});
          }
        }
      }

      const maxParticipants = this.getEffectiveMaxHumanParticipants(this.currentPublicRace);
      const existingPart = this.currentPublicRace.participants.get(userId);
      const currentHumans = this.getEngagedHumanCount(this.currentPublicRace);

      // Si c'est un nouveau joueur et que le quota maximal fixé par l'admin est déjà atteint -> refuser
      if (!existingPart && currentHumans >= maxParticipants) {
        return false;
      }

      const assignedLane = this.allocateUniqueLaneForRace(
        this.currentPublicRace,
        userId,
        existingPart?.lane || freedLane
      );

      this.currentPublicRace.participants.set(userId, {
        userId,
        userName: cleanName || existingPart?.userName || `Racer_${userId.slice(-4)}`,
        joinedAt: existingPart?.joinedAt || new Date(),
        lane: assignedLane,
        deviceId: cleanDeviceId || existingPart?.deviceId,
        deviceToken: cleanDeviceToken || existingPart?.deviceToken,
        isPaired: isPaired !== undefined ? isPaired : (existingPart?.isPaired ?? false)
      });

      const count = this.getEngagedHumanCount(this.currentPublicRace);

      // Condition de départ anticipé : si le nombre maxi de coureurs connectés est atteint
      if (count >= maxParticipants && this.currentPublicRace.status === "LOBBY") {
        console.log(`[RaceManager] Capacité maxi atteinte (${count}/${maxParticipants}) pour la course ${this.currentPublicRace.id}. Déclenchement du départ !`);
        const now = new Date();
        const countdownSec = 15; // 15 secondes pour se placer sur le rameur
        this.enterCountdownState(this.currentPublicRace, now.getTime() + countdownSec * 1000, {
          isPublic: true,
          reason: "max_participants_reached",
          extraDetails: { lastJoinedUserId: userId }
        });
      } else {
        // Le nombre maxi n'est pas encore atteint : on conserve le timer d'attente prévu (15mn par défaut)
        console.log(`[RaceManager] Joueur ${userId} connecté en course publique (${count}/${maxParticipants}). Attente du timer prévu (fin à ${this.currentPublicRace.lobbyEndsAt.toISOString()}).`);
        socketGateway.broadcastRaceStatus(this.currentPublicRace.id, this.currentPublicRace.status, {
          lobbyEndsAt: this.currentPublicRace.lobbyEndsAt,
          participantsCount: count,
          maxParticipants,
          lastJoinedUserId: userId
        });
      }
      return true;
    }
    return false;
  }

  public updatePublicRaceConfig(newCfg: Partial<typeof this.adminPublicRaceConfig>): typeof this.adminPublicRaceConfig {
    if (newCfg.targetDistance !== undefined && Number.isFinite(Number(newCfg.targetDistance))) {
      this.adminPublicRaceConfig.targetDistance = Math.min(100000, Math.max(500, Math.round(Number(newCfg.targetDistance))));
      this.publicRaceDistanceM = this.adminPublicRaceConfig.targetDistance;
    }
    if (newCfg.maxParticipants !== undefined && Number.isFinite(Number(newCfg.maxParticipants))) {
      this.adminPublicRaceConfig.maxParticipants = Math.min(100, Math.max(2, Math.round(Number(newCfg.maxParticipants))));
      this.publicMaxPlayers = this.adminPublicRaceConfig.maxParticipants;
    }
    if (newCfg.maxDurationMinutes !== undefined && Number.isFinite(Number(newCfg.maxDurationMinutes))) {
      this.adminPublicRaceConfig.maxDurationMinutes = Math.min(180, Math.max(5, Math.round(Number(newCfg.maxDurationMinutes))));
      this.publicMaxDurationSec = this.adminPublicRaceConfig.maxDurationMinutes * 60;
    }
    if (newCfg.defaultBotsCount !== undefined && Number.isFinite(Number(newCfg.defaultBotsCount))) {
      this.adminPublicRaceConfig.defaultBotsCount = Math.min(20, Math.max(0, Math.round(Number(newCfg.defaultBotsCount))));
      this.publicBotCount = this.adminPublicRaceConfig.defaultBotsCount;
    }
    if (newCfg.defaultBotsPace !== undefined && Number.isFinite(Number(newCfg.defaultBotsPace))) {
      this.adminPublicRaceConfig.defaultBotsPace = Math.min(300, Math.max(60, Math.round(Number(newCfg.defaultBotsPace))));
    }
    if (newCfg.countdownAfterLastJoinSeconds !== undefined && Number.isFinite(Number(newCfg.countdownAfterLastJoinSeconds))) {
      this.adminPublicRaceConfig.countdownAfterLastJoinSeconds = Math.min(300, Math.max(5, Math.round(Number(newCfg.countdownAfterLastJoinSeconds))));
    }
    if (newCfg.lobbyWaitMinutes !== undefined && Number.isFinite(Number(newCfg.lobbyWaitMinutes))) {
      this.adminPublicRaceConfig.lobbyWaitMinutes = Math.min(120, Math.max(1, Math.round(Number(newCfg.lobbyWaitMinutes))));
      this.publicInterRaceDelaySec = this.adminPublicRaceConfig.lobbyWaitMinutes * 60;
    }
    if (newCfg.privateMaxDurationMinutes !== undefined && Number.isFinite(Number(newCfg.privateMaxDurationMinutes))) {
      const clamped = Math.min(180, Math.max(5, Math.round(Number(newCfg.privateMaxDurationMinutes))));
      this.adminPublicRaceConfig.privateMaxDurationMinutes = clamped;
      this.adminPrivateRaceConfig.maxDurationMinutes = clamped;
    }
    if (this.currentPublicRace && (this.currentPublicRace.status === "LOBBY" || this.currentPublicRace.status === "COUNTDOWN")) {
      this.currentPublicRace.targetDistance = this.adminPublicRaceConfig.targetDistance;
      this.currentPublicRace.maxParticipants = this.adminPublicRaceConfig.maxParticipants;
      this.currentPublicRace.maxDurationMinutes = this.adminPublicRaceConfig.maxDurationMinutes;
    }
    return this.adminPublicRaceConfig;
  }

  private async ensureDefaultPublicBots(raceId: string, count: number, pace: number, targetDistance: number): Promise<void> {
    if (count <= 0) return;
    const names = ["Bot Argonaut", "Bot Poseidon", "Bot Nautilus", "Bot Triton", "Bot Thalassa", "Bot Albatros", "Bot Sirius", "Bot Orion"];
    const race = this.getRaceById(raceId) || (this.currentPublicRace?.id === raceId ? this.currentPublicRace : null);
    if (race && !race.participants) {
      race.participants = new Map();
    }

    for (let i = 0; i < count; i++) {
      const botId = `bot_pub_${i + 1}`;
      const compositeId = `${raceId}_${botId}`;
      const name = names[i % names.length];

      let assignedBotLane = i + 1;
      if (race && race.participants) {
        if (race.participants.has(botId)) {
          assignedBotLane = race.participants.get(botId)!.lane || assignedBotLane;
        } else {
          const usedLanes = new Set<number>();
          for (const p of race.participants.values()) {
            if (p.lane && p.lane > 0) usedLanes.add(p.lane);
          }
          assignedBotLane = 1;
          while (usedLanes.has(assignedBotLane)) {
            assignedBotLane++;
          }
          race.participants.set(botId, {
            userId: botId,
            userName: name,
            joinedAt: new Date(),
            lane: assignedBotLane,
            ready: true,
            connectionState: "READY",
          });
        }
      }

      // Distribution réaliste pondérée : 60% entre 140s et 165s, 30% entre 125s et 140s, 10% entre 110s et 125s
      const botPace = generateRealisticBotPace();
      const { power, spm, speedMs } = calculateBotPhysics(botPace);
      const botDefaults = {
        id: compositeId,
        activityId: raceId,
        userId: botId,
        userName: name,
        lane: assignedBotLane,
        isBot: true,
        raceMode: "race",
        targetDistance,
        status: "waiting",
        initialDistance: 0,
        currentDistance: 0,
        netDistance: 0,
        progressPercent: 0,
        lastStrokeRate: spm,
        lastStrokeCount: 0,
        lastHeartRate: 155,
        lastResistance: 4,
        totalStrokes: 0,
        totalEnergy: 0,
        lastPower: power,
        lastPace: botPace,
        avgPower: power,
        avgPace: botPace,
        avgStrokeRate: spm,
        elapsedTime: 0,
        avgSpeedKmh: Number((speedMs * 3.6).toFixed(1)),
      };
      if (!userStore.findActivityById(compositeId)) {
        userStore.recordActivity(botDefaults);
      }
      try {
        const { lane: _ignoredLane, ...botDbDefaults } = botDefaults;
        await Activities.findOrCreate({
          where: { id: compositeId },
          defaults: botDbDefaults as any
        });
      } catch {}
    }
  }

  /**
   * Finishes a race: remaining racers are classified as out of time, the official ranking is written
   * (finishers first, then by distance covered) and the next public lobby is prepared.
   * Idempotent: calling it twice for the same race has no further effect.
   */
  public async finishRace(raceId: string, timeoutTriggered: boolean, reason?: string): Promise<RaceRankingEntry[]> {
    const managed = this.getRaceById(raceId) || this.findPrivateRace(raceId);
    if (managed && (managed.status === "COMPLETED" || managed.status === "STOPPED" || managed.status === "CANCELLED" || managed.status === "ABANDONED")) {
      return [];
    }
    const isPublic = Boolean(this.currentPublicRace && this.currentPublicRace.id === raceId);
    const isStopped = reason === "organizer_stopped" || reason === "stopped";
    const isCancelled = reason === "cancelled" || reason === "aborted";
    if (managed) {
      managed.status = isStopped ? "STOPPED" : (isCancelled ? "CANCELLED" : "COMPLETED");
      managed.endedAt = new Date();
      delete managed.pauseEndsAt;
      this.clearActivePrivateRoomForRace(managed.id);
    }

    let ranking: RaceRankingEntry[] = [];

    // Sauvegarde d'équité : tout rameur actif à moins de 5m de la ligne d'arrivée au moment de la clôture
    // est promu automatiquement au statut "finished" avec la distance cible exacte.
    const targetDist = managed?.targetDistance || 2000;
    if (!isStopped && !isCancelled && targetDist > 0) {
      const snapThreshold = Math.max(0, targetDist - 5);
      const closeActivities = userStore.findActivitiesByRaceId(raceId).filter(
        (a: any) => ["in_progress", "waiting", "paused"].includes(a.status) && Number(a.netDistance || a.currentDistance || 0) >= snapThreshold
      );
      const raceStartMs = managed?.startAtServerMs || (managed?.startedAt ? managed.startedAt.getTime() : 0);
      const closeNowMs = Date.now();
      for (const a of closeActivities) {
        const pInfo = managed?.participants?.get(a.userId);
        const lastActiveMs = Math.max(
          Number(pInfo?.lastRowedAtMs || 0),
          Number(a.lastRowedAtMs || 0),
          Number(pInfo?.lastTelemetryAtMs || 0),
          Number(a.lastTelemetryAtMs || 0)
        );
        const anchoredMs =
          lastActiveMs > 0 && (raceStartMs <= 0 || lastActiveMs >= raceStartMs)
            ? Math.min(closeNowMs, lastActiveMs)
            : closeNowMs;
        const anchoredDate = new Date(anchoredMs);
        const anchoredElapsed =
          raceStartMs > 0
            ? Math.max(1, Math.round((anchoredMs - raceStartMs) / 1000))
            : Math.max(1, Number(a.elapsedTime || 1));
        a.status = "finished";
        a.netDistance = targetDist;
        a.currentDistance = targetDist;
        a.exactDistance = targetDist;
        a.progressPercent = 100;
        a.elapsedTime = anchoredElapsed;
        a.finishedAt = anchoredDate;
        try {
          await Activities.update(
            {
              status: "finished",
              netDistance: targetDist,
              currentDistance: targetDist,
              progressPercent: 100,
              elapsedTime: anchoredElapsed,
              finishedAt: anchoredDate,
            } as any,
            { where: { id: a.id } }
          );
        } catch {}
      }
    }

    userStore.updateActivitiesWhere(raceId, ["in_progress", "waiting", "paused"], { status: "out_of_time" });
    try {
      await Activities.update(
        { status: "out_of_time" },
        {
          where: {
            activityId: raceId,
            status: { [Op.in]: ["in_progress", "waiting", "paused"] }
          }
        }
      );
    } catch { /* ignore when DB offline */ }
    try {
      ranking = await this.finalizeRanking(raceId);
    } catch (err) {
      console.error(`[RaceManager] Unable to finalise race ${raceId}:`, err);
    }
    try {
      const dbStatus = isStopped ? "stopped" : (isCancelled ? "cancelled" : "finished");
      await Races.update({ status: dbStatus }, { where: { id: raceId } });
    } catch { /* ignore when DB offline */ }

    if (managed) {
      managed.finalRanking = ranking;
      if (managed.type === "PRIVATE_INVITE") {
        this.removePrivateRaceInternal(managed, managed.status);
      }
      if (managed.isPermanent && managed.permanentRoomId && this.onPermanentRaceFinished) {
        try {
          this.onPermanentRaceFinished(managed.permanentRoomId, managed.id, managed.status);
        } catch (cbErr) {
          console.error(`[RaceManager] onPermanentRaceFinished failed for ${managed.permanentRoomId}:`, cbErr);
        }
      }
    }

    let nextPublicRace: RaceState | null = null;
    if (isPublic) {
      if (this.isPublicRaceEnabled) {
        nextPublicRace = await this.initNextPublicRace();
      } else {
        this.currentPublicRace = null;
      }
    }

    socketGateway.broadcastRaceStatus(raceId, managed?.status || "COMPLETED", {
      reason: reason || (timeoutTriggered ? "timeout" : "completed"),
      pauseSeconds: 0,
      pauseEndsAt: undefined,
      ranking,
      isPublic,
      nextRaceId: nextPublicRace?.id,
      roomClosed: managed?.type === "PRIVATE_INVITE" ? true : undefined
    });

    return ranking;
  }

  /**
   * Create Private Room with Google Meet style invite code (e.g. krm-wzx-qpl) + Alphanumeric PIN (5 chars)
   */
  public createPrivateRace(options: {
    title: string;
    targetDistance: number;
    maxParticipants?: number;
    organizerCapacity?: number;
    maxDurationMinutes?: number;
    hostUserId: string;
    hostUserName?: string;
    startMode?: "manual" | "scheduled";
    scheduledStartTime?: Date | string;
    timezone?: string;
    countdownMinutes?: number;
    requireApproval?: boolean;
    botCount?: number;
    botMinPace?: number;
    botMaxPace?: number;
    botStartMode?: "countdown" | "first_stroke";
    isBotDuel?: boolean;
    isDuel1v1?: boolean;
    isSolo?: boolean;
    gameMode?: "solo" | "bot_duel" | "duel_1v1" | "multi";
    adminAsSpectator?: boolean;
    hostParticipates?: boolean;
    requiredLeague?: string;
    requiresSubscription?: boolean;
    scenery?: string;
    botCustomName?: string;
    coachMode?: "none" | "ghost" | "plan";
    coachPlanId?: string;
    coachPlanTitle?: string;
    coachSteps?: CoachSequenceStep[];
  }): RaceState {
    const code = this.generateUniqueMeetCode();
    const pin = this.generateUniquePinCode();
    const raceId = `PRIV_${code.replace(/-/g, "")}`;
    const now = new Date();

    const rawMode = String((options as any).mode || (options as any).type || options.gameMode || "").trim().toLowerCase();
    const isSolo = Boolean(
      options.isSolo ||
      rawMode === "solo"
    );
    const isBotDuel = !isSolo && Boolean(
      options.isBotDuel ||
      rawMode === "bot_duel" ||
      rawMode === "duel_bot" ||
      rawMode === "1v1_bot"
    );
    const isDuel1v1 = !isSolo && !isBotDuel && Boolean(options.isDuel1v1 || rawMode === "duel_1v1" || rawMode === "duel_player" || rawMode === "duel");
    const gameMode: "solo" | "bot_duel" | "duel_1v1" | "multi" = isSolo
      ? "solo"
      : isBotDuel
      ? "bot_duel"
      : isDuel1v1
      ? "duel_1v1"
      : "multi";

    let cleanTitle = String(
      options.title ||
      (isSolo ? "Entraînement Solo" : isBotDuel ? "Duel 1v1 contre un Bot" : isDuel1v1 ? "Duel 1v1 Joueur" : "Régate Privée")
    )
      .replace(/[\u0000-\u001F\u007F]/g, "")
      .trim()
      .slice(0, 64) || (isSolo ? "Entraînement Solo" : isBotDuel ? "Duel 1v1 contre un Bot" : "Régate Privée");

    const rawDist = Number(options.targetDistance);
    const maxDistLimit = isSolo || isBotDuel ? 10000 : 100000;
    const targetDistance = Number.isFinite(rawDist)
      ? Math.min(maxDistLimit, Math.max(100, Math.round(rawDist)))
      : (isSolo || isBotDuel ? 2000 : 2000);

    const rawMax = Number(options.maxParticipants);
    const maxParticipants = isSolo
      ? 1
      : isBotDuel || isDuel1v1
      ? 2
      : (Number.isFinite(rawMax) ? Math.min(100, Math.max(2, Math.round(rawMax))) : 8);

    const rawOrganizerCap = Number(options.organizerCapacity);
    const organizerCapacity = isSolo
      ? 1
      : isBotDuel || isDuel1v1
      ? 2
      : (Number.isFinite(rawOrganizerCap) && rawOrganizerCap > 0
          ? Math.min(100, Math.max(2, Math.round(rawOrganizerCap)))
          : undefined);

    const startMode: "manual" | "scheduled" = options.startMode === "scheduled" ? "scheduled" : "manual";
    let scheduledDate: Date | undefined;
    let autoStart = false;
    let lobbyEndsAt: Date;

    const targetTz = options.timezone || "Europe/Paris";
    if (isSolo || isBotDuel) {
      // Invariant métier : Solo et Duel contre Bot démarrent exclusivement au premier coup de rame (jamais de décompte).
      lobbyEndsAt = new Date(now.getTime() + 24 * 60 * 60 * 1000);
      autoStart = false;
    } else if (startMode === "scheduled" && options.scheduledStartTime) {
      scheduledDate = parseDateTimeInTimezone(options.scheduledStartTime, targetTz);
      if (Number.isFinite(scheduledDate.getTime()) && scheduledDate.getTime() > now.getTime()) {
        lobbyEndsAt = scheduledDate;
        autoStart = true;
      } else {
        lobbyEndsAt = new Date(now.getTime() + 10 * 60 * 1000); // 10 min par défaut
        autoStart = true;
      }
    } else {
      const rawCountdownMin = Number(options.countdownMinutes);
      const hasCountdown = Number.isFinite(rawCountdownMin) && rawCountdownMin > 0;
      if (hasCountdown) {
        const clampedCountdownMin = Math.min(180, rawCountdownMin);
        lobbyEndsAt = new Date(now.getTime() + clampedCountdownMin * 60 * 1000);
        autoStart = true;
      } else {
        // Mode manuel : L'organisateur donne le top départ quand il le décide
        lobbyEndsAt = new Date(now.getTime() + 24 * 60 * 60 * 1000);
        autoStart = false;
      }
    }

    const hostUserId = String(options.hostUserId || "anonymous").trim().slice(0, 64) || "anonymous";
    const hostUserName = options.hostUserName
      ? String(options.hostUserName).trim().slice(0, 64)
      : undefined;

    const isEmma = isEmmaAdminUser(hostUserId, hostUserName);
    const adminAsSpectator = isSolo || isBotDuel
      ? false
      : Boolean(options.adminAsSpectator !== undefined ? options.adminAsSpectator : isEmma);

    const requireApproval = (isSolo || isBotDuel || isDuel1v1 || adminAsSpectator)
      ? false
      : (options.requireApproval !== undefined ? Boolean(options.requireApproval) : true);
    const participants = new Map<string, PrivateParticipantInfo>();
    const pendingParticipants = new Map<string, PrivateParticipantInfo>();
    const rejectedParticipants = new Set<string>();

    const hostParticipates = isSolo || isBotDuel
      ? true
      : Boolean(options.hostParticipates !== undefined ? options.hostParticipates : !adminAsSpectator);
    if (!adminAsSpectator && hostParticipates && hostUserId && hostUserId !== "anonymous") {
      participants.set(hostUserId, {
        userId: hostUserId,
        userName: hostUserName || hostUserId,
        joinedAt: now,
        lane: 1,
        ready: false,
        pinValidated: false,
        connectionState: "PENDING_PIN"
      });
    }

    let botCount = isSolo ? 0 : isBotDuel ? 1 : Math.min(20, Math.max(0, Number(options.botCount) || 0));
    let botMinPace = Number.isFinite(Number(options.botMinPace)) ? Math.min(300, Math.max(60, Number(options.botMinPace))) : 165;
    let botMaxPace = Number.isFinite(Number(options.botMaxPace)) ? Math.min(300, Math.max(60, Number(options.botMaxPace))) : 120;
    let botCustomName = options.botCustomName;

    const coachMode: "none" | "ghost" | "plan" =
      isBotDuel && (options.coachMode === "ghost" || options.coachMode === "plan")
        ? options.coachMode
        : "none";
    const coachSteps = coachMode === "plan" && Array.isArray(options.coachSteps) ? options.coachSteps : undefined;

    if (isBotDuel) {
      if (coachMode === "ghost") {
        // Mode Fantôme : allure exacte du meilleur temps (PR) sans bridage 1:45–2:45
        botMaxPace = Math.min(300, Math.max(70, Math.round(Number(options.botMaxPace) || 135)));
        botMinPace = botMaxPace;
        botCustomName = options.botCustomName || "Fantôme PR";
        cleanTitle = `Duel Fantôme - ${botCustomName} (${targetDistance}m)`;
      } else if (coachMode === "plan" && coachSteps && coachSteps.length > 0) {
        botMaxPace = coachSteps[0].botPaceSec;
        botMinPace = botMaxPace;
        botCustomName = options.botCustomName || "Coach Bot";
        cleanTitle = `Coach - ${options.coachPlanTitle || "Entraînement"}`;
      } else {
        // Allure du bot : plage autorisée 1:45 (105 s) -> 2:45 (165 s) par 500m ; aléatoire si non fournie
        if (!options.botMaxPace || Number(options.botMaxPace) <= 0) {
          botMaxPace = Math.floor(Math.random() * (BOT_PACE_MAX - BOT_PACE_MIN + 1)) + BOT_PACE_MIN;
        }
        botMaxPace = Math.min(BOT_PACE_MAX, Math.max(BOT_PACE_MIN, Math.round(botMaxPace)));
        botMinPace = botMaxPace;
        let levelLabel = "Intermédiaire";
        if (botMaxPace <= 115) {
          levelLabel = "Expert";
        } else if (botMaxPace <= 135) {
          levelLabel = "Avancé";
        } else if (botMaxPace <= 150) {
          levelLabel = "Régulier";
        } else {
          levelLabel = "Loisir";
        }
        botCustomName = options.botCustomName || `Bot ${levelLabel}`;
        cleanTitle = `Duel 1v1 - ${botCustomName} (${targetDistance}m)`;
      }
    } else if (isSolo) {
      botCount = 0;
      cleanTitle = `Solo - Entraînement (${targetDistance}m)`;
    }

    const privateRace: RaceState = {
      id: raceId,
      code,
      title: cleanTitle,
      type: "PRIVATE_INVITE",
      status: "LOBBY",
      targetDistance,
      maxParticipants,
      maxDurationMinutes: options.maxDurationMinutes || this.adminPrivateRaceConfig?.maxDurationMinutes || 55,
      lobbyEndsAt,
      pinCode: pin,
      hostUserId,
      originalHostUserId: hostUserId,
      botDuelSeatClaimed: false,
      hostUserName,
      startMode,
      scheduledStartTime: scheduledDate,
      timezone: targetTz,
      botCount,
      botMinPace,
      botMaxPace,
      botStartMode: (isBotDuel || isSolo) ? "first_stroke" : "countdown",
      autoStart,
      hasBots: botCount > 0,
      isBotDuel,
      isDuel1v1,
      isSolo,
      gameMode,
      adminAsSpectator,
      hostParticipates,
      requiredLeague: options.requiredLeague,
      requiresSubscription: options.requiresSubscription,
      scenery: normalizeScenery(options.scenery),
      organizerCapacity,
      totalParticipants: participants.size,
      createdAt: now,
      requireApproval,
      participants,
      pendingParticipants,
      invitedUsers: new Map(),
      rejectedParticipants,
      coachMode,
      coachPlanId: options.coachPlanId,
      coachPlanTitle: options.coachPlanTitle,
      coachSteps,
      coachRuntime: coachMode === "plan" ? {
        currentStepIndex: 0,
        stepStartedAtMs: 0,
        stepStartStrokes: 0,
        botExactDist: 0,
        lastTickMs: 0,
        finished: false,
      } : undefined,
      coachLiveState: coachMode === "plan" && coachSteps && coachSteps.length > 0 ? {
        mode: "plan",
        planId: options.coachPlanId,
        planTitle: options.coachPlanTitle,
        stepIndex: 0,
        totalSteps: coachSteps.length,
        phaseType: coachSteps[0].phaseType,
        blockIndex: coachSteps[0].blockIndex,
        blockTotal: coachSteps[0].blockTotal,
        repIndex: coachSteps[0].repIndex,
        repTotal: coachSteps[0].repTotal,
        criterion: coachSteps[0].criterion,
        targetValue: coachSteps[0].targetValue,
        remainingValue: coachSteps[0].targetValue,
        targetPowerW: coachSteps[0].targetPowerW,
        targetSpm: coachSteps[0].targetSpm,
        targetHrBpm: coachSteps[0].targetHrBpm,
        targetPaceSec: coachSteps[0].targetPaceSec,
        botPaceSec: coachSteps[0].botPaceSec,
        nextPhase: coachSteps.length > 1 ? {
          phaseType: coachSteps[1].phaseType,
          criterion: coachSteps[1].criterion,
          targetValue: coachSteps[1].targetValue,
          repIndex: coachSteps[1].repIndex,
          repTotal: coachSteps[1].repTotal,
          targetPowerW: coachSteps[1].targetPowerW,
          targetSpm: coachSteps[1].targetSpm,
          targetHrBpm: coachSteps[1].targetHrBpm,
          targetPaceSec: coachSteps[1].targetPaceSec,
        } : null,
      } : coachMode === "ghost" ? {
        mode: "ghost",
        stepIndex: 0,
        totalSteps: 1,
        phaseType: "work",
        blockIndex: 1,
        blockTotal: 1,
        repIndex: 1,
        repTotal: 1,
        criterion: "duration",
        targetValue: 0,
        remainingValue: 0,
        targetPowerW: null,
        targetSpm: null,
        targetHrBpm: null,
        targetPaceSec: botMaxPace,
        botPaceSec: botMaxPace,
        nextPhase: null,
      } : undefined
    };

    this.privateRaces.set(code, privateRace);
    this.privateRacesById.set(raceId, privateRace);
    this.pinToRaceMap.set(pin.toUpperCase(), { raceId, lane: 1 });

    // Persistance dans la base SQL pour comptabilisation exacte des quotas hebdomadaires
    const maxDurationMinutes = options.maxDurationMinutes || this.adminPrivateRaceConfig?.maxDurationMinutes || 55;
    Races.create({
      id: raceId,
      title: cleanTitle,
      targetDistance,
      startTime: scheduledDate || now,
      intervalMinutes: 0,
      maxDurationMinutes,
      status: "waiting",
      totalParticipants: participants.size,
      hasBots: botCount > 0,
      hostUserId: options.hostUserId || undefined,
    }).catch((err: any) => {
      // Ignorer silencieusement si la DB n'est pas encore connectée ou en mode mémoire fallback
    });

    if (botCount > 0) {
      this.ensureSalonBots(raceId, botCount, botMaxPace, targetDistance, botCustomName, botMinPace).catch(() => {});
    }

    return privateRace;
  }

  /**
   * Reconstitue en mémoire vive (RAM) un salon de duel 1v1 à partir d'un défi persisté en base SQL.
   * Conserve à l'identique l'identifiant (PRIV_...), le code Meet (krm-wzx-qpl) et le code PIN montre Garmin.
   */
  public restoreDuelRaceFromChallenge(challenge: {
    id: string;
    roomId?: string;
    roomCode?: string;
    roomPin?: string;
    slotStart: Date | string;
    slotEnd: Date | string;
    targetDistance: number;
    title?: string;
    scenery?: string;
    challengerUserId: string;
    challengerName?: string;
    challengerLogin?: string;
    status: string;
    timezone?: string;
  }): RaceState | null {
    if (!challenge.roomId || !challenge.roomCode) return null;

    // Déjà présent en mémoire
    if (this.privateRacesById.has(challenge.roomId)) {
      return this.privateRacesById.get(challenge.roomId)!;
    }
    const normalizedCode = RaceManager.normalizeMeetCode(challenge.roomCode);
    if (normalizedCode && this.privateRaces.has(normalizedCode)) {
      return this.privateRaces.get(normalizedCode)!;
    }
    if (this.privateRaces.has(challenge.roomCode)) {
      return this.privateRaces.get(challenge.roomCode)!;
    }

    const now = new Date();
    const scheduledStart = new Date(challenge.slotStart);
    const scheduledEnd = new Date(challenge.slotEnd);

    // Si le créneau est dépassé ou que le duel est déjà clos/refusé/annulé, ne pas réhydrater
    if (
      (Number.isFinite(scheduledEnd.getTime()) && scheduledEnd.getTime() <= now.getTime()) ||
      !["PENDING", "ACCEPTED"].includes(challenge.status)
    ) {
      return null;
    }

    const participants = new Map<string, PrivateParticipantInfo>();
    const pin = (challenge.roomPin || this.generateUniquePinCode()).toUpperCase();

    const restoredRace: RaceState = {
      id: challenge.roomId,
      code: challenge.roomCode,
      pinCode: pin,
      type: "PRIVATE_INVITE",
      status: "LOBBY",
      startMode: "scheduled",
      scheduledStartTime: scheduledStart,
      lobbyEndsAt: scheduledStart,
      autoStart: true,
      startedAt: undefined,
      endedAt: undefined,
      title: challenge.title || `Duel 1v1`,
      targetDistance: challenge.targetDistance || 2000,
      scenery: normalizeScenery(challenge.scenery),
      maxParticipants: 2,
      maxDurationMinutes: 55,
      hostUserId: challenge.challengerUserId,
      originalHostUserId: challenge.challengerUserId,
      hostUserName: challenge.challengerName || challenge.challengerLogin,
      isSolo: false,
      isBotDuel: false,
      isDuel1v1: true,
      gameMode: "duel_1v1",
      hostParticipates: true,
      totalParticipants: 0,
      createdAt: now,
      requireApproval: false,
      participants,
      pendingParticipants: new Map(),
      invitedUsers: new Map(),
      rejectedParticipants: new Set(),
    };

    this.privateRaces.set(challenge.roomCode, restoredRace);
    if (normalizedCode) {
      this.privateRaces.set(normalizedCode, restoredRace);
    }
    this.privateRacesById.set(challenge.roomId, restoredRace);
    this.pinToRaceMap.set(pin, { raceId: challenge.roomId, lane: 1 });

    return restoredRace;
  }

  private async ensureSalonBots(
    raceId: string,
    botCount: number,
    botMaxPace: number,
    targetDistance: number,
    customName?: string,
    botMinPace?: number
  ): Promise<void> {
    const names = [
      "Bot Challenger", "Bot Pacer", "Bot Tempo", "Bot Shadow",
      "Bot Swift", "Bot Titan", "Bot Veloce", "Bot Atlas", "Bot Orion", "Bot Phoenix",
      "Bot Lynx", "Bot Neptune", "Bot Zephyr", "Bot Sirius", "Bot Pulsar"
    ];
    const race = this.getRaceById(raceId) || this.findPrivateRace(raceId);
    if (race && !race.participants) {
      race.participants = new Map();
    }

    const minP = Math.min(Number(botMinPace) || 165, Number(botMaxPace) || 105);
    const maxP = Math.max(Number(botMinPace) || 165, Number(botMaxPace) || 105);

    for (let i = 0; i < botCount; i++) {
      const botId = `bot_salon_${i + 1}`;
      const compositeId = `${raceId}_${botId}`;
      const name = customName && botCount === 1 ? customName : (customName ? `${customName} ${i + 1}` : names[i % names.length]);

      let botPace: number;
      if (race?.isBotDuel || (botCount === 1 && !botMinPace)) {
        botPace = botMaxPace && botMaxPace > 0 ? Math.max(BOT_PACE_MIN, Math.min(BOT_PACE_MAX, botMaxPace)) : generateRealisticBotPace();
      } else {
        // Tirage aléatoire uniforme au sein de la plage [minP, maxP] définie par l'organisateur
        botPace = Math.floor(minP + Math.random() * (maxP - minP + 1));
      }
      const { power, spm, speedMs } = calculateBotPhysics(botPace);

      let assignedBotLane = race?.isBotDuel ? 2 : 1;
      if (race && race.participants) {
        if (race.participants.has(botId)) {
          assignedBotLane = race.participants.get(botId)!.lane || (race.isBotDuel ? 2 : 1);
        } else {
          const usedLanes = new Set<number>();
          if (race.isBotDuel) {
            usedLanes.add(1); // Couloir 1 réservé pour l'utilisateur humain
          }
          for (const p of race.participants.values()) {
            if (p.lane && p.lane > 0) usedLanes.add(p.lane);
          }
          while (usedLanes.has(assignedBotLane)) {
            assignedBotLane++;
          }
          race.participants.set(botId, {
            userId: botId,
            userName: name,
            joinedAt: new Date(),
            lane: assignedBotLane,
            ready: true,
            connectionState: "READY"
          });
        }
      }

      const botDefaults = {
        id: compositeId,
        activityId: raceId,
        userId: botId,
        userName: name,
        lane: assignedBotLane,
        isBot: true,
        raceMode: "race",
        targetDistance,
        status: "waiting",
        initialDistance: 0,
        currentDistance: 0,
        netDistance: 0,
        progressPercent: 0,
        lastStrokeRate: spm,
        lastStrokeCount: 0,
        lastHeartRate: 155,
        lastResistance: 4,
        totalStrokes: 0,
        totalEnergy: 0,
        lastPower: power,
        lastPace: botPace,
        avgPower: power,
        avgPace: botPace,
        avgStrokeRate: spm,
        elapsedTime: 0,
        avgSpeedKmh: Number((speedMs * 3.6).toFixed(1)),
      };
      userStore.recordActivity(botDefaults);
      Activities.upsert(botDefaults as any).catch(() => {});
    }
  }

  /**
   * Permet à l'organisateur de modifier le nombre et les allures des bots dans un salon privé
   */
  public async updateSalonBots(
    raceId: string,
    botCount: number,
    botMinPace?: number,
    botMaxPace?: number
  ): Promise<RaceState | null> {
    const race = this.getRaceById(raceId) || this.findPrivateRace(raceId);
    if (!race) return null;
    if (race.status === "RUNNING" || race.status === "COUNTDOWN") {
      return null;
    }

    const clampedCount = Math.max(0, Math.min(20, Math.floor(Number(botCount) || 0)));
    race.botCount = clampedCount;
    race.hasBots = clampedCount > 0;
    if (botMinPace !== undefined) race.botMinPace = botMinPace;
    if (botMaxPace !== undefined) race.botMaxPace = botMaxPace;

    // Supprimer les bots existants du salon
    if (race.participants) {
      for (const [pId, p] of Array.from(race.participants.entries())) {
        if (pId.startsWith("bot_") || (p as any).isBot) {
          race.participants.delete(pId);
          userStore.deleteActivityById(`${race.id}_${pId}`);
        }
      }
    }

    try {
      await Activities.destroy({
        where: {
          activityId: race.id,
          isBot: true
        }
      });
    } catch {}

    if (clampedCount > 0) {
      await this.ensureSalonBots(
        race.id,
        clampedCount,
        race.botMaxPace || 120,
        race.targetDistance || 2000,
        undefined,
        race.botMinPace
      );
    }

    // Recalculer le total des participants
    race.totalParticipants = race.participants ? race.participants.size : 1;

    try {
      await Races.update(
        { hasBots: race.hasBots, totalParticipants: race.totalParticipants },
        { where: { id: race.id } }
      );
    } catch {}

    socketGateway.broadcastPrivateRoomUpdate(race.id, race);
    return race;
  }

  public getRaceByPin(pin: string): { raceId: string; lane: number; race?: RaceState } | null {
    if (!pin) return null;
    const cleanPin = String(pin).trim().toUpperCase();
    const matched = this.pinToRaceMap.get(cleanPin);
    if (!matched) return null;
    const race = this.getRaceById(matched.raceId) || this.findPrivateRace(matched.raceId) || undefined;
    let assignedLane = matched.lane || 1;
    if (race && race.participants) {
      const usedLanes = new Set<number>();
      for (const p of race.participants.values()) {
        if (p.lane && p.connectionState !== "PENDING_PIN" && p.pinValidated !== false) {
          usedLanes.add(p.lane);
        }
      }
      while (usedLanes.has(assignedLane)) {
        assignedLane++;
      }
    }
    return { ...matched, lane: assignedLane, race };
  }

  public getCurrentPublicRace(): RaceState | null {
    return this.currentPublicRace;
  }

  public isRacerActive(userId: string): boolean {
    if (!userId) return false;
    const pub = this.getCurrentPublicRace();
    if (pub && pub.participants && pub.participants.has(userId)) return true;
    for (const priv of this.privateRacesById.values()) {
      if (priv.status === "RUNNING" || priv.status === "LOBBY") {
        if (priv.participants && priv.participants.has(userId)) return true;
        if (priv.hostUserId === userId) return true;
      }
    }
    return false;
  }

  public getRaceById(raceId: string): RaceState | null {
    if (!raceId) return null;
    if (this.currentPublicRace && this.currentPublicRace.id === raceId) {
      return this.currentPublicRace;
    }
    return this.privateRacesById.get(raceId) || null;
  }

  public getPrivateRaceByCode(code: string): RaceState | null {
    const normalized = RaceManager.normalizeMeetCode(code);
    if (normalized && this.privateRaces.has(normalized)) {
      return this.privateRaces.get(normalized)!;
    }
    return this.privateRaces.get(code) || null;
  }

  /**
   * Resolves a private salon by Meet code (with or without dashes, case-insensitive), raceId (PRIV_...), or Alphanumeric PIN
   */
  public findPrivateRace(identifier: string): RaceState | null {
    if (!identifier || typeof identifier !== "string") return null;
    const trimmed = identifier.trim();
    if (!trimmed) return null;

    // 1. Direct or normalized Meet code
    const byCode = this.getPrivateRaceByCode(trimmed);
    if (byCode && byCode.status !== "ABANDONED") return byCode;

    // 2. Direct raceId (PRIV_...)
    const byId = this.privateRacesById.get(trimmed);
    if (byId && byId.status !== "ABANDONED") return byId;

    // 3. Alphanumeric PIN (4 to 8 characters, case-insensitive) or Guest Boarding Ticket
    if (/^[a-zA-Z0-9]{4,8}$/.test(trimmed)) {
      const upper = trimmed.toUpperCase();
      const ticketHit = this.guestTicketsByPin.get(upper);
      if (ticketHit && ticketHit.expiresAt.getTime() > Date.now()) {
        const priv = this.privateRacesById.get(ticketHit.roomId);
        if (priv && priv.status !== "ABANDONED") return priv;
      }
      const pinHit = this.pinToRaceMap.get(upper);
      if (pinHit) {
        const priv = this.privateRacesById.get(pinHit.raceId);
        if (priv && priv.status !== "ABANDONED") return priv;
      }
    }

    return null;
  }

  public listPrivateRaces(hostUserId?: string, knownCodes?: string[]): RaceState[] {
    const cleanHost = hostUserId ? hostUserId.trim() : "";
    const normalizedCodes = new Set<string>();
    if (Array.isArray(knownCodes)) {
      for (const c of knownCodes) {
        const norm = RaceManager.normalizeMeetCode(c);
        if (norm) normalizedCodes.add(norm);
      }
    }

    if (!cleanHost && normalizedCodes.size === 0) {
      return [];
    }

    const matches: RaceState[] = [];
    for (const race of this.privateRacesById.values()) {
      if (race.status === "ABANDONED") continue;
      const isHostMatch = Boolean(
        cleanHost && (race.hostUserId === cleanHost || race.originalHostUserId === cleanHost)
      );
      const isCodeMatch = Boolean(race.code && normalizedCodes.has(race.code));
      if (isHostMatch || isCodeMatch) {
        matches.push(race);
      }
    }

    return matches.sort((a, b) => {
      const ta = a.createdAt ? a.createdAt.getTime() : 0;
      const tb = b.createdAt ? b.createdAt.getTime() : 0;
      return tb - ta;
    });
  }

  /**
   * Attache un joueur invité (compte existant) au salon privé de manière idempotente.
   * Ne crée pas de doublon s'il est déjà hôte, participant actif ou déjà invité.
   */
  public addInvitedUserToRace(
    race: RaceState,
    user: { id: string; login?: string | null; email?: string | null; name?: string | null }
  ): boolean {
    if (!race || !user || !user.id) return false;
    const cleanId = String(user.id).trim();
    const cleanLogin = user.login ? String(user.login).trim() : "";
    const cleanEmail = user.email ? String(user.email).trim().toLowerCase() : "";
    const candidateIds = new Set(
      [cleanId, cleanLogin, cleanEmail].filter(Boolean).map((v) => v.toLowerCase())
    );
    if (candidateIds.size === 0) return false;

    const hostIdLower = String(race.hostUserId || "").trim().toLowerCase();
    const origHostIdLower = String(race.originalHostUserId || "").trim().toLowerCase();
    if ((hostIdLower && candidateIds.has(hostIdLower)) || (origHostIdLower && candidateIds.has(origHostIdLower))) {
      return false;
    }

    if (race.participants) {
      for (const [pKey, p] of race.participants.entries()) {
        if (p.hasLeft) continue;
        if (
          candidateIds.has(pKey.trim().toLowerCase()) ||
          (p.userId && candidateIds.has(String(p.userId).trim().toLowerCase()))
        ) {
          return false;
        }
      }
    }

    if (!race.invitedUsers) {
      race.invitedUsers = new Map();
    }

    if (this.isUserInvitedToRace(race, Array.from(candidateIds))) {
      return false;
    }

    const mapKey = cleanId.toLowerCase();
    race.invitedUsers.set(mapKey, {
      userId: cleanId,
      login: cleanLogin || undefined,
      email: cleanEmail || undefined,
      userName: user.name ? String(user.name).trim() : undefined,
      invitedAt: new Date(),
    });
    return true;
  }

  public isUserInvitedToRace(race: RaceState, userIds: string[]): boolean {
    if (!race?.invitedUsers || race.invitedUsers.size === 0) return false;
    const cleanIds = new Set(
      userIds.map((v) => String(v || "").trim().toLowerCase()).filter(Boolean)
    );
    if (cleanIds.size === 0) return false;

    for (const [invKey, inv] of race.invitedUsers.entries()) {
      if (cleanIds.has(invKey.trim().toLowerCase())) return true;
      if (inv.userId && cleanIds.has(inv.userId.trim().toLowerCase())) return true;
      if (inv.login && cleanIds.has(inv.login.trim().toLowerCase())) return true;
      if (inv.email && cleanIds.has(inv.email.trim().toLowerCase())) return true;
    }
    return false;
  }

  public removeInvitedUserFromRace(race: RaceState, userIds: string[]): boolean {
    if (!race?.invitedUsers || race.invitedUsers.size === 0) return false;
    const cleanIds = new Set(
      userIds.map((v) => String(v || "").trim().toLowerCase()).filter(Boolean)
    );
    if (cleanIds.size === 0) return false;

    let removed = false;
    for (const [invKey, inv] of Array.from(race.invitedUsers.entries())) {
      const matches =
        cleanIds.has(invKey.trim().toLowerCase()) ||
        (inv.userId && cleanIds.has(inv.userId.trim().toLowerCase())) ||
        (inv.login && cleanIds.has(inv.login.trim().toLowerCase())) ||
        (inv.email && cleanIds.has(inv.email.trim().toLowerCase()));
      if (matches) {
        race.invitedUsers.delete(invKey);
        removed = true;
      }
    }
    return removed;
  }

  public listPrivateRacesForUsers(
    userIds: string[],
    knownCodes?: string[],
    options?: { activeOnly?: boolean }
  ): Array<{ race: RaceState; role: "host" | "participant" | "pending" | "invited" }> {
    const cleanIds = new Set<string>(
      userIds.map((id) => String(id || "").trim().toLowerCase()).filter(Boolean)
    );
    const normalizedCodes = new Set<string>();
    if (Array.isArray(knownCodes)) {
      for (const c of knownCodes) {
        const norm = RaceManager.normalizeMeetCode(c);
        if (norm) normalizedCodes.add(norm);
      }
    }

    if (cleanIds.size === 0 && normalizedCodes.size === 0) {
      return [];
    }

    const activeOnly = Boolean(options?.activeOnly);
    const matches: Array<{ race: RaceState; role: "host" | "participant" | "pending" | "invited" }> = [];

    for (const race of this.privateRacesById.values()) {
      if (race.status === "ABANDONED") continue;
      if (
        activeOnly &&
        (race.status === "COMPLETED" || race.status === "STOPPED" || race.status === "CANCELLED")
      ) {
        continue;
      }

      let role: "host" | "participant" | "pending" | "invited" | null = null;

      if (
        !race.hostHasLeft &&
        ((race.hostUserId && cleanIds.has(race.hostUserId.trim().toLowerCase())) ||
          (race.originalHostUserId && cleanIds.has(race.originalHostUserId.trim().toLowerCase())))
      ) {
        role = "host";
      }

      if (!role && race.participants) {
        for (const [pKey, p] of race.participants.entries()) {
          if (p.hasLeft) continue;
          const kLower = pKey.trim().toLowerCase();
          const uLower = String(p.userId || "").trim().toLowerCase();
          if (cleanIds.has(kLower) || (uLower && cleanIds.has(uLower))) {
            role = "participant";
            break;
          }
        }
      }

      if (!role && race.pendingParticipants) {
        for (const [pKey, p] of race.pendingParticipants.entries()) {
          const kLower = pKey.trim().toLowerCase();
          const uLower = String(p.userId || "").trim().toLowerCase();
          if (cleanIds.has(kLower) || (uLower && cleanIds.has(uLower))) {
            role = "pending";
            break;
          }
        }
      }

      if (!role && this.isUserInvitedToRace(race, Array.from(cleanIds))) {
        role = "invited";
      }

      if (!role && race.code && normalizedCodes.has(race.code)) {
        role = "participant";
      }

      if (role) {
        matches.push({ race, role });
      }
    }

    return matches.sort((a, b) => {
      const ta = a.race.createdAt ? a.race.createdAt.getTime() : 0;
      const tb = b.race.createdAt ? b.race.createdAt.getTime() : 0;
      return tb - ta;
    });
  }

  public getAllActivePrivateRaces(): RaceState[] {
    const list: RaceState[] = [];
    for (const race of this.privateRacesById.values()) {
      if (race.status === "ABANDONED" || race.status === "CANCELLED") continue;
      list.push(race);
    }
    return list.sort((a, b) => {
      const ta = a.createdAt ? a.createdAt.getTime() : 0;
      const tb = b.createdAt ? b.createdAt.getTime() : 0;
      return tb - ta;
    });
  }

  public purgeInactivePrivateRaces(maxAgeMinutes: number = 60): number {
    const now = Date.now();
    let purged = 0;
    for (const race of Array.from(this.privateRacesById.values())) {
      const ageMs = race.createdAt ? now - race.createdAt.getTime() : 0;
      const humanCount = race.participants ? Array.from(race.participants.values()).filter(p => !p.userId.startsWith("bot_")).length : 0;
      
      // Si la course est abandonnée, terminée, ou en LOBBY depuis plus de maxAgeMinutes avec 0 participant actif
      if (
        race.status === "ABANDONED" ||
        race.status === "CANCELLED" ||
        race.status === "COMPLETED" ||
        (race.status === "LOBBY" && (ageMs > maxAgeMinutes * 60 * 1000 || humanCount === 0 && ageMs > 15 * 60 * 1000))
      ) {
        this.removePrivateRaceInternal(race);
        purged++;
      }
    }
    return purged;
  }

  /**
   * Purge les salons privés obsolètes (terminaux ou programmés dépassés > 2h)
   * associés à un utilisateur (hôte ou participant/invité). Idempotent.
   */
  public cleanupObsoletePrivateRacesForUser(
    userIds: string[],
    knownCodes?: string[],
    now: Date = new Date()
  ): { closedRoomIds: string[]; leftRoomIds: string[] } {
    const matches = this.listPrivateRacesForUsers(userIds, knownCodes, { activeOnly: false });
    const nowMs = now.getTime();
    const cleanIds = new Set<string>(
      userIds.map((id) => String(id || "").trim().toLowerCase()).filter(Boolean)
    );

    const closedRoomIds: string[] = [];
    const leftRoomIds: string[] = [];

    for (const { race, role } of matches) {
      if (!isPrivateRoomObsolete(race, nowMs)) {
        continue;
      }

      if (role === "host") {
        this.closePrivateRace(race.id, race.hostUserId || userIds[0], true);
        closedRoomIds.push(race.id);
        continue;
      }

      // Utilisateur invité / participant / en attente : le retirer du salon obsolète
      if (race.participants) {
        for (const [pKey, p] of Array.from(race.participants.entries())) {
          const kLower = pKey.trim().toLowerCase();
          const uLower = String(p.userId || "").trim().toLowerCase();
          if (cleanIds.has(kLower) || (uLower && cleanIds.has(uLower))) {
            race.participants.delete(pKey);
          }
        }
      }
      if (race.pendingParticipants) {
        for (const [pKey, p] of Array.from(race.pendingParticipants.entries())) {
          const kLower = pKey.trim().toLowerCase();
          const uLower = String(p.userId || "").trim().toLowerCase();
          if (cleanIds.has(kLower) || (uLower && cleanIds.has(uLower))) {
            race.pendingParticipants.delete(pKey);
          }
        }
      }
      this.removeInvitedUserFromRace(race, userIds);
      for (const uid of cleanIds) {
        if (this.activePrivateRoomsByUserId.get(uid)?.roomId === race.id) {
          this.activePrivateRoomsByUserId.delete(uid);
        }
      }

      const remainingHumans = race.participants
        ? Array.from(race.participants.values()).filter((p) => !p.hasLeft && !p.userId.startsWith("bot_")).length
        : 0;
      if (remainingHumans === 0) {
        this.removePrivateRaceInternal(race);
        closedRoomIds.push(race.id);
      } else {
        leftRoomIds.push(race.id);
      }
    }

    return { closedRoomIds, leftRoomIds };
  }

  /**
   * Trouve la course privée ou le duel actif pour un utilisateur ou sa montre (deviceToken).
   * Renvoie :
   * 1. Une course en cours (RUNNING ou COUNTDOWN) où l'utilisateur n'a pas abandonné ni quitté.
   * 2. Une course programmée imminente (départ <= 15 min ou déjà ouverte) où l'utilisateur est présent (hôte ou inscrit).
   *    Si plusieurs courses sont éligibles, priorité au départ le plus proche chronologiquement.
   * 3. Une course ouverte (LOBBY).
   * 4. Une course terminée (COMPLETED) tant que le joueur n'a pas quitté le salon (hasLeft !== true) et n'a pas abandonné.
   */
  public findActiveRaceForUser(userId?: string, deviceToken?: string): RaceState | null {
    const cleanUserId = userId ? String(userId).trim() : "";
    const cleanToken = deviceToken ? String(deviceToken).trim() : "";
    if (!cleanUserId && !cleanToken) return null;

    // Tentative de restauration d'un duel imminent non encore en RAM
    if (cleanUserId) {
      try {
        const duelSvc = require("./duel.service").default;
        if (duelSvc && typeof duelSvc.getUpcomingChallengesForUser === "function") {
          const upcomingChallenges = duelSvc.getUpcomingChallengesForUser(cleanUserId);
          const nowMs = Date.now();
          for (const ch of upcomingChallenges) {
            if (ch.roomId && !this.privateRacesById.has(ch.roomId)) {
              const startMs = new Date(ch.slotStart).getTime();
              const endMs = new Date(ch.slotEnd).getTime();
              if (Number.isFinite(startMs) && Number.isFinite(endMs) && nowMs <= endMs) {
                const diffMs = startMs - nowMs;
                if (diffMs <= 15 * 60 * 1000) {
                  this.restoreDuelRaceFromChallenge(ch);
                }
              }
            }
          }
        }
      } catch {}
    }

    const races = Array.from(this.privateRacesById.values());
    const nowMs = Date.now();

    // Catégories de courses
    const pinClaimedRunningRaces: { race: RaceState; pinClaimedMs: number }[] = [];
    const pinClaimedLobbyOrScheduledRaces: { race: RaceState; pinClaimedMs: number; isScheduledSoon: boolean; scheduledMs: number }[] = [];
    const runningRaces: RaceState[] = [];
    const scheduledUpcomingRaces: { race: RaceState; scheduledMs: number }[] = [];
    const openLobbyRaces: RaceState[] = [];
    const completedRaces: RaceState[] = [];

    for (let i = races.length - 1; i >= 0; i--) {
      const race = races[i];
      if (
        race.status === "STOPPED" ||
        race.status === "CANCELLED" ||
        race.status === "ABANDONED"
      ) {
        continue;
      }

      // Recherche du participant associé à cet utilisateur ou token
      let participant: PrivateParticipantInfo | null = null;
      if (race.participants) {
        for (const [pUserId, p] of race.participants.entries()) {
          if (cleanUserId && (pUserId.toLowerCase() === cleanUserId.toLowerCase() || p.userId.toLowerCase() === cleanUserId.toLowerCase())) {
            participant = p;
            break;
          }
          if (cleanToken && p.deviceToken === cleanToken) {
            participant = p;
            break;
          }
        }
      }

      if (!participant && race.pendingParticipants) {
        for (const [pUserId, p] of race.pendingParticipants.entries()) {
          if (cleanUserId && (pUserId.toLowerCase() === cleanUserId.toLowerCase() || p.userId.toLowerCase() === cleanUserId.toLowerCase())) {
            participant = p;
            break;
          }
          if (cleanToken && p.deviceToken === cleanToken) {
            participant = p;
            break;
          }
        }
      }

      const isHost = Boolean(
        cleanUserId &&
        ((race.hostUserId && race.hostUserId.toLowerCase() === cleanUserId.toLowerCase()) ||
          (race.originalHostUserId && race.originalHostUserId.toLowerCase() === cleanUserId.toLowerCase()))
      );

      if (!participant && !isHost) {
        continue;
      }

      // Si le participant ou l'hôte a déjà quitté ou abandonné
      if (participant) {
        if (participant.hasLeft === true || participant.status === "abandoned") {
          continue;
        }
      } else if (isHost) {
        if (race.hostHasLeft === true) {
          continue;
        }
      }

      const hasValidatedPin = Boolean(
        participant &&
        participant.pinValidated === true &&
        participant.connectionState !== "PENDING_PIN"
      );
      const pinClaimedMs = participant?.pinClaimedAt
        ? new Date(participant.pinClaimedAt).getTime()
        : 0;

      // 1. Course en direct
      if (race.status === "RUNNING" || race.status === "COUNTDOWN") {
        if (hasValidatedPin) {
          pinClaimedRunningRaces.push({ race, pinClaimedMs });
        } else {
          runningRaces.push(race);
        }
        continue;
      }

      // 2. Course où le joueur a saisi le code PIN sur sa montre (LOBBY ou programmée) : prioritaire comme course par défaut
      if (hasValidatedPin && race.status === "LOBBY") {
        const scheduledMs = (race.startMode === "scheduled" && race.scheduledStartTime)
          ? new Date(race.scheduledStartTime).getTime()
          : 0;
        const diffMs = scheduledMs > 0 ? scheduledMs - nowMs : Infinity;
        const isScheduledSoon = scheduledMs > 0 && diffMs >= -15 * 60 * 1000 && diffMs <= 15 * 60 * 1000;
        pinClaimedLobbyOrScheduledRaces.push({ race, pinClaimedMs, isScheduledSoon, scheduledMs });
        continue;
      }

      // 3. Course programmée (startMode === 'scheduled')
      if (race.startMode === "scheduled" && race.scheduledStartTime) {
        const scheduledMs = new Date(race.scheduledStartTime).getTime();
        const diffMs = scheduledMs - nowMs;

        if (race.status === "COMPLETED") {
          completedRaces.push(race);
        } else if (diffMs >= -15 * 60 * 1000 && diffMs <= 15 * 60 * 1000) {
          // Imminente (dans <= 15 min ou jusqu'à 15 min après l'heure si encore en LOBBY)
          scheduledUpcomingRaces.push({ race, scheduledMs });
        }
        continue;
      }

      // 4. Course terminée
      if (race.status === "COMPLETED") {
        completedRaces.push(race);
        continue;
      }

      // 5. Salon ouvert (LOBBY)
      if (race.status === "LOBBY") {
        openLobbyRaces.push(race);
        continue;
      }
    }

    // Priorité 1 : Course en direct avec code PIN validé (la plus récemment rejointe par PIN d'abord)
    if (pinClaimedRunningRaces.length > 0) {
      pinClaimedRunningRaces.sort((a, b) => b.pinClaimedMs - a.pinClaimedMs);
      return pinClaimedRunningRaces[0].race;
    }

    // Priorité 1b : Course en direct standard
    if (runningRaces.length > 0) {
      return runningRaces[0];
    }

    // Priorité 2 : Course dont le code PIN a été saisi sur la montre (si plusieurs programmées imminentes, la plus proche ; sinon la dernière saisie par PIN)
    if (pinClaimedLobbyOrScheduledRaces.length > 0) {
      pinClaimedLobbyOrScheduledRaces.sort((a, b) => {
        if (b.pinClaimedMs !== a.pinClaimedMs) {
          return b.pinClaimedMs - a.pinClaimedMs;
        }
        if (a.isScheduledSoon && b.isScheduledSoon) {
          return Math.abs(a.scheduledMs - nowMs) - Math.abs(b.scheduledMs - nowMs);
        }
        if (a.isScheduledSoon !== b.isScheduledSoon) {
          return a.isScheduledSoon ? -1 : 1;
        }
        return 0;
      });
      return pinClaimedLobbyOrScheduledRaces[0].race;
    }

    // Priorité 3 : Course programmée imminente (triée par heure de départ la plus proche de maintenant)
    if (scheduledUpcomingRaces.length > 0) {
      scheduledUpcomingRaces.sort((a, b) => Math.abs(a.scheduledMs - nowMs) - Math.abs(b.scheduledMs - nowMs));
      return scheduledUpcomingRaces[0].race;
    }

    // Priorité 4 : Salon ouvert (LOBBY)
    if (openLobbyRaces.length > 0) {
      return openLobbyRaces[0];
    }

    // Priorité 5 : Course terminée non quittée
    if (completedRaces.length > 0) {
      return completedRaces[0];
    }

    return null;
  }

  /**
   * Retourne toutes les courses auxquelles un utilisateur (ou sa montre via deviceToken) est inscrit :
   * - Salons privés en cours (RUNNING, COUNTDOWN)
   * - Salons programmés (startMode === 'scheduled')
   * - Salons ouverts en attente (LOBBY)
   * - Défis de duels 1v1 actifs (PENDING ou ACCEPTED, réhydratés en salons s'ils ne sont pas encore en mémoire)
   * - Salons où l'utilisateur est hôte, participant engagé ou en attente d'approbation
   * Triées par ordre de priorité (RUNNING/COUNTDOWN > Programmées les plus proches > LOBBY ouverts).
   */
  public findEnrolledRacesForUser(
    userId?: string,
    deviceToken?: string,
    extraUserIds?: string[]
  ): Array<{
    race: RaceState;
    role: "host" | "participant" | "pending" | "invited" | "duel_challenger" | "duel_challenged";
    isEngagedOnLane: boolean;
    lane: number;
    priorityScore: number;
  }> {
    const candidateIds = new Set<string>();
    if (userId && String(userId).trim()) {
      candidateIds.add(String(userId).trim().toLowerCase());
    }
    if (Array.isArray(extraUserIds)) {
      for (const id of extraUserIds) {
        if (id && String(id).trim()) {
          candidateIds.add(String(id).trim().toLowerCase());
        }
      }
    }
    const cleanToken = deviceToken ? String(deviceToken).trim() : "";
    if (candidateIds.size === 0 && !cleanToken) return [];

    const nowMs = Date.now();

    // 1. Réhydrater tous les défis de duels 1v1 actifs (PENDING ou ACCEPTED) concernant cet utilisateur
    try {
      const duelSvc = require("./duel.service").default;
      if (duelSvc) {
        for (const cid of candidateIds) {
          if (typeof duelSvc.getUpcomingChallengesForUser === "function") {
            const challenges = duelSvc.getUpcomingChallengesForUser(cid);
            for (const ch of challenges) {
              if (ch.roomId && !this.privateRacesById.has(ch.roomId)) {
                const endMs = new Date(ch.slotEnd).getTime();
                if (!Number.isFinite(endMs) || nowMs <= endMs) {
                  this.restoreDuelRaceFromChallenge(ch);
                }
              }
            }
          }
        }
      }
    } catch {}

    const results: Array<{
      race: RaceState;
      role: "host" | "participant" | "pending" | "invited" | "duel_challenger" | "duel_challenged";
      isEngagedOnLane: boolean;
      lane: number;
      priorityScore: number;
    }> = [];

    const matchesId = (val?: string): boolean => {
      if (!val) return false;
      return candidateIds.has(String(val).trim().toLowerCase());
    };

    for (const race of this.privateRacesById.values()) {
      if (
        race.status === "STOPPED" ||
        race.status === "CANCELLED" ||
        race.status === "ABANDONED" ||
        race.status === "COMPLETED"
      ) {
        continue;
      }

      let participant: PrivateParticipantInfo | null = null;
      let isPending = false;

      if (race.participants) {
        for (const [pUserId, p] of race.participants.entries()) {
          if (matchesId(pUserId) || matchesId(p.userId) || matchesId(p.userName)) {
            participant = p;
            break;
          }
          if (cleanToken && p.deviceToken === cleanToken) {
            participant = p;
            break;
          }
        }
      }

      if (!participant && race.pendingParticipants) {
        for (const [pUserId, p] of race.pendingParticipants.entries()) {
          if (matchesId(pUserId) || matchesId(p.userId) || matchesId(p.userName)) {
            participant = p;
            isPending = true;
            break;
          }
          if (cleanToken && p.deviceToken === cleanToken) {
            participant = p;
            isPending = true;
            break;
          }
        }
      }

      const isHost = matchesId(race.hostUserId) || matchesId(race.originalHostUserId) || matchesId(race.hostUserName);

      // Vérifier également si c'est un duel 1v1 dont l'utilisateur est le challenger ou le défié
      let duelRole: "duel_challenger" | "duel_challenged" | null = null;
      if (race.isDuel1v1) {
        try {
          const duelSvc = require("./duel.service").default;
          const memChallenges = duelSvc?.inMemoryChallenges;
          if (memChallenges) {
            for (const ch of memChallenges.values()) {
              if (ch.roomId === race.id && (ch.status === "PENDING" || ch.status === "ACCEPTED")) {
                if (matchesId(ch.challengerUserId) || matchesId(ch.challengerLogin)) {
                  duelRole = "duel_challenger";
                } else if (matchesId(ch.challengedUserId) || matchesId(ch.challengedLogin) || matchesId(ch.challengedEmail)) {
                  duelRole = "duel_challenged";
                }
              }
            }
          }
        } catch {}
      }

      const isInvited =
        !participant &&
        !isHost &&
        !duelRole &&
        this.isUserInvitedToRace(race, Array.from(candidateIds));

      if (!participant && !isHost && !duelRole && !isInvited) {
        continue;
      }

      if (participant && (participant.hasLeft === true || participant.status === "abandoned")) {
        continue;
      }
      if (!participant && isHost && race.hostHasLeft === true) {
        continue;
      }

      const isEngagedOnLane = Boolean(
        participant &&
        !isPending &&
        participant.lane !== undefined &&
        participant.lane > 0 &&
        participant.connectionState !== "PENDING_PIN" &&
        participant.pinValidated !== false &&
        (participant.isPaired || participant.deviceToken || participant.deviceId || participant.pinValidated)
      );

      const lane = participant?.lane || 0;
      const role: "host" | "participant" | "pending" | "invited" | "duel_challenger" | "duel_challenged" =
        duelRole || (isPending ? "pending" : (isHost ? "host" : (isInvited ? "invited" : "participant")));

      // Calcul d'un score de priorité (plus petit = plus prioritaire)
      let priorityScore = 1000;
      if (race.status === "COUNTDOWN") {
        priorityScore = 10;
      } else if (race.status === "RUNNING") {
        priorityScore = 20;
      } else if (race.startMode === "scheduled" && race.scheduledStartTime) {
        const diffMin = Math.abs(new Date(race.scheduledStartTime).getTime() - nowMs) / 60000;
        priorityScore = 100 + Math.min(800, Math.round(diffMin));
      } else if (race.status === "LOBBY") {
        priorityScore = 500;
      }

      results.push({
        race,
        role,
        isEngagedOnLane,
        lane,
        priorityScore,
      });
    }

    results.sort((a, b) => a.priorityScore - b.priorityScore);
    return results;
  }

  /**
   * Compte le nombre de salons privés actifs (en attente ou en cours) ouverts par un hôte
   */
  public getActiveRoomsCount(hostUserId: string): number {
    const cleanHost = hostUserId ? hostUserId.trim() : "";
    if (!cleanHost || cleanHost === "anonymous") return 0;
    let count = 0;
    for (const race of this.privateRacesById.values()) {
      if (race.status === "COMPLETED" || race.status === "ABANDONED") continue;
      const isHost = race.hostUserId === cleanHost || race.originalHostUserId === cleanHost;
      if (isHost && (race.status === "LOBBY" || race.status === "COUNTDOWN" || race.status === "RUNNING")) {
        count++;
      }
    }
    return count;
  }

  /**
   * Calcule le début de la semaine calendaire en cours (Lundi 00:00:00.000 UTC)
   */
  public static getStartOfWeek(date: Date = new Date()): Date {
    const d = new Date(date);
    const day = d.getUTCDay(); // 0 = Sunday, 1 = Monday, ...
    const diff = d.getUTCDate() - day + (day === 0 ? -6 : 1); // Ajuster pour le lundi
    const monday = new Date(d.setUTCDate(diff));
    monday.setUTCHours(0, 0, 0, 0);
    return monday;
  }

  /**
   * Compte le nombre de salons créés par l'utilisateur depuis le début de la semaine
   */
  public async getWeeklyRoomsCount(hostUserId: string): Promise<number> {
    const cleanHost = hostUserId ? hostUserId.trim() : "";
    if (!cleanHost || cleanHost === "anonymous") return 0;

    const startOfWeek = RaceManager.getStartOfWeek();

    // 1. Dénombrement dans la mémoire vive
    const memoryCountIds = new Set<string>();
    for (const race of this.privateRacesById.values()) {
      const isHost = race.hostUserId === cleanHost || race.originalHostUserId === cleanHost;
      if (isHost && race.createdAt && race.createdAt >= startOfWeek) {
        memoryCountIds.add(race.id);
      }
    }

    // 2. Dénombrement dans la persistance DB si disponible
    try {
      const dbRaces = await Races.findAll({
        where: {
          hostUserId: cleanHost,
          createdAt: {
            [Op.gte]: startOfWeek,
          },
        },
        attributes: ["id"],
      });
      for (const r of dbRaces) {
        const idVal = (r as any).id || (r as any).get?.("id");
        if (idVal) memoryCountIds.add(String(idVal));
      }
    } catch {
      // Si la DB n'est pas accessible, la mémoire vive fait foi
    }

    return memoryCountIds.size;
  }

  public joinPrivateRace(
    identifier: string,
    userId: string,
    userName?: string,
    country?: string,
    options?: {
      isSubscriber?: boolean;
      isAdmin?: boolean;
      userRole?: string;
      userLeague?: string;
      isDeviceAuthenticated?: boolean;
      viaPin?: boolean;
      sameAccountAsHost?: boolean;
      fallbackUserId?: string;
      ready?: boolean;
      socketId?: string;
      deviceToken?: string;
      deviceId?: string;
      bypassApproval?: boolean;
      viaWatch?: boolean;
    }
  ): { race: RaceState; lane: number; alreadyJoined: boolean; pending?: boolean; rejected?: boolean; ready?: boolean; connectionState?: "CONNECTED" | "READY" | "PENDING_PIN" } | { error: string; statusCode: number } {
    const race = this.findPrivateRace(identifier);
    if (!race) {
      return { error: "Salon privé introuvable ou expiré.", statusCode: 404 };
    }

    if (!race.participants) {
      race.participants = new Map();
    }
    if (!race.pendingParticipants) {
      race.pendingParticipants = new Map();
    }
    if (!race.rejectedParticipants) {
      race.rejectedParticipants = new Set();
    }

    const cleanUserId = String(userId || "anonymous").trim().slice(0, 64) || "anonymous";
    const cleanName = String(userName || `Racer_${cleanUserId.slice(-4)}`).trim().slice(0, 64);
    const cleanFallbackId = options?.fallbackUserId ? String(options.fallbackUserId).trim() : "";

    if (race.rejectedParticipants.has(cleanUserId)) {
      return { error: "Votre demande de participation a été refusée par l'hôte.", statusCode: 403, rejected: true };
    }

    if (race.status === "COMPLETED" || race.status === "ABANDONED" || race.status === "STOPPED" || race.status === "CANCELLED") {
      return { error: "Ce salon est déjà terminé.", statusCode: 410 };
    }

    let alreadyApproved = race.participants.has(cleanUserId);
    let isHost = Boolean(
      (cleanUserId && race.hostUserId && cleanUserId.toLowerCase() === race.hostUserId.toLowerCase()) ||
      (cleanUserId && race.originalHostUserId && cleanUserId.toLowerCase() === race.originalHostUserId.toLowerCase()) ||
      (cleanFallbackId && race.hostUserId && cleanFallbackId.toLowerCase() === race.hostUserId.toLowerCase()) ||
      (cleanFallbackId && race.originalHostUserId && cleanFallbackId.toLowerCase() === race.originalHostUserId.toLowerCase()) ||
      options?.sameAccountAsHost
    );

    // En mode Duel 1v1 Bot ou Solo, le créateur est le seul compétiteur humain attendu.
    // Si le créateur rejoint depuis sa montre Garmin (authentifiée par deviceToken ou via le code PIN sur un salon créé en session web),
    // rattacher immédiatement son identifiant de montre au siège Ligne 1 du créateur.
    if ((race.isBotDuel || race.isSolo) && !isHost && !alreadyApproved) {
      const currentHost = String(race.hostUserId || "");
      const isWebSessionHost =
        !currentHost ||
        currentHost === "anonymous" ||
        currentHost.startsWith("guest_") ||
        currentHost.startsWith("usr_");
      const canClaimCreatorSeat =
        !race.botDuelSeatClaimed &&
        (Boolean(options?.isDeviceAuthenticated) || (isWebSessionHost && Boolean(options?.viaPin)));

      if (canClaimCreatorSeat) {
        isHost = true;
      }
    }

    // Rechercher une entrée existante pour ce joueur dans race.participants (insensible à la casse, par fallbackUserId, deviceToken, deviceId ou siège hôte)
    let matchedExistingKey = race.participants.has(cleanUserId) ? cleanUserId : "";
    if (!matchedExistingKey) {
      const cleanLower = cleanUserId.toLowerCase();
      const fallbackLower = cleanFallbackId ? cleanFallbackId.toLowerCase() : "";
      const tokenOpt = options?.deviceToken ? String(options.deviceToken).trim() : "";
      const devIdOpt = options?.deviceId ? String(options.deviceId).trim() : "";
      const hostLower = race.hostUserId ? race.hostUserId.toLowerCase() : "";
      const origHostLower = race.originalHostUserId ? race.originalHostUserId.toLowerCase() : "";
      for (const [k, p] of race.participants.entries()) {
        if (RaceManager.isBotParticipant(k, p)) continue;
        const kLower = k.toLowerCase();
        const pUidLower = (p.userId || "").toLowerCase();
        if (
          kLower === cleanLower ||
          pUidLower === cleanLower ||
          (fallbackLower && (kLower === fallbackLower || pUidLower === fallbackLower)) ||
          (tokenOpt && p.deviceToken && p.deviceToken === tokenOpt) ||
          (devIdOpt && p.deviceId && p.deviceId === devIdOpt) ||
          (isHost && ((hostLower && (kLower === hostLower || pUidLower === hostLower)) || (origHostLower && (kLower === origHostLower || pUidLower === origHostLower))))
        ) {
          matchedExistingKey = k;
          break;
        }
      }
    }

    if (matchedExistingKey && matchedExistingKey !== cleanUserId && race.participants.has(matchedExistingKey)) {
      const oldEntry = race.participants.get(matchedExistingKey)!;
      race.participants.delete(matchedExistingKey);
      race.participants.set(cleanUserId, {
        ...oldEntry,
        userId: cleanUserId,
        userName: cleanName || oldEntry.userName || (isHost ? race.hostUserName : undefined) || cleanUserId,
        joinedAt: oldEntry.joinedAt || new Date(),
        country: country || oldEntry.country,
        lane: oldEntry.lane || 1
      });
      userStore.deleteActivityById(`${race.id}_${matchedExistingKey}`);
      try {
        (Activities as any).destroy({ where: { id: `${race.id}_${matchedExistingKey}` } }).catch(() => {});
      } catch {}
    }

    if (isHost) {
      const oldHostId = race.hostUserId;
      if (!race.originalHostUserId && oldHostId) {
        race.originalHostUserId = oldHostId;
      }
      if ((race.isBotDuel || race.isSolo) || (oldHostId && oldHostId.toLowerCase() === cleanUserId.toLowerCase())) {
        race.hostUserId = cleanUserId;
      }
      if (race.isBotDuel || race.isSolo) {
        race.botDuelSeatClaimed = true;
      }
    }
    alreadyApproved = race.participants.has(cleanUserId);

    // Exception Administrateur : le créateur avec rôle Admin peut agir en pur régulateur/spectateur sans occuper de ligne d'eau (hors Duel 1v1 Bot et Solo),
    // SAUF s'il s'engage explicitement avec le code PIN ou une montre authentifiée (il bascule alors en compétiteur actif).
    const isExplicitRacerEngagement = Boolean(options?.viaPin || options?.isDeviceAuthenticated);
    if (!race.isBotDuel && !race.isSolo && race.adminAsSpectator && (isHost || options?.isAdmin)) {
      if (!isExplicitRacerEngagement) {
        return { race, lane: 0, alreadyJoined: true, pending: false };
      }
      race.adminAsSpectator = false;
      race.hostParticipates = true;
    }

    // 1. Salon "Duel contre un Bot" ou "Solo" : strictement réservé au joueur qui a créé le salon
    if (race.isBotDuel && !isHost && !alreadyApproved) {
      return { error: "Ce duel contre un bot est réservé à son créateur", statusCode: 403 };
    }
    if (race.isSolo && !isHost && !alreadyApproved) {
      return { error: "Cette course solo est réservée à son créateur", statusCode: 403 };
    }

    if (race.status === "RUNNING" && !alreadyApproved) {
      return { error: "Cette course a déjà été lancée.", statusCode: 410 };
    }

    const engagedHumans = this.getEngagedHumanCount(race);
    const effectiveMaxHumans = this.getEffectiveMaxHumanParticipants(race);

    // 2. Salon "Duel 1 contre 1" (Joueur vs Joueur) : capacité maximale fixée à 2 joueurs humains (créateur + 1 invité)
    const isDuel1v1 = Boolean(race.isDuel1v1);
    if (isDuel1v1 && !alreadyApproved && engagedHumans >= 2) {
      return { error: "Salon complet - quota atteint", statusCode: 409 };
    }

    // Contrôle de la jauge maximale permise par l'abonnement de l'organisateur (hors bots)
    if (!alreadyApproved && !isHost && race.organizerCapacity && engagedHumans >= race.organizerCapacity) {
      return { error: "Capacité maximale atteinte pour ce salon", statusCode: 409 };
    }

    // 3. Salon Régate Multijoueur / Privé standard : contrôle quota maximum de joueurs humains (hors bots)
    if (!alreadyApproved && (engagedHumans >= race.maxParticipants || engagedHumans >= effectiveMaxHumans)) {
      return { error: "Salon complet - quota atteint", statusCode: 409 };
    }

    // 4. Contrôle du profil du joueur et prérequis (niveau de ligue, abonnement)
    if (race.requiresSubscription && !options?.isSubscriber && !isHost && !options?.isAdmin) {
      return { error: "Abonnement requis pour ce salon", statusCode: 403 };
    }
    if (race.requiredLeague && !isHost && !options?.isAdmin) {
      const eligible = isLeagueEligible(options?.userLeague, undefined, race.requiredLeague);
      if (!eligible) {
        return { error: `Niveau de ligue insuffisant pour ce salon (requis : ${race.requiredLeague})`, statusCode: 403 };
      }
    }

    // 5. Attribution automatique et immédiate d'une ligne d'eau unique (Lane 1, Lane 2, etc.)
    let assignedLane = 1;
    if (race.isBotDuel) {
      // En Duel 1v1 Bot, le joueur humain est sur la Ligne d'eau 1 et le Bot sur la Ligne d'eau 2
      assignedLane = 1;
      race.botCount = Math.max(1, race.botCount || 1);
      race.hasBots = true;
      this.ensureSalonBots(race.id, race.botCount, race.botMaxPace || 125, race.targetDistance, undefined, race.botMinPace).catch(() => {});
    } else if (alreadyApproved) {
      const existing = race.participants.get(cleanUserId);
      assignedLane = existing?.lane || 1;
      if (existing) {
        if (options?.viaPin) existing.pinValidated = true;
        if (options?.deviceToken) existing.deviceToken = options.deviceToken;
        if (options?.socketId) {
          existing.socketId = options.socketId;
          if (!existing.socketIds) existing.socketIds = new Set();
          existing.socketIds.add(options.socketId);
          socketGateway.bindSocketToRoomUser(race.id, cleanUserId, options.socketId);
        }
      }
    } else {
      const usedLanes = new Set<number>();
      for (const p of race.participants.values()) {
        if (p.lane && p.lane > 0 && !p.hasLeft && p.status !== "abandoned") {
          usedLanes.add(p.lane);
        }
      }
      if (race.pendingParticipants) {
        for (const p of race.pendingParticipants.values()) {
          if (p.lane) usedLanes.add(p.lane);
        }
      }
      while (usedLanes.has(assignedLane)) {
        assignedLane++;
      }
    }

    const isInvited = this.isUserInvitedToRace(race, [cleanUserId, cleanFallbackId].filter(Boolean));

    // If host requires approval, player is not host, not explicitly invited, and not yet approved (and did not enter the secret room PIN) -> put in pending queue
    if (race.requireApproval && !isHost && !isInvited && !alreadyApproved && !options?.bypassApproval && !options?.viaPin) {
      const pendingInfo: PrivateParticipantInfo = {
        userId: cleanUserId,
        userName: cleanName,
        joinedAt: new Date(),
        country,
        lane: assignedLane
      };
      race.pendingParticipants.set(cleanUserId, pendingInfo);
      socketGateway.broadcastPrivateRoomUpdate(race.id, {
        type: "PARTICIPANT_PENDING",
        userId: cleanUserId,
        userName: cleanName,
        lane: assignedLane
      });
      return { race, lane: assignedLane, alreadyJoined: false, pending: true };
    }

    // Moving to approved: remove from pending and invited
    race.pendingParticipants.delete(cleanUserId);
    for (const pendKey of Array.from(race.pendingParticipants.keys())) {
      if (pendKey.toLowerCase() === cleanUserId.toLowerCase()) {
        race.pendingParticipants.delete(pendKey);
      }
    }
    this.removeInvitedUserFromRace(race, [cleanUserId, cleanFallbackId].filter(Boolean));

    const existingBeforeSet = race.participants.get(cleanUserId);
    const wasPinValidated = Boolean(existingBeforeSet?.pinValidated === true);
    const isPinValidated = options?.viaPin === true
      ? true
      : wasPinValidated;
    const isReady = options?.ready !== undefined
      ? Boolean(options.ready)
      : (existingBeforeSet?.ready === true
          ? true
          : (Boolean(options?.viaPin) && (race.isDuel1v1 || (race.isBotDuel && race.botStartMode !== "first_stroke")) ? true : false));
    const connectionState: "CONNECTED" | "READY" | "PENDING_PIN" = !isPinValidated
      ? "PENDING_PIN"
      : (isReady ? "READY" : "CONNECTED");
    const nowDate = new Date();

    // Si le joueur saisit le code PIN d'une course sur sa montre (viaPin && isDeviceAuthenticated),
    // libérer automatiquement tout couloir sur une autre course encore en attente (LOBBY) où il avait précédemment saisi un code PIN,
    // afin que la nouvelle course devienne immédiatement sa course par défaut unique.
    if (options?.viaPin && options?.isDeviceAuthenticated) {
      const cleanToken = options.deviceToken ? String(options.deviceToken).trim() : "";
      const cleanDevId = options.deviceId ? String(options.deviceId).trim() : "";
      for (const otherRace of this.privateRacesById.values()) {
        if (otherRace.id === race.id || otherRace.status !== "LOBBY" || !otherRace.participants) continue;
        // Ne pas libérer automatiquement une course programmée différente si elle n'a pas encore eu son PIN saisi, mais libérer celles où le PIN avait été saisi
        for (const [otherUid, otherP] of Array.from(otherRace.participants.entries())) {
          const isSameUser =
            (cleanUserId && cleanUserId !== "anonymous" && (otherUid.toLowerCase() === cleanUserId.toLowerCase() || otherP.userId.toLowerCase() === cleanUserId.toLowerCase())) ||
            (cleanToken && otherP.deviceToken && otherP.deviceToken === cleanToken) ||
            (cleanDevId && otherP.deviceId && otherP.deviceId === cleanDevId);
          if (isSameUser && otherP.pinValidated === true && otherP.pinClaimedAt) {
            const isOtherHost = Boolean(
              otherRace.hostUserId &&
              (otherRace.hostUserId.toLowerCase() === otherUid.toLowerCase() ||
               (otherRace.originalHostUserId && otherRace.originalHostUserId.toLowerCase() === otherUid.toLowerCase()))
            );
            if (isOtherHost) {
              otherP.pinValidated = false;
              otherP.pinClaimedAt = undefined;
              otherP.ready = false;
              otherP.connectionState = "PENDING_PIN";
              otherRace.participants.set(otherUid, otherP);
            } else {
              otherRace.participants.delete(otherUid);
              otherRace.totalParticipants = otherRace.participants.size;
            }
            userStore.deleteActivityById(`${otherRace.id}_${otherUid}`);
            try {
              (Activities as any).destroy({ where: { activityId: otherRace.id, userId: otherUid } }).catch(() => {});
            } catch {}
            socketGateway.broadcastPrivateRoomUpdate(otherRace.id, {
              type: "PARTICIPANT_LEFT",
              userId: otherUid,
              reason: "switched_pin_race",
              remainingParticipants: otherRace.participants.size
            });
          }
        }
      }
    }

    const nextSocketIds = new Set<string>(existingBeforeSet?.socketIds ? Array.from(existingBeforeSet.socketIds) : []);
    if (existingBeforeSet?.socketId) nextSocketIds.add(existingBeforeSet.socketId);
    if (options?.socketId) {
      nextSocketIds.add(options.socketId);
      socketGateway.bindSocketToRoomUser(race.id, cleanUserId, options.socketId);
    }
    const wasAbandonedOrLeft = Boolean(existingBeforeSet && (existingBeforeSet.status === "abandoned" || existingBeforeSet.hasLeft));
    const reactivatedStatus = race.status === "RUNNING" ? "in_progress" : undefined;
    race.participants.set(cleanUserId, {
      ...(existingBeforeSet || {}),
      userId: cleanUserId,
      userName: cleanName || existingBeforeSet?.userName || cleanUserId,
      joinedAt: existingBeforeSet?.joinedAt || nowDate,
      pinClaimedAt: options?.viaPin ? nowDate : existingBeforeSet?.pinClaimedAt,
      watchJoinedAt: options?.viaWatch ? nowDate : existingBeforeSet?.watchJoinedAt,
      country: country || existingBeforeSet?.country,
      lane: assignedLane,
      ready: isReady,
      pinValidated: isPinValidated,
      connectionState,
      status: reactivatedStatus,
      hasLeft: false,
      lastRowedAtMs: race.status === "RUNNING"
        ? Math.max(existingBeforeSet?.lastRowedAtMs || 0, nowDate.getTime())
        : existingBeforeSet?.lastRowedAtMs,
      socketId: options?.socketId || existingBeforeSet?.socketId,
      socketIds: nextSocketIds.size > 0 ? nextSocketIds : existingBeforeSet?.socketIds,
      deviceToken: options?.deviceToken || existingBeforeSet?.deviceToken,
      deviceId: options?.deviceId || existingBeforeSet?.deviceId
    });
    if (wasAbandonedOrLeft) {
      const targetActStatus = race.status === "RUNNING" ? "in_progress" : "waiting";
      const existingAct = userStore.findActivityById(`${race.id}_${cleanUserId}`);
      if (existingAct) {
        userStore.recordActivity({
          id: `${race.id}_${cleanUserId}`,
          activityId: race.id,
          userId: cleanUserId,
          status: targetActStatus,
          isDnf: false,
          lastRowedAtMs: race.status === "RUNNING" ? nowDate.getTime() : 0,
        });
      }
      try {
        (Activities as any)
          .update(
            { status: targetActStatus, isDnf: false },
            { where: { activityId: race.id, userId: cleanUserId, status: "abandoned" } }
          )
          .catch(() => {});
      } catch {}
    }
    race.totalParticipants = Math.max(race.totalParticipants || 0, race.participants.size);
    if (race.pinCode) {
      this.pinToRaceMap.set(race.pinCode.toUpperCase(), { raceId: race.id, lane: assignedLane });
    }

    // Si la capacité maximale de joueurs humains est désormais atteinte, rejeter automatiquement les demandes en attente restantes
    if (this.getEngagedHumanCount(race) >= this.getEffectiveMaxHumanParticipants(race)) {
      this.rejectRemainingPendingParticipants(race);
    }

    const humanParticipants = Array.from(race.participants.values()).filter(
      (p) => !RaceManager.isBotParticipant(p.userId, p) && !p.hasLeft && p.status !== "abandoned"
    );
    const engagedHumanParticipants = humanParticipants.filter(
      (p) => p.pinValidated !== false && p.connectionState !== "PENDING_PIN"
    );
    const allParticipantsReady =
      engagedHumanParticipants.length > 0 && engagedHumanParticipants.every((p) => Boolean(p.ready));

    // 4. Logiques de départ
    // Duel 1v1 Joueur vs Joueur :
    // - Mode manuel : déclenchement automatique du décompte de 15 s dès que les 2 joueurs sont READY sur leur ligne
    // - Mode programmé : ne pas démarrer avant l'heure prévue (sauf action manuelle de l'organisateur) ; décompte auto à H-15s ou 15s si l'horaire est déjà dépassé
    if (isDuel1v1 && engagedHumanParticipants.length === 2 && allParticipantsReady && race.status === "LOBBY") {
      const startNow = new Date();
      const isScheduledDuel = race.startMode === "scheduled" && Boolean(race.scheduledStartTime);
      if (!isScheduledDuel) {
        race.autoStart = true;
        this.enterCountdownState(race, startNow.getTime() + 15 * 1000, {
          isPublic: false
        });
      } else {
        const msUntilScheduled = race.scheduledStartTime!.getTime() - startNow.getTime();
        if (msUntilScheduled <= 15000) {
          race.autoStart = true;
          const targetMs = msUntilScheduled > 0
            ? race.scheduledStartTime!.getTime()
            : startNow.getTime() + 15 * 1000;
          this.enterCountdownState(race, targetMs, {
            isPublic: false,
            reason: "scheduled_duel_both_players_ready"
          });
        }
      }
    } else if (race.isBotDuel && race.botStartMode !== "first_stroke" && (options?.viaPin || options?.isDeviceAuthenticated) && race.status === "LOBBY") {
      const startNow = new Date();
      race.autoStart = true;
      this.enterCountdownState(race, startNow.getTime() + 15 * 1000, {
        isPublic: false
      });
    }

    return {
      race,
      lane: assignedLane,
      alreadyJoined: alreadyApproved,
      pending: false,
      ready: isReady,
      connectionState
    };
  }

  /**
   * Parcours 2 : Génère un Ticket Invité à 5 caractères pour un salon privé (valide 10 min)
   * Réserve immédiatement une ligne d'eau libre dans le salon en état CONNECTED (ready = false)
   */
  public createGuestTicket(
    identifier: string,
    guestName?: string,
    socketId?: string,
    existingUserId?: string,
    country?: string
  ): { ticket: GuestBoardingTicket; race: RaceState } | { error: string; statusCode: number } {
    const race = this.findPrivateRace(identifier);
    if (!race) {
      return { error: "Salon privé introuvable ou expiré.", statusCode: 404 };
    }
    if (race.status === "COMPLETED" || race.status === "ABANDONED") {
      return { error: "Ce salon est déjà terminé.", statusCode: 410 };
    }

    if (!race.participants) {
      race.participants = new Map();
    }

    const cleanGuestName =
      String(guestName || "").trim().slice(0, 32) ||
      `Rameur_${Math.floor(Math.random() * 90 + 10)}`;
    const cleanUserId =
      existingUserId && String(existingUserId).trim() && String(existingUserId).trim() !== "anonymous"
        ? String(existingUserId).trim()
        : `guest_${Math.random().toString(36).slice(2, 8)}`;

    const joinRes = this.joinPrivateRace(race.id, cleanUserId, cleanGuestName, country, {
      ready: false,
      socketId,
      viaPin: false,
      bypassApproval: true
    });
    if ("error" in joinRes) {
      return joinRes;
    }

    const ticketPin = this.generateUniquePinCode(race.pinCode);
    const expiresAt = new Date(Date.now() + 10 * 60 * 1000); // 10 minutes
    const ticket: GuestBoardingTicket = {
      ticketPin,
      roomId: race.id,
      guestName: cleanGuestName,
      userId: cleanUserId,
      socketId,
      lane: joinRes.lane,
      expiresAt
    };

    this.guestTicketsByPin.set(ticketPin.toUpperCase(), ticket);
    return { ticket, race };
  }

  /**
   * Parcours 2 : Validation atomique du Ticket Invité 5 caractères saisi sur la montre Garmin
   */
  public getGuestTicket(ticketPin: string): GuestBoardingTicket | null {
    if (!ticketPin) return null;
    const clean = String(ticketPin).trim().toUpperCase();
    const ticket = this.guestTicketsByPin.get(clean);
    if (!ticket) return null;
    if (ticket.expiresAt.getTime() < Date.now()) {
      this.guestTicketsByPin.delete(clean);
      return null;
    }
    return ticket;
  }

  /**
   * Machine à états BLE : Met à jour le statut READY d'un compétiteur dans le salon
   * Déclenche le compte à rebours de 15 s si les conditions du mode de jeu sont réunies
   */
  public setParticipantReadyStatus(
    identifier: string,
    userIdOrTokenUser: string | undefined,
    ready: boolean
  ): {
    race: RaceState;
    participant?: PrivateParticipantInfo;
    countdownTriggered: boolean;
    allReady: boolean;
    waitingStatusMessage: string;
  } | { error: string; statusCode: number } {
    const race = this.findPrivateRace(identifier) || this.getRaceById(identifier);
    if (!race) {
      return { error: "Salon introuvable ou expiré.", statusCode: 404 };
    }
    if (!race.participants) {
      race.participants = new Map();
    }

    let targetParticipant: PrivateParticipantInfo | undefined;
    const cleanUser = userIdOrTokenUser ? String(userIdOrTokenUser).trim() : "";

    if (cleanUser) {
      const check = this.verifyPlayerEngaged(race, {
        userId: cleanUser,
        rawUserId: cleanUser,
        deviceToken: cleanUser
      });
      if (check.engaged && check.participant) {
        targetParticipant = check.participant;
      }
    }

    // Si userId non fourni (ex: requête anonyme en Duel Bot / Solo avec un seul humain engagé), cibler l'unique humain engagé uniquement si cleanUser est vide
    if (!targetParticipant && !cleanUser && (race.isBotDuel || race.isSolo)) {
      const humanParts = Array.from(race.participants.values()).filter(
        (p) => !RaceManager.isBotParticipant(p.userId, p) && !p.hasLeft && p.status !== "abandoned"
      );
      if (humanParts.length === 1) {
        targetParticipant = humanParts[0];
      }
    }

    if (!targetParticipant && cleanUser) {
      const isHostCaller = Boolean(
        (race.hostUserId && cleanUser.toLowerCase() === race.hostUserId.toLowerCase()) ||
        (race.originalHostUserId && cleanUser.toLowerCase() === race.originalHostUserId.toLowerCase())
      );
      if (isHostCaller && race.adminAsSpectator) {
        // L'hôte administrateur en mode spectateur valide son statut sans occuper de ligne d'eau
        const humanParticipantsList = Array.from(race.participants.values()).filter(
          (p) => !RaceManager.isBotParticipant(p.userId, p) && !p.hasLeft && p.status !== "abandoned"
        );
        const allReady =
          humanParticipantsList.length > 0 && humanParticipantsList.every((p) => Boolean(p.ready));
        return {
          race,
          participant: undefined,
          countdownTriggered: false,
          allReady,
          waitingStatusMessage: getWaitingStatusMessage(race, new Date())
        };
      }
    }

    if (!targetParticipant) {
      return {
        error: "Joueur non engagé sur cette course.",
        statusCode: 403
      };
    }

    targetParticipant.ready = Boolean(ready);
    targetParticipant.connectionState = ready ? "READY" : "CONNECTED";
    targetParticipant.pinValidated = true;
    race.participants.set(targetParticipant.userId, targetParticipant);

    const humanParticipantsList = Array.from(race.participants.values()).filter(
      (p) => !RaceManager.isBotParticipant(p.userId, p) && !p.hasLeft && p.status !== "abandoned"
    );
    const engagedHumansList = humanParticipantsList.filter(
      (p) => p.pinValidated !== false && p.connectionState !== "PENDING_PIN"
    );
    const allReady =
      humanParticipantsList.length > 0 && humanParticipantsList.every((p) => Boolean(p.ready));
    const allEngagedReady =
      engagedHumansList.length > 0 && engagedHumansList.every((p) => Boolean(p.ready));

    let countdownTriggered = false;
    let triggeredCountdownSeconds: number | undefined = undefined;
    const now = new Date();

    if (race.status === "LOBBY" && ready) {
      const isScheduled = race.startMode === "scheduled" && Boolean(race.scheduledStartTime);
      // Mode 0 : Duel contre un Bot ou Solo en départ au 1er coup de rame ->
      // ne jamais démarrer la course sur un simple appel ready: true (/status) :
      // le départ (chrono + bot) est déclenché strictement par un vrai signal de rame dans /boost.
      if ((race.isBotDuel || race.isSolo) && race.botStartMode === "first_stroke") {
        // On conserve le statut LOBBY en attente du premier coup de rame effectif.
      }
      // Mode 1 : Duel 1v1 manuel (sans horaire programmé) -> dès que les DEUX joueurs humains sont à l'état READY, décompte 15s automatique
      else if (race.isDuel1v1 && !isScheduled && engagedHumansList.length === 2 && allEngagedReady) {
        race.autoStart = true;
        countdownTriggered = true;
        triggeredCountdownSeconds = 15;
        this.enterCountdownState(race, now.getTime() + 15 * 1000, {
          isPublic: false,
          reason: "both_players_ble_ready"
        });
      }
      // Mode 1b : Duel 1v1 programmé -> respecter l'horaire programmé (décompte auto uniquement à H-15s ou 15s si l'horaire est dépassé)
      else if (race.isDuel1v1 && isScheduled && engagedHumansList.length === 2 && allEngagedReady) {
        const msUntilScheduled = race.scheduledStartTime!.getTime() - now.getTime();
        if (msUntilScheduled <= 15000) {
          const countdownSec = msUntilScheduled > 0 ? Math.max(1, Math.ceil(msUntilScheduled / 1000)) : 15;
          race.autoStart = true;
          const targetMs = msUntilScheduled > 0
            ? race.scheduledStartTime!.getTime()
            : now.getTime() + 15 * 1000;
          countdownTriggered = true;
          triggeredCountdownSeconds = countdownSec;
          this.enterCountdownState(race, targetMs, {
            isPublic: false,
            reason: "scheduled_duel_both_players_ble_ready"
          });
        }
      }
      // Mode 2 : Salon Privé programmé (hors duel) -> si l'heure programmée (-15s) est déjà atteinte et que tous les compétiteurs passent à READY
      else if (!race.isDuel1v1 && isScheduled && allReady) {
        const msUntilScheduled = race.scheduledStartTime!.getTime() - now.getTime();
        if (msUntilScheduled <= 15000) {
          const countdownSec = msUntilScheduled > 0 ? Math.max(1, Math.ceil(msUntilScheduled / 1000)) : 15;
          race.autoStart = true;
          countdownTriggered = true;
          triggeredCountdownSeconds = countdownSec;
          this.enterCountdownState(race, now.getTime() + countdownSec * 1000, {
            isPublic: false,
            reason: "scheduled_all_players_ble_ready"
          });
        }
      }
    }

    const waitingStatusMessage = getWaitingStatusMessage(race, now);

    socketGateway.broadcastPrivateRoomUpdate(race.id, {
      type: "PARTICIPANT_STATUS_UPDATED",
      userId: targetParticipant?.userId,
      userName: targetParticipant?.userName,
      lane: targetParticipant?.lane,
      ready: Boolean(ready),
      connectionState: ready ? "READY" : "CONNECTED",
      allReady,
      countdownTriggered,
      status: race.status,
      lobbyEndsAt: race.lobbyEndsAt ? race.lobbyEndsAt.toISOString() : undefined,
      startAtServerMs: race.startAtServerMs,
      serverNowMs: Date.now(),
      countdownSeconds: countdownTriggered ? triggeredCountdownSeconds : undefined,
      waitingStatusMessage
    });

    return {
      race,
      participant: targetParticipant,
      countdownTriggered,
      allReady,
      waitingStatusMessage
    };
  }

  public toggleApprovalRequirement(
    identifier: string,
    requireApproval: boolean,
    hostUserId?: string,
    isAdmin?: boolean
  ): { race: RaceState } | { error: string; statusCode: number } {
    const race = this.findPrivateRace(identifier);
    if (!race) {
      return { error: "Salon privé introuvable ou expiré.", statusCode: 404 };
    }
    if (!this.canManagePrivateRace(race, hostUserId, isAdmin)) {
      return { error: "Seul le créateur du salon peut modifier les paramètres d'approbation.", statusCode: 403 };
    }

    race.requireApproval = Boolean(requireApproval);

    if (!race.participants) {
      race.participants = new Map();
    }
    if (!race.pendingParticipants) {
      race.pendingParticipants = new Map();
    }

    // If approval is turned OFF, automatically accept waiting players up to the human capacity limit!
    if (!race.requireApproval && race.pendingParticipants.size > 0) {
      const maxHumans = this.getEffectiveMaxHumanParticipants(race);
      for (const [uid, p] of Array.from(race.pendingParticipants.entries())) {
        if (this.getEngagedHumanCount(race) < maxHumans) {
          race.pendingParticipants.delete(uid);
          race.participants.set(uid, p);
        }
      }
      if (this.getEngagedHumanCount(race) >= maxHumans) {
        this.rejectRemainingPendingParticipants(race);
      }
      race.totalParticipants = Math.max(race.totalParticipants || 0, race.participants.size);
    }

    socketGateway.broadcastPrivateRoomUpdate(race.id, {
      type: "APPROVAL_CONFIG_CHANGED",
      requireApproval: race.requireApproval,
      totalParticipants: race.participants.size
    });

    return { race };
  }

  public approveParticipant(
    identifier: string,
    targetUserId: string,
    approve: boolean,
    hostUserId?: string,
    isAdmin?: boolean
  ): { race: RaceState; participant?: PrivateParticipantInfo } | { error: string; statusCode: number } {
    const race = this.findPrivateRace(identifier);
    if (!race) {
      return { error: "Salon privé introuvable ou expiré.", statusCode: 404 };
    }
    if (!this.canManagePrivateRace(race, hostUserId, isAdmin)) {
      return { error: "Seul le créateur du salon peut valider les participants.", statusCode: 403 };
    }

    if (!race.participants) {
      race.participants = new Map();
    }
    if (!race.pendingParticipants) {
      race.pendingParticipants = new Map();
    }
    if (!race.rejectedParticipants) {
      race.rejectedParticipants = new Set();
    }

    const cleanTargetId = String(targetUserId || "").trim();
    if (!cleanTargetId) {
      return { error: "ID joueur manquant.", statusCode: 400 };
    }

    if (approve) {
      if (race.status === "RUNNING" || race.status === "COMPLETED" || race.status === "ABANDONED" || race.status === "STOPPED" || race.status === "CANCELLED") {
        return { error: "Cette course a déjà été lancée ou est terminée.", statusCode: 410 };
      }
      const maxHumans = this.getEffectiveMaxHumanParticipants(race);
      if (!race.participants.has(cleanTargetId) && this.getEngagedHumanCount(race) >= maxHumans) {
        this.rejectRemainingPendingParticipants(race);
        return { error: `Le salon est complet (${maxHumans} max).`, statusCode: 409 };
      }
      const pending = race.pendingParticipants.get(cleanTargetId);
      const participantInfo: PrivateParticipantInfo = pending || {
        userId: cleanTargetId,
        userName: `Racer_${cleanTargetId.slice(-4)}`,
        joinedAt: new Date()
      };
      race.pendingParticipants.delete(cleanTargetId);
      race.rejectedParticipants.delete(cleanTargetId);
      race.participants.set(cleanTargetId, participantInfo);
      race.totalParticipants = Math.max(race.totalParticipants || 0, race.participants.size);

      if (this.getEngagedHumanCount(race) >= maxHumans) {
        this.rejectRemainingPendingParticipants(race);
      }

      socketGateway.broadcastPrivateRoomUpdate(race.id, {
        type: "PARTICIPANT_APPROVED",
        userId: cleanTargetId,
        participant: participantInfo
      });

      return { race, participant: participantInfo };
    } else {
      // Host rejected player
      race.pendingParticipants.delete(cleanTargetId);
      race.participants.delete(cleanTargetId);
      race.rejectedParticipants.add(cleanTargetId);
      race.totalParticipants = race.participants.size;

      socketGateway.broadcastPrivateRoomUpdate(race.id, {
        type: "PARTICIPANT_REJECTED",
        userId: cleanTargetId
      });

      return { race };
    }
  }

  public getParticipantApprovalStatus(
    identifier: string,
    userId: string
  ): {
    raceId: string;
    status: "approved" | "pending" | "rejected" | "unknown";
    requireApproval: boolean;
    targetDistance?: number;
    title?: string;
  } {
    const race = this.findPrivateRace(identifier);
    if (!race) {
      return { raceId: "", status: "unknown", requireApproval: false };
    }

    const cleanUserId = String(userId || "").trim();
    if (
      (race.hostUserId && cleanUserId === race.hostUserId) ||
      (race.originalHostUserId && cleanUserId === race.originalHostUserId)
    ) {
      return {
        raceId: race.id,
        status: "approved",
        requireApproval: Boolean(race.requireApproval),
        targetDistance: race.targetDistance,
        title: race.title
      };
    }

    if (race.rejectedParticipants && race.rejectedParticipants.has(cleanUserId)) {
      return {
        raceId: race.id,
        status: "rejected",
        requireApproval: Boolean(race.requireApproval),
        targetDistance: race.targetDistance,
        title: race.title
      };
    }

    if (race.participants && race.participants.has(cleanUserId)) {
      return {
        raceId: race.id,
        status: "approved",
        requireApproval: Boolean(race.requireApproval),
        targetDistance: race.targetDistance,
        title: race.title
      };
    }

    if (race.pendingParticipants && race.pendingParticipants.has(cleanUserId)) {
      return {
        raceId: race.id,
        status: "pending",
        requireApproval: Boolean(race.requireApproval),
        targetDistance: race.targetDistance,
        title: race.title
      };
    }

    if (!race.requireApproval) {
      return {
        raceId: race.id,
        status: "approved",
        requireApproval: false,
        targetDistance: race.targetDistance,
        title: race.title
      };
    }

    return {
      raceId: race.id,
      status: "unknown",
      requireApproval: Boolean(race.requireApproval),
      targetDistance: race.targetDistance,
      title: race.title
    };
  }

  public startOrResetPrivateRace(
    identifier: string,
    options: {
      hostUserId?: string;
      isAdmin?: boolean;
      countdownSeconds?: number;
      reset?: boolean;
      targetDistance?: number;
      botStartMode?: "countdown" | "first_stroke";
    }
  ): { race: RaceState } | { error: string; statusCode: number } {
    const race = this.findPrivateRace(identifier);
    if (!race) {
      return { error: "Salon privé introuvable ou expiré.", statusCode: 404 };
    }

    if (race.isPermanent) {
      if (!options.isAdmin) {
        return { error: "Seul l'administrateur peut contrôler le départ de ce salon permanent.", statusCode: 403 };
      }
      options = { ...options, countdownSeconds: 15 };
    } else if (!this.canManagePrivateRace(race, options.hostUserId, options.isAdmin, { strictOrganizerOnly: !options.reset })) {
      return { error: "Seul le créateur du salon peut contrôler le départ.", statusCode: 403 };
    }

    if (race.status === "COMPLETED" || race.status === "ABANDONED") {
      return { error: "Ce salon est définitivement fermé et ne peut plus être réutilisé.", statusCode: 410 };
    }

    if (options.targetDistance !== undefined) {
      const dist = Number(options.targetDistance);
      if (Number.isFinite(dist) && dist >= 100 && dist <= 100000) {
        race.targetDistance = Math.round(dist);
      }
    }

    const now = new Date();

    if (!options.reset && !race.isDuel1v1 && race.startMode === "scheduled" && race.scheduledStartTime) {
      const scheduledMs = race.scheduledStartTime.getTime();
      const earliestStartMs = scheduledMs - 5 * 60 * 1000; // Déverrouillage 5 minutes avant
      if (now.getTime() < earliestStartMs) {
        const diffMs = earliestStartMs - now.getTime();
        const diffMin = Math.ceil(diffMs / 60000);
        return {
          error: `Ce salon est programmé pour ${race.scheduledStartTime.toLocaleString('fr-FR')}. Le démarrage est verrouillé jusqu'à 5 minutes avant l'épreuve (dans ${diffMin} min).`,
          statusCode: 403
        };
      }
    }

    if (options.reset) {
      race.status = "LOBBY";
      race.autoStart = false;
      race.manualStartTriggered = false;
      race.startedAt = undefined;
      race.endedAt = undefined;
      race.lobbyEndsAt = new Date(now.getTime() + 24 * 60 * 60 * 1000);
      if (race.participants) {
        for (const p of race.participants.values()) {
          p.exactDistance = 0;
          p.lastTelemetryAtMs = 0;
          p.lastElapsedSec = 0;
          p.lastClientElapsedSec = undefined;
          p.lastTelemetrySeq = undefined;
        }
      }
      userStore.updateActivitiesWhere(race.id, undefined, {
        status: "waiting",
        netDistance: 0,
        exactDistance: 0,
        lastTelemetryAtMs: 0,
        currentDistance: 0,
        progressPercent: 0,
        elapsedTime: 0,
        updatedAt: now
      });
      socketGateway.broadcastRaceStatus(race.id, "LOBBY", { reset: true });
      return { race };
    }

    const rawSec = options.countdownSeconds !== undefined ? Number(options.countdownSeconds) : 15;
    const countdownSec = Number.isFinite(rawSec) ? Math.min(3600, Math.max(0, Math.round(rawSec))) : 15;

    // Invariant métier : Solo et Duel contre Bot démarrent EXCLUSIVEMENT au premier coup de rame (aucun décompte).
    if (race.isBotDuel || race.isSolo) {
      this.clearExactStartTimer(race.id);
      race.botStartMode = "first_stroke";
      race.status = "LOBBY";
      race.autoStart = false;
      race.startAtServerMs = undefined;
      race.startedAt = undefined;
      race.endedAt = undefined;
      race.lobbyEndsAt = new Date(now.getTime() + 24 * 60 * 60 * 1000);
      socketGateway.broadcastRaceStatus(race.id, "LOBBY", { botStartMode: "first_stroke" });
      return { race };
    }

    // Verrouillage du démarrage à 15s (ou avec décompte > 0) tant qu'au moins 2 vrais joueurs ne sont pas engagés (les bots ne comptent pas)
    if (countdownSec > 0) {
      const partsList = race.participants ? Array.from(race.participants.values()) : [];
      const engagedHumans = partsList.filter((p) => {
        const isBot = Boolean((p as any).isBot) || String(p.userId || "").startsWith("bot_");
        if (isBot) return false;
        if (p.hasLeft || p.status === "abandoned") return false;
        return Boolean(p.lane && p.lane > 0);
      }).length;
      const minRequiredHumans = race.isSolo ? 1 : 2;

      if (engagedHumans < minRequiredHumans) {
        return {
          error: race.isSolo
            ? "Votre kayak doit être engagé sur une ligne d'eau avant de démarrer."
            : `Au moins 2 vrais joueurs doivent être engagés sur une ligne d'eau pour lancer le départ à 15s (actuellement ${engagedHumans}/2).`,
          statusCode: 409
        };
      }
    }

    // Si départ immédiat (0s) et des compétiteurs connectés via montre sont encore non prêts
    if (countdownSec <= 0 && race.participants && race.participants.size > 0) {
      const anyNotReady = Array.from(race.participants.values()).some((p) => p.deviceToken && p.ready === false);
      if (anyNotReady) {
        return {
          error: "Tous les compétiteurs connectés doivent avoir leur rameur prêt (READY) pour un départ immédiat sans décompte. Utilisez le départ dans 10s ou 3s.",
          statusCode: 409
        };
      }
    }

    if (countdownSec <= 0) {
      this.clearExactStartTimer(race.id);
      race.status = "RUNNING";
      race.autoStart = true;
      race.manualStartTriggered = true;
      race.startedAt = now;
      race.startAtServerMs = now.getTime();
      race.endedAt = undefined;
      race.lobbyEndsAt = now;
      if (race.participants) {
        for (const p of race.participants.values()) {
          p.ready = true;
          p.connectionState = "READY";
          p.lastTelemetrySeq = undefined;
          p.lastClientElapsedSec = undefined;
          if (!p.hasLeft && p.status !== "abandoned" && p.status !== "finished") {
            p.status = "in_progress";
            p.lastRowedAtMs = Math.max(p.lastRowedAtMs || 0, now.getTime());
          }
        }
      }
      userStore.updateActivitiesWhere(race.id, "waiting", { status: "in_progress", updatedAt: now });
      try {
        (Races as any).update({ status: "in_progress", startTime: now }, { where: { id: race.id } }).catch(() => {});
        (Activities as any).update({ status: "in_progress" }, { where: { activityId: race.id, status: "waiting" } }).catch(() => {});
      } catch {}
      socketGateway.broadcastRaceStatus(race.id, "RUNNING", {
        startedAt: now,
        startAtServerMs: race.startAtServerMs,
        serverNowMs: Date.now()
      });
    } else {
      race.autoStart = true;
      race.manualStartTriggered = true;
      race.endedAt = undefined;
      this.enterCountdownState(race, now.getTime() + countdownSec * 1000, {
        isPublic: false,
        extraDetails: (race.isBotDuel || race.isSolo) ? { botStartMode: race.botStartMode } : undefined
      });
    }

    return { race };
  }

  public regeneratePrivatePin(
    identifier: string,
    hostUserId?: string,
    isAdmin?: boolean
  ): { race: RaceState; pinCode: string } | { error: string; statusCode: number } {
    const race = this.findPrivateRace(identifier);
    if (!race) {
      return { error: "Salon privé introuvable ou expiré.", statusCode: 404 };
    }
    if (!this.canManagePrivateRace(race, hostUserId, isAdmin)) {
      return { error: "Seul le créateur du salon peut régénérer le code PIN.", statusCode: 403 };
    }

    const previousPin = race.pinCode;
    if (previousPin) {
      this.pinToRaceMap.delete(previousPin);
    }

    let nextPin = this.generateUniquePinCode();
    if (nextPin === previousPin) {
      nextPin = this.generateUniquePinCode(previousPin);
    }

    race.pinCode = nextPin;
    this.pinToRaceMap.set(nextPin, { raceId: race.id, lane: 1 });
    return { race, pinCode: nextPin };
  }

  public regeneratePrivateCode(
    identifier: string,
    hostUserId?: string,
    isAdmin?: boolean
  ): { race: RaceState; code: string } | { error: string; statusCode: number } {
    const race = this.findPrivateRace(identifier);
    if (!race) {
      return { error: "Salon privé introuvable ou expiré.", statusCode: 404 };
    }
    if (!this.canManagePrivateRace(race, hostUserId, isAdmin)) {
      return { error: "Seul le créateur du salon peut renouveler le lien du salon.", statusCode: 403 };
    }

    const previousCode = race.code;
    if (previousCode) {
      this.privateRaces.delete(previousCode);
    }

    let nextCode = this.generateUniqueMeetCode();
    while (nextCode === previousCode) {
      nextCode = this.generateUniqueMeetCode();
    }

    race.code = nextCode;
    this.privateRaces.set(nextCode, race);
    return { race, code: nextCode };
  }

  public leavePrivateRace(
    identifier: string,
    userId: string,
    options?: { socketId?: string; forceAbandon?: boolean; detachOnly?: boolean }
  ): { success: boolean; roomClosed: boolean; remainingParticipants: number; detachedOnly?: boolean } | { error: string; statusCode: number } {
    let race = this.findPrivateRace(identifier);
    let isPublic = false;
    if (!race && this.currentPublicRace && (this.currentPublicRace.id === identifier || this.currentPublicRace.pinCode === identifier || this.currentPublicRace.code === identifier)) {
      race = this.currentPublicRace;
      isPublic = true;
    }
    if (!race) {
      return { error: "Salon ou course introuvable ou déjà fermé.", statusCode: 404 };
    }

    const cleanUserId = String(userId || "").trim();

    let p = race.participants?.get(cleanUserId);
    let resolvedKey = cleanUserId;
    if (!p && race.participants) {
      for (const [k, part] of race.participants.entries()) {
        if (
          k.toLowerCase() === cleanUserId.toLowerCase() ||
          part.userId.toLowerCase() === cleanUserId.toLowerCase() ||
          (part.deviceToken && part.deviceToken === cleanUserId)
        ) {
          p = part;
          resolvedKey = k;
          break;
        }
      }
    }

    const removedFromInvited = this.removeInvitedUserFromRace(race, [cleanUserId, resolvedKey]);
    if (!p && removedFromInvited) {
      const remainingParticipants = race.participants ? race.participants.size : 0;
      return { success: true, roomClosed: false, remainingParticipants };
    }

    const nowMs = Date.now();
    const detachSocketId = options?.socketId ? String(options.socketId).trim() : "";
    if (detachSocketId) {
      if (p?.socketIds) {
        p.socketIds.delete(detachSocketId);
      }
      if (p && p.socketId === detachSocketId) {
        const nextSock = p.socketIds && p.socketIds.size > 0 ? Array.from(p.socketIds)[0] : undefined;
        p.socketId = nextSock;
      }
      socketGateway.detachSocketFromRoom(race.id, resolvedKey, detachSocketId);
    }

    const activeRoomSocketCount = Math.max(
      socketGateway.getUserSocketCountInRoom(race.id, resolvedKey),
      p?.socketIds?.size || 0
    );
    const hasRecentTelemetry = Boolean(
      p &&
      ((p.lastGarminAtMs && nowMs - p.lastGarminAtMs < 10000) ||
        (p.lastFtmsAtMs && nowMs - p.lastFtmsAtMs < 10000) ||
        (p.lastTelemetryAtMs && nowMs - p.lastTelemetryAtMs < 10000))
    );

    // Détachement d'un terminal uniquement (sans abandonner la course ni retirer le kayak)
    if (
      options?.detachOnly === true ||
      (detachSocketId &&
        options?.forceAbandon !== true &&
        (race.status === "RUNNING" || race.status === "COUNTDOWN") &&
        (activeRoomSocketCount > 0 || hasRecentTelemetry))
    ) {
      const remainingParticipants = race.participants
        ? Array.from(race.participants.values()).filter((part) => !part.hasLeft && !RaceManager.isBotParticipant(part.userId, part)).length
        : 0;
      return {
        success: true,
        roomClosed: false,
        remainingParticipants,
        detachedOnly: true,
      };
    }

    const memAct = userStore.findActivityById(`${race.id}_${resolvedKey}`) || userStore.findActivityById(`${race.id}_${cleanUserId}`);
    const currentDist = Number(p?.exactDistance ?? memAct?.exactDistance ?? memAct?.netDistance ?? 0);
    const isAlreadyFinished =
      p?.status === "finished" ||
      memAct?.status === "finished" ||
      (race.targetDistance > 0 && currentDist >= race.targetDistance);

    if (isAlreadyFinished) {
      const remainingParticipants = race.participants
        ? Array.from(race.participants.values()).filter((part) => !part.hasLeft && !RaceManager.isBotParticipant(part.userId, part)).length
        : 0;
      return {
        success: true,
        roomClosed: false,
        remainingParticipants,
        detachedOnly: true,
      };
    }

    const leavingDeviceToken = p?.deviceToken;
    const leavingUserName = p?.userName || p?.guestName;
    if (p) {
      p.hasLeft = true;
    }
    this.clearUserActivePrivateRoom([cleanUserId, resolvedKey], race.id);
    const pendingP = race.pendingParticipants?.get(cleanUserId) || race.pendingParticipants?.get(resolvedKey);
    if (pendingP) {
      pendingP.hasLeft = true;
    }
    if (
      (race.hostUserId && race.hostUserId.toLowerCase() === cleanUserId.toLowerCase()) ||
      (race.originalHostUserId && race.originalHostUserId.toLowerCase() === cleanUserId.toLowerCase())
    ) {
      race.hostHasLeft = true;
    }

    if (race.status === "COMPLETED") {
      const remainingParticipants = race.participants
        ? Array.from(race.participants.values()).filter((part) => !part.hasLeft && !RaceManager.isBotParticipant(part.userId, part)).length
        : 0;
      race.totalParticipants = remainingParticipants;

      socketGateway.broadcastPrivateRoomUpdate(race.id, {
        type: "PARTICIPANT_LEFT",
        userId: resolvedKey,
        rawUserId: cleanUserId,
        userName: leavingUserName,
        deviceToken: leavingDeviceToken,
        remainingParticipants,
        roomClosed: !isPublic && remainingParticipants === 0
      });

      if (!isPublic && remainingParticipants === 0) {
        this.removePrivateRaceInternal(race);
        return { success: true, roomClosed: true, remainingParticipants: 0 };
      }

      return { success: true, roomClosed: false, remainingParticipants };
    }

    if (race.participants) {
      race.participants.delete(cleanUserId);
      race.participants.delete(resolvedKey);
    }
    if (race.pendingParticipants) {
      race.pendingParticipants.delete(cleanUserId);
      race.pendingParticipants.delete(resolvedKey);
    }
    if (isPublic && this.pendingNextPublicParticipants.size > 0) {
      this.pendingNextPublicParticipants.delete(cleanUserId);
      this.pendingNextPublicParticipants.delete(resolvedKey);
    }

    const isRunning = race.status === "RUNNING";
    let dbOp: Promise<any> = Promise.resolve();
    if (isRunning) {
      // Course commencée : marquer l'activité en abandoned
      userStore.recordActivity({
        id: `${race.id}_${resolvedKey}`,
        activityId: race.id,
        userId: resolvedKey,
        status: "abandoned",
        isDnf: true,
        lastPower: 0,
        lastStrokeRate: 0
      });
      dbOp = (Activities as any).update(
        { status: "abandoned", speed: 0, powerWatts: 0, strokeRate: 0 },
        { where: { activityId: race.id, userId: resolvedKey } }
      ).catch((err: any) => {
        console.error(`[RaceManager] Error marking activity abandoned for user ${resolvedKey} in race ${race.id}:`, err);
      });
    } else {
      // Course non commencée : libérer le couloir sans considérer que c'est un abandon
      userStore.deleteActivityById(`${race.id}_${resolvedKey}`);
      userStore.deleteActivityById(`${race.id}_${cleanUserId}`);
      dbOp = (Activities as any).destroy({
        where: { activityId: race.id, userId: resolvedKey }
      }).catch((err: any) => {
        console.error(`[RaceManager] Error removing activity for user ${resolvedKey} before race start:`, err);
      });
    }

    const remainingParticipants = race.participants ? race.participants.size : 0;
    race.totalParticipants = remainingParticipants;

    // Si d'autres participants restent ou si le salon reste ouvert en attente
    socketGateway.broadcastPrivateRoomUpdate(race.id, {
      type: "PARTICIPANT_LEFT",
      userId: resolvedKey,
      rawUserId: cleanUserId,
      userName: leavingUserName,
      deviceToken: leavingDeviceToken,
      remainingParticipants
    });

    if (isPublic) {
      try {
        socketGateway.broadcast("race:public_participant_left", {
          raceId: race.id,
          userId: resolvedKey,
          rawUserId: cleanUserId,
          userName: leavingUserName,
          deviceToken: leavingDeviceToken,
          remainingParticipants,
          isPublicRace: true,
        });
      } catch {}

      (async () => {
        try {
          await dbOp;
          const rows = await this.getMergedRaceActivities(race.id);
          const activeRows = rows.filter((r: any) => {
            const st = typeof r.get === "function" ? r.get("status") : r.status;
            return st !== "abandoned";
          });
          const sorted = RaceManager.sortRanking(activeRows as any);
          socketGateway.broadcastLeaderboard(race.id, RaceManager.toLiveMetrics(sorted, race));
        } catch {}
      })();
    }

    if (isRunning) {
      void dbOp
        .then(() => this.checkRaceCompletionAfterAbandon(race.id, resolvedKey))
        .catch(() => {});
    }

    return { success: true, roomClosed: false, remainingParticipants };
  }

  public closePrivateRace(
    identifier: string,
    hostUserId?: string,
    isAdmin?: boolean
  ): { success: true; raceId: string } | { error: string; statusCode: number } {
    const race = this.findPrivateRace(identifier);
    if (!race) {
      return { error: "Salon privé introuvable ou déjà fermé.", statusCode: 404 };
    }
    if (!this.canManagePrivateRace(race, hostUserId, isAdmin)) {
      return { error: "Seul le créateur du salon peut fermer ce salon.", statusCode: 403 };
    }

    this.removePrivateRaceInternal(race);
    this.clearActivePrivateRoomForRace(race.id);
    socketGateway.broadcastRaceStatus(race.id, "ABANDONED");
    return { success: true, raceId: race.id };
  }

  private static normalizeActiveRoomUserId(userId?: string | null): string {
    const clean = userId ? String(userId).trim() : "";
    if (!clean) return "";
    const lower = clean.toLowerCase();
    if (lower === "anonymous" || lower.startsWith("guest_")) return "";
    return lower;
  }

  public setUserActivePrivateRoom(
    userIds: Array<string | undefined | null>,
    race: RaceState
  ): void {
    if (!race || !race.id) return;
    if (
      race.status === "COMPLETED" ||
      race.status === "ABANDONED" ||
      race.status === "STOPPED" ||
      race.status === "CANCELLED"
    ) {
      return;
    }
    const pin = String(race.pinCode || race.code || "").trim();
    if (!pin) return;

    const info: ActivePrivateRoomInfo = {
      roomId: race.id,
      pin,
      roomName: race.title || `Salon ${race.code || pin}`,
      distance: Number(race.targetDistance) || 2000,
      status: race.status,
      updatedAt: new Date(),
    };

    for (const rawId of userIds) {
      const key = RaceManager.normalizeActiveRoomUserId(rawId);
      if (key) {
        this.activePrivateRoomsByUserId.set(key, info);
      }
    }
  }

  public clearUserActivePrivateRoom(
    userIds: Array<string | undefined | null> | string,
    roomId?: string
  ): void {
    const list = Array.isArray(userIds) ? userIds : [userIds];
    for (const rawId of list) {
      const key = RaceManager.normalizeActiveRoomUserId(rawId);
      if (!key) continue;
      if (!roomId) {
        this.activePrivateRoomsByUserId.delete(key);
        continue;
      }
      const existing = this.activePrivateRoomsByUserId.get(key);
      if (existing && existing.roomId === roomId) {
        this.activePrivateRoomsByUserId.delete(key);
      }
    }
  }

  public clearActivePrivateRoomForRace(roomId: string): void {
    if (!roomId) return;
    for (const [key, info] of this.activePrivateRoomsByUserId.entries()) {
      if (info.roomId === roomId) {
        this.activePrivateRoomsByUserId.delete(key);
      }
    }
  }

  public getUserActivePrivateRoom(
    candidateUserIds: Array<string | undefined | null>
  ): ActivePrivateRoomInfo | null {
    for (const rawId of candidateUserIds) {
      const key = RaceManager.normalizeActiveRoomUserId(rawId);
      if (!key) continue;
      const entry = this.activePrivateRoomsByUserId.get(key);
      if (!entry) continue;
      const race = this.privateRacesById.get(entry.roomId);
      if (
        !race ||
        race.status === "COMPLETED" ||
        race.status === "ABANDONED" ||
        race.status === "STOPPED" ||
        race.status === "CANCELLED"
      ) {
        this.clearActivePrivateRoomForRace(entry.roomId);
        continue;
      }
      return {
        roomId: race.id,
        pin: String(race.pinCode || race.code || entry.pin).trim(),
        roomName: race.title || entry.roomName,
        distance: Number(race.targetDistance) || entry.distance,
        status: race.status,
        updatedAt: entry.updatedAt,
      };
    }
    return null;
  }

  public canManagePrivateRace(
    race: RaceState,
    hostUserId?: string,
    isAdmin?: boolean,
    options?: { strictOrganizerOnly?: boolean }
  ): boolean {
    const strict = Boolean(options?.strictOrganizerOnly);
    if (!strict && isAdmin) return true;
    if (!race.hostUserId || race.hostUserId === "anonymous") {
      return !strict;
    }
    const clean = hostUserId ? hostUserId.trim() : "";
    if (!clean || clean === "anonymous") return false;
    if (clean === race.hostUserId || (race.originalHostUserId && clean === race.originalHostUserId)) {
      return true;
    }
    const cleanLower = clean.toLowerCase();
    if (race.hostUserId.toLowerCase() === cleanLower || (race.originalHostUserId && race.originalHostUserId.toLowerCase() === cleanLower)) {
      return true;
    }
    if (!strict && race.hostUserName && race.hostUserName.toLowerCase() === cleanLower) {
      return true;
    }
    const user = userStore.findUserSync(clean);
    if (user && (user.id === race.hostUserId || user.login?.toLowerCase() === race.hostUserId.toLowerCase() || (race.originalHostUserId && (user.id === race.originalHostUserId || user.login?.toLowerCase() === race.originalHostUserId.toLowerCase())))) {
      return true;
    }
    if (!strict) {
      const hostUser = userStore.findUserSync(race.hostUserId);
      if (hostUser && (hostUser.login?.toLowerCase() === cleanLower || hostUser.name?.toLowerCase() === cleanLower)) {
        return true;
      }
    }
    return false;
  }

  public updateParticipantKayak(userId: string, kayak: KayakCustomization): void {
    const cleanId = String(userId || "").trim();
    if (!cleanId) return;

    const pub = this.getCurrentPublicRace();
    if (pub && pub.participants && pub.participants.has(cleanId)) {
      const p = pub.participants.get(cleanId);
      if (p) {
        p.kayak = kayak;
      }
    }

    for (const race of this.privateRacesById.values()) {
      if (race?.participants?.has(cleanId)) {
        const p = race.participants.get(cleanId);
        if (p) {
          p.kayak = kayak;
        }
      }
    }
  }

  private removePrivateRaceInternal(race: RaceState, finalStatus: RaceState["status"] = "ABANDONED"): void {
    race.status = finalStatus;
    if (race.pinCode) {
      this.pinToRaceMap.delete(race.pinCode);
    }
    if (race.code) {
      this.privateRaces.delete(race.code);
    }
    this.privateRacesById.delete(race.id);
  }

  public setPermanentRaceFinishedHandler(
    handler: (permanentRoomId: string, raceId: string, status: string) => void
  ): void {
    this.onPermanentRaceFinished = handler;
  }

  public reservePermanentPin(pin: string): void {
    const clean = String(pin || "").trim().toUpperCase();
    if (clean) {
      this.reservedPins.add(clean);
    }
  }

  public releasePermanentPin(pin: string): void {
    const clean = String(pin || "").trim().toUpperCase();
    if (clean) {
      this.reservedPins.delete(clean);
    }
  }

  public isPermanentPinReserved(pin: string): boolean {
    const clean = String(pin || "").trim().toUpperCase();
    return Boolean(clean && this.reservedPins.has(clean));
  }

  public isPinInUseByClassicRoom(pin: string): boolean {
    const clean = String(pin || "").trim().toUpperCase();
    if (!clean) return false;
    const mapped = this.pinToRaceMap.get(clean);
    if (mapped) {
      const existing = this.privateRacesById.get(mapped.raceId);
      if (existing && !existing.isPermanent && !["COMPLETED", "STOPPED", "CANCELLED", "ABANDONED"].includes(existing.status)) {
        return true;
      }
    }
    return this.guestTicketsByPin.has(clean);
  }

  public registerPermanentRaceState(raceState: RaceState): void {
    const pin = raceState.pinCode ? raceState.pinCode.toUpperCase() : "";
    if (pin) {
      this.reservePermanentPin(pin);
      this.pinToRaceMap.set(pin, { raceId: raceState.id, lane: 1 });
    }
    this.privateRaces.set(raceState.code || pin.toLowerCase() || raceState.id, raceState);
    this.privateRacesById.set(raceState.id, raceState);
  }

  public unregisterPermanentRaceState(raceId: string, pinCode?: string): void {
    const existing = this.privateRacesById.get(raceId);
    if (existing) {
      if (existing.code) this.privateRaces.delete(existing.code);
      this.privateRacesById.delete(raceId);
    }
    const pin = (pinCode || existing?.pinCode || "").toUpperCase();
    if (pin) {
      const mapped = this.pinToRaceMap.get(pin);
      if (mapped && mapped.raceId === raceId) {
        this.pinToRaceMap.delete(pin);
      }
    }
  }

  private generateUniquePinCode(avoidPin?: string): string {
    const chars = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ";
    const avoidUpper = avoidPin ? avoidPin.toUpperCase() : undefined;
    for (let attempt = 0; attempt < 200; attempt++) {
      let candidate = "";
      for (let i = 0; i < 5; i++) {
        candidate += chars[Math.floor(Math.random() * chars.length)];
      }
      if (
        candidate !== avoidUpper &&
        !this.pinToRaceMap.has(candidate) &&
        !this.guestTicketsByPin.has(candidate) &&
        !this.reservedPins.has(candidate)
      ) {
        return candidate;
      }
    }
    let fallback = "";
    for (let i = 0; i < 5; i++) {
      fallback += chars[Math.floor(Math.random() * chars.length)];
    }
    return fallback;
  }

  private generateUniqueMeetCode(): string {
    const chars = "abcdefghijklmnopqrstuvwxyz";
    const segment = (len: number) =>
      Array.from({ length: len }, () => chars[Math.floor(Math.random() * chars.length)]).join("");
    for (let attempt = 0; attempt < 100; attempt++) {
      const candidate = `${segment(3)}-${segment(3)}-${segment(3)}`;
      if (!this.privateRaces.has(candidate)) {
        return candidate;
      }
    }
    return `${segment(3)}-${segment(3)}-${segment(3)}`;
  }
}

export default RaceManager.getInstance();

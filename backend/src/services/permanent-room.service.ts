import { randomUUID } from "crypto";
import db from "../models";
import { PermanentRoomAttributes } from "../models/permanent-room.model";
import { RaceManager, RaceState } from "./race-manager.service";
import socketGateway from "../websocket/socket.gateway";
import { normalizeScenery } from "../utils/scenery.util";
import { buildShareableRoomUrl } from "../utils/room-link.util";
import {
  DEFAULT_OPEN_BEFORE_START_MINUTES,
  DEFAULT_PERMANENT_TIMEZONE,
  PERMANENT_ROOM_MAX_PARTICIPANTS,
  PERMANENT_ROOM_START_COUNTDOWN_SECONDS,
  PermanentRecurrenceMode,
  PermanentRoomWindowState,
  computeNextOccurrence,
  computePermanentRoomWindow,
  formatOccurrenceDisplay,
  formatOpenWindowMinutes,
  normalizeAndValidatePermanentPin,
  normalizeOpenBeforeStartMinutes,
  normalizeTimezone,
  parseTimeOfDay,
  validateOpenBeforeStartMinutes,
} from "../utils/recurrence.util";

const PermanentRooms = db.permanentRooms;
const Races = db.races;

export const PERMANENT_ROOM_AUTO_START_GRACE_MS = 5 * 60 * 1000; // 5 minutes grace period after lockedAt

export interface PermanentRoomInput {
  pinCode?: string;
  title?: string;
  scenery?: string;
  targetDistance?: number;
  maxDurationMinutes?: number;
  maxParticipants?: number;
  noShowTimeoutMinutes?: number;
  openBeforeStartMinutes?: number | null;
  autoStartEnabled?: boolean;
  isActive?: boolean;
  recurrenceMode?: PermanentRecurrenceMode;
  weekdays?: number[];
  intervalDays?: number | null;
  timeOfDay?: string;
  anchorDate?: string | null;
  timezone?: string;
}

export interface PermanentRoomDTO extends PermanentRoomAttributes {
  openBeforeStartMinutes: number;
  autoStartEnabled: boolean;
  connectedCount: number;
  currentRaceStatus: string | null;
  isOpenForJoin: boolean;
  windowState: PermanentRoomWindowState;
  opensAt: string | null;
  lockedAt: string | null;
  formattedNextStart: string;
  formattedOpenWindow: string;
  shareUrl: string;
  countdownSeconds: number;
}

export interface PermanentJoinEvaluation {
  matched: boolean;
  allowed?: boolean;
  statusCode?: number;
  errorCode?:
    | "PERMANENT_ROOM_DISABLED"
    | "ROOM_NOT_OPEN_YET"
    | "ROOM_LOCKED_STARTED"
    | "PERMANENT_ROOM_FULL";
  message?: string;
  room?: PermanentRoomAttributes;
  race?: RaceState;
  nextStartAt?: string | null;
  opensAt?: string | null;
  lockedAt?: string | null;
  openBeforeStartMinutes?: number;
  autoStartEnabled?: boolean;
  formattedNextStart?: string;
  timezone?: string;
  maxParticipants?: number;
  currentParticipants?: number;
}

export class PermanentRoomService {
  private static instance: PermanentRoomService;
  private raceManager: RaceManager;
  private cache: Map<string, PermanentRoomAttributes> = new Map(); // id -> room
  private pinToRoomId: Map<string, string> = new Map(); // PIN -> id
  private schedulerTimer: NodeJS.Timeout | null = null;
  private tickBusy = false;

  private constructor() {
    this.raceManager = RaceManager.getInstance();
    this.raceManager.setPermanentRaceFinishedHandler((permanentRoomId, raceId, status) => {
      void this.onRaceFinished(permanentRoomId, raceId, status);
    });
  }

  public static getInstance(): PermanentRoomService {
    if (!PermanentRoomService.instance) {
      PermanentRoomService.instance = new PermanentRoomService();
    }
    return PermanentRoomService.instance;
  }

  public getPublicOrigin(): string {
    return (process.env.FRONTEND_URL || process.env.APP_URL || "https://rowerrace.com").replace(/\/+$/, "");
  }

  /**
   * Initialise les salons permanents depuis la BDD, réserve tous les PIN et démarre le planificateur.
   */
  public async init(): Promise<void> {
    try {
      await PermanentRooms.sync();
    } catch (syncErr) {
      console.warn("[PermanentRoomService] sync warning:", syncErr);
    }

    try {
      const rows = await PermanentRooms.findAll();
      this.cache.clear();
      this.pinToRoomId.clear();

      for (const row of rows) {
        const plain = row.get({ plain: true }) as PermanentRoomAttributes;
        const normalizedPin = normalizeAndValidatePermanentPin(plain.pinCode);
        if (!normalizedPin) continue;
        plain.pinCode = normalizedPin;
        plain.openBeforeStartMinutes = normalizeOpenBeforeStartMinutes(plain.openBeforeStartMinutes);
        plain.autoStartEnabled = Boolean(plain.autoStartEnabled);

        this.cache.set(plain.id, plain);
        this.pinToRoomId.set(normalizedPin, plain.id);
        this.raceManager.reservePermanentPin(normalizedPin);

        // Si le salon est actif mais sans nextStartAt valide, recalculer
        if (plain.isActive && (!plain.nextStartAt || Number.isNaN(new Date(plain.nextStartAt).getTime()))) {
          plain.nextStartAt = computeNextOccurrence(plain, new Date());
          await this.persistFields(plain.id, { nextStartAt: plain.nextStartAt });
        }
      }

      console.log(`[PermanentRoomService] Loaded ${this.cache.size} permanent room(s).`);
    } catch (err) {
      console.error("[PermanentRoomService] Failed to load permanent rooms:", err);
    }

    this.startScheduler();
    await this.tick();
  }

  public startScheduler(): void {
    if (this.schedulerTimer) return;
    this.schedulerTimer = setInterval(() => {
      void this.tick();
    }, 15_000);
    if (typeof this.schedulerTimer.unref === "function") {
      this.schedulerTimer.unref();
    }
  }

  public stopScheduler(): void {
    if (this.schedulerTimer) {
      clearInterval(this.schedulerTimer);
      this.schedulerTimer = null;
    }
  }

  /**
   * Boucle de supervision : ouvre les occurrences échues et expire celles jamais lancées (no-show).
   */
  public async tick(now: Date = new Date()): Promise<void> {
    if (this.tickBusy) return;
    this.tickBusy = true;
    try {
      for (const room of Array.from(this.cache.values())) {
        if (!room.isActive) continue;

        if (room.currentRaceId) {
          const live = this.raceManager.getRaceById(room.currentRaceId);
          if (!live || ["COMPLETED", "STOPPED", "CANCELLED", "ABANDONED"].includes(live.status)) {
            await this.onRaceFinished(room.id, room.currentRaceId, live?.status || "COMPLETED", now);
            continue;
          }

          // Départ automatique ou expiration no-show en LOBBY
          if (live.status === "LOBBY") {
            const openBeforeStartMinutes = normalizeOpenBeforeStartMinutes(room.openBeforeStartMinutes);
            const opensAtBase = live.scheduledStartTime || room.nextStartAt || live.createdAt || now;
            const lockedAt = live.permanentLockedAt
              ? new Date(live.permanentLockedAt)
              : new Date(new Date(opensAtBase).getTime() + openBeforeStartMinutes * 60 * 1000);

            if (room.autoStartEnabled && !Number.isNaN(lockedAt.getTime()) && now.getTime() >= lockedAt.getTime()) {
              const participantCount = live.participants?.size || 0;
              if (participantCount === 0) {
                console.log(`[PermanentRoomService] Auto-start skipped (0 participant) for ${room.pinCode} (${room.id}). Advancing to next occurrence.`);
                await this.skipToNextOccurrence(room.id, now);
                continue;
              }
              if (now.getTime() > lockedAt.getTime() + PERMANENT_ROOM_AUTO_START_GRACE_MS) {
                console.log(`[PermanentRoomService] Auto-start grace period expired (> 5 min) for ${room.pinCode} (${room.id}). Advancing to next occurrence.`);
                await this.skipToNextOccurrence(room.id, now);
                continue;
              }
              console.log(`[PermanentRoomService] Auto-start triggered at lockedAt for ${room.pinCode} (${room.id}) with ${participantCount} participant(s).`);
              try {
                await this.triggerStart(room.id);
              } catch (startErr) {
                console.warn(`[PermanentRoomService] Auto-start skipped for ${room.pinCode}:`, startErr);
              }
              continue;
            }

            const openedAtMs = (live.permanentOpenedAt || live.createdAt || now).getTime();
            const timeoutMs = Math.max(15, Number(room.noShowTimeoutMinutes) || 120) * 60 * 1000;
            if (now.getTime() >= openedAtMs + timeoutMs) {
              console.log(`[PermanentRoomService] No-show timeout reached for ${room.pinCode} (${room.id}). Advancing to next occurrence.`);
              await this.skipToNextOccurrence(room.id, now);
            }
          }
          continue;
        }

        // Aucune occurrence ouverte : vérifier si l'heure d'ouverture est atteinte
        const nextStart = room.nextStartAt ? new Date(room.nextStartAt) : null;
        if (nextStart && !Number.isNaN(nextStart.getTime()) && now.getTime() >= nextStart.getTime()) {
          await this.openOccurrence(room, now);
        }
      }
    } catch (err) {
      console.error("[PermanentRoomService] tick error:", err);
    } finally {
      this.tickBusy = false;
    }
  }

  public getRoomById(id: string): PermanentRoomAttributes | null {
    return this.cache.get(String(id || "").trim()) || null;
  }

  public getRoomByPin(rawPin: string): PermanentRoomAttributes | null {
    const clean = normalizeAndValidatePermanentPin(rawPin);
    if (!clean) return null;
    const id = this.pinToRoomId.get(clean);
    return id ? this.cache.get(id) || null : null;
  }

  public listRooms(): PermanentRoomDTO[] {
    return Array.from(this.cache.values())
      .sort((a, b) => {
        const ta = a.nextStartAt ? new Date(a.nextStartAt).getTime() : Number.MAX_SAFE_INTEGER;
        const tb = b.nextStartAt ? new Date(b.nextStartAt).getTime() : Number.MAX_SAFE_INTEGER;
        return ta - tb;
      })
      .map((room) => this.toDTO(room));
  }

  public toDTO(room: PermanentRoomAttributes, now: Date = new Date()): PermanentRoomDTO {
    const live = room.currentRaceId ? this.raceManager.getRaceById(room.currentRaceId) : null;
    const isActiveLive = Boolean(live && !["COMPLETED", "STOPPED", "CANCELLED", "ABANDONED"].includes(live.status));
    const connectedCount = isActiveLive ? (live?.participants?.size || 0) : 0;
    const nextStartDate = room.nextStartAt ? new Date(room.nextStartAt) : null;
    const openBeforeStartMinutes = normalizeOpenBeforeStartMinutes(room.openBeforeStartMinutes);
    const windowEval = computePermanentRoomWindow(
      nextStartDate,
      openBeforeStartMinutes,
      now,
      isActiveLive ? live?.status : null
    );
    const isOpenForJoin = Boolean(
      room.isActive &&
      isActiveLive &&
      live?.status === "LOBBY" &&
      windowEval.isOpen
    );

    return {
      ...room,
      openBeforeStartMinutes,
      autoStartEnabled: Boolean(room.autoStartEnabled),
      connectedCount,
      currentRaceStatus: isActiveLive ? (live?.status || null) : null,
      isOpenForJoin,
      windowState: room.isActive ? windowEval.state : "locked",
      opensAt: windowEval.opensAt ? windowEval.opensAt.toISOString() : null,
      lockedAt: windowEval.lockedAt ? windowEval.lockedAt.toISOString() : null,
      formattedNextStart: formatOccurrenceDisplay(nextStartDate, room.timezone),
      formattedOpenWindow: formatOpenWindowMinutes(openBeforeStartMinutes),
      shareUrl: buildShareableRoomUrl(this.getPublicOrigin(), room.pinCode),
      countdownSeconds: PERMANENT_ROOM_START_COUNTDOWN_SECONDS,
    };
  }

  public async createRoom(input: PermanentRoomInput, adminUserId?: string): Promise<PermanentRoomDTO> {
    const pinCode = normalizeAndValidatePermanentPin(input.pinCode);
    if (!pinCode) {
      const err: any = new Error("Le code PIN permanent doit contenir exactement 5 caractères alphanumériques (A-Z, 0-9).");
      err.statusCode = 400;
      throw err;
    }

    if (this.pinToRoomId.has(pinCode) || this.raceManager.isPermanentPinReserved(pinCode)) {
      const err: any = new Error(`Le code PIN ${pinCode} est déjà réservé par un autre salon permanent.`);
      err.statusCode = 409;
      throw err;
    }
    if (this.raceManager.isPinInUseByClassicRoom(pinCode)) {
      const err: any = new Error(`Le code PIN ${pinCode} est actuellement utilisé par un salon privé classique. Veuillez en choisir un autre.`);
      err.statusCode = 409;
      throw err;
    }

    const title = String(input.title || "Événement RowerRace").trim().slice(0, 128) || "Événement RowerRace";
    const scenery = normalizeScenery(input.scenery || "nature");
    const targetDistance = Math.max(500, Math.min(100000, Math.round(Number(input.targetDistance) || 10000)));
    const maxDurationMinutes = Math.max(5, Math.min(360, Math.round(Number(input.maxDurationMinutes) || 60)));
    const maxParticipants = Math.max(1, Math.min(PERMANENT_ROOM_MAX_PARTICIPANTS, Math.round(Number(input.maxParticipants) || 100)));
    const noShowTimeoutMinutes = Math.max(15, Math.min(720, Math.round(Number(input.noShowTimeoutMinutes) || 120)));
    const openWindowCheck = validateOpenBeforeStartMinutes(input.openBeforeStartMinutes, true);
    if (!openWindowCheck.valid) {
      const err: any = new Error(openWindowCheck.error || "Fenêtre d'ouverture invalide.");
      err.statusCode = 400;
      throw err;
    }
    const openBeforeStartMinutes = openWindowCheck.value ?? DEFAULT_OPEN_BEFORE_START_MINUTES;
    const recurrenceMode: PermanentRecurrenceMode = input.recurrenceMode === "interval_days" ? "interval_days" : "weekly";
    const timeParsed = parseTimeOfDay(input.timeOfDay || "10:00");
    if (!timeParsed) {
      const err: any = new Error("Heure de rendez-vous invalide (format attendu : HH:mm).");
      err.statusCode = 400;
      throw err;
    }

    const weekdays = Array.isArray(input.weekdays) && input.weekdays.length > 0
      ? Array.from(new Set(input.weekdays.map((d) => Number(d)).filter((d) => Number.isInteger(d) && d >= 0 && d <= 6))).sort((a, b) => a - b)
      : [0];
    const intervalDays = recurrenceMode === "interval_days"
      ? Math.max(1, Math.min(365, Math.round(Number(input.intervalDays) || 7)))
      : null;
    const anchorDate = recurrenceMode === "interval_days"
      ? (String(input.anchorDate || "").trim() || new Date().toISOString().slice(0, 10))
      : null;
    const timezone = normalizeTimezone(input.timezone || DEFAULT_PERMANENT_TIMEZONE);
    const isActive = input.isActive !== false;
    const autoStartEnabled = Boolean(input.autoStartEnabled);

    const nextStartAt = computeNextOccurrence(
      {
        recurrenceMode,
        weekdays,
        intervalDays,
        timeOfDay: timeParsed.normalized,
        anchorDate,
        timezone,
      },
      new Date()
    );

    const record: PermanentRoomAttributes = {
      id: `PERM_${randomUUID().slice(0, 12).toUpperCase()}`,
      pinCode,
      title,
      scenery,
      targetDistance,
      maxDurationMinutes,
      maxParticipants,
      noShowTimeoutMinutes,
      openBeforeStartMinutes,
      autoStartEnabled,
      isActive,
      recurrenceMode,
      weekdays,
      intervalDays,
      timeOfDay: timeParsed.normalized,
      anchorDate,
      timezone,
      nextStartAt,
      currentRaceId: null,
      lastRaceId: null,
      createdByUserId: adminUserId || null,
    };

    try {
      await PermanentRooms.create(record);
    } catch (dbErr) {
      console.error("[PermanentRoomService] DB create error:", dbErr);
      throw dbErr;
    }

    this.cache.set(record.id, record);
    this.pinToRoomId.set(pinCode, record.id);
    this.raceManager.reservePermanentPin(pinCode);

    return this.toDTO(record);
  }

  public async updateRoom(id: string, input: PermanentRoomInput): Promise<PermanentRoomDTO> {
    const existing = this.cache.get(id);
    if (!existing) {
      const err: any = new Error("Salon permanent introuvable.");
      err.statusCode = 404;
      throw err;
    }

    const updated: PermanentRoomAttributes = { ...existing };

    if (input.title !== undefined) {
      updated.title = String(input.title).trim().slice(0, 128) || existing.title;
    }
    if (input.scenery !== undefined) {
      updated.scenery = normalizeScenery(input.scenery);
    }
    if (input.targetDistance !== undefined) {
      updated.targetDistance = Math.max(500, Math.min(100000, Math.round(Number(input.targetDistance) || existing.targetDistance)));
    }
    if (input.maxDurationMinutes !== undefined) {
      updated.maxDurationMinutes = Math.max(5, Math.min(360, Math.round(Number(input.maxDurationMinutes) || existing.maxDurationMinutes)));
    }
    if (input.maxParticipants !== undefined) {
      updated.maxParticipants = Math.max(1, Math.min(PERMANENT_ROOM_MAX_PARTICIPANTS, Math.round(Number(input.maxParticipants) || existing.maxParticipants)));
    }
    if (input.noShowTimeoutMinutes !== undefined) {
      updated.noShowTimeoutMinutes = Math.max(15, Math.min(720, Math.round(Number(input.noShowTimeoutMinutes) || existing.noShowTimeoutMinutes)));
    }
    if (input.openBeforeStartMinutes !== undefined) {
      const openWindowCheck = validateOpenBeforeStartMinutes(input.openBeforeStartMinutes, true);
      if (!openWindowCheck.valid) {
        const err: any = new Error(openWindowCheck.error || "Fenêtre d'ouverture invalide.");
        err.statusCode = 400;
        throw err;
      }
      updated.openBeforeStartMinutes = openWindowCheck.value ?? DEFAULT_OPEN_BEFORE_START_MINUTES;
    }
    if (input.autoStartEnabled !== undefined) {
      updated.autoStartEnabled = Boolean(input.autoStartEnabled);
    }
    if (input.isActive !== undefined) {
      updated.isActive = Boolean(input.isActive);
    }

    let scheduleChanged = false;
    if (input.recurrenceMode !== undefined) {
      updated.recurrenceMode = input.recurrenceMode === "interval_days" ? "interval_days" : "weekly";
      scheduleChanged = true;
    }
    if (input.weekdays !== undefined && Array.isArray(input.weekdays)) {
      const cleanDays = Array.from(new Set(input.weekdays.map((d) => Number(d)).filter((d) => Number.isInteger(d) && d >= 0 && d <= 6))).sort((a, b) => a - b);
      updated.weekdays = cleanDays.length > 0 ? cleanDays : [0];
      scheduleChanged = true;
    }
    if (input.intervalDays !== undefined) {
      updated.intervalDays = input.intervalDays === null ? null : Math.max(1, Math.min(365, Math.round(Number(input.intervalDays) || 7)));
      scheduleChanged = true;
    }
    if (input.timeOfDay !== undefined) {
      const parsed = parseTimeOfDay(input.timeOfDay);
      if (!parsed) {
        const err: any = new Error("Heure de rendez-vous invalide (format attendu : HH:mm).");
        err.statusCode = 400;
        throw err;
      }
      updated.timeOfDay = parsed.normalized;
      scheduleChanged = true;
    }
    if (input.anchorDate !== undefined) {
      updated.anchorDate = input.anchorDate ? String(input.anchorDate).trim().slice(0, 10) : null;
      scheduleChanged = true;
    }
    if (input.timezone !== undefined) {
      updated.timezone = normalizeTimezone(input.timezone);
      scheduleChanged = true;
    }

    if (scheduleChanged || !updated.nextStartAt) {
      updated.nextStartAt = computeNextOccurrence(updated, new Date());
    }

    // Si désactivé pendant un LOBBY en attente, on clôture l'occurrence courante
    if (!updated.isActive && updated.currentRaceId) {
      const live = this.raceManager.getRaceById(updated.currentRaceId);
      if (live && live.status === "LOBBY") {
        this.raceManager.unregisterPermanentRaceState(live.id, updated.pinCode);
        await Races.update({ status: "cancelled" }, { where: { id: live.id } }).catch(() => {});
        socketGateway.broadcastRaceStatus(live.id, "CANCELLED", { reason: "permanent_room_disabled", roomClosed: true });
        updated.currentRaceId = null;
      }
    }

    // Synchroniser les paramètres sur la course en LOBBY si ouverte
    if (updated.currentRaceId) {
      const live = this.raceManager.getRaceById(updated.currentRaceId);
      if (live && live.status === "LOBBY") {
        live.title = updated.title;
        live.scenery = normalizeScenery(updated.scenery);
        live.targetDistance = updated.targetDistance;
        live.maxDurationMinutes = updated.maxDurationMinutes;
        live.maxParticipants = updated.maxParticipants;
        live.permanentTimezone = updated.timezone;
        live.permanentNoShowTimeoutMinutes = updated.noShowTimeoutMinutes;
        live.permanentOpenBeforeStartMinutes = normalizeOpenBeforeStartMinutes(updated.openBeforeStartMinutes);
        live.permanentAutoStartEnabled = Boolean(updated.autoStartEnabled);
        if (live.scheduledStartTime) {
          live.permanentLockedAt = new Date(
            live.scheduledStartTime.getTime() + live.permanentOpenBeforeStartMinutes * 60 * 1000
          );
        }
      }
    }

    await this.persistFields(id, {
      title: updated.title,
      scenery: updated.scenery,
      targetDistance: updated.targetDistance,
      maxDurationMinutes: updated.maxDurationMinutes,
      maxParticipants: updated.maxParticipants,
      noShowTimeoutMinutes: updated.noShowTimeoutMinutes,
      openBeforeStartMinutes: normalizeOpenBeforeStartMinutes(updated.openBeforeStartMinutes),
      autoStartEnabled: Boolean(updated.autoStartEnabled),
      isActive: updated.isActive,
      recurrenceMode: updated.recurrenceMode,
      weekdays: updated.weekdays,
      intervalDays: updated.intervalDays,
      timeOfDay: updated.timeOfDay,
      anchorDate: updated.anchorDate,
      timezone: updated.timezone,
      nextStartAt: updated.nextStartAt,
      currentRaceId: updated.currentRaceId,
    });

    this.cache.set(id, updated);
    return this.toDTO(updated);
  }

  public async toggleRoom(id: string, isActive?: boolean): Promise<PermanentRoomDTO> {
    const existing = this.cache.get(id);
    if (!existing) {
      const err: any = new Error("Salon permanent introuvable.");
      err.statusCode = 404;
      throw err;
    }
    const nextState = typeof isActive === "boolean" ? isActive : !existing.isActive;
    return this.updateRoom(id, { isActive: nextState });
  }

  public async deleteRoom(id: string): Promise<void> {
    const existing = this.cache.get(id);
    if (!existing) {
      const err: any = new Error("Salon permanent introuvable.");
      err.statusCode = 404;
      throw err;
    }

    if (existing.currentRaceId) {
      const live = this.raceManager.getRaceById(existing.currentRaceId);
      if (live && live.status === "LOBBY") {
        this.raceManager.unregisterPermanentRaceState(live.id, existing.pinCode);
        await Races.update({ status: "cancelled" }, { where: { id: live.id } }).catch(() => {});
        socketGateway.broadcastRaceStatus(live.id, "CANCELLED", { reason: "permanent_room_deleted", roomClosed: true });
      }
    }

    await PermanentRooms.destroy({ where: { id } }).catch(() => {});
    this.cache.delete(id);
    this.pinToRoomId.delete(existing.pinCode);
    // La suppression libère le PIN, mais les sessions/classements passés restent en BDD
    this.raceManager.releasePermanentPin(existing.pinCode);
  }

  /**
   * Ouvre une nouvelle occurrence de course (RaceSession + RaceState en LOBBY).
   */
  public async openOccurrence(room: PermanentRoomAttributes, now: Date = new Date()): Promise<RaceState> {
    if (room.currentRaceId) {
      const existingLive = this.raceManager.getRaceById(room.currentRaceId);
      if (existingLive && !["COMPLETED", "STOPPED", "CANCELLED", "ABANDONED"].includes(existingLive.status)) {
        return existingLive;
      }
    }

    const raceId = `PERM_RACE_${room.pinCode}_${now.toISOString().replace(/[-:TZ.]/g, "").slice(0, 14)}`;
    const scheduledStart = room.nextStartAt ? new Date(room.nextStartAt) : now;
    const openBeforeStartMinutes = normalizeOpenBeforeStartMinutes(room.openBeforeStartMinutes);
    const permanentLockedAt = new Date(scheduledStart.getTime() + openBeforeStartMinutes * 60 * 1000);

    const raceState: RaceState = {
      id: raceId,
      code: room.pinCode.toLowerCase(),
      pinCode: room.pinCode,
      title: room.title,
      type: "PRIVATE_INVITE",
      status: "LOBBY",
      targetDistance: room.targetDistance,
      maxParticipants: room.maxParticipants,
      maxDurationMinutes: room.maxDurationMinutes,
      lobbyEndsAt: new Date(now.getTime() + (room.noShowTimeoutMinutes || 120) * 60 * 1000),
      startMode: "manual",
      scheduledStartTime: scheduledStart,
      timezone: room.timezone,
      autoStart: false,
      hasBots: false,
      isDuel1v1: false,
      isSolo: false,
      gameMode: "multi",
      requiresSubscription: false,
      scenery: normalizeScenery(room.scenery),
      hostUserId: room.createdByUserId || undefined,
      hostParticipates: false,
      adminAsSpectator: true,
      isPermanent: true,
      permanentRoomId: room.id,
      permanentOpenedAt: now,
      permanentNextStartAt: scheduledStart,
      permanentTimezone: room.timezone,
      permanentNoShowTimeoutMinutes: room.noShowTimeoutMinutes,
      permanentOpenBeforeStartMinutes: openBeforeStartMinutes,
      permanentAutoStartEnabled: Boolean(room.autoStartEnabled),
      permanentLockedAt,
      createdAt: now,
      participants: new Map(),
      pendingParticipants: new Map(),
      rejectedParticipants: new Set(),
    };

    try {
      await Races.create({
        id: raceId,
        title: room.title,
        targetDistance: room.targetDistance,
        startTime: scheduledStart,
        intervalMinutes: 0,
        maxDurationMinutes: room.maxDurationMinutes,
        status: "waiting",
        hasBots: false,
        totalParticipants: 0,
        hostUserId: room.createdByUserId || undefined,
        scenery: normalizeScenery(room.scenery),
        permanentRoomId: room.id,
      });
    } catch (err) {
      console.warn(`[PermanentRoomService] Could not persist RaceSession ${raceId}:`, err);
    }

    this.raceManager.registerPermanentRaceState(raceState);
    room.currentRaceId = raceId;
    this.cache.set(room.id, room);
    await this.persistFields(room.id, { currentRaceId: raceId });

    console.log(`[PermanentRoomService] Opened occurrence ${raceId} for permanent room ${room.pinCode}`);
    return raceState;
  }

  /**
   * Déclenche le départ maîtrisé par l'administrateur avec décompte obligatoire de 15 secondes.
   */
  public async triggerStart(idOrPin: string, _adminUserId?: string): Promise<{
    race: RaceState;
    countdownSeconds: number;
    startAtServerMs: number;
  }> {
    const room = this.getRoomById(idOrPin) || this.getRoomByPin(idOrPin);
    if (!room) {
      const err: any = new Error("Salon permanent introuvable.");
      err.statusCode = 404;
      throw err;
    }

    if (!room.isActive) {
      const err: any = new Error("Ce salon permanent est actuellement désactivé.");
      err.statusCode = 403;
      throw err;
    }

    if (!room.currentRaceId) {
      const err: any = new Error("Aucune session ouverte pour ce salon permanent. L'heure d'ouverture n'est pas encore atteinte.");
      err.statusCode = 409;
      throw err;
    }

    const race = this.raceManager.getRaceById(room.currentRaceId);
    if (!race) {
      const err: any = new Error("Session active introuvable.");
      err.statusCode = 404;
      throw err;
    }

    if (race.status !== "LOBBY") {
      const err: any = new Error("Le départ a déjà été déclenché pour cette session.");
      err.statusCode = 409;
      throw err;
    }

    race.manualStartTriggered = true;
    const countdownSeconds = PERMANENT_ROOM_START_COUNTDOWN_SECONDS;
    this.raceManager.enterCountdownState(race, countdownSeconds);
    const startAtServerMs = race.startAtServerMs || (Date.now() + countdownSeconds * 1000);

    return { race, countdownSeconds, startAtServerMs };
  }

  /**
   * Annule l'occurrence courante (ex. expiration no-show ou action admin) et planifie la suivante.
   */
  public async skipToNextOccurrence(id: string, now: Date = new Date()): Promise<PermanentRoomDTO> {
    const room = this.cache.get(id);
    if (!room) {
      const err: any = new Error("Salon permanent introuvable.");
      err.statusCode = 404;
      throw err;
    }

    if (room.currentRaceId) {
      const live = this.raceManager.getRaceById(room.currentRaceId);
      if (live) {
        this.raceManager.unregisterPermanentRaceState(live.id, room.pinCode);
        await Races.update({ status: "cancelled" }, { where: { id: live.id } }).catch(() => {});
        socketGateway.broadcastRaceStatus(live.id, "CANCELLED", { reason: "permanent_room_skipped", roomClosed: true });
      }
      room.lastRaceId = room.currentRaceId;
      room.currentRaceId = null;
    }

    room.nextStartAt = computeNextOccurrence(room, now);
    this.cache.set(room.id, room);
    await this.persistFields(room.id, {
      currentRaceId: null,
      lastRaceId: room.lastRaceId,
      nextStartAt: room.nextStartAt,
    });

    return this.toDTO(room);
  }

  /**
   * Appelé automatiquement à la fin d'une course issue d'un salon permanent.
   */
  public async onRaceFinished(
    permanentRoomId: string,
    raceId: string,
    _status: string,
    now: Date = new Date()
  ): Promise<void> {
    const room = this.cache.get(permanentRoomId);
    if (!room) return;
    if (room.currentRaceId && room.currentRaceId !== raceId) return;

    const nextStartAt = computeNextOccurrence(room, now);
    room.lastRaceId = raceId;
    room.currentRaceId = null;
    room.nextStartAt = nextStartAt;
    this.cache.set(room.id, room);

    await this.persistFields(room.id, {
      currentRaceId: null,
      lastRaceId: raceId,
      nextStartAt,
    });

    console.log(`[PermanentRoomService] Room ${room.pinCode} finished race ${raceId}. Next occurrence: ${nextStartAt.toISOString()}`);
  }

  /**
   * Contrôle strict d'accès lors d'un joinRoom (PIN ou lien /r/<PIN>).
   */
  public async evaluateJoinAccess(
    rawCode: string,
    userId: string,
    isAdmin = false,
    now: Date = new Date()
  ): Promise<PermanentJoinEvaluation> {
    const room = this.getRoomByPin(rawCode);
    if (!room) {
      return { matched: false };
    }

    const nextStartDate = room.nextStartAt ? new Date(room.nextStartAt) : null;
    const formattedNextStart = formatOccurrenceDisplay(nextStartDate, room.timezone);
    const openBeforeStartMinutes = normalizeOpenBeforeStartMinutes(room.openBeforeStartMinutes);
    const windowEval = computePermanentRoomWindow(nextStartDate, openBeforeStartMinutes, now, null);
    const opensAtIso = windowEval.opensAt ? windowEval.opensAt.toISOString() : null;
    const lockedAtIso = windowEval.lockedAt ? windowEval.lockedAt.toISOString() : null;

    if (!room.isActive) {
      return {
        matched: true,
        allowed: false,
        statusCode: 403,
        errorCode: "PERMANENT_ROOM_DISABLED",
        message: "Cet événement permanent est temporairement suspendu.",
        room,
        nextStartAt: nextStartDate?.toISOString() || null,
        opensAt: opensAtIso,
        lockedAt: lockedAtIso,
        openBeforeStartMinutes,
        formattedNextStart,
        timezone: room.timezone,
      };
    }

    let live = room.currentRaceId ? this.raceManager.getRaceById(room.currentRaceId) : null;
    if (live && ["COMPLETED", "STOPPED", "CANCELLED", "ABANDONED"].includes(live.status)) {
      await this.onRaceFinished(room.id, live.id, live.status, now);
      live = null;
    }

    // Si l'heure d'ouverture est atteinte mais le ticker ne l'a pas encore ouverte, ouvrir immédiatement
    if (!live && nextStartDate && now.getTime() >= nextStartDate.getTime()) {
      live = await this.openOccurrence(room, now);
    }

    // Verrouillage horaire strict avant l'heure d'ouverture
    if (!live) {
      return {
        matched: true,
        allowed: false,
        statusCode: 423,
        errorCode: "ROOM_NOT_OPEN_YET",
        message: formattedNextStart
          ? `Ce salon ouvrira le ${formattedNextStart}.`
          : "Ce salon n'est pas encore ouvert.",
        room,
        nextStartAt: nextStartDate?.toISOString() || null,
        opensAt: opensAtIso,
        lockedAt: lockedAtIso,
        openBeforeStartMinutes,
        formattedNextStart,
        timezone: room.timezone,
        maxParticipants: room.maxParticipants,
        currentParticipants: 0,
      };
    }

    const normalizedUser = String(userId || "").trim().toLowerCase();
    const alreadyIn = Boolean(
      normalizedUser &&
      live.participants &&
      Array.from(live.participants.keys()).some((k) => k.trim().toLowerCase() === normalizedUser)
    );

    // L'administrateur et les joueurs déjà inscrits peuvent toujours entrer (supervision / reconnexion)
    if (alreadyIn || isAdmin) {
      return {
        matched: true,
        allowed: true,
        room,
        race: live,
        opensAt: opensAtIso,
        lockedAt: lockedAtIso,
        openBeforeStartMinutes,
        autoStartEnabled: Boolean(room.autoStartEnabled),
      };
    }

    // Calcul de la fenêtre sur l'occurrence courante (verrouillage dès lockedAt ou départ COUNTDOWN/RUNNING)
    const liveWindow = computePermanentRoomWindow(
      live.scheduledStartTime || nextStartDate,
      openBeforeStartMinutes,
      now,
      live.status
    );
    if (liveWindow.isLocked || live.status === "COUNTDOWN" || live.status === "RUNNING") {
      const nextAfter = computeNextOccurrence(room, now);
      const formattedNextAfter = formatOccurrenceDisplay(nextAfter, room.timezone);
      const isStarted = live.status === "COUNTDOWN" || live.status === "RUNNING";
      return {
        matched: true,
        allowed: false,
        statusCode: 409,
        errorCode: "ROOM_LOCKED_STARTED",
        message: isStarted
          ? (formattedNextAfter
            ? `La course est déjà en cours. Prochain rendez-vous : ${formattedNextAfter}.`
            : "La course est déjà en cours.")
          : (formattedNextAfter
            ? `La fenêtre d'inscription est fermée. Prochain rendez-vous : ${formattedNextAfter}.`
            : "La fenêtre d'inscription est fermée."),
        room,
        nextStartAt: nextAfter.toISOString(),
        opensAt: liveWindow.opensAt ? liveWindow.opensAt.toISOString() : opensAtIso,
        lockedAt: liveWindow.lockedAt ? liveWindow.lockedAt.toISOString() : lockedAtIso,
        openBeforeStartMinutes,
        formattedNextStart: formattedNextAfter,
        timezone: room.timezone,
        maxParticipants: room.maxParticipants,
        currentParticipants: live.participants?.size || 0,
      };
    }

    // Contrôle temps réel de la capacité maximale (jusqu'à 100)
    const currentCount = live.participants?.size || 0;
    if (currentCount >= room.maxParticipants) {
      return {
        matched: true,
        allowed: false,
        statusCode: 403,
        errorCode: "PERMANENT_ROOM_FULL",
        message: `Salon complet (${currentCount}/${room.maxParticipants} participants).`,
        room,
        nextStartAt: nextStartDate?.toISOString() || null,
        opensAt: liveWindow.opensAt ? liveWindow.opensAt.toISOString() : opensAtIso,
        lockedAt: liveWindow.lockedAt ? liveWindow.lockedAt.toISOString() : lockedAtIso,
        openBeforeStartMinutes,
        formattedNextStart,
        timezone: room.timezone,
        maxParticipants: room.maxParticipants,
        currentParticipants: currentCount,
      };
    }

    return {
      matched: true,
      allowed: true,
      room,
      race: live,
      opensAt: liveWindow.opensAt ? liveWindow.opensAt.toISOString() : opensAtIso,
      lockedAt: liveWindow.lockedAt ? liveWindow.lockedAt.toISOString() : lockedAtIso,
      openBeforeStartMinutes,
      autoStartEnabled: Boolean(room.autoStartEnabled),
    };
  }

  private async persistFields(id: string, patch: Partial<PermanentRoomAttributes>): Promise<void> {
    try {
      await PermanentRooms.update(patch, { where: { id } });
    } catch (err) {
      console.warn(`[PermanentRoomService] Failed to persist fields for ${id}:`, err);
    }
  }
}

export default PermanentRoomService.getInstance();

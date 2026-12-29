import { Server as HttpServer } from "http";
import { Server, Socket } from "socket.io";
import { isOriginAllowed } from "../config";
import { KayakCustomization } from "../models/user.model";

export interface LiveRacerMetric {
  lane: number;
  userId: string;
  name: string;
  dist: number;
  exactDist?: number;
  speedMs?: number;
  split: number;
  watts: number;
  spm: number;
  heartRate?: number;
  country?: string;
  gender?: string;
  birthYear?: number;
  ageCategory?: string;
  status: string;
  elapsedTime?: number;
  finishedAtMs?: number;
  playerSeq?: number;
  ready?: boolean;
  connectionState?: "CONNECTED" | "READY" | "PENDING_PIN";
  isBot?: boolean;
  isSimulated?: boolean;
  isPaired?: boolean;
  isOnline?: boolean;
  kayak?: KayakCustomization;
  inactivityRemainingSec?: number;
  telemetrySource?: "garmin" | "ftms" | "web_ble" | "simulator";
  activeTelemetryClientId?: string;
}

export interface LeaderboardUpdatePayload {
  raceId: string;
  seq?: number;
  timestamp: number;
  leaderboard: LiveRacerMetric[];
  coachState?: any;
}

export interface RaceSnapshotData {
  status?: string;
  statusDetails?: any;
  leaderboard?: LiveRacerMetric[];
  coachState?: any;
}

export type RaceSnapshotProvider = (raceId: string) => Promise<RaceSnapshotData | null>;

export class SocketGateway {
  private static instance: SocketGateway;
  private io: Server | null = null;
  private userSockets: Map<string, Set<string>> = new Map(); // userId.toLowerCase() -> Set<socketId>
  private socketToUser: Map<string, string> = new Map(); // socketId -> userId.toLowerCase()
  private roomUserSockets: Map<string, Map<string, Set<string>>> = new Map(); // raceId -> Map<userId.toLowerCase(), Set<socketId>>
  private socketRooms: Map<string, Set<string>> = new Map(); // socketId -> Set<raceId>
  private raceSeqMap: Map<string, number> = new Map();
  private leaderboardThrottleState: Map<
    string,
    {
      lastSentAtMs: number;
      timer: NodeJS.Timeout | null;
      pendingLeaderboard: LiveRacerMetric[] | null;
      pendingCoachState?: any;
    }
  > = new Map();
  private snapshotProvider: RaceSnapshotProvider | null = null;

  private constructor() {}

  public static getInstance(): SocketGateway {
    if (!SocketGateway.instance) {
      SocketGateway.instance = new SocketGateway();
    }
    return SocketGateway.instance;
  }

  public init(httpServer: HttpServer): Server {
    this.io = new Server(httpServer, {
      cors: {
        origin: (origin, callback) => {
          if (isOriginAllowed(origin)) {
            callback(null, true);
            return;
          }
          callback(new Error(`Socket CORS origin not allowed: ${origin}`), false);
        },
        methods: ["GET", "POST"]
      },
      pingInterval: 10000,
      pingTimeout: 10000,
      perMessageDeflate: false
    });

    this.io.on("connection", (socket: Socket) => {
      console.log(`[Socket] Client connected: ${socket.id}`);

      // Liaison automatique si le userId est passé dans handshake auth / query
      const initialUserId = (socket.handshake.auth?.userId || socket.handshake.query?.userId) as string | undefined;
      if (initialUserId && typeof initialUserId === "string") {
        this.bindUserSocket(initialUserId, socket.id);
      }

      socket.on("identify", (userId: string) => {
        if (userId && typeof userId === "string") {
          this.bindUserSocket(userId, socket.id);
          const clean = userId.trim().toLowerCase();
          const rooms = this.socketRooms.get(socket.id);
          if (rooms) {
            for (const rid of rooms) {
              this.bindSocketToRoomUser(rid, clean, socket.id);
            }
          }
        }
      });

      // Synchronisation d'horloge légère (Clock Sync) : répond immédiatement avec serverTimeMs
      socket.on(
        "clock:ping",
        (
          payload?: { clientSentAt?: number },
          ack?: (res: { clientSentAt: number; serverTimeMs: number }) => void
        ) => {
          const clientSentAt =
            payload && typeof payload.clientSentAt === "number" && Number.isFinite(payload.clientSentAt)
              ? payload.clientSentAt
              : Date.now();
          const response = {
            clientSentAt,
            serverTimeMs: Date.now(),
          };
          socket.emit("clock:pong", response);
          if (typeof ack === "function") {
            ack(response);
          }
        }
      );

      // Client joins a specific race room
      socket.on("join_race", (payload: string | { raceId?: string; userId?: string }) => {
        const raceId = typeof payload === "string" ? payload : String(payload?.raceId || "").trim();
        if (!raceId) return;
        const explicitUserId = typeof payload === "object" && payload?.userId ? String(payload.userId).trim() : "";
        if (explicitUserId) {
          this.bindUserSocket(explicitUserId, socket.id);
        }
        socket.join(`race:${raceId}`);
        if (!this.socketRooms.has(socket.id)) {
          this.socketRooms.set(socket.id, new Set());
        }
        this.socketRooms.get(socket.id)!.add(raceId);
        const boundUser = this.socketToUser.get(socket.id);
        if (boundUser) {
          this.bindSocketToRoomUser(raceId, boundUser, socket.id);
        }
        console.log(`[Socket] ${socket.id} joined room race:${raceId}`);
        void this.emitJoinSnapshot(socket, raceId);
      });

      // Client leaves a specific race room (detaches only this socket; never abandons the race)
      socket.on("leave_race", (payload: string | { raceId?: string }) => {
        const raceId = typeof payload === "string" ? payload : String(payload?.raceId || "").trim();
        if (!raceId) return;
        socket.leave(`race:${raceId}`);
        this.unbindSocketFromRoom(raceId, socket.id);
        console.log(`[Socket] ${socket.id} left room race:${raceId}`);
      });

      socket.on("disconnect", () => {
        console.log(`[Socket] Client disconnected: ${socket.id}`);
        this.unbindSocketFromAllRooms(socket.id);
        this.unbindUserSocket(socket.id);
      });
    });

    return this.io;
  }

  private bindUserSocket(userId: string, socketId: string): void {
    const clean = userId.trim().toLowerCase();
    this.socketToUser.set(socketId, clean);
    if (!this.userSockets.has(clean)) {
      this.userSockets.set(clean, new Set());
    }
    this.userSockets.get(clean)!.add(socketId);
  }

  private unbindUserSocket(socketId: string): void {
    const cleanUser = this.socketToUser.get(socketId);
    if (cleanUser && this.userSockets.has(cleanUser)) {
      const set = this.userSockets.get(cleanUser)!;
      set.delete(socketId);
      if (set.size === 0) {
        this.userSockets.delete(cleanUser);
      }
    }
    this.socketToUser.delete(socketId);
  }

  public bindSocketToRoomUser(raceId: string, userId: string, socketId: string): void {
    if (!raceId || !userId || !socketId) return;
    const cleanUser = userId.trim().toLowerCase();
    if (!this.roomUserSockets.has(raceId)) {
      this.roomUserSockets.set(raceId, new Map());
    }
    const userMap = this.roomUserSockets.get(raceId)!;
    const wasOnline = (userMap.get(cleanUser)?.size || 0) > 0;
    if (!userMap.has(cleanUser)) {
      userMap.set(cleanUser, new Set());
    }
    userMap.get(cleanUser)!.add(socketId);
    if (!wasOnline) {
      this.broadcastPrivateRoomUpdate(raceId, {
        type: "PARTICIPANT_PRESENCE",
        userId: cleanUser,
        isOnline: true,
      });
    }
  }

  private unbindSocketFromRoom(raceId: string, socketId: string): void {
    const rooms = this.socketRooms.get(socketId);
    if (rooms) {
      rooms.delete(raceId);
      if (rooms.size === 0) this.socketRooms.delete(socketId);
    }
    const cleanUser = this.socketToUser.get(socketId);
    const userMap = this.roomUserSockets.get(raceId);
    if (userMap && cleanUser) {
      const set = userMap.get(cleanUser);
      if (set) {
        set.delete(socketId);
        if (set.size === 0) {
          userMap.delete(cleanUser);
          this.broadcastPrivateRoomUpdate(raceId, {
            type: "PARTICIPANT_PRESENCE",
            userId: cleanUser,
            isOnline: false,
          });
        }
      }
      if (userMap.size === 0) this.roomUserSockets.delete(raceId);
    }
  }

  private unbindSocketFromAllRooms(socketId: string): void {
    const rooms = this.socketRooms.get(socketId);
    if (!rooms) return;
    for (const rid of Array.from(rooms)) {
      this.unbindSocketFromRoom(rid, socketId);
    }
    this.socketRooms.delete(socketId);
  }

  public detachSocketFromRoom(raceId: string, userId: string, socketId: string): number {
    if (!raceId || !socketId) return 0;
    const sock = this.io?.sockets?.sockets?.get(socketId);
    if (sock) {
      sock.leave(`race:${raceId}`);
    }
    this.unbindSocketFromRoom(raceId, socketId);
    return this.getUserSocketCountInRoom(raceId, userId);
  }

  public getUserSocketsInRoom(raceId: string, userId: string): string[] {
    if (!raceId || !userId) return [];
    const cleanUser = userId.trim().toLowerCase();
    const set = this.roomUserSockets.get(raceId)?.get(cleanUser);
    return set ? Array.from(set) : [];
  }

  public getUserSocketCountInRoom(raceId: string, userId: string): number {
    if (!raceId || !userId) return 0;
    const cleanUser = userId.trim().toLowerCase();
    return this.roomUserSockets.get(raceId)?.get(cleanUser)?.size || 0;
  }

  public isUserOnline(userId: string): boolean {
    if (!userId) return false;
    const clean = userId.trim().toLowerCase();
    return (this.userSockets.get(clean)?.size || 0) > 0;
  }

  /**
   * Émet un événement ciblé vers toutes les sockets actives d'un utilisateur donné.
   */
  public emitToUser(userId: string, event: string, data: unknown): number {
    if (!this.io || !userId) return 0;
    const clean = userId.trim().toLowerCase();
    const socketIds = this.userSockets.get(clean);
    if (!socketIds || socketIds.size === 0) return 0;
    let count = 0;
    for (const socketId of Array.from(socketIds)) {
      const socket = this.io.sockets.sockets.get(socketId);
      if (socket) {
        socket.emit(event, data);
        count += 1;
      }
    }
    return count;
  }

  /**
   * Déconnecte immédiatement toutes les sockets actives associées à un utilisateur banni/révoqué.
   */
  public disconnectUser(userId: string): void {
    if (!this.io || !userId) return;
    const clean = userId.trim().toLowerCase();
    const socketIds = this.userSockets.get(clean);
    if (socketIds && socketIds.size > 0) {
      for (const socketId of Array.from(socketIds)) {
        const socket = this.io.sockets.sockets.get(socketId);
        if (socket) {
          socket.emit("account_revoked", {
            message: "Votre compte a été révoqué par un administrateur.",
            timestamp: Date.now(),
          });
          socket.disconnect(true);
        }
      }
      this.userSockets.delete(clean);
    }
  }

  public getConnectedSocketsCount(): number {
    return this.io?.sockets?.sockets?.size || 0;
  }

  public getOnlineUsers(): string[] {
    return Array.from(this.userSockets.keys());
  }

  public getOnlineUsersCount(): number {
    return this.userSockets.size;
  }

  public registerRaceSnapshotProvider(provider: RaceSnapshotProvider): void {
    this.snapshotProvider = provider;
  }

  public clearRaceSequence(raceId: string): void {
    this.raceSeqMap.delete(raceId);
    const st = this.leaderboardThrottleState.get(raceId);
    if (st?.timer) {
      clearTimeout(st.timer);
    }
    this.leaderboardThrottleState.delete(raceId);
  }

  public getCurrentRaceSequence(raceId: string): number {
    return this.raceSeqMap.get(raceId) ?? 0;
  }

  private async emitJoinSnapshot(socket: Socket, raceId: string): Promise<void> {
    if (!this.snapshotProvider) return;
    try {
      const snap = await this.snapshotProvider(raceId);
      if (!snap || !socket.connected) return;
      const serverNowMs = Date.now();
      if (snap.status) {
        const details = snap.statusDetails || {};
        socket.emit("race:status_change", {
          raceId,
          status: snap.status,
          timestamp: serverNowMs,
          serverNowMs,
          ...(typeof details.startAtServerMs === "number"
            ? { startAtServerMs: details.startAtServerMs }
            : {}),
          details,
        });
      }
      if (snap.leaderboard && snap.leaderboard.length > 0) {
        const seq = this.raceSeqMap.get(raceId) ?? 0;
        socket.emit("race:leaderboard_update", {
          raceId,
          seq,
          timestamp: serverNowMs,
          leaderboard: snap.leaderboard,
          ...(snap.coachState ? { coachState: snap.coachState } : {}),
        });
      }
    } catch {
      // Best-effort snapshot on join/reconnect
    }
  }

  public broadcastLeaderboard(raceId: string, leaderboard: LiveRacerMetric[], coachState?: any): void {
    if (!this.io) return;
    // Un broadcast immédiat (départ, arrivée, entrée/sortie) annule un éventuel flush différé obsolète
    const throttle = this.leaderboardThrottleState.get(raceId);
    if (throttle) {
      if (throttle.timer) {
        clearTimeout(throttle.timer);
        throttle.timer = null;
      }
      throttle.pendingLeaderboard = null;
      throttle.pendingCoachState = undefined;
      throttle.lastSentAtMs = Date.now();
    }
    const nextSeq = (this.raceSeqMap.get(raceId) ?? 0) + 1;
    this.raceSeqMap.set(raceId, nextSeq);
    const payload: LeaderboardUpdatePayload = {
      raceId,
      seq: nextSeq,
      timestamp: Date.now(),
      leaderboard,
      ...(coachState ? { coachState } : {}),
    };
    this.io.to(`race:${raceId}`).emit("race:leaderboard_update", payload);
  }

  /**
   * Diffusion coalescée du leaderboard pour les grandes courses (> 4 rameurs) :
   * limite les broadcasts WebSocket à ~4 Hz par salon tout en garantissant l'envoi
   * du tout dernier état (leading + trailing). Réduit la charge WS de 10x à 15x à 100 kayaks.
   */
  public broadcastLeaderboardThrottled(
    raceId: string,
    leaderboard: LiveRacerMetric[],
    coachState?: any,
    minIntervalMs: number = 250
  ): void {
    if (!this.io) return;
    const now = Date.now();
    let state = this.leaderboardThrottleState.get(raceId);
    if (!state) {
      state = { lastSentAtMs: 0, timer: null, pendingLeaderboard: null, pendingCoachState: undefined };
      this.leaderboardThrottleState.set(raceId, state);
    }
    const elapsed = now - state.lastSentAtMs;
    if (elapsed >= minIntervalMs) {
      this.broadcastLeaderboard(raceId, leaderboard, coachState);
      return;
    }
    state.pendingLeaderboard = leaderboard;
    state.pendingCoachState = coachState;
    if (!state.timer) {
      const waitMs = Math.max(20, minIntervalMs - elapsed);
      state.timer = setTimeout(() => {
        const cur = this.leaderboardThrottleState.get(raceId);
        if (!cur) return;
        cur.timer = null;
        const latest = cur.pendingLeaderboard;
        const latestCoach = cur.pendingCoachState;
        cur.pendingLeaderboard = null;
        cur.pendingCoachState = undefined;
        if (latest) {
          this.broadcastLeaderboard(raceId, latest, latestCoach);
        }
      }, waitMs);
      if (typeof state.timer.unref === "function") {
        state.timer.unref();
      }
    }
  }

  public broadcastPlayerFinished(
    raceId: string,
    data: {
      userId: string;
      userName?: string;
      rank?: number;
      elapsedTime?: number;
      finishedAtMs?: number;
      distance: number;
      telemetrySource?: string;
      points?: number;
      pointsEarned?: number;
      isSimulated?: boolean;
    }
  ): void {
    if (!this.io) return;
    const payload = {
      raceId,
      timestamp: Date.now(),
      ...data,
    };
    this.io.to(`race:${raceId}`).emit("race:player_finished", payload);
    this.io.to(`race:${raceId}`).emit("player_finished", payload);
    this.io.emit("race:player_finished", payload);
  }

  public broadcastFalseStart(
    raceId: string,
    data: {
      userId: string;
      userName?: string;
      telemetrySource?: string;
      powerWatts?: number;
      strokeRate?: number;
      soundAlert?: string;
    }
  ): void {
    if (!this.io) return;
    const payload = {
      raceId,
      timestamp: Date.now(),
      falseStart: true,
      soundAlert: data.soundAlert || "false_start",
      ...data,
    };
    this.io.to(`race:${raceId}`).emit("race:false_start", payload);
    this.io.emit("race:false_start", payload);
  }

  public broadcastRaceStatus(raceId: string, status: string, details?: any): void {
    if (!this.io) return;
    const serverNowMs = Date.now();
    let startAtServerMs: number | undefined;
    if (details && typeof details.startAtServerMs === "number" && Number.isFinite(details.startAtServerMs)) {
      startAtServerMs = details.startAtServerMs;
    } else if (details?.lobbyEndsAt) {
      const parsed = new Date(details.lobbyEndsAt).getTime();
      if (Number.isFinite(parsed)) startAtServerMs = parsed;
    } else if (details?.startedAt) {
      const parsed = new Date(details.startedAt).getTime();
      if (Number.isFinite(parsed)) startAtServerMs = parsed;
    }
    const enrichedDetails = details
      ? {
          ...details,
          serverNowMs,
          ...(startAtServerMs !== undefined ? { startAtServerMs } : {}),
        }
      : { serverNowMs };
    const payload = {
      raceId,
      status,
      timestamp: serverNowMs,
      serverNowMs,
      ...(startAtServerMs !== undefined ? { startAtServerMs } : {}),
      details: enrichedDetails,
    };
    this.io.to(`race:${raceId}`).emit("race:status_change", payload);
    this.io.emit("race:status_change", payload);
  }

  public broadcastPrivateRoomUpdate(raceId: string, data: any): void {
    if (!this.io) return;
    const payload = {
      raceId,
      timestamp: Date.now(),
      ...data
    };
    this.io.to(`race:${raceId}`).emit("race:private_update", payload);
    this.io.emit(`race:${raceId}:private_update`, payload);
    this.io.emit("race:private_update", payload);
  }

  public broadcast(event: string, data: any): void {
    if (!this.io) return;
    this.io.emit(event, data);
  }

  public getIO(): Server | null {
    return this.io;
  }
}

export default SocketGateway.getInstance();


import { Injectable } from '@angular/core';
import { BehaviorSubject, Observable, Subject } from 'rxjs';
import { io, Socket } from 'socket.io-client';
import { environment } from '../../environments/environment';
import { KayakCustomization } from '../models/user.model';
import { CoachLiveState } from '../models/rower-data.model';
import { NetworkQualitySnapshot, evaluateNetworkQuality } from '../models/network-quality.model';
import {
  computeClockOffsetSample,
  computeMedianClockOffsetMs,
  getSyncedServerNowMs as computeSyncedNowMs
} from '../utils/clock-sync.util';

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
  calories?: number;
  country?: string;
  status: string;
  elapsedTime?: number;
  finishedAtMs?: number;
  playerSeq?: number;
  ready?: boolean;
  pinValidated?: boolean;
  connectionState?: 'CONNECTED' | 'READY';
  isBot?: boolean;
  isPaired?: boolean;
  isOnline?: boolean;
  kayak?: KayakCustomization;
  inactivityRemainingSec?: number;
  telemetrySource?: 'garmin' | 'ftms' | 'web_ble' | 'simulator';
  activeTelemetryClientId?: string;
}

export interface LeaderboardUpdatePayload {
  raceId: string;
  seq?: number;
  timestamp: number;
  leaderboard: LiveRacerMetric[];
  coachState?: CoachLiveState;
}

export interface PrivateRoomUpdatePayload {
  raceId: string;
  type: string;
  userId?: string;
  userName?: string;
  timestamp: number;
  [key: string]: any;
}

export interface DuelSocketEventPayload {
  eventType: 'challenge_received' | 'challenge_responded' | 'challenge_cancelled' | 'challenge_deleted';
  challengeId: string;
  challengerUserId?: string;
  challengerLogin?: string;
  challengedUserId?: string;
  challengedLogin?: string;
  status?: string;
  accepted?: boolean;
  isForfeit?: boolean;
  forfeitUserId?: string;
  winnerUserId?: string;
  cancelledByUserId?: string;
  deletedByUserId?: string;
  slotStart?: string;
  slotEnd?: string;
  targetDistance?: number;
  roomId?: string;
  roomCode?: string;
  roomPin?: string;
  slotFreed?: boolean;
}

export interface PublicParticipantJoinedPayload {
  raceId: string;
  userId: string;
  userName?: string;
  lane: number;
  action?: string;
  fromPendingQueue?: boolean;
  deviceId?: string;
  deviceToken?: string;
  isPaired?: boolean;
  isPublicRace?: boolean;
}

export interface PlayerFinishedPayload {
  raceId: string;
  userId: string;
  userName?: string;
  rank?: number;
  elapsedTime?: number;
  finishedAtMs?: number;
  distance: number;
  telemetrySource?: string;
  timestamp?: number;
}

@Injectable({
  providedIn: 'root'
})
export class SocketService {
  private socket: Socket | null = null;
  private leaderboardSubject = new Subject<LeaderboardUpdatePayload>();
  private playerFinishedSubject = new Subject<PlayerFinishedPayload>();
  private falseStartSubject = new Subject<{ raceId: string; userId?: string; userName?: string; telemetrySource?: string; powerWatts?: number; strokeRate?: number; soundAlert?: string; timestamp?: number }>();
  private statusSubject = new Subject<{ raceId: string; status: string; startAtServerMs?: number; serverNowMs?: number; details?: any }>();
  private privateRoomUpdateSubject = new Subject<PrivateRoomUpdatePayload>();
  private publicParticipantJoinedSubject = new Subject<PublicParticipantJoinedPayload>();
  private duelEventSubject = new Subject<DuelSocketEventPayload>();
  private friendsEventSubject = new Subject<{ eventType: string; [key: string]: any }>();
  public readonly friendsEvent$ = this.friendsEventSubject.asObservable();
  private roomInvitationSubject = new Subject<{
    roomId?: string;
    roomCode?: string;
    pin?: string;
    title?: string;
    hostName?: string;
    targetDistance?: number;
    isDuel?: boolean;
    scheduledAt?: string;
  }>();
  private roomCancelledSubject = new Subject<{
    roomId?: string;
    roomCode?: string;
    title?: string;
    cancelledByUserId?: string | null;
    scheduledAt?: string;
  }>();
  private roomListUpdatedSubject = new Subject<{
    type?: string;
    raceId?: string;
    code?: string;
    pinCode?: string;
    challengeId?: string;
    gameMode?: string;
    isDuel1v1?: boolean;
    title?: string;
    status?: string;
  }>();
  private settingsUpdatedSubject = new Subject<{ overtakeThresholdM?: number; inactivityAbandonSec?: number; inactivityAbandonSoloSec?: number; inactivityAbandonPublicSec?: number; raceCanvasMode?: string }>();
  private currentUserId: string | null = null;
  private clockOffsetMs = 0;
  private hasSyncedClock = false;
  private clockSyncSamples: number[] = [];
  private clockSyncPending = false;
  private clockSyncTimers: any[] = [];
  private networkHeartbeatTimer: any = null;
  private networkEvalTimer: any = null;
  private lastLatencyMs: number | null = null;
  private lastPacketAtMs: number | null = null;
  private networkQualitySubject = new BehaviorSubject<NetworkQualitySnapshot>({
    level: 'offline',
    latencyMs: null,
    silenceMs: null,
    isConnected: false,
  });
  public readonly networkQuality$ = this.networkQualitySubject.asObservable();
  private showNetworkIndicatorSubject = new BehaviorSubject<boolean>(
    typeof localStorage !== 'undefined'
      ? localStorage.getItem('rower_show_network_indicator') !== 'false'
      : true
  );
  public readonly showNetworkIndicator$ = this.showNetworkIndicatorSubject.asObservable();
  private garminPairedSubject = new Subject<{
    userId: string;
    deviceId?: string;
    deviceToken: string;
    ticketClaimed?: boolean;
    guestName?: string;
    lane?: number;
    raceId?: string;
    roomCode?: string;
    pinCode?: string;
    code?: string;
    ticketPin?: string;
    socketId?: string;
  }>();

  private currentRoomId: string | null = null;

  constructor() {
    this.initSocket();
  }

  private initSocket(): void {
    const savedUrl = localStorage.getItem('rower_backend_url');
    const serverUrl = savedUrl || environment.apiUrl || 'https://rower-api-service.onrender.com';

    this.socket = io(serverUrl, {
      transports: ['websocket', 'polling'],
      autoConnect: true,
      reconnectionDelay: 500,
      reconnectionDelayMax: 5000,
      timeout: 10000,
    });

    this.startNetworkMonitors();

    this.socket.on('connect', () => {
      console.log('[SocketService] Connected to real-time server:', this.socket?.id);
      this.lastPacketAtMs = Date.now();
      this.emitNetworkQuality();
      this.syncClock(3);
      if (this.currentUserId) {
        this.socket?.emit('identify', this.currentUserId);
      }
      if (this.currentRoomId) {
        this.socket?.emit(
          'join_race',
          this.currentUserId
            ? { raceId: this.currentRoomId, userId: this.currentUserId }
            : this.currentRoomId
        );
      }
    });

    this.socket.on('clock:pong', (data: { clientSentAt?: number; serverTimeMs?: number }) => {
      if (!data || typeof data.clientSentAt !== 'number' || typeof data.serverTimeMs !== 'number') {
        return;
      }
      const clientReceivedAt = Date.now();
      this.lastPacketAtMs = clientReceivedAt;
      const rttMs = Math.max(0, Math.min(60000, clientReceivedAt - data.clientSentAt));
      this.lastLatencyMs = this.lastLatencyMs === null
        ? Math.round(rttMs)
        : Math.round(this.lastLatencyMs * 0.6 + rttMs * 0.4);
      const sample = computeClockOffsetSample(data.clientSentAt, data.serverTimeMs, clientReceivedAt);
      this.clockSyncSamples.push(sample.offsetMs);
      if (this.clockSyncSamples.length > 5) {
        this.clockSyncSamples.shift();
      }
      this.clockOffsetMs = computeMedianClockOffsetMs(this.clockSyncSamples);
      this.hasSyncedClock = true;
      this.emitNetworkQuality();
    });

    this.socket.on('race:leaderboard_update', (data: LeaderboardUpdatePayload) => {
      this.lastPacketAtMs = Date.now();
      this.leaderboardSubject.next(data);
    });

    this.socket.on('race:player_finished', (data: PlayerFinishedPayload) => {
      this.playerFinishedSubject.next(data);
    });

    this.socket.on('race:false_start', (data: any) => {
      this.falseStartSubject.next(data);
    });

    this.socket.on('race:status_change', (data: any) => {
      this.lastPacketAtMs = Date.now();
      this.statusSubject.next(data);
    });

    this.socket.on('race:private_update', (data: PrivateRoomUpdatePayload) => {
      this.lastPacketAtMs = Date.now();
      this.privateRoomUpdateSubject.next(data);
    });

    this.socket.on('race:public_participant_joined', (data: PublicParticipantJoinedPayload) => {
      this.publicParticipantJoinedSubject.next(data);
    });

    this.socket.on('settings:updated', (data: any) => {
      this.settingsUpdatedSubject.next(data);
    });

    this.socket.on('duel:challenge_received', (data: any) => {
      this.duelEventSubject.next({ ...(data || {}), eventType: 'challenge_received' });
    });

    this.socket.on('duel:challenge_responded', (data: any) => {
      this.duelEventSubject.next({ ...(data || {}), eventType: 'challenge_responded' });
    });

    this.socket.on('duel:challenge_cancelled', (data: any) => {
      this.duelEventSubject.next({ ...(data || {}), eventType: 'challenge_cancelled' });
    });

    this.socket.on('duel:challenge_deleted', (data: any) => {
      this.duelEventSubject.next({ ...(data || {}), eventType: 'challenge_deleted' });
    });

    this.socket.on('room:invitation_received', (data: any) => {
      this.roomInvitationSubject.next(data || {});
    });

    this.socket.on('room:cancelled', (data: any) => {
      this.roomCancelledSubject.next(data || {});
    });

    this.socket.on('room:list_updated', (data: any) => {
      this.roomListUpdatedSubject.next(data || {});
    });

    this.socket.on('friends:request', (data: any) => {
      this.friendsEventSubject.next({ ...(data || {}), eventType: 'request' });
    });

    this.socket.on('friends:accepted', (data: any) => {
      this.friendsEventSubject.next({ ...(data || {}), eventType: 'accepted' });
    });

    this.socket.on('friends:removed', (data: any) => {
      this.friendsEventSubject.next({ ...(data || {}), eventType: 'removed' });
    });

    this.socket.on('friends:request_updated', (data: any) => {
      this.friendsEventSubject.next({ ...(data || {}), eventType: 'request_updated' });
    });

    this.socket.on('garmin:paired', (data: any) => {
      this.garminPairedSubject.next(data);
    });

    this.socket.on('session_claimed', (data: any) => {
      if (data && data.deviceToken) {
        this.garminPairedSubject.next({
          userId: data.userId,
          deviceId: data.deviceId,
          deviceToken: data.deviceToken,
          ticketClaimed: data.mode === 'room',
          guestName: data.playerName,
          lane: data.lane,
          raceId: data.roomId,
          roomCode: data.roomCode,
          pinCode: data.pinCode,
          code: data.code,
          ticketPin: data.code,
          socketId: data.socketId
        });
      }
    });

    this.socket.on('disconnect', () => {
      console.log('[SocketService] Disconnected from real-time server');
      this.lastLatencyMs = null;
      this.emitNetworkQuality();
    });
  }

  private startNetworkMonitors(): void {
    if (this.networkHeartbeatTimer) clearInterval(this.networkHeartbeatTimer);
    if (this.networkEvalTimer) clearInterval(this.networkEvalTimer);
    this.networkHeartbeatTimer = setInterval(() => {
      if (this.socket && this.socket.connected) {
        this.socket.emit('clock:ping', { clientSentAt: Date.now() });
      }
    }, 2500);
    this.networkEvalTimer = setInterval(() => {
      this.emitNetworkQuality();
    }, 1000);
  }

  private emitNetworkQuality(): void {
    this.networkQualitySubject.next(
      evaluateNetworkQuality({
        isConnected: Boolean(this.socket && this.socket.connected),
        latencyMs: this.lastLatencyMs,
        lastPacketAtMs: this.lastPacketAtMs,
      })
    );
  }

  public getCurrentNetworkQuality(): NetworkQualitySnapshot {
    return this.networkQualitySubject.value;
  }

  public isNetworkIndicatorVisible(): boolean {
    return this.showNetworkIndicatorSubject.value;
  }

  public setNetworkIndicatorVisible(visible: boolean): void {
    this.showNetworkIndicatorSubject.next(visible);
    try {
      localStorage.setItem('rower_show_network_indicator', visible ? 'true' : 'false');
    } catch {}
  }

  public identifyUser(userId?: string | null): void {
    const clean = userId ? String(userId).trim() : '';
    this.currentUserId = clean || null;
    if (this.currentUserId && this.socket && this.socket.connected) {
      this.socket.emit('identify', this.currentUserId);
    }
  }

  public joinRaceRoom(raceId: string, userId?: string): void {
    this.currentRoomId = raceId;
    if (userId && userId.trim()) {
      this.currentUserId = userId.trim();
    }
    if (this.socket && this.socket.connected) {
      this.syncClock(3);
      if (this.currentUserId) {
        this.socket.emit('identify', this.currentUserId);
        this.socket.emit('join_race', { raceId, userId: this.currentUserId });
      } else {
        this.socket.emit('join_race', raceId);
      }
    }
  }

  /**
   * Lance une salve de 3 pings rapides clock:ping -> clock:pong pour calculer
   * la médiane du décalage d'horloge (clockOffsetMs) avec le serveur.
   */
  public syncClock(pingCount = 3): void {
    if (!this.socket || !this.socket.connected || this.clockSyncPending) {
      return;
    }
    this.clockSyncPending = true;
    this.clockSyncSamples = [];
    for (const t of this.clockSyncTimers) {
      clearTimeout(t);
    }
    this.clockSyncTimers = [];

    const count = Math.max(1, Math.min(5, pingCount));
    for (let i = 0; i < count; i++) {
      const timer = setTimeout(() => {
        if (this.socket && this.socket.connected) {
          this.socket.emit('clock:ping', { clientSentAt: Date.now() });
        }
        if (i === count - 1) {
          this.clockSyncPending = false;
        }
      }, i * 80);
      this.clockSyncTimers.push(timer);
    }
  }

  /**
   * Fallback léger si une réponse HTTP contient serverNowMs avant la fin du premier ping WS.
   */
  public seedClockOffsetFromServerNow(serverNowMs?: number | null): void {
    if (this.hasSyncedClock || typeof serverNowMs !== 'number' || !Number.isFinite(serverNowMs) || serverNowMs <= 0) {
      return;
    }
    this.clockOffsetMs = Math.round(serverNowMs - Date.now());
  }

  public getClockOffsetMs(): number {
    return this.clockOffsetMs;
  }

  public getSyncedServerNowMs(): number {
    return computeSyncedNowMs(this.clockOffsetMs);
  }

  public leaveRaceRoom(raceId: string): void {
    if (this.currentRoomId === raceId) {
      this.currentRoomId = null;
    }
    if (this.socket && this.socket.connected) {
      this.socket.emit('leave_race', raceId);
    }
  }

  public onLeaderboardUpdate(): Observable<LeaderboardUpdatePayload> {
    return this.leaderboardSubject.asObservable();
  }

  public onPlayerFinished(): Observable<PlayerFinishedPayload> {
    return this.playerFinishedSubject.asObservable();
  }

  public onFalseStart(): Observable<{ raceId: string; userId?: string; userName?: string; telemetrySource?: string; powerWatts?: number; strokeRate?: number; soundAlert?: string; timestamp?: number }> {
    return this.falseStartSubject.asObservable();
  }

  public onRaceStatusChange(): Observable<{ raceId: string; status: string; startAtServerMs?: number; serverNowMs?: number; details?: any }> {
    return this.statusSubject.asObservable();
  }

  public onPrivateRoomUpdate(): Observable<PrivateRoomUpdatePayload> {
    return this.privateRoomUpdateSubject.asObservable();
  }

  public onPublicParticipantJoined(): Observable<PublicParticipantJoinedPayload> {
    return this.publicParticipantJoinedSubject.asObservable();
  }

  public onDuelEvent(): Observable<DuelSocketEventPayload> {
    return this.duelEventSubject.asObservable();
  }

  public onRoomInvitationReceived() {
    return this.roomInvitationSubject.asObservable();
  }

  public onRoomCancelled() {
    return this.roomCancelledSubject.asObservable();
  }

  public onRoomListUpdated() {
    return this.roomListUpdatedSubject.asObservable();
  }

  public onSettingsUpdated(): Observable<{ overtakeThresholdM?: number; inactivityAbandonSec?: number; inactivityAbandonSoloSec?: number; inactivityAbandonPublicSec?: number; raceCanvasMode?: string }> {
    return this.settingsUpdatedSubject.asObservable();
  }

  public getSocketId(): string | undefined {
    return this.socket?.id;
  }

  public isConnected(): boolean {
    return Boolean(this.socket && this.socket.connected);
  }

  public onGarminPaired(): Observable<{
    userId: string;
    deviceId?: string;
    deviceToken: string;
    ticketClaimed?: boolean;
    guestName?: string;
    lane?: number;
    raceId?: string;
    roomCode?: string;
    pinCode?: string;
    code?: string;
    ticketPin?: string;
    socketId?: string;
  }> {
    return this.garminPairedSubject.asObservable();
  }
}


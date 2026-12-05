import { Injectable } from '@angular/core';
import { Observable, Subject } from 'rxjs';
import { io, Socket } from 'socket.io-client';
import { environment } from '../../environments/environment';
import { KayakCustomization } from '../models/user.model';
import { CoachLiveState } from '../models/rower-data.model';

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
  status: string;
  elapsedTime?: number;
  ready?: boolean;
  pinValidated?: boolean;
  connectionState?: 'CONNECTED' | 'READY';
  isBot?: boolean;
  isPaired?: boolean;
  kayak?: KayakCustomization;
  inactivityRemainingSec?: number;
}

export interface LeaderboardUpdatePayload {
  raceId: string;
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
  deviceId?: string;
  deviceToken?: string;
  isPaired?: boolean;
  isPublicRace?: boolean;
}

@Injectable({
  providedIn: 'root'
})
export class SocketService {
  private socket: Socket | null = null;
  private leaderboardSubject = new Subject<LeaderboardUpdatePayload>();
  private statusSubject = new Subject<{ raceId: string; status: string; details?: any }>();
  private privateRoomUpdateSubject = new Subject<PrivateRoomUpdatePayload>();
  private publicParticipantJoinedSubject = new Subject<PublicParticipantJoinedPayload>();
  private duelEventSubject = new Subject<DuelSocketEventPayload>();
  private settingsUpdatedSubject = new Subject<{ overtakeThresholdM?: number; inactivityAbandonSec?: number; inactivityAbandonSoloSec?: number; inactivityAbandonPublicSec?: number; raceCanvasMode?: string }>();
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
      autoConnect: true
    });

    this.socket.on('connect', () => {
      console.log('[SocketService] Connected to real-time server:', this.socket?.id);
      if (this.currentRoomId) {
        this.socket?.emit('join_race', this.currentRoomId);
      }
    });

    this.socket.on('race:leaderboard_update', (data: LeaderboardUpdatePayload) => {
      this.leaderboardSubject.next(data);
    });

    this.socket.on('race:status_change', (data: any) => {
      this.statusSubject.next(data);
    });

    this.socket.on('race:private_update', (data: PrivateRoomUpdatePayload) => {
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
    });
  }

  public joinRaceRoom(raceId: string): void {
    this.currentRoomId = raceId;
    if (this.socket && this.socket.connected) {
      this.socket.emit('join_race', raceId);
    }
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

  public onRaceStatusChange(): Observable<{ raceId: string; status: string; details?: any }> {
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


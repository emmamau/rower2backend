import { KayakCustomization, DuelChallenge } from './user.model';

export interface RowerData {
  id: string;
  activityId: string;
  userId: string;
  userName?: string;
  isBot?: boolean;
  isPaired?: boolean;
  isSimulated?: boolean;
  is_simulated?: boolean;
  raceMode: 'race' | 'solo';
  targetDistance: number;
  status: 'waiting' | 'in_progress' | 'paused' | 'abandoned' | 'finished' | 'out_of_time';

  initialDistance: number;
  currentDistance: number;
  netDistance: number;
  progressPercent: number;

  lastStrokeRate: number;
  lastStrokeCount: number;
  lastPower: number;
  lastPace: number;
  lastHeartRate: number;
  lastResistance: number;

  avgPower: number;
  avgPace: number;
  avgStrokeRate: number;
  totalStrokes: number;
  totalEnergy: number;
  elapsedTime: number;
  avgSpeedKmh: number;

  finalRank?: number;
  country?: string;
  finishedAt?: string;
  updatedAt?: string;
  kayak?: KayakCustomization;
}

export interface PrivateRoomParticipant {
  userId: string;
  userName: string;
  name?: string;
  joinedAt: string;
  lane?: number;
  ready?: boolean;
  pinValidated?: boolean;
  connectionState?: 'CONNECTED' | 'READY' | 'PENDING_PIN';
  isBot?: boolean;
  isPaired?: boolean;
  isSimulated?: boolean;
  is_simulated?: boolean;
  deviceToken?: string;
  kayak?: KayakCustomization;
}

export interface GuestTicketResponse {
  success: boolean;
  ticketPin: string;
  pinCode: string;
  guestName: string;
  guestUserId: string;
  lane: number;
  raceId: string;
  roomCode: string;
  targetDistance: number;
  expiresAt: string;
  expiresInSeconds: number;
}

export interface NextRaceInfo {
  race: {
    id: string;
    code?: string;
    pinCode?: string;
    type?: 'PUBLIC_HOURLY' | 'PRIVATE_INVITE';
    title: string;
    targetDistance: number;
    startTime: string;
    startedAt?: string;
    startAtServerMs?: number;
    serverNowMs?: number;
    intervalMinutes: number;
    maxDurationMinutes: number;
    maxParticipants?: number;
    hostUserId?: string;
    hostUserName?: string;
    startMode?: 'manual' | 'scheduled';
    scheduledStartTime?: string;
    scheduledStartTimeEpoch?: number;
    timezone?: string;
    botCount?: number;
    botMinPace?: number;
    botMaxPace?: number;
    botStartMode?: 'countdown' | 'first_stroke';
    autoStart?: boolean;
    hasBots?: boolean;
    isBotDuel?: boolean;
    coachMode?: 'none' | 'ghost' | 'plan';
    coachPlanId?: string;
    coachPlanTitle?: string;
    coachLiveState?: CoachLiveState;
    isDuel1v1?: boolean;
    duelChallenge?: DuelChallenge;
    isSolo?: boolean;
    gameMode?: 'solo' | 'bot_duel' | 'duel_1v1' | 'multi';
    waitingStatusMessage?: string;
    internalStatus?: string;
    status: string;
    totalParticipants: number;
    requireApproval?: boolean;
    participants?: PrivateRoomParticipant[];
    pendingParticipants?: PrivateRoomParticipant[];
    createdAt?: string;
  };
  code?: string;
  pinCode?: string;
  isDuel1v1?: boolean;
  isBotDuel?: boolean;
  coachMode?: 'none' | 'ghost' | 'plan';
  coachPlanId?: string;
  coachPlanTitle?: string;
  coachLiveState?: CoachLiveState;
  isSolo?: boolean;
  gameMode?: 'solo' | 'bot_duel' | 'duel_1v1' | 'multi';
  duelChallenge?: DuelChallenge;
  inviteUrl?: string;
  secondsRemaining: number;
  startedAt?: string;
  startAtServerMs?: number;
  serverNowMs?: number;
  remainingSeconds?: number;
  maxDurationSeconds?: number;
  elapsedSeconds?: number;
  waitingForHost?: boolean;
  waitingStatusMessage?: string;
  formattedCountdown: string;
  totalParticipants: number;
  requireApproval?: boolean;
  pendingParticipants?: PrivateRoomParticipant[];
  status: string;
  startMode?: 'manual' | 'scheduled';
  scheduledStartTime?: string;
  scheduledStartTimeEpoch?: number;
  timezone?: string;
}

export interface UserSearchResult {
  id: string;
  login: string;
  name: string;
  currentLeague: string;
  country?: string;
  isFriend?: boolean;
}

export interface CreatePrivateRaceRequest {
  title: string;
  targetDistance: number;
  maxParticipants: number;
  hostUserId: string;
  hostUserName?: string;
  countdownMinutes?: number;
  requireApproval?: boolean;
  startMode?: 'manual' | 'scheduled';
  scheduledStartTime?: string;
  timezone?: string;
  botCount?: number;
  botMinPace?: number;
  botMaxPace?: number;
  botStartMode?: 'first_stroke' | 'countdown';
  isBotDuel?: boolean;
  coachMode?: 'none' | 'ghost' | 'plan';
  coachPlanId?: string;
  isDuel1v1?: boolean;
  isSolo?: boolean;
  gameMode?: string;
  mode?: string;
  invitees?: string[];
  includeCalendarInvite?: boolean;
}

export interface RoomInviteRequest {
  hostUserId: string;
  emails?: string[];
  invitees?: string[];
  includeCalendarInvite?: boolean;
  lang?: string;
}

export interface RoomInviteResponse {
  success: boolean;
  count: number;
  recipients: string[];
  maxAllowed?: number;
  hasCalendarInvite?: boolean;
  error?: string;
  code?: string;
}

export interface PrivateRacePayload extends NextRaceInfo {
  success?: boolean;
  id?: string;
  raceId?: string;
  lane?: number;
  approvalStatus?: 'approved' | 'pending' | 'rejected';
  isDuel1v1?: boolean;
  isBotDuel?: boolean;
  coachMode?: 'none' | 'ghost' | 'plan';
  coachPlanId?: string;
  coachPlanTitle?: string;
  coachLiveState?: CoachLiveState;
  isSolo?: boolean;
  gameMode?: 'solo' | 'bot_duel' | 'duel_1v1' | 'multi';
  isDefaultRace?: boolean;
  isAwaitingWatchPin?: boolean;
  hasPlayerJoinedWaterLane?: boolean;
  pinCode?: string;
  isPermanent?: boolean;
  permanentRoomId?: string | null;
  myRole?: 'host' | 'participant' | 'pending' | 'invited' | 'duel_challenger' | 'duel_challenged' | string;
  isInvited?: boolean;
  invitationStatus?: 'INVITED' | 'ACCEPTED' | 'PENDING' | null;
}

export interface SavedPrivateSalon {
  id: string;
  code: string;
  pinCode?: string;
  title: string;
  targetDistance: number;
  isHost: boolean;
  myRole?: string;
  isInvited?: boolean;
  invitationStatus?: 'INVITED' | 'ACCEPTED' | 'PENDING' | null;
  savedAt: string;
  startMode?: 'manual' | 'scheduled';
  scheduledStartTime?: string;
  isDuel1v1?: boolean;
  duelChallengeId?: string;
  opponentName?: string;
  opponentLogin?: string;
  opponentEmail?: string;
  duelStatus?: string;
  isPermanent?: boolean;
  permanentRoomId?: string | null;
  challengerUserId?: string;
  challengerName?: string;
  challengerLogin?: string;
  challengedUserId?: string;
  challengedName?: string;
  challengedLogin?: string;
}

export interface LeaderboardResponse {
  activityId: string;
  totalParticipants: number;
  leaderboard: RowerData[];
}

export interface RoomCreationQuotaInfo {
  success: boolean;
  isWatchConnected: boolean;
  isUserAdmin: boolean;
  tier: string;
  tierName?: string;
  maxBots?: number;
  maxParticipants?: number;
  maxDistance?: number;
  canCreateDuel1v1?: boolean;
  concurrent: {
    current: number;
    max: number;
    remaining: number;
  };
  weekly: {
    current: number;
    max: number;
    remaining: number;
  };
}

export interface PastRaceResult {
  race: {
    id: string;
    title: string;
    targetDistance: number;
    startTime: string;
    status: string;
    totalParticipants: number;
  };
  podium: Array<{
    userId: string;
    userName: string;
    netDistance: number;
    elapsedTime: number;
    avgSpeedKmh: number;
    status: string;
    finalRank?: number;
    points?: number;
    pointsEarned?: number;
    pointsBreakdown?: string;
    isSimulated?: boolean;
  }>;
  userActivity?: {
    activityId?: string;
    userId?: string;
    userName?: string;
    netDistance?: number;
    targetDistance?: number;
    elapsedTime?: number;
    avgSpeedKmh?: number;
    status?: string;
    finalRank?: number;
    points?: number;
    pointsEarned?: number;
    pointsBreakdown?: string;
    isSimulated?: boolean;
    createdAt?: string;
  };
}

export interface CoachTarget {
  targetPowerW?: number | null;
  targetSpm?: number | null;
  targetHrBpm?: number | null;
  targetPaceSec?: number | null;
}

export interface CoachBlock extends CoachTarget {
  id?: string;
  effortType: 'duration' | 'strokes';
  effortValue: number;
  restDurationSec: number;
  repetitions: number;
}

export interface CoachPlan {
  id?: string;
  userId?: string;
  title: string;
  warmupDurationSec: number;
  warmupTarget?: CoachTarget | null;
  blocks: CoachBlock[];
  cooldownDurationSec: number;
  cooldownTarget?: CoachTarget | null;
  estimatedDurationSec?: number;
  estimatedDistanceM?: number;
  createdAt?: string;
  updatedAt?: string;
}

export interface CoachLiveState {
  mode: 'ghost' | 'plan';
  planId?: string;
  planTitle?: string;
  stepIndex: number;
  totalSteps: number;
  phaseType: 'warmup' | 'work' | 'rest' | 'cooldown' | 'finished';
  blockIndex: number;
  blockTotal: number;
  repIndex: number;
  repTotal: number;
  criterion: 'duration' | 'strokes';
  targetValue: number;
  remainingValue: number;
  targetPowerW: number | null;
  targetSpm: number | null;
  targetHrBpm: number | null;
  targetPaceSec: number | null;
  botPaceSec: number;
  nextPhase?: {
    phaseType: 'warmup' | 'work' | 'rest' | 'cooldown' | 'finished';
    criterion: 'duration' | 'strokes';
    targetValue: number;
    repIndex: number;
    repTotal: number;
    targetPowerW: number | null;
    targetSpm: number | null;
    targetHrBpm: number | null;
    targetPaceSec: number | null;
  } | null;
}

export interface GhostPrResult {
  success?: boolean;
  found: boolean;
  targetDistance: number;
  bestPaceSec: number | null;
  bestTimeSec: number | null;
  avgPower: number | null;
  avgStrokeRate: number | null;
  achievedAt: string | null;
}

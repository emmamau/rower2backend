import {
  Component,
  Input,
  Output,
  EventEmitter,
  ViewChild,
  ElementRef,
  OnChanges,
  SimpleChanges,
  OnInit,
  OnDestroy,
  ChangeDetectorRef
} from '@angular/core';
import { CommonModule } from '@angular/common';
import { FormsModule } from '@angular/forms';
import { Subscription, interval } from 'rxjs';
import { RowerService } from '../../services/rower.service';
import { FriendsService } from '../../services/friends.service';
import { FriendListEntry } from '../../models/friends.model';
import { I18nService } from '../../services/i18n.service';
import { SocketService } from '../../services/socket.service';
import { PrivateRacePayload, SavedPrivateSalon, RoomCreationQuotaInfo, CoachPlan, CoachBlock, GhostPrResult, UserSearchResult } from '../../models/rower-data.model';
import {
  ACTIVE_ROOM_STORAGE_KEYS,
  isDuelChallengeObsolete,
  isPrivateRoomObsolete,
  isRoomClosedOrInvalid,
  purgeActiveRoomStorage,
} from '../../utils/room-validation.util';

export interface InviteEntry {
  kind: 'user' | 'email' | 'pseudo';
  value: string;
  label: string;
  league?: string;
}
import { DuelChallenge, AvailableDuelPlayer } from '../../models/user.model';
import {
  parseRoomInviteInput,
  buildShareableRoomUrl,
  buildRoomInviteMessage
} from '../../utils/room-link.util';

import { PrivateModalTab } from '../../models/private-room.model';
import {
  RoomCreationGameMode,
  RoomCreationModePrefs,
  loadRoomCreationPrefs,
  saveRoomCreationModePrefs,
  resolveRestoredModePrefs
} from '../../utils/room-creation-prefs.util';

export type { PrivateModalTab };

const SAVED_SALONS_STORAGE_KEY = 'rower_saved_private_salons';

@Component({
  selector: 'app-private-room-manager',
  standalone: true,
  imports: [CommonModule, FormsModule],
  templateUrl: './private-room-manager.component.html',
  styleUrls: ['./private-room-manager.component.css']
})
export class PrivateRoomManagerComponent implements OnInit, OnChanges, OnDestroy {
  @ViewChild('dialogEl') dialogRef?: ElementRef<HTMLElement>;

  private openedTimestamp = 0;

  @Input() isOpen = false;
  @Input() initialTab: PrivateModalTab = 'create';
  @Input() activeRoom: PrivateRacePayload | null = null;
  @Input() isPreview = false;
  @Input() activeUserId = '';
  @Input() activeUserName = '';
  @Input() isUserAdmin = false;
  @Input() isSubscriber = false;
  @Input() isRegisteredUser = false;
  @Input() isWatchConnected = false;
  @Input() deviceToken = '';
  @Input() userSubscriptionTier = 'free';
  @Input() activeRacersCount = 0;
  @Input() externalError = '';
  @Input() siteView: 'home' | 'regatta' | 'cockpit' = 'home';
  @Input() prefilledDuelLogin = '';
  @Input() prefilledDuelChallengeMode = false;

  @Output() modalClose = new EventEmitter<void>();
  @Output() prefilledDuelHandled = new EventEmitter<void>();
  @Output() openModalRequest = new EventEmitter<PrivateModalTab>();
  @Output() roomSelected = new EventEmitter<{ payload: PrivateRacePayload; pushUrl: boolean; isPreview?: boolean }>();
  @Output() roomUpdated = new EventEmitter<PrivateRacePayload>();
  @Output() roomClosedOrLeft = new EventEmitter<{ closedOnServer: boolean; raceId?: string }>();
  @Output() botsToggled = new EventEmitter<boolean>();
  @Output() requestAccountModal = new EventEmitter<'login' | 'register'>();
  @Output() bannerCollapsedChange = new EventEmitter<boolean>();
  @Output() viewRankingRequest = new EventEmitter<string>();
  @Output() raceStartTriggered = new EventEmitter<{ countdownSeconds: number; isFirstStroke?: boolean }>();
  @Output() roomsOrDuelsCountChanged = new EventEmitter<void>();
  @Output() openSubscriptionModalRequest = new EventEmitter<void>();
  @Output() leaveRoomRequest = new EventEmitter<void>();

  activeTab: PrivateModalTab = 'create';
  isBannerCollapsed = false;

  // Selected Game Mode for Creation: 'solo' | 'bot_duel' | 'duel_1v1' | 'multi'
  selectedGameMode: 'solo' | 'bot_duel' | 'duel_1v1' | 'multi' = 'solo';

  // Mode de départ spécifique au mode Solo ('first_stroke' par défaut ou 'countdown')
  soloStartMode: 'first_stroke' | 'countdown' = 'first_stroke';

  // Bot difficulty pace presets (plage autorisée : 1:45 -> 2:45 aux 500m)
  readonly BOT_PACE_MIN = 105;
  readonly BOT_PACE_MAX = 165;
  readonly botPacePresets = [
    { labelKey: 'PRIV_BOT_PRESET_LEISURE', pace: 165, time: '2:45/500m' },
    { labelKey: 'PRIV_BOT_PRESET_STEADY', pace: 145, time: '2:25/500m' },
    { labelKey: 'PRIV_BOT_PRESET_INTERMEDIATE', pace: 130, time: '2:10/500m' },
    { labelKey: 'PRIV_BOT_PRESET_ADVANCED', pace: 115, time: '1:55/500m' },
    { labelKey: 'PRIV_BOT_PRESET_EXPERT', pace: 105, time: '1:45/500m' }
  ];
  isCustomBotPace = false;
  customBotPaceText = '2:00';
  botPaceError = '';

  formatPace(seconds: number): string {
    const s = Math.round(seconds);
    return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`;
  }

  /** Convertit "m:ss" (ou secondes) en secondes ; null si invalide. */
  parsePace(text: string): number | null {
    const m = /^\s*(\d{1,2}):([0-5]\d)\s*$/.exec(text || '');
    if (m) return Number(m[1]) * 60 + Number(m[2]);
    const n = Number(String(text || '').trim());
    return Number.isFinite(n) && n > 0 && /^\d+$/.test(String(text).trim()) ? n : null;
  }

  selectBotPreset(pace: number): void {
    this.isCustomBotPace = false;
    this.botPaceError = '';
    this.botMaxPace = pace;
  }

  selectCustomBotPace(): void {
    this.isCustomBotPace = true;
    this.customBotPaceText = this.formatPace(this.botMaxPace);
    this.onCustomBotPaceChange(this.customBotPaceText);
  }

  onCustomBotPaceChange(text: string): void {
    this.customBotPaceText = text;
    const p = this.parsePace(text);
    if (p === null || p < this.BOT_PACE_MIN || p > this.BOT_PACE_MAX) {
      this.botPaceError = this.i18n.t('PRIV_BOT_PACE_RANGE_ERR', {
        min: this.formatPace(this.BOT_PACE_MIN),
        max: this.formatPace(this.BOT_PACE_MAX)
      });
    } else {
      this.botPaceError = '';
      this.botMaxPace = p;
    }
  }

  // Create form fields
  roomTitle = '';
  targetDistance = 2000;
  maxParticipants = 8;
  startMode: 'manual' | 'scheduled' = 'manual';
  scheduledDateTime = '';
  selectedTimezone: string = typeof Intl !== 'undefined' ? (Intl.DateTimeFormat().resolvedOptions().timeZone || 'Europe/Paris') : 'Europe/Paris';

  readonly supportedTimezones = [
    { id: 'Europe/Paris', labelKey: 'TZ_EUROPE_PARIS' },
    { id: 'Europe/London', labelKey: 'TZ_EUROPE_LONDON' },
    { id: 'UTC', labelKey: 'TZ_UTC' },
    { id: 'America/New_York', labelKey: 'TZ_AMERICA_NEW_YORK' },
    { id: 'America/Chicago', labelKey: 'TZ_AMERICA_CHICAGO' },
    { id: 'America/Denver', labelKey: 'TZ_AMERICA_DENVER' },
    { id: 'America/Los_Angeles', labelKey: 'TZ_AMERICA_LOS_ANGELES' },
    { id: 'America/Sao_Paulo', labelKey: 'TZ_AMERICA_SAO_PAULO' },
    { id: 'Asia/Dubai', labelKey: 'TZ_ASIA_DUBAI' },
    { id: 'Asia/Singapore', labelKey: 'TZ_ASIA_SINGAPORE' },
    { id: 'Asia/Tokyo', labelKey: 'TZ_ASIA_TOKYO' },
    { id: 'Australia/Sydney', labelKey: 'TZ_AUSTRALIA_SYDNEY' },
    { id: 'Pacific/Auckland', labelKey: 'TZ_PACIFIC_AUCKLAND' }
  ];
  botCount = 0;
  botMinPace = 165; // Loisir (2:45 / 500m)
  botMaxPace = 145; // 2:25 / 500m
  multiBotCount = 0;
  isCustomBotMinPace = false;
  customBotMinPaceText = '2:45';
  botMinPaceError = '';
  isCustomBotMaxPace = false;
  customBotMaxPaceText = '1:55';
  botMaxPaceError = '';

  get maxDistanceAllowed(): number {
    if (this.isUserAdmin) return 100000;
    if (this.quotaInfo?.maxDistance !== undefined) return this.quotaInfo.maxDistance;
    const rawTier = String(this.userSubscriptionTier || (this.isSubscriber ? 'intermediate' : 'free')).toLowerCase().trim();
    if (rawTier === 'pro' || rawTier === 'elite_pro' || rawTier === 'premium') return 10000;
    if (rawTier === 'club' || rawTier === 'standard' || rawTier === 'intermediate') return 5000;
    return 2000;
  }

  get maxParticipantsAllowed(): number {
    if (this.quotaInfo?.maxParticipants !== undefined) {
      const quotaMax = Math.min(100, Math.max(2, Number(this.quotaInfo.maxParticipants) || 2));
      return this.isUserAdmin ? Math.max(30, quotaMax) : quotaMax;
    }
    if (this.isUserAdmin) return 30;
    const rawTier = String(this.userSubscriptionTier || (this.isSubscriber ? 'intermediate' : 'free')).toLowerCase().trim();
    if (rawTier === 'pro' || rawTier === 'elite_pro' || rawTier === 'premium' || rawTier === 'club_elite') return 10;
    if (rawTier === 'club' || rawTier === 'standard' || rawTier === 'intermediate' || rawTier === 'competitor') return 5;
    return this.isSubscriber ? 5 : 2;
  }

  get canCreateDuel1v1(): boolean {
    if (this.isUserAdmin) return true;
    if (this.quotaInfo?.canCreateDuel1v1 !== undefined) return Boolean(this.quotaInfo.canCreateDuel1v1);
    return true;
  }

  get maxBotsAllowed(): number {
    if (this.isUserAdmin) return Math.max(10, Number(this.quotaInfo?.maxBots) || 10);
    if (this.quotaInfo?.maxBots !== undefined) return this.quotaInfo.maxBots;
    const rawTier = String(this.userSubscriptionTier || (this.isSubscriber ? 'competitor' : 'free')).toLowerCase().trim();
    if (rawTier === 'pro' || rawTier === 'elite_pro' || rawTier === 'elite' || rawTier === 'premium' || rawTier === 'club_elite') return 5;
    if (rawTier === 'club' || rawTier === 'standard' || rawTier === 'intermediate' || rawTier === 'competitor') return 3;
    if (rawTier === 'free') return 1;
    return this.isSubscriber ? 3 : 1;
  }

  get activeLobbyBotOptions(): number[] {
    const max = Math.max(1, this.maxBotsAllowed);
    return Array.from({ length: max }, (_, idx) => idx + 1);
  }

  get multiBotCountOptions(): number[] {
    const max = this.maxBotsAllowed;
    const opts: number[] = [];
    for (let i = 0; i <= max; i++) {
      opts.push(i);
    }
    return opts;
  }

  selectMultiBotMinPreset(pace: number): void {
    this.isCustomBotMinPace = false;
    this.botMinPaceError = '';
    this.botMinPace = pace;
  }

  selectCustomBotMinPace(): void {
    this.isCustomBotMinPace = true;
    this.customBotMinPaceText = this.formatPace(this.botMinPace);
    this.onCustomBotMinPaceChange(this.customBotMinPaceText);
  }

  onCustomBotMinPaceChange(text: string): void {
    this.customBotMinPaceText = text;
    const p = this.parsePace(text);
    if (p === null || p < this.BOT_PACE_MIN || p > this.BOT_PACE_MAX) {
      this.botMinPaceError = `Allure entre ${this.formatPace(this.BOT_PACE_MIN)} et ${this.formatPace(this.BOT_PACE_MAX)} /500m.`;
    } else {
      this.botMinPaceError = '';
      this.botMinPace = p;
    }
  }

  selectMultiBotMaxPreset(pace: number): void {
    this.isCustomBotMaxPace = false;
    this.botMaxPaceError = '';
    this.botMaxPace = pace;
  }

  selectCustomBotMaxPace(): void {
    this.isCustomBotMaxPace = true;
    this.customBotMaxPaceText = this.formatPace(this.botMaxPace);
    this.onCustomBotMaxPaceChange(this.customBotMaxPaceText);
  }

  onCustomBotMaxPaceChange(text: string): void {
    this.customBotMaxPaceText = text;
    const p = this.parsePace(text);
    if (p === null || p < this.BOT_PACE_MIN || p > this.BOT_PACE_MAX) {
      this.botMaxPaceError = `Allure entre ${this.formatPace(this.BOT_PACE_MIN)} et ${this.formatPace(this.BOT_PACE_MAX)} /500m.`;
    } else {
      this.botMaxPaceError = '';
      this.botMaxPace = p;
    }
  }

  updateLobbyBots(count: number): void {
    if (!this.activeRoom || this.isActionBusy) return;
    if (this.isActiveRoomCountdownOrRunning) {
      this.actionError = this.i18n.t('PRIV_FEEDBACK_BOTS_LOCKED');
      this.cdr.markForCheck();
      return;
    }
    const identifier = this.activeRoomCode || this.activeRoom.race?.id;
    if (!identifier) return;

    this.isActionBusy = true;
    this.rowerService
      .toggleBots(
        count > 0,
        identifier,
        this.activeUserId,
        count,
        this.botMinPace,
        this.botMaxPace
      )
      .subscribe({
        next: () => {
          this.isActionBusy = false;
          this.showFeedback(count > 0 ? this.i18n.t('PRIV_FEEDBACK_BOTS_UPDATED', { count }) : this.i18n.t('PRIV_FEEDBACK_BOTS_REMOVED'));
          this.refreshActiveRoom();
          this.cdr.markForCheck();
        },
        error: (err) => {
          this.isActionBusy = false;
          this.actionError = err?.error?.message || err?.error?.error || 'Erreur bots salon';
          this.cdr.markForCheck();
        }
      });
  }

  selectedActiveBotCount = 0;

  addQuickBots(count?: number): void {
    const chosen = count !== undefined && count > 0 ? count : (this.selectedActiveBotCount > 0 ? this.selectedActiveBotCount : this.maxBotsAllowed);
    const target = Math.min(this.maxBotsAllowed, Math.max(1, chosen));
    this.updateLobbyBots(target);
  }

  get activeRoomBotCount(): number {
    return this.activeRoom?.race?.botCount ?? (this.activeRoom as any)?.botCount ?? 0;
  }
  countdownMinutes = 5;
  requireApproval = true;
  readonly distancePresets = [500, 1000, 2000, 5000, 10000];

  createTitleError = '';
  createGeneralError = '';
  isCreating = false;

  // Join form fields
  joinInput = '';
  joinError = '';
  isJoining = false;

  // Parcours 2 : Ticket Invité de Salon (Code à 5 caractères atomique)
  guestTicketName = '';
  guestTicketPin = '';
  guestTicketLane = 0;
  guestTicketCountdownSeconds = 0;
  isGeneratingGuestTicket = false;
  guestTicketError = '';
  private guestTicketTimerSub?: Subscription;

  // Share & host action state
  feedbackMessage = '';
  actionError = '';
  isActionBusy = false;
  canNativeShare = false;
  isMobileDevice = false;

  // Envoi automatique / forcé du PIN vers la montre Garmin
  isPushingPinToWatch = false;
  pinPushStatus: 'idle' | 'sent' | 'error' = 'idle';
  pinPushFeedback = '';
  isInviteUrlExpanded = false;
  private lastAutoPushedRoomKey = '';
  private pinPushResetTimer?: ReturnType<typeof setTimeout>;

  // Invitations pseudo/e-mail & Calendrier (post-création)
  duelInviteEmail = '';
  selectedDuelUser: UserSearchResult | null = null;
  duelSuggestions: UserSearchResult[] = [];
  duelIsSearching = false;
  duelShowNoResults = false;
  duelInviteFriendsOnly = false;
  private duelSearchTimer?: ReturnType<typeof setTimeout>;

  multiInviteEntries: InviteEntry[] = [];
  multiEmailInput = '';
  multiSuggestions: UserSearchResult[] = [];
  multiIsSearching = false;
  multiShowNoResults = false;
  multiFriendsOnly = false;
  private multiSearchTimer?: ReturnType<typeof setTimeout>;

  // Invitations lors de la création (mode multi)
  createInvitees: InviteEntry[] = [];
  createInviteInput = '';
  createSuggestions: UserSearchResult[] = [];
  createIsSearching = false;
  createShowNoResults = false;
  createInviteError = '';
  createFriendsOnly = false;
  private createSearchTimer?: ReturnType<typeof setTimeout>;

  includeCalendarInvite = true;
  isSendingInvites = false;
  inviteSuccessMessage = '';
  inviteErrorMessage = '';

  // Quotas & Montre connectée
  quotaInfo: RoomCreationQuotaInfo | null = null;
  isLoadingQuotas = false;

  // Saved / My Rooms list
  savedSalons: SavedPrivateSalon[] = [];
  liveRoomsMap: Map<string, PrivateRacePayload> = new Map();
  isLoadingRooms = false;

  // Duels 1v1 : création de défi, recherche d'adversaire disponible & gestion des défis
  duelTargetLogin = '';
  duelSlotStartLocal = '';
  duelSlotDurationMinutes = 60;
  isSendingDuelChallenge = false;
  duelChallengeSuccess = '';
  duelChallengeError = '';

  duelFindLeague = 'all';
  duelFindCountry = '';
  duelFindGender = 'all';
  duelFindFriendsOnly = false;
  isSearchingAvailablePlayers = false;
  hasSearchedAvailablePlayers = false;
  availableDuelPlayers: AvailableDuelPlayer[] = [];

  receivedDuelChallenges: DuelChallenge[] = [];
  sentDuelChallenges: DuelChallenge[] = [];
  blockedDuelSlots: DuelChallenge[] = [];
  isLoadingDuelChallenges = false;
  duelActionBusyId = '';
  resendingDuelInviteId = '';
  duelManageMessage = '';
  duelManageError = '';

  private feedbackTimer?: ReturnType<typeof setTimeout>;
  private socketSub?: Subscription;
  private duelSocketSub?: Subscription;
  private roomListSub?: Subscription;
  private modalPollSub?: Subscription;

  constructor(
    private rowerService: RowerService,
    private friendsService: FriendsService,
    public i18n: I18nService,
    private socketService: SocketService,
    private cdr: ChangeDetectorRef
  ) {}

  myFriends: FriendListEntry[] = [];

  loadMyFriends(): void {
    if (!this.isRegisteredUser) {
      this.myFriends = [];
      return;
    }
    this.friendsService.getFriends().subscribe({
      next: (res) => {
        this.myFriends = res.friends || [];
        this.cdr.markForCheck();
      },
      error: () => {}
    });
  }

  addFriendToCreateInvite(friend: FriendListEntry): void {
    this.selectCreateSuggestion({
      id: friend.userId,
      login: friend.login,
      name: friend.name,
      currentLeague: friend.currentLeague,
      country: friend.country
    } as UserSearchResult);
  }

  isFriendAlreadyInvited(friend: FriendListEntry): boolean {
    const fid = (friend.userId || '').toLowerCase();
    const flogin = (friend.login || '').toLowerCase();
    return this.createInvitees.some(
      (e) => e.value.toLowerCase() === fid || e.label.toLowerCase() === flogin
    );
  }

  ngOnInit(): void {
    this.canNativeShare = typeof navigator !== 'undefined' && typeof navigator.share === 'function';
    this.isMobileDevice = typeof window !== 'undefined' && (
      window.innerWidth <= 768 ||
      /Android|iPhone|iPad|iPod|Mobile/i.test(navigator.userAgent || '') ||
      (typeof navigator !== 'undefined' && (navigator.maxTouchPoints || 0) > 0)
    );
    this.loadSavedSalonsFromStorage();
    this.restoreRoomCreationPrefs(Boolean(this.prefilledDuelLogin || this.prefilledDuelChallengeMode));
    if (!this.roomTitle) {
      this.roomTitle = this.defaultRoomTitle();
    }
    if (!this.duelSlotStartLocal) {
      this.duelSlotStartLocal = this.getDefaultDuelSlotLocal();
    }
    if (!this.guestTicketName) {
      this.guestTicketName = this.activeUserName || `Rameur_${Math.floor(10 + Math.random() * 89)}`;
    }
    this.socketSub = this.socketService.onPrivateRoomUpdate().subscribe((update) => {
      if (this.activeRoom && (update.raceId === this.activeRoom.race?.id || update.raceId === this.activeRoom.code)) {
        this.refreshActiveRoom();
      }
    });
    this.duelSocketSub = this.socketService.onDuelEvent().subscribe((ev) => {
      if (
        ev.eventType === 'challenge_cancelled' ||
        ev.eventType === 'challenge_deleted' ||
        (ev.eventType === 'challenge_responded' && ev.accepted === false)
      ) {
        this.removeSavedDuelSalonLocal({
          challengeId: ev.challengeId,
          roomId: ev.roomId,
          roomCode: ev.roomCode
        });
      }
      if (this.activeUserId) {
        this.refreshMyDuels();
        this.refreshMyRooms();
      }
    });
    this.roomListSub = this.socketService.onRoomListUpdated().subscribe(() => {
      if (this.activeUserId) {
        this.refreshMyDuels();
        this.refreshMyRooms();
      }
    });
  }

  ngOnDestroy(): void {
    if (this.socketSub) {
      this.socketSub.unsubscribe();
    }
    if (this.duelSocketSub) {
      this.duelSocketSub.unsubscribe();
    }
    if (this.roomListSub) {
      this.roomListSub.unsubscribe();
    }
    if (this.modalPollSub) {
      this.modalPollSub.unsubscribe();
    }
    if (this.guestTicketTimerSub) {
      this.guestTicketTimerSub.unsubscribe();
    }
    if (this.feedbackTimer) {
      clearTimeout(this.feedbackTimer);
    }
    if (this.pinPushResetTimer) {
      clearTimeout(this.pinPushResetTimer);
    }
  }

  ngOnChanges(changes: SimpleChanges): void {
    if (changes['activeUserId'] || changes['isRegisteredUser']) {
      this.savedSalons = [];
      this.receivedDuelChallenges = [];
      this.sentDuelChallenges = [];
      this.liveRoomsMap.clear();
      this.loadSavedSalonsFromStorage();
      this.refreshRoomLimits();
      if (this.isOpen) {
        this.refreshMyRooms();
        this.refreshMyDuels();
        this.loadMyFriends();
        this.loadMyFriends();
      }
      this.cdr.markForCheck();
    }

    if (changes['activeRoom']) {
      if (this.activeRoom?.race?.code) {
        this.rememberSalon(this.activeRoom);
      }
      this.checkAutoCollapseOnMobile();
      this.autoPushPinIfEligible();
      this.cdr.markForCheck();
    }

    if (changes['isWatchConnected'] || changes['deviceToken']) {
      this.autoPushPinIfEligible();
    }

    if (changes['siteView']) {
      if (this.siteView === 'home') {
        this.setBannerCollapsed(false);
      } else {
        this.checkAutoCollapseOnMobile();
      }
      this.cdr.markForCheck();
    }

    if (changes['initialTab'] && this.initialTab) {
      this.activeTab = this.resolveTab(this.initialTab);
    }

    if ((changes['prefilledDuelLogin'] || changes['prefilledDuelChallengeMode']) && (this.prefilledDuelLogin || this.prefilledDuelChallengeMode)) {
      this.applyPrefilledDuelChallenge();
    }

    if (changes['isOpen']) {
      if (this.isOpen) {
        this.openedTimestamp = Date.now();
        this.activeTab = this.resolveTab(this.initialTab);
        this.actionError = '';
        if (this.externalError) {
          this.joinError = this.externalError;
        }
        this.restoreRoomCreationPrefs(Boolean(this.prefilledDuelLogin || this.prefilledDuelChallengeMode));
        if (!this.roomTitle.trim()) {
          this.roomTitle = this.defaultRoomTitle();
        }
        if (!this.duelSlotStartLocal) {
          this.duelSlotStartLocal = this.getDefaultDuelSlotLocal();
        }
        if (this.prefilledDuelLogin || this.prefilledDuelChallengeMode) {
          this.applyPrefilledDuelChallenge();
        }
        this.refreshRoomLimits();
        this.triggerAutoCleanup();
        this.refreshMyRooms();
        this.refreshMyDuels();
        this.loadMyFriends();
        this.refreshActiveRoom();
        this.autoPushPinIfEligible();
        this.startModalPolling();
        this.syncDialogState(true);
      } else {
        this.stopModalPolling();
        this.syncDialogState(false);
      }
    }
  }

  private startModalPolling(): void {
    this.stopModalPolling();
    this.modalPollSub = interval(12000).subscribe(() => {
      if (this.isOpen && this.activeRoom && !this.socketService.isConnected()) {
        this.refreshActiveRoom();
      }
    });
  }

  private stopModalPolling(): void {
    if (this.modalPollSub) {
      this.modalPollSub.unsubscribe();
      this.modalPollSub = undefined;
    }
  }

  public toggleInviteUrl(): void {
    this.isInviteUrlExpanded = !this.isInviteUrlExpanded;
    this.cdr.markForCheck();
  }

  private getActiveRoomWatchKey(): string {
    const id = this.activeRoom?.race?.id || this.activeRoomCode || '';
    const pin = this.activeRoomPin || '';
    const uid = (this.activeUserId || '').trim().toLowerCase();
    return `${id}:${pin}:${uid}`;
  }

  public autoPushPinIfEligible(force = false): void {
    if (!this.activeRoom || this.isRoomCompleted) return;
    if (this.isWatchEngaged) return;
    if (!this.isWatchConnected && !this.deviceToken) return;
    const identifier = this.activeRoomCode || this.activeRoom.race?.id;
    if (!identifier) return;
    const key = this.getActiveRoomWatchKey();
    if (!force && this.lastAutoPushedRoomKey === key) return;
    this.lastAutoPushedRoomKey = key;

    this.rowerService.pushPinToWatch(identifier, this.activeUserId, this.deviceToken).subscribe({
      next: () => {
        this.cdr.markForCheck();
      },
      error: () => {
        // Silencieux en mode automatique : on laisse la possibilité de relancer manuellement
        if (this.lastAutoPushedRoomKey === key) {
          this.lastAutoPushedRoomKey = '';
        }
      }
    });
  }

  public sendPinToWatch(): void {
    if (!this.activeRoom || this.isPushingPinToWatch || this.isRoomCompleted) return;
    const identifier = this.activeRoomCode || this.activeRoom.race?.id;
    if (!identifier) return;

    if (this.pinPushResetTimer) {
      clearTimeout(this.pinPushResetTimer);
      this.pinPushResetTimer = undefined;
    }

    this.isPushingPinToWatch = true;
    this.pinPushStatus = 'idle';
    this.pinPushFeedback = '';
    this.actionError = '';
    this.cdr.markForCheck();

    this.rowerService.pushPinToWatch(identifier, this.activeUserId, this.deviceToken).subscribe({
      next: (res) => {
        this.isPushingPinToWatch = false;
        this.pinPushStatus = 'sent';
        this.lastAutoPushedRoomKey = this.getActiveRoomWatchKey();
        const msg = this.i18n.t('PIN_SENT_TO_WATCH_FEEDBACK');
        this.pinPushFeedback = `✓ ${msg}`;
        this.showFeedback(`✓ ${msg}`);
        // Rafraîchir rapidement au cas où la montre valide dans la foulée
        setTimeout(() => this.refreshActiveRoom(), 1500);
        this.pinPushResetTimer = setTimeout(() => {
          this.pinPushStatus = 'idle';
          this.pinPushFeedback = '';
          this.cdr.markForCheck();
        }, 4500);
        this.cdr.markForCheck();
      },
      error: (err) => {
        this.isPushingPinToWatch = false;
        this.pinPushStatus = 'error';
        const code = err?.error?.code;
        const msg =
          code === 'NO_WATCH_PAIRED'
            ? this.i18n.t('PIN_SEND_NO_WATCH_ERROR')
            : (err?.error?.message || err?.error?.error || this.i18n.t('PRIV_PIN_SEND_ERROR'));
        this.pinPushFeedback = `⚠️ ${msg}`;
        this.pinPushResetTimer = setTimeout(() => {
          this.pinPushStatus = 'idle';
          this.cdr.markForCheck();
        }, 6000);
        this.cdr.markForCheck();
      }
    });
  }

  public refreshActiveRoom(): void {
    const code = this.activeRoomCode;
    if (!code) return;
    this.rowerService.getPrivateRace(code).subscribe({
      next: (updated) => {
        this.activeRoom = updated;
        this.roomUpdated.emit(updated);
        this.cdr.markForCheck();
      },
      error: () => {}
    });
  }

  private resolveTab(requested: PrivateModalTab): PrivateModalTab {
    if (requested === 'share' && !this.activeRoom) {
      return 'create';
    }
    return requested;
  }

  private defaultRoomTitle(): string {
    const cleanName = (this.activeUserName || '').trim();
    return cleanName ? this.i18n.t('PRIV_DEFAULT_ROOM_NAME', { name: cleanName }) : this.i18n.t('PRIV_DEFAULT_PRIVATE_REGATTA');
  }

  private syncDialogState(open: boolean): void {
    if (open) {
      setTimeout(() => {
        const firstInput = this.dialogRef?.nativeElement?.querySelector<HTMLElement>(
          'input, select, textarea, button:not(.priv-close-btn)'
        );
        firstInput?.focus();
        this.cdr.markForCheck();
      }, 50);
    }
  }

  onNativeDialogClose(): void {
    if (this.isOpen) {
      this.closeModal();
    }
  }

  onBackdropClick(_event?: MouseEvent): void {
    // La fermeture au clic sur le fond est désactivée selon les exigences IHM.
    // La modale se ferme uniquement via la croix ou les boutons explicites.
  }

  closeModal(): void {
    this.isOpen = false;
    this.stopModalPolling();
    this.modalClose.emit();
    this.cdr.markForCheck();
  }

  switchTab(tab: PrivateModalTab): void {
    if (tab === 'share' && !this.activeRoom) return;
    this.activeTab = tab;
    this.actionError = '';
    if (tab === 'join') {
      this.refreshMyDuels();
      this.refreshMyRooms();
    } else if (tab === 'duels') {
      this.refreshMyDuels();
    } else if (tab === 'create') {
      this.refreshRoomLimits();
    } else if (tab === 'share') {
      this.autoPushPinIfEligible();
    }
    this.cdr.markForCheck();
  }

  onTabKeydown(event: KeyboardEvent): void {
    const availableTabs: PrivateModalTab[] = this.activeRoom
      ? ['create', 'share', 'join', 'duels']
      : ['create', 'join', 'duels'];
    const currentIdx = availableTabs.indexOf(this.activeTab);
    let targetTab: PrivateModalTab | null = null;
    if (event.key === 'ArrowRight') {
      event.preventDefault();
      targetTab = availableTabs[(currentIdx + 1) % availableTabs.length];
    } else if (event.key === 'ArrowLeft') {
      event.preventDefault();
      targetTab = availableTabs[(currentIdx - 1 + availableTabs.length) % availableTabs.length];
    }
    if (targetTab) {
      this.switchTab(targetTab);
      const btn = this.dialogRef?.nativeElement?.querySelector<HTMLButtonElement>(
        `#priv-tab-${targetTab}`
      );
      btn?.focus();
    }
  }

  get isRoomCompleted(): boolean {
    return Boolean(
      this.activeRoom &&
      (this.activeRoom.status === 'COMPLETED' ||
       this.activeRoom.status === 'finished' ||
       this.activeRoom.race?.status === 'COMPLETED' ||
       this.activeRoom.race?.status === 'finished')
    );
  }

  get canManageActiveRoom(): boolean {
    if (!this.activeRoom) return false;
    if (this.isUserAdmin) return true;
    const hostId = (this.activeRoom.race?.hostUserId || '').trim();
    const origHostId = ((this.activeRoom.race as any)?.originalHostUserId || '').trim();
    const uid = (this.activeUserId || '').trim();
    if (!uid || uid === 'anonymous') return false;
    if (!hostId || hostId === 'anonymous') return false;
    return (
      hostId.toLowerCase() === uid.toLowerCase() ||
      (Boolean(origHostId) && origHostId.toLowerCase() === uid.toLowerCase())
    );
  }

  get isActiveRoomRunning(): boolean {
    if (!this.activeRoom) return false;
    const st = String(this.activeRoom.status || '').toLowerCase();
    const raceSt = String(this.activeRoom.race?.status || '').toLowerCase();
    const internalSt = String((this.activeRoom as any).internalStatus || (this.activeRoom.race as any)?.internalStatus || '').toUpperCase();
    const isRunningStatus =
      st === 'in_progress' ||
      st === 'running' ||
      raceSt === 'in_progress' ||
      raceSt === 'running' ||
      internalSt === 'RUNNING';
    if (!isRunningStatus) return false;
    const sched = this.activeRoomScheduledStartTime;
    if (sched) {
      const schedMs = new Date(sched).getTime();
      const startedAt = (this.activeRoom.race as any)?.startedAt || (this.activeRoom as any)?.startedAt;
      if (Number.isFinite(schedMs) && !startedAt && Date.now() < schedMs) {
        return false;
      }
    }
    return true;
  }

  get isActiveRoomCountdown(): boolean {
    if (!this.activeRoom) return false;
    const st = String(this.activeRoom.status || '').toLowerCase();
    const raceSt = String(this.activeRoom.race?.status || '').toLowerCase();
    const internalSt = String((this.activeRoom as any).internalStatus || (this.activeRoom.race as any)?.internalStatus || '').toUpperCase();
    return st === 'countdown' || raceSt === 'countdown' || internalSt === 'COUNTDOWN';
  }

  get isActiveRoomCountdownOrRunning(): boolean {
    return this.isActiveRoomRunning || this.isActiveRoomCountdown;
  }

  get isBotDuelRoom(): boolean {
    return Boolean(this.activeRoom?.race?.isBotDuel || (this.activeRoom as any)?.isBotDuel);
  }

  get isSoloRoom(): boolean {
    return Boolean(this.activeRoom?.race?.isSolo || (this.activeRoom as any)?.isSolo);
  }

  get isDuel1v1Room(): boolean {
    return Boolean(
      this.activeRoom?.race?.isDuel1v1 ||
      (this.activeRoom as any)?.isDuel1v1 ||
      (this.activeRoom?.race as any)?.gameMode === 'duel_1v1' ||
      (this.activeRoom as any)?.gameMode === 'duel_1v1'
    );
  }

  formatPlayerDisplay(name?: string, login?: string, email?: string): string {
    const cleanName = (name || '').trim();
    const cleanLogin = (login || '').trim();
    const cleanEmail = (email || '').trim();

    if (cleanName && cleanLogin && cleanName.toLowerCase() !== cleanLogin.toLowerCase()) {
      return `${cleanName} (@${cleanLogin})`;
    }
    if (cleanName) return cleanName;
    if (cleanLogin) return `@${cleanLogin}`;
    if (cleanEmail) return this.i18n.t('DUEL_GUEST_EMAIL', { email: cleanEmail });
    return this.i18n.t('DUEL_OPPONENT_FALLBACK');
  }

  getDuelOpponentDisplay(source: any): string {
    if (!source) return 'Adversaire';

    const uid = (this.activeUserId || '').trim().toLowerCase();
    const uname = (this.activeUserName || '').trim().toLowerCase();

    const ch = source.duelChallenge || (source.race as any)?.duelChallenge || source;

    const challengerUserId = (ch.challengerUserId || source.challengerUserId || '').trim().toLowerCase();
    const challengerLogin = (ch.challengerLogin || source.challengerLogin || '').trim();
    const challengerName = (ch.challengerName || source.challengerName || '').trim();

    const challengedUserId = (ch.challengedUserId || source.challengedUserId || '').trim().toLowerCase();
    const challengedLogin = (ch.challengedLogin || source.challengedLogin || '').trim();
    const challengedName = (ch.challengedName || source.challengedName || '').trim();
    const challengedEmail = (ch.challengedEmail || source.opponentEmail || '').trim();

    const isChallenger = (challengerUserId && challengerUserId === uid) ||
                         (challengerLogin && (challengerLogin.toLowerCase() === uid || challengerLogin.toLowerCase() === uname));

    const isChallenged = (challengedUserId && challengedUserId === uid) ||
                         (challengedLogin && (challengedLogin.toLowerCase() === uid || challengedLogin.toLowerCase() === uname));

    if (isChallenger) {
      return this.formatPlayerDisplay(challengedName, challengedLogin, challengedEmail);
    } else if (isChallenged) {
      return this.formatPlayerDisplay(challengerName, challengerLogin);
    } else if (challengerName || challengerLogin || challengedName || challengedLogin) {
      const p1 = this.formatPlayerDisplay(challengerName, challengerLogin);
      const p2 = this.formatPlayerDisplay(challengedName, challengedLogin, challengedEmail);
      return `${p1} vs ${p2}`;
    }

    if (source.opponentName || source.opponentLogin || source.opponentEmail) {
      return this.formatPlayerDisplay(source.opponentName, source.opponentLogin, source.opponentEmail);
    }

    return this.i18n.t('DUEL_OPPONENT_FALLBACK');
  }

  get activeDuelOpponentDisplay(): string {
    if (!this.activeRoom) return '';
    return this.getDuelOpponentDisplay(this.activeRoom);
  }

  get activeDuelBannerTitle(): string {
    if (!this.activeRoom) return '';
    const opp = this.activeDuelOpponentDisplay;
    if (opp.includes(' vs ')) {
      return this.i18n.t('PRIV_DUEL_TITLE_VS', { match: opp });
    }
    return this.i18n.t('PRIV_DUEL_TITLE_AGAINST', { opponent: opp });
  }

  isSalonDuel(salon: SavedPrivateSalon): boolean {
    if (salon.isDuel1v1) return true;
    const code = (salon.code || '').trim().toLowerCase();
    const id = (salon.id || '').trim();
    const all = [...this.receivedDuelChallenges, ...this.sentDuelChallenges];
    return all.some(d =>
      (d.roomCode && d.roomCode.toLowerCase() === code) ||
      (d.roomId && d.roomId === id)
    );
  }

  getSalonDuelTitle(salon: SavedPrivateSalon): string {
    const opp = this.getDuelOpponentDisplay(salon);
    if (opp.includes(' vs ')) {
      return `Duel : ${opp}`;
    }
    return `Contre ${opp}`;
  }

  getSalonDuelStatusChip(salon: SavedPrivateSalon): { label: string; isAccepted: boolean; isPending: boolean } | null {
    let status = salon.duelStatus;
    if (!status) {
      const code = (salon.code || '').trim().toLowerCase();
      const id = (salon.id || '').trim();
      const all = [...this.receivedDuelChallenges, ...this.sentDuelChallenges];
      const match = all.find(d =>
        (d.roomCode && d.roomCode.toLowerCase() === code) ||
        (d.roomId && d.roomId === id)
      );
      if (match) status = match.status;
    }
    if (!status) return null;
    if (status === 'ACCEPTED') {
      return { label: this.i18n.t('PRIV_DUEL_STATUS_CONFIRMED'), isAccepted: true, isPending: false };
    }
    if (status === 'PENDING') {
      return { label: '⏳ En attente', isAccepted: false, isPending: true };
    }
    if (status === 'REFUSED') {
      return { label: this.i18n.t('PRIV_DUEL_STATUS_DECLINED'), isAccepted: false, isPending: false };
    }
    if (status === 'EXPIRED') {
      return { label: this.i18n.t('PRIV_DUEL_STATUS_EXPIRED'), isAccepted: false, isPending: false };
    }
    return null;
  }

  get activeDuelChallenge(): DuelChallenge | null {
    const roomChallenge = this.activeRoom?.duelChallenge || (this.activeRoom?.race as any)?.duelChallenge;
    if (roomChallenge) return roomChallenge;
    const code = this.activeRoom?.code || this.activeRoom?.race?.code;
    const raceId = this.activeRoom?.id || this.activeRoom?.race?.id;
    if (!code && !raceId) return null;
    const all = [...this.receivedDuelChallenges, ...this.sentDuelChallenges];
    return all.find(d => (d.roomCode && code && d.roomCode.toLowerCase() === code.toLowerCase()) ||
                         (d.roomId && raceId && d.roomId === raceId)) || null;
  }

  get isChallengedPlayer(): boolean {
    const ch = this.activeDuelChallenge;
    if (!ch || !this.activeUserId) return false;
    const uid = this.activeUserId.trim().toLowerCase();
    return (Boolean(ch.challengedUserId) && ch.challengedUserId.toLowerCase() === uid) ||
           (Boolean(ch.challengedLogin) && ch.challengedLogin.toLowerCase() === uid);
  }

  get isChallengerPlayer(): boolean {
    const ch = this.activeDuelChallenge;
    if (!ch || !this.activeUserId) return false;
    const uid = this.activeUserId.trim().toLowerCase();
    return (Boolean(ch.challengerUserId) && ch.challengerUserId.toLowerCase() === uid) ||
           (Boolean(ch.challengerLogin) && ch.challengerLogin.toLowerCase() === uid);
  }

  acceptActiveDuel(): void {
    const ch = this.activeDuelChallenge;
    if (!ch) return;
    this.respondToDuel(ch, 'accept');
  }

  refuseActiveDuel(): void {
    const ch = this.activeDuelChallenge;
    if (!ch) return;
    this.respondToDuel(ch, 'refuse');
  }

  get canShareOrInvite(): boolean {
    return !this.isSoloRoom && !this.isBotDuelRoom && !this.isDuel1v1Room && !this.isDuelRoom;
  }

  selectGameMode(mode: 'solo' | 'bot_duel' | 'duel_1v1' | 'multi'): void {
    this.selectedGameMode = mode;
    const store = loadRoomCreationPrefs(this.activeUserId);
    this.applyModePrefsOrDefaults(mode, store.modes[mode]);
    this.cdr.markForCheck();
  }

  private restoreRoomCreationPrefs(preservePrefilledDuel = false): void {
    const store = loadRoomCreationPrefs(this.activeUserId);
    const targetMode: RoomCreationGameMode =
      !preservePrefilledDuel && store.lastGameMode ? store.lastGameMode : this.selectedGameMode;
    this.selectedGameMode = targetMode;
    this.applyModePrefsOrDefaults(targetMode, store.modes[targetMode]);
  }

  private applyModePrefsOrDefaults(mode: RoomCreationGameMode, rawPrefs?: RoomCreationModePrefs): void {
    if (mode === 'solo') {
      this.roomTitle = this.i18n.t('PRIV_SOLO_DEFAULT_TITLE', { name: this.activeUserName || this.i18n.t('PRIV_ME_LABEL') });
      this.maxParticipants = 1;
      this.botCount = 0;
      this.startMode = 'manual';
    } else if (mode === 'bot_duel') {
      this.roomTitle = `Duel 1v1 contre un Bot`;
      this.maxParticipants = 2;
      this.botCount = 1;
      this.startMode = 'manual';
    } else if (mode === 'duel_1v1') {
      this.roomTitle = `Duel 1v1 contre un Ami`;
      this.maxParticipants = 2;
      this.botCount = 0;
      this.startMode = 'manual';
    } else {
      this.roomTitle = this.defaultRoomTitle();
      this.maxParticipants = this.maxParticipantsAllowed;
      this.botCount = 0;
    }

    const prefs = resolveRestoredModePrefs(rawPrefs);
    if (!prefs) return;

    if (typeof prefs.roomTitle === 'string' && prefs.roomTitle.trim().length > 0) {
      this.roomTitle = prefs.roomTitle.trim();
    }
    if (typeof prefs.targetDistance === 'number' && Number.isFinite(prefs.targetDistance)) {
      const maxDist = this.isUserAdmin ? 100000 : this.maxDistanceAllowed;
      this.targetDistance = Math.min(maxDist, Math.max(100, Math.round(prefs.targetDistance)));
    }

    if (mode === 'solo') {
      if (prefs.soloStartMode === 'first_stroke' || prefs.soloStartMode === 'countdown') {
        this.soloStartMode = prefs.soloStartMode;
      }
    } else if (mode === 'bot_duel') {
      if (typeof prefs.botMaxPace === 'number' && Number.isFinite(prefs.botMaxPace)) {
        this.botMaxPace = Math.min(this.BOT_PACE_MAX, Math.max(this.BOT_PACE_MIN, Math.round(prefs.botMaxPace)));
      }
      this.isCustomBotPace = Boolean(prefs.isCustomBotPace);
      if (typeof prefs.customBotPaceText === 'string' && prefs.customBotPaceText.trim()) {
        this.customBotPaceText = prefs.customBotPaceText;
      } else {
        this.customBotPaceText = this.formatPace(this.botMaxPace);
      }
      this.botPaceError = '';
      if (this.isClubEliteOrAdmin) {
        this.coachModeEnabled = Boolean(prefs.coachModeEnabled);
        if (prefs.coachModeType === 'ghost' || prefs.coachModeType === 'plan') {
          this.coachModeType = prefs.coachModeType;
        }
        if (typeof prefs.selectedCoachPlanId === 'string') {
          this.selectedCoachPlanId = prefs.selectedCoachPlanId;
        }
      } else {
        this.coachModeEnabled = false;
      }
    } else if (mode === 'duel_1v1') {
      if (typeof prefs.duelTargetLogin === 'string') {
        this.duelTargetLogin = prefs.duelTargetLogin;
      }
      this.duelSlotStartLocal = prefs.duelSlotStartLocal || this.getDefaultDuelSlotLocal();
      if (typeof prefs.duelSlotDurationMinutes === 'number' && Number.isFinite(prefs.duelSlotDurationMinutes)) {
        this.duelSlotDurationMinutes = Math.min(240, Math.max(15, Math.round(prefs.duelSlotDurationMinutes)));
      }
      if (typeof prefs.duelFilterLeague === 'string') {
        this.duelFindLeague = prefs.duelFilterLeague;
      }
      if (typeof prefs.duelFilterGender === 'string') {
        this.duelFindGender = prefs.duelFilterGender;
      }
      if (typeof prefs.friendsOnly === 'boolean') {
        this.duelFindFriendsOnly = prefs.friendsOnly;
      }
      if (typeof prefs.selectedTimezone === 'string' && prefs.selectedTimezone.trim()) {
        this.selectedTimezone = prefs.selectedTimezone;
      }
    } else if (mode === 'multi') {
      if (typeof prefs.maxParticipants === 'number' && Number.isFinite(prefs.maxParticipants)) {
        this.maxParticipants = Math.min(this.maxParticipantsAllowed, Math.max(2, Math.round(prefs.maxParticipants)));
      }
      if (prefs.startMode === 'manual' || prefs.startMode === 'scheduled') {
        this.startMode = prefs.startMode;
      }
      if (typeof prefs.scheduledDateTime === 'string') {
        this.scheduledDateTime = prefs.scheduledDateTime;
      }
      if (typeof prefs.selectedTimezone === 'string' && prefs.selectedTimezone.trim()) {
        this.selectedTimezone = prefs.selectedTimezone;
      }
      if (typeof prefs.multiBotCount === 'number' && Number.isFinite(prefs.multiBotCount)) {
        this.multiBotCount = Math.min(this.maxBotsAllowed, Math.max(0, Math.round(prefs.multiBotCount)));
      }
      if (typeof prefs.botMinPace === 'number' && Number.isFinite(prefs.botMinPace)) {
        this.botMinPace = Math.min(this.BOT_PACE_MAX, Math.max(this.BOT_PACE_MIN, Math.round(prefs.botMinPace)));
      }
      if (typeof prefs.botMaxPace === 'number' && Number.isFinite(prefs.botMaxPace)) {
        this.botMaxPace = Math.min(this.BOT_PACE_MAX, Math.max(this.BOT_PACE_MIN, Math.round(prefs.botMaxPace)));
      }
      this.isCustomBotMinPace = Boolean(prefs.isCustomBotMinPace);
      this.isCustomBotMaxPace = Boolean(prefs.isCustomBotMaxPace);
      if (typeof prefs.customBotMinPaceText === 'string') {
        this.customBotMinPaceText = prefs.customBotMinPaceText;
      }
      if (typeof prefs.customBotMaxPaceText === 'string') {
        this.customBotMaxPaceText = prefs.customBotMaxPaceText;
      }
      this.requireApproval = Boolean(prefs.requireApproval);
      this.includeCalendarInvite = Boolean(prefs.includeCalendarInvite);
      if (typeof prefs.friendsOnly === 'boolean') {
        this.createFriendsOnly = prefs.friendsOnly;
      }
      if (Array.isArray(prefs.invitees)) {
        const maxInvites = Math.max(0, this.maxParticipants - (this.isUserAdmin ? 0 : 1));
        this.createInvitees = prefs.invitees
          .slice(0, maxInvites > 0 ? maxInvites : prefs.invitees.length)
          .map((e) => ({ ...e }));
      }
    }
  }

  private persistCurrentModePrefs(): void {
    const mode = this.selectedGameMode;
    const base: RoomCreationModePrefs = {
      roomTitle: this.roomTitle.trim(),
      targetDistance: Number(this.targetDistance) || 2000
    };

    if (mode === 'solo') {
      base.soloStartMode = this.soloStartMode;
    } else if (mode === 'bot_duel') {
      base.botMaxPace = this.botMaxPace;
      base.isCustomBotPace = this.isCustomBotPace;
      base.customBotPaceText = this.customBotPaceText;
      base.coachModeEnabled = this.coachModeEnabled;
      base.coachModeType = this.coachModeType;
      base.selectedCoachPlanId = this.selectedCoachPlanId ?? undefined;
    } else if (mode === 'duel_1v1') {
      base.duelTargetLogin = this.duelTargetLogin.trim();
      base.duelSlotStartLocal = this.duelSlotStartLocal;
      base.duelSlotDurationMinutes = Number(this.duelSlotDurationMinutes) || 60;
      base.duelFilterLeague = this.duelFindLeague;
      base.duelFilterGender = this.duelFindGender;
      base.selectedTimezone = this.selectedTimezone;
      base.friendsOnly = this.duelFindFriendsOnly;
    } else if (mode === 'multi') {
      base.maxParticipants = Number(this.maxParticipants) || this.maxParticipantsAllowed;
      base.startMode = this.startMode;
      base.scheduledDateTime = this.scheduledDateTime;
      base.selectedTimezone = this.selectedTimezone;
      base.multiBotCount = Number(this.multiBotCount) || 0;
      base.botMinPace = this.botMinPace;
      base.botMaxPace = this.botMaxPace;
      base.isCustomBotMinPace = this.isCustomBotMinPace;
      base.isCustomBotMaxPace = this.isCustomBotMaxPace;
      base.customBotMinPaceText = this.customBotMinPaceText;
      base.customBotMaxPaceText = this.customBotMaxPaceText;
      base.requireApproval = this.requireApproval;
      base.includeCalendarInvite = this.includeCalendarInvite;
      base.invitees = this.createInvitees.map((e) => ({ ...e }));
      base.friendsOnly = this.createFriendsOnly;
    }

    saveRoomCreationModePrefs(this.activeUserId, mode, base);
  }

  toggleBannerCollapse(event?: Event): void {
    if (event) {
      event.stopPropagation();
    }
    this.isBannerCollapsed = !this.isBannerCollapsed;
    this.bannerCollapsedChange.emit(this.isBannerCollapsed);
    this.cdr.markForCheck();
  }

  setBannerCollapsed(collapsed: boolean): void {
    if (this.isBannerCollapsed !== collapsed) {
      this.isBannerCollapsed = collapsed;
      this.bannerCollapsedChange.emit(this.isBannerCollapsed);
      this.cdr.markForCheck();
    }
  }

  private checkAutoCollapseOnMobile(): void {
    if (typeof window === 'undefined' || !this.activeRoom) return;
    if (this.siteView === 'home') return;
    const isSmallScreen = window.innerWidth <= 768 || window.innerHeight <= 600;
    const internalSt = (this.activeRoom as any)?.internalStatus || (this.activeRoom.race as any)?.internalStatus;
    const isRaceStartingOrRunning =
      this.activeRoom.status === 'in_progress' ||
      this.activeRoom.race?.status === 'RUNNING' ||
      this.activeRoom.race?.status === 'in_progress' ||
      internalSt === 'COUNTDOWN' ||
      internalSt === 'RUNNING';
    if (isSmallScreen && (this.siteView === 'regatta' || this.siteView === 'cockpit' || isRaceStartingOrRunning)) {
      this.setBannerCollapsed(true);
    }
  }

  get activeRoomCode(): string {
    return this.activeRoom?.code || this.activeRoom?.race?.code || '';
  }

  get activeRoomPin(): string {
    return this.activeRoom?.pinCode || this.activeRoom?.race?.pinCode || '';
  }

  get activePinDigits(): string[] {
    const pin = this.activeRoomPin;
    return pin ? pin.split('') : ['-', '-', '-', '-', '-'];
  }

  get isApprovalRequired(): boolean {
    return this.activeRoom?.requireApproval ?? this.activeRoom?.race?.requireApproval ?? true;
  }

  get pendingParticipants(): any[] {
    return this.activeRoom?.pendingParticipants ?? this.activeRoom?.race?.pendingParticipants ?? [];
  }

  get roomParticipants(): any[] {
    const raw: any = this.activeRoom?.race?.participants;
    let list: any[] = [];
    if (Array.isArray(raw)) list = raw;
    else if (raw && typeof raw.values === 'function') list = Array.from(raw.values());
    else if (raw && typeof raw === 'object') list = Object.values(raw);
    return list.filter((p) => {
      if (!p) return false;
      const isBot = Boolean(p.isBot) || String(p.userId || '').startsWith('bot_');
      if (isBot) return true;
      if (p.hasLeft || p.status === 'abandoned') return false;
      return Boolean(p.lane > 0 && p.pinValidated !== false && p.connectionState !== 'PENDING_PIN');
    });
  }

  get areAllParticipantsReady(): boolean {
    const parts = this.roomParticipants;
    if (parts.length === 0) return true;
    return parts.every((p) => p.ready !== false && p.connectionState !== 'CONNECTED');
  }

  get formattedGuestTicketCountdown(): string {
    const m = Math.floor(this.guestTicketCountdownSeconds / 60);
    const s = this.guestTicketCountdownSeconds % 60;
    return `${m.toString().padStart(2, '0')}:${s.toString().padStart(2, '0')}`;
  }

  get guestTicketPinDigits(): string[] {
    return this.guestTicketPin ? this.guestTicketPin.split('') : ['-', '-', '-', '-', '-'];
  }

  requestGuestBoardingTicket(roomIdentifier?: string): void {
    const identifier = (roomIdentifier || this.activeRoomCode || this.activeRoom?.race?.id || this.joinInput || '').trim();
    if (!identifier) {
      this.guestTicketError = this.i18n.t('PRIV_ERR_ENTER_CODE');
      this.cdr.markForCheck();
      return;
    }

    const parsed = parseRoomInviteInput(identifier);
    const targetCode = parsed.valid ? parsed.value : identifier;
    const cleanGuestName = (this.guestTicketName || this.activeUserName || `Rameur_${Math.floor(10 + Math.random() * 89)}`).trim();

    this.isGeneratingGuestTicket = true;
    this.guestTicketError = '';
    const socketId = this.socketService.getSocketId();

    this.rowerService
      .createGuestTicket(targetCode, cleanGuestName, socketId, this.activeUserId)
      .subscribe({
        next: (res) => {
          this.isGeneratingGuestTicket = false;
          this.guestTicketPin = res.ticketPin || res.pinCode;
          this.guestTicketLane = res.lane || 1;
          this.guestTicketCountdownSeconds = res.expiresInSeconds || 600;
          this.startGuestTicketCountdown();
          this.showFeedback(this.i18n.t('PRIV_BOARDING_GENERATED', { pin: this.guestTicketPin, lane: this.guestTicketLane }));
          if (!this.activeRoom && res.roomCode) {
            this.rowerService.getPrivateRace(res.roomCode).subscribe({
              next: (room) => {
                (room as any).lane = this.guestTicketLane;
                this.rememberSalon(room);
                this.roomSelected.emit({ payload: room, pushUrl: false, isPreview: true });
                this.cdr.markForCheck();
              },
              error: () => {}
            });
          } else {
            this.refreshActiveRoom();
          }
          this.cdr.markForCheck();
        },
        error: (err) => {
          this.isGeneratingGuestTicket = false;
          this.guestTicketError = err?.error?.error || err?.error?.message || this.i18n.t('PRIV_ERR_GUEST_TICKET');
          this.cdr.markForCheck();
        }
      });
  }

  private startGuestTicketCountdown(): void {
    if (this.guestTicketTimerSub) {
      this.guestTicketTimerSub.unsubscribe();
    }
    this.guestTicketTimerSub = interval(1000).subscribe(() => {
      if (this.guestTicketCountdownSeconds > 0) {
        this.guestTicketCountdownSeconds--;
        this.cdr.markForCheck();
      } else {
        this.guestTicketPin = '';
        if (this.guestTicketTimerSub) {
          this.guestTicketTimerSub.unsubscribe();
          this.guestTicketTimerSub = undefined;
        }
        this.cdr.markForCheck();
      }
    });
  }

  get shareUrl(): string {
    const code = this.activeRoomCode;
    if (!code) return '';
    const origin = typeof window !== 'undefined' ? window.location.origin : '';
    return buildShareableRoomUrl(origin, code);
  }

  formatScheduledDateTimeForUtc(naiveDateTime: string, timeZone: string): string {
    if (!naiveDateTime) return '';
    try {
      const match = naiveDateTime.match(/^(\d{4})-(\d{2})-(\d{2})[T ](\d{2}):(\d{2})/);
      if (!match) return new Date(naiveDateTime).toISOString();
      const [_, yStr, mStr, dStr, hStr, minStr] = match;
      const year = parseInt(yStr, 10);
      const month = parseInt(mStr, 10);
      const day = parseInt(dStr, 10);
      const hour = parseInt(hStr, 10);
      const minute = parseInt(minStr, 10);

      const utcRef = new Date(Date.UTC(year, month - 1, day, hour, minute, 0));
      const dtf = new Intl.DateTimeFormat('en-US', {
        timeZone: timeZone || 'Europe/Paris',
        hour12: false,
        year: 'numeric',
        month: '2-digit',
        day: '2-digit',
        hour: '2-digit',
        minute: '2-digit',
        second: '2-digit'
      });
      const parts = dtf.formatToParts(utcRef);
      const getVal = (type: string) => parseInt(parts.find((p) => p.type === type)?.value || '0', 10);
      const tzYear = getVal('year');
      const tzMonth = getVal('month');
      const tzDay = getVal('day');
      let tzHour = getVal('hour');
      if (tzHour === 24) tzHour = 0;
      const tzMin = getVal('minute');
      const tzSec = getVal('second');

      const tzTimeAsUtc = Date.UTC(tzYear, tzMonth - 1, tzDay, tzHour, tzMin, tzSec);
      const offsetMs = tzTimeAsUtc - utcRef.getTime();
      return new Date(utcRef.getTime() - offsetMs).toISOString();
    } catch {
      return new Date(naiveDateTime).toISOString();
    }
  }

  get scheduledUtcPreview(): string {
    if (!this.scheduledDateTime) return '';
    try {
      const iso = this.formatScheduledDateTimeForUtc(this.scheduledDateTime, this.selectedTimezone);
      const d = new Date(iso);
      if (!Number.isFinite(d.getTime())) return '';
      return d.toISOString().replace('.000Z', ' UTC').replace('T', ' ');
    } catch {
      return '';
    }
  }

  get fullInviteMessage(): string {
    if (!this.activeRoom) return '';
    let scheduledInfo: string | undefined;
    const raceStartMode = this.activeRoom.race?.startMode || this.activeRoom.startMode;
    const raceStartTime = this.activeRoom.race?.scheduledStartTime || this.activeRoom.scheduledStartTime;
    if (raceStartMode === 'scheduled' && raceStartTime) {
      try {
        const d = new Date(raceStartTime);
        const tz = this.activeRoom.race?.timezone || this.activeRoom.timezone || 'Europe/Paris';
        const dtf = new Intl.DateTimeFormat('fr-FR', {
          weekday: 'short',
          day: 'numeric',
          month: 'short',
          hour: '2-digit',
          minute: '2-digit',
          timeZone: tz
        });
        const dtfUtc = new Intl.DateTimeFormat('fr-FR', {
          hour: '2-digit',
          minute: '2-digit',
          timeZone: 'UTC'
        });
        scheduledInfo = `${dtf.format(d)} (${tz}) / ${dtfUtc.format(d)} UTC`;
      } catch {
        scheduledInfo = raceStartTime;
      }
    }
    return buildRoomInviteMessage({
      headerLabel: this.i18n.t('INVITE_MSG_HEADER'),
      title: this.activeRoom.race.title,
      targetDistance: this.activeRoom.race.targetDistance,
      urlLabel: this.i18n.t('SHARE_SECTION_URL'),
      shareUrl: this.shareUrl,
      codeLabel: this.i18n.t('SHARE_SECTION_CODE'),
      code: this.activeRoomCode,
      pinLabel: this.i18n.t('SHARE_SECTION_PIN'),
      pinCode: this.activeRoomPin,
      scheduledInfo,
      startLabel: this.i18n.t('INVITE_START_LABEL')
    });
  }

  get activeRoomScheduledStartTime(): string | undefined {
    if (!this.activeRoom) return undefined;
    const race = this.activeRoom.race || this.activeRoom;
    const startMode = race.startMode || (this.activeRoom as any).startMode;
    if (startMode !== 'scheduled') return undefined;
    return race.scheduledStartTime || (this.activeRoom as any).scheduledStartTime;
  }

  get activeRoomScheduledDateDisplay(): string {
    const time = this.activeRoomScheduledStartTime;
    if (!time) return '';
    return this.formatSalonDateTime(time);
  }

  formatSalonDateTime(isoOrDate: string | Date | undefined): string {
    if (!isoOrDate) return '';
    try {
      const d = new Date(isoOrDate);
      if (!Number.isFinite(d.getTime())) return '';
      const tz = this.selectedTimezone || 'Europe/Paris';
      const dtf = new Intl.DateTimeFormat('fr-FR', {
        weekday: 'short',
        day: 'numeric',
        month: 'short',
        hour: '2-digit',
        minute: '2-digit',
        timeZone: tz
      });
      return dtf.format(d);
    } catch {
      return String(isoOrDate);
    }
  }

  getSalonScheduledDisplay(salon: SavedPrivateSalon): string {
    const live = this.liveRoomsMap.get(salon.id);
    const time = live?.race?.scheduledStartTime || (live as any)?.scheduledStartTime || salon.scheduledStartTime;
    if (!time) return '';
    const dateFormatted = this.formatSalonDateTime(time);
    const d = new Date(time);
    const ms = d.getTime() - Date.now();
    if (ms <= 0) {
      return this.i18n.t('PRIV_SCHED_IMMINENT', { date: dateFormatted });
    }
    const diffHours = Math.floor(ms / (1000 * 60 * 60));
    const diffMinutes = Math.floor((ms % (1000 * 60 * 60)) / (1000 * 60));
    let inText = '';
    if (diffHours >= 24) {
      const days = Math.floor(diffHours / 24);
      const remHours = diffHours % 24;
      inText = `dans ${days}j ${remHours}h`;
    } else if (diffHours > 0) {
      inText = `dans ${diffHours}h ${diffMinutes}m`;
    } else {
      inText = `dans ${diffMinutes}m`;
    }
    return `📅 ${dateFormatted} (${inText})`;
  }

  isSalonScheduled(salon: SavedPrivateSalon): boolean {
    const live = this.liveRoomsMap.get(salon.id);
    const startMode = live?.race?.startMode || (live as any)?.startMode || salon.startMode;
    const time = live?.race?.scheduledStartTime || (live as any)?.scheduledStartTime || salon.scheduledStartTime;
    return startMode === 'scheduled' || Boolean(time);
  }

  get isActiveRoomWaitingForStart(): boolean {
    if (!this.activeRoom) return false;
    if (this.isSoloRoom || this.isBotDuelRoom) return false;
    const st = String(
      this.activeRoom.status ||
      this.activeRoom.race?.status ||
      (this.activeRoom as any).internalStatus ||
      ''
    ).toLowerCase();
    return st === 'countdown' || st === 'waiting' || st === 'lobby';
  }

  get isWatchEngaged(): boolean {
    if (!this.activeRoom) return false;
    const race = this.activeRoom.race || this.activeRoom;
    const parts = race.participants || (this.activeRoom as any).participants || [];
    const list: any[] = Array.isArray(parts) ? parts : Array.from((parts as any).values ? (parts as any).values() : []);
    const myIdLower = String(this.activeUserId || '').trim().toLowerCase();
    return list.some((p: any) =>
      String(p?.userId || '').trim().toLowerCase() === myIdLower &&
      Number(p?.lane) > 0 &&
      !p?.hasLeft &&
      p?.status !== 'abandoned'
    );
  }

  get engagedKayaksCount(): number {
    if (!this.activeRoom) return 0;
    const race: any = this.activeRoom.race || this.activeRoom;
    const parts = race.participants || (this.activeRoom as any).participants || [];
    const list: any[] = Array.isArray(parts) ? parts : Array.from((parts as any).values ? (parts as any).values() : []);
    const engagedHumans = list.filter((p: any) => {
      const isBot = Boolean(p?.isBot) || String(p?.userId || '').startsWith('bot_');
      if (isBot) return false;
      if (p?.hasLeft || p?.status === 'abandoned') return false;
      return Number(p?.lane) > 0;
    }).length;
    if (this.isBotDuelRoom) {
      const botParts = list.filter((p: any) => Boolean(p?.isBot) || String(p?.userId || '').startsWith('bot_')).length;
      const configuredBots = Number(race?.botCount ?? (this.activeRoom as any)?.botCount ?? 1) || 0;
      return engagedHumans + Math.max(botParts, configuredBots);
    }
    return engagedHumans;
  }

  get minRequiredKayaksForStart(): number {
    return this.isSoloRoom ? 1 : 2;
  }

  get hasEnoughEngagedKayaks(): boolean {
    return this.engagedKayaksCount >= this.minRequiredKayaksForStart;
  }

  get isScheduledDuelBeforeStart(): boolean {
    if (!this.isDuel1v1Room) return false;
    const scheduledTime = this.activeRoomScheduledStartTime;
    if (!scheduledTime) return false;
    const startMs = new Date(scheduledTime).getTime();
    return Number.isFinite(startMs) && Date.now() < startMs;
  }

  get startButtonLabel(): string {
    if (!this.hasEnoughEngagedKayaks && !this.isSoloRoom) {
      return `En attente du 2e joueur (${this.engagedKayaksCount}/2)`;
    }
    if (this.isScheduledDuelBeforeStart) {
      return this.i18n.t('PRIV_BTN_START_EARLY');
    }
    return this.i18n.t('PRIV_BTN_START_15S');
  }

  get isStartLocked(): boolean {
    if (!this.activeRoom) return false;
    const race = this.activeRoom.race || this.activeRoom;
    const startMode = race.startMode || (this.activeRoom as any).startMode;
    const scheduledTime = race.scheduledStartTime || (this.activeRoom as any).scheduledStartTime;
    // Le verrou des 5 minutes ne s'applique pas aux duels 1v1 : l'organisateur peut démarrer en avance dès que les 2 kayaks sont engagés
    if (!this.isDuel1v1Room && startMode === 'scheduled' && scheduledTime) {
      const startMs = new Date(scheduledTime).getTime();
      if (Number.isFinite(startMs)) {
        const unlockMs = startMs - 5 * 60 * 1000;
        if (Date.now() < unlockMs) return true;
      }
    }
    // Exiger au moins 2 kayaks engagés sur une ligne d'eau (ou 1 en mode Solo), pour tous les comptes y compris admin
    if (!this.hasEnoughEngagedKayaks) {
      return true;
    }
    return false;
  }

  get startLockTooltip(): string {
    if (!this.activeRoom) return '';
    if (!this.hasEnoughEngagedKayaks) {
      if (this.isSoloRoom) {
        return this.i18n.t('PRIV_LOCK_SOLO_PIN_REQUIRED', { pin: this.activeRoomPin || '----' });
      }
      return this.i18n.t('PRIV_LOCK_MIN_2_KAYAKS', { count: this.engagedKayaksCount });
    }
    if (this.isStartLocked) {
      const race = this.activeRoom.race || this.activeRoom;
      const scheduledTime = race.scheduledStartTime || (this.activeRoom as any).scheduledStartTime;
      if (scheduledTime) {
        const d = new Date(scheduledTime);
        const unlockDate = new Date(d.getTime() - 5 * 60 * 1000);
        const timeStr = unlockDate.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });
        return this.i18n.t('PRIV_LOCK_SCHED_5MIN_AT', { time: timeStr });
      }
      return this.i18n.t('PRIV_LOCK_SCHED_5MIN');
    }
    if (this.isScheduledDuelBeforeStart) {
      const scheduledTime = this.activeRoomScheduledStartTime;
      const timeStr = scheduledTime
        ? new Date(scheduledTime).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })
        : '';
      return timeStr
        ? this.i18n.t('PRIV_START_EARLY_DUEL_AT', { time: timeStr })
        : this.i18n.t('PRIV_START_EARLY_DUEL');
    }
    return this.i18n.t('PRIV_START_15S_TIP');
  }

  selectDistancePreset(dist: number): void {
    if (!this.isUserAdmin && dist > this.maxDistanceAllowed) {
      this.createGeneralError = this.i18n.t('PRIV_ERR_DIST_TIER', {
        dist,
        tier: this.quotaInfo?.tierName || this.i18n.t('PRIV_TIER_CURRENT_FALLBACK'),
        max: this.maxDistanceAllowed
      });
      this.cdr.markForCheck();
      return;
    }
    this.createGeneralError = '';
    this.targetDistance = dist;
    if (this.selectedGameMode === 'bot_duel' && this.coachModeEnabled && this.coachModeType === 'ghost') {
      this.loadGhostPr();
    }
    this.cdr.markForCheck();
  }

  // ===== MODE COACH (CLUB / ÉLITE) =====
  coachModeEnabled = false;
  coachModeType: 'ghost' | 'plan' = 'ghost';
  ghostPr: GhostPrResult | null = null;
  isLoadingGhostPr = false;
  coachPlans: CoachPlan[] = [];
  selectedCoachPlanId: string | null = null;
  isLoadingCoachPlans = false;
  showPlanEditor = false;
  planEditorError = '';
  isSavingPlan = false;
  editingPlan: CoachPlan = this.createEmptyCoachPlan();
  blockPaceTexts: string[] = [];

  get isClubEliteOrAdmin(): boolean {
    const tier = String(this.userSubscriptionTier || '').toLowerCase().trim();
    return Boolean(this.isUserAdmin || ['club_elite', 'premium', 'pro', 'elite_pro'].includes(tier));
  }

  private createEmptyCoachPlan(): CoachPlan {
    return {
      title: '',
      warmupDurationSec: 300,
      warmupTarget: { targetPowerW: null, targetSpm: null, targetHrBpm: null, targetPaceSec: null },
      blocks: [
        {
          id: 'blk_1',
          effortType: 'duration',
          effortValue: 30,
          restDurationSec: 30,
          repetitions: 6,
          targetPowerW: null,
          targetSpm: null,
          targetHrBpm: 160,
          targetPaceSec: null,
        }
      ],
      cooldownDurationSec: 180,
      cooldownTarget: { targetPowerW: null, targetSpm: null, targetHrBpm: null, targetPaceSec: null },
    };
  }

  toggleCoachMode(enabled: boolean): void {
    if (!this.isClubEliteOrAdmin) {
      this.coachModeEnabled = false;
      this.openSubscriptionModalRequest.emit();
      return;
    }
    this.coachModeEnabled = enabled;
    this.createGeneralError = '';
    if (enabled) {
      if (this.coachModeType === 'ghost') {
        this.loadGhostPr();
      } else {
        this.loadCoachPlans();
      }
    }
    this.cdr.markForCheck();
  }

  setCoachModeType(type: 'ghost' | 'plan'): void {
    if (!this.isClubEliteOrAdmin) {
      this.openSubscriptionModalRequest.emit();
      return;
    }
    this.coachModeType = type;
    this.createGeneralError = '';
    if (type === 'ghost') {
      this.loadGhostPr();
    } else {
      this.loadCoachPlans();
    }
    this.cdr.markForCheck();
  }

  onTargetDistanceChanged(): void {
    if (this.selectedGameMode === 'bot_duel' && this.coachModeEnabled && this.coachModeType === 'ghost') {
      this.loadGhostPr();
    }
  }

  loadGhostPr(): void {
    if (!this.isClubEliteOrAdmin) return;
    const dist = Math.max(100, Math.round(Number(this.targetDistance) || 2000));
    this.isLoadingGhostPr = true;
    this.cdr.markForCheck();
    this.rowerService.getGhostPersonalRecord(dist).subscribe({
      next: (res) => {
        this.ghostPr = res;
        this.isLoadingGhostPr = false;
        this.cdr.markForCheck();
      },
      error: () => {
        this.ghostPr = { found: false, targetDistance: dist, bestPaceSec: null, bestTimeSec: null, avgPower: null, avgStrokeRate: null, achievedAt: null };
        this.isLoadingGhostPr = false;
        this.cdr.markForCheck();
      }
    });
  }

  loadCoachPlans(): void {
    if (!this.isClubEliteOrAdmin) return;
    this.isLoadingCoachPlans = true;
    this.cdr.markForCheck();
    this.rowerService.getCoachPlans().subscribe({
      next: (res) => {
        this.coachPlans = res.plans || [];
        if (this.coachPlans.length > 0 && (!this.selectedCoachPlanId || !this.coachPlans.some(p => p.id === this.selectedCoachPlanId))) {
          this.selectedCoachPlanId = this.coachPlans[0].id || null;
        }
        this.isLoadingCoachPlans = false;
        this.cdr.markForCheck();
      },
      error: () => {
        this.isLoadingCoachPlans = false;
        this.cdr.markForCheck();
      }
    });
  }

  openNewPlanEditor(): void {
    if (this.coachPlans.length >= 10) return;
    this.editingPlan = this.createEmptyCoachPlan();
    this.blockPaceTexts = this.editingPlan.blocks.map(b => b.targetPaceSec && b.targetPaceSec > 0 ? this.formatPace(b.targetPaceSec) : '');
    this.planEditorError = '';
    this.showPlanEditor = true;
    this.cdr.markForCheck();
  }

  openEditPlanEditor(plan: CoachPlan): void {
    this.editingPlan = {
      id: plan.id,
      title: plan.title,
      warmupDurationSec: plan.warmupDurationSec || 0,
      warmupTarget: { ...(plan.warmupTarget || {}) },
      blocks: (plan.blocks || []).map((b, i) => ({ ...b, id: b.id || `blk_${i + 1}` })),
      cooldownDurationSec: plan.cooldownDurationSec || 0,
      cooldownTarget: { ...(plan.cooldownTarget || {}) },
    };
    this.blockPaceTexts = this.editingPlan.blocks.map(b => b.targetPaceSec && b.targetPaceSec > 0 ? this.formatPace(b.targetPaceSec) : '');
    this.planEditorError = '';
    this.showPlanEditor = true;
    this.cdr.markForCheck();
  }

  closePlanEditor(): void {
    this.showPlanEditor = false;
    this.planEditorError = '';
    this.cdr.markForCheck();
  }

  addPlanBlock(): void {
    if (!this.editingPlan.blocks) this.editingPlan.blocks = [];
    if (this.editingPlan.blocks.length >= 12) return;
    this.editingPlan.blocks.push({
      id: `blk_${this.editingPlan.blocks.length + 1}`,
      effortType: 'duration',
      effortValue: 60,
      restDurationSec: 30,
      repetitions: 4,
      targetPowerW: null,
      targetSpm: null,
      targetHrBpm: null,
      targetPaceSec: null,
    });
    this.blockPaceTexts.push('');
    this.cdr.markForCheck();
  }

  removePlanBlock(index: number): void {
    if (!this.editingPlan.blocks || this.editingPlan.blocks.length <= 1) return;
    this.editingPlan.blocks.splice(index, 1);
    this.blockPaceTexts.splice(index, 1);
    this.cdr.markForCheck();
  }

  onBlockPaceTextChange(index: number, value: string): void {
    this.blockPaceTexts[index] = value;
    const blk = this.editingPlan.blocks[index];
    if (!blk) return;
    const clean = String(value || '').trim();
    if (!clean) {
      blk.targetPaceSec = null;
      return;
    }
    const parsed = this.parsePace(clean);
    blk.targetPaceSec = parsed !== null && parsed >= 75 && parsed <= 300 ? parsed : null;
  }

  saveCoachPlan(): void {
    const title = String(this.editingPlan.title || '').trim();
    if (!title) {
      this.planEditorError = 'Le titre du plan est obligatoire.';
      this.cdr.markForCheck();
      return;
    }
    for (let i = 0; i < (this.editingPlan.blocks || []).length; i++) {
      const txt = String(this.blockPaceTexts[i] || '').trim();
      if (txt) {
        const p = this.parsePace(txt);
        if (p === null || p < 75 || p > 300) {
          this.planEditorError = `Allure invalide sur le bloc ${i + 1} (format m:ss entre 1:15 et 5:00, ex. 1:55).`;
          this.cdr.markForCheck();
          return;
        }
        this.editingPlan.blocks[i].targetPaceSec = p;
      } else {
        this.editingPlan.blocks[i].targetPaceSec = null;
      }
    }
    this.isSavingPlan = true;
    this.planEditorError = '';
    this.cdr.markForCheck();

    const obs = this.editingPlan.id
      ? this.rowerService.updateCoachPlan(this.editingPlan.id, this.editingPlan)
      : this.rowerService.createCoachPlan(this.editingPlan);

    obs.subscribe({
      next: (res) => {
        this.isSavingPlan = false;
        this.showPlanEditor = false;
        if (res.plan?.id) {
          this.selectedCoachPlanId = res.plan.id;
        }
        this.loadCoachPlans();
        this.cdr.markForCheck();
      },
      error: (err) => {
        this.isSavingPlan = false;
        this.planEditorError = err?.error?.message || 'Erreur lors de la sauvegarde du plan.';
        this.cdr.markForCheck();
      }
    });
  }

  deleteCoachPlan(planId: string, event: Event): void {
    event.stopPropagation();
    this.rowerService.deleteCoachPlan(planId).subscribe({
      next: () => {
        if (this.selectedCoachPlanId === planId) {
          this.selectedCoachPlanId = null;
        }
        this.loadCoachPlans();
      }
    });
  }

  formatDurationShort(totalSec?: number | null): string {
    const s = Math.max(0, Math.round(Number(totalSec) || 0));
    const m = Math.floor(s / 60);
    const rem = s % 60;
    return m > 0 ? `${m}m${rem > 0 ? rem.toString().padStart(2, '0') + 's' : ''}` : `${rem}s`;
  }

  validateCreateTitle(): boolean {
    const clean = this.roomTitle.trim();
    if (!clean) {
      this.createTitleError = this.i18n.t('FIELD_ROOM_TITLE') + ' requis.';
      return false;
    }
    this.createTitleError = '';
    return true;
  }

  refreshRoomLimits(): void {
    this.isLoadingQuotas = true;
    this.rowerService.getRoomCreationLimits(this.activeUserId, this.deviceToken).subscribe({
      next: (res) => {
        this.isLoadingQuotas = false;
        if (res && res.success) {
          this.quotaInfo = res;
        }
        this.cdr.markForCheck();
      },
      error: () => {
        this.isLoadingQuotas = false;
        this.cdr.markForCheck();
      }
    });
  }

  get hasSubscriberRights(): boolean {
    const rawTier = String(this.userSubscriptionTier || '').toLowerCase().trim();
    const isPaidTier = rawTier !== '' && rawTier !== 'free' && rawTier !== 'none';
    return Boolean(this.isUserAdmin || this.isSubscriber || isPaidTier);
  }

  get userOfferName(): string {
    if (this.isUserAdmin) return this.i18n.t('PRIV_OFFER_ADMIN');
    if (this.quotaInfo?.tierName) return this.quotaInfo.tierName;
    const tier = String(this.userSubscriptionTier || '').toLowerCase().trim();
    if (tier === 'pro' || tier === 'elite_pro' || tier === 'premium') return this.i18n.t('PRIV_OFFER_PRO');
    if (tier === 'club' || tier === 'standard' || tier === 'intermediate' || this.isSubscriber) return this.i18n.t('PRIV_OFFER_CLUB');
    return this.i18n.t('PRIV_OFFER_FREE');
  }

  get concurrentRoomsAvailable(): string | number {
    if (this.isUserAdmin) return this.i18n.t('PRIV_UNLIMITED');
    if (this.quotaInfo?.concurrent) return this.quotaInfo.concurrent.remaining;
    const tier = String(this.userSubscriptionTier || '').toLowerCase().trim();
    if (tier === 'pro' || tier === 'elite_pro' || tier === 'premium') return 5;
    if (tier === 'club' || tier === 'standard' || tier === 'intermediate' || this.isSubscriber) return 3;
    return 1;
  }

  get concurrentRoomsMax(): string | number {
    if (this.isUserAdmin) return this.i18n.t('PRIV_UNLIMITED');
    if (this.quotaInfo?.concurrent) return this.quotaInfo.concurrent.max;
    const tier = String(this.userSubscriptionTier || '').toLowerCase().trim();
    if (tier === 'pro' || tier === 'elite_pro' || tier === 'premium') return 5;
    if (tier === 'club' || tier === 'standard' || tier === 'intermediate' || this.isSubscriber) return 3;
    return 1;
  }

  get weeklyRoomsAvailable(): string | number {
    if (this.isUserAdmin) return this.i18n.t('PRIV_UNLIMITED');
    if (this.quotaInfo?.weekly) return this.quotaInfo.weekly.remaining;
    const tier = String(this.userSubscriptionTier || '').toLowerCase().trim();
    if (tier === 'pro' || tier === 'elite_pro' || tier === 'premium') return 15;
    if (tier === 'club' || tier === 'standard' || tier === 'intermediate' || this.isSubscriber) return 10;
    return 5;
  }

  get weeklyRoomsMax(): string | number {
    if (this.isUserAdmin) return this.i18n.t('PRIV_UNLIMITED');
    if (this.quotaInfo?.weekly) return this.quotaInfo.weekly.max;
    const tier = String(this.userSubscriptionTier || '').toLowerCase().trim();
    if (tier === 'pro' || tier === 'elite_pro' || tier === 'premium') return 15;
    if (tier === 'club' || tier === 'standard' || tier === 'intermediate' || this.isSubscriber) return 10;
    return 5;
  }

  get isConcurrentQuotaReached(): boolean {
    if (this.isUserAdmin) return false;
    if (this.quotaInfo?.concurrent) return this.quotaInfo.concurrent.remaining <= 0;
    return false;
  }

  get isWeeklyQuotaReached(): boolean {
    if (this.isUserAdmin) return false;
    if (this.quotaInfo?.weekly) return this.quotaInfo.weekly.remaining <= 0;
    return false;
  }

  get pendingReceivedDuelsCount(): number {
    return (this.receivedDuelChallenges || []).filter(d => d.status === 'PENDING').length;
  }

  get pendingReceivedDuelChallenges(): DuelChallenge[] {
    return (this.receivedDuelChallenges || []).filter(d => d.status === 'PENDING');
  }

  get activeCreatedDuelsCount(): number {
    return (this.sentDuelChallenges || []).filter(d => d.status === 'PENDING' || d.status === 'ACCEPTED').length;
  }

  get totalDuelsCount(): number {
    return (this.receivedDuelChallenges?.length || 0) + (this.sentDuelChallenges?.length || 0);
  }

  get submitButtonLabel(): string {
    if (this.selectedGameMode === 'duel_1v1') {
      return this.isSendingDuelChallenge ? this.i18n.t('PRIV_SUBMIT_DUEL_SENDING') : this.i18n.t('PRIV_SUBMIT_DUEL');
    }
    if (this.isCreating) {
      return this.i18n.t('CREATING_ROOM');
    }
    if (this.selectedGameMode === 'solo' || this.selectedGameMode === 'bot_duel') {
      return this.i18n.t('PRIV_SUBMIT_GET_WATCH_PIN');
    }
    return this.i18n.t('PRIV_SUBMIT_LAUNCH');
  }

  get isSubmitDisabled(): boolean {
    if (this.selectedGameMode === 'duel_1v1') {
      return (
        this.isSendingDuelChallenge ||
        this.isCreating ||
        (!this.isRegisteredUser && !this.isUserAdmin) ||
        !this.duelTargetLogin.trim() ||
        !this.computeDuelSlotIsoRange() ||
        this.isConcurrentQuotaReached ||
        this.isWeeklyQuotaReached
      );
    }
    return (
      this.isCreating ||
      !this.canCreateRoom ||
      (this.selectedGameMode === 'multi' && !this.hasSubscriberRights)
    );
  }

  get canCreateRoom(): boolean {
    if (this.isUserAdmin) return true;
    if (this.selectedGameMode === 'duel_1v1') {
      return (this.isRegisteredUser || this.isUserAdmin) && !this.isConcurrentQuotaReached && !this.isWeeklyQuotaReached;
    }
    const hasWatch = this.isWatchConnected || (this.quotaInfo ? this.quotaInfo.isWatchConnected : false);
    if (!hasWatch) return false;
    if (this.isConcurrentQuotaReached || this.isWeeklyQuotaReached) return false;
    return true;
  }

  get createDisabledReason(): string {
    if (this.isUserAdmin) return '';
    if (this.selectedGameMode === 'duel_1v1') {
      if (!this.isRegisteredUser && !this.isUserAdmin) {
        return this.i18n.t('PRIV_DISABLED_DUEL_ACCOUNT');
      }
      if (!this.duelTargetLogin.trim()) {
        return this.i18n.t('PRIV_DISABLED_DUEL_TARGET');
      }
      if (!this.computeDuelSlotIsoRange()) {
        return this.i18n.t('PRIV_DISABLED_DUEL_SLOT');
      }
      if (this.isConcurrentQuotaReached) {
        return this.i18n.t('PRIV_DISABLED_CONCURRENT_SHORT', { max: this.concurrentRoomsMax });
      }
      if (this.isWeeklyQuotaReached) {
        return this.i18n.t('PRIV_QUOTA_WARN_WEEKLY', { max: this.weeklyRoomsMax, offer: this.userOfferName });
      }
      return '';
    }
    const hasWatch = this.isWatchConnected || (this.quotaInfo ? this.quotaInfo.isWatchConnected : false);
    if (!hasWatch) {
      return this.i18n.t('PRIV_DISABLED_WATCH_REQ');
    }
    if (this.isConcurrentQuotaReached) {
      return this.i18n.t('PRIV_DISABLED_CONCURRENT_LONG', { max: this.concurrentRoomsMax });
    }
    if (this.isWeeklyQuotaReached) {
      return this.i18n.t('PRIV_QUOTA_WARN_WEEKLY', { max: this.weeklyRoomsMax, offer: this.userOfferName });
    }
    return '';
  }

  onCreateRoomSubmit(): void {
    if (this.isCreating || this.isSendingDuelChallenge) return;

    if (this.selectedGameMode === 'duel_1v1') {
      this.onSendDuelChallenge();
      return;
    }

    if (!this.canCreateRoom && !this.isUserAdmin) {
      this.createGeneralError = this.createDisabledReason || this.i18n.t('PRIV_ERR_CREATE_CONDITIONS');
      this.cdr.markForCheck();
      return;
    }

    if (this.selectedGameMode === 'multi' && !this.hasSubscriberRights) {
      this.createGeneralError = this.i18n.t('PRIV_ERR_MULTI_SUB_REQUIRED');
      this.cdr.markForCheck();
      return;
    }

    if (!this.validateCreateTitle()) return;

    if (!this.isUserAdmin && Number(this.targetDistance) > this.maxDistanceAllowed) {
      this.createGeneralError = this.i18n.t('PRIV_ERR_MAX_DIST_SUB', {
        tier: this.quotaInfo?.tierName || this.i18n.t('PRIV_TIER_CURRENT_FALLBACK'),
        max: this.maxDistanceAllowed
      });
      this.cdr.markForCheck();
      return;
    }

    if (this.selectedGameMode === 'multi' && !this.isUserAdmin && Number(this.maxParticipants) > this.maxParticipantsAllowed) {
      this.createGeneralError = this.i18n.t('PRIV_ERR_MAX_PARTICIPANTS_TIER', { max: this.maxParticipantsAllowed });
      this.cdr.markForCheck();
      return;
    }

    if (this.selectedGameMode === 'bot_duel' && !this.coachModeEnabled && this.isCustomBotPace && this.botPaceError) {
      this.createGeneralError = this.botPaceError;
      this.cdr.markForCheck();
      return;
    }
    if (this.selectedGameMode === 'bot_duel' && this.coachModeEnabled) {
      if (!this.isClubEliteOrAdmin) {
        this.openSubscriptionModalRequest.emit();
        return;
      }
      if (this.coachModeType === 'ghost' && !this.ghostPr?.found) {
        this.createGeneralError = this.i18n.t('PRIV_ERR_GHOST_NO_PR', { dist: this.targetDistance });
        this.cdr.markForCheck();
        return;
      }
      if (this.coachModeType === 'plan' && !this.selectedCoachPlanId) {
        this.createGeneralError = this.i18n.t('PRIV_ERR_COACH_SELECT_PLAN');
        this.cdr.markForCheck();
        return;
      }
    }
    this.createGeneralError = '';
    this.isCreating = true;

    const clampedDist = Math.min(this.isUserAdmin ? 100000 : this.maxDistanceAllowed, Math.max(100, Math.round(Number(this.targetDistance) || 2000)));
    const clampedMax = this.selectedGameMode === 'solo'
      ? 1
      : this.selectedGameMode === 'bot_duel'
      ? 2
      : Math.min(this.maxParticipantsAllowed, Math.max(2, Math.round(Number(this.maxParticipants) || this.maxParticipantsAllowed)));

    const isSolo = this.selectedGameMode === 'solo';
    const isBotDuel = this.selectedGameMode === 'bot_duel';
    const isDuel1v1 = false;

    this.rowerService
      .createPrivateRace({
        title: this.roomTitle.trim(),
        targetDistance: clampedDist,
        maxParticipants: clampedMax,
        hostUserId: this.activeUserId || 'anonymous',
        hostUserName: this.activeUserName || undefined,
        startMode: this.selectedGameMode === 'multi' ? this.startMode : 'manual',
        scheduledStartTime: this.selectedGameMode === 'multi' && this.startMode === 'scheduled' && this.scheduledDateTime
          ? this.formatScheduledDateTimeForUtc(this.scheduledDateTime, this.selectedTimezone)
          : undefined,
        timezone: this.selectedGameMode === 'multi' && this.startMode === 'scheduled' ? this.selectedTimezone : undefined,
        botCount: isBotDuel ? 1 : (this.selectedGameMode === 'multi' ? Math.min(this.maxBotsAllowed, Math.max(0, Number(this.multiBotCount) || 0)) : 0),
        botMinPace: isBotDuel ? undefined : this.botMinPace,
        botMaxPace: isBotDuel
          ? Math.min(this.BOT_PACE_MAX, Math.max(this.BOT_PACE_MIN, Math.round(Number(this.botMaxPace) || 145)))
          : (Number(this.botMaxPace) || 120),
        requireApproval: this.selectedGameMode === 'multi' ? this.requireApproval : false,
        botStartMode: isSolo || isBotDuel ? 'first_stroke' : undefined,
        isBotDuel,
        coachMode: isBotDuel && this.coachModeEnabled ? this.coachModeType : 'none',
        coachPlanId: isBotDuel && this.coachModeEnabled && this.coachModeType === 'plan' ? (this.selectedCoachPlanId || undefined) : undefined,
        isDuel1v1,
        isSolo,
        gameMode: this.selectedGameMode,
        mode: this.selectedGameMode,
        invitees: this.selectedGameMode === 'multi' && this.createInvitees.length > 0
          ? this.createInvitees.map((e) => e.value)
          : undefined,
        includeCalendarInvite: this.selectedGameMode === 'multi' ? this.includeCalendarInvite : undefined
      })
      .subscribe({
        next: (created) => {
          this.isCreating = false;
          this.persistCurrentModePrefs();
          this.createInvitees = [];
          this.createInviteInput = '';
          this.createSuggestions = [];
          this.createShowNoResults = false;
          this.createInviteError = '';
          (created as any).lane = (created as any).lane !== undefined ? (created as any).lane : 0;
          this.rememberSalon(created, true);
          this.roomSelected.emit({ payload: created, pushUrl: false, isPreview: true });
          this.roomsOrDuelsCountChanged.emit();
          this.activeTab = 'share';
          this.showFeedback(this.i18n.t('PRIVATE_ROOM_BADGE') + ' : ' + (created.code || ''));
          this.refreshRoomLimits();
          this.autoPushPinIfEligible(true);
          this.cdr.markForCheck();
        },
        error: (err) => {
          this.isCreating = false;
          this.createGeneralError = err?.error?.error || err?.error?.message || this.i18n.t('PRIV_ERR_CREATE_GENERIC');
          this.refreshRoomLimits();
          this.cdr.markForCheck();
        }
      });
  }

  onToggleApproval(event: Event): void {
    if (!this.activeRoom || this.isActionBusy) return;
    const checkbox = event.target as HTMLInputElement;
    const newReqVal = checkbox.checked;
    const identifier = this.activeRoomCode || this.activeRoom.race.id;
    this.isActionBusy = true;
    this.actionError = '';

    this.rowerService
      .toggleApprovalRequirement(identifier, this.activeUserId, newReqVal)
      .subscribe({
        next: (updated) => {
          this.isActionBusy = false;
          this.roomUpdated.emit(updated);
          this.showFeedback(
            newReqVal
              ? this.i18n.t('PRIV_FEEDBACK_APPROVAL_MANUAL')
              : this.i18n.t('PRIV_FEEDBACK_APPROVAL_AUTO')
          );
          this.cdr.markForCheck();
        },
        error: (err) => {
          this.isActionBusy = false;
          this.actionError = err?.error?.error || 'Impossible de modifier la validation.';
          this.cdr.markForCheck();
        }
      });
  }

  approvePlayer(targetUserId: string): void {
    if (!this.activeRoom || this.isActionBusy) return;
    const identifier = this.activeRoomCode || this.activeRoom.race.id;
    this.isActionBusy = true;
    this.actionError = '';

    this.rowerService
      .approveParticipant(identifier, this.activeUserId, targetUserId, true)
      .subscribe({
        next: (updated) => {
          this.isActionBusy = false;
          this.roomUpdated.emit(updated);
          this.showFeedback(this.i18n.t('PRIV_FEEDBACK_PLAYER_APPROVED'));
          this.cdr.markForCheck();
        },
        error: (err) => {
          this.isActionBusy = false;
          this.actionError = err?.error?.error || 'Erreur validation joueur.';
          this.cdr.markForCheck();
        }
      });
  }

  rejectPlayer(targetUserId: string): void {
    if (!this.activeRoom || this.isActionBusy) return;
    const identifier = this.activeRoomCode || this.activeRoom.race.id;
    this.isActionBusy = true;
    this.actionError = '';

    this.rowerService
      .approveParticipant(identifier, this.activeUserId, targetUserId, false)
      .subscribe({
        next: (updated) => {
          this.isActionBusy = false;
          this.roomUpdated.emit(updated);
          this.showFeedback(this.i18n.t('PRIV_FEEDBACK_PLAYER_REJECTED'));
          this.cdr.markForCheck();
        },
        error: (err) => {
          this.isActionBusy = false;
          this.actionError = err?.error?.error || 'Erreur refus joueur.';
          this.cdr.markForCheck();
        }
      });
  }

  onJoinInputBlur(): void {
    if (!this.joinInput.trim()) {
      this.joinError = '';
      return;
    }
    const parsed = parseRoomInviteInput(this.joinInput);
    if (!parsed.valid) {
      this.joinError = this.i18n.t('JOIN_ERR_FORMAT');
    }
  }

  onJoinSubmit(): void {
    if (this.isJoining) return;

    const parsed = parseRoomInviteInput(this.joinInput);
    if (!parsed.valid) {
      this.joinError =
        parsed.reason === 'empty'
          ? this.i18n.t('JOIN_ERR_EMPTY')
          : this.i18n.t('JOIN_ERR_FORMAT');
      return;
    }

    this.joinError = '';
    this.isJoining = true;

    this.rowerService.openRoom(parsed.value, this.activeUserId, this.activeUserName).subscribe({
      next: (joinRes) => {
        const assignedLane = joinRes.lane ?? 0;
        const roomIdent = joinRes.code || parsed.value;

        this.rowerService.getPrivateRace(roomIdent).subscribe({
          next: (room) => {
            this.isJoining = false;
            this.joinInput = '';
            (room as any).lane = assignedLane;
            this.rememberSalon(room);
            this.roomSelected.emit({ payload: room, pushUrl: false, isPreview: true });
            this.feedbackMessage = joinRes.message || (assignedLane > 0 ? this.i18n.t('PRIV_JOIN_LANE_CONFIRMED', { lane: assignedLane }) : this.i18n.t('PRIV_JOIN_SPECTATE_PIN', { pin: joinRes.pin || '' }));
            this.activeTab = 'share';
            this.autoPushPinIfEligible(true);
            this.cdr.markForCheck();
          },
          error: () => {
            this.isJoining = false;
            this.joinInput = '';
            const fallbackRoom: any = {
              success: true,
              raceId: joinRes.raceId,
              code: joinRes.code,
              lane: assignedLane,
              targetDistance: joinRes.targetDistance || 2000,
              race: {
                id: joinRes.raceId,
                code: joinRes.code,
                targetDistance: joinRes.targetDistance || 2000,
                status: joinRes.internalStatus || 'LOBBY'
              }
            };
            this.roomSelected.emit({ payload: fallbackRoom, pushUrl: false, isPreview: true });
            this.feedbackMessage = joinRes.message || (assignedLane > 0 ? this.i18n.t('PRIV_JOIN_LANE_CONFIRMED', { lane: assignedLane }) : this.i18n.t('PRIV_JOIN_SPECTATE_PIN', { pin: joinRes.pin || '' }));
            this.activeTab = 'share';
            this.cdr.markForCheck();
          }
        });
      },
      error: (err) => {
        this.isJoining = false;
        if (err?.status === 401) {
          this.joinError = this.i18n.translateError(err);
        } else if (err?.status === 409) {
          this.joinError = err?.error?.error || "Salon complet - quota atteint";
        } else if (err?.status === 403) {
          this.joinError = err?.error?.error || this.i18n.t('PRIV_ERR_ACCESS_DENIED');
        } else if (err?.status === 404) {
          this.joinError = this.i18n.t('JOIN_ERR_NOT_FOUND');
        } else {
          this.joinError = this.i18n.translateError(err);
        }
        this.cdr.markForCheck();
      }
    });
  }

  openSavedSalon(salon: SavedPrivateSalon): void {
    this.actionError = '';
    this.rowerService.openRoom(salon.code, this.activeUserId, this.activeUserName).subscribe({
      next: (joinRes) => {
        const assignedLane = joinRes.lane ?? 0;
        this.rowerService.getPrivateRace(salon.code).subscribe({
          next: (room) => {
            (room as any).lane = assignedLane;
            this.rememberSalon(room);
            this.roomSelected.emit({ payload: room, pushUrl: false, isPreview: true });
            this.activeTab = 'share';
            this.autoPushPinIfEligible(true);
            this.cdr.markForCheck();
          },
          error: (getErr) => {
            // Ne supprimer que si le serveur confirme l'inexistence (404/410)
            if (getErr?.status === 404 || getErr?.status === 410) {
              this.removeSavedSalonLocal(salon.id);
            }
            this.joinError = this.i18n.t('JOIN_ERR_NOT_FOUND');
            this.cdr.markForCheck();
          }
        });
      },
      error: (err) => {
        if (err?.status === 401) {
          this.joinError = this.i18n.translateError(err);
        } else if (err?.status === 409) {
          this.joinError = err?.error?.error || "Salon complet - quota atteint";
        } else if (err?.status === 403) {
          this.joinError = err?.error?.error || this.i18n.t('PRIV_ERR_ACCESS_DENIED');
        } else if (err?.status === 404 || err?.status === 410) {
          this.removeSavedSalonLocal(salon.id);
          this.joinError = err?.error?.error || this.i18n.t('JOIN_ERR_NOT_FOUND');
        } else {
          // Erreur réseau ou temporaire : on ne supprime PAS le salon sauvegardé
          this.joinError = this.i18n.translateError(err);
        }
        this.cdr.markForCheck();
      }
    });
  }

  registerMyLane(): void {
    if (!this.activeRoom || this.isActionBusy) return;
    const identifier = this.activeRoomCode || this.activeRoom.race.id;
    this.isActionBusy = true;
    this.actionError = '';

    this.rowerService
      .joinPrivateRace(identifier, this.activeUserId, this.activeUserName, true)
      .subscribe({
        next: (updated) => {
          this.isActionBusy = false;
          this.roomUpdated.emit(updated);
          this.showFeedback(this.i18n.t('PRIV_FEEDBACK_LANE_REGISTERED'));
          this.cdr.markForCheck();
        },
        error: (err) => {
          this.isActionBusy = false;
          this.actionError = err?.error?.error || 'Impossible de rejoindre un couloir.';
          this.cdr.markForCheck();
        }
      });
  }

  get isFirstStrokeMode(): boolean {
    return (this.activeRoom?.race?.botStartMode || (this.activeRoom as any)?.botStartMode) === 'first_stroke';
  }

  get isBotFirstStrokeMode(): boolean {
    return this.isFirstStrokeMode;
  }

  triggerStartOnFirstStroke(): void {
    if (!this.activeRoom || this.isActionBusy) return;
    const identifier = this.activeRoomCode || this.activeRoom.race.id;
    this.isActionBusy = true;
    this.actionError = '';
    // Déclenchement immédiat lors du geste utilisateur pour plein écran paysage
    this.raceStartTriggered.emit({ countdownSeconds: 0, isFirstStroke: true });
    this.rowerService
      .startOrResetPrivateRace(identifier, {
        hostUserId: this.activeUserId,
        botStartMode: 'first_stroke',
        reset: false
      })
      .subscribe({
        next: (updated) => {
          this.isActionBusy = false;
          this.roomUpdated.emit(updated);
          this.showFeedback(this.i18n.t('PRIV_FEEDBACK_FIRST_STROKE'));
          this.cdr.markForCheck();
        },
        error: (err) => {
          this.isActionBusy = false;
          this.actionError = err?.error?.error || this.i18n.t('PRIV_ERR_ACTION_DENIED');
          this.cdr.markForCheck();
        }
      });
  }

  triggerStart(countdownSeconds: number): void {
    if (!this.activeRoom || this.isActionBusy) return;
    const identifier = this.activeRoomCode || this.activeRoom.race.id;
    this.isActionBusy = true;
    this.actionError = '';

    // Déclenchement immédiat lors du geste utilisateur pour plein écran paysage
    this.raceStartTriggered.emit({ countdownSeconds });

    this.rowerService
      .startOrResetPrivateRace(identifier, {
        hostUserId: this.activeUserId,
        countdownSeconds,
        reset: false
      })
      .subscribe({
        next: (updated) => {
          this.isActionBusy = false;
          this.roomUpdated.emit(updated);
          this.closeModal();
          this.cdr.markForCheck();
        },
        error: (err) => {
          this.isActionBusy = false;
          this.actionError = err?.error?.error || this.i18n.t('PRIV_ERR_ACTION_DENIED');
          this.cdr.markForCheck();
        }
      });
  }

  stopActiveRace(): void {
    if (!this.activeRoom || this.isActionBusy) return;
    const raceId = this.activeRoom.race?.id;
    if (!raceId) return;
    const promptMsg = this.i18n.t('CONFIRM_STOP_RACE');
    if (!confirm(promptMsg)) {
      return;
    }
    this.isActionBusy = true;
    this.actionError = '';
    this.rowerService.stopRace(raceId, this.activeUserId).subscribe({
      next: (res) => {
        this.isActionBusy = false;
        this.showFeedback(res.message || this.i18n.t('PRIV_FEEDBACK_RACE_STOPPED'));
        this.refreshActiveRoom();
        this.cdr.markForCheck();
      },
      error: (err) => {
        this.isActionBusy = false;
        this.actionError = err?.error?.message || err?.error?.error || this.i18n.t('PRIV_FEEDBACK_STOP_ERROR');
        this.cdr.markForCheck();
      }
    });
  }

  triggerResetRoom(): void {
    if (!this.activeRoom || this.isActionBusy) return;
    const identifier = this.activeRoomCode || this.activeRoom.race.id;
    this.isActionBusy = true;
    this.actionError = '';

    this.rowerService
      .startOrResetPrivateRace(identifier, {
        hostUserId: this.activeUserId,
        reset: true
      })
      .subscribe({
        next: (updated) => {
          this.isActionBusy = false;
          this.roomUpdated.emit(updated);
          this.showFeedback(this.i18n.t('PRIV_FEEDBACK_ROOM_RESET'));
          this.cdr.markForCheck();
        },
        error: (err) => {
          this.isActionBusy = false;
          this.actionError = err?.error?.error || this.i18n.t('PRIV_ERR_ROOM_RESET');
          this.cdr.markForCheck();
        }
      });
  }

  regeneratePin(): void {
    if (!this.activeRoom || this.isActionBusy) return;
    const identifier = this.activeRoomCode || this.activeRoom.race.id;
    this.isActionBusy = true;
    this.actionError = '';

    this.rowerService.regeneratePrivatePin(identifier, this.activeUserId).subscribe({
      next: (updated) => {
        this.isActionBusy = false;
        this.rememberSalon(updated);
        this.roomUpdated.emit(updated);
        this.showFeedback(this.i18n.t('PIN_REGENERATED'));
        this.cdr.markForCheck();
      },
      error: (err) => {
        this.isActionBusy = false;
        this.actionError = err?.error?.error || this.i18n.t('PRIV_ERR_REGEN_PIN');
        this.cdr.markForCheck();
      }
    });
  }

  regenerateCode(): void {
    if (!this.activeRoom || this.isActionBusy) return;
    const identifier = this.activeRoomCode || this.activeRoom.race.id;
    this.isActionBusy = true;
    this.actionError = '';

    this.rowerService.regeneratePrivateCode(identifier, this.activeUserId).subscribe({
      next: (updated) => {
        this.isActionBusy = false;
        this.rememberSalon(updated);
        this.roomSelected.emit({ payload: updated, pushUrl: false, isPreview: true });
        this.showFeedback(this.i18n.t('CODE_REGENERATED'));
        this.cdr.markForCheck();
      },
      error: (err) => {
        this.isActionBusy = false;
        this.actionError = err?.error?.error || this.i18n.t('PRIV_ERR_REGEN_LINK');
        this.cdr.markForCheck();
      }
    });
  }

  closeAndRevokeActiveRoom(): void {
    if (!this.activeRoom || this.isActionBusy) return;
    const duelChallenge = this.activeDuelChallenge;
    const isDuel = this.isDuel1v1Room || Boolean(duelChallenge);

    if (isDuel && duelChallenge) {
      const slotStartStr = duelChallenge.slotStart || this.activeRoom.scheduledStartTime || this.activeRoom.race?.scheduledStartTime || '';
      const isLateAccepted = duelChallenge.status === 'ACCEPTED' && Boolean(slotStartStr) && this.isDuelWithin24h(String(slotStartStr));
      const opponentLabel = this.activeDuelOpponentDisplay || this.i18n.t('DUEL_OPPONENT_FALLBACK');
      const confirmMsg = isLateAccepted
        ? this.i18n.t('PRIV_CONFIRM_DUEL_FORFEIT', { opponent: opponentLabel })
        : this.i18n.t('PRIV_CONFIRM_DUEL_DELETE', { opponent: opponentLabel });
      const confirmed = typeof window !== 'undefined' ? window.confirm(confirmMsg) : true;
      if (!confirmed) return;

      const raceId = this.activeRoom.race.id;
      const roomCode = this.activeRoomCode;
      this.isActionBusy = true;
      this.actionError = '';

      const onDuelClosedSuccess = (msg?: string) => {
        this.isActionBusy = false;
        this.removeSavedDuelSalonLocal({
          challengeId: duelChallenge.id,
          roomId: duelChallenge.roomId || raceId,
          roomCode: duelChallenge.roomCode || roomCode
        });
        if (msg) {
          this.showFeedback(msg);
        }
        this.refreshMyDuels();
        this.refreshMyRooms();
        this.closeModal();
        this.roomClosedOrLeft.emit({ closedOnServer: true, raceId });
        this.cdr.markForCheck();
      };

      const onDuelClosedError = (err: any) => {
        this.isActionBusy = false;
        this.actionError = err?.error?.message || err?.error?.error || this.i18n.t('PRIV_ERR_DELETE_DUEL');
        this.cdr.markForCheck();
      };

      if (duelChallenge.status === 'PENDING' && this.isChallengedPlayer) {
        this.rowerService.respondToDuelChallenge(duelChallenge.id, this.activeUserId, 'refuse').subscribe({
          next: (res) => onDuelClosedSuccess(res?.message || this.i18n.t('PRIV_DUEL_REFUSED_DELETED')),
          error: onDuelClosedError
        });
      } else if (duelChallenge.status === 'PENDING' || duelChallenge.status === 'ACCEPTED') {
        this.rowerService.cancelDuelChallenge(duelChallenge.id, this.activeUserId).subscribe({
          next: (res) => onDuelClosedSuccess(res?.message || this.i18n.t('PRIV_DUEL_DELETED_BOTH')),
          error: onDuelClosedError
        });
      } else {
        this.rowerService.deleteDuelChallenge(duelChallenge.id, this.activeUserId).subscribe({
          next: (res) => onDuelClosedSuccess(res?.message || this.i18n.t('PRIV_DUEL_DELETED_OK')),
          error: onDuelClosedError
        });
      }
      return;
    }

    const confirmed = typeof window !== 'undefined' ? window.confirm(this.i18n.t('PRIV_CONFIRM_DELETE_ROOM')) : true;
    if (!confirmed) return;

    const raceId = this.activeRoom.race.id;
    const identifier = this.activeRoomCode || raceId;
    this.isActionBusy = true;
    this.actionError = '';

    this.rowerService.closePrivateRace(identifier, this.activeUserId).subscribe({
      next: () => {
        this.isActionBusy = false;
        this.removeSavedSalonLocal(raceId);
        this.closeModal();
        this.roomClosedOrLeft.emit({ closedOnServer: true, raceId });
        this.cdr.markForCheck();
      },
      error: (err) => {
        this.isActionBusy = false;
        this.actionError = err?.error?.error || this.i18n.t('PRIV_ERR_CLOSE_ROOM');
        this.cdr.markForCheck();
      }
    });
  }

  leaveToPublicRace(): void {
    if (this.activeRoom) {
      const roomIdent = this.activeRoom.race?.id || this.activeRoom.code;
      if (roomIdent && this.activeUserId) {
        this.rowerService.leaveRoom(roomIdent, this.activeUserId).subscribe({
          next: () => {},
          error: (err) => console.warn('Could not notify leaveRoom to backend:', err)
        });
      }
    }
    this.closeModal();
    this.roomClosedOrLeft.emit({ closedOnServer: false });
  }

  private findChallengeForSalon(salon: SavedPrivateSalon): DuelChallenge | null {
    const codeNorm = (salon.code || '').trim().toLowerCase();
    const idNorm = (salon.id || '').trim();
    const chIdNorm = (salon.duelChallengeId || '').trim();
    const allDuels = [...(this.receivedDuelChallenges || []), ...(this.sentDuelChallenges || [])];
    return (
      allDuels.find(
        (d) =>
          (chIdNorm && d.id === chIdNorm) ||
          (idNorm && (d.roomId === idNorm || d.id === idNorm)) ||
          (codeNorm && d.roomCode && d.roomCode.toLowerCase() === codeNorm)
      ) || null
    );
  }

  private isChallengeChallengedByMe(challenge: DuelChallenge | null, salon?: SavedPrivateSalon): boolean {
    const uid = (this.activeUserId || '').trim().toLowerCase();
    const uname = (this.activeUserName || '').trim().toLowerCase();
    if (!uid && !uname) return false;
    const challengedId = (challenge?.challengedUserId || salon?.challengedUserId || '').trim().toLowerCase();
    const challengedLogin = (challenge?.challengedLogin || salon?.challengedLogin || '').trim().toLowerCase();
    return Boolean(
      (challengedId && challengedId === uid) ||
      (challengedLogin && (challengedLogin === uid || (uname && challengedLogin === uname)))
    );
  }

  removeOrCloseSavedSalon(salon: SavedPrivateSalon, event: Event): void {
    event.stopPropagation();

    if (this.isSalonDuel(salon)) {
      const matchedChallenge = this.findChallengeForSalon(salon);
      const status = matchedChallenge?.status || salon.duelStatus || 'PENDING';
      const slotStartStr = matchedChallenge?.slotStart || salon.scheduledStartTime || '';
      const isLateAccepted = status === 'ACCEPTED' && Boolean(slotStartStr) && this.isDuelWithin24h(String(slotStartStr));
      const opponentLabel = this.getDuelOpponentDisplay(matchedChallenge || salon);

      const confirmMsg = isLateAccepted
        ? this.i18n.t('PRIV_CONFIRM_DUEL_FORFEIT', { opponent: opponentLabel })
        : this.i18n.t('PRIV_CONFIRM_DUEL_DELETE', { opponent: opponentLabel });

      const confirmed = typeof window !== 'undefined' ? window.confirm(confirmMsg) : true;
      if (!confirmed) return;

      const challengeId = matchedChallenge?.id || salon.duelChallengeId || (salon.id.startsWith('duel_') ? salon.id : '');
      const isChallenged = this.isChallengeChallengedByMe(matchedChallenge, salon);

      const finalizeLocalDuelRemoval = (msg?: string) => {
        this.removeSavedDuelSalonLocal({
          challengeId: challengeId || undefined,
          roomId: matchedChallenge?.roomId || salon.id,
          roomCode: matchedChallenge?.roomCode || salon.code
        });
        if (msg) {
          this.showFeedback(msg);
          this.duelManageMessage = msg;
        }
        if (
          this.activeRoom &&
          (this.activeRoom.race?.id === salon.id ||
            (salon.code && this.activeRoomCode.toLowerCase() === salon.code.toLowerCase()))
        ) {
          this.roomClosedOrLeft.emit({ closedOnServer: true, raceId: salon.id });
        }
        this.refreshMyDuels();
        this.refreshMyRooms();
        this.cdr.markForCheck();
      };

      if (challengeId && this.activeUserId) {
        if (status === 'PENDING' && isChallenged) {
          this.rowerService.respondToDuelChallenge(challengeId, this.activeUserId, 'refuse').subscribe({
            next: (res) => finalizeLocalDuelRemoval(res?.message || this.i18n.t('PRIV_DUEL_REFUSED_DELETED')),
            error: () => {
              this.rowerService.closePrivateRace(salon.code || salon.id, this.activeUserId).subscribe({
                next: () => finalizeLocalDuelRemoval(this.i18n.t('PRIV_DUEL_DELETED_BOTH')),
                error: () => finalizeLocalDuelRemoval()
              });
            }
          });
          return;
        }

        if (status === 'PENDING' || status === 'ACCEPTED') {
          this.rowerService.cancelDuelChallenge(challengeId, this.activeUserId).subscribe({
            next: (res) => finalizeLocalDuelRemoval(res?.message || this.i18n.t('PRIV_DUEL_CANCELLED_DELETED')),
            error: () => {
              this.rowerService.closePrivateRace(salon.code || salon.id, this.activeUserId).subscribe({
                next: () => finalizeLocalDuelRemoval(this.i18n.t('PRIV_DUEL_DELETED_BOTH')),
                error: () => finalizeLocalDuelRemoval()
              });
            }
          });
          return;
        }

        this.rowerService.deleteDuelChallenge(challengeId, this.activeUserId).subscribe({
          next: (res) => finalizeLocalDuelRemoval(res?.message || this.i18n.t('PRIV_DUEL_DELETED_OK')),
          error: () => finalizeLocalDuelRemoval()
        });
        return;
      }

      // Fallback via closePrivateRace (qui résout et annule désormais aussi le duel côté serveur)
      this.rowerService.closePrivateRace(salon.code || salon.id, this.activeUserId).subscribe({
        next: () => finalizeLocalDuelRemoval(this.i18n.t('PRIV_DUEL_DELETED_BOTH')),
        error: () => finalizeLocalDuelRemoval()
      });
      return;
    }

    if (salon.isHost || this.isUserAdmin) {
      const confirmed = typeof window !== 'undefined'
        ? window.confirm(this.i18n.t('PRIV_CONFIRM_DELETE_NAMED_ROOM', { title: salon.title }))
        : true;
      if (!confirmed) return;

      this.rowerService.closePrivateRace(salon.code, this.activeUserId).subscribe({
        next: () => {
          this.removeSavedSalonLocal(salon.id);
          if (this.activeRoom?.race?.id === salon.id) {
            this.roomClosedOrLeft.emit({ closedOnServer: true, raceId: salon.id });
          }
          this.cdr.markForCheck();
        },
        error: () => {
          this.removeSavedSalonLocal(salon.id);
          this.cdr.markForCheck();
        }
      });
    } else {
      const finalizeNonHostRemoval = () => {
        this.removeSavedSalonLocal(salon.id);
        if (this.activeRoom?.race?.id === salon.id) {
          this.roomClosedOrLeft.emit({ closedOnServer: false, raceId: salon.id });
        }
        this.cdr.markForCheck();
      };
      if (this.activeUserId && (salon.code || salon.id)) {
        this.rowerService.leaveRoom(salon.code || salon.id, this.activeUserId).subscribe({
          next: () => finalizeNonHostRemoval(),
          error: () => finalizeNonHostRemoval()
        });
      } else {
        finalizeNonHostRemoval();
      }
    }
  }

  async copyText(value: string): Promise<void> {
    if (!value) return;
    const copied = await this.writeClipboard(value);
    if (copied) {
      this.showFeedback(this.i18n.t('COPIED_FEEDBACK'));
    }
  }

  async copySavedSalonUrl(salon: SavedPrivateSalon, event: Event): Promise<void> {
    event.stopPropagation();
    const origin = typeof window !== 'undefined' ? window.location.origin : '';
    const url = buildShareableRoomUrl(origin, salon.code);
    await this.copyText(url);
  }

  async shareRoomNative(): Promise<void> {
    if (!this.activeRoom || !this.canNativeShare) {
      await this.copyText(this.fullInviteMessage);
      return;
    }
    try {
      await navigator.share({
        title: `${this.activeRoom.race.title} — Rower Race`,
        text: this.fullInviteMessage,
        url: this.shareUrl
      });
    } catch {
      // User dismissed native share dialog
    }
  }

  get isDuelRoom(): boolean {
    return Boolean(
      (this.activeRoom?.race as any)?.isDuel1v1 ||
      (this.activeRoom as any)?.isDuel1v1 ||
      this.selectedGameMode === 'duel_1v1'
    );
  }

  get maxAllowedInvitations(): number {
    if (this.isDuelRoom) return 1;
    const maxParticipants = this.maxParticipantsAllowed;
    const race = this.activeRoom?.race as any;
    const activeAdminSpectator = race?.adminAsSpectator ?? (this.activeRoom as any)?.adminAsSpectator;
    const activeHostParticipates = race?.hostParticipates ?? (this.activeRoom as any)?.hostParticipates;
    const hostTakesSlot = activeHostParticipates !== undefined || activeAdminSpectator !== undefined
      ? Boolean(activeHostParticipates !== false && !activeAdminSpectator)
      : !this.isUserAdmin;
    return Math.max(1, maxParticipants - (hostTakesSlot ? 1 : 0));
  }

  get remainingInvitationsCount(): number {
    return Math.max(0, this.maxAllowedInvitations - this.multiInviteEntries.length);
  }

  get maxCreateInvitations(): number {
    const maxP = Math.min(this.maxParticipantsAllowed, Math.max(2, Math.round(Number(this.maxParticipants) || this.maxParticipantsAllowed)));
    const hostTakesSlot = !this.isUserAdmin;
    return Math.max(1, maxP - (hostTakesSlot ? 1 : 0));
  }

  get remainingCreateInvitationsCount(): number {
    return Math.max(0, this.maxCreateInvitations - this.createInvitees.length);
  }

  private hasDuplicateEntry(list: InviteEntry[], candidate: InviteEntry): boolean {
    const valLower = candidate.value.toLowerCase();
    const labelLower = candidate.label.toLowerCase();
    return list.some(
      (e) => e.value.toLowerCase() === valLower || e.label.toLowerCase() === labelLower
    );
  }

  private isFriendsOnlyForScope(scope: 'create' | 'multi' | 'duel'): boolean {
    if (scope === 'create') return this.createFriendsOnly;
    if (scope === 'multi') return this.multiFriendsOnly;
    return this.duelInviteFriendsOnly;
  }

  setCreateFriendsOnly(friendsOnly: boolean): void {
    if (this.createFriendsOnly === friendsOnly) return;
    this.createFriendsOnly = friendsOnly;
    this.createInviteError = '';
    this.persistCurrentModePrefs();
    this.triggerUserSearch('create', this.createInviteInput, true);
  }

  setMultiFriendsOnly(friendsOnly: boolean): void {
    if (this.multiFriendsOnly === friendsOnly) return;
    this.multiFriendsOnly = friendsOnly;
    this.inviteErrorMessage = '';
    this.triggerUserSearch('multi', this.multiEmailInput, true);
  }

  setDuelInviteFriendsOnly(friendsOnly: boolean): void {
    if (this.duelInviteFriendsOnly === friendsOnly) return;
    this.duelInviteFriendsOnly = friendsOnly;
    this.inviteErrorMessage = '';
    this.triggerUserSearch('duel', this.duelInviteEmail, true);
  }

  setDuelFindFriendsOnly(friendsOnly: boolean): void {
    if (this.duelFindFriendsOnly === friendsOnly) return;
    this.duelFindFriendsOnly = friendsOnly;
    this.duelChallengeError = '';
    this.persistCurrentModePrefs();
    this.searchAvailableDuelPlayers();
  }

  isUserAlreadyInCreateInvitees(user: UserSearchResult): boolean {
    const uid = (user.id || '').toLowerCase();
    const ulogin = (user.login || '').toLowerCase();
    return this.createInvitees.some(
      (e) => e.value.toLowerCase() === uid || (ulogin && e.label.toLowerCase() === ulogin)
    );
  }

  isUserAlreadyInMultiInvitees(user: UserSearchResult): boolean {
    const uid = (user.id || '').toLowerCase();
    const ulogin = (user.login || '').toLowerCase();
    return this.multiInviteEntries.some(
      (e) => e.value.toLowerCase() === uid || (ulogin && e.label.toLowerCase() === ulogin)
    );
  }

  private triggerUserSearch(
    scope: 'create' | 'multi' | 'duel',
    rawInput: string,
    immediate: boolean = false
  ): void {
    const clearState = () => {
      if (scope === 'create') {
        if (this.createSearchTimer) clearTimeout(this.createSearchTimer);
        this.createSuggestions = [];
        this.createIsSearching = false;
        this.createShowNoResults = false;
      } else if (scope === 'multi') {
        if (this.multiSearchTimer) clearTimeout(this.multiSearchTimer);
        this.multiSuggestions = [];
        this.multiIsSearching = false;
        this.multiShowNoResults = false;
      } else {
        if (this.duelSearchTimer) clearTimeout(this.duelSearchTimer);
        this.duelSuggestions = [];
        this.duelIsSearching = false;
        this.duelShowNoResults = false;
      }
    };

    const friendsOnly = this.isFriendsOnlyForScope(scope);
    const q = (rawInput || '').trim();
    if (!friendsOnly && (q.length < 2 || q.includes('@'))) {
      clearState();
      this.cdr.markForCheck();
      return;
    }

    const delayMs = immediate ? 0 : 250;
    if (scope === 'create') {
      if (this.createSearchTimer) clearTimeout(this.createSearchTimer);
      this.createIsSearching = true;
      this.createShowNoResults = false;
      if (delayMs === 0) {
        this.runUserSearch('create', q, friendsOnly);
      } else {
        this.createSearchTimer = setTimeout(() => this.runUserSearch('create', q, friendsOnly), delayMs);
      }
    } else if (scope === 'multi') {
      if (this.multiSearchTimer) clearTimeout(this.multiSearchTimer);
      this.multiIsSearching = true;
      this.multiShowNoResults = false;
      if (delayMs === 0) {
        this.runUserSearch('multi', q, friendsOnly);
      } else {
        this.multiSearchTimer = setTimeout(() => this.runUserSearch('multi', q, friendsOnly), delayMs);
      }
    } else {
      if (this.duelSearchTimer) clearTimeout(this.duelSearchTimer);
      this.duelIsSearching = true;
      this.duelShowNoResults = false;
      if (delayMs === 0) {
        this.runUserSearch('duel', q, friendsOnly);
      } else {
        this.duelSearchTimer = setTimeout(() => this.runUserSearch('duel', q, friendsOnly), delayMs);
      }
    }
    this.cdr.markForCheck();
  }

  private runUserSearch(scope: 'create' | 'multi' | 'duel', query: string, friendsOnly: boolean = false): void {
    const limit = friendsOnly ? 100 : 10;
    this.rowerService.searchUsersByPseudo(query, limit, friendsOnly).subscribe({
      next: (res) => {
        const users = Array.isArray(res?.users) ? res.users : [];
        if (scope === 'create') {
          this.createIsSearching = false;
          this.createSuggestions = users;
          this.createShowNoResults = users.length === 0;
        } else if (scope === 'multi') {
          this.multiIsSearching = false;
          this.multiSuggestions = users;
          this.multiShowNoResults = users.length === 0;
        } else {
          this.duelIsSearching = false;
          this.duelSuggestions = users;
          this.duelShowNoResults = users.length === 0;
        }
        this.cdr.markForCheck();
      },
      error: () => {
        if (scope === 'create') {
          this.createIsSearching = false;
          this.createSuggestions = [];
          this.createShowNoResults = false;
        } else if (scope === 'multi') {
          this.multiIsSearching = false;
          this.multiSuggestions = [];
          this.multiShowNoResults = false;
        } else {
          this.duelIsSearching = false;
          this.duelSuggestions = [];
          this.duelShowNoResults = false;
        }
        this.cdr.markForCheck();
      }
    });
  }

  onCreateInviteInputChange(value: string): void {
    this.createInviteInput = value;
    this.createInviteError = '';
    this.triggerUserSearch('create', value);
  }

  selectCreateSuggestion(user: UserSearchResult): void {
    this.createInviteError = '';
    const entry: InviteEntry = {
      kind: 'user',
      value: user.id,
      label: user.login || user.name || user.id,
      league: user.currentLeague,
    };
    if (this.hasDuplicateEntry(this.createInvitees, entry)) {
      this.createInviteError = this.i18n.t('INVITE_ERR_DUPLICATE');
    } else if (this.createInvitees.length >= this.maxCreateInvitations) {
      this.createInviteError = this.i18n.t('INVITE_QUOTA_EXCEEDED_WARNING');
    } else {
      this.createInvitees.push(entry);
    }
    this.createInviteInput = '';
    this.createSuggestions = [];
    this.createShowNoResults = false;
    this.cdr.markForCheck();
  }

  addCreateInvite(): void {
    const raw = this.createInviteInput.trim();
    if (!raw) return;
    this.createInviteError = '';
    const emailRegex = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
    const parts = raw.split(/[,;]+/).map((p) => p.trim()).filter(Boolean);
    for (const part of parts) {
      if (this.createInvitees.length >= this.maxCreateInvitations) {
        this.createInviteError = this.i18n.t('INVITE_QUOTA_EXCEEDED_WARNING');
        break;
      }
      if (part.includes('@')) {
        const emailLower = part.toLowerCase();
        if (!emailRegex.test(emailLower)) {
          this.createInviteError = this.i18n.t('INVITE_ERR_INVALID_EMAIL', { email: part });
          continue;
        }
        const entry: InviteEntry = { kind: 'email', value: emailLower, label: emailLower };
        if (this.hasDuplicateEntry(this.createInvitees, entry)) {
          this.createInviteError = this.i18n.t('INVITE_ERR_DUPLICATE');
          continue;
        }
        this.createInvitees.push(entry);
      } else {
        const entry: InviteEntry = { kind: 'pseudo', value: part, label: part };
        if (this.hasDuplicateEntry(this.createInvitees, entry)) {
          this.createInviteError = this.i18n.t('INVITE_ERR_DUPLICATE');
          continue;
        }
        this.createInvitees.push(entry);
      }
    }
    this.createInviteInput = '';
    this.createSuggestions = [];
    this.createShowNoResults = false;
    this.cdr.markForCheck();
  }

  removeCreateInvite(index: number): void {
    if (index >= 0 && index < this.createInvitees.length) {
      this.createInvitees.splice(index, 1);
      this.createInviteError = '';
      this.cdr.markForCheck();
    }
  }

  clearCreateInvitees(): void {
    if (this.createInvitees.length === 0) return;
    this.createInvitees = [];
    this.createInviteError = '';
    this.cdr.markForCheck();
  }

  onCreateInviteKeyDown(event: KeyboardEvent): void {
    if (event.key === 'Enter' || event.key === ',' || event.key === ';') {
      event.preventDefault();
      if (!this.createFriendsOnly) {
        this.addCreateInvite();
      }
    }
  }

  onMultiInputChange(value: string): void {
    this.multiEmailInput = value;
    this.inviteErrorMessage = '';
    this.triggerUserSearch('multi', value);
  }

  selectMultiSuggestion(user: UserSearchResult): void {
    this.inviteErrorMessage = '';
    const entry: InviteEntry = {
      kind: 'user',
      value: user.id,
      label: user.login || user.name || user.id,
      league: user.currentLeague,
    };
    if (this.hasDuplicateEntry(this.multiInviteEntries, entry)) {
      this.inviteErrorMessage = this.i18n.t('INVITE_ERR_DUPLICATE');
    } else if (this.multiInviteEntries.length >= this.maxAllowedInvitations) {
      this.inviteErrorMessage = this.i18n.t('INVITE_QUOTA_EXCEEDED_WARNING');
    } else {
      this.multiInviteEntries.push(entry);
    }
    this.multiEmailInput = '';
    this.multiSuggestions = [];
    this.multiShowNoResults = false;
    this.cdr.markForCheck();
  }

  addMultiEmail(): void {
    const raw = this.multiEmailInput.trim();
    if (!raw) return;
    this.inviteErrorMessage = '';
    const emailRegex = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
    const parts = raw.split(/[,;]+/).map((p) => p.trim()).filter(Boolean);
    for (const part of parts) {
      if (this.multiInviteEntries.length >= this.maxAllowedInvitations) {
        this.inviteErrorMessage = this.i18n.t('INVITE_QUOTA_EXCEEDED_WARNING');
        break;
      }
      if (part.includes('@')) {
        const emailLower = part.toLowerCase();
        if (!emailRegex.test(emailLower)) {
          this.inviteErrorMessage = this.i18n.t('INVITE_ERR_INVALID_EMAIL', { email: part });
          continue;
        }
        const entry: InviteEntry = { kind: 'email', value: emailLower, label: emailLower };
        if (this.hasDuplicateEntry(this.multiInviteEntries, entry)) {
          this.inviteErrorMessage = this.i18n.t('INVITE_ERR_DUPLICATE');
          continue;
        }
        this.multiInviteEntries.push(entry);
      } else {
        const entry: InviteEntry = { kind: 'pseudo', value: part, label: part };
        if (this.hasDuplicateEntry(this.multiInviteEntries, entry)) {
          this.inviteErrorMessage = this.i18n.t('INVITE_ERR_DUPLICATE');
          continue;
        }
        this.multiInviteEntries.push(entry);
      }
    }
    this.multiEmailInput = '';
    this.multiSuggestions = [];
    this.multiShowNoResults = false;
    this.cdr.markForCheck();
  }

  removeMultiEmail(index: number): void {
    if (index >= 0 && index < this.multiInviteEntries.length) {
      this.multiInviteEntries.splice(index, 1);
      this.inviteErrorMessage = '';
      this.cdr.markForCheck();
    }
  }

  onMultiEmailKeyDown(event: KeyboardEvent): void {
    if (event.key === 'Enter' || event.key === ',' || event.key === ';') {
      event.preventDefault();
      if (!this.multiFriendsOnly) {
        this.addMultiEmail();
      }
    }
  }

  onDuelInputChange(value: string): void {
    this.duelInviteEmail = value;
    this.selectedDuelUser = null;
    this.inviteErrorMessage = '';
    this.triggerUserSearch('duel', value);
  }

  selectDuelSuggestion(user: UserSearchResult): void {
    this.selectedDuelUser = user;
    this.duelInviteEmail = user.login || user.name || user.id;
    this.duelSuggestions = [];
    this.duelShowNoResults = false;
    this.inviteErrorMessage = '';
    this.cdr.markForCheck();
  }

  sendDuelInvite(): void {
    const raw = this.duelInviteEmail.trim();
    if (this.selectedDuelUser) {
      this.sendInvitationsInternal([this.selectedDuelUser.id]);
      return;
    }
    if (!raw) {
      this.inviteErrorMessage = this.i18n.t('INVITE_ERR_EMPTY');
      return;
    }
    if (raw.includes('@')) {
      const emailRegex = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
      if (!emailRegex.test(raw.toLowerCase())) {
        this.inviteErrorMessage = this.i18n.t('INVITE_ERR_INVALID_EMAIL', { email: raw });
        return;
      }
      this.sendInvitationsInternal([raw.toLowerCase()]);
      return;
    }
    this.sendInvitationsInternal([raw]);
  }

  sendMultiInvites(): void {
    if (this.multiEmailInput.trim()) {
      this.addMultiEmail();
    }
    if (this.multiInviteEntries.length === 0) {
      this.inviteErrorMessage = this.i18n.t('INVITE_ERR_EMPTY');
      return;
    }
    if (this.multiInviteEntries.length > this.maxAllowedInvitations) {
      this.inviteErrorMessage = this.i18n.t('INVITE_QUOTA_EXCEEDED_WARNING');
      return;
    }
    this.sendInvitationsInternal(this.multiInviteEntries.map((e) => e.value));
  }

  private sendInvitationsInternal(invitees: string[]): void {
    if (!this.activeRoom) return;
    const identifier = this.activeRoomCode || this.activeRoom.race?.id || this.activeRoom.id;
    if (!identifier) return;

    this.isSendingInvites = true;
    this.inviteErrorMessage = '';
    this.inviteSuccessMessage = '';

    const isScheduled = (this.activeRoom.race?.startMode === 'scheduled' || (this.activeRoom as any).startMode === 'scheduled');
    const includeCal = isScheduled && this.includeCalendarInvite;

    this.rowerService.sendRoomInvitations(
      identifier,
      this.activeUserId,
      invitees,
      includeCal,
      this.i18n.getCurrentLang()
    ).subscribe({
      next: (res) => {
        this.isSendingInvites = false;
        if (res.success) {
          this.inviteSuccessMessage = `${this.i18n.t('INVITE_SUCCESS_MSG')} ${this.i18n.t('PRIV_INVITE_SENT_COUNT', { count: res.count })}`;
          if (this.isDuelRoom) {
            this.duelInviteEmail = '';
            this.selectedDuelUser = null;
            this.duelSuggestions = [];
            this.duelShowNoResults = false;
          } else {
            this.multiInviteEntries = [];
            this.multiEmailInput = '';
            this.multiSuggestions = [];
            this.multiShowNoResults = false;
          }
          this.showFeedback(this.inviteSuccessMessage);
        } else {
          this.inviteErrorMessage = res.error || this.i18n.t('PRIV_ERR_INVITE_SEND');
        }
        this.cdr.markForCheck();
      },
      error: (err) => {
        this.isSendingInvites = false;
        this.inviteErrorMessage = err?.error?.error || err?.error?.message || this.i18n.t('PRIV_ERR_INVITE_SEND');
        this.cdr.markForCheck();
      }
    });
  }

  get whatsappShareUrl(): string {
    const text = encodeURIComponent(this.fullInviteMessage);
    return `https://api.whatsapp.com/send?text=${text}`;
  }

  get smsShareUrl(): string {
    const text = encodeURIComponent(this.fullInviteMessage);
    return `sms:?body=${text}`;
  }

  get mailtoShareUrl(): string {
    const subject = encodeURIComponent(this.i18n.t('PRIV_MAILTO_SUBJECT', { title: this.activeRoom?.race?.title || this.i18n.t('RACE_SHORT_REGATTA') }));
    const body = encodeURIComponent(this.fullInviteMessage);
    return `mailto:?subject=${subject}&body=${body}`;
  }

  selectInputText(event: Event): void {
    const target = event.target as HTMLInputElement | HTMLTextAreaElement | null;
    if (target && typeof target.select === 'function') {
      target.select();
    }
  }

  refreshMyRooms(): void {
    this.triggerAutoCleanup();
    const knownCodes = this.savedSalons.map((s) => s.code).filter(Boolean);
    if (!this.activeUserId && knownCodes.length === 0) return;

    this.isLoadingRooms = true;
    this.rowerService.listPrivateRaces(this.activeUserId, knownCodes).subscribe({
      next: (res) => {
        this.isLoadingRooms = false;
        this.liveRoomsMap.clear();
        const serverRaces = (res?.races || []).filter((item) => !isPrivateRoomObsolete(item));
        for (const item of serverRaces) {
          if (item?.race?.id && item.code) {
            this.liveRoomsMap.set(item.race.id, item);
            this.rememberSalon(item);
          }
        }
        // Prune locally stored salons that no longer exist on backend
        if (knownCodes.length > 0) {
          const activeIds = new Set(serverRaces.map((r) => r.race.id));
          const allLoadedDuels = [...(this.receivedDuelChallenges || []), ...(this.sentDuelChallenges || [])];
          this.savedSalons = this.savedSalons.filter((s) => {
            if (activeIds.has(s.id)) return true;
            if (!s.isDuel1v1) return false;
            const codeNorm = (s.code || '').trim().toLowerCase();
            const matchedDuel = allLoadedDuels.find(
              (d) =>
                (s.duelChallengeId && d.id === s.duelChallengeId) ||
                (d.roomId && d.roomId === s.id) ||
                (d.id === s.id) ||
                (codeNorm && d.roomCode && d.roomCode.toLowerCase() === codeNorm)
            );
            if (matchedDuel) {
              return matchedDuel.status === 'PENDING' || matchedDuel.status === 'ACCEPTED';
            }
            if (s.duelStatus && s.duelStatus !== 'PENDING' && s.duelStatus !== 'ACCEPTED') {
              return false;
            }
            return allLoadedDuels.length === 0;
          });
          this.persistSavedSalons();
        }
        this.roomsOrDuelsCountChanged.emit();
        this.cdr.markForCheck();
      },
      error: () => {
        this.isLoadingRooms = false;
        this.cdr.markForCheck();
      }
    });
  }

  private rememberSalon(payload: PrivateRacePayload, forceHost?: boolean): void {
    const code = payload.code || payload.race?.code;
    if (!code || !payload.race?.id) return;

    const isHost =
      forceHost ??
      Boolean(payload.race.hostUserId && payload.race.hostUserId === this.activeUserId);

    const startMode = payload.race?.startMode || payload.startMode;
    const scheduledStartTime = payload.race?.scheduledStartTime || payload.scheduledStartTime;

    const isDuel = Boolean(
      payload.isDuel1v1 ||
      payload.race?.isDuel1v1 ||
      (payload as any)?.gameMode === 'duel_1v1' ||
      (payload.race as any)?.gameMode === 'duel_1v1' ||
      payload.duelChallenge ||
      (payload.race as any)?.duelChallenge
    );

    const codeNorm = code.trim().toLowerCase();
    const idNorm = payload.race.id.trim();
    const allDuels = [...this.receivedDuelChallenges, ...this.sentDuelChallenges];
    const challenge: DuelChallenge | null =
      payload.duelChallenge ||
      (payload.race as any)?.duelChallenge ||
      allDuels.find(d =>
        (d.roomCode && d.roomCode.toLowerCase() === codeNorm) ||
        (d.roomId && d.roomId === idNorm)
      ) || null;

    if (isDuel && challenge && challenge.status && challenge.status !== 'PENDING' && challenge.status !== 'ACCEPTED') {
      this.removeSavedDuelSalonLocal({
        challengeId: challenge.id,
        roomId: challenge.roomId || payload.race.id,
        roomCode: challenge.roomCode || code
      });
      return;
    }

    const myRole = payload.myRole || (isHost ? 'host' : undefined);
    const isInvited = Boolean(payload.isInvited || myRole === 'invited' || (payload as any)?.isPendingDuelInvite);
    const invitationStatus: 'INVITED' | 'ACCEPTED' | 'PENDING' | null =
      payload.invitationStatus ??
      (isInvited ? 'INVITED' : myRole === 'pending' ? 'PENDING' : myRole === 'participant' ? 'ACCEPTED' : null);

    const entry: SavedPrivateSalon = {
      id: payload.race.id,
      code,
      pinCode: payload.pinCode || payload.race.pinCode,
      title: payload.race.title,
      targetDistance: payload.race.targetDistance,
      isHost,
      myRole,
      isInvited,
      invitationStatus,
      savedAt: new Date().toISOString(),
      startMode: startMode === 'scheduled' ? 'scheduled' : 'manual',
      scheduledStartTime: scheduledStartTime ? String(scheduledStartTime) : undefined,
      isDuel1v1: isDuel || Boolean(challenge),
      duelChallengeId: challenge?.id,
      duelStatus: challenge?.status,
      challengerUserId: challenge?.challengerUserId,
      challengerName: challenge?.challengerName,
      challengerLogin: challenge?.challengerLogin,
      challengedUserId: challenge?.challengedUserId,
      challengedName: challenge?.challengedName,
      challengedLogin: challenge?.challengedLogin,
      opponentEmail: challenge?.challengedEmail
    };

    const existingIdx = this.savedSalons.findIndex((s) => s.id === entry.id || (s.code && s.code.toLowerCase() === codeNorm));
    if (existingIdx >= 0) {
      this.savedSalons[existingIdx] = {
        ...this.savedSalons[existingIdx],
        ...entry,
        isHost: this.savedSalons[existingIdx].isHost || entry.isHost
      };
    } else {
      this.savedSalons = [entry, ...this.savedSalons].slice(0, 15);
    }
    this.persistSavedSalons();
  }

  isSalonInvited(salon: SavedPrivateSalon): boolean {
    if (salon.isHost || this.isSalonDuel(salon)) return false;
    return Boolean(salon.isInvited || salon.myRole === 'invited' || salon.invitationStatus === 'INVITED');
  }

  private removeSavedSalonLocal(raceId: string): void {
    this.savedSalons = this.savedSalons.filter((s) => s.id !== raceId);
    this.liveRoomsMap.delete(raceId);
    this.persistSavedSalons();
    this.roomsOrDuelsCountChanged.emit();
  }

  private removeSavedDuelSalonLocal(criteria: { challengeId?: string; roomId?: string; roomCode?: string }): void {
    const chId = (criteria.challengeId || '').trim();
    const rId = (criteria.roomId || '').trim();
    const rCode = (criteria.roomCode || '').trim().toLowerCase();
    if (!chId && !rId && !rCode) return;

    const beforeLen = this.savedSalons.length;
    this.savedSalons = this.savedSalons.filter((s) => {
      if (chId && (s.duelChallengeId === chId || s.id === chId)) return false;
      if (rId && s.id === rId) return false;
      if (rCode && s.code && s.code.trim().toLowerCase() === rCode) return false;
      return true;
    });
    if (rId) {
      this.liveRoomsMap.delete(rId);
    }
    if (this.savedSalons.length !== beforeLen) {
      this.persistSavedSalons();
    }
    this.roomsOrDuelsCountChanged.emit();
  }

  private getSavedSalonsStorageKey(): string {
    const uid = (this.activeUserId || '').trim().toLowerCase();
    if (uid && this.isRegisteredUser) {
      return `rower_saved_private_salons_${uid}`;
    }
    return 'rower_saved_private_salons_guest';
  }

  private loadSavedSalonsFromStorage(): void {
    try {
      if (typeof localStorage !== 'undefined') {
        localStorage.removeItem(SAVED_SALONS_STORAGE_KEY);
      }
      const key = this.getSavedSalonsStorageKey();
      const raw = typeof localStorage !== 'undefined' ? localStorage.getItem(key) : null;
      if (!raw) {
        this.savedSalons = [];
        return;
      }
      const parsed = JSON.parse(raw);
      if (Array.isArray(parsed)) {
        const nowMs = Date.now();
        this.savedSalons = parsed.filter((item) => {
          if (!item || !item.id || !item.code) return false;
          if (item.isPermanent || item.permanentRoomId) return true;
          if (item.isDuel1v1) {
            return !isDuelChallengeObsolete(
              {
                status: item.duelStatus || 'PENDING',
                slotStart: item.scheduledStartTime,
              },
              nowMs
            );
          }
          if (item.scheduledStartTime) {
            return !isPrivateRoomObsolete(
              {
                status: 'LOBBY',
                startMode: item.startMode,
                scheduledStartTime: item.scheduledStartTime,
                isPermanent: item.isPermanent,
                permanentRoomId: item.permanentRoomId,
                race: { id: item.id, status: 'LOBBY' },
              },
              nowMs
            );
          }
          return true;
        });
      } else {
        this.savedSalons = [];
      }
    } catch {
      this.savedSalons = [];
    }
  }

  private persistSavedSalons(): void {
    try {
      if (typeof localStorage === 'undefined') return;
      const key = this.getSavedSalonsStorageKey();
      localStorage.setItem(key, JSON.stringify(this.savedSalons));
    } catch {
      // Ignore storage quota errors
    }
  }

  private showFeedback(msg: string): void {
    this.feedbackMessage = msg;
    if (this.feedbackTimer) {
      clearTimeout(this.feedbackTimer);
    }
    this.feedbackTimer = setTimeout(() => {
      this.feedbackMessage = '';
      this.cdr.markForCheck();
    }, 3200);
  }

  private async writeClipboard(text: string): Promise<boolean> {
    try {
      if (typeof navigator !== 'undefined' && navigator.clipboard?.writeText) {
        await navigator.clipboard.writeText(text);
        return true;
      }
    } catch {
      // Fallback below for HTTP LAN contexts
    }

    try {
      const ta = document.createElement('textarea');
      ta.value = text;
      ta.setAttribute('readonly', '');
      ta.style.position = 'fixed';
      ta.style.opacity = '0';
      ta.style.pointerEvents = 'none';
      document.body.appendChild(ta);
      ta.select();
      const ok = document.execCommand('copy');
      document.body.removeChild(ta);
      return ok;
    } catch {
      return false;
    }
  }

  private applyPrefilledDuelChallenge(): void {
    this.activeTab = 'create';
    this.selectGameMode('duel_1v1');
    if (this.prefilledDuelLogin) {
      this.duelTargetLogin = this.prefilledDuelLogin;
    }
    if (!this.duelSlotStartLocal) {
      this.duelSlotStartLocal = this.getDefaultDuelSlotLocal();
    }
    this.duelChallengeError = '';
    this.duelChallengeSuccess = '';
    this.prefilledDuelHandled.emit();
    this.cdr.markForCheck();
  }

  getDefaultDuelSlotLocal(): string {
    const d = new Date(Date.now() + 26 * 60 * 60 * 1000);
    d.setMinutes(0, 0, 0);
    const pad = (n: number) => String(n).padStart(2, '0');
    return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}T${pad(d.getHours())}:${pad(d.getMinutes())}`;
  }

  private computeDuelSlotIsoRange(): { slotStart: string; slotEnd: string } | null {
    if (!this.duelSlotStartLocal) return null;
    const startMs = new Date(this.duelSlotStartLocal).getTime();
    if (!Number.isFinite(startMs)) return null;
    const durMin = Math.min(240, Math.max(15, Number(this.duelSlotDurationMinutes) || 60));
    const startIso = new Date(startMs).toISOString();
    const endIso = new Date(startMs + durMin * 60 * 1000).toISOString();
    return { slotStart: startIso, slotEnd: endIso };
  }

  searchAvailableDuelPlayers(): void {
    const range = this.computeDuelSlotIsoRange();
    if (!range) {
      this.duelChallengeError = this.i18n.t('PRIV_ERR_DUEL_SEARCH_SLOT');
      this.cdr.markForCheck();
      return;
    }
    this.isSearchingAvailablePlayers = true;
    this.duelChallengeError = '';
    this.rowerService.getAvailableDuelPlayers({
      slotStart: range.slotStart,
      slotEnd: range.slotEnd,
      durationMinutes: this.duelSlotDurationMinutes,
      requesterId: this.activeUserId || undefined,
      league: this.duelFindLeague,
      country: this.duelFindCountry.trim() || undefined,
      gender: this.duelFindGender,
      friendsOnly: this.duelFindFriendsOnly
    }).subscribe({
      next: (res) => {
        this.isSearchingAvailablePlayers = false;
        this.hasSearchedAvailablePlayers = true;
        this.availableDuelPlayers = res?.players || [];
        this.cdr.markForCheck();
      },
      error: (err) => {
        this.isSearchingAvailablePlayers = false;
        this.hasSearchedAvailablePlayers = true;
        this.duelChallengeError = err?.error?.message || this.i18n.t('PRIV_ERR_DUEL_SEARCH');
        this.cdr.markForCheck();
      }
    });
  }

  selectAvailableOpponent(login: string): void {
    this.duelTargetLogin = login;
    this.duelChallengeError = '';
    this.cdr.markForCheck();
  }

  onSendDuelChallenge(): void {
    if (this.isSendingDuelChallenge) return;
    if (!this.isRegisteredUser && !this.isUserAdmin) {
      this.duelChallengeError = this.i18n.t('PRIV_ERR_DUEL_SUB_REQUIRED');
      this.cdr.markForCheck();
      return;
    }
    if (!this.isUserAdmin && !this.canCreateDuel1v1) {
      this.duelChallengeError = this.i18n.t('PRIV_ERR_DUEL_NOT_ALLOWED');
      this.cdr.markForCheck();
      return;
    }
    if (!this.isUserAdmin && Number(this.targetDistance) > this.maxDistanceAllowed) {
      this.duelChallengeError = this.i18n.t('PRIV_ERR_DUEL_MAX_DIST', {
        max: this.maxDistanceAllowed,
        tier: this.quotaInfo?.tierName || this.i18n.t('PRIV_TIER_FREE_FALLBACK')
      });
      this.cdr.markForCheck();
      return;
    }
    const targetLogin = this.duelTargetLogin.trim();
    if (!targetLogin) {
      this.duelChallengeError = this.i18n.t('PRIV_DISABLED_DUEL_TARGET');
      this.cdr.markForCheck();
      return;
    }
    const range = this.computeDuelSlotIsoRange();
    if (!range) {
      this.duelChallengeError = this.i18n.t('PRIV_DISABLED_DUEL_SLOT');
      this.cdr.markForCheck();
      return;
    }

    this.isSendingDuelChallenge = true;
    this.duelChallengeError = '';
    this.duelChallengeSuccess = '';

    this.rowerService.createDuelChallenge({
      challengerId: this.activeUserId,
      challengedLogin: targetLogin,
      slotStart: range.slotStart,
      slotEnd: range.slotEnd,
      durationMinutes: Number(this.duelSlotDurationMinutes) || 60,
      targetDistance: Math.min(100000, Math.max(100, Math.round(Number(this.targetDistance) || 2000))),
      timezone: this.selectedTimezone || 'Europe/Paris',
      title: this.roomTitle.trim() || undefined
    }).subscribe({
      next: (res) => {
        this.isSendingDuelChallenge = false;
        if (res?.success) {
          this.persistCurrentModePrefs();
          this.duelChallengeSuccess = res.message || this.i18n.t('PRIV_DUEL_SENT_SUCCESS', { target: targetLogin });
          this.duelTargetLogin = '';
          // Insertion optimiste immédiate dans "Mes salons" (y compris statut PENDING) sans attendre F5
          const createdChallenge = (res as any).challenge;
          if (createdChallenge && createdChallenge.id) {
            this.sentDuelChallenges = [
              createdChallenge,
              ...this.sentDuelChallenges.filter((d) => d.id !== createdChallenge.id)
            ];
            this.syncDuelsToSavedSalons();
            this.roomsOrDuelsCountChanged.emit();
          }
          this.refreshMyDuels();
          this.refreshMyRooms();
          this.activeTab = 'duels';
          this.showFeedback(this.i18n.t('PRIV_DUEL_SENT_TOAST'));
        } else {
          this.duelChallengeError = res?.message || this.i18n.t('PRIV_ERR_DUEL_SEND');
        }
        this.cdr.markForCheck();
      },
      error: (err) => {
        this.isSendingDuelChallenge = false;
        this.duelChallengeError = err?.error?.message || err?.error?.error || this.i18n.t('PRIV_ERR_DUEL_UNAVAILABLE');
        this.cdr.markForCheck();
      }
    });
  }

  private isCleaningUp = false;
  private lastCleanupAtMs = 0;

  private triggerAutoCleanup(): void {
    const nowMs = Date.now();
    if (this.isCleaningUp || nowMs - this.lastCleanupAtMs < 3000) return;
    const knownCodes = this.savedSalons.map((s) => s.code).filter(Boolean);
    if (!this.activeUserId && knownCodes.length === 0) return;

    this.isCleaningUp = true;
    this.lastCleanupAtMs = nowMs;
    this.rowerService.cleanupPrivateRoomsAndDuels(this.activeUserId, knownCodes).subscribe({
      next: (res) => {
        this.isCleaningUp = false;
        const purgedRoomIds = new Set((res?.purgedRoomIds || []).concat(res?.leftRoomIds || []).filter(Boolean));
        const purgedChallengeIds = new Set((res?.purgedChallengeIds || []).filter(Boolean));
        if (purgedRoomIds.size === 0 && purgedChallengeIds.size === 0) return;

        let changed = false;
        const before = this.savedSalons.length;
        this.savedSalons = this.savedSalons.filter((s) => {
          if (purgedRoomIds.has(s.id)) {
            this.liveRoomsMap.delete(s.id);
            return false;
          }
          if (s.duelChallengeId && purgedChallengeIds.has(s.duelChallengeId)) {
            this.liveRoomsMap.delete(s.id);
            return false;
          }
          return true;
        });
        if (this.savedSalons.length !== before) {
          changed = true;
          this.persistSavedSalons();
        }

        if (typeof localStorage !== 'undefined') {
          const activeId = localStorage.getItem(ACTIVE_ROOM_STORAGE_KEYS[0]);
          if (activeId && purgedRoomIds.has(activeId)) {
            purgeActiveRoomStorage();
            changed = true;
          }
        }

        if (changed) {
          this.roomsOrDuelsCountChanged.emit();
          this.cdr.markForCheck();
        }
      },
      error: () => {
        this.isCleaningUp = false;
      },
    });
  }

  refreshMyDuels(): void {
    if (!this.activeUserId) return;
    this.triggerAutoCleanup();
    this.isLoadingDuelChallenges = true;
    this.rowerService.getMyDuelChallenges(this.activeUserId).subscribe({
      next: (res) => {
        this.isLoadingDuelChallenges = false;
        if (res?.success) {
          this.receivedDuelChallenges = (res.received || []).filter((d) => !isDuelChallengeObsolete(d));
          this.sentDuelChallenges = (res.sent || []).filter((d) => !isDuelChallengeObsolete(d));
          this.blockedDuelSlots = res.blockedSlots || [];
          this.syncDuelsToSavedSalons();
          this.roomsOrDuelsCountChanged.emit();
        }
        this.cdr.markForCheck();
      },
      error: () => {
        this.isLoadingDuelChallenges = false;
        this.cdr.markForCheck();
      }
    });
  }

  private syncDuelsToSavedSalons(): void {
    const all = [...this.receivedDuelChallenges, ...this.sentDuelChallenges];
    const activeDuels = all.filter((d) => d && !isDuelChallengeObsolete(d) && (d.status === 'PENDING' || d.status === 'ACCEPTED'));
    const inactiveDuels = all.filter((d) => d && (isDuelChallengeObsolete(d) || (d.status !== 'PENDING' && d.status !== 'ACCEPTED')));

    const activeRoomIds = new Set(activeDuels.map((d) => (d.roomId || '').trim()).filter(Boolean));
    const activeCodes = new Set(activeDuels.map((d) => (d.roomCode || '').trim().toLowerCase()).filter(Boolean));
    const activeChallengeIds = new Set(activeDuels.map((d) => (d.id || '').trim()).filter(Boolean));

    const inactiveRoomIds = new Set(inactiveDuels.map((d) => (d.roomId || '').trim()).filter(Boolean));
    const inactiveCodes = new Set(inactiveDuels.map((d) => (d.roomCode || '').trim().toLowerCase()).filter(Boolean));
    const inactiveChallengeIds = new Set(inactiveDuels.map((d) => (d.id || '').trim()).filter(Boolean));

    let hasChanges = false;

    // 1. Purger de savedSalons tous les salons de duel qui ne sont plus actifs (CANCELLED, REFUSED, EXPIRED, FORFEIT, COMPLETED ou supprimés)
    const beforeCount = this.savedSalons.length;
    this.savedSalons = this.savedSalons.filter((s) => {
      const sId = (s.id || '').trim();
      const sCode = (s.code || '').trim().toLowerCase();
      const sChId = (s.duelChallengeId || '').trim();

      const matchesInactive =
        (sChId && inactiveChallengeIds.has(sChId)) ||
        (sId && (inactiveRoomIds.has(sId) || inactiveChallengeIds.has(sId))) ||
        (sCode && inactiveCodes.has(sCode));
      if (matchesInactive) {
        if (sId) this.liveRoomsMap.delete(sId);
        return false;
      }

      if (s.isDuel1v1) {
        const matchesActive =
          (sChId && activeChallengeIds.has(sChId)) ||
          (sId && (activeRoomIds.has(sId) || activeChallengeIds.has(sId))) ||
          (sCode && activeCodes.has(sCode));
        if (!matchesActive) {
          if (sId) this.liveRoomsMap.delete(sId);
          return false;
        }
      }
      return true;
    });
    if (this.savedSalons.length !== beforeCount) {
      hasChanges = true;
    }

    // 2. Ajouter ou mettre à jour les duels actifs (PENDING ou ACCEPTED)
    for (const d of activeDuels) {
      if (!d.roomCode && !d.roomId && !d.id) continue;

      const codeNorm = (d.roomCode || '').trim().toLowerCase();
      const idNorm = (d.roomId || '').trim();

      const existingIdx = this.savedSalons.findIndex(
        (s) =>
          (d.id && s.duelChallengeId === d.id) ||
          (idNorm && s.id === idNorm) ||
          (codeNorm && s.code && s.code.toLowerCase() === codeNorm)
      );

      const isHost = d.challengerUserId === this.activeUserId;
      const entry: SavedPrivateSalon = {
        id: idNorm || d.id,
        code: d.roomCode || d.roomId || '',
        pinCode: d.roomPin,
        title: d.title || 'Duel 1v1',
        targetDistance: d.targetDistance || 2000,
        isHost,
        savedAt: d.createdAt || new Date().toISOString(),
        startMode: 'scheduled',
        scheduledStartTime: d.slotStart ? String(d.slotStart) : undefined,
        isDuel1v1: true,
        duelChallengeId: d.id,
        duelStatus: d.status,
        challengerUserId: d.challengerUserId,
        challengerName: d.challengerName,
        challengerLogin: d.challengerLogin,
        challengedUserId: d.challengedUserId,
        challengedName: d.challengedName,
        challengedLogin: d.challengedLogin,
        opponentEmail: d.challengedEmail
      };

      if (existingIdx >= 0) {
        this.savedSalons[existingIdx] = {
          ...this.savedSalons[existingIdx],
          ...entry,
          isHost: this.savedSalons[existingIdx].isHost || isHost
        };
        hasChanges = true;
      } else {
        this.savedSalons = [entry, ...this.savedSalons].slice(0, 15);
        hasChanges = true;
      }
    }

    if (hasChanges) {
      this.persistSavedSalons();
    }
  }

  respondToDuel(challenge: DuelChallenge, action: 'accept' | 'refuse'): void {
    if (!challenge?.id || !this.activeUserId || this.duelActionBusyId) return;
    this.duelActionBusyId = challenge.id;
    this.duelManageError = '';
    this.duelManageMessage = '';

    this.rowerService.respondToDuelChallenge(challenge.id, this.activeUserId, action).subscribe({
      next: (res) => {
        this.duelActionBusyId = '';
        this.duelManageMessage = res?.message || (action === 'accept' ? this.i18n.t('PRIV_DUEL_ACCEPTED_MSG') : this.i18n.t('PRIV_DUEL_REFUSED_MSG'));
        if (this.activeRoom) {
          if (this.activeRoom.duelChallenge && this.activeRoom.duelChallenge.id === challenge.id) {
            this.activeRoom.duelChallenge.status = res.challenge?.status || (action === 'accept' ? 'ACCEPTED' : 'REFUSED');
          }
          if ((this.activeRoom.race as any)?.duelChallenge && (this.activeRoom.race as any).duelChallenge.id === challenge.id) {
            (this.activeRoom.race as any).duelChallenge.status = res.challenge?.status || (action === 'accept' ? 'ACCEPTED' : 'REFUSED');
          }
        }
        this.refreshMyDuels();
        this.refreshMyRooms();
        const duelCode = res?.challenge?.roomCode || challenge.roomCode;
        if (action === 'accept' && duelCode) {
          this.rowerService.getPrivateRace(duelCode).subscribe({
            next: (room) => {
              this.rememberSalon(room, false);
              this.refreshMyRooms();
            }
          });
        }
        if (action === 'refuse') {
          this.removeSavedDuelSalonLocal({
            challengeId: challenge.id,
            roomId: challenge.roomId,
            roomCode: challenge.roomCode
          });
          if (this.activeRoom) {
            setTimeout(() => {
              this.leaveToPublicRace();
            }, 1500);
          }
        }
        this.cdr.markForCheck();
      },
      error: (err) => {
        this.duelActionBusyId = '';
        this.duelManageError = err?.error?.message || err?.error?.error || this.i18n.t('PRIV_ERR_DUEL_RESPOND');
        this.cdr.markForCheck();
      }
    });
  }

  cancelDuel(challenge: DuelChallenge): void {
    if (!challenge?.id || !this.activeUserId || this.duelActionBusyId) return;
    this.duelActionBusyId = challenge.id;
    this.duelManageError = '';
    this.duelManageMessage = '';

    this.rowerService.cancelDuelChallenge(challenge.id, this.activeUserId).subscribe({
      next: (res) => {
        this.duelActionBusyId = '';
        this.duelManageMessage = res?.message || this.i18n.t('PRIV_DUEL_CANCELLED_FREE');
        this.removeSavedDuelSalonLocal({
          challengeId: challenge.id,
          roomId: challenge.roomId,
          roomCode: challenge.roomCode
        });
        if (
          this.activeRoom &&
          ((challenge.roomId && this.activeRoom.race?.id === challenge.roomId) ||
            (challenge.roomCode && this.activeRoomCode.toLowerCase() === challenge.roomCode.toLowerCase()))
        ) {
          this.roomClosedOrLeft.emit({ closedOnServer: true, raceId: challenge.roomId });
        }
        this.refreshMyDuels();
        this.refreshMyRooms();
        this.cdr.markForCheck();
      },
      error: (err) => {
        this.duelActionBusyId = '';
        this.duelManageError = err?.error?.message || err?.error?.error || 'Impossible d\'annuler ce duel.';
        this.cdr.markForCheck();
      }
    });
  }

  deleteDuel(challenge: DuelChallenge): void {
    if (!challenge?.id || !this.activeUserId || this.duelActionBusyId) return;
    this.duelActionBusyId = challenge.id;
    this.duelManageError = '';
    this.duelManageMessage = '';

    this.rowerService.deleteDuelChallenge(challenge.id, this.activeUserId).subscribe({
      next: (res) => {
        this.duelActionBusyId = '';
        this.duelManageMessage = res?.message || this.i18n.t('PRIV_DUEL_DELETED_OK');
        this.removeSavedDuelSalonLocal({
          challengeId: challenge.id,
          roomId: challenge.roomId,
          roomCode: challenge.roomCode
        });
        this.refreshMyDuels();
        this.refreshMyRooms();
        this.cdr.markForCheck();
      },
      error: (err) => {
        this.duelActionBusyId = '';
        this.duelManageError = err?.error?.message || err?.error?.error || 'Impossible de supprimer ce duel.';
        this.cdr.markForCheck();
      }
    });
  }

  resendDuelInvite(challenge: DuelChallenge): void {
    if (!challenge?.id || !this.activeUserId || this.resendingDuelInviteId) return;
    this.resendingDuelInviteId = challenge.id;
    this.duelManageError = '';
    this.duelManageMessage = '';

    this.rowerService.resendDuelInvite(challenge.id, this.activeUserId).subscribe({
      next: (res) => {
        this.resendingDuelInviteId = '';
        if (res?.success) {
          this.showFeedback(this.i18n.t('PRIV_DUEL_INVITE_RESENT'));
          this.duelManageMessage = res.message || this.i18n.t('PRIV_DUEL_INVITE_RESENT');
        } else {
          this.duelManageError = res?.message || 'Impossible de relancer l\'invitation.';
        }
        this.cdr.markForCheck();
      },
      error: (err) => {
        this.resendingDuelInviteId = '';
        this.duelManageError = err?.error?.message || err?.error?.error || 'Impossible de relancer l\'invitation.';
        this.cdr.markForCheck();
      }
    });
  }

  isDuelWithin24h(slotStart: string): boolean {
    const startMs = new Date(slotStart).getTime();
    if (!Number.isFinite(startMs)) return false;
    return startMs - Date.now() <= 24 * 60 * 60 * 1000;
  }

  getDuelStatusLabel(status: string): string {
    switch (status) {
      case 'PENDING': return this.i18n.t('PRIV_DUEL_STATUS_PENDING_72H');
      case 'ACCEPTED': return this.i18n.t('PRIV_DUEL_STATUS_ACCEPTED_LOCKED');
      case 'REFUSED': return this.i18n.t('PRIV_DUEL_STATUS_DECLINED');
      case 'CANCELLED': return this.i18n.t('PRIV_DUEL_STATUS_CANCELLED');
      case 'EXPIRED': return this.i18n.t('PRIV_DUEL_STATUS_EXPIRED_72H');
      case 'FORFEIT': return this.i18n.t('PRIV_DUEL_STATUS_FORFEIT');
      case 'COMPLETED': return this.i18n.t('PRIV_DUEL_STATUS_COMPLETED');
      default: return status;
    }
  }

  async copyDuelSalonUrl(challenge: DuelChallenge, event: Event): Promise<void> {
    event.stopPropagation();
    const code = challenge.roomCode || challenge.roomId;
    if (!code) return;
    const origin = typeof window !== 'undefined' ? window.location.origin : '';
    const url = buildShareableRoomUrl(origin, code);
    await this.copyText(url);
  }

  removeOrCancelDuel(challenge: DuelChallenge, isReceived = false): void {
    if (!challenge) return;
    if (challenge.status === 'PENDING' && isReceived) {
      this.respondToDuel(challenge, 'refuse');
    } else if (challenge.status === 'PENDING' || challenge.status === 'ACCEPTED') {
      this.cancelDuel(challenge);
    } else {
      this.deleteDuel(challenge);
    }
  }

  openDuelSalon(challenge: DuelChallenge): void {
    const code = challenge.roomCode || challenge.roomId;
    if (!code) return;
    this.isActionBusy = true;
    this.rowerService.openRoom(code, this.activeUserId, this.activeUserName).subscribe({
      next: (joinRes) => {
        const assignedLane = joinRes?.lane ?? 0;
        this.rowerService.getPrivateRace(code).subscribe({
          next: (room) => {
            this.isActionBusy = false;
            (room as any).lane = assignedLane;
            this.rememberSalon(room, challenge.challengerUserId === this.activeUserId);
            this.roomSelected.emit({ payload: room, pushUrl: false, isPreview: true });
            this.closeModal();
            this.cdr.markForCheck();
          },
          error: (err) => {
            this.isActionBusy = false;
            this.duelManageError = err?.error?.message || err?.error?.error || this.i18n.t('PRIV_ERR_DUEL_ROOM_CLOSED');
            this.cdr.markForCheck();
          }
        });
      },
      error: (err) => {
        if (err?.status === 401 || err?.status === 403) {
          this.isActionBusy = false;
          this.duelManageError = this.i18n.translateError(err);
          this.cdr.markForCheck();
          return;
        }
        this.rowerService.getPrivateRace(code).subscribe({
          next: (room) => {
            this.isActionBusy = false;
            (room as any).lane = 0;
            this.rememberSalon(room, challenge.challengerUserId === this.activeUserId);
            this.roomSelected.emit({ payload: room, pushUrl: false, isPreview: true });
            this.closeModal();
            this.cdr.markForCheck();
          },
          error: (getErr) => {
            this.isActionBusy = false;
            this.duelManageError = this.i18n.translateError(getErr) || this.i18n.t('PRIV_ERR_DUEL_ROOM_CLOSED');
            this.cdr.markForCheck();
          }
        });
      }
    });
  }
}

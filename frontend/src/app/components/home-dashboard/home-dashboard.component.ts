import { Component, Input, Output, EventEmitter, ViewEncapsulation, OnInit, OnChanges, OnDestroy, SimpleChanges } from '@angular/core';
import { CommonModule } from '@angular/common';
import { FormsModule } from '@angular/forms';
import { Subscription } from 'rxjs';
import { I18nService } from '../../services/i18n.service';
import { FriendsService } from '../../services/friends.service';
import { SocketService, LiveRacerMetric } from '../../services/socket.service';
import { NextRaceInfo, PastRaceResult } from '../../models/rower-data.model';
import { UserProfile, UserLastRaceSummary, KayakCustomization, RegattaPreferences } from '../../models/user.model';
import { FriendsLeaderboardEntry, FriendsLeaderboardSort } from '../../models/friends.model';
import { LeagueInfo, getLeagueByPoints } from '../../utils/league.util';
import { RegattaCanvasComponent } from '../regatta-canvas/regatta-canvas.component';
import { PrivateModalTab } from '../../models/private-room.model';
import {
  formatRaceDateTime,
  isPodiumFinisher,
  getPodiumRankIcon,
  formatPodiumSummary,
  RaceHistoryPodiumEntry
} from '../../utils/race-history.util';

@Component({
  selector: 'app-home-dashboard',
  standalone: true,
  imports: [CommonModule, FormsModule, RegattaCanvasComponent],
  templateUrl: './home-dashboard.component.html',
  encapsulation: ViewEncapsulation.None
})
export class HomeDashboardComponent implements OnInit, OnChanges, OnDestroy {
  @Input() isMobileFullscreenOnly = false;
  @Input() isSmartphone = false;
  @Input() isIdentified = false;
  @Input() isRegisteredUser = false;
  @Input() isSubscriber = false;
  @Input() isUserAdmin = false;
  @Input() hasActivePrivateRoom = false;
  @Input() isPrivateRoomCompleted = false;
  @Input() currentUser!: UserProfile;
  @Input() currentUserLeague!: LeagueInfo;
  @Input() lastRaceSummary!: UserLastRaceSummary;
  @Input() generalUserRank = 1;
  @Input() isPaired = false;
  @Input() isWatchConfirmed = false;
  @Input() isRaceActive = false;
  @Input() isPreStartCountdown = false;
  @Input() nextRaceInfo: NextRaceInfo | null = null;
  @Input() activeRacersCount = 0;
  @Input() formattedPreRaceCountdown = '0m 00s';
  @Input() isFullscreen = false;
  @Input() canUseVirtualRower = false;
  @Input() isVirtualRowerActive = false;
  @Input() canStartOrStopRace = false;
  @Input() canStartRace = false;
  @Input() isGeneratingPairingCode = false;
  @Input() pairingCode = '';
  @Input() formattedPairingCountdown = '05:00';
  @Input() pairingSuccessMessage = '';
  @Input() pairingErrorMessage = '';
  @Input() canManualSelectPublicKayak = false;
  @Input() selectablePublicKayaks: { userId: string; name: string; userName: string; lane: number; dist: number; netDistance: number; lastPower: number }[] = [];
  @Input() claimedRacerUserId = '';
  @Input() liveMetricsList: LiveRacerMetric[] = [];
  @Input() formattedGameRemaining = '55m 00s';
  @Input() topThreeLiveRacers: { rank: number; name: string; dist: number }[] = [];
  @Input() activeUserId = '';
  @Input() currentKayakCustomization!: KayakCustomization;
  @Input() regattaPreferences?: RegattaPreferences;
  @Input() raceElapsedTimeSeconds = 0;
  @Input() generalLeaderboard: UserProfile[] = [];
  @Input() filteredGeneralLeaderboard: UserProfile[] = [];
  @Input() availableLeaderboardCountries: string[] = [];
  @Input() raceHistory: PastRaceResult[] = [];
  @Input() lastHomeRefreshAt: Date | null = null;
  @Input() leaderboardCountryFilter = 'all';
  @Input() leaderboardGenderFilter = 'all';
  @Input() leaderboardAgeCategoryFilter = 'all';

  @Output() scrollToNextRaceRequest = new EventEmitter<void>();
  @Output() scrollToGarminPairingRequest = new EventEmitter<void>();
  @Output() siteViewChange = new EventEmitter<'home' | 'regatta' | 'cockpit'>();
  @Output() openPrivateModalRequest = new EventEmitter<PrivateModalTab | undefined>();
  @Output() generateGarminPairingCodeRequest = new EventEmitter<void>();
  @Output() openWatchGuidanceRequest = new EventEmitter<void>();
  @Output() toggleFullscreenRequest = new EventEmitter<void>();
  @Output() editGuestPseudoRequest = new EventEmitter<void>();
  @Output() toggleVirtualRowerRequest = new EventEmitter<void>();
  @Output() startActivePrivateRaceRequest = new EventEmitter<void>();
  @Output() stopActiveRaceRequest = new EventEmitter<void>();
  @Output() selectPublicKayak = new EventEmitter<string>();
  @Output() spectatorSelect = new EventEmitter<string>();
  @Output() kayakClaimed = new EventEmitter<string>();
  @Output() openStandingsModalRequest = new EventEmitter<'leagues' | 'general' | 'duels' | 'rules' | undefined>();
  @Output() openHistoryModalRequest = new EventEmitter<void>();
  @Output() openRaceLeaderboardRequest = new EventEmitter<string>();
  @Output() leaderboardCountryFilterChange = new EventEmitter<string>();
  @Output() leaderboardGenderFilterChange = new EventEmitter<string>();
  @Output() leaderboardAgeCategoryFilterChange = new EventEmitter<string>();
  @Output() applyLeaderboardFiltersRequest = new EventEmitter<void>();
  @Output() resetLeaderboardFiltersRequest = new EventEmitter<void>();
  @Output() challengePlayerRequest = new EventEmitter<string>();

  standingsPanelTab: 'general' | 'friends' = 'general';
  friendsCount = 0;
  friendsLeaderboard: FriendsLeaderboardEntry[] = [];
  friendsSortBy: FriendsLeaderboardSort = 'points';
  isLoadingFriendsLeaderboard = false;
  private friendsEventSub?: Subscription;

  constructor(
    public i18n: I18nService,
    private friendsService: FriendsService,
    private socketService: SocketService
  ) {}

  get isFrLang(): boolean {
    return (this.i18n.getCurrentLang() || 'fr').toLowerCase().startsWith('fr');
  }

  get canShowFriendsStandingsTab(): boolean {
    return this.isIdentified && this.friendsCount > 0;
  }

  ngOnInit(): void {
    this.friendsEventSub = this.socketService.friendsEvent$.subscribe((evt) => {
      if (!this.isIdentified) return;
      if (evt.eventType === 'accepted' || evt.eventType === 'removed') {
        this.refreshFriendsState();
      }
    });
    if (this.isIdentified) {
      this.refreshFriendsState();
    }
  }

  ngOnChanges(changes: SimpleChanges): void {
    if (changes['isIdentified'] || changes['activeUserId']) {
      if (!this.isIdentified) {
        this.resetFriendsState();
      } else {
        this.refreshFriendsState();
      }
    }
  }

  ngOnDestroy(): void {
    this.friendsEventSub?.unsubscribe();
  }

  private resetFriendsState(): void {
    this.friendsCount = 0;
    this.friendsLeaderboard = [];
    this.isLoadingFriendsLeaderboard = false;
    this.standingsPanelTab = 'general';
  }

  refreshFriendsState(): void {
    if (!this.isIdentified) {
      this.resetFriendsState();
      return;
    }
    this.friendsService.getFriends().subscribe({
      next: (res) => {
        if (!this.isIdentified) {
          this.resetFriendsState();
          return;
        }
        this.friendsCount = res?.friends?.length ?? 0;
        if (this.friendsCount === 0) {
          this.friendsLeaderboard = [];
          if (this.standingsPanelTab === 'friends') {
            this.standingsPanelTab = 'general';
          }
        } else if (this.standingsPanelTab === 'friends') {
          this.loadFriendsLeaderboard(this.friendsSortBy);
        }
      },
      error: () => {
        this.friendsCount = 0;
        this.friendsLeaderboard = [];
        if (this.standingsPanelTab === 'friends') {
          this.standingsPanelTab = 'general';
        }
      }
    });
  }

  selectStandingsPanelTab(tab: 'general' | 'friends'): void {
    if (tab === 'friends') {
      if (!this.canShowFriendsStandingsTab) {
        this.standingsPanelTab = 'general';
        return;
      }
      this.standingsPanelTab = 'friends';
      this.loadFriendsLeaderboard(this.friendsSortBy);
      return;
    }
    this.standingsPanelTab = 'general';
  }

  loadFriendsLeaderboard(sortBy: FriendsLeaderboardSort = 'points'): void {
    this.friendsSortBy = sortBy;
    if (!this.isIdentified) {
      this.resetFriendsState();
      return;
    }
    this.isLoadingFriendsLeaderboard = true;
    this.friendsService.getLeaderboard(sortBy).subscribe({
      next: (res) => {
        this.friendsLeaderboard = res?.entries || [];
        this.isLoadingFriendsLeaderboard = false;
      },
      error: () => {
        this.friendsLeaderboard = [];
        this.isLoadingFriendsLeaderboard = false;
      }
    });
  }

  getLeagueTierLabel(tier?: string): string {
    const clean = (tier || 'BRONZE').toUpperCase();
    if (clean === 'GOLD') return this.isFrLang ? 'Or' : 'Gold';
    if (clean === 'SILVER') return this.isFrLang ? 'Argent' : 'Silver';
    return 'Bronze';
  }

  scrollToNextRace(): void {
    this.scrollToNextRaceRequest.emit();
  }

  scrollToGarminPairing(): void {
    this.scrollToGarminPairingRequest.emit();
  }

  setSiteView(view: 'home' | 'regatta' | 'cockpit'): void {
    this.siteViewChange.emit(view);
  }

  generateGarminPairingCode(): void {
    this.generateGarminPairingCodeRequest.emit();
  }

  openStandingsModal(tab?: 'leagues' | 'general' | 'duels' | 'rules'): void {
    this.openStandingsModalRequest.emit(tab);
  }

  openHistoryModal(): void {
    this.openHistoryModalRequest.emit();
  }

  getLeagueBadge(points?: number): string {
    return getLeagueByPoints(points || 0).badge;
  }

  getLeagueName(points?: number): string {
    return getLeagueByPoints(points || 0).name;
  }

  getCountryFlag(country?: string): string {
    if (!country) return '🌐';
    const clean = country.trim().toLowerCase();
    const map: Record<string, string> = {
      france: '🇫🇷',
      suisse: '🇨🇭',
      switzerland: '🇨🇭',
      belgique: '🇧🇪',
      belgium: '🇧🇪',
      canada: '🇨🇦',
      'royaume-uni': '🇬🇧',
      'united kingdom': '🇬🇧',
      uk: '🇬🇧',
      gb: '🇬🇧',
      'états-unis': '🇺🇸',
      'etats-unis': '🇺🇸',
      'united states': '🇺🇸',
      usa: '🇺🇸',
      allemagne: '🇩🇪',
      germany: '🇩🇪',
      espagne: '🇪🇸',
      spain: '🇪🇸',
      italie: '🇮🇹',
      italy: '🇮🇹',
      'pays-bas': '🇳🇱',
      netherlands: '🇳🇱',
      portugal: '🇵🇹',
      australie: '🇦🇺',
      australia: '🇦🇺',
      'nouvelle-zélande': '🇳🇿',
      'new zealand': '🇳🇿',
      irlande: '🇮🇪',
      ireland: '🇮🇪',
      maroc: '🇲🇦',
      tunisie: '🇹🇳',
      algérie: '🇩🇿',
      japon: '🇯🇵',
      japan: '🇯🇵',
      brésil: '🇧🇷',
      brazil: '🇧🇷'
    };
    return map[clean] || '🌐';
  }

  getAgeCategoryLabel(birthYear?: number): string {
    if (!birthYear) return '--';
    const age = new Date().getFullYear() - birthYear;
    const yearsUnit = this.i18n.t('STANDINGS_YEARS_SUFFIX');
    if (age < 19) return `U19 (${age} ${yearsUnit})`;
    if (age <= 29) return `Senior (${age} ${yearsUnit})`;
    if (age <= 39) return `Master A (${age} ${yearsUnit})`;
    if (age <= 49) return `Master B (${age} ${yearsUnit})`;
    if (age <= 59) return `Master C (${age} ${yearsUnit})`;
    return `Master D+ (${age} ${yearsUnit})`;
  }

  onCountryFilterChange(val: string): void {
    this.leaderboardCountryFilter = val;
    this.leaderboardCountryFilterChange.emit(val);
    this.applyLeaderboardFiltersRequest.emit();
  }

  onGenderFilterChange(val: string): void {
    this.leaderboardGenderFilter = val;
    this.leaderboardGenderFilterChange.emit(val);
    this.applyLeaderboardFiltersRequest.emit();
  }

  onAgeFilterChange(val: string): void {
    this.leaderboardAgeCategoryFilter = val;
    this.leaderboardAgeCategoryFilterChange.emit(val);
    this.applyLeaderboardFiltersRequest.emit();
  }

  formatHistoryDate(value?: string | number | Date | null): string {
    return formatRaceDateTime(value, this.i18n.getIntlLocale(), this.i18n.t('DATE_TIME_AT'));
  }

  isPodiumEntryFinisher(entry: RaceHistoryPodiumEntry, targetDistance?: number | string | null): boolean {
    return isPodiumFinisher(entry, targetDistance);
  }

  getPodiumIcon(entry: RaceHistoryPodiumEntry, targetDistance: number | string | null | undefined, index: number): string {
    return getPodiumRankIcon(entry, targetDistance, index);
  }

  getPodiumSummary(entry: RaceHistoryPodiumEntry, targetDistance?: number | string | null): string {
    return formatPodiumSummary(entry, targetDistance, {
      abandoned: this.i18n.t('HIST_ABANDONED'),
      notFinished: this.i18n.t('HIST_NOT_FINISHED')
    });
  }
}

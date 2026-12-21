import { Component, Input, Output, EventEmitter, ViewEncapsulation, OnChanges, SimpleChanges } from '@angular/core';
import { CommonModule } from '@angular/common';
import { FormsModule } from '@angular/forms';
import { I18nService } from '../../../services/i18n.service';
import { UserProfile, LeagueTier, LeagueStandingItem, DuelLeaderboardItem } from '../../../models/user.model';
import { getLeagueByPoints } from '../../../utils/league.util';
import { FriendsService } from '../../../services/friends.service';
import { FriendRelationState, FriendsLeaderboardEntry, FriendsLeaderboardSort } from '../../../models/friends.model';

export type StandingsTab = 'leagues' | 'general' | 'duels' | 'friends' | 'rules';

@Component({
  selector: 'app-standings-modal',
  standalone: true,
  imports: [CommonModule, FormsModule],
  templateUrl: './standings-modal.component.html',
  encapsulation: ViewEncapsulation.None
})
export class StandingsModalComponent implements OnChanges {
  @Input() isStandingsOpen = false;
  @Input() standingsActiveTab: StandingsTab = 'leagues';
  @Input() isIdentified = false;
  @Input() selectedLeagueTier: LeagueTier = 'BRONZE';
  @Input() activeGeneralLeague: LeagueTier = 'GOLD';
  @Input() leagueTotalActive = 0;
  @Input() isLoadingLeagueStandings = false;
  @Input() leagueStandings: LeagueStandingItem[] = [];
  @Input() currentUser!: UserProfile;
  @Input() activeUserId = '';
  @Input() leaderboardCountryFilter = 'all';
  @Input() leaderboardGenderFilter = 'all';
  @Input() leaderboardAgeCategoryFilter = 'all';
  @Input() availableLeaderboardCountries: string[] = [];
  @Input() filteredGeneralLeaderboard: UserProfile[] = [];
  @Input() duelLeaderboard: DuelLeaderboardItem[] = [];
  @Input() isLoadingDuelLeaderboard = false;
  @Input() duelLeagueFilter = 'all';
  @Input() duelCountryFilter = 'all';
  @Input() duelGenderFilter = 'all';
  @Input() duelCategoryFilter = 'all';
  @Input() duelExactAgeFilter = '';

  @Output() closeStandingsModalRequest = new EventEmitter<void>();
  @Output() standingsActiveTabChange = new EventEmitter<StandingsTab>();
  @Output() loadLeagueStandingsRequest = new EventEmitter<LeagueTier>();
  @Output() loadGeneralLeaderboardRequest = new EventEmitter<void>();
  @Output() leaderboardCountryFilterChange = new EventEmitter<string>();
  @Output() leaderboardGenderFilterChange = new EventEmitter<string>();
  @Output() leaderboardAgeCategoryFilterChange = new EventEmitter<string>();
  @Output() applyLeaderboardFiltersRequest = new EventEmitter<void>();
  @Output() resetLeaderboardFiltersRequest = new EventEmitter<void>();
  @Output() loadDuelLeaderboardRequest = new EventEmitter<void>();
  @Output() duelLeagueFilterChange = new EventEmitter<string>();
  @Output() duelCountryFilterChange = new EventEmitter<string>();
  @Output() duelGenderFilterChange = new EventEmitter<string>();
  @Output() duelCategoryFilterChange = new EventEmitter<string>();
  @Output() duelExactAgeFilterChange = new EventEmitter<string>();
  @Output() resetDuelLeaderboardFiltersRequest = new EventEmitter<void>();
  @Output() challengePlayerRequest = new EventEmitter<string>();

  friendsLeaderboard: FriendsLeaderboardEntry[] = [];
  isLoadingFriendsLeaderboard = false;
  friendsSortBy: FriendsLeaderboardSort = 'points';
  friendStatuses: Record<string, { status: FriendRelationState; requestId?: string; allowFriendRequests: boolean; busy?: boolean }> = {};

  constructor(
    public i18n: I18nService,
    private friendsService: FriendsService
  ) {}

  ngOnChanges(changes: SimpleChanges): void {
    if (
      this.isStandingsOpen &&
      this.isIdentified &&
      (changes['isStandingsOpen'] ||
        changes['isIdentified'] ||
        changes['leagueStandings'] ||
        changes['filteredGeneralLeaderboard'] ||
        changes['duelLeaderboard'])
    ) {
      this.refreshFriendStatuses();
    }
  }

  private refreshFriendStatuses(): void {
    const idSet = new Set<string>();
    for (const e of this.leagueStandings || []) {
      if (e?.user_id) idSet.add(String(e.user_id));
    }
    for (const p of this.filteredGeneralLeaderboard || []) {
      if (p?.id) idSet.add(String(p.id));
    }
    for (const d of this.duelLeaderboard || []) {
      if (d?.id) idSet.add(String(d.id));
    }
    const ids = Array.from(idSet).slice(0, 100);
    if (ids.length === 0) return;

    this.friendsService.getStatuses(ids).subscribe({
      next: (res) => {
        const nextMap: Record<string, { status: FriendRelationState; requestId?: string; allowFriendRequests: boolean; busy?: boolean }> = { ...this.friendStatuses };
        for (const item of res.statuses || []) {
          nextMap[item.userId] = {
            status: item.status,
            requestId: item.requestId,
            allowFriendRequests: item.allowFriendRequests !== false,
            busy: false
          };
        }
        this.friendStatuses = nextMap;
      },
      error: () => {}
    });
  }

  getFriendState(userId?: string): FriendRelationState {
    if (!userId) return 'self';
    const uid = String(userId);
    const myId = String(this.activeUserId || this.currentUser?.id || '').toLowerCase();
    const myLogin = String(this.currentUser?.login || '').toLowerCase();
    if ((myId && uid.toLowerCase() === myId) || (myLogin && uid.toLowerCase() === myLogin)) {
      return 'self';
    }
    return this.friendStatuses[uid]?.status || 'none';
  }

  allowsFriendRequests(userId?: string, explicitFlag?: boolean): boolean {
    if (!userId) return false;
    const info = this.friendStatuses[String(userId)];
    if (info && typeof info.allowFriendRequests === 'boolean') {
      return info.allowFriendRequests;
    }
    return explicitFlag !== false;
  }

  isFriendActionBusy(userId?: string): boolean {
    return Boolean(userId && this.friendStatuses[String(userId)]?.busy);
  }

  sendFriendInvite(userId?: string): void {
    const uid = String(userId || '').trim();
    if (!uid || this.isFriendActionBusy(uid)) return;
    this.friendStatuses[uid] = {
      ...(this.friendStatuses[uid] || { status: 'none', allowFriendRequests: true }),
      busy: true
    };
    this.friendsService.sendRequest(uid).subscribe({
      next: (res) => {
        this.friendStatuses[uid] = {
          status: res.autoAccepted ? 'accepted' : 'pending_sent',
          requestId: res.friendship?.id,
          allowFriendRequests: true,
          busy: false
        };
      },
      error: (err) => {
        const disabled = err?.status === 403 || err?.error?.code === 'FRIEND_REQUESTS_DISABLED';
        this.friendStatuses[uid] = {
          ...(this.friendStatuses[uid] || { status: 'none', allowFriendRequests: !disabled }),
          ...(disabled ? { allowFriendRequests: false } : {}),
          busy: false
        };
      }
    });
  }

  acceptFriendInvite(userId?: string): void {
    const uid = String(userId || '').trim();
    const requestId = this.friendStatuses[uid]?.requestId;
    if (!uid || !requestId || this.isFriendActionBusy(uid)) return;
    this.friendStatuses[uid] = { ...this.friendStatuses[uid], busy: true };
    this.friendsService.acceptRequest(requestId).subscribe({
      next: () => {
        this.friendStatuses[uid] = { ...this.friendStatuses[uid], status: 'accepted', busy: false };
      },
      error: () => {
        this.friendStatuses[uid] = { ...this.friendStatuses[uid], busy: false };
      }
    });
  }

  get isFrLang(): boolean {
    return (this.i18n.getCurrentLang() || 'fr').toLowerCase().startsWith('fr');
  }

  openFriendsTab(): void {
    this.standingsActiveTab = 'friends';
    this.standingsActiveTabChange.emit('friends');
    this.loadFriendsLeaderboard();
  }

  loadFriendsLeaderboard(sortBy?: FriendsLeaderboardSort): void {
    if (sortBy) this.friendsSortBy = sortBy;
    if (!this.isIdentified) {
      this.friendsLeaderboard = [];
      return;
    }
    this.isLoadingFriendsLeaderboard = true;
    this.friendsService.getLeaderboard(this.friendsSortBy).subscribe({
      next: (res) => {
        this.friendsLeaderboard = res.entries || [];
        this.isLoadingFriendsLeaderboard = false;
      },
      error: () => {
        this.isLoadingFriendsLeaderboard = false;
      }
    });
  }

  getLeagueBadge(points?: number): string {
    return getLeagueByPoints(points || 0).badge;
  }

  getLeagueTierLabel(tier?: string): string {
    const clean = String(tier || 'BRONZE').toUpperCase();
    if (clean === 'GOLD') return this.i18n.t('LEAGUE_GOLD_LABEL');
    if (clean === 'SILVER') return this.i18n.t('LEAGUE_SILVER_LABEL');
    return this.i18n.t('LEAGUE_BRONZE_LABEL');
  }

  getLeagueName(points?: number): string {
    return this.getLeagueTierLabel(getLeagueByPoints(points || 0).tier);
  }

  formatPaceMs(paceMs: number | null): string {
    if (!paceMs || paceMs <= 0) return '-';
    const totalSec = Math.round(paceMs / 1000);
    const m = Math.floor(totalSec / 60);
    const s = totalSec % 60;
    return `${m}:${s.toString().padStart(2, '0')}`;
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
    const yrs = this.i18n.t('STANDINGS_YEARS_SUFFIX');
    if (age < 19) return `U19 (${age} ${yrs})`;
    if (age <= 29) return `Senior (${age} ${yrs})`;
    if (age <= 39) return `Master A (${age} ${yrs})`;
    if (age <= 49) return `Master B (${age} ${yrs})`;
    if (age <= 59) return `Master C (${age} ${yrs})`;
    return `Master D+ (${age} ${yrs})`;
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

  onDuelFilterChanged(): void {
    this.loadDuelLeaderboardRequest.emit();
  }

  getLeagueBadgeForTier(tier?: string): string {
    const clean = String(tier || 'BRONZE').toUpperCase();
    if (clean === 'GOLD') return '🥇';
    if (clean === 'SILVER') return '🥈';
    return '🥉';
  }

  get currentUserLeagueTier(): LeagueTier {
    return getLeagueByPoints(this.currentUser?.points || 0).tier;
  }

  getLeagueLabelFromTier(tier?: string): string {
    const clean = String(tier || 'BRONZE').toUpperCase();
    if (clean === 'GOLD') return this.i18n.t('LEAGUE_GOLD_SHORT');
    if (clean === 'SILVER') return this.i18n.t('LEAGUE_SILVER_SHORT');
    return this.i18n.t('LEAGUE_BRONZE_SHORT');
  }

  openRulesTab(): void {
    this.standingsActiveTab = 'rules';
    this.standingsActiveTabChange.emit('rules');
  }

  goToMyLeague(): void {
    const tier = this.currentUserLeagueTier;
    this.standingsActiveTab = 'leagues';
    this.standingsActiveTabChange.emit('leagues');
    this.loadLeagueStandingsRequest.emit(tier);
  }
}

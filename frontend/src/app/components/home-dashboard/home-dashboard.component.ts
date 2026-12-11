import { Component, Input, Output, EventEmitter, ViewEncapsulation, OnInit, AfterViewInit, ViewChild, ElementRef } from '@angular/core';
import { CommonModule } from '@angular/common';
import { FormsModule } from '@angular/forms';
import { I18nService } from '../../services/i18n.service';
import { LiveRacerMetric } from '../../services/socket.service';
import { NextRaceInfo, PastRaceResult } from '../../models/rower-data.model';
import { UserProfile, UserLastRaceSummary, KayakCustomization, RegattaPreferences } from '../../models/user.model';
import { LeagueInfo, getLeagueByPoints } from '../../utils/league.util';
import { RegattaCanvasComponent } from '../regatta-canvas/regatta-canvas.component';
import { PrivateModalTab } from '../private-room-manager/private-room-manager.component';

@Component({
  selector: 'app-home-dashboard',
  standalone: true,
  imports: [CommonModule, FormsModule, RegattaCanvasComponent],
  templateUrl: './home-dashboard.component.html',
  encapsulation: ViewEncapsulation.None
})
export class HomeDashboardComponent implements OnInit, AfterViewInit {
  private static readonly INTRO_VIDEO_DISMISSED_KEY = 'rowerrace_intro_video_dismissed';

  @ViewChild('introVideoRef') introVideoRef?: ElementRef<HTMLVideoElement>;
  @ViewChild('introBackdropVideoRef') introBackdropVideoRef?: ElementRef<HTMLVideoElement>;

  isIntroVideoDismissed = false;
  isIntroVideoMuted = true;
  hasIntroVideoEnded = false;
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
  @Output() openStandingsModalRequest = new EventEmitter<void>();
  @Output() openHistoryModalRequest = new EventEmitter<void>();
  @Output() openRaceLeaderboardRequest = new EventEmitter<string>();
  @Output() leaderboardCountryFilterChange = new EventEmitter<string>();
  @Output() leaderboardGenderFilterChange = new EventEmitter<string>();
  @Output() leaderboardAgeCategoryFilterChange = new EventEmitter<string>();
  @Output() applyLeaderboardFiltersRequest = new EventEmitter<void>();
  @Output() resetLeaderboardFiltersRequest = new EventEmitter<void>();
  @Output() challengePlayerRequest = new EventEmitter<string>();

  constructor(public i18n: I18nService) {}

  ngOnInit(): void {
    try {
      if (typeof window !== 'undefined' && window.localStorage) {
        this.isIntroVideoDismissed =
          window.localStorage.getItem(HomeDashboardComponent.INTRO_VIDEO_DISMISSED_KEY) === '1';
      }
    } catch {
      this.isIntroVideoDismissed = false;
    }
  }

  ngAfterViewInit(): void {
    if (!this.isIntroVideoDismissed) {
      this.startIntroVideo(false);
    }
  }

  private startIntroVideo(restart: boolean): void {
    const video = this.introVideoRef?.nativeElement;
    const backdrop = this.introBackdropVideoRef?.nativeElement;
    if (!video) return;
    video.muted = this.isIntroVideoMuted;
    if (restart) {
      video.currentTime = 0;
    }
    this.hasIntroVideoEnded = false;
    const playPromise = video.play();
    if (playPromise && typeof playPromise.catch === 'function') {
      playPromise.catch(() => {});
    }
    if (backdrop) {
      backdrop.muted = true;
      if (restart) {
        backdrop.currentTime = 0;
      }
      const backdropPlay = backdrop.play();
      if (backdropPlay && typeof backdropPlay.catch === 'function') {
        backdropPlay.catch(() => {});
      }
    }
  }

  toggleIntroVideoMute(): void {
    this.isIntroVideoMuted = !this.isIntroVideoMuted;
    const video = this.introVideoRef?.nativeElement;
    if (video) {
      video.muted = this.isIntroVideoMuted;
    }
  }

  replayIntroVideo(): void {
    this.startIntroVideo(true);
  }

  onIntroVideoEnded(): void {
    this.hasIntroVideoEnded = true;
  }

  dismissIntroVideo(): void {
    const video = this.introVideoRef?.nativeElement;
    if (video) {
      video.pause();
    }
    const backdrop = this.introBackdropVideoRef?.nativeElement;
    if (backdrop) {
      backdrop.pause();
    }
    this.isIntroVideoDismissed = true;
    try {
      if (typeof window !== 'undefined' && window.localStorage) {
        window.localStorage.setItem(HomeDashboardComponent.INTRO_VIDEO_DISMISSED_KEY, '1');
      }
    } catch {
      // Ignore storage errors (private mode / quota)
    }
  }

  reopenIntroVideo(): void {
    this.isIntroVideoDismissed = false;
    this.hasIntroVideoEnded = false;
    try {
      if (typeof window !== 'undefined' && window.localStorage) {
        window.localStorage.removeItem(HomeDashboardComponent.INTRO_VIDEO_DISMISSED_KEY);
      }
    } catch {
      // Ignore storage errors
    }
    setTimeout(() => this.startIntroVideo(true), 0);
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

  openStandingsModal(): void {
    this.openStandingsModalRequest.emit();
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
}

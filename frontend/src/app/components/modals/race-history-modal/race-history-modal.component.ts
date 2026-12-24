import { Component, Input, Output, EventEmitter, ViewEncapsulation, OnChanges, SimpleChanges } from '@angular/core';
import { CommonModule } from '@angular/common';
import { I18nService } from '../../../services/i18n.service';
import { FriendsService } from '../../../services/friends.service';
import { FriendRelationState } from '../../../models/friends.model';
import { PastRaceResult, PrivateRacePayload } from '../../../models/rower-data.model';
import {
  formatRaceDateTime,
  isPodiumFinisher,
  getPodiumRankIcon,
  formatPodiumSummary,
  RaceHistoryPodiumEntry
} from '../../../utils/race-history.util';

@Component({
  selector: 'app-race-history-modal',
  standalone: true,
  imports: [CommonModule],
  templateUrl: './race-history-modal.component.html',
  encapsulation: ViewEncapsulation.None
})
export class RaceHistoryModalComponent implements OnChanges {
  @Input() isHistoryOpen = false;
  @Input() raceHistory: PastRaceResult[] = [];
  @Input() isRaceLeaderboardModalOpen = false;
  @Input() selectedRaceInfo: any = null;
  @Input() isLoadingRaceLeaderboard = false;
  @Input() selectedRaceLeaderboard: any[] = [];
  @Input() activePrivateRoom: PrivateRacePayload | null = null;
  @Input() isIdentified = false;
  @Input() activeUserId = '';

  @Output() closeHistoryModalRequest = new EventEmitter<void>();
  @Output() openRaceLeaderboardRequest = new EventEmitter<string>();
  @Output() closeRaceLeaderboardModalRequest = new EventEmitter<void>();
  @Output() leaveCompletedPrivateRoomRequest = new EventEmitter<void>();
  @Output() saveGuestStatsRegisterRequest = new EventEmitter<void>();

  friendStatuses: Record<string, { status: FriendRelationState; requestId?: string; allowFriendRequests?: boolean; busy?: boolean }> = {};

  constructor(
    public i18n: I18nService,
    private friendsService: FriendsService
  ) {}

  get isFrLang(): boolean {
    return (this.i18n.getCurrentLang() || 'fr').toLowerCase().startsWith('fr');
  }

  ngOnChanges(changes: SimpleChanges): void {
    if (
      (changes['selectedRaceLeaderboard'] || changes['isRaceLeaderboardModalOpen'] || changes['isIdentified']) &&
      this.isIdentified &&
      this.isRaceLeaderboardModalOpen &&
      Array.isArray(this.selectedRaceLeaderboard) &&
      this.selectedRaceLeaderboard.length > 0
    ) {
      this.refreshFriendStatuses();
    }
  }

  private refreshFriendStatuses(): void {
    const ids = this.selectedRaceLeaderboard
      .filter((e) => e && !e.isBot && !e.isSimulated && e.userId)
      .map((e) => String(e.userId));
    if (ids.length === 0) return;

    this.friendsService.getStatuses(ids).subscribe({
      next: (res) => {
        const nextMap: Record<string, { status: FriendRelationState; requestId?: string; allowFriendRequests?: boolean }> = {};
        for (const item of res.statuses || []) {
          nextMap[item.userId] = {
            status: item.status,
            requestId: item.requestId,
            allowFriendRequests: item.allowFriendRequests !== false
          };
        }
        this.friendStatuses = nextMap;
      },
      error: () => {}
    });
  }

  allowsFriendRequests(entry: any): boolean {
    if (!entry || entry.isBot || !entry.userId) return false;
    const uid = String(entry.userId);
    const info = this.friendStatuses[uid];
    if (info && typeof info.allowFriendRequests === 'boolean') {
      return info.allowFriendRequests;
    }
    return true;
  }

  getFriendState(entry: any): FriendRelationState {
    if (!entry || entry.isBot || !entry.userId) return 'self';
    const uid = String(entry.userId);
    if (this.activeUserId && uid.toLowerCase() === this.activeUserId.toLowerCase()) {
      return 'self';
    }
    return this.friendStatuses[uid]?.status || 'none';
  }

  isFriendActionBusy(entry: any): boolean {
    return Boolean(entry?.userId && this.friendStatuses[String(entry.userId)]?.busy);
  }

  sendFriendInvite(entry: any): void {
    const uid = String(entry?.userId || '').trim();
    if (!uid || this.isFriendActionBusy(entry)) return;
    this.friendStatuses[uid] = { ...(this.friendStatuses[uid] || { status: 'none' }), busy: true };

    this.friendsService.sendRequest(uid).subscribe({
      next: (res) => {
        this.friendStatuses[uid] = {
          status: res.autoAccepted ? 'accepted' : 'pending_sent',
          requestId: res.friendship?.id,
          busy: false
        };
      },
      error: (err) => {
        const disabled = err?.status === 403 || err?.error?.code === 'FRIEND_REQUESTS_DISABLED';
        this.friendStatuses[uid] = {
          ...(this.friendStatuses[uid] || { status: 'none' }),
          ...(disabled ? { allowFriendRequests: false } : {}),
          busy: false
        };
      }
    });
  }

  acceptFriendInvite(entry: any): void {
    const uid = String(entry?.userId || '').trim();
    const requestId = this.friendStatuses[uid]?.requestId;
    if (!uid || !requestId || this.isFriendActionBusy(entry)) return;
    this.friendStatuses[uid] = { ...this.friendStatuses[uid], busy: true };

    this.friendsService.acceptRequest(requestId).subscribe({
      next: () => {
        this.friendStatuses[uid] = { status: 'accepted', requestId, busy: false };
      },
      error: () => {
        this.friendStatuses[uid] = { ...this.friendStatuses[uid], busy: false };
      }
    });
  }

  formatPace(val?: any): string {
    if (val === null || val === undefined || val === '') return '--:--';
    if (typeof val === 'string') {
      const trimmed = val.trim();
      if (!trimmed || trimmed === '--:--' || trimmed === '-' || trimmed === 'NaN:NaN' || trimmed === 'NaN') return '--:--';
      if (trimmed.includes(':') || trimmed.includes("'")) return trimmed;
      val = Number(trimmed);
    }
    const sec = Number(val);
    if (!Number.isFinite(sec) || sec <= 0) return '--:--';
    const mins = Math.floor(sec / 60);
    const secs = Math.floor(sec % 60);
    return `${mins}:${secs < 10 ? '0' : ''}${secs}`;
  }

  formatTime(val?: any): string {
    if (val === null || val === undefined || val === '') return '00:00';
    if (typeof val === 'string') {
      const trimmed = val.trim();
      if (!trimmed || trimmed === 'NaN' || trimmed === '--') return '00:00';
      if (trimmed.includes(':')) return trimmed;
      val = Number(trimmed);
    }
    const sec = Number(val);
    if (!Number.isFinite(sec) || sec <= 0) return '00:00';
    const mins = Math.floor(sec / 60);
    const secs = Math.floor(sec % 60);
    return `${mins}:${secs < 10 ? '0' : ''}${secs}`;
  }

  formatDist(val?: any): string {
    const n = Number(val);
    if (!Number.isFinite(n) || n < 0) return '0 m';
    return `${Math.round(n)} m`;
  }

  formatPoints(val?: any): string {
    const n = Number(val);
    if (!Number.isFinite(n) || n <= 0) return '—';
    return `+${Math.round(n)} pts`;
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

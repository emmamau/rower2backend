import {
  Component,
  EventEmitter,
  Input,
  OnChanges,
  OnDestroy,
  Output,
  SimpleChanges,
  ViewEncapsulation
} from '@angular/core';
import { CommonModule } from '@angular/common';
import { FormsModule } from '@angular/forms';
import { Subscription, Subject, of } from 'rxjs';
import { debounceTime, distinctUntilChanged, switchMap, catchError } from 'rxjs/operators';
import { FriendsService } from '../../../services/friends.service';
import { SocketService } from '../../../services/socket.service';
import { I18nService } from '../../../services/i18n.service';
import { FriendListEntry, FriendRequestEntry, FriendSearchResult } from '../../../models/friends.model';

export type FriendsModalTab = 'friends' | 'received' | 'sent';

@Component({
  selector: 'app-friends-modal',
  standalone: true,
  imports: [CommonModule, FormsModule],
  templateUrl: './friends-modal.component.html',
  styleUrls: ['./friends-modal.component.css'],
  encapsulation: ViewEncapsulation.None
})
export class FriendsModalComponent implements OnChanges, OnDestroy {
  @Input() isOpen = false;
  @Input() initialTab: FriendsModalTab = 'friends';
  @Input() isIdentified = false;

  @Output() closeRequest = new EventEmitter<void>();
  @Output() challengeFriendRequest = new EventEmitter<string>();
  @Output() pendingCountChanged = new EventEmitter<number>();

  activeTab: FriendsModalTab = 'friends';
  friends: FriendListEntry[] = [];
  receivedRequests: FriendRequestEntry[] = [];
  sentRequests: FriendRequestEntry[] = [];
  isLoading = false;
  searchQuery = '';
  searchResults: FriendSearchResult[] = [];
  isSearching = false;
  hasSearched = false;
  feedbackMessage = '';
  feedbackError = false;
  isSubmitting = false;

  private socketSub?: Subscription;
  private searchSub?: Subscription;
  private searchQuery$ = new Subject<string>();

  constructor(
    private friendsService: FriendsService,
    private socketService: SocketService,
    public i18n: I18nService
  ) {
    this.socketSub = this.socketService.friendsEvent$.subscribe(() => {
      if (this.isOpen && this.isIdentified) {
        this.loadAll();
        if (this.searchQuery.trim().length >= 2) {
          this.searchQuery$.next(this.searchQuery.trim());
        }
      }
    });

    this.searchSub = this.searchQuery$
      .pipe(
        debounceTime(300),
        distinctUntilChanged(),
        switchMap((query) => {
          const clean = query.trim();
          if (clean.length < 2) {
            this.isSearching = false;
            this.hasSearched = false;
            return of({ success: true, results: [] as FriendSearchResult[], users: [] as FriendSearchResult[] });
          }
          this.isSearching = true;
          this.hasSearched = false;
          return this.friendsService.searchUsers(clean).pipe(
            catchError(() => of({ success: false, results: [] as FriendSearchResult[], users: [] as FriendSearchResult[] }))
          );
        })
      )
      .subscribe((res) => {
        this.isSearching = false;
        this.hasSearched = this.searchQuery.trim().length >= 2;
        this.searchResults = res.results || res.users || [];
      });
  }

  ngOnChanges(changes: SimpleChanges): void {
    if (changes['initialTab'] && this.initialTab) {
      this.activeTab = this.initialTab;
    }
    if (changes['isOpen'] && this.isOpen) {
      this.activeTab = this.initialTab || 'friends';
      this.feedbackMessage = '';
      this.feedbackError = false;
      this.searchQuery = '';
      this.searchResults = [];
      this.isSearching = false;
      this.hasSearched = false;
      if (this.isIdentified) {
        this.loadAll();
      }
    }
  }

  ngOnDestroy(): void {
    this.socketSub?.unsubscribe();
    this.searchSub?.unsubscribe();
  }

  get isFr(): boolean {
    return (this.i18n.getCurrentLang() || 'fr').toLowerCase().startsWith('fr');
  }

  t(fr: string, en: string): string {
    return this.isFr ? fr : en;
  }

  loadAll(): void {
    this.isLoading = true;
    this.friendsService.getFriends().subscribe({
      next: (res) => {
        this.friends = res.friends || [];
        this.pendingCountChanged.emit(res.pendingReceivedCount ?? 0);
        this.isLoading = false;
      },
      error: () => {
        this.isLoading = false;
      }
    });

    this.friendsService.getRequests().subscribe({
      next: (res) => {
        this.receivedRequests = res.received || [];
        this.sentRequests = res.sent || [];
        this.pendingCountChanged.emit(res.pendingReceivedCount ?? 0);
      }
    });
  }

  onSearchInput(value: string): void {
    this.searchQuery = value;
    const clean = value.trim();
    if (clean.length < 2) {
      this.searchResults = [];
      this.isSearching = false;
      this.hasSearched = false;
    }
    this.searchQuery$.next(clean);
  }

  clearSearch(): void {
    this.searchQuery = '';
    this.searchResults = [];
    this.isSearching = false;
    this.hasSearched = false;
    this.searchQuery$.next('');
  }

  sendFriendRequestFromSearch(result: FriendSearchResult): void {
    if (!result || result.busy || !result.allowFriendRequests || result.relationshipStatus !== 'none') return;
    result.busy = true;
    this.feedbackMessage = '';
    this.feedbackError = false;

    this.friendsService.sendRequest(result.userId).subscribe({
      next: (res) => {
        result.busy = false;
        result.relationshipStatus = res.autoAccepted ? 'accepted' : 'pending_sent';
        result.requestId = res.friendship?.id;
        this.feedbackError = false;
        this.feedbackMessage = res.autoAccepted
          ? this.t('Demande réciproque : vous êtes maintenant amis !', 'Mutual request: you are now friends!')
          : this.t(`Demande envoyée à ${result.name}.`, `Friend request sent to ${result.name}.`);
        this.loadAll();
      },
      error: (err) => {
        result.busy = false;
        this.feedbackError = true;
        this.feedbackMessage = err?.error?.error || this.t('Impossible d\'envoyer la demande.', 'Could not send request.');
      }
    });
  }

  acceptRequestFromSearch(result: FriendSearchResult): void {
    if (!result || result.busy || !result.requestId) return;
    result.busy = true;
    this.friendsService.acceptRequest(result.requestId).subscribe({
      next: () => {
        result.busy = false;
        result.relationshipStatus = 'accepted';
        this.feedbackError = false;
        this.feedbackMessage = this.t(
          `${result.name} fait maintenant partie de vos amis.`,
          `${result.name} is now your friend.`
        );
        this.loadAll();
      },
      error: (err) => {
        result.busy = false;
        this.feedbackError = true;
        this.feedbackMessage = err?.error?.error || this.t('Erreur lors de l\'acceptation.', 'Error accepting request.');
      }
    });
  }

  acceptRequest(req: FriendRequestEntry): void {
    this.friendsService.acceptRequest(req.id).subscribe({
      next: () => {
        this.feedbackError = false;
        this.feedbackMessage = this.t(
          `${req.user.name} fait maintenant partie de vos amis.`,
          `${req.user.name} is now your friend.`
        );
        this.loadAll();
      },
      error: (err) => {
        this.feedbackError = true;
        this.feedbackMessage = err?.error?.error || this.t('Erreur lors de l\'acceptation.', 'Error accepting request.');
      }
    });
  }

  declineRequest(req: FriendRequestEntry): void {
    this.friendsService.declineRequest(req.id).subscribe({
      next: () => {
        this.loadAll();
      },
      error: (err) => {
        this.feedbackError = true;
        this.feedbackMessage = err?.error?.error || this.t('Erreur lors du refus.', 'Error declining request.');
      }
    });
  }

  removeFriend(friend: FriendListEntry): void {
    this.friendsService.removeFriend(friend.userId).subscribe({
      next: () => {
        this.feedbackError = false;
        this.feedbackMessage = this.t(
          `${friend.name} a été retiré de vos amis.`,
          `${friend.name} was removed from your friends.`
        );
        this.loadAll();
      },
      error: (err) => {
        this.feedbackError = true;
        this.feedbackMessage = err?.error?.error || this.t('Erreur lors de la suppression.', 'Error removing friend.');
      }
    });
  }

  challengeFriend(friend: FriendListEntry): void {
    const target = friend.login || friend.userId;
    this.closeRequest.emit();
    this.challengeFriendRequest.emit(target);
  }
}

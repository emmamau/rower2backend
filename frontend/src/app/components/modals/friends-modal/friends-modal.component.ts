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
import { Subscription } from 'rxjs';
import { FriendsService } from '../../../services/friends.service';
import { SocketService } from '../../../services/socket.service';
import { I18nService } from '../../../services/i18n.service';
import { FriendListEntry, FriendRequestEntry } from '../../../models/friends.model';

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
  addInput = '';
  feedbackMessage = '';
  feedbackError = false;
  isSubmitting = false;

  private socketSub?: Subscription;

  constructor(
    private friendsService: FriendsService,
    private socketService: SocketService,
    public i18n: I18nService
  ) {
    this.socketSub = this.socketService.friendsEvent$.subscribe(() => {
      if (this.isOpen && this.isIdentified) {
        this.loadAll();
      }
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
      if (this.isIdentified) {
        this.loadAll();
      }
    }
  }

  ngOnDestroy(): void {
    this.socketSub?.unsubscribe();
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

  sendFriendRequest(): void {
    const clean = this.addInput.trim();
    if (!clean || this.isSubmitting) return;
    this.isSubmitting = true;
    this.feedbackMessage = '';
    this.feedbackError = false;

    this.friendsService.sendRequest(clean).subscribe({
      next: (res) => {
        this.isSubmitting = false;
        this.addInput = '';
        this.feedbackError = false;
        this.feedbackMessage = res.autoAccepted
          ? this.t('Demande réciproque : vous êtes maintenant amis !', 'Mutual request: you are now friends!')
          : this.t('Invitation envoyée.', 'Friend request sent.');
        this.loadAll();
      },
      error: (err) => {
        this.isSubmitting = false;
        this.feedbackError = true;
        this.feedbackMessage = err?.error?.error || this.t('Impossible d\'envoyer la demande.', 'Could not send request.');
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

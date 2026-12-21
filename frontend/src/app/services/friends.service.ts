import { Injectable } from '@angular/core';
import { HttpClient, HttpHeaders, HttpParams } from '@angular/common/http';
import { BehaviorSubject, Observable, tap } from 'rxjs';
import { RowerService } from './rower.service';
import {
  FriendListEntry,
  FriendRequestEntry,
  FriendSearchResult,
  FriendsLeaderboardEntry,
  FriendsLeaderboardSort,
  FriendUserSummary,
  RelationshipStatusItem
} from '../models/friends.model';

@Injectable({
  providedIn: 'root'
})
export class FriendsService {
  private readonly pendingCountSubject = new BehaviorSubject<number>(0);
  public readonly pendingCount$ = this.pendingCountSubject.asObservable();

  constructor(
    private http: HttpClient,
    private rowerService: RowerService
  ) {}

  private get baseUrl(): string {
    return `${this.rowerService.getApiUrl()}/api/friends`;
  }

  private getHeaders(): HttpHeaders {
    let headers = new HttpHeaders({ 'Content-Type': 'application/json' });
    if (typeof localStorage !== 'undefined') {
      const token = localStorage.getItem('rower_auth_token');
      if (token) {
        headers = headers.set('Authorization', `Bearer ${token}`);
      }
    }
    return headers;
  }

  getPendingCountValue(): number {
    return this.pendingCountSubject.value;
  }

  setPendingCountValue(count: number): void {
    this.pendingCountSubject.next(Math.max(0, count));
  }

  getFriends(): Observable<{ success: boolean; friends: FriendListEntry[]; pendingReceivedCount: number }> {
    return this.http
      .get<{ success: boolean; friends: FriendListEntry[]; pendingReceivedCount: number }>(
        this.baseUrl,
        { headers: this.getHeaders() }
      )
      .pipe(tap((res) => this.setPendingCountValue(res.pendingReceivedCount ?? 0)));
  }

  getRequests(): Observable<{
    success: boolean;
    received: FriendRequestEntry[];
    sent: FriendRequestEntry[];
    pendingReceivedCount: number;
  }> {
    return this.http
      .get<{
        success: boolean;
        received: FriendRequestEntry[];
        sent: FriendRequestEntry[];
        pendingReceivedCount: number;
      }>(`${this.baseUrl}/requests`, { headers: this.getHeaders() })
      .pipe(tap((res) => this.setPendingCountValue(res.pendingReceivedCount ?? 0)));
  }

  refreshPendingCount(): Observable<{ success: boolean; pendingReceivedCount: number }> {
    return this.http
      .get<{ success: boolean; pendingReceivedCount: number }>(
        `${this.baseUrl}/pending-count`,
        { headers: this.getHeaders() }
      )
      .pipe(tap((res) => this.setPendingCountValue(res.pendingReceivedCount ?? 0)));
  }

  sendRequest(targetIdentifier: string): Observable<{
    success: boolean;
    autoAccepted: boolean;
    friend: FriendUserSummary;
    message: string;
    friendship: { id: string; status: string };
  }> {
    return this.http.post<{
      success: boolean;
      autoAccepted: boolean;
      friend: FriendUserSummary;
      message: string;
      friendship: { id: string; status: string };
    }>(
      `${this.baseUrl}/request`,
      { targetUserId: targetIdentifier.trim(), login: targetIdentifier.trim() },
      { headers: this.getHeaders() }
    );
  }

  acceptRequest(requestId: string): Observable<{
    success: boolean;
    friend: FriendUserSummary;
  }> {
    return this.http.post<{ success: boolean; friend: FriendUserSummary }>(
      `${this.baseUrl}/requests/${encodeURIComponent(requestId)}/accept`,
      {},
      { headers: this.getHeaders() }
    );
  }

  declineRequest(requestId: string): Observable<{ success: boolean; deletedId: string }> {
    return this.http.post<{ success: boolean; deletedId: string }>(
      `${this.baseUrl}/requests/${encodeURIComponent(requestId)}/decline`,
      {},
      { headers: this.getHeaders() }
    );
  }

  removeFriend(friendUserId: string): Observable<{ success: boolean; removedFriendUserId: string }> {
    return this.http.delete<{ success: boolean; removedFriendUserId: string }>(
      `${this.baseUrl}/${encodeURIComponent(friendUserId)}`,
      { headers: this.getHeaders() }
    );
  }

  getStatuses(userIds: string[]): Observable<{ success: boolean; statuses: RelationshipStatusItem[] }> {
    return this.http.post<{ success: boolean; statuses: RelationshipStatusItem[] }>(
      `${this.baseUrl}/status`,
      { userIds },
      { headers: this.getHeaders() }
    );
  }

  getLeaderboard(sortBy: FriendsLeaderboardSort = 'points'): Observable<{
    success: boolean;
    sortBy: FriendsLeaderboardSort;
    entries: FriendsLeaderboardEntry[];
  }> {
    const params = new HttpParams().set('sortBy', sortBy);
    return this.http.get<{
      success: boolean;
      sortBy: FriendsLeaderboardSort;
      entries: FriendsLeaderboardEntry[];
    }>(`${this.baseUrl}/leaderboard`, {
      headers: this.getHeaders(),
      params
    });
  }

  searchUsers(query: string, limit = 10): Observable<{
    success: boolean;
    results: FriendSearchResult[];
    users: FriendSearchResult[];
  }> {
    const params = new HttpParams().set('q', query.trim()).set('limit', String(limit));
    return this.http.get<{
      success: boolean;
      results: FriendSearchResult[];
      users: FriendSearchResult[];
    }>(`${this.baseUrl}/search`, {
      headers: this.getHeaders(),
      params
    });
  }

  updateFriendPreferences(allowFriendRequests: boolean): Observable<{
    success: boolean;
    allowFriendRequests: boolean;
    message?: string;
    user?: any;
  }> {
    return this.http.put<{
      success: boolean;
      allowFriendRequests: boolean;
      message?: string;
      user?: any;
    }>(
      `${this.rowerService.getApiUrl()}/api/user/friend-preferences`,
      { allowFriendRequests },
      { headers: this.getHeaders() }
    );
  }
}

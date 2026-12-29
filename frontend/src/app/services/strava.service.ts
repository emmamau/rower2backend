import { Injectable, computed, signal } from '@angular/core';
import { HttpClient, HttpHeaders } from '@angular/common/http';
import { Observable, of } from 'rxjs';
import { catchError, tap } from 'rxjs/operators';
import { RowerService } from './rower.service';

export interface StravaStatus {
  enabled: boolean;
  configured: boolean;
  connected: boolean;
  athleteId?: string;
  athleteName?: string | null;
  athleteUsername?: string | null;
  athleteAvatarUrl?: string | null;
  autoSync: boolean;
  lastSyncAt?: string | null;
  lastSyncError?: string | null;
}

export interface StravaUploadResponse {
  success: boolean;
  alreadySynced?: boolean;
  skipped?: boolean;
  reason?: string;
  stravaActivityId?: string;
  stravaUploadId?: string;
  mode?: 'tcx' | 'summary';
  error?: string;
  message?: string;
}

const DEFAULT_STRAVA_STATUS: StravaStatus = {
  enabled: false,
  configured: false,
  connected: false,
  autoSync: false,
};

@Injectable({
  providedIn: 'root',
})
export class StravaService {
  readonly status = signal<StravaStatus>(DEFAULT_STRAVA_STATUS);
  readonly isLoading = signal<boolean>(false);
  readonly callbackFeedback = signal<'connected' | 'cancelled' | 'error' | null>(null);

  readonly isEnabled = computed(() => Boolean(this.status().enabled && this.status().configured));
  readonly isConnected = computed(() => Boolean(this.isEnabled() && this.status().connected));

  constructor(
    private http: HttpClient,
    private rowerService: RowerService
  ) {}

  private getAuthHeaders(): HttpHeaders {
    let headers = new HttpHeaders();
    try {
      const token = localStorage.getItem('rower_auth_token');
      if (token && token.trim()) {
        headers = headers.set('Authorization', `Bearer ${token.trim()}`);
      }
    } catch {
      // Ignore storage restrictions
    }
    return headers;
  }

  refreshStatus(): Observable<StravaStatus> {
    const apiUrl = this.rowerService.getApiUrl();
    return this.http
      .get<StravaStatus & { success?: boolean }>(`${apiUrl}/api/integrations/strava/status`, {
        headers: this.getAuthHeaders(),
      })
      .pipe(
        tap((res) => {
          if (res && typeof res.enabled === 'boolean') {
            this.status.set({
              enabled: Boolean(res.enabled),
              configured: Boolean(res.configured),
              connected: Boolean(res.connected),
              athleteId: res.athleteId,
              athleteName: res.athleteName ?? null,
              athleteUsername: res.athleteUsername ?? null,
              athleteAvatarUrl: res.athleteAvatarUrl ?? null,
              autoSync: Boolean(res.autoSync),
              lastSyncAt: res.lastSyncAt ?? null,
              lastSyncError: res.lastSyncError ?? null,
            });
          } else {
            this.status.set(DEFAULT_STRAVA_STATUS);
          }
        }),
        catchError(() => {
          this.status.set(DEFAULT_STRAVA_STATUS);
          return of(DEFAULT_STRAVA_STATUS);
        })
      );
  }

  getAuthorizeUrl(): Observable<{ success: boolean; authorizeUrl?: string; message?: string }> {
    const apiUrl = this.rowerService.getApiUrl();
    const returnUrl =
      typeof window !== 'undefined' ? `${window.location.origin}${window.location.pathname}` : '';
    return this.http.get<{ success: boolean; authorizeUrl?: string; message?: string }>(
      `${apiUrl}/api/integrations/strava/auth-url`,
      {
        headers: this.getAuthHeaders(),
        params: {
          platform: 'web',
          returnUrl,
        },
      }
    );
  }

  updateAutoSync(autoSync: boolean): Observable<StravaStatus> {
    const apiUrl = this.rowerService.getApiUrl();
    this.isLoading.set(true);
    return this.http
      .put<StravaStatus>(
        `${apiUrl}/api/integrations/strava/preferences`,
        { autoSync },
        { headers: this.getAuthHeaders() }
      )
      .pipe(
        tap((res) => {
          this.isLoading.set(false);
          if (res && typeof res.enabled === 'boolean') {
            this.status.set(res);
          }
        }),
        catchError((err) => {
          this.isLoading.set(false);
          throw err;
        })
      );
  }

  disconnect(): Observable<StravaStatus> {
    const apiUrl = this.rowerService.getApiUrl();
    this.isLoading.set(true);
    return this.http
      .delete<StravaStatus>(`${apiUrl}/api/integrations/strava`, {
        headers: this.getAuthHeaders(),
      })
      .pipe(
        tap((res) => {
          this.isLoading.set(false);
          if (res && typeof res.enabled === 'boolean') {
            this.status.set(res);
          } else {
            this.status.set({ ...this.status(), connected: false, autoSync: false, athleteName: null });
          }
        }),
        catchError((err) => {
          this.isLoading.set(false);
          throw err;
        })
      );
  }

  uploadActivity(activityId: string): Observable<StravaUploadResponse> {
    const apiUrl = this.rowerService.getApiUrl();
    return this.http.post<StravaUploadResponse>(
      `${apiUrl}/api/integrations/strava/activities/${encodeURIComponent(activityId)}/upload`,
      {},
      { headers: this.getAuthHeaders() }
    );
  }
}

import { Component, Input, OnDestroy, OnInit } from '@angular/core';
import { CommonModule } from '@angular/common';
import { Subscription } from 'rxjs';
import { SocketService } from '../../services/socket.service';
import { I18nService } from '../../services/i18n.service';
import { NetworkQualitySnapshot } from '../../models/network-quality.model';

@Component({
  selector: 'app-network-quality-overlay',
  standalone: true,
  imports: [CommonModule],
  template: `
    <!-- Pastille compacte Wi-Fi intégrée dans le flux de mise en page -->
    <button
      *ngIf="showIndicator && displayMode !== 'alert'"
      type="button"
      class="net-badge"
      [ngClass]="'level-' + quality.level"
      [attr.title]="statusLabel"
      [attr.aria-label]="statusLabel"
      (click)="toggleDetails(); $event.stopPropagation()"
    >
      <svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
        <ng-container *ngIf="quality.level !== 'offline'; else offlineIcon">
          <path d="M5 12.55a11 11 0 0 1 14.08 0" [attr.opacity]="quality.level === 'good' ? 1 : 0.25"></path>
          <path d="M8.53 16.11a6 6 0 0 1 6.95 0" [attr.opacity]="quality.level === 'poor' ? 0.25 : 1"></path>
          <circle cx="12" cy="20" r="1.2" fill="currentColor" stroke="none"></circle>
        </ng-container>
        <ng-template #offlineIcon>
          <line x1="2" y1="2" x2="22" y2="22"></line>
          <path d="M8.5 16.5a5 5 0 0 1 7 0"></path>
          <path d="M5 13a10 10 0 0 1 5.17-2.69"></path>
          <path d="M16.72 11.06A10.94 10.94 0 0 1 19 12.55"></path>
          <circle cx="12" cy="20" r="1.2" fill="currentColor" stroke="none"></circle>
        </ng-template>
      </svg>
      <span *ngIf="showDetails" class="net-ms">{{ msText }}</span>
    </button>

    <!-- Alerte centrale non bloquante -->
    <div *ngIf="alertVisible && displayMode !== 'badge'" class="net-alert-wrapper" role="alert" aria-live="assertive">
      <div class="net-alert-card">
        <div class="net-alert-icon" aria-hidden="true">
          <svg viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round">
            <ng-container *ngIf="quality.level === 'offline'; else poorAlertIcon">
              <line x1="2" y1="2" x2="22" y2="22"></line>
              <path d="M8.5 16.5a5 5 0 0 1 7 0"></path>
              <circle cx="12" cy="20" r="1.2" fill="currentColor" stroke="none"></circle>
            </ng-container>
            <ng-template #poorAlertIcon>
              <path d="M10.29 3.86L1.82 18a2 2 0 0 0 1.71 3h16.94a2 2 0 0 0 1.71-3L13.71 3.86a2 2 0 0 0-3.42 0z"></path>
              <line x1="12" y1="9" x2="12" y2="13"></line>
              <circle cx="12" cy="17" r="0.8" fill="currentColor" stroke="none"></circle>
            </ng-template>
          </svg>
        </div>
        <div class="net-alert-text">
          <div class="net-alert-title">{{ alertTitle }}</div>
          <div class="net-alert-body">{{ alertBody }}</div>
        </div>
        <button type="button" class="net-alert-close" (click)="dismissAlert()" aria-label="Close">×</button>
      </div>
    </div>
  `,
  styles: [`
    :host {
      display: inline-flex;
      align-items: center;
      flex-shrink: 0;
      pointer-events: none;
    }

    .net-badge {
      pointer-events: auto;
      position: relative;
      display: inline-flex;
      align-items: center;
      justify-content: center;
      gap: 5px;
      padding: 4px 7px;
      border-radius: 999px;
      border: 1.25px solid currentColor;
      background: rgba(7, 15, 31, 0.78);
      backdrop-filter: blur(6px);
      cursor: pointer;
      font-size: 11px;
      font-weight: 800;
      line-height: 1;
      font-variant-numeric: tabular-nums;
      white-space: nowrap;
      transition: border-color 0.2s ease, box-shadow 0.2s ease, color 0.2s ease;
    }

    .net-badge.level-good {
      color: #10b981;
      box-shadow: 0 0 8px rgba(16, 185, 129, 0.22);
    }

    .net-badge.level-degraded {
      color: #f59e0b;
      box-shadow: 0 0 10px rgba(245, 158, 11, 0.28);
    }

    .net-badge.level-poor,
    .net-badge.level-offline {
      color: #ef4444;
      box-shadow: 0 0 14px rgba(239, 68, 68, 0.42);
    }

    .net-alert-wrapper {
      pointer-events: none;
      position: fixed;
      inset: 0;
      z-index: 120;
      display: flex;
      align-items: center;
      justify-content: center;
      padding: 16px;
    }

    .net-alert-card {
      pointer-events: auto;
      display: flex;
      align-items: center;
      gap: 12px;
      max-width: 360px;
      padding: 12px 14px;
      border-radius: 14px;
      border: 1.5px solid rgba(239, 68, 68, 0.85);
      background: rgba(26, 10, 14, 0.92);
      color: #ffffff;
      box-shadow: 0 0 22px rgba(239, 68, 68, 0.35), 0 12px 28px rgba(0, 0, 0, 0.5);
      backdrop-filter: blur(8px);
    }

    .net-alert-icon {
      color: #ef4444;
      flex-shrink: 0;
      display: flex;
    }

    .net-alert-text {
      flex: 1;
      min-width: 0;
    }

    .net-alert-title {
      font-size: 13px;
      font-weight: 800;
      line-height: 1.25;
    }

    .net-alert-body {
      font-size: 11.5px;
      color: rgba(255, 255, 255, 0.82);
      margin-top: 2px;
      line-height: 1.3;
    }

    .net-alert-close {
      background: transparent;
      border: none;
      color: rgba(255, 255, 255, 0.78);
      font-size: 20px;
      line-height: 1;
      cursor: pointer;
      padding: 2px 6px;
      border-radius: 6px;
    }

    .net-alert-close:hover {
      background: rgba(255, 255, 255, 0.1);
      color: #ffffff;
    }
  `]
})
export class NetworkQualityOverlayComponent implements OnInit, OnDestroy {
  @Input() showIndicator = true;
  @Input() displayMode: 'both' | 'badge' | 'alert' = 'both';

  quality: NetworkQualitySnapshot = {
    level: 'offline',
    latencyMs: null,
    silenceMs: null,
    isConnected: false,
  };
  showDetails = false;
  alertVisible = false;

  private dismissedForIncident = false;
  private recoverTimer: any = null;
  private sub: Subscription | null = null;
  private visSub: Subscription | null = null;

  constructor(
    private socketService: SocketService,
    private i18n: I18nService
  ) {}

  ngOnInit(): void {
    this.showIndicator = this.socketService.isNetworkIndicatorVisible();
    this.visSub = this.socketService.showNetworkIndicator$.subscribe((v) => {
      this.showIndicator = v;
    });
    this.applySnapshot(this.socketService.getCurrentNetworkQuality());
    this.sub = this.socketService.networkQuality$.subscribe((q) => {
      this.applySnapshot(q);
    });
  }

  ngOnDestroy(): void {
    this.sub?.unsubscribe();
    this.visSub?.unsubscribe();
    if (this.recoverTimer) clearTimeout(this.recoverTimer);
  }

  private applySnapshot(q: NetworkQualitySnapshot): void {
    this.quality = q;
    const isCritical = q.level === 'poor' || q.level === 'offline';
    if (isCritical) {
      if (this.recoverTimer) {
        clearTimeout(this.recoverTimer);
        this.recoverTimer = null;
      }
      if (!this.dismissedForIncident) {
        this.alertVisible = true;
      }
    } else if (this.alertVisible && !this.recoverTimer) {
      this.recoverTimer = setTimeout(() => {
        this.alertVisible = false;
        this.dismissedForIncident = false;
        this.recoverTimer = null;
      }, 2000);
    } else if (!this.alertVisible && this.dismissedForIncident) {
      this.dismissedForIncident = false;
    }
  }

  toggleDetails(): void {
    this.showDetails = !this.showDetails;
  }

  dismissAlert(): void {
    this.alertVisible = false;
    this.dismissedForIncident = true;
  }

  get msText(): string {
    if (!this.quality.isConnected) return this.i18n.t('net.status.offlineShort');
    return this.quality.latencyMs !== null ? `${this.quality.latencyMs} ms` : '-- ms';
  }

  get statusLabel(): string {
    switch (this.quality.level) {
      case 'good': return this.i18n.t('net.status.good');
      case 'degraded': return this.i18n.t('net.status.degraded');
      case 'poor': return this.i18n.t('net.status.poor');
      default: return this.i18n.t('net.status.offline');
    }
  }

  get alertTitle(): string {
    return this.quality.level === 'offline'
      ? this.i18n.t('net.alert.offlineTitle')
      : this.i18n.t('net.alert.poorTitle');
  }

  get alertBody(): string {
    return this.quality.level === 'offline'
      ? this.i18n.t('net.alert.offlineBody')
      : this.i18n.t('net.alert.poorBody', { ms: this.quality.latencyMs ?? 0 });
  }
}

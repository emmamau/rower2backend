import { Component, EventEmitter, inject, Output } from '@angular/core';
import { CommonModule } from '@angular/common';
import {
  AUTO_ROW_PACES,
  AutoRowPace,
  VirtualRowerService,
} from '../../services/virtual-rower.service';
import { I18nService } from '../../services/i18n.service';

@Component({
  selector: 'app-virtual-rower-bar',
  standalone: true,
  imports: [CommonModule],
  template: `
    <div
      class="virtual-rower-floating-bar"
      *ngIf="virtualRower.isActive()"
      role="region"
      [attr.aria-label]="i18n.t('VR_BAR_ARIA')">
      <div class="vr-top-row">
        <div class="vr-badge-group">
          <span class="vr-mode-badge">{{ i18n.t('VR_MODE_BADGE') }}</span>
          <span class="vr-live-stats">
            {{ virtualRower.metrics().totalDistance }} m ·
            {{ virtualRower.metrics().instantPower }} W ·
            {{ virtualRower.metrics().strokeRate }} spm
          </span>
        </div>

        <div class="vr-auto-row">
          <span class="vr-auto-label">{{ i18n.t('VR_AUTO_ROW_LABEL') }}</span>
          <button
            type="button"
            class="vr-pace-chip"
            [class.selected]="virtualRower.autoRowPace() === null"
            (click)="selectPace(null)">
            {{ i18n.t('VR_AUTO_ROW_OFF') }}
          </button>
          <button
            *ngFor="let pace of paces"
            type="button"
            class="vr-pace-chip"
            [class.selected]="virtualRower.autoRowPace() === pace.key"
            (click)="selectPace(virtualRower.autoRowPace() === pace.key ? null : pace.key)">
            {{ getPaceLabel(pace.key) }} ({{ pace.spm }})
          </button>
          <button
            type="button"
            class="vr-close-btn"
            (click)="deactivateRequest.emit()"
            [title]="i18n.t('VR_DISABLE_TIP')">
            ✕
          </button>
        </div>
      </div>

      <button
        type="button"
        class="vr-stroke-btn"
        (click)="virtualRower.triggerManualStroke()">
        <span aria-hidden="true">🚣</span>
        <span>{{ i18n.t('VR_STROKE_BTN') }}</span>
      </button>
    </div>
  `,
  styles: [
    `
      .virtual-rower-floating-bar {
        position: fixed;
        left: 50%;
        bottom: 14px;
        transform: translateX(-50%);
        z-index: 1200;
        width: min(680px, calc(100vw - 24px));
        background: rgba(11, 23, 38, 0.94);
        backdrop-filter: blur(10px);
        border: 1.5px solid #10b981;
        border-radius: 14px;
        padding: 10px 12px;
        box-shadow: 0 12px 32px rgba(0, 0, 0, 0.55), 0 0 18px rgba(16, 185, 129, 0.22);
        display: flex;
        flex-direction: column;
        gap: 8px;
      }

      .vr-top-row {
        display: flex;
        align-items: center;
        justify-content: space-between;
        gap: 10px;
        flex-wrap: wrap;
      }

      .vr-badge-group {
        display: flex;
        align-items: center;
        gap: 8px;
        flex-wrap: wrap;
      }

      .vr-mode-badge {
        padding: 2px 8px;
        border-radius: 6px;
        background: rgba(16, 185, 129, 0.2);
        border: 1px solid rgba(52, 211, 153, 0.5);
        color: #34d399;
        font-size: 11px;
        font-weight: 800;
        letter-spacing: 0.6px;
      }

      .vr-live-stats {
        color: #cbd5e1;
        font-size: 12px;
        font-weight: 600;
        font-variant-numeric: tabular-nums;
      }

      .vr-auto-row {
        display: flex;
        align-items: center;
        gap: 6px;
        flex-wrap: wrap;
      }

      .vr-auto-label {
        color: #94a3b8;
        font-size: 11.5px;
        font-weight: 600;
      }

      .vr-pace-chip {
        padding: 4px 10px;
        border-radius: 999px;
        border: 1px solid rgba(255, 255, 255, 0.2);
        background: rgba(255, 255, 255, 0.06);
        color: #cbd5e1;
        font-size: 11.5px;
        font-weight: 600;
        cursor: pointer;
        transition: all 0.15s ease;
      }

      .vr-pace-chip:hover {
        background: rgba(255, 255, 255, 0.12);
      }

      .vr-pace-chip.selected {
        background: rgba(16, 185, 129, 0.28);
        border-color: #34d399;
        color: #34d399;
        font-weight: 700;
      }

      .vr-close-btn {
        margin-left: 4px;
        width: 24px;
        height: 24px;
        border-radius: 999px;
        border: 1px solid rgba(255, 255, 255, 0.2);
        background: rgba(255, 255, 255, 0.08);
        color: #94a3b8;
        font-size: 12px;
        cursor: pointer;
        display: inline-flex;
        align-items: center;
        justify-content: center;
      }

      .vr-close-btn:hover {
        color: #f87171;
        border-color: rgba(248, 113, 113, 0.5);
      }

      .vr-stroke-btn {
        width: 100%;
        height: 44px;
        border: none;
        border-radius: 10px;
        background: #10b981;
        color: #052e16;
        font-weight: 900;
        font-size: 13px;
        letter-spacing: 0.5px;
        cursor: pointer;
        display: inline-flex;
        align-items: center;
        justify-content: center;
        gap: 8px;
        box-shadow: 0 4px 14px rgba(16, 185, 129, 0.35);
        transition: transform 0.08s ease, background 0.15s ease;
      }

      .vr-stroke-btn:hover {
        background: #34d399;
      }

      .vr-stroke-btn:active {
        transform: scale(0.985);
      }
    `,
  ],
})
export class VirtualRowerBarComponent {
  readonly virtualRower = inject(VirtualRowerService);
  readonly i18n = inject(I18nService);
  readonly paces = AUTO_ROW_PACES;

  @Output() deactivateRequest = new EventEmitter<void>();

  getPaceLabel(pace: AutoRowPace): string {
    if (pace === 'slow') return this.i18n.t('VR_PACE_SLOW');
    if (pace === 'medium') return this.i18n.t('VR_PACE_MEDIUM');
    return this.i18n.t('VR_PACE_FAST');
  }

  selectPace(pace: AutoRowPace | null): void {
    this.virtualRower.setAutoRowPace(pace);
  }
}

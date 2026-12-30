import {
  Component,
  Input,
  Output,
  EventEmitter,
  ElementRef,
  ViewChild,
  AfterViewInit,
  OnDestroy,
  OnChanges,
  SimpleChanges,
  ChangeDetectorRef,
  Optional,
  signal
} from '@angular/core';
import { CommonModule } from '@angular/common';
import { LiveRacerMetric } from '../../services/socket.service';
import {
  KayakCustomization,
  sanitizeKayakCustomization,
  hexToRgba,
  RegattaPreferences,
  RegattaMetricKey,
  KayakNamePosition,
  DEFAULT_REGATTA_PREFERENCES
} from '../../models/user.model';
import { I18nService } from '../../services/i18n.service';
import { RaceCanvasModeService, RaceCanvasMode, DEFAULT_RACE_CANVAS_MODE } from '../../services/race-canvas-mode.service';
import { RaceMinimapComponent, MinimapFrame } from './race-minimap.component';
import { compareRacersForRanking } from '../../utils/leaderboard-display.util';
import { ScreenOrientationKind, resolveRegattaVerticalPortrait } from '../../utils/orientation-lock.util';
import {
  PIXELS_PER_METER,
  START_LINE_OFFSET_PX,
  BUOY_SPACING_M,
  DISTANCE_MARK_M,
  SIGN_MARK_M,
  BUOY_RED_END_M,
  computeFollowCameraTarget,
  smoothCameraX,
  boatScreenX,
  boatScreenY,
  visibleRangeM,
  multiplesInRange,
  buoyColorAt,
  computeOffscreenBadges,
  computeVerticalOffscreenBadges
} from './race-camera';

export { sanitizeKayakCustomization };

interface BoatRenderState {
  userId: string;
  name: string;
  lane: number;
  assignedLane: number;
  dynamicLaneIndex: number;
  currentLaneIndex: number;
  currentDisplayDist: number;
  targetPacketDist: number;
  currentSpeedMs: number;
  targetSpeedMs: number;
  launchBoostIntensity?: number;
  splitSec: number;
  watts: number;
  spm: number;
  heartRate?: number;
  calories?: number;
  lastPacketTime: number;
  color: string;
  status?: string;
  elapsedTime?: number;
  ready?: boolean;
  connectionState?: 'CONNECTED' | 'READY';
  isBot?: boolean;
  isPaired?: boolean;
  kayak?: KayakCustomization;
  inactivityRemainingSec?: number;
  inactivityUpdatedAtMs?: number;
}

@Component({
  selector: 'app-regatta-canvas',
  standalone: true,
  imports: [CommonModule, RaceMinimapComponent],
  template: `
    <div #wrapperEl class="canvas-wrapper">
      <canvas
        #raceCanvas
        (pointerdown)="onCanvasPointerDown($event)"
        (pointermove)="onCanvasPointerMove($event)"
        (pointerup)="onCanvasPointerUp($event)"
        (pointercancel)="onCanvasPointerCancel($event)"
        (click)="onCanvasClick($event)"></canvas>

      <!-- Barre d'outils en haut à gauche : Mode Dynamique/Fixe -->
      <!-- Mini-map tactique (mode follow_camera) -->
      <app-race-minimap
        #minimap
        *ngIf="isFollowMode"
        [class.is-vertical]="isVerticalPortrait"
        [vertical]="isVerticalPortrait"
        [heightPx]="minimapHeight"
        [widthPx]="minimapWidth"
        [style.height.px]="isVerticalPortrait ? null : minimapHeight"
        [style.width.px]="isVerticalPortrait ? minimapWidth : null"
        (racerSelect)="onFollowSelect($event)"></app-race-minimap>

      <!-- Bouton de recentrage sur son propre kayak -->
      <button
        type="button"
        class="recenter-btn"
        *ngIf="showRecenterButton"
        (click)="recenterOnMyBoat()">
        {{ i18n.t('CANVAS_RECENTER_BTN') }}
      </button>

      <!-- Bouton discret de recentrage vertical lorsque le bateau suivi sort du cadre scrollable -->
      <button
        type="button"
        class="recenter-vertical-btn"
        *ngIf="isFollowedOffscreenVertically() && !showRecenterButton"
        (click)="scrollToFollowedBoat()"
        [title]="i18n.t('CANVAS_RECENTER_TIP')"
        [attr.aria-label]="i18n.t('CANVAS_RECENTER_TIP')">
        🎯
      </button>

      <div #topLeftControlsEl class="canvas-top-left-controls" [style.top.px]="(isFollowMode && !isVerticalPortrait) ? minimapHeight + 8 : null">
        <button
          type="button"
          class="lane-mode-toggle"
          [class.is-collapsed]="isLaneModeCollapsed"
          (click)="toggleLaneMode()"
          [title]="dynamicLaneMode ? i18n.t('CANVAS_DYNAMIC_MODE_TIP') : i18n.t('CANVAS_FIXED_MODE_TIP')">
          <span class="mode-icon">{{ dynamicLaneMode ? '⚡' : '⚓' }}</span>
          <span class="mode-label">{{ dynamicLaneMode ? i18n.t('CANVAS_DYNAMIC_LANES') : i18n.t('CANVAS_FIXED_LANES') }}</span>
        </button>
      </div>

      <!-- Panneau contextuel de sélection de kayak -->
      <div
        class="kayak-claim-popup"
        *ngIf="selectedKayakForClaim"
        [style.left.px]="claimPopupPos.x"
        [style.top.px]="claimPopupPos.y">
        <div class="popup-title">🛶 {{ i18n.t('CANVAS_LANE') }} L{{ selectedKayakForClaim.lane }} : {{ selectedKayakForClaim.name }}</div>
        <div class="popup-actions">
          <button
            type="button"
            class="btn-claim-me"
            *ngIf="canClaimBoat(selectedKayakForClaim)"
            (click)="claimSelectedKayak(selectedKayakForClaim.userId)">
            {{ i18n.t('CANVAS_CLAIM_MY_KAYAK') }}
          </button>
          <button
            type="button"
            class="btn-spectate"
            (click)="selectRacerToFollow(selectedKayakForClaim.userId); selectedKayakForClaim = null;">
            {{ i18n.t('CANVAS_FOLLOW_KAYAK') }}
          </button>
          <button
            type="button"
            class="btn-close-popup"
            (click)="selectedKayakForClaim = null">
            ✕
          </button>
        </div>
      </div>
    </div>
  `,
  styles: [`
    .recenter-btn {
      position: absolute;
      inset-inline-start: 50%;
      bottom: 12px;
      transform: translateX(-50%);
      z-index: 8;
      min-block-size: 44px;
      padding: 0 18px;
      border-radius: 999px;
      border: 1.5px solid #00f0ff;
      background: rgba(6, 13, 29, 0.92);
      color: #00f0ff;
      font: 700 14px sans-serif;
      white-space: nowrap;
      box-shadow: 0 0 16px rgba(0, 240, 255, 0.45);
      cursor: pointer;
      touch-action: manipulation;
    }
    .recenter-vertical-btn {
      position: absolute;
      inset-inline-end: 14px;
      bottom: 10px;
      z-index: 9;
      inline-size: 36px;
      block-size: 36px;
      border-radius: 50%;
      border: 1.5px solid #00f0ff;
      background: rgba(6, 13, 29, 0.9);
      color: #00f0ff;
      font-size: 16px;
      display: inline-flex;
      align-items: center;
      justify-content: center;
      box-shadow: 0 0 12px rgba(0, 240, 255, 0.4);
      cursor: pointer;
      touch-action: manipulation;
    }
    :host {
      display: flex;
      flex-direction: column;
      flex: 1 1 0;
      min-height: 0;
      height: 100%;
      inline-size: 100%;
    }
    .canvas-wrapper {
      inline-size: 100%;
      block-size: clamp(240px, 50dvh, 520px);
      flex: 1 1 auto;
      min-height: 220px;
      position: relative;
      border-radius: 14px;
      overflow: clip;
      box-shadow: 0 0 24px rgba(0, 240, 255, 0.25), inset 0 0 20px rgba(0, 0, 0, 0.85);
      border: 1px solid rgba(0, 240, 255, 0.35);
      background: radial-gradient(ellipse at 50% 20%, #0d1e3d 0%, #060d1d 75%, #03070f 100%);
    }
    .canvas-top-left-controls {
      position: absolute;
      top: max(10px, env(safe-area-inset-top, 0px));
      left: max(10px, env(safe-area-inset-left, 0px));
      z-index: 15;
      display: inline-flex;
      align-items: center;
      flex-wrap: wrap;
      gap: 6px;
    }
    .lane-mode-toggle {
      display: inline-flex;
      align-items: center;
      gap: 6px;
      padding: 4px 10px;
      border-radius: 20px;
      border: 1px solid rgba(0, 240, 255, 0.4);
      background: rgba(6, 15, 33, 0.85);
      backdrop-filter: blur(8px);
      -webkit-backdrop-filter: blur(8px);
      color: #00f0ff;
      font-size: 0.72rem;
      font-weight: 700;
      letter-spacing: 0.4px;
      cursor: pointer;
      transition: all 0.2s ease;
      box-shadow: 0 2px 8px rgba(0, 0, 0, 0.5);
    }
    .lane-mode-toggle:hover {
      background: rgba(0, 240, 255, 0.2);
      border-color: #00f0ff;
      box-shadow: 0 0 12px rgba(0, 240, 255, 0.45);
      transform: translateY(-1px);
    }
    .lane-mode-toggle .mode-icon {
      font-size: 0.82rem;
    }
    .lane-mode-toggle.is-collapsed {
      gap: 0;
      padding: 4px 8px;
      justify-content: center;
    }
    .lane-mode-toggle.is-collapsed .mode-label {
      display: none;
    }
    @media (max-width: 520px) {
      .canvas-top-left-controls {
        top: max(6px, env(safe-area-inset-top, 0px));
        left: max(6px, env(safe-area-inset-left, 0px));
        gap: 4px;
      }
      .lane-mode-toggle {
        padding: 3px 8px;
        font-size: 0.65rem;
      }
      .lane-mode-toggle.is-collapsed {
        padding: 3px 6px;
      }
    }
    canvas {
      display: block;
      inline-size: 100%;
      block-size: 100%;
      touch-action: none;
      user-select: none;
      cursor: grab;
    }
    canvas:active {
      cursor: grabbing;
    }
    @media (max-width: 768px), (max-height: 650px) and (orientation: landscape), (max-width: 1150px) and (orientation: landscape) {
      .canvas-wrapper {
        block-size: 100% !important;
        height: 100% !important;
        flex: 1 1 0 !important;
        min-height: 0 !important;
        border-radius: 8px;
        margin: 0 !important;
      }
    }
    .kayak-claim-popup {
      position: absolute;
      z-index: 60;
      background: rgba(6, 15, 33, 0.96);
      border: 1px solid #00f0ff;
      border-radius: 8px;
      padding: 8px 12px;
      box-shadow: 0 4px 20px rgba(0, 240, 255, 0.4);
      display: flex;
      flex-direction: column;
      gap: 6px;
      font-size: 11px;
      backdrop-filter: blur(8px);
    }
    .popup-title {
      font-weight: 700;
      color: #e2e8f0;
      white-space: nowrap;
    }
    .popup-actions {
      display: flex;
      gap: 6px;
      align-items: center;
    }
    .btn-claim-me {
      background: #00f0ff;
      color: #060d1d;
      border: none;
      border-radius: 4px;
      padding: 4px 8px;
      font-weight: 800;
      cursor: pointer;
    }
    .btn-claim-me:hover {
      background: #ffe600;
    }
    .btn-spectate {
      background: rgba(255, 255, 255, 0.15);
      color: #ffffff;
      border: 1px solid rgba(255, 255, 255, 0.3);
      border-radius: 4px;
      padding: 4px 8px;
      cursor: pointer;
    }
    .btn-close-popup {
      background: transparent;
      border: none;
      color: #94a3b8;
      cursor: pointer;
      padding: 2px 4px;
    }
  `]
})
export class RegattaCanvasComponent implements AfterViewInit, OnDestroy, OnChanges {
  @ViewChild('wrapperEl', { static: true }) wrapperRef!: ElementRef<HTMLDivElement>;
  @ViewChild('raceCanvas', { static: true }) canvasRef!: ElementRef<HTMLCanvasElement>;
  @ViewChild('topLeftControlsEl') topLeftControlsRef?: ElementRef<HTMLDivElement>;
  @Input() racers: LiveRacerMetric[] = [];
  @Input() targetDistance = 2000;
  @Input() activeUserId = '';
  @Input() focusedUserId = '';
  @Input() canSelectKayak = false;
  @Input() myKayakCustomization?: KayakCustomization;
  @Input() isRaceActive = false;
  @Input() zoomLevel = 1;
  @Input() regattaPreferences?: RegattaPreferences;
  @Input() raceElapsedTimeSeconds = 0;
  @Input() overtakeThresholdM: number = 5;
  @Input() lockedOrientation: ScreenOrientationKind | null = null;
  @Output() zoomLevelChange = new EventEmitter<number>();
  @Output() racerSelected = new EventEmitter<string>();
  @Output() kayakClaimed = new EventEmitter<string>();

  public selectedKayakForClaim: BoatRenderState | null = null;
  public claimPopupPos = { x: 50, y: 50 };
  public visibleBoatsCount = 0;
  public totalBoatsCount = 0;

  // --- Mode de rendu du canevas (global_fit | follow_camera) ---
  @ViewChild('minimap') minimapRef?: RaceMinimapComponent;
  /** Kayak explicitement suivi par la caméra ('' = cible par défaut : mon kayak, sinon le leader) */
  public readonly followedBoatId = signal('');
  public readonly isParticipant = signal(false);
  public readonly isFollowedOffscreenVertically = signal(false);
  private cameraInit = false;
  private lastMode: RaceCanvasMode | null = null;
  private frameDeltaT = 0.016;
  private frameFollowedId = '';
  private offscreenHits: { x: number; y: number; w: number; h: number; userId: string }[] = [];
  private verticalFocusInitialized = false;
  private lastVerticalTargetId = '';
  private pendingVerticalCenter = false;
  private scrollVelocityY = 0;
  private lastPointerMoveY = 0;
  private lastPointerMoveTimeMs = 0;

  static readonly MOBILE_LANDSCAPE_MIN_LANE_H = 48;
  static readonly MOBILE_LANDSCAPE_MAX_LANE_H = 110;
  static readonly DESKTOP_MIN_LANE_H = 56;
  static readonly DESKTOP_MAX_LANE_H = 96;
  private lastDesktopSizedBoatCount = -1;

  get isFollowMode(): boolean {
    return (this.canvasModeService?.mode() ?? DEFAULT_RACE_CANVAS_MODE) === 'follow_camera';
  }

  /** Détection stricte Desktop (min-width: 769px et min-height: 501px) */
  get isDesktopViewport(): boolean {
    if (typeof window === 'undefined') return false;
    return window.innerWidth >= 769 && window.innerHeight >= 501;
  }

  /** Détection stricte smartphone en mode paysage (isolée du Desktop >= 600px et du Portrait) */
  get isMobileLandscape(): boolean {
    if (typeof window === 'undefined') return false;
    return window.innerHeight <= 500 && window.innerWidth > window.innerHeight;
  }

  /** Mode portrait vertical (bas → haut) automatique sur mobile/tablette (< 1024px), respectant un éventuel verrouillage utilisateur */
  get isVerticalPortrait(): boolean {
    const winW = typeof window !== 'undefined' ? window.innerWidth : this.cssWidth;
    const winH = typeof window !== 'undefined' ? window.innerHeight : this.cssHeight;
    return resolveRegattaVerticalPortrait({
      viewportWidth: winW,
      viewportHeight: winH,
      canvasWidth: this.cssWidth,
      canvasHeight: this.cssHeight,
      lockedOrientation: this.lockedOrientation,
    });
  }

  get minimapHeight(): number {
    return this.isMobileLandscape ? 36 : 44;
  }

  get minimapWidth(): number {
    return this.cssWidth < 380 ? 36 : 42;
  }

  get showRecenterButton(): boolean {
    const followed = this.followedBoatId();
    return this.isFollowMode && this.isParticipant() && !!followed && followed !== this.activeUserId;
  }

  // Défilement vertical (mode paysage) et horizontal (mode portrait vertical) du plan d'eau
  public scrollY: number = 0;
  public maxScrollY: number = 0;
  public scrollX: number = 0;
  public maxScrollX: number = 0;
  private isPointerDragging = false;
  private pointerStartY = 0;
  private pointerStartX = 0;
  private startScrollY = 0;
  private startScrollX = 0;
  private hasScrolledWhileDragging = false;
  private ignoreNextClick = false;
  private lastUserScrollTime = 0;

  get effectiveZoomLevel(): number {
    if (this.isFollowMode) return 1; // échelle fixe 16 px/m en caméra suiveuse
    const raw = Number(this.zoomLevel);
    if (!Number.isFinite(raw) || raw < 1) return 1;
    return Math.min(4, Math.max(1, Math.round(raw * 2) / 2));
  }

  /**
   * Calcule la liste ordonnée des kayaks du plan d'eau.
   * L'ensemble des kayaks est conservé et rendu accessible par défilement vertical.
   */
  public getVisibleBoatsWindow(): {
    visibleBoats: BoatRenderState[];
    startIndex: number;
    totalCount: number;
    visibleCount: number;
  } {
    const allBoats = Array.from(this.boatsMap.values());
    const totalCount = allBoats.length;
    this.totalBoatsCount = totalCount;
    if (totalCount === 0) {
      this.visibleBoatsCount = 0;
      return { visibleBoats: [], startIndex: 0, totalCount: 0, visibleCount: 0 };
    }

    const zoom = this.effectiveZoomLevel;

    // Tri par classement en direct (ou par dynamicLaneIndex si mode dynamique, ou par classement quand zoom > 1)
    const sorted = [...allBoats].sort((a, b) => {
      if (this.dynamicLaneMode && zoom <= 1) {
        return (a.dynamicLaneIndex ?? 0) - (b.dynamicLaneIndex ?? 0);
      }
      if (!this.dynamicLaneMode && zoom <= 1) {
        return (a.assignedLane || a.lane || 1) - (b.assignedLane || b.lane || 1);
      }
      // En zoom (> 1) ou classement : ordre de course du 1er au dernier
      const isFinA = a.status === 'finished' ? 1 : 0;
      const isFinB = b.status === 'finished' ? 1 : 0;
      if (isFinA !== isFinB) return isFinB - isFinA;
      if (Math.abs(b.currentDisplayDist - a.currentDisplayDist) > 0.1) {
        return b.currentDisplayDist - a.currentDisplayDist;
      }
      return (a.assignedLane || a.lane || 1) - (b.assignedLane || b.lane || 1);
    });

    this.visibleBoatsCount = totalCount;
    return {
      visibleBoats: sorted,
      startIndex: 0,
      totalCount,
      visibleCount: totalCount,
    };
  }

  /** Mode d'attribution des lignes d'eau : true = dynamique par classement (seuil 10m), false = fixe par ligne assignée */
  dynamicLaneMode: boolean = true;

  /** État de repli automatique du bouton Lignes dynamiques / fixes après 5s (icône seule) */
  isLaneModeCollapsed: boolean = false;
  readonly LANE_MODE_COLLAPSE_DELAY_MS = 5000;
  private laneModeCollapseTimer: ReturnType<typeof setTimeout> | null = null;

  constructor(
    public i18n: I18nService,
    @Optional() private cdr?: ChangeDetectorRef,
    @Optional() private canvasModeService?: RaceCanvasModeService
  ) {
    if (typeof window !== 'undefined' && window.localStorage) {
      const saved = localStorage.getItem('regatta_lane_mode');
      if (saved === 'fixed') {
        this.dynamicLaneMode = false;
      } else if (saved === 'dynamic') {
        this.dynamicLaneMode = true;
      }
    }
    this.scheduleLaneModeCollapse();
  }

  scheduleLaneModeCollapse(): void {
    this.clearLaneModeCollapseTimer();
    this.isLaneModeCollapsed = false;
    this.cdr?.markForCheck();
    this.laneModeCollapseTimer = setTimeout(() => {
      this.isLaneModeCollapsed = true;
      this.laneModeCollapseTimer = null;
      this.cdr?.markForCheck();
    }, this.LANE_MODE_COLLAPSE_DELAY_MS);
  }

  clearLaneModeCollapseTimer(): void {
    if (this.laneModeCollapseTimer !== null) {
      clearTimeout(this.laneModeCollapseTimer);
      this.laneModeCollapseTimer = null;
    }
  }

  toggleLaneMode(): void {
    this.dynamicLaneMode = !this.dynamicLaneMode;
    if (typeof window !== 'undefined' && window.localStorage) {
      localStorage.setItem('regatta_lane_mode', this.dynamicLaneMode ? 'dynamic' : 'fixed');
    }
    this.scheduleLaneModeCollapse();
  }

  protected Math = Math;
  public sortedLeaderboard: LiveRacerMetric[] = [];

  private ctx: CanvasRenderingContext2D | null = null;
  private animFrameId: number | null = null;
  private resizeObserver: ResizeObserver | null = null;
  private lastFrameTimestamp: number = performance.now();
  private localChronoAnchorMs: number | null = null;
  private localChronoMaxSec = 0;
  private boatsMap: Map<string, BoatRenderState> = new Map();
  private cssWidth = 900;
  private cssHeight = 260;

  // Caméra fluide centrée sur le kayak du joueur actif ou suivi spectateur
  private cameraX = 0;
  private wasParticipantInRace = false;

  // Hystérésis pour éviter le va-et-vient avant/arrière de l'incrustation et des bulles en vue paysage
  private watermarkSideState: 'front' | 'back' | 'fixed_right' = 'front';
  private bubbleSideHysteresis = new Map<string, { dataSide: 'front' | 'back'; nameSide: 'front' | 'back' }>();

  private readonly boatColors = [
    '#FF0055', '#00F0FF', '#39FF14', '#FFE600',
    '#FF6600', '#B026FF', '#00FF9D', '#FF3366'
  ];

  get effectiveFocusedUserId(): string {
    if (this.isFollowMode) {
      return this.frameFollowedId || this.resolveFollowedId();
    }
    return this.findBoatKey(this.focusedUserId) || this.findBoatKey(this.activeUserId) || this.focusedUserId || this.activeUserId || '';
  }

  get myPlayerRank(): number | null {
    if (!this.activeUserId) return null;
    const index = this.sortedLeaderboard.findIndex((r) => r.userId === this.activeUserId);
    return index >= 0 ? index + 1 : null;
  }

  get myRankBadgeText(): string {
    const rank = this.myPlayerRank;
    const total = this.sortedLeaderboard.length;
    if (!rank) {
      return total > 0 ? `-- / ${total}` : '--';
    }
    return `${this.i18n.formatRankOrdinal(rank)} / ${total}`;
  }

  public getRacerRank(userId: string): { rank: number; medal: string | null; label: string; color: string } | null {
    if (!userId) return null;
    let rankIndex = this.sortedLeaderboard.findIndex((r) => r.userId === userId);

    if (rankIndex < 0 && this.boatsMap.has(userId)) {
      const myBoat = this.boatsMap.get(userId)!;
      let aheadCount = 0;
      this.boatsMap.forEach((b) => {
        if (b.userId !== userId && b.currentDisplayDist > myBoat.currentDisplayDist) {
          aheadCount++;
        }
      });
      rankIndex = aheadCount;
    }

    if (rankIndex < 0) return null;
    const rank = rankIndex + 1;
    let medal: string | null = null;
    const label = this.i18n.formatRankOrdinal(rank);
    let color = '#00f0ff';

    if (rank === 1) {
      medal = '🥇';
      color = '#ffd700';
    } else if (rank === 2) {
      medal = '🥈';
      color = '#e2e8f0';
    } else if (rank === 3) {
      medal = '🥉';
      color = '#cd7f32';
    }

    return { rank, medal, label, color };
  }

  private isSameUserId(a?: string, b?: string): boolean {
    if (!a || !b) return false;
    return a === b || a.trim().toLowerCase() === b.trim().toLowerCase();
  }

  private findBoatKey(userId?: string): string {
    if (!userId) return '';
    if (this.boatsMap.has(userId)) return userId;
    const lower = userId.trim().toLowerCase();
    for (const key of this.boatsMap.keys()) {
      if (key.trim().toLowerCase() === lower) return key;
    }
    return '';
  }

  private getPreAbandonBlinkState(
    boat: BoatRenderState,
    nowMs: number,
    nowSec: number
  ): { isBlinking: boolean; alpha: number; haloAlpha: number } {
    if (
      !this.isRaceActive ||
      boat.isBot ||
      boat.status === 'abandoned' ||
      boat.status === 'finished' ||
      boat.inactivityRemainingSec === undefined
    ) {
      return { isBlinking: false, alpha: 1, haloAlpha: 0 };
    }
    const elapsedSinceSyncSec = boat.inactivityUpdatedAtMs
      ? Math.max(0, (nowMs - boat.inactivityUpdatedAtMs) / 1000)
      : 0;
    const remSec = Math.max(0, boat.inactivityRemainingSec - elapsedSinceSyncSec);
    if (remSec > 10) {
      return { isBlinking: false, alpha: 1, haloAlpha: 0 };
    }
    const urgency = Math.min(1, Math.max(0, (10 - remSec) / 10));
    const freqHz = 1.2 + urgency * 5.3;
    const pulse = 0.5 + 0.5 * Math.sin(nowSec * freqHz * Math.PI * 2);
    return {
      isBlinking: true,
      alpha: 0.22 + 0.78 * pulse,
      haloAlpha: 0.35 + 0.65 * (1 - pulse),
    };
  }

  /** Cible par défaut : kayak choisi, sinon mon kayak (participant), sinon le leader (spectateur) */
  private resolveFollowedId(): string {
    const selected = this.followedBoatId();
    const selectedKey = this.findBoatKey(selected);
    if (selectedKey) return selectedKey;
    const activeKey = this.findBoatKey(this.activeUserId);
    if (activeKey) {
      this.wasParticipantInRace = true;
      return activeKey;
    }
    // Ne jamais basculer sur le leader si l'utilisateur est participant à la course
    if (this.wasParticipantInRace && this.activeUserId) {
      return this.activeUserId;
    }
    let leader: BoatRenderState | null = null;
    for (const b of this.boatsMap.values()) {
      if (!leader || b.currentDisplayDist > leader.currentDisplayDist) leader = b;
    }
    return leader ? leader.userId : '';
  }

  private refreshParticipation(): void {
    const activeKey = this.findBoatKey(this.activeUserId);
    if (activeKey) {
      this.wasParticipantInRace = true;
    }
    this.isParticipant.set(!!activeKey || this.wasParticipantInRace);
    const selected = this.followedBoatId();
    if (selected && !this.findBoatKey(selected) && !this.isSameUserId(selected, this.activeUserId) && this.boatsMap.size > 0) {
      this.followedBoatId.set('');
    }
  }

  /** Changement de kayak suivi en 1 clic (canevas, mini-map, badge hors-champ) */
  public onFollowSelect(userId: string): void {
    if (!userId) return;
    this.followedBoatId.set(userId);
    this.pendingVerticalCenter = true;
    this.scrollVelocityY = 0;
    this.racerSelected.emit(userId);
  }

  public recenterOnMyBoat(): void {
    if (!this.activeUserId) return;
    this.followedBoatId.set(this.activeUserId);
    this.pendingVerticalCenter = true;
    this.scrollVelocityY = 0;
    this.racerSelected.emit(this.activeUserId);
  }

  public scrollToFollowedBoat(): void {
    this.pendingVerticalCenter = true;
    this.scrollVelocityY = 0;
    this.lastUserScrollTime = 0;
  }

  /**
   * Calcule la géométrie verticale des couloirs horizontaux (partagée entre rendu et hit-testing).
   * En smartphone paysage (max-height: 500px), applique un dimensionnement dynamique borné
   * [48px..110px] qui remplit 100 % du bassin pour peu de rameurs et reste scrollable à 30+ rameurs.
   */
  public computeHorizontalLaneLayout(
    h: number,
    boatCount: number,
    isCompact: boolean,
    followMode: boolean,
    zoom: number
  ): {
    isMobileLandscape: boolean;
    topOffset: number;
    bottomPad: number;
    availableLaneH: number;
    laneH: number;
    lanesOriginY: number;
    totalTrackH: number;
  } {
    const isMobileLandscape = this.isMobileLandscape;
    const baseTopOffset = isMobileLandscape ? 22 : (isCompact ? 38 : 46);
    const topOffset = baseTopOffset + (followMode ? this.minimapHeight : 0);
    const bottomPad = isMobileLandscape ? 4 : (isCompact ? 12 : 20);
    const availableLaneH = Math.max(20, h - topOffset - bottomPad);
    const safeCount = Math.max(1, boatCount);

    if (isMobileLandscape) {
      const idealLaneH = availableLaneH / safeCount;
      const baseLaneH = Math.max(
        RegattaCanvasComponent.MOBILE_LANDSCAPE_MIN_LANE_H,
        Math.min(RegattaCanvasComponent.MOBILE_LANDSCAPE_MAX_LANE_H, idealLaneH)
      );
      const laneH = zoom > 1
        ? Math.max(baseLaneH * zoom * 0.95, baseLaneH + (zoom - 1) * 16)
        : baseLaneH;
      const lanesContentH = safeCount * laneH;
      const laneStartOffsetY = lanesContentH < availableLaneH
        ? Math.floor((availableLaneH - lanesContentH) / 2)
        : 0;
      const lanesOriginY = topOffset + laneStartOffsetY;
      const totalTrackH = lanesOriginY + lanesContentH + bottomPad;
      return { isMobileLandscape, topOffset, bottomPad, availableLaneH, laneH, lanesOriginY, totalTrackH };
    }

    const isDesktop = this.isDesktopViewport && !isMobileLandscape;
    const minLaneH = isDesktop ? RegattaCanvasComponent.DESKTOP_MIN_LANE_H : 34;
    const baseMaxLaneH = isDesktop ? RegattaCanvasComponent.DESKTOP_MAX_LANE_H : 48;
    const baseLaneH = Math.max(minLaneH, Math.min(baseMaxLaneH, availableLaneH / safeCount));
    const laneH = zoom > 1
      ? Math.max(baseLaneH * zoom * 0.95, baseLaneH + (zoom - 1) * 22)
      : baseLaneH;
    const lanesContentH = safeCount * laneH;
    const laneStartOffsetY = isDesktop && lanesContentH < availableLaneH
      ? Math.floor((availableLaneH - lanesContentH) / 2)
      : 0;
    const lanesOriginY = topOffset + laneStartOffsetY;
    const totalTrackH = lanesOriginY + lanesContentH + bottomPad;
    return { isMobileLandscape, topOffset, bottomPad, availableLaneH, laneH, lanesOriginY, totalTrackH };
  }

  private landscapeMediaQuery: MediaQueryList | null = null;

  ngAfterViewInit(): void {
    const canvas = this.canvasRef.nativeElement;
    this.ctx = canvas.getContext('2d');
    this.scheduleMultiStageResize();

    if (typeof ResizeObserver !== 'undefined') {
      this.resizeObserver = new ResizeObserver(() => this.resizeCanvas());
      this.resizeObserver.observe(this.wrapperRef.nativeElement);
    }
    window.addEventListener('resize', this.onResize);
    window.addEventListener('orientationchange', this.onOrientationChange);
    try {
      const screenOrient: any = typeof screen !== 'undefined' ? (screen as any).orientation : null;
      if (screenOrient && typeof screenOrient.addEventListener === 'function') {
        screenOrient.addEventListener('change', this.onOrientationChange);
      }
    } catch {}
    try {
      if (typeof window.matchMedia === 'function') {
        this.landscapeMediaQuery = window.matchMedia('(orientation: landscape)');
        if (typeof this.landscapeMediaQuery.addEventListener === 'function') {
          this.landscapeMediaQuery.addEventListener('change', this.onOrientationChange);
        } else if (typeof (this.landscapeMediaQuery as any).addListener === 'function') {
          (this.landscapeMediaQuery as any).addListener(this.onOrientationChange);
        }
      }
    } catch {}
    canvas.addEventListener('wheel', this.onCanvasWheel, { passive: false });
    this.startRenderLoop();
  }

  ngOnChanges(changes: SimpleChanges): void {
    if (changes['targetDistance'] && !changes['targetDistance'].firstChange) {
      this.clearAllBoats();
      this.localChronoAnchorMs = null;
      this.localChronoMaxSec = 0;
      this.watermarkSideState = 'front';
      this.bubbleSideHysteresis.clear();
    }
    if ((changes['isRaceActive'] || changes['raceElapsedTimeSeconds']) && !this.isRaceActive && (this.raceElapsedTimeSeconds || 0) <= 0) {
      this.localChronoAnchorMs = null;
      this.localChronoMaxSec = 0;
      this.watermarkSideState = 'front';
      this.bubbleSideHysteresis.clear();
    }
    if (changes['regattaPreferences']) {
      this.watermarkSideState = 'front';
      this.bubbleSideHysteresis.clear();
    }
    if (changes['racers'] && this.racers) {
      this.syncRacersData();
      this.updateLeaderboard();
      if (this.isDesktopViewport && this.boatsMap.size !== this.lastDesktopSizedBoatCount) {
        this.resizeCanvas();
      }
    }
    if (changes['myKayakCustomization'] && this.activeUserId) {
      const myBoat = this.boatsMap.get(this.activeUserId);
      if (myBoat && this.myKayakCustomization) {
        myBoat.kayak = this.myKayakCustomization;
      }
    }
    if (changes['zoomLevel']) {
      this.resizeCanvas();
    }
    if (changes['lockedOrientation']) {
      this.scheduleMultiStageResize();
    }
    if (changes['focusedUserId']) {
      this.followedBoatId.set(this.focusedUserId || '');
      this.pendingVerticalCenter = true;
      this.scrollVelocityY = 0;
    }
    if (changes['racers'] || changes['activeUserId']) {
      this.refreshParticipation();
    }
  }

  ngOnDestroy(): void {
    this.clearLaneModeCollapseTimer();
    if (this.animFrameId) {
      cancelAnimationFrame(this.animFrameId);
    }
    if (this.resizeObserver) {
      this.resizeObserver.disconnect();
      this.resizeObserver = null;
    }
    window.removeEventListener('resize', this.onResize);
    window.removeEventListener('orientationchange', this.onOrientationChange);
    try {
      const screenOrient: any = typeof screen !== 'undefined' ? (screen as any).orientation : null;
      if (screenOrient && typeof screenOrient.removeEventListener === 'function') {
        screenOrient.removeEventListener('change', this.onOrientationChange);
      }
    } catch {}
    try {
      if (this.landscapeMediaQuery) {
        if (typeof this.landscapeMediaQuery.removeEventListener === 'function') {
          this.landscapeMediaQuery.removeEventListener('change', this.onOrientationChange);
        } else if (typeof (this.landscapeMediaQuery as any).removeListener === 'function') {
          (this.landscapeMediaQuery as any).removeListener(this.onOrientationChange);
        }
        this.landscapeMediaQuery = null;
      }
    } catch {}
    const canvas = this.canvasRef?.nativeElement;
    if (canvas) {
      canvas.removeEventListener('wheel', this.onCanvasWheel);
    }
  }

  public onCanvasPointerDown(event: PointerEvent): void {
    if (event.button !== 0 && event.pointerType === 'mouse') return;
    this.pointerStartY = event.clientY;
    this.pointerStartX = event.clientX;
    this.startScrollY = this.scrollY;
    this.startScrollX = this.scrollX;
    this.scrollVelocityY = 0;
    this.lastPointerMoveY = event.clientY;
    this.lastPointerMoveTimeMs = performance.now();
    this.isPointerDragging = true;
    this.hasScrolledWhileDragging = false;
    try {
      (event.target as HTMLElement).setPointerCapture(event.pointerId);
    } catch {}
  }

  public onCanvasPointerMove(event: PointerEvent): void {
    if (!this.isPointerDragging) return;
    if (this.isVerticalPortrait) {
      const dx = event.clientX - this.pointerStartX;
      if (Math.abs(dx) > 4) {
        this.hasScrolledWhileDragging = true;
        this.lastUserScrollTime = Date.now();
        if (this.maxScrollX > 0) {
          this.scrollX = Math.max(0, Math.min(this.maxScrollX, this.startScrollX - dx));
        }
      }
      return;
    }
    const dy = event.clientY - this.pointerStartY;
    if (Math.abs(dy) > 4) {
      this.hasScrolledWhileDragging = true;
      this.lastUserScrollTime = Date.now();
      const nowMs = performance.now();
      const dtMs = Math.max(1, nowMs - this.lastPointerMoveTimeMs);
      const stepDy = event.clientY - this.lastPointerMoveY;
      // Vélocité lissée (px/s) pour inertie tactile fluide au relâchement
      const instVel = (-stepDy / dtMs) * 1000;
      this.scrollVelocityY = this.scrollVelocityY * 0.45 + instVel * 0.55;
      this.lastPointerMoveY = event.clientY;
      this.lastPointerMoveTimeMs = nowMs;
      if (this.maxScrollY > 0) {
        this.scrollY = Math.max(0, Math.min(this.maxScrollY, this.startScrollY - dy));
      }
    }
  }

  public onCanvasPointerUp(event: PointerEvent): void {
    if (!this.isPointerDragging) return;
    this.isPointerDragging = false;
    try {
      const el = event.target as HTMLElement;
      if (el && el.hasPointerCapture(event.pointerId)) {
        el.releasePointerCapture(event.pointerId);
      }
    } catch {}
    if (this.hasScrolledWhileDragging) {
      this.ignoreNextClick = true;
      setTimeout(() => {
        this.ignoreNextClick = false;
      }, 120);
    }
  }

  public onCanvasPointerCancel(event: PointerEvent): void {
    this.isPointerDragging = false;
    this.hasScrolledWhileDragging = false;
  }

  private onCanvasWheel = (event: WheelEvent): void => {
    if (this.isVerticalPortrait) {
      if (this.maxScrollX <= 0) return;
      event.preventDefault();
      this.lastUserScrollTime = Date.now();
      const delta = Math.abs(event.deltaX) > Math.abs(event.deltaY) ? event.deltaX : event.deltaY;
      this.scrollX = Math.max(0, Math.min(this.maxScrollX, this.scrollX + delta));
      return;
    }
    if (this.maxScrollY <= 0) return;
    event.preventDefault();
    this.lastUserScrollTime = Date.now();
    this.scrollY = Math.max(0, Math.min(this.maxScrollY, this.scrollY + event.deltaY));
  };

  public formatGap(racer: LiveRacerMetric, leader: LiveRacerMetric): string {
    if (!racer || !leader || racer.userId === leader.userId) return this.i18n.t('CANVAS_LEADER');
    const leaderDist = Number(leader.dist);
    const racerDist = Number(racer.dist);
    if (!Number.isFinite(leaderDist) || !Number.isFinite(racerDist)) return '--';
    const distDiff = Math.round(leaderDist - racerDist);
    if (distDiff <= 0) return this.i18n.t('CANVAS_LEADER');
    let text = `-${distDiff}m`;
    const split = Number(racer.split);
    if (Number.isFinite(split) && split > 0 && split < 600) {
      const secDiff = (distDiff * split) / 500;
      if (Number.isFinite(secDiff) && secDiff > 0) {
        text += ` (+${secDiff.toFixed(1)}s)`;
      }
    }
    return text;
  }

  /**
   * Retourne le chrono effectif (en secondes) pour le joueur/bateau donné.
   * Synchronisé sur le temps serveur/course avec horloge monotone locale fluide pendant la course,
   * et figé sur le temps d'arrivée dès que le joueur termine.
   */
  private getEffectiveChronoSeconds(boat?: BoatRenderState): number {
    const boatElapsed = typeof boat?.elapsedTime === 'number' && boat.elapsedTime > 0 ? boat.elapsedTime : 0;
    const inputElapsed = typeof this.raceElapsedTimeSeconds === 'number' && this.raceElapsedTimeSeconds > 0 ? this.raceElapsedTimeSeconds : 0;

    // Hors course active (ligne de départ / lobby / compte à rebours) :
    // n'afficher un chrono figé que si le parent fournit explicitement un temps post-course (> 0).
    // Sinon, forcer strictement 0:00 sur la ligne de départ.
    if (!this.isRaceActive) {
      if (inputElapsed > 0) {
        return inputElapsed;
      }
      this.localChronoAnchorMs = null;
      this.localChronoMaxSec = 0;
      return 0;
    }

    if (boat?.status === 'finished') {
      const finishSec = boatElapsed > 0 ? boatElapsed : Math.max(inputElapsed, this.localChronoMaxSec);
      return Math.max(0, finishSec);
    }

    const now = Date.now();
    const serverSec = Math.max(0, inputElapsed, boatElapsed);
    if (this.localChronoAnchorMs === null) {
      this.localChronoAnchorMs = now - serverSec * 1000;
      this.localChronoMaxSec = Math.max(this.localChronoMaxSec, serverSec);
    }
    const localElapsed = Math.max(0, Math.floor((now - this.localChronoAnchorMs) / 1000));
    if (serverSec > localElapsed + 2) {
      this.localChronoAnchorMs = now - serverSec * 1000;
    }
    const effective = Math.max(this.localChronoMaxSec, localElapsed, serverSec);
    this.localChronoMaxSec = effective;
    return effective;
  }

  public formatMetricValue(key: RegattaMetricKey | undefined, boat: BoatRenderState): string {
    if (!key || key === 'none') return '';
    const target = this.targetDistance || 2000;
    switch (key) {
      case 'chrono': {
        const totalSec = Math.max(0, Math.floor(this.getEffectiveChronoSeconds(boat)));
        const mins = Math.floor(totalSec / 60);
        const secs = totalSec % 60;
        return `${mins}:${secs < 10 ? '0' : ''}${secs}`;
      }
      case 'power': {
        return `${Math.round(boat.watts || 0)}W`;
      }
      case 'spm': {
        return `${Math.round(boat.spm || 0)} spm`;
      }
      case 'speed': {
        if (boat.splitSec > 0 && boat.splitSec < 600) {
          const kmh = (500 / boat.splitSec) * 3.6;
          return `${kmh.toFixed(1)} km/h`;
        }
        return '0.0 km/h';
      }
      case 'pace': {
        if (boat.splitSec > 0 && boat.splitSec < 600) {
          const m = Math.floor(boat.splitSec / 60);
          const s = Math.floor(boat.splitSec % 60);
          return `${m}:${s < 10 ? '0' : ''}${s}/500m`;
        }
        return '--/500m';
      }
      case 'position': {
        const r = this.getRacerRank(boat.userId);
        if (!r) return '--';
        return r.medal ? `${r.medal} ${r.label}` : r.label;
      }
      case 'distRemaining': {
        const displayDist = Math.max(0, Math.min(target, boat.currentDisplayDist));
        const remainingDist = Math.max(0, Math.round(target - displayDist));
        return remainingDist > 0 ? `${remainingDist}m` : this.i18n.t('FINISH_ARRIVED');
      }
      case 'distCovered': {
        const displayDist = Math.max(0, Math.min(target, boat.currentDisplayDist));
        return `${Math.round(displayDist)}m`;
      }
      case 'distToLeader': {
        const leader = this.sortedLeaderboard[0];
        if (!leader || leader.userId === boat.userId) return this.i18n.t('CANVAS_LEADER');
        const leaderBoat = this.boatsMap.get(leader.userId);
        const leaderDist = leaderBoat ? leaderBoat.currentDisplayDist : (leader.dist || 0);
        const gapM = Math.max(0, Math.round(leaderDist - boat.currentDisplayDist));
        return gapM > 0 ? `-${gapM}m` : this.i18n.t('CANVAS_LEADER');
      }
      case 'distToPrev': {
        const rankIdx = this.sortedLeaderboard.findIndex((b) => b.userId === boat.userId);
        if (rankIdx <= 0) return this.i18n.t('CANVAS_LDR_SHORT');
        const prev = this.sortedLeaderboard[rankIdx - 1];
        const prevBoat = prev ? this.boatsMap.get(prev.userId) : undefined;
        const prevDist = prevBoat ? prevBoat.currentDisplayDist : (prev?.dist || 0);
        const gap = Math.max(0, Math.round(prevDist - boat.currentDisplayDist));
        return `-${gap}m`;
      }
      case 'distToNext': {
        const rankIdx = this.sortedLeaderboard.findIndex((b) => b.userId === boat.userId);
        if (rankIdx < 0 || rankIdx >= this.sortedLeaderboard.length - 1) return this.i18n.t('CANVAS_FIN_SHORT');
        const next = this.sortedLeaderboard[rankIdx + 1];
        const nextBoat = next ? this.boatsMap.get(next.userId) : undefined;
        const nextDist = nextBoat ? nextBoat.currentDisplayDist : (next?.dist || 0);
        const gap = Math.max(0, Math.round(boat.currentDisplayDist - nextDist));
        return `+${gap}m`;
      }
      case 'force': {
        const forceN = Math.round((boat.watts || 0) * 1.5);
        return `${forceN}N`;
      }
      case 'work': {
        const workJ = Math.round((boat.watts || 0) * 2.2);
        return `${workJ}J`;
      }
      case 'avgPower': {
        return `${Math.round(boat.watts || 0)}W`;
      }
      case 'avgSpeed': {
        if (boat.splitSec > 0 && boat.splitSec < 600) {
          return `${((500 / boat.splitSec) * 3.6).toFixed(1)} km/h`;
        }
        return '0.0 km/h';
      }
      case 'avgPace': {
        if (boat.splitSec > 0 && boat.splitSec < 600) {
          const m = Math.floor(boat.splitSec / 60);
          const s = Math.floor(boat.splitSec % 60);
          return `${m}:${s < 10 ? '0' : ''}${s}`;
        }
        return '--';
      }
      case 'heartRate': {
        const hr = Math.round(Number(boat.heartRate || 0));
        return hr > 0 ? `${hr} bpm` : '-- bpm';
      }
      case 'calories': {
        const kcal = Math.max(0, Math.round(Number(boat.calories || 0)));
        return `${kcal} kcal`;
      }
      default:
        return '';
    }
  }

  public selectRacerToFollow(userId: string): void {
    if (this.isFollowMode) this.followedBoatId.set(userId);
    this.racerSelected.emit(userId);
  }

  public isBotBoat(boat: BoatRenderState | null | undefined): boolean {
    if (!boat) return false;
    return Boolean(
      boat.isBot ||
      String(boat.userId || '').toLowerCase().startsWith('bot_') ||
      /\(bot\)/i.test(String(boat.name || ''))
    );
  }

  public canClaimBoat(boat: BoatRenderState | null | undefined): boolean {
    if (!this.canSelectKayak || !boat) return false;
    if (this.isBotBoat(boat)) return false;
    if (boat.isPaired || (boat as any).deviceToken) return false;
    return true;
  }

  public claimSelectedKayak(userId: string): void {
    const boat = this.boatsMap.get(userId) || this.selectedKayakForClaim;
    if (!this.canClaimBoat(boat)) {
      this.selectedKayakForClaim = null;
      return;
    }
    this.kayakClaimed.emit(userId);
    this.selectedKayakForClaim = null;
  }

  public onCanvasClick(event: MouseEvent): void {
    if (this.ignoreNextClick) {
      this.ignoreNextClick = false;
      return;
    }
    const canvas = this.canvasRef?.nativeElement;
    const wrapper = this.wrapperRef?.nativeElement;
    if (!canvas || !wrapper || this.boatsMap.size === 0) return;

    const rect = canvas.getBoundingClientRect();
    const clickX = event.clientX - rect.left;
    const clickY = event.clientY - rect.top;
    const followMode = this.isFollowMode;

    if (followMode) {
      const hit = this.offscreenHits.find(
        (hb) => clickX >= hb.x && clickX <= hb.x + hb.w && clickY >= hb.y && clickY <= hb.y + hb.h
      );
      if (hit) {
        this.selectedKayakForClaim = null;
        this.onFollowSelect(hit.userId);
        return;
      }
    }

    if (this.isVerticalPortrait) {
      const { visibleBoats } = this.getVisibleBoatsWindow();
      const maxAssigned = visibleBoats.reduce((max, b) => Math.max(max, b.assignedLane || b.lane || 1), visibleBoats.length);
      const boatCount = Math.max(1, Math.max(visibleBoats.length, maxAssigned));
      const rightOffset = followMode ? this.minimapWidth : 0;
      const leftPad = 12;
      const rightPad = 12;
      const availW = Math.max(46, this.cssWidth - rightOffset - leftPad - rightPad);
      const laneW = Math.max(46, availW / boatCount);
      const topPad = followMode ? 0 : 42;
      const bottomPad = followMode ? 0 : 44;
      const trackH = followMode ? Math.max(1, this.targetDistance || 2000) * PIXELS_PER_METER : Math.max(120, this.cssHeight - topPad - bottomPad);
      const bottomY = this.cssHeight - bottomPad;
      const hullRx = 22;

      let foundBoat: BoatRenderState | null = null;
      for (let idx = 0; idx < visibleBoats.length; idx++) {
        const boat = visibleBoats[idx];
        const effectiveLaneIdx = this.dynamicLaneMode
          ? (boat.currentLaneIndex !== undefined ? Math.min(boatCount - 1, Math.max(0, boat.currentLaneIndex)) : idx)
          : Math.max(0, (boat.assignedLane || boat.lane || 1) - 1);
        const bx = leftPad + (effectiveLaneIdx + 0.5) * laneW - this.scrollX;
        const by = followMode
          ? boatScreenY(boat.currentDisplayDist, this.cameraX, this.cssHeight) + hullRx
          : bottomY - trackH * Math.min(1.0, Math.max(0, boat.currentDisplayDist / (this.targetDistance || 2000))) + hullRx;
        if (Math.abs(clickX - bx) <= Math.max(24, laneW * 0.6) && Math.abs(clickY - by) <= 56) {
          foundBoat = boat;
          break;
        }
      }
      if (foundBoat && followMode && !this.canClaimBoat(foundBoat)) {
        this.selectedKayakForClaim = null;
        this.onFollowSelect(foundBoat.userId);
      } else if (foundBoat) {
        this.selectedKayakForClaim = foundBoat;
        this.claimPopupPos = {
          x: Math.max(10, Math.min(this.cssWidth - 220, clickX - 80)),
          y: Math.max(10, Math.min(this.cssHeight - 80, clickY - 45))
        };
      } else {
        this.selectedKayakForClaim = null;
      }
      return;
    }

    const zoom = this.effectiveZoomLevel;
    const { visibleBoats } = this.getVisibleBoatsWindow();
    const maxAssigned = visibleBoats.reduce((max, b) => Math.max(max, b.assignedLane || b.lane || 1), visibleBoats.length);
    const boatCount = Math.max(1, Math.max(visibleBoats.length, maxAssigned));

    const isCompact = this.cssWidth < 520;
    const baseMarginX = isCompact ? 76 : 112;
    const marginX = followMode ? 0 : Math.round(baseMarginX + (zoom - 1) * (isCompact ? 12 : 18));
    const rightPad = isCompact ? 34 : 52;
    const trackW = followMode ? Math.max(1, this.targetDistance || 2000) * PIXELS_PER_METER : Math.max(120, this.cssWidth - marginX - rightPad);

    const layout = this.computeHorizontalLaneLayout(this.cssHeight, boatCount, isCompact, followMode, zoom);
    const { isMobileLandscape, laneH, lanesOriginY } = layout;

    const landscapeLaneFactor = isMobileLandscape
      ? Math.min(1.28, Math.max(1, 1 + ((Math.min(laneH, 84) - 48) / 36) * 0.28))
      : 1;
    const boatScale = zoom > 1 ? Math.min(2.1, 1 + (zoom - 1) * 0.42) : (isMobileLandscape ? landscapeLaneFactor : 1);
    const kScale = followMode
      ? (isCompact ? 1.32 : 1.55) * (isMobileLandscape ? Math.min(1.18, landscapeLaneFactor) : 1)
      : boatScale;
    const hullRx = (isCompact ? 17 : 21) * kScale;

    let foundBoat: BoatRenderState | null = null;

    for (let idx = 0; idx < visibleBoats.length; idx++) {
      const boat = visibleBoats[idx];
      const effectiveLaneIdx = zoom > 1
        ? idx
        : (this.dynamicLaneMode
            ? (boat.currentLaneIndex !== undefined ? Math.min(boatCount - 1, Math.max(0, boat.currentLaneIndex)) : idx)
            : Math.max(0, (boat.assignedLane || boat.lane || 1) - 1));
      const y = lanesOriginY + (effectiveLaneIdx + 0.5) * laneH - this.scrollY;
      const progress = Math.min(1.0, Math.max(0, boat.currentDisplayDist / (this.targetDistance || 2000)));
      const rawX = marginX + trackW * progress - hullRx;
      const x = rawX - this.cameraX;

      if (Math.abs(clickY - y) <= laneH * 0.75 && Math.abs(clickX - x) <= (followMode ? 80 : 60 * Math.min(1.8, zoom))) {
        foundBoat = boat;
        break;
      }
    }

    if (foundBoat && followMode && !this.canClaimBoat(foundBoat)) {
      this.selectedKayakForClaim = null;
      this.onFollowSelect(foundBoat.userId);
    } else if (foundBoat) {
      this.selectedKayakForClaim = foundBoat;
      this.claimPopupPos = {
        x: Math.max(10, Math.min(this.cssWidth - 220, clickX - 80)),
        y: Math.max(10, Math.min(this.cssHeight - 80, clickY - 45))
      };
    } else {
      this.selectedKayakForClaim = null;
    }
  }

  private onResize = () => {
    this.resizeCanvas();
  };

  private onOrientationChange = () => {
    this.scheduleMultiStageResize();
  };

  private scheduleMultiStageResize(): void {
    this.resizeCanvas();
    if (typeof window !== 'undefined') {
      try { window.requestAnimationFrame(() => this.resizeCanvas()); } catch {}
      setTimeout(() => this.resizeCanvas(), 100);
      setTimeout(() => this.resizeCanvas(), 250);
      setTimeout(() => this.resizeCanvas(), 500);
    }
  }

  private resizeCanvas(): void {
    const wrapper = this.wrapperRef?.nativeElement;
    const canvas = this.canvasRef?.nativeElement;
    if (!canvas) return;

    const maxAssigned = Array.from(this.boatsMap.values()).reduce((max, b) => Math.max(max, b.assignedLane || b.lane || 1), this.boatsMap.size);
    const boatCount = Math.max(1, Math.max(this.boatsMap.size, maxAssigned));
    const viewportIsLandscape = typeof window !== 'undefined' && window.innerWidth > window.innerHeight;
    const isLandscape = this.lockedOrientation
      ? this.lockedOrientation === 'landscape'
      : viewportIsLandscape;
    const isConstrainedHeight = typeof window !== 'undefined' && (
      window.innerHeight <= 650 ||
      (typeof screen !== 'undefined' && Math.min(screen.width || 0, screen.height || 0) <= 650)
    );
    const isInPureRegattaMode = Boolean(wrapper?.closest?.('.game-container.pure-screen-active, .game-container.rigid-viewport, .game-container.mobile-fullscreen-view'));
    const isSmallLandscape = (isLandscape && isConstrainedHeight) || isInPureRegattaMode;

    if (wrapper) {
      if (isSmallLandscape) {
        wrapper.style.minHeight = '0px';
        wrapper.style.height = '';
      } else if (this.isDesktopViewport) {
        // Hauteur dynamique bornée sur Desktop : 2-5 rameurs sans grand vide, 6+ plafonné à ~460px avec scroll
        const idealLaneH = Math.max(
          RegattaCanvasComponent.DESKTOP_MIN_LANE_H,
          Math.min(RegattaCanvasComponent.DESKTOP_MAX_LANE_H, Math.floor(340 / boatCount))
        );
        const chromeH = 46 + (this.isFollowMode ? this.minimapHeight : 0) + 20;
        const dynamicDesktopH = Math.max(196, Math.min(460, chromeH + boatCount * idealLaneH));
        wrapper.style.minHeight = `${dynamicDesktopH}px`;
        wrapper.style.height = `${dynamicDesktopH}px`;
        this.lastDesktopSizedBoatCount = boatCount;
      } else {
        const dynamicMinHeight = Math.max(160, Math.min(600, 40 + boatCount * 32));
        wrapper.style.minHeight = `${dynamicMinHeight}px`;
        wrapper.style.height = '';
      }
    }

    const dpr = typeof window !== 'undefined' ? Math.min(window.devicePixelRatio || 1, 2) : 1;
    const width = Math.max(260, wrapper?.clientWidth || 900);
    const height = Math.max(isSmallLandscape ? 60 : 160, wrapper?.clientHeight || (isSmallLandscape ? 100 : 260));

    this.cssWidth = width;
    this.cssHeight = height;

    canvas.width = Math.round(width * dpr);
    canvas.height = Math.round(height * dpr);

    if (this.ctx) {
      this.ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    }
  }

  public clearAllBoats(): void {
    this.boatsMap.clear();
    this.cameraInit = false;
    this.wasParticipantInRace = false;
    this.visibleBoatsCount = 0;
    this.totalBoatsCount = 0;
  }

  /**
   * Calcule la vitesse instantanée physique (m/s) à partir des données FTMS du rameur (Puissance Watts, Allure /500m, Cadence SPM).
   * Formule officielle Concept2 : v = (Watts / 2.80)^(1/3) = 500 / splitSec.
   */
  public computeFtmsTargetSpeedMs(r: {
    watts?: number;
    split?: number;
    spm?: number;
    speedMs?: number;
    status?: string;
    isBot?: boolean;
    dist?: number;
  }): number {
    if (!r || r.status === 'finished' || r.status === 'completed' || r.status === 'abandoned') {
      return 0;
    }
    if (typeof r.speedMs === 'number' && Number.isFinite(r.speedMs) && r.speedMs > 0) {
      return Math.min(8.33, Math.max(0, r.speedMs));
    }
    const watts = Number(r.watts || 0);
    if (watts > 0) {
      return Math.min(8.33, Math.cbrt(Math.min(1200, watts) / 2.80));
    }
    const split = Number(r.split || 0);
    const spm = Number(r.spm || 0);
    if ((r.isBot || spm > 0) && split >= 60 && split <= 360) {
      return Math.min(8.33, 500 / split);
    }
    return 0;
  }

  private syncRacersData(): void {
    if (!this.racers || this.racers.length === 0) {
      this.clearAllBoats();
      return;
    }
    const now = performance.now();
    const activeIds = new Set<string>();
    const usedLanes = new Set<number>();

    this.racers.forEach((r, idx) => {
      const incomingUidLower = String(r.userId || '').trim().toLowerCase();
      if (!incomingUidLower) return;
      const rawDistVal = Number(r.exactDist ?? r.dist ?? 0);
      const safeRawDist = Number.isFinite(rawDistVal) ? Math.max(0, rawDistVal) : 0;
      const clampedDist = this.targetDistance > 0
        ? Math.min(this.targetDistance, safeRawDist)
        : safeRawDist;
      const isFinished = r.status === 'finished' || (r.status as string) === 'completed' || (this.targetDistance > 0 && clampedDist >= this.targetDistance);
      const effectiveDist = isFinished && this.targetDistance > 0 ? this.targetDistance : clampedDist;
      const isBot = Boolean(r.isBot || incomingUidLower.startsWith('bot_') || /\(bot\)/i.test(String(r.name || '')));
      const targetSpeedMs = isFinished
        ? 0
        : this.computeFtmsTargetSpeedMs({
            watts: r.watts,
            split: r.split,
            spm: r.spm,
            speedMs: r.speedMs,
            status: r.status,
            isBot,
            dist: effectiveDist,
          });

      let boat = this.boatsMap.get(r.userId);
      let resolvedBoatKey = r.userId;
      if (!boat) {
        for (const [k, b] of this.boatsMap.entries()) {
          if (String(k || '').trim().toLowerCase() === incomingUidLower) {
            boat = b;
            resolvedBoatKey = k;
            break;
          }
        }
      }
      if (activeIds.has(resolvedBoatKey)) return;
      activeIds.add(resolvedBoatKey);
      const racerKayak = (r.userId === this.activeUserId && this.myKayakCustomization)
        ? this.myKayakCustomization
        : r.kayak;
      let assignedLane = Number(r.lane) > 0 ? Number(r.lane) : (boat?.assignedLane || 0);
      if (assignedLane <= 0 || usedLanes.has(assignedLane)) {
        assignedLane = 1;
        while (usedLanes.has(assignedLane)) {
          assignedLane++;
        }
      }
      usedLanes.add(assignedLane);
      const initialLaneIdx = Math.max(0, assignedLane - 1);

      if (!boat) {
        boat = {
          userId: r.userId,
          name: r.name,
          lane: assignedLane,
          assignedLane: assignedLane,
          dynamicLaneIndex: initialLaneIdx,
          currentLaneIndex: initialLaneIdx,
          currentDisplayDist: effectiveDist,
          targetPacketDist: effectiveDist,
          currentSpeedMs: targetSpeedMs,
          targetSpeedMs: targetSpeedMs,
          splitSec: r.split || 120,
          watts: r.watts || 0,
          spm: r.spm || 0,
          heartRate: r.heartRate,
          calories: r.calories,
          lastPacketTime: now,
          color: this.boatColors[idx % this.boatColors.length],
          status: isFinished ? 'finished' : r.status,
          elapsedTime: (!this.isRaceActive && (this.raceElapsedTimeSeconds || 0) <= 0)
            ? 0
            : (typeof r.elapsedTime === 'number' && r.elapsedTime > 0 ? r.elapsedTime : 0),
          ready: r.ready !== undefined ? r.ready : (r.connectionState !== 'CONNECTED'),
          connectionState: r.connectionState || (r.ready === false ? 'CONNECTED' : 'READY'),
          isBot,
          isPaired: Boolean(r.isPaired),
          kayak: racerKayak,
          inactivityRemainingSec: r.inactivityRemainingSec,
          inactivityUpdatedAtMs: r.inactivityRemainingSec !== undefined ? now : undefined
        };
        this.boatsMap.set(r.userId, boat);
      } else {
        const isGarminTech = (n: string) => n.startsWith('Garmin_') || n.startsWith('fenix') || n.startsWith('forerunner');
        if (r.name && (!boat.name || !isGarminTech(r.name) || isGarminTech(boat.name))) {
          boat.name = r.name;
        }
        if (assignedLane > 0) {
          boat.lane = assignedLane;
          boat.assignedLane = assignedLane;
        }
        boat.isBot = isBot;
        boat.isPaired = Boolean(r.isPaired);
        boat.status = isFinished ? 'finished' : r.status;
        if (!this.isRaceActive && (this.raceElapsedTimeSeconds || 0) <= 0) {
          boat.elapsedTime = 0;
        } else if (typeof r.elapsedTime === 'number') {
          boat.elapsedTime = Math.max(0, r.elapsedTime);
        }
        boat.kayak = racerKayak;

        const prevTargetDist = boat.targetPacketDist;
        const dtPacketSec = Math.max(0.05, (now - (boat.lastPacketTime || now)) / 1000);

        // Protection anti-recul : la distance cible ne régresse jamais, sauf réinitialisation de course (r.dist === 0)
        if (safeRawDist === 0 && boat.targetPacketDist > 50 && !isFinished) {
          boat.targetPacketDist = 0;
          boat.currentDisplayDist = 0;
          boat.currentSpeedMs = 0;
          boat.targetSpeedMs = 0;
        } else if (isFinished && this.targetDistance > 0) {
          boat.targetPacketDist = this.targetDistance;
          boat.currentDisplayDist = this.targetDistance;
          boat.currentSpeedMs = 0;
          boat.targetSpeedMs = 0;
        } else {
          boat.targetPacketDist = this.targetDistance > 0
            ? Math.min(this.targetDistance, effectiveDist)
            : effectiveDist;
        }

        const packetDeltaM = Math.max(0, boat.targetPacketDist - prevTargetDist);
        const packetHasProgress = packetDeltaM > 0.01;
        const packetHasFtmsEffort = (r.watts || 0) > 0 || (r.spm || 0) > 0 || (typeof r.speedMs === 'number' && r.speedMs > 0);

        if (isFinished) {
          boat.targetSpeedMs = 0;
          boat.currentSpeedMs = 0;
        } else if (targetSpeedMs > 0) {
          boat.targetSpeedMs = targetSpeedMs;
        } else if (packetHasProgress && dtPacketSec <= 4.0) {
          // Si le paquet avance en distance sans Watts explicites, dériver la vitesse de l'écart
          boat.targetSpeedMs = Math.min(8.33, packetDeltaM / dtPacketSec);
        } else if (!packetHasFtmsEffort) {
          boat.targetSpeedMs = 0;
        }

        boat.splitSec = r.split > 0 ? r.split : boat.splitSec;
        boat.watts = r.watts;
        boat.spm = r.spm;
        if (r.heartRate !== undefined) {
          boat.heartRate = r.heartRate;
        }
        if (r.calories !== undefined) {
          boat.calories = r.calories;
        }
        if (packetHasProgress || packetHasFtmsEffort || !this.isRaceActive) {
          boat.lastPacketTime = now;
        }
        boat.color = this.boatColors[idx % this.boatColors.length];
        boat.ready = r.ready !== undefined ? r.ready : (r.connectionState !== 'CONNECTED');
        boat.connectionState = r.connectionState || (r.ready === false ? 'CONNECTED' : 'READY');
        if (r.inactivityRemainingSec !== undefined) {
          boat.inactivityRemainingSec = r.inactivityRemainingSec;
          boat.inactivityUpdatedAtMs = now;
        } else if (packetHasProgress || packetHasFtmsEffort || !this.isRaceActive || isFinished || r.status === 'abandoned') {
          boat.inactivityRemainingSec = undefined;
          boat.inactivityUpdatedAtMs = undefined;
        }
      }
    });

    // Maintien persistant des kayaks sur la ligne de départ et délai de grâce anti-clignotement (8s avant départ, 3s en course)
    const gracePeriodMs = this.isRaceActive ? 3000 : 8000;
    for (const [existingId, boat] of Array.from(this.boatsMap.entries())) {
      if (!activeIds.has(existingId)) {
        // Ne jamais supprimer le kayak du joueur actif ni un kayak abandonné pendant une course active
        if (this.isRaceActive && (this.isSameUserId(existingId, this.activeUserId) || boat.status === 'abandoned')) {
          let safeRetainedLane = Number(boat.assignedLane || boat.lane) || 1;
          if (usedLanes.has(safeRetainedLane)) {
            safeRetainedLane = 1;
            while (usedLanes.has(safeRetainedLane)) {
              safeRetainedLane++;
            }
            boat.lane = safeRetainedLane;
            boat.assignedLane = safeRetainedLane;
          }
          usedLanes.add(safeRetainedLane);
          continue;
        }
        const timeSinceLastPacket = now - (boat.lastPacketTime || 0);
        if (timeSinceLastPacket > gracePeriodMs) {
          this.boatsMap.delete(existingId);
        } else {
          let safeGraceLane = Number(boat.assignedLane || boat.lane) || 1;
          if (usedLanes.has(safeGraceLane)) {
            safeGraceLane = 1;
            while (usedLanes.has(safeGraceLane)) {
              safeGraceLane++;
            }
            boat.lane = safeGraceLane;
            boat.assignedLane = safeGraceLane;
          }
          usedLanes.add(safeGraceLane);
        }
      }
    }
  }

  private updateLeaderboard(): void {
    this.sortedLeaderboard = [...this.racers].sort((a, b) =>
      compareRacersForRanking(a, b, this.targetDistance || 0)
    );
  }

  private startRenderLoop = () => {
    const render = (timestamp: number) => {
      const deltaT = Math.min(0.1, Math.max(0, (timestamp - this.lastFrameTimestamp) / 1000));
      this.lastFrameTimestamp = timestamp;
      this.frameDeltaT = deltaT;

      this.updateBoatsPhysics(deltaT);
      this.drawCanvasScene();

      this.animFrameId = requestAnimationFrame(render);
    };
    this.animFrameId = requestAnimationFrame(render);
  };

  private updateDynamicLanes(): void {
    if (this.boatsMap.size <= 1) return;

    const boatsList = Array.from(this.boatsMap.values());
    const laneIndexSet = new Set(boatsList.map((b) => b.dynamicLaneIndex));

    // Si les indices dynamiques ne sont pas encore tous uniques
    if (laneIndexSet.size !== boatsList.length) {
      boatsList.sort((a, b) => {
        const isFinA = a.status === 'finished' ? 1 : 0;
        const isFinB = b.status === 'finished' ? 1 : 0;
        if (isFinA !== isFinB) return isFinB - isFinA;
        if (Math.abs(b.currentDisplayDist - a.currentDisplayDist) > 0.1) {
          return b.currentDisplayDist - a.currentDisplayDist;
        }
        return (a.assignedLane || 1) - (b.assignedLane || 1);
      });
      boatsList.forEach((b, i) => {
        b.dynamicLaneIndex = i;
        if (b.currentLaneIndex === undefined) {
          b.currentLaneIndex = i;
        }
      });
      return;
    }

    // Classer par couloir actuel (0 = L1 en tête, 1 = L2, etc.)
    boatsList.sort((a, b) => a.dynamicLaneIndex - b.dynamicLaneIndex);

    // Seuil de dépassement net (5m d'écart par défaut, configurable dynamiquement par l'admin via overtakeThresholdM)
    const OVERTAKE_THRESHOLD_M = Math.max(1, this.overtakeThresholdM ?? 5); // OVERTAKE_THRESHOLD_M = 5;

    for (let i = boatsList.length - 2; i >= 0; i--) {
      const topBoat = boatsList[i];
      const botBoat = boatsList[i + 1];

      const topFinished = topBoat.status === 'finished';
      const botFinished = botBoat.status === 'finished';

      let shouldSwap = false;
      if (botFinished && !topFinished) {
        shouldSwap = true;
      } else if (!topFinished || !botFinished) {
        if (botBoat.currentDisplayDist >= topBoat.currentDisplayDist + OVERTAKE_THRESHOLD_M) {
          shouldSwap = true;
        }
      }

      if (shouldSwap) {
        const tempLane = topBoat.dynamicLaneIndex;
        topBoat.dynamicLaneIndex = botBoat.dynamicLaneIndex;
        botBoat.dynamicLaneIndex = tempLane;

        boatsList[i] = botBoat;
        boatsList[i + 1] = topBoat;
      }
    }
  }

  private updateBoatsPhysics(deltaT: number): void {
    if (this.dynamicLaneMode) {
      this.updateDynamicLanes();
    }

    const now = performance.now();

    this.boatsMap.forEach((boat) => {
      const targetLaneIdx = this.dynamicLaneMode
        ? (boat.dynamicLaneIndex !== undefined ? boat.dynamicLaneIndex : Math.max(0, (boat.assignedLane || boat.lane || 1) - 1))
        : Math.max(0, (boat.assignedLane || boat.lane || 1) - 1);

      if (boat.currentLaneIndex === undefined) {
        boat.currentLaneIndex = targetLaneIdx;
      } else {
        const diffY = targetLaneIdx - boat.currentLaneIndex;
        if (Math.abs(diffY) < 0.005) {
          boat.currentLaneIndex = targetLaneIdx;
        } else {
          // Glisse verticale fluide : lerp avec amortissement
          boat.currentLaneIndex += diffY * Math.min(1.0, deltaT * 3.5);
        }
      }

      if (boat.status === 'finished' || (this.targetDistance > 0 && boat.targetPacketDist >= this.targetDistance)) {
        if (this.targetDistance > 0) {
          boat.targetPacketDist = this.targetDistance;
          boat.currentDisplayDist = this.targetDistance;
          boat.currentSpeedMs = 0;
          boat.targetSpeedMs = 0;
        }
        return;
      }

      if (deltaT <= 0) {
        return;
      }

      const prevDisplay = boat.currentDisplayDist;
      const diff = boat.targetPacketDist - boat.currentDisplayDist;
      const timeSincePacketSec = Math.max(0, (now - (boat.lastPacketTime || now)) / 1000);

      // 1. Vitesse de base FTMS (m/s) issue des Watts / Allure du rameur
      let desiredSpeedMs = boat.targetSpeedMs > 0
        ? boat.targetSpeedMs
        : this.computeFtmsTargetSpeedMs({
            watts: boat.watts,
            split: boat.splitSec,
            spm: boat.spm,
            status: boat.status,
            isBot: boat.isBot,
          });

      // Si la course n'a pas encore démarré et que la distance cible est 0, rester immobile sur la ligne de départ
      if (!this.isRaceActive && boat.targetPacketDist <= 0) {
        boat.currentSpeedMs = 0;
        boat.currentDisplayDist = 0;
        boat.launchBoostIntensity = 0;
        return;
      }

      // 2. Décélération hydrodynamique douce si aucun nouveau paquet FTMS n'arrive après ~2.0s
      const coastHoldSec = 2.0;
      const coastDecayRate = 0.65;
      const baseSpeedMs = desiredSpeedMs;
      if (!boat.isBot && timeSincePacketSec > coastHoldSec) {
        const silenceOverSec = timeSincePacketSec - coastHoldSec;
        const decayFactor = Math.exp(-silenceOverSec * coastDecayRate);
        desiredSpeedMs = baseSpeedMs * decayFactor;
      }

      // Boost de démarrage progressif sur les 18 premiers mètres (1.0 à 0 m -> 0.0 à 18 m)
      const launchZoneM = 18.0;
      const launchBoost = (this.isRaceActive && desiredSpeedMs > 0.15 && boat.currentDisplayDist < launchZoneM)
        ? Math.max(0, Math.min(1, (launchZoneM - Math.max(0, boat.currentDisplayDist)) / launchZoneM))
        : 0;
      boat.launchBoostIntensity = launchBoost;

      // 3. Projection cinématique bornée depuis le dernier paquet serveur (dead-reckoning)
      // Alignée au-dessus du tick serveur (1.0s) + gigue réseau pour éviter les micro-blocages à 1Hz.
      const maxProjectionSec = 2.6;
      const projectedElapsedSec = Math.min(maxProjectionSec, timeSincePacketSec);
      const projectedAdvanceM = projectedElapsedSec > coastHoldSec
        ? baseSpeedMs * coastHoldSec +
          (baseSpeedMs / coastDecayRate) * (1 - Math.exp(-(projectedElapsedSec - coastHoldSec) * coastDecayRate))
        : baseSpeedMs * projectedElapsedSec;
      const projectedTargetDist = this.targetDistance > 0
        ? Math.min(this.targetDistance, boat.targetPacketDist + projectedAdvanceM)
        : boat.targetPacketDist + projectedAdvanceM;
      const trackingErrorM = projectedTargetDist - boat.currentDisplayDist;

      const maxLeadOverProjectedM = Math.max(1.2 + 0.6 * launchBoost, desiredSpeedMs * (0.45 + 0.15 * launchBoost));
      let effectiveTargetSpeedMs = desiredSpeedMs;

      if (launchBoost > 0 && trackingErrorM > -0.4) {
        effectiveTargetSpeedMs *= (1 + 0.30 * launchBoost);
      }

      if (trackingErrorM > 0) {
        if (effectiveTargetSpeedMs > 0) {
          const catchupGain = launchBoost > 0 ? 1.8 : 1.6;
          const catchupBoost = Math.min(effectiveTargetSpeedMs * 0.85 + 2.5, trackingErrorM * catchupGain);
          effectiveTargetSpeedMs += catchupBoost;
        } else if (diff > 0) {
          effectiveTargetSpeedMs = Math.max(0.35, Math.min(8.0, diff * 2.2));
        }
      } else if (trackingErrorM < 0) {
        const leadM = -trackingErrorM;
        if (leadM >= maxLeadOverProjectedM) {
          effectiveTargetSpeedMs = Math.max(0, desiredSpeedMs * 0.25);
        } else {
          const leadRatio = leadM / maxLeadOverProjectedM;
          effectiveTargetSpeedMs *= Math.max(0.25, 1 - leadRatio * 0.75);
        }
      }

      if (launchBoost > 0) {
        effectiveTargetSpeedMs = Math.min(8.33, effectiveTargetSpeedMs);
      }

      // 4. Inertie hydrodynamique sur la vitesse du kayak (réponse vive au démarrage jusqu'à 16.0)
      const currentSpeed = Number.isFinite(boat.currentSpeedMs) ? boat.currentSpeedMs : effectiveTargetSpeedMs;
      const accelRate = launchBoost > 0 ? (6.5 + 9.5 * launchBoost) : 6.5;
      const speedResponseRate = effectiveTargetSpeedMs >= currentSpeed ? accelRate : 5.5;
      const alphaSpeed = 1 - Math.exp(-speedResponseRate * deltaT);
      boat.currentSpeedMs = Math.max(0, currentSpeed + (effectiveTargetSpeedMs - currentSpeed) * alphaSpeed);

      // 5. Intégration continue de la position à 60 FPS + réconciliation bidirectionnelle douce
      let nextDist = boat.currentDisplayDist + boat.currentSpeedMs * deltaT;
      if (trackingErrorM < -0.25) {
        const overshootM = -trackingErrorM;
        const correctionRate = overshootM > 4.0 ? 4.5 : 2.2;
        const pullBack = Math.min(overshootM, overshootM * (1 - Math.exp(-correctionRate * deltaT)));
        nextDist = Math.max(projectedTargetDist, nextDist - pullBack);
      }

      if (Math.abs(diff) <= 0.02 && desiredSpeedMs <= 0.05) {
        nextDist = boat.targetPacketDist;
        boat.currentSpeedMs = 0;
      }

      if (this.targetDistance > 0 && boat.targetPacketDist < this.targetDistance) {
        const preFinishCap = Math.max(boat.targetPacketDist, this.targetDistance - 0.2);
        nextDist = Math.min(nextDist, preFinishCap);
      }

      boat.currentDisplayDist = Math.max(0, nextDist);

      if (this.targetDistance > 0 && boat.currentDisplayDist > this.targetDistance) {
        boat.currentDisplayDist = this.targetDistance;
      }
    });
  }

  /** Caméra suiveuse : kayak suivi à 25 % de l'écran, bornée au départ et à l'arrivée, avec lissage */
  private updateFollowCamera(followed: BoatRenderState | undefined, w: number): void {
    if (!followed && this.cameraInit && this.wasParticipantInRace) {
      return;
    }
    const raceDist = this.targetDistance || 2000;
    const target = followed
      ? computeFollowCameraTarget(followed.currentDisplayDist, raceDist, w)
      : computeFollowCameraTarget(0, raceDist, w);
    if (!this.cameraInit || !followed) {
      this.cameraX = target;
      this.cameraInit = !!followed;
    } else {
      this.cameraX = smoothCameraX(this.cameraX, target, this.frameDeltaT);
    }
  }

  /** Repères du bassin (culling sur [cameraX, cameraX + largeur]) */
  private drawFollowTrackDecor(
    ctx: CanvasRenderingContext2D,
    p: { w: number; h: number; topOffset: number; laneH: number; boatCount: number; camOffset: number; finishX: number; isSmallLandscape: boolean }
  ): void {
    const raceDist = this.targetDistance || 2000;
    const { startM, endM } = visibleRangeM(p.camOffset, p.w, 30);
    const yTop = p.topOffset - this.scrollY;
    const yBot = p.topOffset + p.boatCount * p.laneH - this.scrollY;

    // Lignes de distance tous les 100 m (accentuées tous les 500 m)
    for (const m of multiplesInRange(DISTANCE_MARK_M, startM, endM, raceDist)) {
      const x = boatScreenX(m, p.camOffset);
      const major = m % SIGN_MARK_M === 0;
      ctx.strokeStyle = major ? 'rgba(0, 240, 255, 0.38)' : 'rgba(0, 240, 255, 0.16)';
      ctx.lineWidth = major ? 1.6 : 1;
      ctx.beginPath();
      ctx.moveTo(x, yTop);
      ctx.lineTo(x, yBot);
      ctx.stroke();
    }

    // Début des 250 derniers mètres
    const lastStretchM = raceDist - BUOY_RED_END_M;
    if (lastStretchM > 0 && lastStretchM >= startM && lastStretchM <= endM) {
      const x = boatScreenX(lastStretchM, p.camOffset);
      ctx.save();
      ctx.setLineDash([6, 6]);
      ctx.strokeStyle = 'rgba(255, 0, 85, 0.6)';
      ctx.lineWidth = 1.6;
      ctx.beginPath();
      ctx.moveTo(x, yTop);
      ctx.lineTo(x, yBot);
      ctx.stroke();
      ctx.restore();
    }

    // Câbles de lignes d'eau tendus et bouées de couloir tous les 25 m
    const buoyR = p.isSmallLandscape ? 2.2 : 3.2;
    const buoyMarks = multiplesInRange(BUOY_SPACING_M, startM, endM, raceDist);
    const cableStartX = Math.max(-10, boatScreenX(0, p.camOffset));
    const cableEndX = Math.min(p.w + 10, p.finishX);
    for (let l = 0; l <= p.boatCount; l++) {
      const by = p.topOffset + l * p.laneH - this.scrollY;
      if (by < p.topOffset - 20 || by > p.h + 20) continue;
      if (cableEndX > cableStartX) {
        ctx.save();
        ctx.strokeStyle = 'rgba(0, 240, 255, 0.22)';
        ctx.lineWidth = 1.25;
        ctx.beginPath();
        ctx.moveTo(cableStartX, by);
        ctx.lineTo(cableEndX, by);
        ctx.stroke();
        ctx.restore();
      }
      for (const m of buoyMarks) {
        const color = buoyColorAt(m, raceDist);
        ctx.fillStyle = color === 'red' ? '#ff0055' : color === 'yellow' ? '#ffe600' : '#f8fafc';
        ctx.beginPath();
        ctx.arc(boatScreenX(m, p.camOffset), by, buoyR, 0, Math.PI * 2);
        ctx.fill();
      }
    }

    // Ponton de départ derrière les kayaks et ligne de départ à 0 m
    const startX = boatScreenX(0, p.camOffset);
    if (startX > -120 && startX < p.w + 40) {
      const dockRightX = startX - START_LINE_OFFSET_PX * 0.58;
      const dockW = 24;
      ctx.fillStyle = '#5c3d24';
      ctx.fillRect(dockRightX - dockW, yTop, dockW, yBot - yTop);
      ctx.strokeStyle = 'rgba(0, 0, 0, 0.38)';
      ctx.lineWidth = 1;
      for (let py = yTop; py < yBot; py += 9) {
        ctx.beginPath();
        ctx.moveTo(dockRightX - dockW, py);
        ctx.lineTo(dockRightX, py);
        ctx.stroke();
      }
      ctx.fillStyle = 'rgba(255, 255, 255, 0.25)';
      ctx.fillRect(dockRightX - 1.5, yTop, 1.5, yBot - yTop);

      // Ligne de départ 0 m (proue des kayaks alignée juste derrière)
      ctx.save();
      ctx.strokeStyle = 'rgba(0, 240, 255, 0.85)';
      ctx.lineWidth = 2.2;
      ctx.setLineDash([5, 4]);
      ctx.beginPath();
      ctx.moveTo(startX, yTop);
      ctx.lineTo(startX, yBot);
      ctx.stroke();
      ctx.restore();
    }

    // Ligne d'arrivée en damier
    if (p.finishX > -30 && p.finishX < p.w + 40) {
      const s = 7;
      const rows = Math.ceil((yBot - yTop) / s);
      for (let r = 0; r < rows; r++) {
        for (let c = 0; c < 2; c++) {
          ctx.fillStyle = (r + c) % 2 === 0 ? '#ffffff' : '#0b1220';
          ctx.fillRect(p.finishX - s + c * s, yTop + r * s, s, s);
        }
      }
    }
  }

  /** Dessine un drapeau à damier flottant après la ligne d'arrivée */
  private drawCheckeredFlagAfterFinish(
    ctx: CanvasRenderingContext2D,
    finishX: number,
    yTop: number,
    yBot: number,
    laneH: number,
    boatCount: number,
    nowSec: number,
    scale = 1
  ): void {
    const flagPoleX = finishX + Math.round(10 * scale);
    const flagW = Math.round(22 * Math.min(1.4, Math.max(0.85, scale)));
    const flagH = Math.round(14 * Math.min(1.4, Math.max(0.85, scale)));
    const cols = 4;
    const rows = 3;
    const cellW = flagW / cols;
    const cellH = flagH / rows;

    const drawSingleFlag = (poleX: number, centerY: number) => {
      const poleTop = centerY - flagH * 0.72;
      const poleBot = centerY + flagH * 0.78;
      ctx.save();
      // Mât du drapeau
      ctx.strokeStyle = '#e2e8f0';
      ctx.lineWidth = 1.8;
      ctx.lineCap = 'round';
      ctx.beginPath();
      ctx.moveTo(poleX, poleTop);
      ctx.lineTo(poleX, poleBot);
      ctx.stroke();

      // Pommeau doré en haut du mât
      ctx.fillStyle = '#ffe600';
      ctx.beginPath();
      ctx.arc(poleX, poleTop, 2.2, 0, Math.PI * 2);
      ctx.fill();

      // Toile du drapeau à damier avec légère ondulation au vent
      for (let r = 0; r < rows; r++) {
        for (let c = 0; c < cols; c++) {
          const waveY = Math.sin(nowSec * 5.2 - c * 0.85) * 1.3 * ((c + 1) / cols);
          const cx = poleX + 1.5 + c * cellW;
          const cy = poleTop + 1 + r * cellH + waveY;
          ctx.fillStyle = (r + c) % 2 === 0 ? '#ffffff' : '#090d16';
          ctx.fillRect(cx, cy, cellW + 0.4, cellH + 0.4);
        }
      }

      // Contour fin du drapeau
      ctx.strokeStyle = 'rgba(255, 230, 0, 0.75)';
      ctx.lineWidth = 0.9;
      ctx.strokeRect(poleX + 1.5, poleTop + 1, flagW, flagH);
      ctx.restore();
    };

    // Un drapeau à damier dans chaque couloir juste après la ligne d'arrivée
    for (let l = 0; l < boatCount; l++) {
      const cy = yTop + (l + 0.5) * laneH;
      drawSingleFlag(flagPoleX, cy);
    }
  }

  /** Repères de distance épinglés en haut : 100 m et panneaux 500 m / 1000 m / 1500 m / Derniers 250m */
  private drawFollowTopMarkers(
    ctx: CanvasRenderingContext2D,
    p: { w: number; topOffset: number; camOffset: number; markerFontPx: number }
  ): void {
    const raceDist = this.targetDistance || 2000;
    const { startM, endM } = visibleRangeM(p.camOffset, p.w, 60);
    const baseY = Math.max(p.markerFontPx + 2, p.topOffset - 6);

    const drawSign = (x: number, label: string, color: string) => {
      ctx.font = `800 ${p.markerFontPx + 1}px monospace`;
      const tw = ctx.measureText(label).width;
      const bw = tw + 14;
      const bh = p.markerFontPx + 8;
      const bx = x - bw / 2;
      const by = baseY - bh + 4;
      ctx.fillStyle = 'rgba(6, 13, 29, 0.92)';
      ctx.strokeStyle = color;
      ctx.lineWidth = 1.5;
      if (typeof ctx.roundRect === 'function') {
        ctx.beginPath();
        ctx.roundRect(bx, by, bw, bh, 5);
        ctx.fill();
        ctx.stroke();
      } else {
        ctx.fillRect(bx, by, bw, bh);
        ctx.strokeRect(bx, by, bw, bh);
      }
      ctx.fillStyle = color;
      ctx.textAlign = 'center';
      ctx.fillText(label, x, baseY);
      ctx.textAlign = 'left';
    };

    ctx.font = `700 ${p.markerFontPx}px monospace`;
    ctx.fillStyle = 'rgba(0, 240, 255, 0.7)';
    ctx.textAlign = 'center';
    for (const m of multiplesInRange(DISTANCE_MARK_M, startM, endM, raceDist)) {
      if (m % SIGN_MARK_M === 0) continue;
      ctx.fillText(`${m}m`, boatScreenX(m, p.camOffset), baseY);
    }
    ctx.textAlign = 'left';

    for (const m of multiplesInRange(SIGN_MARK_M, startM, endM, raceDist)) {
      if (m === 0 || m >= raceDist) continue;
      drawSign(boatScreenX(m, p.camOffset), `${m}m`, '#00f0ff');
    }
    const lastStretchM = raceDist - BUOY_RED_END_M;
    if (lastStretchM > 0 && lastStretchM >= startM && lastStretchM <= endM) {
      drawSign(boatScreenX(lastStretchM, p.camOffset), this.i18n.t('CANVAS_LAST_250M'), '#ff3366');
    }
  }

  /** Sillage : chevrons animés derrière le kayak, proportionnels à la vitesse instantanée (m/s) */
  private drawFollowWake(
    ctx: CanvasRenderingContext2D,
    x: number,
    y: number,
    boat: BoatRenderState,
    nowSec: number,
    hullRx: number,
    laneH: number
  ): void {
    const speed = Math.max(0, boat.currentSpeedMs || 0);
    if (speed < 0.3) return;
    const boost = Math.max(0, Math.min(1, boat.launchBoostIntensity || 0));
    const len = Math.min(185, (28 + speed * 16) * (1 + boost * 0.45));
    const spread = Math.min(laneH * 0.46, (3 + speed * 0.9) * (1 + boost * 0.25));
    ctx.save();
    ctx.lineWidth = 1.4 + boost * 1.1;
    ctx.lineCap = 'round';
    const chevronCount = boost > 0.15 ? 6 : 4;
    for (let i = 0; i < chevronCount; i++) {
      const phase = (nowSec * (0.35 + speed * 0.12 + boost * 0.35) + i / chevronCount) % 1;
      const off = hullRx * 0.6 + phase * len;
      const alpha = (1 - phase) * (0.42 + boost * 0.36);
      const sp = spread * (0.35 + phase * 0.65);
      ctx.strokeStyle = boost > 0.15
        ? `rgba(120, 250, 255, ${Math.min(0.88, alpha).toFixed(3)})`
        : `rgba(190, 245, 255, ${alpha.toFixed(3)})`;
      ctx.beginPath();
      ctx.moveTo(x - off + 5, y - sp);
      ctx.lineTo(x - off, y);
      ctx.lineTo(x - off + 5, y + sp);
      ctx.stroke();
    }
    ctx.restore();
  }

  /** Halo turquoise sous le kayak actuellement suivi par la caméra */
  private drawFollowHalo(
    ctx: CanvasRenderingContext2D,
    x: number,
    y: number,
    hullRx: number,
    laneH: number,
    nowSec: number
  ): void {
    const radius = hullRx + 22;
    const pulse = 0.30 + Math.sin(nowSec * 3) * 0.06;
    ctx.save();
    ctx.translate(x, y);
    ctx.scale(1, Math.max(0.12, (laneH * 0.5) / radius));
    const g = ctx.createRadialGradient(0, 0, 4, 0, 0, radius);
    g.addColorStop(0, `rgba(0, 240, 255, ${pulse.toFixed(3)})`);
    g.addColorStop(1, 'rgba(0, 240, 255, 0)');
    ctx.fillStyle = g;
    ctx.beginPath();
    ctx.arc(0, 0, radius, 0, Math.PI * 2);
    ctx.fill();
    ctx.restore();
  }

  /** Mini-map tactique + badges cliquables des kayaks hors du champ de vision */
  private drawFollowOverlays(
    ctx: CanvasRenderingContext2D,
    p: { w: number; topOffset: number; camOffset: number }
  ): void {
    const raceDist = this.targetDistance || 2000;
    const followedId = this.frameFollowedId;
    const all = Array.from(this.boatsMap.values());

    if (this.minimapRef) {
      const range = visibleRangeM(p.camOffset, p.w, 0);
      const frame: MinimapFrame = {
        racers: all.map((b) => ({
          userId: b.userId,
          name: b.name,
          dist: b.currentDisplayDist,
          color: b.color,
          isSelf: b.userId === this.activeUserId
        })),
        targetDistance: raceDist,
        followedId,
        viewStartM: range.startM,
        viewEndM: range.endM
      };
      this.minimapRef.render(frame, p.w);
    }

    this.offscreenHits = [];
    const followed = this.boatsMap.get(followedId);
    if (!followed) return;

    const res = computeOffscreenBadges(
      all.map((b) => ({ userId: b.userId, name: b.name, dist: b.currentDisplayDist })),
      followedId,
      followed.currentDisplayDist,
      p.camOffset,
      p.w,
      3
    );

    const badgeH = 34;
    const gapY = 6;
    const maxBadgeW = Math.max(120, p.w * 0.46);
    ctx.save();
    ctx.font = '700 12px sans-serif';
    ctx.textBaseline = 'middle';

    const drawSide = (items: typeof res.left, hidden: number, side: 'left' | 'right') => {
      items.forEach((b, i) => {
        const textW = Math.min(maxBadgeW - 20, ctx.measureText(b.label).width);
        const bw = textW + 20;
        const bx = side === 'left' ? 6 : p.w - bw - 6;
        const by = p.topOffset + 6 + i * (badgeH + gapY);
        ctx.fillStyle = 'rgba(6, 13, 29, 0.9)';
        ctx.strokeStyle = 'rgba(0, 240, 255, 0.85)';
        ctx.lineWidth = 1.5;
        if (typeof ctx.roundRect === 'function') {
          ctx.beginPath();
          ctx.roundRect(bx, by, bw, badgeH, badgeH / 2);
          ctx.fill();
          ctx.stroke();
        } else {
          ctx.fillRect(bx, by, bw, badgeH);
          ctx.strokeRect(bx, by, bw, badgeH);
        }
        ctx.fillStyle = '#e2e8f0';
        ctx.textAlign = 'left';
        ctx.fillText(b.label, bx + 10, by + badgeH / 2, textW);
        // Zone tactile légèrement élargie
        this.offscreenHits.push({ x: bx - 4, y: by - 2, w: bw + 8, h: badgeH + 4, userId: b.userId });
      });
      if (hidden > 0) {
        const label = `+${hidden}`;
        const bw = ctx.measureText(label).width + 16;
        const bx = side === 'left' ? 6 : p.w - bw - 6;
        const by = p.topOffset + 6 + items.length * (badgeH + gapY);
        ctx.fillStyle = 'rgba(6, 13, 29, 0.75)';
        ctx.fillRect(bx, by, bw, 24);
        ctx.fillStyle = 'rgba(226, 232, 240, 0.8)';
        ctx.textAlign = 'center';
        ctx.fillText(label, bx + bw / 2, by + 12);
      }
    };
    drawSide(res.left, res.hiddenLeft, 'left');
    drawSide(res.right, res.hiddenRight, 'right');
    ctx.restore();
  }

  /** Stabilise la largeur mesurée d'une métrique en remplaçant les chiffres variables par '8'. */
  private stabilizeMetricMeasureText(text: string): string {
    return text.replace(/[0-9]/g, '8');
  }

  /**
   * Résout le côté horizontal ('front' | 'back') avec hystérésis pour éviter
   * l'oscillation répétée lorsque l'espace avant/arrière est juste à la limite.
   */
  private resolveHorizontalBubbleSide(
    pref: string,
    previousSide: 'front' | 'back' | undefined,
    frontRightEdge: number,
    backLeftEdge: number,
    minXBound: number,
    maxXBound: number,
    hysteresisPx = 18
  ): 'front' | 'back' {
    if (pref === 'back') {
      if (previousSide === 'front') {
        return (backLeftEdge >= minXBound + hysteresisPx || frontRightEdge > maxXBound) ? 'back' : 'front';
      }
      return (backLeftEdge < minXBound && frontRightEdge <= maxXBound - hysteresisPx) ? 'front' : 'back';
    }
    if (previousSide === 'back') {
      if ((backLeftEdge < minXBound && frontRightEdge <= maxXBound) || frontRightEdge <= maxXBound - hysteresisPx * 2) {
        return 'front';
      }
      return 'back';
    }
    return (frontRightEdge > maxXBound && backLeftEdge >= minXBound + hysteresisPx) ? 'back' : 'front';
  }

  private drawCanvasScene(): void {
    if (!this.ctx) return;
    const ctx = this.ctx;
    const w = this.cssWidth;
    const h = this.cssHeight;
    const isCompact = w < 520;
    const nowSec = performance.now() / 1000;
    const followMode = this.isFollowMode;
    {
      const modeKey: RaceCanvasMode = followMode ? 'follow_camera' : 'global_fit';
      if (this.lastMode !== modeKey) {
        // Bascule de mode (admin) : retour à la cible par défaut et caméra réinitialisée
        if (this.lastMode !== null) this.followedBoatId.set('');
        this.lastMode = modeKey;
        this.cameraInit = false;
        this.cameraX = 0;
      }
    }
    this.frameFollowedId = followMode ? this.resolveFollowedId() : '';
    if (this.isVerticalPortrait) {
      this.drawVerticalPortraitScene(ctx, w, h, followMode, nowSec);
      return;
    }

    const zoom = this.effectiveZoomLevel;

    // 1. Fond plan d'eau dynamique
    ctx.fillStyle = '#060d1d';
    ctx.fillRect(0, 0, w, h);

    const { visibleBoats, startIndex } = this.getVisibleBoatsWindow();
    const maxAssigned = visibleBoats.reduce((max, b) => Math.max(max, b.assignedLane || b.lane || 1), visibleBoats.length);
    const boatCount = Math.max(1, Math.max(visibleBoats.length, maxAssigned));

    const layout = this.computeHorizontalLaneLayout(h, boatCount, isCompact, followMode, zoom);
    const { isMobileLandscape, topOffset, bottomPad, laneH, lanesOriginY, totalTrackH } = layout;
    const isSmallLandscape = isMobileLandscape;
    const baseMarginX = isCompact ? 76 : 112;
    const marginX = followMode ? 0 : Math.round(baseMarginX + (zoom - 1) * (isCompact ? 12 : 18));
    const rightPad = isCompact ? 34 : 52;
    const trackW = followMode ? Math.max(1, this.targetDistance || 2000) * PIXELS_PER_METER : Math.max(120, w - marginX - rightPad);

    this.maxScrollY = Math.max(0, Math.round(totalTrackH - h));

    // Inertie tactile douce (momentum) au relâchement du doigt
    if (!this.isPointerDragging && this.maxScrollY > 0 && Math.abs(this.scrollVelocityY) > 8) {
      this.scrollY += this.scrollVelocityY * this.frameDeltaT;
      this.scrollVelocityY *= Math.exp(-7.5 * this.frameDeltaT);
      if (this.scrollY <= 0 || this.scrollY >= this.maxScrollY) {
        this.scrollVelocityY = 0;
      }
      this.lastUserScrollTime = Date.now();
    } else if (!this.isPointerDragging) {
      this.scrollVelocityY = 0;
    }

    if (this.scrollY > this.maxScrollY) {
      this.scrollY = this.maxScrollY;
    }
    if (this.scrollY < 0) {
      this.scrollY = 0;
    }

    // Centrage vertical automatique : immédiat au chargement / changement de cible, puis doux après ~4s d'inactivité
    const targetUserIdForScroll = this.effectiveFocusedUserId;
    if (targetUserIdForScroll && targetUserIdForScroll !== this.lastVerticalTargetId) {
      this.lastVerticalTargetId = targetUserIdForScroll;
      this.pendingVerticalCenter = true;
    }

    let followedOffscreenV = false;
    if (this.maxScrollY > 0 && targetUserIdForScroll) {
      const targetIdx = visibleBoats.findIndex((b) => b.userId === targetUserIdForScroll);
      if (targetIdx >= 0) {
        const targetBoatForScroll = visibleBoats[targetIdx];
        const targetLaneIdx = zoom > 1
          ? targetIdx
          : (this.dynamicLaneMode
              ? (targetBoatForScroll.currentLaneIndex !== undefined ? Math.min(boatCount - 1, Math.max(0, targetBoatForScroll.currentLaneIndex)) : targetIdx)
              : Math.max(0, (targetBoatForScroll.assignedLane || targetBoatForScroll.lane || 1) - 1));
        const targetCenterY = lanesOriginY + (targetLaneIdx + 0.5) * laneH;
        const viewportCenterY = topOffset + (h - topOffset - bottomPad) / 2;
        const desiredScrollY = Math.max(0, Math.min(this.maxScrollY, targetCenterY - viewportCenterY));

        if (!this.verticalFocusInitialized || this.pendingVerticalCenter) {
          this.scrollY = desiredScrollY;
          this.verticalFocusInitialized = true;
          this.pendingVerticalCenter = false;
        } else if (!this.isPointerDragging && Math.abs(this.scrollVelocityY) <= 8 && Date.now() - this.lastUserScrollTime > 4000) {
          this.scrollY += (desiredScrollY - this.scrollY) * 0.08;
        }

        const renderedY = targetCenterY - this.scrollY;
        followedOffscreenV = renderedY < topOffset + laneH * 0.3 || renderedY > h - bottomPad - laneH * 0.3;
      }
    } else if (this.maxScrollY === 0) {
      this.pendingVerticalCenter = false;
    }
    if (this.isFollowedOffscreenVertically() !== followedOffscreenV) {
      this.isFollowedOffscreenVertically.set(followedOffscreenV);
    }

    // Facteur d'échelle typographique et bateau : proportionnel et borné entre 48px et 84px en paysage mobile
    const landscapeLaneFactor = isMobileLandscape
      ? Math.min(1.28, Math.max(1, 1 + ((Math.min(laneH, 84) - 48) / 36) * 0.28))
      : 1;
    const laneRatio = Math.max(1, laneH / (isSmallLandscape ? 48 : 36));
    const fontScale = zoom > 1
      ? Math.min(zoom * 1.05, Math.max(1 + (zoom - 1) * 0.65, Math.min(2.8, laneRatio * 0.92)))
      : (isMobileLandscape ? landscapeLaneFactor : 1);
    const boatScale = zoom > 1
      ? Math.min(2.1, 1 + (zoom - 1) * 0.42)
      : (isMobileLandscape ? landscapeLaneFactor : 1);
    const kScale = followMode
      ? (isCompact ? 1.32 : 1.55) * (isMobileLandscape ? Math.min(1.18, landscapeLaneFactor) : 1)
      : boatScale;
    const hullRx = (isCompact ? 17 : 21) * kScale;
    const hullRy = Math.min(laneH * (isMobileLandscape ? 0.22 : 0.28), Math.max(4.5, hullRx * 0.26));

    // Calcul de la caméra pour centrage sur le joueur actif ou le bateau suivi
    const targetUserId = this.effectiveFocusedUserId;
    const targetBoat = this.boatsMap.get(targetUserId);

    if (followMode) {
      this.updateFollowCamera(targetBoat, w);
    } else if (targetBoat && isCompact) {
      const targetBoatX = marginX + trackW * Math.min(1.0, Math.max(0, targetBoat.currentDisplayDist / (this.targetDistance || 2000))) - hullRx;
      const desiredCamX = targetBoatX - (w * 0.42);
      const clampedCamX = Math.max(0, Math.min(trackW * 0.4, desiredCamX));
      this.cameraX += (clampedCamX - this.cameraX) * 0.08;
    } else {
      this.cameraX += (0 - this.cameraX) * 0.08;
    }

    const camOffset = this.cameraX;
    const startLineScreenX = marginX - camOffset;
    const finishX = marginX + trackW - camOffset;
    const yTrackTop = lanesOriginY - this.scrollY;
    const yTrackBot = lanesOriginY + boatCount * laneH - this.scrollY;

    // 2. Zone scrollable du plan d'eau (lignes, bouées, couloirs et kayaks)
    ctx.save();
    ctx.beginPath();
    ctx.rect(0, topOffset, w, h - topOffset);
    ctx.clip();

    // 2.1. Fond des couloirs avec alternance subtile et dégradé d'eau réaliste
    for (let l = 0; l < boatCount; l++) {
      const laneTopY = lanesOriginY + l * laneH - this.scrollY;
      if (laneTopY + laneH < topOffset - 10 || laneTopY > h + 10) continue;
      const boatInLane = this.dynamicLaneMode ? visibleBoats[l] : visibleBoats.find(b => (b.assignedLane || b.lane || 1) === (l + 1));
      const hlLevel = this.getLaneHighlightLevel(boatInLane);

      const laneGrad = ctx.createLinearGradient(0, laneTopY, 0, laneTopY + laneH);
      if (hlLevel === 1) {
        laneGrad.addColorStop(0, 'rgba(255, 184, 0, 0.24)');
        laneGrad.addColorStop(0.5, 'rgba(255, 184, 0, 0.10)');
        laneGrad.addColorStop(1, 'rgba(255, 184, 0, 0.24)');
      } else if (hlLevel === 2) {
        laneGrad.addColorStop(0, 'rgba(0, 240, 255, 0.16)');
        laneGrad.addColorStop(0.5, 'rgba(0, 240, 255, 0.06)');
        laneGrad.addColorStop(1, 'rgba(0, 240, 255, 0.16)');
      } else if (l % 2 === 0) {
        laneGrad.addColorStop(0, 'rgba(15, 34, 68, 0.42)');
        laneGrad.addColorStop(0.5, 'rgba(9, 21, 44, 0.25)');
        laneGrad.addColorStop(1, 'rgba(15, 34, 68, 0.42)');
      } else {
        laneGrad.addColorStop(0, 'rgba(7, 16, 34, 0.45)');
        laneGrad.addColorStop(0.5, 'rgba(4, 10, 22, 0.25)');
        laneGrad.addColorStop(1, 'rgba(7, 16, 34, 0.45)');
      }
      ctx.fillStyle = laneGrad;
      ctx.fillRect(0, laneTopY, w, laneH);

      if (hlLevel > 0) {
        ctx.save();
        ctx.strokeStyle = hlLevel === 1 ? 'rgba(255, 184, 0, 0.78)' : 'rgba(0, 240, 255, 0.65)';
        ctx.lineWidth = hlLevel === 1 ? 1.8 : 1.4;
        ctx.beginPath();
        ctx.moveTo(0, laneTopY);
        ctx.lineTo(w, laneTopY);
        ctx.moveTo(0, laneTopY + laneH);
        ctx.lineTo(w, laneTopY + laneH);
        ctx.stroke();
        ctx.restore();
      }
    }

    const markers: number[] = followMode ? [] : (w < 380 ? [0, 0.5, 1.0] : [0, 0.25, 0.5, 0.75, 1.0]);
    const markerFontPx = Math.round((isCompact ? 10 : 11) * Math.min(1.85, 1 + (zoom - 1) * 0.4));

    markers.forEach((pct) => {
      const x = marginX + trackW * pct - camOffset;
      if (x < -20 || x > w + 20) return;
      ctx.save();
      if (pct === 0) {
        // Ligne de départ (0 m) nette derrière laquelle s'alignent les proues des kayaks
        ctx.strokeStyle = 'rgba(0, 240, 255, 0.75)';
        ctx.lineWidth = 2;
        ctx.setLineDash([5, 4]);
      } else {
        ctx.strokeStyle = 'rgba(0, 240, 255, 0.16)';
        ctx.lineWidth = 1;
      }
      ctx.beginPath();
      ctx.moveTo(x, yTrackTop);
      ctx.lineTo(x, yTrackBot);
      ctx.stroke();
      ctx.restore();
    });

    // Ligne d'arrivée dorée + damier en mode global_fit
    ctx.strokeStyle = '#ffe600';
    ctx.lineWidth = 2.5 * Math.min(1.5, boatScale);
    ctx.beginPath();
    ctx.moveTo(finishX, yTrackTop);
    ctx.lineTo(finishX, yTrackBot);
    ctx.stroke();

    // Câbles de lignes d'eau tendus et bouées de balisage régulières en mode global_fit
    const buoyRadius = (isSmallLandscape ? 1.7 : 2.5) * Math.min(1.6, boatScale);
    const finishBuoyRadius = (isSmallLandscape ? 2.2 : 3.2) * Math.min(1.6, boatScale);
    if (!followMode) {
      const cableLeft = Math.max(0, startLineScreenX);
      const cableRight = Math.min(w, finishX);
      const numSubBuoys = isCompact ? 16 : 28;
      for (let l = 0; l <= boatCount; l++) {
        const buoyY = lanesOriginY + l * laneH - this.scrollY;
        if (buoyY < topOffset - 20 || buoyY > h + 20) continue;

        // Câble flottant tendu le long du couloir
        if (cableRight > cableLeft) {
          ctx.save();
          ctx.strokeStyle = 'rgba(0, 240, 255, 0.24)';
          ctx.lineWidth = zoom > 1 ? 1.4 : 1.1;
          ctx.beginPath();
          ctx.moveTo(cableLeft, buoyY);
          ctx.lineTo(cableRight, buoyY);
          ctx.stroke();
          ctx.restore();
        }

        // Petites bouées de ligne d'eau connectées sur le câble
        for (let bIdx = 0; bIdx <= numSubBuoys; bIdx++) {
          const pct = bIdx / numSubBuoys;
          const bx = startLineScreenX + trackW * pct;
          if (bx < -10 || bx > w + 10) continue;
          const isRedZone = pct <= 0.08 || pct >= 0.875;
          const isMajor = bIdx % (numSubBuoys / 4) === 0;
          ctx.fillStyle = pct === 1 ? '#ffe600' : (isRedZone ? '#ff0055' : (bIdx % 2 === 0 ? '#ffe600' : '#f8fafc'));
          ctx.beginPath();
          ctx.arc(bx, buoyY, isMajor ? buoyRadius * 1.15 : buoyRadius * 0.78, 0, Math.PI * 2);
          ctx.fill();
        }

        if (finishX >= -10 && finishX <= w + 10) {
          ctx.fillStyle = '#ffe600';
          ctx.beginPath();
          ctx.arc(finishX, buoyY, finishBuoyRadius, 0, Math.PI * 2);
          ctx.fill();
        }
      }
    }

    if (followMode) {
      this.drawFollowTrackDecor(ctx, { w, h, topOffset: lanesOriginY, laneH, boatCount, camOffset, finishX, isSmallLandscape });
    }

    // Drapeau à damier flottant après la ligne d'arrivée (visible dans tous les modes)
    if (finishX > -30 && finishX < w + 40) {
      this.drawCheckeredFlagAfterFinish(ctx, finishX, yTrackTop, yTrackBot, laneH, boatCount, nowSec, boatScale);
    }

    if (visibleBoats.length === 0) {
      const emptyFontPx = Math.round((isCompact ? 12 : 14) * fontScale);
      ctx.font = `600 ${emptyFontPx}px sans-serif`;
      ctx.fillStyle = 'rgba(226, 232, 240, 0.65)';
      const emptyMsg = this.i18n.t('CANVAS_WAITING');
      const msgW = ctx.measureText(emptyMsg).width;
      ctx.fillText(emptyMsg, Math.max(10, (w - msgW) / 2), h / 2 + 6);
      ctx.restore();
      return;
    }

    // 3. Couloirs visibles du plan d'eau : badges L1/L2 encadrés à gauche
    const laneFontPx = Math.min(Math.floor(laneH * 0.42), Math.round((isCompact ? 9.5 : 11) * fontScale));
    for (let l = 0; l < boatCount; l++) {
      const laneY = lanesOriginY + (l + 0.5) * laneH - this.scrollY;
      if (laneY < topOffset - laneH || laneY > h + laneH) continue;
      const boatInLane = this.dynamicLaneMode ? visibleBoats[l] : visibleBoats.find(b => (b.assignedLane || b.lane || 1) === (l + 1));
      const hlLevel = this.getLaneHighlightLevel(boatInLane);
      const displayLaneNum = (zoom > 1 || this.dynamicLaneMode)
        ? (startIndex + l + 1)
        : (l + 1);
      const laneLabel = startIndex === 0 ? `L${l + 1}` : `L${displayLaneNum}`;

      ctx.save();
      ctx.font = `800 ${Math.max(9, laneFontPx)}px monospace`;
      const lblW = ctx.measureText(laneLabel).width;
      const pillPadX = isCompact ? 4 : 6;
      const pillW = lblW + pillPadX * 2;
      const pillH = Math.min(laneH * 0.62, Math.max(15, laneFontPx + 6));
      const pillX = Math.round((isCompact ? 14 : 18) + 2 * boatScale);
      const pillY = Math.round(laneY - pillH / 2);

      ctx.fillStyle = hlLevel === 1
        ? 'rgba(255, 184, 0, 0.26)'
        : (hlLevel === 2 ? 'rgba(0, 240, 255, 0.18)' : 'rgba(6, 15, 33, 0.82)');
      ctx.strokeStyle = hlLevel === 1
        ? '#ffb800'
        : (hlLevel === 2 ? '#00f0ff' : 'rgba(0, 240, 255, 0.38)');
      ctx.lineWidth = hlLevel > 0 ? 1.4 : 1;
      if (typeof ctx.roundRect === 'function') {
        ctx.beginPath();
        ctx.roundRect(pillX, pillY, pillW, pillH, 4);
        ctx.fill();
        ctx.stroke();
      } else {
        ctx.fillRect(pillX, pillY, pillW, pillH);
        ctx.strokeRect(pillX, pillY, pillW, pillH);
      }
      ctx.fillStyle = hlLevel === 1
        ? '#ffd166'
        : (hlLevel === 2 ? '#00f0ff' : 'rgba(226, 232, 240, 0.88)');
      ctx.textAlign = 'center';
      ctx.textBaseline = 'middle';
      ctx.fillText(laneLabel, pillX + pillW / 2, laneY);
      ctx.restore();
    }

    // 3.5. Incrustation transparente (Watermark) sur la ligne d'eau du joueur
    // Placée juste après les bulles de nom et de données devant le kayak (avec un écart fixe),
    // alignée verticalement par boîte englobante optique des glyphes dans la ligne d'eau,
    // et basculant à gauche de tout l'ensemble (kayak + bulles arrière) près de l'arrivée.
    const watermarkKey = this.regattaPreferences?.watermarkMetric || 'chrono';
    if (watermarkKey && watermarkKey !== 'none') {
      const activeBoat = this.boatsMap.get(this.activeUserId);
      if (activeBoat && activeBoat.status !== 'abandoned') {
        const activeIdx = visibleBoats.findIndex((b) => b.userId === this.activeUserId);
        if (activeIdx >= 0) {
          const effectiveLaneIdx = zoom > 1
            ? activeIdx
            : (this.dynamicLaneMode
                ? (activeBoat.currentLaneIndex !== undefined ? Math.min(boatCount - 1, Math.max(0, activeBoat.currentLaneIndex)) : activeIdx)
                : Math.max(0, (activeBoat.assignedLane || activeBoat.lane || 1) - 1));
          const watermarkY = lanesOriginY + (effectiveLaneIdx + 0.5) * laneH - this.scrollY;
          if (watermarkY >= topOffset - laneH * 0.5 && watermarkY <= h + laneH * 0.5) {
            const val = this.formatMetricValue(watermarkKey, activeBoat);
            if (val) {
              ctx.save();
              const baseFontPx = Math.max(16, Math.floor(laneH * 0.92));
              ctx.font = `900 ${baseFontPx}px "Exo 2", monospace, sans-serif`;
              const m = ctx.measureText(val);
              const glyphAscent = m.actualBoundingBoxAscent || (baseFontPx * 0.72);
              const glyphDescent = m.actualBoundingBoxDescent || 0;
              const actualGlyphH = Math.max(8, glyphAscent + glyphDescent);
              const textWidth = Math.max(10, m.width);

              // Occupe ~68% de la hauteur du couloir avec une marge verticale égale en haut et en bas
              const scaleH = (laneH * 0.68) / actualGlyphH;
              const maxW = Math.min(w * 0.38, trackW * 0.44);
              const scaleW = textWidth * scaleH > maxW ? maxW / textWidth : scaleH;
              const finalScale = Math.min(scaleH, scaleW);
              const nominalWatermarkFontPx = Math.max(12, Math.round(baseFontPx * finalScale));

              // Position écran du kayak du joueur (proue alignée sur 0 m au départ -> centre à x - hullRx)
              const activeProgress = Math.min(1.0, Math.max(0, activeBoat.currentDisplayDist / (this.targetDistance || 2000)));
              const activeCenterX = marginX + trackW * activeProgress - hullRx - camOffset;
              const activeBowX = activeCenterX + hullRx;
              const activeSternX = activeCenterX - hullRx;

              // Calcul de l'encombrement exact des bulles (nom + données) devant et derrière le kayak du joueur
              const gap = Math.round((isCompact ? 7 : 10) * boatScale);
              const minXBound = Math.max(4, Math.round((isCompact ? 34 : 44) * Math.min(1.4, boatScale)));
              const maxXBound = Math.min(w - 6, Math.max(minXBound + 60, finishX - 4));
              const prevActiveHyst = this.bubbleSideHysteresis.get(activeBoat.userId);

              // 1) Bulle de données du joueur
              const shouldShowDataBadge = this.isRaceActive || (activeBoat.currentDisplayDist > 0 && activeBoat.status !== 'finished') || activeBoat.status === 'finished';
              const mKeys = this.regattaPreferences?.myLaneMetrics || ['position', 'distRemaining'];
              const dataPosPref = this.regattaPreferences?.myLanePosition || 'auto';
              const dVal1 = shouldShowDataBadge ? this.formatMetricValue(mKeys[0], activeBoat) : '';
              const dVal2 = shouldShowDataBadge ? this.formatMetricValue(mKeys[1], activeBoat) : '';
              const dItems = [dVal1, dVal2].filter(Boolean);
              const badgeFontPx = Math.min(Math.floor(laneH * 0.33), Math.max(8.5, Math.round((isCompact ? 8.5 : 10) * fontScale)));
              const badgePadX = Math.round((isCompact ? 5 : 6.5) * Math.min(1.5, fontScale));
              let activeBadgeW = 0;
              if (dItems.length > 0) {
                ctx.save();
                ctx.font = `bold ${badgeFontPx}px sans-serif`;
                const dJoined = dItems.join(' · ');
                activeBadgeW = Math.max(
                  ctx.measureText(dJoined).width,
                  ctx.measureText(this.stabilizeMetricMeasureText(dJoined)).width
                ) + badgePadX * 2;
                ctx.restore();
              }
              const resolvedDataSide = this.resolveHorizontalBubbleSide(
                dataPosPref,
                prevActiveHyst?.dataSide,
                activeBowX + gap + activeBadgeW,
                activeSternX - gap - activeBadgeW,
                minXBound,
                maxXBound
              );

              // 2) Bulle du nom du joueur
              const rawNamePosPref: KayakNamePosition = this.regattaPreferences?.myNamePosition || 'auto';
              const shortName = isCompact && activeBoat.name.length > 10 ? `${activeBoat.name.slice(0, 9)}…` : activeBoat.name;
              const baseLabelPx = isCompact ? 9 : 10.5;
              const labelFontPx = Math.min(Math.floor(laneH * 0.33), Math.max(8.5, Math.round(baseLabelPx * fontScale)));
              const namePadX = Math.round((isCompact ? 5 : 6.5) * Math.min(1.5, fontScale));
              const nameBoxH = Math.min(Math.floor(laneH * 0.62), Math.max(14, Math.round(labelFontPx + 5 * Math.min(1.4, fontScale))));
              const myHeaderKey = this.regattaPreferences?.myHeaderMetric || 'distCovered';
              const myHeaderVal = this.formatMetricValue(myHeaderKey, activeBoat);
              const nameBannerLabel = `${this.i18n.t('CANVAS_BADGE_YOU')} : ${shortName}${myHeaderVal ? ' · ' + myHeaderVal : ''}`;
              ctx.save();
              ctx.font = `bold ${labelFontPx}px sans-serif`;
              const activeNameBoxW = Math.max(
                ctx.measureText(nameBannerLabel).width,
                ctx.measureText(this.stabilizeMetricMeasureText(nameBannerLabel)).width
              ) + namePadX * 2;
              ctx.restore();

              let resolvedNamePos: 'above' | 'below' | 'front' | 'back' | 'none' = 'front';
              if (rawNamePosPref === 'none') {
                resolvedNamePos = 'none';
              } else if (rawNamePosPref === 'above') {
                resolvedNamePos = (effectiveLaneIdx === 0 || (watermarkY - hullRy - nameBoxH - 4 < topOffset)) ? 'below' : 'above';
              } else if (rawNamePosPref === 'below') {
                resolvedNamePos = (watermarkY + hullRy + nameBoxH + 4 > h - 2) ? 'above' : 'below';
              } else {
                resolvedNamePos = this.resolveHorizontalBubbleSide(
                  rawNamePosPref,
                  prevActiveHyst?.nameSide,
                  activeBowX + gap + activeNameBoxW,
                  activeSternX - gap - activeNameBoxW,
                  minXBound,
                  maxXBound
                );
              }

              let frontClustersRightEdge = activeBowX;
              let backClustersLeftEdge = activeSternX;
              let occupiedFrontOffset = 0;
              let occupiedBackOffset = 0;

              if (resolvedNamePos === 'front' && nameBannerLabel) {
                const nameBoxX = Math.min(maxXBound - activeNameBoxW, activeBowX + gap);
                frontClustersRightEdge = Math.max(frontClustersRightEdge, nameBoxX + activeNameBoxW);
                occupiedFrontOffset = activeNameBoxW + Math.round(5 * boatScale);
              } else if (resolvedNamePos === 'back' && nameBannerLabel) {
                const nameBoxX = Math.max(minXBound, activeSternX - gap - activeNameBoxW);
                backClustersLeftEdge = Math.min(backClustersLeftEdge, nameBoxX);
                occupiedBackOffset = activeNameBoxW + Math.round(5 * boatScale);
              }

              if (activeBadgeW > 0) {
                const frontBadgeX = activeBowX + gap + occupiedFrontOffset;
                const backBadgeX = activeSternX - gap - occupiedBackOffset - activeBadgeW;
                let badgeSide: 'front' | 'back' = resolvedDataSide;
                let badgeX = resolvedDataSide === 'front' ? frontBadgeX : backBadgeX;
                if (resolvedDataSide === 'front' && frontBadgeX + activeBadgeW > maxXBound) {
                  if (occupiedFrontOffset > 0 && backBadgeX >= minXBound + 18) {
                    badgeX = backBadgeX;
                    badgeSide = 'back';
                  } else {
                    badgeX = Math.max(minXBound, maxXBound - activeBadgeW);
                    badgeSide = 'front';
                  }
                } else if (resolvedDataSide === 'back' && backBadgeX < minXBound) {
                  if (occupiedBackOffset > 0 && frontBadgeX + activeBadgeW <= maxXBound - 18) {
                    badgeX = frontBadgeX;
                    badgeSide = 'front';
                  } else {
                    badgeX = minXBound;
                    badgeSide = 'back';
                  }
                }
                if (badgeSide === 'front') {
                  frontClustersRightEdge = Math.max(frontClustersRightEdge, badgeX + activeBadgeW);
                } else {
                  backClustersLeftEdge = Math.min(backClustersLeftEdge, badgeX);
                }
              }

              const padSide = Math.round((isCompact ? 10 : 16) * Math.min(1.5, boatScale));
              const watermarkGap = Math.round((isCompact ? 14 : 20) * Math.min(1.4, boatScale));
              const maxRightEdge = Math.min(w - padSide, finishX - padSide);
              const minLeftEdge = Math.max(padSide + 38, startLineScreenX + padSide);

              // Réinitialisation au départ
              if (activeBoat.currentDisplayDist <= 1) {
                this.watermarkSideState = 'front';
              }

              // Position cible à droite : juste après la dernière bulle située devant le kayak (avec un écart fixe watermarkGap)
              const desiredLeftIfFront = Math.max(minLeftEdge, frontClustersRightEdge + watermarkGap);
              const availFrontW = maxRightEdge - desiredLeftIfFront;
              const availBackW = backClustersLeftEdge - watermarkGap - minLeftEdge;

              const stableMeasureStr = this.stabilizeMetricMeasureText(val);
              ctx.font = `900 ${nominalWatermarkFontPx}px "Exo 2", monospace, sans-serif`;
              const nominalStableW = Math.max(ctx.measureText(val).width, ctx.measureText(stableMeasureStr).width);

              // Réduction modérée de police autorisée (~65% de la taille nominale, plancher 12px)
              const minWatermarkFontPx = Math.max(12, Math.round(nominalWatermarkFontPx * 0.65));
              ctx.font = `900 ${minWatermarkFontPx}px "Exo 2", monospace, sans-serif`;
              const minStableW = Math.max(ctx.measureText(val).width, ctx.measureText(stableMeasureStr).width);

              let watermarkFontPx = nominalWatermarkFontPx;
              if (this.watermarkSideState === 'front') {
                if (availFrontW >= nominalStableW) {
                  watermarkFontPx = nominalWatermarkFontPx;
                } else if (availFrontW >= minStableW) {
                  watermarkFontPx = Math.max(
                    minWatermarkFontPx,
                    Math.floor(nominalWatermarkFontPx * (availFrontW / Math.max(1, nominalStableW)))
                  );
                } else if (availBackW >= minStableW + 18) {
                  this.watermarkSideState = 'back';
                  if (availBackW < nominalStableW) {
                    watermarkFontPx = Math.max(
                      minWatermarkFontPx,
                      Math.floor(nominalWatermarkFontPx * (availBackW / Math.max(1, nominalStableW)))
                    );
                  }
                } else {
                  this.watermarkSideState = 'fixed_right';
                  watermarkFontPx = minWatermarkFontPx;
                }
              } else if (this.watermarkSideState === 'back') {
                if (availFrontW >= nominalStableW + 48) {
                  this.watermarkSideState = 'front';
                  watermarkFontPx = nominalWatermarkFontPx;
                } else if (availBackW < nominalStableW) {
                  watermarkFontPx = Math.max(
                    minWatermarkFontPx,
                    Math.floor(nominalWatermarkFontPx * (Math.max(1, availBackW) / Math.max(1, nominalStableW)))
                  );
                }
              } else {
                // 'fixed_right' : reste ancré à droite même si le kayak passe dessus
                if (availFrontW >= nominalStableW + 48) {
                  this.watermarkSideState = 'front';
                  watermarkFontPx = nominalWatermarkFontPx;
                } else {
                  watermarkFontPx = minWatermarkFontPx;
                }
              }

              ctx.font = `900 ${watermarkFontPx}px "Exo 2", monospace, sans-serif`;
              const fm = ctx.measureText(val);
              const finalTextW = fm.width;
              const finalAscent = fm.actualBoundingBoxAscent !== undefined && fm.actualBoundingBoxAscent > 0
                ? fm.actualBoundingBoxAscent
                : (watermarkFontPx * 0.72);
              const finalDescent = fm.actualBoundingBoxDescent !== undefined
                ? fm.actualBoundingBoxDescent
                : (watermarkFontPx * 0.08);

              // Centrage optique exact des glyphes sur l'axe médian de la ligne d'eau (watermarkY)
              ctx.textBaseline = 'alphabetic';
              const finalBaselineY = Math.round((watermarkY + (finalAscent - finalDescent) / 2) * 2) / 2;

              ctx.fillStyle = 'rgba(0, 240, 255, 0.34)';
              ctx.shadowColor = '#00f0ff';
              ctx.shadowBlur = 10;

              const kayakOverlapsWatermarkAtFinish = this.watermarkSideState === 'back';

              if (kayakOverlapsWatermarkAtFinish) {
                // Positionné à gauche de tout l'ensemble (kayak + bulles arrière)
                ctx.textAlign = 'right';
                const leftAnchorRightEdge = Math.max(minLeftEdge + finalTextW, Math.min(backClustersLeftEdge - watermarkGap, maxRightEdge));
                ctx.fillText(val, Math.round(leftAnchorRightEdge), finalBaselineY);
              } else if (this.watermarkSideState === 'fixed_right') {
                // Pas assez de place ni devant ni derrière : ancré à droite même si le kayak passe dessus
                ctx.textAlign = 'right';
                ctx.fillText(val, Math.round(Math.max(minLeftEdge + finalTextW, maxRightEdge)), finalBaselineY);
              } else {
                // Toujours à droite des bulles avant du kayak, se déplaçant avec elles sans aucun chevauchement
                ctx.textAlign = 'right';
                const desiredRightX = desiredLeftIfFront + finalTextW;
                ctx.fillText(val, Math.round(desiredRightX), finalBaselineY);
              }
              ctx.restore();
            }
          }
        }
      }
    }

    // 4. Dessin des kayaks visibles : proue alignée juste derrière la ligne de départ à 0 m
    visibleBoats.forEach((boat, visibleIdx) => {
      // Si zoom actif (> 1), positionner chaque kayak visible dans son couloir zoomé (0..visibleCount-1)
      const effectiveLaneIdx = zoom > 1
        ? visibleIdx
        : (this.dynamicLaneMode
            ? (boat.currentLaneIndex !== undefined ? Math.min(boatCount - 1, Math.max(0, boat.currentLaneIndex)) : visibleIdx)
            : Math.max(0, (boat.assignedLane || boat.lane || 1) - 1));
      const y = lanesOriginY + (effectiveLaneIdx + 0.5) * laneH - this.scrollY;
      if (y < topOffset - laneH * 1.5 || y > h + laneH * 1.5) return;
      const progress = Math.min(1.0, Math.max(0, boat.currentDisplayDist / (this.targetDistance || 2000)));
      const rawX = marginX + trackW * progress - hullRx;
      const x = rawX - camOffset;

      const isUser = boat.userId === this.activeUserId;
      const isFocused = boat.userId === this.effectiveFocusedUserId;
      const rawCustom = boat.kayak || (isUser ? this.myKayakCustomization : undefined);
      const custom = rawCustom ? sanitizeKayakCustomization(rawCustom) : undefined;
      const effectiveHullColor = custom?.hullColor || (isUser ? '#00e5ff' : boat.color);
      const effectiveBladeColor = custom?.bladeColor || (isUser ? '#00f0ff' : boat.color);
      const effectiveGlowColor = custom?.glowColor || (isUser ? '#00f0ff' : '#ffe600');
      const effectivePattern = custom?.pattern || (isUser ? 'racing-stripe' : 'solid');

      const isAbandoned = boat.status === 'abandoned';
      const blink = this.getPreAbandonBlinkState(boat, performance.now(), nowSec);

      // Voyant BLE (Orange = CONNECTED / En attente du rameur, Vert = READY / Rameur prêt)
      const isBoatReady = boat.ready !== false && boat.connectionState !== 'CONNECTED';
      ctx.fillStyle = isAbandoned ? '#ef4444' : (isBoatReady ? '#22c55e' : '#f97316');
      ctx.beginPath();
      ctx.arc(7, y, (isCompact ? 3 : 3.8) * Math.min(1.6, boatScale), 0, Math.PI * 2);
      ctx.fill();

      const isMoving = !isAbandoned && (boat.spm > 0 || (boat.splitSec > 0 && boat.currentDisplayDist > 0)) &&
        boat.currentDisplayDist < (this.targetDistance || 2000);
      const effectiveSpm = isAbandoned ? 0 : (boat.spm > 0 ? boat.spm : (isMoving ? 26 : 0));
      const strokeFreq = effectiveSpm > 0 ? effectiveSpm / 60 : 0;
      const laneOffset = (boat.lane || visibleIdx) * 1.1;
      const strokeAngle = isMoving
        ? Math.sin(nowSec * strokeFreq * Math.PI * 2 + laneOffset) * 0.54
        : 0;

      // Envergure des rames proportionnée à la coque et bornée au couloir (marge de sécurité sous les bouées en paysage mobile)
      const oarPivotX = x - hullRx * 0.04;
      const maxOarRatio = isMobileLandscape ? 0.38 : 0.45;
      const rawOarLen = Math.max(hullRy * (isMobileLandscape ? 1.85 : 1.95), (isCompact ? 9.5 : 11.5) * kScale);
      const oarLen = Math.min(laneH * maxOarRatio, isMobileLandscape ? Math.min(28, rawOarLen) : rawOarLen);
      const dxOar = Math.sin(strokeAngle) * oarLen * 0.85;
      const dyOar = Math.cos(strokeAngle) * oarLen;
      const x1 = oarPivotX - dxOar;
      const y1 = y - dyOar;
      const x2 = oarPivotX + dxOar;
      const y2 = y + dyOar;

      ctx.save();
      if (isAbandoned) {
        ctx.globalAlpha = 0.45;
      } else if (blink.isBlinking) {
        ctx.save();
        ctx.strokeStyle = `rgba(239, 68, 68, ${blink.haloAlpha.toFixed(2)})`;
        ctx.shadowColor = '#ef4444';
        ctx.shadowBlur = 14;
        ctx.lineWidth = 2.6 * Math.min(1.5, kScale);
        ctx.beginPath();
        ctx.ellipse(x - 5 * kScale, y, hullRx + 5 * kScale, hullRy + 3.5 * kScale, 0, 0, Math.PI * 2);
        ctx.stroke();
        ctx.restore();
        ctx.globalAlpha = blink.alpha;
      }

      // =========================================================================
      // MISE EN VALEUR JOUEUR CONNECTÉ : Sillage accentué & Traînée d'eau
      // =========================================================================
      if (!isAbandoned && (isUser || isFocused)) {
        ctx.fillStyle = hexToRgba(effectiveGlowColor, 0.36);
        ctx.beginPath();
        ctx.ellipse(Math.max(marginX - camOffset, x - hullRx - 5 * kScale), y, hullRx * 0.65, hullRy * 0.78, 0, 0, Math.PI * 2);
        ctx.fill();

        ctx.fillStyle = hexToRgba(effectiveGlowColor, 0.18);
        ctx.beginPath();
        ctx.ellipse(Math.max(marginX - camOffset, x - hullRx - 13 * kScale), y, hullRx * 0.95, hullRy * 1.05, 0, 0, Math.PI * 2);
        ctx.fill();
      } else {
        const wakeColor = custom ? hexToRgba(effectiveGlowColor, 0.25) : 'rgba(0, 240, 255, 0.18)';
        ctx.fillStyle = wakeColor;
        ctx.beginPath();
        ctx.ellipse(Math.max(marginX - camOffset, x - hullRx - 2 * kScale), y, hullRx * 0.52, hullRy * 0.62, 0, 0, Math.PI * 2);
        ctx.fill();
      }

      // Sillage dynamique en V & halo du kayak suivi en mode Caméra Suiveuse
      if (followMode) {
        this.drawFollowWake(ctx, x, y, boat, nowSec, hullRx, laneH);
        if (isFocused) {
          this.drawFollowHalo(ctx, x, y, hullRx, laneH, nowSec);
        }
      }

      // Éclaboussures d'attaque aux pelles
      if (isMoving && Math.abs(strokeAngle) > 0.22) {
        ctx.fillStyle = isUser ? 'rgba(0, 240, 255, 0.65)' : 'rgba(190, 245, 255, 0.42)';
        ctx.beginPath();
        ctx.arc(x1, y1, (isCompact ? 1.8 : 2.3) * Math.min(1.6, kScale), 0, Math.PI * 2);
        ctx.arc(x2, y2, (isCompact ? 1.8 : 2.3) * Math.min(1.6, kScale), 0, Math.PI * 2);
        ctx.fill();
      }

      // =========================================================================
      // MISE EN VALEUR JOUEUR CONNECTÉ : Halo lumineux / Contour fluo (Glow)
      // =========================================================================
      if (isUser || isFocused) {
        ctx.save();
        ctx.shadowColor = effectiveGlowColor;
        ctx.shadowBlur = 14 + Math.sin(nowSec * 5) * 5;
        ctx.strokeStyle = effectiveGlowColor;
        ctx.lineWidth = 2.2 * Math.min(1.5, kScale);
        ctx.beginPath();
        ctx.ellipse(x - 3.5 * kScale, y, hullRx + 3.5 * kScale, hullRy + 2.5 * kScale, 0, 0, Math.PI * 2);
        ctx.stroke();
        ctx.restore();
      }

      // Manche de la pagaie / rames (carbone sombre + reflets)
      ctx.save();
      ctx.strokeStyle = isUser ? '#00f0ff' : '#cbd5e1';
      ctx.lineWidth = (isCompact ? 1.5 : 1.9) * Math.min(1.5, kScale);
      ctx.lineCap = 'round';
      ctx.beginPath();
      ctx.moveTo(x1, y1);
      ctx.lineTo(x2, y2);
      ctx.stroke();
      ctx.restore();

      // Pelles profilées asymétriques (forme cuillère hydrodynamique)
      const bladeRx = (isCompact ? 3.2 : 4.1) * Math.min(1.55, kScale);
      const bladeRy = (isCompact ? 1.7 : 2.2) * Math.min(1.55, kScale);
      ctx.fillStyle = effectiveBladeColor;
      ctx.strokeStyle = 'rgba(255, 255, 255, 0.92)';
      ctx.lineWidth = 1;

      // Pelle bâbord
      ctx.save();
      ctx.translate(x1, y1);
      ctx.rotate(-strokeAngle * 0.85);
      ctx.beginPath();
      ctx.ellipse(0, 0, bladeRx, bladeRy, 0, 0, Math.PI * 2);
      ctx.fill();
      ctx.stroke();
      ctx.restore();

      // Pelle tribord
      ctx.save();
      ctx.translate(x2, y2);
      ctx.rotate(-strokeAngle * 0.85);
      ctx.beginPath();
      ctx.ellipse(0, 0, bladeRx, bladeRy, 0, 0, Math.PI * 2);
      ctx.fill();
      ctx.stroke();
      ctx.restore();

      // =========================================================================
      // COQUE K1 / SKIFF PROFILÉE HAUT DE GAMME (Courbes de Bézier + Volume 3D)
      // - Proue (droite, x + hullRx) fine et fendante
      // - Maître-bau légèrement en avant du centre, poupe (gauche, x - hullRx) fuselée
      // =========================================================================
      ctx.save();
      const traceHull = () => {
        const bowX = x + hullRx;
        const sternX = x - hullRx;
        ctx.beginPath();
        ctx.moveTo(bowX, y);
        // Flanc supérieur (proue -> maître-bau -> poupe)
        ctx.bezierCurveTo(
          x + hullRx * 0.48, y - hullRy * 0.96,
          x - hullRx * 0.42, y - hullRy * 1.04,
          sternX, y
        );
        // Flanc inférieur (poupe -> maître-bau -> proue)
        ctx.bezierCurveTo(
          x - hullRx * 0.42, y + hullRy * 1.04,
          x + hullRx * 0.48, y + hullRy * 0.96,
          bowX, y
        );
        ctx.closePath();
      };

      // Légère ombre portée sous la coque pour la détacher de l'eau
      ctx.save();
      ctx.shadowColor = 'rgba(0, 0, 0, 0.55)';
      ctx.shadowBlur = 5;
      ctx.shadowOffsetY = 1.5;
      traceHull();

      if (effectivePattern === 'gradient') {
        const grad = ctx.createLinearGradient(x - hullRx, y, x + hullRx, y);
        grad.addColorStop(0, effectiveBladeColor);
        grad.addColorStop(1, effectiveHullColor);
        ctx.fillStyle = grad;
        ctx.fill();
      } else if (effectivePattern === 'dual-tone') {
        ctx.fillStyle = effectiveHullColor;
        ctx.fill();
        ctx.save();
        ctx.clip();
        ctx.fillStyle = effectiveBladeColor;
        ctx.fillRect(x - hullRx, y - hullRy * 2, hullRx * 1.05, hullRy * 4);
        ctx.restore();
      } else {
        ctx.fillStyle = effectiveHullColor;
        ctx.fill();
      }
      ctx.restore();

      // Volume 3D du pont + lignes de pont (deck lines) + motifs
      ctx.save();
      traceHull();
      ctx.clip();

      // Dégradé transversal (lumière zénithale sur le galbe du pont)
      const deckGrad = ctx.createLinearGradient(x, y - hullRy, x, y + hullRy);
      deckGrad.addColorStop(0, 'rgba(255, 255, 255, 0.34)');
      deckGrad.addColorStop(0.45, 'rgba(255, 255, 255, 0.04)');
      deckGrad.addColorStop(1, 'rgba(0, 0, 0, 0.36)');
      ctx.fillStyle = deckGrad;
      ctx.fillRect(x - hullRx, y - hullRy * 1.2, hullRx * 2, hullRy * 2.4);

      // Racing stripes pattern
      if (effectivePattern === 'racing-stripe') {
        ctx.strokeStyle = 'rgba(255, 255, 255, 0.85)';
        ctx.lineWidth = (isCompact ? 1.0 : 1.35) * Math.min(1.4, kScale);
        const stripeOff = Math.max(1.2, hullRy * 0.28);
        ctx.beginPath();
        ctx.moveTo(x - hullRx + 3, y - stripeOff);
        ctx.lineTo(x + hullRx - 3, y - stripeOff);
        ctx.moveTo(x - hullRx + 3, y + stripeOff);
        ctx.lineTo(x + hullRx - 3, y + stripeOff);
        ctx.stroke();
      } else {
        // Nervure centrale de pont (arête hydrodynamique avant & arrière)
        ctx.strokeStyle = 'rgba(255, 255, 255, 0.42)';
        ctx.lineWidth = 1;
        ctx.beginPath();
        ctx.moveTo(x + hullRx * 0.32, y);
        ctx.lineTo(x + hullRx - 2, y);
        ctx.moveTo(x - hullRx + 2, y);
        ctx.lineTo(x - hullRx * 0.42, y);
        ctx.stroke();
      }

      // Pointe d'étrave (nose cap carbone/lumineux à la proue)
      ctx.fillStyle = 'rgba(255, 255, 255, 0.78)';
      ctx.fillRect(x + hullRx * 0.78, y - hullRy * 1.1, hullRx * 0.24, hullRy * 2.2);
      ctx.restore();

      // Contour extérieur net de la coque
      traceHull();
      ctx.strokeStyle = isUser ? '#ffffff' : 'rgba(255, 255, 255, 0.62)';
      ctx.lineWidth = isUser ? 1.6 * Math.min(1.4, kScale) : 1.1;
      ctx.stroke();
      ctx.restore();

      // Hiloire & Cockpit ergonomique (forme goutte d'eau entourée d'un rebord carbone)
      const cockpitX = x - hullRx * 0.06;
      const cockpitRx = hullRx * 0.34;
      const cockpitRy = hullRy * 0.56;
      ctx.save();
      ctx.fillStyle = '#050811';
      ctx.strokeStyle = isUser ? 'rgba(0, 240, 255, 0.75)' : 'rgba(226, 232, 240, 0.45)';
      ctx.lineWidth = 1.1;
      ctx.beginPath();
      ctx.ellipse(cockpitX, y, cockpitRx, cockpitRy, 0, 0, Math.PI * 2);
      ctx.fill();
      ctx.stroke();
      ctx.restore();

      // Rameur (épaules + tête qui accompagne légèrement la cadence du coup de rame)
      const bodyShiftX = Math.sin(strokeAngle) * Math.min(2.2, hullRx * 0.06);
      const rowerX = cockpitX - hullRx * 0.04 + bodyShiftX;
      ctx.save();
      // Épaules / gilet
      ctx.fillStyle = isUser ? '#00f0ff' : effectiveBladeColor;
      ctx.beginPath();
      ctx.ellipse(rowerX, y, hullRy * 0.38, hullRy * 0.50, 0, 0, Math.PI * 2);
      ctx.fill();
      // Tête / casquette
      ctx.fillStyle = isUser ? '#ffe600' : '#fcd34d';
      ctx.strokeStyle = '#060913';
      ctx.lineWidth = 0.9;
      ctx.beginPath();
      ctx.arc(rowerX + hullRx * 0.02, y, Math.max(2.2, hullRy * 0.36), 0, Math.PI * 2);
      ctx.fill();
      ctx.stroke();
      ctx.restore();
      ctx.restore(); // Fin du bloc alpha clignotement / abandon du kayak

      // =========================================================================
      // BULLE DU NOM DU KAYAK ET BULLE DE DONNÉES DE LIGNE D'EAU CONFIGURABLES
      // - Position du nom paramétrable : auto, above, below, front, back, none
      // - Bulle de données un peu réduite pour rester strictement dans la ligne d'eau
      // - Reste à droite (devant le kayak) tant qu'elle est visible avant la ligne d'arrivée ;
      //   à l'arrivée, lorsque le kayak commence à passer dessus / manquer de place devant, bascule à gauche.
      // =========================================================================
      const gap = Math.round((isCompact ? 7 : 10) * boatScale);
      const minXBound = Math.max(4, Math.round((isCompact ? 34 : 44) * Math.min(1.4, boatScale)));
      const maxXBound = Math.min(w - 6, Math.max(minXBound + 60, finishX - 4));

      // 1. Préparation de la bulle de données de ligne d'eau (Donnée 1 · Donnée 2) ou message d'abandon
      const shouldShowDataBadge = isAbandoned || this.isRaceActive || (boat.currentDisplayDist > 0 && boat.status !== 'finished') || boat.status === 'finished';
      const mKeys = isUser
        ? (this.regattaPreferences?.myLaneMetrics || ['position', 'distRemaining'])
        : (this.regattaPreferences?.opponentLaneMetrics || ['distRemaining', 'pace']);
      const dataPosPref = isUser
        ? (this.regattaPreferences?.myLanePosition || 'auto')
        : (this.regattaPreferences?.opponentLanePosition || 'auto');

      const val1 = shouldShowDataBadge ? this.formatMetricValue(mKeys[0], boat) : '';
      const val2 = shouldShowDataBadge ? this.formatMetricValue(mKeys[1], boat) : '';
      const abandonLabel = this.i18n.t('CANVAS_KAYAK_ABANDONED');
      const badgeItems = isAbandoned ? [abandonLabel] : [val1, val2].filter(Boolean);
      const hasDataBadge = badgeItems.length > 0;

      // Dimensions légèrement réduites (~60% de la hauteur du couloir max) pour ne jamais déborder de la ligne d'eau
      const badgeFontPx = Math.min(Math.floor(laneH * 0.33), Math.max(8.5, Math.round((isCompact ? 8.5 : 10) * fontScale)));
      const badgePadX = Math.round((isCompact ? 5 : 6.5) * Math.min(1.5, fontScale));
      const badgeH = Math.min(Math.floor(laneH * 0.62), Math.max(14, Math.round(badgeFontPx + 5 * Math.min(1.4, fontScale))));
      let badgeText = '';
      let badgeW = 0;
      if (hasDataBadge) {
        badgeText = badgeItems.join(' · ');
        ctx.font = `bold ${badgeFontPx}px sans-serif`;
        badgeW = Math.max(
          ctx.measureText(badgeText).width,
          ctx.measureText(this.stabilizeMetricMeasureText(badgeText)).width
        ) + badgePadX * 2;
      }

      const prevBoatHyst = boat.currentDisplayDist <= 1
        ? undefined
        : this.bubbleSideHysteresis.get(boat.userId);

      // Côté résolu pour la bulle de données ('front' = à droite du kayak, 'back' = à gauche du kayak)
      const resolvedDataSide = this.resolveHorizontalBubbleSide(
        dataPosPref,
        prevBoatHyst?.dataSide,
        x + hullRx + gap + badgeW,
        x - hullRx - gap - badgeW,
        minXBound,
        maxXBound
      );

      // 2. Préparation de la bulle du nom du kayak
      const rawNamePosPref: KayakNamePosition = (isUser || isFocused)
        ? (this.regattaPreferences?.myNamePosition || 'auto')
        : (this.regattaPreferences?.opponentNamePosition || 'auto');

      const shortName = isCompact && boat.name.length > 10 ? `${boat.name.slice(0, 9)}…` : boat.name;
      const baseLabelPx = isCompact ? 9 : 10.5;
      const labelFontPx = Math.min(Math.floor(laneH * 0.33), Math.max(8.5, Math.round(baseLabelPx * fontScale)));
      const namePadX = Math.round((isCompact ? 5 : 6.5) * Math.min(1.5, fontScale));
      const nameBoxH = Math.min(Math.floor(laneH * 0.62), Math.max(14, Math.round(labelFontPx + 5 * Math.min(1.4, fontScale))));

      let nameBannerLabel = '';
      if (isUser || isFocused) {
        const myHeaderKey = this.regattaPreferences?.myHeaderMetric || 'distCovered';
        const myHeaderVal = this.formatMetricValue(myHeaderKey, boat);
        nameBannerLabel = `${isUser ? this.i18n.t('CANVAS_BADGE_YOU') : this.i18n.t('CANVAS_BADGE_FOLLOWING')} : ${shortName}${myHeaderVal ? ' · ' + myHeaderVal : ''}`;
      } else {
        const oppHeaderKey = this.regattaPreferences?.opponentHeaderMetric || 'distCovered';
        const oppHeaderVal = this.formatMetricValue(oppHeaderKey, boat);
        nameBannerLabel = `${shortName}${oppHeaderVal ? ' · ' + oppHeaderVal : ''}`;
      }

      ctx.font = `bold ${labelFontPx}px sans-serif`;
      const nameTextW = Math.max(
        ctx.measureText(nameBannerLabel).width,
        ctx.measureText(this.stabilizeMetricMeasureText(nameBannerLabel)).width
      );
      const nameBoxW = nameTextW + namePadX * 2;

      // Résolution de la position effective du nom : 'above' | 'below' | 'front' | 'back' | 'none'
      let resolvedNamePos: 'above' | 'below' | 'front' | 'back' | 'none' = 'front';
      if (rawNamePosPref === 'none') {
        resolvedNamePos = 'none';
      } else if (rawNamePosPref === 'above') {
        resolvedNamePos = (effectiveLaneIdx === 0 || (y - hullRy - nameBoxH - 4 < topOffset)) ? 'below' : 'above';
      } else if (rawNamePosPref === 'below') {
        resolvedNamePos = (y + hullRy + nameBoxH + 4 > h - 2) ? 'above' : 'below';
      } else {
        resolvedNamePos = this.resolveHorizontalBubbleSide(
          rawNamePosPref,
          prevBoatHyst?.nameSide,
          x + hullRx + gap + nameBoxW,
          x - hullRx - gap - nameBoxW,
          minXBound,
          maxXBound
        );
      }

      this.bubbleSideHysteresis.set(boat.userId, {
        dataSide: resolvedDataSide,
        nameSide: resolvedNamePos === 'back' ? 'back' : 'front',
      });

      // 3. Dessin de la bulle du nom du kayak (si visible)
      let occupiedFrontOffset = 0;
      let occupiedBackOffset = 0;

      if (resolvedNamePos !== 'none' && nameBannerLabel) {
        const nameStrokeColor = isUser ? '#00f0ff' : (isFocused ? '#ffe600' : 'rgba(255, 255, 255, 0.45)');
        const nameTextColor = isUser ? '#00f0ff' : (isFocused ? '#ffe600' : '#ffffff');
        const nameBgColor = (isUser || isFocused) ? 'rgba(6, 15, 33, 0.92)' : 'rgba(6, 15, 33, 0.84)';

        let nameBoxX = 0;
        let nameBoxY = 0;

        if (resolvedNamePos === 'above' || resolvedNamePos === 'below') {
          const isBelow = resolvedNamePos === 'below';
          if (isUser || isFocused) {
            const arrowBounce = Math.sin(nowSec * 5.5) * 2;
            ctx.fillStyle = isUser ? '#00f0ff' : '#ffe600';
            ctx.beginPath();
            if (isBelow) {
              const arrowY = y + hullRy + 3 * boatScale + arrowBounce;
              ctx.moveTo(x, arrowY);
              ctx.lineTo(x - 3.8 * boatScale, arrowY + 5.5 * boatScale);
              ctx.lineTo(x + 3.8 * boatScale, arrowY + 5.5 * boatScale);
              ctx.closePath();
              ctx.fill();
              nameBoxY = Math.min(h - nameBoxH - 2, arrowY + 6.5 * boatScale);
            } else {
              const arrowY = Math.max(topOffset + nameBoxH + 5, y - hullRy - 3 * boatScale + arrowBounce);
              ctx.moveTo(x, arrowY);
              ctx.lineTo(x - 3.8 * boatScale, arrowY - 5.5 * boatScale);
              ctx.lineTo(x + 3.8 * boatScale, arrowY - 5.5 * boatScale);
              ctx.closePath();
              ctx.fill();
              nameBoxY = Math.max(topOffset + 2, arrowY - 6.5 * boatScale - nameBoxH);
            }
          } else {
            if (isBelow) {
              nameBoxY = Math.min(h - nameBoxH - 2, y + hullRy + 3 * boatScale);
            } else {
              nameBoxY = Math.max(topOffset + 2, y - hullRy - 3 * boatScale - nameBoxH);
            }
          }
          nameBoxX = Math.max(6, Math.min(w - nameBoxW - 6, x - nameBoxW / 2));
        } else if (resolvedNamePos === 'front') {
          nameBoxX = Math.min(maxXBound - nameBoxW, x + hullRx + gap);
          nameBoxY = y - nameBoxH / 2;
          occupiedFrontOffset = nameBoxW + Math.round(5 * boatScale);
        } else {
          // 'back'
          nameBoxX = Math.max(minXBound, x - hullRx - gap - nameBoxW);
          nameBoxY = y - nameBoxH / 2;
          occupiedBackOffset = nameBoxW + Math.round(5 * boatScale);
        }

        ctx.save();
        ctx.fillStyle = nameBgColor;
        ctx.strokeStyle = nameStrokeColor;
        ctx.lineWidth = ((isUser || isFocused) ? 1.3 : 0.9) * Math.min(1.4, boatScale);
        const nameRadius = Math.min(6, nameBoxH / 2);
        if (typeof ctx.roundRect === 'function') {
          ctx.beginPath();
          ctx.roundRect(nameBoxX, nameBoxY, nameBoxW, nameBoxH, nameRadius);
          ctx.fill();
          ctx.stroke();
        } else {
          ctx.fillRect(nameBoxX, nameBoxY, nameBoxW, nameBoxH);
          ctx.strokeRect(nameBoxX, nameBoxY, nameBoxW, nameBoxH);
        }
        ctx.fillStyle = nameTextColor;
        ctx.font = `bold ${labelFontPx}px sans-serif`;
        ctx.textAlign = 'left';
        ctx.textBaseline = 'middle';
        ctx.fillText(nameBannerLabel, nameBoxX + namePadX, nameBoxY + nameBoxH / 2);
        ctx.restore();
      }

      // 4. Dessin de la bulle de données sur la ligne d'eau (Donnée 1 · Donnée 2)
      if (hasDataBadge) {
        const rankInfo = this.getRacerRank(boat.userId);
        const badgeColor = isUser ? (rankInfo?.color || '#00f0ff') : 'rgba(0, 240, 255, 0.75)';

        let frontBadgeX = x + hullRx + gap + occupiedFrontOffset;
        let backBadgeX = x - hullRx - gap - occupiedBackOffset - badgeW;

        let badgeX = resolvedDataSide === 'front' ? frontBadgeX : backBadgeX;
        // Si la bulle du nom occupe déjà ce côté et qu'on manque de place, basculer de l'autre côté s'il est libre (avec marge d'hystérésis)
        if (resolvedDataSide === 'front' && frontBadgeX + badgeW > maxXBound) {
          if (occupiedFrontOffset > 0 && backBadgeX >= minXBound + 18) {
            badgeX = backBadgeX;
          } else {
            badgeX = Math.max(minXBound, maxXBound - badgeW);
          }
        } else if (resolvedDataSide === 'back' && backBadgeX < minXBound) {
          if (occupiedBackOffset > 0 && frontBadgeX + badgeW <= maxXBound - 18) {
            badgeX = frontBadgeX;
          } else {
            badgeX = minXBound;
          }
        }

        const badgeY = y - badgeH / 2;

        ctx.save();
        ctx.fillStyle = isAbandoned
          ? 'rgba(127, 29, 29, 0.92)'
          : (isUser ? 'rgba(6, 15, 33, 0.92)' : 'rgba(6, 15, 33, 0.84)');
        ctx.strokeStyle = isAbandoned ? '#ef4444' : badgeColor;
        ctx.lineWidth = (isAbandoned || isUser ? 1.3 : 1.0) * Math.min(1.4, boatScale);
        if (isAbandoned) {
          ctx.shadowColor = '#ef4444';
          ctx.shadowBlur = 6;
        } else if (isUser) {
          ctx.shadowColor = badgeColor;
          ctx.shadowBlur = (rankInfo?.rank && rankInfo.rank <= 3) ? 6 : 3;
        }

        const radius = badgeH / 2;
        if (typeof ctx.roundRect === 'function') {
          ctx.beginPath();
          ctx.roundRect(badgeX, badgeY, badgeW, badgeH, radius);
          ctx.fill();
          ctx.stroke();
        } else {
          ctx.beginPath();
          ctx.rect(badgeX, badgeY, badgeW, badgeH);
          ctx.fill();
          ctx.stroke();
        }
        ctx.restore();

        ctx.save();
        ctx.fillStyle = isAbandoned ? '#fecaca' : '#ffffff';
        ctx.font = `bold ${badgeFontPx}px sans-serif`;
        ctx.textAlign = 'left';
        ctx.textBaseline = 'middle';
        ctx.fillText(badgeText, badgeX + badgePadX, y);
        ctx.restore();
      }
    });
    ctx.restore();

    // 5. Repères de distance épinglés en haut du plan d'eau
    if (followMode) {
      this.drawFollowTopMarkers(ctx, { w, topOffset, camOffset, markerFontPx });
      this.drawFollowOverlays(ctx, { w, topOffset, camOffset });
    }
    ctx.font = `700 ${markerFontPx}px monospace`;
    ctx.fillStyle = 'rgba(0, 240, 255, 0.85)';
    markers.forEach((pct) => {
      const x = marginX + trackW * pct - camOffset;
      if (x < -20 || x > w + 20) return;
      const label = `${Math.round(pct * this.targetDistance)}m`;
      const tw = ctx.measureText(label).width;
      const tx = Math.max(4, Math.min(w - tw - 4, x - tw / 2));
      ctx.fillText(label, tx, Math.max(markerFontPx + 2, topOffset - 6));
    });

    // 6. Barre de défilement verticale élégante (si contenu scrollable)
    if (this.maxScrollY > 0) {
      const scrollbarW = 4;
      const scrollbarX = w - scrollbarW - 4;
      const trackTop = topOffset + 2;
      const trackH = Math.max(20, h - topOffset - bottomPad - 4);
      const thumbH = Math.max(20, Math.round((h / totalTrackH) * trackH));
      const thumbY = trackTop + Math.round((this.scrollY / this.maxScrollY) * (trackH - thumbH));

      ctx.save();
      ctx.fillStyle = 'rgba(0, 240, 255, 0.12)';
      ctx.fillRect(scrollbarX, trackTop, scrollbarW, trackH);

      ctx.fillStyle = 'rgba(0, 240, 255, 0.7)';
      ctx.shadowColor = '#00f0ff';
      ctx.shadowBlur = 4;
      if (typeof ctx.roundRect === 'function') {
        ctx.beginPath();
        ctx.roundRect(scrollbarX, thumbY, scrollbarW, thumbH, 2);
        ctx.fill();
      } else {
        ctx.fillRect(scrollbarX, thumbY, scrollbarW, thumbH);
      }
      ctx.restore();
    }
  }

  /**
   * Rendu complet de la vue Régate en mode portrait vertical (bas → haut).
   * Couloirs côte à côte de gauche à droite (largeur min 46 px + scroll horizontal),
   * départ à 0 m en bas, arrivée en haut, bateaux orientés vers le haut.
   */
  /** 0 = normal, 1 = Or/Ambre (coureur connecté ou suivi si spectateur), 2 = Cyan (suivi alors que le joueur a son couloir) */
  private getLaneHighlightLevel(boat: BoatRenderState | undefined): 0 | 1 | 2 {
    if (!boat) return 0;
    if (boat.userId === this.activeUserId) return 1;
    if (boat.userId === this.frameFollowedId) {
      return this.boatsMap.has(this.activeUserId) ? 2 : 1;
    }
    return 0;
  }

  private drawVerticalPortraitScene(
    ctx: CanvasRenderingContext2D,
    w: number,
    h: number,
    followMode: boolean,
    nowSec: number
  ): void {
    const raceDist = this.targetDistance || 2000;
    ctx.fillStyle = '#060d1d';
    ctx.fillRect(0, 0, w, h);

    const { visibleBoats } = this.getVisibleBoatsWindow();
    const maxAssigned = visibleBoats.reduce((max, b) => Math.max(max, b.assignedLane || b.lane || 1), visibleBoats.length);
    const boatCount = Math.max(1, Math.max(visibleBoats.length, maxAssigned));

    const rightOffset = followMode ? this.minimapWidth : 0;
    const leftPad = 12;
    const rightPad = 12;
    const waterW = Math.max(60, w - rightOffset);
    const availW = Math.max(46, waterW - leftPad - rightPad);
    const laneW = Math.max(46, availW / boatCount);
    const totalTrackW = leftPad + boatCount * laneW + rightPad;
    this.maxScrollX = Math.max(0, Math.round(totalTrackW - waterW));
    this.scrollX = Math.max(0, Math.min(this.maxScrollX, this.scrollX));

    // Centrage horizontal automatique sur le couloir du joueur/bateau suivi
    if (this.maxScrollX > 0 && Date.now() - this.lastUserScrollTime > 3500) {
      const targetUserId = this.effectiveFocusedUserId;
      const targetIdx = targetUserId ? visibleBoats.findIndex((b) => b.userId === targetUserId) : -1;
      if (targetIdx >= 0) {
        const targetBoat = visibleBoats[targetIdx];
        const effectiveLaneIdx = this.dynamicLaneMode
          ? (targetBoat.currentLaneIndex !== undefined ? Math.min(boatCount - 1, Math.max(0, targetBoat.currentLaneIndex)) : targetIdx)
          : Math.max(0, (targetBoat.assignedLane || targetBoat.lane || 1) - 1);
        const targetCenterX = leftPad + (effectiveLaneIdx + 0.5) * laneW;
        const desiredScrollX = Math.max(0, Math.min(this.maxScrollX, targetCenterX - waterW / 2));
        this.scrollX += (desiredScrollX - this.scrollX) * 0.08;
      }
    }

    const topPad = followMode ? 0 : 42;
    const bottomPad = followMode ? 0 : 44;
    const trackH = followMode ? raceDist * PIXELS_PER_METER : Math.max(120, h - topPad - bottomPad);
    const bottomY = h - bottomPad;

    const targetUserId = this.effectiveFocusedUserId;
    const targetBoat = this.boatsMap.get(targetUserId);
    if (followMode) {
      this.updateFollowCamera(targetBoat, h);
    } else {
      this.cameraX += (0 - this.cameraX) * 0.08;
    }
    const camOffset = this.cameraX;

    const toScreenY = (distM: number): number => {
      if (followMode) {
        return boatScreenY(distM, camOffset, h);
      }
      const p = Math.min(1.0, Math.max(0, distM / raceDist));
      return bottomY - trackH * p;
    };

    const startLineY = toScreenY(0);
    const finishLineY = toScreenY(raceDist);

    ctx.save();
    ctx.beginPath();
    ctx.rect(0, 0, waterW, h);
    ctx.clip();

    // 1. Couloirs verticaux (gauche → droite)
    for (let l = 0; l < boatCount; l++) {
      const laneLeftX = leftPad + l * laneW - this.scrollX;
      if (laneLeftX + laneW < -10 || laneLeftX > waterW + 10) continue;
      const boatInLane = this.dynamicLaneMode
        ? visibleBoats[l]
        : visibleBoats.find((b) => (b.assignedLane || b.lane || 1) === l + 1);
      const hlLevel = this.getLaneHighlightLevel(boatInLane);

      const laneGrad = ctx.createLinearGradient(laneLeftX, 0, laneLeftX + laneW, 0);
      if (hlLevel === 1) {
        laneGrad.addColorStop(0, 'rgba(255, 184, 0, 0.25)');
        laneGrad.addColorStop(0.5, 'rgba(255, 184, 0, 0.11)');
        laneGrad.addColorStop(1, 'rgba(255, 184, 0, 0.25)');
      } else if (hlLevel === 2) {
        laneGrad.addColorStop(0, 'rgba(0, 240, 255, 0.16)');
        laneGrad.addColorStop(0.5, 'rgba(0, 240, 255, 0.06)');
        laneGrad.addColorStop(1, 'rgba(0, 240, 255, 0.16)');
      } else if (l % 2 === 0) {
        laneGrad.addColorStop(0, 'rgba(15, 34, 68, 0.42)');
        laneGrad.addColorStop(0.5, 'rgba(9, 21, 44, 0.25)');
        laneGrad.addColorStop(1, 'rgba(15, 34, 68, 0.42)');
      } else {
        laneGrad.addColorStop(0, 'rgba(7, 16, 34, 0.45)');
        laneGrad.addColorStop(0.5, 'rgba(4, 10, 22, 0.25)');
        laneGrad.addColorStop(1, 'rgba(7, 16, 34, 0.45)');
      }
      ctx.fillStyle = laneGrad;
      ctx.fillRect(laneLeftX, 0, laneW, h);
    }

    const xTrackLeft = leftPad - this.scrollX;
    const xTrackRight = leftPad + boatCount * laneW - this.scrollX;
    const visibleCenterX = (Math.max(0, xTrackLeft) + Math.min(waterW, xTrackRight)) / 2;

    const getBorderHighlight = (l: number): 0 | 1 | 2 => {
      const leftBoat = l > 0
        ? (this.dynamicLaneMode ? visibleBoats[l - 1] : visibleBoats.find((b) => (b.assignedLane || b.lane || 1) === l))
        : undefined;
      const rightBoat = l < boatCount
        ? (this.dynamicLaneMode ? visibleBoats[l] : visibleBoats.find((b) => (b.assignedLane || b.lane || 1) === l + 1))
        : undefined;
      const ll = this.getLaneHighlightLevel(leftBoat);
      const rl = this.getLaneHighlightLevel(rightBoat);
      if (ll === 1 || rl === 1) return 1;
      if (ll === 2 || rl === 2) return 2;
      return 0;
    };

    // 2. Repères de distance horizontaux (100 m / 500 m) + ligne départ / arrivée
    if (followMode) {
      const { startM, endM } = visibleRangeM(camOffset, h, 30);
      for (const m of multiplesInRange(DISTANCE_MARK_M, startM, endM, raceDist)) {
        const y = toScreenY(m);
        if (y < -20 || y > h + 20) continue;
        const isMajor = m % SIGN_MARK_M === 0;
        ctx.save();
        if (m === 0) {
          ctx.strokeStyle = 'rgba(0, 240, 255, 0.85)';
          ctx.lineWidth = 2.2;
          ctx.setLineDash([5, 4]);
        } else {
          ctx.strokeStyle = isMajor ? 'rgba(255, 230, 0, 0.42)' : 'rgba(0, 240, 255, 0.18)';
          ctx.lineWidth = isMajor ? 1.8 : 1;
        }
        ctx.beginPath();
        ctx.moveTo(xTrackLeft, y);
        ctx.lineTo(xTrackRight, y);
        ctx.stroke();
        ctx.restore();

        if (m > 0 && m < raceDist) {
          ctx.save();
          ctx.font = `900 ${isMajor ? 27 : 19}px monospace`;
          ctx.fillStyle = isMajor ? 'rgba(255, 230, 0, 0.34)' : 'rgba(0, 240, 255, 0.24)';
          ctx.textAlign = 'center';
          ctx.textBaseline = 'bottom';
          ctx.fillText(`${m}m`, visibleCenterX, y - 4);
          ctx.restore();
        }
      }

      // Câbles & bouées verticaux (culling sur la fenêtre visible)
      const buoyMs = multiplesInRange(BUOY_SPACING_M, startM, endM, raceDist);
      for (let l = 0; l <= boatCount; l++) {
        const bx = leftPad + l * laneW - this.scrollX;
        if (bx < -12 || bx > waterW + 12) continue;
        const edgeLevel = getBorderHighlight(l);
        ctx.strokeStyle = edgeLevel === 1
          ? 'rgba(255, 184, 0, 0.82)'
          : (edgeLevel === 2 ? 'rgba(0, 240, 255, 0.70)' : 'rgba(0, 240, 255, 0.22)');
        ctx.lineWidth = edgeLevel > 0 ? 2.0 : 1.1;
        ctx.beginPath();
        ctx.moveTo(bx, Math.max(0, finishLineY));
        ctx.lineTo(bx, Math.min(h, startLineY));
        ctx.stroke();

        for (const m of buoyMs) {
          const by = toScreenY(m);
          if (by < -6 || by > h + 6) continue;
          const color = buoyColorAt(m, raceDist);
          ctx.fillStyle = color === 'red' ? '#ff0055' : color === 'yellow' ? '#ffe600' : '#f8fafc';
          ctx.beginPath();
          ctx.arc(bx, by, m % SIGN_MARK_M === 0 ? 3 : 2, 0, Math.PI * 2);
          ctx.fill();
        }
      }
    } else {
      const pcts = [0, 0.25, 0.5, 0.75, 1.0];
      for (const pct of pcts) {
        const y = bottomY - trackH * pct;
        ctx.save();
        if (pct === 0) {
          ctx.strokeStyle = 'rgba(0, 240, 255, 0.75)';
          ctx.lineWidth = 2;
          ctx.setLineDash([5, 4]);
        } else {
          ctx.strokeStyle = 'rgba(0, 240, 255, 0.16)';
          ctx.lineWidth = 1;
        }
        ctx.beginPath();
        ctx.moveTo(xTrackLeft, y);
        ctx.lineTo(xTrackRight, y);
        ctx.stroke();
        ctx.restore();

        if (pct > 0 && pct < 1) {
          ctx.save();
          ctx.font = '900 20px monospace';
          ctx.fillStyle = 'rgba(0, 240, 255, 0.25)';
          ctx.textAlign = 'center';
          ctx.textBaseline = 'bottom';
          ctx.fillText(`${Math.round(pct * raceDist)}m`, visibleCenterX, y - 4);
          ctx.restore();
        }
      }

      const numSubBuoys = 20;
      for (let l = 0; l <= boatCount; l++) {
        const bx = leftPad + l * laneW - this.scrollX;
        if (bx < -12 || bx > waterW + 12) continue;
        const edgeLevel = getBorderHighlight(l);
        ctx.strokeStyle = edgeLevel === 1
          ? 'rgba(255, 184, 0, 0.82)'
          : (edgeLevel === 2 ? 'rgba(0, 240, 255, 0.70)' : 'rgba(0, 240, 255, 0.22)');
        ctx.lineWidth = edgeLevel > 0 ? 1.8 : 1;
        ctx.beginPath();
        ctx.moveTo(bx, finishLineY);
        ctx.lineTo(bx, startLineY);
        ctx.stroke();

        for (let bIdx = 0; bIdx <= numSubBuoys; bIdx++) {
          const pct = bIdx / numSubBuoys;
          const by = bottomY - trackH * pct;
          const isRedZone = pct <= 0.08 || pct >= 0.875;
          ctx.fillStyle = pct === 1 ? '#ffe600' : isRedZone ? '#ff0055' : bIdx % 2 === 0 ? '#ffe600' : '#f8fafc';
          ctx.beginPath();
          ctx.arc(bx, by, bIdx % 5 === 0 ? 2.6 : 1.8, 0, Math.PI * 2);
          ctx.fill();
        }
      }
    }

    // Ligne d'arrivée dorée en haut
    if (finishLineY >= -20 && finishLineY <= h + 20) {
      ctx.strokeStyle = '#ffe600';
      ctx.lineWidth = 2.6;
      ctx.beginPath();
      ctx.moveTo(xTrackLeft, finishLineY);
      ctx.lineTo(xTrackRight, finishLineY);
      ctx.stroke();
    }

    if (visibleBoats.length === 0) {
      ctx.font = '600 13px sans-serif';
      ctx.fillStyle = 'rgba(226, 232, 240, 0.65)';
      ctx.textAlign = 'center';
      ctx.fillText(this.i18n.t('CANVAS_WAITING'), waterW / 2, h / 2);
      ctx.restore();
      return;
    }

    // 3. Badges de couloir (L1, L2...) en bas de chaque couloir
    for (let l = 0; l < boatCount; l++) {
      const laneCenterX = leftPad + (l + 0.5) * laneW - this.scrollX;
      if (laneCenterX < -30 || laneCenterX > waterW + 30) continue;
      const boatInLane = this.dynamicLaneMode
        ? visibleBoats[l]
        : visibleBoats.find((b) => (b.assignedLane || b.lane || 1) === l + 1);
      const hlLevel = this.getLaneHighlightLevel(boatInLane);
      const pillW = Math.min(laneW - 6, 30);
      const pillH = 16;
      const pillX = Math.round(laneCenterX - pillW / 2);
      const pillY = h - pillH - 6;

      ctx.save();
      ctx.fillStyle = hlLevel === 1
        ? 'rgba(255, 184, 0, 0.27)'
        : (hlLevel === 2 ? 'rgba(0, 240, 255, 0.2)' : 'rgba(6, 15, 33, 0.84)');
      ctx.strokeStyle = hlLevel === 1
        ? '#ffb800'
        : (hlLevel === 2 ? '#00f0ff' : 'rgba(0, 240, 255, 0.38)');
      ctx.lineWidth = hlLevel > 0 ? 1.5 : 1;
      if (typeof ctx.roundRect === 'function') {
        ctx.beginPath();
        ctx.roundRect(pillX, pillY, pillW, pillH, 4);
        ctx.fill();
        ctx.stroke();
      } else {
        ctx.fillRect(pillX, pillY, pillW, pillH);
        ctx.strokeRect(pillX, pillY, pillW, pillH);
      }
      ctx.font = '800 9.5px monospace';
      ctx.fillStyle = hlLevel === 1
        ? '#ffd166'
        : (hlLevel === 2 ? '#00f0ff' : 'rgba(226, 232, 240, 0.88)');
      ctx.textAlign = 'center';
      ctx.textBaseline = 'middle';
      ctx.fillText(`L${l + 1}`, laneCenterX, pillY + pillH / 2);
      ctx.restore();
    }

    // 4. Dessin des kayaks orientés vers le haut (rotation -90°)
    const kScale = followMode ? 1.32 : 1.05;
    const hullRx = 18 * kScale;
    const hullRy = Math.min(laneW * 0.26, Math.max(4.5, hullRx * 0.26));
    const followedDist = this.boatsMap.get(this.frameFollowedId)?.currentDisplayDist
      ?? this.boatsMap.get(this.activeUserId)?.currentDisplayDist
      ?? 0;

    visibleBoats.forEach((boat, visibleIdx) => {
      const effectiveLaneIdx = this.dynamicLaneMode
        ? (boat.currentLaneIndex !== undefined ? Math.min(boatCount - 1, Math.max(0, boat.currentLaneIndex)) : visibleIdx)
        : Math.max(0, (boat.assignedLane || boat.lane || 1) - 1);
      const x = leftPad + (effectiveLaneIdx + 0.5) * laneW - this.scrollX;
      if (x < -laneW || x > waterW + laneW) return;

      const bowY = toScreenY(boat.currentDisplayDist);
      const y = bowY + hullRx; // centre du kayak juste derrière sa proue
      if (y < -hullRx * 2.5 || y > h + hullRx * 2.5) return;

      const isUser = boat.userId === this.activeUserId;
      const isFocused = boat.userId === this.effectiveFocusedUserId;
      const rawCustom = boat.kayak || (isUser ? this.myKayakCustomization : undefined);
      const custom = rawCustom ? sanitizeKayakCustomization(rawCustom) : undefined;
      const effectiveHullColor = custom?.hullColor || (isUser ? '#00e5ff' : boat.color);
      const effectiveBladeColor = custom?.bladeColor || (isUser ? '#00f0ff' : boat.color);
      const effectiveGlowColor = custom?.glowColor || (isUser ? '#00f0ff' : '#ffe600');

      const isAbandoned = boat.status === 'abandoned';
      const blink = this.getPreAbandonBlinkState(boat, performance.now(), nowSec);
      const isMoving = !isAbandoned && (boat.spm > 0 || (boat.splitSec > 0 && boat.currentDisplayDist > 0)) && boat.currentDisplayDist < raceDist;
      const effectiveSpm = isAbandoned ? 0 : (boat.spm > 0 ? boat.spm : (isMoving ? 26 : 0));
      const strokeFreq = effectiveSpm > 0 ? effectiveSpm / 60 : 0;
      const strokeAngle = isMoving
        ? Math.sin(nowSec * strokeFreq * Math.PI * 2 + (boat.lane || visibleIdx) * 1.1) * 0.54
        : 0;

      // Coque + pelles + sillage en repère local pivoté (-90° : proue vers le haut)
      ctx.save();
      ctx.translate(x, y);
      ctx.rotate(-Math.PI / 2);

      if (isAbandoned) {
        ctx.globalAlpha = 0.45;
      } else if (blink.isBlinking) {
        ctx.save();
        ctx.strokeStyle = `rgba(239, 68, 68, ${blink.haloAlpha.toFixed(2)})`;
        ctx.shadowColor = '#ef4444';
        ctx.shadowBlur = 14;
        ctx.lineWidth = 2.6;
        ctx.beginPath();
        ctx.ellipse(0, 0, hullRx + 5 * kScale, hullRy + 3.5 * kScale, 0, 0, Math.PI * 2);
        ctx.stroke();
        ctx.restore();
        ctx.globalAlpha = blink.alpha;
      }

      if (!isAbandoned && (isUser || isFocused)) {
        ctx.fillStyle = hexToRgba(effectiveGlowColor, 0.34);
        ctx.beginPath();
        ctx.ellipse(-hullRx - 5 * kScale, 0, hullRx * 0.65, hullRy * 0.78, 0, 0, Math.PI * 2);
        ctx.fill();
      }
      if (followMode) {
        this.drawFollowWake(ctx, 0, 0, boat, nowSec, hullRx, laneW);
        if (isFocused) {
          this.drawFollowHalo(ctx, 0, 0, hullRx, laneW, nowSec);
        }
      }

      const oarPivotX = -hullRx * 0.04;
      const oarLen = Math.min(laneW * 0.44, Math.max(hullRy * 1.95, 10.5 * kScale));
      const dxOar = Math.sin(strokeAngle) * oarLen * 0.85;
      const dyOar = Math.cos(strokeAngle) * oarLen;

      ctx.strokeStyle = 'rgba(226, 232, 240, 0.82)';
      ctx.lineWidth = 1.6;
      ctx.beginPath();
      ctx.moveTo(oarPivotX - dxOar, -dyOar);
      ctx.lineTo(oarPivotX + dxOar, dyOar);
      ctx.stroke();

      ctx.fillStyle = effectiveBladeColor;
      ctx.beginPath();
      ctx.ellipse(oarPivotX - dxOar, -dyOar, 2.2, 4.2, strokeAngle, 0, Math.PI * 2);
      ctx.ellipse(oarPivotX + dxOar, dyOar, 2.2, 4.2, strokeAngle, 0, Math.PI * 2);
      ctx.fill();

      // Coque fuselée
      ctx.fillStyle = effectiveHullColor;
      ctx.beginPath();
      ctx.moveTo(hullRx, 0);
      ctx.quadraticCurveTo(hullRx * 0.35, -hullRy, -hullRx * 0.85, -hullRy * 0.65);
      ctx.lineTo(-hullRx, 0);
      ctx.lineTo(-hullRx * 0.85, hullRy * 0.65);
      ctx.quadraticCurveTo(hullRx * 0.35, hullRy, hullRx, 0);
      ctx.closePath();
      ctx.fill();
      ctx.strokeStyle = isUser ? '#ffffff' : 'rgba(255,255,255,0.45)';
      ctx.lineWidth = isUser ? 1.4 : 0.9;
      ctx.stroke();

      // Hiloire / rameur
      ctx.fillStyle = '#060d1d';
      ctx.beginPath();
      ctx.ellipse(-hullRx * 0.08, 0, hullRx * 0.22, hullRy * 0.52, 0, 0, Math.PI * 2);
      ctx.fill();
      ctx.restore();

      // Nom court à la pointe du kayak (borné au couloir)
      const shortName = (boat.name || this.i18n.t('RACER')).trim();
      const maxLabelW = Math.max(36, laneW - 6);
      ctx.save();
      ctx.font = `${isUser ? '800' : '700'} 10px sans-serif`;
      let displayName = shortName;
      while (displayName.length > 3 && ctx.measureText(displayName).width > maxLabelW) {
        displayName = displayName.slice(0, -2) + '…';
      }
      const labelY = Math.max(12, bowY - 8);
      ctx.textAlign = 'center';
      ctx.textBaseline = 'middle';
      ctx.fillStyle = 'rgba(6, 13, 29, 0.78)';
      const tw = Math.min(maxLabelW, ctx.measureText(displayName).width + 6);
      ctx.fillRect(x - tw / 2, labelY - 7, tw, 14);
      ctx.fillStyle = isUser ? '#00f0ff' : '#e2e8f0';
      ctx.fillText(displayName, x, labelY, maxLabelW);

      // Métriques affichées uniquement pour mon kayak et les concurrents proches (±50 m), ou message d'abandon
      const isNearby = Math.abs(boat.currentDisplayDist - followedDist) <= 50;
      if (isAbandoned) {
        const abandonLabel = this.i18n.t('CANVAS_KAYAK_ABANDONED');
        const metricY = Math.min(h - 28, y + hullRx + 12);
        ctx.font = 'bold 9px sans-serif';
        const mw = Math.min(maxLabelW, ctx.measureText(abandonLabel).width + 8);
        ctx.fillStyle = 'rgba(127, 29, 29, 0.92)';
        ctx.strokeStyle = '#ef4444';
        ctx.lineWidth = 1;
        ctx.fillRect(x - mw / 2, metricY - 7, mw, 14);
        ctx.strokeRect(x - mw / 2, metricY - 7, mw, 14);
        ctx.fillStyle = '#fecaca';
        ctx.fillText(abandonLabel, x, metricY, maxLabelW - 4);
      } else if (isUser || isFocused || isNearby) {
        const metricKey = isUser
          ? (this.regattaPreferences?.myLaneMetrics?.[0] || 'pace')
          : (this.regattaPreferences?.opponentLaneMetrics?.[0] || 'pace');
        const paceLabel = this.formatMetricValue(metricKey, boat);
        const distLabel = `${Math.round(boat.currentDisplayDist)}m`;
        const combinedLabel = (isUser || isFocused)
          ? (paceLabel ? `${distLabel} · ${paceLabel}` : distLabel)
          : paceLabel;
        if (combinedLabel) {
          const metricY = Math.min(h - 28, y + hullRx + 10);
          ctx.font = (isUser || isFocused) ? '800 10px monospace' : '700 9px monospace';
          ctx.fillStyle = isUser ? '#ffd166' : (isFocused ? '#00f0ff' : 'rgba(226, 232, 240, 0.85)');
          ctx.fillText(combinedLabel, x, metricY, maxLabelW);
        }
      }
      ctx.restore();
    });

    // Badge compteur de distance parcourue bien visible en vue portrait
    const distBadgeBoat = this.boatsMap.get(this.activeUserId) ?? this.boatsMap.get(this.frameFollowedId);
    if (distBadgeBoat) {
      const hlLevel = this.getLaneHighlightLevel(distBadgeBoat);
      const accent = hlLevel === 1 ? '#ffb800' : '#00f0ff';
      const accentText = hlLevel === 1 ? '#ffd166' : '#00f0ff';
      const distVal = `${Math.round(distBadgeBoat.currentDisplayDist)}m`;
      const goalVal = ` / ${raceDist}m`;
      ctx.save();
      ctx.font = '900 17px monospace';
      const valW = ctx.measureText(distVal).width;
      ctx.font = '700 11px monospace';
      const goalW = ctx.measureText(goalVal).width;
      const padX = 10;
      const pillW = valW + goalW + padX * 2;
      const pillH = 30;
      const badgeOrigin = this.getPortraitDistBadgeOrigin();
      const pillX = badgeOrigin.x;
      const pillY = Math.min(Math.max(8, h - pillH - 8), badgeOrigin.y);
      ctx.fillStyle = 'rgba(6, 13, 29, 0.86)';
      ctx.strokeStyle = accent;
      ctx.lineWidth = 1.4;
      if (typeof ctx.roundRect === 'function') {
        ctx.beginPath();
        ctx.roundRect(pillX, pillY, pillW, pillH, 8);
        ctx.fill();
        ctx.stroke();
      } else {
        ctx.fillRect(pillX, pillY, pillW, pillH);
        ctx.strokeRect(pillX, pillY, pillW, pillH);
      }
      ctx.textAlign = 'left';
      ctx.textBaseline = 'middle';
      ctx.font = '900 17px monospace';
      ctx.fillStyle = accentText;
      ctx.fillText(distVal, pillX + padX, pillY + pillH / 2);
      ctx.font = '700 11px monospace';
      ctx.fillStyle = '#94a3b8';
      ctx.fillText(goalVal, pillX + padX + valW, pillY + pillH / 2 + 1.5);
      ctx.restore();
    }

    ctx.restore();

    // 5. Mini-map verticale sur le bord droit + badges hors-champ haut/bas
    if (followMode) {
      this.drawVerticalFollowOverlays(ctx, waterW, h, camOffset, raceDist);
    }

    // 6. Barre de défilement horizontale en bas si > largeur écran
    if (this.maxScrollX > 0) {
      const barY = h - 4;
      const trackBarW = Math.max(40, waterW - 16);
      const thumbW = Math.max(24, Math.round((waterW / totalTrackW) * trackBarW));
      const thumbX = 8 + Math.round((this.scrollX / this.maxScrollX) * (trackBarW - thumbW));
      ctx.fillStyle = 'rgba(0, 240, 255, 0.14)';
      ctx.fillRect(8, barY, trackBarW, 3);
      ctx.fillStyle = 'rgba(0, 240, 255, 0.72)';
      ctx.fillRect(thumbX, barY, thumbW, 3);
    }
  }

  /** Calcule l'origine (x, y) du badge distance en portrait juste sous le bouton de mode de lignes */
  private getPortraitDistBadgeOrigin(): { x: number; y: number } {
    const wrapperEl = this.wrapperRef?.nativeElement;
    const controlsEl = this.topLeftControlsRef?.nativeElement;
    if (wrapperEl && controlsEl) {
      const wrapperRect = wrapperEl.getBoundingClientRect();
      const controlsRect = controlsEl.getBoundingClientRect();
      if (controlsRect.height > 0 && wrapperRect.height > 0) {
        return {
          x: Math.max(8, Math.round(controlsRect.left - wrapperRect.left)),
          y: Math.max(46, Math.round(controlsRect.bottom - wrapperRect.top + 8)),
        };
      }
    }
    return { x: 8, y: 46 };
  }

  /** Mini-map verticale + badges hors-champ en haut (devant) et en bas (derrière) */
  private drawVerticalFollowOverlays(
    ctx: CanvasRenderingContext2D,
    waterW: number,
    h: number,
    camOffset: number,
    raceDist: number
  ): void {
    const followedId = this.frameFollowedId;
    const all = Array.from(this.boatsMap.values());

    if (this.minimapRef) {
      const range = visibleRangeM(camOffset, h, 0);
      const frame: MinimapFrame = {
        racers: all.map((b) => ({
          userId: b.userId,
          name: b.name,
          dist: b.currentDisplayDist,
          color: b.color,
          isSelf: b.userId === this.activeUserId
        })),
        targetDistance: raceDist,
        followedId,
        viewStartM: range.startM,
        viewEndM: range.endM
      };
      this.minimapRef.render(frame, waterW, h);
    }

    this.offscreenHits = [];
    const followed = this.boatsMap.get(followedId);
    if (!followed) return;

    const res = computeVerticalOffscreenBadges(
      all.map((b) => ({ userId: b.userId, name: b.name, dist: b.currentDisplayDist })),
      followedId,
      followed.currentDisplayDist,
      camOffset,
      h,
      2
    );

    const badgeH = 26;
    const gapY = 4;
    const maxBadgeW = Math.max(110, waterW * 0.44);
    ctx.save();
    ctx.font = '700 11px sans-serif';
    ctx.textBaseline = 'middle';

    const drawEdge = (items: typeof res.top, isTop: boolean) => {
      items.forEach((b, i) => {
        const textW = Math.min(maxBadgeW - 16, ctx.measureText(b.label).width);
        const bw = textW + 16;
        const bx = Math.round((waterW - bw) / 2);
        const by = isTop ? 8 + i * (badgeH + gapY) : h - 28 - (i + 1) * (badgeH + gapY);
        ctx.fillStyle = 'rgba(6, 13, 29, 0.9)';
        ctx.strokeStyle = 'rgba(0, 240, 255, 0.85)';
        ctx.lineWidth = 1.3;
        if (typeof ctx.roundRect === 'function') {
          ctx.beginPath();
          ctx.roundRect(bx, by, bw, badgeH, badgeH / 2);
          ctx.fill();
          ctx.stroke();
        } else {
          ctx.fillRect(bx, by, bw, badgeH);
          ctx.strokeRect(bx, by, bw, badgeH);
        }
        ctx.fillStyle = '#e2e8f0';
        ctx.textAlign = 'left';
        ctx.fillText(b.label, bx + 8, by + badgeH / 2, textW);
        this.offscreenHits.push({ x: bx - 4, y: by - 2, w: bw + 8, h: badgeH + 4, userId: b.userId });
      });
    };

    drawEdge(res.top, true);
    drawEdge(res.bottom, false);
    ctx.restore();
  }
}

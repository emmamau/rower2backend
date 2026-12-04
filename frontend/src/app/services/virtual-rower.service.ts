import { Injectable, OnDestroy, signal } from '@angular/core';

export type AutoRowPace = 'slow' | 'medium' | 'fast';

export interface AutoRowPaceConfig {
  key: AutoRowPace;
  spm: number;
  targetWatts: number;
  label: string;
}

export const AUTO_ROW_PACES: AutoRowPaceConfig[] = [
  { key: 'slow', spm: 18, targetWatts: 140, label: 'Lent' },
  { key: 'medium', spm: 24, targetWatts: 220, label: 'Moyen' },
  { key: 'fast', spm: 30, targetWatts: 310, label: 'Rapide' },
];

export interface VirtualRowerMetrics {
  instantPower: number;
  avgPower: number;
  instantPace: number;
  avgPace: number;
  strokeRate: number;
  avgStrokeRate: number;
  totalDistance: number;
  strokeCount: number;
  elapsedTime: number;
  calories: number;
  isMoving: boolean;
}

/**
 * Moteur physique du rameur virtuel (Mode Test) :
 * Simule les coups de rame (impulsion + glisse sur l'eau) et produit des métriques réalistes
 * selon la formule Concept2 (P = 2.80 * v^3).
 */
export class VirtualRowerEngine {
  private _speedMs = 0;
  private _distanceM = 0;
  private _strokeCount = 0;
  private _elapsedSec = 0;
  private _totalWorkJoules = 0;
  private _strokeRateSpm = 0;
  private _lastStrokeAtMs: number | null = null;
  private _recentIntervalsSec: number[] = [];

  get speedMs(): number {
    return this._speedMs;
  }

  get distanceMeters(): number {
    return this._distanceM;
  }

  get strokeCount(): number {
    return this._strokeCount;
  }

  triggerStroke(targetWatts = 220, nowMs = Date.now()): void {
    this._strokeCount += 1;

    if (this._lastStrokeAtMs !== null) {
      const dt = (nowMs - this._lastStrokeAtMs) / 1000;
      if (dt >= 0.8 && dt <= 6.0) {
        this._recentIntervalsSec.push(dt);
        if (this._recentIntervalsSec.length > 4) {
          this._recentIntervalsSec.shift();
        }
        const avgInterval =
          this._recentIntervalsSec.reduce((a, b) => a + b, 0) / this._recentIntervalsSec.length;
        this._strokeRateSpm = Math.min(42, Math.max(12, 60 / avgInterval));
      } else {
        this._recentIntervalsSec = [];
        this._strokeRateSpm = 20;
      }
    } else {
      this._strokeRateSpm = 20;
    }
    this._lastStrokeAtMs = nowMs;

    const clampedWatts = Math.min(600, Math.max(60, targetWatts));
    const targetSpeed = Math.cbrt(clampedWatts / 2.8);
    this._speedMs = Math.max(this._speedMs, targetSpeed * 0.82);
    this._speedMs = Math.min(7.0, Math.max(0, this._speedMs * 0.35 + targetSpeed * 0.65));
  }

  tick(dtSeconds: number, nowMs = Date.now()): VirtualRowerMetrics {
    if (dtSeconds <= 0) {
      return this.currentMetrics();
    }

    this._elapsedSec += dtSeconds;

    const sinceLastStroke =
      this._lastStrokeAtMs === null ? 99 : (nowMs - this._lastStrokeAtMs) / 1000;

    if (sinceLastStroke > 0.6) {
      this._speedMs *= Math.exp(-0.48 * dtSeconds);
      if (this._speedMs < 0.15) {
        this._speedMs = 0;
      }
    }

    if (sinceLastStroke > 4.5) {
      this._strokeRateSpm = 0;
    }

    this._distanceM += this._speedMs * dtSeconds;

    const instantPower =
      this._speedMs > 0.2
        ? Math.min(800, Math.max(0, Math.round(2.8 * this._speedMs * this._speedMs * this._speedMs)))
        : 0;
    this._totalWorkJoules += instantPower * dtSeconds;

    return this.currentMetrics(instantPower);
  }

  currentMetrics(instantPower?: number): VirtualRowerMetrics {
    const watts =
      instantPower ??
      (this._speedMs > 0.2
        ? Math.min(800, Math.max(0, Math.round(2.8 * this._speedMs * this._speedMs * this._speedMs)))
        : 0);
    const paceSec =
      this._speedMs > 0.25 ? Math.min(999, Math.max(60, Math.round(500 / this._speedMs))) : 0;
    const avgPower =
      this._elapsedSec > 1.0 ? Math.round(this._totalWorkJoules / this._elapsedSec) : watts;
    const avgSpeed = this._elapsedSec > 1.0 ? this._distanceM / this._elapsedSec : this._speedMs;
    const avgPace =
      avgSpeed > 0.25 ? Math.min(999, Math.max(60, Math.round(500 / avgSpeed))) : paceSec;
    const roundedRate = Number(this._strokeRateSpm.toFixed(1));

    return {
      instantPower: watts,
      avgPower,
      instantPace: paceSec,
      avgPace,
      strokeRate: roundedRate,
      avgStrokeRate: roundedRate,
      totalDistance: Math.round(this._distanceM),
      strokeCount: this._strokeCount,
      elapsedTime: Math.round(this._elapsedSec),
      calories: Math.round(this._totalWorkJoules / 1000),
      isMoving: this._speedMs > 0.25,
    };
  }

  reset(): void {
    this._speedMs = 0;
    this._distanceM = 0;
    this._strokeCount = 0;
    this._elapsedSec = 0;
    this._totalWorkJoules = 0;
    this._strokeRateSpm = 0;
    this._lastStrokeAtMs = null;
    this._recentIntervalsSec = [];
  }
}

@Injectable({
  providedIn: 'root',
})
export class VirtualRowerService implements OnDestroy {
  private readonly engine = new VirtualRowerEngine();
  private physicsTimer: ReturnType<typeof setInterval> | null = null;
  private autoRowTimer: ReturnType<typeof setInterval> | null = null;
  private lastTickMs = 0;

  readonly isActive = signal<boolean>(false);
  readonly autoRowPace = signal<AutoRowPace | null>(null);
  readonly metrics = signal<VirtualRowerMetrics>(this.engine.currentMetrics());

  activate(): void {
    if (this.isActive()) return;
    this.engine.reset();
    this.autoRowPace.set(null);
    this.isActive.set(true);
    this.metrics.set(this.engine.currentMetrics());
    this.startPhysicsLoop();
  }

  deactivate(): void {
    this.stopAutoRowTimer();
    this.stopPhysicsLoop();
    this.autoRowPace.set(null);
    this.isActive.set(false);
    this.engine.reset();
    this.metrics.set(this.engine.currentMetrics());
  }

  resetToZero(): void {
    this.stopAutoRowTimer();
    this.autoRowPace.set(null);
    this.engine.reset();
    this.lastTickMs = Date.now();
    this.metrics.set(this.engine.currentMetrics());
  }

  stopAutoRow(): void {
    this.stopAutoRowTimer();
    this.autoRowPace.set(null);
  }

  setAutoRowPace(pace: AutoRowPace | null): void {
    if (!this.isActive()) return;
    this.stopAutoRowTimer();
    this.autoRowPace.set(pace);

    if (!pace) return;
    const cfg = AUTO_ROW_PACES.find((p) => p.key === pace);
    if (!cfg) return;

    this.engine.triggerStroke(cfg.targetWatts, Date.now());
    this.metrics.set(this.engine.currentMetrics());

    const intervalMs = Math.round(60000 / cfg.spm);
    this.autoRowTimer = setInterval(() => {
      if (!this.isActive()) {
        this.stopAutoRowTimer();
        return;
      }
      this.engine.triggerStroke(cfg.targetWatts, Date.now());
      this.metrics.set(this.engine.currentMetrics());
    }, intervalMs);
  }

  triggerManualStroke(targetWatts = 220): void {
    if (!this.isActive()) return;
    const activePace = this.autoRowPace();
    const watts = activePace
      ? (AUTO_ROW_PACES.find((p) => p.key === activePace)?.targetWatts ?? targetWatts)
      : targetWatts;
    this.engine.triggerStroke(watts, Date.now());
    this.metrics.set(this.engine.currentMetrics());
  }

  private startPhysicsLoop(): void {
    this.stopPhysicsLoop();
    this.lastTickMs = Date.now();
    this.physicsTimer = setInterval(() => {
      const now = Date.now();
      const dt = Math.min(1.0, Math.max(0.01, (now - this.lastTickMs) / 1000));
      this.lastTickMs = now;
      const m = this.engine.tick(dt, now);
      this.metrics.set(m);
    }, 250);
  }

  private stopPhysicsLoop(): void {
    if (this.physicsTimer !== null) {
      clearInterval(this.physicsTimer);
      this.physicsTimer = null;
    }
  }

  private stopAutoRowTimer(): void {
    if (this.autoRowTimer !== null) {
      clearInterval(this.autoRowTimer);
      this.autoRowTimer = null;
    }
  }

  ngOnDestroy(): void {
    this.deactivate();
  }
}

import test from 'node:test';
import assert from 'node:assert/strict';

// Miroir pur de VirtualRowerEngine (frontend/src/app/services/virtual-rower.service.ts)
class VirtualRowerEngine {
  constructor() {
    this.reset();
  }

  triggerStroke(targetWatts = 220, nowMs = Date.now()) {
    this._strokeCount += 1;
    if (this._lastStrokeAtMs !== null) {
      const dt = (nowMs - this._lastStrokeAtMs) / 1000;
      if (dt >= 0.8 && dt <= 6.0) {
        this._recentIntervalsSec.push(dt);
        if (this._recentIntervalsSec.length > 4) this._recentIntervalsSec.shift();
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

  tick(dtSeconds, nowMs = Date.now()) {
    if (dtSeconds <= 0) return this.currentMetrics();
    this._elapsedSec += dtSeconds;
    const sinceLastStroke =
      this._lastStrokeAtMs === null ? 99 : (nowMs - this._lastStrokeAtMs) / 1000;
    if (sinceLastStroke > 0.6) {
      this._speedMs *= Math.exp(-0.48 * dtSeconds);
      if (this._speedMs < 0.15) this._speedMs = 0;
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

  currentMetrics(instantPower) {
    const watts =
      instantPower ??
      (this._speedMs > 0.2
        ? Math.min(800, Math.max(0, Math.round(2.8 * this._speedMs * this._speedMs * this._speedMs)))
        : 0);
    const paceSec =
      this._speedMs > 0.25 ? Math.min(999, Math.max(60, Math.round(500 / this._speedMs))) : 0;
    return {
      instantPower: watts,
      instantPace: paceSec,
      strokeRate: Number(this._strokeRateSpm.toFixed(1)),
      totalDistance: Math.round(this._distanceM),
      strokeCount: this._strokeCount,
      isMoving: this._speedMs > 0.25,
    };
  }

  reset() {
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

test('VirtualRowerEngine advances distance on strokes and decays when idle', () => {
  const engine = new VirtualRowerEngine();
  const t0 = 1_000_000;

  engine.triggerStroke(220, t0);
  const m1 = engine.tick(0.5, t0 + 500);
  assert.equal(m1.strokeCount, 1);
  assert.ok(m1.totalDistance > 0, 'distance should increase after stroke');
  assert.ok(m1.instantPower > 100, 'power should be positive');
  assert.equal(m1.isMoving, true);

  // Decay over 10 seconds with no stroke
  const mIdle = engine.tick(10, t0 + 10_500);
  assert.equal(mIdle.instantPower, 0);
  assert.equal(mIdle.strokeRate, 0);
  assert.equal(mIdle.isMoving, false);

  engine.reset();
  const mReset = engine.currentMetrics();
  assert.equal(mReset.totalDistance, 0);
  assert.equal(mReset.strokeCount, 0);
});

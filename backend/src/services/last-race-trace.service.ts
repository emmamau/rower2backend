import db from "../models";
import { LastRaceTraceAttributes, RaceTraceSample } from "../models/last-race-trace.model";
import { Op } from "sequelize";

const LastRaceTraces = db.lastRaceTraces;

interface LiveRaceBuffer {
  raceId: string;
  userId: string;
  lastSampleTimeSec: number;
  lastElapsedSec: number;
  hrSum: number;
  hrCount: number;
  maxHr: number;
  powerSum: number;
  powerCount: number;
  paceSum: number;
  paceCount: number;
  spmSum: number;
  spmCount: number;
  cumulativeKj: number;
  cumulativeKcal: number;
  samples: RaceTraceSample[];
}

const MAX_STORED_SAMPLES = 400;
const SAMPLE_INTERVAL_SEC = 1.5;

export class LastRaceTraceService {
  private static instance: LastRaceTraceService;
  private liveBuffers = new Map<string, LiveRaceBuffer>();
  private inMemoryTraces = new Map<string, LastRaceTraceAttributes & { samples: RaceTraceSample[] }>();

  private constructor() {}

  public static getInstance(): LastRaceTraceService {
    if (!LastRaceTraceService.instance) {
      LastRaceTraceService.instance = new LastRaceTraceService();
    }
    return LastRaceTraceService.instance;
  }

  private key(raceId: string, userId: string): string {
    return `${raceId}__${userId}`;
  }

  /**
   * Records a live telemetry tick for a participant and returns running session totals
   * (avgHeartRate, maxHeartRate, totalWorkKj, totalEnergy kcal).
   */
  public recordTick(params: {
    raceId: string;
    userId: string;
    elapsedSec: number;
    distanceM: number;
    powerWatts: number;
    paceSec: number;
    speedKmh: number;
    strokeRate: number;
    heartRate: number;
    explicitCalories?: number;
    isFinished?: boolean;
  }): {
    avgHeartRate: number;
    maxHeartRate: number;
    totalWorkKj: number;
    totalEnergy: number;
  } {
    const k = this.key(params.raceId, params.userId);
    let buf = this.liveBuffers.get(k);
    if (!buf) {
      buf = {
        raceId: params.raceId,
        userId: params.userId,
        lastSampleTimeSec: -SAMPLE_INTERVAL_SEC,
        lastElapsedSec: 0,
        hrSum: 0,
        hrCount: 0,
        maxHr: 0,
        powerSum: 0,
        powerCount: 0,
        paceSum: 0,
        paceCount: 0,
        spmSum: 0,
        spmCount: 0,
        cumulativeKj: 0,
        cumulativeKcal: 0,
        samples: [],
      };
      this.liveBuffers.set(k, buf);
    }

    const t = Math.max(0, Number(params.elapsedSec) || 0);
    const dt = Math.max(0, Math.min(10, t - buf.lastElapsedSec));
    buf.lastElapsedSec = Math.max(buf.lastElapsedSec, t);

    const p = Math.max(0, Math.round(Number(params.powerWatts) || 0));
    const hr = Math.max(0, Math.round(Number(params.heartRate) || 0));
    const pace = Math.max(0, Math.round(Number(params.paceSec) || 0));
    const spm = Math.max(0, Number((Number(params.strokeRate) || 0).toFixed(1)));
    const v = Math.max(0, Number((Number(params.speedKmh) || 0).toFixed(1)));
    const d = Math.max(0, Math.round(Number(params.distanceM) || 0));

    if (p > 0) {
      buf.powerSum += p;
      buf.powerCount++;
      buf.cumulativeKj += (p * dt) / 1000;
    }
    if (pace > 0) {
      buf.paceSum += pace;
      buf.paceCount++;
    }
    if (spm > 0) {
      buf.spmSum += spm;
      buf.spmCount++;
    }
    if (hr > 0) {
      buf.hrSum += hr;
      buf.hrCount++;
      if (hr > buf.maxHr) buf.maxHr = hr;
    }

    if (params.explicitCalories && params.explicitCalories > 0) {
      buf.cumulativeKcal = Math.max(buf.cumulativeKcal, Math.round(params.explicitCalories));
    } else {
      // Standard ergometer approximation: ~24% human efficiency + 300 kcal/h basal metabolic rate
      const basalKcal = (t / 3600) * 300;
      buf.cumulativeKcal = Math.max(buf.cumulativeKcal, Math.round(buf.cumulativeKj + basalKcal));
    }

    if (t - buf.lastSampleTimeSec >= SAMPLE_INTERVAL_SEC || params.isFinished || buf.samples.length === 0) {
      buf.lastSampleTimeSec = t;
      buf.samples.push({
        t: Number(t.toFixed(1)),
        d,
        p,
        v,
        pace,
        spm,
        hr,
        kcal: Math.round(buf.cumulativeKcal),
        kj: Number(buf.cumulativeKj.toFixed(1)),
      });
    }

    return {
      avgHeartRate: buf.hrCount > 0 ? Math.round(buf.hrSum / buf.hrCount) : 0,
      maxHeartRate: buf.maxHr,
      totalWorkKj: Number(buf.cumulativeKj.toFixed(1)),
      totalEnergy: Math.round(buf.cumulativeKcal),
    };
  }

  /**
   * Downsamples an array of samples to at most `maxCount` points while preserving first & last.
   */
  private downsample(samples: RaceTraceSample[], maxCount: number): RaceTraceSample[] {
    if (samples.length <= maxCount) return samples;
    const result: RaceTraceSample[] = [samples[0]];
    const step = (samples.length - 1) / (maxCount - 1);
    for (let i = 1; i < maxCount - 1; i++) {
      result.push(samples[Math.round(i * step)]);
    }
    result.push(samples[samples.length - 1]);
    return result;
  }

  /**
   * Finalizes and overwrites the user's single stored last race trace.
   */
  public async finalizeLastRaceTrace(params: {
    raceId: string;
    userId: string;
    canonicalUserIds?: string[];
    targetDistance: number;
    netDistance: number;
    elapsedTime: number;
    avgPower: number;
    avgPace: number;
    avgSpeedKmh: number;
    avgStrokeRate: number;
    finalRank?: number | null;
  }): Promise<void> {
    const k = this.key(params.raceId, params.userId);
    const buf = this.liveBuffers.get(k);
    if (!buf || buf.samples.length === 0) {
      return;
    }

    const samples = this.downsample(buf.samples, MAX_STORED_SAMPLES);
    const avgHeartRate = buf.hrCount > 0 ? Math.round(buf.hrSum / buf.hrCount) : 0;
    const maxHeartRate = buf.maxHr;
    const totalWorkKj = Number(buf.cumulativeKj.toFixed(1));
    const totalEnergy = Math.round(buf.cumulativeKcal);
    const avgPower = buf.powerCount > 0 ? Math.round(buf.powerSum / buf.powerCount) : params.avgPower;
    const avgPace = buf.paceCount > 0 ? Math.round(buf.paceSum / buf.paceCount) : params.avgPace;
    const avgStrokeRate = buf.spmCount > 0 ? Number((buf.spmSum / buf.spmCount).toFixed(1)) : params.avgStrokeRate;

    const ownerId = (params.canonicalUserIds && params.canonicalUserIds[0]) || params.userId;
    const record: LastRaceTraceAttributes = {
      userId: ownerId,
      activityId: params.raceId,
      raceDate: new Date(),
      targetDistance: params.targetDistance,
      netDistance: params.netDistance,
      elapsedTime: params.elapsedTime,
      avgPower,
      avgPace,
      avgSpeedKmh: params.avgSpeedKmh,
      avgStrokeRate,
      avgHeartRate,
      maxHeartRate,
      totalEnergy,
      totalWorkKj,
      finalRank: params.finalRank ?? null,
      samplesJson: JSON.stringify(samples),
    };

    this.inMemoryTraces.set(ownerId, { ...record, samples });
    for (const alias of params.canonicalUserIds || []) {
      if (alias) this.inMemoryTraces.set(alias, { ...record, samples });
    }

    try {
      await LastRaceTraces.upsert(record);
    } catch {
      // Tolerant to offline DB / test mode
    }

    this.liveBuffers.delete(k);
  }

  public clearBuffer(raceId: string, userId: string): void {
    this.liveBuffers.delete(this.key(raceId, userId));
  }

  /**
   * Retrieves the user's last race trace (parsed samples) from DB or memory fallback.
   */
  public async getLastRaceTrace(
    userId: string,
    additionalIds: string[] = []
  ): Promise<(Omit<LastRaceTraceAttributes, "samplesJson"> & { samples: RaceTraceSample[] }) | null> {
    const ids = Array.from(new Set([userId, ...additionalIds].filter(Boolean)));
    try {
      const row = await LastRaceTraces.findOne({
        where: { userId: { [Op.in]: ids } },
        order: [["raceDate", "DESC"]],
      });
      if (row) {
        const plain = row.get({ plain: true }) as LastRaceTraceAttributes;
        let samples: RaceTraceSample[] = [];
        try {
          samples = JSON.parse(plain.samplesJson || "[]");
        } catch {
          samples = [];
        }
        return {
          userId: plain.userId,
          activityId: plain.activityId,
          raceDate: plain.raceDate,
          targetDistance: plain.targetDistance,
          netDistance: plain.netDistance,
          elapsedTime: plain.elapsedTime,
          avgPower: plain.avgPower,
          avgPace: plain.avgPace,
          avgSpeedKmh: plain.avgSpeedKmh,
          avgStrokeRate: plain.avgStrokeRate,
          avgHeartRate: plain.avgHeartRate,
          maxHeartRate: plain.maxHeartRate,
          totalEnergy: plain.totalEnergy,
          totalWorkKj: plain.totalWorkKj,
          finalRank: plain.finalRank,
          samples,
        };
      }
    } catch {
      // Offline DB fallback
    }

    for (const id of ids) {
      const mem = this.inMemoryTraces.get(id);
      if (mem) {
        const { samplesJson: _omit, ...rest } = mem;
        return rest;
      }
    }
    return null;
  }

  /**
   * Helper for tests or direct seeding of a last race trace.
   */
  public setInMemoryTrace(trace: LastRaceTraceAttributes & { samples: RaceTraceSample[] }): void {
    this.inMemoryTraces.set(trace.userId, trace);
  }
}

export default LastRaceTraceService.getInstance();

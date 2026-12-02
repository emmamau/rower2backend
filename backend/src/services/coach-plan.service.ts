import crypto from "crypto";
import { Op } from "sequelize";
import db from "../models";
import { calculateBotPhysics } from "../utils/league.util";

const CoachTrainingPlans = db.coachTrainingPlans;
const Activities = db.activities;

export const MAX_COACH_PLANS_PER_USER = 10;

export interface CoachTarget {
  targetPowerW?: number | null;
  targetSpm?: number | null;
  targetHrBpm?: number | null;
  targetPaceSec?: number | null;
}

export interface CoachBlock extends CoachTarget {
  id: string;
  effortType: "duration" | "strokes";
  effortValue: number; // seconds if duration, strokes if strokes
  restDurationSec: number; // 0 = no rest
  repetitions: number; // 1..50
}

export interface CoachPlanDto {
  id: string;
  userId: string;
  title: string;
  warmupDurationSec: number;
  warmupTarget: CoachTarget | null;
  blocks: CoachBlock[];
  cooldownDurationSec: number;
  cooldownTarget: CoachTarget | null;
  estimatedDurationSec: number;
  estimatedDistanceM: number;
  createdAt?: string;
  updatedAt?: string;
}

export interface CoachSequenceStep {
  index: number;
  phaseType: "warmup" | "work" | "rest" | "cooldown";
  blockIndex: number;
  blockTotal: number;
  repIndex: number;
  repTotal: number;
  criterion: "duration" | "strokes";
  targetValue: number; // seconds or strokes
  targetPowerW: number | null;
  targetSpm: number | null;
  targetHrBpm: number | null;
  targetPaceSec: number | null;
  botPaceSec: number;
}

export interface CoachLiveState {
  mode: "ghost" | "plan";
  planId?: string;
  planTitle?: string;
  stepIndex: number;
  totalSteps: number;
  phaseType: "warmup" | "work" | "rest" | "cooldown" | "finished";
  blockIndex: number;
  blockTotal: number;
  repIndex: number;
  repTotal: number;
  criterion: "duration" | "strokes";
  targetValue: number;
  remainingValue: number;
  targetPowerW: number | null;
  targetSpm: number | null;
  targetHrBpm: number | null;
  targetPaceSec: number | null;
  botPaceSec: number;
  nextPhase?: {
    phaseType: "warmup" | "work" | "rest" | "cooldown" | "finished";
    criterion: "duration" | "strokes";
    targetValue: number;
    repIndex: number;
    repTotal: number;
    targetPowerW: number | null;
    targetSpm: number | null;
    targetHrBpm: number | null;
    targetPaceSec: number | null;
  } | null;
}

export interface GhostPrResult {
  found: boolean;
  targetDistance: number;
  bestPaceSec: number | null;
  bestTimeSec: number | null;
  avgPower: number | null;
  avgStrokeRate: number | null;
  achievedAt: string | null;
}

function clampNullableInt(val: unknown, min: number, max: number): number | null {
  if (val === null || val === undefined || val === "") return null;
  const n = Number(val);
  if (!Number.isFinite(n) || n <= 0) return null;
  return Math.min(max, Math.max(min, Math.round(n)));
}

function normalizeTarget(raw: any): CoachTarget | null {
  if (!raw || typeof raw !== "object") return null;
  const targetPowerW = clampNullableInt(raw.targetPowerW ?? raw.power ?? raw.target_power_w, 40, 1200);
  const targetSpm = clampNullableInt(raw.targetSpm ?? raw.spm ?? raw.strokeRate ?? raw.target_spm, 10, 60);
  const targetHrBpm = clampNullableInt(raw.targetHrBpm ?? raw.hr ?? raw.heartRate ?? raw.target_hr_bpm, 60, 220);
  const targetPaceSec = clampNullableInt(raw.targetPaceSec ?? raw.pace ?? raw.target_pace_sec, 75, 300);

  if (targetPowerW === null && targetSpm === null && targetHrBpm === null && targetPaceSec === null) {
    return null;
  }
  return { targetPowerW, targetSpm, targetHrBpm, targetPaceSec };
}

export function targetToPaceSec(target: CoachTarget | null | undefined, defaultPaceSec = 145): number {
  if (target?.targetPaceSec && target.targetPaceSec > 0) {
    return Math.min(300, Math.max(75, target.targetPaceSec));
  }
  if (target?.targetPowerW && target.targetPowerW > 0) {
    const speedMs = Math.cbrt(target.targetPowerW / 2.8);
    if (speedMs > 0.5) {
      return Math.min(300, Math.max(75, Math.round(500 / speedMs)));
    }
  }
  if (target?.targetSpm && target.targetSpm > 0) {
    const speedMs = Math.min(6.2, Math.max(1.8, ((target.targetSpm - 18) / 14) * 5.0));
    return Math.min(300, Math.max(75, Math.round(500 / speedMs)));
  }
  if (target?.targetHrBpm && target.targetHrBpm > 0) {
    const ratio = Math.min(1, Math.max(0, (target.targetHrBpm - 110) / 85));
    return Math.round(175 - ratio * 67); // 110 bpm -> 175s, 195 bpm -> 108s
  }
  return defaultPaceSec;
}

export function validateAndNormalizePlanInput(input: any): {
  title: string;
  warmupDurationSec: number;
  warmupTarget: CoachTarget | null;
  blocks: CoachBlock[];
  cooldownDurationSec: number;
  cooldownTarget: CoachTarget | null;
} {
  const title = String(input?.title || "")
    .replace(/[\u0000-\u001F\u007F]/g, "")
    .trim()
    .slice(0, 80);

  if (!title) {
    throw new Error("Le titre du plan d'entraînement est obligatoire.");
  }

  const warmupDurationSec = Math.min(3600, Math.max(0, Math.round(Number(input?.warmupDurationSec ?? 0) || 0)));
  const warmupTarget = normalizeTarget(input?.warmupTarget);

  const cooldownDurationSec = Math.min(3600, Math.max(0, Math.round(Number(input?.cooldownDurationSec ?? 0) || 0)));
  const cooldownTarget = normalizeTarget(input?.cooldownTarget);

  const rawBlocks = Array.isArray(input?.blocks) ? input.blocks : [];
  if (rawBlocks.length === 0) {
    throw new Error("Le plan doit contenir au moins un bloc d'entraînement.");
  }
  if (rawBlocks.length > 12) {
    throw new Error("Un plan ne peut pas dépasser 12 blocs d'entraînement.");
  }

  const blocks: CoachBlock[] = rawBlocks.map((b: any, idx: number) => {
    const effortType: "duration" | "strokes" =
      String(b?.effortType || "duration").toLowerCase() === "strokes" ? "strokes" : "duration";
    const rawEffort = Math.round(Number(b?.effortValue ?? 0) || 0);
    const effortValue = effortType === "strokes"
      ? Math.min(2000, Math.max(1, rawEffort || 20))
      : Math.min(7200, Math.max(5, rawEffort || 30));

    const restDurationSec = Math.min(1800, Math.max(0, Math.round(Number(b?.restDurationSec ?? 0) || 0)));
    const repetitions = Math.min(50, Math.max(1, Math.round(Number(b?.repetitions ?? 1) || 1)));
    const target = normalizeTarget(b);

    return {
      id: String(b?.id || `blk_${idx + 1}`),
      effortType,
      effortValue,
      restDurationSec,
      repetitions,
      targetPowerW: target?.targetPowerW ?? null,
      targetSpm: target?.targetSpm ?? null,
      targetHrBpm: target?.targetHrBpm ?? null,
      targetPaceSec: target?.targetPaceSec ?? null,
    };
  });

  return {
    title,
    warmupDurationSec,
    warmupTarget,
    blocks,
    cooldownDurationSec,
    cooldownTarget,
  };
}

export function compilePlanTimeline(plan: {
  warmupDurationSec: number;
  warmupTarget?: CoachTarget | null;
  blocks: CoachBlock[];
  cooldownDurationSec: number;
  cooldownTarget?: CoachTarget | null;
}): CoachSequenceStep[] {
  const steps: CoachSequenceStep[] = [];
  let idx = 0;

  if (plan.warmupDurationSec > 0) {
    const botPaceSec = targetToPaceSec(plan.warmupTarget, 160);
    steps.push({
      index: idx++,
      phaseType: "warmup",
      blockIndex: 0,
      blockTotal: plan.blocks.length,
      repIndex: 1,
      repTotal: 1,
      criterion: "duration",
      targetValue: plan.warmupDurationSec,
      targetPowerW: plan.warmupTarget?.targetPowerW ?? null,
      targetSpm: plan.warmupTarget?.targetSpm ?? null,
      targetHrBpm: plan.warmupTarget?.targetHrBpm ?? null,
      targetPaceSec: plan.warmupTarget?.targetPaceSec ?? null,
      botPaceSec,
    });
  }

  plan.blocks.forEach((blk, bIdx) => {
    const workPaceSec = targetToPaceSec(blk, 132);
    for (let rep = 1; rep <= blk.repetitions; rep++) {
      steps.push({
        index: idx++,
        phaseType: "work",
        blockIndex: bIdx + 1,
        blockTotal: plan.blocks.length,
        repIndex: rep,
        repTotal: blk.repetitions,
        criterion: blk.effortType,
        targetValue: blk.effortValue,
        targetPowerW: blk.targetPowerW ?? null,
        targetSpm: blk.targetSpm ?? null,
        targetHrBpm: blk.targetHrBpm ?? null,
        targetPaceSec: blk.targetPaceSec ?? null,
        botPaceSec: workPaceSec,
      });

      if (blk.restDurationSec > 0 && !(rep === blk.repetitions && bIdx === plan.blocks.length - 1 && plan.cooldownDurationSec > 0)) {
        // Note: if restDurationSec > 0, include rest after each rep (even last rep if no cooldown, or between reps)
        steps.push({
          index: idx++,
          phaseType: "rest",
          blockIndex: bIdx + 1,
          blockTotal: plan.blocks.length,
          repIndex: rep,
          repTotal: blk.repetitions,
          criterion: "duration",
          targetValue: blk.restDurationSec,
          targetPowerW: null,
          targetSpm: 18,
          targetHrBpm: null,
          targetPaceSec: 170,
          botPaceSec: 170,
        });
      }
    }
  });

  if (plan.cooldownDurationSec > 0) {
    const botPaceSec = targetToPaceSec(plan.cooldownTarget, 168);
    steps.push({
      index: idx++,
      phaseType: "cooldown",
      blockIndex: plan.blocks.length,
      blockTotal: plan.blocks.length,
      repIndex: 1,
      repTotal: 1,
      criterion: "duration",
      targetValue: plan.cooldownDurationSec,
      targetPowerW: plan.cooldownTarget?.targetPowerW ?? null,
      targetSpm: plan.cooldownTarget?.targetSpm ?? null,
      targetHrBpm: plan.cooldownTarget?.targetHrBpm ?? null,
      targetPaceSec: plan.cooldownTarget?.targetPaceSec ?? null,
      botPaceSec,
    });
  }

  return steps;
}

export function computePlanEstimates(plan: {
  warmupDurationSec: number;
  warmupTarget?: CoachTarget | null;
  blocks: CoachBlock[];
  cooldownDurationSec: number;
  cooldownTarget?: CoachTarget | null;
}): { estimatedDurationSec: number; estimatedDistanceM: number } {
  const steps = compilePlanTimeline(plan);
  let totalSec = 0;
  let totalMeters = 0;

  for (const step of steps) {
    const { spm, speedMs } = calculateBotPhysics(step.botPaceSec);
    let stepSec = 0;
    if (step.criterion === "duration") {
      stepSec = step.targetValue;
    } else {
      const effectiveSpm = step.targetSpm || spm || 24;
      stepSec = Math.max(5, Math.round((step.targetValue / effectiveSpm) * 60));
    }
    totalSec += stepSec;
    totalMeters += stepSec * speedMs;
  }

  return {
    estimatedDurationSec: Math.max(30, Math.round(totalSec)),
    estimatedDistanceM: Math.max(200, Math.round(totalMeters)),
  };
}

function rowToDto(row: any): CoachPlanDto {
  const plain = typeof row.toJSON === "function" ? row.toJSON() : row;
  let warmupTarget: CoachTarget | null = null;
  let cooldownTarget: CoachTarget | null = null;
  let blocks: CoachBlock[] = [];
  try {
    if (plain.warmupTargetJson) warmupTarget = JSON.parse(plain.warmupTargetJson);
  } catch {}
  try {
    if (plain.cooldownTargetJson) cooldownTarget = JSON.parse(plain.cooldownTargetJson);
  } catch {}
  try {
    if (plain.blocksJson) blocks = JSON.parse(plain.blocksJson);
  } catch {}

  return {
    id: plain.id,
    userId: plain.userId,
    title: plain.title,
    warmupDurationSec: Number(plain.warmupDurationSec || 0),
    warmupTarget,
    blocks: Array.isArray(blocks) ? blocks : [],
    cooldownDurationSec: Number(plain.cooldownDurationSec || 0),
    cooldownTarget,
    estimatedDurationSec: Number(plain.estimatedDurationSec || 0),
    estimatedDistanceM: Number(plain.estimatedDistanceM || 2000),
    createdAt: plain.createdAt ? new Date(plain.createdAt).toISOString() : undefined,
    updatedAt: plain.updatedAt ? new Date(plain.updatedAt).toISOString() : undefined,
  };
}

export class CoachPlanService {
  private static instance: CoachPlanService;

  private constructor() {}

  public static getInstance(): CoachPlanService {
    if (!CoachPlanService.instance) {
      CoachPlanService.instance = new CoachPlanService();
    }
    return CoachPlanService.instance;
  }

  public async listPlans(userId: string): Promise<CoachPlanDto[]> {
    const rows = await CoachTrainingPlans.findAll({
      where: { userId: String(userId) },
      order: [["updatedAt", "DESC"]],
    });
    return rows.map(rowToDto);
  }

  public async getPlan(userId: string, planId: string): Promise<CoachPlanDto | null> {
    const row = await CoachTrainingPlans.findOne({
      where: { id: String(planId), userId: String(userId) },
    });
    return row ? rowToDto(row) : null;
  }

  public async createPlan(userId: string, input: any): Promise<CoachPlanDto> {
    const cleanUserId = String(userId);
    const existingCount = await CoachTrainingPlans.count({ where: { userId: cleanUserId } });
    if (existingCount >= MAX_COACH_PLANS_PER_USER) {
      const err: any = new Error(`Limite atteinte : vous pouvez enregistrer au maximum ${MAX_COACH_PLANS_PER_USER} plans d'entraînement.`);
      err.statusCode = 400;
      err.code = "COACH_PLAN_LIMIT_REACHED";
      throw err;
    }

    const normalized = validateAndNormalizePlanInput(input);
    const estimates = computePlanEstimates(normalized);
    const id = `cplan_${crypto.randomBytes(8).toString("hex")}`;

    const created = await CoachTrainingPlans.create({
      id,
      userId: cleanUserId,
      title: normalized.title,
      warmupDurationSec: normalized.warmupDurationSec,
      warmupTargetJson: normalized.warmupTarget ? JSON.stringify(normalized.warmupTarget) : null,
      blocksJson: JSON.stringify(normalized.blocks),
      cooldownDurationSec: normalized.cooldownDurationSec,
      cooldownTargetJson: normalized.cooldownTarget ? JSON.stringify(normalized.cooldownTarget) : null,
      estimatedDurationSec: estimates.estimatedDurationSec,
      estimatedDistanceM: estimates.estimatedDistanceM,
    });

    return rowToDto(created);
  }

  public async updatePlan(userId: string, planId: string, input: any): Promise<CoachPlanDto | null> {
    const row = await CoachTrainingPlans.findOne({
      where: { id: String(planId), userId: String(userId) },
    });
    if (!row) return null;

    const normalized = validateAndNormalizePlanInput(input);
    const estimates = computePlanEstimates(normalized);

    await row.update({
      title: normalized.title,
      warmupDurationSec: normalized.warmupDurationSec,
      warmupTargetJson: normalized.warmupTarget ? JSON.stringify(normalized.warmupTarget) : null,
      blocksJson: JSON.stringify(normalized.blocks),
      cooldownDurationSec: normalized.cooldownDurationSec,
      cooldownTargetJson: normalized.cooldownTarget ? JSON.stringify(normalized.cooldownTarget) : null,
      estimatedDurationSec: estimates.estimatedDurationSec,
      estimatedDistanceM: estimates.estimatedDistanceM,
    });

    return rowToDto(row);
  }

  public async deletePlan(userId: string, planId: string): Promise<boolean> {
    const deleted = await CoachTrainingPlans.destroy({
      where: { id: String(planId), userId: String(userId) },
    });
    return deleted > 0;
  }

  public async getGhostPersonalRecord(userId: string, targetDistance: number): Promise<GhostPrResult> {
    const dist = Math.max(100, Math.round(Number(targetDistance) || 2000));
    const rows = await Activities.findAll({
      where: {
        userId: String(userId),
        isBot: false,
        status: "finished",
        isDnf: { [Op.ne]: true },
        targetDistance: dist,
        avgPace: { [Op.gt]: 0 },
        elapsedTime: { [Op.gt]: 0 },
      },
      order: [
        ["elapsedTime", "ASC"],
        ["avgPace", "ASC"],
      ],
      limit: 1,
    });

    if (!rows || rows.length === 0) {
      return {
        found: false,
        targetDistance: dist,
        bestPaceSec: null,
        bestTimeSec: null,
        avgPower: null,
        avgStrokeRate: null,
        achievedAt: null,
      };
    }

    const best = rows[0];
    const bestTimeSec = Number(best.get("elapsedTime") || 0);
    const storedPace = Number(best.get("avgPace") || 0);
    // Compute exact pace from elapsedTime & distance if storedPace is rounded, or use storedPace
    const exactPace = bestTimeSec > 0 ? Math.round((bestTimeSec / dist) * 500) : storedPace;
    const bestPaceSec = Math.min(300, Math.max(70, exactPace || storedPace));

    return {
      found: true,
      targetDistance: dist,
      bestPaceSec,
      bestTimeSec,
      avgPower: best.get("avgPower") ? Number(best.get("avgPower")) : null,
      avgStrokeRate: best.get("avgStrokeRate") ? Number(best.get("avgStrokeRate")) : null,
      achievedAt: best.get("finishedAt")
        ? new Date(best.get("finishedAt") as any).toISOString()
        : best.get("updatedAt")
        ? new Date(best.get("updatedAt") as any).toISOString()
        : null,
    };
  }
}

export default CoachPlanService.getInstance();

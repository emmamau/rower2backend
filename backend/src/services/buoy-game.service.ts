import { Op } from "sequelize";
import db from "../models";

/** Règles partagées avec `mobile_flutter/.../buoy_hunt_engine.dart`. */
export const BUOYS_PER_LEVEL = 10;
export const FULL_LEVEL_BONUS_RATIO = 0.5;
const MAX_LEVELS = 60;
const MAX_WATTS = 1500;
const TOP_LIMIT = 100;

/** Niveaux impairs : puissance 100 W, 120 W, 140 W... (les pairs sont des niveaux de cadence). */
export function powerTargetForLevel(level: number): number | null {
  return level % 2 === 1 ? 100 + 20 * ((level - 1) / 2) : null;
}

export interface BuoyRunResult {
  score: number;
  level: number;
  buoys: number;
}

/**
 * Recalcule le score à partir des watts de chaque balise attrapée (le total
 * du client n'est jamais pris en compte). Retourne `null` si la partie est
 * incohérente avec les règles.
 */
export function computeRun(levels: unknown): BuoyRunResult | null {
  if (!Array.isArray(levels) || levels.length < 1 || levels.length > MAX_LEVELS) return null;

  let score = 0;
  let buoys = 0;
  for (let i = 0; i < levels.length; i++) {
    const caught = levels[i];
    if (!Array.isArray(caught) || caught.length > BUOYS_PER_LEVEL) return null;
    // Un niveau sans aucune balise termine la partie : seul le dernier peut être vide.
    if (caught.length === 0 && i < levels.length - 1) return null;

    const minWatts = powerTargetForLevel(i + 1) ?? 1;
    let levelPoints = 0;
    for (const watts of caught) {
      if (!Number.isInteger(watts) || watts < minWatts || watts > MAX_WATTS) return null;
      levelPoints += watts;
    }
    if (caught.length === BUOYS_PER_LEVEL) {
      levelPoints += Math.round(levelPoints * FULL_LEVEL_BONUS_RATIO);
    }
    score += levelPoints;
    buoys += caught.length;
  }

  return { score, level: levels.length, buoys };
}

class BuoyGameService {
  async submitRun(user: { id: string; name?: string; login?: string }, run: BuoyRunResult) {
    const userId = String(user.id);
    const userName = String(user.name || user.login || "Rower").slice(0, 128);
    const existing: any = await db.buoyScores.findByPk(userId);

    const isNewBest = run.score > 0 && (!existing || run.score > Number(existing.bestScore));
    if (isNewBest) {
      const values = {
        userName,
        bestScore: run.score,
        bestLevel: run.level,
        bestBuoys: run.buoys,
        achievedAt: new Date(),
      };
      if (existing) {
        await existing.update(values);
      } else {
        await db.buoyScores.create({ userId, ...values });
      }
    }

    const bestScore = isNewBest ? run.score : Number(existing?.bestScore || 0);
    return {
      score: run.score,
      bestScore,
      isNewBest,
      rank: bestScore > 0 ? await this.rankOf(bestScore) : null,
    };
  }

  async getLeaderboard(userId: string) {
    const rows: any[] = await db.buoyScores.findAll({
      order: [
        ["bestScore", "DESC"],
        ["achievedAt", "ASC"],
      ],
      limit: TOP_LIMIT,
    });

    // Classement « compétition » : les ex aequo partagent le même rang.
    let rank = 0;
    let previousScore: number | null = null;
    const top = rows.map((row, index) => {
      const score = Number(row.bestScore);
      if (score !== previousScore) rank = index + 1;
      previousScore = score;
      return {
        rank,
        userName: row.userName,
        score,
        level: Number(row.bestLevel),
        buoys: Number(row.bestBuoys),
        isMe: row.userId === userId,
      };
    });

    const mine: any = await db.buoyScores.findByPk(userId);
    const me = mine
      ? {
          rank: await this.rankOf(Number(mine.bestScore)),
          score: Number(mine.bestScore),
          level: Number(mine.bestLevel),
          buoys: Number(mine.bestBuoys),
        }
      : null;

    return { top, me };
  }

  private async rankOf(score: number): Promise<number> {
    return (await db.buoyScores.count({ where: { bestScore: { [Op.gt]: score } } })) + 1;
  }
}

export default new BuoyGameService();

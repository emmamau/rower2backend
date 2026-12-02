import { Response } from "express";
import { AuthenticatedUserRequest } from "../middleware/auth.middleware";
import subscriptionPlanService from "../services/subscription-plan.service";
import coachPlanService from "../services/coach-plan.service";
import { isEmmaAdminUser } from "../services/auth.service";

async function ensureClubEliteAccess(req: AuthenticatedUserRequest, res: Response): Promise<string | null> {
  const user = req.user;
  if (!user || !user.id) {
    res.status(401).json({
      success: false,
      code: "UNAUTHORIZED",
      message: "Authentification requise.",
    });
    return null;
  }
  const isEmma = isEmmaAdminUser(user.id, user.login || user.name);
  const allowed = isEmma || (await subscriptionPlanService.canUseCoachMode(user));
  if (!allowed) {
    res.status(403).json({
      success: false,
      code: "CLUB_ELITE_REQUIRED",
      message: "Le Mode Coach est réservé aux abonnés Club / Élite.",
    });
    return null;
  }
  return String(user.id);
}

export class CoachController {
  public static async listPlans(req: AuthenticatedUserRequest, res: Response): Promise<void> {
    try {
      const userId = await ensureClubEliteAccess(req, res);
      if (!userId) return;
      const plans = await coachPlanService.listPlans(userId);
      res.json({ success: true, plans, maxPlans: 10 });
    } catch (err: any) {
      res.status(500).json({ success: false, message: err?.message || "Erreur serveur" });
    }
  }

  public static async createPlan(req: AuthenticatedUserRequest, res: Response): Promise<void> {
    try {
      const userId = await ensureClubEliteAccess(req, res);
      if (!userId) return;
      const plan = await coachPlanService.createPlan(userId, req.body);
      res.status(201).json({ success: true, plan });
    } catch (err: any) {
      const status = err?.statusCode || 400;
      res.status(status).json({
        success: false,
        code: err?.code || "INVALID_COACH_PLAN",
        message: err?.message || "Plan d'entraînement invalide",
      });
    }
  }

  public static async updatePlan(req: AuthenticatedUserRequest, res: Response): Promise<void> {
    try {
      const userId = await ensureClubEliteAccess(req, res);
      if (!userId) return;
      const plan = await coachPlanService.updatePlan(userId, String(req.params.id), req.body);
      if (!plan) {
        res.status(404).json({ success: false, code: "PLAN_NOT_FOUND", message: "Plan introuvable." });
        return;
      }
      res.json({ success: true, plan });
    } catch (err: any) {
      res.status(400).json({
        success: false,
        code: err?.code || "INVALID_COACH_PLAN",
        message: err?.message || "Plan d'entraînement invalide",
      });
    }
  }

  public static async deletePlan(req: AuthenticatedUserRequest, res: Response): Promise<void> {
    try {
      const userId = await ensureClubEliteAccess(req, res);
      if (!userId) return;
      const deleted = await coachPlanService.deletePlan(userId, String(req.params.id));
      if (!deleted) {
        res.status(404).json({ success: false, code: "PLAN_NOT_FOUND", message: "Plan introuvable." });
        return;
      }
      res.json({ success: true });
    } catch (err: any) {
      res.status(500).json({ success: false, message: err?.message || "Erreur serveur" });
    }
  }

  public static async getGhostPr(req: AuthenticatedUserRequest, res: Response): Promise<void> {
    try {
      const userId = await ensureClubEliteAccess(req, res);
      if (!userId) return;
      const distance = Number(req.query.distance || 2000);
      const pr = await coachPlanService.getGhostPersonalRecord(userId, distance);
      res.json({ success: true, ...pr });
    } catch (err: any) {
      res.status(500).json({ success: false, message: err?.message || "Erreur serveur" });
    }
  }
}

export default CoachController;

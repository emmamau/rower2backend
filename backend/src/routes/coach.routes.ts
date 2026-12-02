import { Application, Router } from "express";
import requireAuth from "../middleware/auth.middleware";
import CoachController from "../controllers/coach.controller";

export default (app: Application): void => {
  const router = Router();

  router.get("/plans", requireAuth, CoachController.listPlans);
  router.post("/plans", requireAuth, CoachController.createPlan);
  router.put("/plans/:id", requireAuth, CoachController.updatePlan);
  router.delete("/plans/:id", requireAuth, CoachController.deletePlan);
  router.get("/ghost-pr", requireAuth, CoachController.getGhostPr);

  app.use("/api/coach", router);
  app.use("/api/v1/coach", router);
};

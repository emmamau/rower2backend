import { Application, Response, Router } from "express";
import { AuthenticatedUserRequest, requireAuth } from "../middleware/auth.middleware";
import buoyGameService, { computeRun } from "../services/buoy-game.service";

export default (app: Application): void => {
  const router = Router();

  router.use(requireAuth);

  router.post("/scores", async (req: AuthenticatedUserRequest, res: Response) => {
    const run = computeRun(req.body?.levels);
    if (!run) {
      res.status(400).json({ success: false, error: "InvalidRun", message: "Partie invalide." });
      return;
    }
    try {
      res.json({ success: true, ...(await buoyGameService.submitRun(req.user, run)) });
    } catch (err: unknown) {
      console.error("[BuoyGame] submit:", err);
      res.status(500).json({ success: false, error: "InternalServerError" });
    }
  });

  router.get("/leaderboard", async (req: AuthenticatedUserRequest, res: Response) => {
    try {
      res.json({ success: true, ...(await buoyGameService.getLeaderboard(String(req.user.id))) });
    } catch (err: unknown) {
      console.error("[BuoyGame] leaderboard:", err);
      res.status(500).json({ success: false, error: "InternalServerError" });
    }
  });

  app.use("/api/buoy-game", router);
  app.use("/api/v1/buoy-game", router);
};

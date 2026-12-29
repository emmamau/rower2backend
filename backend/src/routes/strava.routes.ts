import { Application, Router } from "express";
import stravaController from "../controllers/strava.controller";
import { requireAuth } from "../middleware/auth.middleware";

export default (app: Application): void => {
  const router = Router();

  router.get("/status", stravaController.getStravaStatus);
  router.get("/auth-url", requireAuth, stravaController.getStravaAuthUrl);
  router.get("/callback", stravaController.handleStravaCallback);
  router.put("/preferences", requireAuth, stravaController.updateStravaPreferences);
  router.delete("/", requireAuth, stravaController.disconnectStrava);
  router.post("/activities/:activityId/upload", requireAuth, stravaController.uploadActivityToStrava);

  app.use("/api/integrations/strava", router);
  app.use("/api/v1/integrations/strava", router);
};

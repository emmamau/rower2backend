import { Application, Router } from "express";
import requireAuth from "../middleware/auth.middleware";
import {
  registerPushToken,
  unregisterPushToken,
  updateNotificationPreferences,
} from "../controllers/notification.controller";

export default (app: Application): void => {
  const router = Router();

  router.post("/tokens", requireAuth, registerPushToken);
  router.delete("/tokens", requireAuth, unregisterPushToken);
  router.put("/preferences", requireAuth, updateNotificationPreferences);

  app.use("/api/notifications", router);
  app.use("/api/v1/notifications", router);
};

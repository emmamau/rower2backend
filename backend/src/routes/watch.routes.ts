import { Application, Router } from "express";
import GarminController from "../controllers/garmin.controller";

export default (app: Application): void => {
  const router = Router();

  // GET /api/watch/active-private-room
  router.get("/active-private-room", GarminController.getActivePrivateRoom);

  app.use("/api/watch", router);
  app.use("/api/v1/watch", router);
};

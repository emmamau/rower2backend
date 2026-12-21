import { Application, Router } from "express";
import { requireAuth } from "../middleware/auth.middleware";
import FriendController from "../controllers/friend.controller";

export default (app: Application): void => {
  const router = Router();

  router.use(requireAuth);

  router.get("/", FriendController.getFriends);
  router.get("/search", FriendController.searchUsers);
  router.get("/requests", FriendController.getRequests);
  router.get("/pending-count", FriendController.getPendingCount);
  router.get("/leaderboard", FriendController.getLeaderboard);
  router.post("/status", FriendController.getStatuses);
  router.post("/request", FriendController.sendRequest);
  router.post("/requests/:id/accept", FriendController.acceptRequest);
  router.post("/requests/:id/decline", FriendController.declineRequest);
  router.delete("/:friendUserId", FriendController.removeFriend);

  app.use("/api/friends", router);
  app.use("/api/v1/friends", router);
};

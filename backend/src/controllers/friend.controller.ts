import { Response } from "express";
import { AuthenticatedUserRequest } from "../middleware/auth.middleware";
import friendService, {
  FriendServiceError,
  FriendsLeaderboardSort,
} from "../services/friend.service";

function handleError(res: Response, err: unknown): void {
  if (err instanceof FriendServiceError) {
    res.status(err.statusCode).json({
      success: false,
      code: err.code,
      error: err.message,
    });
    return;
  }
  const message = err instanceof Error ? err.message : "Erreur interne serveur.";
  console.error("[FriendController]", err);
  res.status(500).json({
    success: false,
    code: "INTERNAL_ERROR",
    error: message,
  });
}

function getAuthUserId(req: AuthenticatedUserRequest): string {
  return String(req.user?.id || "").trim();
}

export const getFriends = async (req: AuthenticatedUserRequest, res: Response): Promise<void> => {
  try {
    const userId = getAuthUserId(req);
    const data = await friendService.getFriends(userId);
    res.status(200).json({ success: true, ...data });
  } catch (err) {
    handleError(res, err);
  }
};

export const getRequests = async (req: AuthenticatedUserRequest, res: Response): Promise<void> => {
  try {
    const userId = getAuthUserId(req);
    const data = await friendService.getRequests(userId);
    res.status(200).json({ success: true, ...data });
  } catch (err) {
    handleError(res, err);
  }
};

export const getPendingCount = async (req: AuthenticatedUserRequest, res: Response): Promise<void> => {
  try {
    const userId = getAuthUserId(req);
    const pendingReceivedCount = await friendService.getPendingReceivedCount(userId);
    res.status(200).json({ success: true, pendingReceivedCount });
  } catch (err) {
    handleError(res, err);
  }
};

export const sendRequest = async (req: AuthenticatedUserRequest, res: Response): Promise<void> => {
  try {
    const userId = getAuthUserId(req);
    const targetIdentifier = String(
      req.body?.targetUserId || req.body?.userId || req.body?.login || req.body?.identifier || ""
    ).trim();

    if (!targetIdentifier) {
      res.status(400).json({
        success: false,
        code: "MISSING_TARGET",
        error: "Veuillez renseigner un identifiant ou un pseudo joueur.",
      });
      return;
    }

    const result = await friendService.sendFriendRequest(userId, targetIdentifier);
    res.status(result.autoAccepted ? 200 : 201).json({ success: true, ...result });
  } catch (err) {
    handleError(res, err);
  }
};

export const acceptRequest = async (req: AuthenticatedUserRequest, res: Response): Promise<void> => {
  try {
    const userId = getAuthUserId(req);
    const requestId = String(req.params.id || "").trim();
    const result = await friendService.acceptFriendRequest(userId, requestId);
    res.status(200).json({ success: true, ...result });
  } catch (err) {
    handleError(res, err);
  }
};

export const declineRequest = async (req: AuthenticatedUserRequest, res: Response): Promise<void> => {
  try {
    const userId = getAuthUserId(req);
    const requestId = String(req.params.id || "").trim();
    const result = await friendService.declineOrCancelRequest(userId, requestId);
    res.status(200).json({ success: true, ...result });
  } catch (err) {
    handleError(res, err);
  }
};

export const removeFriend = async (req: AuthenticatedUserRequest, res: Response): Promise<void> => {
  try {
    const userId = getAuthUserId(req);
    const friendUserId = String(req.params.friendUserId || "").trim();
    const result = await friendService.removeFriend(userId, friendUserId);
    res.status(200).json({ success: true, ...result });
  } catch (err) {
    handleError(res, err);
  }
};

export const getStatuses = async (req: AuthenticatedUserRequest, res: Response): Promise<void> => {
  try {
    const userId = getAuthUserId(req);
    const rawIds = Array.isArray(req.body?.userIds) ? req.body.userIds : [];
    const userIds = rawIds.map((id: unknown) => String(id || "").trim()).filter(Boolean).slice(0, 100);
    const statuses = await friendService.getRelationshipStatuses(userId, userIds);
    res.status(200).json({ success: true, statuses });
  } catch (err) {
    handleError(res, err);
  }
};

export const getLeaderboard = async (req: AuthenticatedUserRequest, res: Response): Promise<void> => {
  try {
    const userId = getAuthUserId(req);
    const rawSort = String(req.query.sortBy || "points").trim();
    const sortBy: FriendsLeaderboardSort =
      rawSort === "winRate" || rawSort === "wins" ? rawSort : "points";
    const data = await friendService.getFriendsLeaderboard(userId, sortBy);
    res.status(200).json({ success: true, ...data });
  } catch (err) {
    handleError(res, err);
  }
};

export const searchUsers = async (req: AuthenticatedUserRequest, res: Response): Promise<void> => {
  try {
    const userId = getAuthUserId(req);
    const rawQuery = String(req.query.q || req.query.query || "").trim();
    const rawLimit = Number(req.query.limit) || 10;
    const results = await friendService.searchUsers(userId, rawQuery, rawLimit);
    res.status(200).json({ success: true, results, users: results });
  } catch (err) {
    handleError(res, err);
  }
};

export default {
  getFriends,
  getRequests,
  getPendingCount,
  sendRequest,
  acceptRequest,
  declineRequest,
  removeFriend,
  getStatuses,
  getLeaderboard,
  searchUsers,
};

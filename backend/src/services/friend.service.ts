import crypto from "crypto";
import { Op } from "sequelize";
import db from "../models";
import { FriendshipAttributes, FriendshipStatus } from "../models/friendship.model";
import userStore from "./user-store.service";
import emailService from "./email.service";
import pushNotificationService from "./push-notification.service";
import socketGateway from "../websocket/socket.gateway";
import { resolveRecipientEmailLang } from "../utils/email-i18n.util";

export type FriendRelationState =
  | "self"
  | "none"
  | "pending_sent"
  | "pending_received"
  | "accepted";

export type FriendsLeaderboardSort = "points" | "winRate" | "wins";

export interface FriendUserSummary {
  userId: string;
  name: string;
  login: string;
  country?: string;
  currentLeague: string;
  totalCareerPoints: number;
  points: number;
  totalRaces: number;
  totalWins: number;
  podiums: number;
  acceptsDuels: boolean;
  isAbsent: boolean;
  allowFriendRequests: boolean;
}

export interface FriendListEntry extends FriendUserSummary {
  friendshipId: string;
  since: string;
}

export interface FriendRequestEntry {
  id: string;
  direction: "received" | "sent";
  status: FriendshipStatus;
  user: FriendUserSummary;
  createdAt: string;
}

export interface HeadToHeadStats {
  racesTogether: number;
  wins: number;
  losses: number;
  draws: number;
  winRate: number;
}

export interface FriendsLeaderboardEntry extends FriendUserSummary {
  rank: number;
  isMe: boolean;
  headToHead: HeadToHeadStats | null;
}

export interface RelationshipStatusItem {
  userId: string;
  status: FriendRelationState;
  requestId?: string;
  allowFriendRequests: boolean;
}

export interface FriendSearchResult {
  userId: string;
  login: string;
  name: string;
  currentLeague: string;
  country?: string;
  allowFriendRequests: boolean;
  relationshipStatus: FriendRelationState;
  requestId?: string;
}

export class FriendServiceError extends Error {
  public readonly statusCode: number;
  public readonly code: string;

  constructor(code: string, message: string, statusCode = 400) {
    super(message);
    this.name = "FriendServiceError";
    this.code = code;
    this.statusCode = statusCode;
  }
}

function normalizeId(raw?: string | null): string {
  return String(raw || "").trim().toLowerCase();
}

function toPlain<T>(record: any): T {
  return record && typeof record.toJSON === "function" ? record.toJSON() : record;
}

function toSummary(rawUser: any, fallbackId = ""): FriendUserSummary {
  const u = toPlain<any>(rawUser) || {};
  const userId = String(u.id || fallbackId || "");
  const login = String(u.login || u.id || fallbackId || "");
  const name = String(u.name || u.login || u.id || fallbackId || "Rower");
  const duelPrefs = u.duelPreferences || {};
  return {
    userId,
    name,
    login,
    country: u.country || u.pays || undefined,
    currentLeague: String(u.currentLeague || u.league || "BRONZE").toUpperCase(),
    totalCareerPoints: Number(u.totalCareerPoints ?? u.points ?? 0),
    points: Number(u.points ?? u.totalCareerPoints ?? 0),
    totalRaces: Number(u.totalRaces ?? 0),
    totalWins: Number(u.totalWins ?? 0),
    podiums: Number(u.podiums ?? 0),
    acceptsDuels: duelPrefs.acceptsDuels !== false,
    isAbsent: Boolean(duelPrefs.isAbsent),
    allowFriendRequests: u.allowFriendRequests !== false && u.allow_friend_requests !== false,
  };
}

function isFinishedActivity(act: any): boolean {
  const status = String(act?.status || "").toLowerCase();
  const isDnf = Boolean(act?.isDnf);
  return status === "finished" && !isDnf;
}

function isCompletedRaceParticipant(act: any): boolean {
  if (!act) return false;
  if (Boolean(act.isBot)) return false;
  if (Boolean(act.isSimulated)) return false;
  const mode = String(act.raceMode || "race").toLowerCase();
  if (mode === "solo") return false;
  const status = String(act.status || "").toLowerCase();
  return (
    status === "finished" ||
    status === "out_of_time" ||
    status === "abandoned" ||
    Boolean(act.isDnf)
  );
}

/**
 * Calcule les statistiques face-à-face entre `meId` et chaque ami de `friendIds`
 * à partir d'une liste brute de lignes d'activités.
 * Fonction pure exportée pour être facilement testée unitairement.
 */
export function computeHeadToHeadMap(
  meId: string,
  friendIds: string[],
  activities: any[]
): Map<string, HeadToHeadStats> {
  const meKey = normalizeId(meId);
  const friendKeySet = new Set(friendIds.map(normalizeId).filter(Boolean));
  const stats = new Map<string, HeadToHeadStats>();

  for (const fk of friendKeySet) {
    stats.set(fk, { racesTogether: 0, wins: 0, losses: 0, draws: 0, winRate: 0 });
  }

  // Regrouper les activités éligibles par course (activityId)
  const byRace = new Map<string, Map<string, any>>();
  for (const raw of activities) {
    const act = toPlain<any>(raw);
    if (!isCompletedRaceParticipant(act)) continue;
    const raceId = String(act.activityId || "").trim();
    const uid = normalizeId(act.userId);
    if (!raceId || !uid) continue;
    if (uid !== meKey && !friendKeySet.has(uid)) continue;

    let participants = byRace.get(raceId);
    if (!participants) {
      participants = new Map<string, any>();
      byRace.set(raceId, participants);
    }
    participants.set(uid, act);
  }

  for (const participants of byRace.values()) {
    const myAct = participants.get(meKey);
    if (!myAct) continue;
    const myFinished = isFinishedActivity(myAct);

    for (const [uid, friendAct] of participants.entries()) {
      if (uid === meKey) continue;
      const entry = stats.get(uid);
      if (!entry) continue;

      const friendFinished = isFinishedActivity(friendAct);
      // Si aucun des deux n'a terminé la course, on ne la compte pas
      if (!myFinished && !friendFinished) continue;

      entry.racesTogether += 1;

      if (myFinished && !friendFinished) {
        entry.wins += 1;
        continue;
      }
      if (!myFinished && friendFinished) {
        entry.losses += 1;
        continue;
      }

      // Tous les deux ont terminé : comparer finalRank puis elapsedTime en secours
      const myRank = Number(myAct.finalRank);
      const frRank = Number(friendAct.finalRank);
      const hasValidRanks =
        Number.isFinite(myRank) && myRank > 0 && Number.isFinite(frRank) && frRank > 0;

      if (hasValidRanks) {
        if (myRank < frRank) entry.wins += 1;
        else if (myRank > frRank) entry.losses += 1;
        else entry.draws += 1;
      } else {
        const myTime = Number(myAct.elapsedTime);
        const frTime = Number(friendAct.elapsedTime);
        if (Number.isFinite(myTime) && Number.isFinite(frTime) && myTime > 0 && frTime > 0) {
          if (myTime < frTime) entry.wins += 1;
          else if (myTime > frTime) entry.losses += 1;
          else entry.draws += 1;
        } else {
          entry.draws += 1;
        }
      }
    }
  }

  for (const entry of stats.values()) {
    const decisive = entry.wins + entry.losses;
    entry.winRate = decisive > 0 ? Math.round((entry.wins / decisive) * 1000) / 10 : 0;
  }

  return stats;
}

class FriendService {
  private get Friendships() {
    return db.friendships;
  }

  private get Users() {
    return db.users;
  }

  private get Activities() {
    return db.activities;
  }

  private async resolveUser(identifier: string): Promise<any | null> {
    const clean = String(identifier || "").trim();
    if (!clean) return null;

    // 1. Recherche directe par PK (insensible à la casse via userStore ou exact)
    try {
      const direct = await this.Users.findByPk(clean);
      if (direct) return direct;
    } catch {}

    // 2. Recherche par login ou id insensible à la casse
    try {
      const lower = clean.toLowerCase();
      const found = await this.Users.findOne({
        where: {
          [Op.or]: [
            db.sequelize.where(db.sequelize.fn("LOWER", db.sequelize.col("id")), lower),
            db.sequelize.where(db.sequelize.fn("LOWER", db.sequelize.col("login")), lower),
          ],
        },
      });
      if (found) return found;
    } catch {}

    // 3. Repli userStore (cache mémoire)
    try {
      const cached = await userStore.findUser(clean);
      if (cached) return cached;
    } catch {}

    return null;
  }

  private async loadUsersMap(userIds: string[]): Promise<Map<string, any>> {
    const map = new Map<string, any>();
    const uniqueIds = Array.from(new Set(userIds.filter(Boolean)));
    if (uniqueIds.length === 0) return map;

    try {
      const rows = await this.Users.findAll({
        where: { id: { [Op.in]: uniqueIds } },
      });
      for (const row of rows) {
        const u = toPlain<any>(row);
        map.set(normalizeId(u.id), u);
      }
    } catch {}

    for (const id of uniqueIds) {
      const key = normalizeId(id);
      if (!map.has(key)) {
        const cached = await userStore.findUser(id).catch(() => null);
        if (cached) {
          map.set(key, toPlain<any>(cached));
        }
      }
    }

    return map;
  }

  private async findBetween(userA: string, userB: string): Promise<any | null> {
    return this.Friendships.findOne({
      where: {
        [Op.or]: [
          { requesterUserId: userA, recipientUserId: userB },
          { requesterUserId: userB, recipientUserId: userA },
        ],
      },
    });
  }

  public async sendFriendRequest(
    requesterUserId: string,
    targetIdentifier: string
  ): Promise<{
    autoAccepted: boolean;
    friendship: FriendshipAttributes;
    friend: FriendUserSummary;
    message: string;
  }> {
    const requester = await this.resolveUser(requesterUserId);
    if (!requester) {
      throw new FriendServiceError("USER_NOT_FOUND", "Utilisateur demandeur introuvable.", 404);
    }

    const target = await this.resolveUser(targetIdentifier);
    if (!target) {
      throw new FriendServiceError("TARGET_NOT_FOUND", "Joueur introuvable.", 404);
    }

    const reqPlain = toPlain<any>(requester);
    const tgtPlain = toPlain<any>(target);
    const reqId = String(reqPlain.id);
    const tgtId = String(tgtPlain.id);

    if (normalizeId(reqId) === normalizeId(tgtId)) {
      throw new FriendServiceError(
        "SELF_INVITE",
        "Vous ne pouvez pas vous ajouter vous-même en ami.",
        400
      );
    }

    const existing = await this.findBetween(reqId, tgtId);
    if (existing) {
      const ex = toPlain<FriendshipAttributes>(existing);
      if (ex.status === "ACCEPTED") {
        throw new FriendServiceError("ALREADY_FRIENDS", "Vous êtes déjà amis.", 409);
      }

      // Demande réciproque en attente : auto-acceptation !
      if (normalizeId(ex.requesterUserId) === normalizeId(tgtId)) {
        const now = new Date();
        await existing.update({ status: "ACCEPTED", acceptedAt: now });
        const updated = toPlain<FriendshipAttributes>(existing);

        this.notifyFriendAccepted(reqPlain, tgtPlain, updated.id).catch(() => {});

        return {
          autoAccepted: true,
          friendship: updated,
          friend: toSummary(tgtPlain, tgtId),
          message: "Demande réciproque détectée : vous êtes maintenant amis.",
        };
      }

      throw new FriendServiceError(
        "REQUEST_ALREADY_SENT",
        "Une demande d'ami est déjà en attente.",
        409
      );
    }

    const targetAllowsRequests =
      tgtPlain.allowFriendRequests !== false && tgtPlain.allow_friend_requests !== false;
    if (!targetAllowsRequests) {
      throw new FriendServiceError(
        "FRIEND_REQUESTS_DISABLED",
        "Ce joueur n'accepte pas les demandes d'amitié.",
        403
      );
    }

    const id = `fr_${crypto.randomBytes(12).toString("hex")}`;
    const created = await this.Friendships.create({
      id,
      requesterUserId: reqId,
      recipientUserId: tgtId,
      status: "PENDING",
      acceptedAt: null,
    });
    const plain = toPlain<FriendshipAttributes>(created);

    this.notifyFriendRequestSent(reqPlain, tgtPlain, plain.id).catch(() => {});

    return {
      autoAccepted: false,
      friendship: plain,
      friend: toSummary(tgtPlain, tgtId),
      message: "Demande d'ami envoyée.",
    };
  }

  public async acceptFriendRequest(
    currentUserId: string,
    requestId: string
  ): Promise<{ friendship: FriendshipAttributes; friend: FriendUserSummary }> {
    const record = await this.Friendships.findByPk(requestId);
    if (!record) {
      throw new FriendServiceError("REQUEST_NOT_FOUND", "Invitation introuvable.", 404);
    }

    const plain = toPlain<FriendshipAttributes>(record);
    if (normalizeId(plain.recipientUserId) !== normalizeId(currentUserId)) {
      throw new FriendServiceError(
        "FORBIDDEN",
        "Vous n'êtes pas le destinataire de cette invitation.",
        403
      );
    }
    if (plain.status === "ACCEPTED") {
      throw new FriendServiceError("ALREADY_ACCEPTED", "Cette invitation est déjà acceptée.", 409);
    }

    await record.update({ status: "ACCEPTED", acceptedAt: new Date() });
    const updated = toPlain<FriendshipAttributes>(record);

    const [accepter, requester] = await Promise.all([
      this.resolveUser(currentUserId),
      this.resolveUser(plain.requesterUserId),
    ]);
    const accepterPlain = toPlain<any>(accepter) || { id: currentUserId };
    const requesterPlain = toPlain<any>(requester) || { id: plain.requesterUserId };

    this.notifyFriendAccepted(accepterPlain, requesterPlain, updated.id).catch(() => {});

    return {
      friendship: updated,
      friend: toSummary(requesterPlain, plain.requesterUserId),
    };
  }

  public async declineOrCancelRequest(
    currentUserId: string,
    requestId: string
  ): Promise<{ deletedId: string }> {
    const record = await this.Friendships.findByPk(requestId);
    if (!record) {
      throw new FriendServiceError("REQUEST_NOT_FOUND", "Invitation introuvable.", 404);
    }

    const plain = toPlain<FriendshipAttributes>(record);
    const meKey = normalizeId(currentUserId);
    const isRecipient = normalizeId(plain.recipientUserId) === meKey;
    const isRequester = normalizeId(plain.requesterUserId) === meKey;

    if (!isRecipient && !isRequester) {
      throw new FriendServiceError("FORBIDDEN", "Accès refusé à cette invitation.", 403);
    }
    if (plain.status !== "PENDING") {
      throw new FriendServiceError(
        "INVALID_STATE",
        "Cette relation est déjà acceptée. Utilisez la suppression d'ami.",
        400
      );
    }

    await record.destroy();

    const otherId = isRecipient ? plain.requesterUserId : plain.recipientUserId;
    socketGateway.emitToUser(otherId, "friends:request_updated", {
      requestId: plain.id,
      action: isRecipient ? "declined" : "cancelled",
    });
    socketGateway.emitToUser(currentUserId, "friends:request_updated", {
      requestId: plain.id,
      action: isRecipient ? "declined" : "cancelled",
    });

    return { deletedId: plain.id };
  }

  public async removeFriend(
    currentUserId: string,
    friendUserId: string
  ): Promise<{ removedFriendUserId: string }> {
    const existing = await this.findBetween(currentUserId, friendUserId);
    if (!existing) {
      throw new FriendServiceError("FRIENDSHIP_NOT_FOUND", "Ami introuvable.", 404);
    }

    await existing.destroy();

    socketGateway.emitToUser(friendUserId, "friends:removed", {
      friendUserId: currentUserId,
    });
    socketGateway.emitToUser(currentUserId, "friends:removed", {
      friendUserId,
    });

    return { removedFriendUserId: friendUserId };
  }

  public async getFriends(currentUserId: string): Promise<{
    friends: FriendListEntry[];
    pendingReceivedCount: number;
  }> {
    const [rows, pendingReceivedCount] = await Promise.all([
      this.Friendships.findAll({
        where: {
          status: "ACCEPTED",
          [Op.or]: [
            { requesterUserId: currentUserId },
            { recipientUserId: currentUserId },
          ],
        },
        order: [["acceptedAt", "DESC"], ["updatedAt", "DESC"]],
      }),
      this.getPendingReceivedCount(currentUserId),
    ]);

    const meKey = normalizeId(currentUserId);
    const friendIds: string[] = [];
    const plainRows = rows.map((r) => toPlain<FriendshipAttributes>(r));
    for (const r of plainRows) {
      friendIds.push(normalizeId(r.requesterUserId) === meKey ? r.recipientUserId : r.requesterUserId);
    }

    const usersMap = await this.loadUsersMap(friendIds);
    const friends: FriendListEntry[] = plainRows.map((r) => {
      const otherId = normalizeId(r.requesterUserId) === meKey ? r.recipientUserId : r.requesterUserId;
      const summary = toSummary(usersMap.get(normalizeId(otherId)), otherId);
      const sinceDate = r.acceptedAt || r.updatedAt || r.createdAt || new Date();
      return {
        ...summary,
        friendshipId: r.id,
        since: new Date(sinceDate).toISOString(),
      };
    });

    return { friends, pendingReceivedCount };
  }

  public async getAcceptedFriendIds(currentUserId: string): Promise<Set<string>> {
    const meId = String(currentUserId || "").trim();
    if (!meId) return new Set<string>();
    const meKey = normalizeId(meId);
    const rows = await this.Friendships.findAll({
      where: {
        status: "ACCEPTED",
        [Op.or]: [
          { requesterUserId: meId },
          { recipientUserId: meId },
        ],
      },
      attributes: ["requesterUserId", "recipientUserId"],
    });
    const ids = new Set<string>();
    for (const r of rows) {
      const plain = toPlain<FriendshipAttributes>(r);
      const otherId =
        normalizeId(plain.requesterUserId) === meKey
          ? plain.recipientUserId
          : plain.requesterUserId;
      const otherKey = normalizeId(otherId);
      if (otherKey && otherKey !== meKey) {
        ids.add(otherKey);
      }
    }
    return ids;
  }

  public async searchAcceptedFriends(
    currentUserId: string,
    query: string,
    limit: number = 100
  ): Promise<
    Array<{
      id: string;
      login: string;
      name: string;
      currentLeague: string;
      country?: string;
      allowFriendRequests: boolean;
      isFriend: boolean;
    }>
  > {
    const meId = String(currentUserId || "").trim();
    if (!meId) return [];
    const meKey = normalizeId(meId);
    const qLower = String(query || "").trim().toLowerCase();
    const maxResults = Math.min(100, Math.max(1, Number(limit) || 100));

    const friendIdSet = await this.getAcceptedFriendIds(meId);
    if (friendIdSet.size === 0) return [];

    const friendIds = Array.from(friendIdSet);
    const usersMap = await this.loadUsersMap(friendIds);

    const results: Array<{
      id: string;
      login: string;
      name: string;
      currentLeague: string;
      country?: string;
      allowFriendRequests: boolean;
      isFriend: boolean;
    }> = [];

    for (const fk of friendIds) {
      if (fk === meKey) continue;
      const rawUser = usersMap.get(fk);
      if (!rawUser) continue;
      const plain = toPlain<any>(rawUser);
      if (!plain || plain.isRevoked || plain.is_revoked) continue;
      const id = String(plain.id || "").trim();
      if (!id) continue;
      const idLower = normalizeId(id);
      if (idLower === meKey) continue;
      const login = String(plain.login || id).trim();
      const name = String(plain.name || login).trim();
      const loginLower = login.toLowerCase();
      const nameLower = name.toLowerCase();

      if (qLower && !loginLower.includes(qLower) && !nameLower.includes(qLower)) {
        continue;
      }

      results.push({
        id,
        login,
        name,
        currentLeague: String(plain.currentLeague || plain.league || "BRONZE").toUpperCase(),
        ...(plain.country || plain.pays ? { country: String(plain.country || plain.pays) } : {}),
        allowFriendRequests:
          plain.allowFriendRequests !== false && plain.allow_friend_requests !== false,
        isFriend: true,
      });
    }

    results.sort((a, b) => {
      const aKey = (a.login || a.name).toLowerCase();
      const bKey = (b.login || b.name).toLowerCase();
      return aKey.localeCompare(bKey);
    });

    return results.slice(0, maxResults);
  }

  public async getRequests(currentUserId: string): Promise<{
    received: FriendRequestEntry[];
    sent: FriendRequestEntry[];
    pendingReceivedCount: number;
  }> {
    const rows = await this.Friendships.findAll({
      where: {
        status: "PENDING",
        [Op.or]: [
          { requesterUserId: currentUserId },
          { recipientUserId: currentUserId },
        ],
      },
      order: [["createdAt", "DESC"]],
    });

    const plainRows = rows.map((r) => toPlain<FriendshipAttributes>(r));
    const meKey = normalizeId(currentUserId);
    const otherIds = plainRows.map((r) =>
      normalizeId(r.requesterUserId) === meKey ? r.recipientUserId : r.requesterUserId
    );
    const usersMap = await this.loadUsersMap(otherIds);

    const received: FriendRequestEntry[] = [];
    const sent: FriendRequestEntry[] = [];

    for (const r of plainRows) {
      const isSent = normalizeId(r.requesterUserId) === meKey;
      const otherId = isSent ? r.recipientUserId : r.requesterUserId;
      const entry: FriendRequestEntry = {
        id: r.id,
        direction: isSent ? "sent" : "received",
        status: r.status,
        user: toSummary(usersMap.get(normalizeId(otherId)), otherId),
        createdAt: new Date(r.createdAt || new Date()).toISOString(),
      };
      if (isSent) sent.push(entry);
      else received.push(entry);
    }

    return {
      received,
      sent,
      pendingReceivedCount: received.length,
    };
  }

  public async getPendingReceivedCount(currentUserId: string): Promise<number> {
    return this.Friendships.count({
      where: {
        recipientUserId: currentUserId,
        status: "PENDING",
      },
    });
  }

  public async getRelationshipStatuses(
    currentUserId: string,
    targetUserIds: string[]
  ): Promise<RelationshipStatusItem[]> {
    const meKey = normalizeId(currentUserId);
    const cleanTargets = Array.from(
      new Set(targetUserIds.map((id) => String(id || "").trim()).filter(Boolean))
    );
    if (cleanTargets.length === 0) return [];

    const nonSelf = cleanTargets.filter((id) => normalizeId(id) !== meKey);
    const [rows, usersMap] = await Promise.all([
      nonSelf.length > 0
        ? this.Friendships.findAll({
            where: {
              [Op.or]: [
                { requesterUserId: currentUserId, recipientUserId: { [Op.in]: nonSelf } },
                { recipientUserId: currentUserId, requesterUserId: { [Op.in]: nonSelf } },
              ],
            },
          })
        : Promise.resolve([]),
      nonSelf.length > 0 ? this.loadUsersMap(nonSelf) : Promise.resolve(new Map<string, any>()),
    ]);

    const byOther = new Map<string, FriendshipAttributes>();
    for (const r of rows) {
      const plain = toPlain<FriendshipAttributes>(r);
      const other =
        normalizeId(plain.requesterUserId) === meKey
          ? plain.recipientUserId
          : plain.requesterUserId;
      byOther.set(normalizeId(other), plain);
    }

    return cleanTargets.map((targetId) => {
      const key = normalizeId(targetId);
      if (key === meKey) {
        return {
          userId: targetId,
          status: "self" as FriendRelationState,
          allowFriendRequests: false,
        };
      }
      const targetUser = usersMap.get(key);
      const allowFriendRequests = targetUser
        ? targetUser.allowFriendRequests !== false && targetUser.allow_friend_requests !== false
        : true;
      const rel = byOther.get(key);
      if (!rel) {
        return {
          userId: targetId,
          status: "none" as FriendRelationState,
          allowFriendRequests,
        };
      }
      if (rel.status === "ACCEPTED") {
        return {
          userId: targetId,
          status: "accepted" as FriendRelationState,
          requestId: rel.id,
          allowFriendRequests,
        };
      }
      return {
        userId: targetId,
        status: (normalizeId(rel.requesterUserId) === meKey
          ? "pending_sent"
          : "pending_received") as FriendRelationState,
        requestId: rel.id,
        allowFriendRequests,
      };
    });
  }

  public async searchUsers(
    currentUserId: string,
    query: string,
    limit: number = 10
  ): Promise<FriendSearchResult[]> {
    const trimmed = String(query || "").trim();
    if (trimmed.length < 2) return [];

    const maxResults = Math.min(20, Math.max(1, Number(limit) || 10));
    const matches = await userStore.searchUsersByPseudo(trimmed, currentUserId, maxResults);
    if (matches.length === 0) return [];

    const statuses = await this.getRelationshipStatuses(
      currentUserId,
      matches.map((m) => m.id)
    );
    const statusMap = new Map<string, RelationshipStatusItem>();
    for (const s of statuses) {
      statusMap.set(normalizeId(s.userId), s);
    }

    return matches.map((m) => {
      const st = statusMap.get(normalizeId(m.id));
      return {
        userId: m.id,
        login: m.login,
        name: m.name,
        currentLeague: m.currentLeague,
        ...(m.country ? { country: m.country } : {}),
        allowFriendRequests: m.allowFriendRequests !== false,
        relationshipStatus: st?.status || "none",
        ...(st?.requestId ? { requestId: st.requestId } : {}),
      };
    });
  }

  public async getFriendsLeaderboard(
    currentUserId: string,
    sortBy: FriendsLeaderboardSort = "points"
  ): Promise<{ sortBy: FriendsLeaderboardSort; entries: FriendsLeaderboardEntry[] }> {
    const { friends } = await this.getFriends(currentUserId);
    const meUser = await this.resolveUser(currentUserId);
    const meSummary = toSummary(meUser, currentUserId);
    const friendIds = friends.map((f) => f.userId);

    // Charger toutes les activités impliquant l'utilisateur courant et ses amis
    const allIds = [currentUserId, ...friendIds];
    let activities: any[] = [];
    if (friendIds.length > 0) {
      try {
        const myRaces = await this.Activities.findAll({
          attributes: ["activityId"],
          where: {
            userId: currentUserId,
            isBot: { [Op.not]: true },
            isSimulated: { [Op.not]: true },
            raceMode: { [Op.ne]: "solo" },
          },
          raw: true,
        });
        const raceIds = Array.from(
          new Set((myRaces as any[]).map((r) => String(r.activityId)).filter(Boolean))
        );
        if (raceIds.length > 0) {
          activities = await this.Activities.findAll({
            where: {
              activityId: { [Op.in]: raceIds },
              userId: { [Op.in]: allIds },
              isBot: { [Op.not]: true },
              isSimulated: { [Op.not]: true },
            },
            raw: true,
          });
        }
      } catch {}
    }

    const h2hMap = computeHeadToHeadMap(currentUserId, friendIds, activities);

    const entries: FriendsLeaderboardEntry[] = [
      {
        ...meSummary,
        rank: 0,
        isMe: true,
        headToHead: null,
      },
      ...friends.map((f) => ({
        userId: f.userId,
        name: f.name,
        login: f.login,
        country: f.country,
        currentLeague: f.currentLeague,
        totalCareerPoints: f.totalCareerPoints,
        points: f.points,
        totalRaces: f.totalRaces,
        totalWins: f.totalWins,
        podiums: f.podiums,
        acceptsDuels: f.acceptsDuels,
        isAbsent: f.isAbsent,
        allowFriendRequests: f.allowFriendRequests,
        rank: 0,
        isMe: false,
        headToHead: h2hMap.get(normalizeId(f.userId)) || {
          racesTogether: 0,
          wins: 0,
          losses: 0,
          draws: 0,
          winRate: 0,
        },
      })),
    ];

    entries.sort((a, b) => {
      if (sortBy === "winRate") {
        const aRate = a.headToHead ? a.headToHead.winRate : -1;
        const bRate = b.headToHead ? b.headToHead.winRate : -1;
        if (bRate !== aRate) return bRate - aRate;
        const aRaces = a.headToHead ? a.headToHead.racesTogether : 0;
        const bRaces = b.headToHead ? b.headToHead.racesTogether : 0;
        if (bRaces !== aRaces) return bRaces - aRaces;
      } else if (sortBy === "wins") {
        const aWins = a.headToHead ? a.headToHead.wins : -1;
        const bWins = b.headToHead ? b.headToHead.wins : -1;
        if (bWins !== aWins) return bWins - aWins;
      }
      if (b.totalCareerPoints !== a.totalCareerPoints) {
        return b.totalCareerPoints - a.totalCareerPoints;
      }
      if (b.totalWins !== a.totalWins) return b.totalWins - a.totalWins;
      return a.name.localeCompare(b.name);
    });

    entries.forEach((entry, idx) => {
      entry.rank = idx + 1;
    });

    return { sortBy, entries };
  }

  private async notifyFriendRequestSent(
    requester: any,
    recipient: any,
    requestId: string
  ): Promise<void> {
    const reqName = String(requester.name || requester.login || requester.id || "Rower");
    const reqLogin = String(requester.login || requester.id || "");
    const recId = String(recipient.id);
    const recLang = resolveRecipientEmailLang(recipient);

    // 1. Socket.IO temps réel
    socketGateway.emitToUser(recId, "friends:request", {
      requestId,
      from: toSummary(requester, String(requester.id)),
    });

    // 2. Email (Resend)
    if (recipient.email && String(recipient.email).includes("@")) {
      await emailService.sendFriendRequestEmail({
        to: String(recipient.email),
        recipientName: String(recipient.name || recipient.login || ""),
        requesterName: reqName,
        requesterLogin: reqLogin,
        lang: recLang,
      });
    }

    // 3. Push mobile (Firebase)
    await pushNotificationService.sendToUsers([recId], {
      type: "FRIEND_REQUEST",
      params: { friendName: reqName },
    });
  }

  private async notifyFriendAccepted(
    accepter: any,
    requester: any,
    friendshipId: string
  ): Promise<void> {
    const accName = String(accepter.name || accepter.login || accepter.id || "Rower");
    const reqId = String(requester.id);

    socketGateway.emitToUser(reqId, "friends:accepted", {
      friendshipId,
      friend: toSummary(accepter, String(accepter.id)),
    });
    socketGateway.emitToUser(String(accepter.id), "friends:accepted", {
      friendshipId,
      friend: toSummary(requester, reqId),
    });

    await pushNotificationService.sendToUsers([reqId], {
      type: "FRIEND_ACCEPTED",
      params: { friendName: accName },
    });
  }
}

export default new FriendService();

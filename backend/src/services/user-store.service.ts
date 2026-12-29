import { Op } from "sequelize";
import db from "../models";
import { KayakCustomization, RegattaPreferences, DuelPreferences } from "../models/user.model";
import { isEmmaAdminUser, hashPassword } from "./auth.service";
import { getLeagueByPoints } from "../utils/league.util";
import { isFrenchCountryName, normalizeEmailLang } from "../utils/email-i18n.util";

const Users = db.users;
const LoginRequests = db.loginRequests;

export interface StoredUser {
  id: string;
  name: string;
  login: string;
  email?: string;
  lastName?: string;
  nom?: string;
  firstName?: string;
  prenom?: string;
  birthYear?: number;
  anneeNaissance?: number;
  gender?: string;
  sexe?: string;
  country?: string;
  pays?: string;
  language?: string;
  allowFriendRequests?: boolean;
  passwordHash?: string;
  passwordSalt?: string;
  isSubscriber: boolean;
  subscriptionTier?: "free" | "competitor" | "club_elite" | "intermediate" | "premium" | string;
  subscriptionStatus?: "active" | "canceled" | "past_due" | "none" | string;
  lemonCustomerId?: string;
  lemonSubscriptionId?: string;
  stripeCustomerId?: string;
  stripeSubscriptionId?: string;
  promoCodeUsed?: string | null;
  trialTier?: string | null;
  trialStartedAt?: Date | null;
  trialExpiresAt?: Date | null;
  trialReminderSentAt?: Date | null;
  trialExpiredNotifiedAt?: Date | null;
  watchModel?: string;
  rowerModel?: string;
  isConfirmed: boolean;
  watchUserId?: string;
  resetPasswordToken?: string;
  resetPasswordExpires?: Date;
  totalRaces: number;
  totalWins: number;
  podiums: number;
  points: number;
  league?: string;
  currentLeague?: 'BRONZE' | 'SILVER' | 'GOLD';
  totalCareerPoints?: number;
  isResting?: boolean;
  bestRank: number;
  lastRank: number;
  isAdmin: boolean;
  isTester?: boolean;
  is_tester?: boolean;
  role?: string;
  isRevoked?: boolean;
  is_revoked?: boolean;
  customConcurrentRooms?: number | null;
  custom_concurrent_rooms?: number | null;
  customWeeklyRooms?: number | null;
  custom_weekly_rooms?: number | null;
  kayakCustomization?: KayakCustomization;
  regattaPreferences?: RegattaPreferences;
  duelPreferences?: DuelPreferences;
  duelsWon?: number;
  duelsLost?: number;
  duelsDrawn?: number;
  duelPoints?: number;
  referredBy?: string | null;
  registrationPlatform?: 'web' | 'mobile' | null;
  lastLoginPlatform?: 'web' | 'mobile' | null;
  lastMobileSeenAt?: Date | null;
  createdAt: Date;
  updatedAt: Date;
  toJSON?: () => Record<string, any>;
}

export interface StoredLoginRequest {
  id: string;
  userId: string;
  login: string;
  status: "pending" | "approved" | "rejected" | "expired";
  requestedAt: Date;
  respondedAt?: Date;
  createdAt: Date;
  updatedAt: Date;
}

export interface PublicUserSearchResult {
  id: string;
  login: string;
  name: string;
  currentLeague: string;
  country?: string;
  allowFriendRequests: boolean;
}

export class UserStoreService {
  private static instance: UserStoreService;
  private inMemoryUsers: Map<string, StoredUser> = new Map();
  private inMemoryLoginRequests: Map<string, StoredLoginRequest> = new Map();
  private activitiesById: Map<string, any> = new Map();
  private activitiesByRace: Map<string, Map<string, any>> = new Map();
  private missingUserCache: Map<string, number> = new Map();

  private indexActivityByRace(act: any): void {
    const raceKey = String(act.activityId || "").trim().toLowerCase();
    if (!raceKey) return;
    let raceMap = this.activitiesByRace.get(raceKey);
    if (!raceMap) {
      raceMap = new Map<string, any>();
      this.activitiesByRace.set(raceKey, raceMap);
    }
    raceMap.set(String(act.id), act);
  }

  public recordActivity(activity: any): any {
    const id = String(activity.id || `${activity.activityId}_${activity.userId}`);
    const existing = this.activitiesById.get(id);
    if (existing) {
      const prevRaceKey = String(existing.activityId || "").trim().toLowerCase();
      for (const [k, v] of Object.entries(activity)) {
        if (v !== undefined && k !== "get" && k !== "update" && k !== "setDataValue") {
          existing[k] = v;
        }
      }
      existing.updatedAt = activity.updatedAt ? new Date(activity.updatedAt) : new Date();
      const nextRaceKey = String(existing.activityId || "").trim().toLowerCase();
      if (nextRaceKey && nextRaceKey !== prevRaceKey) {
        if (prevRaceKey) {
          this.activitiesByRace.get(prevRaceKey)?.delete(id);
        }
        this.indexActivityByRace(existing);
      }
      return existing;
    }

    const act: Record<string, any> = {
      ...activity,
      id,
      createdAt: activity.createdAt ? new Date(activity.createdAt) : new Date(),
      updatedAt: activity.updatedAt ? new Date(activity.updatedAt) : new Date(),
    };
    act.get = (field?: any) => {
      if (!field || typeof field === "object") {
        const copy: Record<string, any> = {};
        for (const [k, v] of Object.entries(act)) {
          if (typeof v !== "function") copy[k] = v;
        }
        return copy;
      }
      return act[field];
    };
    act.setDataValue = (field: string, value: any) => {
      act[field] = value;
    };
    act.update = async (updates: Record<string, any>) => {
      for (const [k, v] of Object.entries(updates)) {
        if (v !== undefined) {
          act[k] = v;
        }
      }
      act.updatedAt = new Date();
      return act;
    };
    this.activitiesById.set(id, act);
    this.indexActivityByRace(act);
    return act;
  }

  public findActivityById(id: string): any | null {
    if (!id) return null;
    const clean = String(id).trim();
    return this.activitiesById.get(clean) || null;
  }

  public deleteActivityById(id: string): void {
    if (!id) return;
    const clean = String(id).trim();
    const existing = this.activitiesById.get(clean);
    if (existing) {
      const raceKey = String(existing.activityId || "").trim().toLowerCase();
      if (raceKey) {
        const raceMap = this.activitiesByRace.get(raceKey);
        if (raceMap) {
          raceMap.delete(clean);
          if (raceMap.size === 0) this.activitiesByRace.delete(raceKey);
        }
      }
      this.activitiesById.delete(clean);
    }
  }

  public updateActivitiesWhere(
    activityId: string,
    filterStatus: string | string[] | undefined,
    updates: Record<string, any>
  ): void {
    if (!activityId) return;
    const cleanRaceId = String(activityId).trim();
    const raceMap = this.activitiesByRace.get(cleanRaceId.toLowerCase());
    if (!raceMap) return;
    for (const act of raceMap.values()) {
      const matchesStatus =
        !filterStatus ||
        (Array.isArray(filterStatus)
          ? filterStatus.includes(String(act.status))
          : act.status === filterStatus);
      if (matchesStatus) {
        for (const [k, v] of Object.entries(updates)) {
          if (v !== undefined) {
            act[k] = v;
          }
        }
        act.updatedAt = updates.updatedAt ? new Date(updates.updatedAt) : new Date();
      }
    }
  }

  public findActivitiesForUser(userId: string, additionalIds: string[] = []): any[] {
    if (!userId) return Array.from(this.activitiesById.values());
    const valid = new Set([
      userId.trim().toLowerCase(),
      ...additionalIds.map((id) => String(id || '').trim().toLowerCase()).filter(Boolean),
    ]);
    const results: any[] = [];
    for (const a of this.activitiesById.values()) {
      const u = String(a.userId || '').toLowerCase();
      if (valid.has(u)) results.push(a);
    }
    return results;
  }

  public findActivitiesByRaceId(raceId: string): any[] {
    if (!raceId) return [];
    const clean = raceId.trim().toLowerCase();
    const exact = this.activitiesByRace.get(clean);
    if (exact) {
      return Array.from(exact.values());
    }
    // Fallback compatibilité (recherche par sous-chaîne sur activityId/id)
    const results: any[] = [];
    for (const a of this.activitiesById.values()) {
      const actId = String(a.activityId || a.id || '').toLowerCase();
      if (actId.includes(clean)) results.push(a);
    }
    return results;
  }

  public purgeUserActivities(userId: string, additionalIds: string[] = []): void {
    if (!userId) return;
    const targets = new Set([
      userId.trim().toLowerCase(),
      ...additionalIds.map((id) => String(id || '').trim().toLowerCase()).filter(Boolean),
    ]);
    const toDelete: string[] = [];
    for (const [id, a] of this.activitiesById.entries()) {
      const u = String(a.userId || '').toLowerCase();
      if (targets.has(u)) toDelete.push(id);
    }
    for (const id of toDelete) {
      this.deleteActivityById(id);
    }
  }

  private constructor() {
    this.seedEmmaRacer();
  }

  public static getInstance(): UserStoreService {
    if (!UserStoreService.instance) {
      UserStoreService.instance = new UserStoreService();
    }
    return UserStoreService.instance;
  }

  /**
   * Initialise EmmaRacer comme administratrice et abonnée en dur dans le cache mémoire.
   */
  private seedEmmaRacer(): void {
    const defaultPassword = hashPassword("EmmaRacer2026!");
    const emma: StoredUser = {
      id: "EmmaRacer",
      login: "EmmaRacer",
      name: "Emma Racer",
      email: "emmaracer@rower.fr",
      nom: "Racer",
      lastName: "Racer",
      prenom: "Emma",
      firstName: "Emma",
      anneeNaissance: 1996,
      birthYear: 1996,
      sexe: "F",
      gender: "F",
      pays: "France",
      country: "France",
      passwordHash: defaultPassword.hash,
      passwordSalt: defaultPassword.salt,
      isSubscriber: true,
      subscriptionTier: "premium",
      subscriptionStatus: "active",
      isAdmin: true,
      isConfirmed: true,
      totalRaces: 0,
      totalWins: 0,
      podiums: 0,
      points: 100,
      league: "silver",
      bestRank: 1,
      lastRank: 1,
      duelsWon: 0,
      duelsLost: 0,
      duelsDrawn: 0,
      duelPoints: 0,
      createdAt: new Date(),
      updatedAt: new Date(),
    };
    this.inMemoryUsers.set("emmaracer", emma);
  }

  public isRegisteredAccount(user?: StoredUser | null): boolean {
    if (!user) return false;
    return Boolean(
      user.passwordHash ||
      (user.email && String(user.email).trim().length > 0) ||
      user.isAdmin ||
      String(user.role || "").toUpperCase() === "ADMIN"
    );
  }

  private hydrateDbUser(dbUser: any): StoredUser {
    const plain = (typeof dbUser.toJSON === "function" ? dbUser.toJSON() : { ...dbUser }) as StoredUser;
    const tier = String(plain.subscriptionTier || (plain as any).subscription_tier || "").toLowerCase().trim();
    if ((tier && tier !== "free" && tier !== "none") || (plain.subscriptionStatus === "active" && tier !== "free")) {
      plain.isSubscriber = true;
    }
    this.cacheUser(plain);
    return plain;
  }

  public findUserByLoginOrIdSync(identifier: string): StoredUser | null {
    if (!identifier) return null;
    const raw = String(identifier).trim();
    const clean = raw.toLowerCase();
    if (!clean) return null;

    // 1. Priorité absolue au login (exact puis insensible à la casse)
    for (const u of this.inMemoryUsers.values()) {
      if (u.login && u.login === raw) return u;
    }
    for (const u of this.inMemoryUsers.values()) {
      if (u.login && u.login.toLowerCase() === clean) return u;
    }

    // 2. Ensuite l'identifiant technique id (exact puis insensible à la casse)
    for (const u of this.inMemoryUsers.values()) {
      if (u.id && u.id === raw) return u;
    }
    for (const u of this.inMemoryUsers.values()) {
      if (u.id && u.id.toLowerCase() === clean) return u;
    }

    return null;
  }

  public findUserSync(identifier: string, options?: { allowWatchUserId?: boolean }): StoredUser | null {
    if (!identifier) return null;
    const byLoginOrId = this.findUserByLoginOrIdSync(identifier);
    if (byLoginOrId) return byLoginOrId;

    if (options?.allowWatchUserId === false) {
      return null;
    }

    const clean = String(identifier).trim().toLowerCase();
    for (const u of this.inMemoryUsers.values()) {
      if (u.watchUserId && u.watchUserId.toLowerCase() === clean) {
        return u;
      }
    }
    return null;
  }

  public getUserByIdSync(id: string): StoredUser | null {
    return this.findUserSync(id);
  }

  public async getUserById(id: string): Promise<StoredUser | null> {
    return this.findUser(id);
  }

  public async findUserByLoginOrId(identifier: string): Promise<StoredUser | null> {
    if (!identifier) return null;
    const raw = String(identifier).trim();
    const clean = raw.toLowerCase();
    if (!clean) return null;

    // 1. Consultation base de données Sequelize strictement sur login ou id (JAMAIS watchUserId)
    try {
      const seq = (db as any).sequelize;
      const hasSeqFn = Boolean(
        seq &&
        typeof seq.where === "function" &&
        typeof seq.fn === "function" &&
        typeof seq.col === "function"
      );
      const whereLoginOrId = hasSeqFn
        ? {
            [Op.or]: [
              seq.where(seq.fn("LOWER", seq.col("login")), clean),
              seq.where(seq.fn("LOWER", seq.col("id")), clean),
            ],
          }
        : {
            [Op.or]: [{ login: raw }, { id: raw }],
          };

      let candidates: StoredUser[] = [];
      if (typeof Users.findAll === "function") {
        const rows = await Users.findAll({ where: whereLoginOrId as any, limit: 10 });
        candidates = (rows || []).map((r: any) => this.hydrateDbUser(r));
      } else if (typeof Users.findOne === "function") {
        const single = await Users.findOne({ where: whereLoginOrId as any });
        if (single) candidates = [this.hydrateDbUser(single)];
      }

      if (candidates.length > 0) {
        const exactLogin = candidates.find((u) => u.login && u.login === raw);
        if (exactLogin) return exactLogin;
        const ciLogin = candidates.find((u) => u.login && u.login.toLowerCase() === clean);
        if (ciLogin) return ciLogin;
        const exactId = candidates.find((u) => u.id && u.id === raw);
        if (exactId) return exactId;
        const ciId = candidates.find((u) => u.id && u.id.toLowerCase() === clean);
        if (ciId) return ciId;
        return candidates[0];
      }
    } catch {
      // Tolérance hors-ligne
    }

    // 2. Consultation en mémoire sur login ou id uniquement
    return this.findUserByLoginOrIdSync(raw);
  }

  public async findUser(identifier: string, options?: { allowWatchUserId?: boolean }): Promise<StoredUser | null> {
    if (!identifier) return null;
    const raw = String(identifier).trim();
    const clean = raw.toLowerCase();
    if (!clean) return null;

    // 1. Priorité stricte à login et id (DB puis mémoire) : un watchUserId ne peut JAMAIS masquer le login/id d'un compte
    const byLoginOrId = await this.findUserByLoginOrId(raw);
    if (byLoginOrId) {
      return byLoginOrId;
    }

    if (options?.allowWatchUserId === false) {
      return null;
    }

    // 2. Fallback sur watchUserId uniquement si aucun compte ne possède ce login ou cet id
    try {
      const seq = (db as any).sequelize;
      const hasSeqFn = Boolean(
        seq &&
        typeof seq.where === "function" &&
        typeof seq.fn === "function" &&
        typeof seq.col === "function"
      );
      const whereWatch = hasSeqFn
        ? seq.where(seq.fn("LOWER", seq.col("watchUserId")), clean)
        : { watchUserId: raw };
      const dbUser = await Users.findOne({ where: whereWatch as any });
      if (dbUser) {
        return this.hydrateDbUser(dbUser);
      }
    } catch {
      // Tolérance hors-ligne
    }

    return this.findUserSync(raw, { allowWatchUserId: true });
  }

  public async sanitizeCollidingWatchUserIds(): Promise<number> {
    const all = await this.getAllUsers();
    let cleanedCount = 0;

    for (const u of all) {
      const rawWatchId = u.watchUserId ? String(u.watchUserId).trim() : "";
      if (!rawWatchId) continue;
      const wLower = rawWatchId.toLowerCase();
      const uIdLower = String(u.id || "").trim().toLowerCase();
      const uLoginLower = String(u.login || "").trim().toLowerCase();

      const collidesWithOtherAccount = all.some((other) => {
        const oIdLower = String(other.id || "").trim().toLowerCase();
        const oLoginLower = String(other.login || "").trim().toLowerCase();
        const isSameUser =
          (uIdLower && oIdLower === uIdLower) ||
          (uLoginLower && oLoginLower === uLoginLower);
        if (isSameUser) return false;
        return oLoginLower === wLower || oIdLower === wLower;
      });

      if (collidesWithOtherAccount) {
        delete u.watchUserId;
        this.cacheUser(u);
        try {
          await Users.update(
            { watchUserId: null } as any,
            { where: { [Op.or]: [{ id: u.id }, ...(u.login ? [{ login: u.login }] : [])] } }
          );
        } catch {
          // Best-effort hors-ligne
        }
        cleanedCount++;
        console.log(
          `[UserStore] Collision watchUserId nettoyée sur le compte '${u.login || u.id}' (watchUserId='${rawWatchId}' appartenait à un autre compte).`
        );
      }
    }

    return cleanedCount;
  }

  public async findUserByEmail(email: string): Promise<StoredUser | null> {
    if (!email) return null;
    const clean = email.trim().toLowerCase();

    try {
      const seq = (db as any).sequelize;
      const hasSeqFn = Boolean(
        seq &&
        typeof seq.where === "function" &&
        typeof seq.fn === "function" &&
        typeof seq.col === "function"
      );
      const whereEmail = hasSeqFn
        ? seq.where(seq.fn("LOWER", seq.col("email")), clean)
        : { email: clean };
      const dbUser = await Users.findOne({
        where: whereEmail as any,
      });
      if (dbUser) {
        return this.hydrateDbUser(dbUser);
      }
    } catch {
      // Tolérance hors-ligne
    }

    for (const u of this.inMemoryUsers.values()) {
      if (u.email && u.email.toLowerCase() === clean) {
        return u;
      }
    }

    return null;
  }

  public async findUserByStripeCustomerId(stripeCustomerId: string): Promise<StoredUser | null> {
    if (!stripeCustomerId) return null;
    const clean = stripeCustomerId.trim();

    for (const u of this.inMemoryUsers.values()) {
      if (u.stripeCustomerId && u.stripeCustomerId === clean) {
        return u;
      }
    }

    try {
      const dbUser = await Users.findOne({
        where: { stripeCustomerId: clean }
      });
      if (dbUser) {
        const plain = dbUser.toJSON() as StoredUser;
        const tier = String(plain.subscriptionTier || (plain as any).subscription_tier || "").toLowerCase().trim();
        if ((tier && tier !== "free" && tier !== "none") || (plain.subscriptionStatus === "active" && tier !== "free")) {
          plain.isSubscriber = true;
        }
        this.cacheUser(plain);
        return plain;
      }
    } catch {
      // Tolérance hors-ligne
    }

    return null;
  }

  public async createUser(data: Partial<StoredUser>): Promise<StoredUser> {
    const now = new Date();
    const login = String(data.login || data.id || "").trim();
    const isEmma = isEmmaAdminUser(login, data.name);

    const lastName = data.lastName || data.nom;
    const firstName = data.firstName || data.prenom;
    const birthYear = data.birthYear || data.anneeNaissance;
    const gender = data.gender || data.sexe;
    const country = data.country || data.pays;

    const newUser: StoredUser = {
      id: data.id || login || `usr_${Date.now()}`,
      login,
      name: data.name || login,
      email: data.email ? String(data.email).trim().toLowerCase() : undefined,
      lastName,
      nom: lastName,
      firstName,
      prenom: firstName,
      birthYear,
      anneeNaissance: birthYear,
      gender,
      sexe: gender,
      country,
      pays: country,
      language: data.language
        ? normalizeEmailLang(String(data.language))
        : (isFrenchCountryName(country) ? "fr" : "en"),
      passwordHash: data.passwordHash,
      passwordSalt: data.passwordSalt,
      isSubscriber: isEmma
        ? true
        : (data.isSubscriber !== undefined
            ? Boolean(data.isSubscriber)
            : Boolean(data.subscriptionTier && !["free", "none", ""].includes(String(data.subscriptionTier).toLowerCase().trim()))),
      subscriptionTier: data.subscriptionTier,
      subscriptionStatus: data.subscriptionStatus,
      stripeCustomerId: data.stripeCustomerId,
      stripeSubscriptionId: data.stripeSubscriptionId,
      lemonCustomerId: data.lemonCustomerId,
      lemonSubscriptionId: data.lemonSubscriptionId,
      promoCodeUsed: data.promoCodeUsed ?? null,
      trialTier: data.trialTier ?? null,
      trialStartedAt: data.trialStartedAt ?? null,
      trialExpiresAt: data.trialExpiresAt ?? null,
      trialReminderSentAt: data.trialReminderSentAt ?? null,
      trialExpiredNotifiedAt: data.trialExpiredNotifiedAt ?? null,
      isConfirmed: isEmma ? true : Boolean(data.isConfirmed),
      watchUserId: data.watchUserId,
      resetPasswordToken: data.resetPasswordToken,
      resetPasswordExpires: data.resetPasswordExpires,
      totalRaces: data.totalRaces || 0,
      totalWins: data.totalWins || 0,
      podiums: data.podiums || 0,
      points: data.points || 0,
      league: getLeagueByPoints(data.points || 0).id,
      currentLeague: getLeagueByPoints(data.points || 0).tier,
      totalCareerPoints: data.totalCareerPoints !== undefined ? data.totalCareerPoints : (data.points || 0),
      isResting: Boolean(data.isResting),
      bestRank: data.bestRank || 0,
      lastRank: data.lastRank || 0,
      isAdmin: isEmma ? true : Boolean(data.isAdmin || data.role === "ADMIN"),
      isTester: Boolean(data.isTester ?? data.is_tester ?? false),
      role: data.role ? String(data.role).toUpperCase() : (isEmma || data.isAdmin ? "ADMIN" : "USER"),
      isRevoked: Boolean(data.isRevoked || data.is_revoked),
      kayakCustomization: data.kayakCustomization,
      regattaPreferences: data.regattaPreferences,
      duelPreferences: data.duelPreferences,
      duelsWon: data.duelsWon || 0,
      duelsLost: data.duelsLost || 0,
      duelsDrawn: data.duelsDrawn || 0,
      duelPoints: data.duelPoints || 0,
      referredBy: data.referredBy ?? null,
      createdAt: now,
      updatedAt: now,
    };

    this.cacheUser(newUser);

    try {
      await Users.create(newUser as any);
    } catch {
      // Persistence best-effort
    }

    return newUser;
  }

  public async updateUser(identifier: string, updates: Partial<StoredUser>): Promise<StoredUser | null> {
    const existing = await this.findUser(identifier);
    if (!existing) return null;

    const lastName = updates.lastName || updates.nom || existing.lastName || existing.nom;
    const firstName = updates.firstName || updates.prenom || existing.firstName || existing.prenom;
    const birthYear = updates.birthYear || updates.anneeNaissance || existing.birthYear || existing.anneeNaissance;
    const gender = updates.gender || updates.sexe || existing.gender || existing.sexe;
    const country = updates.country || updates.pays || existing.country || existing.pays;

    const updatedPoints = updates.points !== undefined ? updates.points : existing.points;
    const derivedLeague = getLeagueByPoints(updatedPoints);
    const league = derivedLeague.id;
    const currentLeague = derivedLeague.tier;
    const totalCareerPoints = updates.totalCareerPoints !== undefined ? updates.totalCareerPoints : (existing.totalCareerPoints !== undefined ? existing.totalCareerPoints : updatedPoints);
    const isResting = updates.isResting !== undefined ? Boolean(updates.isResting) : Boolean(existing.isResting);

    const rawTier = updates.subscriptionTier !== undefined ? updates.subscriptionTier : existing.subscriptionTier;
    const cleanTier = String(rawTier || "").toLowerCase().trim();
    const updatedIsSubscriber = updates.isSubscriber !== undefined
      ? Boolean(updates.isSubscriber)
      : (cleanTier && !["free", "none", ""].includes(cleanTier) ? true : existing.isSubscriber);

    const updated: StoredUser = {
      ...existing,
      ...updates,
      isSubscriber: updatedIsSubscriber,
      points: updatedPoints,
      league,
      currentLeague,
      totalCareerPoints,
      isResting,
      lastName,
      nom: lastName,
      firstName,
      prenom: firstName,
      birthYear,
      anneeNaissance: birthYear,
      gender,
      sexe: gender,
      country,
      pays: country,
      updatedAt: new Date(),
    };

    this.cacheUser(updated);

    try {
      await Users.update({ ...updates, points: updatedPoints, league, currentLeague } as any, {
        where: {
          [Op.or]: [{ id: existing.id }, { login: existing.login }]
        }
      });
    } catch {
      // Persistence best-effort
    }

    return updated;
  }

  public async findUserByResetToken(token: string): Promise<StoredUser | null> {
    if (!token) return null;
    const clean = token.trim();
    const now = new Date();

    for (const u of this.inMemoryUsers.values()) {
      if (
        u.resetPasswordToken === clean &&
        u.resetPasswordExpires &&
        new Date(u.resetPasswordExpires) > now
      ) {
        return u;
      }
    }

    try {
      const dbUser = await Users.findOne({
        where: {
          resetPasswordToken: clean,
          resetPasswordExpires: { [Op.gt]: now }
        }
      });
      if (dbUser) {
        const plain = dbUser.toJSON() as StoredUser;
        const tier = String(plain.subscriptionTier || (plain as any).subscription_tier || "").toLowerCase().trim();
        if ((tier && tier !== "free" && tier !== "none") || (plain.subscriptionStatus === "active" && tier !== "free")) {
          plain.isSubscriber = true;
        }
        this.cacheUser(plain);
        return plain;
      }
    } catch {
      // Tolérance hors-ligne
    }

    return null;
  }

  public async deleteUser(identifier: string): Promise<boolean> {
    const existing = await this.findUser(identifier);
    if (!existing) return false;
    if (isEmmaAdminUser(existing.id, existing.name)) {
      throw new Error("Le compte administratrice EmmaRacer ne peut pas être supprimé.");
    }
    const cleanId = existing.id ? existing.id.toLowerCase() : "";
    const cleanLogin = existing.login ? existing.login.toLowerCase() : "";
    if (cleanId) this.inMemoryUsers.delete(cleanId);
    if (cleanLogin) this.inMemoryUsers.delete(cleanLogin);
    if (existing.email) {
      this.inMemoryUsers.delete(existing.email.toLowerCase());
    }
    if (existing.watchUserId) {
      this.inMemoryUsers.delete(existing.watchUserId.toLowerCase());
    }
    try {
      await Users.destroy({
        where: {
          [Op.or]: [{ id: existing.id }, { login: existing.login }]
        }
      });
      await LoginRequests.destroy({
        where: {
          [Op.or]: [{ userId: existing.id }, { login: existing.login }]
        }
      });
    } catch {
      // Best-effort
    }
    return true;
  }

  public async purgeAnonymousGuests(includeWithRaces: boolean = false): Promise<number> {
    const all = await this.getAllUsers();
    let count = 0;
    for (const u of all) {
      const isAnon = (!u.email || u.email.trim() === "") &&
        (u.id?.startsWith("usr_") || u.id?.startsWith("guest_") || u.id === "anonymous" || u.login?.startsWith("usr_") || u.login?.startsWith("guest_"));
      const isSafe = !isEmmaAdminUser(u.id, u.name) && !u.isAdmin && (u.role !== "ADMIN");
      const racesSafe = includeWithRaces || (!u.totalRaces || u.totalRaces === 0);
      if (isAnon && isSafe && racesSafe) {
        await this.deleteUser(u.id);
        count++;
      }
    }
    return count;
  }

  public async createLoginRequest(data: {
    id: string;
    userId: string;
    login: string;
    status?: "pending" | "approved" | "rejected" | "expired";
  }): Promise<StoredLoginRequest> {
    const req: StoredLoginRequest = {
      id: data.id,
      userId: data.userId,
      login: data.login,
      status: data.status || "pending",
      requestedAt: new Date(),
      createdAt: new Date(),
      updatedAt: new Date(),
    };

    this.inMemoryLoginRequests.set(req.id, req);

    try {
      await LoginRequests.create(req as any);
    } catch {
      // Persistence best-effort
    }

    return req;
  }

  public async findLoginRequestById(requestId: string): Promise<StoredLoginRequest | null> {
    const inMem = this.inMemoryLoginRequests.get(requestId);
    if (inMem) return inMem;

    try {
      const dbReq = await LoginRequests.findByPk(requestId);
      if (dbReq) {
        const plain = dbReq.toJSON() as StoredLoginRequest;
        this.inMemoryLoginRequests.set(plain.id, plain);
        return plain;
      }
    } catch {
      // Tolérance hors-ligne
    }

    return null;
  }

  public async findPendingLoginRequest(lookupId: string): Promise<StoredLoginRequest | null> {
    const clean = String(lookupId || "").trim().toLowerCase();
    const twoMinutesAgo = new Date(Date.now() - 2 * 60 * 1000);
    const cleanSuffix = clean.includes("_") ? clean.split("_").pop()! : clean;

    for (const req of this.inMemoryLoginRequests.values()) {
      if (
        req.status === "pending" &&
        req.requestedAt >= twoMinutesAgo
      ) {
        const reqUserId = req.userId.toLowerCase();
        const reqLogin = req.login.toLowerCase();
        const reqSuffix = reqUserId.includes("_") ? reqUserId.split("_").pop()! : reqUserId;

        if (
          reqUserId === clean ||
          reqLogin === clean ||
          (cleanSuffix.length >= 4 && reqSuffix === cleanSuffix)
        ) {
          return req;
        }
      }
    }

    try {
      const pending = await LoginRequests.findOne({
        where: {
          [Op.or]: [
            { userId: lookupId },
            { login: lookupId }
          ],
          status: "pending",
          requestedAt: { [Op.gte]: twoMinutesAgo },
        },
        order: [["requestedAt", "DESC"]],
      });
      if (pending) {
        return pending.toJSON() as StoredLoginRequest;
      }
    } catch {
      // Tolérance hors-ligne
    }

    return null;
  }

  public async updateLoginRequest(
    requestId: string,
    updates: Partial<StoredLoginRequest>
  ): Promise<StoredLoginRequest | null> {
    const req = await this.findLoginRequestById(requestId);
    if (!req) return null;

    const updated: StoredLoginRequest = {
      ...req,
      ...updates,
      updatedAt: new Date(),
    };
    this.inMemoryLoginRequests.set(requestId, updated);

    try {
      await LoginRequests.update(updates as any, { where: { id: requestId } });
    } catch {
      // Persistence best-effort
    }

    return updated;
  }

  public async getAllUsers(): Promise<StoredUser[]> {
    const usersMap = new Map<string, StoredUser>();
    for (const u of this.inMemoryUsers.values()) {
      usersMap.set(u.id, u);
    }
    try {
      const dbUsers = await Users.findAll({ order: [["createdAt", "DESC"]] });
      for (const d of dbUsers) {
        const p = d.toJSON() as StoredUser;
        usersMap.set(p.id, p);
      }
    } catch {}
    return Array.from(usersMap.values());
  }

  public async getAllUsersForLeaderboard(): Promise<StoredUser[]> {
    const usersMap = new Map<string, StoredUser>();
    for (const u of this.inMemoryUsers.values()) {
      usersMap.set(u.id, u);
    }

    try {
      const dbUsers = await Users.findAll({
        where: {
          [Op.or]: [
            { totalRaces: { [Op.gt]: 0 } },
            { points: { [Op.gt]: 0 } },
            { totalWins: { [Op.gt]: 0 } },
          ],
        },
        attributes: [
          "id",
          "login",
          "name",
          "points",
          "league",
          "totalWins",
          "podiums",
          "totalRaces",
          "country",
          "gender",
          "sexe",
          "birthYear",
          "anneeNaissance",
          "currentLeague",
          "isResting",
          "totalCareerPoints",
          "duelsWon",
          "duelsLost",
          "duelsDrawn",
          "duelPoints",
          "duelPreferences",
        ],
        order: [["points", "DESC"], ["totalWins", "DESC"], ["podiums", "DESC"]],
      });
      for (const d of dbUsers) {
        const p = d.toJSON() as StoredUser;
        const derived = getLeagueByPoints(p.points || 0);
        p.league = derived.id;
        p.currentLeague = derived.tier;
        usersMap.set(p.id, p);
      }
    } catch {
      // Fallback mémoire
    }

    return Array.from(usersMap.values())
      .filter((u) => (u.totalRaces && u.totalRaces > 0) || (u.points && u.points > 0) || (u.totalWins && u.totalWins > 0))
      .sort((a, b) => {
        if (b.points !== a.points) return b.points - a.points;
        if (b.totalWins !== a.totalWins) return b.totalWins - a.totalWins;
        return b.podiums - a.podiums;
      });
  }

  private isExcludedSearchAccount(user: StoredUser): boolean {
    if (!user || !user.id) return true;
    if (user.isRevoked || user.is_revoked) return true;
    const idLower = String(user.id).toLowerCase();
    const loginLower = String(user.login || "").toLowerCase();
    if (
      idLower === "anonymous" ||
      idLower.startsWith("bot_") ||
      idLower.startsWith("guest_") ||
      idLower.startsWith("usr_") ||
      loginLower.startsWith("bot_") ||
      loginLower.startsWith("guest_") ||
      loginLower.startsWith("usr_")
    ) {
      return true;
    }
    return false;
  }

  public async searchUsersByPseudo(
    query: string,
    excludeUserId?: string,
    limit: number = 10
  ): Promise<PublicUserSearchResult[]> {
    const trimmed = String(query || "").trim();
    if (trimmed.length < 2) return [];

    const maxResults = Math.min(20, Math.max(1, Number(limit) || 10));
    const qLower = trimmed.toLowerCase();
    const excludeLower = String(excludeUserId || "").trim().toLowerCase();

    const usersMap = new Map<string, StoredUser>();
    for (const u of this.inMemoryUsers.values()) {
      if (u && u.id) {
        usersMap.set(u.id.toLowerCase(), u);
      }
    }

    try {
      const pattern = `%${trimmed}%`;
      const dbUsers = await Users.findAll({
        where: {
          [Op.or]: [
            { login: { [Op.iLike]: pattern } },
            { name: { [Op.iLike]: pattern } },
          ],
        },
        attributes: ["id", "login", "name", "currentLeague", "league", "points", "country", "isRevoked", "allowFriendRequests"],
        limit: maxResults * 3,
      });
      for (const d of dbUsers) {
        const p = d.toJSON() as StoredUser;
        if (p && p.id) {
          usersMap.set(p.id.toLowerCase(), p);
        }
      }
    } catch {
      // Fallback mémoire
    }

    const candidates: StoredUser[] = [];
    for (const u of usersMap.values()) {
      if (this.isExcludedSearchAccount(u)) continue;
      if (
        excludeLower &&
        (String(u.id || "").toLowerCase() === excludeLower ||
          String(u.login || "").toLowerCase() === excludeLower)
      ) {
        continue;
      }
      const loginLower = String(u.login || "").toLowerCase();
      const nameLower = String(u.name || "").toLowerCase();
      if (loginLower.includes(qLower) || nameLower.includes(qLower)) {
        candidates.push(u);
      }
    }

    candidates.sort((a, b) => {
      const aLogin = String(a.login || "").toLowerCase();
      const bLogin = String(b.login || "").toLowerCase();
      const aName = String(a.name || "").toLowerCase();
      const bName = String(b.name || "").toLowerCase();

      const score = (login: string, name: string): number => {
        if (login === qLower) return 0;
        if (name === qLower) return 1;
        if (login.startsWith(qLower)) return 2;
        if (name.startsWith(qLower)) return 3;
        return 4;
      };

      const diff = score(aLogin, aName) - score(bLogin, bName);
      if (diff !== 0) return diff;
      return (aLogin || aName).localeCompare(bLogin || bName);
    });

    return candidates.slice(0, maxResults).map((u) => {
      const derivedLeague = u.currentLeague || getLeagueByPoints(u.points || 0).tier || "BRONZE";
      const result: PublicUserSearchResult = {
        id: u.id,
        login: u.login || u.id,
        name: u.name || u.login || u.id,
        currentLeague: String(derivedLeague).toUpperCase(),
        allowFriendRequests: u.allowFriendRequests !== false && (u as any).allow_friend_requests !== false,
      };
      if (u.country) {
        result.country = u.country;
      }
      return result;
    });
  }

  public async findUserByPseudo(identifier: string): Promise<StoredUser | null> {
    const trimmed = String(identifier || "").trim();
    if (!trimmed) return null;
    const lower = trimmed.toLowerCase();

    // 1. Exact login/id lookup via existing findUser (covers cache + DB)
    const direct = await this.findUser(trimmed);
    if (direct && !this.isExcludedSearchAccount(direct)) {
      return direct;
    }

    // 2. Exact case-insensitive match on login in memory
    for (const u of this.inMemoryUsers.values()) {
      if (this.isExcludedSearchAccount(u)) continue;
      if (String(u.login || "").toLowerCase() === lower || String(u.id || "").toLowerCase() === lower) {
        return u;
      }
    }

    // 3. Exact case-insensitive match on login/id in DB
    try {
      const byLogin = await Users.findOne({
        where: {
          [Op.or]: [
            { login: { [Op.iLike]: trimmed } },
            { id: { [Op.iLike]: trimmed } },
          ],
        },
      });
      if (byLogin) {
        const plain = byLogin.toJSON() as StoredUser;
        if (!this.isExcludedSearchAccount(plain)) {
          this.cacheUser(plain);
          return plain;
        }
      }
    } catch {
      // Fallback mémoire
    }

    // 4. Exact case-insensitive match on name in memory
    for (const u of this.inMemoryUsers.values()) {
      if (this.isExcludedSearchAccount(u)) continue;
      if (String(u.name || "").trim().toLowerCase() === lower) {
        return u;
      }
    }

    // 5. Exact case-insensitive match on name in DB
    try {
      const byName = await Users.findOne({
        where: {
          name: { [Op.iLike]: trimmed },
        },
      });
      if (byName) {
        const plain = byName.toJSON() as StoredUser;
        if (!this.isExcludedSearchAccount(plain)) {
          this.cacheUser(plain);
          return plain;
        }
      }
    } catch {
      // Fallback mémoire
    }

    return null;
  }

  /**
   * Résolution utilisateur ultra-rapide pour la télémétrie temps réel :
   * 1. Hit O(1) en mémoire (0 requête SQL).
   * 2. Cache négatif TTL 30s pour les invités/bots absents de la table Users (0 requête SQL).
   * 3. Fallback DB unique uniquement au 1er paquet d'un compte non encore en cache.
   */
  public async findUserCached(identifier: string): Promise<StoredUser | null> {
    if (!identifier) return null;
    const raw = String(identifier).trim();
    const clean = raw.toLowerCase();
    if (!clean || clean === "anonymous") return null;

    const cached = this.findUserSync(raw);
    if (cached) return cached;

    const now = Date.now();
    const missingUntil = this.missingUserCache.get(clean);
    if (missingUntil && missingUntil > now) {
      return null;
    }

    const found = await this.findUser(raw);
    if (!found) {
      if (this.missingUserCache.size > 5000) {
        this.missingUserCache.clear();
      }
      this.missingUserCache.set(clean, now + 30_000);
    }
    return found;
  }

  public cacheUser(user: StoredUser): void {
    if (user.id) {
      const k = user.id.toLowerCase();
      this.inMemoryUsers.set(k, user);
      this.missingUserCache.delete(k);
    }
    if (user.login) {
      const k = user.login.toLowerCase();
      this.inMemoryUsers.set(k, user);
      this.missingUserCache.delete(k);
    }
    if (user.email) {
      const k = user.email.toLowerCase();
      this.inMemoryUsers.set(k, user);
      this.missingUserCache.delete(k);
    }
    if (user.watchUserId) {
      const k = user.watchUserId.toLowerCase();
      this.missingUserCache.delete(k);
    }
  }
}

export default UserStoreService.getInstance();

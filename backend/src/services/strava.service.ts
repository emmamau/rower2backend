/**
 * Service d'intégration Strava OAuth2 & export automatique/manuel des activités RowerRace.
 *
 * SÉCURITÉ / ACTIVATION :
 * - Strictement INACTIF et INVISIBLE tant que STRAVA_CLIENT_ID et STRAVA_CLIENT_SECRET
 *   ne sont pas tous deux configurés dans l'environnement serveur (ou si STRAVA_ENABLED=false).
 * - Les tokens OAuth2 sont chiffrés au repos (AES-256-GCM) et rafraîchis automatiquement.
 * - Les activités simulées (Mode Test) et les bots ne sont JAMAIS envoyés sur Strava.
 */
import crypto from "crypto";
import db from "../models";
import { StravaConnectionAttributes } from "../models/strava-connection.model";
import { RaceTraceSample } from "../models/last-race-trace.model";
import lastRaceTraceService from "./last-race-trace.service";
import userStore from "./user-store.service";
import { buildRowingTcxXml } from "../utils/strava-tcx.util";
import { getActField } from "./user-history.service";

const StravaConnections = db.stravaConnections;
const Activities = db.activities;

const STRAVA_AUTHORIZE_URL = "https://www.strava.com/oauth/authorize";
const STRAVA_TOKEN_URL = "https://www.strava.com/oauth/token";
const STRAVA_DEAUTHORIZE_URL = "https://www.strava.com/oauth/deauthorize";
const STRAVA_ACTIVITIES_URL = "https://www.strava.com/api/v3/activities";
const STRAVA_UPLOADS_URL = "https://www.strava.com/api/v3/uploads";

const STRAVA_SCOPE = "read,activity:write";
const STATE_TTL_MS = 15 * 60 * 1000;
const TOKEN_REFRESH_BUFFER_SEC = 300;
const MIN_SYNC_DISTANCE_METERS = 50;
const MIN_SYNC_ELAPSED_SECONDS = 10;

export interface StravaOAuthStatePayload {
  userId: string;
  platform: "web" | "mobile";
  returnUrl: string;
  exp: number;
  nonce: string;
}

export interface StravaConnectionStatus {
  enabled: boolean;
  configured: boolean;
  connected: boolean;
  athleteId?: string;
  athleteName?: string | null;
  athleteUsername?: string | null;
  athleteAvatarUrl?: string | null;
  autoSync: boolean;
  lastSyncAt?: string | null;
  lastSyncError?: string | null;
}

export interface StravaUploadResult {
  success: boolean;
  skipped?: boolean;
  reason?: string;
  alreadySynced?: boolean;
  stravaActivityId?: string;
  stravaUploadId?: string;
  mode?: "tcx" | "summary";
  error?: string;
}

export interface StravaActivityExportPayload {
  compositeActivityId: string;
  activityId: string;
  userId: string;
  title?: string;
  raceMode?: string;
  targetDistance?: number;
  netDistance: number;
  elapsedTime: number;
  avgPower?: number;
  avgPace?: number;
  avgStrokeRate?: number;
  avgHeartRate?: number;
  maxHeartRate?: number;
  totalEnergy?: number;
  finalRank?: number | null;
  totalHumanFinishers?: number;
  finishedAt?: Date | string | null;
  createdAt?: Date | string | null;
  isSimulated?: boolean;
  isBot?: boolean;
  isDnf?: boolean;
  status?: string;
  samples?: RaceTraceSample[];
}

type FetchLike = typeof fetch;

export function isStravaEnabled(): boolean {
  const explicitFlag = String(process.env.STRAVA_ENABLED || "").trim().toLowerCase();
  if (explicitFlag === "false" || explicitFlag === "0" || explicitFlag === "off") {
    return false;
  }
  const clientId = String(process.env.STRAVA_CLIENT_ID || "").trim();
  const clientSecret = String(process.env.STRAVA_CLIENT_SECRET || "").trim();
  return Boolean(clientId && clientSecret);
}

export function getStravaConfig(): {
  enabled: boolean;
  clientId: string;
  clientSecret: string;
  redirectUri: string;
} {
  return {
    enabled: isStravaEnabled(),
    clientId: String(process.env.STRAVA_CLIENT_ID || "").trim(),
    clientSecret: String(process.env.STRAVA_CLIENT_SECRET || "").trim(),
    redirectUri: String(process.env.STRAVA_REDIRECT_URI || "").trim(),
  };
}

function getCryptoSecret(): string {
  return (
    process.env.STRAVA_TOKEN_ENCRYPTION_KEY ||
    process.env.JWT_SECRET ||
    process.env.STRAVA_CLIENT_SECRET ||
    "rowerrace-strava-dev-fallback-secret"
  );
}

function deriveAesKey(): Buffer {
  return crypto.createHash("sha256").update(getCryptoSecret()).digest();
}

export function encryptStravaToken(plain: string): string {
  const key = deriveAesKey();
  const iv = crypto.randomBytes(12);
  const cipher = crypto.createCipheriv("aes-256-gcm", key, iv);
  const encrypted = Buffer.concat([cipher.update(plain, "utf8"), cipher.final()]);
  const tag = cipher.getAuthTag();
  return `v1:${iv.toString("base64")}:${tag.toString("base64")}:${encrypted.toString("base64")}`;
}

export function decryptStravaToken(encoded: string): string {
  const str = String(encoded || "");
  if (!str.startsWith("v1:")) {
    return str;
  }
  const parts = str.split(":");
  if (parts.length !== 4) {
    throw new Error("Invalid encrypted Strava token format");
  }
  const key = deriveAesKey();
  const iv = Buffer.from(parts[1], "base64");
  const tag = Buffer.from(parts[2], "base64");
  const ciphertext = Buffer.from(parts[3], "base64");
  const decipher = crypto.createDecipheriv("aes-256-gcm", key, iv);
  decipher.setAuthTag(tag);
  const decrypted = Buffer.concat([decipher.update(ciphertext), decipher.final()]);
  return decrypted.toString("utf8");
}

function formatPace500m(paceSec?: number): string {
  const sec = Math.round(Number(paceSec) || 0);
  if (sec <= 0 || !Number.isFinite(sec)) return "--:--";
  const mins = Math.floor(sec / 60);
  const rem = sec % 60;
  return `${mins}:${rem < 10 ? "0" : ""}${rem}/500m`;
}

export class StravaService {
  private static instance: StravaService;
  private inMemoryConnections = new Map<string, StravaConnectionAttributes>();
  private inMemorySyncedActivities = new Map<
    string,
    { stravaActivityId?: string; stravaUploadId?: string; stravaUploadStatus: string; stravaSyncedAt: Date }
  >();
  private fetchImpl: FetchLike = (...args) => fetch(...args);

  private constructor() {}

  public static getInstance(): StravaService {
    if (!StravaService.instance) {
      StravaService.instance = new StravaService();
    }
    return StravaService.instance;
  }

  /** Utilitaire réservé aux tests pour injecter un mock HTTP */
  public setFetchImplementation(fn: FetchLike): void {
    this.fetchImpl = fn;
  }

  public resetFetchImplementation(): void {
    this.fetchImpl = (...args) => fetch(...args);
  }

  public clearInMemoryStore(): void {
    this.inMemoryConnections.clear();
    this.inMemorySyncedActivities.clear();
  }

  private normalizeUserKey(userId: string): string {
    return String(userId || "").trim().toLowerCase();
  }

  public signOAuthState(payload: Omit<StravaOAuthStatePayload, "exp" | "nonce">): string {
    const full: StravaOAuthStatePayload = {
      ...payload,
      exp: Date.now() + STATE_TTL_MS,
      nonce: crypto.randomBytes(10).toString("hex"),
    };
    const encoded = Buffer.from(JSON.stringify(full), "utf8").toString("base64url");
    const sig = crypto
      .createHmac("sha256", getCryptoSecret())
      .update(encoded)
      .digest("base64url");
    return `${encoded}.${sig}`;
  }

  public verifyOAuthState(rawState: string): StravaOAuthStatePayload | null {
    const clean = String(rawState || "").trim();
    const dotIdx = clean.indexOf(".");
    if (dotIdx <= 0) return null;
    const encoded = clean.slice(0, dotIdx);
    const sig = clean.slice(dotIdx + 1);
    if (!encoded || !sig) return null;

    const expectedSig = crypto
      .createHmac("sha256", getCryptoSecret())
      .update(encoded)
      .digest("base64url");

    const sigBuf = Buffer.from(sig, "utf8");
    const expectedBuf = Buffer.from(expectedSig, "utf8");
    if (sigBuf.length !== expectedBuf.length || !crypto.timingSafeEqual(sigBuf, expectedBuf)) {
      return null;
    }

    try {
      const parsed = JSON.parse(Buffer.from(encoded, "base64url").toString("utf8")) as StravaOAuthStatePayload;
      if (!parsed || !parsed.userId || !parsed.exp || Date.now() > Number(parsed.exp)) {
        return null;
      }
      return parsed;
    } catch {
      return null;
    }
  }

  public buildAuthorizeUrl(params: {
    userId: string;
    platform: "web" | "mobile";
    returnUrl: string;
    callbackUrl: string;
  }): { url: string; state: string } {
    const cfg = getStravaConfig();
    if (!cfg.enabled) {
      throw new Error("Strava integration is not configured on this server.");
    }
    const redirectUri = cfg.redirectUri || params.callbackUrl;
    const state = this.signOAuthState({
      userId: params.userId,
      platform: params.platform,
      returnUrl: params.returnUrl,
    });
    const qs = new URLSearchParams({
      client_id: cfg.clientId,
      redirect_uri: redirectUri,
      response_type: "code",
      approval_prompt: "auto",
      scope: STRAVA_SCOPE,
      state,
    });
    return {
      url: `${STRAVA_AUTHORIZE_URL}?${qs.toString()}`,
      state,
    };
  }

  public async getConnection(userId: string): Promise<StravaConnectionAttributes | null> {
    const cleanId = String(userId || "").trim();
    if (!cleanId) return null;
    const key = this.normalizeUserKey(cleanId);

    const mem = this.inMemoryConnections.get(key);
    if (mem) return mem;

    try {
      const row = await StravaConnections.findOne({ where: { userId: cleanId } });
      if (row) {
        const plain = row.get({ plain: true }) as StravaConnectionAttributes;
        this.inMemoryConnections.set(key, plain);
        return plain;
      }
    } catch {
      // Fallback mémoire si DB indisponible
    }
    return null;
  }

  private async saveConnection(record: StravaConnectionAttributes): Promise<StravaConnectionAttributes> {
    const key = this.normalizeUserKey(record.userId);
    this.inMemoryConnections.set(key, record);
    try {
      await StravaConnections.upsert(record);
    } catch {
      // Fallback mémoire si DB indisponible
    }
    return record;
  }

  public async getStatus(userId?: string | null): Promise<StravaConnectionStatus> {
    const enabled = isStravaEnabled();
    if (!enabled) {
      return {
        enabled: false,
        configured: false,
        connected: false,
        autoSync: false,
      };
    }

    if (!userId) {
      return {
        enabled: true,
        configured: true,
        connected: false,
        autoSync: false,
      };
    }

    const conn = await this.getConnection(userId);
    if (!conn) {
      return {
        enabled: true,
        configured: true,
        connected: false,
        autoSync: false,
      };
    }

    return {
      enabled: true,
      configured: true,
      connected: true,
      athleteId: conn.athleteId,
      athleteName: conn.athleteName,
      athleteUsername: conn.athleteUsername,
      athleteAvatarUrl: conn.athleteAvatarUrl,
      autoSync: Boolean(conn.autoSync),
      lastSyncAt: conn.lastSyncAt ? new Date(conn.lastSyncAt).toISOString() : null,
      lastSyncError: conn.lastSyncError || null,
    };
  }

  public async exchangeAuthorizationCode(params: {
    userId: string;
    code: string;
    scope?: string;
  }): Promise<StravaConnectionAttributes> {
    const cfg = getStravaConfig();
    if (!cfg.enabled) {
      throw new Error("Strava integration is not configured.");
    }

    const res = await this.fetchImpl(STRAVA_TOKEN_URL, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        client_id: cfg.clientId,
        client_secret: cfg.clientSecret,
        code: params.code,
        grant_type: "authorization_code",
      }),
    });

    if (!res.ok) {
      const errText = await res.text().catch(() => "");
      throw new Error(`Strava OAuth token exchange failed (${res.status}): ${errText}`);
    }

    const data = (await res.json()) as any;
    const accessToken = String(data?.access_token || "").trim();
    const refreshToken = String(data?.refresh_token || "").trim();
    const expiresAt = Number(data?.expires_at || 0);
    if (!accessToken || !refreshToken) {
      throw new Error("Strava OAuth response missing access_token or refresh_token.");
    }

    const athlete = data?.athlete || {};
    const athleteId = String(athlete.id || data?.athlete_id || "unknown");
    const fullName = [athlete.firstname, athlete.lastname].filter(Boolean).join(" ").trim() || athlete.username || null;

    const existing = await this.getConnection(params.userId);
    const record: StravaConnectionAttributes = {
      id: existing?.id || `strava_${crypto.randomBytes(12).toString("hex")}`,
      userId: params.userId,
      athleteId,
      athleteName: fullName,
      athleteUsername: athlete.username ? String(athlete.username) : null,
      athleteAvatarUrl: athlete.profile_medium || athlete.profile || null,
      accessTokenEnc: encryptStravaToken(accessToken),
      refreshTokenEnc: encryptStravaToken(refreshToken),
      expiresAt: expiresAt || Math.floor(Date.now() / 1000) + 21600,
      scope: String(params.scope || STRAVA_SCOPE),
      autoSync: existing ? Boolean(existing.autoSync) : true,
      lastSyncAt: existing?.lastSyncAt || null,
      lastSyncError: null,
    };

    return this.saveConnection(record);
  }

  public async updatePreferences(
    userId: string,
    prefs: { autoSync?: boolean }
  ): Promise<StravaConnectionAttributes | null> {
    const conn = await this.getConnection(userId);
    if (!conn) return null;
    const updated: StravaConnectionAttributes = {
      ...conn,
      autoSync: typeof prefs.autoSync === "boolean" ? prefs.autoSync : conn.autoSync,
    };
    return this.saveConnection(updated);
  }

  public async disconnect(userId: string): Promise<boolean> {
    const cleanId = String(userId || "").trim();
    if (!cleanId) return false;
    const key = this.normalizeUserKey(cleanId);
    const conn = await this.getConnection(cleanId);

    if (conn) {
      try {
        const accessToken = decryptStravaToken(conn.accessTokenEnc);
        await this.fetchImpl(STRAVA_DEAUTHORIZE_URL, {
          method: "POST",
          headers: { "Content-Type": "application/x-www-form-urlencoded" },
          body: new URLSearchParams({ access_token: accessToken }).toString(),
        }).catch(() => {});
      } catch {
        // Best-effort revocation
      }
    }

    this.inMemoryConnections.delete(key);
    try {
      await StravaConnections.destroy({ where: { userId: cleanId } });
    } catch {
      // Fallback mémoire
    }
    return Boolean(conn);
  }

  private async ensureValidAccessToken(conn: StravaConnectionAttributes): Promise<{
    accessToken: string;
    connection: StravaConnectionAttributes;
  }> {
    const nowSec = Math.floor(Date.now() / 1000);
    if (Number(conn.expiresAt) > nowSec + TOKEN_REFRESH_BUFFER_SEC) {
      return {
        accessToken: decryptStravaToken(conn.accessTokenEnc),
        connection: conn,
      };
    }

    const cfg = getStravaConfig();
    if (!cfg.enabled) {
      throw new Error("Strava integration is not configured.");
    }

    const refreshToken = decryptStravaToken(conn.refreshTokenEnc);
    const res = await this.fetchImpl(STRAVA_TOKEN_URL, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        client_id: cfg.clientId,
        client_secret: cfg.clientSecret,
        grant_type: "refresh_token",
        refresh_token: refreshToken,
      }),
    });

    if (!res.ok) {
      const errText = await res.text().catch(() => "");
      throw new Error(`Strava token refresh failed (${res.status}): ${errText}`);
    }

    const data = (await res.json()) as any;
    const newAccess = String(data?.access_token || "").trim();
    const newRefresh = String(data?.refresh_token || refreshToken).trim();
    const newExpiresAt = Number(data?.expires_at || nowSec + 21600);
    if (!newAccess) {
      throw new Error("Strava refresh response missing access_token.");
    }

    const updated: StravaConnectionAttributes = {
      ...conn,
      accessTokenEnc: encryptStravaToken(newAccess),
      refreshTokenEnc: encryptStravaToken(newRefresh),
      expiresAt: newExpiresAt,
    };
    await this.saveConnection(updated);

    return { accessToken: newAccess, connection: updated };
  }

  public getSyncedActivityMeta(compositeActivityId: string): {
    stravaActivityId?: string;
    stravaUploadId?: string;
    stravaUploadStatus?: string;
    stravaSyncedAt?: Date;
  } | null {
    return this.inMemorySyncedActivities.get(compositeActivityId) || null;
  }

  private async markActivitySyncState(params: {
    compositeActivityId: string;
    stravaActivityId?: string | null;
    stravaUploadId?: string | null;
    stravaUploadStatus: "synced" | "processing" | "failed";
    syncedAt?: Date;
  }): Promise<void> {
    const now = params.syncedAt || new Date();
    this.inMemorySyncedActivities.set(params.compositeActivityId, {
      stravaActivityId: params.stravaActivityId || undefined,
      stravaUploadId: params.stravaUploadId || undefined,
      stravaUploadStatus: params.stravaUploadStatus,
      stravaSyncedAt: now,
    });

    try {
      await Activities.update(
        {
          stravaActivityId: params.stravaActivityId || null,
          stravaUploadId: params.stravaUploadId || null,
          stravaUploadStatus: params.stravaUploadStatus,
          stravaSyncedAt: now,
        } as any,
        { where: { id: params.compositeActivityId } }
      );
    } catch {
      // Tolérance DB offline
    }
  }

  private buildActivityMeta(payload: StravaActivityExportPayload): {
    name: string;
    description: string;
    startedAt: Date;
  } {
    const dist = Math.round(Number(payload.netDistance) || 0);
    const modeRaw = String(payload.raceMode || "race").toLowerCase();
    const modeLabel =
      modeRaw === "solo"
        ? "Solo"
        : modeRaw.includes("duel")
          ? "Duel 1v1"
          : "Regatta";
    const name = payload.title
      ? `RowerRace — ${payload.title} (${dist}m)`
      : `RowerRace ${modeLabel} ${dist}m`;

    const parts: string[] = [
      `Indoor rowing session recorded on RowerRace (${modeLabel}).`,
      `Distance: ${dist} m`,
    ];
    if (payload.avgPace && payload.avgPace > 0) {
      parts.push(`Avg Pace: ${formatPace500m(payload.avgPace)}`);
    }
    if (payload.avgPower && payload.avgPower > 0) {
      parts.push(`Avg Power: ${Math.round(payload.avgPower)} W`);
    }
    if (payload.avgStrokeRate && payload.avgStrokeRate > 0) {
      parts.push(`Avg Stroke Rate: ${Number(payload.avgStrokeRate).toFixed(1)} spm`);
    }
    if (payload.avgHeartRate && payload.avgHeartRate > 0) {
      parts.push(`Avg HR: ${Math.round(payload.avgHeartRate)} bpm`);
    }
    if (payload.finalRank && payload.finalRank > 0) {
      const rankSuffix =
        payload.totalHumanFinishers && payload.totalHumanFinishers > 1
          ? ` / ${payload.totalHumanFinishers}`
          : "";
      parts.push(`Rank: #${payload.finalRank}${rankSuffix}`);
    }
    parts.push("https://rowerrace.com");

    const finishedDate = payload.finishedAt ? new Date(payload.finishedAt) : new Date();
    const validEndMs = Number.isFinite(finishedDate.getTime()) ? finishedDate.getTime() : Date.now();
    const elapsedMs = Math.max(1, Number(payload.elapsedTime) || 1) * 1000;
    const startedAt = new Date(validEndMs - elapsedMs);

    return {
      name,
      description: parts.join(" • "),
      startedAt,
    };
  }

  /**
   * Envoie une activité terminée vers Strava (automatique ou manuel).
   * - Respecte strictement isStravaEnabled(), l'exclusion Mode Test/bots, et l'anti-doublon.
   * - Privilégie l'upload TCX si des échantillons temps réel existent (courbes Watts/FC/SPM),
   *   sinon bascule sur POST /api/v3/activities.
   */
  public async syncActivityToStrava(
    payload: StravaActivityExportPayload,
    options: { manual?: boolean; canonicalUserIds?: string[] } = {}
  ): Promise<StravaUploadResult> {
    if (!isStravaEnabled()) {
      return { success: false, skipped: true, reason: "strava_disabled" };
    }

    if (payload.isBot) {
      return { success: false, skipped: true, reason: "bot_excluded" };
    }

    if (payload.isSimulated) {
      return { success: false, skipped: true, reason: "simulated_excluded" };
    }

    if (Number(payload.netDistance) < MIN_SYNC_DISTANCE_METERS || Number(payload.elapsedTime) < MIN_SYNC_ELAPSED_SECONDS) {
      return { success: false, skipped: true, reason: "activity_too_short" };
    }

    // Résout la connexion Strava à partir de l'userId ou des identifiants canoniques liés
    const candidateIds = Array.from(
      new Set([payload.userId, ...(options.canonicalUserIds || [])].filter(Boolean))
    );
    let conn: StravaConnectionAttributes | null = null;
    for (const cid of candidateIds) {
      conn = await this.getConnection(cid);
      if (conn) break;
    }

    if (!conn) {
      return { success: false, skipped: true, reason: "not_connected" };
    }

    if (!options.manual && !conn.autoSync) {
      return { success: false, skipped: true, reason: "auto_sync_disabled" };
    }

    // Anti-doublon : vérifier mémoire puis DB
    const existingMem = this.inMemorySyncedActivities.get(payload.compositeActivityId);
    if (existingMem && (existingMem.stravaUploadStatus === "synced" || existingMem.stravaUploadStatus === "processing")) {
      return {
        success: true,
        alreadySynced: true,
        stravaActivityId: existingMem.stravaActivityId,
        stravaUploadId: existingMem.stravaUploadId,
      };
    }

    try {
      const dbAct = await Activities.findByPk(payload.compositeActivityId);
      const dbStatus = getActField(dbAct, "stravaUploadStatus");
      const dbStravaId = getActField(dbAct, "stravaActivityId");
      if (dbStatus === "synced" || dbStatus === "processing" || dbStravaId) {
        return {
          success: true,
          alreadySynced: true,
          stravaActivityId: dbStravaId || undefined,
          stravaUploadId: getActField(dbAct, "stravaUploadId") || undefined,
        };
      }
    } catch {
      // Tolérance DB offline
    }

    try {
      const { accessToken, connection } = await this.ensureValidAccessToken(conn);
      const meta = this.buildActivityMeta(payload);

      // Récupérer la trace détaillée si non fournie directement
      let samples: RaceTraceSample[] = Array.isArray(payload.samples) ? payload.samples : [];
      if (samples.length === 0) {
        try {
          const trace = await lastRaceTraceService.getLastRaceTrace(payload.userId, candidateIds);
          if (trace && trace.activityId === payload.activityId && Array.isArray(trace.samples) && trace.samples.length > 0) {
            samples = trace.samples;
          }
        } catch {
          // Best-effort
        }
      }

      const externalId = `rowerrace_${payload.compositeActivityId}`;

      // Voie 1 : Upload TCX riche (courbes Watts, FC, SPM, distance, vitesse)
      if (samples.length >= 2) {
        const tcxXml = buildRowingTcxXml({
          activityName: meta.name,
          description: meta.description,
          startedAt: meta.startedAt,
          elapsedSeconds: payload.elapsedTime,
          distanceMeters: payload.netDistance,
          calories: payload.totalEnergy,
          avgHeartRate: payload.avgHeartRate,
          maxHeartRate: payload.maxHeartRate,
          avgPower: payload.avgPower,
          avgStrokeRate: payload.avgStrokeRate,
          samples,
        });

        const form = new FormData();
        form.append("data_type", "tcx");
        form.append("sport_type", "Rowing");
        form.append("trainer", "1");
        form.append("name", meta.name);
        form.append("description", meta.description);
        form.append("external_id", externalId);
        form.append(
          "file",
          new Blob([tcxXml], { type: "application/vnd.garmin.tcx+xml" }),
          `${externalId}.tcx`
        );

        const uploadRes = await this.fetchImpl(STRAVA_UPLOADS_URL, {
          method: "POST",
          headers: { Authorization: `Bearer ${accessToken}` },
          body: form,
        });

        if (uploadRes.ok) {
          const uploadData = (await uploadRes.json().catch(() => ({}))) as any;
          const stravaUploadId = uploadData?.id_str || (uploadData?.id ? String(uploadData.id) : undefined);
          const stravaActivityId = uploadData?.activity_id ? String(uploadData.activity_id) : undefined;
          const now = new Date();
          await this.markActivitySyncState({
            compositeActivityId: payload.compositeActivityId,
            stravaActivityId: stravaActivityId || null,
            stravaUploadId: stravaUploadId || null,
            stravaUploadStatus: stravaActivityId ? "synced" : "processing",
            syncedAt: now,
          });
          await this.saveConnection({ ...connection, lastSyncAt: now, lastSyncError: null });
          return {
            success: true,
            mode: "tcx",
            stravaUploadId,
            stravaActivityId,
          };
        }
        // Si l'upload TCX renvoie une erreur (ex: doublon 409 ou format), on tente le fallback résumé si non-doublon
        const errBody = await uploadRes.text().catch(() => "");
        if (uploadRes.status === 409 || /duplicate/i.test(errBody)) {
          await this.markActivitySyncState({
            compositeActivityId: payload.compositeActivityId,
            stravaUploadStatus: "synced",
          });
          return { success: true, alreadySynced: true, mode: "tcx" };
        }
      }

      // Voie 2 : Création directe d'activité (résumé synchrone)
      const createRes = await this.fetchImpl(STRAVA_ACTIVITIES_URL, {
        method: "POST",
        headers: {
          Authorization: `Bearer ${accessToken}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({
          name: meta.name,
          sport_type: "Rowing",
          type: "Rowing",
          start_date_local: meta.startedAt.toISOString(),
          elapsed_time: Math.max(1, Math.round(payload.elapsedTime)),
          distance: Math.max(0, Math.round(payload.netDistance)),
          description: meta.description,
          trainer: 1,
        }),
      });

      if (!createRes.ok) {
        const errText = await createRes.text().catch(() => "");
        throw new Error(`Strava activity creation failed (${createRes.status}): ${errText}`);
      }

      const created = (await createRes.json().catch(() => ({}))) as any;
      const stravaActivityId = created?.id ? String(created.id) : undefined;
      const now = new Date();
      await this.markActivitySyncState({
        compositeActivityId: payload.compositeActivityId,
        stravaActivityId: stravaActivityId || null,
        stravaUploadStatus: "synced",
        syncedAt: now,
      });
      await this.saveConnection({ ...connection, lastSyncAt: now, lastSyncError: null });

      return {
        success: true,
        mode: "summary",
        stravaActivityId,
      };
    } catch (err: unknown) {
      const errMsg = err instanceof Error ? err.message : String(err);
      await this.markActivitySyncState({
        compositeActivityId: payload.compositeActivityId,
        stravaUploadStatus: "failed",
      });
      await this.saveConnection({
        ...conn,
        lastSyncError: errMsg.slice(0, 500),
      }).catch(() => {});
      return {
        success: false,
        error: errMsg,
      };
    }
  }

  /**
   * Déclenchement automatique non-bloquant à la fin d'une course côté serveur.
   */
  public async handleFinishedActivityAutoSync(params: {
    raceId: string;
    raceTitle?: string;
    raceMode?: string;
    userId: string;
    canonicalUserIds?: string[];
    targetDistance: number;
    netDistance: number;
    elapsedTime: number;
    avgPower?: number;
    avgPace?: number;
    avgStrokeRate?: number;
    avgHeartRate?: number;
    maxHeartRate?: number;
    totalEnergy?: number;
    finalRank?: number | null;
    totalHumanFinishers?: number;
    finishedAt?: Date | null;
    isSimulated?: boolean;
    isBot?: boolean;
    samples?: RaceTraceSample[];
  }): Promise<StravaUploadResult> {
    if (!isStravaEnabled()) {
      return { success: false, skipped: true, reason: "strava_disabled" };
    }
    const user = await userStore.findUser(params.userId).catch(() => null);
    const canonicalUserIds = Array.from(
      new Set(
        [
          user?.id,
          user?.login,
          params.userId,
          ...(params.canonicalUserIds || []),
        ].filter((v): v is string => Boolean(v))
      )
    );

    return this.syncActivityToStrava(
      {
        compositeActivityId: `${params.raceId}_${params.userId}`,
        activityId: params.raceId,
        userId: user?.id || params.userId,
        title: params.raceTitle,
        raceMode: params.raceMode,
        targetDistance: params.targetDistance,
        netDistance: params.netDistance,
        elapsedTime: params.elapsedTime,
        avgPower: params.avgPower,
        avgPace: params.avgPace,
        avgStrokeRate: params.avgStrokeRate,
        avgHeartRate: params.avgHeartRate,
        maxHeartRate: params.maxHeartRate,
        totalEnergy: params.totalEnergy,
        finalRank: params.finalRank,
        totalHumanFinishers: params.totalHumanFinishers,
        finishedAt: params.finishedAt || new Date(),
        isSimulated: params.isSimulated,
        isBot: params.isBot,
        samples: params.samples,
      },
      { manual: false, canonicalUserIds }
    );
  }
}

export default StravaService.getInstance();

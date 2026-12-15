import crypto from "crypto";
import db from "../models";
import userStore from "./user-store.service";
import {
  normalizeNotificationLang,
  NotificationTemplateParams,
  PushNotificationType,
  renderPushNotificationText,
} from "../utils/notification-i18n.util";

export interface PushTokenRecord {
  id: string;
  userId: string;
  token: string;
  platform: "android" | "ios";
  deviceId: string | null;
  language: string;
  notificationsEnabled: boolean;
  lastSeenAt: Date;
}

export interface RegisterPushTokenInput {
  userId: string;
  token: string;
  platform?: string;
  deviceId?: string | null;
  language?: string | null;
  notificationsEnabled?: boolean;
}

export interface PushNotificationDispatchPayload {
  type: PushNotificationType;
  roomId?: string;
  roomCode?: string;
  duelId?: string;
  pin?: string;
  scheduledAt?: string;
  title?: string;
  hostName?: string;
  params?: NotificationTemplateParams;
}

export interface SentPushNotificationRecord {
  userId: string;
  token: string;
  platform: "android" | "ios";
  language: string;
  type: PushNotificationType;
  title: string;
  body: string;
  data: Record<string, string>;
  simulated: boolean;
  sentAt: string;
}

const INVALID_FCM_ERROR_CODES = new Set([
  "messaging/registration-token-not-registered",
  "messaging/invalid-registration-token",
  "messaging/invalid-argument",
  "messaging/mismatched-credential",
]);

class PushNotificationService {
  private readonly tokensByToken = new Map<string, PushTokenRecord>();
  private readonly sentLog: SentPushNotificationRecord[] = [];
  private firebaseApp: any = null;
  private firebaseInitAttempted = false;
  private invalidTokenHandlerForTests: ((token: string) => boolean) | null = null;

  public setInvalidTokenHandlerForTests(
    handler: ((token: string) => boolean) | null
  ): void {
    this.invalidTokenHandlerForTests = handler;
  }

  public getSentNotifications(): SentPushNotificationRecord[] {
    return [...this.sentLog];
  }

  public clearSentNotifications(): void {
    this.sentLog.length = 0;
  }

  public clearMemoryCacheForTests(): void {
    this.tokensByToken.clear();
    this.sentLog.length = 0;
    this.invalidTokenHandlerForTests = null;
  }

  private getPushTokenModel() {
    return (db as any)?.pushTokens || null;
  }

  private normalizeUserId(userId: string): string {
    return String(userId || "").trim().toLowerCase();
  }

  private normalizePlatform(platform?: string): "android" | "ios" {
    const clean = String(platform || "android").toLowerCase().trim();
    return clean === "ios" ? "ios" : "android";
  }

  private getFirebaseMessaging(): any | null {
    if (process.env.NODE_ENV === "test") {
      return null;
    }

    if (!this.firebaseInitAttempted) {
      this.firebaseInitAttempted = true;
      const serviceAccountJson = process.env.FIREBASE_SERVICE_ACCOUNT_JSON?.trim();
      const googleAppCreds = process.env.GOOGLE_APPLICATION_CREDENTIALS?.trim();

      if (!serviceAccountJson && !googleAppCreds) {
        return null;
      }

      try {
        // eslint-disable-next-line @typescript-eslint/no-var-requires
        const admin = require("firebase-admin");
        if (admin.apps && admin.apps.length > 0) {
          this.firebaseApp = admin.apps[0];
        } else if (serviceAccountJson) {
          const parsed = JSON.parse(serviceAccountJson);
          this.firebaseApp = admin.initializeApp({
            credential: admin.credential.cert(parsed),
          });
        } else {
          this.firebaseApp = admin.initializeApp({
            credential: admin.credential.applicationDefault(),
          });
        }
      } catch (err: unknown) {
        const msg = err instanceof Error ? err.message : String(err);
        console.warn(`[PushNotificationService] Firebase init skipped: ${msg}`);
        this.firebaseApp = null;
      }
    }

    if (!this.firebaseApp) return null;
    try {
      return this.firebaseApp.messaging();
    } catch {
      return null;
    }
  }

  public isBotOrNonHumanUser(userId?: string | null): boolean {
    if (!userId) return true;
    const lower = this.normalizeUserId(userId);
    if (!lower) return true;
    if (
      lower.startsWith("bot_") ||
      lower.startsWith("sim_") ||
      lower.startsWith("ai_") ||
      lower.startsWith("virtual_") ||
      lower.startsWith("ghost_") ||
      lower.startsWith("guest_") ||
      lower.startsWith("anon_")
    ) {
      return true;
    }
    return false;
  }

  public async registerToken(input: RegisterPushTokenInput): Promise<PushTokenRecord> {
    const cleanToken = String(input.token || "").trim();
    const cleanUserId = String(input.userId || "").trim();
    if (!cleanToken || !cleanUserId) {
      throw new Error("userId and token are required");
    }

    const existing = this.tokensByToken.get(cleanToken);
    const record: PushTokenRecord = {
      id: existing?.id || `pt_${crypto.randomBytes(12).toString("hex")}`,
      userId: cleanUserId,
      token: cleanToken,
      platform: this.normalizePlatform(input.platform || existing?.platform),
      deviceId:
        input.deviceId !== undefined
          ? input.deviceId
            ? String(input.deviceId).trim()
            : null
          : existing?.deviceId || null,
      language: normalizeNotificationLang(input.language || existing?.language || "fr"),
      notificationsEnabled:
        typeof input.notificationsEnabled === "boolean"
          ? input.notificationsEnabled
          : existing?.notificationsEnabled ?? true,
      lastSeenAt: new Date(),
    };

    this.tokensByToken.set(cleanToken, record);

    const Model = this.getPushTokenModel();
    if (Model) {
      try {
        const [row, created] = await Model.findOrCreate({
          where: { token: cleanToken },
          defaults: record,
        });
        if (!created) {
          await row.update({
            userId: record.userId,
            platform: record.platform,
            deviceId: record.deviceId,
            language: record.language,
            notificationsEnabled: record.notificationsEnabled,
            lastSeenAt: record.lastSeenAt,
          });
          record.id = row.id;
        }
      } catch {
        // Fallback mémoire si la DB est indisponible (tests offline / cold start)
      }
    }

    return record;
  }

  public async unregisterToken(params: {
    userId?: string;
    token?: string;
    deviceId?: string;
  }): Promise<number> {
    const cleanToken = String(params.token || "").trim();
    const cleanUserId = this.normalizeUserId(params.userId || "");
    const cleanDeviceId = String(params.deviceId || "").trim();

    let removed = 0;

    for (const [tok, rec] of Array.from(this.tokensByToken.entries())) {
      const tokenMatches = cleanToken && tok === cleanToken;
      const deviceMatches =
        !cleanToken &&
        cleanDeviceId &&
        rec.deviceId === cleanDeviceId &&
        (!cleanUserId || this.normalizeUserId(rec.userId) === cleanUserId);
      const userMatches =
        !cleanToken &&
        !cleanDeviceId &&
        cleanUserId &&
        this.normalizeUserId(rec.userId) === cleanUserId;

      if (tokenMatches || deviceMatches || userMatches) {
        this.tokensByToken.delete(tok);
        removed += 1;
      }
    }

    const Model = this.getPushTokenModel();
    if (Model) {
      try {
        const where: Record<string, string> = {};
        if (cleanToken) {
          where.token = cleanToken;
        } else if (cleanDeviceId) {
          where.deviceId = cleanDeviceId;
          if (params.userId) where.userId = params.userId;
        } else if (params.userId) {
          where.userId = params.userId;
        }

        if (Object.keys(where).length > 0) {
          const count = await Model.destroy({ where });
          removed = Math.max(removed, count);
        }
      } catch {
        // Ignorer en fallback mémoire
      }
    }

    return removed;
  }

  public async removeInvalidToken(token: string): Promise<void> {
    const cleanToken = String(token || "").trim();
    if (!cleanToken) return;
    this.tokensByToken.delete(cleanToken);
    const Model = this.getPushTokenModel();
    if (Model) {
      try {
        await Model.destroy({ where: { token: cleanToken } });
      } catch {
        // noop
      }
    }
  }

  public async updatePreferences(
    userId: string,
    prefs: { notificationsEnabled?: boolean; language?: string }
  ): Promise<number> {
    const cleanUserId = this.normalizeUserId(userId);
    if (!cleanUserId) return 0;

    const updates: Partial<PushTokenRecord> = {};
    if (typeof prefs.notificationsEnabled === "boolean") {
      updates.notificationsEnabled = prefs.notificationsEnabled;
    }
    if (prefs.language) {
      updates.language = normalizeNotificationLang(prefs.language);
    }
    if (Object.keys(updates).length === 0) return 0;

    let count = 0;
    for (const rec of this.tokensByToken.values()) {
      if (this.normalizeUserId(rec.userId) === cleanUserId) {
        if (typeof updates.notificationsEnabled === "boolean") {
          rec.notificationsEnabled = updates.notificationsEnabled;
        }
        if (updates.language) {
          rec.language = updates.language;
        }
        rec.lastSeenAt = new Date();
        count += 1;
      }
    }

    const Model = this.getPushTokenModel();
    if (Model) {
      try {
        const [dbCount] = await Model.update(
          { ...updates, lastSeenAt: new Date() },
          { where: { userId } }
        );
        count = Math.max(count, dbCount);
      } catch {
        // noop
      }
    }

    return count;
  }

  public async getActiveTokensForUser(userId: string): Promise<PushTokenRecord[]> {
    const cleanUserId = this.normalizeUserId(userId);
    if (!cleanUserId) return [];

    const byToken = new Map<string, PushTokenRecord>();

    for (const rec of this.tokensByToken.values()) {
      if (
        this.normalizeUserId(rec.userId) === cleanUserId &&
        rec.notificationsEnabled !== false
      ) {
        byToken.set(rec.token, rec);
      }
    }

    const Model = this.getPushTokenModel();
    if (Model) {
      try {
        const rows = await Model.findAll({ where: { userId } });
        for (const row of rows) {
          const data: PushTokenRecord = {
            id: row.id,
            userId: row.userId,
            token: row.token,
            platform: this.normalizePlatform(row.platform),
            deviceId: row.deviceId || null,
            language: normalizeNotificationLang(row.language || "fr"),
            notificationsEnabled: row.notificationsEnabled !== false,
            lastSeenAt: row.lastSeenAt ? new Date(row.lastSeenAt) : new Date(),
          };
          this.tokensByToken.set(data.token, data);
          if (data.notificationsEnabled) {
            byToken.set(data.token, data);
          } else {
            byToken.delete(data.token);
          }
        }
      } catch {
        // Fallback mémoire
      }
    }

    return Array.from(byToken.values());
  }

  private buildDataMap(payload: PushNotificationDispatchPayload): Record<string, string> {
    const data: Record<string, string> = {
      type: payload.type,
    };
    if (payload.roomId) data.roomId = String(payload.roomId);
    if (payload.roomCode) data.roomCode = String(payload.roomCode);
    if (payload.duelId) data.duelId = String(payload.duelId);
    if (payload.pin) data.pin = String(payload.pin);
    if (payload.scheduledAt) data.scheduledAt = String(payload.scheduledAt);
    if (payload.title) data.title = String(payload.title);
    if (payload.hostName) data.hostName = String(payload.hostName);
    return data;
  }

  public async sendToUsers(
    rawUserIds: Array<string | null | undefined>,
    payload: PushNotificationDispatchPayload
  ): Promise<{ sent: number; simulated: number; cleanedTokens: number }> {
    const uniqueUsers = new Map<string, string>();
    for (const rawId of rawUserIds) {
      if (!rawId) continue;
      const trimmed = String(rawId).trim();
      const lower = this.normalizeUserId(trimmed);
      if (!lower || this.isBotOrNonHumanUser(lower)) continue;
      if (!uniqueUsers.has(lower)) {
        uniqueUsers.set(lower, trimmed);
      }
    }

    if (uniqueUsers.size === 0) {
      return { sent: 0, simulated: 0, cleanedTokens: 0 };
    }

    const messaging = this.getFirebaseMessaging();
    const baseData = this.buildDataMap(payload);

    let sent = 0;
    let simulated = 0;
    let cleanedTokens = 0;

    for (const originalUserId of uniqueUsers.values()) {
      const user = await userStore.findUser(originalUserId).catch(() => null);
      const userIdsToCheck = new Set<string>([originalUserId]);
      if (user?.id) userIdsToCheck.add(user.id);

      const tokenMap = new Map<string, PushTokenRecord>();
      for (const uid of userIdsToCheck) {
        const list = await this.getActiveTokensForUser(uid);
        for (const rec of list) {
          tokenMap.set(rec.token, rec);
        }
      }

      if (tokenMap.size === 0) continue;

      for (const rec of tokenMap.values()) {
        const lang = normalizeNotificationLang(user?.language || rec.language || "fr");
        const rendered = renderPushNotificationText(payload.type, lang, {
          title: payload.title,
          hostName: payload.hostName,
          ...payload.params,
        });

        const logEntry: SentPushNotificationRecord = {
          userId: rec.userId,
          token: rec.token,
          platform: rec.platform,
          language: lang,
          type: payload.type,
          title: rendered.title,
          body: rendered.body,
          data: { ...baseData },
          simulated: !messaging,
          sentAt: new Date().toISOString(),
        };

        if (!messaging) {
          if (
            this.invalidTokenHandlerForTests &&
            this.invalidTokenHandlerForTests(rec.token)
          ) {
            await this.removeInvalidToken(rec.token);
            cleanedTokens += 1;
            continue;
          }
          this.sentLog.push(logEntry);
          simulated += 1;
          sent += 1;
          continue;
        }

        try {
          await messaging.send({
            token: rec.token,
            notification: {
              title: rendered.title,
              body: rendered.body,
            },
            data: baseData,
            android: {
              priority: "high",
              notification: {
                channelId: "rowerrace_notifications",
                sound: "default",
              },
            },
            apns: {
              payload: {
                aps: {
                  sound: "default",
                  contentAvailable: true,
                },
              },
            },
          });
          this.sentLog.push(logEntry);
          sent += 1;
        } catch (err: any) {
          const code = String(err?.code || err?.errorInfo?.code || "");
          if (INVALID_FCM_ERROR_CODES.has(code)) {
            await this.removeInvalidToken(rec.token);
            cleanedTokens += 1;
          } else {
            console.warn(
              `[PushNotificationService] Failed to send ${payload.type} to ${rec.userId}: ${err?.message || err}`
            );
          }
        }
      }
    }

    return { sent, simulated, cleanedTokens };
  }
}

export const pushNotificationService = new PushNotificationService();
export default pushNotificationService;

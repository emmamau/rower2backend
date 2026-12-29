import { Response } from "express";
import { AuthenticatedUserRequest } from "../middleware/auth.middleware";
import pushNotificationService from "../services/push-notification.service";
import userStore from "../services/user-store.service";
import { normalizeNotificationLang } from "../utils/notification-i18n.util";

export const registerPushToken = async (
  req: AuthenticatedUserRequest,
  res: Response
): Promise<void> => {
  try {
    const userId = String(req.user?.id || req.user?.login || "").trim();
    if (!userId) {
      res.status(401).json({ success: false, message: "Authentification requise." });
      return;
    }

    const token = String(req.body?.token || "").trim();
    if (!token || token.length < 10) {
      res.status(400).json({
        success: false,
        message: "Token FCM invalide ou manquant.",
      });
      return;
    }

    const platform = String(req.body?.platform || "android").trim().toLowerCase();
    const deviceId =
      req.body?.deviceId !== undefined
        ? String(req.body.deviceId || "").trim() || null
        : (req.headers["x-device-id"]
            ? String(req.headers["x-device-id"]).trim()
            : null);
    const language = normalizeNotificationLang(
      req.body?.language || req.user?.language || "en"
    );
    const notificationsEnabled =
      typeof req.body?.notificationsEnabled === "boolean"
        ? req.body.notificationsEnabled
        : true;

    const saved = await pushNotificationService.registerToken({
      userId,
      token,
      platform,
      deviceId,
      language,
      notificationsEnabled,
    });

    if (req.body?.language) {
      userStore.updateUser(userId, { language }).catch(() => {});
    }

    res.status(200).json({
      success: true,
      tokenId: saved.id,
      platform: saved.platform,
      language: saved.language,
      notificationsEnabled: saved.notificationsEnabled,
    });
  } catch (err: unknown) {
    const message = err instanceof Error ? err.message : String(err);
    res.status(500).json({
      success: false,
      message: "Erreur enregistrement token notification: " + message,
    });
  }
};

export const unregisterPushToken = async (
  req: AuthenticatedUserRequest,
  res: Response
): Promise<void> => {
  try {
    const userId = String(req.user?.id || req.user?.login || "").trim();
    if (!userId) {
      res.status(401).json({ success: false, message: "Authentification requise." });
      return;
    }

    const token = String(req.body?.token || req.query?.token || "").trim() || undefined;
    const deviceId =
      String(
        req.body?.deviceId ||
          req.query?.deviceId ||
          req.headers["x-device-id"] ||
          ""
      ).trim() || undefined;

    const removed = await pushNotificationService.unregisterToken({
      userId,
      token,
      deviceId,
    });

    res.status(200).json({
      success: true,
      removed,
    });
  } catch (err: unknown) {
    const message = err instanceof Error ? err.message : String(err);
    res.status(500).json({
      success: false,
      message: "Erreur suppression token notification: " + message,
    });
  }
};

export const updateNotificationPreferences = async (
  req: AuthenticatedUserRequest,
  res: Response
): Promise<void> => {
  try {
    const userId = String(req.user?.id || req.user?.login || "").trim();
    if (!userId) {
      res.status(401).json({ success: false, message: "Authentification requise." });
      return;
    }

    const prefs: { notificationsEnabled?: boolean; language?: string } = {};
    if (typeof req.body?.notificationsEnabled === "boolean") {
      prefs.notificationsEnabled = req.body.notificationsEnabled;
    }
    if (req.body?.language) {
      prefs.language = normalizeNotificationLang(req.body.language);
    }

    const updated = await pushNotificationService.updatePreferences(userId, prefs);

    if (prefs.language) {
      userStore.updateUser(userId, { language: prefs.language }).catch(() => {});
    }

    res.status(200).json({
      success: true,
      updated,
      ...prefs,
    });
  } catch (err: unknown) {
    const message = err instanceof Error ? err.message : String(err);
    res.status(500).json({
      success: false,
      message: "Erreur mise à jour préférences notifications: " + message,
    });
  }
};

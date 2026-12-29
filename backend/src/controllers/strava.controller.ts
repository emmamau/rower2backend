import { Request, Response } from "express";
import { AuthenticatedUserRequest } from "../middleware/auth.middleware";
import stravaService, { isStravaEnabled } from "../services/strava.service";
import JwtService from "../services/jwt.service";
import { getFrontendBaseUrl } from "./subscription.controller";
import { detectRequestPlatform } from "../utils/client-platform.util";
import { getActField, getUserParticipatedActivities } from "../services/user-history.service";

function extractOptionalUserId(req: Request): string | null {
  const authHeader = req.headers.authorization;
  let token =
    authHeader && authHeader.startsWith("Bearer ")
      ? authHeader.slice(7).trim()
      : null;
  if (!token && req.headers["x-access-token"]) {
    token = String(req.headers["x-access-token"]).trim();
  }
  if (!token) return null;
  const verification = JwtService.verify(token);
  if (verification.valid && verification.payload?.userId) {
    return String(verification.payload.userId).trim();
  }
  return null;
}

function buildPublicApiOrigin(req: Request): string {
  const envOrigin = String(process.env.API_PUBLIC_URL || "").trim().replace(/\/+$/, "");
  if (envOrigin) return envOrigin;
  const proto = String(req.headers["x-forwarded-proto"] || req.protocol || "https")
    .split(",")[0]
    .trim();
  const host = req.get("host") || "localhost:3000";
  return `${proto}://${host}`;
}

function sanitizeReturnUrl(raw: unknown, fallbackOrigin: string): string {
  const clean = String(raw || "").trim();
  if (!clean) return `${fallbackOrigin}/`;
  try {
    const parsed = new URL(clean);
    if (parsed.protocol === "https:" || parsed.protocol === "http:") {
      return parsed.toString();
    }
  } catch {
    // Ignore invalid returnUrl
  }
  return `${fallbackOrigin}/`;
}

function appendQueryParam(urlStr: string, key: string, value: string): string {
  try {
    const u = new URL(urlStr);
    u.searchParams.set(key, value);
    return u.toString();
  } catch {
    const sep = urlStr.includes("?") ? "&" : "?";
    return `${urlStr}${sep}${encodeURIComponent(key)}=${encodeURIComponent(value)}`;
  }
}

/**
 * GET /api/integrations/strava/status
 * Retourne si Strava est activé côté serveur et l'état de connexion du joueur authentifié.
 * Lorsque les clés Strava ne sont pas configurées, retourne { enabled: false, configured: false, connected: false }.
 */
export const getStravaStatus = async (req: Request, res: Response): Promise<void> => {
  try {
    const userId = extractOptionalUserId(req);
    const status = await stravaService.getStatus(userId);
    res.status(200).json({
      success: true,
      ...status,
    });
  } catch (err: unknown) {
    const message = err instanceof Error ? err.message : String(err);
    res.status(500).json({ success: false, enabled: false, configured: false, connected: false, message });
  }
};

/**
 * GET /api/integrations/strava/auth-url
 * Génère l'URL d'autorisation OAuth2 Strava pour le joueur connecté.
 */
export const getStravaAuthUrl = async (req: AuthenticatedUserRequest, res: Response): Promise<void> => {
  try {
    if (!isStravaEnabled()) {
      res.status(503).json({
        success: false,
        enabled: false,
        message: "Strava integration is not enabled on this server.",
      });
      return;
    }

    const userId = String(req.user?.id || req.user?.login || "").trim();
    if (!userId) {
      res.status(401).json({ success: false, message: "Authentification requise." });
      return;
    }

    const requestedPlatform = String(req.query?.platform || "").trim().toLowerCase();
    const platform: "web" | "mobile" =
      requestedPlatform === "mobile" || detectRequestPlatform(req) === "mobile"
        ? "mobile"
        : "web";

    const frontendBase = getFrontendBaseUrl(req);
    const defaultReturnUrl =
      platform === "mobile"
        ? `${frontendBase}/app/account`
        : `${frontendBase}/`;
    const returnUrl = sanitizeReturnUrl(req.query?.returnUrl, frontendBase) || defaultReturnUrl;
    const callbackUrl = `${buildPublicApiOrigin(req)}/api/integrations/strava/callback`;

    const { url } = stravaService.buildAuthorizeUrl({
      userId,
      platform,
      returnUrl: platform === "mobile" ? `${frontendBase}/app/account` : returnUrl,
      callbackUrl,
    });

    res.status(200).json({
      success: true,
      enabled: true,
      authorizeUrl: url,
    });
  } catch (err: unknown) {
    const message = err instanceof Error ? err.message : String(err);
    res.status(500).json({ success: false, message: "Erreur génération URL Strava: " + message });
  }
};

/**
 * GET /api/integrations/strava/callback
 * Callback OAuth2 Strava : valide le state signé HMAC, échange le code contre les tokens,
 * puis redirige vers le front web ou l'app mobile.
 */
export const handleStravaCallback = async (req: Request, res: Response): Promise<void> => {
  const frontendBase = getFrontendBaseUrl(req);
  const rawState = String(req.query?.state || "").trim();
  const rawCode = String(req.query?.code || "").trim();
  const rawError = String(req.query?.error || "").trim();
  const rawScope = String(req.query?.scope || "").trim();

  const parsedState = stravaService.verifyOAuthState(rawState);
  const redirectBase = parsedState?.returnUrl || `${frontendBase}/`;

  if (!isStravaEnabled()) {
    res.redirect(302, appendQueryParam(redirectBase, "strava", "disabled"));
    return;
  }

  if (rawError) {
    res.redirect(302, appendQueryParam(redirectBase, "strava", rawError === "access_denied" ? "cancelled" : "error"));
    return;
  }

  if (!parsedState || !rawCode) {
    res.redirect(302, appendQueryParam(redirectBase, "strava", "invalid_state"));
    return;
  }

  try {
    await stravaService.exchangeAuthorizationCode({
      userId: parsedState.userId,
      code: rawCode,
      scope: rawScope || undefined,
    });
    res.redirect(302, appendQueryParam(redirectBase, "strava", "connected"));
  } catch (err: unknown) {
    console.warn("[StravaCallback] OAuth exchange error:", err);
    res.redirect(302, appendQueryParam(redirectBase, "strava", "error"));
  }
};

/**
 * PUT /api/integrations/strava/preferences
 * Met à jour les préférences de synchronisation Strava (autoSync).
 */
export const updateStravaPreferences = async (
  req: AuthenticatedUserRequest,
  res: Response
): Promise<void> => {
  try {
    if (!isStravaEnabled()) {
      res.status(503).json({
        success: false,
        enabled: false,
        message: "Strava integration is not enabled on this server.",
      });
      return;
    }

    const userId = String(req.user?.id || req.user?.login || "").trim();
    if (!userId) {
      res.status(401).json({ success: false, message: "Authentification requise." });
      return;
    }

    if (typeof req.body?.autoSync !== "boolean") {
      res.status(400).json({ success: false, message: "Le paramètre booléen autoSync est requis." });
      return;
    }

    const updated = await stravaService.updatePreferences(userId, {
      autoSync: req.body.autoSync,
    });
    if (!updated) {
      res.status(404).json({ success: false, message: "Aucun compte Strava associé." });
      return;
    }

    const status = await stravaService.getStatus(userId);
    res.status(200).json({
      success: true,
      ...status,
    });
  } catch (err: unknown) {
    const message = err instanceof Error ? err.message : String(err);
    res.status(500).json({ success: false, message: "Erreur mise à jour préférences Strava: " + message });
  }
};

/**
 * DELETE /api/integrations/strava
 * Dissocie le compte Strava du joueur connecté et révoque le token côté Strava.
 */
export const disconnectStrava = async (
  req: AuthenticatedUserRequest,
  res: Response
): Promise<void> => {
  try {
    const userId = String(req.user?.id || req.user?.login || "").trim();
    if (!userId) {
      res.status(401).json({ success: false, message: "Authentification requise." });
      return;
    }

    const disconnected = await stravaService.disconnect(userId);
    const status = await stravaService.getStatus(userId);
    res.status(200).json({
      success: true,
      disconnected,
      ...status,
    });
  } catch (err: unknown) {
    const message = err instanceof Error ? err.message : String(err);
    res.status(500).json({ success: false, message: "Erreur dissociation Strava: " + message });
  }
};

/**
 * POST /api/integrations/strava/activities/:activityId/upload
 * Envoie manuellement une activité RowerRace du joueur vers son compte Strava.
 */
export const uploadActivityToStrava = async (
  req: AuthenticatedUserRequest,
  res: Response
): Promise<void> => {
  try {
    if (!isStravaEnabled()) {
      res.status(503).json({
        success: false,
        enabled: false,
        message: "Strava integration is not enabled on this server.",
      });
      return;
    }

    const userId = String(req.user?.id || req.user?.login || "").trim();
    if (!userId) {
      res.status(401).json({ success: false, message: "Authentification requise." });
      return;
    }

    const targetActivityId = String(req.params?.activityId || "").trim();
    if (!targetActivityId) {
      res.status(400).json({ success: false, message: "Identifiant d'activité manquant." });
      return;
    }

    const history = await getUserParticipatedActivities(userId);
    const act = history.activities.find((a) => {
      const id = String(getActField(a, "id") || "");
      const aid = String(getActField(a, "activityId") || "");
      return aid === targetActivityId || id === targetActivityId;
    });

    if (!act) {
      res.status(404).json({ success: false, message: "Activité introuvable pour ce joueur." });
      return;
    }

    const isSimulated = Boolean(getActField(act, "isSimulated"));
    if (isSimulated) {
      res.status(400).json({
        success: false,
        reason: "simulated_excluded",
        message: "Les activités simulées (Mode Test) ne peuvent pas être envoyées sur Strava.",
      });
      return;
    }

    const compositeActivityId = String(
      getActField(act, "id") || `${getActField(act, "activityId")}_${getActField(act, "userId") || userId}`
    );
    const result = await stravaService.syncActivityToStrava(
      {
        compositeActivityId,
        activityId: String(getActField(act, "activityId") || targetActivityId),
        userId,
        raceMode: String(getActField(act, "raceMode") || "race"),
        targetDistance: Number(getActField(act, "targetDistance")) || 0,
        netDistance: Number(getActField(act, "netDistance")) || 0,
        elapsedTime: Number(getActField(act, "elapsedTime")) || 0,
        avgPower: Number(getActField(act, "avgPower")) || 0,
        avgPace: Number(getActField(act, "avgPace")) || 0,
        avgStrokeRate: Number(getActField(act, "avgStrokeRate")) || 0,
        avgHeartRate: Number(getActField(act, "avgHeartRate")) || 0,
        maxHeartRate: Number(getActField(act, "maxHeartRate")) || 0,
        totalEnergy: Number(getActField(act, "totalEnergy")) || 0,
        finalRank: getActField(act, "finalRank") != null ? Number(getActField(act, "finalRank")) : null,
        totalHumanFinishers: Number(getActField(act, "totalHumanFinishers")) || 0,
        finishedAt: getActField(act, "finishedAt") || getActField(act, "createdAt"),
        isSimulated: false,
        isBot: false,
      },
      { manual: true, canonicalUserIds: history.userIds }
    );

    if (!result.success) {
      const statusCode =
        result.reason === "not_connected"
          ? 400
          : result.reason === "activity_too_short"
            ? 400
            : 502;
      res.status(statusCode).json({
        ...result,
        success: false,
      });
      return;
    }

    res.status(200).json(result);
  } catch (err: unknown) {
    const message = err instanceof Error ? err.message : String(err);
    res.status(500).json({ success: false, message: "Erreur export Strava: " + message });
  }
};

export default {
  getStravaStatus,
  getStravaAuthUrl,
  handleStravaCallback,
  updateStravaPreferences,
  disconnectStrava,
  uploadActivityToStrava,
};

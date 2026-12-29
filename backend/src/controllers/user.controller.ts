import { Request, Response } from "express";
import { Op } from "sequelize";
import db from "../models";
import { KayakCustomization, RegattaPreferences, RegattaMetricKey } from "../models/user.model";
import { hashPassword, verifyPassword, isEmmaAdminUser, generateSecureToken } from "../services/auth.service";
import JwtService from "../services/jwt.service";
import emailService from "../services/email.service";
import platformSettingsService from "../services/platform-settings.service";
import stripeService from "../services/stripe.service";
import userStore, { StoredUser } from "../services/user-store.service";
import raceManager from "../services/race-manager.service";
import pairingService from "../services/pairing.service";
import { getLeagueByPoints, WEEKLY_LEAGUES, LeagueTier } from "../utils/league.util";
import { ensureCurrentWeek } from "../services/league-db.service";
import duelService, { sanitizeDuelPreferences } from "../services/duel.service";
import lastRaceTraceService from "../services/last-race-trace.service";
import {
  buildPeriodAggregates,
  buildCategoryComparison,
  buildCoachingReport,
} from "../services/statistics-analytics.service";
import { getUserParticipatedActivities } from "../services/user-history.service";
import promoTrialService from "../services/promo-trial.service";
import { detectRequestPlatform, resolveUserTargetPlatform } from "../utils/client-platform.util";
import pushNotificationService from "../services/push-notification.service";
import { normalizeNotificationLang } from "../utils/notification-i18n.util";
import friendService from "../services/friend.service";
import stravaService from "../services/strava.service";
import {
  getLocalizedPlanName,
  isFrenchCountryName,
  parseExplicitEmailLang,
  resolveRecipientEmailLang,
} from "../utils/email-i18n.util";

const Activities = db.activities;

export const PASSWORD_SPECIAL_CHARS_REGEX = /[!@#$%^&*(),.?":{}|<>]/;

export function validateStrongPassword(password: string): { valid: boolean; message?: string } {
  if (!password || typeof password !== "string") {
    return { valid: false, message: "Le mot de passe est obligatoire." };
  }
  if (password.length < 8) {
    return { valid: false, message: "Le mot de passe doit comporter au moins 8 caractères." };
  }
  if (!/[A-Z]/.test(password)) {
    return { valid: false, message: "Le mot de passe doit comporter au moins une lettre majuscule." };
  }
  if (!/[a-z]/.test(password)) {
    return { valid: false, message: "Le mot de passe doit comporter au moins une lettre minuscule." };
  }
  if (!/\d/.test(password)) {
    return { valid: false, message: "Le mot de passe doit comporter au moins un chiffre." };
  }
  if (!PASSWORD_SPECIAL_CHARS_REGEX.test(password)) {
    return {
      valid: false,
      message: 'Le mot de passe doit comporter au moins un caractère spécial (!@#$%^&*(),.?":{}|<>).'
    };
  }
  return { valid: true };
}

function isValidHexColor(color: any): boolean {
  return typeof color === "string" && /^#([0-9A-Fa-f]{3}|[0-9A-Fa-f]{6})$/.test(color.trim());
}

const VALID_PATTERNS = ["solid", "racing-stripe", "dual-tone", "gradient"];

const DEFAULT_KAYAK_CUSTOMIZATION: KayakCustomization = {
  hullColor: "#00e5ff",
  bladeColor: "#00f0ff",
  pattern: "racing-stripe",
  glowColor: "#00f0ff",
};

const VALID_REGATTA_METRICS: RegattaMetricKey[] = [
  "chrono",
  "power",
  "spm",
  "speed",
  "pace",
  "position",
  "distToPrev",
  "distToLeader",
  "distToNext",
  "distRemaining",
  "distCovered",
  "force",
  "work",
  "avgSpeed",
  "avgPower",
  "avgPace",
  "heartRate",
  "calories",
  "none",
];

const DEFAULT_REGATTA_METRICS: RegattaMetricKey[] = [
  "position",
  "power",
  "pace",
  "distCovered",
  "distRemaining",
  "distToPrev",
];

const DEFAULT_REGATTA_PREFERENCES: RegattaPreferences = {
  zoomLevel: 1,
  selectedMetrics: [...DEFAULT_REGATTA_METRICS],
  myLaneMetrics: ["position", "distRemaining"],
  myLanePosition: "auto",
  myHeaderMetric: "distCovered",
  myNamePosition: "auto",
  opponentLaneMetrics: ["distRemaining", "pace"],
  opponentLanePosition: "auto",
  opponentHeaderMetric: "distCovered",
  opponentNamePosition: "auto",
  watermarkMetric: "chrono",
};

function sanitizeRegattaPreferences(prefs?: any): RegattaPreferences {
  const rawZoom = Number(prefs?.zoomLevel);
  const zoomLevel = Number.isFinite(rawZoom)
    ? Math.min(4, Math.max(1, Math.round(rawZoom * 2) / 2))
    : DEFAULT_REGATTA_PREFERENCES.zoomLevel;

  const validSet = new Set<string>(VALID_REGATTA_METRICS);
  const uniqueMetrics: RegattaMetricKey[] = [];

  if (Array.isArray(prefs?.selectedMetrics)) {
    for (const item of prefs.selectedMetrics) {
      const k = String(item || "").trim() as RegattaMetricKey;
      if (validSet.has(k) && k !== "none" && !uniqueMetrics.includes(k)) {
        uniqueMetrics.push(k);
      }
    }
  }

  if (uniqueMetrics.length === 0) {
    uniqueMetrics.push(...DEFAULT_REGATTA_METRICS);
  } else if (uniqueMetrics.length < 3) {
    for (const fallbackKey of DEFAULT_REGATTA_METRICS) {
      if (!uniqueMetrics.includes(fallbackKey)) {
        uniqueMetrics.push(fallbackKey);
      }
      if (uniqueMetrics.length >= 3) break;
    }
  }

  const sanitizeMetricPair = (pair: any, fallback: [RegattaMetricKey, RegattaMetricKey]): [RegattaMetricKey, RegattaMetricKey] => {
    if (!Array.isArray(pair) || pair.length < 2) return [...fallback];
    const k1 = String(pair[0] || "").trim() as RegattaMetricKey;
    const k2 = String(pair[1] || "").trim() as RegattaMetricKey;
    const validK1 = validSet.has(k1) ? k1 : fallback[0];
    const validK2 = validSet.has(k2) ? k2 : fallback[1];
    return [validK1, validK2];
  };

  const sanitizePosition = (pos: any): "auto" | "front" | "back" => {
    const s = String(pos || "").trim().toLowerCase();
    return (s === "front" || s === "back" || s === "auto") ? s : "auto";
  };

  const sanitizeNamePosition = (pos: any): "auto" | "above" | "below" | "front" | "back" | "none" => {
    const s = String(pos || "").trim().toLowerCase();
    return (s === "above" || s === "below" || s === "front" || s === "back" || s === "none" || s === "auto")
      ? (s as "auto" | "above" | "below" | "front" | "back" | "none")
      : "auto";
  };

  const sanitizeSingleMetric = (key: any, fallback: RegattaMetricKey): RegattaMetricKey => {
    const s = String(key || "").trim() as RegattaMetricKey;
    return validSet.has(s) ? s : fallback;
  };

  return {
    zoomLevel,
    selectedMetrics: uniqueMetrics,
    myLaneMetrics: sanitizeMetricPair(prefs?.myLaneMetrics, DEFAULT_REGATTA_PREFERENCES.myLaneMetrics || ["position", "distRemaining"]),
    myLanePosition: sanitizePosition(prefs?.myLanePosition),
    myHeaderMetric: sanitizeSingleMetric(prefs?.myHeaderMetric, DEFAULT_REGATTA_PREFERENCES.myHeaderMetric || "distCovered"),
    myNamePosition: sanitizeNamePosition(prefs?.myNamePosition),
    opponentLaneMetrics: sanitizeMetricPair(prefs?.opponentLaneMetrics, DEFAULT_REGATTA_PREFERENCES.opponentLaneMetrics || ["distRemaining", "pace"]),
    opponentLanePosition: sanitizePosition(prefs?.opponentLanePosition),
    opponentHeaderMetric: sanitizeSingleMetric(prefs?.opponentHeaderMetric, DEFAULT_REGATTA_PREFERENCES.opponentHeaderMetric || "distCovered"),
    opponentNamePosition: sanitizeNamePosition(prefs?.opponentNamePosition),
    watermarkMetric: sanitizeSingleMetric(prefs?.watermarkMetric, DEFAULT_REGATTA_PREFERENCES.watermarkMetric || "chrono"),
  };
}

/**
 * Sanitise l'objet utilisateur pour ne jamais exposer de données sensibles (mot de passe / sel / tokens).
 */
function sanitizeUser(user: any): Record<string, any> {
  const plain = typeof user.toJSON === "function" ? user.toJSON() : { ...user };
  delete plain.passwordHash;
  delete plain.passwordSalt;
  delete plain.resetPasswordToken;
  delete plain.resetPasswordExpires;
  const tier = (String(plain.currentLeague || plain.current_league || "BRONZE").toUpperCase()) as LeagueTier;
  const leagueInfo = WEEKLY_LEAGUES[tier] || getLeagueByPoints(plain.points || 0);
  plain.currentLeague = tier;
  plain.league = tier.toLowerCase();
  plain.leagueName = leagueInfo.name;
  plain.leagueBadge = leagueInfo.badge;
  plain.totalCareerPoints = plain.totalCareerPoints !== undefined ? Number(plain.totalCareerPoints) : (plain.total_career_points !== undefined ? Number(plain.total_career_points) : Number(plain.points || 0));
  plain.isResting = plain.isResting !== undefined ? Boolean(plain.isResting) : Boolean(plain.is_resting);
  plain.role = plain.role ? String(plain.role).toUpperCase() : (plain.isAdmin || plain.is_admin ? "ADMIN" : "USER");
  plain.isRevoked = plain.isRevoked !== undefined ? Boolean(plain.isRevoked) : Boolean(plain.is_revoked);
  plain.subscriptionTier = String(plain.subscriptionTier || plain.subscription_tier || "free").toLowerCase();
  plain.isAdmin = Boolean(plain.isAdmin || plain.is_admin || plain.role === "ADMIN");
  plain.isTester = Boolean(plain.isTester ?? plain.is_tester ?? false);
  plain.testModeEnabled = platformSettingsService.isTestModeEnabled();
  const isPaidTier = plain.subscriptionTier !== "free" && plain.subscriptionTier !== "none" && Boolean(plain.subscriptionTier);
  plain.isSubscriber = Boolean(plain.isAdmin || (isPaidTier && (plain.isSubscriber ?? true)));
  plain.regattaPreferences = sanitizeRegattaPreferences(plain.regattaPreferences);
  plain.duelPreferences = sanitizeDuelPreferences(plain.duelPreferences);
  plain.allowFriendRequests = plain.allowFriendRequests !== false && plain.allow_friend_requests !== false;
  plain.duelsWon = Number(plain.duelsWon || 0);
  plain.duelsLost = Number(plain.duelsLost || 0);
  plain.duelsDrawn = Number(plain.duelsDrawn || 0);
  plain.duelPoints = Number(plain.duelPoints || 0);
  plain.referredBy = plain.referredBy ?? null;
  plain.language = plain.language ? String(plain.language).toLowerCase().trim() : "en";
  plain.promoCodeUsed = plain.promoCodeUsed ?? plain.promo_code_used ?? null;
  plain.trialTier = plain.trialTier ?? plain.trial_tier ?? null;
  plain.trialStartedAt = plain.trialStartedAt ?? plain.trial_started_at ?? null;
  plain.trialExpiresAt = plain.trialExpiresAt ?? plain.trial_expires_at ?? null;
  plain.isTrialActive = promoTrialService.isTrialActive(plain);
  return plain;
}

/**
 * Migre les activités et courses réalisées sous un identifiant invité temporaire vers un compte permanent.
 */
export const migrateGuestActivities = async (guestUserId?: string, targetUserId?: string): Promise<number> => {
  if (!guestUserId || !targetUserId) return 0;
  const cleanGuestId = String(guestUserId).trim();
  const cleanTargetId = String(targetUserId).trim();
  if (!cleanGuestId || !cleanTargetId || cleanGuestId === cleanTargetId) return 0;

  let totalUpdated = 0;
  try {
    const [affectedCount] = await Activities.update(
      { userId: cleanTargetId },
      { where: { userId: cleanGuestId } }
    );
    totalUpdated += affectedCount || 0;
    if (totalUpdated > 0) {
      const userActivities = await Activities.findAll({ where: { userId: cleanTargetId } });
      const totalRaces = userActivities.length;
      const totalWins = userActivities.filter((a: any) => a.finalRank === 1).length;
      const podiums = userActivities.filter((a: any) => a.finalRank && a.finalRank <= 3).length;
      await userStore.updateUser(cleanTargetId, {
        totalRaces,
        totalWins,
        podiums,
      });
    }
  } catch (err) {
    console.warn("[migrateGuestActivities] Erreur migration activités DB:", err);
  }

  for (const act of (userStore as any).inMemoryActivities || []) {
    if (act && act.userId === cleanGuestId) {
      act.userId = cleanTargetId;
      totalUpdated++;
    }
  }
  return totalUpdated;
};

/**
 * POST /api/user/register
 * Inscription d'un nouvel abonné ayant le droit de créer des salons privés.
 * Données requises : Nom, prenom, année naissance, sexe, pays, login, email, mot de passe.
 * Le login est unique et sert à confirmer l'inscription via l'application Garmin.
 */
export const registerUser = async (req: Request, res: Response): Promise<void> => {
  try {
    const {
      nom,
      lastName,
      prenom,
      firstName,
      anneeNaissance,
      birthYear,
      sexe,
      gender,
      pays,
      country,
      login,
      email,
      password,
      watchUserId,
      guestPairingToken,
      guestToken,
      kayakCustomization,
      regattaPreferences,
      duelPreferences,
      acceptsDuels,
      availableWindows,
      refusedDays,
      isAbsent,
      duelTimezone,
      duelInviteToken,
      inviteToken,
      referredBy,
      promoCode,
      promo_code,
      welcomeCode,
      codePromo,
      website_url,
      bot_trap,
    } = req.body || {};

    // 0. Protection Anti-Robots (Honeypot)
    const honeyField = website_url || bot_trap;
    if (honeyField && String(honeyField).trim() !== "") {
      // Simulation d'un succès immédiat sans écriture en base de données
      res.status(200).json({
        success: true,
        message: "Compte abonné créé avec succès.",
      });
      return;
    }

    const cleanLastName = String(lastName || nom || "").trim();
    const cleanFirstName = String(firstName || prenom || "").trim();
    const cleanLogin = String(login || "").trim();
    const cleanEmail = String(email || "").trim().toLowerCase();
    const cleanPassword = String(password || "").trim();
    const cleanGender = String(gender || sexe || "").trim();
    const cleanCountry = String(country || pays || "").trim();
    const rawBirthYear = Number(birthYear || anneeNaissance);

    if (!cleanLogin) {
      res.status(400).json({ success: false, message: "Le login est obligatoire." });
      return;
    }
    if (!/^[a-zA-Z0-9_-]{3,32}$/.test(cleanLogin)) {
      res.status(400).json({
        success: false,
        message: "Le login doit comporter entre 3 et 32 caractères alphanumériques (tirets et soulignés autorisés)."
      });
      return;
    }
    const pwdCheck = validateStrongPassword(cleanPassword);
    if (!pwdCheck.valid) {
      res.status(400).json({ success: false, message: pwdCheck.message });
      return;
    }
    if (!cleanEmail || !cleanEmail.includes("@")) {
      res.status(400).json({ success: false, message: "Une adresse email valide est obligatoire." });
      return;
    }
    if (!cleanLastName || !cleanFirstName) {
      res.status(400).json({ success: false, message: "Le nom et le prénom sont obligatoires." });
      return;
    }
    if (!Number.isInteger(rawBirthYear) || rawBirthYear < 1900 || rawBirthYear > new Date().getFullYear()) {
      res.status(400).json({ success: false, message: "L'année de naissance doit être valide." });
      return;
    }
    if (!cleanGender) {
      res.status(400).json({ success: false, message: "Le sexe est obligatoire." });
      return;
    }
    if (!cleanCountry) {
      res.status(400).json({ success: false, message: "Le pays est obligatoire." });
      return;
    }

    const rawPromoCode = promoCode ?? promo_code ?? welcomeCode ?? codePromo;
    const promoResolution = promoTrialService.resolvePromoCodeForRegistration(rawPromoCode);
    if (promoResolution.error) {
      res.status(400).json({ success: false, message: promoResolution.error });
      return;
    }

    // Vérifier l'unicité stricte du login (sur login et id uniquement, jamais sur un watchUserId hérité d'un autre compte)
    const existingLogin = await userStore.findUserByLoginOrId(cleanLogin);
    if (existingLogin) {
      if (isEmmaAdminUser(cleanLogin)) {
        // EmmaRacer est l'admin en dur : permet de configurer ou réclamer ses identifiants
        const { hash, salt } = hashPassword(cleanPassword);
        const updated = await userStore.updateUser(existingLogin.id, {
          name: `${cleanFirstName} ${cleanLastName}`.trim() || cleanLogin,
          email: cleanEmail,
          lastName: cleanLastName,
          nom: cleanLastName,
          firstName: cleanFirstName,
          prenom: cleanFirstName,
          birthYear: rawBirthYear,
          anneeNaissance: rawBirthYear,
          gender: cleanGender,
          sexe: cleanGender,
          country: cleanCountry,
          pays: cleanCountry,
          passwordHash: hash,
          passwordSalt: salt,
          isAdmin: true,
          isSubscriber: true,
          isConfirmed: true,
        });
        res.status(201).json({
          success: true,
          message: "Compte administratrice EmmaRacer configuré avec succès.",
          user: sanitizeUser(updated || existingLogin),
        });
        return;
      }

      res.status(409).json({ success: false, message: "Ce login est déjà utilisé. Veuillez en choisir un autre." });
      return;
    }

    // Vérifier l'unicité de l'email
    const existingEmail = await userStore.findUserByEmail(cleanEmail);
    if (existingEmail) {
      res.status(409).json({ success: false, message: "Cette adresse email est déjà associée à un compte." });
      return;
    }

    // Hachage sécurisé du mot de passe
    const { hash, salt } = hashPassword(cleanPassword);

    // EmmaRacer est administratrice en dur
    const isEmmaAdmin = isEmmaAdminUser(cleanLogin, `${cleanFirstName} ${cleanLastName}`);

    let initialKayak: KayakCustomization = DEFAULT_KAYAK_CUSTOMIZATION;
    if (kayakCustomization && typeof kayakCustomization === "object") {
      const { hullColor, bladeColor, pattern, glowColor } = kayakCustomization;
      if (
        isValidHexColor(hullColor) &&
        isValidHexColor(bladeColor) &&
        isValidHexColor(glowColor) &&
        VALID_PATTERNS.includes(pattern)
      ) {
        initialKayak = {
          hullColor: hullColor.trim(),
          bladeColor: bladeColor.trim(),
          pattern,
          glowColor: glowColor.trim(),
        };
      }
    }

    // Détection de la langue préférée de l'utilisateur (repli strict par défaut en anglais)
    const rawLang = String(req.body?.language || req.body?.lang || "").toLowerCase().trim();
    const acceptLang = String(req.headers["accept-language"] || "").toLowerCase();
    const explicitLang = parseExplicitEmailLang(rawLang);
    const acceptExplicitLang = parseExplicitEmailLang(acceptLang);
    let userLanguage = "en";
    if (explicitLang) {
      userLanguage = explicitLang;
    } else if (isFrenchCountryName(cleanCountry)) {
      userLanguage = "fr";
    } else if (acceptExplicitLang) {
      userLanguage = acceptExplicitLang;
    }

    const resolvedDuelPreferences = sanitizeDuelPreferences(
      duelPreferences || {
        acceptsDuels,
        isAbsent,
        refusedDays,
        availableWindows,
        timezone: duelTimezone,
      }
    );

    const rawDuelInviteToken = String(duelInviteToken || inviteToken || "").trim();
    const pendingGuestChallenges = await duelService.findPendingGuestChallenges(
      cleanEmail,
      rawDuelInviteToken || undefined
    );
    const explicitReferredBy = referredBy ? String(referredBy).trim().slice(0, 64) : null;
    let resolvedReferredBy: string | null = null;
    if (explicitReferredBy) {
      const explicitReferrer = await userStore.findUser(explicitReferredBy);
      if (explicitReferrer) {
        resolvedReferredBy = explicitReferrer.id.slice(0, 64);
      }
    }
    if (!resolvedReferredBy && pendingGuestChallenges.length > 0) {
      const challengeReferrerId = String(pendingGuestChallenges[0].challengerUserId || "").trim().slice(0, 64);
      if (challengeReferrerId) {
        const challengeReferrer = await userStore.findUser(challengeReferrerId);
        if (challengeReferrer) {
          resolvedReferredBy = challengeReferrer.id.slice(0, 64);
        }
      }
    }

    const cleanWatchUserId = watchUserId ? String(watchUserId).trim() : "";
    const watchIdOwner = cleanWatchUserId ? await userStore.findUserByLoginOrId(cleanWatchUserId) : null;
    const safeInitialWatchUserId =
      cleanWatchUserId && (!watchIdOwner || watchIdOwner.login?.toLowerCase() === cleanLogin.toLowerCase())
        ? cleanWatchUserId
        : undefined;

    const requestPlatform = detectRequestPlatform(req);
    const nowDate = new Date();
    const newUser = await userStore.createUser({
      id: cleanLogin,
      name: `${cleanFirstName} ${cleanLastName}`.trim() || cleanLogin,
      login: cleanLogin,
      email: cleanEmail,
      lastName: cleanLastName,
      nom: cleanLastName,
      firstName: cleanFirstName,
      prenom: cleanFirstName,
      birthYear: rawBirthYear,
      anneeNaissance: rawBirthYear,
      gender: cleanGender,
      sexe: cleanGender,
      country: cleanCountry,
      pays: cleanCountry,
      language: userLanguage,
      passwordHash: hash,
      passwordSalt: salt,
      isSubscriber: isEmmaAdmin || Boolean(promoResolution.applied),
      subscriptionTier: isEmmaAdmin ? "premium" : (promoResolution.applied && promoResolution.tier ? promoResolution.tier : "free"),
      subscriptionStatus: isEmmaAdmin ? "active" : (promoResolution.applied ? "trial" : "none"),
      promoCodeUsed: promoResolution.applied ? promoResolution.code : null,
      trialTier: promoResolution.applied ? promoResolution.tier : null,
      trialStartedAt: promoResolution.applied ? new Date() : null,
      trialExpiresAt: promoResolution.applied ? promoResolution.trialExpiresAt : null,
      isConfirmed: true,
      watchUserId: safeInitialWatchUserId,
      isAdmin: isEmmaAdmin,
      totalRaces: 0,
      totalWins: 0,
      podiums: 0,
      points: 0,
      bestRank: 0,
      lastRank: 0,
      duelsWon: 0,
      duelsLost: 0,
      duelsDrawn: 0,
      duelPoints: 0,
      referredBy: resolvedReferredBy,
      registrationPlatform: requestPlatform,
      lastLoginPlatform: requestPlatform,
      lastMobileSeenAt: requestPlatform === "mobile" ? nowDate : null,
      kayakCustomization: initialKayak,
      regattaPreferences: sanitizeRegattaPreferences(regattaPreferences),
      duelPreferences: resolvedDuelPreferences,
    });

    if (pendingGuestChallenges.length > 0) {
      await duelService.linkGuestToRegisteredUser(newUser, rawDuelInviteToken || undefined);
    }

    // Nettoyer toute collision watchUserId éventuelle sur d'autres comptes portant ce nouveau login
    userStore.sanitizeCollidingWatchUserIds().catch(() => {});

    // Migration automatique de l'appairage invité vers le nouveau compte abonné (uniquement depuis une session réellement invitée)
    const rawGuestId = req.body?.guestUserId ? String(req.body.guestUserId).trim() : "";
    const existingGuestAccount = rawGuestId ? await userStore.findUserByLoginOrId(rawGuestId) : null;
    const isGuestIdActuallyRegisteredAccount = Boolean(
      existingGuestAccount &&
      existingGuestAccount.id !== newUser.id &&
      userStore.isRegisteredAccount(existingGuestAccount)
    );
    const safeGuestUserId = !isGuestIdActuallyRegisteredAccount ? rawGuestId : "";

    const tokenToMigrate = guestPairingToken || guestToken || req.body?.deviceToken || safeGuestUserId;
    let migratedPairing = false;
    if (tokenToMigrate) {
      try {
        migratedPairing = await pairingService.transferPairingTokenToUser(String(tokenToMigrate), newUser.login || newUser.id);
      } catch (migErr) {
        console.warn("[Register] Erreur migration appairage invité vers utilisateur:", migErr);
      }
    }
    if (safeGuestUserId && safeGuestUserId !== tokenToMigrate) {
      try {
        await pairingService.transferPairingTokenToUser(String(safeGuestUserId), newUser.login || newUser.id);
      } catch {}
    }

    // Migration automatique des activités et courses réalisées en tant qu'invité
    const candidateGuestId = safeGuestUserId || (!isGuestIdActuallyRegisteredAccount ? String(tokenToMigrate || "") : "");
    if (candidateGuestId && candidateGuestId !== newUser.id) {
      const candidateOwner = await userStore.findUserByLoginOrId(candidateGuestId);
      const isOtherRegistered = Boolean(
        candidateOwner &&
        candidateOwner.id !== newUser.id &&
        userStore.isRegisteredAccount(candidateOwner)
      );
      if (!isOtherRegistered) {
        try {
          await migrateGuestActivities(String(candidateGuestId), newUser.id);
        } catch (actErr) {
          console.warn("[Register] Erreur migration activités invité:", actErr);
        }
      }
    }

    // Envoi du courriel de bienvenue (de manière asynchrone sans bloquer la réponse HTTP)
    if (cleanEmail) {
      emailService
        .sendWelcomeEmail(
          cleanEmail,
          `${cleanFirstName} ${cleanLastName}`.trim(),
          cleanLogin,
          userLanguage,
          resolveUserTargetPlatform(newUser)
        )
        .catch((mailErr) => {
          console.warn("[Register] Erreur non bloquante envoi email bienvenue:", mailErr);
        });
    }

    const sanitized = sanitizeUser(newUser);
    if (migratedPairing) {
      sanitized.isGarminPaired = true;
    }

    const effectiveRole = String(sanitized.role || "USER").toUpperCase();
    sanitized.role = effectiveRole;

    const token = JwtService.sign({
      userId: newUser.id,
      login: newUser.login,
      email: newUser.email,
      role: effectiveRole,
      isRevoked: Boolean(newUser.isRevoked),
    });

    res.status(201).json({
      success: true,
      message: "Compte abonné créé avec succès.",
      user: sanitized,
      token,
      isGarminPaired: Boolean(sanitized.isGarminPaired),
    });
  } catch (err: unknown) {
    const message = err instanceof Error ? err.message : String(err);
    res.status(500).json({ success: false, message: "Erreur lors de l'inscription: " + message });
  }
};

/**
 * POST /api/user/login
 * Connexion sécurisée avec login et mot de passe.
 */
export const loginUser = async (req: Request, res: Response): Promise<void> => {
  try {
    const { login, password, watchUserId, deviceToken, guestPairingToken, guestUserId } = req.body || {};

    const cleanLogin = String(login || "").trim();
    const cleanPassword = String(password || "").trim();

    if (!cleanLogin || !cleanPassword) {
      res.status(400).json({ success: false, message: "Le login et le mot de passe sont obligatoires." });
      return;
    }

    // Recherche stricte par login/id (jamais par watchUserId) ou par email
    let user = await userStore.findUserByLoginOrId(cleanLogin);
    if (!user && cleanLogin.includes("@")) {
      user = await userStore.findUserByEmail(cleanLogin);
    }

    if (!user) {
      res.status(401).json({ success: false, message: "Identifiants invalides." });
      return;
    }

    // Blocage immédiat des utilisateurs révoqués
    const isRevoked = Boolean(user.isRevoked || user.is_revoked);
    if (isRevoked) {
      res.status(403).json({
        success: false,
        error: "Forbidden",
        message: "Compte révoqué. Accès interdit.",
      });
      return;
    }

    const storedHash = user.passwordHash;
    const storedSalt = user.passwordSalt;

    if (!storedHash || !storedSalt) {
      res.status(401).json({
        success: false,
        message: "Ce compte n'a pas de mot de passe configuré. Veuillez créer un compte abonné."
      });
      return;
    }

    const isValid = verifyPassword(cleanPassword, storedHash, storedSalt);
    if (!isValid) {
      res.status(401).json({ success: false, message: "Identifiants invalides." });
      return;
    }

    // Vérifier le statut EmmaRacer admin en dur
    const userLogin = user.login || user.id;
    const userName = user.name || "";
    const isEmma = isEmmaAdminUser(userLogin, userName);

    if (isEmma && (!user.isAdmin || !user.isSubscriber)) {
      user = (await userStore.updateUser(user.id, { isAdmin: true, isSubscriber: true })) || user;
    }

    user = (await promoTrialService.ensureTrialFreshness(user)) || user;

    const loginPlatform = detectRequestPlatform(req);
    const platformUpdate: Record<string, any> = {
      lastLoginPlatform: loginPlatform,
    };
    if (loginPlatform === "mobile") {
      platformUpdate.lastMobileSeenAt = new Date();
    }
    user = (await userStore.updateUser(user.id, platformUpdate)) || user;

    if (watchUserId && !user.watchUserId) {
      const cleanWatchId = String(watchUserId).trim();
      const watchIdOwner = cleanWatchId ? await userStore.findUserByLoginOrId(cleanWatchId) : null;
      const collidesWithOther = Boolean(
        watchIdOwner &&
        watchIdOwner.id !== user.id &&
        (watchIdOwner.login || "").toLowerCase() !== (user.login || "").toLowerCase()
      );
      if (cleanWatchId && !collidesWithOther) {
        user = (await userStore.updateUser(user.id, { watchUserId: cleanWatchId })) || user;
      }
    }

    // Si une montre était déjà appairée dans le navigateur en session INVITÉ uniquement, la rattacher au compte
    // (Ne jamais transférer la montre ni l'historique d'un autre compte utilisateur enregistré !)
    const canonicalAccountUserId = user.login || user.id;
    const rawGuestUserId = guestUserId ? String(guestUserId).trim() : "";
    const guestOwner = rawGuestUserId ? await userStore.findUserByLoginOrId(rawGuestUserId) : null;
    const isSwitchingFromRegisteredAccount = Boolean(
      guestOwner &&
      guestOwner.id !== user.id &&
      (guestOwner.login || "").toLowerCase() !== canonicalAccountUserId.toLowerCase() &&
      userStore.isRegisteredAccount(guestOwner)
    );
    const safeGuestUserId = !isSwitchingFromRegisteredAccount ? rawGuestUserId : "";

    if (!isSwitchingFromRegisteredAccount) {
      for (const candidateTokenOrId of [deviceToken, guestPairingToken, safeGuestUserId, watchUserId]) {
        if (
          candidateTokenOrId &&
          String(candidateTokenOrId).trim() &&
          String(candidateTokenOrId).trim() !== canonicalAccountUserId
        ) {
          try {
            await pairingService.transferPairingTokenToUser(String(candidateTokenOrId).trim(), canonicalAccountUserId);
          } catch {}
        }
      }

      if (safeGuestUserId && safeGuestUserId !== canonicalAccountUserId) {
        try {
          await migrateGuestActivities(safeGuestUserId, canonicalAccountUserId);
        } catch {}
      }
    }

    // Résolution du statut d'appairage Garmin associé de façon centrale au compte utilisateur
    let isGarminPaired = false;
    let pairedDevice: { deviceId?: string; deviceToken?: string } | null = null;
    try {
      const pairingStatus = await pairingService.getPairingStatus({ userId: user.id });
      if (pairingStatus && pairingStatus.paired) {
        isGarminPaired = true;
        pairedDevice = {
          deviceId: pairingStatus.deviceId,
          deviceToken: pairingStatus.deviceToken,
        };
      } else if (user.login && user.login !== user.id) {
        const pairingByLogin = await pairingService.getPairingStatus({ userId: user.login });
        if (pairingByLogin && pairingByLogin.paired) {
          isGarminPaired = true;
          pairedDevice = {
            deviceId: pairingByLogin.deviceId,
            deviceToken: pairingByLogin.deviceToken,
          };
        }
      }
    } catch {
      // Tolérance
    }

    const sanitized = sanitizeUser(user);
    sanitized.isGarminPaired = isGarminPaired;
    if (pairedDevice) sanitized.pairedDevice = pairedDevice;

    const effectiveRole = String(sanitized.role || "USER").toUpperCase();
    sanitized.role = effectiveRole;

    const token = JwtService.sign({
      userId: String(user.id),
      login: user.login || user.id,
      email: user.email,
      role: effectiveRole,
      isRevoked: false,
    });

    res.status(200).json({
      success: true,
      message: "Connexion réussie.",
      token,
      role: effectiveRole,
      user: sanitized,
      isGarminPaired,
      pairedDevice,
      isSubscriber: Boolean(sanitized.isSubscriber),
      isAdmin: Boolean(sanitized.isAdmin),
      isTester: Boolean(sanitized.isTester),
      testModeEnabled: Boolean(sanitized.testModeEnabled),
      subscriptionTier: sanitized.subscriptionTier,
    });
  } catch (err: unknown) {
    const message = err instanceof Error ? err.message : String(err);
    res.status(500).json({ success: false, message: "Erreur lors de la connexion: " + message });
  }
};

/**
 * POST /api/user/forgot-password
 * Prépare la procédure de réinitialisation du mot de passe (envoi d'un courriel avec jeton).
 */
export const forgotPassword = async (req: Request, res: Response): Promise<void> => {
  try {
    const { emailOrLogin } = req.body || {};
    const cleanInput = String(emailOrLogin || "").trim();

    if (!cleanInput) {
      res.status(400).json({ success: false, message: "Email ou login requis." });
      return;
    }

    let user = await userStore.findUserByLoginOrId(cleanInput);
    if (!user && cleanInput.includes("@")) {
      user = await userStore.findUserByEmail(cleanInput);
    }

    if (!user) {
      // Pour éviter l'énumération des utilisateurs, on renvoie un message rassurant sans divulguer l'existence
      res.status(200).json({
        success: true,
        message: "Si un compte correspond à cette saisie, un courriel de réinitialisation avec un lien sécurisé a été envoyé.",
      });
      return;
    }

    // Génération d'un jeton cryptographique aléatoire de 64 caractères (32 octets hexadécimaux)
    const resetToken = generateSecureToken(32);
    // Expiration définie à exactement 1 heure (3 600 000 ms)
    const expires = new Date(Date.now() + 3600000);

    await userStore.updateUser(user.id, {
      resetPasswordToken: resetToken,
      resetPasswordExpires: expires,
    });

    if (user.email) {
      const explicitReqLang = parseExplicitEmailLang(String(req.body?.language || req.body?.lang || ""));
      const acceptHeader = String(req.headers["accept-language"] || "");
      const countryFallback = isFrenchCountryName(String(user.country || user.pays || "")) ? "fr" : null;
      const userLang =
        explicitReqLang ||
        parseExplicitEmailLang(user.language) ||
        countryFallback ||
        parseExplicitEmailLang(acceptHeader) ||
        "en";
      const requestPlatform = detectRequestPlatform(req);
      const targetPlatform =
        requestPlatform === "mobile" ? "mobile" : resolveUserTargetPlatform(user);
      await emailService.sendPasswordResetEmail(
        user.email,
        user.login || user.id,
        resetToken,
        userLang,
        targetPlatform
      );
    }

    res.status(200).json({
      success: true,
      message: "Si un compte correspond à cette saisie, un courriel de réinitialisation avec un lien sécurisé a été envoyé.",
      token: process.env.NODE_ENV === "test" || !process.env.NODE_ENV ? resetToken : undefined,
    });
  } catch (err: unknown) {
    const message = err instanceof Error ? err.message : String(err);
    res.status(500).json({ success: false, message: "Erreur réinitialisation: " + message });
  }
};

/**
 * POST /api/user/reset-password
 * Réinitialisation du mot de passe à l'aide du jeton reçu.
 */
export const resetPassword = async (req: Request, res: Response): Promise<void> => {
  try {
    const { token, newPassword } = req.body || {};

    const cleanToken = String(token || "").trim();
    const cleanNewPassword = String(newPassword || "").trim();

    if (!cleanToken) {
      res.status(400).json({
        success: false,
        message: "Le jeton de réinitialisation est obligatoire."
      });
      return;
    }

    const pwdCheck = validateStrongPassword(cleanNewPassword);
    if (!pwdCheck.valid) {
      res.status(400).json({
        success: false,
        message: pwdCheck.message
      });
      return;
    }

    // Recherche sécurisée et directe de l'utilisateur ayant ce jeton valide non expiré
    const targetUser = await userStore.findUserByResetToken(cleanToken);

    if (!targetUser) {
      res.status(400).json({
        success: false,
        message: "Ce lien de réinitialisation est invalide ou a expiré."
      });
      return;
    }

    const { hash, salt } = hashPassword(cleanNewPassword);

    await userStore.updateUser(targetUser.id, {
      passwordHash: hash,
      passwordSalt: salt,
      resetPasswordToken: undefined,
      resetPasswordExpires: undefined,
    });

    res.status(200).json({
      success: true,
      message: "Votre mot de passe a été mis à jour avec succès. Vous pouvez maintenant vous connecter.",
    });
  } catch (err: unknown) {
    const message = err instanceof Error ? err.message : String(err);
    res.status(500).json({ success: false, message: "Erreur mise à jour mot de passe: " + message });
  }
};

/**
 * PUT /api/user/password
 * Permet à un utilisateur connecté de modifier son mot de passe en fournissant son mot de passe actuel.
 */
export const changePassword = async (req: Request, res: Response): Promise<void> => {
  try {
    const userId = String(
      (req as any).user?.userId ||
        (req as any).user?.id ||
        (req as any).user?.login ||
        ""
    ).trim();

    if (!userId) {
      res.status(401).json({ success: false, message: "Authentification requise." });
      return;
    }

    const { currentPassword, newPassword } = req.body || {};
    const cleanCurrent = String(currentPassword || "").trim();
    const cleanNew = String(newPassword || "").trim();

    if (!cleanCurrent || !cleanNew) {
      res.status(400).json({
        success: false,
        message: "Le mot de passe actuel et le nouveau mot de passe sont requis.",
      });
      return;
    }

    const user = await userStore.findUser(userId);
    if (!user) {
      res.status(404).json({ success: false, message: "Utilisateur non trouvé." });
      return;
    }

    const storedHash = user.passwordHash;
    const storedSalt = user.passwordSalt;

    if (!storedHash || !storedSalt) {
      res.status(400).json({
        success: false,
        message: "Ce compte n'a pas de mot de passe configuré.",
      });
      return;
    }

    const isCurrentValid = verifyPassword(cleanCurrent, storedHash, storedSalt);
    if (!isCurrentValid) {
      res.status(401).json({
        success: false,
        message: "Le mot de passe actuel est incorrect.",
      });
      return;
    }

    const pwdCheck = validateStrongPassword(cleanNew);
    if (!pwdCheck.valid) {
      res.status(400).json({
        success: false,
        message: pwdCheck.message,
      });
      return;
    }

    if (cleanCurrent === cleanNew) {
      res.status(400).json({
        success: false,
        message: "Le nouveau mot de passe doit être différent du mot de passe actuel.",
      });
      return;
    }

    const { hash, salt } = hashPassword(cleanNew);
    await userStore.updateUser(user.id, {
      passwordHash: hash,
      passwordSalt: salt,
      resetPasswordToken: undefined,
      resetPasswordExpires: undefined,
    });

    res.status(200).json({
      success: true,
      message: "Votre mot de passe a été modifié avec succès.",
    });
  } catch (err: unknown) {
    const message = err instanceof Error ? err.message : String(err);
    res.status(500).json({ success: false, message: "Erreur modification mot de passe: " + message });
  }
};

/**
 * GET /api/user/account/:identifier
 * Retourne le compte complet d'un abonné (sans données de hachage).
 */
export const getUserAccount = async (req: Request, res: Response): Promise<void> => {
  try {
    await ensureCurrentWeek();
    const { identifier } = req.params;
    const user = await userStore.findUser(identifier);

    if (!user) {
      res.status(404).json({ success: false, message: "Compte introuvable." });
      return;
    }

    const freshUser = (await promoTrialService.ensureTrialFreshness(user)) || user;
    const sanitized = sanitizeUser(freshUser);
    try {
      const pairingStatus = await pairingService.getPairingStatus({ userId: user.id });
      if (pairingStatus && pairingStatus.paired) {
        sanitized.isGarminPaired = true;
        sanitized.pairedDevice = {
          deviceId: pairingStatus.deviceId,
          deviceToken: pairingStatus.deviceToken,
        };
      } else if (user.login && user.login !== user.id) {
        const pairingByLogin = await pairingService.getPairingStatus({ userId: user.login });
        if (pairingByLogin && pairingByLogin.paired) {
          sanitized.isGarminPaired = true;
          sanitized.pairedDevice = {
            deviceId: pairingByLogin.deviceId,
            deviceToken: pairingByLogin.deviceToken,
          };
        }
      }
    } catch {}

    res.status(200).json({
      success: true,
      account: sanitized,
    });
  } catch (err: unknown) {
    const message = err instanceof Error ? err.message : String(err);
    res.status(500).json({ success: false, message: "Erreur compte: " + message });
  }
};

/**
 * GET /api/user/profile/:userId
 * Retourne uniquement les classements et stats de courses, et les droits d'accès
 */
export const getUserProfile = async (req: Request, res: Response): Promise<void> => {
  try {
    await ensureCurrentWeek();
    const { userId } = req.params;
    let user = await userStore.findUser(userId);

    const uName = user ? user.name : "";
    const isEmmaAdmin = isEmmaAdminUser(userId, uName);
    const isGuest = !userId || userId === "anonymous" || userId.startsWith("guest_") || userId.startsWith("usr_");

    if (!user) {
      if (isGuest && !isEmmaAdmin) {
        // Profil invité 100% virtuel en RAM (ne crée JAMAIS de ligne dans la table SQL Users)
        user = {
          id: userId,
          name: `Racer_${userId.slice(-4)}`,
          login: userId,
          totalRaces: 0,
          totalWins: 0,
          podiums: 0,
          points: 0,
          bestRank: 0,
          lastRank: 0,
          isAdmin: false,
          isSubscriber: false,
          createdAt: new Date(),
          updatedAt: new Date(),
        } as StoredUser;
        userStore.cacheUser(user);
      } else {
        user = await userStore.createUser({
          id: userId,
          name: `Racer_${userId.slice(-4)}`,
          login: userId,
          totalRaces: 0,
          totalWins: 0,
          podiums: 0,
          points: 0,
          bestRank: 0,
          lastRank: 0,
          isAdmin: isEmmaAdmin,
          isSubscriber: isEmmaAdmin,
        });
      }
    } else if (isEmmaAdmin && (!user.isAdmin || !user.isSubscriber)) {
      user = (await userStore.updateUser(user.id, { isAdmin: true, isSubscriber: true })) || user;
    }

    if (!user) {
      res.status(404).json({ message: "Utilisateur introuvable" });
      return;
    }

    let pastActivities: any[] = [];
    try {
      const historyResult = await getUserParticipatedActivities(user.id || userId);
      pastActivities = historyResult.activities.map((act) => ({
        activityId: getActField(act, "activityId"),
        targetDistance: Number(getActField(act, "targetDistance")) || 0,
        netDistance: Number(getActField(act, "netDistance")) || 0,
        elapsedTime: Number(getActField(act, "elapsedTime")) || 0,
        status: String(getActField(act, "status") || "finished"),
        finalRank: getActField(act, "finalRank"),
        createdAt: getActField(act, "createdAt"),
      }));
    } catch {
      // Tolérance test / DB
    }

    const allUsers = await userStore.getAllUsersForLeaderboard();
    const generalRank = allUsers.findIndex((u) => u.id === userId || u.login === userId) + 1;

    // Résolution du statut d'appairage Garmin pour le profil
    let isGarminPaired = false;
    let pairedDevice: { deviceId?: string; deviceToken?: string } | null = null;
    try {
      const pairingStatus = await pairingService.getPairingStatus({ userId: user.id });
      if (pairingStatus && pairingStatus.paired) {
        isGarminPaired = true;
        pairedDevice = {
          deviceId: pairingStatus.deviceId,
          deviceToken: pairingStatus.deviceToken,
        };
      } else if (user.login && user.login !== user.id) {
        const pairingByLogin = await pairingService.getPairingStatus({ userId: user.login });
        if (pairingByLogin && pairingByLogin.paired) {
          isGarminPaired = true;
          pairedDevice = {
            deviceId: pairingByLogin.deviceId,
            deviceToken: pairingByLogin.deviceToken,
          };
        }
      }
    } catch {
      // Tolérance
    }

    const sanitized = sanitizeUser(user);
    sanitized.isGarminPaired = isGarminPaired;
    if (pairedDevice) sanitized.pairedDevice = pairedDevice;

    res.status(200).json({
      user: sanitized,
      isGarminPaired,
      pairedDevice,
      generalRank: generalRank > 0 ? generalRank : 1,
      totalPlayers: allUsers.length,
      history: pastActivities,
    });
  } catch (err: unknown) {
    const message = err instanceof Error ? err.message : String(err);
    res.status(500).json({ message: "Erreur profil: " + message });
  }
};

/**
 * GET /api/user/leaderboard
 * Retourne le classement général des joueurs basé sur les points accumulés.
 */
export const getGeneralLeaderboard = async (req: Request, res: Response): Promise<void> => {
  try {
    const { country, gender, ageCategory, category, league, age, minAge, maxAge, sortBy } = req.query;
    const currentYear = new Date().getFullYear();
    let all = await userStore.getAllUsersForLeaderboard();
    all = all.filter(
      (u) =>
        (u.totalRaces && u.totalRaces > 0) ||
        (u.points && u.points > 0) ||
        (u.totalWins && u.totalWins > 0) ||
        (u.duelsWon && u.duelsWon > 0) ||
        (u.duelsLost && u.duelsLost > 0) ||
        (u.duelsDrawn && u.duelsDrawn > 0)
    );

    if (league && typeof league === "string" && league.trim().toLowerCase() !== "all") {
      const targetLeague = league.trim().toUpperCase();
      all = all.filter((u) => String(u.currentLeague || u.league || "BRONZE").toUpperCase() === targetLeague);
    }

    if (country && typeof country === "string" && country.trim().toLowerCase() !== "all") {
      const targetCountry = country.trim().toLowerCase();
      all = all.filter((u) => (u.country || u.pays || "").toLowerCase() === targetCountry);
    }

    if (gender && typeof gender === "string" && gender.trim().toLowerCase() !== "all") {
      const targetGender = gender.trim().toLowerCase();
      all = all.filter((u) => {
        const g = (u.gender || u.sexe || "").toLowerCase();
        if (targetGender === "m" || targetGender === "homme") return g === "m" || g === "homme";
        if (targetGender === "f" || targetGender === "femme") return g === "f" || g === "femme";
        return g === targetGender;
      });
    }

    const effectiveAgeCat = (category || ageCategory) as string | undefined;
    if (effectiveAgeCat && typeof effectiveAgeCat === "string" && effectiveAgeCat.trim().toLowerCase() !== "all") {
      const cat = effectiveAgeCat.trim().toUpperCase();
      all = all.filter((u) => {
        const birth = u.birthYear || u.anneeNaissance;
        if (!birth || !Number.isFinite(birth)) return false;
        const playerAge = currentYear - birth;
        if (cat === "U19" || cat === "-19") return playerAge < 19;
        if (cat === "19-29" || cat === "SENIOR") return playerAge >= 19 && playerAge <= 29;
        if (cat === "30-39" || cat === "MASTER_A") return playerAge >= 30 && playerAge <= 39;
        if (cat === "40-49" || cat === "MASTER_B") return playerAge >= 40 && playerAge <= 49;
        if (cat === "50-59" || cat === "MASTER_C") return playerAge >= 50 && playerAge <= 59;
        if (cat === "60+" || cat === "MASTER_D") return playerAge >= 60;
        return true;
      });
    }

    if (age !== undefined && age !== "" && String(age).toLowerCase() !== "all") {
      const targetAge = Number(age);
      if (Number.isFinite(targetAge)) {
        all = all.filter((u) => {
          const birth = u.birthYear || u.anneeNaissance;
          return Boolean(birth && currentYear - birth === targetAge);
        });
      }
    }

    if (minAge !== undefined && minAge !== "") {
      const minA = Number(minAge);
      if (Number.isFinite(minA)) {
        all = all.filter((u) => {
          const birth = u.birthYear || u.anneeNaissance;
          return Boolean(birth && currentYear - birth >= minA);
        });
      }
    }

    if (maxAge !== undefined && maxAge !== "") {
      const maxA = Number(maxAge);
      if (Number.isFinite(maxA)) {
        all = all.filter((u) => {
          const birth = u.birthYear || u.anneeNaissance;
          return Boolean(birth && currentYear - birth <= maxA);
        });
      }
    }

    if (sortBy === "duels") {
      all.sort((a, b) => {
        const wonDiff = (b.duelsWon || 0) - (a.duelsWon || 0);
        if (wonDiff !== 0) return wonDiff;
        const ptsDiff = (b.duelPoints || 0) - (a.duelPoints || 0);
        if (ptsDiff !== 0) return ptsDiff;
        return (a.duelsLost || 0) - (b.duelsLost || 0);
      });
    }

    const players = all.slice(0, 100).map((u) => {
      const leagueInfo = getLeagueByPoints(u.points);
      const duelPrefs = sanitizeDuelPreferences(u.duelPreferences);
      return {
        id: u.id,
        login: u.login || u.id,
        name: u.login || u.name,
        points: u.points,
        league: u.league || leagueInfo.id,
        currentLeague: String(u.currentLeague || u.league || "BRONZE").toUpperCase(),
        leagueName: leagueInfo.name,
        leagueBadge: leagueInfo.badge,
        totalRaces: u.totalRaces,
        totalWins: u.totalWins,
        podiums: u.podiums,
        bestRank: u.bestRank,
        lastRank: u.lastRank,
        duelsWon: u.duelsWon || 0,
        duelsLost: u.duelsLost || 0,
        duelsDrawn: u.duelsDrawn || 0,
        duelPoints: u.duelPoints || 0,
        acceptsDuels: duelPrefs.acceptsDuels,
        allowFriendRequests: u.allowFriendRequests !== false && (u as any).allow_friend_requests !== false,
        isSubscriber: u.isSubscriber,
        isAdmin: u.isAdmin,
        country: u.country || u.pays || "",
        gender: u.gender || u.sexe || "",
        birthYear: u.birthYear || u.anneeNaissance || null,
      };
    });

    res.status(200).json({
      success: true,
      players,
    });
  } catch (err: unknown) {
    const message = err instanceof Error ? err.message : String(err);
    res.status(500).json({ message: "Erreur classement général: " + message });
  }
};

/**
 * POST /api/user/unsubscribe
 * Permet à un utilisateur abonné de résilier son abonnement et de repasser en offre gratuite.
 */
function isAuthorizedForUser(req: Request, targetId: string): boolean {
  const authUser = (req as any).user;
  if (!authUser) return true;
  const isSelf = Boolean(
    (authUser.id && targetId === String(authUser.id)) ||
    (authUser.login && targetId === String(authUser.login))
  );
  const isAdmin = Boolean(authUser.isAdmin || authUser.role === "ADMIN" || isEmmaAdminUser(authUser.id, authUser.name));
  return isSelf || isAdmin;
}

export const unsubscribeUser = async (req: Request, res: Response): Promise<void> => {
  try {
    const { userId } = req.body || {};
    const cleanId = String(userId || (req as any).user?.id || (req as any).user?.login || "").trim();
    if (!cleanId) {
      res.status(400).json({ success: false, message: "L'identifiant utilisateur est requis." });
      return;
    }

    if (!isAuthorizedForUser(req, cleanId)) {
      res.status(403).json({ success: false, message: "Accès refusé : vous ne pouvez résilier que votre propre compte." });
      return;
    }

    const user = await userStore.findUser(cleanId);
    if (!user) {
      res.status(404).json({ success: false, message: "Utilisateur introuvable." });
      return;
    }

    const isEmma = isEmmaAdminUser(user.id, user.name);
    const oldTier = String(user.subscriptionTier || "intermediate").toLowerCase();

    // Résiliation Stripe si abonnement Stripe actif
    if (!isEmma && user.stripeSubscriptionId) {
      try {
        await stripeService.cancelSubscription(user.stripeSubscriptionId, false);
      } catch (e) {
        console.warn("[unsubscribeUser] Erreur annulation Stripe:", e);
      }
    }

    const updated = await userStore.updateUser(user.id, {
      isSubscriber: isEmma ? true : false,
      subscriptionTier: isEmma ? "premium" : "free",
      subscriptionStatus: isEmma ? "active" : "canceled",
    });

    // Envoi du courriel transactionnel de confirmation de résiliation
    if (!isEmma && user.email) {
      const userLang = resolveRecipientEmailLang(user, String(req.headers["accept-language"] || ""));
      const planName = getLocalizedPlanName(oldTier || "competitor", userLang);
      try {
        await emailService.sendSubscriptionCancellationEmail(
          user.email,
          user.name || user.login,
          planName,
          undefined,
          userLang,
          resolveUserTargetPlatform(user)
        );
      } catch (err) {
        console.warn("[unsubscribeUser] Erreur envoi email résiliation:", err);
      }
    }

    res.status(200).json({
      success: true,
      message: "Abonnement résilié avec succès. Vous conservez votre compte en offre gratuite avec accès aux 10 derniers jours de statistiques.",
      user: sanitizeUser(updated || user),
    });
  } catch (err: unknown) {
    const message = err instanceof Error ? err.message : String(err);
    res.status(500).json({ success: false, message: "Erreur résiliation abonnement: " + message });
  }
};

/**
 * DELETE /api/user/account
 * DELETE /api/user/account/:userId
 * Suppression définitive du compte utilisateur et de ses données associées (Conformité RGPD Art. 17).
 */
export const deleteUserAccount = async (req: Request, res: Response): Promise<void> => {
  try {
    const userId = req.body?.userId || req.params?.userId || req.query?.userId;
    const cleanId = String(userId || (req as any).user?.id || (req as any).user?.login || "").trim();
    if (!cleanId) {
      res.status(400).json({ success: false, message: "L'identifiant utilisateur est requis pour la suppression." });
      return;
    }

    if (!isAuthorizedForUser(req, cleanId)) {
      res.status(403).json({ success: false, message: "Accès refusé : vous ne pouvez supprimer que votre propre compte." });
      return;
    }

    const user = await userStore.findUser(cleanId);
    if (!user) {
      res.status(404).json({ success: false, message: "Utilisateur introuvable." });
      return;
    }

    if (isEmmaAdminUser(user.id, user.name)) {
      res.status(403).json({ success: false, message: "Le compte administratrice EmmaRacer ne peut pas être supprimé." });
      return;
    }

    const userEmail = user.email;
    const userDisplayName = user.name || user.login;
    const stripeSubId = user.stripeSubscriptionId;

    // Résiliation immédiate de l'abonnement Stripe en cours sans frais résiduels
    if (stripeSubId) {
      try {
        await stripeService.cancelSubscription(stripeSubId, true);
      } catch (e) {
        console.warn("[deleteUserAccount] Erreur annulation immédiate Stripe:", e);
      }
    }

    // Envoi de l'email de confirmation de fermeture de compte
    if (userEmail) {
      try {
        const userLang = resolveRecipientEmailLang(user, String(req.headers["accept-language"] || ""));
        await emailService.sendAccountClosureEmail(userEmail, userDisplayName, userLang);
      } catch (err) {
        console.warn("[deleteUserAccount] Erreur envoi email suppression compte:", err);
      }
    }

    // Purge de l'historique d'activités associé
    userStore.purgeUserActivities(user.id, [user.login, user.watchUserId || ""]);
    try {
      await Activities.destroy({
        where: {
          [Op.or]: [
            { userId: user.id },
            { userId: user.login },
            ...(user.watchUserId ? [{ userId: user.watchUserId }] : [])
          ]
        }
      });
    } catch {
      // Tolérance
    }

    await userStore.deleteUser(user.id);

    res.status(200).json({
      success: true,
      message: "Votre compte et l'ensemble de vos données personnelles et sportives ont été définitivement supprimés.",
    });
  } catch (err: unknown) {
    const message = err instanceof Error ? err.message : String(err);
    res.status(500).json({ success: false, message: "Erreur suppression de compte: " + message });
  }
};

const getActField = (act: any, field: string): any => {
  if (!act) return undefined;
  if (typeof act.get === "function") {
    return act.get(field);
  }
  return act[field];
};

/**
 * GET /api/user/statistics
 * GET /api/user/statistics/:userId
 * Espace statistiques et analyses de courses :
 * - Utilisateur abonné : historique complet illimité de toutes les précédentes courses
 * - Utilisateur avec un compte mais non-abonné (gratuit) : limité aux 10 derniers jours
 */
export const getUserStatistics = async (req: Request, res: Response): Promise<void> => {
  try {
    const userId = req.params?.userId || req.query?.userId;
    const cleanId = String(userId || "").trim();
    if (!cleanId) {
      res.status(400).json({ success: false, message: "L'identifiant utilisateur est requis." });
      return;
    }

    const user = await userStore.findUser(cleanId);
    if (!user) {
      res.status(404).json({ success: false, message: "Utilisateur introuvable. Veuillez vous connecter avec votre compte." });
      return;
    }

    const historyData = await getUserParticipatedActivities(user.id || cleanId);
    const {
      isSubscriber,
      historyDaysLimit,
      totalRacesAvailable,
      olderRacesLocked,
      activities: filteredActivities,
    } = historyData;

    let totalDist = 0;
    let totalSec = 0;
    let totalCaloriesKcal = 0;
    let totalWorkKj = 0;
    let sumWatts = 0;
    let wattsCount = 0;
    let sumSpeed = 0;
    let speedCount = 0;
    let sumHr = 0;
    let hrCount = 0;
    let bestPace = 0;
    let wins = 0;
    let podiums = 0;

    const mapped = filteredActivities.map((act) => {
      const netDist = Number(getActField(act, "netDistance")) || 0;
      const targetDist = Number(getActField(act, "targetDistance")) || 0;
      const elSec = Number(getActField(act, "elapsedTime")) || 0;
      const pwr = Number(getActField(act, "avgPower") || getActField(act, "lastPower")) || 0;
      const rawPace = Number(getActField(act, "avgPace") || getActField(act, "lastPace")) || 0;
      const pace = rawPace > 0 ? rawPace : (netDist > 0 && elSec > 0 ? Math.round((elSec * 500) / netDist) : 0);
      const spm = Number(getActField(act, "avgStrokeRate") || getActField(act, "lastStrokeRate")) || 0;
      const strokes = Number(getActField(act, "totalStrokes") || getActField(act, "lastStrokeCount")) || 0;
      const workKj = Number(getActField(act, "totalWorkKj")) || (pwr > 0 && elSec > 0 ? Number(((pwr * elSec) / 1000).toFixed(1)) : 0);
      const energy = Number(getActField(act, "totalEnergy")) || (workKj > 0 || elSec > 0 ? Math.round(workKj + (elSec / 3600) * 300) : 0);
      const speedKmh = Number(getActField(act, "avgSpeedKmh")) || (pace > 0 ? Number(((500 / pace) * 3.6).toFixed(1)) : 0);
      const avgHr = Number(getActField(act, "avgHeartRate") || getActField(act, "lastHeartRate")) || 0;
      const maxHr = Number(getActField(act, "maxHeartRate")) || avgHr;
      const rawRank = getActField(act, "finalRank");
      const rank = rawRank !== undefined && rawRank !== null ? Number(rawRank) : undefined;
      const status = String(getActField(act, "status") || "finished");
      const raceMode = String(getActField(act, "raceMode") || "race");
      const isSimulated = Boolean(getActField(act, "isSimulated") ?? getActField(act, "is_simulated") ?? false);
      const rawPoints = getActField(act, "pointsEarned") ?? getActField(act, "points");
      const statusLower = status.toLowerCase().trim();
      const isDnfStatus = statusLower === "abandoned" || statusLower === "dnf" || statusLower === "out_of_time";
      const parsedPoints = Number(rawPoints);
      const pointsEarned =
        isSimulated || isDnfStatus
          ? 0
          : (Number.isFinite(parsedPoints) && parsedPoints > 0 ? Math.round(parsedPoints) : 0);
      const rawBreakdown = String(getActField(act, "pointsBreakdown") || "");
      const pointsBreakdown = isSimulated
        ? (rawBreakdown || "Mode Test (Rameur virtuel) - Hors classement")
        : (rawBreakdown || undefined);

      totalDist += netDist;
      totalSec += elSec;
      totalCaloriesKcal += energy;
      totalWorkKj += workKj;
      if (pwr > 0) {
        sumWatts += pwr;
        wattsCount++;
      }
      if (speedKmh > 0) {
        sumSpeed += speedKmh;
        speedCount++;
      }
      if (avgHr > 0) {
        sumHr += avgHr;
        hrCount++;
      }
      if (pace > 0 && (bestPace === 0 || pace < bestPace)) {
        bestPace = pace;
      }
      if (rank === 1) wins++;
      if (rank && rank <= 3) podiums++;

      const compositeId = String(getActField(act, "id") || `${getActField(act, "activityId")}_${getActField(act, "userId") || ""}`);
      const stravaMem = stravaService.getSyncedActivityMeta(compositeId);

      return {
        id: getActField(act, "id"),
        activityId: getActField(act, "activityId"),
        raceMode,
        createdAt: getActField(act, "createdAt"),
        netDistance: netDist,
        distanceMeters: netDist,
        targetDistance: targetDist,
        elapsedTime: elSec,
        durationSeconds: elSec,
        avgPower: pwr,
        avgPace: pace,
        avgSpeedKmh: speedKmh,
        avgStrokeRate: spm,
        avgHeartRate: avgHr,
        maxHeartRate: maxHr,
        totalStrokes: strokes,
        totalEnergy: energy,
        totalWorkKj: workKj,
        finalRank: rank,
        rank,
        points: pointsEarned,
        pointsEarned,
        pointsBreakdown,
        isSimulated,
        status,
        watchModel: getActField(act, "watchModel"),
        rowerModel: getActField(act, "rowerModel"),
        stravaActivityId: getActField(act, "stravaActivityId") || stravaMem?.stravaActivityId || null,
        stravaUploadStatus: getActField(act, "stravaUploadStatus") || stravaMem?.stravaUploadStatus || null,
      };
    });

    const avgPower = wattsCount > 0 ? Math.round(sumWatts / wattsCount) : 0;
    const avgSpeedKmh = speedCount > 0 ? Number((sumSpeed / speedCount).toFixed(1)) : 0;
    const avgHeartRateBpm = hrCount > 0 ? Math.round(sumHr / hrCount) : 0;

    let aggregates: ReturnType<typeof buildPeriodAggregates> | null = null;
    let lastRace: Awaited<ReturnType<typeof lastRaceTraceService.getLastRaceTrace>> = null;
    let categoryComparison: Awaited<ReturnType<typeof buildCategoryComparison>> | null = null;
    let coaching: ReturnType<typeof buildCoachingReport> | null = null;

    if (isSubscriber) {
      const filterDemographic = String(req.query?.filterDemographic || "").toLowerCase() === "true";
      aggregates = buildPeriodAggregates(filteredActivities);
      lastRace = await lastRaceTraceService.getLastRaceTrace(
        user.id,
        [user.login || "", user.watchUserId || ""].filter(Boolean)
      );
      categoryComparison = await buildCategoryComparison(user, filteredActivities, filterDemographic);
      coaching = buildCoachingReport(user, filteredActivities, aggregates.weekly, lastRace, categoryComparison);
    }

    res.status(200).json({
      success: true,
      isSubscriber,
      subscriptionTier: user.subscriptionTier || (isSubscriber ? "intermediate" : "free"),
      historyDaysLimit,
      totalRacesAvailable,
      olderRacesLocked,
      summary: {
        totalRaces: filteredActivities.length,
        totalDistanceMeters: totalDist,
        totalDurationSeconds: totalSec,
        avgPowerWatts: avgPower,
        avgSpeedKmh,
        avgHeartRateBpm,
        totalCaloriesKcal,
        totalWorkKj: Number(totalWorkKj.toFixed(1)),
        bestPaceSec: bestPace,
        totalWins: wins,
        podiums,
      },
      activities: mapped,
      aggregates,
      lastRace,
      categoryComparison,
      coaching,
    });
  } catch (err: unknown) {
    const message = err instanceof Error ? err.message : String(err);
    res.status(500).json({ success: false, message: "Erreur récupération statistiques: " + message });
  }
};

/**
 * PUT /api/user/kayak
 * Met à jour la personnalisation visuelle du kayak (couleurs, motif, aura lumineuse).
 */
export const updateKayakCustomization = async (req: Request, res: Response): Promise<void> => {
  try {
    const { userId, kayakCustomization } = req.body || {};
    const cleanUserId = String(userId || (req as any).user?.id || (req as any).user?.login || "").trim();

    if (!cleanUserId) {
      res.status(400).json({ success: false, message: "L'identifiant utilisateur est requis." });
      return;
    }

    if (!isAuthorizedForUser(req, cleanUserId)) {
      res.status(403).json({ success: false, message: "Accès refusé : vous ne pouvez modifier que votre propre kayak." });
      return;
    }
    if (!kayakCustomization || typeof kayakCustomization !== "object") {
      res.status(400).json({ success: false, message: "La configuration du kayak est requise." });
      return;
    }

    const { hullColor, bladeColor, pattern, glowColor } = kayakCustomization;
    if (!isValidHexColor(hullColor) || !isValidHexColor(bladeColor) || !isValidHexColor(glowColor)) {
      res.status(400).json({ success: false, message: "Les couleurs doivent être au format hexadécimal (#RRGGBB)." });
      return;
    }
    if (!VALID_PATTERNS.includes(pattern)) {
      res.status(400).json({ success: false, message: "Le motif choisi est invalide." });
      return;
    }

    const cleanCustomization: KayakCustomization = {
      hullColor: hullColor.trim(),
      bladeColor: bladeColor.trim(),
      pattern,
      glowColor: glowColor.trim(),
    };

    const user = (await userStore.getUserById(cleanUserId)) || (await userStore.findUser(cleanUserId));
    if (!user) {
      res.status(404).json({ success: false, message: "Utilisateur introuvable." });
      return;
    }

    const updated = await userStore.updateUser(cleanUserId, { kayakCustomization: cleanCustomization });
    raceManager.updateParticipantKayak(cleanUserId, cleanCustomization);
    res.status(200).json({
      success: true,
      message: "Style du kayak mis à jour avec succès.",
      user: sanitizeUser(updated || user),
    });
  } catch (error: any) {
    res.status(500).json({ success: false, message: error?.message || "Erreur lors de la mise à jour du kayak." });
  }
};

/**
 * PUT /api/user/regatta-preferences
 * Met à jour les préférences d'affichage en mode régate (niveau de zoom et données affichées sous le canevas).
 */
export const updateRegattaPreferences = async (req: Request, res: Response): Promise<void> => {
  try {
    const { userId, regattaPreferences } = req.body || {};
    const cleanUserId = String(userId || (req as any).user?.id || (req as any).user?.login || "").trim();

    if (!cleanUserId) {
      res.status(400).json({ success: false, message: "L'identifiant utilisateur est requis." });
      return;
    }

    if (!isAuthorizedForUser(req, cleanUserId)) {
      res.status(403).json({ success: false, message: "Accès refusé : vous ne pouvez modifier que vos propres préférences." });
      return;
    }
    if (!regattaPreferences || typeof regattaPreferences !== "object") {
      res.status(400).json({ success: false, message: "Les préférences de régate sont requises." });
      return;
    }

    const validSet = new Set<string>(VALID_REGATTA_METRICS);
    if (!Array.isArray(regattaPreferences.selectedMetrics)) {
      res.status(400).json({ success: false, message: "La liste des données à afficher est requise." });
      return;
    }

    const filteredMetrics = regattaPreferences.selectedMetrics
      .map((m: any) => String(m || "").trim())
      .filter((m: string, idx: number, arr: string[]) => validSet.has(m) && arr.indexOf(m) === idx) as RegattaMetricKey[];

    if (filteredMetrics.length < 3) {
      res.status(400).json({
        success: false,
        message: "Veuillez sélectionner au minimum 3 données à afficher sous les lignes d'eau.",
      });
      return;
    }

    const cleanPreferences = sanitizeRegattaPreferences({
      zoomLevel: regattaPreferences.zoomLevel,
      selectedMetrics: filteredMetrics,
      myLaneMetrics: regattaPreferences.myLaneMetrics,
      myLanePosition: regattaPreferences.myLanePosition,
      myHeaderMetric: regattaPreferences.myHeaderMetric,
      myNamePosition: regattaPreferences.myNamePosition,
      opponentLaneMetrics: regattaPreferences.opponentLaneMetrics,
      opponentLanePosition: regattaPreferences.opponentLanePosition,
      opponentHeaderMetric: regattaPreferences.opponentHeaderMetric,
      opponentNamePosition: regattaPreferences.opponentNamePosition,
      watermarkMetric: regattaPreferences.watermarkMetric,
    });

    const user = (await userStore.getUserById(cleanUserId)) || (await userStore.findUser(cleanUserId));
    if (!user) {
      res.status(404).json({ success: false, message: "Utilisateur introuvable." });
      return;
    }

    const updated = await userStore.updateUser(cleanUserId, { regattaPreferences: cleanPreferences });
    res.status(200).json({
      success: true,
      message: "Préférences d'affichage en régate enregistrées avec succès.",
      user: sanitizeUser(updated || user),
    });
  } catch (error: any) {
    res.status(500).json({
      success: false,
      message: error?.message || "Erreur lors de la mise à jour des préférences de régate.",
    });
  }
};

/**
 * GET /api/auth/me ou /api/user/me
 * Retourne le profil de l'utilisateur authentifié via Bearer token
 */
export const getMe = async (req: Request, res: Response): Promise<void> => {
  try {
    const authHeader = req.headers.authorization;
    const token = authHeader && authHeader.startsWith("Bearer ") ? authHeader.slice(7).trim() : null;
    if (!token) {
      res.status(401).json({ success: false, message: "Authentification requise." });
      return;
    }

    const check = JwtService.verify(token);
    if (!check.valid || !check.payload) {
      res.status(401).json({ success: false, message: "Jeton invalide ou expiré." });
      return;
    }

    let user: any = null;
    try {
      user = await db.users.findByPk(check.payload.userId);
    } catch {}
    if (!user) {
      user = await userStore.findUser(check.payload.userId);
    }
    if (!user && check.payload.login) {
      user = await userStore.findUser(check.payload.login);
    }

    if (!user) {
      res.status(404).json({ success: false, message: "Utilisateur non trouvé." });
      return;
    }

    if (Boolean(user.isRevoked || user.is_revoked)) {
      res.status(403).json({ success: false, message: "Compte révoqué." });
      return;
    }

    const storedOrPlain = (await userStore.findUser(user.id)) || user;
    const freshUser = (await promoTrialService.ensureTrialFreshness(storedOrPlain)) || storedOrPlain;
    const sanitized = sanitizeUser(freshUser);
    res.status(200).json({
      success: true,
      user: sanitized,
      role: sanitized.role,
      isAdmin: sanitized.isAdmin,
      isTester: sanitized.isTester,
      testModeEnabled: sanitized.testModeEnabled,
      isSubscriber: sanitized.isSubscriber,
      subscriptionTier: sanitized.subscriptionTier,
    });
  } catch (err: unknown) {
    const message = err instanceof Error ? err.message : String(err);
    res.status(500).json({ success: false, message: "Erreur getMe: " + message });
  }
};

/**
 * PUT /api/user/language
 * Met à jour la langue préférée de l'utilisateur ('fr', 'en', etc.).
 */
export const updateUserLanguage = async (req: Request, res: Response): Promise<void> => {
  try {
    const rawLang = String(req.body?.language || req.body?.lang || "").toLowerCase().trim();
    const cleanLang = normalizeNotificationLang(rawLang);
    const userId = String(
      (req as any).user?.userId ||
        (req as any).user?.id ||
        (req as any).user?.login ||
        req.body?.userId ||
        ""
    ).trim();

    if (!userId) {
      res.status(401).json({ success: false, message: "Authentification requise." });
      return;
    }

    const user = await userStore.findUser(userId);
    if (!user) {
      res.status(404).json({ success: false, message: "Utilisateur non trouvé." });
      return;
    }

    const updated = await userStore.updateUser(user.id, { language: cleanLang });
    pushNotificationService.updatePreferences(user.id, { language: cleanLang }).catch(() => {});
    res.status(200).json({
      success: true,
      message: "Langue mise à jour avec succès.",
      language: cleanLang,
      user: sanitizeUser(updated || user),
    });
  } catch (err: unknown) {
    const message = err instanceof Error ? err.message : String(err);
    res.status(500).json({ success: false, message: "Erreur mise à jour langue: " + message });
  }
};

/**
 * PUT /api/user/duel-preferences
 * Met à jour les préférences et disponibilités de duel d'un abonné.
 */
export const updateDuelPreferences = async (req: Request, res: Response): Promise<void> => {
  try {
    const { userId, duelPreferences } = req.body || {};
    const cleanUserId = String(userId || (req as any).user?.id || (req as any).user?.login || "").trim();

    if (!cleanUserId) {
      res.status(400).json({ success: false, message: "L'identifiant utilisateur est requis." });
      return;
    }

    if (!isAuthorizedForUser(req, cleanUserId)) {
      res.status(403).json({ success: false, message: "Accès refusé : vous ne pouvez modifier que vos propres préférences." });
      return;
    }

    const user = (await userStore.getUserById(cleanUserId)) || (await userStore.findUser(cleanUserId));
    if (!user) {
      res.status(404).json({ success: false, message: "Utilisateur introuvable." });
      return;
    }

    const cleanPrefs = sanitizeDuelPreferences(duelPreferences || req.body);
    const updated = await userStore.updateUser(user.id, { duelPreferences: cleanPrefs });
    res.status(200).json({
      success: true,
      message: "Préférences et disponibilités de duel enregistrées avec succès.",
      duelPreferences: cleanPrefs,
      user: sanitizeUser(updated || user),
    });
  } catch (err: unknown) {
    const message = err instanceof Error ? err.message : String(err);
    res.status(500).json({ success: false, message: "Erreur mise à jour préférences duel: " + message });
  }
};

/**
 * PUT /api/user/friend-preferences
 * Met à jour les préférences de confidentialité liées aux demandes d'amitié.
 */
export const updateFriendPreferences = async (req: Request, res: Response): Promise<void> => {
  try {
    const body = req.body || {};
    const cleanUserId = String(body.userId || (req as any).user?.id || (req as any).user?.login || "").trim();

    if (!cleanUserId) {
      res.status(400).json({ success: false, message: "L'identifiant utilisateur est requis." });
      return;
    }

    if (!isAuthorizedForUser(req, cleanUserId)) {
      res.status(403).json({ success: false, message: "Accès refusé : vous ne pouvez modifier que vos propres préférences." });
      return;
    }

    const rawValue = body.allowFriendRequests ?? body.allow_friend_requests ?? body.acceptFriendRequests;
    if (typeof rawValue !== "boolean") {
      res.status(400).json({
        success: false,
        message: "Le paramètre allowFriendRequests doit être un booléen.",
      });
      return;
    }

    const user = (await userStore.getUserById(cleanUserId)) || (await userStore.findUser(cleanUserId));
    if (!user) {
      res.status(404).json({ success: false, message: "Utilisateur introuvable." });
      return;
    }

    const updated = await userStore.updateUser(user.id, { allowFriendRequests: rawValue });
    res.status(200).json({
      success: true,
      message: "Préférences d'amitié enregistrées avec succès.",
      allowFriendRequests: rawValue,
      user: sanitizeUser(updated || { ...user, allowFriendRequests: rawValue }),
    });
  } catch (err: unknown) {
    const message = err instanceof Error ? err.message : String(err);
    res.status(500).json({ success: false, message: "Erreur mise à jour préférences d'amitié: " + message });
  }
};

/**
 * GET /api/users/search?q=<pseudo>&limit=10
 * Recherche publique authentifiée de joueurs par pseudo (login ou nom d'affichage).
 * Ne retourne JAMAIS l'adresse e-mail privée des utilisateurs.
 */
export const searchUsers = async (req: Request, res: Response): Promise<void> => {
  try {
    const rawQuery = String(req.query.q || req.query.query || "").trim();
    const rawFriendsOnly = String(req.query.friendsOnly || "").trim().toLowerCase();
    const friendsOnly = rawFriendsOnly === "true" || rawFriendsOnly === "1";

    const currentUser = (req as any).user;
    const excludeUserId = String(currentUser?.id || currentUser?.userId || currentUser?.login || "").trim();

    if (friendsOnly) {
      if (!excludeUserId) {
        res.status(200).json({ success: true, users: [], results: [] });
        return;
      }
      const rawLimit = Number(req.query.limit) || 100;
      const limit = Math.min(100, Math.max(1, rawLimit));
      const friends = await friendService.searchAcceptedFriends(excludeUserId, rawQuery, limit);
      res.status(200).json({
        success: true,
        users: friends,
        results: friends,
      });
      return;
    }

    const rawLimit = Number(req.query.limit) || 10;
    const limit = Math.min(20, Math.max(1, rawLimit));

    if (rawQuery.length < 2) {
      res.status(200).json({
        success: true,
        users: [],
        results: [],
      });
      return;
    }

    const [rawUsers, friendIdSet] = await Promise.all([
      userStore.searchUsersByPseudo(rawQuery, excludeUserId, limit),
      excludeUserId
        ? friendService.getAcceptedFriendIds(excludeUserId).catch(() => new Set<string>())
        : Promise.resolve(new Set<string>()),
    ]);
    const users = rawUsers.map((u) => ({
      ...u,
      isFriend: friendIdSet.has(String(u.id || "").trim().toLowerCase()),
    }));
    res.status(200).json({
      success: true,
      users,
      results: users,
    });
  } catch (err: unknown) {
    const message = err instanceof Error ? err.message : String(err);
    res.status(500).json({ success: false, message: "Erreur recherche joueurs: " + message });
  }
};

export default {
  registerUser,
  loginUser,
  getMe,
  forgotPassword,
  resetPassword,
  changePassword,
  getUserAccount,
  getUserProfile,
  getGeneralLeaderboard,
  searchUsers,
  unsubscribeUser,
  deleteUserAccount,
  getUserStatistics,
  updateKayakCustomization,
  updateRegattaPreferences,
  updateDuelPreferences,
  updateFriendPreferences,
  updateUserLanguage,
};

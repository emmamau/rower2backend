import { Op } from "sequelize";
import db from "../models";
import platformSettingsService from "./platform-settings.service";
import userStore, { StoredUser } from "./user-store.service";
import emailService from "./email.service";
import { isEmmaAdminUser } from "./auth.service";
import { resolveUserTargetPlatform } from "../utils/client-platform.util";
import {
  getDefaultRowerLabel,
  getLocalizedPlanName,
  resolveRecipientEmailLang,
} from "../utils/email-i18n.util";

export type WelcomePromoCode = "WELCOME_CLUB" | "WELCOME_COMPET";

export interface PromoCodeDefinition {
  code: WelcomePromoCode;
  tier: "club_elite" | "competitor";
  planDisplayNameFr: string;
  planDisplayNameEn: string;
  durationMonths: number;
}

export const WELCOME_PROMO_CODES: Record<WelcomePromoCode, PromoCodeDefinition> = {
  WELCOME_CLUB: {
    code: "WELCOME_CLUB",
    tier: "club_elite",
    planDisplayNameFr: "Club / Élite",
    planDisplayNameEn: "Club / Elite",
    durationMonths: 1,
  },
  WELCOME_COMPET: {
    code: "WELCOME_COMPET",
    tier: "competitor",
    planDisplayNameFr: "Compétiteur",
    planDisplayNameEn: "Competitor",
    durationMonths: 1,
  },
};

const TRIAL_REMINDER_DAYS = 3;

export function addMonths(date: Date, months: number): Date {
  const result = new Date(date.getTime());
  const targetMonth = result.getMonth() + months;
  result.setMonth(targetMonth);
  return result;
}

export function normalizePromoCode(rawCode?: unknown): string {
  return String(rawCode ?? "").trim().toUpperCase();
}

export function isPromoCodeEnabled(code: WelcomePromoCode): boolean {
  if (code === "WELCOME_CLUB") return platformSettingsService.isWelcomeClubEnabled();
  if (code === "WELCOME_COMPET") return platformSettingsService.isWelcomeCompetEnabled();
  return false;
}

export interface PromoResolutionResult {
  applied: boolean;
  code?: WelcomePromoCode;
  tier?: "club_elite" | "competitor";
  trialExpiresAt?: Date;
  error?: string;
}

/**
 * Valide un code promo saisi à l'inscription et calcule la date de fin d'essai (1 mois).
 * Retourne une erreur si le code est renseigné mais inconnu ou désactivé.
 */
export function resolvePromoCodeForRegistration(rawCode?: unknown, now: Date = new Date()): PromoResolutionResult {
  const cleanCode = normalizePromoCode(rawCode);
  if (!cleanCode) {
    return { applied: false };
  }

  const def = (WELCOME_PROMO_CODES as Record<string, PromoCodeDefinition | undefined>)[cleanCode];
  if (!def) {
    return {
      applied: false,
      error: "Code promo invalide. Vérifiez le code saisi ou laissez le champ vide.",
    };
  }

  if (!isPromoCodeEnabled(def.code)) {
    return {
      applied: false,
      error: "Ce code promo n'est actuellement pas actif.",
    };
  }

  return {
    applied: true,
    code: def.code,
    tier: def.tier,
    trialExpiresAt: addMonths(now, def.durationMonths),
  };
}

export function hasPaidExternalSubscription(user: any): boolean {
  if (!user) return false;
  return Boolean(
    user.stripeSubscriptionId ||
      user.stripe_subscription_id ||
      user.lemonSubscriptionId ||
      user.lemon_subscription_id
  );
}

export function isTrialActive(user: any, now: Date = new Date()): boolean {
  if (!user) return false;
  if (user.isAdmin || isEmmaAdminUser(user.login || user.id, user.name)) return false;
  if (hasPaidExternalSubscription(user)) return false;
  const expiresRaw = user.trialExpiresAt ?? user.trial_expires_at;
  if (!expiresRaw) return false;
  const expiresAt = new Date(expiresRaw);
  return !Number.isNaN(expiresAt.getTime()) && expiresAt.getTime() > now.getTime();
}

export function isTrialExpired(user: any, now: Date = new Date()): boolean {
  if (!user) return false;
  if (user.isAdmin || isEmmaAdminUser(user.login || user.id, user.name)) return false;
  if (hasPaidExternalSubscription(user)) return false;
  const expiresRaw = user.trialExpiresAt ?? user.trial_expires_at;
  if (!expiresRaw) return false;
  const expiresAt = new Date(expiresRaw);
  if (Number.isNaN(expiresAt.getTime())) return false;
  return expiresAt.getTime() <= now.getTime();
}

function getPlanLabelForTrial(user: any): { fr: string; en: string } {
  const tier = String(user?.trialTier || user?.trial_tier || user?.subscriptionTier || "").toLowerCase();
  if (tier === "club_elite" || tier === "premium") {
    return { fr: "Club / Élite", en: "Club / Elite" };
  }
  return { fr: "Compétiteur", en: "Competitor" };
}

/**
 * Vérifie à la volée si l'essai gratuit d'un utilisateur a expiré.
 * Si oui, repasse le compte en offre Découverte ('free') et envoie l'email d'expiration si nécessaire.
 */
export async function ensureTrialFreshness(user: StoredUser | null, now: Date = new Date()): Promise<StoredUser | null> {
  if (!user) return null;
  if (!isTrialExpired(user, now)) return user;

  const currentTier = String(user.subscriptionTier || "free").toLowerCase();
  const needsDowngrade =
    currentTier !== "free" ||
    Boolean(user.isSubscriber) ||
    String(user.subscriptionStatus || "") === "trial";
  const needsExpiredEmail = Boolean(user.email && !user.trialExpiredNotifiedAt);

  if (!needsDowngrade && !needsExpiredEmail) {
    return user;
  }

  const planLabel = getPlanLabelForTrial(user);
  const updates: Partial<StoredUser> = {};

  if (needsDowngrade) {
    updates.subscriptionTier = "free";
    updates.subscriptionStatus = "expired";
    updates.isSubscriber = false;
    updates.trialTier = null;
  }

  if (needsExpiredEmail) {
    updates.trialExpiredNotifiedAt = now;
  }

  const updated = (await userStore.updateUser(user.id, updates)) || { ...user, ...updates };

  if (needsExpiredEmail && user.email) {
    const lang = resolveRecipientEmailLang(user);
    const planTierKey = String(user?.trialTier || (user as any)?.trial_tier || user?.subscriptionTier || "competitor");
    emailService
      .sendTrialExpiredEmail(
        user.email,
        user.name || user.login || getDefaultRowerLabel(lang),
        getLocalizedPlanName(planTierKey, lang),
        lang,
        resolveUserTargetPlatform(user)
      )
      .catch((err) => {
        console.warn("[PromoTrial] Erreur envoi email fin d'essai:", err);
      });
  }

  return updated;
}

/**
 * Traitement périodique des essais gratuits :
 * 1. Envoi d'un email de rappel J-3 avant expiration
 * 2. Expiration automatique + email de fin d'offre
 */
export async function processPendingTrialNotificationsAndExpirations(now: Date = new Date()): Promise<{
  remindersSent: number;
  expiredDowngraded: number;
}> {
  let remindersSent = 0;
  let expiredDowngraded = 0;

  try {
    const Users = db.users;
    const candidates = await Users.findAll({
      where: {
        trialExpiresAt: { [Op.ne]: null },
        stripeSubscriptionId: { [Op.is]: null } as any,
        lemonSubscriptionId: { [Op.is]: null } as any,
      },
    });

    const reminderThreshold = new Date(now.getTime() + TRIAL_REMINDER_DAYS * 24 * 60 * 60 * 1000);

    for (const row of candidates) {
      const plain: any = typeof row.toJSON === "function" ? row.toJSON() : row;
      const stored = (await userStore.findUser(plain.id)) || plain;

      if (isTrialExpired(stored, now)) {
        const wasPaidOrTrial =
          String(stored.subscriptionTier || "free").toLowerCase() !== "free" ||
          Boolean(stored.isSubscriber) ||
          String(stored.subscriptionStatus || "") === "trial";
        await ensureTrialFreshness(stored, now);
        if (wasPaidOrTrial) {
          expiredDowngraded += 1;
        }
        continue;
      }

      if (isTrialActive(stored, now) && stored.email && !stored.trialReminderSentAt) {
        const expiresAt = new Date(stored.trialExpiresAt);
        if (expiresAt.getTime() <= reminderThreshold.getTime()) {
          const lang = resolveRecipientEmailLang(stored);
          const planTierKey = String(stored?.trialTier || stored?.trial_tier || stored?.subscriptionTier || "competitor");
          const sent = await emailService.sendTrialReminderEmail(
            stored.email,
            stored.name || stored.login || getDefaultRowerLabel(lang),
            getLocalizedPlanName(planTierKey, lang),
            expiresAt,
            lang,
            resolveUserTargetPlatform(stored)
          );
          if (sent) {
            await userStore.updateUser(stored.id, { trialReminderSentAt: now });
            remindersSent += 1;
          }
        }
      }
    }
  } catch (err) {
    console.warn("[PromoTrial] Erreur lors du traitement périodique des essais:", err);
  }

  return { remindersSent, expiredDowngraded };
}

export default {
  WELCOME_PROMO_CODES,
  addMonths,
  normalizePromoCode,
  isPromoCodeEnabled,
  resolvePromoCodeForRegistration,
  hasPaidExternalSubscription,
  isTrialActive,
  isTrialExpired,
  ensureTrialFreshness,
  processPendingTrialNotificationsAndExpirations,
};

export const ALLOWED_SCENERIES = [
  "nature",
  "paris",
  "newYork",
  "venice",
  "cairo",
  "london",
  "istanbul",
  "budapest",
  "phnomPenh",
  "delft",
] as const;

export type SceneryId = (typeof ALLOWED_SCENERIES)[number];

export function normalizeScenery(raw?: unknown): SceneryId {
  const clean = String(raw ?? "").trim().toLowerCase();
  switch (clean) {
    case "paris":
      return "paris";
    case "newyork":
    case "new_york":
      return "newYork";
    case "venice":
    case "venise":
      return "venice";
    case "cairo":
    case "le_caire":
      return "cairo";
    case "london":
    case "londres":
      return "london";
    case "istanbul":
      return "istanbul";
    case "budapest":
      return "budapest";
    case "phnompenh":
    case "phnom_penh":
    case "mekong":
      return "phnomPenh";
    case "delft":
    case "delft_nl":
    case "delft_netherlands":
    case "pays-bas":
    case "pays_bas":
      return "delft";
    case "nature":
    default:
      return "nature";
  }
}

const ELIGIBLE_TIERS = new Set([
  "competitor",
  "intermediate",
  "standard",
  "club",
  "club_elite",
  "premium",
  "pro",
  "elite_pro",
]);

/**
 * Règle centralisée : l'utilisateur peut choisir un décor/ville s'il possède
 * l'offre Compète ou Club Elite (ou un essai actif sur l'une de ces offres),
 * ou s'il est administrateur.
 */
export function canUserSelectScenery(user?: any, isAdmin = false): boolean {
  if (isAdmin || user?.isAdmin === true || user?.is_admin === true) {
    return true;
  }
  if (!user) return false;

  const tier = String(user.subscriptionTier ?? user.subscription_tier ?? "").trim().toLowerCase();
  if (ELIGIBLE_TIERS.has(tier)) {
    return true;
  }

  const trialTier = String(user.trialTier ?? user.trial_tier ?? "").trim().toLowerCase();
  const isTrialActive = user.isTrialActive === true || (
    Boolean(user.trialExpiresAt) && new Date(user.trialExpiresAt).getTime() > Date.now()
  );
  if (isTrialActive && ELIGIBLE_TIERS.has(trialTier)) {
    return true;
  }

  return user.isSubscriber === true || user.is_subscriber === true;
}

export function resolveRoomScenery(requested: unknown, user?: any, isAdmin = false): SceneryId {
  if (!canUserSelectScenery(user, isAdmin)) {
    return "nature";
  }
  return normalizeScenery(requested);
}

export type ScreenOrientationKind = 'portrait' | 'landscape';

export interface OrientationLockSnapshot {
  isLocked: boolean;
  lockedOrientation: ScreenOrientationKind | null;
  currentOrientation: ScreenOrientationKind;
  isNativeLockActive: boolean;
}

export interface OrientationEnvironment {
  getViewportSize: () => { width: number; height: number };
  matchesLandscapeMedia?: () => boolean | null;
  getScreenOrientationType?: () => string | null;
  nativeLock?: (orientation: string) => Promise<void>;
  nativeUnlock?: () => void;
  setDocumentLockAttr?: (orientation: ScreenOrientationKind | null) => void;
}

/**
 * Détecte l'orientation courante du viewport de manière fiable sur tous les navigateurs
 * mobiles et tablettes (iOS Safari, Android Chrome, Samsung Internet, Firefox).
 * Privilégie les dimensions réelles du viewport et `matchMedia('(orientation: landscape)')`
 * plutôt que `screen.orientation.type` qui peut être décalé pendant l'animation OS.
 */
export function detectViewportOrientation(env: OrientationEnvironment): ScreenOrientationKind {
  const { width, height } = env.getViewportSize();
  if (Number.isFinite(width) && Number.isFinite(height) && width > 0 && height > 0 && width !== height) {
    return width > height ? 'landscape' : 'portrait';
  }
  const mediaMatch = env.matchesLandscapeMedia?.();
  if (typeof mediaMatch === 'boolean') {
    return mediaMatch ? 'landscape' : 'portrait';
  }
  const screenType = String(env.getScreenOrientationType?.() || '').toLowerCase();
  if (screenType.includes('landscape')) return 'landscape';
  if (screenType.includes('portrait')) return 'portrait';
  return 'portrait';
}

/**
 * Résout si la vue Régate doit afficher le rendu vertical (portrait) ou horizontal (paysage).
 * - Si l'utilisateur a verrouillé l'orientation (y compris sur iOS Safari sans API native),
 *   le verrouillage est respecté en priorité.
 * - Si déverrouillé (comportement par défaut), suit automatiquement les dimensions réelles.
 */
export function resolveRegattaVerticalPortrait(params: {
  viewportWidth: number;
  viewportHeight: number;
  canvasWidth: number;
  canvasHeight: number;
  lockedOrientation: ScreenOrientationKind | null;
}): boolean {
  if (params.lockedOrientation === 'portrait') {
    return true;
  }
  if (params.lockedOrientation === 'landscape') {
    return false;
  }
  const refW = params.viewportWidth > 0 ? params.viewportWidth : params.canvasWidth;
  if (refW >= 1024) {
    return false;
  }
  if (params.canvasHeight > 0 && params.canvasWidth > 0 && params.canvasHeight !== params.canvasWidth) {
    return params.canvasHeight > params.canvasWidth;
  }
  return params.viewportHeight > params.viewportWidth;
}

/**
 * Contrôleur d'état pur pour le verrouillage / déverrouillage d'orientation d'écran.
 * - Déverrouillé par défaut (rotation automatique active).
 * - Au verrouillage : fige l'orientation courante via `screen.orientation.lock()` si supporté,
 *   avec fallback propre (`data-orientation-lock` + état applicatif) sur iOS Safari ou hors plein écran.
 * - Préserve l'état de verrouillage lors des transitions plein écran / mode immersif.
 */
export class OrientationLockController {
  private isLocked = false;
  private lockedOrientation: ScreenOrientationKind | null = null;
  private currentOrientation: ScreenOrientationKind = 'portrait';
  private isNativeLockActive = false;

  constructor(private readonly env: OrientationEnvironment) {
    this.currentOrientation = detectViewportOrientation(this.env);
  }

  getSnapshot(): OrientationLockSnapshot {
    return {
      isLocked: this.isLocked,
      lockedOrientation: this.lockedOrientation,
      currentOrientation: this.currentOrientation,
      isNativeLockActive: this.isNativeLockActive,
    };
  }

  /**
   * Met à jour l'orientation courante mesurée (sur resize / orientationchange / matchMedia).
   * Retourne `true` si l'orientation effective a changé.
   */
  syncCurrentOrientation(): boolean {
    const next = detectViewportOrientation(this.env);
    const changed = next !== this.currentOrientation;
    this.currentOrientation = next;
    return changed;
  }

  /**
   * Verrouille l'écran sur l'orientation actuelle (ou sur `explicitTarget` si précisé).
   */
  async lockCurrentOrientation(explicitTarget?: ScreenOrientationKind): Promise<OrientationLockSnapshot> {
    this.syncCurrentOrientation();
    const target: ScreenOrientationKind = explicitTarget || this.currentOrientation;
    this.isLocked = true;
    this.lockedOrientation = target;
    this.env.setDocumentLockAttr?.(target);
    this.isNativeLockActive = await this.tryNativeLock(target);
    return this.getSnapshot();
  }

  /**
   * Réactive la rotation automatique (déverrouille l'orientation).
   */
  unlock(): OrientationLockSnapshot {
    this.isLocked = false;
    this.lockedOrientation = null;
    this.isNativeLockActive = false;
    this.env.setDocumentLockAttr?.(null);
    try {
      this.env.nativeUnlock?.();
    } catch {
      // Ignorer silencieusement si l'API n'est pas supportée (ex: iOS Safari / desktop)
    }
    this.syncCurrentOrientation();
    return this.getSnapshot();
  }

  /**
   * Bascule verrouillé ↔ déverrouillé.
   */
  async toggle(): Promise<OrientationLockSnapshot> {
    if (this.isLocked) {
      return this.unlock();
    }
    return this.lockCurrentOrientation();
  }

  /**
   * Réapplique le verrouillage natif après entrée en plein écran / mode immersif
   * UNIQUEMENT si l'utilisateur a explicitement activé le verrouillage.
   * Ne verrouille JAMAIS l'orientation automatiquement si la rotation auto est active.
   */
  async reapplyIfLocked(): Promise<OrientationLockSnapshot> {
    if (!this.isLocked || !this.lockedOrientation) {
      return this.getSnapshot();
    }
    this.env.setDocumentLockAttr?.(this.lockedOrientation);
    this.isNativeLockActive = await this.tryNativeLock(this.lockedOrientation);
    return this.getSnapshot();
  }

  private async tryNativeLock(target: ScreenOrientationKind): Promise<boolean> {
    if (!this.env.nativeLock) {
      return false;
    }
    const candidates = target === 'landscape'
      ? ['landscape', 'landscape-primary']
      : ['portrait', 'portrait-primary'];
    for (const candidate of candidates) {
      try {
        await this.env.nativeLock(candidate);
        return true;
      } catch {
        // Essayer le candidat suivant ou basculer sur le fallback CSS/canvas
      }
    }
    return false;
  }
}

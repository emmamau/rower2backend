export type ScreenOrientationKind = 'portrait' | 'landscape';

export interface OrientationLockSnapshot {
  isLocked: boolean;
  lockedOrientation: ScreenOrientationKind | null;
  currentOrientation: ScreenOrientationKind;
  isNativeLockActive: boolean;
  lastPhysicalOrientation: ScreenOrientationKind | null;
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
 * Détecte l'orientation physique du smartphone depuis le vecteur de gravité
 * (`DeviceMotionEvent.accelerationIncludingGravity`, coordonnées physiques de l'appareil).
 * Insensible au gimbal lock même lorsque le téléphone est presque vertical sur un support de rameur.
 * - Ignore l'appareil posé à plat sur une table (`|z| > 8.2` ou projection planaire < 3.5).
 * - Utilise une zone morte (hystérésis) pour éviter tout basculement intempestif pendant l'effort.
 */
export function detectOrientationFromGravity(
  x: number | null | undefined,
  y: number | null | undefined,
  z: number | null | undefined
): ScreenOrientationKind | null {
  if (typeof x !== 'number' || typeof y !== 'number' || !Number.isFinite(x) || !Number.isFinite(y)) {
    return null;
  }
  const ax = Math.abs(x);
  const ay = Math.abs(y);
  const az = typeof z === 'number' && Number.isFinite(z) ? Math.abs(z) : 0;

  // Téléphone posé à plat : conserver l'orientation actuelle
  if (az > 8.2 || Math.hypot(ax, ay) < 3.5) {
    return null;
  }
  if (ax >= 6.0 && ay <= 4.3) {
    return 'landscape';
  }
  if (ay >= 6.0 && ax <= 4.3) {
    return 'portrait';
  }
  return null;
}

/**
 * Fallback de détection physique via les angles d'Euler (`DeviceOrientationEvent`)
 * si `devicemotion` n'est pas émis par le navigateur.
 */
export function detectOrientationFromEuler(
  beta: number | null | undefined,
  gamma: number | null | undefined
): ScreenOrientationKind | null {
  if (typeof beta !== 'number' || typeof gamma !== 'number' || !Number.isFinite(beta) || !Number.isFinite(gamma)) {
    return null;
  }
  const ab = Math.abs(beta);
  const ag = Math.abs(gamma);

  // Appareil posé à plat
  if (ab < 20 && ag < 20) {
    return null;
  }
  if (ag >= 48 && ab <= 38) {
    return 'landscape';
  }
  if (ab >= 50 && ag <= 32) {
    return 'portrait';
  }
  return null;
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
 * - Déverrouillé par défaut (rotation automatique active, y compris pilotée par capteur
 *   de gravité sur Android Chrome en plein écran même si la rotation auto système OS est coupée).
 * - Au verrouillage : fige l'orientation courante via `screen.orientation.lock()` si supporté,
 *   avec fallback propre (`data-orientation-lock` + état applicatif) sur iOS Safari ou hors plein écran.
 * - Préserve l'état de verrouillage lors des transitions plein écran / mode immersif.
 */
export class OrientationLockController {
  private static readonly SENSOR_STABILITY_MS = 300;
  private static readonly SENSOR_COOLDOWN_MS = 600;

  private isLocked = false;
  private lockedOrientation: ScreenOrientationKind | null = null;
  private currentOrientation: ScreenOrientationKind = 'portrait';
  private isNativeLockActive = false;
  private lastPhysicalOrientation: ScreenOrientationKind | null = null;
  private pendingSensorCandidate: ScreenOrientationKind | null = null;
  private pendingSensorSinceMs = 0;
  private lastSensorRotateAtMs = 0;
  private sensorRotateInFlight = false;

  constructor(private readonly env: OrientationEnvironment) {
    this.currentOrientation = detectViewportOrientation(this.env);
  }

  getSnapshot(): OrientationLockSnapshot {
    return {
      isLocked: this.isLocked,
      lockedOrientation: this.lockedOrientation,
      currentOrientation: this.currentOrientation,
      isNativeLockActive: this.isNativeLockActive,
      lastPhysicalOrientation: this.lastPhysicalOrientation,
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
   * Traite une mesure d'orientation physique issue de l'accéléromètre / gyroscope.
   * - Lorsque verrouillé : mémorise seulement l'inclinaison, ne pivote jamais.
   * - Lorsque déverrouillé (rotation automatique) : après stabilisation (>= 300ms),
   *   pilote `screen.orientation.lock('landscape' | 'portrait')` si l'OS n'a pas pivoté
   *   (ex. rotation auto Android désactivée dans les réglages système).
   */
  async handleSensorOrientation(
    detected: ScreenOrientationKind | null,
    nowMs: number = Date.now()
  ): Promise<boolean> {
    if (!detected) {
      return false;
    }

    if (this.pendingSensorCandidate !== detected) {
      this.pendingSensorCandidate = detected;
      this.pendingSensorSinceMs = nowMs;
      return false;
    }

    if (nowMs - this.pendingSensorSinceMs < OrientationLockController.SENSOR_STABILITY_MS) {
      return false;
    }

    this.lastPhysicalOrientation = detected;

    if (this.isLocked) {
      return false;
    }

    this.syncCurrentOrientation();
    if (detected === this.currentOrientation) {
      return false;
    }

    if (
      this.sensorRotateInFlight ||
      (this.lastSensorRotateAtMs > 0 &&
        nowMs - this.lastSensorRotateAtMs < OrientationLockController.SENSOR_COOLDOWN_MS)
    ) {
      return false;
    }

    this.sensorRotateInFlight = true;
    this.lastSensorRotateAtMs = nowMs;
    try {
      const ok = await this.tryNativeLock(detected);
      if (ok) {
        this.currentOrientation = detected;
        return true;
      }
      return false;
    } finally {
      this.sensorRotateInFlight = false;
    }
  }

  /**
   * Aligne immédiatement l'écran sur la dernière orientation physique connue
   * après passage en plein écran natif (si la rotation automatique est active).
   */
  async syncWithPhysicalOrientation(): Promise<boolean> {
    if (this.isLocked || !this.lastPhysicalOrientation) {
      return false;
    }
    this.syncCurrentOrientation();
    if (this.lastPhysicalOrientation === this.currentOrientation) {
      return false;
    }
    const ok = await this.tryNativeLock(this.lastPhysicalOrientation);
    if (ok) {
      this.currentOrientation = this.lastPhysicalOrientation;
    }
    return ok;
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
   * Au déverrouillage, aligne immédiatement l'écran sur l'inclinaison physique si connue.
   */
  async toggle(): Promise<OrientationLockSnapshot> {
    if (this.isLocked) {
      this.unlock();
      await this.syncWithPhysicalOrientation();
      return this.getSnapshot();
    }
    return this.lockCurrentOrientation();
  }

  /**
   * Réapplique le verrouillage natif après entrée en plein écran / mode immersif
   * UNIQUEMENT si l'utilisateur a explicitement activé le verrouillage.
   * Si la rotation automatique est active, aligne plutôt sur l'orientation physique détectée.
   */
  async reapplyIfLocked(): Promise<OrientationLockSnapshot> {
    if (!this.isLocked || !this.lockedOrientation) {
      await this.syncWithPhysicalOrientation();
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

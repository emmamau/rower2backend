import { Injectable, OnDestroy, signal } from '@angular/core';
import {
  OrientationEnvironment,
  OrientationLockController,
  OrientationLockSnapshot,
  ScreenOrientationKind,
} from '../utils/orientation-lock.util';

@Injectable({
  providedIn: 'root',
})
export class OrientationLockService implements OnDestroy {
  private readonly controller: OrientationLockController;
  private readonly onOrientationChangeCallbacks = new Set<(orientation: ScreenOrientationKind) => void>();

  private landscapeMediaQuery: MediaQueryList | null = null;
  private readonly handleViewportEvent = () => {
    const changed = this.controller.syncCurrentOrientation();
    const snap = this.controller.getSnapshot();
    this.syncSignals(snap);
    if (changed) {
      for (const cb of this.onOrientationChangeCallbacks) {
        try {
          cb(snap.currentOrientation);
        } catch {
          // Ne jamais bloquer les autres abonnés
        }
      }
    }
  };

  readonly isLocked = signal<boolean>(false);
  readonly lockedOrientation = signal<ScreenOrientationKind | null>(null);
  readonly currentOrientation = signal<ScreenOrientationKind>('portrait');
  readonly isNativeLockActive = signal<boolean>(false);

  constructor() {
    const env: OrientationEnvironment = {
      getViewportSize: () => {
        if (typeof window === 'undefined') {
          return { width: 0, height: 0 };
        }
        return {
          width: window.innerWidth || document.documentElement?.clientWidth || 0,
          height: window.innerHeight || document.documentElement?.clientHeight || 0,
        };
      },
      matchesLandscapeMedia: () => {
        if (typeof window === 'undefined' || typeof window.matchMedia !== 'function') {
          return null;
        }
        return window.matchMedia('(orientation: landscape)').matches;
      },
      getScreenOrientationType: () => {
        if (typeof screen === 'undefined') return null;
        return (screen as any).orientation?.type ?? null;
      },
      nativeLock: async (orientation: string) => {
        if (typeof screen === 'undefined') {
          throw new Error('Screen API unavailable');
        }
        const orient: any = (screen as any).orientation;
        if (!orient || typeof orient.lock !== 'function') {
          throw new Error('screen.orientation.lock unavailable');
        }
        await orient.lock(orientation);
      },
      nativeUnlock: () => {
        if (typeof screen === 'undefined') return;
        const orient: any = (screen as any).orientation;
        if (orient && typeof orient.unlock === 'function') {
          orient.unlock();
        }
      },
      setDocumentLockAttr: (orientation: ScreenOrientationKind | null) => {
        if (typeof document === 'undefined' || !document.documentElement) return;
        if (orientation) {
          document.documentElement.setAttribute('data-orientation-lock', orientation);
        } else {
          document.documentElement.removeAttribute('data-orientation-lock');
        }
      },
    };

    this.controller = new OrientationLockController(env);
    this.syncSignals(this.controller.getSnapshot());
    this.attachListeners();
  }

  private attachListeners(): void {
    if (typeof window === 'undefined') return;

    window.addEventListener('resize', this.handleViewportEvent, { passive: true });
    window.addEventListener('orientationchange', this.handleViewportEvent, { passive: true });

    try {
      const screenOrient: any = typeof screen !== 'undefined' ? (screen as any).orientation : null;
      if (screenOrient && typeof screenOrient.addEventListener === 'function') {
        screenOrient.addEventListener('change', this.handleViewportEvent);
      }
    } catch {
      // Certains navigateurs ne supportent pas addEventListener sur screen.orientation
    }

    try {
      if (typeof window.matchMedia === 'function') {
        this.landscapeMediaQuery = window.matchMedia('(orientation: landscape)');
        if (typeof this.landscapeMediaQuery.addEventListener === 'function') {
          this.landscapeMediaQuery.addEventListener('change', this.handleViewportEvent);
        } else if (typeof (this.landscapeMediaQuery as any).addListener === 'function') {
          (this.landscapeMediaQuery as any).addListener(this.handleViewportEvent);
        }
      }
    } catch {
      // Fallback déjà assuré par resize + orientationchange
    }
  }

  private syncSignals(snapshot: OrientationLockSnapshot): void {
    this.isLocked.set(snapshot.isLocked);
    this.lockedOrientation.set(snapshot.lockedOrientation);
    this.currentOrientation.set(snapshot.currentOrientation);
    this.isNativeLockActive.set(snapshot.isNativeLockActive);
  }

  onOrientationChange(callback: (orientation: ScreenOrientationKind) => void): () => void {
    this.onOrientationChangeCallbacks.add(callback);
    return () => {
      this.onOrientationChangeCallbacks.delete(callback);
    };
  }

  getSnapshot(): OrientationLockSnapshot {
    return this.controller.getSnapshot();
  }

  async lockCurrentOrientation(explicitTarget?: ScreenOrientationKind): Promise<OrientationLockSnapshot> {
    const snap = await this.controller.lockCurrentOrientation(explicitTarget);
    this.syncSignals(snap);
    return snap;
  }

  unlock(): OrientationLockSnapshot {
    const snap = this.controller.unlock();
    this.syncSignals(snap);
    return snap;
  }

  async toggle(): Promise<OrientationLockSnapshot> {
    const snap = await this.controller.toggle();
    this.syncSignals(snap);
    return snap;
  }

  async reapplyIfLocked(): Promise<OrientationLockSnapshot> {
    const snap = await this.controller.reapplyIfLocked();
    this.syncSignals(snap);
    return snap;
  }

  ngOnDestroy(): void {
    if (typeof window !== 'undefined') {
      window.removeEventListener('resize', this.handleViewportEvent);
      window.removeEventListener('orientationchange', this.handleViewportEvent);
    }
    try {
      const screenOrient: any = typeof screen !== 'undefined' ? (screen as any).orientation : null;
      if (screenOrient && typeof screenOrient.removeEventListener === 'function') {
        screenOrient.removeEventListener('change', this.handleViewportEvent);
      }
    } catch {}
    try {
      if (this.landscapeMediaQuery) {
        if (typeof this.landscapeMediaQuery.removeEventListener === 'function') {
          this.landscapeMediaQuery.removeEventListener('change', this.handleViewportEvent);
        } else if (typeof (this.landscapeMediaQuery as any).removeListener === 'function') {
          (this.landscapeMediaQuery as any).removeListener(this.handleViewportEvent);
        }
      }
    } catch {}
    this.onOrientationChangeCallbacks.clear();
  }
}

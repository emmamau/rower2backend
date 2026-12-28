import { Injectable, signal } from '@angular/core';
import { fr } from '../i18n/locales/fr';

export type SupportedLang = 'fr' | 'en' | 'de' | 'es' | 'it' | 'pt';

export const SUPPORTED_LANGUAGES: { code: SupportedLang; label: string; flag: string }[] = [
  { code: 'fr', label: 'Français', flag: '🇫🇷' },
  { code: 'en', label: 'English', flag: '🇬🇧' },
  { code: 'de', label: 'Deutsch', flag: '🇩🇪' },
  { code: 'es', label: 'Español', flag: '🇪🇸' },
  { code: 'it', label: 'Italiano', flag: '🇮🇹' },
  { code: 'pt', label: 'Português', flag: '🇵🇹' }
];

const SUPPORTED_LANG_CODES = new Set<SupportedLang>(['fr', 'en', 'de', 'es', 'it', 'pt']);

const LOCALE_LOADERS: Record<SupportedLang, () => Promise<Record<string, string>>> = {
  fr: async () => fr,
  en: () => import('../i18n/locales/en').then((m) => m.en),
  de: () => import('../i18n/locales/de').then((m) => m.de),
  es: () => import('../i18n/locales/es').then((m) => m.es),
  it: () => import('../i18n/locales/it').then((m) => m.it),
  pt: () => import('../i18n/locales/pt').then((m) => m.pt)
};

interface ErrorMessageRule {
  patterns: string[];
  key?: string;
  localized?: Record<SupportedLang, string>;
}

const ERROR_MESSAGE_RULES: ErrorMessageRule[] = [
  {
    patterns: [
      'mot de passe actuel est incorrect',
      'mot de passe actuel incorrect',
      'current password is incorrect'
    ],
    key: 'ERR_CURRENT_PWD_INVALID'
  },
  {
    patterns: [
      'doit être différent',
      'must be different',
      'nouveau mot de passe doit être différent'
    ],
    key: 'ERR_NEW_PWD_SAME_AS_CURRENT'
  },
  {
    patterns: [
      'mot de passe incorrect',
      'identifiants invalides',
      'invalid credentials',
      'wrong password',
      'incorrect password',
      'utilisateur introuvable',
      'user not found'
    ],
    key: 'ERR_INVALID_CREDENTIALS'
  },
  {
    patterns: ['login requis', 'identifiant requis', 'username and password required'],
    key: 'ERR_LOGIN_REQUIRED'
  },
  {
    patterns: ['email déjà utilisé', 'email already', 'adresse email déjà'],
    key: 'ERR_EMAIL_ALREADY_USED'
  },
  {
    patterns: ['login déjà utilisé', 'identifiant déjà utilisé', 'username already', 'login already'],
    key: 'ERR_USERNAME_ALREADY_TAKEN'
  },
  {
    patterns: ['salon introuvable', 'salon privé introuvable', 'room not found', 'salon expiré'],
    key: 'ERR_ROOM_NOT_FOUND'
  },
  {
    patterns: ['salon complet', 'room full', 'room is full'],
    key: 'ERR_ROOM_FULL'
  },
  {
    patterns: ['mots de passe ne correspondent pas', 'passwords do not match', "passwords don't match"],
    key: 'ERR_PASSWORDS_DONT_MATCH'
  },
  {
    patterns: ['caractère spécial', 'password policy', 'au moins 8 caractères'],
    key: 'ERR_PASSWORD_POLICY'
  },
  {
    patterns: ['champs obligatoires', 'required fields'],
    key: 'ERR_REQUIRED_FIELDS'
  },
  {
    patterns: ['stripe', 'paiement interrompu', 'payment canceled'],
    key: 'ERR_STRIPE_INTERRUPTED'
  },
  {
    patterns: ['invitation expirée', 'invitation introuvable', 'invite not found'],
    key: 'ERR_INVITE_NOT_FOUND'
  },
  {
    patterns: ['quota', 'limite atteinte', 'limit reached'],
    key: 'ERR_QUOTA_EXCEEDED'
  },
  {
    patterns: ['révoqué', 'revoked', 'banni'],
    key: 'ERR_ACCOUNT_REVOKED'
  },
  {
    patterns: ['non autorisé', 'session expirée', 'unauthorized', 'invalid token', 'token expiré'],
    key: 'ERR_UNAUTHORIZED'
  },
  {
    patterns: ['erreur réseau', 'network error', 'failed to fetch', 'http failure'],
    key: 'ERR_NETWORK_GENERIC'
  }
];

@Injectable({
  providedIn: 'root'
})
export class I18nService {
  private currentLangSignal = signal<SupportedLang>('fr');

  public readonly languages: { code: SupportedLang; label: string; flag: string }[] = SUPPORTED_LANGUAGES;

  // French is bundled synchronously as the guaranteed fallback; other locales are lazy-loaded.
  private readonly translations: Partial<Record<SupportedLang, Record<string, string>>> = {
    fr: {
      ...fr,
      'FULLSCREEN_ENTER': fr['FULLSCREEN_ENTER'],
      'FULLSCREEN_EXIT': fr['FULLSCREEN_EXIT'],
      'FULLSCREEN_ENTER_LABEL': fr['FULLSCREEN_ENTER_LABEL'],
      'FULLSCREEN_EXIT_LABEL': fr['FULLSCREEN_EXIT_LABEL'],
      'SEO_GUIDE_LINK': fr['SEO_GUIDE_LINK'],
      'SEO_TAG': fr['SEO_TAG'],
      'SEO_TITLE': fr['SEO_TITLE'],
      'SEO_LEAD': fr['SEO_LEAD'],
      'BTN_PRIVATE_ROOMS': 'Salons Privés'
    }
  };

  private readonly pendingLocaleLoads = new Map<SupportedLang, Promise<void>>();

  private readonly legacyPrivateRoomLabels: Record<SupportedLang, string> = {
    fr: 'Salons Privés',
    en: 'Private Rooms',
    de: 'Private Räume',
    es: 'Salas Privadas',
    it: 'Stanze Private',
    pt: 'Salas Privadas'
  };

  private preferredLang: SupportedLang = 'fr';

  constructor() {
    if (typeof localStorage !== 'undefined') {
      const saved = localStorage.getItem('rower_app_lang') as SupportedLang;
      if (saved && SUPPORTED_LANG_CODES.has(saved)) {
        this.preferredLang = saved;
        if (this.translations[saved]) {
          this.currentLangSignal.set(saved);
        }
        return;
      }
    }
    if (typeof navigator !== 'undefined') {
      const browserLang = navigator.language?.slice(0, 2).toLowerCase() as SupportedLang;
      if (SUPPORTED_LANG_CODES.has(browserLang)) {
        this.preferredLang = browserLang;
        if (this.translations[browserLang]) {
          this.currentLangSignal.set(browserLang);
        }
      }
    }
  }

  /** Preloads the initial preferred locale (saved or browser language) before first render. */
  async init(): Promise<void> {
    if (this.preferredLang && this.preferredLang !== 'fr') {
      await this.ensureLocaleLoaded(this.preferredLang);
      this.currentLangSignal.set(this.preferredLang);
    }
  }

  /** Dynamically imports a locale chunk once and registers it in memory. */
  async ensureLocaleLoaded(lang: SupportedLang): Promise<void> {
    if (!SUPPORTED_LANG_CODES.has(lang) || this.translations[lang]) {
      return;
    }
    const existing = this.pendingLocaleLoads.get(lang);
    if (existing) {
      return existing;
    }
    const promise = LOCALE_LOADERS[lang]()
      .then((dict) => {
        this.translations[lang] = {
          ...dict,
          'BTN_PRIVATE_ROOMS': this.legacyPrivateRoomLabels[lang]
        };
      })
      .finally(() => {
        this.pendingLocaleLoads.delete(lang);
      });
    this.pendingLocaleLoads.set(lang, promise);
    return promise;
  }

  /** Returns the BCP 47 locale tag matching the currently active language. */
  getIntlLocale(): string {
    const map: Record<SupportedLang, string> = {
      fr: 'fr-FR',
      en: 'en-US',
      de: 'de-DE',
      es: 'es-ES',
      it: 'it-IT',
      pt: 'pt-PT'
    };
    return map[this.currentLangSignal()] || 'en-US';
  }

  /** Returns the currently active language code. */
  getCurrentLang(): SupportedLang {
    return this.currentLangSignal();
  }

  /** Updates the active language signal (lazy-loading the dictionary if needed) and persists the choice in localStorage. */
  setLang(lang: SupportedLang): void {
    if (!SUPPORTED_LANG_CODES.has(lang)) {
      return;
    }
    this.preferredLang = lang;
    if (typeof localStorage !== 'undefined') {
      localStorage.setItem('rower_app_lang', lang);
    }
    if (this.translations[lang]) {
      this.currentLangSignal.set(lang);
      return;
    }
    void this.ensureLocaleLoaded(lang).then(() => {
      if (this.preferredLang === lang) {
        this.currentLangSignal.set(lang);
      }
    });
  }

  /**
   * Translates a key using the fallback chain currentLang -> en -> fr -> key,
   * substituting any `{{param}}` or `{param}` placeholders with provided values.
   */
  t(key: string, params?: Record<string, string | number | null | undefined>): string {
    const lang = this.currentLangSignal();
    let template =
      this.translations[lang]?.[key] ||
      this.translations['en']?.[key] ||
      this.translations['fr']?.[key] ||
      key;

    if (params) {
      for (const [paramKey, paramValue] of Object.entries(params)) {
        const escapedKey = paramKey.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
        const replacement = paramValue === null || paramValue === undefined ? '' : String(paramValue);
        template = template
          .replace(new RegExp(`\\{\\{\\s*${escapedKey}\\s*\\}\\}`, 'g'), () => replacement)
          .replace(new RegExp(`\\{\\s*${escapedKey}\\s*\\}`, 'g'), () => replacement);
      }
    }

    return template;
  }

  /** Formats a countdown duration in seconds using localized time unit abbreviations. */
  formatDetailedCountdown(seconds: number): string {
    const total = Number.isFinite(seconds) ? Math.max(0, Math.floor(seconds)) : 0;
    const days = Math.floor(total / 86400);
    const hours = Math.floor((total % 86400) / 3600);
    const minutes = Math.floor((total % 3600) / 60);
    const secs = total % 60;

    if (total >= 86400) {
      return `${days}${this.t('TIME_DAYS_SHORT')} ${hours}${this.t('TIME_HOURS_SHORT')}`;
    }
    if (total >= 3600) {
      return `${hours}${this.t('TIME_HOURS_SHORT')} ${minutes}${this.t('TIME_MINUTES_SHORT')}`;
    }
    if (total >= 60) {
      return `${minutes}${this.t('TIME_MINUTES_SHORT')} ${secs}${this.t('TIME_SECONDS_SHORT')}`;
    }
    return `${secs}${this.t('TIME_SECONDS_SHORT')}`;
  }

  /** Formats a 1-based leaderboard rank as a localized ordinal (e.g. 1er, 1st, 1º, 1° or 1.). */
  formatRankOrdinal(rank: number): string {
    const n = Math.trunc(rank);
    if (!Number.isFinite(n) || n <= 0) {
      return String(rank);
    }

    if (this.currentLangSignal() === 'en') {
      const mod100 = n % 100;
      if (mod100 >= 11 && mod100 <= 13) {
        return `${n}${this.t('ORDINAL_OTHER_SUFFIX')}`;
      }
      const mod10 = n % 10;
      if (mod10 === 1) return `${n}${this.t('ORDINAL_1_SUFFIX')}`;
      if (mod10 === 2) return `${n}${this.t('ORDINAL_2_SUFFIX')}`;
      if (mod10 === 3) return `${n}${this.t('ORDINAL_3_SUFFIX')}`;
      return `${n}${this.t('ORDINAL_OTHER_SUFFIX')}`;
    }

    if (n === 1) return `${n}${this.t('ORDINAL_1_SUFFIX')}`;
    if (n === 2) return `${n}${this.t('ORDINAL_2_SUFFIX')}`;
    if (n === 3) return `${n}${this.t('ORDINAL_3_SUFFIX')}`;
    return `${n}${this.t('ORDINAL_OTHER_SUFFIX')}`;
  }

  /** Maps error codes or known backend/client messages to localized messages, falling back safely. */
  translateError(error: any): string {
    if (error === null || error === undefined || error === '') {
      return this.t('ERR_GENERIC');
    }

    const code = typeof error === 'object' ? (error?.error?.code || error?.code) : undefined;
    if (typeof code === 'string' && this.translations['fr']?.[code]) {
      return this.t(code);
    }

    const rawMessage =
      typeof error === 'string'
        ? error
        : typeof error?.error === 'string'
          ? error.error
          : error?.error?.message || error?.message || '';

    const normalized = String(rawMessage).trim();
    if (!normalized) {
      return this.t('ERR_GENERIC');
    }

    if (this.translations['fr']?.[normalized]) {
      return this.t(normalized);
    }

    const lower = normalized.toLowerCase();
    const lang = this.currentLangSignal();
    for (const rule of ERROR_MESSAGE_RULES) {
      if (rule.patterns.some((pattern) => lower.includes(pattern))) {
        if (rule.key) {
          return this.t(rule.key);
        }
        if (rule.localized) {
          return rule.localized[lang] || rule.localized['en'] || rule.localized['fr'];
        }
      }
    }

    return normalized;
  }
}

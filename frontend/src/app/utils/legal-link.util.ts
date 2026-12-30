import type { SupportedLang } from '../i18n';

export const SUPPORTED_LEGAL_LANGS: readonly SupportedLang[] = ['fr', 'en', 'de', 'es', 'it', 'pt', 'nl'];

export const LEGAL_ROUTE_SLUGS = [
  'cgu',
  'terms',
  'legal',
  'conditions-generales-utilisation',
  'conditions-generales'
] as const;

export type LegalRouteSlug = (typeof LEGAL_ROUTE_SLUGS)[number];

export interface LegalRouteMatch {
  isLegalPage: boolean;
  lang: SupportedLang | null;
  baseSlug: LegalRouteSlug;
  hasPathLang: boolean;
}

/**
 * Normalizes a candidate language string into a supported language code, or null.
 */
export function normalizeSupportedLang(raw?: string | null): SupportedLang | null {
  if (!raw || typeof raw !== 'string') return null;
  const clean = raw.trim().toLowerCase().slice(0, 2) as SupportedLang;
  return (SUPPORTED_LEGAL_LANGS as readonly string[]).includes(clean) ? clean : null;
}

/**
 * Extracts a valid ?lang=xx parameter from a URL search string.
 */
export function extractQueryLang(search: string): SupportedLang | null {
  if (!search) return null;
  try {
    const params = new URLSearchParams(search);
    return normalizeSupportedLang(params.get('lang'));
  } catch {
    return null;
  }
}

/**
 * Checks whether the current browser location targets the Terms & Conditions (CGU) document
 * directly (e.g. /cgu, /cgu/en, /cgu?lang=en, /terms, /legal, /conditions-generales-utilisation).
 */
export function extractLegalRouteFromLocation(pathname: string, search: string = ''): LegalRouteMatch {
  const cleanPath = (pathname || '/').trim();
  const segs = cleanPath.split('/').filter(Boolean);
  const queryLang = extractQueryLang(search);

  if (segs.length >= 1) {
    const firstSlug = segs[0].toLowerCase() as LegalRouteSlug;
    if ((LEGAL_ROUTE_SLUGS as readonly string[]).includes(firstSlug)) {
      const pathLang = segs.length >= 2 ? normalizeSupportedLang(segs[1]) : null;
      return {
        isLegalPage: true,
        lang: queryLang || pathLang,
        baseSlug: firstSlug,
        hasPathLang: Boolean(pathLang)
      };
    }
  }

  return {
    isLegalPage: false,
    lang: queryLang,
    baseSlug: 'cgu',
    hasPathLang: false
  };
}

/**
 * Builds the canonical direct URL path for the CGU document in the selected language.
 */
export function buildLegalPageUrl(
  lang: SupportedLang,
  currentPathname: string = '/cgu',
  currentHash: string = ''
): string {
  const match = extractLegalRouteFromLocation(currentPathname, '');
  const slug = match.isLegalPage ? match.baseSlug : 'cgu';
  const hash = currentHash || '';
  if (match.isLegalPage && match.hasPathLang) {
    return `/${slug}/${lang}${hash}`;
  }
  return `/${slug}?lang=${lang}${hash}`;
}

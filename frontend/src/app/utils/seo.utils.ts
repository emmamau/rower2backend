export function setRobotsMetaTag(content: 'index, follow' | 'noindex, nofollow'): void {
  if (typeof document === 'undefined') return;
  setMetaTagByName('robots', content);
}

export function setMetaTagByName(name: string, content: string): void {
  if (typeof document === 'undefined') return;
  let meta = document.querySelector<HTMLMetaElement>(`meta[name="${name}"]`);
  if (!meta) {
    meta = document.createElement('meta');
    meta.name = name;
    document.head.appendChild(meta);
  }
  meta.content = content;
}

export function setMetaTagByProperty(property: string, content: string): void {
  if (typeof document === 'undefined') return;
  let meta = document.querySelector<HTMLMetaElement>(`meta[property="${property}"]`);
  if (!meta) {
    meta = document.createElement('meta');
    meta.setAttribute('property', property);
    document.head.appendChild(meta);
  }
  meta.content = content;
}

export interface DocumentSeoMetaOptions {
  lang: string;
  title: string;
  description: string;
  keywords: string;
  ogLocale: string;
  ogDescription: string;
  twitterDescription: string;
  imageAlt: string;
  garminAppUrl?: string;
}

export function syncDocumentSeoMeta(options: DocumentSeoMetaOptions): void {
  if (typeof document === 'undefined') return;
  document.documentElement.lang = options.lang;
  setMetaTagByName('description', options.description);
  setMetaTagByName('keywords', options.keywords);
  setMetaTagByProperty('og:title', options.title);
  setMetaTagByProperty('og:description', options.ogDescription);
  setMetaTagByProperty('og:locale', options.ogLocale);
  setMetaTagByProperty('og:image:alt', options.imageAlt);
  setMetaTagByName('twitter:title', options.title);
  setMetaTagByName('twitter:description', options.twitterDescription);
  setMetaTagByName('twitter:image:alt', options.imageAlt);

  if (options.garminAppUrl) {
    const ldScript = document.querySelector<HTMLScriptElement>('script[type="application/ld+json"]');
    if (ldScript?.textContent) {
      try {
        const data = JSON.parse(ldScript.textContent);
        const appNode = Array.isArray(data?.['@graph'])
          ? data['@graph'].find((n: any) => n?.['@type'] === 'WebApplication')
          : null;
        if (appNode) {
          appNode.downloadUrl = options.garminAppUrl;
          appNode.installUrl = options.garminAppUrl;
          appNode.description = options.description;
          ldScript.textContent = JSON.stringify(data, null, 2);
        }
      } catch {
        // Ignore malformed JSON-LD in non-standard environments
      }
    }
  }
}

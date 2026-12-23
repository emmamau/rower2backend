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

export interface SeoFaqItem {
  question: string;
  answer: string;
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
  mobileAppUrl?: string;
  faqItems?: SeoFaqItem[];
}

export function syncDocumentSeoMeta(options: DocumentSeoMetaOptions): void {
  if (typeof document === 'undefined') return;
  document.documentElement.lang = options.lang;
  setMetaTagByName('description', options.description);
  setMetaTagByName('keywords', options.keywords);
  setMetaTagByProperty('og:title', options.title);
  setMetaTagByProperty('og:description', options.ogDescription);
  setMetaTagByProperty('og:locale', options.ogLocale);
  setMetaTagByProperty('og:site_name', 'RowerRace');
  setMetaTagByProperty('og:image:alt', options.imageAlt);
  setMetaTagByName('twitter:title', options.title);
  setMetaTagByName('twitter:description', options.twitterDescription);
  setMetaTagByName('twitter:image:alt', options.imageAlt);

  const ldScript = document.querySelector<HTMLScriptElement>('script[type="application/ld+json"]');
  if (ldScript?.textContent) {
    try {
      const data = JSON.parse(ldScript.textContent);
      if (Array.isArray(data?.['@graph'])) {
        let changed = false;
        const appNode = data['@graph'].find((n: any) => n?.['@type'] === 'WebApplication');
        if (appNode) {
          appNode.name = 'RowerRace';
          appNode.inLanguage = options.lang;
          appNode.description = options.description;
          appNode.operatingSystem = 'Web, Android, Garmin Connect IQ';
          if (options.mobileAppUrl && options.garminAppUrl) {
            appNode.downloadUrl = [options.mobileAppUrl, options.garminAppUrl];
            appNode.installUrl = [options.mobileAppUrl, options.garminAppUrl];
          } else if (options.garminAppUrl) {
            appNode.downloadUrl = options.garminAppUrl;
            appNode.installUrl = options.garminAppUrl;
          } else if (options.mobileAppUrl) {
            appNode.downloadUrl = options.mobileAppUrl;
            appNode.installUrl = options.mobileAppUrl;
          }
          changed = true;
        }
        if (options.faqItems && options.faqItems.length > 0) {
          const faqNode = data['@graph'].find((n: any) => n?.['@type'] === 'FAQPage');
          if (faqNode) {
            faqNode.inLanguage = options.lang;
            faqNode.mainEntity = options.faqItems.map((item) => ({
              '@type': 'Question',
              name: item.question,
              acceptedAnswer: {
                '@type': 'Answer',
                text: item.answer
              }
            }));
            changed = true;
          }
        }
        if (changed) {
          ldScript.textContent = JSON.stringify(data, null, 2);
        }
      }
    } catch {
      // Ignore malformed JSON-LD in non-standard environments
    }
  }
}

import { Component, HostListener, Input, OnChanges, OnInit, SimpleChanges, inject } from '@angular/core';
import { CommonModule } from '@angular/common';
import { I18nService, SupportedLang } from '../../services/i18n.service';

const STORAGE_KEY = 'rower_infographic_collapsed';
const MOBILE_PORTRAIT_MEDIA_QUERY = '(max-width: 640px) and (orientation: portrait)';
const AVAILABLE_INFOGRAPHIC_LANGS: ReadonlySet<SupportedLang> = new Set([
  'fr',
  'en',
  'de',
  'es',
  'it',
  'pt',
  'nl'
]);

@Component({
  selector: 'app-how-it-works-banner',
  standalone: true,
  imports: [CommonModule],
  templateUrl: './how-it-works-banner.component.html',
  styleUrls: ['./how-it-works-banner.component.css']
})
export class HowItWorksBannerComponent implements OnInit, OnChanges {
  readonly i18n = inject(I18nService);

  @Input() isRegisteredUser = false;
  @Input() isPaired = false;
  @Input() isWatchConfirmed = false;

  isCollapsed = false;
  hasBeenExpanded = false;
  isLightboxOpen = false;
  isLightboxZoomed = false;
  private hasUserPreference = false;

  private get resolvedLang(): SupportedLang {
    const lang = this.i18n.getCurrentLang();
    return AVAILABLE_INFOGRAPHIC_LANGS.has(lang) ? lang : 'en';
  }

  get infographicBannerWebpSrc(): string {
    return `/infographics/how-it-works-${this.resolvedLang}-banner.webp`;
  }

  get infographicHdWebpSrc(): string {
    return `/infographics/how-it-works-${this.resolvedLang}-hd.webp`;
  }

  get infographicSrc(): string {
    return `/infographics/how-it-works-${this.resolvedLang}.jpg`;
  }

  private get shouldAutoCollapse(): boolean {
    if (this.isPaired || this.isWatchConfirmed) {
      return true;
    }
    return this.isMobilePortrait();
  }

  ngOnInit(): void {
    const saved = this.readStoredPreference();
    if (saved !== null) {
      this.hasUserPreference = true;
      this.isCollapsed = saved;
    } else {
      this.isCollapsed = this.shouldAutoCollapse;
    }
    if (!this.isCollapsed) {
      this.hasBeenExpanded = true;
    }
  }

  ngOnChanges(changes: SimpleChanges): void {
    if (
      !this.hasUserPreference &&
      (changes['isRegisteredUser'] || changes['isPaired'] || changes['isWatchConfirmed'])
    ) {
      this.isCollapsed = this.shouldAutoCollapse;
      if (!this.isCollapsed) {
        this.hasBeenExpanded = true;
      }
    }
  }

  toggleCollapse(): void {
    this.isCollapsed = !this.isCollapsed;
    if (!this.isCollapsed) {
      this.hasBeenExpanded = true;
    }
    this.hasUserPreference = true;
    this.saveStoredPreference(this.isCollapsed);
  }

  openLightbox(): void {
    this.isLightboxOpen = true;
    this.isLightboxZoomed = false;
  }

  closeLightbox(): void {
    this.isLightboxOpen = false;
    this.isLightboxZoomed = false;
  }

  toggleLightboxZoom(): void {
    this.isLightboxZoomed = !this.isLightboxZoomed;
  }

  @HostListener('document:keydown.escape')
  onEscapeKey(): void {
    if (this.isLightboxOpen) {
      this.closeLightbox();
    }
  }

  private isMobilePortrait(): boolean {
    if (typeof window === 'undefined' || typeof window.matchMedia !== 'function') {
      return false;
    }
    try {
      return window.matchMedia(MOBILE_PORTRAIT_MEDIA_QUERY).matches;
    } catch {
      return false;
    }
  }

  private readStoredPreference(): boolean | null {
    if (typeof localStorage === 'undefined') {
      return null;
    }
    try {
      const value = localStorage.getItem(STORAGE_KEY);
      if (value === 'true') return true;
      if (value === 'false') return false;
      return null;
    } catch {
      return null;
    }
  }

  private saveStoredPreference(collapsed: boolean): void {
    if (typeof localStorage === 'undefined') {
      return;
    }
    try {
      localStorage.setItem(STORAGE_KEY, String(collapsed));
    } catch {
      // Ignore storage quota or privacy mode errors
    }
  }
}

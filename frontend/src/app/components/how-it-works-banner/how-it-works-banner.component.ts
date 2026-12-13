import { Component, HostListener, Input, OnChanges, OnInit, SimpleChanges, inject } from '@angular/core';
import { CommonModule } from '@angular/common';
import { I18nService, SupportedLang } from '../../services/i18n.service';

const STORAGE_KEY = 'rower_infographic_collapsed';
const AVAILABLE_INFOGRAPHIC_LANGS: ReadonlySet<SupportedLang> = new Set([
  'fr',
  'en',
  'de',
  'es',
  'it',
  'pt'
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
  isLightboxOpen = false;
  private hasUserPreference = false;

  get infographicSrc(): string {
    const lang = this.i18n.getCurrentLang();
    const resolved: SupportedLang = AVAILABLE_INFOGRAPHIC_LANGS.has(lang) ? lang : 'en';
    return `/infographics/how-it-works-${resolved}.jpg`;
  }

  private get shouldAutoCollapse(): boolean {
    return this.isRegisteredUser && (this.isPaired || this.isWatchConfirmed);
  }

  ngOnInit(): void {
    const saved = this.readStoredPreference();
    if (saved !== null) {
      this.hasUserPreference = true;
      this.isCollapsed = saved;
    } else {
      this.isCollapsed = this.shouldAutoCollapse;
    }
  }

  ngOnChanges(changes: SimpleChanges): void {
    if (
      !this.hasUserPreference &&
      (changes['isRegisteredUser'] || changes['isPaired'] || changes['isWatchConfirmed'])
    ) {
      this.isCollapsed = this.shouldAutoCollapse;
    }
  }

  toggleCollapse(): void {
    this.isCollapsed = !this.isCollapsed;
    this.hasUserPreference = true;
    this.saveStoredPreference(this.isCollapsed);
  }

  openLightbox(): void {
    this.isLightboxOpen = true;
  }

  closeLightbox(): void {
    this.isLightboxOpen = false;
  }

  @HostListener('document:keydown.escape')
  onEscapeKey(): void {
    if (this.isLightboxOpen) {
      this.closeLightbox();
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

import { Component, OnInit, Output, EventEmitter, ChangeDetectorRef } from '@angular/core';
import { CommonModule } from '@angular/common';
import { FormsModule } from '@angular/forms';
import { DomSanitizer, SafeHtml } from '@angular/platform-browser';
import {
  AdminService,
  AdminPublicRaceSettings,
  AdminUserItem,
  AdminUserDetailsResponse,
  AdminActiveRoomItem,
  AdminSystemMetricsResponse,
  SubscriptionPlanItem,
  AdminStatsResponse,
  AdminStatsTimelineItem,
  AntiCheatStatusResponse,
  AdminPioneerStatsResponse,
  PioneerUserItem,
  AdminEmailSettings,
  AdminEmailLang,
  AdminEmailTemplateItem,
  AdminSentEmailItem,
  PermanentRoomItem,
  PermanentRoomPayload
} from '../../services/admin.service';
import { I18nService } from '../../services/i18n.service';
import { RaceCanvasModeService, RaceCanvasMode, normalizeRaceCanvasMode } from '../../services/race-canvas-mode.service';
import { setRobotsMetaTag } from '../../utils/seo.utils';
import {
  DEFAULT_OPEN_BEFORE_START_MINUTES,
  MAX_OPEN_BEFORE_START_MINUTES,
  MIN_OPEN_BEFORE_START_MINUTES,
  computePermanentRoomWindow,
  formatOpenWindowMinutes,
  PermanentRoomWindowState,
} from '../../utils/room-validation.util';

@Component({
  selector: 'app-admin-dashboard',
  standalone: true,
  imports: [CommonModule, FormsModule],
  templateUrl: './admin-dashboard.component.html',
  styleUrls: ['./admin-dashboard.component.css']
})
export class AdminDashboardComponent implements OnInit {
  @Output() close = new EventEmitter<void>();

  activeTab: 'public' | 'users' | 'rooms' | 'permanent' | 'plans' | 'system' | 'stats' | 'anticheat' = 'public';

  // Onglet Salons Permanents
  permanentRooms: PermanentRoomItem[] = [];
  isLoadingPermanentRooms = false;
  showPermanentRoomForm = false;
  editingPermanentRoomId: string | null = null;
  permanentRoomRefreshTimer: any = null;
  permanentSceneries = ['nature', 'paris', 'newYork', 'venice', 'cairo', 'london', 'istanbul', 'budapest', 'phnomPenh', 'delft'];
  permanentWeekdayLabels = [
    { value: 1, label: 'Lun' },
    { value: 2, label: 'Mar' },
    { value: 3, label: 'Mer' },
    { value: 4, label: 'Jeu' },
    { value: 5, label: 'Ven' },
    { value: 6, label: 'Sam' },
    { value: 0, label: 'Dim' }
  ];
  permanentForm: PermanentRoomPayload = {
    pinCode: '',
    title: '',
    scenery: 'paris',
    targetDistance: 10000,
    maxDurationMinutes: 60,
    maxParticipants: 100,
    noShowTimeoutMinutes: 120,
    openBeforeStartMinutes: DEFAULT_OPEN_BEFORE_START_MINUTES,
    autoStartEnabled: false,
    isActive: true,
    recurrenceMode: 'weekly',
    weekdays: [0],
    intervalDays: 7,
    timeOfDay: '10:00',
    anchorDate: new Date().toISOString().slice(0, 10),
    timezone: 'Europe/Paris'
  };
  private permanentCountdownTimer: any = null;
  permanentNowMs = Date.now();

  // Feedback notifications
  feedbackMessage = '';
  errorMessage = '';

  // Onglet 7 : Anti-Triche & Mode Tests de Charge
  antiCheatStatus: AntiCheatStatusResponse | null = null;
  loadTestDurationMinutes: number = 120;
  isOpeningLoadTest: boolean = false;
  isTogglingAntiCheat: boolean = false;
  copiedKeyNotice: boolean = false;

  // Onglet 6 : Statistiques & Analyse
  statsPeriod: 'day' | 'week' | 'month' = 'day';
  statsLimit = 30;
  isLoadingStats = false;
  statsData: AdminStatsResponse | null = null;
  statsActiveMetric: 'all' | 'users' | 'subscribers' | 'races' | 'duels' | 'distance' = 'all';

  // Onglet 1 : Courses Publiques
  publicSettings: AdminPublicRaceSettings = {
    isEnabled: true,
    raceDistanceM: 1000,
    maxDurationSec: 600,
    maxPlayers: 6,
    botCount: 2,
    interRaceDelaySec: 120,
    overtakeThresholdM: 5,
    inactivityAbandonSec: 60,
    inactivityAbandonSoloSec: 120,
    inactivityAbandonPublicSec: 60,
    raceCanvasMode: 'follow_camera'
  };
  isCanvasModeSaving = false;
  isPublicLoading = false;
  isPublicSubmitting = false;
  isAbortingPublicRace = false;

  // Onglet 5 : Système - E-mails (Copie cachée BCC)
  emailSettings: AdminEmailSettings = {
    emailBccEnabled: false,
    emailBccAddress: 'contact@rowerrace.com'
  };
  isLoadingEmailSettings = false;
  isSavingEmailSettings = false;

  // Onglet 5 : Système - Mode Test (Rameur virtuel)
  testModeEnabled = false;
  isLoadingTestMode = false;
  isSavingTestMode = false;

  // Onglet 5 : Système - Marquage immergé rowerrace.com (Vue 3D Flutter)
  waterBrandingEnabled = true;
  isLoadingWaterBranding = false;
  isSavingWaterBranding = false;

  // Onglet 5 : Système - Codes promo de bienvenue
  welcomeClubEnabled = true;
  welcomeCompetEnabled = true;
  isLoadingPromoCodes = false;
  isSavingPromoCodes = false;

  // Onglet 2 : Utilisateurs
  usersList: AdminUserItem[] = [];
  searchQuery = '';
  filterRole = '';
  filterTier = '';
  filterStatus = '';
  currentPage = 1;
  pageSize = 20;
  totalPages = 1;
  totalUsers = 0;
  isLoadingUsers = false;

  // Modales Utilisateurs
  userToRevoke: AdminUserItem | null = null;
  isRevokeModalOpen = false;

  userToReset: AdminUserItem | null = null;
  newPasswordInput = '';
  isPasswordModalOpen = false;

  // Modale Rôle Utilisateur
  userToEditRole: AdminUserItem | null = null;
  pendingNewRole: 'ADMIN' | 'USER' = 'USER';
  isRoleModalOpen = false;

  // Modale Quotas Salons Utilisateur
  userToEditQuotas: AdminUserItem | null = null;
  editConcurrentRooms: number | null = null;
  editWeeklyRooms: number | null = null;
  isQuotaModalOpen = false;
  isSavingQuotas = false;

  // Modale Fiche Utilisateur Détaillée
  selectedUserDetail: AdminUserDetailsResponse['user'] | null = null;
  isSelectedUserModalOpen = false;
  isLoadingUserDetails = false;

  // Modale Suppression Utilisateur
  userToDelete: AdminUserItem | null = null;
  isDeleteUserModalOpen = false;
  isDeletingUser = false;

  // Modale Envoi d'e-mail Administrateur vers un joueur
  readonly adminEmailLanguages: { code: AdminEmailLang; label: string }[] = [
    { code: 'fr', label: '🇫🇷 Français (FR)' },
    { code: 'en', label: '🇬🇧 English (EN)' },
    { code: 'de', label: '🇩🇪 Deutsch (DE)' },
    { code: 'es', label: '🇪🇸 Español (ES)' },
    { code: 'it', label: '🇮🇹 Italiano (IT)' },
    { code: 'pt', label: '🇵🇹 Português (PT)' },
    { code: 'nl', label: '🇳🇱 Nederlands (NL)' }
  ];
  isEmailUserModalOpen = false;
  userToEmail: (AdminUserItem & { firstName?: string; language?: string }) | null = null;
  emailComposerTab: 'compose' | 'preview' = 'compose';
  emailTemplatesByLang: Record<AdminEmailLang, AdminEmailTemplateItem[]> | null = null;
  emailContactAddress = 'contact@rowerrace.com';
  emailSelectedLang: AdminEmailLang = 'en';
  emailUserDefaultLang: AdminEmailLang = 'en';
  emailSelectedTemplateKey = 'custom';
  emailSubjectInput = '';
  emailMessageInput = '';
  emailIncludeGreeting = true;
  emailShowCtaSection = false;
  emailCtaTextInput = '';
  emailCtaUrlInput = '';
  emailPreviewSafeHtml: SafeHtml | null = null;
  emailPreviewSubject = '';
  emailPreviewTo = '';
  emailPreviewBcc: string | null = null;
  isLoadingEmailPreview = false;
  isSendingUserEmail = false;
  isSendingTestEmail = false;
  emailModalError = '';
  emailModalSuccess = '';

  // Purge des comptes invités orphelins
  isPurgeModalOpen = false;
  isPurgingUsers = false;
  purgeIncludeWithRaces = false;

  // Onglet 3 : Salons
  activeRoomsList: AdminActiveRoomItem[] = [];
  roomsHistoryList: any[] = [];
  isLoadingRooms = false;
  isTerminatingRoom = false;
  isPurgingRooms = false;

  // Onglet 4 : Offres & Quotas
  plansList: SubscriptionPlanItem[] = [];
  isLoadingPlans = false;
  isPlanModalOpen = false;
  pioneerStats: AdminPioneerStatsResponse | null = null;
  isLoadingPioneer = false;
  editingPlan: SubscriptionPlanItem = {
    code: '',
    name: '',
    description: '',
    priceMonthly: 0,
    priceYearly: 0,
    maxBotsPerRace: 1,
    maxRaceDistanceM: 2000,
    maxPlayersPerRoom: 2,
    maxConcurrentRooms: 1,
    maxRoomsPerWeek: 5,
    canCreateDuel1v1: true,
    canScheduleRaces: false,
    isActive: true
  };
  isEditingExistingPlan = false;

  // Onglet 5 : Supervision & Système
  systemMetrics: AdminSystemMetricsResponse['metrics'] | null = null;
  isLoadingMetrics = false;
  isTriggeringLeague = false;

  constructor(
    private adminService: AdminService,
    private cdr: ChangeDetectorRef,
    public i18n: I18nService,
    private canvasModeService: RaceCanvasModeService,
    private sanitizer: DomSanitizer
  ) {}

  ngOnInit(): void {
    if (typeof document !== 'undefined' && typeof window !== 'undefined' && window.location.pathname.startsWith('/admin')) {
      document.title = this.i18n.t('TITLE_ADMIN');
      setRobotsMetaTag('noindex, nofollow');
    }
    this.loadPublicSettings();
    this.loadPlans();
  }

  setTab(tab: 'public' | 'users' | 'rooms' | 'permanent' | 'plans' | 'system' | 'stats' | 'anticheat'): void {
    this.activeTab = tab;
    this.clearMessages();
    if (this.permanentRoomRefreshTimer && tab !== 'permanent') {
      clearInterval(this.permanentRoomRefreshTimer);
      this.permanentRoomRefreshTimer = null;
    }
    if (this.permanentCountdownTimer && tab !== 'permanent') {
      clearInterval(this.permanentCountdownTimer);
      this.permanentCountdownTimer = null;
    }
    if (tab === 'public') {
      this.loadPublicSettings();
    } else if (tab === 'users') {
      if (this.plansList.length === 0) {
        this.loadPlans();
      }
      this.loadUsers(1);
    } else if (tab === 'rooms') {
      this.loadRooms();
    } else if (tab === 'permanent') {
      this.loadPermanentRooms();
      this.permanentNowMs = Date.now();
      if (!this.permanentRoomRefreshTimer) {
        this.permanentRoomRefreshTimer = setInterval(() => this.loadPermanentRooms(true), 10000);
      }
      if (!this.permanentCountdownTimer) {
        this.permanentCountdownTimer = setInterval(() => {
          this.permanentNowMs = Date.now();
          this.cdr.markForCheck();
        }, 1000);
      }
    } else if (tab === 'plans') {
      this.loadPlans();
    } else if (tab === 'system') {
      this.loadSystemMetrics();
      this.loadEmailSettings();
      this.loadTestModeSettings();
      this.loadWaterBrandingSettings();
      this.loadPromoCodeSettings();
    } else if (tab === 'stats') {
      this.loadStats();
    } else if (tab === 'anticheat') {
      this.loadAntiCheatStatus();
    }
  }

  loadAntiCheatStatus(): void {
    this.adminService.getAntiCheatStatus().subscribe({
      next: (res) => {
        this.antiCheatStatus = res;
      },
      error: (err) => {
        this.errorMessage = this.formatAdminError(err, 'Erreur lors du chargement du statut anti-triche');
      }
    });
  }

  toggleAntiCheatMode(enabled: boolean): void {
    this.isTogglingAntiCheat = true;
    this.adminService.toggleAntiCheat(enabled).subscribe({
      next: (res) => {
        this.antiCheatStatus = res;
        this.feedbackMessage = res.message || this.i18n.t('ADMIN_ANTICHEAT_UPDATED_OK');
        this.isTogglingAntiCheat = false;
      },
      error: (err) => {
        this.errorMessage = this.formatAdminError(err, 'Erreur lors de la bascule anti-triche');
        this.isTogglingAntiCheat = false;
      }
    });
  }

  openLoadTestSession(): void {
    this.isOpeningLoadTest = true;
    this.adminService.openLoadTest(this.loadTestDurationMinutes).subscribe({
      next: (res) => {
        this.antiCheatStatus = res;
        this.feedbackMessage = res.message || this.i18n.t('ADMIN_ANTICHEAT_LOADTEST_OPENED');
        this.isOpeningLoadTest = false;
      },
      error: (err) => {
        this.errorMessage = this.formatAdminError(err, 'Erreur lors de l\'ouverture des tests de charge');
        this.isOpeningLoadTest = false;
      }
    });
  }

  closeLoadTestSession(): void {
    this.adminService.closeLoadTest().subscribe({
      next: (res) => {
        this.antiCheatStatus = res;
        this.feedbackMessage = this.i18n.t('ADMIN_ANTICHEAT_LOADTEST_CLOSED');
      },
      error: (err) => {
        this.errorMessage = this.formatAdminError(err, 'Erreur lors de la fermeture des tests de charge');
      }
    });
  }

  copyLoadTestKey(): void {
    if (this.antiCheatStatus?.loadTestKey) {
      navigator.clipboard.writeText(this.antiCheatStatus.loadTestKey);
      this.copiedKeyNotice = true;
      setTimeout(() => { this.copiedKeyNotice = false; }, 3000);
    }
  }

  resetAntiCheatStats(): void {
    this.adminService.resetAntiCheatStats().subscribe({
      next: (res) => {
        this.antiCheatStatus = res;
        this.feedbackMessage = this.i18n.t('ADMIN_ANTICHEAT_RESET_OK');
      },
      error: (err) => {
        this.errorMessage = this.formatAdminError(err, 'ADMIN_ANTICHEAT_RESET_ERR');
      }
    });
  }

  clearMessages(): void {
    this.feedbackMessage = '';
    this.errorMessage = '';
  }

  onClose(): void {
    this.close.emit();
  }

  private formatAdminError(err: any, fallbackKey: string): string {
    if (err?.error?.code || err?.error?.message || (typeof err?.error === 'string' && err.error.trim())) {
      return this.i18n.translateError(err);
    }
    return this.i18n.t(fallbackKey);
  }

  // ---------------------------------------------------------------------------
  // 1. Courses Publiques
  // ---------------------------------------------------------------------------

  loadPublicSettings(): void {
    this.isPublicLoading = true;
    this.adminService.getPublicRaceSettings().subscribe({
      next: (res) => {
        this.isPublicLoading = false;
        if (res.success && res.settings) {
          this.publicSettings = { ...res.settings };
        }
        this.cdr.markForCheck();
      },
      error: (err) => {
        this.isPublicLoading = false;
        this.errorMessage = this.formatAdminError(err, 'ADMIN_ERR_LOAD_PUBLIC');
        this.cdr.markForCheck();
      }
    });
  }

  get currentCanvasMode(): RaceCanvasMode {
    return this.publicSettings.raceCanvasMode === 'global_fit' ? 'global_fit' : 'follow_camera';
  }

  /** Enregistrement immédiat du mode de rendu du canevas (sans toucher aux autres champs du formulaire) */
  selectCanvasMode(mode: RaceCanvasMode): void {
    if (this.isCanvasModeSaving || mode === this.currentCanvasMode) return;
    const previous = this.currentCanvasMode;
    this.publicSettings = { ...this.publicSettings, raceCanvasMode: mode };
    this.isCanvasModeSaving = true;
    this.clearMessages();
    this.adminService.updatePublicRaceSettings({ raceCanvasMode: mode }).subscribe({
      next: (res) => {
        this.isCanvasModeSaving = false;
        if (res.success) {
          const saved = normalizeRaceCanvasMode(res.settings?.raceCanvasMode) ?? mode;
          this.publicSettings = { ...this.publicSettings, raceCanvasMode: saved };
          this.canvasModeService.set(saved);
          this.feedbackMessage = this.i18n.t('ADMIN_CANVAS_MODE_SAVED', {
            mode: saved === 'follow_camera' ? this.i18n.t('ADMIN_CANVAS_FOLLOW_SHORT') : this.i18n.t('ADMIN_CANVAS_GLOBAL_SHORT')
          });
        }
        this.cdr.markForCheck();
      },
      error: (err) => {
        this.isCanvasModeSaving = false;
        this.publicSettings = { ...this.publicSettings, raceCanvasMode: previous };
        this.errorMessage = this.formatAdminError(err, 'ADMIN_ERR_SAVE_PUBLIC');
        this.cdr.markForCheck();
      }
    });
  }

  savePublicSettings(): void {
    this.isPublicSubmitting = true;
    this.clearMessages();
    this.adminService.updatePublicRaceSettings(this.publicSettings).subscribe({
      next: (res) => {
        this.isPublicSubmitting = false;
        if (res.success) {
          this.feedbackMessage = `✓ ${this.i18n.t('ADMIN_PUBLIC_SAVED_OK')}`;
          this.publicSettings = { ...res.settings };
        }
        this.cdr.markForCheck();
      },
      error: (err) => {
        this.isPublicSubmitting = false;
        this.errorMessage = this.formatAdminError(err, 'ADMIN_ERR_SAVE_PUBLIC');
        this.cdr.markForCheck();
      }
    });
  }

  toggleMasterPublicRaces(): void {
    const target = !this.publicSettings.isEnabled;
    this.clearMessages();
    this.adminService.togglePublicRaces(target).subscribe({
      next: (res) => {
        if (res.success) {
          this.publicSettings.isEnabled = res.isEnabled;
          this.feedbackMessage = res.message;
        }
        this.cdr.markForCheck();
      },
      error: (err) => {
        this.errorMessage = this.formatAdminError(err, 'ADMIN_ERR_TOGGLE_PUBLIC');
        this.cdr.markForCheck();
      }
    });
  }

  abortAndResetPublicRace(): void {
    const confirmed = window.confirm(
      this.i18n.t('ADMIN_PUBLIC_ABORT_CONFIRM')
    );
    if (!confirmed) return;

    this.isAbortingPublicRace = true;
    this.clearMessages();
    this.adminService.abortAndResetPublicRace().subscribe({
      next: (res) => {
        this.isAbortingPublicRace = false;
        if (res.success) {
          this.feedbackMessage = `✓ ${res.message}`;
          this.loadPublicSettings();
        }
        this.cdr.markForCheck();
      },
      error: (err) => {
        this.isAbortingPublicRace = false;
        this.errorMessage = this.formatAdminError(err, 'ADMIN_ERR_ABORT_PUBLIC');
        this.cdr.markForCheck();
      }
    });
  }

  // ---------------------------------------------------------------------------
  // 2. Gestion des Utilisateurs
  // ---------------------------------------------------------------------------

  loadUsers(page: number = 1): void {
    this.currentPage = page;
    this.isLoadingUsers = true;
    this.clearMessages();
    this.adminService.getUsers({
      search: this.searchQuery,
      role: this.filterRole,
      tier: this.filterTier,
      status: this.filterStatus,
      page: this.currentPage,
      limit: this.pageSize
    }).subscribe({
      next: (res) => {
        this.isLoadingUsers = false;
        if (res.success) {
          this.usersList = res.users;
          this.totalUsers = res.total;
          this.totalPages = res.totalPages || 1;
        }
        this.cdr.markForCheck();
      },
      error: (err) => {
        this.isLoadingUsers = false;
        this.errorMessage = this.formatAdminError(err, 'ADMIN_ERR_LOAD_USERS');
        this.cdr.markForCheck();
      }
    });
  }

  openRevokeModal(user: AdminUserItem): void {
    this.userToRevoke = user;
    this.isRevokeModalOpen = true;
  }

  closeRevokeModal(): void {
    this.isRevokeModalOpen = false;
    this.userToRevoke = null;
  }

  confirmRevokeToggle(): void {
    if (!this.userToRevoke) return;
    const targetState = !this.userToRevoke.isRevoked;
    this.adminService.revokeUser(this.userToRevoke.id, targetState).subscribe({
      next: (res) => {
        if (res.success && this.userToRevoke) {
          this.syncUserAcrossViews(this.userToRevoke.id, { isRevoked: targetState });
          this.feedbackMessage = res.message;
        }
        this.closeRevokeModal();
        this.cdr.markForCheck();
      },
      error: (err) => {
        this.errorMessage = this.formatAdminError(err, 'ADMIN_ERR_REVOKE_USER');
        this.closeRevokeModal();
        this.cdr.markForCheck();
      }
    });
  }

  openPasswordModal(user: AdminUserItem): void {
    this.userToReset = user;
    this.newPasswordInput = '';
    this.isPasswordModalOpen = true;
  }

  closePasswordModal(): void {
    this.isPasswordModalOpen = false;
    this.userToReset = null;
    this.newPasswordInput = '';
  }

  confirmPasswordReset(): void {
    if (!this.userToReset || !this.newPasswordInput || this.newPasswordInput.length < 4) {
      alert(this.i18n.t('ADMIN_PWD_ERR_MIN'));
      return;
    }

    this.adminService.resetUserPassword(this.userToReset.id, this.newPasswordInput).subscribe({
      next: (res) => {
        this.feedbackMessage = res.message;
        this.closePasswordModal();
        this.cdr.markForCheck();
      },
      error: (err) => {
        this.errorMessage = this.formatAdminError(err, 'ADMIN_ERR_RESET_PWD');
        this.closePasswordModal();
        this.cdr.markForCheck();
      }
    });
  }

  openRoleModal(user: AdminUserItem, newRole: 'ADMIN' | 'USER'): void {
    if (user.role === newRole) return;
    this.userToEditRole = user;
    this.pendingNewRole = newRole;
    this.isRoleModalOpen = true;
  }

  closeRoleModal(): void {
    this.isRoleModalOpen = false;
    this.userToEditRole = null;
  }

  confirmRoleChange(): void {
    if (!this.userToEditRole) return;
    const user = this.userToEditRole;
    const targetRole = this.pendingNewRole;

    this.adminService.updateUserRole(user.id, targetRole).subscribe({
      next: (res) => {
        if (res.success) {
          this.syncUserAcrossViews(user.id, { role: targetRole });
          this.feedbackMessage = res.message;
          this.syncOwnProfileIfAffected(user.id, { role: targetRole });
        }
        this.closeRoleModal();
        this.cdr.markForCheck();
      },
      error: (err) => {
        this.errorMessage = this.formatAdminError(err, 'ADMIN_ERR_UPDATE_ROLE');
        this.closeRoleModal();
        this.cdr.markForCheck();
      }
    });
  }

  changeUserPlan(user: AdminUserItem, newPlan: string): void {
    const cleanPlan = (newPlan || 'free').trim().toLowerCase();
    if (user.subscriptionTier?.toLowerCase() === cleanPlan) return;
    this.adminService.updateUserPlan(user.id, cleanPlan).subscribe({
      next: (res) => {
        if (res.success) {
          this.syncUserAcrossViews(user.id, { subscriptionTier: cleanPlan });
          this.feedbackMessage = res.message;
          this.syncOwnProfileIfAffected(user.id, { plan: cleanPlan });
        }
        this.cdr.markForCheck();
      },
      error: (err) => {
        this.errorMessage = this.formatAdminError(err, 'ADMIN_ERR_UPDATE_PLAN');
        this.cdr.markForCheck();
      }
    });
  }

  openQuotaModal(user: AdminUserItem): void {
    this.userToEditQuotas = user;
    this.editConcurrentRooms = user.customConcurrentRooms !== undefined ? user.customConcurrentRooms : null;
    this.editWeeklyRooms = user.customWeeklyRooms !== undefined ? user.customWeeklyRooms : null;
    this.isQuotaModalOpen = true;
  }

  closeQuotaModal(): void {
    this.isQuotaModalOpen = false;
    this.userToEditQuotas = null;
    this.editConcurrentRooms = null;
    this.editWeeklyRooms = null;
    this.isSavingQuotas = false;
  }

  confirmQuotaSave(): void {
    if (!this.userToEditQuotas) return;
    const user = this.userToEditQuotas;
    this.isSavingQuotas = true;

    const payload = {
      customConcurrentRooms: this.editConcurrentRooms === null || this.editConcurrentRooms === undefined || (this.editConcurrentRooms as any) === ''
        ? null
        : Math.max(0, Number(this.editConcurrentRooms)),
      customWeeklyRooms: this.editWeeklyRooms === null || this.editWeeklyRooms === undefined || (this.editWeeklyRooms as any) === ''
        ? null
        : Math.max(0, Number(this.editWeeklyRooms))
    };

    this.adminService.updateUserRoomQuotas(user.id, payload).subscribe({
      next: (res) => {
        this.isSavingQuotas = false;
        if (res.success && res.user) {
          this.syncUserAcrossViews(user.id, {
            customConcurrentRooms: res.user.customConcurrentRooms,
            customWeeklyRooms: res.user.customWeeklyRooms
          });
          this.feedbackMessage = res.message;
        }
        this.closeQuotaModal();
        this.cdr.markForCheck();
      },
      error: (err) => {
        this.isSavingQuotas = false;
        this.errorMessage = this.formatAdminError(err, 'ADMIN_ERR_UPDATE_QUOTAS');
        this.closeQuotaModal();
        this.cdr.markForCheck();
      }
    });
  }

  // ---------------------------------------------------------------------------
  // Fiche Utilisateur Détaillée & Suppression
  // ---------------------------------------------------------------------------

  openUserDetailsModal(user: AdminUserItem): void {
    this.selectedUserDetail = null;
    this.isLoadingUserDetails = true;
    this.isSelectedUserModalOpen = true;
    this.clearMessages();

    this.adminService.getUserDetails(user.id).subscribe({
      next: (res) => {
        this.isLoadingUserDetails = false;
        if (res.success && res.user) {
          this.selectedUserDetail = res.user;
        }
        this.cdr.markForCheck();
      },
      error: (err) => {
        this.isLoadingUserDetails = false;
        this.errorMessage = this.formatAdminError(err, 'ADMIN_ERR_LOAD_USER_DETAILS');
        this.cdr.markForCheck();
      }
    });
  }

  closeUserDetailsModal(): void {
    this.isSelectedUserModalOpen = false;
    this.selectedUserDetail = null;
  }

  openDeleteUserModal(user: AdminUserItem): void {
    this.userToDelete = user;
    this.isDeleteUserModalOpen = true;
    this.clearMessages();
  }

  closeDeleteUserModal(): void {
    this.isDeleteUserModalOpen = false;
    this.userToDelete = null;
    this.isDeletingUser = false;
  }

  // ---------------------------------------------------------------------------
  // Envoi d'e-mail Administrateur vers un joueur (Modale + Modèles + Aperçu)
  // ---------------------------------------------------------------------------

  normalizeAdminEmailLang(raw?: string | null): AdminEmailLang {
    const clean = String(raw || '').toLowerCase().trim().split(/[-_]/)[0];
    if (clean === 'fr' || clean === 'en' || clean === 'de' || clean === 'es' || clean === 'it' || clean === 'pt' || clean === 'nl') {
      return clean;
    }
    return 'en';
  }

  getEmailTemplatesForCurrentLang(): AdminEmailTemplateItem[] {
    if (!this.emailTemplatesByLang) return [];
    return this.emailTemplatesByLang[this.emailSelectedLang] || this.emailTemplatesByLang.en || [];
  }

  getAdminSignaturePreview(): string {
    const roles: Record<AdminEmailLang, string> = {
      fr: 'Emma — Webmaster de rowerrace.com',
      en: 'Emma — Webmaster of rowerrace.com',
      de: 'Emma — Webmaster von rowerrace.com',
      es: 'Emma — Webmaster de rowerrace.com',
      it: 'Emma — Webmaster di rowerrace.com',
      pt: 'Emma — Webmaster de rowerrace.com',
      nl: 'Emma — Webmaster van rowerrace.com'
    };
    return roles[this.emailSelectedLang] || roles.en;
  }

  openSendEmailModal(user: (AdminUserItem & { firstName?: string; language?: string }) | null): void {
    if (!user || !user.email) return;
    this.userToEmail = user;
    this.emailUserDefaultLang = this.normalizeAdminEmailLang(user.language);
    this.emailSelectedLang = this.emailUserDefaultLang;
    this.emailSelectedTemplateKey = 'custom';
    this.emailSubjectInput = '';
    this.emailMessageInput = '';
    this.emailIncludeGreeting = true;
    this.emailShowCtaSection = false;
    this.emailCtaTextInput = '';
    this.emailCtaUrlInput = '';
    this.emailComposerTab = 'compose';
    this.emailPreviewSafeHtml = null;
    this.emailPreviewSubject = '';
    this.emailPreviewTo = user.email;
    this.emailPreviewBcc = this.emailContactAddress;
    this.emailModalError = '';
    this.emailModalSuccess = '';
    this.isSendingUserEmail = false;
    this.isSendingTestEmail = false;
    this.isEmailUserModalOpen = true;

    if (!this.emailTemplatesByLang) {
      this.adminService.getAdminEmailTemplates().subscribe({
        next: (res) => {
          if (res.success && res.templates) {
            this.emailTemplatesByLang = res.templates;
            if (res.contactAddress) {
              this.emailContactAddress = res.contactAddress;
            }
          }
          this.cdr.markForCheck();
        },
        error: () => {}
      });
    }
    this.cdr.markForCheck();
  }

  closeSendEmailModal(): void {
    this.isEmailUserModalOpen = false;
    this.userToEmail = null;
    this.emailModalError = '';
    this.emailModalSuccess = '';
    this.emailPreviewSafeHtml = null;
    this.isLoadingEmailPreview = false;
    this.isSendingUserEmail = false;
    this.isSendingTestEmail = false;
  }

  onEmailLanguageChanged(): void {
    if (this.emailSelectedTemplateKey && this.emailSelectedTemplateKey !== 'custom') {
      this.applySelectedEmailTemplate(this.emailSelectedTemplateKey);
    }
    if (this.emailComposerTab === 'preview') {
      this.loadEmailPreview();
    }
  }

  applySelectedEmailTemplate(templateKey: string): void {
    this.emailSelectedTemplateKey = templateKey;
    const list = this.getEmailTemplatesForCurrentLang();
    const tpl = list.find((t) => t.key === templateKey);
    if (!tpl) return;
    if (templateKey === 'custom') {
      return;
    }
    this.emailSubjectInput = tpl.subject || '';
    this.emailMessageInput = tpl.message || '';
    if (tpl.ctaText && tpl.ctaUrl) {
      this.emailShowCtaSection = true;
      this.emailCtaTextInput = tpl.ctaText;
      this.emailCtaUrlInput = tpl.ctaUrl;
    } else {
      this.emailShowCtaSection = false;
      this.emailCtaTextInput = '';
      this.emailCtaUrlInput = '';
    }
    this.emailModalError = '';
    if (this.emailComposerTab === 'preview') {
      this.loadEmailPreview();
    }
  }

  switchEmailComposerTab(tab: 'compose' | 'preview'): void {
    this.emailComposerTab = tab;
    if (tab === 'preview') {
      this.loadEmailPreview();
    }
  }

  loadEmailPreview(): void {
    if (!this.userToEmail) return;
    this.isLoadingEmailPreview = true;
    this.emailModalError = '';
    this.adminService.previewUserEmail(this.userToEmail.id, {
      subject: this.emailSubjectInput.trim(),
      message: this.emailMessageInput.trim(),
      lang: this.emailSelectedLang,
      includeGreeting: this.emailIncludeGreeting,
      ctaText: this.emailShowCtaSection ? this.emailCtaTextInput.trim() : undefined,
      ctaUrl: this.emailShowCtaSection ? this.emailCtaUrlInput.trim() : undefined,
      templateKey: this.emailSelectedTemplateKey
    }).subscribe({
      next: (res) => {
        this.isLoadingEmailPreview = false;
        if (res.success && res.preview) {
          this.emailPreviewSafeHtml = this.sanitizer.bypassSecurityTrustHtml(res.preview.html);
          this.emailPreviewSubject = res.preview.subject;
          this.emailPreviewTo = res.preview.to;
          this.emailPreviewBcc = res.preview.bcc;
        }
        this.cdr.markForCheck();
      },
      error: (err) => {
        this.isLoadingEmailPreview = false;
        this.emailModalError = err?.error?.message || this.i18n.t('ADMIN_EMAIL_ERR_PREVIEW');
        this.cdr.markForCheck();
      }
    });
  }

  submitAdminUserEmail(isTest: boolean): void {
    if (!this.userToEmail || this.isSendingUserEmail || this.isSendingTestEmail) return;
    const subject = this.emailSubjectInput.trim();
    const message = this.emailMessageInput.trim();
    if (!subject || !message) {
      this.emailModalError = this.i18n.t('ADMIN_EMAIL_ERR_REQUIRED');
      return;
    }

    const ctaText = this.emailShowCtaSection ? this.emailCtaTextInput.trim() : '';
    const ctaUrl = this.emailShowCtaSection ? this.emailCtaUrlInput.trim() : '';
    if ((ctaText && !ctaUrl) || (!ctaText && ctaUrl)) {
      this.emailModalError = this.i18n.t('ADMIN_EMAIL_ERR_CTA_INCOMPLETE');
      return;
    }

    this.emailModalError = '';
    this.emailModalSuccess = '';
    if (isTest) {
      this.isSendingTestEmail = true;
    } else {
      this.isSendingUserEmail = true;
    }

    const targetId = this.userToEmail.id;
    this.adminService.sendUserEmail(targetId, {
      subject,
      message,
      lang: this.emailSelectedLang,
      includeGreeting: this.emailIncludeGreeting,
      ctaText: ctaText || undefined,
      ctaUrl: ctaUrl || undefined,
      templateKey: this.emailSelectedTemplateKey,
      isTest
    }).subscribe({
      next: (res) => {
        this.isSendingUserEmail = false;
        this.isSendingTestEmail = false;
        if (res.success && res.sentEmail && this.selectedUserDetail && this.selectedUserDetail.id === targetId) {
          const prev: AdminSentEmailItem[] = this.selectedUserDetail.sentEmails || [];
          this.selectedUserDetail = {
            ...this.selectedUserDetail,
            sentEmails: [res.sentEmail, ...prev].slice(0, 20)
          };
        }
        if (isTest) {
          this.emailModalSuccess = res.message || this.i18n.t('ADMIN_EMAIL_TEST_SENT');
        } else {
          this.feedbackMessage = res.message || this.i18n.t('ADMIN_EMAIL_SENT_SUCCESS');
          this.closeSendEmailModal();
        }
        this.cdr.markForCheck();
      },
      error: (err) => {
        this.isSendingUserEmail = false;
        this.isSendingTestEmail = false;
        this.emailModalError = err?.error?.message || this.i18n.t('ADMIN_EMAIL_ERR_SEND');
        this.cdr.markForCheck();
      }
    });
  }

  confirmDeleteUser(): void {
    if (!this.userToDelete) return;
    const target = this.userToDelete;
    this.isDeletingUser = true;
    this.clearMessages();

    this.adminService.deleteUser(target.id).subscribe({
      next: (res) => {
        this.isDeletingUser = false;
        if (res.success) {
          this.feedbackMessage = res.message || this.i18n.t('ADMIN_USER_DELETE_SUCCESS');
          this.usersList = this.usersList.filter(u => u.id !== target.id);
          this.totalUsers = Math.max(0, this.totalUsers - 1);
          if (this.selectedUserDetail?.id === target.id) {
            this.closeUserDetailsModal();
          }
        }
        this.closeDeleteUserModal();
        this.cdr.markForCheck();
      },
      error: (err) => {
        this.isDeletingUser = false;
        this.errorMessage = this.formatAdminError(err, 'ADMIN_ERR_DELETE_USER');
        this.closeDeleteUserModal();
        this.cdr.markForCheck();
      }
    });
  }

  openPurgeModal(): void {
    this.isPurgeModalOpen = true;
    this.purgeIncludeWithRaces = false;
    this.clearMessages();
  }

  closePurgeModal(): void {
    this.isPurgeModalOpen = false;
    this.isPurgingUsers = false;
  }

  confirmPurgeUsers(): void {
    this.isPurgingUsers = true;
    this.clearMessages();
    this.adminService.purgeAnonymousUsers(this.purgeIncludeWithRaces).subscribe({
      next: (res) => {
        this.isPurgingUsers = false;
        this.closePurgeModal();
        if (res.success) {
          this.feedbackMessage = res.message || this.i18n.t('ADMIN_PURGE_SUCCESS');
          this.loadUsers(1);
        }
        this.cdr.markForCheck();
      },
      error: (err) => {
        this.isPurgingUsers = false;
        this.closePurgeModal();
        this.errorMessage = this.formatAdminError(err, 'ADMIN_ERR_PURGE_USERS');
        this.cdr.markForCheck();
      }
    });
  }

  getDefaultConcurrent(tier?: string): number {
    const t = (tier || 'free').toLowerCase();
    if (t === 'premium' || t === 'pro' || t === 'elite_pro') return 5;
    if (t === 'intermediate' || t === 'standard' || t === 'club') return 3;
    return 1;
  }

  getDefaultWeekly(tier?: string): number {
    const t = (tier || 'free').toLowerCase();
    if (t === 'premium' || t === 'pro' || t === 'elite_pro') return 15;
    if (t === 'intermediate' || t === 'standard' || t === 'club') return 10;
    return 5;
  }

  private syncUserAcrossViews(userId: string, patch: Partial<AdminUserItem>): void {
    const idx = this.usersList.findIndex(item => item.id === userId);
    if (idx !== -1) {
      Object.assign(this.usersList[idx], patch);
    }
    if (this.selectedUserDetail && this.selectedUserDetail.id === userId) {
      Object.assign(this.selectedUserDetail, patch);
    }
  }

  private syncOwnProfileIfAffected(affectedUserId: string, updates: { role?: string; plan?: string }): void {
    if (typeof localStorage === 'undefined') return;
    const myId = localStorage.getItem('rower_user_id') || '';
    const myLogin = localStorage.getItem('rower_user_login') || '';
    const isMe = affectedUserId === myId || affectedUserId === myLogin;
    if (isMe) {
      if (updates.role) {
        localStorage.setItem('rower_user_role', updates.role);
        localStorage.setItem('rower_is_admin', String(updates.role === 'ADMIN'));
      }
      if (updates.plan) {
        localStorage.setItem('rower_is_subscriber', String(updates.plan.toLowerCase() !== 'free'));
      }
    }
  }

  get availablePlanOptions(): { code: string; label: string }[] {
    const list: { code: string; label: string }[] = [];
    const seen = new Set<string>();

    // 1. Offres définies en base (plansList)
    for (const p of this.plansList) {
      if (p.code) {
        const lower = p.code.toLowerCase();
        // Ignorer les codes doublons historiques 'standard' et 'premium'
        if (lower === 'standard' || lower === 'premium') continue;
        if (!seen.has(lower)) {
          seen.add(lower);
          list.push({
            code: lower,
            label: `${p.name} (${p.code})`
          });
        }
      }
    }

    // 2. Offres standards en fallback si non chargées ou complémentaires
    const defaults = [
      { code: 'free', label: `${this.i18n.t('SUB_FREE_TITLE')} (FREE)` },
      { code: 'competitor', label: `${this.i18n.t('SUB_CLUB_TITLE')} (COMPETITOR)` },
      { code: 'club_elite', label: `${this.i18n.t('SUB_PRO_TITLE')} (CLUB_ELITE)` }
    ];

    for (const d of defaults) {
      if (!seen.has(d.code)) {
        seen.add(d.code);
        list.push(d);
      }
    }

    return list;
  }

  // ---------------------------------------------------------------------------
  // 3. Offres & Quotas
  // ---------------------------------------------------------------------------

  loadPlans(): void {
    this.isLoadingPlans = true;
    this.clearMessages();
    this.loadPioneerStats();
    this.adminService.getPlans().subscribe({
      next: (res) => {
        this.isLoadingPlans = false;
        if (res.success && res.plans) {
          this.plansList = res.plans;
        }
        this.cdr.markForCheck();
      },
      error: (err) => {
        this.isLoadingPlans = false;
        this.errorMessage = this.formatAdminError(err, 'ADMIN_ERR_LOAD_PLANS');
        this.cdr.markForCheck();
      }
    });
  }

  openCreatePlanModal(): void {
    this.isEditingExistingPlan = false;
    this.editingPlan = {
      code: '',
      name: '',
      description: '',
      priceMonthly: 0,
      priceYearly: 0,
      maxBotsPerRace: 1,
      maxRaceDistanceM: 2000,
      maxPlayersPerRoom: 2,
      maxConcurrentRooms: 1,
      maxRoomsPerWeek: 5,
      canCreateDuel1v1: true,
      canScheduleRaces: false,
      isActive: true
    };
    this.isPlanModalOpen = true;
  }

  openEditPlanModal(plan: SubscriptionPlanItem): void {
    this.isEditingExistingPlan = true;
    this.editingPlan = { ...plan };
    this.isPlanModalOpen = true;
  }

  closePlanModal(): void {
    this.isPlanModalOpen = false;
  }

  savePlan(): void {
    if (!this.editingPlan.code || !this.editingPlan.name) {
      alert(this.i18n.t('ADMIN_PLAN_ERR_REQUIRED'));
      return;
    }

    if (this.isEditingExistingPlan && this.editingPlan.id) {
      this.adminService.updatePlan(this.editingPlan.id, this.editingPlan).subscribe({
        next: (res) => {
          this.feedbackMessage = res.message;
          this.closePlanModal();
          this.loadPlans();
        },
        error: (err) => {
          this.errorMessage = this.formatAdminError(err, 'ADMIN_ERR_EDIT_PLAN');
          this.closePlanModal();
        }
      });
    } else {
      this.adminService.createPlan(this.editingPlan).subscribe({
        next: (res) => {
          this.feedbackMessage = res.message;
          this.closePlanModal();
          this.loadPlans();
        },
        error: (err) => {
          this.errorMessage = this.formatAdminError(err, 'ADMIN_ERR_CREATE_PLAN');
          this.closePlanModal();
        }
      });
    }
  }

  togglePlanStatus(plan: SubscriptionPlanItem, mode: 'paid' | 'pioneer' = 'paid', targetState?: boolean): void {
    if (!plan || (!plan.id && !plan.code)) return;
    if (String(plan.code || '').toUpperCase() === 'FREE') return;
    const planIdentifier = plan.id || plan.code;
    const currentActive = mode === 'pioneer' ? plan.isPioneerEnabled !== false : Boolean(plan.isActive);
    const newActive = targetState !== undefined ? targetState : !currentActive;

    this.adminService.togglePlan(planIdentifier, newActive, mode).subscribe({
      next: (res) => {
        this.feedbackMessage = res.message;
        if (mode === 'pioneer') {
          plan.isPioneerEnabled = newActive;
        } else {
          plan.isActive = newActive;
        }
        this.cdr.markForCheck();
      },
      error: (err) => {
        this.errorMessage = this.formatAdminError(err, 'ADMIN_ERR_TOGGLE_PLAN');
        this.cdr.markForCheck();
      }
    });
  }

  loadPioneerStats(): void {
    this.isLoadingPioneer = true;
    this.adminService.getPioneerStats().subscribe({
      next: (res) => {
        this.isLoadingPioneer = false;
        if (res && res.success) {
          this.pioneerStats = res;
        }
        this.cdr.markForCheck();
      },
      error: () => {
        this.isLoadingPioneer = false;
        this.cdr.markForCheck();
      }
    });
  }

  // ---------------------------------------------------------------------------
  // Salons (Supervision temps réel & Historique)
  // ---------------------------------------------------------------------------

  loadRooms(): void {
    this.isLoadingRooms = true;
    this.clearMessages();

    this.adminService.getActiveRooms().subscribe({
      next: (res) => {
        this.isLoadingRooms = false;
        if (res.success) {
          this.activeRoomsList = res.rooms || [];
        }
        this.cdr.markForCheck();
      },
      error: (err) => {
        this.isLoadingRooms = false;
        this.errorMessage = this.formatAdminError(err, 'ADMIN_ERR_LOAD_ROOMS');
        this.cdr.markForCheck();
      }
    });

    this.adminService.getRoomsHistory(20).subscribe({
      next: (res) => {
        if (res.success) {
          this.roomsHistoryList = res.rooms || [];
        }
        this.cdr.markForCheck();
      },
      error: () => {}
    });
  }

  terminateRoom(room: AdminActiveRoomItem): void {
    const code = room.code || room.id;
    if (!code) return;
    this.isTerminatingRoom = true;
    this.clearMessages();

    this.adminService.terminateRoom(code).subscribe({
      next: (res) => {
        this.isTerminatingRoom = false;
        if (res.success) {
          this.feedbackMessage = res.message;
          this.activeRoomsList = this.activeRoomsList.filter(r => r.code !== code && r.id !== code);
        }
        this.cdr.markForCheck();
      },
      error: (err) => {
        this.isTerminatingRoom = false;
        this.errorMessage = this.formatAdminError(err, 'ADMIN_ERR_TERMINATE_ROOM');
        this.cdr.markForCheck();
      }
    });
  }

  purgeInactiveRooms(): void {
    this.isPurgingRooms = true;
    this.clearMessages();

    this.adminService.purgeInactiveRooms().subscribe({
      next: (res) => {
        this.isPurgingRooms = false;
        if (res.success) {
          this.feedbackMessage = res.message;
          this.loadRooms();
        }
        this.cdr.markForCheck();
      },
      error: (err) => {
        this.isPurgingRooms = false;
        this.errorMessage = this.formatAdminError(err, 'ADMIN_ERR_PURGE_ROOMS');
        this.cdr.markForCheck();
      }
    });
  }

  // ---------------------------------------------------------------------------
  // Supervision Globale & Système
  // ---------------------------------------------------------------------------

  loadSystemMetrics(): void {
    this.isLoadingMetrics = true;
    this.clearMessages();

    this.adminService.getSystemMetrics().subscribe({
      next: (res) => {
        this.isLoadingMetrics = false;
        if (res.success && res.metrics) {
          this.systemMetrics = res.metrics;
        }
        this.cdr.markForCheck();
      },
      error: (err) => {
        this.isLoadingMetrics = false;
        this.errorMessage = this.formatAdminError(err, 'ADMIN_ERR_LOAD_METRICS');
        this.cdr.markForCheck();
      }
    });
  }

  loadEmailSettings(): void {
    this.isLoadingEmailSettings = true;
    this.adminService.getEmailSettings().subscribe({
      next: (res) => {
        this.isLoadingEmailSettings = false;
        if (res.success && res.settings) {
          this.emailSettings = { ...res.settings };
        }
        this.cdr.markForCheck();
      },
      error: (err) => {
        this.isLoadingEmailSettings = false;
        this.errorMessage = this.formatAdminError(err, 'ADMIN_ERR_LOAD_EMAIL_SETTINGS');
        this.cdr.markForCheck();
      }
    });
  }

  saveEmailSettings(): void {
    const trimmedAddress = (this.emailSettings.emailBccAddress || '').trim();
    const emailRegex = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
    if (!trimmedAddress || !emailRegex.test(trimmedAddress)) {
      this.errorMessage = this.i18n.t('ADMIN_SYS_EMAIL_BCC_INVALID');
      this.cdr.markForCheck();
      return;
    }

    this.isSavingEmailSettings = true;
    this.clearMessages();

    this.adminService.updateEmailSettings({
      emailBccEnabled: Boolean(this.emailSettings.emailBccEnabled),
      emailBccAddress: trimmedAddress
    }).subscribe({
      next: (res) => {
        this.isSavingEmailSettings = false;
        if (res.success && res.settings) {
          this.emailSettings = { ...res.settings };
          this.feedbackMessage = res.message || this.i18n.t('ADMIN_SYS_EMAIL_SAVED');
        }
        this.cdr.markForCheck();
      },
      error: (err) => {
        this.isSavingEmailSettings = false;
        this.errorMessage = this.formatAdminError(err, 'ADMIN_ERR_SAVE_EMAIL_SETTINGS');
        this.cdr.markForCheck();
      }
    });
  }

  loadTestModeSettings(): void {
    this.isLoadingTestMode = true;
    this.adminService.getTestModeSettings().subscribe({
      next: (res) => {
        this.isLoadingTestMode = false;
        if (res.success && res.settings) {
          this.testModeEnabled = Boolean(res.settings.testModeEnabled);
        }
        this.cdr.markForCheck();
      },
      error: () => {
        this.isLoadingTestMode = false;
        this.cdr.markForCheck();
      }
    });
  }

  toggleTestMode(nextValue: boolean): void {
    this.isSavingTestMode = true;
    this.clearMessages();
    this.adminService.updateTestModeSettings(nextValue).subscribe({
      next: (res) => {
        this.isSavingTestMode = false;
        if (res.success && res.settings) {
          this.testModeEnabled = Boolean(res.settings.testModeEnabled);
          this.feedbackMessage = res.message || (this.testModeEnabled ? this.i18n.t('ADMIN_TEST_MODE_SAVED_ON') : this.i18n.t('ADMIN_TEST_MODE_SAVED_OFF'));
        }
        this.cdr.markForCheck();
      },
      error: (err) => {
        this.isSavingTestMode = false;
        this.errorMessage = this.formatAdminError(err, 'ADMIN_ERR_GENERIC');
        this.cdr.markForCheck();
      }
    });
  }

  loadWaterBrandingSettings(): void {
    this.isLoadingWaterBranding = true;
    this.adminService.getWaterBrandingSettings().subscribe({
      next: (res) => {
        this.isLoadingWaterBranding = false;
        if (res.success && res.settings) {
          this.waterBrandingEnabled = Boolean(res.settings.waterBrandingEnabled);
        }
        this.cdr.markForCheck();
      },
      error: () => {
        this.isLoadingWaterBranding = false;
        this.cdr.markForCheck();
      }
    });
  }

  toggleWaterBranding(nextValue: boolean): void {
    this.isSavingWaterBranding = true;
    this.clearMessages();
    this.adminService.updateWaterBrandingSettings(nextValue).subscribe({
      next: (res) => {
        this.isSavingWaterBranding = false;
        if (res.success && res.settings) {
          this.waterBrandingEnabled = Boolean(res.settings.waterBrandingEnabled);
          this.feedbackMessage =
            res.message ||
            (this.waterBrandingEnabled
              ? this.i18n.t('ADMIN_WATER_BRANDING_SAVED_ON')
              : this.i18n.t('ADMIN_WATER_BRANDING_SAVED_OFF'));
        }
        this.cdr.markForCheck();
      },
      error: (err) => {
        this.isSavingWaterBranding = false;
        this.errorMessage = this.formatAdminError(err, 'ADMIN_ERR_GENERIC');
        this.cdr.markForCheck();
      }
    });
  }

  loadPromoCodeSettings(): void {
    this.isLoadingPromoCodes = true;
    this.adminService.getPromoCodeSettings().subscribe({
      next: (res) => {
        this.isLoadingPromoCodes = false;
        if (res.success && res.settings) {
          this.welcomeClubEnabled = Boolean(res.settings.welcomeClubEnabled);
          this.welcomeCompetEnabled = Boolean(res.settings.welcomeCompetEnabled);
        }
        this.cdr.markForCheck();
      },
      error: () => {
        this.isLoadingPromoCodes = false;
        this.cdr.markForCheck();
      }
    });
  }

  togglePromoCode(code: 'WELCOME_CLUB' | 'WELCOME_COMPET', nextValue: boolean): void {
    this.isSavingPromoCodes = true;
    this.clearMessages();
    const payload = code === 'WELCOME_CLUB'
      ? { welcomeClubEnabled: nextValue }
      : { welcomeCompetEnabled: nextValue };
    this.adminService.updatePromoCodeSettings(payload).subscribe({
      next: (res) => {
        this.isSavingPromoCodes = false;
        if (res.success && res.settings) {
          this.welcomeClubEnabled = Boolean(res.settings.welcomeClubEnabled);
          this.welcomeCompetEnabled = Boolean(res.settings.welcomeCompetEnabled);
          this.feedbackMessage = res.message || this.i18n.t('ADMIN_PROMO_UPDATED_OK');
        }
        this.cdr.markForCheck();
      },
      error: (err) => {
        this.isSavingPromoCodes = false;
        this.errorMessage = this.formatAdminError(err, 'ADMIN_ERR_GENERIC');
        this.cdr.markForCheck();
      }
    });
  }

  toggleUserTester(user: AdminUserItem): void {
    const nextIsTester = !user.isTester;
    this.clearMessages();
    this.adminService.updateUserTester(user.id, nextIsTester).subscribe({
      next: (res) => {
        if (res.success) {
          this.syncUserAcrossViews(user.id, { isTester: nextIsTester });
          this.feedbackMessage = res.message;
        }
        this.cdr.markForCheck();
      },
      error: (err) => {
        this.errorMessage = this.formatAdminError(err, 'ADMIN_ERR_GENERIC');
        this.cdr.markForCheck();
      }
    });
  }

  triggerLeagueCycle(): void {
    this.isTriggeringLeague = true;
    this.clearMessages();

    this.adminService.triggerLeagueCycle().subscribe({
      next: (res) => {
        this.isTriggeringLeague = false;
        if (res.success) {
          this.feedbackMessage = res.message;
        }
        this.cdr.markForCheck();
      },
      error: (err) => {
        this.isTriggeringLeague = false;
        this.errorMessage = this.formatAdminError(err, 'ADMIN_ERR_TRIGGER_LEAGUE');
        this.cdr.markForCheck();
      }
    });
  }

  // ---------------------------------------------------------------------------
  // 6. Statistiques & Analyse de la Plateforme
  // ---------------------------------------------------------------------------

  loadStats(): void {
    this.isLoadingStats = true;
    this.clearMessages();

    this.adminService.getPlatformStats(this.statsPeriod, this.statsLimit).subscribe({
      next: (res) => {
        this.isLoadingStats = false;
        if (res.success) {
          this.statsData = res;
        }
        this.cdr.markForCheck();
      },
      error: (err) => {
        this.isLoadingStats = false;
        this.errorMessage = this.formatAdminError(err, 'ADMIN_ERR_LOAD_STATS');
        this.cdr.markForCheck();
      }
    });
  }

  setStatsPeriod(period: 'day' | 'week' | 'month'): void {
    if (this.statsPeriod === period && this.statsData) return;
    this.statsPeriod = period;
    this.statsLimit = period === 'day' ? 30 : 12;
    this.loadStats();
  }

  getMaxTimelineValue(metricKey: keyof AdminStatsTimelineItem): number {
    if (!this.statsData || !this.statsData.timeline.length) return 1;
    let max = 0;
    for (const item of this.statsData.timeline) {
      const val = Number(item[metricKey] || 0);
      if (val > max) max = val;
    }
    return max > 0 ? max : 1;
  }

  getBarHeightPercent(val: number, max: number): number {
    if (!val || val <= 0) return 4;
    const pct = Math.round((val / max) * 100);
    return Math.max(6, Math.min(100, pct));
  }

  exportStatsCsv(): void {
    if (!this.statsData || !this.statsData.timeline.length) return;
    const header = [
      this.i18n.t('ADMIN_CSV_PERIOD'),
      this.i18n.t('ADMIN_CSV_START_DATE'),
      this.i18n.t('ADMIN_CSV_END_DATE'),
      this.i18n.t('ADMIN_CSV_NEW_USERS'),
      this.i18n.t('ADMIN_CSV_NEW_SUBS'),
      this.i18n.t('ADMIN_CSV_PUBLIC_RACES'),
      this.i18n.t('ADMIN_CSV_PRIVATE_ROOMS'),
      this.i18n.t('ADMIN_CSV_DUELS_COMPLETED'),
      this.i18n.t('ADMIN_CSV_PARTICIPANTS'),
      this.i18n.t('ADMIN_CSV_DISTANCE_KM')
    ].join(';');

    const rows = this.statsData.timeline.map((item) =>
      [
        `"${item.label}"`,
        `"${item.startDate}"`,
        `"${item.endDate}"`,
        item.newUsers,
        item.newSubscribers,
        item.publicRaces,
        item.privateRooms,
        item.duelsCompleted,
        item.participants,
        item.distanceKm
      ].join(';')
    );

    const csvContent = '\uFEFF' + [header, ...rows].join('\r\n');
    const blob = new Blob([csvContent], { type: 'text/csv;charset=utf-8;' });
    const url = URL.createObjectURL(blob);
    const link = document.createElement('a');
    link.setAttribute('href', url);
    link.setAttribute('download', `rowerrace-stats-${this.statsPeriod}-${Date.now()}.csv`);
    document.body.appendChild(link);
    link.click();
    document.body.removeChild(link);
    URL.revokeObjectURL(url);
  }

  exportStatsJson(): void {
    if (!this.statsData) return;
    const jsonString = JSON.stringify(this.statsData, null, 2);
    const blob = new Blob([jsonString], { type: 'application/json' });
    const url = URL.createObjectURL(blob);
    const link = document.createElement('a');
    link.setAttribute('href', url);
    link.setAttribute('download', `rowerrace-stats-${this.statsPeriod}-${Date.now()}.json`);
    document.body.appendChild(link);
    link.click();
    document.body.removeChild(link);
    URL.revokeObjectURL(url);
  }

  // =========================================================================
  // Salons privés permanents (réservés à l'administrateur)
  // =========================================================================

  loadPermanentRooms(silent = false): void {
    if (!silent) this.isLoadingPermanentRooms = true;
    this.adminService.getPermanentRooms().subscribe({
      next: (res) => {
        this.permanentRooms = res.rooms || [];
        this.isLoadingPermanentRooms = false;
        this.cdr.markForCheck();
      },
      error: (err) => {
        if (!silent) {
          this.errorMessage = err?.error?.message || 'Erreur lors du chargement des salons permanents.';
        }
        this.isLoadingPermanentRooms = false;
        this.cdr.markForCheck();
      }
    });
  }

  openCreatePermanentRoom(): void {
    this.editingPermanentRoomId = null;
    this.permanentForm = {
      pinCode: '',
      title: '',
      scenery: 'paris',
      targetDistance: 10000,
      maxDurationMinutes: 60,
      maxParticipants: 100,
      noShowTimeoutMinutes: 120,
      openBeforeStartMinutes: DEFAULT_OPEN_BEFORE_START_MINUTES,
      autoStartEnabled: false,
      isActive: true,
      recurrenceMode: 'weekly',
      weekdays: [0],
      intervalDays: 7,
      timeOfDay: '10:00',
      anchorDate: new Date().toISOString().slice(0, 10),
      timezone: 'Europe/Paris'
    };
    this.showPermanentRoomForm = true;
    this.clearMessages();
  }

  openEditPermanentRoom(room: PermanentRoomItem): void {
    this.editingPermanentRoomId = room.id;
    this.permanentForm = {
      pinCode: room.pinCode,
      title: room.title,
      scenery: room.scenery,
      targetDistance: room.targetDistance,
      maxDurationMinutes: room.maxDurationMinutes,
      maxParticipants: room.maxParticipants,
      noShowTimeoutMinutes: room.noShowTimeoutMinutes || 120,
      openBeforeStartMinutes: room.openBeforeStartMinutes ?? DEFAULT_OPEN_BEFORE_START_MINUTES,
      autoStartEnabled: Boolean(room.autoStartEnabled),
      isActive: room.isActive,
      recurrenceMode: room.recurrenceMode,
      weekdays: Array.isArray(room.weekdays) ? [...room.weekdays] : [0],
      intervalDays: room.intervalDays || 7,
      timeOfDay: room.timeOfDay || '10:00',
      anchorDate: room.anchorDate || new Date().toISOString().slice(0, 10),
      timezone: room.timezone || 'Europe/Paris'
    };
    this.showPermanentRoomForm = true;
    this.clearMessages();
  }

  cancelPermanentRoomForm(): void {
    this.showPermanentRoomForm = false;
    this.editingPermanentRoomId = null;
  }

  togglePermanentWeekday(dayValue: number): void {
    const current = Array.isArray(this.permanentForm.weekdays) ? [...this.permanentForm.weekdays] : [];
    const idx = current.indexOf(dayValue);
    if (idx >= 0) {
      if (current.length > 1) current.splice(idx, 1);
    } else {
      current.push(dayValue);
    }
    this.permanentForm.weekdays = current.sort((a, b) => a - b);
  }

  isPermanentWeekdaySelected(dayValue: number): boolean {
    return Array.isArray(this.permanentForm.weekdays) && this.permanentForm.weekdays.includes(dayValue);
  }

  savePermanentRoom(): void {
    this.clearMessages();
    const rawWindow = this.permanentForm.openBeforeStartMinutes ?? DEFAULT_OPEN_BEFORE_START_MINUTES;
    if (
      !Number.isInteger(Number(rawWindow)) ||
      Number(rawWindow) < MIN_OPEN_BEFORE_START_MINUTES ||
      Number(rawWindow) > MAX_OPEN_BEFORE_START_MINUTES
    ) {
      this.errorMessage = `La fenêtre d'ouverture doit être un entier compris entre ${MIN_OPEN_BEFORE_START_MINUTES} et ${MAX_OPEN_BEFORE_START_MINUTES} minutes.`;
      return;
    }
    this.permanentForm.openBeforeStartMinutes = Number(rawWindow);
    if (!this.editingPermanentRoomId) {
      const cleanPin = (this.permanentForm.pinCode || '').trim().toUpperCase();
      if (!/^[A-Z0-9]{5}$/.test(cleanPin)) {
        this.errorMessage = 'Le code PIN doit contenir exactement 5 caractères alphanumériques (A-Z, 0-9).';
        return;
      }
      this.permanentForm.pinCode = cleanPin;
      this.adminService.createPermanentRoom(this.permanentForm).subscribe({
        next: (res) => {
          this.feedbackMessage = res.message || 'Salon permanent créé.';
          this.showPermanentRoomForm = false;
          this.loadPermanentRooms();
        },
        error: (err) => {
          this.errorMessage = err?.error?.message || 'Erreur lors de la création.';
          this.cdr.markForCheck();
        }
      });
    } else {
      const { pinCode: _ignorePin, ...patch } = this.permanentForm;
      this.adminService.updatePermanentRoom(this.editingPermanentRoomId, patch).subscribe({
        next: (res) => {
          this.feedbackMessage = res.message || 'Salon permanent mis à jour.';
          this.showPermanentRoomForm = false;
          this.editingPermanentRoomId = null;
          this.loadPermanentRooms();
        },
        error: (err) => {
          this.errorMessage = err?.error?.message || 'Erreur lors de la mise à jour.';
          this.cdr.markForCheck();
        }
      });
    }
  }

  togglePermanentRoomActive(room: PermanentRoomItem): void {
    this.clearMessages();
    this.adminService.togglePermanentRoom(room.id, !room.isActive).subscribe({
      next: (res) => {
        this.feedbackMessage = res.message;
        this.loadPermanentRooms();
      },
      error: (err) => {
        this.errorMessage = err?.error?.message || 'Erreur lors du changement de statut.';
        this.cdr.markForCheck();
      }
    });
  }

  startPermanentRoomRace(room: PermanentRoomItem): void {
    this.clearMessages();
    if (!confirm(`Lancer le départ de « ${room.title} » (${room.connectedCount} participant(s)) ?\nUn décompte obligatoire de 15 secondes va démarrer.`)) {
      return;
    }
    this.adminService.startPermanentRoom(room.id).subscribe({
      next: (res) => {
        this.feedbackMessage = res.message || 'Décompte de 15 secondes lancé !';
        this.loadPermanentRooms();
      },
      error: (err) => {
        this.errorMessage = err?.error?.message || 'Impossible de lancer le départ.';
        this.cdr.markForCheck();
      }
    });
  }

  skipPermanentRoomNext(room: PermanentRoomItem): void {
    this.clearMessages();
    if (!confirm(`Annuler la session en attente et programmer la prochaine occurrence de « ${room.title} » ?`)) {
      return;
    }
    this.adminService.skipPermanentRoomOccurrence(room.id).subscribe({
      next: (res) => {
        this.feedbackMessage = res.message || 'Prochaine occurrence programmée.';
        this.loadPermanentRooms();
      },
      error: (err) => {
        this.errorMessage = err?.error?.message || 'Erreur lors de la reprogrammation.';
        this.cdr.markForCheck();
      }
    });
  }

  deletePermanentRoom(room: PermanentRoomItem): void {
    this.clearMessages();
    if (!confirm(`Supprimer définitivement le salon permanent « ${room.title} » (PIN ${room.pinCode}) ?\n\nLe PIN sera libéré, mais l'historique et les classements des courses passées seront conservés.`)) {
      return;
    }
    this.adminService.deletePermanentRoom(room.id).subscribe({
      next: (res) => {
        this.feedbackMessage = res.message || 'Salon permanent supprimé.';
        this.loadPermanentRooms();
      },
      error: (err) => {
        this.errorMessage = err?.error?.message || 'Erreur lors de la suppression.';
        this.cdr.markForCheck();
      }
    });
  }

  copyPermanentText(text: string, label: string): void {
    if (navigator?.clipboard?.writeText) {
      navigator.clipboard.writeText(text).then(() => {
        this.feedbackMessage = `${label} copié : ${text}`;
        this.cdr.markForCheck();
      }).catch(() => {
        this.feedbackMessage = `${label} : ${text}`;
        this.cdr.markForCheck();
      });
    } else {
      this.feedbackMessage = `${label} : ${text}`;
      this.cdr.markForCheck();
    }
  }

  formatPermanentOpenWindow(minutes?: number | null): string {
    return formatOpenWindowMinutes(minutes ?? DEFAULT_OPEN_BEFORE_START_MINUTES);
  }

  getPermanentRoomWindowState(room: PermanentRoomItem): PermanentRoomWindowState {
    if (!room.isActive) return 'locked';
    if (room.windowState) return room.windowState;
    return computePermanentRoomWindow(
      room.opensAt ?? room.nextStartAt,
      room.openBeforeStartMinutes,
      Date.now(),
      room.currentRaceStatus
    ).state;
  }

  getPermanentRoomStatusLabel(room: PermanentRoomItem): string {
    if (!room.isActive) return 'DÉSACTIVÉ';
    const state = this.getPermanentRoomWindowState(room);
    if (room.currentRaceStatus === 'COUNTDOWN' || room.currentRaceStatus === 'RUNNING') {
      return 'DÉPART DONNÉ';
    }
    if (state === 'open') return 'OUVERT (EN ATTENTE)';
    if (state === 'before_window') return 'AVANT OUVERTURE';
    return 'FERMÉ';
  }

  getPermanentRoomRecurrenceLabel(room: PermanentRoomItem): string {
    if (room.recurrenceMode === 'interval_days') {
      return `Tous les ${room.intervalDays || 7} j à ${room.timeOfDay}`;
    }
    const dayNames: Record<number, string> = { 0: 'Dim', 1: 'Lun', 2: 'Mar', 3: 'Mer', 4: 'Jeu', 5: 'Ven', 6: 'Sam' };
    const days = (room.weekdays || []).map((d) => dayNames[d] ?? d).join(', ');
    return `${days} à ${room.timeOfDay}`;
  }

  getPermanentAutoStartLocalTime(room: PermanentRoomItem): string {
    if (!room.autoStartEnabled || !room.lockedAt) return '';
    const d = new Date(room.lockedAt);
    if (Number.isNaN(d.getTime())) return '';
    try {
      return new Intl.DateTimeFormat('fr-FR', {
        hour: '2-digit',
        minute: '2-digit',
      }).format(d);
    } catch {
      return '';
    }
  }

  getPermanentAutoStartCountdown(room: PermanentRoomItem): string {
    if (!room.autoStartEnabled || room.currentRaceStatus !== 'LOBBY' || !room.lockedAt) return '';
    const lockedMs = new Date(room.lockedAt).getTime();
    if (Number.isNaN(lockedMs)) return '';
    const remainingSec = Math.ceil((lockedMs - this.permanentNowMs) / 1000);
    if (remainingSec <= 0) return 'imminent';
    const h = Math.floor(remainingSec / 3600);
    const m = Math.floor((remainingSec % 3600) / 60);
    const s = remainingSec % 60;
    if (h > 0) return `dans ${h}h ${String(m).padStart(2, '0')}m`;
    if (m > 0) return `dans ${m}m ${String(s).padStart(2, '0')}s`;
    return `dans ${s}s`;
  }
}

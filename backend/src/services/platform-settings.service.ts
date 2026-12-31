/**
 * Cache mémoire des paramètres globaux de la plateforme (ex: mode test / rameur virtuel).
 * Synchronisé au démarrage par AdminInitService et lors des mises à jour AdminController.
 */
class PlatformSettingsService {
  private testModeEnabled = false;
  private welcomeClubEnabled = true;
  private welcomeCompetEnabled = true;
  private waterBrandingEnabled = true;

  public isTestModeEnabled(): boolean {
    return this.testModeEnabled;
  }

  public setTestModeEnabled(enabled: boolean): void {
    this.testModeEnabled = Boolean(enabled);
  }

  public isWelcomeClubEnabled(): boolean {
    return this.welcomeClubEnabled;
  }

  public setWelcomeClubEnabled(enabled: boolean): void {
    this.welcomeClubEnabled = Boolean(enabled);
  }

  public isWelcomeCompetEnabled(): boolean {
    return this.welcomeCompetEnabled;
  }

  public setWelcomeCompetEnabled(enabled: boolean): void {
    this.welcomeCompetEnabled = Boolean(enabled);
  }

  public isWaterBrandingEnabled(): boolean {
    return this.waterBrandingEnabled;
  }

  public setWaterBrandingEnabled(enabled: boolean): void {
    this.waterBrandingEnabled = Boolean(enabled);
  }
}

const platformSettingsService = new PlatformSettingsService();
export default platformSettingsService;

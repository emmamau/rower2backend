/**
 * Cache mémoire des paramètres globaux de la plateforme (ex: mode test / rameur virtuel).
 * Synchronisé au démarrage par AdminInitService et lors des mises à jour AdminController.
 */
class PlatformSettingsService {
  private testModeEnabled = false;

  public isTestModeEnabled(): boolean {
    return this.testModeEnabled;
  }

  public setTestModeEnabled(enabled: boolean): void {
    this.testModeEnabled = Boolean(enabled);
  }
}

const platformSettingsService = new PlatformSettingsService();
export default platformSettingsService;

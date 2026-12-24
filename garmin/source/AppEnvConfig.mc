import Toybox.Lang;

// Auto-generated / switched by garmin/build-store.ps1 (-Env dev|prod).
// Defaults strictly to DEV so unconfigured builds never hit production.
module AppEnvConfig {
    function getEnv() as String {
        return "dev";
    }

    function getBaseUrl() as String {
        return "https://rowerrace-api-dev.onrender.com";
    }
}

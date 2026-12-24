export type AppEnvironment = "dev" | "production";

export interface DatabaseConfig {
  host: string;
  port: string;
  user: string;
  password: string;
  bdname: string;
}

export interface AppConfig {
  appEnv: AppEnvironment;
  isDevEnv: boolean;
  frontendUrl: string;
  corsOrigins: string[];
  BDD: DatabaseConfig;
  defaultRaceDistanceMeters: number;
  raceIntervalMinutes: number;
}

function resolveAppEnv(): AppEnvironment {
  const raw = (process.env.APP_ENV || "").trim().toLowerCase();
  if (raw === "dev" || raw === "development" || raw === "staging") {
    return "dev";
  }
  if (raw === "prod" || raw === "production") {
    return "production";
  }
  return process.env.NODE_ENV === "production" ? "production" : "dev";
}

function resolveDefaultFrontendUrl(appEnv: AppEnvironment): string {
  if (appEnv === "production") {
    return "https://rowerrace.com";
  }
  return process.env.RENDER
    ? "https://rowerrace-web-dev.onrender.com"
    : "http://localhost:4200";
}

function resolveCorsOrigins(appEnv: AppEnvironment, frontendUrl: string): string[] {
  const raw = (process.env.CORS_ORIGINS || "").trim();
  if (raw) {
    return raw
      .split(",")
      .map((o) => o.trim().replace(/\/+$/, ""))
      .filter(Boolean);
  }
  if (appEnv === "production") {
    return Array.from(
      new Set([
        frontendUrl,
        "https://rowerrace.com",
        "https://www.rowerrace.com",
        "https://rower-dashboard-frontend.onrender.com",
      ])
    );
  }
  return Array.from(
    new Set([
      frontendUrl,
      "https://rowerrace-web-dev.onrender.com",
      "http://localhost:4200",
      "http://127.0.0.1:4200",
    ])
  );
}

const appEnv = resolveAppEnv();
const frontendUrl = (process.env.FRONTEND_URL || resolveDefaultFrontendUrl(appEnv))
  .trim()
  .replace(/\/+$/, "");
const corsOrigins = resolveCorsOrigins(appEnv, frontendUrl);

export const config: AppConfig = {
  appEnv,
  isDevEnv: appEnv === "dev",
  frontendUrl,
  corsOrigins,
  BDD: {
    host: process.env.DB_HOST || "localhost",
    port: process.env.DB_PORT || "5432",
    user: process.env.DB_USER || "rower_user",
    password: process.env.DB_PASSWORD || "rower_password",
    bdname: process.env.DB_NAME || "rower_db",
  },
  defaultRaceDistanceMeters: Number(process.env.DEFAULT_RACE_DISTANCE) || 10000,
  raceIntervalMinutes: Number(process.env.RACE_INTERVAL_MINUTES) || 15,
};

/**
 * Checks whether an HTTP/WebSocket Origin header is permitted.
 * Native clients (Garmin, Flutter, curl, health checks) omit Origin and are allowed.
 */
export function isOriginAllowed(origin: string | undefined): boolean {
  if (!origin) return true;
  const normalized = origin.trim().replace(/\/+$/, "");
  if (config.corsOrigins.includes("*")) return true;
  return config.corsOrigins.includes(normalized);
}

export const { BDD } = config;
export default config;

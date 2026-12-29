const test = require("node:test");
const assert = require("node:assert/strict");
const http = require("node:http");
const express = require("express");

const initStravaRoutes = require("../dist/routes/strava.routes").default;
const initUserRoutes = require("../dist/routes/user.routes").default;
const db = require("../dist/models").default;
const userStore = require("../dist/services/user-store.service").default;
const JwtService = require("../dist/services/jwt.service").default;
const stravaService = require("../dist/services/strava.service").default;
const {
  isStravaEnabled,
  encryptStravaToken,
  decryptStravaToken,
} = require("../dist/services/strava.service");
const { buildRowingTcxXml } = require("../dist/utils/strava-tcx.util");

const origClientId = process.env.STRAVA_CLIENT_ID;
const origClientSecret = process.env.STRAVA_CLIENT_SECRET;
const origEnabled = process.env.STRAVA_ENABLED;

function restoreEnv() {
  if (origClientId === undefined) delete process.env.STRAVA_CLIENT_ID;
  else process.env.STRAVA_CLIENT_ID = origClientId;
  if (origClientSecret === undefined) delete process.env.STRAVA_CLIENT_SECRET;
  else process.env.STRAVA_CLIENT_SECRET = origClientSecret;
  if (origEnabled === undefined) delete process.env.STRAVA_ENABLED;
  else process.env.STRAVA_ENABLED = origEnabled;
}

test.after(async () => {
  restoreEnv();
  stravaService.resetFetchImplementation();
  stravaService.clearInMemoryStore();
  if (db?.sequelize?.close) {
    await db.sequelize.close().catch(() => {});
  }
});

function createTestServer() {
  const app = express();
  app.use(express.json());
  initUserRoutes(app);
  initStravaRoutes(app);
  const server = http.createServer(app);
  return new Promise((resolve) => {
    server.listen(0, "127.0.0.1", () => {
      const addr = server.address();
      resolve({
        server,
        baseUrl: `http://127.0.0.1:${addr.port}`,
        close: () =>
          new Promise((resClose) => {
            server.close(() => resClose());
          }),
      });
    });
  });
}

test("1. Strava is strictly DISABLED and hidden by default when env credentials are unset", async () => {
  delete process.env.STRAVA_CLIENT_ID;
  delete process.env.STRAVA_CLIENT_SECRET;
  delete process.env.STRAVA_ENABLED;
  stravaService.clearInMemoryStore();

  assert.equal(isStravaEnabled(), false);

  const ctx = await createTestServer();
  try {
    const statusRes = await fetch(`${ctx.baseUrl}/api/integrations/strava/status`);
    assert.equal(statusRes.status, 200);
    const statusData = await statusRes.json();
    assert.equal(statusData.enabled, false);
    assert.equal(statusData.configured, false);
    assert.equal(statusData.connected, false);

    const uid = `strava_off_${Date.now()}`;
    await userStore.createUser({ id: uid, login: uid, name: "Off User", email: `${uid}@example.com` });
    const token = JwtService.sign({ userId: uid, login: uid, role: "USER" });

    const authUrlRes = await fetch(`${ctx.baseUrl}/api/integrations/strava/auth-url`, {
      headers: { Authorization: `Bearer ${token}` },
    });
    assert.equal(authUrlRes.status, 503);

    const autoSyncRes = await stravaService.handleFinishedActivityAutoSync({
      raceId: "RACE_OFF",
      userId: uid,
      targetDistance: 2000,
      netDistance: 2000,
      elapsedTime: 450,
    });
    assert.equal(autoSyncRes.success, false);
    assert.equal(autoSyncRes.skipped, true);
    assert.equal(autoSyncRes.reason, "strava_disabled");
  } finally {
    await ctx.close();
  }
});

test("2. Token encryption (AES-256-GCM) and HMAC OAuth state signing/verification", () => {
  process.env.STRAVA_CLIENT_ID = "123456";
  process.env.STRAVA_CLIENT_SECRET = "secret_xyz_test";

  const plain = "strava_access_token_super_secret_value";
  const enc = encryptStravaToken(plain);
  assert.ok(enc.startsWith("v1:"));
  assert.notEqual(enc, plain);
  assert.equal(decryptStravaToken(enc), plain);

  const state = stravaService.signOAuthState({
    userId: "alice",
    platform: "mobile",
    returnUrl: "https://rowerrace.com/app/account",
  });
  const verified = stravaService.verifyOAuthState(state);
  assert.ok(verified);
  assert.equal(verified.userId, "alice");
  assert.equal(verified.platform, "mobile");

  // Tampered state must be rejected
  assert.equal(stravaService.verifyOAuthState(`${state}tampered`), null);
  assert.equal(stravaService.verifyOAuthState("invalid"), null);
});

test("3. buildRowingTcxXml outputs valid TCX with Watts, HR, Cadence, Distance, Calories", () => {
  const xml = buildRowingTcxXml({
    activityName: "RowerRace Solo 2000m",
    description: "Indoor rowing session",
    startedAt: new Date("2026-12-29T08:00:00Z"),
    elapsedSeconds: 420,
    distanceMeters: 2000,
    calories: 145,
    avgHeartRate: 158,
    maxHeartRate: 176,
    avgPower: 215,
    avgStrokeRate: 28,
    samples: [
      { t: 0, d: 0, p: 180, v: 15.0, pace: 120, spm: 26, hr: 132, kcal: 0, kj: 0 },
      { t: 210, d: 1000, p: 220, v: 17.2, pace: 105, spm: 28, hr: 160, kcal: 72, kj: 46 },
      { t: 420, d: 2000, p: 245, v: 18.0, pace: 100, spm: 30, hr: 176, kcal: 145, kj: 90 },
    ],
  });

  assert.ok(xml.includes("<TrainingCenterDatabase"));
  assert.ok(xml.includes('Sport="Other"'));
  assert.ok(xml.includes("<DistanceMeters>2000</DistanceMeters>"));
  assert.ok(xml.includes("<Calories>145</Calories>"));
  assert.ok(xml.includes("<ns3:Watts>220</ns3:Watts>"));
  assert.ok(xml.includes("<HeartRateBpm><Value>176</Value></HeartRateBpm>"));
  assert.ok(xml.includes("<Cadence>28</Cadence>"));
  assert.ok(xml.includes("<ns3:AvgWatts>215</ns3:AvgWatts>"));
});

test("4. Full OAuth2 link, auto-sync TCX upload with token refresh, Mode Test exclusion, anti-duplicate, manual upload & disconnect", async () => {
  process.env.STRAVA_CLIENT_ID = "98765";
  process.env.STRAVA_CLIENT_SECRET = "super_strava_secret";
  delete process.env.STRAVA_ENABLED;
  stravaService.clearInMemoryStore();

  const calls = [];
  stravaService.setFetchImplementation(async (url, init) => {
    const u = String(url);
    calls.push({ url: u, method: init?.method || "GET", headers: init?.headers, body: init?.body });

    if (u.includes("/oauth/token")) {
      const parsed = JSON.parse(String(init?.body || "{}"));
      if (parsed.grant_type === "authorization_code") {
        return new Response(
          JSON.stringify({
            access_token: "acc_initial_1",
            refresh_token: "ref_initial_1",
            expires_at: Math.floor(Date.now() / 1000) - 60, // Déjà expiré pour tester le refresh auto !
            athlete: { id: 424242, firstname: "Emma", lastname: "Racer", username: "emmaracer" },
          }),
          { status: 200, headers: { "Content-Type": "application/json" } }
        );
      }
      if (parsed.grant_type === "refresh_token") {
        return new Response(
          JSON.stringify({
            access_token: "acc_refreshed_2",
            refresh_token: "ref_refreshed_2",
            expires_at: Math.floor(Date.now() / 1000) + 21600,
          }),
          { status: 200, headers: { "Content-Type": "application/json" } }
        );
      }
    }

    if (u.includes("/api/v3/uploads")) {
      return new Response(
        JSON.stringify({ id: 777001, id_str: "777001", activity_id: 999888, status: "Your activity is ready." }),
        { status: 201, headers: { "Content-Type": "application/json" } }
      );
    }

    if (u.includes("/api/v3/activities")) {
      return new Response(
        JSON.stringify({ id: 888777 }),
        { status: 201, headers: { "Content-Type": "application/json" } }
      );
    }

    if (u.includes("/oauth/deauthorize")) {
      return new Response(JSON.stringify({ access_token: "revoked" }), { status: 200 });
    }

    return new Response("Not Found", { status: 404 });
  });

  const ctx = await createTestServer();
  try {
    const uid = `strava_user_${Date.now()}`;
    await userStore.createUser({ id: uid, login: uid, name: "Emma", email: `${uid}@example.com` });
    const token = JwtService.sign({ userId: uid, login: uid, role: "USER" });

    // A. Auth URL
    const authRes = await fetch(
      `${ctx.baseUrl}/api/integrations/strava/auth-url?platform=web&returnUrl=${encodeURIComponent("https://rowerrace.com/")}`,
      { headers: { Authorization: `Bearer ${token}` } }
    );
    assert.equal(authRes.status, 200);
    const authData = await authRes.json();
    assert.equal(authData.success, true);
    assert.ok(authData.authorizeUrl.startsWith("https://www.strava.com/oauth/authorize?"));
    const parsedUrl = new URL(authData.authorizeUrl);
    const state = parsedUrl.searchParams.get("state");
    assert.ok(state);

    // B. OAuth callback exchanges code & redirects with ?strava=connected
    const cbRes = await fetch(
      `${ctx.baseUrl}/api/integrations/strava/callback?code=strava_code_abc&state=${encodeURIComponent(state)}`,
      { redirect: "manual" }
    );
    assert.equal(cbRes.status, 302);
    assert.ok((cbRes.headers.get("location") || "").includes("strava=connected"));

    // C. Status shows connected
    const stRes = await fetch(`${ctx.baseUrl}/api/integrations/strava/status`, {
      headers: { Authorization: `Bearer ${token}` },
    });
    const stData = await stRes.json();
    assert.equal(stData.enabled, true);
    assert.equal(stData.connected, true);
    assert.equal(stData.athleteName, "Emma Racer");
    assert.equal(stData.autoSync, true);

    // D. Mode Test (simulated) MUST be excluded
    const simResult = await stravaService.handleFinishedActivityAutoSync({
      raceId: `RACE_SIM_${Date.now()}`,
      userId: uid,
      targetDistance: 2000,
      netDistance: 2000,
      elapsedTime: 420,
      isSimulated: true,
    });
    assert.equal(simResult.success, false);
    assert.equal(simResult.reason, "simulated_excluded");

    // E. Real finished activity triggers automatic token refresh + TCX upload
    const realRaceId = `RACE_REAL_${Date.now()}`;
    const realRes = await stravaService.handleFinishedActivityAutoSync({
      raceId: realRaceId,
      raceTitle: "Paris 2000m",
      raceMode: "race",
      userId: uid,
      targetDistance: 2000,
      netDistance: 2000,
      elapsedTime: 420,
      avgPower: 220,
      avgPace: 105,
      avgStrokeRate: 28,
      avgHeartRate: 162,
      maxHeartRate: 178,
      totalEnergy: 150,
      finalRank: 1,
      isSimulated: false,
      samples: [
        { t: 0, d: 0, p: 200, v: 16, pace: 112, spm: 27, hr: 140, kcal: 0, kj: 0 },
        { t: 420, d: 2000, p: 230, v: 17.5, pace: 103, spm: 29, hr: 178, kcal: 150, kj: 92 },
      ],
    });
    assert.equal(realRes.success, true);
    assert.equal(realRes.mode, "tcx");
    assert.equal(realRes.stravaActivityId, "999888");
    assert.ok(calls.some((c) => c.url.includes("/oauth/token") && String(c.body).includes("refresh_token")));
    assert.ok(calls.some((c) => c.url.includes("/api/v3/uploads")));

    // F. Anti-duplicate protection prevents double upload of same activity
    const dupRes = await stravaService.handleFinishedActivityAutoSync({
      raceId: realRaceId,
      userId: uid,
      targetDistance: 2000,
      netDistance: 2000,
      elapsedTime: 420,
      isSimulated: false,
    });
    assert.equal(dupRes.success, true);
    assert.equal(dupRes.alreadySynced, true);

    // G. Disable autoSync -> auto-sync skips, manual summary upload succeeds
    const prefRes = await fetch(`${ctx.baseUrl}/api/integrations/strava/preferences`, {
      method: "PUT",
      headers: { "Content-Type": "application/json", Authorization: `Bearer ${token}` },
      body: JSON.stringify({ autoSync: false }),
    });
    assert.equal(prefRes.status, 200);
    const prefData = await prefRes.json();
    assert.equal(prefData.autoSync, false);

    const manualRaceId = `RACE_MAN_${Date.now()}`;
    userStore.recordActivity({
      id: `${manualRaceId}_${uid}`,
      activityId: manualRaceId,
      userId: uid,
      raceMode: "solo",
      targetDistance: 1000,
      netDistance: 1000,
      elapsedTime: 220,
      avgPower: 210,
      avgPace: 110,
      avgStrokeRate: 27,
      status: "finished",
      isBot: false,
      isSimulated: false,
    });

    const skippedAuto = await stravaService.handleFinishedActivityAutoSync({
      raceId: manualRaceId,
      userId: uid,
      targetDistance: 1000,
      netDistance: 1000,
      elapsedTime: 220,
    });
    assert.equal(skippedAuto.skipped, true);
    assert.equal(skippedAuto.reason, "auto_sync_disabled");

    const manualRes = await fetch(
      `${ctx.baseUrl}/api/integrations/strava/activities/${encodeURIComponent(manualRaceId)}/upload`,
      { method: "POST", headers: { Authorization: `Bearer ${token}` } }
    );
    assert.equal(manualRes.status, 200);
    const manualData = await manualRes.json();
    assert.equal(manualData.success, true);
    assert.equal(manualData.mode, "summary");
    assert.equal(manualData.stravaActivityId, "888777");

    // H. Disconnect revokes & clears connection
    const discRes = await fetch(`${ctx.baseUrl}/api/integrations/strava`, {
      method: "DELETE",
      headers: { Authorization: `Bearer ${token}` },
    });
    assert.equal(discRes.status, 200);
    const discData = await discRes.json();
    assert.equal(discData.connected, false);
    assert.ok(calls.some((c) => c.url.includes("/oauth/deauthorize")));
  } finally {
    stravaService.resetFetchImplementation();
    restoreEnv();
    await ctx.close();
  }
});

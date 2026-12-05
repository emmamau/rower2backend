const test = require("node:test");
const assert = require("node:assert/strict");
const http = require("node:http");
const express = require("express");

const initUserRoutes = require("../dist/routes/user.routes").default;
const initAdminRoutes = require("../dist/routes/admin.routes").default;
const initSubscriptionRoutes = require("../dist/routes/subscription.routes").default;
const db = require("../dist/models").default;
const JwtService = require("../dist/services/jwt.service").default;
const platformSettingsService = require("../dist/services/platform-settings.service").default;
const userStore = require("../dist/services/user-store.service").default;
const emailService = require("../dist/services/email.service").default;
const promoTrialService = require("../dist/services/promo-trial.service").default;

test.after(async () => {
  platformSettingsService.setWelcomeClubEnabled(true);
  platformSettingsService.setWelcomeCompetEnabled(true);
  if (db?.sequelize?.close) {
    await db.sequelize.close().catch(() => {});
  }
});

function createTestServer() {
  const app = express();
  app.use(express.json());
  initUserRoutes(app);
  initAdminRoutes(app);
  initSubscriptionRoutes(app);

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

function buildRegisterPayload(suffix, extra = {}) {
  return {
    nom: "Dupont",
    prenom: "Jean",
    anneeNaissance: 1995,
    sexe: "M",
    pays: "France",
    login: `promo_u_${suffix}`,
    email: `promo_u_${suffix}@example.com`,
    password: "StrongPassword123!",
    ...extra,
  };
}

test("1. Registration with WELCOME_CLUB and WELCOME_COMPET grants 1-month free trial", async () => {
  const ctx = await createTestServer();
  try {
    const s1 = `${Date.now()}_1`;
    const resClub = await fetch(`${ctx.baseUrl}/api/user/register`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(buildRegisterPayload(s1, { promoCode: " welcome_club " })),
    });
    assert.equal(resClub.status, 201);
    const jsonClub = await resClub.json();
    assert.equal(jsonClub.success, true);
    assert.equal(jsonClub.user.subscriptionTier, "club_elite");
    assert.equal(jsonClub.user.subscriptionStatus, "trial");
    assert.equal(jsonClub.user.isSubscriber, true);
    assert.equal(jsonClub.user.promoCodeUsed, "WELCOME_CLUB");
    assert.equal(jsonClub.user.isTrialActive, true);
    assert.ok(new Date(jsonClub.user.trialExpiresAt).getTime() > Date.now() + 25 * 24 * 60 * 60 * 1000);

    const s2 = `${Date.now()}_2`;
    const resCompet = await fetch(`${ctx.baseUrl}/api/user/register`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(buildRegisterPayload(s2, { promoCode: "WELCOME_COMPET" })),
    });
    assert.equal(resCompet.status, 201);
    const jsonCompet = await resCompet.json();
    assert.equal(jsonCompet.success, true);
    assert.equal(jsonCompet.user.subscriptionTier, "competitor");
    assert.equal(jsonCompet.user.subscriptionStatus, "trial");
    assert.equal(jsonCompet.user.isSubscriber, true);
    assert.equal(jsonCompet.user.promoCodeUsed, "WELCOME_COMPET");
    assert.equal(jsonCompet.user.isTrialActive, true);
  } finally {
    await ctx.close();
  }
});

test("2. Invalid promo code blocks registration with 400", async () => {
  const ctx = await createTestServer();
  try {
    const s = `${Date.now()}_bad`;
    const res = await fetch(`${ctx.baseUrl}/api/user/register`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(buildRegisterPayload(s, { promoCode: "NOPE_CODE" })),
    });
    assert.equal(res.status, 400);
    const json = await res.json();
    assert.equal(json.success, false);

    const created = await userStore.findUser(`promo_u_${s}`);
    assert.equal(created, null);
  } finally {
    await ctx.close();
  }
});

test("3. Admin can disable/enable WELCOME_CLUB and WELCOME_COMPET", async () => {
  const ctx = await createTestServer();
  try {
    const suffix = Date.now();
    const adminUser = await userStore.createUser({
      id: `admin_pc_${suffix}`,
      login: `admin_pc_${suffix}`,
      email: `admin_pc_${suffix}@example.com`,
      role: "ADMIN",
      isAdmin: true,
      isSubscriber: true,
    });
    const adminToken = JwtService.sign({
      userId: adminUser.id,
      login: adminUser.login,
      role: "ADMIN",
      isRevoked: false,
    });

    const putRes = await fetch(`${ctx.baseUrl}/api/admin/promo-codes/settings`, {
      method: "PUT",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${adminToken}`,
      },
      body: JSON.stringify({ welcomeClubEnabled: false, welcomeCompetEnabled: true }),
    });
    assert.equal(putRes.status, 200);
    const putJson = await putRes.json();
    assert.equal(putJson.settings.welcomeClubEnabled, false);
    assert.equal(putJson.settings.welcomeCompetEnabled, true);

    const blockedRes = await fetch(`${ctx.baseUrl}/api/user/register`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(buildRegisterPayload(`${suffix}_dis`, { promoCode: "WELCOME_CLUB" })),
    });
    assert.equal(blockedRes.status, 400);

    // Re-enable
    const reEnableRes = await fetch(`${ctx.baseUrl}/api/admin/promo-codes/settings`, {
      method: "PUT",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${adminToken}`,
      },
      body: JSON.stringify({ welcomeClubEnabled: true }),
    });
    assert.equal(reEnableRes.status, 200);
    assert.equal(platformSettingsService.isWelcomeClubEnabled(), true);
  } finally {
    await ctx.close();
  }
});

test("4. Expired trial downgrades to free and sends expiration email", async () => {
  const ctx = await createTestServer();
  try {
    emailService.clearLog();
    const s = `${Date.now()}_exp`;
    const pastDate = new Date(Date.now() - 2 * 24 * 60 * 60 * 1000);
    const user = await userStore.createUser({
      id: `promo_exp_${s}`,
      login: `promo_exp_${s}`,
      name: "Test Exp",
      email: `promo_exp_${s}@example.com`,
      subscriptionTier: "club_elite",
      subscriptionStatus: "trial",
      isSubscriber: true,
      promoCodeUsed: "WELCOME_CLUB",
      trialTier: "club_elite",
      trialStartedAt: new Date(Date.now() - 32 * 24 * 60 * 60 * 1000),
      trialExpiresAt: pastDate,
    });

    const statusRes = await fetch(`${ctx.baseUrl}/api/v1/subscriptions/status/${user.id}`);
    assert.equal(statusRes.status, 200);
    const statusJson = await statusRes.json();
    assert.equal(statusJson.tier, "free");
    assert.equal(statusJson.isSubscriber, false);
    assert.equal(statusJson.isTrialActive, false);
    assert.equal(statusJson.promoCodeUsed, "WELCOME_CLUB");

    // Wait briefly for fire-and-forget email log
    await new Promise((r) => setTimeout(r, 50));
    const sent = emailService.getSentEmails().filter((e) => e.to === user.email);
    assert.ok(sent.length >= 1, "Expiration email should be sent");
  } finally {
    await ctx.close();
  }
});

test("5. Subscribing during trial replaces trial immediately while preserving promoCodeUsed", async () => {
  const ctx = await createTestServer();
  try {
    const s = `${Date.now()}_sub`;
    const futureDate = promoTrialService.addMonths(new Date(), 1);
    const user = await userStore.createUser({
      id: `promo_sub_${s}`,
      login: `promo_sub_${s}`,
      name: "Test Sub",
      email: `promo_sub_${s}@example.com`,
      subscriptionTier: "competitor",
      subscriptionStatus: "trial",
      isSubscriber: true,
      promoCodeUsed: "WELCOME_COMPET",
      trialTier: "competitor",
      trialStartedAt: new Date(),
      trialExpiresAt: futureDate,
    });

    const simRes = await fetch(`${ctx.baseUrl}/api/v1/subscriptions/simulate-checkout`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ userId: user.id, tier: "club_elite" }),
    });
    assert.equal(simRes.status, 200);

    const statusRes = await fetch(`${ctx.baseUrl}/api/v1/subscriptions/status/${user.id}`);
    const statusJson = await statusRes.json();
    assert.equal(statusJson.tier, "club_elite");
    assert.equal(statusJson.status, "active");
    assert.equal(statusJson.isSubscriber, true);
    assert.equal(statusJson.isTrialActive, false);
    assert.equal(statusJson.promoCodeUsed, "WELCOME_COMPET");
  } finally {
    await ctx.close();
  }
});

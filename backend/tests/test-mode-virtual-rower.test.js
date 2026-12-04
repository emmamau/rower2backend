const test = require("node:test");
const assert = require("node:assert/strict");
const http = require("node:http");
const express = require("express");

const initAdminRoutes = require("../dist/routes/admin.routes").default;
const initAuthRoutes = require("../dist/routes/auth.routes").default;
const initTelemetryRoutes = require("../dist/routes/telemetry.routes").default;
const db = require("../dist/models").default;
const JwtService = require("../dist/services/jwt.service").default;
const platformSettingsService = require("../dist/services/platform-settings.service").default;
const userStore = require("../dist/services/user-store.service").default;

test.after(async () => {
  platformSettingsService.setTestModeEnabled(false);
  if (db?.sequelize?.close) {
    await db.sequelize.close().catch(() => {});
  }
});

function createTestServer() {
  const app = express();
  app.use(express.json());
  initAdminRoutes(app);
  initAuthRoutes(app);
  initTelemetryRoutes(app);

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

test("1. Admin can toggle global testModeEnabled and user isTester flag", async () => {
  const ctx = await createTestServer();
  try {
    const suffix = Date.now();
    const adminUser = await userStore.createUser({
      id: `admin_tm_${suffix}`,
      login: `admin_tm_${suffix}`,
      email: `admin_tm_${suffix}@example.com`,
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

    const testerUser = await userStore.createUser({
      id: `tester_tm_${suffix}`,
      login: `tester_tm_${suffix}`,
      email: `tester_tm_${suffix}@example.com`,
      role: "USER",
      isAdmin: false,
      isSubscriber: false,
    });
    const testerToken = JwtService.sign({
      userId: testerUser.id,
      login: testerUser.login,
      role: "USER",
      isRevoked: false,
    });

    // Enable global test mode
    const putRes = await fetch(`${ctx.baseUrl}/api/admin/test-mode/settings`, {
      method: "PUT",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${adminToken}`,
      },
      body: JSON.stringify({ testModeEnabled: true }),
    });
    assert.equal(putRes.status, 200);
    const putJson = await putRes.json();
    assert.equal(putJson.settings.testModeEnabled, true);
    assert.equal(platformSettingsService.isTestModeEnabled(), true);

    // Mark user as tester
    const patchRes = await fetch(`${ctx.baseUrl}/api/admin/users/${testerUser.id}/tester`, {
      method: "PATCH",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${adminToken}`,
      },
      body: JSON.stringify({ isTester: true }),
    });
    assert.equal(patchRes.status, 200);
    const patchJson = await patchRes.json();
    assert.equal(patchJson.user.isTester, true);

    // /api/auth/me exposes both isTester and testModeEnabled
    const meRes = await fetch(`${ctx.baseUrl}/api/auth/me`, {
      headers: { Authorization: `Bearer ${testerToken}` },
    });
    assert.equal(meRes.status, 200);
    const meJson = await meRes.json();
    assert.equal(meJson.isTester, true);
    assert.equal(meJson.testModeEnabled, true);
  } finally {
    await ctx.close();
  }
});

test("2. Simulated telemetry is rejected unless testModeEnabled and user.isTester are both true, and awards 0 points", async () => {
  const ctx = await createTestServer();
  try {
    const suffix = Date.now();
    const normalUser = await userStore.createUser({
      id: `normal_sim_${suffix}`,
      login: `normal_sim_${suffix}`,
      role: "USER",
      isAdmin: false,
      isTester: false,
      points: 100,
      totalCareerPoints: 100,
    });
    const testerUser = await userStore.createUser({
      id: `tester_sim_${suffix}`,
      login: `tester_sim_${suffix}`,
      role: "USER",
      isAdmin: false,
      isTester: true,
      points: 100,
      totalCareerPoints: 100,
    });

    // 1. Global test mode disabled -> 403 TEST_MODE_DISABLED
    platformSettingsService.setTestModeEnabled(false);
    const resDisabled = await fetch(`${ctx.baseUrl}/api/v1/telemetry`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        raceId: `CUSTOM_TEST_${suffix}`,
        userId: testerUser.id,
        userName: testerUser.login,
        targetDistance: 500,
        isSimulated: true,
        metrics: { distanceM: 100, splitSec: 120, powerWatts: 200, strokeRate: 24 },
      }),
    });
    assert.equal(resDisabled.status, 403);
    const jsonDisabled = await resDisabled.json();
    assert.equal(jsonDisabled.error, "TEST_MODE_DISABLED");

    // 2. Global test mode enabled, but user is NOT a tester -> 403 NOT_A_TESTER
    platformSettingsService.setTestModeEnabled(true);
    const resNotTester = await fetch(`${ctx.baseUrl}/api/v1/telemetry`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        raceId: `CUSTOM_TEST_${suffix}`,
        userId: normalUser.id,
        userName: normalUser.login,
        targetDistance: 500,
        isSimulated: true,
        metrics: { distanceM: 100, splitSec: 120, powerWatts: 200, strokeRate: 24 },
      }),
    });
    assert.equal(resNotTester.status, 403);
    const jsonNotTester = await resNotTester.json();
    assert.equal(jsonNotTester.error, "NOT_A_TESTER");

    // 3. Both enabled -> 200 and finishing awards 0 points (user points remain 100)
    const resAllowed = await fetch(`${ctx.baseUrl}/api/v1/telemetry`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        raceId: `CUSTOM_TEST_${suffix}`,
        userId: testerUser.id,
        userName: testerUser.login,
        targetDistance: 10000,
        isSimulated: true,
        metrics: { distanceM: 10000, splitSec: 120, powerWatts: 220, strokeRate: 24 },
      }),
    });
    assert.equal(resAllowed.status, 200);
    const jsonAllowed = await resAllowed.json();
    assert.ok(jsonAllowed.pointsEarned === undefined || jsonAllowed.pointsEarned === 0);

    const updatedTester = await userStore.findUser(testerUser.id);
    assert.equal(updatedTester.points, 100);
    assert.equal(updatedTester.totalCareerPoints, 100);
  } finally {
    await ctx.close();
  }
});

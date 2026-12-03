const test = require("node:test");
const assert = require("node:assert/strict");
const http = require("node:http");
const express = require("express");

const initAdminRoutes = require("../dist/routes/admin.routes").default;
const db = require("../dist/models").default;
const JwtService = require("../dist/services/jwt.service").default;
const emailService = require("../dist/services/email.service").default;
const userStore = require("../dist/services/user-store.service").default;

test.after(async () => {
  emailService.setBccSettings({ emailBccEnabled: false, emailBccAddress: "contact@rowerrace.com" });
  emailService.clearLog();
  if (db?.sequelize?.close) {
    await db.sequelize.close().catch(() => {});
  }
});

function createTestServer() {
  const app = express();
  app.use(express.json());
  initAdminRoutes(app);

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

test("1. Default BCC settings are disabled with contact@rowerrace.com", async () => {
  const settings = emailService.getBccSettings();
  assert.equal(settings.emailBccEnabled, false);
  assert.equal(settings.emailBccAddress, "contact@rowerrace.com");
});

test("2. RBAC rejects unauthenticated and non-admin requests to /api/admin/email/settings", async () => {
  const ctx = await createTestServer();
  try {
    const unauthRes = await fetch(`${ctx.baseUrl}/api/admin/email/settings`);
    assert.equal(unauthRes.status, 401);

    const regularLogin = `regular_bcc_${Date.now()}`;
    const regularUser = await userStore.createUser({
      id: `usr_${regularLogin}`,
      login: regularLogin,
      email: `${regularLogin}@example.com`,
      role: "USER",
      isAdmin: false,
      isSubscriber: false,
    });

    const userToken = JwtService.sign({
      userId: regularUser.id,
      login: regularUser.login,
      email: regularUser.email,
      role: "USER",
      isAdmin: false,
      isSubscriber: false,
    });

    const userRes = await fetch(`${ctx.baseUrl}/api/admin/email/settings`, {
      headers: { Authorization: `Bearer ${userToken}` },
    });
    assert.equal(userRes.status, 403);
  } finally {
    await ctx.close();
  }
});

test("3. Admin can read, validate, enable and disable BCC on all outgoing emails", async () => {
  const ctx = await createTestServer();
  const originalFindOrCreate = db.platformSettings.findOrCreate;
  const originalFindByPk = db.platformSettings.findByPk;

  let persistedRow = {
    id: 1,
    emailBccEnabled: false,
    emailBccAddress: "contact@rowerrace.com",
    update: async (vals) => {
      Object.assign(persistedRow, vals);
      return persistedRow;
    },
    toJSON: () => ({
      id: persistedRow.id,
      emailBccEnabled: persistedRow.emailBccEnabled,
      emailBccAddress: persistedRow.emailBccAddress,
    }),
  };

  db.platformSettings.findByPk = async () => persistedRow;
  db.platformSettings.findOrCreate = async () => [persistedRow, false];

  const adminLogin = `admin_bcc_${Date.now()}`;
  const adminUser = await userStore.createUser({
    id: `usr_${adminLogin}`,
    login: adminLogin,
    email: `${adminLogin}@rowerrace.com`,
    role: "ADMIN",
    isAdmin: true,
    isSubscriber: true,
    isRevoked: false,
  });

  const adminToken = JwtService.sign({
    userId: adminUser.id,
    login: adminUser.login,
    email: adminUser.email,
    role: "ADMIN",
    isAdmin: true,
    isSubscriber: true,
  });

  try {
    // GET initial settings
    const getRes = await fetch(`${ctx.baseUrl}/api/admin/email/settings`, {
      headers: { Authorization: `Bearer ${adminToken}` },
    });
    assert.equal(getRes.status, 200);
    const getData = await getRes.json();
    assert.equal(getData.success, true);
    assert.equal(getData.settings.emailBccEnabled, false);
    assert.equal(getData.settings.emailBccAddress, "contact@rowerrace.com");

    // PUT invalid email -> 400
    const invalidRes = await fetch(`${ctx.baseUrl}/api/admin/email/settings`, {
      method: "PUT",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${adminToken}`,
      },
      body: JSON.stringify({
        emailBccEnabled: true,
        emailBccAddress: "not-an-email",
      }),
    });
    assert.equal(invalidRes.status, 400);

    // PUT valid enable -> 200
    const enableRes = await fetch(`${ctx.baseUrl}/api/admin/email/settings`, {
      method: "PUT",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${adminToken}`,
      },
      body: JSON.stringify({
        emailBccEnabled: true,
        emailBccAddress: "contact@rowerrace.com",
      }),
    });
    assert.equal(enableRes.status, 200);
    const enableData = await enableRes.json();
    assert.equal(enableData.success, true);
    assert.equal(enableData.settings.emailBccEnabled, true);
    assert.equal(enableData.settings.emailBccAddress, "contact@rowerrace.com");

    // Send an email to a regular user -> BCC should be attached
    emailService.clearLog();
    await emailService.sendEmail({
      to: "athlete@example.com",
      subject: "Test BCC",
      text: "Hello",
    });
    const log1 = emailService.getSentEmails();
    assert.equal(log1.length, 1);
    assert.equal(log1[0].bcc, "contact@rowerrace.com");

    // Send an email directly to contact@rowerrace.com -> BCC should NOT be duplicated
    emailService.clearLog();
    await emailService.sendEmail({
      to: "Contact@RowerRace.com",
      subject: "Direct to contact",
      text: "Hello",
    });
    const log2 = emailService.getSentEmails();
    assert.equal(log2.length, 1);
    assert.equal(log2[0].bcc, undefined);

    // Disable BCC -> no BCC attached
    const disableRes = await fetch(`${ctx.baseUrl}/api/admin/email/settings`, {
      method: "PUT",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${adminToken}`,
      },
      body: JSON.stringify({
        emailBccEnabled: false,
        emailBccAddress: "contact@rowerrace.com",
      }),
    });
    assert.equal(disableRes.status, 200);

    emailService.clearLog();
    await emailService.sendEmail({
      to: "athlete@example.com",
      subject: "Test BCC Off",
      text: "Hello",
    });
    const log3 = emailService.getSentEmails();
    assert.equal(log3.length, 1);
    assert.equal(log3[0].bcc, undefined);
  } finally {
    db.platformSettings.findOrCreate = originalFindOrCreate;
    db.platformSettings.findByPk = originalFindByPk;
    await ctx.close();
  }
});

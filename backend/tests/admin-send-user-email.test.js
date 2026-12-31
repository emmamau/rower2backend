const test = require("node:test");
const assert = require("node:assert/strict");
const http = require("node:http");
const express = require("express");

const initAdminRoutes = require("../dist/routes/admin.routes").default;
const db = require("../dist/models").default;
const JwtService = require("../dist/services/jwt.service").default;
const emailService = require("../dist/services/email.service").default;
const userStore = require("../dist/services/user-store.service").default;
const {
  sanitizeAdminEmailCtaUrl,
  getAllAdminEmailTemplates,
} = require("../dist/utils/admin-email-templates.util");

test.after(async () => {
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
        baseUrl: `http://127.0.0.1:${addr.port}`,
        close: () => new Promise((resClose) => server.close(() => resClose())),
      });
    });
  });
}

async function createAdminAndPlayer(suffix) {
  const adminLogin = `EmmaAdmin_${suffix}`;
  const admin = await userStore.createUser({
    id: `usr_${adminLogin}`,
    login: adminLogin,
    name: "Emma",
    email: `emma_${suffix}@rowerrace.com`,
    role: "ADMIN",
    isAdmin: true,
    isSubscriber: true,
  });
  const adminToken = JwtService.sign({
    userId: admin.id,
    login: admin.login,
    email: admin.email,
    role: "ADMIN",
    isAdmin: true,
    isSubscriber: true,
  });

  const playerLogin = `Player_${suffix}`;
  const player = await userStore.createUser({
    id: `usr_${playerLogin}`,
    login: playerLogin,
    name: "Lukas",
    firstName: "Lukas",
    email: `lukas_${suffix}@example.com`,
    language: "de",
    role: "USER",
    isAdmin: false,
    isSubscriber: false,
  });

  const noMailLogin = `Guest_${suffix}`;
  const noMailPlayer = await userStore.createUser({
    id: `usr_${noMailLogin}`,
    login: noMailLogin,
    name: "WatchOnly",
    role: "USER",
    isAdmin: false,
    isSubscriber: false,
  });

  return { admin, adminToken, player, noMailPlayer };
}

test("1. sanitizeAdminEmailCtaUrl allows https/http/relative paths and blocks unsafe protocols", () => {
  assert.equal(sanitizeAdminEmailCtaUrl("https://rowerrace.com/races", "https://rowerrace.com"), "https://rowerrace.com/races");
  assert.equal(sanitizeAdminEmailCtaUrl("/account", "https://rowerrace.com/"), "https://rowerrace.com/account");
  assert.equal(sanitizeAdminEmailCtaUrl("javascript:alert(1)", "https://rowerrace.com"), null);
  assert.equal(sanitizeAdminEmailCtaUrl("data:text/html,hi", "https://rowerrace.com"), null);
  assert.equal(sanitizeAdminEmailCtaUrl("", "https://rowerrace.com"), null);
});

test("2. Admin email templates cover all 7 supported languages", () => {
  const templates = getAllAdminEmailTemplates();
  for (const lang of ["fr", "en", "de", "es", "it", "pt", "nl"]) {
    assert.ok(Array.isArray(templates[lang]), `missing templates for ${lang}`);
    assert.ok(templates[lang].length >= 4, `expected >= 4 templates for ${lang}`);
    assert.ok(templates[lang].some((t) => t.key === "custom"));
    assert.ok(templates[lang].some((t) => t.key === "welcome_followup"));
  }
});

test("3. RBAC protects admin direct email routes", async () => {
  const ctx = await createTestServer();
  const suffix = `rbac_${Date.now()}`;
  const { player } = await createAdminAndPlayer(suffix);
  const userToken = JwtService.sign({
    userId: player.id,
    login: player.login,
    email: player.email,
    role: "USER",
    isAdmin: false,
    isSubscriber: false,
  });

  try {
    assert.equal((await fetch(`${ctx.baseUrl}/api/admin/email/templates`)).status, 401);
    assert.equal(
      (await fetch(`${ctx.baseUrl}/api/admin/email/templates`, {
        headers: { Authorization: `Bearer ${userToken}` },
      })).status,
      403
    );
    assert.equal(
      (await fetch(`${ctx.baseUrl}/api/admin/users/${player.id}/send-email`, {
        method: "POST",
        headers: { "Content-Type": "application/json", Authorization: `Bearer ${userToken}` },
        body: JSON.stringify({ subject: "Hi", message: "Test" }),
      })).status,
      403
    );
  } finally {
    await ctx.close();
  }
});

test("4. Preview and send flow: logo, signature, player default lang, BCC, Reply-To, XSS escaping, history, cooldown, and test mode", async () => {
  const ctx = await createTestServer();
  const suffix = `flow_${Date.now()}`;
  const { adminToken, player, noMailPlayer } = await createAdminAndPlayer(suffix);
  emailService.clearLog();

  const savedRows = [];
  const origCreate = db.adminSentEmails.create;
  const origFindAll = db.adminSentEmails.findAll;
  const origFindByPk = db.users.findByPk;
  const origFindOne = db.users.findOne;

  db.users.findByPk = async () => null;
  db.users.findOne = async () => null;
  db.adminSentEmails.create = async (row) => {
    const record = {
      id: savedRows.length + 1,
      ...row,
      createdAt: new Date(),
      toJSON() {
        return { ...this };
      },
    };
    savedRows.unshift(record);
    return record;
  };
  db.adminSentEmails.findAll = async () => savedRows;

  try {
    // 4a. Templates endpoint returns 7 languages
    const tplRes = await fetch(`${ctx.baseUrl}/api/admin/email/templates`, {
      headers: { Authorization: `Bearer ${adminToken}` },
    });
    assert.equal(tplRes.status, 200);
    const tplJson = await tplRes.json();
    assert.equal(tplJson.success, true);
    assert.equal(tplJson.contactAddress, "contact@rowerrace.com");
    assert.ok(tplJson.templates.nl && tplJson.templates.fr);

    // 4b. Preview uses player's default language (de), includes logo, Emma signature, and escapes HTML
    const prevRes = await fetch(`${ctx.baseUrl}/api/admin/users/${player.id}/preview-email`, {
      method: "POST",
      headers: { "Content-Type": "application/json", Authorization: `Bearer ${adminToken}` },
      body: JSON.stringify({
        subject: "Frage <script>alert(1)</script>",
        message: "Hallo!\n\n<b>Test</b> Zeile 2",
        includeGreeting: true,
        ctaText: "RowerRace öffnen",
        ctaUrl: "https://rowerrace.com",
      }),
    });
    assert.equal(prevRes.status, 200);
    const prevJson = await prevRes.json();
    assert.equal(prevJson.preview.lang, "de");
    assert.equal(prevJson.preview.bcc, "contact@rowerrace.com");
    assert.equal(prevJson.preview.replyTo, "contact@rowerrace.com");
    assert.ok(prevJson.preview.html.includes("rowerrace-logo.png"));
    assert.ok(prevJson.preview.html.includes("Emma"));
    assert.ok(prevJson.preview.html.includes("Webmaster von rowerrace.com"));
    assert.ok(!prevJson.preview.html.includes("<script>"));
    assert.ok(prevJson.preview.html.includes("&lt;script&gt;"));

    // 4c. Reject unsafe CTA URL
    const badCtaRes = await fetch(`${ctx.baseUrl}/api/admin/users/${player.id}/send-email`, {
      method: "POST",
      headers: { "Content-Type": "application/json", Authorization: `Bearer ${adminToken}` },
      body: JSON.stringify({
        subject: "Hello",
        message: "Body",
        ctaText: "Click",
        ctaUrl: "javascript:alert(1)",
      }),
    });
    assert.equal(badCtaRes.status, 400);

    // 4d. Reject player without email
    const noMailRes = await fetch(`${ctx.baseUrl}/api/admin/users/${noMailPlayer.id}/send-email`, {
      method: "POST",
      headers: { "Content-Type": "application/json", Authorization: `Bearer ${adminToken}` },
      body: JSON.stringify({ subject: "Hi", message: "Body" }),
    });
    assert.equal(noMailRes.status, 400);

    // 4e. Send real email -> defaults to player's language, BCC contact@rowerrace.com, saved in history
    const sendRes = await fetch(`${ctx.baseUrl}/api/admin/users/${player.id}/send-email`, {
      method: "POST",
      headers: { "Content-Type": "application/json", Authorization: `Bearer ${adminToken}` },
      body: JSON.stringify({
        subject: "Bienvenue Lukas",
        message: "Merci pour ton retour !",
        templateKey: "welcome_followup",
      }),
    });
    assert.equal(sendRes.status, 200);
    const sendJson = await sendRes.json();
    assert.equal(sendJson.success, true);
    assert.equal(sendJson.isTest, false);
    assert.equal(emailService.getSentEmails().length, 1);
    const logged = emailService.getSentEmails()[0];
    assert.equal(logged.to, player.email);
    assert.equal(logged.bcc, "contact@rowerrace.com");
    assert.equal(logged.replyTo, "contact@rowerrace.com");
    assert.equal(savedRows.length, 1);

    // 4f. Immediate duplicate send blocked by 10s cooldown (429)
    const dupRes = await fetch(`${ctx.baseUrl}/api/admin/users/${player.id}/send-email`, {
      method: "POST",
      headers: { "Content-Type": "application/json", Authorization: `Bearer ${adminToken}` },
      body: JSON.stringify({
        subject: "Duplicate",
        message: "Should be throttled",
      }),
    });
    assert.equal(dupRes.status, 429);

    // 4g. Test email bypasses cooldown, goes only to contact@rowerrace.com without self-BCC, prefixed [TEST]
    const testRes = await fetch(`${ctx.baseUrl}/api/admin/users/${player.id}/send-email`, {
      method: "POST",
      headers: { "Content-Type": "application/json", Authorization: `Bearer ${adminToken}` },
      body: JSON.stringify({
        subject: "Check format",
        message: "Preview test",
        lang: "fr",
        isTest: true,
      }),
    });
    assert.equal(testRes.status, 200);
    const loggedTest = emailService.getSentEmails()[1];
    assert.equal(loggedTest.to, "contact@rowerrace.com");
    assert.equal(loggedTest.bcc, undefined);
    assert.equal(loggedTest.subject, "[TEST] Check format");
    assert.ok(loggedTest.html.includes("Webmaster de rowerrace.com"));

    // 4h. History endpoint returns both records
    const histRes = await fetch(`${ctx.baseUrl}/api/admin/users/${player.id}/emails`, {
      headers: { Authorization: `Bearer ${adminToken}` },
    });
    assert.equal(histRes.status, 200);
    const histJson = await histRes.json();
    assert.equal(histJson.emails.length, 2);
  } finally {
    db.adminSentEmails.create = origCreate;
    db.adminSentEmails.findAll = origFindAll;
    db.users.findByPk = origFindByPk;
    db.users.findOne = origFindOne;
    await ctx.close();
  }
});

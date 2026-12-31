const test = require("node:test");
const assert = require("node:assert/strict");
const http = require("node:http");
const express = require("express");

const initAdminRoutes = require("../dist/routes/admin.routes").default;
const initRaceRoutes = require("../dist/routes/race.routes").default;
const db = require("../dist/models").default;
const JwtService = require("../dist/services/jwt.service").default;
const platformSettingsService = require("../dist/services/platform-settings.service").default;
const userStore = require("../dist/services/user-store.service").default;
const socketGateway = require("../dist/websocket/socket.gateway").default;

test.after(async () => {
  platformSettingsService.setWaterBrandingEnabled(true);
  if (db?.sequelize?.close) {
    await db.sequelize.close().catch(() => {});
  }
});

function createTestServer() {
  const app = express();
  app.use(express.json());
  initAdminRoutes(app);
  initRaceRoutes(app);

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

test("1. Default water branding setting is enabled and exposed on public endpoints", async () => {
  const ctx = await createTestServer();
  try {
    assert.equal(platformSettingsService.isWaterBrandingEnabled(), true);

    const pubRes = await fetch(`${ctx.baseUrl}/api/race/water-branding`);
    assert.equal(pubRes.status, 200);
    const pubJson = await pubRes.json();
    assert.equal(pubJson.success, true);
    assert.equal(pubJson.waterBrandingEnabled, true);

    const canvasRes = await fetch(`${ctx.baseUrl}/api/race/canvas-mode`);
    assert.equal(canvasRes.status, 200);
    const canvasJson = await canvasRes.json();
    assert.equal(canvasJson.waterBrandingEnabled, true);
  } finally {
    await ctx.close();
  }
});

test("2. RBAC blocks non-admin updates and allows admin toggle with realtime broadcast", async () => {
  const ctx = await createTestServer();
  const suffix = `wb_${Date.now()}`;

  const regular = await userStore.createUser({
    id: `usr_reg_${suffix}`,
    login: `reg_${suffix}`,
    email: `reg_${suffix}@example.com`,
    role: "USER",
    isAdmin: false,
  });
  const regularToken = JwtService.sign({
    userId: regular.id,
    login: regular.login,
    email: regular.email,
    role: "USER",
    isAdmin: false,
    isSubscriber: false,
  });

  const admin = await userStore.createUser({
    id: `usr_adm_${suffix}`,
    login: `adm_${suffix}`,
    email: `adm_${suffix}@rowerrace.com`,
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

  const broadcasts = [];
  const origBroadcast = socketGateway.broadcast.bind(socketGateway);
  const origFindByPk = db.platformSettings.findByPk;
  const origFindOrCreate = db.platformSettings.findOrCreate;

  let persisted = {
    id: 1,
    waterBrandingEnabled: true,
    async update(vals) {
      Object.assign(persisted, vals);
      return persisted;
    },
    toJSON() {
      return { id: persisted.id, waterBrandingEnabled: persisted.waterBrandingEnabled };
    },
  };

  socketGateway.broadcast = (event, data) => {
    broadcasts.push({ event, data });
  };
  db.platformSettings.findByPk = async () => persisted;
  db.platformSettings.findOrCreate = async () => [persisted, false];

  try {
    assert.equal(
      (await fetch(`${ctx.baseUrl}/api/admin/water-branding/settings`, {
        method: "PUT",
        headers: { "Content-Type": "application/json" },
      })).status,
      401
    );
    assert.equal(
      (await fetch(`${ctx.baseUrl}/api/admin/water-branding/settings`, {
        method: "PUT",
        headers: { "Content-Type": "application/json", Authorization: `Bearer ${regularToken}` },
        body: JSON.stringify({ waterBrandingEnabled: false }),
      })).status,
      403
    );

    const offRes = await fetch(`${ctx.baseUrl}/api/admin/water-branding/settings`, {
      method: "PUT",
      headers: { "Content-Type": "application/json", Authorization: `Bearer ${adminToken}` },
      body: JSON.stringify({ waterBrandingEnabled: false }),
    });
    assert.equal(offRes.status, 200);
    const offJson = await offRes.json();
    assert.equal(offJson.settings.waterBrandingEnabled, false);
    assert.equal(platformSettingsService.isWaterBrandingEnabled(), false);
    assert.deepEqual(broadcasts[0], {
      event: "settings:updated",
      data: { waterBrandingEnabled: false },
    });

    const pubOffRes = await fetch(`${ctx.baseUrl}/api/race/water-branding`);
    assert.equal((await pubOffRes.json()).waterBrandingEnabled, false);

    const onRes = await fetch(`${ctx.baseUrl}/api/admin/water-branding/settings`, {
      method: "PUT",
      headers: { "Content-Type": "application/json", Authorization: `Bearer ${adminToken}` },
      body: JSON.stringify({ waterBrandingEnabled: true }),
    });
    assert.equal(onRes.status, 200);
    assert.equal(platformSettingsService.isWaterBrandingEnabled(), true);
  } finally {
    socketGateway.broadcast = origBroadcast;
    db.platformSettings.findByPk = origFindByPk;
    db.platformSettings.findOrCreate = origFindOrCreate;
    await ctx.close();
  }
});

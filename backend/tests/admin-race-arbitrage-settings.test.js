const test = require("node:test");
const assert = require("node:assert/strict");
const http = require("node:http");
const express = require("express");

const initAdminRoutes = require("../dist/routes/admin.routes").default;
const initRaceRoutes = require("../dist/routes/race.routes").default;
const db = require("../dist/models").default;
const AdminInitService = require("../dist/services/admin-init.service").default;
const JwtService = require("../dist/services/jwt.service").default;
const { RaceManager } = require("../dist/services/race-manager.service");
const raceManager = RaceManager.getInstance();
const userStore = require("../dist/services/user-store.service").default;

test.after(async () => {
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

test("Admin & RaceManager: Overtake threshold and inactivity abandon configuration", async () => {
  await AdminInitService.init();

  const { baseUrl, close } = await createTestServer();
  const adminToken = JwtService.sign({
    userId: "usr_admin_rowerrace",
    login: "Admin_RowerRace",
    email: "admin@rowerrace.com",
    role: "ADMIN",
    isAdmin: true,
  });

  try {
    // 1. Initial settings should include default values (5m and 60s)
    const getRes = await fetch(`${baseUrl}/api/admin/public-races/settings`, {
      headers: { Authorization: `Bearer ${adminToken}` },
    });
    assert.equal(getRes.status, 200);
    const getData = await getRes.json();
    assert.ok(getData.success);
    assert.equal(getData.settings.overtakeThresholdM, 5);
    assert.equal(getData.settings.inactivityAbandonSec, 60);
    assert.equal(getData.settings.inactivityAbandonSoloSec, 120);

    // 2. Update settings with new values (e.g. 10m, 30s multi, 180s solo/bot)
    const updateRes = await fetch(`${baseUrl}/api/admin/public-races/settings`, {
      method: "PUT",
      headers: {
        Authorization: `Bearer ${adminToken}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        overtake_threshold_m: 10,
        inactivity_abandon_sec: 30,
        inactivity_abandon_solo_sec: 180,
      }),
    });
    assert.equal(updateRes.status, 200);
    const updateData = await updateRes.json();
    assert.ok(updateData.success);
    assert.equal(updateData.settings.overtakeThresholdM, 10);
    assert.equal(updateData.settings.inactivityAbandonSec, 30);
    assert.equal(updateData.settings.inactivityAbandonSoloSec, 180);

    // Verify RaceManager in-memory synchronization
    assert.equal(raceManager.overtakeThresholdM, 10);
    assert.equal(raceManager.inactivityAbandonMs, 30 * 1000);
    assert.equal(raceManager.inactivityAbandonSoloMs, 180 * 1000);

    // 3. Validation rejection: out of bounds values
    const badRes1 = await fetch(`${baseUrl}/api/admin/public-races/settings`, {
      method: "PUT",
      headers: {
        Authorization: `Bearer ${adminToken}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        overtake_threshold_m: 0, // min is 1
      }),
    });
    assert.equal(badRes1.status, 400);

    const badRes2 = await fetch(`${baseUrl}/api/admin/public-races/settings`, {
      method: "PUT",
      headers: {
        Authorization: `Bearer ${adminToken}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        inactivity_abandon_sec: 10, // min is 15
      }),
    });
    assert.equal(badRes2.status, 400);

    const badRes3 = await fetch(`${baseUrl}/api/admin/public-races/settings`, {
      method: "PUT",
      headers: {
        Authorization: `Bearer ${adminToken}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        inactivity_abandon_solo_sec: 2000, // max is 1800
      }),
    });
    assert.equal(badRes3.status, 400);

    // 4. Test Inactivity Abandon behavior with the new 30s threshold
    const race = raceManager.createPrivateRace({
      title: "Custom Inactivity Test",
      targetDistance: 1000,
      hostUserId: "host_inactivity_test",
      maxDurationMinutes: 15,
    });
    const raceId = race.id;
    race.status = "RUNNING";
    const startMs = Date.now() - 100 * 1000;
    race.startedAt = new Date(startMs);

    // Player stopped 35s ago (with 30s threshold, this MUST abandon; with old 60s, it wouldn't)
    const stopped35sAgo = new Date(Date.now() - 35 * 1000);
    userStore.recordActivity({
      id: `${raceId}_stopped_35s_racer`,
      activityId: raceId,
      userId: "stopped_35s_racer",
      userName: "Stopped Racer",
      status: "in_progress",
      netDistance: 150,
      targetDistance: 1000,
      elapsedTime: 25,
      isBot: false,
      updatedAt: stopped35sAgo,
      lastRowedAtMs: stopped35sAgo.getTime(),
      lastTelemetryAtMs: stopped35sAgo.getTime(),
      update: async function (fields) { Object.assign(this, fields); },
      get: function (k) { return this[k]; },
    });

    // An active human still rowing
    userStore.recordActivity({
      id: `${raceId}_active_human`,
      activityId: raceId,
      userId: "active_human",
      userName: "Active Human",
      status: "in_progress",
      netDistance: 300,
      targetDistance: 1000,
      elapsedTime: 50,
      isBot: false,
      updatedAt: new Date(),
      lastRowedAtMs: Date.now(),
      update: async function (fields) { Object.assign(this, fields); },
      get: function (k) { return this[k]; },
    });

    await raceManager.tickPrivateRaces();

    const actStopped = userStore.findActivityById(`${raceId}_stopped_35s_racer`);
    assert.equal(actStopped.status, "abandoned", "Racer stopped for 35s must be marked abandoned with a 30s threshold");
    assert.equal(actStopped.isDnf, true);

    // 5. Test Solo / Bot Duel uses inactivityAbandonSoloMs (180s) and NOT multi threshold (30s)
    // AND immediate termination when the last human abandons with only bots remaining
    const botDuelRace = raceManager.createPrivateRace({
      title: "Solo/Bot Inactivity & Immediate End Test",
      targetDistance: 1000,
      hostUserId: "host_bot_duel_test",
      maxDurationMinutes: 15,
      isBotDuel: true,
      gameMode: "bot_duel",
      botCount: 1,
    });
    const botDuelId = botDuelRace.id;
    botDuelRace.status = "RUNNING";
    botDuelRace.startedAt = new Date(Date.now() - 200 * 1000);

    // Human stopped 40s ago (> 30s multi threshold, < 180s solo/bot threshold) -> must NOT abandon yet
    const stopped40sAgo = new Date(Date.now() - 40 * 1000);
    userStore.recordActivity({
      id: `${botDuelId}_human_1`,
      activityId: botDuelId,
      userId: "host_bot_duel_test",
      userName: "Solo Human",
      status: "in_progress",
      netDistance: 200,
      targetDistance: 1000,
      elapsedTime: 40,
      isBot: false,
      updatedAt: stopped40sAgo,
      lastRowedAtMs: stopped40sAgo.getTime(),
      lastTelemetryAtMs: stopped40sAgo.getTime(),
      update: async function (fields) { Object.assign(this, fields); },
      get: function (k) { return this[k]; },
    });
    userStore.recordActivity({
      id: `${botDuelId}_bot_1`,
      activityId: botDuelId,
      userId: "bot_1",
      userName: "Bot 1",
      status: "in_progress",
      netDistance: 300,
      targetDistance: 1000,
      elapsedTime: 60,
      isBot: true,
      updatedAt: new Date(),
      update: async function (fields) { Object.assign(this, fields); },
      get: function (k) { return this[k]; },
    });

    await raceManager.tickPrivateRaces();
    assert.equal(
      userStore.findActivityById(`${botDuelId}_human_1`).status,
      "in_progress",
      "Bot duel human stopped 40s must stay in_progress with 180s solo/bot threshold"
    );
    assert.equal(botDuelRace.status, "RUNNING");

    // Now push human inactivity to 185s (> 180s solo/bot threshold) -> must abandon AND immediately end the race even though Bot 1 is still in_progress
    const stopped185sAgo = new Date(Date.now() - 185 * 1000);
    const actSoloHuman = userStore.findActivityById(`${botDuelId}_human_1`);
    actSoloHuman.updatedAt = stopped185sAgo;
    actSoloHuman.lastRowedAtMs = stopped185sAgo.getTime();
    actSoloHuman.lastTelemetryAtMs = stopped185sAgo.getTime();

    await raceManager.tickPrivateRaces();
    assert.equal(actSoloHuman.status, "abandoned", "Bot duel human stopped 185s must be marked abandoned");
    assert.equal(botDuelRace.status, "COMPLETED", "Race must terminate immediately when last human abandons and only bots remain");

    // 6. Test multi race with 1 finished human + 1 abandoning human + 1 bot -> immediate completion with bot extrapolation
    const multiBotRace = raceManager.createPrivateRace({
      title: "Multi Finisher + Last Human Abandon Test",
      targetDistance: 1000,
      hostUserId: "multi_finisher_1",
      maxDurationMinutes: 15,
      gameMode: "multi",
      botCount: 1,
    });
    const multiId = multiBotRace.id;
    multiBotRace.status = "RUNNING";
    multiBotRace.startedAt = new Date(Date.now() - 250 * 1000);
    userStore.recordActivity({
      id: `${multiId}_finisher`,
      activityId: multiId,
      userId: "multi_finisher_1",
      userName: "Finisher",
      status: "finished",
      netDistance: 1000,
      targetDistance: 1000,
      elapsedTime: 220,
      isBot: false,
      updatedAt: new Date(),
      update: async function (fields) { Object.assign(this, fields); },
      get: function (k) { return this[k]; },
    });
    userStore.recordActivity({
      id: `${multiId}_abandoner`,
      activityId: multiId,
      userId: "multi_abandoner_2",
      userName: "Abandoner",
      status: "in_progress",
      netDistance: 400,
      targetDistance: 1000,
      elapsedTime: 100,
      isBot: false,
      updatedAt: stopped40sAgo,
      lastRowedAtMs: stopped40sAgo.getTime(),
      lastTelemetryAtMs: stopped40sAgo.getTime(),
      update: async function (fields) { Object.assign(this, fields); },
      get: function (k) { return this[k]; },
    });
    userStore.recordActivity({
      id: `${multiId}_bot_1`,
      activityId: multiId,
      userId: "bot_multi_1",
      userName: "Bot Multi",
      status: "in_progress",
      netDistance: 600,
      targetDistance: 1000,
      elapsedTime: 180,
      isBot: true,
      updatedAt: new Date(),
      update: async function (fields) { Object.assign(this, fields); },
      get: function (k) { return this[k]; },
    });

    await raceManager.tickPrivateRaces();
    assert.equal(userStore.findActivityById(`${multiId}_abandoner`).status, "abandoned");
    assert.equal(multiBotRace.status, "COMPLETED", "Multi race must finish immediately when last active human abandons and other humans already finished");

    // 7. Test Public Race payload exposes overtakeThresholdM
    const nextRaceRes = await fetch(`${baseUrl}/api/race/next`);
    assert.equal(nextRaceRes.status, 200);
    const nextRaceData = await nextRaceRes.json();
    assert.equal(nextRaceData.overtakeThresholdM, 10);
    assert.equal(nextRaceData.race.overtakeThresholdM, 10);

  } finally {
    // Restore default settings
    await fetch(`${baseUrl}/api/admin/public-races/settings`, {
      method: "PUT",
      headers: {
        Authorization: `Bearer ${adminToken}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        overtake_threshold_m: 5,
        inactivity_abandon_sec: 60,
        inactivity_abandon_solo_sec: 120,
      }),
    });
    await close();
  }
});

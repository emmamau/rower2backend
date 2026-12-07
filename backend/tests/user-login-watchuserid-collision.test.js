const { describe, it, before, after } = require("node:test");
const assert = require("assert");
const http = require("http");

describe("Régression collision d'identité Manu vs Manu67 (watchUserId, priorité login/id, isolation session)", () => {
  let server;
  let baseUrl;
  let userStore;
  let pairingService;
  const suffix = Date.now().toString().slice(-5);
  const manuLogin = `Manu_${suffix}`;
  const manu67Login = `Manu67_${suffix}`;
  const manuEmail = `manu.admin.${suffix}@test.com`;
  const manu67Email = `manu67.player.${suffix}@test.com`;
  const manuPassword = "AdminPassword123!";
  const manu67Password = "PlayerPassword123!";
  const uniqueWatchAlias = `garmin_watch_only_${suffix}`;

  before(async () => {
    process.env.NODE_ENV = "test";
    const appModule = require("../dist/index");
    const app = appModule.default || appModule.app || appModule;
    userStore = require("../dist/services/user-store.service").default;
    pairingService = require("../dist/services/pairing.service").default;

    server = http.createServer(app);
    await new Promise((resolve) => server.listen(0, resolve));
    const port = server.address().port;
    baseUrl = `http://localhost:${port}`;

    // 1. Créer d'abord Manu67 (comme en production où Manu67 précède Manu dans le scan)
    const reg67 = await fetch(`${baseUrl}/api/user/register`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        nom: "Maurice",
        prenom: "Emmanuel",
        anneeNaissance: 1980,
        sexe: "M",
        pays: "France",
        login: manu67Login,
        email: manu67Email,
        password: manu67Password,
      }),
    });
    assert.strictEqual(reg67.status, 201);

    // 2. Créer ensuite le compte Manu et lui attribuer le rôle ADMIN
    const regManu = await fetch(`${baseUrl}/api/user/register`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        nom: "Maurice",
        prenom: "Manu",
        anneeNaissance: 1980,
        sexe: "M",
        pays: "France",
        login: manuLogin,
        email: manuEmail,
        password: manuPassword,
      }),
    });
    assert.strictEqual(regManu.status, 201);
    await userStore.updateUser(manuLogin, { role: "ADMIN", isAdmin: true, isSubscriber: true });

    // Simuler la pollution historique : Manu67 possède watchUserId = login de Manu
    await userStore.updateUser(manu67Login, { watchUserId: manuLogin });
  });

  after((done) => {
    if (server) server.close(done);
    else done();
  });

  it("1. POST /api/user/login avec le login Manu (même casse ou casse différente) connecte bien Manu (ADMIN) et jamais Manu67", async () => {
    for (const loginVariant of [manuLogin, manuLogin.toLowerCase(), manuLogin.toUpperCase()]) {
      const res = await fetch(`${baseUrl}/api/user/login`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          login: loginVariant,
          password: manuPassword,
        }),
      });
      const data = await res.json();
      assert.strictEqual(res.status, 200, `Connexion avec ${loginVariant} doit réussir`);
      assert.strictEqual(data.user.login, manuLogin, "Le compte retourné doit être Manu et non Manu67");
      assert.strictEqual(data.isAdmin, true, "Manu doit conserver ses droits administrateur");
      assert.strictEqual(data.role, "ADMIN");
    }
  });

  it("2. POST /api/user/login avec l'email de Manu suivi de GET /api/user/profile/Manu retourne toujours Manu (ADMIN) et jamais Manu67", async () => {
    const loginRes = await fetch(`${baseUrl}/api/user/login`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        login: manuEmail,
        password: manuPassword,
      }),
    });
    const loginData = await loginRes.json();
    assert.strictEqual(loginRes.status, 200);
    assert.strictEqual(loginData.user.login, manuLogin);

    // Appel immédiat effectué par FrontWeb (loadUserProfile) après submitAccountLogin
    const profileRes = await fetch(`${baseUrl}/api/user/profile/${encodeURIComponent(loginData.user.login)}`);
    const profileData = await profileRes.json();
    assert.strictEqual(profileRes.status, 200);
    assert.strictEqual(profileData.user.login, manuLogin, "GET /api/user/profile/Manu ne doit jamais renvoyer Manu67");
    assert.strictEqual(profileData.user.isAdmin, true);
    assert.strictEqual(profileData.user.role, "ADMIN");
  });

  it("3. POST /api/user/login refuse toute authentification via un simple watchUserId qui n'est ni un login ni un id", async () => {
    await userStore.updateUser(manu67Login, { watchUserId: uniqueWatchAlias });
    const res = await fetch(`${baseUrl}/api/user/login`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        login: uniqueWatchAlias,
        password: manu67Password,
      }),
    });
    assert.strictEqual(res.status, 401, "watchUserId ne doit pas permettre de s'authentifier au login web/mobile");
  });

  it("4. sanitizeCollidingWatchUserIds nettoie automatiquement les watchUserId entrant en collision avec le login/id d'un autre compte", async () => {
    await userStore.updateUser(manu67Login, { watchUserId: manuLogin });
    assert.strictEqual(typeof userStore.sanitizeCollidingWatchUserIds, "function");
    const cleanedCount = await userStore.sanitizeCollidingWatchUserIds();
    assert.ok(cleanedCount >= 1, "Au moins une collision watchUserId doit être nettoyée");

    const refreshedManu67 = await userStore.findUser(manu67Login);
    assert.ok(!refreshedManu67.watchUserId, "Le watchUserId en collision sur Manu67 doit avoir été effacé");
  });

  it("5. pairingService.resolvePairedIdentity n'écrit jamais un watchUserId qui correspond déjà au login ou id d'un autre compte", async () => {
    const paired = await pairingService.pairDeviceDirectly(manu67Login, `DEV_MANU67_${suffix}`);
    assert.ok(paired.success && paired.deviceToken);

    // La montre appairée à Manu67 envoie un userId local "Manu_<suffix>" (nom d'un autre compte existant)
    const resolved = await pairingService.resolvePairedIdentity({
      userId: manuLogin,
      deviceToken: paired.deviceToken,
      deviceId: `DEV_MANU67_${suffix}`,
    });
    assert.strictEqual(resolved.userId, manu67Login);

    const refreshedManu67 = await userStore.findUser(manu67Login);
    assert.notStrictEqual(
      refreshedManu67.watchUserId,
      manuLogin,
      "pairingService ne doit jamais écraser watchUserId avec le login d'un autre utilisateur"
    );
  });

  it("6. POST /api/user/login ne vole pas l'appairage Garmin ni les activités d'un autre vrai compte passé par erreur en guestUserId/deviceToken", async () => {
    const paired67 = await pairingService.pairDeviceDirectly(manu67Login, `DEV_SAFE_${suffix}`);
    assert.ok(paired67.deviceToken);

    const res = await fetch(`${baseUrl}/api/user/login`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        login: manuLogin,
        password: manuPassword,
        deviceToken: paired67.deviceToken,
        guestPairingToken: paired67.deviceToken,
        guestUserId: manu67Login,
      }),
    });
    const data = await res.json();
    assert.strictEqual(res.status, 200);
    assert.strictEqual(data.user.login, manuLogin);
    assert.strictEqual(data.isGarminPaired, false, "Manu ne doit pas récupérer la montre de Manu67");

    const status67 = await pairingService.getPairingStatus({ userId: manu67Login });
    assert.strictEqual(status67.paired, true, "Manu67 doit conserver sa montre Garmin appairée");
    assert.strictEqual(status67.userId, manu67Login);
  });

  it("7. userStore.findUser interroge la BDD SQL sur login/id AVANT watchUserId (Manu67.watchUserId='Manu' en SQL ne masque jamais Manu)", async () => {
    const db = require("../dist/models").default;
    const origFindAll = db.users.findAll;
    const origFindOne = db.users.findOne;

    const sqlRows = [
      {
        id: manu67Login,
        login: manu67Login,
        name: "Emmanuel Maurice",
        email: manu67Email,
        watchUserId: manuLogin,
        role: "USER",
        isAdmin: false,
        toJSON() {
          return { ...this };
        },
      },
      {
        id: manuLogin,
        login: manuLogin,
        name: "Manu Maurice",
        email: manuEmail,
        watchUserId: null,
        role: "ADMIN",
        isAdmin: true,
        toJSON() {
          return { ...this };
        },
      },
    ];

    try {
      // Simuler PostgreSQL : findAll sur login/id ne doit recevoir que les critères login/id (et jamais watchUserId)
      db.users.findAll = async (opts) => {
        const serialized = JSON.stringify(opts?.where || {});
        assert.ok(
          !serialized.includes("watchUserId"),
          "La requête SQL prioritaire de findUser ne doit jamais inclure watchUserId dans le OR avec login/id"
        );
        return [sqlRows[1]];
      };
      db.users.findOne = async () => sqlRows[0]; // Si findOne(watchUserId) était appelé en premier, il renverrait Manu67 !

      const resolved = await userStore.findUser(manuLogin);
      assert.ok(resolved);
      assert.strictEqual(resolved.login, manuLogin, "La résolution SQL doit renvoyer Manu et jamais Manu67");
      assert.strictEqual(resolved.isAdmin, true);
    } finally {
      db.users.findAll = origFindAll;
      db.users.findOne = origFindOne;
    }
  });
});

const test = require("node:test");
const assert = require("node:assert/strict");
const {
  LEAGUES,
  getLeagueByPoints,
  normalizeLeagueTier,
  resolveActiveLeague,
} = require("../dist/utils/league.util");
const userStore = require("../dist/services/user-store.service").default;

test("Leagues: strictly 3 leagues (GOLD, SILVER, BRONZE)", () => {
  assert.equal(LEAGUES.length, 3);
  const tiers = LEAGUES.map((l) => l.tier).sort();
  assert.deepEqual(tiers, ["BRONZE", "GOLD", "SILVER"]);
  assert.equal(getLeagueByPoints(0).tier, "BRONZE");
  assert.equal(getLeagueByPoints(99).tier, "BRONZE");
  assert.equal(getLeagueByPoints(100).tier, "SILVER");
  assert.equal(getLeagueByPoints(299).tier, "SILVER");
  assert.equal(getLeagueByPoints(300).tier, "GOLD");
  assert.equal(getLeagueByPoints(9999).tier, "GOLD");
  assert.equal(normalizeLeagueTier("DIAMOND"), "GOLD");
  assert.equal(normalizeLeagueTier("platinum"), "GOLD");
  assert.equal(normalizeLeagueTier("SILVER"), "SILVER");
  assert.equal(normalizeLeagueTier("unknown"), "BRONZE");
});

test("Guest cascade: GOLD -> SILVER -> BRONZE", () => {
  // 1. With Gold player present -> GOLD
  assert.equal(
    resolveActiveLeague([{ points: 40 }, { points: 150 }, { points: 320 }], null),
    "GOLD"
  );
  // 2. Without Gold, with Silver -> SILVER
  assert.equal(
    resolveActiveLeague([{ points: 40 }, { points: 150 }], null),
    "SILVER"
  );
  // 3. Without Gold or Silver -> BRONZE
  assert.equal(
    resolveActiveLeague([{ points: 40 }], null),
    "BRONZE"
  );
  // Empty pool -> BRONZE
  assert.equal(resolveActiveLeague([], null), "BRONZE");
});

test("Connected user: always scoped to their own league", () => {
  const pool = [{ points: 40 }, { points: 150 }, { points: 320 }];
  assert.equal(resolveActiveLeague(pool, "BRONZE"), "BRONZE");
  assert.equal(resolveActiveLeague(pool, "SILVER"), "SILVER");
  assert.equal(resolveActiveLeague(pool, "GOLD"), "GOLD");
});

test("Promotion: updateUser immediately updates both league and currentLeague", async () => {
  const id = `promo_test_${Date.now()}`;
  const created = await userStore.createUser({
    id,
    login: id,
    name: "Promo Tester",
    email: `${id}@example.com`,
    password: "Password1!",
    points: 90,
  });
  assert.equal(created.league, "bronze");
  assert.equal(created.currentLeague, "BRONZE");

  const promotedSilver = await userStore.updateUser(id, { points: 115 });
  assert.equal(promotedSilver.league, "silver");
  assert.equal(promotedSilver.currentLeague, "SILVER");

  const promotedGold = await userStore.updateUser(id, { points: 310 });
  assert.equal(promotedGold.league, "gold");
  assert.equal(promotedGold.currentLeague, "GOLD");

  // Legacy values forced through updateUser are normalized to actual points tier
  const stillGold = await userStore.updateUser(id, { points: 800, league: "diamond" });
  assert.equal(stillGold.league, "gold");
  assert.equal(stillGold.currentLeague, "GOLD");
});

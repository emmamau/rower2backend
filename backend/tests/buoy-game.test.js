const test = require("node:test");
const assert = require("node:assert/strict");

const db = require("../dist/models").default;
const { computeRun } = require("../dist/services/buoy-game.service");
const service = require("../dist/services/buoy-game.service").default;

const ten = (w) => Array(10).fill(w);

test("computeRun : points en watts et bonus de 50 % sur un niveau complet", () => {
  assert.deepEqual(computeRun([[100, 110]]), { score: 210, level: 1, buoys: 2 });
  assert.deepEqual(computeRun([ten(100), [180], []]), { score: 1680, level: 3, buoys: 11 });
});

test("computeRun : rejette les parties incohérentes", () => {
  assert.equal(computeRun(undefined), null);
  assert.equal(computeRun([]), null);
  assert.equal(computeRun([[99]]), null, "sous la puissance cible du niveau 1");
  assert.equal(computeRun([[100], [200], [119]]), null, "sous la cible du niveau 3");
  assert.equal(computeRun([[], [150]]), null, "la partie aurait dû finir au niveau 1");
  assert.equal(computeRun([[...ten(100), 100]]), null, "plus de 10 balises");
  assert.equal(computeRun([[100.5]]), null);
  assert.equal(computeRun([[5000]]), null);
});

test("submitRun ne conserve que le meilleur score", async () => {
  const original = db.buoyScores;
  const rows = new Map();
  db.buoyScores = {
    async findByPk(id) {
      return rows.get(id) || null;
    },
    async create(data) {
      rows.set(data.userId, {
        ...data,
        async update(patch) {
          Object.assign(this, patch);
        },
      });
    },
    async count() {
      return 0;
    },
  };
  try {
    const user = { id: "u1", name: "Ana" };
    const first = await service.submitRun(user, { score: 500, level: 2, buoys: 5 });
    const worse = await service.submitRun(user, { score: 300, level: 1, buoys: 3 });
    const better = await service.submitRun(user, { score: 900, level: 3, buoys: 9 });

    assert.equal(first.isNewBest, true);
    assert.equal(worse.isNewBest, false);
    assert.equal(worse.bestScore, 500);
    assert.equal(better.isNewBest, true);
    assert.equal(rows.get("u1").bestScore, 900);
  } finally {
    db.buoyScores = original;
  }
});

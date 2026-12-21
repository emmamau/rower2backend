const test = require("node:test");
const assert = require("node:assert/strict");

const db = require("../dist/models").default;
const friendService = require("../dist/services/friend.service").default;
const { computeHeadToHeadMap, FriendServiceError } = require("../dist/services/friend.service");
const emailService = require("../dist/services/email.service").default;
const pushNotificationService = require("../dist/services/push-notification.service").default;
const { buildEmailActionUrl } = require("../dist/utils/email-link.util");

function createMockRecord(store, keyField, data) {
  const rec = {
    ...data,
    toJSON() {
      return { ...this };
    },
    async update(patch) {
      Object.assign(this, patch, { updatedAt: new Date() });
      store.set(this[keyField], this);
      return this;
    },
    async destroy() {
      store.delete(this[keyField]);
    },
  };
  store.set(rec[keyField], rec);
  return rec;
}

function matchesWhere(row, where) {
  if (!where) return true;
  const { Op } = require("sequelize");

  for (const sym of Object.getOwnPropertySymbols(where)) {
    if (sym === Op.or) {
      if (!where[sym].some((clause) => matchesWhere(row, clause))) return false;
    } else if (sym === Op.and) {
      if (!where[sym].every((clause) => matchesWhere(row, clause))) return false;
    }
  }

  for (const [key, val] of Object.entries(where)) {
    if (val && typeof val === "object" && !Array.isArray(val) && !(val instanceof Date)) {
      const syms = Object.getOwnPropertySymbols(val);
      for (const s of syms) {
        if (s === Op.in && !val[s].includes(row[key])) return false;
        if (s === Op.ne && row[key] === val[s]) return false;
        if (s === Op.not && row[key] === val[s]) return false;
      }
      if (syms.length === 0 && row[key] !== val) return false;
    } else if (row[key] !== val) {
      return false;
    }
  }
  return true;
}

function setupMocks() {
  const friendships = new Map();
  const users = new Map();
  const activities = [];

  const origFriendships = db.friendships;
  const origUsers = db.users;
  const origActivities = db.activities;

  const seedUser = (u) => {
    const rec = {
      totalCareerPoints: 0,
      points: 0,
      totalRaces: 0,
      totalWins: 0,
      podiums: 0,
      currentLeague: "BRONZE",
      language: "fr",
      duelPreferences: { acceptsDuels: true, isAbsent: false },
      ...u,
      toJSON() {
        return { ...this };
      },
    };
    users.set(rec.id, rec);
    return rec;
  };

  db.friendships = {
    async findByPk(id) {
      return friendships.get(id) || null;
    },
    async findOne({ where }) {
      for (const r of friendships.values()) {
        if (matchesWhere(r, where)) return r;
      }
      return null;
    },
    async findAll({ where }) {
      return Array.from(friendships.values()).filter((r) => matchesWhere(r, where));
    },
    async count({ where }) {
      return Array.from(friendships.values()).filter((r) => matchesWhere(r, where)).length;
    },
    async create(data) {
      return createMockRecord(friendships, "id", {
        ...data,
        createdAt: new Date(),
        updatedAt: new Date(),
      });
    },
  };

  db.users = {
    async findByPk(id) {
      return users.get(id) || null;
    },
    async findOne({ where }) {
      // Minimal support for login/id lookup
      const { Op } = require("sequelize");
      if (where && where[Op.or]) {
        for (const u of users.values()) {
          for (const clause of where[Op.or]) {
            if (clause?.logic && typeof clause.logic === "string") {
              const target = clause.logic.toLowerCase();
              if (u.id.toLowerCase() === target || (u.login && u.login.toLowerCase() === target)) {
                return u;
              }
            }
          }
        }
      }
      for (const u of users.values()) {
        if (matchesWhere(u, where)) return u;
      }
      return null;
    },
    async findAll({ where }) {
      return Array.from(users.values()).filter((u) => matchesWhere(u, where));
    },
  };

  db.activities = {
    async findAll({ where }) {
      return activities.filter((a) => matchesWhere(a, where));
    },
  };

  emailService.clearLog();
  pushNotificationService.clearMemoryCacheForTests();

  return {
    friendships,
    users,
    activities,
    seedUser,
    restore() {
      db.friendships = origFriendships;
      db.users = origUsers;
      db.activities = origActivities;
    },
  };
}

test("buildEmailActionUrl generates friends links for web and mobile", () => {
  const webUrl = buildEmailActionUrl("friends", { tab: "received" }, "web", "https://rowerrace.com");
  assert.equal(webUrl, "https://rowerrace.com?friends=received");

  const mobileUrl = buildEmailActionUrl("friends", { tab: "received" }, "mobile", "https://rowerrace.com");
  assert.equal(mobileUrl, "https://rowerrace.com/app/friends?tab=received");
});

test("computeHeadToHeadMap calculates wins, losses, draws, DNF and filters invalid races", () => {
  const activities = [
    // Race 1: me finishes 1st, bob finishes 2nd -> win
    { activityId: "r1", userId: "me", raceMode: "race", status: "finished", finalRank: 1, elapsedTime: 400 },
    { activityId: "r1", userId: "bob", raceMode: "race", status: "finished", finalRank: 2, elapsedTime: 410 },
    // Race 2: me finishes 3rd, bob finishes 2nd -> loss
    { activityId: "r2", userId: "me", raceMode: "race", status: "finished", finalRank: 3, elapsedTime: 430 },
    { activityId: "r2", userId: "bob", raceMode: "race", status: "finished", finalRank: 2, elapsedTime: 420 },
    // Race 3: me finishes, bob DNF -> win
    { activityId: "r3", userId: "me", raceMode: "race", status: "finished", finalRank: 1, elapsedTime: 390 },
    { activityId: "r3", userId: "bob", raceMode: "race", status: "abandoned", isDnf: true },
    // Race 4: exact tie -> draw (counts in racesTogether, excluded from winRate denominator)
    { activityId: "r4", userId: "me", raceMode: "race", status: "finished", finalRank: 2, elapsedTime: 405 },
    { activityId: "r4", userId: "bob", raceMode: "race", status: "finished", finalRank: 2, elapsedTime: 405 },
    // Race 5: both DNF -> ignored
    { activityId: "r5", userId: "me", raceMode: "race", status: "out_of_time", isDnf: true },
    { activityId: "r5", userId: "bob", raceMode: "race", status: "abandoned", isDnf: true },
    // Race 6: simulated -> ignored
    { activityId: "r6", userId: "me", raceMode: "race", status: "finished", finalRank: 1, isSimulated: true },
    { activityId: "r6", userId: "bob", raceMode: "race", status: "finished", finalRank: 2, isSimulated: true },
    // Race 7: bot -> ignored
    { activityId: "r7", userId: "me", raceMode: "race", status: "finished", finalRank: 1 },
    { activityId: "r7", userId: "bob", raceMode: "race", status: "finished", finalRank: 2, isBot: true },
    // Race 8: solo -> ignored
    { activityId: "r8", userId: "me", raceMode: "solo", status: "finished", finalRank: 1 },
    { activityId: "r8", userId: "bob", raceMode: "solo", status: "finished", finalRank: 2 },
    // Race 9: carol without rank, fallback elapsedTime -> loss
    { activityId: "r9", userId: "me", raceMode: "race", status: "finished", elapsedTime: 500 },
    { activityId: "r9", userId: "carol", raceMode: "race", status: "finished", elapsedTime: 495 },
  ];

  const map = computeHeadToHeadMap("me", ["bob", "carol", "dave"], activities);

  assert.deepEqual(map.get("bob"), {
    racesTogether: 4,
    wins: 2,
    losses: 1,
    draws: 1,
    winRate: 66.7,
  });
  assert.deepEqual(map.get("carol"), {
    racesTogether: 1,
    wins: 0,
    losses: 1,
    draws: 0,
    winRate: 0,
  });
  assert.deepEqual(map.get("dave"), {
    racesTogether: 0,
    wins: 0,
    losses: 0,
    draws: 0,
    winRate: 0,
  });
});

test("friend request lifecycle: send, email, self-block, duplicate-block, reciprocal auto-accept, decline, remove", async () => {
  const mock = setupMocks();
  try {
    mock.seedUser({ id: "alice", name: "Alice", login: "alice", email: "alice@example.com", totalCareerPoints: 300 });
    mock.seedUser({ id: "bob", name: "Bob", login: "bob", email: "bob@example.com", totalCareerPoints: 500 });
    mock.seedUser({ id: "carol", name: "Carol", login: "carol", email: "carol@example.com", totalCareerPoints: 200 });

    // Self-invite blocked
    await assert.rejects(
      () => friendService.sendFriendRequest("alice", "alice"),
      (err) => err instanceof FriendServiceError && err.code === "SELF_INVITE"
    );

    // Send request Alice -> Bob
    const res1 = await friendService.sendFriendRequest("alice", "bob");
    assert.equal(res1.autoAccepted, false);
    assert.equal(res1.friendship.status, "PENDING");

    // Wait briefly for fire-and-forget email
    await new Promise((r) => setTimeout(r, 20));
    const sentEmails = emailService.getSentEmails();
    assert.equal(sentEmails.length, 1);
    assert.equal(sentEmails[0].to, "bob@example.com");
    assert.match(sentEmails[0].text, /friends=received/);

    // Duplicate blocked
    await assert.rejects(
      () => friendService.sendFriendRequest("alice", "bob"),
      (err) => err instanceof FriendServiceError && err.code === "REQUEST_ALREADY_SENT"
    );

    // Pending count for Bob
    assert.equal(await friendService.getPendingReceivedCount("bob"), 1);
    assert.equal(await friendService.getPendingReceivedCount("alice"), 0);

    // Reciprocal request Bob -> Alice auto-accepts!
    const res2 = await friendService.sendFriendRequest("bob", "alice");
    assert.equal(res2.autoAccepted, true);
    assert.equal(res2.friendship.status, "ACCEPTED");
    assert.equal(await friendService.getPendingReceivedCount("bob"), 0);

    // Already friends blocked
    await assert.rejects(
      () => friendService.sendFriendRequest("alice", "bob"),
      (err) => err instanceof FriendServiceError && err.code === "ALREADY_FRIENDS"
    );

    // Alice -> Carol: decline deletes row so re-invite works
    const res3 = await friendService.sendFriendRequest("alice", "carol");
    await assert.rejects(
      () => friendService.acceptFriendRequest("alice", res3.friendship.id),
      (err) => err instanceof FriendServiceError && err.code === "FORBIDDEN"
    );
    await friendService.declineOrCancelRequest("carol", res3.friendship.id);
    assert.equal(await friendService.getPendingReceivedCount("carol"), 0);

    // Re-invite works after decline
    const res4 = await friendService.sendFriendRequest("alice", "carol");
    assert.equal(res4.friendship.status, "PENDING");
    await friendService.acceptFriendRequest("carol", res4.friendship.id);

    // Batch status
    const statuses = await friendService.getRelationshipStatuses("alice", ["alice", "bob", "carol", "stranger"]);
    assert.equal(statuses.find((s) => s.userId === "alice").status, "self");
    assert.equal(statuses.find((s) => s.userId === "bob").status, "accepted");
    assert.equal(statuses.find((s) => s.userId === "carol").status, "accepted");
    assert.equal(statuses.find((s) => s.userId === "stranger").status, "none");

    // Seed activities for leaderboard sorting
    mock.activities.push(
      { activityId: "race1", userId: "alice", raceMode: "race", status: "finished", finalRank: 1, elapsedTime: 400 },
      { activityId: "race1", userId: "bob", raceMode: "race", status: "finished", finalRank: 2, elapsedTime: 410 },
      { activityId: "race2", userId: "alice", raceMode: "race", status: "finished", finalRank: 1, elapsedTime: 390 },
      { activityId: "race2", userId: "carol", raceMode: "race", status: "finished", finalRank: 2, elapsedTime: 420 },
      { activityId: "race3", userId: "alice", raceMode: "race", status: "finished", finalRank: 2, elapsedTime: 415 },
      { activityId: "race3", userId: "bob", raceMode: "race", status: "finished", finalRank: 1, elapsedTime: 400 }
    );

    const lbPoints = await friendService.getFriendsLeaderboard("alice", "points");
    assert.deepEqual(
      lbPoints.entries.map((e) => e.userId),
      ["bob", "alice", "carol"]
    );
    assert.equal(lbPoints.entries[0].headToHead.wins, 1);
    assert.equal(lbPoints.entries[0].headToHead.losses, 1);
    assert.equal(lbPoints.entries[1].isMe, true);
    assert.equal(lbPoints.entries[2].headToHead.winRate, 100);

    const lbWinRate = await friendService.getFriendsLeaderboard("alice", "winRate");
    assert.equal(lbWinRate.entries[0].userId, "carol");

    // Remove friend
    await friendService.removeFriend("alice", "bob");
    const afterRemove = await friendService.getFriends("alice");
    assert.deepEqual(
      afterRemove.friends.map((f) => f.userId),
      ["carol"]
    );
  } finally {
    mock.restore();
  }
});

test("allowFriendRequests privacy flag: 403 on incoming request, outgoing allowed, reciprocal auto-accept, search & status enrichment", async () => {
  const mock = setupMocks();
  const userStore = require("../dist/services/user-store.service").default;
  const origSearch = userStore.searchUsersByPseudo.bind(userStore);
  try {
    mock.seedUser({ id: "alice", name: "Alice", login: "alice", allowFriendRequests: true });
    mock.seedUser({ id: "private_bob", name: "Private Bob", login: "private_bob", allowFriendRequests: false });
    mock.seedUser({ id: "carol", name: "Carol", login: "carol", allowFriendRequests: true });

    // Incoming request to user with allowFriendRequests = false -> 403 Forbidden
    await assert.rejects(
      () => friendService.sendFriendRequest("alice", "private_bob"),
      (err) =>
        err instanceof FriendServiceError &&
        err.statusCode === 403 &&
        err.code === "FRIEND_REQUESTS_DISABLED"
    );

    // Outgoing request from user with allowFriendRequests = false -> allowed
    const outgoing = await friendService.sendFriendRequest("private_bob", "alice");
    assert.equal(outgoing.autoAccepted, false);
    assert.equal(outgoing.friendship.status, "PENDING");

    // Reciprocal request from Alice to Private Bob auto-accepts existing pending request
    const autoAcc = await friendService.sendFriendRequest("alice", "private_bob");
    assert.equal(autoAcc.autoAccepted, true);
    assert.equal(autoAcc.friendship.status, "ACCEPTED");

    // Statuses include allowFriendRequests
    const statuses = await friendService.getRelationshipStatuses("alice", ["alice", "private_bob", "carol"]);
    assert.equal(statuses.find((s) => s.userId === "alice").allowFriendRequests, false);
    assert.equal(statuses.find((s) => s.userId === "private_bob").allowFriendRequests, false);
    assert.equal(statuses.find((s) => s.userId === "private_bob").status, "accepted");
    assert.equal(statuses.find((s) => s.userId === "carol").allowFriendRequests, true);
    assert.equal(statuses.find((s) => s.userId === "carol").status, "none");

    // Search enrichment via friendService.searchUsers
    userStore.searchUsersByPseudo = async () => [
      { id: "private_bob", login: "private_bob", name: "Private Bob", currentLeague: "BRONZE", allowFriendRequests: false },
      { id: "carol", login: "carol", name: "Carol", currentLeague: "SILVER", allowFriendRequests: true },
    ];
    const searchRes = await friendService.searchUsers("alice", "bo");
    assert.equal(searchRes.length, 2);
    assert.equal(searchRes[0].userId, "private_bob");
    assert.equal(searchRes[0].allowFriendRequests, false);
    assert.equal(searchRes[0].relationshipStatus, "accepted");
    assert.equal(searchRes[1].userId, "carol");
    assert.equal(searchRes[1].allowFriendRequests, true);
    assert.equal(searchRes[1].relationshipStatus, "none");
  } finally {
    userStore.searchUsersByPseudo = origSearch;
    mock.restore();
  }
});

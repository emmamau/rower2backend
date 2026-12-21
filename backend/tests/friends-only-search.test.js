const test = require("node:test");
const assert = require("node:assert/strict");

const db = require("../dist/models").default;
const friendService = require("../dist/services/friend.service").default;
const userStore = require("../dist/services/user-store.service").default;
const userController = require("../dist/controllers/user.controller");
const duelService = require("../dist/services/duel.service").default;

function createMockRecord(data) {
  return {
    ...data,
    toJSON() {
      return { ...this };
    },
  };
}

function createMockRes() {
  return {
    statusCode: 200,
    body: null,
    status(code) {
      this.statusCode = code;
      return this;
    },
    json(payload) {
      this.body = payload;
      return this;
    },
  };
}

test("searchAcceptedFriends & getAcceptedFriendIds filter accepted only, sort alphabetically, exclude revoked/self", async () => {
  const origFindAllFriendships = db.friendships.findAll;
  const origFindAllUsers = db.users.findAll;

  const mockFriendships = [
    createMockRecord({
      id: "f1",
      requesterUserId: "u_me",
      recipientUserId: "u_zoe",
      status: "ACCEPTED",
    }),
    createMockRecord({
      id: "f2",
      requesterUserId: "u_alice",
      recipientUserId: "u_me",
      status: "ACCEPTED",
    }),
    createMockRecord({
      id: "f3",
      requesterUserId: "u_me",
      recipientUserId: "u_revoked",
      status: "ACCEPTED",
    }),
    createMockRecord({
      id: "f4",
      requesterUserId: "u_me",
      recipientUserId: "u_pending",
      status: "PENDING",
    }),
  ];

  const mockUsers = [
    createMockRecord({
      id: "u_zoe",
      login: "ZoeRow",
      name: "Zoé Martin",
      currentLeague: "GOLD",
      country: "FR",
      allowFriendRequests: false, // already accepted -> MUST still appear
      isRevoked: false,
    }),
    createMockRecord({
      id: "u_alice",
      login: "alice_k",
      name: "Alice Dupont",
      currentLeague: "SILVER",
      allowFriendRequests: true,
      isRevoked: false,
    }),
    createMockRecord({
      id: "u_revoked",
      login: "revoked_user",
      name: "Revoked",
      currentLeague: "BRONZE",
      isRevoked: true,
    }),
  ];

  db.friendships.findAll = async (opts) => {
    const statusFilter = opts?.where?.status;
    return mockFriendships.filter((r) => !statusFilter || r.status === statusFilter);
  };
  db.users.findAll = async () => mockUsers;

  try {
    const ids = await friendService.getAcceptedFriendIds("u_me");
    assert.deepEqual(Array.from(ids).sort(), ["u_alice", "u_revoked", "u_zoe"]);
    assert.equal(ids.has("u_pending"), false);
    assert.equal(ids.has("u_me"), false);

    // Empty query -> alphabetical, excludes revoked, keeps allowFriendRequests: false
    const all = await friendService.searchAcceptedFriends("u_me", "", 100);
    assert.equal(all.length, 2);
    assert.deepEqual(
      all.map((u) => u.login),
      ["alice_k", "ZoeRow"]
    );
    assert.equal(all[0].isFriend, true);
    assert.equal(all[1].isFriend, true);
    assert.equal(all[1].allowFriendRequests, false);

    // Query filters by name or login (case-insensitive)
    const filtered = await friendService.searchAcceptedFriends("u_me", "martin", 100);
    assert.equal(filtered.length, 1);
    assert.equal(filtered[0].login, "ZoeRow");

    // Single-character query works in friendsOnly mode
    const singleChar = await friendService.searchAcceptedFriends("u_me", "z", 100);
    assert.equal(singleChar.length, 1);
    assert.equal(singleChar[0].id, "u_zoe");
  } finally {
    db.friendships.findAll = origFindAllFriendships;
    db.users.findAll = origFindAllUsers;
  }
});

test("userController.searchUsers handles friendsOnly=true (empty q, limit 100) and friendsOnly=false (isFriend badge)", async () => {
  const origSearchAccepted = friendService.searchAcceptedFriends;
  const origGetAcceptedIds = friendService.getAcceptedFriendIds;
  const origSearchByPseudo = userStore.searchUsersByPseudo;

  friendService.searchAcceptedFriends = async (uid, q, limit) => {
    assert.equal(uid, "u_me");
    assert.equal(q, "");
    assert.equal(limit, 100);
    return [
      {
        id: "u_alice",
        login: "alice_k",
        name: "Alice",
        currentLeague: "SILVER",
        allowFriendRequests: true,
        isFriend: true,
      },
    ];
  };
  friendService.getAcceptedFriendIds = async () => new Set(["u_alice"]);
  userStore.searchUsersByPseudo = async () => [
    {
      id: "u_alice",
      login: "alice_k",
      name: "Alice",
      currentLeague: "SILVER",
      allowFriendRequests: true,
    },
    {
      id: "u_stranger",
      login: "stranger_x",
      name: "Stranger",
      currentLeague: "BRONZE",
      allowFriendRequests: true,
    },
  ];

  try {
    // friendsOnly=true with empty query
    const resFriends = createMockRes();
    await userController.searchUsers(
      { query: { q: "", friendsOnly: "true" }, user: { id: "u_me" } },
      resFriends
    );
    assert.equal(resFriends.statusCode, 200);
    assert.equal(resFriends.body.users.length, 1);
    assert.equal(resFriends.body.users[0].isFriend, true);

    // friendsOnly=false enriches isFriend
    const resAll = createMockRes();
    await userController.searchUsers(
      { query: { q: "al", friendsOnly: "false" }, user: { id: "u_me" } },
      resAll
    );
    assert.equal(resAll.statusCode, 200);
    assert.equal(resAll.body.users.length, 2);
    assert.equal(resAll.body.users[0].isFriend, true);
    assert.equal(resAll.body.users[1].isFriend, false);

    // friendsOnly=false with query < 2 chars returns empty
    const resShort = createMockRes();
    await userController.searchUsers(
      { query: { q: "a", friendsOnly: "false" }, user: { id: "u_me" } },
      resShort
    );
    assert.equal(resShort.statusCode, 200);
    assert.deepEqual(resShort.body.users, []);
  } finally {
    friendService.searchAcceptedFriends = origSearchAccepted;
    friendService.getAcceptedFriendIds = origGetAcceptedIds;
    userStore.searchUsersByPseudo = origSearchByPseudo;
  }
});

test("duelService.findAvailablePlayersForSlot filters by friendsOnly and attaches isFriend", async () => {
  const origGetAllUsers = userStore.getAllUsers;
  const origFindUser = userStore.findUser;
  const origGetAcceptedIds = friendService.getAcceptedFriendIds;
  const origCheckAvail = duelService.checkPlayerAvailabilityForSlot;
  const origExpire = duelService.expireOverdueChallenges;

  const mockUsers = [
    { id: "u_me", login: "me", name: "Me", currentLeague: "GOLD", duelsWon: 5, duelPoints: 100 },
    { id: "u_friend", login: "friend1", name: "Friend", currentLeague: "GOLD", duelsWon: 2, duelPoints: 40 },
    { id: "u_other", login: "other1", name: "Other", currentLeague: "GOLD", duelsWon: 10, duelPoints: 200 },
  ];

  userStore.getAllUsers = async () => mockUsers;
  userStore.findUser = async (id) => mockUsers.find((u) => u.id === id) || null;
  friendService.getAcceptedFriendIds = async () => new Set(["u_friend"]);
  duelService.checkPlayerAvailabilityForSlot = async () => ({ available: true });
  duelService.expireOverdueChallenges = async () => {};

  const slotStart = new Date("2026-12-22T18:00:00.000Z");

  try {
    const allPlayers = await duelService.findAvailablePlayersForSlot({
      slotStart,
      requesterId: "u_me",
      friendsOnly: false,
    });
    assert.equal(allPlayers.length, 2);
    assert.equal(allPlayers[0].id, "u_other");
    assert.equal(allPlayers[0].isFriend, false);
    assert.equal(allPlayers[1].id, "u_friend");
    assert.equal(allPlayers[1].isFriend, true);

    const friendsOnly = await duelService.findAvailablePlayersForSlot({
      slotStart,
      requesterId: "u_me",
      friendsOnly: true,
    });
    assert.equal(friendsOnly.length, 1);
    assert.equal(friendsOnly[0].id, "u_friend");
    assert.equal(friendsOnly[0].isFriend, true);

    const unauthFriends = await duelService.findAvailablePlayersForSlot({
      slotStart,
      requesterId: undefined,
      friendsOnly: true,
    });
    assert.deepEqual(unauthFriends, []);
  } finally {
    userStore.getAllUsers = origGetAllUsers;
    userStore.findUser = origFindUser;
    friendService.getAcceptedFriendIds = origGetAcceptedIds;
    duelService.checkPlayerAvailabilityForSlot = origCheckAvail;
    duelService.expireOverdueChallenges = origExpire;
  }
});

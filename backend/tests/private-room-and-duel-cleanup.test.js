const test = require("node:test");
const assert = require("node:assert/strict");

const {
  SCHEDULED_ROOM_GRACE_MS,
  ACCEPTED_DUEL_GRACE_MS,
  isPrivateRoomObsolete,
  isDuelChallengeObsolete,
} = require("../dist/utils/room-cleanup.util");
const raceManager = require("../dist/services/race-manager.service").default;

test("isPrivateRoomObsolete enforces terminal statuses, 2h scheduled grace, and permanent/active guards", () => {
  const nowMs = Date.UTC(2026, 5, 1, 12, 0, 0);

  for (const status of [
    "FINISHED",
    "COMPLETED",
    "CLOSED",
    "CANCELLED",
    "ABANDONED",
    "STOPPED",
    "EXPIRED",
    "ARCHIVED",
  ]) {
    assert.equal(isPrivateRoomObsolete({ status }, nowMs), true);
  }

  // Permanent room must NEVER be purged
  assert.equal(
    isPrivateRoomObsolete(
      {
        status: "COMPLETED",
        isPermanent: true,
        scheduledStartTime: new Date(nowMs - 10 * 60 * 60 * 1000),
      },
      nowMs
    ),
    false
  );
  assert.equal(
    isPrivateRoomObsolete(
      {
        status: "CANCELLED",
        permanentRoomId: "perm_123",
      },
      nowMs
    ),
    false
  );

  // Active RUNNING / COUNTDOWN must NEVER be purged
  assert.equal(
    isPrivateRoomObsolete(
      {
        status: "RUNNING",
        scheduledStartTime: new Date(nowMs - 5 * 60 * 60 * 1000),
      },
      nowMs
    ),
    false
  );
  assert.equal(isPrivateRoomObsolete({ status: "COUNTDOWN" }, nowMs), false);

  // Future or within-grace scheduled LOBBY room is kept
  assert.equal(
    isPrivateRoomObsolete(
      {
        status: "LOBBY",
        scheduledStartTime: new Date(nowMs + 60 * 60 * 1000),
      },
      nowMs
    ),
    false
  );
  assert.equal(
    isPrivateRoomObsolete(
      {
        status: "LOBBY",
        scheduledStartTime: new Date(nowMs - (SCHEDULED_ROOM_GRACE_MS - 60000)),
      },
      nowMs
    ),
    false
  );

  // Overdue scheduled LOBBY room (> 2h past scheduledStartTime) is obsolete
  assert.equal(
    isPrivateRoomObsolete(
      {
        status: "LOBBY",
        scheduledStartTime: new Date(nowMs - (SCHEDULED_ROOM_GRACE_MS + 60000)),
      },
      nowMs
    ),
    true
  );

  // Manual LOBBY room without scheduledStartTime is kept
  assert.equal(isPrivateRoomObsolete({ status: "LOBBY" }, nowMs), false);
});

test("isDuelChallengeObsolete enforces terminal statuses, pending expiry, and 30m accepted grace", () => {
  const nowMs = Date.UTC(2026, 5, 1, 12, 0, 0);

  for (const status of [
    "FINISHED",
    "COMPLETED",
    "CANCELLED",
    "DECLINED",
    "REFUSED",
    "EXPIRED",
    "FORFEIT",
  ]) {
    assert.equal(
      isDuelChallengeObsolete({ status, slotStart: new Date(nowMs + 3600000) }, nowMs),
      true
    );
  }

  assert.equal(
    isDuelChallengeObsolete({ status: "PENDING", slotStart: new Date(nowMs - 1000) }, nowMs),
    true
  );
  assert.equal(
    isDuelChallengeObsolete({ status: "PENDING", slotStart: new Date(nowMs + 3600000) }, nowMs),
    false
  );
  assert.equal(
    isDuelChallengeObsolete(
      {
        status: "ACCEPTED",
        slotStart: new Date(nowMs - 3600000),
        slotEnd: new Date(nowMs - (ACCEPTED_DUEL_GRACE_MS - 60000)),
      },
      nowMs
    ),
    false
  );
  assert.equal(
    isDuelChallengeObsolete(
      {
        status: "ACCEPTED",
        slotStart: new Date(nowMs - 3600000),
        slotEnd: new Date(nowMs - (ACCEPTED_DUEL_GRACE_MS + 60000)),
      },
      nowMs
    ),
    true
  );
});

test("raceManager.cleanupObsoletePrivateRacesForUser closes host obsolete rooms and preserves permanent/active rooms", () => {
  const now = new Date();
  const hostId = `cleanup_host_${Date.now()}`;

  const finishedRoom = raceManager.createPrivateRace({
    hostUserId: hostId,
    hostUserName: "Host",
    title: "Finished",
    targetDistance: 2000,
    startMode: "manual",
  });
  finishedRoom.status = "COMPLETED";

  const overdueRoom = raceManager.createPrivateRace({
    hostUserId: hostId,
    hostUserName: "Host",
    title: "Overdue",
    targetDistance: 2000,
    startMode: "scheduled",
    scheduledStartTime: new Date(now.getTime() - 3 * 60 * 60 * 1000),
  });

  const permanentRoom = raceManager.createPrivateRace({
    hostUserId: hostId,
    hostUserName: "Host",
    title: "Permanent",
    targetDistance: 2000,
    startMode: "scheduled",
    scheduledStartTime: new Date(now.getTime() - 5 * 60 * 60 * 1000),
  });
  permanentRoom.isPermanent = true;
  permanentRoom.status = "COMPLETED";

  const activeWaitingRoom = raceManager.createPrivateRace({
    hostUserId: hostId,
    hostUserName: "Host",
    title: "Active Waiting",
    targetDistance: 2000,
    startMode: "scheduled",
    scheduledStartTime: new Date(now.getTime() + 60 * 60 * 1000),
  });

  const result = raceManager.cleanupObsoletePrivateRacesForUser([hostId], [], now);
  assert.equal(result.closedRoomIds.includes(finishedRoom.id), true);
  assert.equal(result.closedRoomIds.includes(overdueRoom.id), true);
  assert.equal(result.closedRoomIds.includes(permanentRoom.id), false);
  assert.equal(result.closedRoomIds.includes(activeWaitingRoom.id), false);

  // Idempotent second call
  const second = raceManager.cleanupObsoletePrivateRacesForUser([hostId], [], now);
  assert.deepEqual(second.closedRoomIds, []);

  // Cleanup test fixtures
  raceManager.closePrivateRace(permanentRoom.id, hostId, true);
  raceManager.closePrivateRace(activeWaitingRoom.id, hostId, true);
});

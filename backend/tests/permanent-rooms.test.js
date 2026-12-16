const assert = require("assert");
const path = require("path");

const {
  normalizeAndValidatePermanentPin,
  computeNextOccurrence,
  parseTimeOfDay,
} = require(path.join(__dirname, "..", "dist", "utils", "recurrence.util"));
const { RaceManager } = require(path.join(__dirname, "..", "dist", "services", "race-manager.service"));
const permanentRoomService = require(path.join(__dirname, "..", "dist", "services", "permanent-room.service")).default;

async function runTests() {
  console.log("=== Permanent Rooms Test Suite ===");

  // 1. PIN validation (strictly 5 alphanumeric chars)
  assert.strictEqual(normalizeAndValidatePermanentPin("par26"), "PAR26");
  assert.strictEqual(normalizeAndValidatePermanentPin("  dim10 "), "DIM10");
  assert.strictEqual(normalizeAndValidatePermanentPin("12345"), "12345");
  assert.strictEqual(normalizeAndValidatePermanentPin("ABCD"), null, "4 chars should be rejected");
  assert.strictEqual(normalizeAndValidatePermanentPin("ABCDEF"), null, "6 chars should be rejected");
  assert.strictEqual(normalizeAndValidatePermanentPin("PA-26"), null, "Symbols should be rejected");
  assert.strictEqual(normalizeAndValidatePermanentPin(""), null, "Empty should be rejected");
  console.log("  [PASS] PIN validation (strictly 5 alphanumeric chars)");

  // 2. Time of day validation
  assert.deepStrictEqual(parseTimeOfDay("10:00"), { hour: 10, minute: 0, normalized: "10:00" });
  assert.deepStrictEqual(parseTimeOfDay("9:05"), { hour: 9, minute: 5, normalized: "09:05" });
  assert.strictEqual(parseTimeOfDay("24:00"), null);
  assert.strictEqual(parseTimeOfDay("10:60"), null);
  assert.strictEqual(parseTimeOfDay("bad"), null);
  console.log("  [PASS] timeOfDay parsing");

  // 3. Weekly recurrence (Europe/Paris, every Sunday at 10:00)
  // Wednesday 2026-12-16 08:00 UTC (09:00 Paris) -> Sunday 2026-12-20 09:00 UTC (10:00 Paris CET)
  const afterWed = new Date("2026-12-16T08:00:00.000Z");
  const nextSunday = computeNextOccurrence(
    {
      recurrenceMode: "weekly",
      weekdays: [0],
      timeOfDay: "10:00",
      timezone: "Europe/Paris",
    },
    afterWed
  );
  assert.strictEqual(nextSunday.toISOString(), "2026-12-20T09:00:00.000Z");

  // DST test: summer time in Europe/Paris (UTC+2)
  // Saturday 2026-07-04 12:00 UTC -> Sunday 2026-07-05 08:00 UTC (10:00 Paris CEST)
  const summerNext = computeNextOccurrence(
    {
      recurrenceMode: "weekly",
      weekdays: [0],
      timeOfDay: "10:00",
      timezone: "Europe/Paris",
    },
    new Date("2026-07-04T12:00:00.000Z")
  );
  assert.strictEqual(summerNext.toISOString(), "2026-07-05T08:00:00.000Z");
  console.log("  [PASS] Weekly recurrence with DST (Europe/Paris)");

  // 4. Interval days recurrence (every 3 days at 19:30 Europe/Paris)
  const nextInterval = computeNextOccurrence(
    {
      recurrenceMode: "interval_days",
      intervalDays: 3,
      anchorDate: "2026-12-16",
      timeOfDay: "19:30",
      timezone: "Europe/Paris",
    },
    new Date("2026-12-16T20:00:00.000Z") // After 19:30 on day 0
  );
  assert.strictEqual(nextInterval.toISOString(), "2026-12-19T18:30:00.000Z");
  console.log("  [PASS] Interval-days recurrence");

  // 5. RaceManager PIN reservation
  const rm = RaceManager.getInstance();
  rm.reservePermanentPin("PARIS");
  assert.strictEqual(rm.isPermanentPinReserved("paris"), true);
  rm.releasePermanentPin("PARIS");
  assert.strictEqual(rm.isPermanentPinReserved("PARIS"), false);
  console.log("  [PASS] RaceManager PIN reservation/release");

  // 6. Access gating via PermanentRoomService (in-memory cache without DB writes)
  const futureDate = new Date(Date.now() + 2 * 24 * 60 * 60 * 1000);
  const testRoom = {
    id: "PERM_TEST_1",
    pinCode: "DIM10",
    title: "Sortie Dimanche Paris",
    scenery: "paris",
    targetDistance: 10000,
    maxDurationMinutes: 60,
    maxParticipants: 2,
    noShowTimeoutMinutes: 120,
    isActive: true,
    recurrenceMode: "weekly",
    weekdays: [0],
    intervalDays: null,
    timeOfDay: "10:00",
    anchorDate: null,
    timezone: "Europe/Paris",
    nextStartAt: futureDate,
    currentRaceId: null,
    lastRaceId: null,
    createdByUserId: "admin_1",
  };
  permanentRoomService.cache.set(testRoom.id, testRoom);
  permanentRoomService.pinToRoomId.set(testRoom.pinCode, testRoom.id);
  rm.reservePermanentPin(testRoom.pinCode);

  // 6a. Locked before opening time
  const lockedEval = await permanentRoomService.evaluateJoinAccess("DIM10", "user_1", false, new Date());
  assert.strictEqual(lockedEval.matched, true);
  assert.strictEqual(lockedEval.allowed, false);
  assert.strictEqual(lockedEval.statusCode, 423);
  assert.strictEqual(lockedEval.errorCode, "PERMANENT_ROOM_LOCKED");
  assert.ok(lockedEval.formattedNextStart && lockedEval.formattedNextStart.length > 0);
  console.log("  [PASS] Time-lock rejects early join with formatted next start");

  // 6b. Disabled room rejects join (PIN stays reserved!)
  testRoom.isActive = false;
  const disabledEval = await permanentRoomService.evaluateJoinAccess("DIM10", "user_1", false, new Date());
  assert.strictEqual(disabledEval.allowed, false);
  assert.strictEqual(disabledEval.statusCode, 403);
  assert.strictEqual(disabledEval.errorCode, "PERMANENT_ROOM_DISABLED");
  assert.strictEqual(rm.isPermanentPinReserved("DIM10"), true);
  testRoom.isActive = true;
  console.log("  [PASS] Disabled room rejects join while preserving PIN reservation");

  // 6c. Opens on time & allows join up to maxParticipants
  const openTime = new Date(futureDate.getTime() + 1000);
  const openEval = await permanentRoomService.evaluateJoinAccess("DIM10", "user_1", false, openTime);
  assert.strictEqual(openEval.allowed, true);
  assert.ok(openEval.race);
  const liveRace = openEval.race;
  assert.strictEqual(liveRace.isPermanent, true);
  assert.strictEqual(liveRace.maxParticipants, 2);

  // Fill up capacity (2/2)
  liveRace.participants.set("user_1", { userId: "user_1", userName: "Alice", lane: 1, joinedAt: openTime });
  liveRace.participants.set("user_2", { userId: "user_2", userName: "Bob", lane: 2, joinedAt: openTime });

  const fullEval = await permanentRoomService.evaluateJoinAccess("DIM10", "user_3", false, openTime);
  assert.strictEqual(fullEval.allowed, false);
  assert.strictEqual(fullEval.statusCode, 403);
  assert.strictEqual(fullEval.errorCode, "PERMANENT_ROOM_FULL");
  // Already joined player can still reconnect
  const reconnectEval = await permanentRoomService.evaluateJoinAccess("DIM10", "user_1", false, openTime);
  assert.strictEqual(reconnectEval.allowed, true);
  console.log("  [PASS] Capacity limit enforced; already-joined user can reconnect");

  // 6d. Admin-only start enforces mandatory 15-second countdown
  const nonAdminStart = rm.startOrResetPrivateRace(liveRace.id, { hostUserId: "user_1", isAdmin: false, countdownSeconds: 3 });
  assert.ok("error" in nonAdminStart);
  assert.strictEqual(nonAdminStart.statusCode, 403);

  const adminStart = await permanentRoomService.triggerStart(testRoom.id, "admin_1");
  assert.strictEqual(adminStart.countdownSeconds, 15);
  assert.strictEqual(liveRace.status, "COUNTDOWN");
  console.log("  [PASS] Admin-only start triggers mandatory 15s countdown");

  // 6e. New players rejected during COUNTDOWN
  const lateEval = await permanentRoomService.evaluateJoinAccess("DIM10", "user_4", false, openTime);
  assert.strictEqual(lateEval.allowed, false);
  assert.strictEqual(lateEval.statusCode, 409);
  assert.strictEqual(lateEval.errorCode, "PERMANENT_ROOM_IN_PROGRESS");
  console.log("  [PASS] New player rejected during COUNTDOWN");

  // 6f. Auto-advance on finish schedules next occurrence & keeps PIN
  await permanentRoomService.onRaceFinished(testRoom.id, liveRace.id, "COMPLETED", openTime);
  assert.strictEqual(testRoom.currentRaceId, null);
  assert.strictEqual(testRoom.lastRaceId, liveRace.id);
  assert.ok(new Date(testRoom.nextStartAt).getTime() > openTime.getTime());
  assert.strictEqual(rm.isPermanentPinReserved("DIM10"), true);
  console.log("  [PASS] Auto-advance on finish schedules next occurrence & keeps PIN");

  // Cleanup
  rm.unregisterPermanentRaceState(liveRace.id, testRoom.pinCode);
  rm.releasePermanentPin(testRoom.pinCode);
  permanentRoomService.cache.delete(testRoom.id);
  permanentRoomService.pinToRoomId.delete(testRoom.pinCode);

  console.log("=== ALL PERMANENT ROOM TESTS PASSED ===");
  process.exit(0);
}

runTests().catch((err) => {
  console.error("Test failed:", err);
  process.exit(1);
});

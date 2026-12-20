const assert = require("assert");
const path = require("path");

const {
  normalizeAndValidatePermanentPin,
  computeNextOccurrence,
  parseTimeOfDay,
  DEFAULT_OPEN_BEFORE_START_MINUTES,
  validateOpenBeforeStartMinutes,
  normalizeOpenBeforeStartMinutes,
  formatOpenWindowMinutes,
  computePermanentRoomWindow,
} = require(path.join(__dirname, "..", "dist", "utils", "recurrence.util"));
const { RaceManager, getWaitingStatusMessage } = require(path.join(__dirname, "..", "dist", "services", "race-manager.service"));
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
    openBeforeStartMinutes: 30,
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

  // 5b. openBeforeStartMinutes validation & formatting helpers
  assert.strictEqual(DEFAULT_OPEN_BEFORE_START_MINUTES, 30);
  assert.strictEqual(normalizeOpenBeforeStartMinutes(null), 30);
  assert.strictEqual(normalizeOpenBeforeStartMinutes(undefined), 30);
  assert.strictEqual(normalizeOpenBeforeStartMinutes(90), 90);
  assert.deepStrictEqual(validateOpenBeforeStartMinutes(undefined), { valid: true, value: 30 });
  assert.deepStrictEqual(validateOpenBeforeStartMinutes(null), { valid: true, value: 30 });
  assert.deepStrictEqual(validateOpenBeforeStartMinutes(5), { valid: true, value: 5 });
  assert.deepStrictEqual(validateOpenBeforeStartMinutes(1440), { valid: true, value: 1440 });
  assert.strictEqual(validateOpenBeforeStartMinutes(4).valid, false);
  assert.strictEqual(validateOpenBeforeStartMinutes(1441).valid, false);
  assert.strictEqual(validateOpenBeforeStartMinutes(15.5).valid, false);
  assert.strictEqual(validateOpenBeforeStartMinutes("abc").valid, false);
  assert.strictEqual(validateOpenBeforeStartMinutes(true).valid, false);
  assert.strictEqual(formatOpenWindowMinutes(30), "30 min");
  assert.strictEqual(formatOpenWindowMinutes(60), "1h");
  assert.strictEqual(formatOpenWindowMinutes(90), "1h 30min");
  assert.strictEqual(formatOpenWindowMinutes(65), "1h 05min");
  const wBefore = computePermanentRoomWindow(futureDate, 30, new Date(futureDate.getTime() - 1000), null);
  assert.strictEqual(wBefore.state, "before_window");
  const wOpen = computePermanentRoomWindow(futureDate, 30, new Date(futureDate.getTime() + 1000), "LOBBY");
  assert.strictEqual(wOpen.state, "open");
  const wLocked = computePermanentRoomWindow(futureDate, 30, new Date(futureDate.getTime() + 30 * 60 * 1000), "LOBBY");
  assert.strictEqual(wLocked.state, "locked");
  console.log("  [PASS] openBeforeStartMinutes validation, formatting & window helper");

  // 6a. Locked before opening time (ROOM_NOT_OPEN_YET)
  const lockedEval = await permanentRoomService.evaluateJoinAccess("DIM10", "user_1", false, new Date());
  assert.strictEqual(lockedEval.matched, true);
  assert.strictEqual(lockedEval.allowed, false);
  assert.strictEqual(lockedEval.statusCode, 423);
  assert.strictEqual(lockedEval.errorCode, "ROOM_NOT_OPEN_YET");
  assert.strictEqual(lockedEval.opensAt, futureDate.toISOString());
  assert.strictEqual(lockedEval.openBeforeStartMinutes, 30);
  assert.ok(lockedEval.formattedNextStart && lockedEval.formattedNextStart.length > 0);
  console.log("  [PASS] Time-lock rejects early join with ROOM_NOT_OPEN_YET and opensAt");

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

  // 6c-bis. Auto-lock once now >= lockedAt even if race is still in LOBBY
  const afterWindowTime = new Date(futureDate.getTime() + 30 * 60 * 1000);
  const afterWindowEval = await permanentRoomService.evaluateJoinAccess("DIM10", "user_3", false, afterWindowTime);
  assert.strictEqual(afterWindowEval.allowed, false);
  assert.strictEqual(afterWindowEval.statusCode, 409);
  assert.strictEqual(afterWindowEval.errorCode, "ROOM_LOCKED_STARTED");
  assert.strictEqual(afterWindowEval.lockedAt, afterWindowTime.toISOString());
  // Already-joined player & admin remain allowed after lockedAt
  assert.strictEqual((await permanentRoomService.evaluateJoinAccess("DIM10", "user_1", false, afterWindowTime)).allowed, true);
  assert.strictEqual((await permanentRoomService.evaluateJoinAccess("DIM10", "admin_1", true, afterWindowTime)).allowed, true);
  console.log("  [PASS] Window auto-locks at lockedAt (ROOM_LOCKED_STARTED); already-in and admin allowed");

  // 6d. Admin-only start enforces mandatory 15-second countdown
  const nonAdminStart = rm.startOrResetPrivateRace(liveRace.id, { hostUserId: "user_1", isAdmin: false, countdownSeconds: 3 });
  assert.ok("error" in nonAdminStart);
  assert.strictEqual(nonAdminStart.statusCode, 403);

  const adminStart = await permanentRoomService.triggerStart(testRoom.id, "admin_1");
  assert.strictEqual(adminStart.countdownSeconds, 15);
  assert.strictEqual(liveRace.status, "COUNTDOWN");
  console.log("  [PASS] Admin-only start triggers mandatory 15s countdown");

  // 6e. New players rejected during COUNTDOWN (ROOM_LOCKED_STARTED)
  const lateEval = await permanentRoomService.evaluateJoinAccess("DIM10", "user_4", false, openTime);
  assert.strictEqual(lateEval.allowed, false);
  assert.strictEqual(lateEval.statusCode, 409);
  assert.strictEqual(lateEval.errorCode, "ROOM_LOCKED_STARTED");
  console.log("  [PASS] New player rejected during COUNTDOWN with ROOM_LOCKED_STARTED");

  // 6f. Auto-advance on finish schedules next occurrence & keeps PIN
  await permanentRoomService.onRaceFinished(testRoom.id, liveRace.id, "COMPLETED", openTime);
  assert.strictEqual(testRoom.currentRaceId, null);
  assert.strictEqual(testRoom.lastRaceId, liveRace.id);
  assert.ok(new Date(testRoom.nextStartAt).getTime() > openTime.getTime());
  assert.strictEqual(rm.isPermanentPinReserved("DIM10"), true);
  console.log("  [PASS] Auto-advance on finish schedules next occurrence & keeps PIN");

  // 6g. Strict validation on createRoom rejects invalid openBeforeStartMinutes with 400
  let threw400 = false;
  try {
    await permanentRoomService.createRoom({ pinCode: "BAD01", openBeforeStartMinutes: 2 }, "admin_1");
  } catch (err) {
    threw400 = err && err.statusCode === 400;
  }
  assert.strictEqual(threw400, true);
  let threwHigh400 = false;
  try {
    await permanentRoomService.createRoom({ pinCode: "BAD02", openBeforeStartMinutes: 2000 }, "admin_1");
  } catch (err) {
    threwHigh400 = err && err.statusCode === 400;
  }
  assert.strictEqual(threwHigh400, true);
  console.log("  [PASS] createRoom rejects out-of-range openBeforeStartMinutes with HTTP 400");

  // Cleanup first test room
  rm.unregisterPermanentRaceState(liveRace.id, testRoom.pinCode);
  rm.releasePermanentPin(testRoom.pinCode);
  permanentRoomService.cache.delete(testRoom.id);
  permanentRoomService.pinToRoomId.delete(testRoom.pinCode);

  // 7. Auto-start optional feature tests
  const baseOpen = new Date("2026-12-20T09:00:00.000Z");
  const baseLocked = new Date(baseOpen.getTime() + 30 * 60 * 1000); // +30m

  const makeAutoRoom = (id, pin, autoStartEnabled) => ({
    id,
    pinCode: pin,
    title: "Auto Start Test",
    scenery: "paris",
    targetDistance: 5000,
    maxDurationMinutes: 60,
    maxParticipants: 20,
    noShowTimeoutMinutes: 120,
    openBeforeStartMinutes: 30,
    autoStartEnabled,
    isActive: true,
    recurrenceMode: "weekly",
    weekdays: [0],
    intervalDays: null,
    timeOfDay: "10:00",
    anchorDate: null,
    timezone: "Europe/Paris",
    nextStartAt: baseOpen,
    currentRaceId: null,
    lastRaceId: null,
    createdByUserId: "admin_1",
  });

  // 7a. Default DTO has autoStartEnabled: false
  const manualRoom = makeAutoRoom("PERM_AUTO_OFF", "AUT00", false);
  assert.strictEqual(permanentRoomService.toDTO(manualRoom, baseOpen).autoStartEnabled, false);
  console.log("  [PASS] DTO exposes autoStartEnabled: false by default");

  // 7b. Auto-start triggers COUNTDOWN at lockedAt with >= 1 participant
  const autoRoom = makeAutoRoom("PERM_AUTO_ON", "AUT01", true);
  permanentRoomService.cache.set(autoRoom.id, autoRoom);
  permanentRoomService.pinToRoomId.set(autoRoom.pinCode, autoRoom.id);
  rm.reservePermanentPin(autoRoom.pinCode);
  const autoRace = await permanentRoomService.openOccurrence(autoRoom, baseOpen);
  assert.strictEqual(autoRace.permanentAutoStartEnabled, true);
  assert.strictEqual(autoRace.permanentLockedAt.toISOString(), baseLocked.toISOString());
  const msgBefore = getWaitingStatusMessage(autoRace, new Date(baseLocked.getTime() - 60 * 1000));
  assert.ok(msgBefore.includes("Départ automatique"), `Expected auto-start waiting message, got: ${msgBefore}`);

  autoRace.participants.set("u1", { userId: "u1", name: "Rower 1", lane: 1 });
  // Tick BEFORE lockedAt -> stays in LOBBY
  await permanentRoomService.tick(new Date(baseLocked.getTime() - 1000));
  assert.strictEqual(autoRace.status, "LOBBY");
  // Tick AT lockedAt -> enters COUNTDOWN (15s)
  await permanentRoomService.tick(baseLocked);
  assert.strictEqual(autoRace.status, "COUNTDOWN");
  assert.strictEqual(autoRace.manualStartTriggered, true);
  const firstStartAt = autoRace.startAtServerMs;
  // Subsequent tick -> idempotent, does not alter startAtServerMs
  await permanentRoomService.tick(new Date(baseLocked.getTime() + 15000));
  assert.strictEqual(autoRace.startAtServerMs, firstStartAt);
  rm.unregisterPermanentRaceState(autoRace.id, autoRoom.pinCode);
  rm.releasePermanentPin(autoRoom.pinCode);
  permanentRoomService.cache.delete(autoRoom.id);
  permanentRoomService.pinToRoomId.delete(autoRoom.pinCode);
  console.log("  [PASS] Auto-start triggers COUNTDOWN at lockedAt with participants and is idempotent");

  // 7c. Auto-start with 0 participant skips to next occurrence
  const emptyAutoRoom = makeAutoRoom("PERM_AUTO_EMPTY", "AUT02", true);
  permanentRoomService.cache.set(emptyAutoRoom.id, emptyAutoRoom);
  permanentRoomService.pinToRoomId.set(emptyAutoRoom.pinCode, emptyAutoRoom.id);
  rm.reservePermanentPin(emptyAutoRoom.pinCode);
  await permanentRoomService.openOccurrence(emptyAutoRoom, baseOpen);
  await permanentRoomService.tick(baseLocked);
  assert.strictEqual(emptyAutoRoom.currentRaceId, null);
  assert.ok(new Date(emptyAutoRoom.nextStartAt).getTime() > baseLocked.getTime());
  rm.releasePermanentPin(emptyAutoRoom.pinCode);
  permanentRoomService.cache.delete(emptyAutoRoom.id);
  permanentRoomService.pinToRoomId.delete(emptyAutoRoom.pinCode);
  console.log("  [PASS] Auto-start with 0 participant skips to next occurrence");

  // 7d. Auto-start past 5-minute grace window skips to next occurrence
  const lateAutoRoom = makeAutoRoom("PERM_AUTO_LATE", "AUT03", true);
  permanentRoomService.cache.set(lateAutoRoom.id, lateAutoRoom);
  permanentRoomService.pinToRoomId.set(lateAutoRoom.pinCode, lateAutoRoom.id);
  rm.reservePermanentPin(lateAutoRoom.pinCode);
  const lateAutoRace = await permanentRoomService.openOccurrence(lateAutoRoom, baseOpen);
  lateAutoRace.participants.set("u1", { userId: "u1", name: "Rower 1", lane: 1 });
  await permanentRoomService.tick(new Date(baseLocked.getTime() + 6 * 60 * 1000));
  assert.strictEqual(lateAutoRoom.currentRaceId, null);
  assert.ok(new Date(lateAutoRoom.nextStartAt).getTime() > baseLocked.getTime());
  rm.releasePermanentPin(lateAutoRoom.pinCode);
  permanentRoomService.cache.delete(lateAutoRoom.id);
  permanentRoomService.pinToRoomId.delete(lateAutoRoom.pinCode);
  console.log("  [PASS] Auto-start beyond 5-minute grace period skips to next occurrence");

  // 7e. Early manual start prevents auto-start from re-triggering
  const earlyRoom = makeAutoRoom("PERM_AUTO_EARLY", "AUT04", true);
  permanentRoomService.cache.set(earlyRoom.id, earlyRoom);
  permanentRoomService.pinToRoomId.set(earlyRoom.pinCode, earlyRoom.id);
  rm.reservePermanentPin(earlyRoom.pinCode);
  const earlyRace = await permanentRoomService.openOccurrence(earlyRoom, baseOpen);
  earlyRace.participants.set("u1", { userId: "u1", name: "Rower 1", lane: 1 });
  const manualTrigger = await permanentRoomService.triggerStart(earlyRoom.id, "admin_1");
  assert.strictEqual(earlyRace.status, "COUNTDOWN");
  await permanentRoomService.tick(baseLocked);
  assert.strictEqual(earlyRace.status, "COUNTDOWN");
  assert.strictEqual(earlyRace.startAtServerMs, manualTrigger.startAtServerMs);
  rm.unregisterPermanentRaceState(earlyRace.id, earlyRoom.pinCode);
  rm.releasePermanentPin(earlyRoom.pinCode);
  permanentRoomService.cache.delete(earlyRoom.id);
  permanentRoomService.pinToRoomId.delete(earlyRoom.pinCode);
  console.log("  [PASS] Early manual start prevents auto-start double trigger");

  console.log("=== ALL PERMANENT ROOM TESTS PASSED ===");
  process.exit(0);
}

runTests().catch((err) => {
  console.error("Test failed:", err);
  process.exit(1);
});

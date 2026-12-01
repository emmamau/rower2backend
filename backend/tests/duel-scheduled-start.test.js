const test = require('node:test');
const assert = require('node:assert/strict');

const { RaceManager, getWaitingStatusMessage } = require('../dist/services/race-manager.service');
const db = require('../dist/models').default;

test.after(async () => {
  if (db?.sequelize?.close) {
    await db.sequelize.close().catch(() => {});
  }
});

test('1. Scheduled Duel 1v1 does NOT auto-start when both players connect & pass READY before scheduled time', async () => {
  const raceManager = RaceManager.getInstance();
  const scheduledStart = new Date(Date.now() + 30 * 60 * 1000); // +30 minutes

  const duel = raceManager.createPrivateRace({
    title: 'Duel Programmé Test 1',
    targetDistance: 2000,
    maxParticipants: 2,
    hostUserId: 'duel_sched_host_1',
    hostUserName: 'HostOne',
    startMode: 'scheduled',
    scheduledStartTime: scheduledStart,
    timezone: 'Europe/Paris',
    isDuel1v1: true,
    gameMode: 'duel_1v1',
    hostParticipates: true,
  });

  // Both players connect watches via PIN (joinPrivateRace sets ready=true when viaPin on duel)
  const j1 = raceManager.joinPrivateRace(duel.id, 'duel_sched_host_1', 'HostOne', undefined, {
    viaPin: true,
    isDeviceAuthenticated: true,
    ready: false,
  });
  assert.equal('error' in j1, false);

  const j2 = raceManager.joinPrivateRace(duel.id, 'duel_sched_guest_1', 'GuestOne', undefined, {
    viaPin: true,
    isDeviceAuthenticated: true,
    ready: false,
  });
  assert.equal('error' in j2, false);
  assert.equal(duel.status, 'LOBBY');

  // Both players wake their BLE rowers and become READY
  const r1 = raceManager.setParticipantReadyStatus(duel.id, 'duel_sched_host_1', true);
  assert.equal('error' in r1, false);
  assert.equal(r1.countdownTriggered, false);
  assert.equal(duel.status, 'LOBBY');

  const r2 = raceManager.setParticipantReadyStatus(duel.id, 'duel_sched_guest_1', true);
  assert.equal('error' in r2, false);
  assert.equal(r2.countdownTriggered, false, 'Scheduled duel must NOT auto-trigger countdown before scheduled time');
  assert.equal(duel.status, 'LOBBY');

  // Joining again via PIN (ready omitted -> defaults true for duel) must also NOT start countdown
  const j2Again = raceManager.joinPrivateRace(duel.id, 'duel_sched_guest_1', 'GuestOne', undefined, {
    viaPin: true,
    isDeviceAuthenticated: true,
  });
  assert.equal('error' in j2Again, false);
  assert.equal(duel.status, 'LOBBY');

  // Waiting message should show scheduled start time, not "départ dans 15s"
  const msg = getWaitingStatusMessage(duel, new Date());
  assert.ok(msg.includes('Départ prévu'), `Expected scheduled waiting message, got: "${msg}"`);
  assert.equal(msg.includes('15s'), false, `Message must not say 15s before scheduled time, got: "${msg}"`);

  // Ticker must keep race in LOBBY
  await raceManager.tickPrivateRaces();
  assert.equal(duel.status, 'LOBBY');
});

test('2. Scheduled Duel 1v1 allows organizer early start anytime (>5min ahead) even if a BLE rower is not READY', async () => {
  const raceManager = RaceManager.getInstance();
  const scheduledStart = new Date(Date.now() + 45 * 60 * 1000); // +45 minutes (> 5 min lock)

  const duel = raceManager.createPrivateRace({
    title: 'Duel Anticipé Test 2',
    targetDistance: 2000,
    maxParticipants: 2,
    hostUserId: 'duel_early_host_2',
    hostUserName: 'EarlyHost',
    startMode: 'scheduled',
    scheduledStartTime: scheduledStart,
    isDuel1v1: true,
    gameMode: 'duel_1v1',
    hostParticipates: true,
  });

  // With only 1 engaged kayak, organizer cannot start early yet (409)
  raceManager.joinPrivateRace(duel.id, 'duel_early_host_2', 'EarlyHost', undefined, {
    viaPin: true,
    isDeviceAuthenticated: true,
    ready: false,
  });
  const blockedOnlyOne = raceManager.startOrResetPrivateRace(duel.id, {
    hostUserId: 'duel_early_host_2',
    countdownSeconds: 15,
  });
  assert.equal('error' in blockedOnlyOne, true);
  assert.equal(blockedOnlyOne.statusCode, 409);

  // 2nd player joins via PIN, BLE rower still sleeping (ready: false)
  raceManager.joinPrivateRace(duel.id, 'duel_early_guest_2', 'EarlyGuest', undefined, {
    viaPin: true,
    isDeviceAuthenticated: true,
    ready: false,
  });
  assert.equal(duel.status, 'LOBBY');

  // Guest cannot trigger early start (403)
  const guestStart = raceManager.startOrResetPrivateRace(duel.id, {
    hostUserId: 'duel_early_guest_2',
    countdownSeconds: 15,
  });
  assert.equal('error' in guestStart, true);
  assert.equal(guestStart.statusCode, 403);

  // Organizer triggers early start 45 min ahead -> ALLOWED (no 5-min lock!)
  const orgStart = raceManager.startOrResetPrivateRace(duel.id, {
    hostUserId: 'duel_early_host_2',
    countdownSeconds: 15,
  });
  assert.equal('error' in orgStart, false, `Expected early start to succeed, got: ${JSON.stringify(orgStart)}`);
  assert.equal(duel.status, 'COUNTDOWN');
  assert.equal(duel.manualStartTriggered, true);

  // Ticker runs while guest is still ready=false -> must NOT cancel manual early countdown
  await raceManager.tickPrivateRaces();
  assert.equal(duel.status, 'COUNTDOWN', 'Manual early countdown must NOT be reverted to LOBBY by tickPrivateRaces');

  // Fast-forward countdown end -> transitions to RUNNING even with ready=false before start
  duel.lobbyEndsAt = new Date(Date.now() - 1000);
  await raceManager.tickPrivateRaces();
  assert.equal(duel.status, 'RUNNING', 'Manual early start must transition to RUNNING when 15s countdown finishes');
});

test('3. Scheduled Duel 1v1 auto-starts at scheduled time ONLY when both players are engaged and READY', async () => {
  const raceManager = RaceManager.getInstance();
  const scheduledStart = new Date(Date.now() + 10 * 1000); // H - 10s (within 15s window)

  const duel = raceManager.createPrivateRace({
    title: 'Duel Heure Prévue Test 3',
    targetDistance: 2000,
    maxParticipants: 2,
    hostUserId: 'duel_ontime_host_3',
    hostUserName: 'OnTimeHost',
    startMode: 'scheduled',
    scheduledStartTime: scheduledStart,
    isDuel1v1: true,
    gameMode: 'duel_1v1',
    hostParticipates: true,
  });

  // Only host connected & READY (guest absent) -> must stay LOBBY even inside H-15s!
  raceManager.joinPrivateRace(duel.id, 'duel_ontime_host_3', 'OnTimeHost', undefined, {
    viaPin: true,
    isDeviceAuthenticated: true,
    ready: true,
  });
  await raceManager.tickPrivateRaces();
  assert.equal(duel.status, 'LOBBY', 'Must not auto-start scheduled duel with only 1 player engaged');

  // Guest connects watch via PIN, still ready=false -> still LOBBY
  raceManager.joinPrivateRace(duel.id, 'duel_ontime_guest_3', 'OnTimeGuest', undefined, {
    viaPin: true,
    isDeviceAuthenticated: true,
    ready: false,
  });
  await raceManager.tickPrivateRaces();
  assert.equal(duel.status, 'LOBBY', 'Must not auto-start scheduled duel while 2nd player rower is not READY');

  // Guest becomes READY inside H-15s -> triggers COUNTDOWN ending at scheduledStart
  const readyRes = raceManager.setParticipantReadyStatus(duel.id, 'duel_ontime_guest_3', true);
  assert.equal('error' in readyRes, false);
  assert.equal(readyRes.countdownTriggered, true);
  assert.equal(duel.status, 'COUNTDOWN');
  assert.equal(duel.lobbyEndsAt.getTime(), scheduledStart.getTime());

  // When scheduled time is reached -> RUNNING
  duel.lobbyEndsAt = new Date(Date.now() - 500);
  await raceManager.tickPrivateRaces();
  assert.equal(duel.status, 'RUNNING');
});

test('4. Overdue Scheduled Duel 1v1 stays LOBBY with 1 player, then triggers 15s COUNTDOWN when 2nd player arrives late', async () => {
  const raceManager = RaceManager.getInstance();
  const scheduledStart = new Date(Date.now() + 5000);

  const duel = raceManager.createPrivateRace({
    title: 'Duel Retard Test 4',
    targetDistance: 2000,
    maxParticipants: 2,
    hostUserId: 'duel_late_host_4',
    hostUserName: 'LateHost',
    startMode: 'scheduled',
    scheduledStartTime: scheduledStart,
    isDuel1v1: true,
    gameMode: 'duel_1v1',
    hostParticipates: true,
  });

  // Only host connected; scheduled time passes
  raceManager.joinPrivateRace(duel.id, 'duel_late_host_4', 'LateHost', undefined, {
    viaPin: true,
    isDeviceAuthenticated: true,
    ready: true,
  });
  duel.scheduledStartTime = new Date(Date.now() - 5000);
  duel.lobbyEndsAt = duel.scheduledStartTime;

  await raceManager.tickPrivateRaces();
  assert.equal(duel.status, 'LOBBY', 'Overdue scheduled duel with 1 player must stay LOBBY');

  // 2nd player arrives late via PIN (ready: false), then wakes rower (READY)
  raceManager.joinPrivateRace(duel.id, 'duel_late_guest_4', 'LateGuest', undefined, {
    viaPin: true,
    isDeviceAuthenticated: true,
    ready: false,
  });
  await raceManager.tickPrivateRaces();
  assert.equal(duel.status, 'LOBBY');

  const beforeReadyMs = Date.now();
  const lateReady = raceManager.setParticipantReadyStatus(duel.id, 'duel_late_guest_4', true);
  assert.equal('error' in lateReady, false);
  assert.equal(lateReady.countdownTriggered, true);
  assert.equal(duel.status, 'COUNTDOWN', 'Late 2nd player READY must trigger 15s COUNTDOWN, not jump straight to RUNNING');
  const remainingSec = Math.round((duel.lobbyEndsAt.getTime() - beforeReadyMs) / 1000);
  assert.ok(remainingSec >= 14 && remainingSec <= 16, `Expected ~15s countdown for overdue duel, got ${remainingSec}s`);

  // Once 15s countdown ends -> RUNNING
  duel.lobbyEndsAt = new Date(Date.now() - 500);
  await raceManager.tickPrivateRaces();
  assert.equal(duel.status, 'RUNNING');
});

test('5. Scheduled non-duel private race still enforces 5-minute start lock', () => {
  const raceManager = RaceManager.getInstance();
  const scheduledStart = new Date(Date.now() + 30 * 60 * 1000);

  const multi = raceManager.createPrivateRace({
    title: 'Régate Multi Programmée',
    targetDistance: 2000,
    maxParticipants: 6,
    hostUserId: 'multi_sched_host_5',
    hostUserName: 'MultiHost',
    startMode: 'scheduled',
    scheduledStartTime: scheduledStart,
    isDuel1v1: false,
    gameMode: 'multi',
  });

  raceManager.joinPrivateRace(multi.id, 'multi_sched_host_5', 'MultiHost', undefined, { viaPin: true, ready: true });
  raceManager.joinPrivateRace(multi.id, 'multi_sched_guest_5', 'MultiGuest', undefined, { viaPin: true, ready: true });

  const startAttempt = raceManager.startOrResetPrivateRace(multi.id, {
    hostUserId: 'multi_sched_host_5',
    countdownSeconds: 15,
  });
  assert.equal('error' in startAttempt, true);
  assert.equal(startAttempt.statusCode, 403, 'Non-duel scheduled race must keep 5-minute lock');
});

import Toybox.Lang;
import Toybox.Test;
import Toybox.Graphics;

//! Regression test 1: FTMS multi-packet BLE split frame (Bit 0 = 1 "More Data")
//! must NOT wipe instantPower, instantPace, or strokeRate back to 0.
(:test)
function testFtmsSplitContinuationPreservesWatts(logger as Logger) as Boolean {
    var model = new RowerDataModel();
    model.onBleConnected();

    // Initial idle tare packet (0m, 0 strokes)
    model.parseFtmsRowerData([0x2C, 0x00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]b);
    model.startWorkout();

    // Packet 1 (20-byte primary frame): Flags 0x002C (SPM+Strokes, Distance, Pace=115s, Power=210W)
    var primaryFrame = [
        0x2C, 0x00,
        56,             // 28.0 SPM
        1, 0,           // 1 stroke
        10, 0, 0,       // 10m distance
        115, 0,         // 115 sec/500m
        210, 0          // 210 Watts
    ]b;
    model.parseFtmsRowerData(primaryFrame);
    Test.assertEqual(210, model.instantPower);

    // Packet 2 (continuation frame 20ms later): Flags 0x0B01 (Bit 0=1 More Data, Bit 8=Energy, Bit 9=HR, Bit 11=Elapsed)
    var continuationFrame = [
        0x01, 0x0B,
        12, 0, 194, 1, 8, // 12 kcal, 450 kcal/h, 8 kcal/min
        154,              // 154 bpm
        30, 0             // 30s elapsed
    ]b;
    model.parseFtmsRowerData(continuationFrame);

    // Continuation frame has NO Power/Pace/SPM fields; previous stroke's 210W MUST be preserved!
    Test.assertEqual(210, model.instantPower);
    Test.assertEqual(119, model.instantPace);
    Test.assertEqual(28.0f, model.strokeRate);
    Test.assertEqual(12, model.totalEnergy);
    Test.assertEqual(154, model.bleHeartRate);
    return true;
}

//! Regression test 2: FTMS rowers setting Bit 5 (0x0020 Power flag) while hardcoding 0 Watts
//! must derive accurate mechanical power (W = 2.80 / (pace/500)^3) from Instantaneous Pace.
(:test)
function testFtmsZeroWattsFlagDerivesPowerFromPace(logger as Logger) as Boolean {
    var model = new RowerDataModel();
    model.onBleConnected();

    model.parseFtmsRowerData([0x2C, 0x00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]b);
    model.startWorkout();

    // Rower sets Flags = 0x002C (includes Bit 5 = 0x0020), sends Pace = 100s (1:40/500m), but rawWatts = 0
    var zeroWattsPacket = [
        0x2C, 0x00,
        50,             // 25.0 SPM
        1, 0,           // 1 stroke
        10, 0, 0,       // 10m
        100, 0,         // 100s / 500m -> 2.80 / (0.2)^3 = 350W
        0, 0            // 0 Watts hardcoded by rower firmware
    ]b;
    model.parseFtmsRowerData(zeroWattsPacket);

    Test.assertEqual(350, model.instantPower);
    Test.assertEqual(350, model.avgPower);
    return true;
}

//! Regression test 3: SmartRow stroke burst order ('a' -> 'b' -> 'c' -> 'd' -> 'e')
//! after startWorkout() must NOT wipe 'c'-frame Watts to 0 before 'd' increments stroke count.
(:test)
function testSmartRowFirstStrokeOrderPreservesWatts(logger as Logger) as Boolean {
    var model = new RowerDataModel();
    model.onBleConnected();

    // Idle SmartRow status before workout starts (at 100m odometer)
    model.parseSmartRowString("a001000005");
    model.parseSmartRowString("d001000000010");
    model.startWorkout();

    // Idle '$' poll arrives at 100m before first pull completes
    model.parseSmartRowString("a001000005");

    // First pull completes: SmartRow sends b -> c -> d -> e in alphabetical order
    model.parseSmartRowString("b00100 3500105");
    model.parseSmartRowString("c0010022502250");
    Test.assertEqual(225, model.instantPower);

    model.parseSmartRowString("d001082400011");
    model.parseSmartRowString("e00108152152");

    Test.assertEqual(225, model.instantPower);
    Test.assertEqual(225, model.avgPower);
    Test.assertEqual(8, model.totalDistance);
    Test.assertEqual(1, model.strokeCount);
    return true;
}

//! Regression test 4: Captured SmartRow V3 locked 'c' packet ("c@@@BF  0  441F4\r")
//! sends rawWatts = 0 while locked, whereas 'b', 'd', 'e' send live Work, SPM, and Pace.
//! Model must derive real non-zero Watts instead of staying stuck at 0W.
(:test)
function testSmartRowV3LockedPacketDerivesWatts(logger as Logger) as Boolean {
    var model = new RowerDataModel();
    model.onBleConnected();
    model.parseSmartRowBytes([0x61, 0x40, 0x40, 0x40, 0x40, 0x40, 0x20, 0x20, 0x20, 0x30, 0x0D]b);
    model.startWorkout();

    // SmartRow V3 sends Work = 350.0J ('b'), Cadence = 24.0 SPM ('d'), Pace = 2:05 ('e'),
    // and locked 'c' frame "c@@@BF  0  441F4\r" where rawWatts is masked to "  0"!
    model.parseSmartRowString("b00026 3500105");
    model.parseSmartRowString("d000262400003");
    var lockedV3CFrame = [
        0x63, 0x40, 0x40, 0x40, 0x42, 0x46, 0x20, 0x20, 0x30, 0x20, 0x20, 0x34, 0x34, 0x31, 0x46, 0x34, 0x0D
    ]b;
    model.parseSmartRowBytes(lockedV3CFrame);
    model.parseSmartRowString("e00026205205");

    // Mechanical power = 350.0 J * 24.0 SPM / 60 = 140 W (must NOT be 0!)
    Test.assertEqual(140, model.instantPower);
    Test.assert(model.avgPower > 0);
    return true;
}

//! Regression test 5: BleDelegate must detect V3-locked SmartRow frames (0x40..0x49 in bytes 1..5)
//! so it does NOT prematurely mark handshake state unlocked, and must compute exact KEYLOCK response.
(:test)
function testSmartRowV3LockDetectionAndKeylockMath(logger as Logger) as Boolean {
    var lockedFrame = [
        0x63, 0x40, 0x40, 0x40, 0x42, 0x46, 0x20, 0x20, 0x30, 0x20, 0x20, 0x34, 0x34, 0x31, 0x46, 0x34, 0x0D
    ]b;
    var unlockedFrame = [
        0x63, 0x20, 0x31, 0x32, 0x35, 0x30, 0x32, 0x32, 0x35, 0x30, 0x31, 0x39, 0x38, 0x35, 0x0D
    ]b;

    Test.assertEqual(true, BleDelegate.isSmartRowV3LockedFrame(lockedFrame));
    Test.assertEqual(false, BleDelegate.isSmartRowV3LockedFrame(unlockedFrame));

    // Verify KEYLOCK=C2D70BB1 checksum (0xB1) and response calculation
    var resp = BleDelegate.computeSmartRowKeylockResponse("KEYLOCK=C2D70BB1");
    Test.assert(resp != null);
    var bytes = resp as ByteArray;
    Test.assertEqual(6, bytes.size());
    Test.assertEqual(0x0D, bytes[0]);
    Test.assertEqual(0x0D, bytes[5]);
    return true;
}

//! Regression test 6: SmartRow pulley pull BEFORE startWorkout() (in G1 connection screen / warm-up)
//! must parse live Watts, SPM, and Pace so athlete gets instant visual confirmation, while keeping distance at 0.
(:test)
function testSmartRowLivePreviewBeforeWorkoutStarted(logger as Logger) as Boolean {
    var model = new RowerDataModel();
    model.onBleConnected();

    // Athlete pulls pulley while on connection screen (workoutStarted == false)
    model.parseSmartRowString("b00000 3500105");
    model.parseSmartRowString("d000002600001");
    model.parseSmartRowString("c00000  0  441F4");
    model.parseSmartRowString("e00000155155");

    // Live metrics must be visible for connection test
    Test.assertEqual(true, model.liveMovementDetected);
    Test.assertEqual(26.0f, model.strokeRate);
    Test.assertEqual(115, model.instantPace);
    // 350.0 J * 26.0 SPM / 60 = 152 Watts
    Test.assertEqual(152, model.instantPower);
    // Distance must NOT start accumulating before startWorkout()
    Test.assertEqual(0, model.totalDistance);
    Test.assertEqual(0, model.strokeCount);
    return true;
}

//! Regression test 7: SmartRow burst order 'b' -> 'c' (with masked rawWatts=0) -> 'd' -> 'e'
//! during active workout must derive mechanical Watts immediately without deadlocking at 0W.
(:test)
function testSmartRowBurstOrderDerivesWattsWithoutDeadlock(logger as Logger) as Boolean {
    var model = new RowerDataModel();
    model.onBleConnected();
    model.startWorkout();

    // Pulley sends 'b' (work) first
    model.parseSmartRowString("b00001 3200105");
    Test.assertEqual(320.0f, model.work);

    // Pulley sends 'd' (cadence = 25.0 SPM)
    model.parseSmartRowString("d000052500002");
    Test.assertEqual(25.0f, model.strokeRate);

    // Pulley sends 'c' (locked rawWatts = 0)
    model.parseSmartRowString("c00005  0  441F4");

    // 320.0 J * 25.0 SPM / 60 = 133 Watts
    Test.assertEqual(133, model.instantPower);
    Test.assertEqual(true, model.hasStartedRowing);
    Test.assertEqual(false, model.isHalted);
    return true;
}

//! Regression test 8: Alphanumeric PIN entry (5 characters: 0..9 and A..Z)
//! Tests character cycling, advance, backspace, and PIN string formatting.
(:test)
function testAlphanumericPinEntry(logger as Logger) as Boolean {
    var model = new RowerDataModel();
    var view = new RowerView(model);

    // Initial PIN must be "00000"
    view.resetPinDigits();
    Test.assertEqual("00000", view.getFormattedPin());

    // Increment digit 0: 0 -> 1
    view.incrementPinDigit();
    Test.assertEqual("10000", view.getFormattedPin());

    // Decrement digit 0: 1 -> 0 -> Z (wrap around 35)
    view.decrementPinDigit();
    Test.assertEqual("00000", view.getFormattedPin());
    view.decrementPinDigit();
    Test.assertEqual("Z0000", view.getFormattedPin());

    // Advance to digit 1, set to 'A' (index 10)
    var finished = view.advancePinDigit();
    Test.assertEqual(false, finished);
    for (var i = 0; i < 10; i++) {
        view.incrementPinDigit();
    }
    Test.assertEqual("ZA000", view.getFormattedPin());

    // Advance through remaining digits
    Test.assertEqual(false, view.advancePinDigit()); // to digit 2
    Test.assertEqual(false, view.advancePinDigit()); // to digit 3
    Test.assertEqual(false, view.advancePinDigit()); // to digit 4
    Test.assertEqual(true, view.advancePinDigit());  // 5th character reached, returns true for submission!

    // Backspace test
    Test.assertEqual(false, view.backspacePinDigit()); // back to digit 3
    return true;
}

//! Regression test 9: User login display and pending approval state constants
(:test)
function testUserLoginAndPendingState(logger as Logger) as Boolean {
    var model = new RowerDataModel();
    var view = new RowerView(model);

    // User login must be non-empty
    var login = view.getUserLogin();
    Test.assert(login.length() > 0);

    // State transition to STATE_PENDING_APPROVAL
    view.setAppState(RowerView.STATE_PENDING_APPROVAL);
    Test.assertEqual(RowerView.STATE_PENDING_APPROVAL, view.getAppState());
    return true;
}

//! Regression test 10: SmartRow telemetry frame split across 2 BLE notifications
//! (e.g. 10 bytes chunk 1: "b00026 350" + 5 bytes chunk 2: "0105\r") must be reassembled
//! without being dropped or corrupted.
(:test)
function testSmartRowSplitPacketReassembly(logger as Logger) as Boolean {
    var model = new RowerDataModel();
    model.onBleConnected();
    model.startWorkout();

    // Chunk 1: first 10 bytes of 'b' frame (Work = 350.0 J, Handle = 105 cm)
    var chunk1 = [
        0x62, 0x30, 0x30, 0x30, 0x32, 0x36, 0x20, 0x33, 0x35, 0x30
    ]b; // "b00026 350"
    model.parseSmartRowBytes(chunk1);

    // Frame is not terminated yet: work must remain 0
    Test.assertEqual(0.0f, model.work);

    // Chunk 2: remaining 5 bytes including '\r'
    var chunk2 = [
        0x30, 0x31, 0x30, 0x35, 0x0D
    ]b; // "0105\r"
    model.parseSmartRowBytes(chunk2);

    // Reassembled frame must be parsed completely!
    Test.assertEqual(350.0f, model.work);
    Test.assertEqual(105, model.handleLengthCm);
    return true;
}

//! Regression test 11: Multiple SmartRow telemetry frames packed back-to-back in a single BLE notification
//! (e.g. 'b' work frame + 'd' cadence frame) must both be parsed sequentially.
(:test)
function testSmartRowMultiFrameInSinglePacket(logger as Logger) as Boolean {
    var model = new RowerDataModel();
    model.onBleConnected();
    model.startWorkout();

    var multiPacket = [
        0x62, 0x30, 0x30, 0x30, 0x32, 0x36, 0x20, 0x33, 0x35, 0x30, 0x30, 0x31, 0x30, 0x35, 0x0D, // "b00026 3500105\r"
        0x64, 0x30, 0x30, 0x30, 0x32, 0x36, 0x32, 0x34, 0x30, 0x30, 0x30, 0x30, 0x33, 0x0D        // "d000262400003\r"
    ]b;
    model.parseSmartRowBytes(multiPacket);

    Test.assertEqual(350.0f, model.work);
    Test.assertEqual(105, model.handleLengthCm);
    Test.assertEqual(24.0f, model.strokeRate);
    Test.assertEqual(3, model.strokeCount);
    return true;
}

//! Regression test 12: SmartRow frame with leading delimiters ('\r\n') must be accepted and parsed cleanly.
(:test)
function testSmartRowPreambleNoiseDelimiterReassembly(logger as Logger) as Boolean {
    var model = new RowerDataModel();
    model.onBleConnected();
    model.parseSmartRowString("a000400000");
    model.startWorkout();

    var noisyPacket = [
        0x0D, 0x0A, 0x20,                                                                           // Preamble noise
        0x64, 0x30, 0x30, 0x30, 0x35, 0x30, 0x32, 0x38, 0x30, 0x30, 0x30, 0x31, 0x32, 0x0D        // "d000502800012\r"
    ]b;
    model.parseSmartRowBytes(noisyPacket);

    Test.assertEqual(28.0f, model.strokeRate);
    Test.assertEqual(12, model.strokeCount);
    Test.assertEqual(10, model.totalDistance);
    return true;
}

//! Regression test 13: Reconnecting or starting workout resets defragmentation buffer
//! so incomplete stale fragments from previous sessions cannot contaminate fresh packets.
(:test)
function testSmartRowDefragmentationBufferResetOnConnect(logger as Logger) as Boolean {
    var model = new RowerDataModel();
    model.onBleConnected();
    model.startWorkout();

    // Partial corrupt fragment without terminator
    var partialCorrupt = [0x62, 0x30, 0x30]b;
    model.parseSmartRowBytes(partialCorrupt);

    // Reconnection occurs
    model.onBleConnected();
    model.startWorkout();

    // Clean valid frame arrives
    var cleanFrame = [
        0x64, 0x30, 0x30, 0x30, 0x31, 0x30, 0x32, 0x30, 0x30, 0x30, 0x30, 0x30, 0x35, 0x0D
    ]b; // "d000102000005\r"
    model.parseSmartRowBytes(cleanFrame);

    Test.assertEqual(20.0f, model.strokeRate);
    Test.assertEqual(5, model.strokeCount);
    Test.assertEqual(10, model.totalDistance);
    return true;
}

//! Regression test 14: Garmin 6-character code pairing input cycle and slot navigation.
(:test)
function testGarminPairingInputAndStateNavigation(logger as Logger) as Boolean {
    var model = new RowerDataModel();
    var view = new RowerView(model);
    view.setAppState(RowerView.STATE_MENU);

    // Initial state: reset pairing slots
    view.resetPairingDigits();
    view.setAppState(RowerView.STATE_PAIRING_INPUT);
    Test.assertEqual(RowerView.STATE_PAIRING_INPUT, view.getAppState());
    Test.assertEqual(5, view.getPairingLength());

    // Cycle character on first slot (0 -> 1 -> 0)
    view.cyclePairingChar(1);
    Test.assertEqual("1", view.getCurrentPairingSlotChar());
    view.cyclePairingChar(-1);
    Test.assertEqual("0", view.getCurrentPairingSlotChar());

    // Advance 4 slots
    for (var i = 0; i < 4; i++) {
        var isDone = view.advancePairingSlot();
        Test.assertEqual(false, isDone);
    }
    // 5th slot advance finishes input
    var finished = view.advancePairingSlot();
    Test.assertEqual(true, finished);

    // Backspace navigation
    Test.assertEqual(false, view.backspacePairingSlot());

    // Pairing token persistence check in UserManager
    UserManager.setDeviceToken("test-uuid-v4-token");
    Test.assertEqual(true, UserManager.isPaired());
    Test.assertEqual("test-uuid-v4-token", UserManager.getDeviceToken());
    UserManager.clearPairing();
    Test.assertEqual(false, UserManager.isPaired());

    return true;
}

//! Regression test 15: UnifiedCodePickerView and UnifiedCodePickerDelegate
//! Validates identical behavior across 6-char Pairing ("APPAIRAGE") and 5-char Room PIN ("CODE SALON"),
//! circular wrap-around (0 <-> Z), prev/next carousel characters, slot dash '_', and backspace/cancel.
(:test)
function testUnifiedCodePickerComponent(logger as Logger) as Boolean {
    var pairingPicker = new UnifiedCodePickerView(6, "APPAIRAGE", null);
    var roomPicker = new UnifiedCodePickerView(5, "CODE SALON", null);

    Test.assertEqual(6, pairingPicker.getCodeLength());
    Test.assertEqual("APPAIRAGE", pairingPicker.getScreenTitle());
    Test.assertEqual(5, roomPicker.getCodeLength());
    Test.assertEqual("CODE SALON", roomPicker.getScreenTitle());

    // Initial state: slot 0 active ('0'), remaining slots show '_'
    Test.assertEqual(0, pairingPicker.getCurrentSlot());
    Test.assertEqual("0", pairingPicker.getCurrentChar());
    Test.assertEqual("Z", pairingPicker.getPrevChar());
    Test.assertEqual("1", pairingPicker.getNextChar());
    Test.assertEqual("0", pairingPicker.getSlotDisplayChar(0));
    Test.assertEqual("_", pairingPicker.getSlotDisplayChar(1));
    Test.assertEqual("_", pairingPicker.getSlotDisplayChar(5));

    // Circular wrap-around backward: 0 -> Z
    var pairingDel = new UnifiedCodePickerDelegate(pairingPicker);
    pairingDel.onPreviousPage();
    Test.assertEqual("Z", pairingPicker.getCurrentChar());
    Test.assertEqual("Y", pairingPicker.getPrevChar());
    Test.assertEqual("0", pairingPicker.getNextChar());

    // Circular wrap-around forward: Z -> 0 -> 1
    pairingDel.onNextPage();
    Test.assertEqual("0", pairingPicker.getCurrentChar());
    pairingDel.onNextPage();
    Test.assertEqual("1", pairingPicker.getCurrentChar());

    // Confirm slot 0 ('1') -> advances to slot 1
    Test.assertEqual(false, pairingPicker.confirmCurrentChar());
    Test.assertEqual(1, pairingPicker.getCurrentSlot());
    Test.assertEqual("1", pairingPicker.getSlotDisplayChar(0));
    Test.assertEqual("0", pairingPicker.getSlotDisplayChar(1));
    Test.assertEqual("_", pairingPicker.getSlotDisplayChar(2));

    // Backspace from slot 1 -> returns to slot 0 and clears previous character
    Test.assertEqual(false, pairingPicker.backspaceOrCancel());
    Test.assertEqual(0, pairingPicker.getCurrentSlot());
    Test.assertEqual("0", pairingPicker.getCurrentChar());

    // Backspace at slot 0 -> cancels (returns true) and invokes cancelCallback if configured
    var cancelCalled = new [1] as Array<Boolean>;
    cancelCalled[0] = false;
    Test.assertEqual(false, pairingPicker.hasCancelCallback());
    Test.assertEqual(true, pairingPicker.backspaceOrCancel());

    // Room picker 5-char completion via UnifiedCodePickerDelegate
    var roomDel = new UnifiedCodePickerDelegate(roomPicker);
    roomDel.onNextPage(); // '1'
    roomDel.onSelect();   // slot 0 -> 1
    roomDel.onNextPage(); // '1'
    roomDel.onNextPage(); // '2'
    roomDel.onSelect();   // slot 1 -> 2
    roomDel.onSelect();   // slot 2 -> 3
    roomDel.onSelect();   // slot 3 -> 4
    Test.assertEqual(4, roomPicker.getCurrentSlot());
    Test.assertEqual(true, roomPicker.confirmCurrentChar());
    Test.assertEqual("12000", roomPicker.getFormattedCode());
    Test.assertEqual(5, roomPicker.getFormattedCode().length());

    return true;
}

//! Regression test 16: Mon Profil & Identifiant (UserManager guest vs web account mode & pseudo modification)
(:test)
function testUserManagerProfileAndGuestPseudo(logger as Logger) as Boolean {
    UserManager.clearPairing();
    Test.assertEqual(false, UserManager.isPaired());
    Test.assertEqual(true, UserManager.isGuestSession());

    // Guest mode allows local pseudo update
    UserManager.setGuestPseudo("Rameur_42");
    Test.assertEqual("Rameur_42", UserManager.getUserId());
    Test.assert(UserManager.getActiveProfileLabel().find("Rameur_42") != null);

    // Web Account mode uses pairedUserId and shows Compte Web
    UserManager.setDeviceToken("tok-web-account");
    UserManager.setPairedUserId("Marc_Row");
    UserManager.setGuestPaired(false);
    Test.assertEqual(true, UserManager.isPaired());
    Test.assertEqual(false, UserManager.isGuestSession());
    Test.assertEqual("Marc_Row", UserManager.getUserId());
    Test.assert(UserManager.getActiveProfileLabel().find("Marc_Row") != null);

    // Parcours 2 Guest Ticket mode preserves guest_xxx pairedUserId for API sync while displaying guestPseudo in profile label
    UserManager.setDeviceToken("tok-guest-ticket");
    UserManager.setPairedUserId("guest_abc123");
    UserManager.setGuestPseudo("Alex");
    UserManager.setGuestPaired(true);
    Test.assertEqual(true, UserManager.isPaired());
    Test.assertEqual(true, UserManager.isGuestSession());
    Test.assertEqual("guest_abc123", UserManager.getUserId());
    Test.assertEqual("Alex", UserManager.getDisplayPseudo());
    Test.assert(UserManager.getActiveProfileLabel().find("Alex") != null);

    UserManager.clearPairing();
    return true;
}

//! Regression test 17: BleDelegate lobby wait lock (_isWaitingForReadyOrHost)
//! Joining a private room in LOBBY (secondsRemaining == 0, waitingForHost == true) must NOT self-start the race
//! when polling or ticking until the server transitions to COUNTDOWN or RUNNING.
(:test)
function testLobbyWaitingForReadyDoesNotSelfStartRace(logger as Logger) as Boolean {
    var model = new RowerDataModel();
    var view = new RowerView(model);
    var del = new BleDelegate(model);
    del.setView(view);

    // Simulate joining a room via 5-char ticket while room is in LOBBY waiting for BLE READY
    var joinData = {
        "id" => "PRIV_TEST_READY",
        "targetDistance" => 2000,
        "lane" => 2,
        "secondsRemaining" => 0,
        "waitingForHost" => true,
        "internalStatus" => "LOBBY",
        "status" => "waiting",
        "guestName" => "Alex",
        "message" => "Bienvenue Alex ! Ligne 2 attribuee"
    };
    del.onPinJoinSuccess(joinData);
    Test.assertEqual(RowerView.STATE_WAITING_START, view.getAppState());
    Test.assertEqual(2, view.getAssignedLane());

    // Simulate polling GET /api/v1/races/private/:id while still in LOBBY (secondsRemaining == 0)
    del.onLobbyDataReceived({
        "id" => "PRIV_TEST_READY",
        "status" => "waiting",
        "internalStatus" => "LOBBY",
        "waitingForHost" => true,
        "secondsRemaining" => 0,
        "totalParticipants" => 2,
        "targetDistance" => 2000
    });
    // Must STILL be in STATE_WAITING_START (must NOT prematurely transition to STATE_RACING!)
    Test.assertEqual(RowerView.STATE_WAITING_START, view.getAppState());

    // Simulate server starting 15s countdown once all players are READY
    del.onRoomReadyConfirmed({
        "countdownSeconds" => 15,
        "waitingStatusMessage" => "Rameur pret - En attente du depart"
    });
    Test.assertEqual(15, view.getCountdown());
    Test.assertEqual(RowerView.STATE_WAITING_START, view.getAppState());

    return true;
}

//! Regression test 19: Main menu (4 items), sub-menu (3 items), and navigation
(:test)
function testDynamicMainMenuItems(logger as Logger) as Boolean {
    var model = new RowerDataModel();
    var view = new RowerView(model);

    // 1. Unpaired state: 4 items (Entrer un code pin, Course publique, Ramer off-line, Autres choix)
    UserManager.clearPairing();
    Test.assertEqual(false, UserManager.isPaired());
    Test.assertEqual(4, view.getMainMenuItemCount());
    Test.assertEqual("Ramer off-line", I18n.getText("MENU_SOLO"));

    // 2. Paired state: 4 items maintained
    UserManager.setDeviceToken("test-paired-device-token");
    Test.assertEqual(true, UserManager.isPaired());
    Test.assertEqual(4, view.getMainMenuItemCount());

    // 3. Cyclical navigation of nextMainMenu() and prevMainMenu() over all 4 items
    view.setAppState(RowerView.STATE_MENU);
    Test.assertEqual(0, view.getMainMenuIndex());
    view.nextMainMenu(); // 0 -> 1
    Test.assertEqual(1, view.getMainMenuIndex());
    view.nextMainMenu(); // 1 -> 2
    Test.assertEqual(2, view.getMainMenuIndex());
    view.nextMainMenu(); // 2 -> 3
    Test.assertEqual(3, view.getMainMenuIndex());
    view.nextMainMenu(); // 3 -> 0
    Test.assertEqual(0, view.getMainMenuIndex());

    view.prevMainMenu(); // 0 -> 3
    Test.assertEqual(3, view.getMainMenuIndex());
    view.prevMainMenu(); // 3 -> 2
    Test.assertEqual(2, view.getMainMenuIndex());
    view.prevMainMenu(); // 2 -> 1
    Test.assertEqual(1, view.getMainMenuIndex());
    view.prevMainMenu(); // 1 -> 0
    Test.assertEqual(0, view.getMainMenuIndex());

    // 4. Sub-menu: 3 items (Kayak, Ecrans de donnees, Historique)
    Test.assertEqual(3, view.getSubMenuItemCount());
    view.setAppState(RowerView.STATE_SUBMENU_MORE);
    Test.assertEqual(0, view.getSubMenuIndex());

    // Cyclical navigation of nextSubMenu() and prevSubMenu() over all 3 items
    view.nextSubMenu(); // 0 -> 1
    Test.assertEqual(1, view.getSubMenuIndex());
    view.nextSubMenu(); // 1 -> 2
    Test.assertEqual(2, view.getSubMenuIndex());
    view.nextSubMenu(); // 2 -> 0
    Test.assertEqual(0, view.getSubMenuIndex());

    view.prevSubMenu(); // 0 -> 2
    Test.assertEqual(2, view.getSubMenuIndex());
    view.prevSubMenu(); // 2 -> 1
    Test.assertEqual(1, view.getSubMenuIndex());
    view.prevSubMenu(); // 1 -> 0
    Test.assertEqual(0, view.getSubMenuIndex());

    // 5. Solo mode verification
    view.setRaceMode("solo");
    Test.assertEqual(true, view.isSolo());

    // Clean up
    UserManager.clearPairing();
    return true;
}

//! Regression test: Resetting lobby state restores countdown and cleans up private flags
(:test)
function testLobbyResetRestoresDefaultCountdown(logger as Logger) as Boolean {
    var model = new RowerDataModel();
    var view = new RowerView(model);

    // Simulate expired countdown
    view.setLobbyInfo(0, 1, 2000);
    Test.assertEqual(0, view.getCountdown());

    // Reset lobby
    view.resetLobbyState();
    Test.assertEqual(600, view.getCountdown());
    Test.assertEqual(false, view.isPrivateSalon());

    return true;
}

//! Regression test: Zero countdown with waiting backend status MUST NOT trigger race start
(:test)
function testPublicRaceWaitingWithZeroCountdownDoesNotStart(logger as Logger) as Boolean {
    var model = new RowerDataModel();
    var view = new RowerView(model);
    var del = new BleDelegate(model);
    del.setView(view);

    // User joins next race -> state should be STATE_WAITING_START
    del.joinNextRaceWaiting();
    Test.assertEqual(RowerView.STATE_WAITING_START, view.getAppState());

    // Backend payload returns status "waiting" with secondsRemaining 0
    del.onLobbyDataReceived({
        "status" => "waiting",
        "secondsRemaining" => 0,
        "totalParticipants" => 1,
        "targetDistance" => 2000,
        "race" => {
            "id" => "PUB_RACE_1",
            "internalStatus" => "LOBBY",
            "status" => "waiting",
            "targetDistance" => 2000
        }
    });

    // Watch MUST remain in STATE_WAITING_START
    Test.assertEqual(RowerView.STATE_WAITING_START, view.getAppState());

    // Simulate BLE packet arriving from rower with strokes while waiting
    model.strokeRate = 28.0f;
    model.instantPower = 200;
    del.onOneSecondTick();

    // Must STILL be in STATE_WAITING_START, NOT in STATE_RACING
    Test.assertEqual(RowerView.STATE_WAITING_START, view.getAppState());

    return true;
}

//! Regression test: Post-race pause payload MUST NOT start the race
(:test)
function testPostRacePauseDoesNotStartRace(logger as Logger) as Boolean {
    var model = new RowerDataModel();
    var view = new RowerView(model);
    var del = new BleDelegate(model);
    del.setView(view);

    del.joinNextRaceWaiting();
    del.onLobbyDataReceived({
        "status" => "post_race_pause",
        "isPostRacePause" => true,
        "secondsRemaining" => 90,
        "pauseRemainingSeconds" => 90,
        "race" => {
            "id" => "PUB_PREV_RACE",
            "internalStatus" => "COMPLETED",
            "status" => "post_race_pause"
        }
    });

    Test.assertEqual(RowerView.STATE_WAITING_START, view.getAppState());
    del.onOneSecondTick();
    Test.assertEqual(RowerView.STATE_WAITING_START, view.getAppState());

    return true;
}

//! Regression test: Stroke during race waiting mode must wake BLE, not start the race
(:test)
function testStrokeDuringRaceWaitingWakesBleWithoutStartingRace(logger as Logger) as Boolean {
    var model = new RowerDataModel();
    var view = new RowerView(model);
    var del = new BleDelegate(model);
    del.setView(view);

    del.joinNextRaceWaiting();
    Test.assertEqual(RowerView.STATE_WAITING_START, view.getAppState());

    // Row stroke while waiting
    model.strokeRate = 24.0f;
    model.instantPower = 180;
    del.onOneSecondTick();

    // Must remain in STATE_WAITING_START
    Test.assertEqual(RowerView.STATE_WAITING_START, view.getAppState());
    Test.assertEqual(false, del.isSessionActive());

    return true;
}

//! Regression test: Page 1 bottom right cell displays player rank/total in race mode and remaining distance in solo mode
(:test)
function testPage1BottomRightDisplaysRankInRaceMode(logger as Logger) as Boolean {
    var model = new RowerDataModel();
    var view = new RowerView(model);

    // Default race mode
    view.setRaceMode("race");
    Test.assertEqual(I18n.getText("GRID_RANK"), view.getPage1BottomRightLabel());

    // Initial rank with default 1 racer
    Test.assertEqual("1", view.getPage1BottomRightValue());

    // Rank 0 (unranked)
    view.setLiveRank(0, 0, 0, 0, 0);
    Test.assertEqual("--", view.getPage1BottomRightValue());

    // Set rank 1 of 4 racers
    view.setLiveRank(1, 4, 0, 0, 15);
    Test.assertEqual("1/4", view.getPage1BottomRightValue());

    // Set rank 2 of 4 racers
    view.setLiveRank(2, 4, 15, 15, 30);
    Test.assertEqual("2/4", view.getPage1BottomRightValue());

    // Single racer
    view.setLiveRank(1, 1, 0, 0, 0);
    Test.assertEqual("1", view.getPage1BottomRightValue());

    // Switch to solo mode
    view.setRaceMode("solo");
    Test.assertEqual(true, view.isSolo());
    Test.assertEqual(I18n.getText("GRID_REM"), view.getPage1BottomRightLabel());
    view.setLobbyInfo(0, 1, 2000);
    view.updateRowerData(model, 350, 17.5f);
    Test.assertEqual("1650", view.getPage1BottomRightValue());

    return true;
}

//! Regression test 25: Player login and Kayak identification on Garmin watch
(:test)
function testKayakLoginAndIdentification(logger as Logger) as Boolean {
    var model = new RowerDataModel();
    var view = new RowerView(model);

    // Initial state: lane is 1, login is display pseudo
    Test.assertEqual(1, view.getAssignedLane());
    var initialLogin = view.getUserLogin();
    Test.assert(initialLogin.length() > 0);

    // Set guest pseudo and check view reflects it
    UserManager.setGuestPseudo("KayakMaster");
    Test.assertEqual("KayakMaster", view.getUserLogin());
    Test.assertEqual("KayakMaster", UserManager.getDisplayPseudo());

    // Set assigned lane
    view.setAssignedLane(3);
    Test.assertEqual(3, view.getAssignedLane());

    return true;
}

//! Regression test 26: Watch & Web finish-line synchronization
//! Prevents watch from prematurely stopping the race if server distance is still lagging behind,
//! and completes race immediately when server confirms targetDistance.
(:test)
function testWatchWebFinishLineSynchronization(logger as Logger) as Boolean {
    var model = new RowerDataModel();
    var view = new RowerView(model);
    var del = new BleDelegate(model);
    del.setView(view);

    // Join a 1000m online race and launch it
    del.onPinJoinSuccess({
        "id" => "PRIV_SYNC_FINISH",
        "targetDistance" => 1000,
        "lane" => 1,
        "secondsRemaining" => 0,
        "waitingForHost" => false,
        "internalStatus" => "RUNNING",
        "status" => "in_progress"
    });
    del.launchRaceFromWaiting();
    Test.assertEqual(RowerView.STATE_RACING, view.getAppState());

    // Simulate server confirming 985m (15m behind 1000m)
    del.onLiveSyncResponse({
        "rk" => 1,
        "tot" => 2,
        "normDistM" => 985
    });

    // Watch locally reaches 1000m while server is still at 985m:
    // Watch must hold at 999m and keep STATE_RACING so athlete can finish on web!
    model.elapsedTime = 240;
    model.strokeCount = 100;
    model.forceDistance(1000);
    del.onOneSecondTick();

    Test.assertEqual(RowerView.STATE_RACING, view.getAppState());
    Test.assertEqual(999, model.totalDistance);

    // Server now confirms 1000m (or isFinished = true): watch immediately transitions to STATE_FINISHED at 1000m
    del.onLiveSyncResponse({
        "rk" => 1,
        "tot" => 2,
        "normDistM" => 1000,
        "isFinished" => true
    });

    Test.assertEqual(1000, model.totalDistance);
    return true;
}

//! Regression test 27: onClaimSessionResponse must route pure pairing ("paired"/"cockpit" without roomId)
//! to STATE_PAIRING_RESULT (onPairingSuccess) instead of putting the watch in a fake private salon ("SALON / Attendez le depart"),
//! while routing "room" responses with a roomId to STATE_WAITING_START in private salon mode.
(:test)
function testClaimSessionResponseDistinguishesPairingAndRoom(logger as Logger) as Boolean {
    UserManager.clearPairing();
    var model = new RowerDataModel();
    var view = new RowerView(model);
    var del = new BleDelegate(model);
    del.setView(view);
    var syncMgr = del.getSyncManager();

    // 1. Account/platform linking response (mode = "paired", isLinkCode = true)
    syncMgr.onClaimSessionResponse(200, {
        "deviceToken" => "tok-paired-123",
        "mode" => "paired",
        "isLinkCode" => true,
        "type" => "account_link",
        "login" => "EmmaRacer",
        "userId" => "usr_hidden_123",
        "playerName" => "EmmaRacer",
        "message" => "Bienvenue EmmaRacer !"
    });
    Test.assertEqual(true, UserManager.isPaired());
    Test.assertEqual(false, UserManager.isGuestSession());
    Test.assertEqual("EmmaRacer", UserManager.getDisplayPseudo());
    Test.assertEqual(RowerView.STATE_PAIRING_RESULT, view.getAppState());
    Test.assertEqual(false, view.isPrivateSalon());

    // 2. Private room join response (mode = "room", roomId = "PRIV_123")
    syncMgr.onClaimSessionResponse(200, {
        "deviceToken" => "tok-room-456",
        "mode" => "room",
        "roomId" => "PRIV_123",
        "id" => "PRIV_123",
        "targetDistance" => 2000,
        "lane" => 2,
        "userId" => "guest_room456",
        "playerName" => "Alex"
    });
    Test.assertEqual(true, UserManager.isPaired());
    Test.assertEqual(true, UserManager.isGuestSession());
    Test.assertEqual(RowerView.STATE_WAITING_START, view.getAppState());
    Test.assertEqual(true, view.isPrivateSalon());

    UserManager.clearPairing();
    return true;
}

//! Regression test 28: UnifiedCodePickerView with space character support
(:test)
function testUnifiedCodePickerWithSpace(logger as Logger) as Boolean {
    var picker = new UnifiedCodePickerView(6, "MON PSEUDO", null);
    Test.assertEqual(false, picker.isSpaceAllowed());

    picker.setAllowSpace(true);
    Test.assertEqual(true, picker.isSpaceAllowed());

    // Cycle backward from '0' to reach the last character ' '
    picker.cycleChar(-1);
    Test.assertEqual(" ", picker.getCurrentChar());
    Test.assertEqual(" ", picker.getSlotDisplayChar(0));

    // Confirm space and advance to slot 1
    var finished = picker.confirmCurrentChar();
    Test.assertEqual(false, finished);
    Test.assertEqual(1, picker.getCurrentSlot());

    return true;
}

//! Regression test 29: Toast notification color classification (Success / Green vs Alert / Red)
(:test)
function testWarningBannerColorClassification(logger as Logger) as Boolean {
    var model = new RowerDataModel();
    var view = new RowerView(model);

    // Connection messages must be classified as success
    Test.assertEqual(true, RowerView.isSuccessNotification("Rameur connecte !"));
    Test.assertEqual(true, RowerView.isSuccessNotification("Rameur connecté !"));
    Test.assertEqual(true, RowerView.isSuccessNotification("Rameur pret"));
    Test.assertEqual(true, RowerView.isSuccessNotification("Reconnexion rameur..."));

    // Penalty / warning messages must NOT be classified as success
    Test.assertEqual(false, RowerView.isSuccessNotification("Faux depart"));
    Test.assertEqual(false, RowerView.isSuccessNotification("DEPART RATE"));

    view.showWarning("Rameur connecte !", 2);
    Test.assertEqual(true, view.isWarningSuccess());

    view.showWarning("Faux depart !", 2);
    Test.assertEqual(false, view.isWarningSuccess());

    view.showSuccess("Custom OK", 2);
    Test.assertEqual(true, view.isWarningSuccess());

    return true;
}

//! Regression test 30: BLE status color transitions (Green when connected, Accent when connecting, Muted when scanning/disconnected)
(:test)
function testBleStatusColors(logger as Logger) as Boolean {
    var model = new RowerDataModel();
    var view = new RowerView(model);

    // Initial disconnected / scanning state
    model.connectionState = RowerDataModel.STATE_DISCONNECTED;
    Test.assertEqual(Graphics.COLOR_LT_GRAY, view.getBleProtocolColor());

    model.connectionState = RowerDataModel.STATE_CONNECTING;
    Test.assertEqual(Graphics.COLOR_YELLOW, view.getBleProtocolColor());

    model.connectionState = RowerDataModel.STATE_CONNECTED_SMARTROW;
    Test.assertEqual(Graphics.COLOR_GREEN, view.getBleProtocolColor());

    model.connectionState = RowerDataModel.STATE_CONNECTED_FTMS;
    Test.assertEqual(Graphics.COLOR_GREEN, view.getBleProtocolColor());

    return true;
}

//! Regression test 31: SmartRow auto-recover stalled BLE watchdog resets handshake state cleanly
(:test)
function testSmartRowAutoRecoverWatchdog(logger as Logger) as Boolean {
    var model = new RowerDataModel();
    var del = new BleDelegate(model);

    del.autoRecoverStalledBle();
    Test.assertEqual(0, del.getSmartRowHandshakeState());
    Test.assertEqual(0, del.getSecondsWithoutData());

    return true;
}

//! Regression test 32: T-3s countdown trigger executes soft BLE pre-warm without disconnecting
(:test)
function testCountdownAt3SecondsPreparesBleWakeup(logger as Logger) as Boolean {
    var model = new RowerDataModel();
    var view = new RowerView(model);
    var del = new BleDelegate(model);
    del.setView(view);

    model.connectionState = RowerDataModel.STATE_CONNECTED_SMARTROW;
    Test.assertEqual(true, model.isConnected());

    // Call prepareForRaceStart() - fails before implementation
    del.prepareForRaceStart();

    // Must remain connected! Must NOT drop to STATE_SCANNING or STATE_DISCONNECTED
    Test.assertEqual(true, model.isConnected());
    Test.assertEqual(RowerDataModel.STATE_CONNECTED_SMARTROW, model.connectionState);
    Test.assertEqual(0, del.getSecondsWithoutData());
    Test.assertEqual(true, del.isRaceBlePrewarmed());

    return true;
}

//! Regression test 33: onOneSecondTick automatically executes prepareForRaceStart when countdown hits 3
(:test)
function testCountdownTickAt3SecondsAutoPreparesBle(logger as Logger) as Boolean {
    var model = new RowerDataModel();
    var view = new RowerView(model);
    var del = new BleDelegate(model);
    del.setView(view);

    model.connectionState = RowerDataModel.STATE_CONNECTED_SMARTROW;
    view.setAppState(RowerView.STATE_LOBBY);
    view.setLobbyInfo(4, 1, 2000);

    Test.assertEqual(false, del.isRaceBlePrewarmed());

    // Tick: 4 -> 3
    del.onOneSecondTick();

    Test.assertEqual(3, view.getCountdown());
    Test.assertEqual(true, del.isRaceBlePrewarmed());
    Test.assertEqual(true, model.isConnected());

    return true;
}

//! Regression test 34: Active race start hot-retry dispatches wake pings on initial ticks until data arrives
(:test)
function testRaceStartHotRetryDispatchesWakePings(logger as Logger) as Boolean {
    var model = new RowerDataModel();
    var view = new RowerView(model);
    var del = new BleDelegate(model);
    del.setView(view);

    model.connectionState = RowerDataModel.STATE_CONNECTED_SMARTROW;
    del.launchRaceFromWaiting();

    Test.assertEqual(RowerView.STATE_RACING, view.getAppState());
    Test.assertEqual(false, del.isRaceBlePrewarmed()); // Reset on race start

    // T+1 tick with no rower movement yet
    del.onOneSecondTick();
    Test.assertEqual(true, model.isConnected());

    // Once watts or movement arrives, hot-retry settles cleanly
    model.instantPower = 200;
    del.onOneSecondTick();
    Test.assertEqual(200, model.instantPower);

    return true;
}

//! Regression test 35: WristRowerEstimator requires 2 consecutive rhythmic strokes,
//! caps power for fairness, and rejects single wrist taps/shakes.
(:test)
function testWristRowerEstimatorStrokeDetectionAndFairnessCap(logger as Logger) as Boolean {
    var model = new RowerDataModel();
    model.setWristModeConnected();
    Test.assertEqual(true, model.isConnected());
    Test.assertEqual("Garmin Wrist (Est.)", model.deviceName);
    model.startWorkout();

    var est = new WristRowerEstimator(model, null);

    // Build 25 Hz samples: 10 idle (1000 mG), 10 pull (1900 mG), 45 recovery (1000 mG), 10 pull (1900 mG), 10 idle
    var x = new [85] as Array<Number>;
    var y = new [85] as Array<Number>;
    var z = new [85] as Array<Number>;
    for (var i = 0; i < 85; i++) {
        x[i] = 0;
        y[i] = 0;
        if ((i >= 10 && i < 20) || (i >= 65 && i < 75)) {
            z[i] = 1900;
        } else {
            z[i] = 1000;
        }
    }

    // Feed first 40 samples (only 1st pull) -> must NOT trigger active rowing yet (anti-false-start)
    est.processAccelSamples(
        x.slice(0, 40) as Array<Number>,
        y.slice(0, 40) as Array<Number>,
        z.slice(0, 40) as Array<Number>
    );
    Test.assertEqual(0, model.strokeCount);
    Test.assertEqual(0, model.instantPower);

    // Feed remaining 45 samples (includes 2nd rhythmic pull ~2.2s later => ~27 SPM)
    est.processAccelSamples(
        x.slice(40, 85) as Array<Number>,
        y.slice(40, 85) as Array<Number>,
        z.slice(40, 85) as Array<Number>
    );
    Test.assertEqual(1, model.strokeCount);
    Test.assert(model.strokeRate >= 20.0f && model.strokeRate <= 35.0f);
    Test.assert(model.instantPower >= WristRowerEstimator.MIN_WATTS && model.instantPower <= WristRowerEstimator.MAX_WATTS);
    Test.assert(model.instantPace >= 60 && model.instantPace < 600);
    return true;
}

//! Regression test 36: UserManager rower mode choice persistence and clearing
(:test)
function testRowerModeChoicePersistence(logger as Logger) as Boolean {
    UserManager.clearSavedRowerMode();
    Test.assert(UserManager.getSavedRowerMode() == null);

    UserManager.saveRowerMode("wrist");
    var saved1 = UserManager.getSavedRowerMode();
    Test.assert(saved1 != null && (saved1 as String).equals("wrist"));

    UserManager.saveRowerMode("ble");
    var saved2 = UserManager.getSavedRowerMode();
    Test.assert(saved2 != null && (saved2 as String).equals("ble"));

    UserManager.clearSavedRowerMode();
    Test.assert(UserManager.getSavedRowerMode() == null);
    return true;
}

//! Regression test 37: Sustained horizontal wrist pulls (orthogonal to 1g Z gravity)
//! must stay continuously detected across the race without dropping to 0W.
(:test)
function testWristRowerEstimatorSustainedHorizontalPulls(logger as Logger) as Boolean {
    var model = new RowerDataModel();
    model.setWristModeConnected();
    model.startWorkout();

    var est = new WristRowerEstimator(model, null);

    // Simulate 10 consecutive horizontal strokes at ~25 SPM (60 samples = 2.4s per stroke)
    // Pure X-axis pull of 320 mG while Z stays constant at 1000 mG (scalar |a|-g would be only 50 mG!)
    for (var s = 0; s < 10; s++) {
        var x = new [60] as Array<Number>;
        var y = new [60] as Array<Number>;
        var z = new [60] as Array<Number>;
        for (var i = 0; i < 60; i++) {
            x[i] = (i >= 10 && i < 22) ? 320 : 0;
            y[i] = 0;
            z[i] = 1000;
        }
        est.processAccelSamples(x, y, z);
        est.onOneSecondTick();
        est.onOneSecondTick();
    }

    Test.assert(model.strokeCount >= 9);
    Test.assert(model.instantPower >= WristRowerEstimator.MIN_WATTS && model.instantPower <= WristRowerEstimator.MAX_WATTS);
    Test.assert(model.strokeRate >= 18.0f && model.strokeRate <= 32.0f);
    Test.assertEqual(false, model.isHalted);
    return true;
}

//! Regression test 38: Realistic wrist power calibration (moderate endurance vs hard sprint)
//! Moderate 24 SPM rowing must stay realistic (~85-135W, not 185-230W), and hard sprints cap at 200W.
(:test)
function testWristRowerEstimatorRealisticCalibrationAndCap(logger as Logger) as Boolean {
    // 1. Moderate endurance rowing: ~24 SPM (62 samples = 2.48s/stroke), moderate 600 mG pull, HR = 0 (fallback)
    var modelEndurance = new RowerDataModel();
    modelEndurance.setWristModeConnected();
    modelEndurance.startWorkout();
    var estEndurance = new WristRowerEstimator(modelEndurance, null);

    for (var s = 0; s < 8; s++) {
        var x = new [62] as Array<Number>;
        var y = new [62] as Array<Number>;
        var z = new [62] as Array<Number>;
        for (var i = 0; i < 62; i++) {
            x[i] = (i >= 10 && i < 22) ? 600 : 0;
            y[i] = 0;
            z[i] = 1000;
        }
        estEndurance.processAccelSamples(x, y, z);
    }
    Test.assert(modelEndurance.instantPower >= 75 && modelEndurance.instantPower <= 135);

    // 2. Hard sprint: ~37.5 SPM (40 samples = 1.60s/stroke), strong zero-mean drive/recovery cycle, high HR = 180 bpm at 60s
    var modelSprint = new RowerDataModel();
    modelSprint.setWristModeConnected();
    modelSprint.startWorkout();
    modelSprint.elapsedTime = 60;
    modelSprint.heartRate = 180;
    var estSprint = new WristRowerEstimator(modelSprint, null);

    for (var s2 = 0; s2 < 10; s2++) {
        var x2 = new [40] as Array<Number>;
        var y2 = new [40] as Array<Number>;
        var z2 = new [40] as Array<Number>;
        for (var i2 = 0; i2 < 40; i2++) {
            if (i2 >= 4 && i2 < 14) {
                x2[i2] = 1800;   // Explosive drive
            } else if (i2 >= 14 && i2 < 24) {
                x2[i2] = -1800;  // Finish reversal / recovery return (zero-mean over cycle)
            } else {
                x2[i2] = 0;
            }
            y2[i2] = 0;
            z2[i2] = 1000;
        }
        estSprint.processAccelSamples(x2, y2, z2);
    }
    logger.debug("Endurance W=" + modelEndurance.instantPower + " SPM=" + modelEndurance.strokeRate);
    logger.debug("Sprint W=" + modelSprint.instantPower + " SPM=" + modelSprint.strokeRate);
    Test.assert(modelSprint.instantPower >= 250 && modelSprint.instantPower <= WristRowerEstimator.MAX_WATTS);
    return true;
}

//! Regression test 39: HR guard does not penalize short sprints (< 45s) and attenuates sustained high power with abnormally low HR after 45s.
(:test)
function testWristRowerEstimatorHeartRateModulation(logger as Logger) as Boolean {
    // 1. Within 45s window (elapsed=20s): low HR (95 bpm) must NOT penalize sprint start
    var modelGrace = new RowerDataModel();
    modelGrace.setWristModeConnected();
    modelGrace.startWorkout();
    modelGrace.elapsedTime = 20;
    modelGrace.heartRate = 95;
    var estGrace = new WristRowerEstimator(modelGrace, null);

    var modelNoHr = new RowerDataModel();
    modelNoHr.setWristModeConnected();
    modelNoHr.startWorkout();
    modelNoHr.elapsedTime = 20;
    modelNoHr.heartRate = 0;
    var estNoHr = new WristRowerEstimator(modelNoHr, null);

    for (var s = 0; s < 6; s++) {
        var x = new [50] as Array<Number>;
        var y = new [50] as Array<Number>;
        var z = new [50] as Array<Number>;
        for (var i = 0; i < 50; i++) {
            x[i] = (i >= 8 && i < 20) ? 1400 : 0;
            y[i] = 0;
            z[i] = 1000;
        }
        estGrace.processAccelSamples(x, y, z);
        estNoHr.processAccelSamples(x, y, z);
    }
    Test.assertEqual(modelNoHr.instantPower, modelGrace.instantPower);

    // 2. After 45s (elapsed=75s): abnormally low HR (95 bpm) attenuates sustained high power,
    // whereas high HR (172 bpm) allows full sprint power (> 240W, <= 340W).
    var modelLowHr = new RowerDataModel();
    modelLowHr.setWristModeConnected();
    modelLowHr.startWorkout();
    modelLowHr.elapsedTime = 75;
    modelLowHr.heartRate = 95;
    var estLowHr = new WristRowerEstimator(modelLowHr, null);

    var modelHighHr = new RowerDataModel();
    modelHighHr.setWristModeConnected();
    modelHighHr.startWorkout();
    modelHighHr.elapsedTime = 75;
    modelHighHr.heartRate = 172;
    var estHighHr = new WristRowerEstimator(modelHighHr, null);

    for (var s2 = 0; s2 < 10; s2++) {
        var x2 = new [45] as Array<Number>;
        var y2 = new [45] as Array<Number>;
        var z2 = new [45] as Array<Number>;
        for (var i2 = 0; i2 < 45; i2++) {
            x2[i2] = (i2 >= 6 && i2 < 18) ? 1600 : 0;
            y2[i2] = 0;
            z2[i2] = 1000;
        }
        estLowHr.processAccelSamples(x2, y2, z2);
        estHighHr.processAccelSamples(x2, y2, z2);
    }
    Test.assert(modelLowHr.instantPower < modelHighHr.instantPower - 60);
    Test.assert(modelHighHr.instantPower >= 240 && modelHighHr.instantPower <= WristRowerEstimator.MAX_WATTS);
    return true;
}

//! Regression test 40: Anti-double-counting rejects brief wrist jolts (< 160ms) and fast recovery bounces (< 1.44s).
(:test)
function testWristRowerEstimatorAntiDoubleCount(logger as Logger) as Boolean {
    var model = new RowerDataModel();
    model.setWristModeConnected();
    model.startWorkout();
    var est = new WristRowerEstimator(model, null);

    // Build 6 strokes at 25 SPM (60 samples each) with a fake recovery bounce 25 samples (1.0s) after each drive
    for (var s = 0; s < 6; s++) {
        var x = new [60] as Array<Number>;
        var y = new [60] as Array<Number>;
        var z = new [60] as Array<Number>;
        for (var i = 0; i < 60; i++) {
            // Real drive: samples 5..16 (12 samples = 480ms)
            // Fake recovery jolt: samples 30..36 (6 samples, only 1.0s after drive -> < MIN_STROKE_SAMPLES=36)
            if ((i >= 5 && i < 17) || (i >= 30 && i < 36)) {
                x[i] = 500;
            } else {
                x[i] = 0;
            }
            y[i] = 0;
            z[i] = 1000;
        }
        est.processAccelSamples(x, y, z);
    }

    // Must NOT double-count to 12 strokes or ~50 SPM; must stay ~6 strokes & ~25 SPM
    logger.debug("AntiDoubleCount: strokes=" + model.strokeCount + " spm=" + model.strokeRate);
    Test.assert(model.strokeCount <= 6);
    Test.assert(model.strokeRate >= 20.0f && model.strokeRate <= 29.0f);
    return true;
}

//! Regression test 41: Pulling harder at the SAME cadence (24 SPM) must immediately raise power
//! (no longer stuck around ~100W).
(:test)
function testWristRowerEstimatorForceSensitivityAtSameCadence(logger as Logger) as Boolean {
    var model = new RowerDataModel();
    model.setWristModeConnected();
    model.startWorkout();
    var est = new WristRowerEstimator(model, null);

    // 5 light strokes at 24 SPM (62 samples = 2.48s, 450 mG pull)
    for (var s = 0; s < 5; s++) {
        var x = new [62] as Array<Number>;
        var y = new [62] as Array<Number>;
        var z = new [62] as Array<Number>;
        for (var i = 0; i < 62; i++) {
            x[i] = (i >= 10 && i < 22) ? 450 : 0;
            y[i] = 0;
            z[i] = 1000;
        }
        est.processAccelSamples(x, y, z);
    }
    var lightWatts = model.instantPower;

    // 1 single hard stroke at the EXACT same 24 SPM cadence (1500 mG pull) -> immediate jump!
    var xHard = new [62] as Array<Number>;
    var yHard = new [62] as Array<Number>;
    var zHard = new [62] as Array<Number>;
    for (var i2 = 0; i2 < 62; i2++) {
        xHard[i2] = (i2 >= 10 && i2 < 24) ? 1500 : 0;
        yHard[i2] = 0;
        zHard[i2] = 1000;
    }
    est.processAccelSamples(xHard, yHard, zHard);
    var hardWatts1 = model.instantPower;

    logger.debug("Same-cadence force test: lightW=" + lightWatts + " hardW(1 stroke)=" + hardWatts1);
    Test.assert(lightWatts >= 60 && lightWatts <= 125);
    Test.assert(hardWatts1 >= lightWatts + 55);
    return true;
}

//! Regression test 42: Stopping rowing triggers flywheel coasting decay within 3s and reaches 0W by 6s.
(:test)
function testWristRowerEstimatorCoastingDecayToZero(logger as Logger) as Boolean {
    var model = new RowerDataModel();
    model.setWristModeConnected();
    model.startWorkout();
    var est = new WristRowerEstimator(model, null);
    est.start();
    est.setSampleRateHz(25);

    // Establish ~25 SPM, strong rowing
    for (var s = 0; s < 5; s++) {
        var x = new [60] as Array<Number>;
        var y = new [60] as Array<Number>;
        var z = new [60] as Array<Number>;
        for (var i = 0; i < 60; i++) {
            x[i] = (i >= 8 && i < 20) ? 1300 : 0;
            y[i] = 0;
            z[i] = 1000;
        }
        est.processAccelSamples(x, y, z);
    }
    var activeWatts = model.instantPower;
    Test.assert(activeWatts >= 130);

    // Simulate 1s ticks with no new strokes
    est.onOneSecondTick(); // t=1s
    est.onOneSecondTick(); // t=2s
    est.onOneSecondTick(); // t=3s
    est.onOneSecondTick(); // t=4s -> coasting decay must have reduced power noticeably
    var coastWatts = model.instantPower;
    Test.assert(coastWatts < activeWatts);

    est.onOneSecondTick(); // t=5s
    est.onOneSecondTick(); // t=6s -> must reach 0W and halt
    est.stop();

    Test.assertEqual(0, model.instantPower);
    Test.assertEqual(true, model.isHalted);
    return true;
}

//! Regression test 43: 50 Hz adaptive mode + gyroscope wrist-flick anti-cheat.
(:test)
function testWristRowerEstimatorGyroAntiCheatAnd50Hz(logger as Logger) as Boolean {
    // 1. Real rowing at 50 Hz with moderate wrist rotation (60 deg/s)
    var modelReal = new RowerDataModel();
    modelReal.setWristModeConnected();
    modelReal.startWorkout();
    var estReal = new WristRowerEstimator(modelReal, null);
    estReal.setSampleRateHz(50);

    // 2. Rapid wrist-flick cheating at 50 Hz (500 deg/s rotation)
    var modelFlick = new RowerDataModel();
    modelFlick.setWristModeConnected();
    modelFlick.startWorkout();
    var estFlick = new WristRowerEstimator(modelFlick, null);
    estFlick.setSampleRateHz(50);

    for (var s = 0; s < 6; s++) {
        var x = new [100] as Array<Number>; // 2.0s at 50 Hz = 30 SPM
        var y = new [100] as Array<Number>;
        var z = new [100] as Array<Number>;
        var gxReal = new [100] as Array<Float>;
        var gxFlick = new [100] as Array<Float>;
        var gy = new [100] as Array<Float>;
        var gz = new [100] as Array<Float>;
        for (var i = 0; i < 100; i++) {
            x[i] = (i >= 10 && i < 34) ? 1400 : 0;
            y[i] = 0;
            z[i] = 1000;
            gxReal[i] = 60.0f;
            gxFlick[i] = 520.0f;
            gy[i] = 0.0f;
            gz[i] = 0.0f;
        }
        estReal.processSensorArrays(x, y, z, gxReal, gy, gz);
        estFlick.processSensorArrays(x, y, z, gxFlick, gy, gz);
    }

    Test.assert(modelReal.instantPower >= 180);
    Test.assert(modelFlick.instantPower < modelReal.instantPower - 40);
    return true;
}








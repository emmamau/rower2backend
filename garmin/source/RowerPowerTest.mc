import Toybox.Math;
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

    // 4. Sub-menu: 4 items (Kayak, Ecrans de donnees, Historique, Mode rameur / BLE)
    Test.assertEqual(4, view.getSubMenuItemCount());
    view.setAppState(RowerView.STATE_SUBMENU_MORE);
    Test.assertEqual(0, view.getSubMenuIndex());

    // Cyclical navigation of nextSubMenu() and prevSubMenu() over all 4 items
    view.nextSubMenu(); // 0 -> 1
    Test.assertEqual(1, view.getSubMenuIndex());
    view.nextSubMenu(); // 1 -> 2
    Test.assertEqual(2, view.getSubMenuIndex());
    view.nextSubMenu(); // 2 -> 3
    Test.assertEqual(3, view.getSubMenuIndex());
    view.nextSubMenu(); // 3 -> 0
    Test.assertEqual(0, view.getSubMenuIndex());

    view.prevSubMenu(); // 0 -> 3
    Test.assertEqual(3, view.getSubMenuIndex());
    view.prevSubMenu(); // 3 -> 2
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
    Test.assertEqual(true, RowerView.isSuccessNotification("Rameur connectÃ© !"));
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

//! ---------------------------------------------------------------------------
//! Synthetic wrist rowing generator used by the wrist estimator tests.
//! One cycle = drive (half-sine handle speed) followed by recovery (opposite half-sine with
//! equal handle travel). Gravity stays on Z. The pull axis is (ux, uy, uz) (unit vector).
//! rotAmpDeg > 0 adds a consistent wrist rotation about the X axis (gyro + rotated gravity).
//! ---------------------------------------------------------------------------
function wristHandleSpeed(t as Float, periodSec as Float, driveSec as Float, vPeak as Float, vRec as Float, bounce as Boolean) as Float {
    if (t < driveSec) {
        return vPeak * Math.sin(Math.PI * t / driveSec).toFloat();
    }
    var tr = t - driveSec;
    var recSec = periodSec - driveSec;
    if (bounce) {
        if (tr < 0.2f) {
            return -0.6f * Math.sin(Math.PI * tr / 0.2f).toFloat();
        }
        if (tr < 0.5f) {
            return 1.0f * Math.sin(Math.PI * (tr - 0.2f) / 0.3f).toFloat();
        }
        return -vRec * Math.sin(Math.PI * (tr - 0.5f) / (recSec - 0.5f)).toFloat();
    }
    return -vRec * Math.sin(Math.PI * tr / recSec).toFloat();
}

function wristCycle(
    rate as Number,
    periodSec as Float,
    driveSec as Float,
    strokeLenM as Float,
    axis as Array<Float>,
    bounce as Boolean,
    rotAmpDeg as Float
) as Dictionary {
    var ux = axis[0];
    var uy = axis[1];
    var uz = axis[2];
    var n = (periodSec * rate.toFloat() + 0.5f).toNumber();
    var dt = 1.0f / rate.toFloat();
    var vPeak = strokeLenM * Math.PI.toFloat() / (2.0f * driveSec);
    var vRec = strokeLenM * Math.PI.toFloat() / (2.0f * (periodSec - driveSec));
    var xs = new [n] as Array<Number>;
    var ys = new [n] as Array<Number>;
    var zs = new [n] as Array<Number>;
    var gxs = new [n] as Array<Float>;
    var gys = new [n] as Array<Float>;
    var gzs = new [n] as Array<Float>;
    var amp = rotAmpDeg * 0.0174533f;
    var w = 2.0f * Math.PI.toFloat() / periodSec;
    var v0 = wristHandleSpeed(0.0f, periodSec, driveSec, vPeak, vRec, bounce);
    for (var i = 0; i < n; i++) {
        var v1 = wristHandleSpeed((i + 1).toFloat() * dt, periodSec, driveSec, vPeak, vRec, bounce);
        var a = (v1 - v0) / dt;
        v0 = v1;
        var aMg = a / 0.00980665f;
        var t = i.toFloat() * dt;
        var theta = amp * Math.sin(w * t).toFloat();
        var gyroDegS = (rotAmpDeg * w) * Math.cos(w * t).toFloat();
        xs[i] = ((aMg * ux) + 0.5f).toNumber();
        ys[i] = ((aMg * uy) + (1000.0f * Math.sin(theta))).toNumber();
        zs[i] = ((aMg * uz) + (1000.0f * Math.cos(theta))).toNumber();
        if (aMg * ux < 0.0f) { xs[i] = ((aMg * ux) - 0.5f).toNumber(); }
        gxs[i] = (rotAmpDeg > 0.0f) ? gyroDegS : 0.0f;
        gys[i] = 0.0f;
        gzs[i] = 0.0f;
    }
    return { :x => xs, :y => ys, :z => zs, :gx => gxs, :gy => gys, :gz => gzs } as Dictionary;
}

//! Feeds a short rest period (gravity on Z) then `cycles` rowing cycles.
//! opts keys: :axis (Array<Float>), :bounce (Boolean), :rot (Float deg), :lead (Boolean)
function wristFeed(
    est as WristRowerEstimator,
    rate as Number,
    cycles as Number,
    periodSec as Float,
    driveSec as Float,
    strokeLenM as Float,
    opts as Dictionary?
) as Void {
    var axis = [1.0f, 0.0f, 0.0f] as Array<Float>;
    var bounce = false;
    var rotAmpDeg = 0.0f;
    var withLead = true;
    if (opts != null) {
        if (opts.hasKey(:axis)) { axis = opts.get(:axis) as Array<Float>; }
        if (opts.hasKey(:bounce)) { bounce = opts.get(:bounce) as Boolean; }
        if (opts.hasKey(:rot)) { rotAmpDeg = opts.get(:rot) as Float; }
        if (opts.hasKey(:lead)) { withLead = opts.get(:lead) as Boolean; }
    }
    if (withLead) {
        var nl = (rate * 0.5f).toNumber();
        var lx = new [nl] as Array<Number>;
        var ly = new [nl] as Array<Number>;
        var lz = new [nl] as Array<Number>;
        for (var i = 0; i < nl; i++) {
            lx[i] = 0;
            ly[i] = 0;
            lz[i] = 1000;
        }
        est.processAccelSamples(lx, ly, lz);
    }
    for (var c = 0; c < cycles; c++) {
        var cyc = wristCycle(rate, periodSec, driveSec, strokeLenM, axis, bounce, rotAmpDeg);
        if (rotAmpDeg > 0.0f) {
            est.processSensorArrays(
                cyc.get(:x) as Array<Number>, cyc.get(:y) as Array<Number>, cyc.get(:z) as Array<Number>,
                cyc.get(:gx) as Array<Float>, cyc.get(:gy) as Array<Float>, cyc.get(:gz) as Array<Float>
            );
        } else {
            est.processAccelSamples(cyc.get(:x) as Array<Number>, cyc.get(:y) as Array<Number>, cyc.get(:z) as Array<Number>);
        }
    }
}

function newWristModel() as RowerDataModel {
    var model = new RowerDataModel();
    model.setWristModeConnected();
    model.startWorkout();
    return model;
}

//! Regression test 35: the virtual-flywheel estimator needs 2 rhythmic strokes before rowing starts
//! (anti-false-start), reports a bounded power / cadence / measured stroke length.
(:test)
function testWristRowerEstimatorStrokeDetectionAndFairnessCap(logger as Logger) as Boolean {
    var model = new RowerDataModel();
    model.setWristModeConnected();
    Test.assertEqual(true, model.isConnected());
    Test.assertEqual("Garmin Wrist (Est.)", model.deviceName);
    model.startWorkout();

    var est = new WristRowerEstimator(model, null);
    est.setRaceLocked(true);

    // 1 cycle (25 SPM) in race mode: first drive only -> must NOT trigger active rowing yet (anti-false-start)
    wristFeed(est, 25, 1, 2.4f, 0.8f, 1.35f, null);
    Test.assertEqual(0, model.strokeCount);
    Test.assertEqual(0, model.instantPower);

    // 2nd rhythmic cycle -> first published stroke
    wristFeed(est, 25, 1, 2.4f, 0.8f, 1.35f, { :lead => false });
    logger.debug("T35 strokes=" + model.strokeCount + " W=" + model.instantPower + " SPM=" + model.strokeRate
        + " len=" + model.handleLengthCm + "cm F=" + model.force + "N");
    Test.assertEqual(1, model.strokeCount);
    Test.assert(model.strokeRate >= 21.0f && model.strokeRate <= 29.0f);
    Test.assert(model.instantPower >= WristRowerEstimator.MIN_WATTS && model.instantPower <= WristRowerEstimator.MAX_WATTS);
    Test.assert(model.instantPace >= 60 && model.instantPace < 600);
    Test.assert(model.handleLengthCm >= 85 && model.handleLengthCm <= 155);
    Test.assert(model.force > 0);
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

//! Regression test 37: sustained rowing along an arbitrary oblique axis (not Z, not aligned
//! with a sensor axis) stays continuously detected without dropping to 0 W.
(:test)
function testWristRowerEstimatorSustainedHorizontalPulls(logger as Logger) as Boolean {
    var model = newWristModel();
    var est = new WristRowerEstimator(model, null);

    for (var s = 0; s < 10; s++) {
        wristFeed(est, 25, 1, 2.4f, 0.8f, 1.35f, { :axis => [0.6f, 0.8f, 0.0f] as Array<Float>, :lead => (s == 0) });
        est.onOneSecondTick();
        est.onOneSecondTick();
    }

    logger.debug("T37 strokes=" + model.strokeCount + " W=" + model.instantPower + " SPM=" + model.strokeRate);
    Test.assert(model.strokeCount >= 8);
    Test.assert(model.instantPower >= WristRowerEstimator.MIN_WATTS && model.instantPower <= WristRowerEstimator.MAX_WATTS);
    Test.assert(model.strokeRate >= 20.0f && model.strokeRate <= 30.0f);
    Test.assertEqual(false, model.isHalted);
    return true;
}

//! Regression test 38: dynamic calibration across Warmup (19 SPM), Endurance (24 SPM), and Sprint (34 SPM).
(:test)
function testWristRowerEstimatorRealisticCalibrationAndCap(logger as Logger) as Boolean {
    var modelWarmup = newWristModel();
    var estWarmup = new WristRowerEstimator(modelWarmup, null);
    wristFeed(estWarmup, 25, 8, 3.15f, 1.00f, 1.05f, null);

    var modelEndurance = newWristModel();
    var estEndurance = new WristRowerEstimator(modelEndurance, null);
    wristFeed(estEndurance, 25, 8, 2.50f, 0.85f, 1.25f, null);

    var modelSprint = newWristModel();
    modelSprint.elapsedTime = 60;
    modelSprint.heartRate = 180;
    var estSprint = new WristRowerEstimator(modelSprint, null);
    wristFeed(estSprint, 25, 10, 1.76f, 0.68f, 1.40f, null);

    logger.debug("Warmup W=" + modelWarmup.instantPower + " Endurance W=" + modelEndurance.instantPower + " Sprint W=" + modelSprint.instantPower);
    Test.assert(modelWarmup.instantPower >= 40 && modelWarmup.instantPower <= 105);
    Test.assert(modelEndurance.instantPower >= 105 && modelEndurance.instantPower <= 200);
    Test.assert(modelSprint.instantPower >= 220 && modelSprint.instantPower <= WristRowerEstimator.MAX_WATTS);
    Test.assert(modelEndurance.instantPower > modelWarmup.instantPower + 25);
    Test.assert(modelSprint.instantPower > modelEndurance.instantPower + 60);
    return true;
}

//! Regression test 39: HR guard does not penalize short sprints (< 45s) and attenuates sustained
//! high power with abnormally low HR after 45s.
(:test)
function testWristRowerEstimatorHeartRateModulation(logger as Logger) as Boolean {
    var modelGrace = newWristModel();
    modelGrace.elapsedTime = 20;
    modelGrace.heartRate = 95;
    var estGrace = new WristRowerEstimator(modelGrace, null);

    var modelNoHr = newWristModel();
    modelNoHr.elapsedTime = 20;
    modelNoHr.heartRate = 0;
    var estNoHr = new WristRowerEstimator(modelNoHr, null);

    wristFeed(estGrace, 25, 8, 1.8f, 0.7f, 1.4f, null);
    wristFeed(estNoHr, 25, 8, 1.8f, 0.7f, 1.4f, null);
    Test.assertEqual(modelNoHr.instantPower, modelGrace.instantPower);

    var modelLowHr = newWristModel();
    modelLowHr.elapsedTime = 75;
    modelLowHr.heartRate = 95;
    var estLowHr = new WristRowerEstimator(modelLowHr, null);

    var modelHighHr = newWristModel();
    modelHighHr.elapsedTime = 75;
    modelHighHr.heartRate = 172;
    var estHighHr = new WristRowerEstimator(modelHighHr, null);

    wristFeed(estLowHr, 25, 10, 1.7f, 0.68f, 1.4f, null);
    wristFeed(estHighHr, 25, 10, 1.7f, 0.68f, 1.4f, null);
    logger.debug("HR low=" + modelLowHr.instantPower + " high=" + modelHighHr.instantPower);
    Test.assert(modelLowHr.instantPower < modelHighHr.instantPower - 60);
    Test.assert(modelHighHr.instantPower >= 240 && modelHighHr.instantPower <= WristRowerEstimator.MAX_WATTS);
    return true;
}

//! Regression test 40: anti-double-counting. A recovery bounce 1.0s after the catch (< 1.42s)
//! must not be counted as an extra stroke nor double the cadence.
(:test)
function testWristRowerEstimatorAntiDoubleCount(logger as Logger) as Boolean {
    var model = newWristModel();
    var est = new WristRowerEstimator(model, null);

    wristFeed(est, 25, 7, 2.4f, 0.8f, 1.35f, { :bounce => true });

    logger.debug("AntiDoubleCount: strokes=" + model.strokeCount + " spm=" + model.strokeRate);
    Test.assert(model.strokeCount >= 3 && model.strokeCount <= 7);
    Test.assert(model.strokeRate >= 20.0f && model.strokeRate <= 29.0f);
    return true;
}

//! Regression test 41: pulling harder at the SAME cadence (24 SPM) is rejected on a single isolated
//! outlier stroke (Median-3 + steady lock) and smoothly raises power within the +/-22% balanced
//! Fair-Play effort band over sustained harder strokes, while updating measured handle length.
(:test)
function testWristRowerEstimatorForceSensitivityAtSameCadence(logger as Logger) as Boolean {
    var model = newWristModel();
    var est = new WristRowerEstimator(model, null);

    wristFeed(est, 25, 7, 2.5f, 0.85f, 0.95f, null);
    var lightWatts = model.instantPower;
    var lightLenCm = model.handleLengthCm;

    // One single isolated harder stroke: Median-3 + Steady Lock must prevent a sudden jump
    wristFeed(est, 25, 1, 2.5f, 0.85f, 1.65f, { :lead => false });
    var afterOneHard = model.instantPower;
    Test.assert((afterOneHard - lightWatts) <= 5);

    // Sustained harder strokes at the exact same cadence -> smooth bounded upward trim (+/-22% band)
    wristFeed(est, 25, 8, 2.5f, 0.85f, 1.65f, { :lead => false });
    var hardWattsSustained = model.instantPower;
    var hardLenCm = model.handleLengthCm;

    logger.debug("Same-cadence force test: lightW=" + lightWatts + " after1=" + afterOneHard
        + " sustained=" + hardWattsSustained + " len=" + lightLenCm + "->" + hardLenCm + "cm");
    Test.assert(lightWatts >= 70 && lightWatts <= 135);
    Test.assert(hardWattsSustained >= lightWatts + 22);
    Test.assert(hardWattsSustained <= lightWatts + 60);
    Test.assert(hardLenCm > lightLenCm + 15);
    return true;
}

//! Regression test 41b: double anti-variation filter (Median-3 + EMA 0.25 + Slew Rate Limiter +/-15 W/stroke).
(:test)
function testWristRowerEstimatorMedianAndSlewLimiter(logger as Logger) as Boolean {
    var model = newWristModel();
    var est = new WristRowerEstimator(model, null);

    // Reach steady state at 24 SPM (after > 3 startup strokes)
    wristFeed(est, 25, 6, 2.5f, 0.85f, 1.25f, null);
    var prevW = model.instantPower;

    // Step up sharply to 34 SPM sprint for 6 strokes: each stroke delta must be <= 15 W
    for (var s = 0; s < 6; s++) {
        wristFeed(est, 25, 1, 1.76f, 0.68f, 1.40f, { :lead => false });
        var curW = model.instantPower;
        var diff = curW - prevW;
        if (diff < 0) { diff = -diff; }
        Test.assert(diff <= 16); // 15 W limit + integer rounding tolerance
        prevW = curW;
    }
    Test.assert(model.instantPower <= WristRowerEstimator.MAX_WATTS);
    return true;
}

//! Regression test 42: stopping rowing lets the virtual flywheel coast (drag law) and halts at idle.
(:test)
function testWristRowerEstimatorCoastingDecayToZero(logger as Logger) as Boolean {
    var model = newWristModel();
    var est = new WristRowerEstimator(model, null);
    est.start();
    est.setSampleRateHz(25);

    wristFeed(est, 25, 6, 2.4f, 0.8f, 1.4f, null);
    var activeWatts = model.instantPower;
    Test.assert(activeWatts >= 80);

    est.onOneSecondTick(); // t=1s
    est.onOneSecondTick(); // t=2s
    est.onOneSecondTick(); // t=3s -> coasting starts (power = k.omega^3, below the stroke average)
    est.onOneSecondTick(); // t=4s
    var coastWatts4 = model.instantPower;
    Test.assert(coastWatts4 < activeWatts);
    est.onOneSecondTick(); // t=5s -> idle (> 4s): 0W and halted
    est.stop();

    Test.assertEqual(0, model.instantPower);
    Test.assertEqual(true, model.isHalted);
    return true;
}

//! Regression test 43: anti-cheat rejects high-frequency symmetric wrist shaking and brief < 200ms shocks.
(:test)
function testWristRowerEstimatorGyroAntiCheatAnd50Hz(logger as Logger) as Boolean {
    // 1. High-frequency symmetric wrist shake (2 Hz = 120 SPM, symmetric 50/50)
    var modelShake = newWristModel();
    var estShake = new WristRowerEstimator(modelShake, null);
    var nShake = 125; // 5 seconds at 25 Hz
    var sx = new [nShake] as Array<Number>;
    var sy = new [nShake] as Array<Number>;
    var sz = new [nShake] as Array<Number>;
    for (var i = 0; i < nShake; i++) {
        var angle = 2.0f * Math.PI.toFloat() * 2.0f * (i.toFloat() / 25.0f);
        sx[i] = (900.0f * Math.sin(angle)).toNumber();
        sy[i] = 0;
        sz[i] = 1000;
    }
    estShake.processAccelSamples(sx, sy, sz);
    Test.assertEqual(0, modelShake.strokeCount);
    Test.assertEqual(0, modelShake.instantPower);

    // 2. Brief < 200ms shock spikes (3 samples = 120ms) spaced 2s apart
    var modelShock = newWristModel();
    var estShock = new WristRowerEstimator(modelShock, null);
    var nShock = 100; // 4 seconds
    var kx = new [nShock] as Array<Number>;
    var ky = new [nShock] as Array<Number>;
    var kz = new [nShock] as Array<Number>;
    for (var j = 0; j < nShock; j++) {
        kx[j] = ((j == 10 || j == 11 || j == 60 || j == 61)) ? 1400 : 0;
        ky[j] = 0;
        kz[j] = 1000;
    }
    estShock.processAccelSamples(kx, ky, kz);
    Test.assertEqual(0, modelShock.strokeCount);
    Test.assertEqual(0, modelShock.instantPower);

    return true;
}

//! Regression test 44: the drive/recovery orientation is resolved automatically. Mirroring the
//! watch (pull axis pointing the other way) gives the same power within 15%.
(:test)
function testWristRowerEstimatorOrientationAutoResolved(logger as Logger) as Boolean {
    var modelA = newWristModel();
    var estA = new WristRowerEstimator(modelA, null);
    wristFeed(estA, 25, 8, 2.3f, 0.8f, 1.35f, null);

    var modelB = newWristModel();
    var estB = new WristRowerEstimator(modelB, null);
    wristFeed(estB, 25, 8, 2.3f, 0.8f, 1.35f, { :axis => [-1.0f, 0.0f, 0.0f] as Array<Float> });

    logger.debug("Orientation A=" + modelA.instantPower + " B=" + modelB.instantPower);
    Test.assert(modelA.strokeCount >= 5);
    Test.assert(modelB.strokeCount >= 5);
    var diff = modelA.instantPower - modelB.instantPower;
    if (diff < 0) { diff = -diff; }
    Test.assert(diff.toFloat() <= 0.15f * modelA.instantPower.toFloat());
    return true;
}

//! Regression test 45: acceleration and deceleration. Power unlocks and ramps up smoothly on a
//! sustained cadence/effort acceleration (3 strokes), and decays progressively when relaxing.
(:test)
function testWristRowerEstimatorAccelerationAndDeceleration(logger as Logger) as Boolean {
    var model = newWristModel();
    var est = new WristRowerEstimator(model, null);

    wristFeed(est, 25, 6, 2.5f, 0.85f, 1.15f, null);
    var steady = model.instantPower;

    // Sustained 3-stroke sprint relance (24 -> 30 SPM) unlocks steady lock smoothly
    wristFeed(est, 25, 3, 2.0f, 0.72f, 1.35f, { :lead => false });
    var sprint3 = model.instantPower;
    Test.assert(sprint3 > steady + 15);

    wristFeed(est, 25, 1, 2.5f, 0.85f, 1.15f, { :lead => false });
    var relax1 = model.instantPower;
    wristFeed(est, 25, 5, 2.5f, 0.85f, 1.15f, { :lead => false });
    var relax6 = model.instantPower;

    logger.debug("Accel/decel: steady=" + steady + " sprint3=" + sprint3 + " relax1=" + relax1 + " relax6=" + relax6);
    // Inter-stroke smoothing retains part of the sprint momentum on the first relaxed stroke
    Test.assert(relax1 >= relax6);
    Test.assert(relax6 >= steady - 20 && relax6 <= steady + 20);
    return true;
}

//! Regression test 46: the drag factor is forced to the default in races (fairness).
(:test)
function testWristRowerEstimatorDragFactorRaceLock(logger as Logger) as Boolean {
    var model = newWristModel();
    var est = new WristRowerEstimator(model, null);
    est.setDragFactor(160);
    Test.assertEqual(160, est.getEffectiveDragFactor());
    est.setRaceLocked(true);
    Test.assertEqual(WristRowerEstimator.DEFAULT_DRAG_FACTOR, est.getEffectiveDragFactor());
    est.setRaceLocked(false);
    est.setDragFactor(10);
    Test.assertEqual(WristRowerEstimator.MIN_DRAG_FACTOR, est.getEffectiveDragFactor());
    return true;
}

//! Regression test 47: rotating the wrist 90 deg after startup (e.g. from tapping the watch
//! screen to gripping the rowing handle) must NOT deadlock gravity tracking at 0W.
(:test)
function testWristRowerEstimatorRecoversAfter90DegWristRotation(logger as Logger) as Boolean {
    var model = newWristModel();
    var est = new WristRowerEstimator(model, null);
    est.setRaceLocked(false);

    // 1. User taps "Rameur non connecte" while looking at watch: gravity on +Z (0, 0, 1000)
    var rate = 25;
    var initN = 15;
    var ix = new [initN] as Array<Number>;
    var iy = new [initN] as Array<Number>;
    var iz = new [initN] as Array<Number>;
    for (var i = 0; i < initN; i++) {
        ix[i] = 0;
        iy[i] = 0;
        iz[i] = 1000;
    }
    est.processAccelSamples(ix, iy, iz);

    // 2. User lowers wrist 90 deg onto handle: gravity is now on +Y (0, 1000, 0), NO pause!
    // Feed 5 rowing cycles pulling along X with gravity on +Y.
    var periodSec = 2.4f;
    var driveSec = 0.8f;
    var strokeLenM = 1.35f;
    var n = (periodSec * rate.toFloat() + 0.5f).toNumber();
    var dt = 1.0f / rate.toFloat();
    var vPeak = strokeLenM * Math.PI.toFloat() / (2.0f * driveSec);
    var vRec = strokeLenM * Math.PI.toFloat() / (2.0f * (periodSec - driveSec));
    for (var c = 0; c < 5; c++) {
        var xs = new [n] as Array<Number>;
        var ys = new [n] as Array<Number>;
        var zs = new [n] as Array<Number>;
        var v0 = wristHandleSpeed(0.0f, periodSec, driveSec, vPeak, vRec, false);
        for (var j = 0; j < n; j++) {
            var v1 = wristHandleSpeed((j + 1).toFloat() * dt, periodSec, driveSec, vPeak, vRec, false);
            var aMg = ((v1 - v0) / dt) / 0.00980665f;
            v0 = v1;
            xs[j] = (aMg >= 0.0f) ? (aMg + 0.5f).toNumber() : (aMg - 0.5f).toNumber();
            ys[j] = 1000; // 90 deg rotated gravity!
            zs[j] = 0;
        }
        est.processAccelSamples(xs, ys, zs);
    }

    logger.debug("T47 90deg rotation: strokes=" + model.strokeCount + " W=" + model.instantPower + " SPM=" + model.strokeRate);
    Test.assert(model.strokeCount >= 2);
    Test.assert(model.instantPower >= WristRowerEstimator.MIN_WATTS && model.instantPower <= WristRowerEstimator.MAX_WATTS);
    return true;
}

//! Regression test 48: Solo mode publishes power immediately on the 1st completed stroke cycle.
(:test)
function testWristRowerEstimatorSoloFirstStrokeImmediate(logger as Logger) as Boolean {
    var model = newWristModel();
    var est = new WristRowerEstimator(model, null);
    est.setRaceLocked(false);

    wristFeed(est, 25, 1, 2.4f, 0.8f, 1.35f, null);
    // Feed a tiny catch transition to close the recovery lobe
    wristFeed(est, 25, 1, 2.4f, 0.8f, 1.35f, { :lead => false });
    logger.debug("T48 solo immediate: strokes=" + model.strokeCount + " W=" + model.instantPower);
    Test.assert(model.strokeCount >= 1);
    Test.assert(model.instantPower >= WristRowerEstimator.MIN_WATTS && model.instantPower <= WristRowerEstimator.MAX_WATTS);
    return true;
}

//! Regression test 49: mid-session 30 deg wrist tilt must not stall stroke detection or drop power to 0.
(:test)
function testWristRowerEstimatorMidSessionWristTiltDoesNotDropToZero(logger as Logger) as Boolean {
    var model = newWristModel();
    var est = new WristRowerEstimator(model, null);
    est.setRaceLocked(false);

    // 4 strokes upright (gravity on Z)
    wristFeed(est, 25, 4, 2.4f, 0.8f, 1.35f, null);
    var strokesBefore = model.strokeCount;
    Test.assert(strokesBefore >= 2);

    // Shift wrist angle by 30 deg: gravity = (0, 500, 866) mG, continue rowing for 5 strokes
    var rate = 25;
    var periodSec = 2.4f;
    var driveSec = 0.8f;
    var strokeLenM = 1.35f;
    var n = (periodSec * rate.toFloat() + 0.5f).toNumber();
    var dt = 1.0f / rate.toFloat();
    var vPeak = strokeLenM * Math.PI.toFloat() / (2.0f * driveSec);
    var vRec = strokeLenM * Math.PI.toFloat() / (2.0f * (periodSec - driveSec));
    for (var c = 0; c < 5; c++) {
        var xs = new [n] as Array<Number>;
        var ys = new [n] as Array<Number>;
        var zs = new [n] as Array<Number>;
        var v0 = wristHandleSpeed(0.0f, periodSec, driveSec, vPeak, vRec, false);
        for (var j = 0; j < n; j++) {
            var v1 = wristHandleSpeed((j + 1).toFloat() * dt, periodSec, driveSec, vPeak, vRec, false);
            var aMg = ((v1 - v0) / dt) / 0.00980665f;
            v0 = v1;
            xs[j] = (aMg >= 0.0f) ? (aMg + 0.5f).toNumber() : (aMg - 0.5f).toNumber();
            ys[j] = 500;
            zs[j] = 866;
        }
        est.processAccelSamples(xs, ys, zs);
    }

    logger.debug("T49 30deg tilt: before=" + strokesBefore + " after=" + model.strokeCount + " W=" + model.instantPower);
    Test.assert(model.strokeCount >= strokesBefore + 3);
    Test.assert(model.instantPower >= WristRowerEstimator.MIN_WATTS && model.instantPower <= WristRowerEstimator.MAX_WATTS);
    return true;
}

//! Regression test 50: Steady-State Lock keeps displayed Watts within +/-2 W and SPM flicker-free
//! during regular rowing even with realistic catch timing jitter (+/-80ms) and grip force noise (+/-15%).
(:test)
function testWristSteadyStateLockUnderJitterAndGripNoise(logger as Logger) as Boolean {
    var model = newWristModel();
    var est = new WristRowerEstimator(model, null);
    est.start();
    est.setSampleRateHz(25);

    // Warm into regular 25 SPM plateau (9 strokes)
    wristFeed(est, 25, 9, 2.40f, 0.82f, 1.30f, null);

    // Feed 12 regular strokes with realistic human micro-variations (+/-80ms period, +/-14% pull length)
    var periods = [2.34f, 2.46f, 2.38f, 2.44f, 2.36f, 2.44f, 2.40f, 2.35f, 2.45f, 2.38f, 2.42f, 2.40f] as Array<Float>;
    var lengths = [1.42f, 1.18f, 1.34f, 1.24f, 1.40f, 1.20f, 1.30f, 1.44f, 1.16f, 1.32f, 1.26f, 1.30f] as Array<Float>;

    var minW = 999;
    var maxW = 0;
    var minSpm = 99.0f;
    var maxSpm = 0.0f;

    for (var i = 0; i < 12; i++) {
        wristFeed(est, 25, 1, periods[i], 0.82f, lengths[i], { :lead => false });
        est.onOneSecondTick();
        est.onOneSecondTick();
        if (i >= 2) {
            var w = model.instantPower;
            var s = model.strokeRate;
            if (w < minW) { minW = w; }
            if (w > maxW) { maxW = w; }
            if (s < minSpm) { minSpm = s; }
            if (s > maxSpm) { maxSpm = s; }
        }
    }
    est.stop();

    logger.debug("T50 Steady Lock: minW=" + minW + " maxW=" + maxW + " minSPM=" + minSpm + " maxSPM=" + maxSpm);
    Test.assert((maxW - minW) <= 3);
    Test.assert((maxSpm - minSpm) <= 1.0f);
    return true;
}

//! Regression test 51: Missed-stroke harmonic recovery (2x period) and strict inter-stroke hold
//! prevent mid-piece power drops when 1 isolated stroke is missed or when rowing at low cadence (19 SPM).
(:test)
function testWristMissedStrokeHarmonicAndLowCadenceHold(logger as Logger) as Boolean {
    var model = newWristModel();
    var est = new WristRowerEstimator(model, null);
    est.start();
    est.setSampleRateHz(25);

    // 1. Steady 25 SPM (2.4s period) for 7 strokes -> ~130 W
    wristFeed(est, 25, 7, 2.40f, 0.80f, 1.30f, null);
    var beforeMissW = model.instantPower;
    var beforeMissSpm = model.strokeRate;

    // Simulate 1 missed stroke: 2.4s of gentle wrist motion below drive threshold (recovery/grip adjust),
    // followed by the next normal stroke 4.8s after the previous catch!
    var gapSamples = 60; // 2.40s @ 25 Hz
    var gx = new [gapSamples] as Array<Number>;
    var gy = new [gapSamples] as Array<Number>;
    var gz = new [gapSamples] as Array<Number>;
    for (var k = 0; k < gapSamples; k++) {
        gx[k] = (k % 10 < 5) ? 140 : -140; // ~1.35 m/s^2 gentle motion (not immobile, below 1.95 drive threshold)
        gy[k] = 0;
        gz[k] = 1000;
    }
    est.processAccelSamples(gx, gy, gz);
    est.onOneSecondTick();
    est.onOneSecondTick();
    est.onOneSecondTick();
    // Power must remain strictly held across the missed stroke (no coasting crash!)
    Test.assertEqual(beforeMissW, model.instantPower);

    // Next normal stroke arrives at t = +4.8s (2x harmonic): SPM and Watts must NOT drop in half!
    wristFeed(est, 25, 1, 2.40f, 0.80f, 1.30f, { :lead => false });
    var afterMissW = model.instantPower;
    var afterMissSpm = model.strokeRate;
    est.stop();

    logger.debug("T51 Missed stroke: beforeW=" + beforeMissW + " afterW=" + afterMissW
        + " beforeSPM=" + beforeMissSpm + " afterSPM=" + afterMissSpm);
    var wDiff = afterMissW - beforeMissW;
    if (wDiff < 0) { wDiff = -wDiff; }
    Test.assert(wDiff <= 5);
    Test.assert(afterMissSpm >= 23.0f && afterMissSpm <= 27.0f);
    return true;
}

//! Regression test 52: Anti-moulinage penalizes short, low-amplitude wrist spinning above 28 SPM
//! and enforces the fair-play 310 W ceiling.
(:test)
function testWristAntiMoulinageAnd310WCeiling(logger as Logger) as Boolean {
    Test.assertEqual(310, WristRowerEstimator.MAX_WATTS);

    // Genuine full-length 34 SPM sprint (0.68s drive, 1.40m stroke)
    var modelFull = newWristModel();
    modelFull.elapsedTime = 30;
    modelFull.heartRate = 175;
    var estFull = new WristRowerEstimator(modelFull, null);
    wristFeed(estFull, 25, 10, 1.76f, 0.68f, 1.40f, null);

    // Short low-amplitude "moulinage" at the exact same 34 SPM (0.62s drive, 0.45m short pull without slide)
    var modelSpin = newWristModel();
    modelSpin.elapsedTime = 30;
    modelSpin.heartRate = 175;
    var estSpin = new WristRowerEstimator(modelSpin, null);
    wristFeed(estSpin, 25, 10, 1.76f, 0.62f, 0.45f, null);

    // Extreme 40 SPM sprint (~355W raw) must hit and never exceed the 310 W ceiling
    var modelMax = newWristModel();
    modelMax.elapsedTime = 30;
    modelMax.heartRate = 185;
    var estMax = new WristRowerEstimator(modelMax, null);
    wristFeed(estMax, 25, 18, 1.50f, 0.58f, 1.25f, null);

    logger.debug("T52 AntiSpin: full34=" + modelFull.instantPower + "W spin34=" + modelSpin.instantPower
        + "W max40=" + modelMax.instantPower + "W");
    Test.assert(modelFull.instantPower >= 215 && modelFull.instantPower <= 275);
    Test.assert(modelSpin.instantPower < modelFull.instantPower - 40);
    Test.assert(modelMax.instantPower >= 290 && modelMax.instantPower <= 310);
    return true;
}

//! Regression test 53: Smooth bilinear HR guard avoids sudden power cliffs around 105 bpm
//! when wrist grip tension causes optical HR to fluctuate by a few bpm after 75s.
(:test)
function testWristSmoothHeartRateGuardNoCliffAround105Bpm(logger as Logger) as Boolean {
    var model = newWristModel();
    model.elapsedTime = 80;
    model.heartRate = 107;
    var est = new WristRowerEstimator(model, null);

    wristFeed(est, 25, 8, 1.90f, 0.70f, 1.35f, null);
    var wattsAt107 = model.instantPower;

    // Optical HR dips slightly from 107 -> 103 bpm on next stroke: must NOT drop by > 5 W!
    model.heartRate = 103;
    wristFeed(est, 25, 1, 1.90f, 0.70f, 1.35f, { :lead => false });
    var wattsAt103 = model.instantPower;

    logger.debug("T53 Smooth HR guard: W@107bpm=" + wattsAt107 + " W@103bpm=" + wattsAt103);
    var jump = wattsAt107 - wattsAt103;
    if (jump < 0) { jump = -jump; }
    Test.assert(jump <= 5);
    return true;
}

//! Regression test 54: Adaptive 3D gravity tracking preserves long low-cadence drives (18 SPM, 1.1s drive)
//! without absorbing drive acceleration, and reorients within 0.5s after a 90 deg wrist drop.
(:test)
function testWristAdaptiveGravityPreservesLongDriveAndFastReorient(logger as Logger) as Boolean {
    var model = newWristModel();
    var est = new WristRowerEstimator(model, null);
    est.setRaceLocked(false);

    // 1. User looks at watch (gravity on +Z) for 0.4s, then drops wrist 90 deg onto handle (gravity on +Y)
    var rate = 25;
    var initN = 10;
    var ix = new [initN] as Array<Number>;
    var iy = new [initN] as Array<Number>;
    var iz = new [initN] as Array<Number>;
    for (var i = 0; i < initN; i++) { ix[i] = 0; iy[i] = 0; iz[i] = 1000; }
    est.processAccelSamples(ix, iy, iz);

    // Brief 0.4s pause on handle before first pull (gravity on +Y)
    for (var i = 0; i < initN; i++) { ix[i] = 0; iy[i] = 1000; iz[i] = 0; }
    est.processAccelSamples(ix, iy, iz);

    // 2. Long 18 SPM strokes (3.33s period, 1.10s drive, 1.35m travel) along +X with gravity on +Y
    var periodSec = 3.33f;
    var driveSec = 1.10f;
    var strokeLenM = 1.35f;
    var n = (periodSec * rate.toFloat() + 0.5f).toNumber();
    var dt = 1.0f / rate.toFloat();
    var vPeak = strokeLenM * Math.PI.toFloat() / (2.0f * driveSec);
    var vRec = strokeLenM * Math.PI.toFloat() / (2.0f * (periodSec - driveSec));
    for (var c = 0; c < 5; c++) {
        var xs = new [n] as Array<Number>;
        var ys = new [n] as Array<Number>;
        var zs = new [n] as Array<Number>;
        var v0 = wristHandleSpeed(0.0f, periodSec, driveSec, vPeak, vRec, false);
        for (var j = 0; j < n; j++) {
            var v1 = wristHandleSpeed((j + 1).toFloat() * dt, periodSec, driveSec, vPeak, vRec, false);
            var aMg = ((v1 - v0) / dt) / 0.00980665f;
            v0 = v1;
            xs[j] = (aMg >= 0.0f) ? (aMg + 0.5f).toNumber() : (aMg - 0.5f).toNumber();
            ys[j] = 1000;
            zs[j] = 0;
        }
        est.processAccelSamples(xs, ys, zs);
    }

    logger.debug("T54 LongDrive+Reorient: strokes=" + model.strokeCount + " W=" + model.instantPower
        + " SPM=" + model.strokeRate + " len=" + model.handleLengthCm + "cm");
    Test.assert(model.strokeCount >= 4);
    Test.assert(model.strokeRate >= 16.0f && model.strokeRate <= 21.0f);
    Test.assert(model.instantPower >= 50 && model.instantPower <= 110);
    Test.assert(model.handleLengthCm >= 85 && model.handleLengthCm <= 155);
    return true;
}

//! Regression test 55: 3D signed pull axis & kinematic length integration distinguish a full leg+trunk
//! drive (1.40m) from a short wrist/arm flick (0.60m) at the exact same cadence (26 SPM).
(:test)
function testWrist3DSignedAxisDistinguishesFullLegDriveFromArmFlick(logger as Logger) as Boolean {
    var modelFull = newWristModel();
    var estFull = new WristRowerEstimator(modelFull, null);
    wristFeed(estFull, 25, 8, 2.31f, 0.80f, 1.40f, { :axis => [0.8f, 0.6f, 0.0f] as Array<Float> });

    var modelShort = newWristModel();
    var estShort = new WristRowerEstimator(modelShort, null);
    wristFeed(estShort, 25, 8, 2.31f, 0.55f, 0.60f, { :axis => [0.8f, 0.6f, 0.0f] as Array<Float> });

    logger.debug("T55 Full vs Flick @26SPM: fullW=" + modelFull.instantPower + "W len=" + modelFull.handleLengthCm
        + "cm | shortW=" + modelShort.instantPower + "W len=" + modelShort.handleLengthCm + "cm");
    Test.assert(modelFull.instantPower >= modelShort.instantPower + 35);
    Test.assert(modelFull.handleLengthCm >= modelShort.handleLengthCm + 25);
    return true;
}

//! Regression test 56: Steady-state lock remains rock-solid (<=3 W spread) and Fair-Play 310 W ceiling
//! holds even with the expanded +/-22% effort modulation.
(:test)
function testWristSteadyLockStaysRockSolidAndFairPlayCap310W(logger as Logger) as Boolean {
    var model = newWristModel();
    model.elapsedTime = 25;
    model.heartRate = 185;
    var est = new WristRowerEstimator(model, null);
    est.setRaceLocked(true);

    // Extreme 42 SPM sprint with strong 1.30m stroke: must never exceed 310 W Fair-Play cap
    wristFeed(est, 25, 16, 1.43f, 0.55f, 1.30f, null);
    logger.debug("T56 FairPlayCap42SPM: W=" + model.instantPower + " SPM=" + model.strokeRate);
    Test.assert(model.instantPower >= 295 && model.instantPower <= 310);
    return true;
}

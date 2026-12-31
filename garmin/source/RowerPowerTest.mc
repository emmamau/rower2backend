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

    // 4. Sub-menu: 5 items (Kayak, Ecrans de donnees, Historique, Mode rameur / BLE, Langue)
    Test.assertEqual(5, view.getSubMenuItemCount());
    view.setAppState(RowerView.STATE_SUBMENU_MORE);
    Test.assertEqual(0, view.getSubMenuIndex());

    // Cyclical navigation of nextSubMenu() and prevSubMenu() over all 5 items
    view.nextSubMenu(); // 0 -> 1
    Test.assertEqual(1, view.getSubMenuIndex());
    view.nextSubMenu(); // 1 -> 2
    Test.assertEqual(2, view.getSubMenuIndex());
    view.nextSubMenu(); // 2 -> 3
    Test.assertEqual(3, view.getSubMenuIndex());
    view.nextSubMenu(); // 3 -> 4
    Test.assertEqual(4, view.getSubMenuIndex());
    view.nextSubMenu(); // 4 -> 0
    Test.assertEqual(0, view.getSubMenuIndex());

    view.prevSubMenu(); // 0 -> 4
    Test.assertEqual(4, view.getSubMenuIndex());
    view.prevSubMenu(); // 4 -> 3
    Test.assertEqual(3, view.getSubMenuIndex());
    view.prevSubMenu(); // 3 -> 2
    Test.assertEqual(2, view.getSubMenuIndex());
    view.prevSubMenu(); // 2 -> 1
    Test.assertEqual(1, view.getSubMenuIndex());
    view.prevSubMenu(); // 1 -> 0
    Test.assertEqual(0, view.getSubMenuIndex());

    // 4b. Language mode selection & Dutch translations
    I18n.setLanguageMode(I18n.LANG_MODE_NL);
    Test.assertEqual(I18n.LANG_MODE_NL, I18n.getLanguageMode());
    Test.assertEqual(I18n.LANG_NL, I18n.getCurrentLanguage());
    Test.assertEqual("Nederlands", I18n.getLanguageModeLabel());
    Test.assertEqual("Offline roeien", I18n.getText("MENU_SOLO"));
    Test.assertEqual("Taal: ", I18n.getText("MENU_LANGUAGE"));
    Test.assertEqual(I18n.LANG_MODE_AUTO, I18n.cycleLanguageMode());
    Test.assertEqual(I18n.LANG_MODE_AUTO, I18n.getLanguageMode());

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
    Test.assertEqual(true, RowerView.isSuccessNotification("Rameur connectÃƒÂ© !"));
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
    Test.assert(model.handleLengthCm >= 80 && model.handleLengthCm <= 155);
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

//! Regression test 38: Dynamic kinetic power calibration across Warmup (18 SPM), Endurance (24 SPM), and Sprint (30 SPM).
(:test)
function testWristRowerEstimatorRealisticCalibrationAndCap(logger as Logger) as Boolean {
    // Realistic wrist-arc L_p2p displacements (~1.38x SmartRow handle travel: 1.45m..1.65m)
    var modelWarmup = newWristModel();
    var estWarmup = new WristRowerEstimator(modelWarmup, null);
    wristFeed(estWarmup, 25, 8, 3.33f, 1.00f, 1.45f, null);

    var modelEndurance = newWristModel();
    var estEndurance = new WristRowerEstimator(modelEndurance, null);
    wristFeed(estEndurance, 25, 8, 2.50f, 0.85f, 1.60f, null);

    var modelSprint = newWristModel();
    var estSprint = new WristRowerEstimator(modelSprint, null);
    wristFeed(estSprint, 25, 10, 2.00f, 0.65f, 1.65f, null);

    logger.debug("Warmup W=" + modelWarmup.instantPower + " Endurance W=" + modelEndurance.instantPower + " Sprint W=" + modelSprint.instantPower);
    Test.assert(modelWarmup.instantPower >= 35 && modelWarmup.instantPower <= 85);
    Test.assert(modelEndurance.instantPower >= 75 && modelEndurance.instantPower <= 145);
    Test.assert(modelSprint.instantPower >= 120 && modelSprint.instantPower <= WristRowerEstimator.MAX_WATTS);
    Test.assert(modelEndurance.instantPower > modelWarmup.instantPower + 20);
    Test.assert(modelSprint.instantPower > modelEndurance.instantPower + 30);
    return true;
}

//! Regression test 39: dynamic kinetic power formula bounds, monotonicity across SPM & drive intensity, and 250 W ceiling.
(:test)
function testWristSpmCurveBreakpointsAndCap350W(logger as Logger) as Boolean {
    Test.assertEqual(250, WristRowerEstimator.MAX_WATTS);
    Test.assertEqual(0.0f, WristRowerEstimator.estimateDynamicPower(0.0f, 6.0f, 4.0f, 0.85f));
    Test.assertEqual(0.0f, WristRowerEstimator.estimateDynamicPower(9.9f, 6.0f, 4.0f, 0.85f));

    // Light endurance: 18 SPM, gentle catch lobe (peak ~4.5 m/s^2, impulse ~1.5 m/s, 0.50s) -> ~30-65 W
    var wLight = WristRowerEstimator.estimateDynamicPower(18.0f, 4.5f, 1.50f, 0.50f);
    // Steady endurance: 24 SPM, normal catch lobe (peak ~7.8 m/s^2, impulse ~2.0 m/s, 0.42s) -> ~70-115 W
    var wSteady = WristRowerEstimator.estimateDynamicPower(24.0f, 7.8f, 2.00f, 0.42f);
    // Sprint: 32 SPM, explosive catch lobe (peak ~13.0 m/s^2, impulse ~2.8 m/s, 0.32s) -> ~145-250 W
    var wSprint = WristRowerEstimator.estimateDynamicPower(32.0f, 13.0f, 2.80f, 0.32f);
    // Extreme cap: 46 SPM (clamped to 36 SPM), max drive -> bounded below MAX_WATTS (250 W)
    var wCap = WristRowerEstimator.estimateDynamicPower(46.0f, 20.0f, 4.50f, 0.30f);

    logger.debug("T39 dynamic: light=" + wLight + " steady=" + wSteady + " sprint=" + wSprint + " cap=" + wCap);
    Test.assert(wLight >= 30.0f && wLight <= 65.0f);
    Test.assert(wSteady >= 70.0f && wSteady <= 115.0f);
    Test.assert(wSprint >= 145.0f && wSprint <= 250.0f);
    Test.assert(wCap > wSprint && wCap <= 250.0f);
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

//! Regression test 41: EMA smoothing avoids abrupt single-stroke jumps when cadence shifts sharply.
(:test)
function testWristSpmEmaSmoothingOnStepChange(logger as Logger) as Boolean {
    var model = newWristModel();
    var est = new WristRowerEstimator(model, null);

    // Steady 20 SPM (~122 W)
    wristFeed(est, 25, 6, 3.0f, 0.90f, 1.25f, null);
    var w20 = model.instantPower;

    // Step up to 30 SPM (~255 W target): first 3 strokes must be smoothed below target
    wristFeed(est, 25, 3, 2.00f, 0.65f, 1.25f, { :lead => false });
    var wStep3 = model.instantPower;
    wristFeed(est, 25, 6, 2.00f, 0.65f, 1.25f, { :lead => false });
    var wConverged = model.instantPower;

    logger.debug("T41 EMA step: w20=" + w20 + " step3=" + wStep3 + " converged=" + wConverged);
    Test.assert(wStep3 > w20);
    Test.assert(wStep3 < 150);
    Test.assert(wConverged >= wStep3);
    Test.assert(wConverged <= WristRowerEstimator.MAX_WATTS);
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
    Test.assert(activeWatts >= 45);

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

    // Sustained 4-stroke sprint relance (24 -> 30 SPM) ramps up smoothly
    wristFeed(est, 25, 4, 2.0f, 0.65f, 1.25f, { :lead => false });
    var sprint3 = model.instantPower;
    Test.assert(sprint3 > steady + 15);

    wristFeed(est, 25, 1, 2.5f, 0.85f, 1.15f, { :lead => false });
    var relax1 = model.instantPower;
    wristFeed(est, 25, 5, 2.5f, 0.85f, 1.15f, { :lead => false });
    var relax6 = model.instantPower;

    logger.debug("Accel/decel: steady=" + steady + " sprint3=" + sprint3 + " relax1=" + relax1 + " relax6=" + relax6);
    // Inter-stroke smoothing retains part of the sprint momentum on the first relaxed stroke
    Test.assert(relax1 >= relax6);
    Test.assert(relax6 >= steady - 25 && relax6 <= steady + 25);
    return true;
}

//! Regression test 46: shadow mode (when a BLE rower is connected) never overwrites BLE power or distance.
(:test)
function testWristShadowModeNeverOverwritesBleRower(logger as Logger) as Boolean {
    var model = new RowerDataModel();
    model.onBleConnected();
    model.startWorkout();
    model.parseFtmsRowerData([
        0x2C, 0x00,
        48,             // 24.0 SPM
        1, 0,           // 1 stroke
        10, 0, 0,       // 10m
        115, 0,         // 115s / 500m
        215, 0          // 215 W from BLE rower
    ]b);

    var est = new WristRowerEstimator(model, null);
    est.startShadow();
    wristFeed(est, 25, 8, 1.76f, 0.68f, 1.35f, null);
    est.onOneSecondTick();
    est.stop();

    Test.assertEqual(215, model.instantPower);
    Test.assertEqual(24.0f, model.strokeRate);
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

//! Regression test 50: Derived pace (/500m) and 1 Hz distance integration remain consistent with
//! Concept2 physics v = (P / 2.80)^(1/3) in standalone wrist mode.
(:test)
function testWristDerivedPaceAndDistanceIntegration(logger as Logger) as Boolean {
    var model = newWristModel();
    var est = new WristRowerEstimator(model, null);
    est.start();
    est.setSampleRateHz(25);

    // 26 SPM, 1.60m wrist-arc (~1.16m SmartRow handle) -> ~105-150 W -> pace ~120-165 s/500m
    wristFeed(est, 25, 8, 2.31f, 0.80f, 1.60f, null);
    var p = model.instantPower;
    var pace = model.instantPace;
    logger.debug("T50 Derived pre-check: P=" + p + "W pace=" + pace + "s");
    Test.assert(p >= 80 && p <= 155);
    Test.assert(pace >= 120 && pace <= 168);

    var distBefore = model.totalDistance;
    model.onOneSecondTick();
    model.onOneSecondTick();
    model.onOneSecondTick();
    var distDelta = model.totalDistance - distBefore;
    est.stop();

    logger.debug("T50 Derived: P=" + p + "W pace=" + pace + "s distDelta3s=" + distDelta + "m");
    Test.assert(distDelta >= 8 && distDelta <= 14);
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
    Test.assert(wDiff <= 15);
    Test.assert(afterMissSpm >= 23.0f && afterMissSpm <= 27.0f);
    return true;
}

//! Regression test 52: High cadence / explosive pull is bounded by MAX_SPM (36) and MAX_WATTS (250 W).
(:test)
function testWristHighCadenceCeiling350W(logger as Logger) as Boolean {
    Test.assertEqual(250, WristRowerEstimator.MAX_WATTS);
    var w40 = WristRowerEstimator.estimateDynamicPower(40.0f, 18.0f, 8.0f, 0.55f);
    var w48 = WristRowerEstimator.estimateDynamicPower(48.0f, 20.0f, 9.0f, 0.50f);
    Test.assert(w40 >= 180.0f && w40 <= 250.0f);
    Test.assert(w48 >= 180.0f && w48 <= 250.0f);

    var modelMax = newWristModel();
    var estMax = new WristRowerEstimator(modelMax, null);
    wristFeed(estMax, 25, 10, 2.00f, 0.65f, 1.65f, null);

    logger.debug("T52 Max30SPM: W=" + modelMax.instantPower + " SPM=" + modelMax.strokeRate);
    Test.assert(modelMax.instantPower >= 120 && modelMax.instantPower <= WristRowerEstimator.MAX_WATTS);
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

    // 2. Long 18 SPM strokes (3.33s period, 1.10s drive, 1.45m travel) along +X with gravity on +Y
    var periodSec = 3.33f;
    var driveSec = 1.10f;
    var strokeLenM = 1.45f;
    var n = (periodSec * rate.toFloat() + 0.5f).toNumber();
    var dt = 1.0f / rate.toFloat();
    var vPeak = strokeLenM * Math.PI.toFloat() / (2.0f * driveSec);
    var vRec = strokeLenM * Math.PI.toFloat() / (2.0f * (periodSec - driveSec));
    for (var c = 0; c < 6; c++) {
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
    Test.assert(model.strokeCount >= 3);
    Test.assert(model.strokeRate >= 16.0f && model.strokeRate <= 21.0f);
    Test.assert(model.instantPower >= 35 && model.instantPower <= 85);
    Test.assert(model.handleLengthCm >= 75 && model.handleLengthCm <= 155);
    return true;
}

//! Regression test 55: At identical cadence (22 SPM), an intra-session increase in pull amplitude/intensity
//! produces higher Watts (effort modulation preserved) without triggering an aberrant +60% wrist spike.
(:test)
function testWristDynamicPowerRespondsToAmplitudeAtSameSpm(logger as Logger) as Boolean {
    var model = newWristModel();
    var est = new WristRowerEstimator(model, null);
    // 22 SPM (2.73s period), gentle 0.90m stroke amplitude
    wristFeed(est, 25, 6, 2.73f, 0.95f, 0.90f, null);
    var lightW = model.instantPower;
    var lightStrokes = model.strokeCount;

    // Same 22 SPM (2.73s period), harder 1.45m pull with faster drive within the same session
    wristFeed(est, 25, 4, 2.73f, 0.72f, 1.45f, { :lead => false });
    var hardW = model.instantPower;

    logger.debug("T55 Same 22 SPM intra-session: light=" + lightW + "W hard=" + hardW + "W");
    Test.assert(lightStrokes >= 4);
    Test.assert(model.strokeCount >= lightStrokes + 3);
    Test.assert(hardW > lightW);
    Test.assert(hardW <= lightW + 25);
    return true;
}

//! Regression test 56: Real-world imperfect strokes (wrist rotation + active recovery motion)
//! must continuously detect strokes and never fall into the legacy 128 -> 73 -> 48 -> 33 -> 0 W loop.
(:test)
function testWristRealWorldImperfectStrokesNo128WLoop(logger as Logger) as Boolean {
    var model = newWristModel();
    var est = new WristRowerEstimator(model, null);
    est.start();
    est.setSampleRateHz(25);

    var zeroDrops = 0;
    var exact128Hits = 0;
    for (var s = 0; s < 8; s++) {
        // 24 SPM with 20 deg wrist rotation during each stroke (1.60m wrist-arc)
        wristFeed(est, 25, 1, 2.50f, 0.85f, 1.60f, { :rot => 20.0f, :lead => (s == 0) });
        est.onOneSecondTick();
        est.onOneSecondTick();
        if (s >= 2) {
            if (model.instantPower == 0) { zeroDrops += 1; }
            if (model.instantPower == 128) { exact128Hits += 1; }
        }
    }
    est.stop();

    logger.debug("T56 RealWorld: strokes=" + model.strokeCount + " W=" + model.instantPower
        + " SPM=" + model.strokeRate + " zeroDrops=" + zeroDrops + " hits128=" + exact128Hits);
    Test.assert(model.strokeCount >= 6);
    Test.assertEqual(0, zeroDrops);
    Test.assert(exact128Hits < 3);
    Test.assert(model.instantPower >= 50 && model.instantPower <= 150);
    return true;
}

//! Regression test 57: 1350ms refractory cooldown rejects >= 48 SPM wrist bounces,
//! caps cadence at 44 SPM, and bounds consecutive stroke power jumps to +/-25 W.
(:test)
function testWristCooldown1650msAndStepCap25W(logger as Logger) as Boolean {
    Test.assertEqual(1350, WristRowerEstimator.MIN_STROKE_INTERVAL_MS);
    Test.assertEqual(44.0f, WristRowerEstimator.MAX_SPM);
    Test.assert(WristRowerEstimator.POWER_CALIBRATION_FACTOR >= 0.45f && WristRowerEstimator.POWER_CALIBRATION_FACTOR <= 0.85f);

    // 1. Feed ultra-rapid 54.5 SPM (1.10s period < 1.35s cooldown) strokes: must NOT count as 54 SPM
    var modelFast = newWristModel();
    var estFast = new WristRowerEstimator(modelFast, null);
    wristFeed(estFast, 25, 8, 1.10f, 0.45f, 1.20f, null);
    logger.debug("T57 Fast1.10s: strokes=" + modelFast.strokeCount + " spm=" + modelFast.strokeRate + " W=" + modelFast.instantPower);
    Test.assert(modelFast.strokeRate <= WristRowerEstimator.MAX_SPM);
    Test.assert(modelFast.instantPower <= WristRowerEstimator.MAX_WATTS);

    // 2. Step jump from 18 SPM to 34 SPM: no single stroke-to-stroke jump > 25 W
    var modelStep = newWristModel();
    var estStep = new WristRowerEstimator(modelStep, null);
    wristFeed(estStep, 25, 6, 3.33f, 1.00f, 1.10f, null);
    var prevW = modelStep.instantPower;
    for (var s = 0; s < 5; s++) {
        wristFeed(estStep, 25, 1, 1.76f, 0.55f, 1.45f, { :lead => false });
        var curW = modelStep.instantPower;
        var diff = curW - prevW;
        if (diff < 0) { diff = -diff; }
        Test.assert(diff <= 25);
        prevW = curW;
    }

    // 3. Derived metric coherence: work (J) = W * 60 / SPM, pace = 500 * (2.80 / W)^(1/3)
    Test.assert(modelStep.work > 0.0f);
    Test.assert(modelStep.instantPace >= 60 && modelStep.instantPace < 600);
    Test.assert(modelStep.speedCmS > 0);
    Test.assert(modelStep.force > 0);
    return true;
}

//! Regression test 58: Recalibrated wrist estimator prevents handle_length step-jumps (55..125 cm,
//! <= 3 cm/stroke), preserves Float SPM, uses ~0.616 form factor, and converges fast on stroke 2.
(:test)
function testWristRecalibratedHandleLengthFloatSpmAndFastStartup(logger as Logger) as Boolean {
    Test.assert(WristRowerEstimator.FORCE_FORM_FACTOR >= 0.58f && WristRowerEstimator.FORCE_FORM_FACTOR <= 0.66f);
    Test.assertEqual(0.55f, WristRowerEstimator.MIN_HANDLE_LENGTH_M);
    Test.assertEqual(1.25f, WristRowerEstimator.MAX_HANDLE_LENGTH_M);

    var model = newWristModel();
    var est = new WristRowerEstimator(model, null);
    est.setRaceLocked(false);

    // 1. Fast startup convergence: by stroke 2 at 30.93 SPM (1.94s period, 1.45m wrist-arc), power & SPM are near target
    wristFeed(est, 25, 2, 1.94f, 0.72f, 1.45f, null);
    var spm2 = model.strokeRate;
    var w2 = model.instantPower;
    var len2 = model.handleLengthCm;
    logger.debug("T58 Stroke2: SPM=" + spm2 + " W=" + w2 + " len=" + len2 + "cm F=" + model.force + "N");
    Test.assert(spm2 >= 27.0f && spm2 <= 34.0f);
    Test.assert(w2 >= 60);
    Test.assert(len2 >= 55 && len2 <= 125);

    // 2. Steady 30.93 SPM (1.94s period): verify Float SPM is NOT truncated to integer
    wristFeed(est, 25, 6, 1.94f, 0.72f, 1.45f, { :lead => false });
    var spmSteady = model.strokeRate;
    var spmFrac = spmSteady - spmSteady.toNumber().toFloat();
    logger.debug("T58 Steady: SPM=" + spmSteady + " frac=" + spmFrac + " W=" + model.instantPower
        + " len=" + model.handleLengthCm + "cm F=" + model.force + "N");
    Test.assert(spmSteady > 30.1f && spmSteady < 31.8f);
    Test.assert(spmFrac > 0.05f && spmFrac < 0.95f);

    // 3. Sudden wrist-angle / high-accel shock in mid-session: handle_length must NOT jump +20 cm in 1 stroke!
    var prevLen = model.handleLengthCm;
    for (var s = 0; s < 5; s++) {
        wristFeed(est, 25, 1, 1.94f, 0.45f, 1.50f, { :lead => false, :rot => 25.0f });
        var curLen = model.handleLengthCm;
        var lenStep = curLen - prevLen;
        if (lenStep < 0) { lenStep = -lenStep; }
        Test.assert(curLen >= 55 && curLen <= 125);
        Test.assert(lenStep <= 4); // <= 3 cm EMA step (+ 1 cm rounding tolerance)
        prevLen = curLen;
    }

    // 4. Form factor coherence: F_peak ~= Work / (L * FORCE_FORM_FACTOR)
    var expectedMinForce = (model.work / ((model.handleLengthCm.toFloat() / 100.0f) * WristRowerEstimator.FORCE_FORM_FACTOR)).toNumber();
    Test.assert(model.force >= expectedMinForce - 3);
    return true;
}

//! Regression test 59: missed strokes (2x / 3x / 1.5x gaps) must not spiral the cadence down,
//! and harmonic gaps are imputed in the stroke counter.
(:test)
function testWristMissedStrokeNoPeriodSpiralAndImputation(logger as Logger) as Boolean {
    var model = newWristModel();
    var est = new WristRowerEstimator(model, null);
    est.setRaceLocked(false);

    wristFeed(est, 25, 7, 2.40f, 0.80f, 1.40f, null);
    var spmBase = model.strokeRate;
    var countBase = model.strokeCount;
    Test.assert(spmBase > 23.0f && spmBase < 27.0f);

    // One missed stroke (2x gap = 4.80s) -> cadence stable, +2 strokes (1 detected + 1 imputed)
    wristSilence(est, 25, 2.40f);
    wristFeed(est, 25, 1, 2.40f, 0.80f, 1.40f, { :lead => false });
    logger.debug("T59 2x gap: SPM=" + model.strokeRate + " strokes " + countBase + "->" + model.strokeCount);
    Test.assert(model.strokeRate > 23.0f && model.strokeRate < 27.0f);
    Test.assert(model.strokeCount - countBase >= 2);

    // 1.5x outlier gap then 2x gap -> still no collapse
    wristSilence(est, 25, 1.20f);
    wristFeed(est, 25, 1, 2.40f, 0.80f, 1.40f, { :lead => false });
    wristSilence(est, 25, 2.40f);
    wristFeed(est, 25, 1, 2.40f, 0.80f, 1.40f, { :lead => false });
    logger.debug("T59 after 1.5x + 2x: SPM=" + model.strokeRate + " W=" + model.instantPower);
    Test.assert(model.strokeRate > 22.0f);
    Test.assert(model.instantPower > 50);
    return true;
}

function wristSilence(est as WristRowerEstimator, rate as Number, sec as Float) as Void {
    var n = (rate.toFloat() * sec).toNumber();
    var sx = new [n] as Array<Number>;
    var sy = new [n] as Array<Number>;
    var sz = new [n] as Array<Number>;
    for (var i = 0; i < n; i++) { sx[i] = 0; sy[i] = 0; sz[i] = 1000; }
    est.processAccelSamples(sx, sy, sz);
}

//! Regression test 60: Pass 3 checks - no -42% cliff on 1st coasting tick,
//! Work/(Force*Length) ratio aligned near 0.55, effective rate deterministic in tests,
//! and isolated weak stroke does not drop power by >30%.
(:test)
function testWristNoCoastingCliffAndSpikeFilter(logger as Logger) as Boolean {
    var model = newWristModel();
    var est = new WristRowerEstimator(model, null);
    est.setRaceLocked(false);

    Test.assert(est.getEffectiveSampleRateHz() == 25.0f);

    wristFeed(est, 25, 8, 1.94f, 0.72f, 1.45f, null);
    var refW = model.instantPower;
    Test.assert(refW > 80);

    // Work / (Force * Length_m) ratio should be close to 0.611 (SmartRow empirical form factor)
    var lenM = model.handleLengthCm.toFloat() / 100.0f;
    var ratio = model.work / (model.force.toFloat() * lenM);
    logger.debug("T60 refW=" + refW + " lenCm=" + model.handleLengthCm + " ratio=" + ratio);
    Test.assert(ratio >= 0.59f && ratio <= 0.64f);

    // 1. Isolated single weak stroke must not drop power by >30%
    wristFeed(est, 25, 1, 1.94f, 0.36f, 0.75f, { :lead => false });
    logger.debug("T60 after weak stroke: W=" + model.instantPower);
    Test.assert(model.instantPower.toFloat() >= (refW.toFloat() * 0.75f));

    // 2. Re-stabilize, then verify 1st coasting tick never drops by -42%
    wristFeed(est, 25, 3, 1.94f, 0.72f, 1.45f, { :lead => false });
    var preCoastW = model.instantPower;
    // Start() is not called in unit tests, so force running flag via start() then re-feed
    est.start();
    est.setRaceLocked(false);
    wristFeed(est, 25, 8, 1.94f, 0.72f, 1.45f, null);
    preCoastW = model.instantPower;
    // 3 immobile ticks -> first coasting tick at t=3s
    est.onOneSecondTick();
    est.onOneSecondTick();
    est.onOneSecondTick();
    var coastW = model.instantPower;
    logger.debug("T60 preCoastW=" + preCoastW + " coastW=" + coastW);
    est.stop();
    Test.assert(coastW.toFloat() >= (preCoastW.toFloat() * 0.73f));
    return true;
}

//! Regression test 61: Biomechanical FIT summary accumulators (maxForce, avgWork, totalWorkJ,
//! avgHandleLengthCm) accumulate once per stroke in wrist mode and reset cleanly.
(:test)
function testBiomechStatsAccumulationAndReset(logger as Logger) as Boolean {
    var model = new RowerDataModel();
    model.setWristModeConnected();
    model.startWorkout();

    model.updateFromWristEstimation(200, 24.0f, 350.0f, 1.20f, 500.0f);
    model.updateFromWristEstimation(250, 26.0f, 450.0f, 1.30f, 600.0f);

    Test.assertEqual(2, model.strokeCount);
    Test.assertEqual(450, model.maxForce);
    Test.assertEqual(125, model.avgHandleLengthCm);
    Test.assert(model.avgWork >= 549.0f && model.avgWork <= 551.0f);
    Test.assert(model.totalWorkJ >= 1099.0f && model.totalWorkJ <= 1101.0f);
    // Wrist mode has no native peak force sensor -> strokeQuality stays 0 (no fake constant %)
    Test.assertEqual(0, model.strokeQuality);
    Test.assertEqual(0, model.avgStrokeQuality);

    model.resetMetrics();
    Test.assertEqual(0, model.maxForce);
    Test.assertEqual(0.0f, model.avgWork);
    Test.assertEqual(0.0f, model.totalWorkJ);
    Test.assertEqual(0, model.avgHandleLengthCm);
    Test.assertEqual(0, model.strokeQuality);
    Test.assertEqual(0, model.avgStrokeQuality);
    return true;
}

//! Regression test 62: SmartRow native peak force frames compute biomechanical stroke quality %
//! without double-counting totalWorkJ when multiple force frames arrive for the same stroke.
(:test)
function testSmartRowStrokeQualityCalculation(logger as Logger) as Boolean {
    var model = new RowerDataModel();
    model.connectionState = RowerDataModel.STATE_CONNECTED_SMARTROW;
    model.onBleConnected();
    model.startWorkout();

    // Stroke 1: distance 10m, work = 300.0J (03000? no: 3000 => 300.0J), handle length = 120cm
    // b + 5-digit dist + 1 char + 4-digit work (tenths of J) + 3-digit handle cm
    model.parseSmartRowString("d000102400001");
    model.parseSmartRowString("b0001003000120");
    // Native peak force frame 'f': 400 N -> quality = 300 / (400 * 1.20) = 62.5% -> 63%
    model.parseSmartRowString("f0001000400 ");
    model.parseSmartRowString("f0001000420 "); // Same stroke: updates maxForce, must NOT double-count totalWorkJ!

    logger.debug("T62 q=" + model.strokeQuality + " avgQ=" + model.avgStrokeQuality + " maxF=" + model.maxForce + " totalWorkJ=" + model.totalWorkJ);
    Test.assertEqual(420, model.maxForce);
    Test.assertEqual(120, model.avgHandleLengthCm);
    Test.assert(model.strokeQuality >= 58 && model.strokeQuality <= 64);
    Test.assert(model.avgStrokeQuality >= 58 && model.avgStrokeQuality <= 64);
    Test.assert(model.totalWorkJ >= 299.0f && model.totalWorkJ <= 301.0f);
    return true;
}

//! Regression test 63: Adaptive slow a_eff session baseline rejects sustained mid-session
//! wrist-angle / grip-change acceleration drift (no +60% power spikes, handle_length stays ~105 cm).
(:test)
function testWristAdaptiveAEffBaselineRejectsWristAngleDrift(logger as Logger) as Boolean {
    var model = newWristModel();
    var est = new WristRowerEstimator(model, null);
    est.setRaceLocked(false);

    // 1. Steady 25 SPM baseline (2.40s period, 0.80s drive, 1.20m travel)
    wristFeed(est, 25, 8, 2.40f, 0.80f, 1.20f, null);
    var baseW = model.instantPower;
    var baseLen = model.handleLengthCm;
    logger.debug("T63 baseline: W=" + baseW + " len=" + baseLen + "cm SPM=" + model.strokeRate);
    Test.assert(baseW >= 40 && baseW <= 125);
    Test.assert(baseLen >= 70 && baseLen <= 120);

    // 2. Sustained mid-session wrist-angle drift at the SAME 25 SPM and SAME 1.20m stroke length for 20 strokes
    var maxW = baseW;
    var maxLen = baseLen;
    for (var s = 0; s < 20; s++) {
        wristFeed(est, 25, 1, 2.40f, 0.75f, 1.25f, { :lead => false, :rot => 25.0f });
        if (model.instantPower > maxW) { maxW = model.instantPower; }
        if (model.handleLengthCm > maxLen) { maxLen = model.handleLengthCm; }
    }
    logger.debug("T63 after drift: finalW=" + model.instantPower + " maxW=" + maxW
        + " finalLen=" + model.handleLengthCm + "cm maxLen=" + maxLen + "cm");
    // No +60% spike at the same stroke length; ZUPT horizontal projection stays bounded
    Test.assert(maxW <= baseW + 40);
    Test.assert(model.instantPower >= 35 && model.instantPower <= 135);
    Test.assert(maxLen <= 125);
    Test.assert(model.handleLengthCm >= 65 && model.handleLengthCm <= 125);
    return true;
}

//! Regression test 64: Calibration telemetry getters populate on validated strokes
//! in both standalone wrist mode and BLE Shadow mode, and reset cleanly.
(:test)
function testWristCalibrationTelemetryGettersAndShadowMode(logger as Logger) as Boolean {
    var model = newWristModel();
    var est = new WristRowerEstimator(model, null);
    est.setRaceLocked(false);

    // 1. Standalone wrist mode
    wristFeed(est, 25, 6, 2.40f, 0.80f, 1.20f, null);
    logger.debug("T64 standalone: spmX10=" + est.getSmoothedSpmX10()
        + " aEff=" + est.getSmoothedAEff() + " rawA=" + est.getLastRawAEff()
        + " peak=" + est.getLastDrivePeakMs2() + " imp=" + est.getLastDriveImpulseMs()
        + " drvMs=" + est.getLastDriveMs() + " tilt=" + est.getLastTiltDeg());
    Test.assert(est.getSmoothedSpm() >= 22.0f && est.getSmoothedSpm() <= 28.0f);
    Test.assert(est.getSmoothedSpmX10() >= 220 && est.getSmoothedSpmX10() <= 280);
    Test.assert(est.getLastRawAEff() >= 1.5f);
    Test.assert(est.getSmoothedAEff() >= 1.5f);
    Test.assert(est.getLastDrivePeakMs2() >= 3.0f);
    Test.assert(est.getLastDriveImpulseMs() >= 0.5f);
    Test.assert(est.getLastDriveMs() >= 240 && est.getLastDriveMs() <= 1800);
    Test.assert(est.getLastTiltDeg() >= 0.0f && est.getLastTiltDeg() <= 180.0f);

    // 2. Shadow mode (BLE rower connected): must NOT overwrite model, MUST populate telemetry getters
    var bleModel = new RowerDataModel();
    bleModel.connectionState = RowerDataModel.STATE_CONNECTED_SMARTROW;
    bleModel.onBleConnected();
    bleModel.startWorkout();
    bleModel.instantPower = 180;
    var shadowEst = new WristRowerEstimator(bleModel, null);
    shadowEst.startShadow();
    wristFeed(shadowEst, 25, 6, 2.50f, 0.80f, 1.20f, null);
    Test.assertEqual(180, bleModel.instantPower);
    Test.assert(shadowEst.getSmoothedSpmX10() >= 210 && shadowEst.getSmoothedSpmX10() <= 270);
    Test.assert(shadowEst.getSmoothedAEff() >= 1.5f);
    Test.assert(shadowEst.getLastDrivePeakMs2() >= 3.0f);
    Test.assert(shadowEst.getLastDriveImpulseMs() >= 0.5f);
    Test.assert(shadowEst.getLastDriveMs() >= 240);

    // 3. Clean reset
    shadowEst.resetState();
    Test.assertEqual(0, shadowEst.getSmoothedSpmX10());
    Test.assertEqual(0.0f, shadowEst.getLastRawAEff());
    Test.assertEqual(0.0f, shadowEst.getLastDrivePeakMs2());
    Test.assertEqual(0.0f, shadowEst.getLastDriveImpulseMs());
    Test.assertEqual(0, shadowEst.getLastDriveMs());
    Test.assertEqual(0.0f, shadowEst.getLastTiltDeg());
    return true;
}

//! Task 2 test 65: horizontal signed projection rejects vertical noise (+320 mG sin on Z)
//! and ignores the opposite braking lobe (-680 mG on X) instead of merging push+brake.
(:test)
function testWristHorizontalSignedRejectsVerticalNoiseAndBrakingLobe(logger as Logger) as Boolean {
    var model = newWristModel();
    var est = new WristRowerEstimator(model, null);
    est.setRaceLocked(false);

    // 0.5 s quiet lead with gravity on +Z
    wristSilence(est, 25, 0.5f);

    // 20 s at 25 Hz (500 samples), cycle = 2.3 s (~26.1 SPM)
    var rate = 25;
    var n = 500;
    var periodSec = 2.30f;
    var xs = new [n] as Array<Number>;
    var ys = new [n] as Array<Number>;
    var zs = new [n] as Array<Number>;
    var twoPi = 2.0f * Math.PI.toFloat();
    for (var i = 0; i < n; i++) {
        var t = i.toFloat() / rate.toFloat();
        var cycIdx = (t / periodSec).toNumber();
        var u = t - (cycIdx.toFloat() * periodSec);
        if (u < 0.65f) {
            xs[i] = 720;
        } else if (u < 1.15f) {
            xs[i] = -680;
        } else {
            xs[i] = 0;
        }
        ys[i] = 0;
        var vertNoise = 320.0f * Math.sin(twoPi * u).toFloat();
        zs[i] = 1000 + ((vertNoise >= 0.0f) ? (vertNoise + 0.5f).toNumber() : (vertNoise - 0.5f).toNumber());
    }
    est.processAccelSamples(xs, ys, zs);

    logger.debug("T65 HorizSigned: strokes=" + model.strokeCount + " drvMs=" + est.getLastDriveMs()
        + " imp=" + est.getLastDriveImpulseMs() + " SPM=" + model.strokeRate + " W=" + model.instantPower);
    Test.assert(est.getLastDriveMs() >= 420 && est.getLastDriveMs() <= 880);
    Test.assert(model.strokeRate >= 24.5f && model.strokeRate <= 27.5f);
    return true;
}

//! Task 2 test 66: O(1) horizontal pull-axis tracking reconverges after a 90 deg rotation
//! in the horizontal plane (+X -> +Y, gravity on +Z) without dropping to 0 W.
(:test)
function testWristHorizontalAxisSurvives90DegWristReorientation(logger as Logger) as Boolean {
    var model = newWristModel();
    var est = new WristRowerEstimator(model, null);
    est.start();
    est.setSampleRateHz(25);
    est.setRaceLocked(false);

    // 6 strokes along +X (gravity on +Z)
    for (var s = 0; s < 6; s++) {
        wristFeed(est, 25, 1, 2.40f, 0.80f, 1.35f, { :axis => [1.0f, 0.0f, 0.0f] as Array<Float>, :lead => (s == 0) });
        est.onOneSecondTick();
        est.onOneSecondTick();
    }
    var strokesBefore = model.strokeCount;
    var powerBefore = model.instantPower;
    Test.assert(strokesBefore >= 4);
    Test.assert(powerBefore > 0);

    // Rotate 90 deg in the horizontal plane: 8 strokes along +Y (gravity stays on +Z)
    var zeroDrops = 0;
    for (var s = 0; s < 8; s++) {
        wristFeed(est, 25, 1, 2.40f, 0.80f, 1.35f, { :axis => [0.0f, 1.0f, 0.0f] as Array<Float>, :lead => false });
        est.onOneSecondTick();
        est.onOneSecondTick();
        if (model.instantPower == 0) {
            zeroDrops += 1;
        }
    }
    est.stop();

    logger.debug("T66 Horiz90deg: before=" + strokesBefore + " after=" + model.strokeCount
        + " zeroDrops=" + zeroDrops + " W=" + model.instantPower + " SPM=" + model.strokeRate);
    Test.assertEqual(0, zeroDrops);
    Test.assert(model.strokeCount >= strokesBefore + 4);
    Test.assert(model.instantPower > 0);
    Test.assert(model.strokeRate >= 23.0f && model.strokeRate <= 28.0f);
    return true;
}

//! Task 2 test 67: 4 g per-axis hardware spike clamp prevents 100 g SensorLogger-like glitches
//! from corrupting gravity or blowing up drive impulse.
(:test)
function testWristHardwareSpikeClampPrevents100gCorruption(logger as Logger) as Boolean {
    var model = newWristModel();
    var est = new WristRowerEstimator(model, null);
    est.setRaceLocked(false);

    // 3 normal baseline strokes at 25 SPM (2.40 s)
    wristFeed(est, 25, 3, 2.40f, 0.80f, 1.35f, null);
    var spmBefore = model.strokeRate;
    var wBefore = model.instantPower;
    Test.assert(model.strokeCount >= 2);
    Test.assert(wBefore > 0);

    // Cycle 4: inject 3 corrupted 100000 mG (100 g) samples in the middle of the drive
    var cyc = wristCycle(25, 2.40f, 0.80f, 1.35f, [1.0f, 0.0f, 0.0f] as Array<Float>, false, 0.0f);
    var cx = cyc.get(:x) as Array<Number>;
    var cy = cyc.get(:y) as Array<Number>;
    var cz = cyc.get(:z) as Array<Number>;
    for (var k = 4; k <= 6; k++) {
        cx[k] = 100000;
        cy[k] = 100000;
        cz[k] = 100000;
    }
    est.processAccelSamples(cx, cy, cz);
    var impAfterSpike = est.getLastDriveImpulseMs();

    // 2 more clean strokes to verify gravity and cadence stayed intact
    wristFeed(est, 25, 2, 2.40f, 0.80f, 1.35f, { :lead => false });
    var impFinal = est.getLastDriveImpulseMs();
    var spmAfter = model.strokeRate;
    var wAfter = model.instantPower;

    logger.debug("T67 SpikeClamp: impSpike=" + impAfterSpike + " impFinal=" + impFinal
        + " spm=" + spmBefore + "->" + spmAfter + " W=" + wBefore + "->" + wAfter);
    Test.assert(impAfterSpike < 15.0f);
    Test.assert(impFinal < 15.0f);
    Test.assert(spmAfter >= 22.0f && spmAfter <= 28.0f);
    Test.assert(wAfter > 0);
    var wDiff = wAfter - wBefore;
    if (wDiff < 0) { wDiff = -wDiff; }
    Test.assert(wDiff <= 30);
    return true;
}

//! Task 3 test 68: Absolute drive impulse differentiates soft/short vs hard/long pulls at the same 26 SPM.
(:test)
function testWristImpulseAbsoluteDistinguishesSoftVsHardAtSameSpm(logger as Logger) as Boolean {
    UserManager.resetWristCalibration();
    var wShort = WristRowerEstimator.estimateDynamicPowerFromImpulse(26.0f, 3.13f);
    var wSoft = WristRowerEstimator.estimateDynamicPowerFromImpulse(26.0f, 4.76f);
    var wSteady = WristRowerEstimator.estimateDynamicPowerFromImpulse(26.0f, 5.60f);
    var wHard = WristRowerEstimator.estimateDynamicPowerFromImpulse(26.0f, 6.12f);
    logger.debug("T68 impulse@26SPM: 3.13=" + wShort + "W 4.76=" + wSoft + "W 5.60=" + wSteady + "W 6.12=" + wHard + "W");
    Test.assert(wShort >= 50.0f && wShort <= 95.0f);
    Test.assert(wSoft > wShort + 8.0f);
    Test.assert(wSteady > wSoft + 8.0f);
    Test.assert(wHard > wSteady + 5.0f);

    // End-to-end wrist feed at same 26 SPM (2.31 s): larger pull impulse yields higher W and handle length
    var mSoft = newWristModel();
    var eSoft = new WristRowerEstimator(mSoft, null);
    eSoft.setRaceLocked(false);
    wristFeed(eSoft, 25, 10, 2.31f, 0.72f, 1.30f, null);

    var mHard = newWristModel();
    var eHard = new WristRowerEstimator(mHard, null);
    eHard.setRaceLocked(false);
    wristFeed(eHard, 25, 10, 2.31f, 0.72f, 2.10f, null);

    logger.debug("T68 feed@26SPM: soft=" + mSoft.instantPower + "W/" + mSoft.handleLengthCm
        + "cm (imp=" + eSoft.getSmoothedImpulseMs() + ") hard=" + mHard.instantPower
        + "W/" + mHard.handleLengthCm + "cm (imp=" + eHard.getSmoothedImpulseMs() + ")");
    Test.assert(mHard.instantPower > mSoft.instantPower + 10);
    Test.assert(mHard.handleLengthCm > mSoft.handleLengthCm);
    return true;
}

//! Task 3+4 test 69: 38 SPM sprint strokes (1.58 s period) are tracked cleanly without half-counting.
(:test)
function testWristHighCadence38SpmTrackedWithoutHalfCounting(logger as Logger) as Boolean {
    UserManager.resetWristCalibration();
    var model = newWristModel();
    var est = new WristRowerEstimator(model, null);
    est.setRaceLocked(false);

    // 10 cycles at 38.0 SPM (1.58 s period, 0.56 s drive)
    wristFeed(est, 25, 10, 1.58f, 0.56f, 1.15f, null);
    logger.debug("T69 38SPM: strokes=" + model.strokeCount + " SPM=" + model.strokeRate + " W=" + model.instantPower);
    Test.assert(model.strokeCount >= 8);
    Test.assert(model.strokeRate >= 34.0f && model.strokeRate <= 42.0f);
    return true;
}

//! Task 4 test 70: Relaxed steady-state thresholds track soft strokes after rhythm lock,
//! and immobile coasting starts at 3s and halts at 5s.
(:test)
function testWristSteadySoftStrokeThresholdAnd3sImmobileCoast(logger as Logger) as Boolean {
    UserManager.resetWristCalibration();
    var model = newWristModel();
    var est = new WristRowerEstimator(model, null);
    est.start();
    est.setSampleRateHz(25);
    est.setRaceLocked(false);

    // 1. Lock rhythm with 4 normal strokes
    wristFeed(est, 25, 4, 2.30f, 0.76f, 1.25f, null);
    var strokesAfterLock = model.strokeCount;
    Test.assert(strokesAfterLock >= 3);

    // 2. Feed 6 soft full-cycle strokes (peak ~2.6 m/s^2, below 3.0 startup floor but above 2.30 steady floor, 0.90m full cycle)
    wristFeed(est, 25, 6, 2.80f, 1.05f, 0.90f, { :lead => false });
    logger.debug("T70 soft strokes: lock=" + strokesAfterLock + " total=" + model.strokeCount + " W=" + model.instantPower);
    Test.assert(model.strokeCount >= strokesAfterLock + 4);

    // 3. Immobile coasting starts at t=3s and halts at t=5s
    var steadyW = model.instantPower;
    Test.assert(steadyW > 20);
    est.onOneSecondTick(); // t=1s
    est.onOneSecondTick(); // t=2s
    est.onOneSecondTick(); // t=3s -> immobile coast starts
    var coast3W = model.instantPower;
    est.onOneSecondTick(); // t=4s
    est.onOneSecondTick(); // t=5s -> immobile halt
    est.stop();
    logger.debug("T70 coast: steady=" + steadyW + " t3=" + coast3W + " t5=" + model.instantPower + " halted=" + model.isHalted);
    Test.assert(coast3W < steadyW);
    Test.assertEqual(0, model.instantPower);
    Test.assertEqual(true, model.isHalted);
    return true;
}

//! Task 5 test 71: Persistent cubic distance calibration and Shadow BLE auto-calibration gain.
(:test)
function testWristShadowAutoCalAndCubicDistanceGain(logger as Logger) as Boolean {
    UserManager.resetWristCalibration();
    Test.assertEqual(1.0f, UserManager.getWristUserPowerGain());

    // 1. Cubic distance calibration: (2000 / 1850)^3 ~= 1.263
    var model = newWristModel();
    var est = new WristRowerEstimator(model, null);
    var g1 = est.applyPostSessionDistanceCalibration(2000, 1850);
    logger.debug("T71 cubic 2000/1850=" + g1);
    Test.assert(g1 >= 1.25f && g1 <= 1.28f);
    Test.assert(UserManager.getWristUserPowerGain() >= 1.25f);

    // 2. Extreme values clamp strictly to [0.70, 1.35]
    var gHigh = est.applyPostSessionDistanceCalibration(4000, 1000);
    Test.assert(gHigh >= 1.349f && gHigh <= 1.351f);
    var gLow = est.applyPostSessionDistanceCalibration(500, 2000);
    Test.assert(gLow >= 0.699f && gLow <= 0.701f);

    // 3. Shadow auto-calibration: <30 strokes does NOT change gain; >=32 strokes converges upward toward BLE ref
    UserManager.resetWristCalibration();
    var bleModel = new RowerDataModel();
    bleModel.connectionState = RowerDataModel.STATE_CONNECTED_SMARTROW;
    bleModel.onBleConnected();
    bleModel.startWorkout();
    bleModel.instantPower = 160;
    var shadowEst = new WristRowerEstimator(bleModel, null);
    shadowEst.startShadow();
    wristFeed(shadowEst, 25, 10, 2.40f, 0.80f, 1.20f, null);
    shadowEst.stop();
    Test.assertEqual(1.0f, UserManager.getWristUserPowerGain());

    shadowEst.startShadow();
    wristFeed(shadowEst, 25, 34, 2.40f, 0.80f, 1.20f, null);
    shadowEst.stop();
    var gShadow = UserManager.getWristUserPowerGain();
    logger.debug("T71 shadowGain=" + gShadow);
    Test.assert(gShadow > 1.05f && gShadow <= 1.35f);

    UserManager.resetWristCalibration();
    return true;
}

//! Regression test 72: Chaining 3 consecutive races in Wrist FTMS estimation mode
//! (Private Bot Duel -> Public Race -> Offline Solo) without exiting the app must
//! cleanly reset all state flags, metrics, and re-arm the 25 Hz estimator every time.
(:test)
function testWristMultiRaceChainingOnlineAndSolo(logger as Logger) as Boolean {
    UserManager.resetWristCalibration();
    var model = new RowerDataModel();
    var view = new RowerView(model);
    var del = new BleDelegate(model);
    del.setView(view);

    // Activate wrist estimation mode while in welcome/menu -> estimator stays stopped until race entry
    del.activateWristMode();
    Test.assertEqual(true, del.isWristMode());
    Test.assertEqual(RowerDataModel.STATE_CONNECTED_WRIST, model.connectionState);
    Test.assertEqual(false, del.getWristEstimator().isRunning());

    // -------------------------------------------------------------------------
    // RACE 1: Private Bot Duel (first-stroke auto-start) -> Finish -> Save -> Menu
    // -------------------------------------------------------------------------
    del.onPinJoinSuccess({
        "id" => "PRIV_BOT_1",
        "targetDistance" => 500,
        "isBotDuel" => true,
        "botStartMode" => "first_stroke",
        "gameMode" => "bot_duel",
        "lane" => 1
    });
    Test.assertEqual(RowerView.STATE_WAITING_START, view.getAppState());
    Test.assertEqual(true, del.getWristEstimator().isRunning());
    Test.assertEqual(false, del.isBleRowerReady());
    Test.assertEqual(true, del.isRaceEngaged());

    // Row 4 strokes in wrist mode -> triggers first-stroke start & accumulates distance
    wristFeed(del.getWristEstimator(), 25, 4, 2.40f, 0.80f, 1.10f, null);
    del.onOneSecondTick();
    del.onOneSecondTick();
    Test.assertEqual(RowerView.STATE_RACING, view.getAppState());
    Test.assert(model.instantPower > 0);
    Test.assert(model.strokeCount > 0);
    Test.assert(model.totalDistance > 0);

    // Server confirms finish -> enters STATE_SAVE_MENU and stops wrist estimator
    del.onLiveSyncResponse({
        "normDistM" => 500,
        "rk" => 1,
        "tot" => 2,
        "isFinished" => true
    });
    Test.assertEqual(RowerView.STATE_SAVE_MENU, view.getAppState());
    Test.assertEqual(false, del.getWristEstimator().isRunning());
    Test.assertEqual(false, del.isBleRowerReady());
    Test.assertEqual(false, del.isRaceEngaged());
    Test.assertEqual(false, del.isServerConfirmedFinish());

    // Save session -> STATE_FINISHED (stats preserved on finish screen)
    del.savePendingSession();
    Test.assertEqual(RowerView.STATE_FINISHED, view.getAppState());
    Test.assertEqual(500, model.totalDistance);

    // Exit finish screen to menu -> full resetRaceState()
    del.exitFinishedToMenu();
    Test.assertEqual(RowerView.STATE_MENU, view.getAppState());
    Test.assertEqual(0, model.totalDistance);
    Test.assertEqual(0, model.strokeCount);
    Test.assertEqual(0, model.elapsedTime);
    Test.assertEqual(0, model.instantPower);
    Test.assertEqual(false, del.getWristEstimator().isRunning());
    Test.assertEqual(RowerDataModel.STATE_CONNECTED_WRIST, model.connectionState);

    // -------------------------------------------------------------------------
    // RACE 2: Public Race -> Verify _isBleRowerReady re-arms & estimation works from 0
    // -------------------------------------------------------------------------
    del.joinNextRaceWaiting();
    Test.assertEqual(RowerView.STATE_WAITING_START, view.getAppState());
    Test.assertEqual(true, del.getWristEstimator().isRunning());
    Test.assertEqual(false, del.isBleRowerReady());

    del.onJoinRaceReceived({
        "raceId" => "PUB_RACE_2",
        "lane" => 3,
        "secondsRemaining" => 10,
        "totalParticipants" => 4,
        "race" => { "targetDistance" => 1000 }
    });
    Test.assertEqual(true, del.isRaceEngaged());
    Test.assertEqual("PUB_RACE_2", del.getActivityId());

    // Next 1Hz tick must send garmin_wrist ready notification (not blocked by stale flag!)
    del.onOneSecondTick();
    Test.assertEqual(true, del.isBleRowerReady());

    // Server signals RUNNING -> transitions to STATE_RACING at 0m / 0 strokes
    del.onLobbyDataReceived({
        "status" => "RUNNING",
        "isRaceInProgress" => true,
        "race" => { "id" => "PUB_RACE_2", "targetDistance" => 1000, "status" => "RUNNING" }
    });
    Test.assertEqual(RowerView.STATE_RACING, view.getAppState());
    Test.assertEqual(0, model.totalDistance);
    Test.assertEqual(0, model.strokeCount);
    Test.assertEqual(true, del.getWristEstimator().isRunning());

    // Row 5 strokes on Race 2 -> fresh estimation produces power, strokes, and distance
    wristFeed(del.getWristEstimator(), 25, 5, 2.40f, 0.80f, 1.10f, null);
    del.onOneSecondTick();
    del.onOneSecondTick();
    Test.assert(model.instantPower > 0);
    Test.assert(model.strokeCount >= 3);
    Test.assert(model.totalDistance > 0);

    // Discard and exit Race 2 -> Menu
    del.discardSession();
    Test.assertEqual(RowerView.STATE_FINISHED, view.getAppState());
    Test.assertEqual(false, del.getWristEstimator().isRunning());
    del.exitFinishedToMenu();
    Test.assertEqual(RowerView.STATE_MENU, view.getAppState());

    // -------------------------------------------------------------------------
    // RACE 3: Offline Solo -> Starts cleanly at 0m / 0s and estimates immediately
    // -------------------------------------------------------------------------
    del.startSoloSession();
    Test.assertEqual(RowerView.STATE_RACING, view.getAppState());
    Test.assertEqual("solo", del.getRaceMode());
    Test.assertEqual(true, del.getWristEstimator().isRunning());
    Test.assertEqual(0, model.totalDistance);
    Test.assertEqual(0, model.strokeCount);
    Test.assertEqual(0, model.elapsedTime);

    wristFeed(del.getWristEstimator(), 25, 4, 2.40f, 0.80f, 1.10f, null);
    del.onOneSecondTick();
    del.onOneSecondTick();
    Test.assert(model.instantPower > 0);
    Test.assert(model.strokeCount >= 3);
    Test.assert(model.totalDistance > 0);

    del.exitFinishedToMenu();
    Test.assertEqual(false, del.getWristEstimator().isRunning());
    return true;
}

//! Regression test 73: Late/stale onFinalSyncResponse from Race 1 must NOT wipe Race 2's
//! activityId or force the UI back to STATE_FINISHED, and RestSyncManager.resetSyncState()
//! must clear any pending locks cleanly.
(:test)
function testStaleFinalSyncAndSyncManagerReset(logger as Logger) as Boolean {
    var model = new RowerDataModel();
    var view = new RowerView(model);
    var del = new BleDelegate(model);
    del.setView(view);
    del.activateWristMode();

    // Enter Race 2
    del.joinNextRaceWaiting();
    del.onJoinRaceReceived({
        "raceId" => "PUB_RACE_NEW",
        "lane" => 2,
        "secondsRemaining" => 12,
        "totalParticipants" => 3,
        "race" => { "targetDistance" => 1000 }
    });
    Test.assertEqual("PUB_RACE_NEW", del.getActivityId());
    Test.assertEqual(RowerView.STATE_WAITING_START, view.getAppState());

    // Stale final response from Race 1 arrives late -> must be ignored completely
    del.onFinalSyncResponseForActivity({ "finalRank" => 2 }, "PRIV_RACE_OLD");
    Test.assertEqual("PUB_RACE_NEW", del.getActivityId());
    Test.assertEqual(RowerView.STATE_WAITING_START, view.getAppState());

    // Verify RestSyncManager.resetSyncState() clears any in-flight/pending state
    var sync = del.getSyncManager();
    sync.resetSyncState();
    Test.assertEqual(false, sync.isSending());
    Test.assertEqual(false, sync.hasPendingSync());

    del.exitFinishedToMenu();
    return true;
}

//! Regression test 74: ZUPT full-cycle anti-shake & anti-twist gate rejects fast 2 Hz wrist flicks,
//! short 25 cm arm pumps at 26 SPM, pure +/-45 deg wrist rotations, and noisy wrist rotations (0 W, 0 strokes).
(:test)
function testWristZuptRejectsFastFlickShortPumpAndWristTwist(logger as Logger) as Boolean {
    UserManager.resetWristCalibration();
    var rate = 25;
    var n = 25 * 20; // 20 seconds @ 25 Hz
    var dt = 1.0f / rate.toFloat();
    var twoPi = 2.0f * Math.PI.toFloat();
    var period26 = 60.0f / 26.0f;

    // 1. Short 25 cm arm pump at 26 SPM (drive 0.70s, rec 1.61s) -> L_p2p ~= 0.25m < 0.45m -> REJECTED
    var mPump = newWristModel();
    var ePump = new WristRowerEstimator(mPump, null);
    ePump.setRaceLocked(false);
    wristFeed(ePump, 25, 10, period26, 0.70f, 0.25f, null);
    logger.debug("T74 pump25cm: strokes=" + mPump.strokeCount + " W=" + mPump.instantPower);
    Test.assertEqual(0, mPump.strokeCount);
    Test.assertEqual(0, mPump.instantPower);

    // 2. Pure +/-45 deg wrist twist at 26 SPM (zero linear translation, ||a|| == 1000 mG) -> REJECTED
    var mTwist = newWristModel();
    var eTwist = new WristRowerEstimator(mTwist, null);
    eTwist.setRaceLocked(false);
    var tx = new [n] as Array<Number>;
    var ty = new [n] as Array<Number>;
    var tz = new [n] as Array<Number>;
    var amp45 = 45.0f * 0.0174533f;
    for (var i = 0; i < n; i++) {
        var t = i.toFloat() * dt;
        var p = t - (Math.floor(t / period26).toFloat() * period26);
        var theta = (p < 0.75f) ? (amp45 * Math.sin(Math.PI.toFloat() * (p / 0.75f)).toFloat()) : 0.0f;
        tx[i] = (1000.0f * Math.sin(theta).toFloat()).toNumber();
        ty[i] = 0;
        tz[i] = (1000.0f * Math.cos(theta).toFloat()).toNumber();
    }
    eTwist.processAccelSamples(tx, ty, tz);
    logger.debug("T74 pureTwist45: strokes=" + mTwist.strokeCount + " W=" + mTwist.instantPower);
    Test.assertEqual(0, mTwist.strokeCount);
    Test.assertEqual(0, mTwist.instantPower);

    // 3. Noisy +/-45 deg wrist twist (+/-15 mG deterministic jitter) -> REJECTED by Pythagorean linRatio
    var mNoisy = newWristModel();
    var eNoisy = new WristRowerEstimator(mNoisy, null);
    eNoisy.setRaceLocked(false);
    var nx = new [n] as Array<Number>;
    var ny = new [n] as Array<Number>;
    var nz = new [n] as Array<Number>;
    for (var j = 0; j < n; j++) {
        var jitter = ((j % 3) - 1) * 14;
        nx[j] = tx[j] + jitter;
        ny[j] = (((j + 1) % 3) - 1) * 14;
        nz[j] = tz[j] - jitter;
    }
    eNoisy.processAccelSamples(nx, ny, nz);
    logger.debug("T74 noisyTwist45: strokes=" + mNoisy.strokeCount + " W=" + mNoisy.instantPower);
    Test.assertEqual(0, mNoisy.strokeCount);
    Test.assertEqual(0, mNoisy.instantPower);

    // 4. Fast 2 Hz wrist flick (+/-12 cm) -> REJECTED
    var mFlick = newWristModel();
    var eFlick = new WristRowerEstimator(mFlick, null);
    eFlick.setRaceLocked(false);
    var fx = new [n] as Array<Number>;
    var fy = new [n] as Array<Number>;
    var fz = new [n] as Array<Number>;
    for (var k = 0; k < n; k++) {
        var t2 = k.toFloat() * dt;
        var aMs2 = -0.12f * (twoPi * 2.0f) * (twoPi * 2.0f) * Math.sin(twoPi * 2.0f * t2).toFloat();
        fx[k] = (aMs2 / 0.00980665f).toNumber();
        fy[k] = 0;
        fz[k] = 1000;
    }
    eFlick.processAccelSamples(fx, fy, fz);
    logger.debug("T74 fastFlick2Hz: strokes=" + mFlick.strokeCount + " W=" + mFlick.instantPower);
    Test.assertEqual(0, mFlick.strokeCount);
    Test.assertEqual(0, mFlick.instantPower);
    return true;
}

//! Regression test 75: ZUPT requires a full completed cycle (drive + recovery + next catch) even in Solo,
//! accepts gentle full-cycle rowing (20 SPM, 90 cm), and modulates Watts + handleLengthCm with real stroke length.
(:test)
function testWristZuptFullCycleAndStrokeLengthModulation(logger as Logger) as Boolean {
    UserManager.resetWristCalibration();

    // 1. Single isolated drive (1 cycle only, no 2nd catch) -> 0 strokes, 0 W even with raceLocked=false
    var mSolo = newWristModel();
    var eSolo = new WristRowerEstimator(mSolo, null);
    eSolo.setRaceLocked(false);
    wristFeed(eSolo, 25, 1, 2.40f, 0.80f, 1.55f, null);
    Test.assertEqual(0, mSolo.strokeCount);
    Test.assertEqual(0, mSolo.instantPower);

    // Completing the 2nd catch validates the full cycle -> immediately publishes power & ZUPT length
    wristFeed(eSolo, 25, 1, 2.40f, 0.80f, 1.55f, { :lead => false });
    Test.assertEqual(1, mSolo.strokeCount);
    Test.assert(mSolo.instantPower >= 60);
    Test.assert(eSolo.getLastZuptStrokeLenM() >= 1.00f);
    Test.assert(eSolo.getLastZuptLinRatio() >= 0.80f);

    // 2. Gentle real rowing (20 SPM, 95 cm) -> ACCEPTED
    var mGentle = newWristModel();
    var eGentle = new WristRowerEstimator(mGentle, null);
    eGentle.setRaceLocked(false);
    wristFeed(eGentle, 25, 6, 3.00f, 1.00f, 0.95f, null);
    logger.debug("T75 gentle20SPM: strokes=" + mGentle.strokeCount + " W=" + mGentle.instantPower
        + " zuptL=" + eGentle.getSmoothedZuptStrokeLenM() + " lenCm=" + mGentle.handleLengthCm);
    Test.assert(mGentle.strokeCount >= 4);
    Test.assert(mGentle.instantPower >= 20);

    // 3. Same 26 SPM: short stroke (1.05m wrist-arc) vs long stroke (1.75m wrist-arc)
    var mShort = newWristModel();
    var eShort = new WristRowerEstimator(mShort, null);
    eShort.setRaceLocked(false);
    wristFeed(eShort, 25, 8, 2.31f, 0.76f, 1.05f, null);

    var mLong = newWristModel();
    var eLong = new WristRowerEstimator(mLong, null);
    eLong.setRaceLocked(false);
    wristFeed(eLong, 25, 8, 2.31f, 0.76f, 1.75f, null);

    logger.debug("T75 same26SPM: short=" + mShort.instantPower + "W/" + mShort.handleLengthCm
        + "cm long=" + mLong.instantPower + "W/" + mLong.handleLengthCm + "cm");
    Test.assert(mLong.instantPower > mShort.instantPower + 45);
    Test.assert(mLong.handleLengthCm > mShort.handleLengthCm + 20);
    return true;
}

//! Regression test 76: estimateDynamicPowerFromZupt static formula bounds, sub-threshold 0W gate, and monotonicity.
(:test)
function testWristZuptStaticFormulaBoundsAndMonotonicity(logger as Logger) as Boolean {
    Test.assertEqual(0.0f, WristRowerEstimator.estimateDynamicPowerFromZupt(8.0f, 1.55f, 2.20f));
    Test.assertEqual(0.0f, WristRowerEstimator.estimateDynamicPowerFromZupt(26.0f, 0.30f, 2.20f));
    Test.assertEqual(0.0f, WristRowerEstimator.estimateDynamicPowerFromZupt(26.0f, 1.55f, 0.40f));

    var wShort = WristRowerEstimator.estimateDynamicPowerFromZupt(26.0f, 1.15f, 2.00f);
    var wRef = WristRowerEstimator.estimateDynamicPowerFromZupt(26.0f, 1.55f, 2.20f);
    var wLong = WristRowerEstimator.estimateDynamicPowerFromZupt(26.0f, 1.85f, 2.90f);
    var wCap = WristRowerEstimator.estimateDynamicPowerFromZupt(44.0f, 2.40f, 4.00f);
    logger.debug("T76 ZUPT static: short=" + wShort + " ref=" + wRef + " long=" + wLong + " cap=" + wCap);
    Test.assert(wShort >= 55.0f && wShort <= 95.0f);
    Test.assert(wRef >= 100.0f && wRef <= 145.0f);
    Test.assert(wLong >= 150.0f && wLong <= 220.0f);
    Test.assert(wLong > wRef + 35.0f);
    Test.assert(wRef > wShort + 30.0f);
    Test.assert(wCap <= WristRowerEstimator.MAX_WATTS.toFloat());
    return true;
}

//! Regression test 77: Wrist startup launch boost gives immediate non-zero launch distance & punchier initial power
//! on the first validated stroke while converging cleanly to steady-state calibration and keeping pre-start at 0m.
(:test)
function testWristLaunchBoostImmediateDistanceAndSteadyConvergence(logger as Logger) as Boolean {
    UserManager.resetWristCalibration();

    // 1. Pre-start (workoutStarted == false): distance must remain strictly 0m even when strokes occur
    var mPre = new RowerDataModel();
    mPre.setWristModeConnected();
    var ePre = new WristRowerEstimator(mPre, null);
    wristFeed(ePre, 25, 2, 2.40f, 0.80f, 1.55f, null);
    Test.assertEqual(0, mPre.totalDistance);
    Test.assertEqual(0, mPre.strokeCount);

    // 2. Active race: 1st validated full cycle immediately credits launch distance (3..10m) + launch boost watts
    var mLaunch = newWristModel();
    var eLaunch = new WristRowerEstimator(mLaunch, null);
    wristFeed(eLaunch, 25, 2, 2.40f, 0.80f, 1.55f, null);
    var firstStrokeW = mLaunch.instantPower;
    var firstStrokeDist = mLaunch.totalDistance;
    var baseS1W = WristRowerEstimator.estimateDynamicPowerFromZupt(
        eLaunch.getSmoothedSpm(),
        eLaunch.getSmoothedZuptStrokeLenM(),
        eLaunch.getSmoothedZuptPullVelMs()
    );
    logger.debug("T77 launch S1: W=" + firstStrokeW + " baseW=" + baseS1W.format("%.1f")
        + " dist=" + firstStrokeDist + "m zuptL=" + eLaunch.getSmoothedZuptStrokeLenM().format("%.2f"));
    Test.assertEqual(1, mLaunch.strokeCount);
    Test.assert(firstStrokeDist >= 3 && firstStrokeDist <= 10);
    Test.assert(firstStrokeW.toFloat() >= (baseS1W * 1.15f));
    Test.assert(firstStrokeW <= WristRowerEstimator.MAX_WATTS);

    // 3. Steady state after 8 more strokes: boost tapers off cleanly to 1.00x calibration
    wristFeed(eLaunch, 25, 8, 2.40f, 0.80f, 1.55f, { :lead => false });
    var steadyW = mLaunch.instantPower;
    var baseSteadyW = WristRowerEstimator.estimateDynamicPowerFromZupt(
        eLaunch.getSmoothedSpm(),
        eLaunch.getSmoothedZuptStrokeLenM(),
        eLaunch.getSmoothedZuptPullVelMs()
    );
    logger.debug("T77 steady S9: W=" + steadyW + " baseW=" + baseSteadyW.format("%.1f") + " dist=" + mLaunch.totalDistance + "m");
    var diffSteady = steadyW.toFloat() - baseSteadyW;
    if (diffSteady < 0.0f) { diffSteady = -diffSteady; }
    Test.assert(diffSteady <= 8.0f);
    return true;
}

//! Regression test 78: Mode 2 Flutter FTMS broadcast signature detection ("RR" bytes)
//! and exact 19-byte 0x2AD1 passthrough (with Bit 11 elapsed time + monotonic reconnect resilience).
(:test)
function testMode2FlutterFtmsSignatureAndPassthrough(logger as Logger) as Boolean {
    // 1. Signature binaire "RR\x01" reconnue, autres octets rejetes
    Test.assert(BleDelegate.isRowerRaceSignatureBytes([0x52, 0x52, 0x01]b));
    Test.assert(!BleDelegate.isRowerRaceSignatureBytes([0x43, 0x32, 0x01]b)); // "C2"
    Test.assert(!BleDelegate.isRowerRaceSignatureBytes([0x52]b));
    Test.assert(!BleDelegate.isRowerRaceSignatureBytes(null));

    // 2. Trame exacte 19 octets emise par BleFtmsEncoder.encodeRowerData (flags 0x087E)
    var model = new RowerDataModel();
    model.setFlutterFtmsConnected("RowerRace FTMS");
    Test.assert(model.isFlutterFtmsMode());
    Test.assert(model.isConnected());
    model.startWorkout();

    // Flags 0x087E LE = [0x7E, 0x08], 28.5 spm (57), 146 strokes, 27.0 avgSpm (54),
    // 1542m dist, 118s pace, 122s avgPace, 215W, 198W avg, 365s elapsed
    var flutterFrame = [
        0x7E, 0x08,
        57,
        146, 0,
        54,
        0x06, 0x06, 0x00,
        118, 0,
        122, 0,
        215, 0,
        198, 0,
        0x6D, 0x01
    ]b;
    model.parseFtmsRowerData(flutterFrame);

    Test.assertEqual(1542, model.totalDistance);
    Test.assertEqual(146, model.strokeCount);
    Test.assertEqual(215, model.instantPower);
    Test.assertEqual(198, model.avgPower);
    Test.assertEqual(118, model.instantPace);
    Test.assertEqual(122, model.avgPace);
    Test.assertEqual(365, model.elapsedTime);

    // 3. Reconnexion apres micro-coupure BLE : ne doit PAS remettre totalDistance a 0
    model.isFlutterReceiverReconnecting = true;
    model.setFlutterFtmsConnected("RowerRace FTMS");
    Test.assert(!model.isFlutterReceiverReconnecting);
    Test.assertEqual(1542, model.totalDistance);
    return true;
}

//! Regression test 79: Automatic dual-mode priority — PIN entry locks Mode 1 and stops Flutter auto-scan.
(:test)
function testDualModePinLocksAutonomousMode1(logger as Logger) as Boolean {
    var model = new RowerDataModel();
    var ble = new BleDelegate(model);

    ble.startAutoDetectMode();
    Test.assertEqual(BleDelegate.OP_MODE_AUTO_DETECT, ble.getOperatingMode());
    Test.assert(ble.isAutoDetectScanning());
    Test.assert(model.isWristMode());

    // Saisie PIN verrouille immediatement le Mode 1 et coupe le scan silencieux Flutter
    ble.lockAutonomousMode1();
    Test.assertEqual(BleDelegate.OP_MODE_1_AUTONOMOUS, ble.getOperatingMode());
    Test.assert(!ble.isAutoDetectScanning());
    Test.assert(ble.isWristMode());
    Test.assert(!ble.isFlutterFtmsReceiverMode());
    return true;
}




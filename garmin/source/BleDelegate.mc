import Toybox.Activity;
import Toybox.Attention;
import Toybox.BluetoothLowEnergy;
import Toybox.FitContributor;
import Toybox.Lang;
import Toybox.SensorLogging;
import Toybox.StringUtil;
import Toybox.System;
import Toybox.ActivityRecording;
import Toybox.Time;
import Toybox.Timer;
import Toybox.WatchUi;
import Toybox.Application.Storage;
import Toybox.Application.Properties;

class BleDelegate extends BluetoothLowEnergy.BleDelegate {

    // Standard Bluetooth SIG FTMS Service & Characteristics (0x1826, 0x2AD1, 0x2AD3, 0x2AD9)
    // Covers Concept2 PM5, WaterRower ComModule/S4, Merach, VOWVIT, Domyos, Skillrow, EXR, RP3, Flutter RowerRace Broadcast, etc.
    public static const FTMS_SERVICE_UUID         = BluetoothLowEnergy.stringToUuid("00001826-0000-1000-8000-00805F9B34FB");
    public static const FTMS_ROWER_DATA_UUID      = BluetoothLowEnergy.stringToUuid("00002AD1-0000-1000-8000-00805F9B34FB");
    public static const FTMS_TRAINING_STATUS_UUID = BluetoothLowEnergy.stringToUuid("00002AD3-0000-1000-8000-00805F9B34FB");
    public static const FTMS_CONTROL_POINT_UUID   = BluetoothLowEnergy.stringToUuid("00002AD9-0000-1000-8000-00805F9B34FB");

    // Automatic dual-mode states (no manual selection menu required)
    public static const OP_MODE_AUTO_DETECT  = 0; // Silent background BLE scan for Flutter RowerRace broadcast (PIN ready)
    public static const OP_MODE_1_AUTONOMOUS = 1; // Mode 1 locked by PIN entry / standalone start (wrist + REST sync)
    public static const OP_MODE_2_FLUTTER_RX = 2; // Mode 2 locked by Flutter FTMS broadcast (real FTMS + auto .fit, no wrist/REST)

    // Flutter FTMS Training Status (0x2AD3) race lifecycle codes
    public static const FLUTTER_STATE_WAITING   = 0;
    public static const FLUTTER_STATE_COUNTDOWN = 1;
    public static const FLUTTER_STATE_RACING    = 2;
    public static const FLUTTER_STATE_PAUSED    = 3;
    public static const FLUTTER_STATE_FINISHED  = 4;
    public static const FLUTTER_STATE_ABANDONED = 5;

    // Silent background auto-scan timeout (seconds) so battery is preserved and PIN flow is never blocked
    public static const AUTO_SCAN_TIMEOUT_SEC = 30;
    // L'auto-detection Flutter reste ACTIVE tant que l'utilisateur n'a pas verrouille le Mode 1 :
    // le scan est simplement relance periodiquement (anti-gel BLE) au lieu d'etre coupe apres 30s.
    public static const AUTO_SCAN_RESTART_SEC = 20;
    public static const FLUTTER_CONNECT_TIMEOUT_SEC = 15;
    public static const ROWERRACE_MANUFACTURER_ID = 0xFFFF;

    // WaterRower SmartRow Direct Pulley Service & Characteristics (0x1234, 0x1235 Write, 0x1236 Notify)
    public static const SMARTROW_SERVICE_UUID   = BluetoothLowEnergy.stringToUuid("00001234-0000-1000-8000-00805F9B34FB");
    public static const SMARTROW_WRITE_UUID     = BluetoothLowEnergy.stringToUuid("00001235-0000-1000-8000-00805F9B34FB");
    public static const SMARTROW_DATA_UUID      = BluetoothLowEnergy.stringToUuid("00001236-0000-1000-8000-00805F9B34FB");

    private const _ftmsProfileDef = {
        :uuid => FTMS_SERVICE_UUID,
        :characteristics => [{
            :uuid => FTMS_ROWER_DATA_UUID,
            :descriptors => [BluetoothLowEnergy.cccdUuid()]
        }, {
            :uuid => FTMS_TRAINING_STATUS_UUID,
            :descriptors => [BluetoothLowEnergy.cccdUuid()]
        }, {
            :uuid => FTMS_CONTROL_POINT_UUID
        }]
    };

    private const _smartRowProfileDef = {
        :uuid => SMARTROW_SERVICE_UUID,
        :characteristics => [{
            :uuid => SMARTROW_DATA_UUID,
            :descriptors => [BluetoothLowEnergy.cccdUuid()]
        }, {
            :uuid => SMARTROW_WRITE_UUID
        }]
    };

    private static var _profilesRegistered as Boolean = false;

    private var _model as RowerDataModel;
    private var _view as RowerView?;
    private var _syncManager as RestSyncManager;

    // BLE GATT & SmartRow Direct state (ported from rower.iq)
    private var _device as BluetoothLowEnergy.Device?;
    private var _srWriteChar as BluetoothLowEnergy.Characteristic?;
    private var _ftmsCtrlChar as BluetoothLowEnergy.Characteristic?;
    private var _ftmsTrainingStatusChar as BluetoothLowEnergy.Characteristic?;
    private var _activeDataChar as BluetoothLowEnergy.Characteristic?;
    private var _isManualDisconnect as Boolean = false;
    private var _lastPairedName as String? = null;
    private var _bleWriteBusy as Boolean = false;
    private var _bleBusyTicks as Number = 0;
    private var _cccdSubscribed as Boolean = false;
    private var _statusCccdSubscribed as Boolean = false;
    private var _secondsWithoutData as Number = 0;
    private var _stateWatchdogTicks as Number = 0;
    private var _pendingProfiles as Number = 0;
    private var _profileWaitTicks as Number = 0;
    private var _noCharTicks as Number = 0;

    // Automatic dual-mode state (Mode 1 Autonomous/PIN vs Mode 2 Flutter FTMS Receiver)
    private var _operatingMode as Number = OP_MODE_AUTO_DETECT;
    private var _autoScanActive as Boolean = false;
    private var _autoScanElapsedSec as Number = 0;
    private var _connectingToFlutterBroadcast as Boolean = false;
    private var _flutterReconnectActive as Boolean = false;
    private var _flutterLifecycleState as Number = FLUTTER_STATE_WAITING;

    // SmartRow V3 handshake & TX packet queue
    private var _srPacketQueue as Array<ByteArray> = [] as Array<ByteArray>;
    private var _srHandshakeState as Number = 0; // 0=uninit, 1=init sent, 2=challenge requested, 3=unlocked
    private var _srChallengeRequested as Boolean = false;
    private var _srRxBuffer as String = "";
    private var _srV3LockTicks as Number = 0;
    private var _isRaceBlePrewarmed as Boolean = false;
    private var _raceStartWatchdogSec as Number = 0;

    // Auto-détection salon privé (montre appairée)
    private var _privateRoomPollTick as Number = 0;
    private var _privateRoomPollInFlight as Boolean = false;
    private var _privateRoomWaitTimer as Timer.Timer?;
    private var _privateRoomAutoJoining as Boolean = false;
    private var _dismissedPrivateRoomId as String = "";
    private var _detectedPrivateRoomId as String = "";
    private var _detectedPrivateRoomPin as String = "";

    // Race & FIT Session State
    private var _session as ActivityRecording.Session?;
    private var _sensorLogger as SensorLogging.SensorLogger?;
    private var _wristTraceLevel as Number = 0;
    private var _userId as String = "";
    private var _activityId as String = "";
    private var _raceMode as String = "race"; // "race" or "solo"
    private var _isBotDuel as Boolean = false;
    private var _botStartMode as String = "first_stroke";
    private var _activityStatus as String = "waiting"; // "waiting", "in_progress", "paused", "completed", "abandoned"
    private var _targetDistance as Number = 10000;
    private var _progressPercent as Float = 0.0f;
    private var _lastSentStrokeCount as Number = 0;
    private var _lastSentDistance as Number = 0;
    private var _serverConfirmedDistance as Number = 0;
    private var _serverConfirmedFinish as Boolean = false;
    private var _finishWaitTicks as Number = 0;
    private var _pendingStrokeSync as Boolean = false;
    private var _lastFallbackSendSec as Number = 0;
    private var _tickCounter as Number = 0;
    private var _lastVibeSecond as Number = -1;
    private var _lastAlertVibeSec as Number = -1;
    private var _isFalseStartPenalized as Boolean = false;
    private var _isBleRowerReady as Boolean = false;
    private var _isWaitingForReadyOrHost as Boolean = false;
    private var _isRaceEngaged as Boolean = false;
    private var _pendingFinalRank as Number = 1;
    private var _pendingFinalPodium as Array<Dictionary> = [] as Array<Dictionary>;
    private var _isWristMode as Boolean = false;
    private var _wristEstimator as WristRowerEstimator;

    // FitContributor developer fields (MESG_TYPE_SESSION: 16/16 max, 42/256 bytes)
    private var _fitFieldRaceRank as FitContributor.Field?;
    private var _fitFieldRacePoints as FitContributor.Field?;
    private var _fitFieldOfficialDist as FitContributor.Field?;
    private var _fitFieldAvgPace as FitContributor.Field?;
    private var _fitFieldAvgPower as FitContributor.Field?;
    private var _fitFieldMaxPower as FitContributor.Field?;
    private var _fitFieldAvgCadence as FitContributor.Field?;
    private var _fitFieldMaxCadence as FitContributor.Field?;
    private var _fitFieldTargetDist as FitContributor.Field?;
    private var _fitFieldAvgForce as FitContributor.Field?;
    private var _fitFieldMaxForce as FitContributor.Field?;
    private var _fitFieldAvgWork as FitContributor.Field?;
    private var _fitFieldTotalEnergy as FitContributor.Field?;
    private var _fitFieldAvgHandleLen as FitContributor.Field?;
    private var _fitFieldAvgQuality as FitContributor.Field?;
    private var _fitFieldTotalStrokes as FitContributor.Field?;

    // FitContributor developer record fields (MESG_TYPE_RECORD: 10/16 max, 20/256 bytes)
    private var _fitFieldRecPower as FitContributor.Field?;
    private var _fitFieldRecCadence as FitContributor.Field?;
    private var _fitFieldRecPace as FitContributor.Field?;
    private var _fitFieldRecDistance as FitContributor.Field?;
    private var _fitFieldRecStrokes as FitContributor.Field?;
    private var _fitFieldRecForce as FitContributor.Field?;
    private var _fitFieldRecWork as FitContributor.Field?;
    private var _fitFieldRecHandleLength as FitContributor.Field?;
    private var _fitFieldRecQuality as FitContributor.Field?;
    private var _fitFieldRecRank as FitContributor.Field?;

    // Optional Wrist Calibration Trace record fields (IDs 26-31, created only when wristCalibrationTrace >= 1)
    private var _fitFieldRecWristSpm as FitContributor.Field?;
    private var _fitFieldRecWristAEff as FitContributor.Field?;
    private var _fitFieldRecWristImpulse as FitContributor.Field?;
    private var _fitFieldRecWristPeak as FitContributor.Field?;
    private var _fitFieldRecWristDriveMs as FitContributor.Field?;
    private var _fitFieldRecWristTilt as FitContributor.Field?;

    public function initialize(model as RowerDataModel) {
        BleDelegate.initialize();
        _model = model;
        _syncManager = new RestSyncManager(self);
        _userId = UserManager.getUserId();
        _wristEstimator = new WristRowerEstimator(model, self);
    }

    public function setView(view as RowerView) as Void {
        _view = view;
    }

    public function getModel() as RowerDataModel {
        return _model;
    }

    public function getSyncManager() as RestSyncManager {
        return _syncManager;
    }

    public function getRaceMode() as String {
        return _raceMode;
    }

    public function isWristMode() as Boolean {
        return _isWristMode;
    }

    public function getOperatingMode() as Number {
        return _operatingMode;
    }

    public function isFlutterFtmsReceiverMode() as Boolean {
        return _operatingMode == OP_MODE_2_FLUTTER_RX;
    }

    public function isAutoDetectScanning() as Boolean {
        return _autoScanActive;
    }

    public function getFlutterLifecycleState() as Number {
        return _flutterLifecycleState;
    }

    //! Demarrage automatique sans menu manuel :
    //! - Pret immediatement en Mode 1 (Autonome/Poignet) pour la saisie PIN sans jamais bloquer l'UI.
    //! - Lance un scan BLE silencieux en arriere-plan ciblant exclusivement le broadcast FTMS Flutter RowerRace.
    public function startAutoDetectMode() as Void {
        _operatingMode = OP_MODE_AUTO_DETECT;
        _isWristMode = true;
        _isManualDisconnect = false;
        _autoScanActive = true;
        _autoScanElapsedSec = 0;
        _connectingToFlutterBroadcast = false;
        _flutterReconnectActive = false;
        _flutterLifecycleState = FLUTTER_STATE_WAITING;
        _wristEstimator.stop();
        _model.setWristModeConnected();
        registerProfilesInternal(true);
        WatchUi.requestUpdate();
    }

    //! Verrouille explicitement le Mode 1 (Autonome / Poignet) des la saisie d'un code PIN ou lancement d'une course autonome.
    //! Arrete immediatement le scan silencieux Flutter afin de ne jamais perturber la course Mode 1 ni consommer de batterie.
    public function lockAutonomousMode1() as Void {
        if (_operatingMode == OP_MODE_2_FLUTTER_RX) {
            return;
        }
        _operatingMode = OP_MODE_1_AUTONOMOUS;
        _autoScanActive = false;
        _autoScanElapsedSec = 0;
        _connectingToFlutterBroadcast = false;
        _flutterReconnectActive = false;
        if (_isWristMode) {
            stopScan();
            if (_device != null) {
                try {
                    BluetoothLowEnergy.unpairDevice(_device as BluetoothLowEnergy.Device);
                } catch (e) {
                }
                _device = null;
            }
            _model.setWristModeConnected();
        }
        WatchUi.requestUpdate();
    }

    //! Quitte proprement le Mode 2 (Recepteur FTMS Flutter) vers le menu principal et re-arme la detection automatique.
    public function exitFlutterFtmsReceiverToMenu() as Void {
        if (_session != null) {
            try {
                if ((_session as ActivityRecording.Session).isRecording()) {
                    (_session as ActivityRecording.Session).stop();
                }
                (_session as ActivityRecording.Session).discard();
            } catch (e) {
            }
            _session = null;
            _sensorLogger = null;
            clearWristFitFields();
        }
        disconnect();
        resetRaceState();
        // Sortie volontaire : on reste en Mode 1 (menu) SANS rescan immediat, sinon la montre
        // se reconnecterait aussitot au broadcast Flutter et rebasculerait en Mode 2.
        _operatingMode = OP_MODE_1_AUTONOMOUS;
        _autoScanActive = false;
        _isWristMode = true;
        _model.setWristModeConnected();
        if (_view != null) {
            (_view as RowerView).setAppState(RowerView.STATE_MENU);
        }
    }

    //! Mode 2 connecte mais aucune activite .fit en cours (Flutter n'a pas encore demarre le chrono).
    public function isFlutterLiveIdle() as Boolean {
        return _operatingMode == OP_MODE_2_FLUTTER_RX && !isSessionActive();
    }

    //! Re-arme la detection automatique du broadcast Flutter apres une course Mode 1 (retour menu),
    //! sauf si l'utilisateur utilise un rameur BLE physique direct.
    public function rearmAutoDetectIfIdle() as Void {
        if (_operatingMode != OP_MODE_1_AUTONOMOUS || !_isWristMode || _device != null || isSessionActive()) {
            return;
        }
        var savedMode = UserManager.getSavedRowerMode();
        if (savedMode != null && savedMode.equals("ble")) {
            return;
        }
        startAutoDetectMode();
    }

    private function showFlutterLiveScreen() as Void {
        if (_view == null) {
            return;
        }
        var v = _view as RowerView;
        v.setRaceMode("solo");
        v.setFlutterLifecycleState(_flutterLifecycleState);
        v.resetRacePages();
        v.updateRowerData(_model, _model.totalDistance, 0.0f);
        v.setAppState(RowerView.STATE_RACING);
    }

    //! Permet a l'athlete de demarrer manuellement un enregistrement .fit libre en Mode 2 depuis l'ecran d'attente.
    public function startManualFlutterFtmsRecording() as Void {
        if (_operatingMode != OP_MODE_2_FLUTTER_RX) {
            return;
        }
        if (_session == null) {
            startFlutterFtmsFitSession();
        } else if (_activityStatus.equals("paused")) {
            resumeSession();
        }
    }

    //! Test pur sur la signature binaire "RR" (0x52, 0x52) du broadcast Flutter RowerRace.
    public static function isRowerRaceSignatureBytes(bytes as ByteArray?) as Boolean {
        if (bytes == null || bytes.size() < 2) {
            return false;
        }
        return ((bytes[0] & 0xFF) == 0x52 && (bytes[1] & 0xFF) == 0x52);
    }

    //! Identifie sans ambiguite le broadcast BLE FTMS emis par l'app Flutter RowerRace
    //! (exclut formellement les rameurs physiques FTMS Concept2 / WaterRower / Domyos / Merach).
    public static function isRowerRaceFlutterBroadcast(sr as BluetoothLowEnergy.ScanResult) as Boolean {
        // 1. Service Data sur UUID 0x1826 = "RR..." (Android 100% independant du nom OEM)
        try {
            if (sr has :getServiceData) {
                var srvData = sr.getServiceData(FTMS_SERVICE_UUID);
                if (srvData instanceof ByteArray && isRowerRaceSignatureBytes(srvData as ByteArray)) {
                    return true;
                }
            }
        } catch (e) {
        }

        // 2. Manufacturer Specific Data 0xFFFF = "RR..." (Android secours)
        try {
            if (sr has :getManufacturerSpecificData) {
                var mfgData = sr.getManufacturerSpecificData(ROWERRACE_MANUFACTURER_ID);
                if (mfgData instanceof ByteArray && isRowerRaceSignatureBytes(mfgData as ByteArray)) {
                    return true;
                }
            }
        } catch (e2) {
        }

        // 3. Nom local BLE explicite "RowerRace FTMS" (iOS CBPeripheralManager + Android)
        try {
            var raw = sr.getRawData();
            if (raw != null) {
                var n = raw.size();
                for (var i = 0; i + 4 < n; i++) {
                    // AD Service Data 16-bit (0x16) + UUID 0x1826 LE (26 18) + "RR"
                    if ((raw[i] & 0xFF) == 0x16 && (raw[i + 1] & 0xFF) == 0x26 && (raw[i + 2] & 0xFF) == 0x18 &&
                        (raw[i + 3] & 0xFF) == 0x52 && (raw[i + 4] & 0xFF) == 0x52) {
                        return true;
                    }
                }
            }
        } catch (e3) {
        }

        // 4. Nom local BLE explicite "RowerRace FTMS" (iOS CBPeripheralManager + Android)
        var name = sr.getDeviceName();
        if (name != null) {
            var upper = name.toUpper();
            if (upper.find("ROWERRACE") != null) {
                return true;
            }
        }
        return false;
    }

    public function getWristEstimator() as WristRowerEstimator {
        return _wristEstimator;
    }

    public function isBleRowerReady() as Boolean {
        return _isBleRowerReady;
    }

    public function isRaceEngaged() as Boolean {
        return _isRaceEngaged;
    }

    public function getActivityStatus() as String {
        return _activityStatus;
    }

    public function isServerConfirmedFinish() as Boolean {
        return _serverConfirmedFinish;
    }

    private function isWristActiveAppState(state as Number) as Boolean {
        return (state == RowerView.STATE_LOBBY ||
                state == RowerView.STATE_WAITING_START ||
                state == RowerView.STATE_COUNTDOWN_5S ||
                state == RowerView.STATE_RACING ||
                state == RowerView.STATE_LATE_JOIN);
    }

    public function activateWristMode() as Void {
        _operatingMode = OP_MODE_1_AUTONOMOUS;
        _autoScanActive = false;
        _flutterReconnectActive = false;
        _connectingToFlutterBroadcast = false;
        _isWristMode = true;
        disconnect();
        _model.setWristModeConnected();
        if (_view != null && isWristActiveAppState((_view as RowerView).getAppState())) {
            _wristEstimator.restart();
        } else {
            _wristEstimator.stop();
        }
        WatchUi.requestUpdate();
    }

    //! Full reset of race/lobby state, metrics, estimator, FIT session handle, and HTTP sync queue.
    //! Preserves rower connection state (BLE or Wrist mode) so the player can chain races cleanly.
    public function resetRaceState() as Void {
        if (_session != null) {
            try {
                if ((_session as ActivityRecording.Session).isRecording()) {
                    (_session as ActivityRecording.Session).stop();
                }
                (_session as ActivityRecording.Session).discard();
            } catch (e) {
            }
            _session = null;
            _sensorLogger = null;
            clearWristFitFields();
        }
        _wristEstimator.stop();
        stopPrivateRoomWaitTimer();
        _syncManager.resetSyncState();
        _model.resetMetrics();

        _activityId = "";
        _activityStatus = "waiting";
        _progressPercent = 0.0f;
        _lastSentStrokeCount = 0;
        _lastSentDistance = 0;
        _serverConfirmedDistance = 0;
        _serverConfirmedFinish = false;
        _finishWaitTicks = 0;
        _pendingStrokeSync = false;
        _lastFallbackSendSec = _tickCounter;
        _lastVibeSecond = -1;
        _lastAlertVibeSec = -1;
        _isFalseStartPenalized = false;
        _isBleRowerReady = false;
        _isWaitingForReadyOrHost = false;
        _isRaceEngaged = false;
        _isBotDuel = false;
        _botStartMode = "first_stroke";
        _isRaceBlePrewarmed = false;
        _raceStartWatchdogSec = 0;
        _pendingFinalRank = 1;
        _pendingFinalPodium = [] as Array<Dictionary>;
        _privateRoomAutoJoining = false;
        _privateRoomPollInFlight = false;

        if (_view != null) {
            (_view as RowerView).resetRaceSessionDisplay();
        }
    }

    //! Called when leaving STATE_FINISHED back to STATE_MENU (or STATE_FLUTTER_FTMS_WAIT in Mode 2).
    public function exitFinishedToMenu() as Void {
        if (_operatingMode == OP_MODE_2_FLUTTER_RX) {
            resetRaceState();
            _raceMode = "solo";
            if (_device != null && !_model.isFlutterReceiverReconnecting) {
                _model.connectionState = RowerDataModel.STATE_CONNECTED_FLUTTER_FTMS;
                if (_view != null) {
                    showFlutterLiveScreen();
                }
                return;
            }
            disconnect();
            startAutoDetectMode();
            if (_view != null) {
                (_view as RowerView).setAppState(RowerView.STATE_MENU);
            }
            return;
        }
        resetRaceState();
        _raceMode = "race";
        if (_view != null) {
            (_view as RowerView).setAppState(RowerView.STATE_MENU);
        }
        rearmAutoDetectIfIdle();
    }

    public function activateBleMode() as Void {
        _operatingMode = OP_MODE_1_AUTONOMOUS;
        _autoScanActive = false;
        _flutterReconnectActive = false;
        _connectingToFlutterBroadcast = false;
        _isWristMode = false;
        _wristEstimator.stop();
        _isManualDisconnect = false;
        if (_model.connectionState == RowerDataModel.STATE_CONNECTED_WRIST ||
            _model.connectionState == RowerDataModel.STATE_CONNECTED_FLUTTER_FTMS) {
            _model.connectionState = RowerDataModel.STATE_DISCONNECTED;
            _model.deviceName = I18n.getText("BLE_SCAN_SHORT");
        }
        if (!_profilesRegistered) {
            registerProfiles();
        } else if (_model.connectionState == RowerDataModel.STATE_DISCONNECTED) {
            startScan();
        }
        WatchUi.requestUpdate();
    }

    public function onWristStrokeDetected() as Void {
        onModelUpdated();
    }

    public function applyWristDistanceCalibration(actualDistM as Number, estimatedDistM as Number) as Float {
        return _wristEstimator.applyPostSessionDistanceCalibration(actualDistM, estimatedDistM);
    }

    // =========================================================================
    // 1. BLE PROFILE REGISTRATION, SCANNING & SMARTROW V3 HANDSHAKE (rower.iq)
    // =========================================================================

    //! Register FTMS (0x1826 + 0x2AD1 + 0x2AD3) and SmartRow Direct (0x1234) BLE profiles (2 profiles max)
    public function registerProfiles() as Void {
        if (_isWristMode && !_autoScanActive && !_flutterReconnectActive) {
            return;
        }
        registerProfilesInternal(false);
    }

    private function registerProfilesInternal(silentAutoScan as Boolean) as Void {
        if (_profilesRegistered) {
            if (silentAutoScan) {
                startSilentFlutterScan();
            } else if (_model.connectionState == RowerDataModel.STATE_DISCONNECTED && !_isManualDisconnect) {
                startScan();
            }
            return;
        }
        _pendingProfiles = 2;
        _profileWaitTicks = 0;
        try {
            BluetoothLowEnergy.registerProfile(_ftmsProfileDef);
        } catch (e) {
            System.println("BLE registerProfile FTMS error: " + e.getErrorMessage());
            _pendingProfiles -= 1;
        }
        try {
            BluetoothLowEnergy.registerProfile(_smartRowProfileDef);
        } catch (e) {
            System.println("BLE registerProfile SmartRow error: " + e.getErrorMessage());
            _pendingProfiles -= 1;
        }
        _profilesRegistered = true;
        if (_pendingProfiles <= 0) {
            if (silentAutoScan) {
                startSilentFlutterScan();
            } else if (!_isWristMode && _model.connectionState == RowerDataModel.STATE_DISCONNECTED && !_isManualDisconnect) {
                startScan();
            }
        }
    }

    //! Start scanning only after GATT profiles are registered
    public function onProfileRegister(uuid as BluetoothLowEnergy.Uuid, status as BluetoothLowEnergy.Status) as Void {
        if (_pendingProfiles > 0) {
            _pendingProfiles -= 1;
        }
        if (_pendingProfiles <= 0 && !_isManualDisconnect) {
            if (_autoScanActive || _flutterReconnectActive) {
                startSilentFlutterScan();
            } else if (!_isWristMode && _model.connectionState == RowerDataModel.STATE_DISCONNECTED) {
                startScan();
            }
        }
    }

    //! Scan BLE silencieux en arriere-plan vers le broadcast FTMS Flutter (ne bloque jamais l'UI ni la saisie PIN,
    //! et ne perturbe pas un enregistrement .fit en cours lors d'une micro-coupure Mode 2).
    private function startSilentFlutterScan() as Void {
        _bleWriteBusy = false;
        _bleBusyTicks = 0;
        _stateWatchdogTicks = 0;
        try {
            BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_SCANNING);
        } catch (e) {
            System.println("BLE silent Flutter scan error: " + e.getErrorMessage());
        }
    }

    public function startScan() as Void {
        if (_isWristMode) {
            return;
        }
        _isManualDisconnect = false;
        _isRaceBlePrewarmed = false;
        _raceStartWatchdogSec = 0;
        _bleWriteBusy = false;
        _bleBusyTicks = 0;
        _cccdSubscribed = false;
        _secondsWithoutData = 0;
        _stateWatchdogTicks = 0;
        if (_device != null) {
            try {
                BluetoothLowEnergy.unpairDevice(_device as BluetoothLowEnergy.Device);
            } catch (e) {
            }
            _device = null;
            _srWriteChar = null;
            _ftmsCtrlChar = null;
            _ftmsTrainingStatusChar = null;
            _activeDataChar = null;
        }
        _statusCccdSubscribed = false;
        _model.connectionState = RowerDataModel.STATE_SCANNING;
        _model.deviceName = I18n.getText("PRE_SEARCH_SUB");
        try {
            BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_SCANNING);
        } catch (e) {
            System.println("BLE startScan error: " + e.getErrorMessage());
        }
        WatchUi.requestUpdate();
    }

    public function stopScan() as Void {
        try {
            BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_OFF);
        } catch (e) {
        }
    }

    public function disconnect() as Void {
        stopPrivateRoomWaitTimer();
        _isManualDisconnect = true;
        _autoScanActive = false;
        _flutterReconnectActive = false;
        _connectingToFlutterBroadcast = false;
        _lastPairedName = null;
        _bleWriteBusy = false;
        _bleBusyTicks = 0;
        _cccdSubscribed = false;
        _statusCccdSubscribed = false;
        stopScan();
        if (_device != null) {
            try {
                BluetoothLowEnergy.unpairDevice(_device as BluetoothLowEnergy.Device);
            } catch (e) {
            }
            _device = null;
            _srWriteChar = null;
            _ftmsCtrlChar = null;
            _ftmsTrainingStatusChar = null;
            _activeDataChar = null;
        }
        _model.isFlutterReceiverReconnecting = false;
        if (!_isWristMode) {
            _model.connectionState = RowerDataModel.STATE_DISCONNECTED;
        }
    }

    public function stopWristEstimator() as Void {
        _wristEstimator.stop();
    }

    public function onScanResults(scanResults as BluetoothLowEnergy.Iterator) as Void {
        // 1. Mode detection automatique silencieuse ou reconnexion Mode 2 :
        //    filtrage STRICT sur le broadcast Flutter RowerRace (ignore les rameurs physiques FTMS)
        if (_autoScanActive || _flutterReconnectActive || _operatingMode == OP_MODE_2_FLUTTER_RX) {
            for (var fRes = scanResults.next(); fRes != null; fRes = scanResults.next()) {
                if (fRes instanceof BluetoothLowEnergy.ScanResult) {
                    var fsr = fRes as BluetoothLowEnergy.ScanResult;
                    if (isRowerRaceFlutterBroadcast(fsr)) {
                        connectToFlutterBroadcast(fsr);
                        return;
                    }
                }
            }
            return;
        }

        // 2. Mode rameur BLE physique classique (Concept2 / SmartRow / Domyos...)
        var firstMatch = null;
        for (var res = scanResults.next(); res != null; res = scanResults.next()) {
            if (res instanceof BluetoothLowEnergy.ScanResult) {
                var sr = res as BluetoothLowEnergy.ScanResult;
                var name = sr.getDeviceName();
                var matched = isMatchingRower(sr);
                var uuidList = "";
                var uuids = sr.getServiceUuids();
                if (uuids != null) {
                    for (var u = uuids.next(); u != null; u = uuids.next()) {
                        if (u instanceof BluetoothLowEnergy.Uuid) {
                            uuidList += (u as BluetoothLowEnergy.Uuid).toString() + " ";
                        }
                    }
                }
                System.println("BLE Scan: name=" + (name != null ? name : "<null>") + " rssi=" + sr.getRssi() + " uuids=[" + uuidList + "] match=" + matched);
                if (matched) {
                    if (_lastPairedName != null && name != null && name.equals(_lastPairedName)) {
                        connectToScanResult(sr);
                        return;
                    }
                    if (firstMatch == null) {
                        firstMatch = sr;
                    }
                }
            }
        }
        if (firstMatch != null) {
            connectToScanResult(firstMatch as BluetoothLowEnergy.ScanResult);
        }
    }

    private function connectToFlutterBroadcast(sr as BluetoothLowEnergy.ScanResult) as Void {
        if (_operatingMode == OP_MODE_1_AUTONOMOUS) {
            stopScan();
            return;
        }
        stopScan();
        _connectingToFlutterBroadcast = true;
        _stateWatchdogTicks = 0;
        var name = sr.getDeviceName();
        _lastPairedName = (name != null && name.length() > 0) ? name : "RowerRace FTMS";
        try {
            _device = BluetoothLowEnergy.pairDevice(sr);
        } catch (e) {
            System.println("BLE pair Flutter broadcast error: " + e.getErrorMessage());
            _connectingToFlutterBroadcast = false;
            if (_autoScanActive || _flutterReconnectActive) {
                startSilentFlutterScan();
            }
        }
        WatchUi.requestUpdate();
    }

    private function connectToScanResult(sr as BluetoothLowEnergy.ScanResult) as Void {
        stopScan();
        var name = sr.getDeviceName();
        _model.deviceName = (name != null && name.length() > 0) ? name : I18n.getText("BLE_ROWER_DEFAULT");
        _lastPairedName = _model.deviceName;
        _model.connectionState = RowerDataModel.STATE_CONNECTING;
        _stateWatchdogTicks = 0;
        try {
            _device = BluetoothLowEnergy.pairDevice(sr);
        } catch (e) {
            System.println("BLE pairDevice error: " + e.getErrorMessage());
            startScan();
        }
        WatchUi.requestUpdate();
    }

    //! Universal BLE Rower detection (ported from rower.iq): FTMS (0x1826), SmartRow (0x1234), and 50+ brands
    public function isMatchingRower(sr as BluetoothLowEnergy.ScanResult) as Boolean {
        var uuids = sr.getServiceUuids();
        if (uuids != null) {
            for (var uuid = uuids.next(); uuid != null; uuid = uuids.next()) {
                if (uuid instanceof BluetoothLowEnergy.Uuid) {
                    var u = uuid as BluetoothLowEnergy.Uuid;
                    var uStr = u.toString().toUpper();
                    if (u.equals(FTMS_SERVICE_UUID) || u.equals(SMARTROW_SERVICE_UUID) ||
                        uStr.find("1826") != null || uStr.find("1234") != null) {
                        return true;
                    }
                }
            }
        }

        var name = sr.getDeviceName();
        if (name != null) {
            var upper = name.toUpper();
            if (upper.find("ROW") != null ||
                upper.find("ERG") != null ||
                upper.find("FTMS") != null ||
                upper.find("SMART") != null ||
                upper.find("WATER") != null ||
                upper.find("S4") != null ||
                upper.find("COMMODULE") != null ||
                upper.find("SR") == 0 ||
                upper.find("WR") == 0 ||
                upper.find("SR-") != null ||
                upper.find("SR_") != null ||
                upper.find("SR ") != null ||
                upper.find("WR-") != null ||
                upper.find("WR_") != null ||
                upper.find("WR ") != null ||
                upper.find("PULLEY") != null ||
                upper.find("POULIE") != null ||
                upper.equals("SR") ||
                upper.equals("WR") ||
                upper.find("PM5") != null ||
                upper.find("CONCEPT") != null ||
                upper.find("VOWVIT") != null ||
                upper.find("V-W") != null ||
                upper.find("VW3") != null ||
                upper.find("MERACH") != null ||
                upper.find("MRK") != null ||
                upper.find("MR-") != null ||
                upper.find("NOVAROW") != null ||
                upper.find("DOMYOS") != null ||
                upper.find("SKILLROW") != null ||
                upper.find("EXR") != null ||
                upper.find("FITSHOW") != null ||
                upper.find("FS-") != null ||
                upper.find("ICONSOLE") != null ||
                upper.find("KINOMAP") != null ||
                upper.find("KINO") != null ||
                upper.find("SPAX") != null ||
                upper.find("JOROTO") != null ||
                upper.find("YESOUL") != null ||
                upper.find("RP3") != null ||
                upper.find("XEBEX") != null ||
                upper.find("FDF") != null ||
                upper.find("ROGUE") != null ||
                upper.find("PIROWFLO") != null ||
                upper.find("COXSWAIN") != null ||
                upper.find("WHIPR") != null ||
                upper.find("KETTLER") != null ||
                upper.find("TUNTURI") != null ||
                upper.find("SCHWINN") != null ||
                upper.find("PROFORM") != null ||
                upper.find("NORDIC") != null ||
                upper.find("AVIRON") != null ||
                upper.find("HYDROW") != null ||
                upper.find("SKANDIKA") != null ||
                upper.find("SPORTPLUS") != null ||
                upper.find("CHRISTOPEIT") != null ||
                upper.find("FINNLO") != null ||
                upper.find("HAMMER") != null ||
                upper.find("MAXXUS") != null ||
                upper.find("TAURUS") != null ||
                upper.find("YOSUDA") != null ||
                upper.find("DRIPEX") != null ||
                upper.find("KINGSMITH") != null ||
                upper.find("MOBI") != null ||
                upper.find("TOORX") != null ||
                upper.find("INSPORTLINE") != null ||
                upper.find("HEUBOZEN") != null) {
                return true;
            }
        }
        return false;
    }

    public function onConnectedStateChanged(device as BluetoothLowEnergy.Device, state as BluetoothLowEnergy.ConnectionState) as Void {
        if (state == BluetoothLowEnergy.CONNECTION_STATE_CONNECTED) {
            stopScan();

            // Priorite absolue au Mode 1 si l'utilisateur a verrouille un PIN pendant la connexion BLE
            if (_connectingToFlutterBroadcast && _operatingMode == OP_MODE_1_AUTONOMOUS) {
                _connectingToFlutterBroadcast = false;
                try {
                    BluetoothLowEnergy.unpairDevice(device);
                } catch (eUnpair) {
                }
                return;
            }

            _device = device;
            _bleWriteBusy = false;
            _bleBusyTicks = 0;
            _cccdSubscribed = false;
            _statusCccdSubscribed = false;
            _secondsWithoutData = 0;
            _stateWatchdogTicks = 0;
            _noCharTicks = 0;

            // Bascule automatique en Mode 2 : Recepteur FTMS RowerRace (desactive poignet + REST sync)
            if (_connectingToFlutterBroadcast || _operatingMode == OP_MODE_2_FLUTTER_RX) {
                var wasReconnecting = _flutterReconnectActive;
                _connectingToFlutterBroadcast = false;
                _autoScanActive = false;
                _flutterReconnectActive = false;
                _operatingMode = OP_MODE_2_FLUTTER_RX;
                _isWristMode = false;
                _wristEstimator.stop();
                stopPrivateRoomWaitTimer();
                _syncManager.resetSyncState();
                _raceMode = "solo";
                _model.setFlutterFtmsConnected(_lastPairedName);
                setupConnectedDevice(device);
                if (!wasReconnecting && _view != null && !isSessionActive()) {
                    triggerApprovalVibe();
                    (_view as RowerView).showSuccess(I18n.getText("MODE2_FTMS_CONNECTED"), 2);
                    showFlutterLiveScreen();
                }
                WatchUi.requestUpdate();
                return;
            }

            _model.onBleConnected();
            setupConnectedDevice(device);

            // Pre-fetch next race info & user career profile
            fetchLobbyRace();
            _syncManager.fetchUserProfile(_userId);
        } else {
            _device = null;
            _srWriteChar = null;
            _ftmsCtrlChar = null;
            _ftmsTrainingStatusChar = null;
            _activeDataChar = null;
            _bleWriteBusy = false;
            _bleBusyTicks = 0;
            _cccdSubscribed = false;
            _statusCccdSubscribed = false;
            _srPacketQueue = [] as Array<ByteArray>;
            _srHandshakeState = 0;
            _srChallengeRequested = false;
            _srRxBuffer = "";
            _srV3LockTicks = 0;

            // Resilience aux micro-coupures BLE en Mode 2 : NE PAS interrompre l'enregistrement .fit !
            if (_operatingMode == OP_MODE_2_FLUTTER_RX && !_isManualDisconnect) {
                _connectingToFlutterBroadcast = false;
                _flutterReconnectActive = true;
                _model.isFlutterReceiverReconnecting = true;
                startSilentFlutterScan();
                WatchUi.requestUpdate();
                return;
            }

            // Si echec de connexion pendant l'auto-detection silencieuse : rester transparent en Mode 1
            if (_autoScanActive && _connectingToFlutterBroadcast) {
                _connectingToFlutterBroadcast = false;
                startSilentFlutterScan();
                WatchUi.requestUpdate();
                return;
            }

            _model.connectionState = RowerDataModel.STATE_DISCONNECTED;
            if (!_isManualDisconnect) {
                startScan();
            }
        }
        WatchUi.requestUpdate();
    }

    private function setupConnectedDevice(device as BluetoothLowEnergy.Device) as Void {
        var ftmsService = device.getService(FTMS_SERVICE_UUID);
        var srService = device.getService(SMARTROW_SERVICE_UUID);

        if (ftmsService == null || srService == null) {
            try {
                var services = device.getServices();
                if (services != null) {
                    for (var s = services.next(); s != null; s = services.next()) {
                        if (s instanceof BluetoothLowEnergy.Service) {
                            var srv = s as BluetoothLowEnergy.Service;
                            var u = srv.getUuid();
                            if (u != null) {
                                var uStr = u.toString().toUpper();
                                if (u.equals(FTMS_SERVICE_UUID) || uStr.find("1826") != null) {
                                    ftmsService = srv;
                                } else if (u.equals(SMARTROW_SERVICE_UUID) || uStr.find("1234") != null) {
                                    srService = srv;
                                }
                            }
                        }
                    }
                }
            } catch (e) {
                System.println("BLE getServices iterate error: " + e.getErrorMessage());
            }
        }

        // 1. Process FTMS Service (0x1826)
        if (ftmsService != null) {
            if (_operatingMode == OP_MODE_2_FLUTTER_RX) {
                _model.connectionState = RowerDataModel.STATE_CONNECTED_FLUTTER_FTMS;
            } else {
                _model.connectionState = RowerDataModel.STATE_CONNECTED_FTMS;
            }
            var dataChar = ftmsService.getCharacteristic(FTMS_ROWER_DATA_UUID);
            var statusChar = ftmsService.getCharacteristic(FTMS_TRAINING_STATUS_UUID);
            if (dataChar == null || statusChar == null) {
                try {
                    var chars = ftmsService.getCharacteristics();
                    if (chars != null) {
                        for (var c = chars.next(); c != null; c = chars.next()) {
                            if (c instanceof BluetoothLowEnergy.Characteristic) {
                                var ch = c as BluetoothLowEnergy.Characteristic;
                                var cu = ch.getUuid();
                                if (cu != null) {
                                    var cuStr = cu.toString().toUpper();
                                    if (dataChar == null && (cu.equals(FTMS_ROWER_DATA_UUID) || cuStr.find("2AD1") != null)) {
                                        dataChar = ch;
                                    } else if (statusChar == null && (cu.equals(FTMS_TRAINING_STATUS_UUID) || cuStr.find("2AD3") != null)) {
                                        statusChar = ch;
                                    }
                                }
                            }
                        }
                    }
                } catch (e) {
                }
            }
            _activeDataChar = dataChar;
            _ftmsTrainingStatusChar = statusChar;
            _ftmsCtrlChar = ftmsService.getCharacteristic(FTMS_CONTROL_POINT_UUID);
            if (_activeDataChar != null) {
                enableDataNotifications();
            }
            return;
        }

        // 2. Process WaterRower SmartRow Direct Pulley Service (0x1234)
        if (srService != null) {
            _model.connectionState = RowerDataModel.STATE_CONNECTED_SMARTROW;
            _srWriteChar = srService.getCharacteristic(SMARTROW_WRITE_UUID);
            var srData = srService.getCharacteristic(SMARTROW_DATA_UUID);
            if (srData == null || _srWriteChar == null) {
                try {
                    var chars2 = srService.getCharacteristics();
                    if (chars2 != null) {
                        for (var c2 = chars2.next(); c2 != null; c2 = chars2.next()) {
                            if (c2 instanceof BluetoothLowEnergy.Characteristic) {
                                var ch2 = c2 as BluetoothLowEnergy.Characteristic;
                                var cu2 = ch2.getUuid();
                                if (cu2 != null) {
                                    var cuStr = cu2.toString().toUpper();
                                    if (cu2.equals(SMARTROW_DATA_UUID) || cuStr.find("1236") != null) {
                                        srData = ch2;
                                    } else if (cu2.equals(SMARTROW_WRITE_UUID) || cuStr.find("1235") != null) {
                                        _srWriteChar = ch2;
                                    }
                                }
                            }
                        }
                    }
                } catch (e) {
                }
            }
            _activeDataChar = srData;
            if (_activeDataChar != null) {
                enableDataNotifications();
            }
            if (_srWriteChar != null && _srHandshakeState == 0) {
                initSmartRowDirect();
            }
            return;
        }
    }

    private function enableDataNotifications() as Void {
        if (_activeDataChar == null || _bleWriteBusy) {
            return;
        }
        var cccd = (_activeDataChar as BluetoothLowEnergy.Characteristic).getDescriptor(BluetoothLowEnergy.cccdUuid());
        if (cccd == null) {
            try {
                var descs = (_activeDataChar as BluetoothLowEnergy.Characteristic).getDescriptors();
                if (descs != null) {
                    for (var d = descs.next(); d != null; d = descs.next()) {
                        if (d instanceof BluetoothLowEnergy.Descriptor) {
                            var desc = d as BluetoothLowEnergy.Descriptor;
                            var du = desc.getUuid();
                            if (du != null && (du.equals(BluetoothLowEnergy.cccdUuid()) || du.toString().toUpper().find("2902") != null)) {
                                cccd = desc;
                                break;
                            }
                        }
                    }
                }
            } catch (e) {
            }
        }
        if (cccd != null) {
            try {
                _bleWriteBusy = true;
                _bleBusyTicks = 0;
                cccd.requestWrite([0x01, 0x00]b);
            } catch (e) {
                _bleWriteBusy = false;
                System.println("CCCD write error: " + e.getErrorMessage());
            }
        }
    }

    private function enableTrainingStatusNotifications() as Void {
        if (_ftmsTrainingStatusChar == null || _bleWriteBusy) {
            return;
        }
        var cccd = (_ftmsTrainingStatusChar as BluetoothLowEnergy.Characteristic).getDescriptor(BluetoothLowEnergy.cccdUuid());
        if (cccd != null) {
            try {
                _bleWriteBusy = true;
                _bleBusyTicks = 0;
                cccd.requestWrite([0x01, 0x00]b);
            } catch (e) {
                _bleWriteBusy = false;
                System.println("TrainingStatus CCCD write error: " + e.getErrorMessage());
            }
        }
    }

    private function requestFlutterTrainingStatusRead() as Void {
        if (_ftmsTrainingStatusChar == null || _bleWriteBusy) {
            return;
        }
        try {
            _bleWriteBusy = true;
            _bleBusyTicks = 0;
            (_ftmsTrainingStatusChar as BluetoothLowEnergy.Characteristic).requestRead();
        } catch (e) {
            _bleWriteBusy = false;
            System.println("TrainingStatus read error: " + e.getErrorMessage());
        }
    }

    public function onDescriptorWrite(descriptor as BluetoothLowEnergy.Descriptor, status as BluetoothLowEnergy.Status) as Void {
        _bleWriteBusy = false;
        _bleBusyTicks = 0;
        if (status == BluetoothLowEnergy.STATUS_SUCCESS) {
            var parentChar = descriptor.getCharacteristic();
            var parentUuid = (parentChar != null) ? parentChar.getUuid() : null;
            var isTrainingStatus = (parentUuid != null &&
                (parentUuid.equals(FTMS_TRAINING_STATUS_UUID) || parentUuid.toString().toUpper().find("2AD3") != null));

            if (isTrainingStatus) {
                _statusCccdSubscribed = true;
                // Lire immediatement l'etat courant de la course Flutter (utile en cas de connexion ou reconnexion en plein milieu)
                requestFlutterTrainingStatusRead();
                return;
            }

            _cccdSubscribed = true;

            // Mode 2 : apres abonnement a 0x2AD1 (Rower Data), s'abonner a 0x2AD3 (Training Status / cycle de vie)
            if (_operatingMode == OP_MODE_2_FLUTTER_RX) {
                if (_ftmsTrainingStatusChar != null && !_statusCccdSubscribed) {
                    enableTrainingStatusNotifications();
                }
                return;
            }

            // Send initial SmartRow wake/init sequence once notifications are enabled (ported from rower.iq)
            if (_model.connectionState == RowerDataModel.STATE_CONNECTED_SMARTROW) {
                initSmartRowDirect();
            }
            // Rameur connecté : notifier l'athlète et aiguiller selon le statut d'enregistrement
            triggerApprovalVibe();
            if (_view != null) {
                var v = _view as RowerView;
                if (v.getAppState() == RowerView.STATE_SCANNING) {
                    if (_raceMode.equals("solo")) {
                        v.showSuccess(I18n.getText("BLE_CONNECTED_TOAST"), 2);
                        launchSessionNow();
                    } else {
                        v.showSuccess(I18n.getText("BLE_CONNECTED_TOAST"), 2);
                        v.setAppState(RowerView.STATE_MENU);
                    }
                } else {
                    v.showSuccess(I18n.getText("BLE_CONNECTED_TOAST"), 2);
                }
            }
        } else {
            _cccdSubscribed = false;
        }
    }

    public function onCharacteristicRead(char as BluetoothLowEnergy.Characteristic, status as BluetoothLowEnergy.Status, value as ByteArray) as Void {
        _bleWriteBusy = false;
        _bleBusyTicks = 0;
        if (status != BluetoothLowEnergy.STATUS_SUCCESS) {
            return;
        }
        var uuid = char.getUuid();
        var uuidStr = (uuid != null) ? uuid.toString().toUpper() : "";
        if ((uuid != null && uuid.equals(FTMS_TRAINING_STATUS_UUID)) || uuidStr.find("2AD3") != null) {
            handleFlutterTrainingStatus(value);
        }
    }

    public function onCharacteristicWrite(char as BluetoothLowEnergy.Characteristic, status as BluetoothLowEnergy.Status) as Void {
        _bleWriteBusy = false;
        _bleBusyTicks = 0;
        if (_srPacketQueue.size() > 0) {
            var nextPacket = _srPacketQueue[0];
            _srPacketQueue = _srPacketQueue.slice(1, null) as Array<ByteArray>;
            executeSmartRowWrite(nextPacket);
        }
    }

    private function initSmartRowDirect() as Void {
        _srHandshakeState = 1;
        _srChallengeRequested = false;
        _srRxBuffer = "";
        _srV3LockTicks = 0;
        _srPacketQueue = [] as Array<ByteArray>;
        // Send SmartRow INIT_COMMANDS: "$\r" wake ping followed by "V@\r" version inquiry
        sendSmartRowPacket([0x24, 0x0D]b);
        sendSmartRowPacket([0x56, 0x40, 0x0D]b);
    }

    private function sendSmartRowPacket(bytes as ByteArray) as Void {
        if (_srWriteChar == null) {
            return;
        }
        if (_bleWriteBusy) {
            _srPacketQueue.add(bytes);
            return;
        }
        executeSmartRowWrite(bytes);
    }

    private function executeSmartRowWrite(bytes as ByteArray) as Void {
        if (_srWriteChar == null) {
            return;
        }
        try {
            _bleWriteBusy = true;
            _bleBusyTicks = 0;
            (_srWriteChar as BluetoothLowEnergy.Characteristic).requestWrite(bytes, {:writeType => BluetoothLowEnergy.WRITE_TYPE_DEFAULT});
        } catch (e) {
            _bleWriteBusy = false;
            System.println("SR write err: " + e.getErrorMessage());
        }
    }

    private function sendSmartRowWakePing() as Void {
        sendSmartRowPacket([0x24]b); // '$' single byte poll keep-alive (rower.iq)
    }

    public function resetRowerHardware() as Void {
        if (_model.connectionState == RowerDataModel.STATE_CONNECTED_SMARTROW && _srWriteChar != null) {
            _bleWriteBusy = false;
            sendSmartRowPacket([0x0D, 0x56, 0x40, 0x0D]b);
        } else if (_model.connectionState == RowerDataModel.STATE_CONNECTED_FTMS && _ftmsCtrlChar != null && !_bleWriteBusy) {
            try {
                _bleWriteBusy = true;
                _bleBusyTicks = 0;
                (_ftmsCtrlChar as BluetoothLowEnergy.Characteristic).requestWrite([0x01]b, {:writeType => BluetoothLowEnergy.WRITE_TYPE_DEFAULT});
            } catch (e) {
                _bleWriteBusy = false;
            }
        }
    }

    public function onCharacteristicChanged(char as BluetoothLowEnergy.Characteristic, value as ByteArray) as Void {
        _secondsWithoutData = 0;
        _cccdSubscribed = true;
        var uuid = char.getUuid();
        try {
            var uuidStr = (uuid != null) ? uuid.toString().toUpper() : "";
            if ((uuid != null && uuid.equals(FTMS_ROWER_DATA_UUID)) || uuidStr.find("2AD1") != null) {
                _model.parseFtmsRowerData(value);
                onModelUpdated();
            } else if ((uuid != null && uuid.equals(FTMS_TRAINING_STATUS_UUID)) || uuidStr.find("2AD3") != null) {
                handleFlutterTrainingStatus(value);
            } else if ((uuid != null && uuid.equals(SMARTROW_DATA_UUID)) || uuidStr.find("1236") != null) {
                handleSmartRowNotification(value);
            }
        } catch (e) {
            System.println("BLE packet parse error: " + e.getErrorMessage());
        }
    }

    //! Synchronise automatiquement le cycle de vie de l'activite .fit sur la montre en Mode 2
    //! a partir des trames FTMS Training Status (0x2AD3) diffusees par l'application Flutter RowerRace.
    public function handleFlutterTrainingStatus(value as ByteArray) as Void {
        if (_operatingMode != OP_MODE_2_FLUTTER_RX || value.size() < 3) {
            return;
        }
        var nextLifecycle = value[2] & 0xFF;
        var targetDist = 0;
        if (value.size() >= 5) {
            targetDist = (value[3] & 0xFF) | ((value[4] & 0xFF) << 8);
        }
        var liveRank = (value.size() >= 6) ? (value[5] & 0xFF) : 0;

        _flutterLifecycleState = nextLifecycle;
        if (targetDist > 0) {
            _targetDistance = targetDist;
        }
        if (_view != null) {
            var v = _view as RowerView;
            v.setFlutterLifecycleState(nextLifecycle);
            if (_targetDistance > 0) {
                v.setLobbyInfo(0, 1, _targetDistance);
            }
            if (liveRank > 0) {
                v.setRaceMode("race");
                v.setLiveRank(liveRank, 1, 0, 0, 0);
            } else {
                v.setRaceMode("solo");
            }
        }

        if (nextLifecycle == FLUTTER_STATE_RACING) {
            if (_session == null && !_activityStatus.equals("in_progress")) {
                startFlutterFtmsFitSession();
            } else if (_activityStatus.equals("paused")) {
                resumeSession();
            }
        } else if (nextLifecycle == FLUTTER_STATE_PAUSED) {
            if (_activityStatus.equals("in_progress")) {
                pauseSession();
            }
        } else if (nextLifecycle == FLUTTER_STATE_FINISHED) {
            if (_session != null || _activityStatus.equals("in_progress") || _activityStatus.equals("paused")) {
                finishAndAutoSaveFlutterFtmsSession();
            }
        } else if (nextLifecycle == FLUTTER_STATE_ABANDONED) {
            if (_session != null || _activityStatus.equals("in_progress") || _activityStatus.equals("paused")) {
                if (_model.totalDistance > 0 || _model.elapsedTime >= 5) {
                    enterFinishSaveMenu();
                } else {
                    discardSession();
                    showFlutterLiveScreen();
                }
            }
        } else {
            // FLUTTER_STATE_WAITING / FLUTTER_STATE_COUNTDOWN : on reste sur l'ecran course live (chrono a 0, pilote par Flutter)
            if (!isSessionActive() && _view != null) {
                var stW = (_view as RowerView).getAppState();
                if (stW != RowerView.STATE_FINISHED && stW != RowerView.STATE_SAVE_MENU && stW != RowerView.STATE_RACING) {
                    showFlutterLiveScreen();
                }
            }
        }
        WatchUi.requestUpdate();
    }

    //! Demarre automatiquement la session ActivityRecording (.fit) en Mode 2 sans estimation poignet ni synchro REST.
    private function startFlutterFtmsFitSession() as Void {
        _wristEstimator.stop();
        _activityStatus = "in_progress";
        _progressPercent = 0.0f;
        _model.startWorkout();
        _activityId = "ftms_rx_" + Time.now().value();

        if (_session != null) {
            try {
                if ((_session as ActivityRecording.Session).isRecording()) {
                    (_session as ActivityRecording.Session).stop();
                }
                (_session as ActivityRecording.Session).discard();
            } catch (exClean) {
            }
            _session = null;
            _sensorLogger = null;
            clearWristFitFields();
        }

        try {
            _wristTraceLevel = 0;
            _sensorLogger = null;
            var sessionOpts = {
                :name => I18n.getText("ACTIVITY_NAME_FTMS_RX"),
                :sport => Activity.SPORT_ROWING,
                :subSport => Activity.SUB_SPORT_INDOOR_ROWING
            } as Dictionary<Symbol, Object>;
            _session = ActivityRecording.createSession(sessionOpts as Dictionary);
            createFitFields();
            (_session as ActivityRecording.Session).start();
        } catch (ex) {
            System.println("Mode 2 ActivityRecording start error: " + ex.getErrorMessage());
        }

        vibrateGo();
        if (_view != null) {
            var view = _view as RowerView;
            view.resetRacePages();
            view.updateRowerData(_model, _model.totalDistance, 0.0f);
            view.setAppState(RowerView.STATE_RACING);
        }
    }

    //! Arrete et sauvegarde automatiquement l'activite .fit a la ligne d'arrivee en Mode 2.
    private function finishAndAutoSaveFlutterFtmsSession() as Void {
        populateFitSessionFields();
        if (_session != null) {
            try {
                if ((_session as ActivityRecording.Session).isRecording()) {
                    (_session as ActivityRecording.Session).stop();
                }
                (_session as ActivityRecording.Session).save();
            } catch (e) {
                System.println("Mode 2 FIT save error: " + e.getErrorMessage());
            }
            _session = null;
            _sensorLogger = null;
            clearWristFitFields();
        }
        _model.workoutStarted = false;
        _model.isPaused = false;
        _activityStatus = "completed";
        _activityId = "";
        triggerApprovalVibe();
        if (_view != null) {
            var view = _view as RowerView;
            var finalRank = (view.getCurrentRank() > 0) ? view.getCurrentRank() : 1;
            view.showSuccess(I18n.getText("MODE2_FIT_SAVED"), 3);
            view.setFinishResultsEx(finalRank, [] as Array<Dictionary>, false);
        }
    }

    //! Detect whether a SmartRow telemetry frame still has V3-obfuscated distance bytes (0x40..0x49 '@'-'I')
    public static function isSmartRowV3LockedFrame(bytes as ByteArray) as Boolean {
        var size = bytes.size();
        if (size < 6) {
            return false;
        }
        var i = 0;
        while (i <= size - 6) {
            var b0 = bytes[i];
            var isRec = (b0 == 0x61 || b0 == 0x62 || b0 == 0x63 || b0 == 0x64 ||
                         b0 == 0x65 || b0 == 0x66 || b0 == 0x78 || b0 == 0x79 || b0 == 0x7A);
            if (isRec && (i == 0 || bytes[i - 1] == 0x0D || bytes[i - 1] == 0x0A)) {
                for (var k = 1; k <= 5; k++) {
                    var dk = bytes[i + k];
                    if (dk >= 0x40 && dk <= 0x49) {
                        return true;
                    }
                }
                return false;
            }
            i++;
        }
        return false;
    }

    //! Validate SmartRow V3 KEYLOCK=XXXXXXXX challenge checksum and compute \r<4 hex>\r unlock packet
    public static function computeSmartRowKeylockResponse(challenge as String) as ByteArray? {
        if (challenge.length() < 16) {
            return null;
        }
        var sub14 = challenge.substring(0, 14);
        var checksumStr = challenge.substring(14, 16);
        if (sub14 == null || checksumStr == null) {
            return null;
        }
        var keyChars = sub14.toCharArray();
        var sum = 0;
        for (var i = 0; i < keyChars.size(); i++) {
            sum += keyChars[i].toNumber();
        }
        var expectedChecksum = sum & 0xFF;
        var actualChecksum = parseHex(checksumStr);
        if (actualChecksum != expectedChecksum) {
            return null;
        }

        var seedStr = challenge.substring(10, 14);
        var seed = (seedStr != null) ? parseHex(seedStr) : -1;
        if (seed < 0) {
            return null;
        }

        // V3 challenge response: ((seed * 17923) / 256) & 0xFFFF
        var respVal = (((seed.toLong() * 17923L) / 256L).toNumber()) & 0xFFFF;
        var r = new [4] as Array<Number>;
        for (var j = 3; j >= 0; j--) {
            var nib = respVal & 0x0F;
            r[j] = (nib < 10) ? (48 + nib) : (87 + nib);
            respVal = respVal >> 4;
        }
        return [0x0D, r[0], r[1], r[2], r[3], 0x0D]b;
    }

    public static function parseHex(str as String) as Number {
        var chars = str.toUpper().toCharArray();
        var val = 0;
        for (var i = 0; i < chars.size(); i++) {
            var c = chars[i].toNumber();
            var d = (c >= 48 && c <= 57) ? (c - 48) : ((c >= 65 && c <= 70) ? (c - 55) : -1);
            if (d < 0) {
                return -1;
            }
            val = (val << 4) | d;
        }
        return val;
    }

    private function handleSmartRowNotification(value as ByteArray) as Void {
        var size = value.size();
        if (size <= 0) {
            return;
        }

        // Accumulate printable ASCII across split BLE notifications so fragmented V3 / KEYLOCK= messages match reliably
        var chars = new [size] as Array<Char>;
        var charLen = 0;
        for (var i = 0; i < size; i++) {
            var b = value[i];
            if (b >= 0x20 && b <= 0x7E) {
                chars[charLen] = b.toChar();
                charLen++;
            }
        }
        var msgStr = (charLen > 0) ? StringUtil.charArrayToString(chars.slice(0, charLen) as Array<Char>) : "";
        if (msgStr.length() > 0) {
            _srRxBuffer = _srRxBuffer + msgStr;
            if (_srRxBuffer.length() > 96) {
                var cut = _srRxBuffer.substring(_srRxBuffer.length() - 96, _srRxBuffer.length());
                _srRxBuffer = (cut != null) ? cut : "";
            }
        }

        // 1. V3 KEYLOCK challenge (e.g. "KEYLOCK=C2D70BB1") - supports fragmented BLE chunks
        var keylockIdx = _srRxBuffer.find("KEYLOCK=");
        if (keylockIdx != null) {
            var rem = _srRxBuffer.substring(keylockIdx, _srRxBuffer.length());
            if (rem != null) {
                if (rem.length() >= 16) {
                    var after = (rem.length() > 16) ? rem.substring(16, rem.length()) : "";
                    _srRxBuffer = (after != null) ? after : "";
                    handleSmartRowKeylock(rem);
                    return;
                } else if (rem.find("\r") == null && rem.find("\n") == null) {
                    // Wait for next BLE notification chunk to complete 16-char KEYLOCK challenge
                    return;
                } else {
                    _srRxBuffer = "";
                    sendSmartRowPacket([0x23]b);
                    return;
                }
            }
        }

        // 2. Version reply from pulley: e.g. "SmartRow 'V3.10'" -> request KEYLOCK challenge '#'
        if (_srRxBuffer.find("V3") != null && !_srChallengeRequested) {
            _srChallengeRequested = true;
            _srHandshakeState = 2;
            _srRxBuffer = "";
            sendSmartRowPacket([0x23]b); // '#' = CHALLENGE_REQUEST
            if (msgStr.find("V3") != null) {
                return;
            }
        }

        // 3. Regular SmartRow telemetry frames (a..f, x..z)
        // Crucial: if bytes 1..5 are 0x40..0x49, pulley is STILL V3-locked! Set _srHandshakeState = 2!
        if (isSmartRowV3LockedFrame(value)) {
            _srHandshakeState = 2;
            _srV3LockTicks += 1;
            // Anti-deadlock: si la poulie est verrouillée, réessayer le challenge '#' si non demandé ou si verrouillée depuis >= 2 ticks
            if (!_srChallengeRequested || (_srV3LockTicks >= 2 && _srPacketQueue.size() == 0 && !_bleWriteBusy)) {
                _srChallengeRequested = true;
                sendSmartRowPacket([0x23]b);
            }
        } else if (size >= 6) {
            var hasValidRec = false;
            for (var vi = 0; vi <= size - 6; vi++) {
                var vb = value[vi];
                if (vb == 0x61 || vb == 0x62 || vb == 0x63 || vb == 0x64 ||
                    vb == 0x65 || vb == 0x66 || vb == 0x78 || vb == 0x79 || vb == 0x7A) {
                    if (vi == 0 || value[vi - 1] == 0x0D || value[vi - 1] == 0x0A) {
                        hasValidRec = true;
                        break;
                    }
                }
            }
            if (hasValidRec) {
                _srHandshakeState = 3;
                _srV3LockTicks = 0;
            }
        }

        _model.parseSmartRowBytes(value);
        onModelUpdated();
    }

    private function handleSmartRowKeylock(challenge as String) as Void {
        var unlockPacket = computeSmartRowKeylockResponse(challenge);
        if (unlockPacket == null) {
            sendSmartRowPacket([0x23]b); // '#' = retry challenge
            return;
        }
        _srHandshakeState = 3;
        _srChallengeRequested = false;
        _srV3LockTicks = 0;
        sendSmartRowPacket(unlockPacket as ByteArray);
    }

    public function getSmartRowHandshakeState() as Number {
        return _srHandshakeState;
    }

    //! 1Hz BLE health & SmartRow keep-alive watchdog (ported from rower.iq)
    private function onBleWatchdogTick() as Void {
        // 1. Auto-detection Flutter PERMANENTE (relance periodique du scan, jamais coupee) + garde-fou de connexion
        if (_autoScanActive && _operatingMode == OP_MODE_AUTO_DETECT) {
            if (_pendingProfiles > 0) {
                _profileWaitTicks += 1;
                if (_profileWaitTicks >= 4) {
                    _pendingProfiles = 0;
                    startSilentFlutterScan();
                }
                return;
            }
            if (_connectingToFlutterBroadcast) {
                _stateWatchdogTicks += 1;
                if (_stateWatchdogTicks >= FLUTTER_CONNECT_TIMEOUT_SEC) {
                    _stateWatchdogTicks = 0;
                    _connectingToFlutterBroadcast = false;
                    if (_device != null) {
                        try {
                            BluetoothLowEnergy.unpairDevice(_device as BluetoothLowEnergy.Device);
                        } catch (eU) {
                        }
                        _device = null;
                    }
                    startSilentFlutterScan();
                }
                return;
            }
            _autoScanElapsedSec += 1;
            if (_autoScanElapsedSec >= AUTO_SCAN_RESTART_SEC) {
                _autoScanElapsedSec = 0;
                stopScan();
                startSilentFlutterScan();
            }
            return;
        }

        // 2. Watchdog Mode 2 (Recepteur FTMS Flutter) : reconnexion transparente sans interrompre .fit + CCCD 0x2AD3
        if (_operatingMode == OP_MODE_2_FLUTTER_RX) {
            if (_bleWriteBusy) {
                _bleBusyTicks += 1;
                if (_bleBusyTicks >= 2) {
                    _bleWriteBusy = false;
                    _bleBusyTicks = 0;
                }
            }
            if (_flutterReconnectActive && _device == null && !_isManualDisconnect) {
                _stateWatchdogTicks += 1;
                if (_stateWatchdogTicks >= 15) {
                    _stateWatchdogTicks = 0;
                    stopScan();
                    startSilentFlutterScan();
                }
                return;
            }
            if (_device != null) {
                _secondsWithoutData += 1;
                if (_activeDataChar == null) {
                    setupConnectedDevice(_device as BluetoothLowEnergy.Device);
                } else if (!_cccdSubscribed && (_secondsWithoutData % 3 == 0) && !_bleWriteBusy) {
                    enableDataNotifications();
                } else if (_cccdSubscribed && _ftmsTrainingStatusChar != null && !_statusCccdSubscribed && (_secondsWithoutData % 3 == 0) && !_bleWriteBusy) {
                    enableTrainingStatusNotifications();
                }
            }
            return;
        }

        if (_isWristMode) {
            return;
        }
        if (_bleWriteBusy) {
            _bleBusyTicks += 1;
            if (_bleBusyTicks >= 2) {
                _bleWriteBusy = false;
                _bleBusyTicks = 0;
                if (_srPacketQueue.size() > 0) {
                    var nextPacket = _srPacketQueue[0];
                    _srPacketQueue = _srPacketQueue.slice(1, null) as Array<ByteArray>;
                    executeSmartRowWrite(nextPacket);
                }
            }
        }

        if (_pendingProfiles > 0) {
            _profileWaitTicks += 1;
            if (_profileWaitTicks >= 4) {
                _pendingProfiles = 0;
            }
        }
        if (_pendingProfiles <= 0 && _profilesRegistered && _device == null && !_isManualDisconnect &&
            _model.connectionState == RowerDataModel.STATE_DISCONNECTED) {
            startScan();
            return;
        }

        if (_device != null && _activeDataChar == null) {
            setupConnectedDevice(_device as BluetoothLowEnergy.Device);
            _noCharTicks += 1;
            if (_noCharTicks >= 12) {
                _noCharTicks = 0;
                startScan();
                return;
            }
        }

        if (_model.connectionState == RowerDataModel.STATE_CONNECTING) {
            _stateWatchdogTicks += 1;
            if (_device != null) {
                setupConnectedDevice(_device as BluetoothLowEnergy.Device);
            }
            if (_stateWatchdogTicks >= 15) {
                startScan();
            }
            return;
        } else if (_model.connectionState == RowerDataModel.STATE_SCANNING) {
            _stateWatchdogTicks += 1;
            if (_stateWatchdogTicks >= 20) {
                _stateWatchdogTicks = 0;
                stopScan();
                try {
                    BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_SCANNING);
                } catch (e) {
                }
            }
            return;
        }

        if (_model.isConnected()) {
            _secondsWithoutData += 1;

            if ((_activeDataChar == null || (_model.connectionState == RowerDataModel.STATE_CONNECTED_SMARTROW && _srWriteChar == null)) && _device != null) {
                setupConnectedDevice(_device as BluetoothLowEnergy.Device);
            }

            // Retry subscribing notifications every 4s if no data has arrived yet
            if ((!_cccdSubscribed || _secondsWithoutData >= 4) && (_secondsWithoutData % 4 == 0) && _activeDataChar != null && !_bleWriteBusy) {
                enableDataNotifications();
            }

            if (_model.connectionState == RowerDataModel.STATE_CONNECTED_SMARTROW) {
                if (_srHandshakeState < 3) {
                    _srV3LockTicks += 1;
                    if (_secondsWithoutData >= 3 && (_secondsWithoutData % 3 == 0) && _srPacketQueue.size() == 0 && !_bleWriteBusy) {
                        // Re-initialize SmartRow if no telemetry frames have arrived yet
                        initSmartRowDirect();
                    } else if (_srV3LockTicks >= 3 && (_srV3LockTicks % 3 == 0) && _srPacketQueue.size() == 0 && !_bleWriteBusy) {
                        // Retry KEYLOCK '#' request without wiping buffer
                        _srChallengeRequested = true;
                        _srHandshakeState = 2;
                        sendSmartRowPacket([0x23]b);
                    }
                } else {
                    if (_secondsWithoutData >= 2 && (_secondsWithoutData % 2 == 0) && _srPacketQueue.size() == 0 && !_bleWriteBusy) {
                        sendSmartRowWakePing();
                    }
                }

                // Déblocage automatique SmartRow : si connecté mais aucune donnée reçue au bout de 12s
                // avant le début de séance (aucun coup de rame ni distance enregistrée), sauf si compte à rebours en cours
                var isCdActive = (_view != null && (_view as RowerView).getCountdown() <= 15 && (_view as RowerView).getCountdown() > 0);
                if (!isCdActive && _secondsWithoutData >= 12 && !_model.hasStartedRowing && _model.strokeCount == 0 && _model.totalDistance == 0) {
                    _secondsWithoutData = 0;
                    System.println("SmartRow watchdog: 12s sans donnees, relance automatique du BLE...");
                    if (_view != null) {
                        (_view as RowerView).showSuccess(I18n.getText("BLE_RECONNECTING_ROWER"), 2);
                    }
                    autoRecoverStalledBle();
                    return;
                }
            }
        }
    }

    //! Déblocage automatique en cas de blocage GATT initial SmartRow (soft reset propre et rescan)
    public function autoRecoverStalledBle() as Void {
        _srPacketQueue = [] as Array<ByteArray>;
        _srHandshakeState = 0;
        _srChallengeRequested = false;
        _srRxBuffer = "";
        _srV3LockTicks = 0;
        _noCharTicks = 0;
        _secondsWithoutData = 0;
        stopScan();
        startScan();
    }

    public function getSecondsWithoutData() as Number {
        return _secondsWithoutData;
    }

    //! Pré-réveil doux et transparent à T-3s avant le départ (aucun unpair, réarmement instantané)
    public function prepareForRaceStart() as Void {
        if (_isRaceBlePrewarmed) {
            return;
        }
        _isRaceBlePrewarmed = true;
        _secondsWithoutData = 0;
        _bleWriteBusy = false;
        _bleBusyTicks = 0;
        _srPacketQueue = [] as Array<ByteArray>;
        _srRxBuffer = "";
        _srChallengeRequested = false;

        if (_model.connectionState == RowerDataModel.STATE_CONNECTED_SMARTROW) {
            sendSmartRowWakePing();
        } else if (_model.connectionState == RowerDataModel.STATE_CONNECTED_FTMS) {
            if (_ftmsCtrlChar != null) {
                try {
                    _bleWriteBusy = true;
                    _bleBusyTicks = 0;
                    (_ftmsCtrlChar as BluetoothLowEnergy.Characteristic).requestWrite([0x07]b, {:writeType => BluetoothLowEnergy.WRITE_TYPE_DEFAULT});
                } catch (e) {
                    _bleWriteBusy = false;
                }
            }
        }
        if (!_cccdSubscribed && _activeDataChar != null && !_bleWriteBusy) {
            enableDataNotifications();
        }
    }

    public function isRaceBlePrewarmed() as Boolean {
        return _isRaceBlePrewarmed;
    }

    // =========================================================================
    // 2. UNIFIED 1HZ TICK, RACE ORCHESTRATION & TELEMETRY SYNC
    // =========================================================================

    public function onOneSecondTick() as Void {
        _tickCounter += 1;
        // Mode 2 (Recepteur FTMS Flutter) : ni estimation poignet, ni shadow mode, ni synchro REST backend
        if (_operatingMode == OP_MODE_2_FLUTTER_RX) {
            if (_wristEstimator.isRunning()) {
                _wristEstimator.stop();
            }
            _model.onOneSecondTick();
            onBleWatchdogTick();
            if (_view != null) {
                var vMode2 = _view as RowerView;
                var st2 = vMode2.getAppState();
                if (st2 == RowerView.STATE_RACING && _activityStatus.equals("in_progress")) {
                    if (_session != null && (_session as ActivityRecording.Session).isRecording()) {
                        populateFitRecordFields();
                        if ((_tickCounter % 5) == 0) {
                            populateFitSessionFields();
                        }
                    }
                    var netD2 = _model.totalDistance;
                    var prog2 = (_targetDistance > 0) ? (netD2.toFloat() / _targetDistance.toFloat()) : 0.0f;
                    if (prog2 > 1.0f) { prog2 = 1.0f; }
                    _progressPercent = prog2;
                    vMode2.updateRowerData(_model, netD2, prog2);
                }
            }
            WatchUi.requestUpdate();
            return;
        }

        _syncManager.onOneSecondTick();
        // Same drag factor for everybody in a race (fair power); player setting applies in solo
        _wristEstimator.setRaceLocked(_raceMode.equals("race"));
        if (_isWristMode) {
            var shouldRunWrist = (_view != null && isWristActiveAppState((_view as RowerView).getAppState()));
            if (shouldRunWrist && !_wristEstimator.isRunning()) {
                _wristEstimator.start();
            } else if (!shouldRunWrist && _wristEstimator.isRunning()) {
                _wristEstimator.stop();
            }
            if (_wristEstimator.isRunning()) {
                _wristEstimator.onOneSecondTick();
            }
        } else {
            // Shadow mode: while a BLE rower is connected and rowing, the wrist estimator runs in
            // parallel (never published) to log the wrist-vs-BLE power gap for calibration
            var bleRowing = _model.workoutStarted &&
                (_model.connectionState == RowerDataModel.STATE_CONNECTED_FTMS ||
                 _model.connectionState == RowerDataModel.STATE_CONNECTED_SMARTROW);
            if (bleRowing && !_wristEstimator.isRunning()) {
                _wristEstimator.startShadow();
            } else if (!bleRowing && _wristEstimator.isShadowMode()) {
                _wristEstimator.stop();
            }
            if (_wristEstimator.isShadowMode()) {
                _wristEstimator.onOneSecondTick();
            }
        }
        _model.onOneSecondTick();
        onBleWatchdogTick();

        if (_view == null) {
            return;
        }
        var view = _view as RowerView;
        var state = view.getAppState();

        // Détection automatique d'un salon privé ouvert (toutes les 3s dès l'ouverture sur accueil/menu)
        if (UserManager.isPaired() && !UserManager.isGuestSession() &&
            (state == RowerView.STATE_WELCOME ||
             state == RowerView.STATE_MENU ||
             state == RowerView.STATE_ROWER_MODE_CHOICE ||
             state == RowerView.STATE_REMEMBER_CHOICE ||
             state == RowerView.STATE_PRIVATE_ROOM_PROMPT)) {
            if (_privateRoomPollTick == 0 || (_privateRoomPollTick % 3) == 0) {
                if (!_privateRoomPollInFlight) {
                    _privateRoomPollInFlight = true;
                    _syncManager.fetchActivePrivateRoom();
                }
            }
            _privateRoomPollTick += 1;
        } else {
            _privateRoomPollTick = 0;
        }

        // Update race progress if dead-reckoning advanced distance
        if (state == RowerView.STATE_RACING || state == RowerView.STATE_LATE_JOIN) {
            // Write 1Hz continuous telemetry and 5s summary refresh to .FIT activity file
            if (_activityStatus.equals("in_progress") && _session != null && (_session as ActivityRecording.Session).isRecording()) {
                populateFitRecordFields();
                if ((_tickCounter % 5) == 0) {
                    populateFitSessionFields();
                }
            }

            // Hot-retry automatique au départ de course : si en STATE_RACING mais aucune donnée sur les 3 premières secondes
            if (_activityStatus.equals("in_progress") && _model.strokeRate == 0 && _model.instantPower == 0 && _model.totalDistance == 0) {
                _raceStartWatchdogSec += 1;
                if (_raceStartWatchdogSec <= 3 && !_bleWriteBusy) {
                    if (_model.connectionState == RowerDataModel.STATE_CONNECTED_SMARTROW) {
                        sendSmartRowWakePing();
                    } else if (_model.connectionState == RowerDataModel.STATE_CONNECTED_FTMS && _ftmsCtrlChar != null) {
                        try {
                            _bleWriteBusy = true;
                            _bleBusyTicks = 0;
                            (_ftmsCtrlChar as BluetoothLowEnergy.Characteristic).requestWrite([0x07]b, {:writeType => BluetoothLowEnergy.WRITE_TYPE_DEFAULT});
                        } catch (e) {
                            _bleWriteBusy = false;
                        }
                    }
                }
            } else {
                _raceStartWatchdogSec = 0;
            }

            if (_isFalseStartPenalized) {
                var isRowerStopped = (_model.strokeRate == 0 && _model.instantPower == 0);
                if (isRowerStopped) {
                    _isFalseStartPenalized = false;
                    view.setFalseStartLocked(false);
                    _model.reTareToZero();
                    _model.elapsedTime = _model.getSessionTimerSec();
                    vibrateGo();
                } else {
                    // Section 5.3 : La course démarre officiellement sans lui (chrono de pénalité tourne, mais distance bloquée à 0 m)
                    _model.reTareToZero();
                    _model.totalDistance = 0;
                    _model.strokeCount = 0;
                    _model.elapsedTime = _model.getSessionTimerSec();
                    view.setFalseStartLocked(true);
                    view.showWarning(I18n.getText("WARN_MISSED_START"), 2);
                    vibrateContinuousAlert();
                    view.updateRowerData(_model, 0, 0.0f);
                }
            } else if (!updateProgressAndCheckFinish()) {
                if (_activityStatus.equals("in_progress") && _raceMode.equals("race") && _activityId.length() > 0) {
                    var secSinceSend = _tickCounter - _lastFallbackSendSec;
                    if ((_pendingStrokeSync && secSinceSend >= 1) || (secSinceSend >= 2 && (_model.totalDistance != _lastSentDistance || _model.totalDistance > 0 || _model.instantPower > 0))) {
                        _pendingStrokeSync = false;
                        _lastSentDistance = _model.totalDistance;
                        _lastFallbackSendSec = _tickCounter;
                        _syncManager.syncActivity(
                            _activityId, _userId, UserManager.getDisplayPseudo(), _raceMode,
                            _activityStatus, _targetDistance, _model,
                            _model.deviceName, false
                        );
                    }
                }
            }
        }

        // Post-race screen stays open until the player explicitly exits (no automatic timeout exit).
        // Countdown & synchronous 5s start management
        if (state == RowerView.STATE_LOBBY || state == RowerView.STATE_WAITING_START || state == RowerView.STATE_COUNTDOWN_5S) {
            var isPriv = isInPrivateRace();
            if (!_isWaitingForReadyOrHost && !isPriv) {
                view.decrementCountdown();
            } else if (isPriv && view.getCountdown() > 0 && view.getCountdown() <= 15) {
                view.decrementCountdown();
            }
            var cd = view.getCountdown();

            if (_tickCounter % 3 == 0) {
                _syncManager.fetchNextRace();
            }

            // En mode montre déconnectée (estimation FTMS), envoyer l'état au serveur dès la préparation
            // afin d'obtenir l'autorisation explicite d'entrée en compétition — SAUF en mode départ
            // au premier coup de rame où l'on attend le premier coup physique.
            var isFirstStrokeWait = isFirstStrokeAutoStartMode();
            if (_isWristMode && !isFirstStrokeWait && !_isBleRowerReady && _isRaceEngaged && _activityId.length() > 0) {
                _isBleRowerReady = true;
                _syncManager.notifyRoomReadyWithSource(_activityId, true, _userId, "garmin_wrist", true);
                view.setWaitingStatusMessage(I18n.getText("BLE_READY_WAIT_START"));
            }

            var isRowing = (_model.strokeRate > 0 || _model.instantPower > 0);

            // Départ strictement piloté par le serveur en ligne (public, privé, duels bots).
            // Seul le solo hors-ligne pur peut démarrer au premier coup de rame.
            var isPureOfflineSolo = (!_isRaceEngaged && (_raceMode.equals("solo") || _activityId.find("solo_") != null));
            if (isPureOfflineSolo && isRowing && _activityStatus.equals("waiting")) {
                handleRaceStartTrigger(view, false);
                return;
            }

            if (isFirstStrokeWait && isRowing && _isRaceEngaged && _activityStatus.equals("waiting") && _activityId.length() > 0) {
                view.setFalseStartLocked(false);
                _isWaitingForReadyOrHost = false;
                handleRaceStartTrigger(view, true);
                _syncManager.syncActivity(
                    _activityId, _userId, UserManager.getDisplayPseudo(), _raceMode,
                    "in_progress", _targetDistance, _model, _model.deviceName, false
                );
                return;
            }

            if (!_isBleRowerReady && isRowing && _activityId.length() > 0) {
                _isBleRowerReady = true;
                _syncManager.notifyRoomReadyWithSource(
                    _activityId, true, _userId,
                    _isWristMode ? "garmin_wrist" : "garmin",
                    _isWristMode
                );
                view.setWaitingStatusMessage(I18n.getText("BLE_READY_WAIT_START"));
            }
            if (!isFirstStrokeWait && (_isWaitingForReadyOrHost || (cd <= 15 && cd > 0)) && isRowing) {
                view.setFalseStartLocked(true);
                view.showWarning(I18n.getText("WARN_FALSE_START"), 2);
                vibrateContinuousAlert();
            } else if (!isRowing && view.isFalseStartLocked() && !_isFalseStartPenalized) {
                view.setFalseStartLocked(false);
            }

            if (cd <= 3 && cd > 0) {
                _isWaitingForReadyOrHost = false;
                prepareForRaceStart();
                if (state != RowerView.STATE_COUNTDOWN_5S) {
                    view.set5sCountdown(cd);
                    view.setAppState(RowerView.STATE_COUNTDOWN_5S);
                    vibrateSingleTick(false);
                } else {
                    view.set5sCountdown(cd);
                    vibrateSingleTick(false);
                }
            } else if (cd > 3) {
                _isRaceBlePrewarmed = false;
            }
            // Note: aucun départ local sur cd <= 0 ! La montre attend obligatoirement le signal RUNNING du serveur.
        }


        // Poll host approval status every 2s while in STATE_PENDING_APPROVAL
        if (state == RowerView.STATE_PENDING_APPROVAL) {
            if (_tickCounter % 2 == 0 && _activityId.length() > 0) {
                _syncManager.checkApprovalStatus(_activityId, _userId);
            }
        }

        WatchUi.requestUpdate();
    }

    private function triggerApprovalVibe() as Void {
        try {
            if (Attention has :vibrate) {
                Attention.vibrate([
                    new Attention.VibeProfile(80, 200),
                    new Attention.VibeProfile(0, 100),
                    new Attention.VibeProfile(100, 350)
                ]);
            }
        } catch (e) {
        }
    }

    private function triggerRejectVibe() as Void {
        try {
            if (Attention has :vibrate) {
                Attention.vibrate([
                    new Attention.VibeProfile(100, 400)
                ]);
            }
        } catch (e) {
        }
    }

    private function vibrateSingleTick(isGo as Boolean) as Void {
        var nowSec = System.getTimer() / 1000;
        if (nowSec == _lastVibeSecond) {
            return;
        }
        _lastVibeSecond = nowSec;
        if (isGo) {
            vibrateGo();
        } else {
            vibrateShort();
        }
    }

    private function vibrateShort() as Void {
        try {
            if (Attention has :vibrate) {
                Attention.vibrate([new Attention.VibeProfile(65, 140)]);
            }
        } catch (e) {
        }
    }

    private function vibrateGo() as Void {
        try {
            if (Attention has :vibrate) {
                Attention.vibrate([new Attention.VibeProfile(100, 450)]);
            }
        } catch (e) {
        }
    }

    public function vibrateVictory() as Void {
        try {
            if (Attention has :vibrate) {
                Attention.vibrate([
                    new Attention.VibeProfile(100, 250),
                    new Attention.VibeProfile(0, 100),
                    new Attention.VibeProfile(100, 350),
                    new Attention.VibeProfile(0, 100),
                    new Attention.VibeProfile(100, 600)
                ]);
            }
        } catch (e) {
        }
    }

    private function vibrateContinuousAlert() as Void {
        var nowSec = System.getTimer() / 1000;
        if (nowSec == _lastAlertVibeSec) {
            return;
        }
        _lastAlertVibeSec = nowSec;
        try {
            if (Attention has :playTone) {
                Attention.playTone(Attention.TONE_LOUD_BEEP);
            }
        } catch (e) {
        }
        try {
            if (Attention has :vibrate) {
                Attention.vibrate([
                    new Attention.VibeProfile(100, 700),
                    new Attention.VibeProfile(0, 100),
                    new Attention.VibeProfile(100, 200)
                ]);
            }
        } catch (e) {
        }
    }

    private function handleRaceStartTrigger(view as RowerView, isRowing as Boolean) as Void {
        _isFalseStartPenalized = false;
        view.setFalseStartLocked(false);
        vibrateSingleTick(true);
        launchRaceFromWaiting();
    }

    private function createFitFields() as Void {
        if (_session == null) {
            return;
        }
        var sess = _session as ActivityRecording.Session;
        try {
            // Session Summary Fields (MESG_TYPE_SESSION: 16/16 max, 42/256 bytes)
            _fitFieldRaceRank = sess.createField("race_rank", 0, FitContributor.DATA_TYPE_UINT16, {
                :mesgType => FitContributor.MESG_TYPE_SESSION,
                :units => "pos"
            });
            _fitFieldRacePoints = sess.createField("race_points", 1, FitContributor.DATA_TYPE_UINT32, {
                :mesgType => FitContributor.MESG_TYPE_SESSION,
                :units => "pts"
            });
            _fitFieldOfficialDist = sess.createField("official_distance", 2, FitContributor.DATA_TYPE_UINT32, {
                :mesgType => FitContributor.MESG_TYPE_SESSION,
                :units => "m"
            });
            _fitFieldAvgPace = sess.createField("avg_split_500m", 3, FitContributor.DATA_TYPE_STRING, {
                :mesgType => FitContributor.MESG_TYPE_SESSION,
                :count => 8,
                :units => ""
            });
            _fitFieldAvgPower = sess.createField("avg_power", 4, FitContributor.DATA_TYPE_UINT16, {
                :mesgType => FitContributor.MESG_TYPE_SESSION,
                :units => "W"
            });
            _fitFieldMaxPower = sess.createField("max_power", 5, FitContributor.DATA_TYPE_UINT16, {
                :mesgType => FitContributor.MESG_TYPE_SESSION,
                :units => "W"
            });
            _fitFieldAvgCadence = sess.createField("avg_cadence", 6, FitContributor.DATA_TYPE_UINT8, {
                :mesgType => FitContributor.MESG_TYPE_SESSION,
                :units => "spm"
            });
            _fitFieldMaxCadence = sess.createField("max_cadence", 7, FitContributor.DATA_TYPE_UINT8, {
                :mesgType => FitContributor.MESG_TYPE_SESSION,
                :units => "spm"
            });
            _fitFieldTargetDist = sess.createField("target_distance", 18, FitContributor.DATA_TYPE_UINT32, {
                :mesgType => FitContributor.MESG_TYPE_SESSION,
                :units => "m"
            });
            _fitFieldAvgForce = sess.createField("avg_force", 19, FitContributor.DATA_TYPE_UINT16, {
                :mesgType => FitContributor.MESG_TYPE_SESSION,
                :units => "N"
            });
            _fitFieldMaxForce = sess.createField("max_force", 20, FitContributor.DATA_TYPE_UINT16, {
                :mesgType => FitContributor.MESG_TYPE_SESSION,
                :units => "N"
            });
            _fitFieldAvgWork = sess.createField("avg_work", 21, FitContributor.DATA_TYPE_FLOAT, {
                :mesgType => FitContributor.MESG_TYPE_SESSION,
                :units => "J"
            });
            _fitFieldTotalEnergy = sess.createField("total_energy", 22, FitContributor.DATA_TYPE_UINT16, {
                :mesgType => FitContributor.MESG_TYPE_SESSION,
                :units => "kJ"
            });
            _fitFieldAvgHandleLen = sess.createField("avg_handle_length", 23, FitContributor.DATA_TYPE_UINT8, {
                :mesgType => FitContributor.MESG_TYPE_SESSION,
                :units => "cm"
            });
            _fitFieldAvgQuality = sess.createField("avg_stroke_quality", 24, FitContributor.DATA_TYPE_UINT8, {
                :mesgType => FitContributor.MESG_TYPE_SESSION,
                :units => "%"
            });
            _fitFieldTotalStrokes = sess.createField("total_strokes", 25, FitContributor.DATA_TYPE_UINT16, {
                :mesgType => FitContributor.MESG_TYPE_SESSION,
                :units => "str"
            });

            // Continuous Record Charts (MESG_TYPE_RECORD: 10/16 max, 20/256 bytes)
            _fitFieldRecPower = sess.createField("power", 8, FitContributor.DATA_TYPE_UINT16, {
                :mesgType => FitContributor.MESG_TYPE_RECORD,
                :units => "W"
            });
            _fitFieldRecCadence = sess.createField("stroke_rate", 9, FitContributor.DATA_TYPE_UINT8, {
                :mesgType => FitContributor.MESG_TYPE_RECORD,
                :units => "spm"
            });
            _fitFieldRecPace = sess.createField("instant_pace", 10, FitContributor.DATA_TYPE_UINT16, {
                :mesgType => FitContributor.MESG_TYPE_RECORD,
                :units => "s"
            });
            _fitFieldRecDistance = sess.createField("distance", 11, FitContributor.DATA_TYPE_UINT32, {
                :mesgType => FitContributor.MESG_TYPE_RECORD,
                :units => "m"
            });
            _fitFieldRecStrokes = sess.createField("stroke_count", 12, FitContributor.DATA_TYPE_UINT16, {
                :mesgType => FitContributor.MESG_TYPE_RECORD,
                :units => "str"
            });
            _fitFieldRecForce = sess.createField("stroke_force", 13, FitContributor.DATA_TYPE_UINT16, {
                :mesgType => FitContributor.MESG_TYPE_RECORD,
                :units => "N"
            });
            _fitFieldRecWork = sess.createField("stroke_work", 14, FitContributor.DATA_TYPE_FLOAT, {
                :mesgType => FitContributor.MESG_TYPE_RECORD,
                :units => "J"
            });
            _fitFieldRecHandleLength = sess.createField("handle_length", 15, FitContributor.DATA_TYPE_UINT8, {
                :mesgType => FitContributor.MESG_TYPE_RECORD,
                :units => "cm"
            });
            _fitFieldRecQuality = sess.createField("stroke_quality", 16, FitContributor.DATA_TYPE_UINT8, {
                :mesgType => FitContributor.MESG_TYPE_RECORD,
                :units => "%"
            });
            _fitFieldRecRank = sess.createField("live_rank", 17, FitContributor.DATA_TYPE_UINT8, {
                :mesgType => FitContributor.MESG_TYPE_RECORD,
                :units => "pos"
            });

            clearWristFitFields();
            if (_wristTraceLevel >= 1) {
                _fitFieldRecWristSpm = sess.createField("wrist_spm_x10", 26, FitContributor.DATA_TYPE_UINT16, {
                    :mesgType => FitContributor.MESG_TYPE_RECORD,
                    :units => "0.1spm"
                });
                _fitFieldRecWristAEff = sess.createField("wrist_aeff", 27, FitContributor.DATA_TYPE_UINT16, {
                    :mesgType => FitContributor.MESG_TYPE_RECORD,
                    :units => "cm/s2"
                });
                _fitFieldRecWristImpulse = sess.createField("wrist_drive_impulse", 28, FitContributor.DATA_TYPE_UINT16, {
                    :mesgType => FitContributor.MESG_TYPE_RECORD,
                    :units => "cm/s"
                });
                _fitFieldRecWristPeak = sess.createField("wrist_drive_peak", 29, FitContributor.DATA_TYPE_UINT16, {
                    :mesgType => FitContributor.MESG_TYPE_RECORD,
                    :units => "cm/s2"
                });
                _fitFieldRecWristDriveMs = sess.createField("wrist_drive_ms", 30, FitContributor.DATA_TYPE_UINT16, {
                    :mesgType => FitContributor.MESG_TYPE_RECORD,
                    :units => "ms"
                });
                _fitFieldRecWristTilt = sess.createField("wrist_tilt_deg", 31, FitContributor.DATA_TYPE_UINT8, {
                    :mesgType => FitContributor.MESG_TYPE_RECORD,
                    :units => "deg"
                });
            }
        } catch (ex) {
            System.println("FitContributor createField error: " + ex.getErrorMessage());
        }
    }

    private function clearWristFitFields() as Void {
        _fitFieldRecWristSpm = null;
        _fitFieldRecWristAEff = null;
        _fitFieldRecWristImpulse = null;
        _fitFieldRecWristPeak = null;
        _fitFieldRecWristDriveMs = null;
        _fitFieldRecWristTilt = null;
    }

    private function readWristCalibrationTraceLevel() as Number {
        try {
            var v = Properties.getValue("wristCalibrationTrace");
            if (v instanceof Number) {
                var n = v as Number;
                if (n >= 0 && n <= 2) {
                    return n;
                }
            }
        } catch (ex) {
        }
        return 0;
    }

    private function clampUint8(val as Number) as Number {
        if (val < 0) { return 0; }
        if (val > 255) { return 255; }
        return val;
    }

    private function clampUint16(val as Number) as Number {
        if (val < 0) { return 0; }
        if (val > 65535) { return 65535; }
        return val;
    }

    private function isOnlineRaceMode() as Boolean {
        return !_raceMode.equals("solo");
    }

    private function populateFitRecordFields() as Void {
        if (_session == null) {
            return;
        }
        try {
            if (_fitFieldRecPower != null) {
                (_fitFieldRecPower as FitContributor.Field).setData(_model.instantPower);
            }
            if (_fitFieldRecCadence != null) {
                (_fitFieldRecCadence as FitContributor.Field).setData(clampUint8(Math.round(_model.strokeRate).toNumber()));
            }
            if (_fitFieldRecPace != null) {
                var p = _model.instantPace;
                if (p > 0 && p < 1800) {
                    (_fitFieldRecPace as FitContributor.Field).setData(p);
                } else {
                    (_fitFieldRecPace as FitContributor.Field).setData(0);
                }
            }
            if (_fitFieldRecDistance != null) {
                var dist = (_targetDistance > 0 && _model.totalDistance >= _targetDistance) ? _targetDistance : _model.totalDistance;
                (_fitFieldRecDistance as FitContributor.Field).setData(dist);
            }
            if (_fitFieldRecStrokes != null) {
                (_fitFieldRecStrokes as FitContributor.Field).setData(_model.strokeCount);
            }
            if (_fitFieldRecForce != null) {
                (_fitFieldRecForce as FitContributor.Field).setData(_model.force);
            }
            if (_fitFieldRecWork != null) {
                (_fitFieldRecWork as FitContributor.Field).setData(_model.work);
            }
            if (_fitFieldRecHandleLength != null) {
                (_fitFieldRecHandleLength as FitContributor.Field).setData(clampUint8(_model.handleLengthCm));
            }
            if (_fitFieldRecQuality != null) {
                (_fitFieldRecQuality as FitContributor.Field).setData(clampUint8(_model.strokeQuality));
            }
            if (_fitFieldRecRank != null && isOnlineRaceMode() && _view != null) {
                var liveRank = (_view as RowerView).getCurrentRank();
                if (liveRank > 0) {
                    (_fitFieldRecRank as FitContributor.Field).setData(clampUint8(liveRank));
                }
            }
            if (_wristTraceLevel >= 1 && _wristEstimator.isRunning()) {
                if (_fitFieldRecWristSpm != null) {
                    (_fitFieldRecWristSpm as FitContributor.Field).setData(clampUint16(_wristEstimator.getSmoothedSpmX10()));
                }
                if (_fitFieldRecWristAEff != null) {
                    (_fitFieldRecWristAEff as FitContributor.Field).setData(clampUint16(((_wristEstimator.getSmoothedAEff() * 100.0f) + 0.5f).toNumber()));
                }
                if (_fitFieldRecWristImpulse != null) {
                    (_fitFieldRecWristImpulse as FitContributor.Field).setData(clampUint16(((_wristEstimator.getLastDriveImpulseMs() * 100.0f) + 0.5f).toNumber()));
                }
                if (_fitFieldRecWristPeak != null) {
                    (_fitFieldRecWristPeak as FitContributor.Field).setData(clampUint16(((_wristEstimator.getLastDrivePeakMs2() * 100.0f) + 0.5f).toNumber()));
                }
                if (_fitFieldRecWristDriveMs != null) {
                    (_fitFieldRecWristDriveMs as FitContributor.Field).setData(clampUint16(_wristEstimator.getLastDriveMs()));
                }
                if (_fitFieldRecWristTilt != null) {
                    (_fitFieldRecWristTilt as FitContributor.Field).setData(clampUint8((_wristEstimator.getLastTiltDeg() + 0.5f).toNumber()));
                }
            }
        } catch (ex) {
            System.println("FitContributor record setData error: " + ex.getErrorMessage());
        }
    }

    private function populateFitSessionFields() as Void {
        if (_session == null) {
            return;
        }
        try {
            var isOnline = isOnlineRaceMode();
            if (isOnline && _view != null) {
                var finalRank = (_view as RowerView).getCurrentRank();
                if (finalRank > 0) {
                    if (_fitFieldRaceRank != null) {
                        (_fitFieldRaceRank as FitContributor.Field).setData(finalRank);
                    }
                    if (_fitFieldRacePoints != null) {
                        (_fitFieldRacePoints as FitContributor.Field).setData(estimatePointsForRank(finalRank));
                    }
                }
            }
            if (_fitFieldOfficialDist != null) {
                var dist = (_targetDistance > 0 && _model.totalDistance >= _targetDistance) ? _targetDistance : _model.totalDistance;
                (_fitFieldOfficialDist as FitContributor.Field).setData(dist);
            }
            if (_fitFieldTargetDist != null && _targetDistance > 0) {
                (_fitFieldTargetDist as FitContributor.Field).setData(_targetDistance);
            }
            if (_fitFieldAvgPace != null) {
                var avgPaceSec = _model.getEffectiveAvgPace(_model.elapsedTime);
                var formattedPace = "--:--";
                if (avgPaceSec > 0 && avgPaceSec < 3600) {
                    var m = avgPaceSec / 60;
                    var s = avgPaceSec % 60;
                    formattedPace = m.format("%d") + ":" + s.format("%02d");
                }
                (_fitFieldAvgPace as FitContributor.Field).setData(formattedPace);
            }
            if (_fitFieldAvgPower != null) {
                (_fitFieldAvgPower as FitContributor.Field).setData(_model.avgPower);
            }
            if (_fitFieldMaxPower != null) {
                (_fitFieldMaxPower as FitContributor.Field).setData(_model.maxPower);
            }
            var avgSpmRounded = clampUint8(Math.round(_model.avgStrokeRate).toNumber());
            if (_fitFieldAvgCadence != null) {
                (_fitFieldAvgCadence as FitContributor.Field).setData(avgSpmRounded);
            }
            if (_fitFieldMaxCadence != null) {
                var maxSpm = clampUint8(Math.round(_model.maxStrokeRate).toNumber());
                if (maxSpm < avgSpmRounded) {
                    maxSpm = avgSpmRounded;
                }
                (_fitFieldMaxCadence as FitContributor.Field).setData(maxSpm);
            }
            if (_fitFieldAvgForce != null) {
                (_fitFieldAvgForce as FitContributor.Field).setData(_model.avgForce);
            }
            if (_fitFieldMaxForce != null) {
                var maxF = (_model.maxForce >= _model.avgForce) ? _model.maxForce : _model.avgForce;
                (_fitFieldMaxForce as FitContributor.Field).setData(maxF);
            }
            if (_fitFieldAvgWork != null) {
                (_fitFieldAvgWork as FitContributor.Field).setData(_model.avgWork);
            }
            if (_fitFieldTotalEnergy != null) {
                var totalKj = Math.round(_model.totalWorkJ / 1000.0f).toNumber();
                (_fitFieldTotalEnergy as FitContributor.Field).setData(totalKj);
            }
            if (_fitFieldAvgHandleLen != null) {
                (_fitFieldAvgHandleLen as FitContributor.Field).setData(clampUint8(_model.avgHandleLengthCm));
            }
            if (_fitFieldAvgQuality != null) {
                (_fitFieldAvgQuality as FitContributor.Field).setData(clampUint8(_model.avgStrokeQuality));
            }
            if (_fitFieldTotalStrokes != null) {
                (_fitFieldTotalStrokes as FitContributor.Field).setData(_model.strokeCount);
            }
        } catch (ex) {
            System.println("FitContributor setData error: " + ex.getErrorMessage());
        }
    }

    private function estimatePointsForRank(rank as Number) as Number {
        if (rank == 1) { return 100; }
        if (rank == 2) { return 75; }
        if (rank == 3) { return 60; }
        if (rank == 4) { return 50; }
        if (rank == 5) { return 40; }
        return 25;
    }

    private function onModelUpdated() as Void {
        if (_view == null) {
            return;
        }
        var view = _view as RowerView;
        var state = view.getAppState();

        // Mode 2 (Recepteur FTMS Flutter) : rafraichissement temps reel sans envoi REST ni logique serveur
        if (_operatingMode == OP_MODE_2_FLUTTER_RX) {
            var netD = _model.totalDistance;
            var prog = (_targetDistance > 0) ? (netD.toFloat() / _targetDistance.toFloat()) : 0.0f;
            if (prog > 1.0f) { prog = 1.0f; }
            _progressPercent = prog;
            view.updateRowerData(_model, netD, prog);
            WatchUi.requestUpdate();
            return;
        }

        // Détection automatique d'un salon privé ouvert (toutes les 3s dès l'ouverture sur accueil/menu)
        if (UserManager.isPaired() && !UserManager.isGuestSession() &&
            (state == RowerView.STATE_WELCOME ||
             state == RowerView.STATE_MENU ||
             state == RowerView.STATE_ROWER_MODE_CHOICE ||
             state == RowerView.STATE_REMEMBER_CHOICE ||
             state == RowerView.STATE_PRIVATE_ROOM_PROMPT)) {
            if (_privateRoomPollTick == 0 || (_privateRoomPollTick % 3) == 0) {
                if (!_privateRoomPollInFlight) {
                    _privateRoomPollInFlight = true;
                    _syncManager.fetchActivePrivateRoom();
                }
            }
            _privateRoomPollTick += 1;
        } else {
            _privateRoomPollTick = 0;
        }

        // 1. If race is already running (e.g. late join or already started), update state
        if (_activityStatus.equals("in_progress") &&
            (state == RowerView.STATE_WAITING_START || state == RowerView.STATE_COUNTDOWN_5S || state == RowerView.STATE_LOBBY)) {
            var isRowing = (_model.strokeRate > 0 || _model.instantPower > 0);
            handleRaceStartTrigger(view, isRowing);
            state = view.getAppState();
        }

        // 2. Pre-start: tare distance to zero and do not accumulate race distance before green light
        if (state == RowerView.STATE_WAITING_START || state == RowerView.STATE_COUNTDOWN_5S || state == RowerView.STATE_LOBBY) {
            var cd = view.getCountdown();
            var isMoving = (_model.strokeRate > 0 || _model.instantPower > 0 || _model.liveMovementDetected);
            var isFirstStrokeWait = isFirstStrokeAutoStartMode();
            if (isFirstStrokeWait && isMoving && _isRaceEngaged && _activityStatus.equals("waiting") && _activityId.length() > 0) {
                view.setFalseStartLocked(false);
                _isWaitingForReadyOrHost = false;
                handleRaceStartTrigger(view, true);
                _syncManager.syncActivity(
                    _activityId, _userId, UserManager.getDisplayPseudo(), _raceMode,
                    "in_progress", _targetDistance, _model, _model.deviceName, false
                );
                WatchUi.requestUpdate();
                return;
            }
            if (!_isBleRowerReady && isMoving && _isRaceEngaged && _activityId.length() > 0) {
                _isBleRowerReady = true;
                _syncManager.notifyRoomReadyWithSource(
                    _activityId, true, _userId,
                    _isWristMode ? "garmin_wrist" : "garmin",
                    _isWristMode
                );
                view.setWaitingStatusMessage(I18n.getText("BLE_READY_WAIT_START"));
            }
            // Seul le solo hors-ligne pur peut démarrer au premier coup de rame ; en ligne, seul le serveur donne le départ.
            var isPureOfflineSolo = (!_isRaceEngaged && (_raceMode.equals("solo") || _activityId.find("solo_") != null));
            if (isPureOfflineSolo && isMoving && _activityStatus.equals("waiting") && state != RowerView.STATE_COUNTDOWN_5S) {
                handleRaceStartTrigger(view, false);
                return;
            }
            if (!isFirstStrokeWait && (_isWaitingForReadyOrHost || (cd <= 15 && cd > 0)) && isMoving) {
                view.setFalseStartLocked(true);
                view.showWarning(I18n.getText("WARN_FALSE_START"), 2);
                vibrateContinuousAlert();
            } else if (!isMoving && view.isFalseStartLocked() && !_isFalseStartPenalized) {
                view.setFalseStartLocked(false);
            }
            _model.reTareToZero();
            WatchUi.requestUpdate();
            return;
        }

        // 3. Penalty enforcement during racing: block distance at 0m while penalty timer ticks until complete standstill
        if (_isFalseStartPenalized && (state == RowerView.STATE_RACING || state == RowerView.STATE_LATE_JOIN)) {
            if (_model.strokeRate == 0 && _model.instantPower == 0) {
                _isFalseStartPenalized = false;
                view.setFalseStartLocked(false);
                _model.reTareToZero();
                _model.elapsedTime = _model.getSessionTimerSec();
                vibrateGo();
            } else {
                _model.reTareToZero();
                _model.totalDistance = 0;
                _model.strokeCount = 0;
                _model.elapsedTime = _model.getSessionTimerSec();
                view.setFalseStartLocked(true);
                view.showWarning(I18n.getText("WARN_MISSED_START"), 2);
                vibrateContinuousAlert();
                view.updateRowerData(_model, 0, 0.0f);
                WatchUi.requestUpdate();
                return;
            }
        }

        // 3. Active race progress, UI refresh & stroke-by-stroke HTTP telemetry
        if (_activityStatus.equals("in_progress") && (state == RowerView.STATE_RACING || state == RowerView.STATE_LATE_JOIN)) {
            if (updateProgressAndCheckFinish()) {
                return;
            }

            if (_raceMode.equals("race") && _isRaceEngaged && _activityId.length() > 0) {
                if (_model.strokeCount > _lastSentStrokeCount) {
                    _lastSentStrokeCount = _model.strokeCount;
                    _pendingStrokeSync = true;
                }
                var secSinceLastSend = _tickCounter - _lastFallbackSendSec;
                var isFirstLaunchPacket = (_pendingStrokeSync && _lastSentDistance == 0 && _model.totalDistance > 0);
                var shouldSend = false;
                if (isFirstLaunchPacket || (_pendingStrokeSync && secSinceLastSend >= 1)) {
                    shouldSend = true;
                    _pendingStrokeSync = false;
                    _lastSentDistance = _model.totalDistance;
                    _lastFallbackSendSec = _tickCounter;
                } else if ((_model.instantPower > 0 || _model.totalDistance > 0) && secSinceLastSend >= 2) {
                    shouldSend = true;
                    _lastSentDistance = _model.totalDistance;
                    _lastFallbackSendSec = _tickCounter;
                }

                if (shouldSend) {
                    _syncManager.syncActivity(
                        _activityId, _userId, UserManager.getDisplayPseudo(), _raceMode,
                        _activityStatus, _targetDistance, _model,
                        _model.deviceName, false
                    );
                }
            }
        }

        WatchUi.requestUpdate();
    }

    private function updateProgressAndCheckFinish() as Boolean {
        if (_view == null) {
            return false;
        }
        var view = _view as RowerView;
        var netDist = _model.totalDistance;
        if (_targetDistance > 0) {
            _progressPercent = netDist.toFloat() / _targetDistance.toFloat();
            if (_progressPercent > 1.0f) {
                _progressPercent = 1.0f;
            }
        } else {
            _progressPercent = 0.0f;
        }

        view.updateRowerData(_model, netDist, _progressPercent);

        if (_activityStatus.equals("in_progress") && _targetDistance > 0 && netDist >= _targetDistance) {
            var isOnlineRace = (_activityId.length() > 0 && _activityId.find("solo_") == null && (_raceMode.equals("race") || isInPrivateRace()));
            if (isOnlineRace) {
                if (_serverConfirmedFinish) {
                    _finishWaitTicks = 0;
                    _model.forceDistance(_targetDistance);
                    _progressPercent = 1.0f;
                    view.updateRowerData(_model, _targetDistance, 1.0f);
                    vibrateVictory();
                    enterFinishSaveMenu();
                    return true;
                }
                // Online race (public or private): NEVER auto-finish locally on watch estimate.
                // Clamp displayed distance to targetDistance, show "Finalisation..." and keep telemetry flowing
                // until the API explicitly confirms isFinished == true.
                _finishWaitTicks += 1;
                _progressPercent = 1.0f;
                view.updateRowerData(_model, _targetDistance, 1.0f);
                view.showWarning(I18n.getText("WARN_FINALIZING"), 2);
                var secSinceSend = _tickCounter - _lastFallbackSendSec;
                if (secSinceSend >= 1) {
                    _lastSentDistance = _model.totalDistance;
                    _lastFallbackSendSec = _tickCounter;
                    _syncManager.syncActivity(
                        _activityId, _userId, UserManager.getDisplayPseudo(), _raceMode,
                        _activityStatus, _targetDistance, _model,
                        _model.deviceName, false
                    );
                }
                return false;
            }

            // Offline / local solo session: physiological sanity check before local auto-finish
            var minElapsed = (_targetDistance * 100) / 850;
            if (minElapsed < 10) { minElapsed = 10; }
            var minStrokes = (_targetDistance / 25);
            if (minStrokes < 3) { minStrokes = 3; }
            if (_model.elapsedTime >= minElapsed && _model.strokeCount >= minStrokes) {
                _finishWaitTicks = 0;
                _model.forceDistance(_targetDistance);
                _progressPercent = 1.0f;
                view.updateRowerData(_model, _targetDistance, 1.0f);
                vibrateVictory();
                saveAndExitSession();
                return true;
            } else {
                // Aberrant premature finish detected: compute realistic physiological distance and keep racing!
                System.println("Prevented premature finish: netDist=" + netDist + ", elapsed=" + _model.elapsedTime + ", strokes=" + _model.strokeCount);
                var realisticDist = _model.strokeCount * 10;
                if (realisticDist <= 0 || realisticDist >= _targetDistance) {
                    realisticDist = _model.elapsedTime * 5;
                }
                if (realisticDist >= _targetDistance) {
                    realisticDist = _targetDistance - 1;
                }
                _model.forceDistance(realisticDist);
                _progressPercent = _model.totalDistance.toFloat() / _targetDistance.toFloat();
                view.updateRowerData(_model, _model.totalDistance, _progressPercent);
            }
        }
        return false;
    }

    // =========================================================================
    // 3. LOBBY, SOLO, PRIVATE PIN, BOTS & AUTH HANDLERS
    // =========================================================================

    public function isInPrivateRace() as Boolean {
        var viewIsPriv = (_view != null && (_view as RowerView).isPrivateSalon());
        return viewIsPriv || (_activityId != null && (_activityId.find("PRIV_") != null || _activityId.find("solo") != null));
    }

    private function isFirstStrokeAutoStartMode() as Boolean {
        if (!isInPrivateRace() || !_botStartMode.equals("first_stroke")) {
            return false;
        }
        if (_isBotDuel) {
            return true;
        }
        if (_view != null) {
            var gm = (_view as RowerView).getPrivateGameMode();
            if (gm.equals("solo") || gm.equals("bot_duel")) {
                return true;
            }
        }
        return false;
    }

    public function getActivityId() as String {
        return _activityId;
    }

    public function fetchLobbyRace() as Void {
        _syncManager.fetchNextRace();
    }

    public function onLobbyDataReceived(data as Dictionary?) as Void {
        if (data != null && _view != null) {
            var view = _view as RowerView;
            var countdown = view.getCountdown();
            var hasExplicitCountdown = false;
            var isPriv = isInPrivateRace();

            // Détection du mode de jeu
            var gameMode = "";
            if (data.hasKey("gameMode") && data.get("gameMode") != null) {
                gameMode = data.get("gameMode").toString();
            } else if (data.hasKey("isSolo") && data.get("isSolo") == true) {
                gameMode = "solo";
            } else if (data.hasKey("isBotDuel") && data.get("isBotDuel") == true) {
                gameMode = "bot_duel";
            } else if (data.hasKey("isDuel1v1") && data.get("isDuel1v1") == true) {
                gameMode = "duel_1v1";
            } else if (isPriv) {
                gameMode = "multi";
            }

            var startMode = "manual";
            if (data.hasKey("startMode") && data.get("startMode") != null) {
                startMode = data.get("startMode").toString();
            } else if (data.hasKey("race") && data.get("race") instanceof Dictionary) {
                var rDictSm = data.get("race") as Dictionary;
                if (rDictSm.hasKey("startMode") && rDictSm.get("startMode") != null) {
                    startMode = rDictSm.get("startMode").toString();
                }
            }

            if (data.hasKey("botStartMode") && data.get("botStartMode") != null) {
                _botStartMode = data.get("botStartMode").toString();
            } else if (data.hasKey("race") && data.get("race") instanceof Dictionary) {
                var rDictBsm = data.get("race") as Dictionary;
                if (rDictBsm.hasKey("botStartMode") && rDictBsm.get("botStartMode") != null) {
                    _botStartMode = rDictBsm.get("botStartMode").toString();
                }
            }

            if (isPriv && gameMode.length() > 0) {
                view.setPrivateSalonMode(true, gameMode);
                view.setStartMode(startMode);
            }

            if (data.hasKey("secondsRemaining") && data.get("secondsRemaining") != null) {
                countdown = data.get("secondsRemaining") as Number;
                hasExplicitCountdown = true;
            } else if (data.hasKey("countdownSeconds") && data.get("countdownSeconds") != null) {
                countdown = data.get("countdownSeconds") as Number;
                hasExplicitCountdown = true;
            } else if (countdown <= 0 && !_isWaitingForReadyOrHost) {
                countdown = isPriv ? 0 : 600;
            }

            // Calcul du nombre de rameurs exact
            var players = 1;
            if (gameMode.equals("solo")) {
                players = 1;
            } else if (gameMode.equals("bot_duel") || _isBotDuel) {
                players = 2;
            } else if (data.hasKey("totalParticipants") && data.get("totalParticipants") != null) {
                players = data.get("totalParticipants") as Number;
            } else if (data.hasKey("race") && data.get("race") instanceof Dictionary) {
                var rDictP = data.get("race") as Dictionary;
                if (rDictP.hasKey("totalParticipants") && rDictP.get("totalParticipants") != null) {
                    players = rDictP.get("totalParticipants") as Number;
                } else {
                    players = 1;
                }
            } else {
                players = 1;
            }

            // En salon privé sans décompte actif de 15s (notamment Solo et BotDuel, ou 1v1 en attente),
            // on force countdown = 0 pour ne jamais afficher de faux compte à rebours public
            if (isPriv && (!hasExplicitCountdown || countdown > 15)) {
                if (gameMode.equals("solo") || gameMode.equals("bot_duel") || gameMode.equals("duel_1v1")) {
                    countdown = 0;
                }
            }

            var targetDist = _targetDistance;
            var isRunning = false;
            var isWaitingLobby = false;

            if (data.hasKey("waitingForHost") && data.get("waitingForHost") == true) {
                isWaitingLobby = true;
            }
            if (data.hasKey("internalStatus") && data.get("internalStatus") != null) {
                var intSt = data.get("internalStatus").toString();
                if (intSt.equals("LOBBY")) {
                    isWaitingLobby = true;
                } else if (intSt.equals("COUNTDOWN")) {
                    isWaitingLobby = false;
                }
            }

            if (data.hasKey("status") && data.get("status") != null) {
                var st = data.get("status").toString();
                if (st.equals("in_progress") || st.equals("RUNNING")) {
                    isRunning = true;
                    isWaitingLobby = false;
                } else if (st.equals("waiting") || st.equals("post_race_pause")) {
                    if (!hasExplicitCountdown || countdown <= 0 || isPriv) {
                        isWaitingLobby = true;
                    }
                }
            }

            if (data.hasKey("race") && data.get("race") instanceof Dictionary) {
                var rDict = data.get("race") as Dictionary;
                if (rDict.hasKey("targetDistance") && rDict.get("targetDistance") != null) {
                    targetDist = rDict.get("targetDistance") as Number;
                }
                if (rDict.hasKey("id") && rDict.get("id") != null && _isRaceEngaged) {
                    _activityId = rDict.get("id").toString();
                }
                if (rDict.hasKey("hasBots") && rDict.get("hasBots") instanceof Boolean) {
                    view.setBotsEnabled(rDict.get("hasBots") as Boolean);
                }
                if (rDict.hasKey("internalStatus") && rDict.get("internalStatus") != null) {
                    var rIntSt = rDict.get("internalStatus").toString();
                    if (rIntSt.equals("LOBBY") || rIntSt.equals("COMPLETED")) {
                        isWaitingLobby = true;
                    } else if (rIntSt.equals("COUNTDOWN")) {
                        isWaitingLobby = false;
                    }
                }
                if (rDict.hasKey("status") && rDict.get("status") != null) {
                    var rSt = rDict.get("status").toString();
                    if (rSt.equals("in_progress") || rSt.equals("RUNNING")) {
                        isRunning = true;
                        isWaitingLobby = false;
                    } else if (rSt.equals("waiting") || rSt.equals("post_race_pause")) {
                        if (!hasExplicitCountdown || countdown <= 0 || isPriv) {
                            isWaitingLobby = true;
                        }
                    }
                }
            }
            if (data.hasKey("isRaceInProgress") && data.get("isRaceInProgress") == true) {
                isRunning = true;
                isWaitingLobby = false;
            }

            if (data.hasKey("remainingSeconds") && data.get("remainingSeconds") != null) {
                view.setGameRemainingSeconds(data.get("remainingSeconds") as Number);
            }
            if (data.hasKey("waitingStatusMessage") && data.get("waitingStatusMessage") != null) {
                view.setWaitingStatusMessage(data.get("waitingStatusMessage").toString());
            }

            var isAutoStartFirstStroke = (isPriv && (gameMode.equals("solo") || gameMode.equals("bot_duel") || _isBotDuel) && _botStartMode.equals("first_stroke"));
            _isWaitingForReadyOrHost = (isWaitingLobby && !isRunning && !isAutoStartFirstStroke);
            if (isAutoStartFirstStroke && view.isFalseStartLocked()) {
                view.setFalseStartLocked(false);
            }
            _targetDistance = targetDist;

            var curState = view.getAppState();
            var localCd = view.getCountdown();
            // Protection monotone sur les 15 dernières secondes et après le départ :
            // empêche une réponse HTTP en retard de faire remonter le compte à rebours ou de revenir à 2 après le GO
            if (curState == RowerView.STATE_RACING || curState == RowerView.STATE_LATE_JOIN || _activityStatus.equals("in_progress")) {
                return;
            }
            if (!isWaitingLobby && !isRunning && localCd > 0 && localCd <= 15 && countdown <= 15) {
                if (countdown >= localCd) {
                    countdown = localCd;
                } else if (localCd - countdown <= 2) {
                    countdown = localCd;
                }
            } else if (curState == RowerView.STATE_COUNTDOWN_5S && localCd <= 0 && countdown <= 5) {
                countdown = 0;
            }

            view.setLobbyInfo(countdown, players, targetDist);

            // Si la montre attendait la fin d'une course en cours (wait_next) et qu'un nouveau lobby public vient de s'ouvrir, rejoindre immédiatement
            if (!isPriv && !isRunning && !_isRaceEngaged && _activityStatus.equals("waiting") &&
                (curState == RowerView.STATE_WAITING_START || curState == RowerView.STATE_LOBBY)) {
                var displayPseudo = UserManager.getDisplayPseudo();
                _syncManager.joinRace(_userId, displayPseudo, "join");
                return;
            }

            if (isRunning && _isRaceEngaged &&
                (curState == RowerView.STATE_LOBBY || curState == RowerView.STATE_WAITING_START || curState == RowerView.STATE_COUNTDOWN_5S || curState == RowerView.STATE_PENDING_APPROVAL)) {
                var isRowing = (_model.strokeRate > 0 || _model.instantPower > 0);
                handleRaceStartTrigger(view, isRowing);
            } else if (!isRunning && _isRaceEngaged && countdown > 0 && countdown <= 3 &&
                (curState == RowerView.STATE_WAITING_START || curState == RowerView.STATE_LOBBY || curState == RowerView.STATE_COUNTDOWN_5S)) {
                _isWaitingForReadyOrHost = false;
                view.set5sCountdown(countdown);
                view.setAppState(RowerView.STATE_COUNTDOWN_5S);
            }
        }
    }

    public function joinNextRaceWaiting() as Void {
        resetRaceState();
        _userId = UserManager.getUserId();
        _raceMode = "race";
        _activityStatus = "waiting";
        _isWaitingForReadyOrHost = true;
        _isRaceEngaged = false;
        _activityId = "";
        _isBotDuel = false;
        _botStartMode = "first_stroke";
        if (_view != null) {
            var view = _view as RowerView;
            view.resetLobbyState();
            view.setPrivateSalonMode(false, "");
            view.setIsLateJoiner(false);
            view.setAppState(RowerView.STATE_WAITING_START);
        }
        if (_isWristMode) {
            _wristEstimator.restart();
        }
        var displayPseudo = UserManager.getDisplayPseudo();
        _syncManager.joinRace(_userId, displayPseudo, "join");
        _syncManager.fetchUserProfile(_userId);
    }

    public function onJoinRaceReceived(data as Dictionary?) as Void {
        if (data != null && _view != null) {
            var view = _view as RowerView;
            var isWaitNext = (data.hasKey("action") && data.get("action") != null && data.get("action").toString().equals("wait_next"));
            _isRaceEngaged = !isWaitNext;
            if (data.hasKey("userId") && data.get("userId") != null) {
                var resolvedId = data.get("userId").toString();
                if (resolvedId.length() > 0 && !resolvedId.equals("anonymous")) {
                    _userId = resolvedId;
                    if (data.hasKey("isPaired") && data.get("isPaired") == true) {
                        UserManager.setPairedUserId(resolvedId);
                    }
                }
            }
            if (data.hasKey("lane") && data.get("lane") != null) {
                view.setAssignedLane(data.get("lane") as Number);
            }
            if (data.hasKey("raceId") && data.get("raceId") != null) {
                _activityId = data.get("raceId").toString();
            }
            if (data.hasKey("race") && data.get("race") instanceof Dictionary) {
                var rDict = data.get("race") as Dictionary;
                if (rDict.hasKey("targetDistance") && rDict.get("targetDistance") != null) {
                    _targetDistance = rDict.get("targetDistance") as Number;
                }
            }
            if (data.hasKey("secondsRemaining") && data.get("secondsRemaining") != null) {
                var sec = data.get("secondsRemaining") as Number;
                var total = (data.hasKey("totalParticipants") && data.get("totalParticipants") != null)
                    ? (data.get("totalParticipants") as Number) : 1;
                view.setLobbyInfo(sec, total, _targetDistance);
            }

            if (data.hasKey("isRaceInProgress") && data.get("isRaceInProgress") == true) {
                var total2 = (data.hasKey("totalParticipants") && data.get("totalParticipants") != null)
                    ? (data.get("totalParticipants") as Number) : 0;
                if (total2 > 0 && _activityStatus.equals("waiting")) {
                    view.setAppState(RowerView.STATE_LATE_CHOICE);
                }
            }
        }
    }

    public function onJoinRaceFailed(responseCode as Number, data as Dictionary or String or Null) as Void {
        _isRaceEngaged = false;
        _activityId = "";
        _isWaitingForReadyOrHost = false;
        onPinJoinFailed(responseCode, data);
        if (_view != null) {
            (_view as RowerView).setAppState(RowerView.STATE_MENU);
        }
    }

    public function joinRaceLate() as Void {
        // Les inscriptions tardives en cours de course sont désormais interdites : basculer en attente de la prochaine course
        waitNextRaceSlot();
    }

    public function waitNextRaceSlot() as Void {
        _userId = UserManager.getUserId();
        _raceMode = "race";
        _activityStatus = "waiting";
        if (_view != null) {
            (_view as RowerView).setIsLateJoiner(false);
            (_view as RowerView).setAppState(RowerView.STATE_WAITING_START);
        }
        var displayPseudo = UserManager.getDisplayPseudo();
        _syncManager.joinRace(_userId, displayPseudo, "wait_next");
    }

    public function startSoloSession() as Void {
        var savedTarget = (_targetDistance > 0) ? _targetDistance : 2000;
        resetRaceState();
        _targetDistance = savedTarget;
        _raceMode = "solo";
        _wristEstimator.setRaceLocked(false);
        if (_view != null) {
            var v = _view as RowerView;
            v.setIsLateJoiner(false);
            v.setRaceMode("solo");
        }
        if (!_model.isConnected()) {
            startScan();
            if (_view != null) {
                (_view as RowerView).setAppState(RowerView.STATE_SCANNING);
            }
            return;
        }
        if (_isWristMode) {
            _wristEstimator.restart();
        }
        launchSessionNow();
    }

    public function launchRaceFromWaiting() as Void {
        launchSessionNow();
    }

    private function launchSessionNow() as Void {
        _wristEstimator.setRaceLocked(_raceMode.equals("race"));
        var triggerPower = _model.instantPower;
        var triggerSpm = _model.strokeRate;
        var triggerPace = _model.instantPace;
        var hadFirstStrokeTrigger = (triggerPower > 0 || triggerSpm > 0.0f || triggerPace > 0 || _model.liveMovementDetected);

        _activityStatus = "in_progress";
        _progressPercent = 0.0f;
        _lastSentStrokeCount = 0;
        _lastSentDistance = 0;
        _serverConfirmedDistance = 0;
        _serverConfirmedFinish = false;
        _finishWaitTicks = 0;
        _pendingStrokeSync = false;
        _lastFallbackSendSec = _tickCounter;
        _isRaceBlePrewarmed = false;
        _raceStartWatchdogSec = 0;

        // Tare model cleanly
        _model.startWorkout();

        if (_isWristMode) {
            if (!_wristEstimator.isRunning()) {
                _wristEstimator.start();
            } else if (!hadFirstStrokeTrigger) {
                _wristEstimator.resetState();
            }
        }

        // Conserver l'impulsion du 1er coup de rame ayant déclenché le départ (Solo / Duel Bot)
        if (hadFirstStrokeTrigger) {
            if (triggerPower <= 0 && triggerPace > 0 && triggerPace < 600) {
                var sr0 = triggerPace.toFloat() / 500.0f;
                var denom0 = sr0 * sr0 * sr0;
                if (denom0 > 0.0f) {
                    triggerPower = ((2.80f / denom0) + 0.5f).toNumber();
                }
            }
            if (triggerPace <= 0 && triggerPower > 0) {
                var cr0 = Math.pow(2.80f / triggerPower.toFloat(), 1.0f / 3.0f).toFloat();
                var dp0 = ((500.0f * cr0) + 0.5f).toNumber();
                if (dp0 >= 60 && dp0 < 600) {
                    triggerPace = dp0;
                }
            }
            if (triggerPower > 0) {
                _model.instantPower = triggerPower;
                _model.avgPower = triggerPower;
                _model.maxPower = triggerPower;
            }
            if (triggerSpm > 0.0f) {
                _model.strokeRate = triggerSpm;
                _model.avgStrokeRate = triggerSpm;
                _model.maxStrokeRate = triggerSpm;
            } else if (triggerPower > 0) {
                _model.strokeRate = 20.0f;
                _model.avgStrokeRate = 20.0f;
            }
            if (triggerPace > 0) {
                _model.instantPace = triggerPace;
                _model.avgPace = triggerPace;
                _model.speedCmS = (50000 / triggerPace).toNumber();
            }
            _model.strokeCount = 1;
        }

        // Réveil immédiat de la poulie / rameur au départ pour garantir l'arrivée des données dès le 1er coup
        if (_model.connectionState == RowerDataModel.STATE_CONNECTED_SMARTROW) {
            sendSmartRowWakePing();
        } else if (_model.connectionState == RowerDataModel.STATE_CONNECTED_FTMS && _ftmsCtrlChar != null && !_bleWriteBusy) {
            try {
                _bleWriteBusy = true;
                _bleBusyTicks = 0;
                (_ftmsCtrlChar as BluetoothLowEnergy.Characteristic).requestWrite([0x07]b, {:writeType => BluetoothLowEnergy.WRITE_TYPE_DEFAULT});
            } catch (e) {
                _bleWriteBusy = false;
            }
        }

        if (_activityId.length() == 0 || _raceMode.equals("solo")) {
            var nowSec = Time.now().value();
            _activityId = "solo_" + nowSec;
        }

        if (_session != null) {
            try {
                if ((_session as ActivityRecording.Session).isRecording()) {
                    (_session as ActivityRecording.Session).stop();
                }
                (_session as ActivityRecording.Session).discard();
            } catch (exCleanup) {
            }
            _session = null;
            _sensorLogger = null;
            clearWristFitFields();
        }

        try {
            _wristTraceLevel = readWristCalibrationTraceLevel();
            _sensorLogger = null;
            var sessionOpts = {
                :name => I18n.getText(_raceMode.equals("solo") ? "ACTIVITY_NAME_SOLO" : "ACTIVITY_NAME_RACE"),
                :sport => Activity.SPORT_ROWING,
                :subSport => Activity.SUB_SPORT_INDOOR_ROWING
            } as Dictionary<Symbol, Object>;
            if (_wristTraceLevel >= 2 && (Toybox has :SensorLogging)) {
                try {
                    _sensorLogger = new SensorLogging.SensorLogger({
                        :accelerometer => { :enabled => true }
                    });
                    sessionOpts.put(:sensorLogger, _sensorLogger);
                } catch (logEx) {
                    System.println("SensorLogger init error: " + logEx.getErrorMessage());
                    _sensorLogger = null;
                }
            }
            _session = ActivityRecording.createSession(sessionOpts as Dictionary);
            createFitFields();
            (_session as ActivityRecording.Session).start();
        } catch (ex) {
            System.println("ActivityRecording start error: " + ex.getErrorMessage());
        }

        if (_view != null) {
            var view = _view as RowerView;
            if (!_isFalseStartPenalized) {
                view.setFalseStartLocked(false);
            }
            view.resetRacePages();
            view.updateRowerData(_model, _model.totalDistance, 0.0f);
            view.setAppState(RowerView.STATE_RACING);
        }

        // Envoyer immédiatement le paquet de départ au backend (/boost) pour déclencher la course et le bot sans attendre un 2e coup
        if (!_raceMode.equals("solo") && _activityId.length() > 0 && !_isFalseStartPenalized) {
            _pendingStrokeSync = true;
            _syncManager.syncActivity(
                _activityId, _userId, UserManager.getDisplayPseudo(), _raceMode,
                _activityStatus, _targetDistance, _model,
                _model.deviceName, false
            );
        }
    }

    public function pauseSession() as Void {
        if (_session != null && (_session as ActivityRecording.Session).isRecording()) {
            populateFitSessionFields();
            (_session as ActivityRecording.Session).stop();
        }
        if (_isWristMode) {
            _wristEstimator.stop();
        }
        _model.isPaused = true;
        _activityStatus = "paused";
        if (_view != null) {
            (_view as RowerView).setAppState(RowerView.STATE_PAUSED);
        }
    }

    //! Relance la connexion BLE depuis le menu pause (reset complet + rescan)
    public function reconnectBle() as Void {
        if (!UserManager.isPaired()) {
            return;
        }
        stopScan();
        _srPacketQueue = [] as Array<ByteArray>;
        _srHandshakeState = 0;
        _srChallengeRequested = false;
        _srRxBuffer = "";
        _srV3LockTicks = 0;
        _noCharTicks = 0;
        startScan();
        if (_view != null) {
            (_view as RowerView).showWarning(I18n.getText("BLE_RECONNECTING"), 2);
        }
    }

    public function resumeSession() as Void {
        if (_session != null && !(_session as ActivityRecording.Session).isRecording()) {
            (_session as ActivityRecording.Session).start();
        }
        if (_isWristMode) {
            _wristEstimator.restart();
        }
        _model.isPaused = false;
        _activityStatus = "in_progress";
        if (_view != null) {
            (_view as RowerView).setAppState(RowerView.STATE_RACING);
        }
    }

    // Arrête l'enregistrement sur confirmation serveur de fin de course SANS sauvegarder ni supprimer le .fit,
    // puis ouvre le menu dédié (Sauvegarder / Annuler).
    public function enterFinishSaveMenu() as Void {
        populateFitSessionFields();

        if (_session != null) {
            try {
                if ((_session as ActivityRecording.Session).isRecording()) {
                    (_session as ActivityRecording.Session).stop();
                }
            } catch (e) {
            }
        }
        _wristEstimator.stop();
        _model.workoutStarted = false;
        _model.isPaused = false;
        _activityStatus = "completed";
        _isBleRowerReady = false;
        _isRaceEngaged = false;
        _serverConfirmedFinish = false;
        _pendingFinalRank = (_view != null) ? (_view as RowerView).getCurrentRank() : 1;
        _pendingFinalPodium = [] as Array<Dictionary>;

        var actId = _activityId;
        if (_view != null) {
            (_view as RowerView).resetSaveMenu();
            (_view as RowerView).setAppState(RowerView.STATE_SAVE_MENU);
        }
        if (_operatingMode != OP_MODE_2_FLUTTER_RX && (_raceMode.equals("race") || isInPrivateRace()) && actId.length() > 0) {
            _syncManager.syncActivity(
                actId, _userId, UserManager.getDisplayPseudo(), _raceMode,
                "completed", _targetDistance, _model,
                _model.deviceName, true
            );
        }
    }

    public function savePendingSession() as Void {
        if (_session != null) {
            try {
                if ((_session as ActivityRecording.Session).isRecording()) {
                    (_session as ActivityRecording.Session).stop();
                }
                (_session as ActivityRecording.Session).save();
            } catch (e) {
            }
            _session = null;
            _sensorLogger = null;
            clearWristFitFields();
        }
        _wristEstimator.stop();
        _activityId = "";
        if (_view != null) {
            (_view as RowerView).setFinishResultsEx(_pendingFinalRank, _pendingFinalPodium, false);
        }
    }

    public function discardPendingSession() as Void {
        if (_session != null) {
            try {
                if ((_session as ActivityRecording.Session).isRecording()) {
                    (_session as ActivityRecording.Session).stop();
                }
                (_session as ActivityRecording.Session).discard();
            } catch (e) {
            }
            _session = null;
            _sensorLogger = null;
            clearWristFitFields();
        }
        _wristEstimator.stop();
        _model.resetMetrics();
        _activityStatus = "abandoned";
        _activityId = "";
        if (_view != null) {
            (_view as RowerView).setFinishResultsEx(99, [] as Array<Dictionary>, true);
        }
    }

    public function saveAndExitSession() as Void {
        populateFitSessionFields();

        if (_session != null) {
            try {
                if ((_session as ActivityRecording.Session).isRecording()) {
                    (_session as ActivityRecording.Session).stop();
                }
                (_session as ActivityRecording.Session).save();
            } catch (e) {
            }
            _session = null;
            _sensorLogger = null;
            clearWristFitFields();
        }
        _wristEstimator.stop();
        _model.workoutStarted = false;
        _model.isPaused = false;
        _activityStatus = "completed";
        _isBleRowerReady = false;
        _isRaceEngaged = false;
        _serverConfirmedFinish = false;

        var actId = _activityId;

        if (_operatingMode != OP_MODE_2_FLUTTER_RX && (_raceMode.equals("race") || isInPrivateRace()) && actId.length() > 0) {
            _syncManager.syncActivity(
                actId, _userId, UserManager.getDisplayPseudo(), _raceMode,
                "completed", _targetDistance, _model,
                _model.deviceName, true
            );
        } else {
            _activityId = "";
            if (_view != null) {
                var fRank = (_operatingMode == OP_MODE_2_FLUTTER_RX && (_view as RowerView).getCurrentRank() > 0)
                    ? (_view as RowerView).getCurrentRank()
                    : 1;
                (_view as RowerView).setFinishResults(fRank, [] as Array<Dictionary>);
            }
        }
    }

    public function discardSession() as Void {
        if (_session != null) {
            try {
                if ((_session as ActivityRecording.Session).isRecording()) {
                    (_session as ActivityRecording.Session).stop();
                }
                (_session as ActivityRecording.Session).discard();
            } catch (e) {
            }
            _session = null;
            _sensorLogger = null;
            clearWristFitFields();
        }
        _wristEstimator.stop();
        _model.resetMetrics();
        _activityStatus = "abandoned";
        _isBleRowerReady = false;
        _isRaceEngaged = false;
        _serverConfirmedFinish = false;

        var actId = _activityId;

        if (_operatingMode != OP_MODE_2_FLUTTER_RX && _raceMode.equals("race") && actId.length() > 0) {
            _syncManager.leaveRoom(actId, _userId);
        }
        _activityId = "";

        if (_view != null) {
            (_view as RowerView).setFinishResultsEx(99, [] as Array<Dictionary>, true);
        }
    }

    public function leaveCurrentRaceOrSalon() as Void {
        var isPriv = isInPrivateRace();
        var actId = _activityId;

        if ((isPriv || _raceMode.equals("race")) && actId.length() > 0) {
            _syncManager.leaveRoom(actId, _userId);
        }

        resetRaceState();
        _activityStatus = "abandoned";
        _raceMode = "race";

        if (_view != null) {
            var view = _view as RowerView;
            view.setPrivateSalonMode(false, "");
            view.setAssignedLane(1);
            view.setBotsEnabled(false);
            view.setAppState(RowerView.STATE_MENU);
        }
        rearmAutoDetectIfIdle();
    }

    public function isSessionActive() as Boolean {
        return _activityStatus.equals("in_progress") || _activityStatus.equals("paused");
    }

    // Garmin Pairing Handlers - Code Unique Universel à 5 Caractères
    public function submitPairingCode(pairingCode as String) as Void {
        lockAutonomousMode1();
        if (pairingCode != null && pairingCode.length() == 5) {
            _syncManager.claimSessionCode(pairingCode);
        } else {
            _syncManager.pairWatch(pairingCode);
        }
    }

    public function onPairingSuccess(data as Dictionary) as Void {
        _userId = UserManager.getUserId();
        _syncManager.fetchUserProfile(_userId);
        triggerApprovalVibe();
        // Une fois la montre appairée, activer les profils BLE et lancer la recherche du rameur (sauf mode montre)
        if (!_isWristMode) {
            if (!_profilesRegistered) {
                registerProfiles();
            } else if (_model.connectionState == RowerDataModel.STATE_DISCONNECTED && !_isManualDisconnect) {
                startScan();
            }
        }
        var welcomeMsg = I18n.getText("WELCOME_TOAST");
        if (data != null && data.hasKey("message") && data.get("message") != null) {
            welcomeMsg = data.get("message").toString();
        } else {
            var pseudo = UserManager.getDisplayPseudo();
            if (pseudo.length() > 0) {
                welcomeMsg = I18n.getText("WELCOME_TOAST_PREFIX") + pseudo + " !";
            }
        }
        if (_view != null) {
            var view = _view as RowerView;
            view.setPrivateSalonMode(false, "");
            view.onPairingDone(true, welcomeMsg);
        }
    }

    public function onPairingFailed(responseCode as Number) as Void {
        vibrateSingleTick(false);
        if (_view != null) {
            (_view as RowerView).onPairingDone(false, I18n.getText("PAIR_FAIL_TITLE"));
        }
    }

    public function requestResetPairing() as Void {
        _syncManager.resetPairing();
    }

    public function onPairingResetDone() as Void {
        _userId = UserManager.getUserId();
        triggerApprovalVibe();
        if (_view != null) {
            (_view as RowerView).onPairingResetComplete();
        }
    }

    // Bot Racers Handlers
    public function promptBots() as Void {
        if (_view != null) {
            (_view as RowerView).setAppState(RowerView.STATE_BOTS_PROMPT);
        }
    }

    public function respondBotsPrompt(enableBots as Boolean) as Void {
        if (enableBots) {
            _syncManager.toggleBots(true, _activityId, _userId);
            if (_view != null) {
                (_view as RowerView).setBotsEnabled(true);
            }
        }
        if (_view != null) {
            (_view as RowerView).setAppState(RowerView.STATE_WAITING_START);
        }
    }

    public function onBotsToggled(data as Dictionary) as Void {
        if (_view != null) {
            var view = _view as RowerView;
            if (data.hasKey("hasBots") && data.get("hasBots") instanceof Boolean) {
                view.setBotsEnabled(data.get("hasBots") as Boolean);
            }
            if (data.hasKey("totalParticipants") && data.get("totalParticipants") != null) {
                var total = data.get("totalParticipants") as Number;
                view.setLobbyInfo(view.getCountdown(), total, _targetDistance);
            }
        }
    }

    public function onUserProfileData(data as Dictionary) as Void {
        if (_view != null && data != null) {
            var pts = 0;
            var genRank = 1;
            var totalPlayers = 1;
            var lastR = 0;
            var bestR = 0;

            if (data.hasKey("generalRank") && data.get("generalRank") != null) {
                genRank = data.get("generalRank") as Number;
            }
            if (data.hasKey("totalPlayers") && data.get("totalPlayers") != null) {
                totalPlayers = data.get("totalPlayers") as Number;
            }
            if (data.hasKey("user") && data.get("user") instanceof Dictionary) {
                var u = data.get("user") as Dictionary;
                if (u.hasKey("points") && u.get("points") != null) {
                    pts = u.get("points") as Number;
                }
                if (u.hasKey("lastRank") && u.get("lastRank") != null) {
                    lastR = u.get("lastRank") as Number;
                }
                if (u.hasKey("bestRank") && u.get("bestRank") != null) {
                    bestR = u.get("bestRank") as Number;
                }
            }
            (_view as RowerView).setUserStats(pts, genRank, totalPlayers, lastR, bestR);
        }
    }

    public function onFinalSyncResponse(data as Dictionary?) as Void {
        onFinalSyncResponseForActivity(data, "");
    }

    public function onFinalSyncResponseForActivity(data as Dictionary?, syncedActivityId as String) as Void {
        // Ignore stale final-sync callbacks from a previous race if a new race or menu is already active
        if (syncedActivityId.length() > 0 && _activityId.length() > 0 && !_activityId.equals(syncedActivityId)) {
            return;
        }
        if (_view != null) {
            var curState = (_view as RowerView).getAppState();
            if (curState == RowerView.STATE_MENU ||
                curState == RowerView.STATE_WAITING_START ||
                curState == RowerView.STATE_LOBBY ||
                curState == RowerView.STATE_COUNTDOWN_5S ||
                curState == RowerView.STATE_RACING ||
                curState == RowerView.STATE_LATE_JOIN) {
                return;
            }
        }
        _activityId = "";
        var rank = (_view != null) ? (_view as RowerView).getCurrentRank() : 1;
        var podium = [] as Array<Dictionary>;
        if (data != null) {
            if (data.hasKey("finalRank") && data.get("finalRank") != null) {
                rank = data.get("finalRank") as Number;
            } else if (data.hasKey("rk") && data.get("rk") != null) {
                rank = data.get("rk") as Number;
            }
            if (data.hasKey("top3") && data.get("top3") instanceof Array) {
                podium = data.get("top3") as Array<Dictionary>;
            }
        }
        _pendingFinalRank = rank;
        _pendingFinalPodium = podium;
        if (_view != null) {
            // Si la session .fit est encore en attente de décision (STATE_SAVE_MENU), ne pas fermer le menu !
            if ((_view as RowerView).getAppState() == RowerView.STATE_SAVE_MENU) {
                return;
            }
            var isAb = _activityStatus.equals("abandoned");
            (_view as RowerView).setFinishResultsEx(rank, podium, isAb);
        }
    }

    public function onLiveSyncResponse(data as Dictionary) as Void {
        if (_view != null && _activityStatus.equals("in_progress")) {
            var view = _view as RowerView;
            var hasRank = false;
            var hasTotal = false;
            var rank = view.getCurrentRank();
            var total = view.getTotalRacers();
            var dLeader = view.getDistToLeader();
            var dPrev = view.getDistToPrev();
            var dNext = view.getDistToNext();

            if (data.hasKey("rk") && data.get("rk") != null) {
                rank = data.get("rk") as Number;
                hasRank = true;
            } else if (data.hasKey("rank") && data.get("rank") != null) {
                rank = data.get("rank") as Number;
                hasRank = true;
            }

            if (data.hasKey("tot") && data.get("tot") != null) {
                total = data.get("tot") as Number;
                hasTotal = true;
            } else if (data.hasKey("totalRacers") && data.get("totalRacers") != null) {
                total = data.get("totalRacers") as Number;
                hasTotal = true;
            }

            if (data.hasKey("gapM") && data.get("gapM") != null) {
                var g = data.get("gapM");
                if (g instanceof Number) {
                    var gn = g as Number;
                    dLeader = gn < 0 ? -gn : gn;
                } else if (g instanceof Float) {
                    var gf = g as Float;
                    dLeader = (gf < 0.0f ? -gf : gf).toNumber();
                }
            } else if (data.hasKey("distToLeader") && data.get("distToLeader") != null) {
                dLeader = data.get("distToLeader") as Number;
            }

            if (data.hasKey("distToPrev") && data.get("distToPrev") != null) {
                dPrev = data.get("distToPrev") as Number;
            }
            if (data.hasKey("distToNext") && data.get("distToNext") != null) {
                dNext = data.get("distToNext") as Number;
            }

            if (data.hasKey("normDistM") && data.get("normDistM") != null) {
                var nd = data.get("normDistM") as Number;
                if (nd > 0) {
                    if (_targetDistance > 0 && nd > _targetDistance) {
                        nd = _targetDistance;
                    }
                    if (nd > _serverConfirmedDistance) {
                        _serverConfirmedDistance = nd;
                    }
                    _model.syncServerDistance(nd, _targetDistance);
                    if (nd >= _model.totalDistance) {
                        _lastSentDistance = _model.totalDistance;
                    }
                    var pct = (_targetDistance > 0) ? (_model.totalDistance.toFloat() / _targetDistance.toFloat()) : 0.0f;
                    if (pct > 1.0f) { pct = 1.0f; }
                    view.updateRowerData(_model, _model.totalDistance, pct);
                }
            }

            if (hasRank || hasTotal) {
                view.setLiveRank(rank, total, dLeader, dPrev, dNext);
            }

            if (data.hasKey("isFinished") && data.get("isFinished") == true) {
                _serverConfirmedFinish = true;
                if (_targetDistance > 0) {
                    _serverConfirmedDistance = _targetDistance;
                    _model.forceDistance(_targetDistance);
                    updateProgressAndCheckFinish();
                }
            }
        }
    }

    public function submitPinCode(pin as String) as Void {
        lockAutonomousMode1();
        if (pin != null && pin.length() == 5) {
            _syncManager.claimSessionCode(pin);
        } else {
            _syncManager.joinRoomByCode(pin, _userId, _userId);
        }
    }

    public function startPrivateRoomWait() as Void {
        if (_view == null) {
            return;
        }
        var view = _view as RowerView;
        var devToken = UserManager.getDeviceToken();
        var hasWatchToken = (UserManager.isPaired() && !UserManager.isGuestSession() && devToken != null && (devToken as String).length() > 0);
        if (!hasWatchToken) {
            view.setAppState(RowerView.STATE_PRIVATE_PAIRING_REQUIRED);
            return;
        }
        _dismissedPrivateRoomId = "";
        _detectedPrivateRoomId = "";
        _detectedPrivateRoomPin = "";
        _privateRoomAutoJoining = false;
        view.setAppState(RowerView.STATE_PRIVATE_ROOM_WAIT);
        startPrivateRoomWaitTimer();
        pollPrivateRoomWait();
    }

    public function cancelPrivateRoomWait() as Void {
        stopPrivateRoomWaitTimer();
        _privateRoomAutoJoining = false;
        if (_view != null) {
            (_view as RowerView).setAppState(RowerView.STATE_MENU);
        }
    }

    private function startPrivateRoomWaitTimer() as Void {
        stopPrivateRoomWaitTimer();
        _privateRoomWaitTimer = new Timer.Timer();
        (_privateRoomWaitTimer as Timer.Timer).start(method(:onPrivateRoomWaitTick), 2000, true);
    }

    private function stopPrivateRoomWaitTimer() as Void {
        if (_privateRoomWaitTimer != null) {
            (_privateRoomWaitTimer as Timer.Timer).stop();
            _privateRoomWaitTimer = null;
        }
    }

    public function onPrivateRoomWaitTick() as Void {
        if (_view == null || (_view as RowerView).getAppState() != RowerView.STATE_PRIVATE_ROOM_WAIT) {
            stopPrivateRoomWaitTimer();
            return;
        }
        WatchUi.requestUpdate();
        pollPrivateRoomWait();
    }

    private function pollPrivateRoomWait() as Void {
        if (!_privateRoomAutoJoining && !_privateRoomPollInFlight) {
            _privateRoomPollInFlight = true;
            _syncManager.fetchActivePrivateRoom();
        }
    }

    public function onActivePrivateRoomResponse(data as Dictionary?) as Void {
        _privateRoomPollInFlight = false;
        if (_view == null) {
            return;
        }
        var view = _view as RowerView;
        var state = view.getAppState();

        if (state == RowerView.STATE_PRIVATE_ROOM_WAIT) {
            if (data != null && data.hasKey("hasPrivateRoom") && data.get("hasPrivateRoom") == true) {
                var roomId = (data.hasKey("roomId") && data.get("roomId") != null) ? data.get("roomId").toString() : "";
                var pin = (data.hasKey("pin") && data.get("pin") != null) ? data.get("pin").toString() : "";
                if (roomId.length() > 0 && pin.length() > 0 && !_privateRoomAutoJoining) {
                    _privateRoomAutoJoining = true;
                    stopPrivateRoomWaitTimer();
                    vibrateShort();
                    _syncManager.joinPrivateRoomDirect(pin, _userId, _userId);
                }
            }
            return;
        }

        var canPrompt = (
            state == RowerView.STATE_WELCOME ||
            state == RowerView.STATE_MENU ||
            state == RowerView.STATE_ROWER_MODE_CHOICE ||
            state == RowerView.STATE_REMEMBER_CHOICE ||
            state == RowerView.STATE_PRIVATE_ROOM_PROMPT
        );
        if (!canPrompt) {
            return;
        }

        if (data != null && data.hasKey("hasPrivateRoom") && data.get("hasPrivateRoom") == true) {
            var roomId = (data.hasKey("roomId") && data.get("roomId") != null) ? data.get("roomId").toString() : "";
            var pin = (data.hasKey("pin") && data.get("pin") != null) ? data.get("pin").toString() : "";
            var roomName = (data.hasKey("roomName") && data.get("roomName") != null) ? data.get("roomName").toString() : I18n.getText("PRIVATE_ROOM_DEFAULT_NAME");
            var distance = 0;
            if (data.hasKey("distance") && data.get("distance") != null) {
                distance = (data.get("distance") as Number);
            }

            if (roomId.length() > 0 && pin.length() > 0 && !roomId.equals(_dismissedPrivateRoomId)) {
                var isNewDetection = (state != RowerView.STATE_PRIVATE_ROOM_PROMPT || !roomId.equals(_detectedPrivateRoomId));
                _detectedPrivateRoomId = roomId;
                _detectedPrivateRoomPin = pin;
                view.setDetectedPrivateRoom(roomId, pin, roomName, distance);
                if (isNewDetection) {
                    vibrateShort();
                    view.setAppState(RowerView.STATE_PRIVATE_ROOM_PROMPT);
                } else {
                    WatchUi.requestUpdate();
                }
                return;
            }
        }

        if (state == RowerView.STATE_PRIVATE_ROOM_PROMPT) {
            _detectedPrivateRoomId = "";
            _detectedPrivateRoomPin = "";
            view.setAppState(RowerView.STATE_MENU);
        }
    }

    public function joinDetectedPrivateRoom() as Void {
        if (_detectedPrivateRoomPin.length() == 0) {
            return;
        }
        _dismissedPrivateRoomId = _detectedPrivateRoomId;
        var pinToJoin = _detectedPrivateRoomPin;
        _detectedPrivateRoomId = "";
        _detectedPrivateRoomPin = "";
        _syncManager.joinPrivateRoomDirect(pinToJoin, _userId, _userId);
    }

    public function dismissDetectedPrivateRoom() as Void {
        if (_detectedPrivateRoomId.length() > 0) {
            _dismissedPrivateRoomId = _detectedPrivateRoomId;
        }
        _detectedPrivateRoomId = "";
        _detectedPrivateRoomPin = "";
    }

    public function onPinJoinSuccess(data as Dictionary) as Void {
        resetRaceState();
        _raceMode = "race";
        if (data.hasKey("userId") && data.get("userId") != null) {
            var uid = data.get("userId").toString();
            if (uid.length() > 0 && !uid.equals("anonymous")) {
                _userId = uid;
            }
        }
        if (data.hasKey("id") && data.get("id") != null) {
            _activityId = data.get("id").toString();
        } else if (data.hasKey("raceId") && data.get("raceId") != null) {
            _activityId = data.get("raceId").toString();
        } else if (data.hasKey("roomId") && data.get("roomId") != null) {
            _activityId = data.get("roomId").toString();
        } else if (data.hasKey("race") && data.get("race") instanceof Dictionary) {
            var rDict = data.get("race") as Dictionary;
            if (rDict.hasKey("id") && rDict.get("id") != null) {
                _activityId = rDict.get("id").toString();
            }
        }
        if (data.hasKey("targetDistance") && data.get("targetDistance") != null) {
            _targetDistance = data.get("targetDistance") as Number;
        }
        if (data.hasKey("isBotDuel") && data.get("isBotDuel") != null) {
            _isBotDuel = data.get("isBotDuel") as Boolean;
        } else {
            _isBotDuel = false;
        }
        if (data.hasKey("botStartMode") && data.get("botStartMode") != null) {
            _botStartMode = data.get("botStartMode").toString();
        } else {
            _botStartMode = "first_stroke";
        }

        var assignedLane = 1;
        if (data.hasKey("lane") && data.get("lane") != null) {
            assignedLane = data.get("lane") as Number;
        }

        var countdown = 0;
        var hasActiveCountdown = false;
        if (data.hasKey("secondsRemaining") && data.get("secondsRemaining") != null) {
            var sr = data.get("secondsRemaining") as Number;
            if (sr > 0) {
                countdown = sr;
                hasActiveCountdown = true;
            }
        } else if (data.hasKey("countdownSeconds") && data.get("countdownSeconds") != null) {
            var cs = data.get("countdownSeconds") as Number;
            if (cs > 0) {
                countdown = cs;
                hasActiveCountdown = true;
            }
        }
        var isLobbyWait = !hasActiveCountdown;
        if (data.hasKey("waitingForHost") && data.get("waitingForHost") == true) {
            isLobbyWait = true;
        }
        if (data.hasKey("internalStatus") && data.get("internalStatus") != null && data.get("internalStatus").toString().equals("LOBBY")) {
            isLobbyWait = true;
        }
        var gameMode = "";
        if (data.hasKey("gameMode") && data.get("gameMode") != null) {
            gameMode = data.get("gameMode").toString();
        } else if (data.hasKey("isSolo") && data.get("isSolo") == true) {
            gameMode = "solo";
        } else if (_isBotDuel) {
            gameMode = "bot_duel";
        } else if (data.hasKey("isDuel1v1") && data.get("isDuel1v1") == true) {
            gameMode = "duel_1v1";
        } else {
            gameMode = "multi";
        }

        var isAutoStartFirstStrokePin = ((gameMode.equals("solo") || gameMode.equals("bot_duel") || _isBotDuel) && _botStartMode.equals("first_stroke"));
        _isWaitingForReadyOrHost = (isLobbyWait && !isAutoStartFirstStrokePin);

        var totalPlayers = 1;
        if (gameMode.equals("solo")) {
            totalPlayers = 1;
        } else if (gameMode.equals("bot_duel") || _isBotDuel) {
            totalPlayers = 2;
        } else if (data.hasKey("totalParticipants") && data.get("totalParticipants") != null) {
            totalPlayers = data.get("totalParticipants") as Number;
        }

        var hasBots = _isBotDuel;
        if (data.hasKey("hasBots") && data.get("hasBots") instanceof Boolean) {
            hasBots = data.get("hasBots") as Boolean;
        }

        var waitingMsg = "";
        if (data.hasKey("waitingStatusMessage") && data.get("waitingStatusMessage") != null) {
            waitingMsg = data.get("waitingStatusMessage").toString();
        }
        var welcomeToast = I18n.getText("KAYAK_LANE_FULL") + assignedLane + " (" + UserManager.getDisplayPseudo() + ")";
        if (data.hasKey("message") && data.get("message") != null) {
            welcomeToast = data.get("message").toString();
        } else if (data.hasKey("guestName") && data.get("guestName") != null) {
            welcomeToast = I18n.getText("WELCOME_TOAST_PREFIX") + data.get("guestName").toString() + " ! " + I18n.getText("KAYAK_LANE_FULL") + assignedLane;
        }
        if (_userId.length() == 0 || _userId.equals("anonymous")) {
            _userId = UserManager.getUserId();
        }
        // Rester en attente du départ (premier coup de rame ou top départ de l'hôte) :
        // ne pas marquer READY ni déclencher d'envoi FTMS/télémétrie dès la validation du PIN.
        _isBleRowerReady = false;
        if (waitingMsg.length() == 0) {
            waitingMsg = I18n.getText("KAYAK_LANE_FULL") + assignedLane + " - " + I18n.getText("BLE_WAIT_WAKE");
        }

        triggerApprovalVibe();

        var startMode = "manual";
        if (data.hasKey("startMode") && data.get("startMode") != null) {
            startMode = data.get("startMode").toString();
        }

        if (_view != null) {
            var view = _view as RowerView;
            view.setPrivateSalonMode(true, gameMode);
            view.setStartMode(startMode);
            view.setAssignedLane(assignedLane);
            view.setBotsEnabled(hasBots);
            view.setLobbyInfo(countdown, totalPlayers, _targetDistance);
            if (waitingMsg.length() > 0) {
                view.setWaitingStatusMessage(waitingMsg);
            }
            view.showSuccess(welcomeToast, 3);
        }

        var isPending = false;
        if (data.hasKey("status") && data.get("status") != null && data.get("status").toString().equals("pending_approval")) {
            isPending = true;
        } else if (data.hasKey("approvalStatus") && data.get("approvalStatus") != null && data.get("approvalStatus").toString().equals("pending")) {
            isPending = true;
        }

        if (isPending) {
            _isRaceEngaged = false;
            _activityStatus = "pending_approval";
            if (_view != null) {
                (_view as RowerView).setIsLateJoiner(false);
                (_view as RowerView).setAppState(RowerView.STATE_PENDING_APPROVAL);
            }
        } else {
            _isRaceEngaged = true;
            _activityStatus = "waiting";
            if (_view != null) {
                (_view as RowerView).setIsLateJoiner(false);
                (_view as RowerView).setAppState(RowerView.STATE_WAITING_START);
            }
            if (_isWristMode) {
                _wristEstimator.restart();
            }
            _syncManager.fetchUserProfile(_userId);
        }
    }

    public function onRoomReadyConfirmed(data as Dictionary) as Void {
        if (_view != null && data != null) {
            var view = _view as RowerView;
            if (data.hasKey("waitingStatusMessage") && data.get("waitingStatusMessage") != null) {
                view.setWaitingStatusMessage(data.get("waitingStatusMessage").toString());
            } else {
                view.setWaitingStatusMessage(I18n.getText("BLE_READY_WAIT_START"));
            }
            if (data.hasKey("countdownSeconds") && data.get("countdownSeconds") != null) {
                var cs = data.get("countdownSeconds") as Number;
                if (cs > 0) {
                    _isWaitingForReadyOrHost = false;
                    view.setLobbyInfo(cs, view.getConnectedPlayers(), _targetDistance);
                }
            }
        }
    }

    public function onApprovalStatusResponse(code as Number, data as Dictionary or String or Null) as Void {
        if (_view == null || (_view as RowerView).getAppState() != RowerView.STATE_PENDING_APPROVAL) {
            return;
        }

        if (code == 200 && data != null && data instanceof Dictionary) {
            var dict = data as Dictionary;
            var st = dict.get("status");
            if (st != null && st.toString().equals("approved")) {
                _isRaceEngaged = true;
                _activityStatus = "waiting";
                if (dict.hasKey("targetDistance") && dict.get("targetDistance") != null) {
                    _targetDistance = dict.get("targetDistance") as Number;
                }
                triggerApprovalVibe();
                (_view as RowerView).showSuccess(I18n.getText("PENDING_APPROVED"), 2);
                (_view as RowerView).setAppState(RowerView.STATE_WAITING_START);
                if (_isWristMode) {
                    _wristEstimator.restart();
                }
                _syncManager.fetchUserProfile(_userId);
            } else if (st != null && st.toString().equals("rejected")) {
                _isRaceEngaged = false;
                _activityId = "";
                _activityStatus = "waiting";
                triggerRejectVibe();
                (_view as RowerView).showWarning(I18n.getText("PENDING_REJECTED"), 3);
                (_view as RowerView).setAppState(RowerView.STATE_MENU);
            }
        } else if (code == 403) {
            _isRaceEngaged = false;
            _activityId = "";
            _activityStatus = "waiting";
            triggerRejectVibe();
            (_view as RowerView).showWarning(I18n.getText("PENDING_REJECTED"), 3);
            (_view as RowerView).setAppState(RowerView.STATE_MENU);
        }
    }

    public function onPinJoinFailed(responseCode as Number, data as Dictionary or String or Null) as Void {
        _isRaceEngaged = false;
        _activityId = "";
        _privateRoomAutoJoining = false;
        triggerRejectVibe();
        if (_view != null) {
            var msg = I18n.getText("PIN_ERR_INVALID");
            if (responseCode == 409) {
                msg = I18n.getText("PIN_ERR_FULL");
            } else if (responseCode == 403) {
                msg = I18n.getText("PIN_ERR_DENIED");
            } else if (responseCode == 410) {
                msg = I18n.getText("PIN_ERR_ENDED");
            } else if (responseCode == 401) {
                msg = I18n.getText("PIN_ERR_NOT_PAIRED");
            } else if (data != null && data instanceof Dictionary && (data as Dictionary).hasKey("error")) {
                var errStr = (data as Dictionary).get("error").toString().toLower();
                if (errStr.find("complet") != null || errStr.find("quota") != null || errStr.find("capacit") != null || errStr.find("full") != null || errStr.find("capacity") != null) {
                    msg = I18n.getText("PIN_ERR_FULL");
                } else if (errStr.find("termin") != null || errStr.find("lanc") != null || errStr.find("ended") != null || errStr.find("finished") != null || errStr.find("started") != null) {
                    msg = I18n.getText("PIN_ERR_ENDED");
                } else if (errStr.find("r\u00e9serv") != null || errStr.find("reserv") != null || errStr.find("refus") != null || errStr.find("requis") != null || errStr.find("denied") != null || errStr.find("required") != null) {
                    msg = I18n.getText("PIN_ERR_DENIED");
                } else if (responseCode == 400 || responseCode == 404) {
                    msg = I18n.getText("PIN_ERR_BAD_CODE");
                } else {
                    msg = I18n.getText("PIN_ERR_ROOM");
                }
            } else if (responseCode == 400 || responseCode == 404) {
                msg = I18n.getText("PIN_ERR_BAD_CODE");
            }
            (_view as RowerView).showWarning(msg, 3);
            if ((_view as RowerView).getAppState() == RowerView.STATE_PRIVATE_ROOM_WAIT) {
                startPrivateRoomWaitTimer();
            }
        }
    }
}

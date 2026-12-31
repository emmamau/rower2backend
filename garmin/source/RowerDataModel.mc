import Toybox.Lang;
import Toybox.Math;
import Toybox.StringUtil;

class RowerDataModel {

    // Connection states (aligned with rower.iq)
    public static const STATE_DISCONNECTED       = 0;
    public static const STATE_SCANNING           = 1;
    public static const STATE_CONNECTING         = 2;
    public static const STATE_CONNECTED_FTMS         = 3;
    public static const STATE_CONNECTED_SMARTROW     = 4;
    public static const STATE_CONNECTED_WRIST        = 5;
    public static const STATE_CONNECTED_FLUTTER_FTMS = 6;

    public var connectionState as Number = STATE_DISCONNECTED;
    public var deviceName as String = I18n.getText("BLE_SCAN_SHORT");
    public var isFlutterReceiverReconnecting as Boolean = false;

    // Unified real-time & session rowing metrics
    public var strokeRate as Float = 0.0f;       // strokes/min (SPM)
    public var strokeCount as Number = 0;        // tared session strokes
    public var avgStrokeRate as Float = 0.0f;    // strokes/min
    public var maxStrokeRate as Float = 0.0f;    // strokes/min
    public var totalDistance as Number = 0;      // tared session distance in meters
    public var instantPace as Number = 0;        // seconds per 500m
    public var avgPace as Number = 0;            // seconds per 500m
    public var instantPower as Number = 0;       // Watts
    public var avgPower as Number = 0;           // Watts
    public var maxPower as Number = 0;           // Watts
    public var work as Float = 0.0f;             // Joules (J)
    public var force as Number = 0;              // Newtons (N)
    public var avgForce as Number = 0;           // Newtons (N)
    public var maxForce as Number = 0;           // Newtons (N)
    public var avgWork as Float = 0.0f;          // Joules (J)
    public var totalWorkJ as Float = 0.0f;       // Cumulative mechanical work (J)
    public var handleLengthCm as Number = 0;     // cm
    public var avgHandleLengthCm as Number = 0;  // cm
    public var strokeQuality as Number = 0;      // Force-curve efficiency % (0-100, SmartRow peak force)
    public var avgStrokeQuality as Number = 0;   // Average stroke quality % (0-100)
    public var resistanceLevel as Number = 0;
    public var totalEnergy as Number = 0;        // kcal
    public var energyPerHour as Number = 0;
    public var energyPerMinute as Number = 0;
    public var heartRate as Number = 0;          // bpm (watch sensor or BLE)
    public var bleHeartRate as Number = 0;       // bpm from BLE rower
    public var metabolicEq as Float = 0.0f;      // METs
    public var elapsedTime as Number = 0;        // session seconds
    public var remainingTime as Number = 0;      // seconds
    public var rawFlags as Number = 0;
    public var speedCmS as Number = 0;           // cm/s

    // Session & movement flags
    public var workoutStarted as Boolean = false;
    public var isPaused as Boolean = false;
    public var hasStartedRowing as Boolean = false;
    public var isHalted as Boolean = true;
    // True when physical movement is detected on hardware before race start (false-start guard)
    public var liveMovementDetected as Boolean = false;

    // Hardware tare, Merach decimeter scaling & dead-reckoning accumulators (ported from rower.iq)
    private var _hasHardwareDistance as Boolean = false;
    private var _accumulatedDistanceMetersFloat as Float = 0.0f;
    private var _isDecimeterDistance as Boolean = false;
    private var _baselineRawDistance as Number = 0;
    private var _baselineRawStrokes as Number = 0;
    private var _isFirstPacketAfterConnect as Boolean = true;
    private var _lastRawDistance as Number = 0;
    private var _distanceOffset as Number = 0;
    private var _lastRawStrokes as Number = 0;
    private var _strokesOffset as Number = 0;
    private var _haltedByTimeout as Boolean = false;
    private var _secondsSinceLastStrokeOrDist as Number = 0;
    private var _secondsSinceLastPacket as Number = 0;
    private var _sessionTimerSec as Number = 0;
    private var _hasNativeSmartRowWatts as Boolean = false;
    private var _lastSmartRowWork as Float = 0.0f;
    private var _lastSmartRowHandleCm as Number = 0;

    // SmartRow stream defragmentation buffer across BLE notification chunks
    private var _srRxFrameChars as Array<Char> = new [48] as Array<Char>;
    private var _srRxFrameLen as Number = 0;
    private var _srRxIsRecord as Boolean = false;

    // Running session average accumulators
    private var _wattsSum as Long = 0L;
    private var _wattsSamples as Number = 0;
    private var _avgWattsFloat as Float = 0.0f;
    private var _paceSum as Long = 0L;
    private var _paceSamples as Number = 0;
    private var _spmSum as Float = 0.0f;
    private var _spmSamples as Number = 0;
    private var _forceSum as Long = 0L;
    private var _forceSamples as Number = 0;
    private var _workSum as Float = 0.0f;
    private var _workSamples as Number = 0;
    private var _lastWorkStrokeCount as Number = -1;
    private var _handleLenSum as Long = 0L;
    private var _handleLenSamples as Number = 0;
    private var _qualitySum as Long = 0L;
    private var _qualitySamples as Number = 0;

    public function initialize() {
        resetMetrics();
    }

    public function isConnected() as Boolean {
        return (connectionState == STATE_CONNECTED_FTMS ||
                connectionState == STATE_CONNECTED_SMARTROW ||
                connectionState == STATE_CONNECTED_WRIST ||
                connectionState == STATE_CONNECTED_FLUTTER_FTMS);
    }

    public function isWristMode() as Boolean {
        return connectionState == STATE_CONNECTED_WRIST;
    }

    public function isFlutterFtmsMode() as Boolean {
        return connectionState == STATE_CONNECTED_FLUTTER_FTMS;
    }

    public function setWristModeConnected() as Void {
        connectionState = STATE_CONNECTED_WRIST;
        isFlutterReceiverReconnecting = false;
        deviceName = I18n.getText("WRIST_DEVICE_NAME");
        onBleConnected();
    }

    public function setFlutterFtmsConnected(name as String?) as Void {
        connectionState = STATE_CONNECTED_FLUTTER_FTMS;
        isFlutterReceiverReconnecting = false;
        deviceName = (name != null && name.length() > 0) ? name : "RowerRace FTMS";
        if (!workoutStarted) {
            onBleConnected();
        } else {
            // Reconnexion transparente après micro-coupure BLE : conserver l'activité .fit et les compteurs
            _secondsSinceLastPacket = 0;
            _isFirstPacketAfterConnect = false;
        }
    }

    //! Update rowing telemetry from 25 Hz wrist accelerometer stroke estimation
    //! peakForceN / strokeLengthM / strokeWorkJ come from the wrist virtual-flywheel model (0 = unknown)
    public function updateFromWristEstimation(
        watts as Number,
        spm as Float,
        peakForceN as Float,
        strokeLengthM as Float,
        strokeWorkJ as Float
    ) as Void {
        if (watts <= 0 || spm <= 0.0f) {
            return;
        }
        _secondsSinceLastPacket = 0;
        liveMovementDetected = true;

        var paceSec = 0;
        var spdCmS = 0;
        var cr = Math.pow(2.80f / watts.toFloat(), 1.0f / 3.0f).toFloat();
        var dp = ((500.0f * cr) + 0.5f).toNumber();
        if (dp >= 60 && dp < 600) {
            paceSec = dp;
            spdCmS = (50000 / paceSec).toNumber();
        }

        if (!workoutStarted) {
            instantPower = watts;
            strokeRate = spm;
            instantPace = paceSec;
            speedCmS = spdCmS;
            totalDistance = 0;
            strokeCount = 0;
            _accumulatedDistanceMetersFloat = 0.0f;
            return;
        }

        // Immediate Launch Distance Credit on the first validated cycle (0 extra stack locals):
        // The player has already completed 1 full verified rowing cycle (~2.2-2.6s) during ZUPT validation,
        // so seed distance immediately from spdCmS instead of staying stuck at 0 m until the next 1 Hz tick.
        if (strokeCount == 0 && totalDistance == 0 && _accumulatedDistanceMetersFloat <= 0.0f && spdCmS > 0) {
            cr = (60.0f / spm) * 0.75f;
            if (cr < 1.2f) { cr = 1.2f; }
            if (cr > 2.2f) { cr = 2.2f; }
            cr = (spdCmS.toFloat() / 100.0f) * cr;
            if (cr > 10.0f) { cr = 10.0f; }
            _accumulatedDistanceMetersFloat = cr;
            totalDistance = (cr + 0.5f).toNumber();
        }

        onActiveRowingDetected();
        strokeCount += 1;
        instantPower = watts;
        strokeRate = spm;
        instantPace = paceSec;
        speedCmS = spdCmS;

        if (instantPower > maxPower) {
            maxPower = instantPower;
        }
        _wattsSum += instantPower;
        _wattsSamples += 1;
        _avgWattsFloat = _wattsSum.toFloat() / _wattsSamples.toFloat();
        avgPower = (_avgWattsFloat + 0.5f).toNumber();

        work = (strokeWorkJ > 0.0f) ? strokeWorkJ : ((instantPower.toFloat() * 60.0f) / spm);
        if (strokeLengthM > 0.0f) {
            handleLengthCm = ((strokeLengthM * 100.0f) + 0.5f).toNumber();
        } else {
            var dynHandleCm = (136.0f - (1.2f * spm)).toNumber();
            if (dynHandleCm < 80) { dynHandleCm = 80; }
            if (dynHandleCm > 135) { dynHandleCm = 135; }
            handleLengthCm = dynHandleCm;
        }
        if (peakForceN > 0.0f) {
            force = (peakForceN + 0.5f).toNumber();
        } else {
            var effLenM = handleLengthCm.toFloat() / 100.0f;
            if (effLenM > 0.0f && work > 0.0f) {
                force = (work / effLenM).toNumber();
            }
        }

        updateRunningAverages(false, false);
        updateBiomechStats(false);
    }

    //! Adds strokes missed by the wrist detector (harmonic gaps) to the stroke counter only.
    public function addImputedStrokes(count as Number) as Void {
        if (count > 0 && workoutStarted) {
            strokeCount += count;
        }
    }

    //! Updates coasting flywheel power & pace during wrist deceleration without counting a new stroke
    public function updateWristCoastingWatts(watts as Number) as Void {
        if (connectionState != STATE_CONNECTED_WRIST) {
            return;
        }
        if (watts <= 0) {
            onWristIdleTick();
            return;
        }
        liveMovementDetected = false;
        instantPower = watts;
        var cr = Math.pow(2.80f / watts.toFloat(), 1.0f / 3.0f).toFloat();
        var dp = ((500.0f * cr) + 0.5f).toNumber();
        if (dp >= 60 && dp < 600) {
            instantPace = dp;
            speedCmS = (50000 / instantPace).toNumber();
        } else {
            instantPace = 0;
            speedCmS = 0;
        }
    }

    //! Called by WristRowerEstimator when no rhythmic stroke is detected for IDLE_TIMEOUT_SEC
    public function onWristIdleTick() as Void {
        if (connectionState != STATE_CONNECTED_WRIST) {
            return;
        }
        liveMovementDetected = false;
        if (!workoutStarted) {
            instantPower = 0;
            strokeRate = 0.0f;
            instantPace = 0;
            speedCmS = 0;
            force = 0;
        } else if (hasStartedRowing && !isHalted) {
            onRowingHalted(true);
        }
    }

    public function isMerachRower() as Boolean {
        var upper = deviceName.toUpper();
        return (upper.find("MERACH") != null || upper.find("MRK") != null || upper.find("MR-") != null || upper.find("NOVAROW") != null);
    }

    public function resetMetrics() as Void {
        strokeRate = 0.0f;
        strokeCount = 0;
        avgStrokeRate = 0.0f;
        maxStrokeRate = 0.0f;
        totalDistance = 0;
        instantPace = 0;
        avgPace = 0;
        instantPower = 0;
        avgPower = 0;
        maxPower = 0;
        work = 0.0f;
        force = 0;
        avgForce = 0;
        maxForce = 0;
        avgWork = 0.0f;
        totalWorkJ = 0.0f;
        handleLengthCm = 0;
        avgHandleLengthCm = 0;
        strokeQuality = 0;
        avgStrokeQuality = 0;
        resistanceLevel = 0;
        totalEnergy = 0;
        energyPerHour = 0;
        energyPerMinute = 0;
        bleHeartRate = 0;
        metabolicEq = 0.0f;
        elapsedTime = 0;
        remainingTime = 0;
        rawFlags = 0;
        speedCmS = 0;

        workoutStarted = false;
        isPaused = false;
        hasStartedRowing = false;
        isHalted = true;
        liveMovementDetected = false;

        _hasHardwareDistance = false;
        _accumulatedDistanceMetersFloat = 0.0f;
        _isDecimeterDistance = false;
        _baselineRawDistance = 0;
        _baselineRawStrokes = 0;
        _isFirstPacketAfterConnect = true;
        _lastRawDistance = 0;
        _distanceOffset = 0;
        _lastRawStrokes = 0;
        _strokesOffset = 0;
        _haltedByTimeout = false;
        _secondsSinceLastStrokeOrDist = 0;
        _secondsSinceLastPacket = 0;
        _sessionTimerSec = 0;
        _hasNativeSmartRowWatts = false;
        _lastSmartRowWork = 0.0f;
        _lastSmartRowHandleCm = 0;

        _wattsSum = 0L;
        _wattsSamples = 0;
        _avgWattsFloat = 0.0f;
        _paceSum = 0L;
        _paceSamples = 0;
        _spmSum = 0.0f;
        _spmSamples = 0;
        _forceSum = 0L;
        _forceSamples = 0;
        _workSum = 0.0f;
        _workSamples = 0;
        _lastWorkStrokeCount = -1;
        _handleLenSum = 0L;
        _handleLenSamples = 0;
        _qualitySum = 0L;
        _qualitySamples = 0;
        _srRxFrameLen = 0;
        _srRxIsRecord = false;
    }

    //! Start active race/solo session: tare hardware counters to zero cleanly (ported from rower.iq)
    public function startWorkout() as Void {
        workoutStarted = true;
        isPaused = false;
        hasStartedRowing = true;
        isHalted = false;
        liveMovementDetected = false;
        _secondsSinceLastStrokeOrDist = 0;
        _secondsSinceLastPacket = 0;
        _sessionTimerSec = 0;
        _hasNativeSmartRowWatts = false;
        _lastSmartRowWork = 0.0f;
        _lastSmartRowHandleCm = 0;

        if (connectionState == STATE_CONNECTED_FLUTTER_FTMS) {
            // En Mode 2 (Récepteur FTMS Flutter), Flutter diffuse déjà la distance tarée de la course
            _baselineRawDistance = 0;
            _baselineRawStrokes = 0;
        } else {
            if (_lastRawDistance > 0) {
                _baselineRawDistance = _lastRawDistance;
            }
            if (_lastRawStrokes > 0) {
                _baselineRawStrokes = _lastRawStrokes;
            }
        }
        _distanceOffset = 0;
        _strokesOffset = 0;
        totalDistance = 0;
        strokeCount = 0;
        _accumulatedDistanceMetersFloat = 0.0f;
        elapsedTime = 0;
        instantPace = 0;
        avgPace = 0;
        instantPower = 0;
        avgPower = 0;
        maxPower = 0;
        strokeRate = 0.0f;
        avgStrokeRate = 0.0f;
        maxStrokeRate = 0.0f;
        work = 0.0f;
        force = 0;
        avgForce = 0;
        maxForce = 0;
        avgWork = 0.0f;
        totalWorkJ = 0.0f;
        avgHandleLengthCm = 0;
        strokeQuality = 0;
        avgStrokeQuality = 0;
        totalEnergy = 0;

        _wattsSum = 0L;
        _wattsSamples = 0;
        _avgWattsFloat = 0.0f;
        _paceSum = 0L;
        _paceSamples = 0;
        _spmSum = 0.0f;
        _spmSamples = 0;
        _forceSum = 0L;
        _forceSamples = 0;
        _workSum = 0.0f;
        _workSamples = 0;
        _lastWorkStrokeCount = -1;
        _handleLenSum = 0L;
        _handleLenSamples = 0;
        _qualitySum = 0L;
        _qualitySamples = 0;
        _srRxFrameLen = 0;
        _srRxIsRecord = false;
    }

    //! Returns authoritative race session timer seconds
    public function getSessionTimerSec() as Number {
        return _sessionTimerSec;
    }

    //! Re-tare current hardware counters (e.g. after false start penalty unlock)
    public function reTareToZero() as Void {
        _baselineRawDistance = _lastRawDistance;
        _baselineRawStrokes = _lastRawStrokes;
        _distanceOffset = 0;
        _strokesOffset = 0;
        totalDistance = 0;
        strokeCount = 0;
        _accumulatedDistanceMetersFloat = 0.0f;
    }

    //! Force align distance with server authoritative or realistic distance
    public function alignDistance(dist as Number) as Void {
        if (dist <= 0) {
            _baselineRawDistance = _lastRawDistance;
            _distanceOffset = 0;
            totalDistance = 0;
            _accumulatedDistanceMetersFloat = 0.0f;
            return;
        }
        // Never roll back distance due to HTTP round-trip latency
        if (dist <= totalDistance && totalDistance > 0) {
            return;
        }
        var curRelD = (_hasHardwareDistance && _lastRawDistance >= _baselineRawDistance) ? (_lastRawDistance - _baselineRawDistance) : 0;
        _distanceOffset = dist - curRelD;
        totalDistance = dist;
        if (dist.toFloat() > _accumulatedDistanceMetersFloat) {
            _accumulatedDistanceMetersFloat = dist.toFloat();
        }
    }

    //! Force exact distance (used when clamping premature finish to targetDistance - 1 or snapping to targetDistance)
    public function forceDistance(dist as Number) as Void {
        if (dist <= 0) {
            alignDistance(0);
            return;
        }
        var curRelD = (_hasHardwareDistance && _lastRawDistance >= _baselineRawDistance) ? (_lastRawDistance - _baselineRawDistance) : 0;
        _distanceOffset = dist - curRelD;
        totalDistance = dist;
        _accumulatedDistanceMetersFloat = dist.toFloat();
    }

    //! Synchronize watch distance accumulator with authoritative server Concept2 distance (normDistM)
    public function syncServerDistance(serverDist as Number, targetDist as Number) as Void {
        if (serverDist <= 0) {
            return;
        }
        if (serverDist > totalDistance) {
            alignDistance(serverDist);
            return;
        }
        // If watch is slightly ahead of server (e.g. +1m to +4m due to initial stroke offset),
        // pull back the float accumulator toward serverDist + 1 stroke margin so watch & web converge smoothly
        var inFlightAllowance = (instantPower > 0) ? 4.0f : 0.0f;
        var maxFloatAllowed = serverDist.toFloat() + inFlightAllowance;
        if (_accumulatedDistanceMetersFloat > maxFloatAllowed) {
            _accumulatedDistanceMetersFloat = maxFloatAllowed;
        }
        // Prevent watch from sitting at targetDist while server has not yet reached targetDist
        if (targetDist > 0 && totalDistance >= targetDist && serverDist < targetDist) {
            forceDistance(targetDist - 1);
        }
    }

    //! Called by BleDelegate when BLE connection is established
    public function onBleConnected() as Void {
        _secondsSinceLastPacket = 0;
        _secondsSinceLastStrokeOrDist = 0;
        _haltedByTimeout = false;
        _srRxFrameLen = 0;
        _srRxIsRecord = false;
        if (!workoutStarted || !hasStartedRowing) {
            _isFirstPacketAfterConnect = true;
            _distanceOffset = 0;
            _strokesOffset = 0;
        } else {
            // Reconnection mid-race: preserve session distance & stroke offsets!
            _isFirstPacketAfterConnect = false;
        }
    }

    private function applyIdleState() as Void {
        totalDistance = 0;
        strokeCount = 0;
        _accumulatedDistanceMetersFloat = 0.0f;
        instantPace = 0;
        avgPace = 0;
        instantPower = 0;
        avgPower = 0;
        strokeRate = 0.0f;
        avgStrokeRate = 0.0f;
        maxStrokeRate = 0.0f;
        speedCmS = 0;
        work = 0.0f;
        force = 0;
        totalEnergy = 0;
        isHalted = true;
        hasStartedRowing = false;
    }

    private function onActiveRowingDetected() as Void {
        hasStartedRowing = true;
        isHalted = false;
        _haltedByTimeout = false;
        _secondsSinceLastStrokeOrDist = 0;
        if (work <= 0.0f && _lastSmartRowWork > 0.0f) {
            work = _lastSmartRowWork;
        }
        if (handleLengthCm <= 0 && _lastSmartRowHandleCm > 0) {
            handleLengthCm = _lastSmartRowHandleCm;
        }
    }

    private function onRowingHalted(byTimeout as Boolean) as Void {
        isHalted = true;
        _haltedByTimeout = byTimeout;
        instantPower = 0;
        strokeRate = 0.0f;
        instantPace = 0;
        speedCmS = 0;
        liveMovementDetected = false;
    }

    //! Called once per second by app timer
    public function onOneSecondTick() as Void {
        _secondsSinceLastPacket += 1;

        if (_secondsSinceLastPacket >= 3) {
            liveMovementDetected = false;
        }

        if (!workoutStarted || isPaused) {
            if (_secondsSinceLastPacket >= 3) {
                instantPower = 0;
                strokeRate = 0.0f;
                instantPace = 0;
                speedCmS = 0;
                force = 0;
            }
            return;
        }

        // Advance authoritative race session timer
        _sessionTimerSec += 1;
        elapsedTime = _sessionTimerSec;

        if (!hasStartedRowing || isHalted) {
            return;
        }

        // Official Concept2 kinematic distance integration across all rower models:
        // Speed v_C2 (m/s) = (Watts / 2.80)^(1/3) = 500 / instantPace
        var c2Speed = 0.0f;
        if (instantPower > 0) {
            c2Speed = Math.pow(instantPower.toFloat() / 2.80f, 1.0f / 3.0f).toFloat();
        } else if (instantPace >= 60 && instantPace < 600) {
            c2Speed = 500.0f / instantPace.toFloat();
        }
        if (c2Speed > 8.33f) {
            c2Speed = 8.33f;
        }
        if (c2Speed > 0.0f) {
            _accumulatedDistanceMetersFloat += c2Speed;
            var c2Dist = (_accumulatedDistanceMetersFloat + 0.5f).toNumber();
            if (c2Dist > totalDistance) {
                totalDistance = c2Dist;
            }
            var curRelD = (_hasHardwareDistance && _lastRawDistance >= _baselineRawDistance) ? (_lastRawDistance - _baselineRawDistance) : 0;
            _distanceOffset = totalDistance - curRelD;
        }

        _secondsSinceLastStrokeOrDist += 1;
        if (_secondsSinceLastStrokeOrDist >= 10 || _secondsSinceLastPacket >= 12) {
            onRowingHalted(true);
        }
    }

    // =========================================================================
    // 1. FTMS ROWER DATA PARSER (0x2AD1) - Ported directly from rower.iq
    // =========================================================================
    public function parseFtmsRowerData(bytes as ByteArray) as Void {
        var size = bytes.size();
        if (size < 2) {
            return;
        }

        var flags = (bytes[0] & 0xFF) | ((bytes[1] & 0xFF) << 8);
        rawFlags = flags;
        var offset = 2;

        var rawStrokes = _lastRawStrokes;
        var rawDistance = _lastRawDistance;
        var rawRemaining = remainingTime;
        var parsedElapsed = -1;

        var hasPacketSpm = false;
        var hasPacketWatts = false;
        var hasPacketPace = false;
        var hasPacketAvgSpm = false;
        var hasPacketAvgPace = false;
        var hasPacketAvgWatts = false;
        var hasPacketElapsed = false;

        var packetSpm = 0.0f;
        var packetPace = 0;
        var packetWatts = 0;

        // Bit 0: More Data (0 = Stroke Rate uint8 [0.5 spm] + Stroke Count uint16 present)
        if ((flags & 0x0001) == 0) {
            if (offset + 3 <= size) {
                var rawSpm = bytes[offset] & 0xFF;
                packetSpm = rawSpm.toFloat() * 0.5f;
                rawStrokes = (bytes[offset + 1] & 0xFF) | ((bytes[offset + 2] & 0xFF) << 8);
                hasPacketSpm = true;
                offset += 3;
            }
        }

        // Bit 1: Average Stroke Rate present (uint8, 0.5 spm)
        if ((flags & 0x0002) != 0 && (offset + 1) <= size) {
            var parsedAvgSpm = (bytes[offset] & 0xFF).toFloat() * 0.5f;
            if (parsedAvgSpm > 0.0f) {
                avgStrokeRate = parsedAvgSpm;
                hasPacketAvgSpm = true;
            }
            offset += 1;
        }

        // Bit 2: Total Distance present (uint24, meters)
        if ((flags & 0x0004) != 0 && (offset + 3) <= size) {
            rawDistance = (bytes[offset] & 0xFF) | ((bytes[offset + 1] & 0xFF) << 8) | ((bytes[offset + 2] & 0xFF) << 16);
            if (rawDistance > 0) {
                _hasHardwareDistance = true;
            }
            offset += 3;
        }

        // Bit 3: Instantaneous Pace present (uint16, seconds/500m)
        if ((flags & 0x0008) != 0 && (offset + 2) <= size) {
            var rawPace = (bytes[offset] & 0xFF) | ((bytes[offset + 1] & 0xFF) << 8);
            hasPacketPace = true;
            if (rawPace != 0xFFFF && rawPace > 0) {
                packetPace = rawPace;
            }
            offset += 2;
        }

        // Bit 4: Average Pace present (uint16, seconds/500m)
        if ((flags & 0x0010) != 0 && (offset + 2) <= size) {
            var rawAvgPace = (bytes[offset] & 0xFF) | ((bytes[offset + 1] & 0xFF) << 8);
            if (rawAvgPace > 0 && rawAvgPace != 0xFFFF) {
                avgPace = rawAvgPace;
                hasPacketAvgPace = true;
            }
            offset += 2;
        }

        // Bit 5: Instantaneous Power present (sint16, Watts)
        if ((flags & 0x0020) != 0 && (offset + 2) <= size) {
            var rawWatts = (bytes[offset] & 0xFF) | ((bytes[offset + 1] & 0xFF) << 8);
            if (rawWatts > 32767) {
                rawWatts -= 65536;
            }
            if (rawWatts > 0) {
                packetWatts = rawWatts;
            }
            hasPacketWatts = true;
            offset += 2;
        }

        // Bit 6: Average Power present (sint16, Watts)
        if ((flags & 0x0040) != 0 && (offset + 2) <= size) {
            var rawAvgWatts = (bytes[offset] & 0xFF) | ((bytes[offset + 1] & 0xFF) << 8);
            if (rawAvgWatts > 32767) {
                rawAvgWatts -= 65536;
            }
            if (rawAvgWatts > 0) {
                _avgWattsFloat = rawAvgWatts.toFloat();
                avgPower = rawAvgWatts;
                hasPacketAvgWatts = true;
            }
            offset += 2;
        }

        // Bit 7: Resistance Level present (sint16)
        if ((flags & 0x0080) != 0 && (offset + 2) <= size) {
            var rawRes = (bytes[offset] & 0xFF) | ((bytes[offset + 1] & 0xFF) << 8);
            if (rawRes > 32767) {
                rawRes -= 65536;
            }
            if (rawRes >= 0) {
                resistanceLevel = rawRes;
            }
            offset += 2;
        }

        // Bit 8: Expended Energy present (5 bytes or 2 bytes)
        if ((flags & 0x0100) != 0) {
            if (offset + 5 <= size) {
                var rawKcal = (bytes[offset] & 0xFF) | ((bytes[offset + 1] & 0xFF) << 8);
                if (rawKcal != 0xFFFF) {
                    totalEnergy = rawKcal;
                }
                energyPerHour = (bytes[offset + 2] & 0xFF) | ((bytes[offset + 3] & 0xFF) << 8);
                energyPerMinute = bytes[offset + 4] & 0xFF;
                offset += 5;
            } else if (offset + 2 <= size) {
                var rawKcal2 = (bytes[offset] & 0xFF) | ((bytes[offset + 1] & 0xFF) << 8);
                if (rawKcal2 != 0xFFFF) {
                    totalEnergy = rawKcal2;
                }
                offset += 2;
            }
        }

        // Bit 9: Heart Rate present (uint8, bpm)
        if ((flags & 0x0200) != 0 && (offset + 1) <= size) {
            bleHeartRate = bytes[offset] & 0xFF;
            if (heartRate == 0 && bleHeartRate > 0) {
                heartRate = bleHeartRate;
            }
            offset += 1;
        }

        // Bit 10: Metabolic Equivalent present (uint8, 0.1 MET)
        if ((flags & 0x0400) != 0 && (offset + 1) <= size) {
            metabolicEq = (bytes[offset] & 0xFF).toFloat() * 0.1f;
            offset += 1;
        }

        // Bit 11: Elapsed Time present (uint16 LE, seconds - Bluetooth SIG FTMS 0x2AD1)
        if ((flags & 0x0800) != 0 && (offset + 2) <= size) {
            var pElap = (bytes[offset] & 0xFF) | ((bytes[offset + 1] & 0xFF) << 8);
            if (pElap != 0xFFFF) {
                parsedElapsed = pElap;
                hasPacketElapsed = true;
            }
            offset += 2;
        }

        // Bit 12: Remaining Time present (uint16 LE, seconds)
        if ((flags & 0x1000) != 0 && (offset + 2) <= size) {
            var parsedRem = (bytes[offset] & 0xFF) | ((bytes[offset + 1] & 0xFF) << 8);
            if (parsedRem != 0xFFFF) {
                rawRemaining = parsedRem;
            }
            offset += 2;
        }

        // Mode 2 (Récepteur FTMS Flutter RowerRace) : passthrough exact des données FTMS réelles diffusées par Flutter
        if (connectionState == STATE_CONNECTED_FLUTTER_FTMS) {
            _secondsSinceLastPacket = 0;
            _isFirstPacketAfterConnect = false;
            liveMovementDetected = (packetWatts > 0) || (packetSpm > 0.0f) || (packetPace > 0 && packetPace < 600);
            if (!workoutStarted) {
                instantPower = hasPacketWatts ? packetWatts : 0;
                strokeRate = hasPacketSpm ? packetSpm : 0.0f;
                instantPace = hasPacketPace ? packetPace : 0;
                speedCmS = (instantPace > 0) ? (50000 / instantPace).toNumber() : 0;
                if (hasPacketElapsed && parsedElapsed >= 0) {
                    elapsedTime = parsedElapsed;
                }
                return;
            }
            if (isPaused) {
                return;
            }
            hasStartedRowing = true;
            isHalted = false;
            _haltedByTimeout = false;
            _secondsSinceLastStrokeOrDist = 0;
            if (_hasHardwareDistance && rawDistance >= totalDistance) {
                totalDistance = rawDistance;
                _accumulatedDistanceMetersFloat = totalDistance.toFloat();
            }
            if (rawStrokes >= strokeCount) {
                strokeCount = rawStrokes;
            }
            _lastRawDistance = rawDistance;
            _lastRawStrokes = rawStrokes;
            if (hasPacketElapsed && parsedElapsed >= 0) {
                if (parsedElapsed >= _sessionTimerSec || (_sessionTimerSec == 0 && parsedElapsed > 0)) {
                    _sessionTimerSec = parsedElapsed;
                    elapsedTime = parsedElapsed;
                }
            }
            if (hasPacketSpm) {
                strokeRate = packetSpm;
                if (strokeRate > maxStrokeRate) {
                    maxStrokeRate = strokeRate;
                }
            }
            if (hasPacketWatts) {
                instantPower = packetWatts;
                if (instantPower > maxPower) {
                    maxPower = instantPower;
                }
            }
            if (hasPacketPace) {
                instantPace = packetPace;
            } else if (instantPower > 0) {
                var crFl = Math.pow(2.80f / instantPower.toFloat(), 1.0f / 3.0f).toFloat();
                var dpFl = ((500.0f * crFl) + 0.5f).toNumber();
                if (dpFl >= 60 && dpFl < 600) {
                    instantPace = dpFl;
                }
            }
            speedCmS = (instantPace > 0) ? (50000 / instantPace).toNumber() : 0;
            if (!hasPacketAvgWatts && instantPower > 0) {
                _wattsSum += instantPower.toLong();
                _wattsSamples += 1;
                avgPower = (_wattsSum / _wattsSamples.toLong()).toNumber();
            }
            if (!hasPacketAvgSpm && strokeRate > 0.0f) {
                _spmSum += strokeRate;
                _spmSamples += 1;
                avgStrokeRate = _spmSum / _spmSamples.toFloat();
            }
            if (!hasPacketAvgPace && instantPace > 0 && instantPace < 600) {
                _paceSum += instantPace.toLong();
                _paceSamples += 1;
                avgPace = (_paceSum / _paceSamples.toLong()).toNumber();
            }
            remainingTime = rawRemaining;
            return;
        }

        // Detect and correct decimeter distance scaling (0.1m units) commonly sent by MERACH rowers
        if (_hasHardwareDistance && rawDistance > 0) {
            if (!_isDecimeterDistance) {
                var detectDecimeter = false;
                var dRawDist = (rawDistance > _lastRawDistance && _lastRawDistance > 0) ? (rawDistance - _lastRawDistance) : 0;
                var dRawStrokes = (rawStrokes > _lastRawStrokes && _lastRawStrokes > 0) ? (rawStrokes - _lastRawStrokes) : 0;
                if (isMerachRower()) {
                    if (dRawStrokes > 0 && (dRawDist.toFloat() / dRawStrokes.toFloat()) >= 20.0f) {
                        detectDecimeter = true;
                    } else if (_lastRawDistance == 0 && rawStrokes > 0 && (rawDistance.toFloat() / rawStrokes.toFloat()) >= 20.0f) {
                        detectDecimeter = true;
                    }
                } else if (dRawStrokes > 0 && (dRawDist.toFloat() / dRawStrokes.toFloat()) >= 35.0f) {
                    detectDecimeter = true;
                }

                if (detectDecimeter) {
                    _isDecimeterDistance = true;
                    if (_baselineRawDistance > 0) {
                        _baselineRawDistance = (_baselineRawDistance + 5) / 10;
                    }
                    if (_lastRawDistance > 0) {
                        _lastRawDistance = (_lastRawDistance + 5) / 10;
                    }
                }
            }
            if (_isDecimeterDistance) {
                rawDistance = (rawDistance + 5) / 10;
            }
        }

        _secondsSinceLastPacket = 0;

        var hasCounters = hasPacketSpm || ((flags & 0x0004) != 0);
        var hasActiveMovement = (!hasCounters) && (packetWatts > 10);

        if (_isFirstPacketAfterConnect) {
            _isFirstPacketAfterConnect = false;
            var firstPacketMoving = (packetWatts > 10) || (packetSpm > 0.0f) || (packetPace > 0 && packetPace < 360);
            liveMovementDetected = firstPacketMoving;
            if (!workoutStarted || !hasStartedRowing) {
                _baselineRawDistance = rawDistance;
                _baselineRawStrokes = rawStrokes;
                _lastRawDistance = rawDistance;
                _lastRawStrokes = rawStrokes;
                _distanceOffset = 0;
                _strokesOffset = 0;
                remainingTime = rawRemaining;
                if (!firstPacketMoving) {
                    applyIdleState();
                    return;
                }
            }
        }

        // Track live physical movement even before workout starts (for false-start guard)
        liveMovementDetected = (rawDistance > _lastRawDistance) || (rawStrokes > _lastRawStrokes) || (packetSpm > 0.0f && packetWatts > 10) || (packetWatts > 10) || (packetPace > 0 && packetPace < 360);

        if (!workoutStarted) {
            _baselineRawDistance = rawDistance;
            _baselineRawStrokes = rawStrokes;
            _lastRawDistance = rawDistance;
            _lastRawStrokes = rawStrokes;
            totalDistance = 0;
            strokeCount = 0;
            _accumulatedDistanceMetersFloat = 0.0f;
            if (packetWatts > 0) {
                instantPower = packetWatts;
            }
            if (packetSpm > 0.0f) {
                strokeRate = packetSpm;
            }
            if (packetPace > 0) {
                instantPace = packetPace;
                speedCmS = (50000 / packetPace).toNumber();
                if (instantPower <= 0 && packetPace < 600) {
                    var srPre = packetPace.toFloat() / 500.0f;
                    var denomPre = srPre * srPre * srPre;
                    if (denomPre > 0.0f) {
                        instantPower = ((2.80f / denomPre) + 0.5f).toNumber();
                    }
                }
            } else if (instantPower > 0 && instantPace <= 0) {
                var crPre = Math.pow(2.80f / instantPower.toFloat(), 1.0f / 3.0f).toFloat();
                var dpPre = ((500.0f * crPre) + 0.5f).toNumber();
                if (dpPre >= 60 && dpPre < 600) {
                    instantPace = dpPre;
                    speedCmS = (50000 / instantPace).toNumber();
                }
            }
            return;
        }

        if (!hasStartedRowing) {
            if (_hasHardwareDistance) {
                if (_baselineRawDistance == 0 && rawDistance > 0) {
                    _baselineRawDistance = rawDistance;
                } else if (rawDistance < _baselineRawDistance) {
                    _baselineRawDistance = rawDistance;
                }
            }
            if (_baselineRawStrokes == 0 && rawStrokes > 0) {
                _baselineRawStrokes = rawStrokes;
            } else if (rawStrokes < _baselineRawStrokes) {
                _baselineRawStrokes = rawStrokes;
            }
            var deltaDist = _hasHardwareDistance ? (rawDistance - _baselineRawDistance) : 0;
            var deltaStrokes = rawStrokes - _baselineRawStrokes;
            var hasMovement = (deltaDist > 0) || (deltaStrokes > 0) || hasActiveMovement;

            _lastRawDistance = rawDistance;
            _lastRawStrokes = rawStrokes;

            if (!hasMovement) {
                return;
            }

            onActiveRowingDetected();
            if (_hasHardwareDistance) {
                totalDistance = deltaDist + _distanceOffset;
                _accumulatedDistanceMetersFloat = totalDistance.toFloat();
            } else {
                var firstStrokeDist = (packetPace > 0 && packetSpm > 0.0f) ? (30000.0f / (packetPace.toFloat() * packetSpm)) : 10.0f;
                if (firstStrokeDist < 4.0f) { firstStrokeDist = 4.0f; }
                if (firstStrokeDist > 16.0f) { firstStrokeDist = 16.0f; }
                var sCount = (deltaStrokes > 0) ? deltaStrokes : 1;
                _accumulatedDistanceMetersFloat = firstStrokeDist * sCount.toFloat();
                totalDistance = _accumulatedDistanceMetersFloat.toNumber();
            }
            strokeCount = deltaStrokes + _strokesOffset;
            remainingTime = rawRemaining;
            if (hasPacketSpm) {
                strokeRate = packetSpm;
            }
            if (hasPacketWatts) {
                instantPower = packetWatts;
            }
            if (hasPacketPace) {
                instantPace = packetPace;
            }
            speedCmS = (instantPace > 0) ? (50000 / instantPace).toNumber() : 0;
        } else {
            if (_hasHardwareDistance) {
                if (_baselineRawDistance == 0 && rawDistance > 0) {
                    _baselineRawDistance = rawDistance;
                }
            }
            // True reset only occurs when the hardware counter goes back to near zero (<= 5m) from an active count
            var distReset = _hasHardwareDistance && (_lastRawDistance >= 20) && (rawDistance <= 5);
            var strokesReset = (_lastRawStrokes >= 10) && (rawStrokes <= 2);

            if (distReset || strokesReset) {
                if (distReset) {
                    _distanceOffset += (_lastRawDistance >= _baselineRawDistance) ? (_lastRawDistance - _baselineRawDistance) : 0;
                    _baselineRawDistance = rawDistance;
                }
                if (strokesReset) {
                    _strokesOffset += (_lastRawStrokes >= _baselineRawStrokes) ? (_lastRawStrokes - _baselineRawStrokes) : 0;
                    _baselineRawStrokes = rawStrokes;
                }
            }

            var curRelD = (rawDistance >= _baselineRawDistance) ? (rawDistance - _baselineRawDistance) : 0;
            var curRelS = (rawStrokes >= _baselineRawStrokes) ? (rawStrokes - _baselineRawStrokes) : 0;
            if (_hasHardwareDistance) {
                var candDist = _distanceOffset + curRelD;
                // Protection against aberrant hardware counter jumps (> 50m)
                if (candDist > totalDistance + 50) {
                    _distanceOffset = totalDistance;
                    _baselineRawDistance = rawDistance;
                    candDist = totalDistance;
                } else if (candDist < totalDistance) {
                    candDist = totalDistance;
                }
                // Keep Concept2 integrated distance authoritative; only advance if within Concept2 physical bounds
                var c2IntDist = (_accumulatedDistanceMetersFloat + 0.5f).toNumber();
                if (c2IntDist > 0) {
                    totalDistance = c2IntDist;
                } else {
                    totalDistance = candDist;
                    if (totalDistance.toFloat() > _accumulatedDistanceMetersFloat) {
                        _accumulatedDistanceMetersFloat = totalDistance.toFloat();
                    }
                }
            } else if (strokeCount != (_strokesOffset + curRelS) && _accumulatedDistanceMetersFloat <= 0.0f) {
                var dS = (_strokesOffset + curRelS) - strokeCount;
                if (dS > 0) {
                    var effP = (packetPace > 0) ? packetPace : instantPace;
                    var effS = (packetSpm > 0.0f) ? packetSpm : strokeRate;
                    var sDist = (effP > 0 && effS > 0.0f) ? (30000.0f / (effP.toFloat() * effS)) : 10.0f;
                    if (sDist < 4.0f) { sDist = 4.0f; }
                    if (sDist > 16.0f) { sDist = 16.0f; }
                    _accumulatedDistanceMetersFloat += (sDist * dS.toFloat());
                    totalDistance = _accumulatedDistanceMetersFloat.toNumber();
                }
            }
            strokeCount = _strokesOffset + curRelS;
            remainingTime = rawRemaining;

            var progressed = (_hasHardwareDistance && rawDistance > _lastRawDistance) || (rawStrokes > _lastRawStrokes);
            if (progressed || packetWatts > 10 || packetSpm > 8.0f || (hasPacketPace && packetPace > 0 && packetPace < 600 && !_haltedByTimeout)) {
                onActiveRowingDetected();
            }

            _lastRawDistance = rawDistance;
            _lastRawStrokes = rawStrokes;

            // Preserve metrics across FTMS multi-packet BLE split notifications (Bit 0 = 1 "More Data")
            if (hasPacketSpm) {
                strokeRate = packetSpm;
                if (!progressed && packetSpm <= 0.0f && (!hasPacketWatts || packetWatts <= 0) && (!hasPacketPace || packetPace <= 0)) {
                    instantPower = 0;
                    instantPace = 0;
                }
            }
            if (hasPacketWatts) {
                if (packetWatts > 0) {
                    instantPower = packetWatts;
                } else if (hasPacketSpm) {
                    // Primary stroke frame with 0W: allow cross-derivation below if Pace or SPM > 0
                    instantPower = 0;
                }
            }
            if (hasPacketPace) {
                if (packetPace > 0) {
                    instantPace = packetPace;
                } else if (hasPacketSpm && (!hasPacketWatts || packetWatts <= 0)) {
                    instantPace = 0;
                }
            }
            speedCmS = (instantPace > 0) ? (50000 / instantPace).toNumber() : 0;
        }

        var effSpm = (strokeRate > 0.0f) ? strokeRate : avgStrokeRate;

        if (isHalted) {
            instantPower = 0;
            strokeRate = 0.0f;
            instantPace = 0;
            speedCmS = 0;
        } else {
            // Standardize Power <-> Pace across all rower models using the official Concept2 formula:
            // P = 2.80 * v^3  <=>  Pace (/500m) = 500 * (2.80 / P)^(1/3)
            if (instantPower <= 0 && instantPace > 0 && instantPace < 600) {
                var splitRatio = instantPace.toFloat() / 500.0f;
                var denom = splitRatio * splitRatio * splitRatio;
                if (denom > 0.0f) {
                    instantPower = ((2.80f / denom) + 0.5f).toNumber();
                }
            } else if (instantPower <= 0 && instantPace <= 0 && strokeRate > 8.0f) {
                var estPace = (185.0f - (2.5f * strokeRate)).toNumber();
                if (estPace < 95) { estPace = 95; }
                if (estPace > 240) { estPace = 240; }
                instantPace = estPace;
                speedCmS = (50000 / instantPace).toNumber();
                var sr2 = instantPace.toFloat() / 500.0f;
                var dn2 = sr2 * sr2 * sr2;
                if (dn2 > 0.0f) {
                    instantPower = ((2.80f / dn2) + 0.5f).toNumber();
                }
            }

            if (instantPower > 0) {
                var cubeRoot = Math.pow(2.80f / instantPower.toFloat(), 1.0f / 3.0f).toFloat();
                var derivedPace = ((500.0f * cubeRoot) + 0.5f).toNumber();
                if (derivedPace >= 60 && derivedPace < 600) {
                    instantPace = derivedPace;
                    speedCmS = (50000 / instantPace).toNumber();
                }
            }

            if (instantPower > 0) {
                if (instantPower > maxPower) {
                    maxPower = instantPower;
                }
                _wattsSum += instantPower;
                _wattsSamples += 1;
                if (!hasPacketAvgWatts) {
                    _avgWattsFloat = _wattsSum.toFloat() / _wattsSamples.toFloat();
                    avgPower = (_avgWattsFloat + 0.5f).toNumber();
                }
            }

            if (effSpm > 0.0f && instantPower > 0) {
                work = (instantPower.toFloat() * 60.0f) / effSpm;
            }
            var dynHandleCm = (136.0f - (1.2f * effSpm)).toNumber();
            if (dynHandleCm < 80) { dynHandleCm = 80; }
            if (dynHandleCm > 135) { dynHandleCm = 135; }
            handleLengthCm = dynHandleCm;
            var effLenM = handleLengthCm.toFloat() / 100.0f;
            if (effLenM > 0.0f && work > 0.0f) {
                force = (work / effLenM).toNumber();
            }

            updateRunningAverages(hasPacketAvgPace, hasPacketAvgSpm);
            updateBiomechStats(false);
        }
    }

    private function updateBiomechStats(isNativePeakForce as Boolean) as Void {
        if (force > maxForce) {
            maxForce = force;
        }
        if (handleLengthCm > 0) {
            _handleLenSum += handleLengthCm;
            _handleLenSamples += 1;
            avgHandleLengthCm = (_handleLenSum / _handleLenSamples).toNumber();
        }
        if (work > 0.0f) {
            if (strokeCount > _lastWorkStrokeCount) {
                var dStrokes = (_lastWorkStrokeCount < 0) ? 1 : (strokeCount - _lastWorkStrokeCount);
                if (dStrokes > 0 && dStrokes <= 5) {
                    totalWorkJ += work * dStrokes.toFloat();
                } else {
                    totalWorkJ += work;
                }
                _lastWorkStrokeCount = strokeCount;
                _workSum += work;
                _workSamples += 1;
                avgWork = _workSum / _workSamples.toFloat();
            } else if (_workSamples == 0) {
                _workSum += work;
                _workSamples += 1;
                avgWork = work;
            }
        }
        if (isNativePeakForce && work > 0.0f && force > 0 && handleLengthCm > 0) {
            var effLenM = handleLengthCm.toFloat() / 100.0f;
            var denom = force.toFloat() * effLenM;
            if (denom > 0.0f) {
                var q = Math.round((work / denom) * 100.0f).toNumber();
                if (q < 0) { q = 0; }
                if (q > 100) { q = 100; }
                strokeQuality = q;
                if (q > 0) {
                    _qualitySum += q;
                    _qualitySamples += 1;
                    avgStrokeQuality = (_qualitySum / _qualitySamples).toNumber();
                }
            }
        }
    }

    private function updateRunningAverages(hasPacketAvgPace as Boolean, hasPacketAvgSpm as Boolean) as Void {
        if (instantPace > 0 && instantPace < 600) {
            _paceSum += instantPace;
            _paceSamples += 1;
            if (!hasPacketAvgPace || avgPace <= 0) {
                avgPace = (_paceSum / _paceSamples).toNumber();
            }
        }
        if (strokeRate > 0.0f) {
            _spmSum += strokeRate;
            _spmSamples += 1;
            if (strokeRate > maxStrokeRate) {
                maxStrokeRate = strokeRate;
            }
            if (!hasPacketAvgSpm || avgStrokeRate <= 0.0f) {
                avgStrokeRate = _spmSum / _spmSamples.toFloat();
            }
        }
        if (force > 0) {
            _forceSum += force;
            _forceSamples += 1;
            avgForce = (_forceSum / _forceSamples).toNumber();
        }
    }

    // =========================================================================
    // 2. WATERROWER SMARTROW DIRECT PULLEY PARSER (0x1236) - Ported from rower.iq
    // =========================================================================
    public function parseSmartRowBytes(bytes as ByteArray) as Void {
        var size = bytes.size();
        if (size <= 0) {
            return;
        }

        for (var i = 0; i < size; i++) {
            var b = bytes[i];
            if (b == 0x0D || b == 0x0A) {
                if (_srRxFrameLen >= 6) {
                    var slice = _srRxFrameChars.slice(0, _srRxFrameLen) as Array<Char>;
                    parseSmartRowString(StringUtil.charArrayToString(slice));
                }
                _srRxFrameLen = 0;
                _srRxIsRecord = false;
            } else {
                if (_srRxFrameLen == 0) {
                    _srRxIsRecord = (b == 0x61 || b == 0x62 || b == 0x63 || b == 0x64 ||
                                     b == 0x65 || b == 0x66 || b == 0x78 || b == 0x79 || b == 0x7A);
                    if (!_srRxIsRecord) {
                        continue;
                    }
                } else if (_srRxIsRecord && _srRxFrameLen >= 1 && _srRxFrameLen <= 5) {
                    // Unscramble V3 distance digits: (b & 0x0F) | 0x30 produces ASCII '0'..'9'
                    b = (b & 0x0F) | 0x30;
                }
                if (b >= 0x20 && b <= 0x7E) {
                    if (_srRxFrameLen < 48) {
                        _srRxFrameChars[_srRxFrameLen] = b.toChar();
                        _srRxFrameLen += 1;
                    } else {
                        // Frame exceeds max valid SmartRow length: reset frame buffer
                        _srRxFrameLen = 0;
                        _srRxIsRecord = false;
                    }
                }
            }
        }
    }

    public function parseSmartRowString(event as String) as Void {
        var len = event.length();
        if (len < 6) {
            return;
        }

        _secondsSinceLastPacket = 0;

        var normalized = normalizeSmartRowField(event);
        var msgType = normalized.substring(0, 1);
        if (msgType == null) {
            return;
        }

        // Distance is in characters [1..6) for messages a..f and force-curve frames x..z
        if (msgType.equals("a") || msgType.equals("b") || msgType.equals("c") ||
            msgType.equals("d") || msgType.equals("e") || msgType.equals("f") ||
            msgType.equals("x") || msgType.equals("y") || msgType.equals("z")) {
            var rawDistance = safeParseInt(normalized.substring(1, 6));

            if (!workoutStarted) {
                if (_isFirstPacketAfterConnect) {
                    _isFirstPacketAfterConnect = false;
                    liveMovementDetected = false;
                } else {
                    if (rawDistance > _lastRawDistance) {
                        liveMovementDetected = true;
                    }
                }
                if (msgType.equals("d") && len >= 13) {
                    var idleStrokes = safeParseInt(normalized.substring(9, 13));
                    if (idleStrokes > _lastRawStrokes && _lastRawStrokes > 0) {
                        liveMovementDetected = true;
                    }
                    _baselineRawStrokes = idleStrokes;
                    _lastRawStrokes = idleStrokes;
                }
                _baselineRawDistance = rawDistance;
                _lastRawDistance = rawDistance;
                _hasHardwareDistance = true;
                totalDistance = 0;
                strokeCount = 0;
                _accumulatedDistanceMetersFloat = 0.0f;
            } else if (_isFirstPacketAfterConnect) {
                _isFirstPacketAfterConnect = false;
                _lastRawDistance = rawDistance;
                _hasHardwareDistance = true;
                _baselineRawDistance = rawDistance;
                if (!hasStartedRowing) {
                    totalDistance = 0;
                    _accumulatedDistanceMetersFloat = 0.0f;
                } else {
                    _distanceOffset = totalDistance;
                }
            } else if (!hasStartedRowing) {
                if (_baselineRawDistance == 0 && rawDistance > 0) {
                    _baselineRawDistance = rawDistance;
                }
                if (rawDistance > _baselineRawDistance) {
                    onActiveRowingDetected();
                    totalDistance = rawDistance - _baselineRawDistance + _distanceOffset;
                    _accumulatedDistanceMetersFloat = totalDistance.toFloat();
                } else {
                    totalDistance = 0;
                    _accumulatedDistanceMetersFloat = 0.0f;
                }
                _lastRawDistance = rawDistance;
                _hasHardwareDistance = true;
            } else {
                var distReset = (_lastRawDistance >= 20) && (rawDistance <= 5);
                if (distReset) {
                    _distanceOffset += (_lastRawDistance >= _baselineRawDistance) ? (_lastRawDistance - _baselineRawDistance) : 0;
                    _baselineRawDistance = rawDistance;
                }
                var curRelD = (rawDistance >= _baselineRawDistance) ? (rawDistance - _baselineRawDistance) : 0;
                var candDist = _distanceOffset + curRelD;
                if (candDist > totalDistance + 50) {
                    _distanceOffset = totalDistance;
                    _baselineRawDistance = rawDistance;
                    candDist = totalDistance;
                } else if (candDist < totalDistance) {
                    candDist = totalDistance;
                }
                var c2IntDist = (_accumulatedDistanceMetersFloat + 0.5f).toNumber();
                if (c2IntDist > 0) {
                    totalDistance = c2IntDist;
                } else {
                    totalDistance = candDist;
                    if (totalDistance.toFloat() > _accumulatedDistanceMetersFloat) {
                        _accumulatedDistanceMetersFloat = totalDistance.toFloat();
                    }
                }
                _hasHardwareDistance = true;
                if (rawDistance > _lastRawDistance) {
                    onActiveRowingDetected();
                    liveMovementDetected = true;
                }
                _lastRawDistance = rawDistance;
            }
        }

        if (msgType.equals("a") && len >= 10) {
            if (workoutStarted && hasStartedRowing) {
                totalEnergy = safeParseInt(normalized.substring(6, 10));
            }
        } else if (msgType.equals("b") && len >= 13) {
            var parsedWork = safeParseInt(normalized.substring(7, 11)).toFloat() / 10.0f;
            var endLenIdx = (len >= 14) ? 14 : len;
            var parsedHandleCm = safeParseInt(normalizeSmartRowField(event.substring(11, endLenIdx)));
            if (parsedHandleCm <= 0) {
                parsedHandleCm = 105;
            }
            _lastSmartRowWork = parsedWork;
            _lastSmartRowHandleCm = parsedHandleCm;

            work = parsedWork;
            handleLengthCm = parsedHandleCm;
            if (work > 0.0f) {
                if (workoutStarted) {
                    onActiveRowingDetected();
                } else {
                    liveMovementDetected = true;
                }
            }
            var effLenM = handleLengthCm.toFloat() / 100.0f;
            if (effLenM > 0.0f && work > 0.0f) {
                var strokeAvgF = (work / effLenM).toNumber();
                if (force <= 0) {
                    force = strokeAvgF;
                }
                if (strokeAvgF > 0 && workoutStarted && hasStartedRowing) {
                    _forceSum += strokeAvgF;
                    _forceSamples += 1;
                    avgForce = (_forceSum / _forceSamples).toNumber();
                }
            }
            if (workoutStarted && hasStartedRowing) {
                updateBiomechStats(false);
            }
            if ((!isHalted || !workoutStarted) && !_hasNativeSmartRowWatts) {
                deriveSmartRowFallbackPower(0.0f);
            }
        } else if (msgType.equals("c") && len >= 9) {
            var rawWatts = safeParseInt(normalized.substring(6, 9));
            var srAvgWatts = 0.0f;
            if (len >= 13) {
                var endAvgIdx = (len >= 14) ? 14 : len;
                srAvgWatts = safeParseInt(normalized.substring(9, endAvgIdx)).toFloat() / 10.0f;
            }

            if (rawWatts > 0) {
                _hasNativeSmartRowWatts = true;
                if (workoutStarted) {
                    onActiveRowingDetected();
                } else {
                    liveMovementDetected = true;
                }
            }

            if (rawWatts > 0) {
                instantPower = rawWatts;
                if (workoutStarted) {
                    recordSmartRowPowerSample(instantPower);
                }
                // Normalize pace strictly from power using the official Concept2 formula
                var cr = Math.pow(2.80f / instantPower.toFloat(), 1.0f / 3.0f).toFloat();
                var dp = ((500.0f * cr) + 0.5f).toNumber();
                if (dp >= 60 && dp < 600) {
                    instantPace = dp;
                    speedCmS = (50000 / instantPace).toNumber();
                }
            } else if (_hasNativeSmartRowWatts) {
                instantPower = 0;
            } else {
                // SmartRow V3 locked 'c' frame masks rawWatts to "  0": derive exact mechanical Watts
                deriveSmartRowFallbackPower(srAvgWatts);
            }

            if (workoutStarted && hasStartedRowing) {
                if (srAvgWatts > 0.0f) {
                    _avgWattsFloat = srAvgWatts;
                    avgPower = (srAvgWatts + 0.5f).toNumber();
                } else if (_wattsSamples > 0) {
                    _avgWattsFloat = _wattsSum.toFloat() / _wattsSamples.toFloat();
                    avgPower = (_avgWattsFloat + 0.5f).toNumber();
                }
            }
        } else if (msgType.equals("d") && len >= 13) {
            // SmartRow cadence at [6..9) is in tenths of SPM (e.g. "254" = 25.4 SPM)
            var rawSpm = safeParseInt(normalized.substring(6, 9)).toFloat() / 10.0f;
            var rawStrokes = safeParseInt(normalized.substring(9, 13));
            if (!workoutStarted) {
                _baselineRawStrokes = rawStrokes;
                strokeCount = 0;
                strokeRate = rawSpm;
                if (rawSpm > 8.0f || (rawStrokes > _lastRawStrokes && _lastRawStrokes > 0)) {
                    liveMovementDetected = true;
                }
                if (!_hasNativeSmartRowWatts) {
                    deriveSmartRowFallbackPower(0.0f);
                }
            } else if (!hasStartedRowing) {
                if (_baselineRawStrokes == 0 && rawStrokes > 0) {
                    _baselineRawStrokes = rawStrokes;
                }
                if (rawStrokes > _baselineRawStrokes || rawSpm > 8.0f) {
                    onActiveRowingDetected();
                    strokeCount = (rawStrokes >= _baselineRawStrokes) ? (rawStrokes - _baselineRawStrokes + _strokesOffset) : _strokesOffset;
                } else {
                    _baselineRawStrokes = rawStrokes;
                    strokeCount = 0;
                }
                strokeRate = rawSpm;
                if (!_hasNativeSmartRowWatts) {
                    deriveSmartRowFallbackPower(0.0f);
                }
            } else {
                var strokesReset = (_lastRawStrokes >= 4) && (rawStrokes < (_lastRawStrokes - 2));
                if (strokesReset) {
                    _strokesOffset += (_lastRawStrokes >= _baselineRawStrokes) ? (_lastRawStrokes - _baselineRawStrokes) : _lastRawStrokes;
                    _baselineRawStrokes = 0;
                }
                var curRelS = (rawStrokes >= _baselineRawStrokes) ? (rawStrokes - _baselineRawStrokes) : 0;
                strokeCount = _strokesOffset + curRelS;
                if (rawStrokes > _lastRawStrokes || rawSpm > 8.0f) {
                    onActiveRowingDetected();
                }
                if (isHalted) {
                    strokeRate = 0.0f;
                } else {
                    strokeRate = rawSpm;
                    if (strokeRate > 0.0f) {
                        _spmSum += strokeRate;
                        _spmSamples += 1;
                        avgStrokeRate = _spmSum / _spmSamples.toFloat();
                    }
                    if (!_hasNativeSmartRowWatts) {
                        deriveSmartRowFallbackPower(0.0f);
                    }
                }
            }
            _lastRawStrokes = rawStrokes;
        } else if (msgType.equals("e") && len >= 12) {
            var pMin = safeParseInt(normalized.substring(6, 7));
            var pSec = safeParseInt(normalized.substring(7, 9));
            var paceInst = pMin * 60 + pSec;
            if (paceInst > 0 && paceInst < 600 && !_haltedByTimeout) {
                if (workoutStarted) {
                    onActiveRowingDetected();
                } else {
                    liveMovementDetected = true;
                }
            }
            if ((isHalted && workoutStarted) || paceInst <= 0) {
                instantPace = 0;
                speedCmS = 0;
            } else {
                instantPace = paceInst;
                speedCmS = (50000 / paceInst).toNumber();
                if (workoutStarted && instantPace < 600) {
                    _paceSum += instantPace;
                    _paceSamples += 1;
                }
                if (!_hasNativeSmartRowWatts) {
                    deriveSmartRowFallbackPower(0.0f);
                }
            }
            if (workoutStarted && hasStartedRowing) {
                var avgMin = safeParseInt(normalized.substring(9, 10));
                var avgSec = safeParseInt(normalized.substring(10, 12));
                var srAvgPace = avgMin * 60 + avgSec;
                if (srAvgPace > 0) {
                    avgPace = srAvgPace;
                } else if (_paceSamples > 0) {
                    avgPace = (_paceSum / _paceSamples).toNumber();
                }
            }
        } else if ((msgType.equals("f") || msgType.equals("x") || msgType.equals("y") || msgType.equals("z")) && len >= 7) {
            var fVal = 0;
            if (len >= 11) {
                fVal = safeParseInt(normalized.substring(7, 11));
            }
            if (fVal <= 0 && len >= 10) {
                fVal = safeParseInt(normalized.substring(6, 10));
            }
            if (fVal <= 0 && len >= 9) {
                fVal = safeParseInt(normalized.substring(6, 9));
            }
            var haltChar = (len >= 12) ? normalized.substring(11, 12) : null;
            if (haltChar != null && haltChar.equals("!") && fVal == 0) {
                force = 0;
                if (workoutStarted) {
                    onRowingHalted(false);
                }
            } else if (fVal > 0) {
                if (fVal > 15) {
                    if (workoutStarted) {
                        onActiveRowingDetected();
                    } else {
                        liveMovementDetected = true;
                    }
                }
                force = fVal;
                if (workoutStarted && hasStartedRowing) {
                    _forceSum += force;
                    _forceSamples += 1;
                    avgForce = (_forceSum / _forceSamples).toNumber();
                    updateBiomechStats(true);
                }
            }
        }
    }

    //! Derive real-time mechanical power (Watts) when SmartRow V3 pulley has not yet unlocked 'c' rawWatts
    private function deriveSmartRowFallbackPower(srAvgWatts as Float) as Void {
        var derived = 0;
        if (work > 0.0f && strokeRate > 0.0f) {
            // Exact SmartRow pulley mechanical identity: Power (W) = Work (J) * SPM / 60
            derived = (((work * strokeRate) / 60.0f) + 0.5f).toNumber();
        } else if (instantPace > 0 && instantPace < 600) {
            // Standard ergometer hydrodynamic identity: Power (W) = 2.80 / (pace / 500)^3
            var sr = instantPace.toFloat() / 500.0f;
            var denom = sr * sr * sr;
            if (denom > 0.0f) {
                derived = ((2.80f / denom) + 0.5f).toNumber();
            }
        } else if (srAvgWatts > 0.0f) {
            derived = (srAvgWatts + 0.5f).toNumber();
        }

        if (derived > 0) {
            instantPower = derived;
            if (workoutStarted) {
                onActiveRowingDetected();
                recordSmartRowPowerSample(derived);
                if (avgPower <= 0 && _wattsSamples > 0) {
                    _avgWattsFloat = _wattsSum.toFloat() / _wattsSamples.toFloat();
                    avgPower = (_avgWattsFloat + 0.5f).toNumber();
                }
            } else {
                liveMovementDetected = true;
            }
        }
    }

    private function recordSmartRowPowerSample(wattsVal as Number) as Void {
        if (wattsVal <= 0) {
            return;
        }
        if (wattsVal > maxPower) {
            maxPower = wattsVal;
        }
        _wattsSum += wattsVal;
        _wattsSamples += 1;
    }

    private function normalizeSmartRowField(field as String?) as String {
        if (field == null) {
            return "0";
        }
        var chars = field.toCharArray();
        for (var i = 0; i < chars.size(); i++) {
            if (chars[i] == ' ') {
                chars[i] = '0';
            }
        }
        return StringUtil.charArrayToString(chars);
    }

    private function safeParseInt(str as String?) as Number {
        if (str == null) {
            return 0;
        }
        var chars = str.toCharArray();
        var acc = 0;
        var hasDigits = false;
        for (var i = 0; i < chars.size(); i++) {
            var c = chars[i];
            if (c >= '0' && c <= '9') {
                acc = (acc * 10) + (c.toNumber() - '0'.toNumber());
                hasDigits = true;
            } else if (c != ' ') {
                break;
            }
        }
        return hasDigits ? acc : 0;
    }

    // =========================================================================
    // 3. FORMATTING & SERIALIZATION HELPERS
    // =========================================================================
    public function getEffectiveAvgPace(sessionElapsedSec as Number) as Number {
        if (avgPace > 0 && avgPace < 3600) {
            return avgPace;
        }
        if (_paceSamples > 0) {
            return (_paceSum / _paceSamples).toNumber();
        }
        if (totalDistance > 0) {
            var activeSec = (sessionElapsedSec > 0) ? sessionElapsedSec : elapsedTime;
            if (activeSec > 0) {
                var derived = ((activeSec.toLong() * 500L) / totalDistance.toLong()).toNumber();
                if (derived > 0 && derived < 3600) {
                    return derived;
                }
            }
        }
        if (instantPace > 0 && instantPace < 3600) {
            return instantPace;
        }
        return 0;
    }

    public function formatPace(sec as Number) as String {
        if (sec <= 0 || sec >= 3600) {
            return "-:--";
        }
        var mins = sec / 60;
        var rem = sec % 60;
        return mins.format("%d") + ":" + rem.format("%02d");
    }

    public function getSpeedKmh() as Float {
        if (speedCmS > 0) {
            return (speedCmS.toFloat() * 36.0f) / 1000.0f;
        }
        var pace = (instantPace > 0) ? instantPace : avgPace;
        if (pace > 0 && pace < 3600) {
            return 1800.0f / pace.toFloat();
        }
        return 0.0f;
    }

    public function getAvgSpeedKmh(sessionElapsedSec as Number) as Float {
        var activeSec = (sessionElapsedSec > 0) ? sessionElapsedSec : elapsedTime;
        if (totalDistance > 0 && activeSec > 0) {
            return (totalDistance.toFloat() * 3.6f) / activeSec.toFloat();
        }
        var effPace = getEffectiveAvgPace(activeSec);
        if (effPace > 0 && effPace < 3600) {
            return 1800.0f / effPace.toFloat();
        }
        return 0.0f;
    }

    public function getDistancePerStroke() as Float {
        if (strokeCount > 0 && totalDistance > 0) {
            return totalDistance.toFloat() / strokeCount.toFloat();
        }
        return 0.0f;
    }

    public function getHeartRateZone() as Number {
        if (heartRate <= 0) {
            return 0;
        }
        // Zones basées sur FC Max standard ou zones Garmin
        // Z1: 50-60% (100-119), Z2: 60-70% (120-139), Z3: 70-80% (140-159), Z4: 80-90% (160-179), Z5: >90% (180+)
        if (heartRate < 115) {
            return 1;
        } else if (heartRate < 135) {
            return 2;
        } else if (heartRate < 155) {
            return 3;
        } else if (heartRate < 175) {
            return 4;
        }
        return 5;
    }

    public function getRemainingTimeEst(targetDist as Number, currentNetDist as Number) as Number {
        var remMeters = targetDist - currentNetDist;
        if (remMeters <= 0) {
            return 0;
        }
        var pace = (instantPace > 0) ? instantPace : avgPace;
        if (pace > 0 && pace < 3600) {
            return ((remMeters.toFloat() * pace.toFloat()) / 500.0f).toNumber();
        }
        return 0;
    }

    public function getProjectedTime(targetDist as Number, currentNetDist as Number) as Number {
        return elapsedTime + getRemainingTimeEst(targetDist, currentNetDist);
    }

    public function formatTime(sec as Number) as String {
        if (sec < 0) {
            sec = 0;
        }
        var hrs = sec / 3600;
        var mins = (sec % 3600) / 60;
        var rem = sec % 60;
        if (hrs > 0) {
            return hrs.format("%d") + ":" + mins.format("%02d") + ":" + rem.format("%02d");
        }
        return mins.format("%02d") + ":" + rem.format("%02d");
    }

    public function toDictionary() as Dictionary<Object, Object> {
        return {
            "strokeRate" => strokeRate,
            "strokeCount" => strokeCount,
            "avgStrokeRate" => avgStrokeRate,
            "totalDistance" => totalDistance,
            "instantPace" => instantPace,
            "avgPace" => avgPace,
            "instantPower" => instantPower,
            "avgPower" => avgPower,
            "resistanceLevel" => resistanceLevel,
            "totalEnergy" => totalEnergy,
            "energyPerHour" => energyPerHour,
            "energyPerMinute" => energyPerMinute,
            "heartRate" => heartRate,
            "metabolicEq" => metabolicEq,
            "elapsedTime" => elapsedTime,
            "remainingTime" => remainingTime,
            "rawFlags" => rawFlags
        };
    }
}

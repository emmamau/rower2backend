import Toybox.Application;
import Toybox.Lang;
import Toybox.Math;
import Toybox.Sensor;
import Toybox.System;

//! Estimates rowing cadence (SPM) and power (Watts) from the 3-axis wrist accelerometer
//! at 25 Hz for players using a non-connected ergometer ("Rameur non connecte").
//!
//! Pipeline (zero-allocation inside the 25 Hz callback):
//!   1. 3D gravity removal via slow low-pass filter -> orientation-independent dynamic accel norm (m/s^2)
//!   2. Low-pass EMA filter (alpha = 0.30) to reject high-frequency wrist shocks at catch/finish
//!   3. Drive vs Recovery segmentation using hysteresis thresholds
//!   4. Anti-cheat validation (12..48 SPM, Drive >= 200 ms, Drive/Recovery asymmetry, 360 W cap, HR guard)
//!   5. Hybrid power model: P_base(SPM) * bounded M_drive(filtered mean drive accel)
//!   6. Double anti-variation filter: Median-3 + EMA (0.25) + Slew Rate Limiter (+/-15 W/stroke)
//!   7. Realistic boat-inertia coasting decay between strokes and reset to 0 W after > 4 s idle
class WristRowerEstimator {

    // =========================================================================
    // Calibration & Anti-cheat Constants (grouped at top for field tuning)
    // =========================================================================

    // Sensor & 25 Hz low-pass filtering
    private static const TARGET_SAMPLE_RATE_HZ   = 25;
    private static const ACCEL_EMA_ALPHA         = 0.30f;    // Low-pass EMA on dynamic accel norm (rejects wrist shocks)
    private static const GRAVITY_TAU_SEC         = 1.2f;     // Low-pass time constant for gravity vector (s)
    private static const MG_TO_MS2               = 0.00980665f;

    // Drive / Recovery segmentation thresholds (m/s^2)
    private static const DRIVE_START_THRESH_MS2  = 2.00f;    // Dynamic accel to enter Drive phase
    private static const DRIVE_END_THRESH_MS2    = 1.20f;    // Minimum floor to exit Drive phase
    private static const DRIVE_END_PEAK_FRAC     = 0.28f;    // Adaptive exit: 28% of drive peak accel
    private static const DRIVE_END_HOLD_SAMPLES  = 2;        // 80 ms @ 25 Hz below exit threshold
    private static const MIN_DRIVE_PEAK_MS2      = 2.60f;    // Minimum peak dynamic accel for a real pull

    // Anti-cheat & biomechanical bounds
    public static const MIN_SPM                  = 12.0f;    // Max cycle period = 5.00 s
    public static const MAX_SPM                  = 48.0f;    // Min cycle period = 1.25 s
    private static const MIN_CYCLE_SEC           = 1.25f;    // 60 / 48 SPM
    private static const MAX_CYCLE_SEC           = 5.00f;    // 60 / 12 SPM
    private static const MIN_DRIVE_SEC           = 0.20f;    // Reject brief shocks / flicks (< 200 ms)
    private static const MAX_DRIVE_SEC           = 1.80f;    // Reject continuous shaking / non-rowing
    private static const MIN_RECOVERY_SEC        = 0.35f;    // Minimum recovery duration between drives
    private static const MAX_DRIVE_RATIO         = 0.62f;    // Max T_drive / T_cycle
    private static const MIN_ASYMMETRY_RATIO     = 1.20f;    // Drive mean accel must exceed recovery mean accel

    // Hybrid power model: P_coup = clamp(K_SPM * SPM^SPM_EXPONENT * M_drive, MIN_POWER_W, MAX_POWER_W)
    private static const K_SPM                   = 0.085f;   // Reference cadence multiplier (~85W@20, 140W@25, 210W@30, 295W@35)
    private static const SPM_EXPONENT            = 2.30f;    // Rowing physics cadence exponent
    private static const REF_DRIVE_ACCEL         = 5.00f;    // Nominal filtered mean drive accel (m/s^2) for M_drive = 1.0
    private static const MIN_MOD                 = 0.75f;    // Lower bound of drive intensity modulator
    private static const MAX_MOD                 = 1.30f;    // Upper bound of drive intensity modulator (+30% max at equal SPM)
    private static const MIN_POWER_W             = 30.0f;    // Minimum raw stroke power (W)
    private static const MAX_POWER_W             = 360.0f;   // Hard physical ceiling per stroke (W)

    // Double anti-variation filter (Median-3 + EMA + Slew Rate Limiter)
    private static const MEDIAN_WINDOW           = 3;        // 3-stroke median filter to reject isolated outliers
    private static const EMA_ALPHA               = 0.25f;    // Inter-stroke exponential smoothing factor (0..1)
    private static const MAX_DELTA_W_PER_STROKE  = 15.0f;    // Max power jump per stroke after startup (W)
    private static const STARTUP_UNLIMITED_STROKES = 3;      // Bypass slew-rate limit on first 3 strokes

    // Fair-play power bounds & drag factor
    public static const MIN_WATTS                = 30;
    public static const MAX_WATTS                = 360;
    public static const DEFAULT_DRAG_FACTOR      = 120;
    public static const MIN_DRAG_FACTOR          = 60;
    public static const MAX_DRAG_FACTOR          = 250;

    // Inertia coasting & idle timeout
    private static const IDLE_TIMEOUT_SEC        = 5;        // > 4 seconds without stroke -> 0 W
    private static const COAST_DRAG_COEFF        = 0.32f;    // Boat drag decay rate between strokes

    // Light sustained-effort HR guard (no penalty on short sprints or normal endurance)
    private static const HR_GUARD_START_SEC      = 45;
    private static const HR_GUARD_RAMP_SEC       = 25;
    private static const HR_LOW_THRESH_BPM       = 105;
    private static const HR_SUSTAINED_CAP_W      = 140.0f;

    // =========================================================================
    // Instance State (pre-allocated primitives & fixed buffers)
    // =========================================================================

    private var _model as RowerDataModel;
    private var _delegate as BleDelegate?;
    private var _isRunning as Boolean = false;
    private var _publishEnabled as Boolean = true;
    private var _sampleRateHz as Number = TARGET_SAMPLE_RATE_HZ;

    // Drag factor (user setting in Solo, locked to DEFAULT_DRAG_FACTOR in Race)
    private var _userDragFactor as Number = DEFAULT_DRAG_FACTOR;
    private var _raceLocked as Boolean = false;

    // Gravity low-pass filter state (mG)
    private var _gravityInitialized as Boolean = false;
    private var _gx as Float = 0.0f;
    private var _gy as Float = 0.0f;
    private var _gz as Float = 1000.0f;

    // Low-pass EMA filter state for dynamic acceleration norm (m/s^2)
    private var _accelFiltered as Float = 0.0f;
    private var _accelFilterInitialized as Boolean = false;

    // Pre-allocated 3-stroke median circular buffer (zero allocation per stroke)
    private var _medianBuf as Array<Float>;
    private var _medianIdx as Number = 0;
    private var _medianCount as Number = 0;

    // Segmentation state (Drive vs Recovery)
    private var _inDrive as Boolean = false;
    private var _driveSamples as Number = 0;
    private var _driveStartSample as Number = 0;
    private var _driveImpulse as Float = 0.0f;
    private var _drivePeakMs2 as Float = 0.0f;
    private var _belowEndCount as Number = 0;

    private var _recoverySamples as Number = 0;
    private var _recoveryAccelSum as Float = 0.0f;
    private var _hasCompletedFirstDrive as Boolean = false;

    // Stroke timing & smoothing
    private var _sampleCounter as Number = 0;
    private var _lastDriveStartSample as Number = 0;
    private var _lastStrokePeriodSec as Float = 2.4f;
    private var _consecutiveStrokes as Number = 0;
    private var _smoothedSpm as Float = 0.0f;
    private var _smoothedWatts as Float = 0.0f;
    private var _secondsSinceStroke as Number = 0;
    private var _strokeDetectedThisBatch as Boolean = false;

    // Shadow mode statistics (BLE rower connected): 3 power bands (<100, 100-200, >200 W)
    private var _shadowN as Array<Number> = [0, 0, 0] as Array<Number>;
    private var _shadowDiff as Array<Float> = [0.0f, 0.0f, 0.0f] as Array<Float>;
    private var _shadowAbs as Array<Float> = [0.0f, 0.0f, 0.0f] as Array<Float>;

    public function initialize(model as RowerDataModel, delegate as BleDelegate?) {
        _model = model;
        _delegate = delegate;
        _medianBuf = new [MEDIAN_WINDOW] as Array<Float>;
        for (var i = 0; i < MEDIAN_WINDOW; i++) {
            _medianBuf[i] = 0.0f;
        }
    }

    // =========================================================================
    // Lifecycle & Sensor Registration (25 Hz Accelerometer)
    // =========================================================================

    public function start() as Void {
        startInternal(true);
    }

    //! Shadow mode: runs in parallel with a BLE rower, never publishes to the model,
    //! only accumulates the wrist-vs-BLE power gap for field calibration.
    public function startShadow() as Void {
        startInternal(false);
    }

    private function startInternal(publish as Boolean) as Void {
        if (_isRunning) {
            return;
        }
        _publishEnabled = publish;
        loadDragFactorSetting();
        resetState();
        _sampleRateHz = TARGET_SAMPLE_RATE_HZ;
        _isRunning = true;

        if (!(Sensor has :registerSensorDataListener)) {
            return;
        }

        try {
            if (Sensor has :unregisterSensorDataListener) {
                Sensor.unregisterSensorDataListener();
            }
        } catch (e) {
        }

        var opts25 = {
            :period => 1,
            :accelerometer => {
                :enabled => true,
                :sampleRate => TARGET_SAMPLE_RATE_HZ
            } as Dictionary<Symbol, Object>
        } as Dictionary<Symbol, Object>;

        if (!tryRegisterListener(opts25)) {
            // Fallback without explicit sampleRate if a legacy device rejects 25
            var optsFallback = {
                :period => 1,
                :accelerometer => {
                    :enabled => true
                } as Dictionary<Symbol, Object>
            } as Dictionary<Symbol, Object>;
            tryRegisterListener(optsFallback);
        }
    }

    private function tryRegisterListener(options as Dictionary<Symbol, Object>) as Boolean {
        try {
            Sensor.registerSensorDataListener(method(:onSensorData), options as Dictionary);
            return true;
        } catch (e) {
            return false;
        }
    }

    public function stop() as Void {
        if (!_isRunning) {
            return;
        }
        _isRunning = false;
        try {
            if (Sensor has :unregisterSensorDataListener) {
                Sensor.unregisterSensorDataListener();
            }
        } catch (e) {
        }
        if (!_publishEnabled) {
            logShadowSummary();
        }
        resetState();
    }

    public function isRunning() as Boolean {
        return _isRunning;
    }

    public function isShadowMode() as Boolean {
        return _isRunning && !_publishEnabled;
    }

    public function getSampleRateHz() as Number {
        return _sampleRateHz;
    }

    public function isGyroEnabled() as Boolean {
        return false;
    }

    //! Allows deterministic unit tests at 25 Hz or 50 Hz
    public function setSampleRateHz(hz as Number) as Void {
        if (hz >= 10 && hz <= 100) {
            _sampleRateHz = hz;
        }
    }

    //! Drag factor chosen by the player (Concept2 scale, typically 90..160)
    public function setDragFactor(drag as Number) as Void {
        if (drag < MIN_DRAG_FACTOR) { drag = MIN_DRAG_FACTOR; }
        if (drag > MAX_DRAG_FACTOR) { drag = MAX_DRAG_FACTOR; }
        _userDragFactor = drag;
    }

    //! In race mode the drag factor is forced to the default value for fairness.
    public function setRaceLocked(locked as Boolean) as Void {
        _raceLocked = locked;
    }

    public function getEffectiveDragFactor() as Number {
        return _raceLocked ? DEFAULT_DRAG_FACTOR : _userDragFactor;
    }

    private function loadDragFactorSetting() as Void {
        try {
            var v = Application.Properties.getValue("wristDragFactor");
            if (v != null) {
                setDragFactor(v as Number);
            }
        } catch (e) {
        }
    }

    public function resetState() as Void {
        _gravityInitialized = false;
        _gx = 0.0f;
        _gy = 0.0f;
        _gz = 1000.0f;

        _accelFiltered = 0.0f;
        _accelFilterInitialized = false;

        for (var i = 0; i < MEDIAN_WINDOW; i++) {
            _medianBuf[i] = 0.0f;
        }
        _medianIdx = 0;
        _medianCount = 0;

        _inDrive = false;
        _driveSamples = 0;
        _driveStartSample = 0;
        _driveImpulse = 0.0f;
        _drivePeakMs2 = 0.0f;
        _belowEndCount = 0;

        _recoverySamples = 0;
        _recoveryAccelSum = 0.0f;
        _hasCompletedFirstDrive = false;

        _sampleCounter = 0;
        _lastDriveStartSample = 0;
        _lastStrokePeriodSec = 2.4f;
        _consecutiveStrokes = 0;
        _smoothedSpm = 0.0f;
        _smoothedWatts = 0.0f;
        _secondsSinceStroke = 0;
        _strokeDetectedThisBatch = false;
    }

    // =========================================================================
    // Sensor Data Callback & Signal Processing (25 Hz)
    // =========================================================================

    public function onSensorData(sensorData as Sensor.SensorData) as Void {
        if (!_isRunning || sensorData == null) {
            return;
        }
        var accel = sensorData.accelerometerData;
        if (accel == null) {
            return;
        }
        processAccelSamples(accel.x, accel.y, accel.z);
    }

    //! Deterministic accelerometer processing (callable directly by unit tests)
    public function processAccelSamples(x as Array<Number>, y as Array<Number>, z as Array<Number>) as Void {
        var count = x.size();
        if (y.size() < count) { count = y.size(); }
        if (z.size() < count) { count = z.size(); }
        if (count <= 0) {
            return;
        }

        var rate = _sampleRateHz.toFloat();
        var dt = 1.0f / rate;
        var alphaG = dt / GRAVITY_TAU_SEC;
        if (alphaG > 0.25f) { alphaG = 0.25f; }
        var maxDriveSamples = ((MAX_DRIVE_SEC * rate) + 0.5f).toNumber();
        var endHoldSamples = ((DRIVE_END_HOLD_SAMPLES * _sampleRateHz) / TARGET_SAMPLE_RATE_HZ);
        if (endHoldSamples < 2) { endHoldSamples = 2; }

        _strokeDetectedThisBatch = false;

        for (var i = 0; i < count; i++) {
            _sampleCounter += 1;
            var fx = x[i].toFloat();
            var fy = y[i].toFloat();
            var fz = z[i].toFloat();

            // 1. Gravity vector tracking (low-pass filter in mG)
            if (!_gravityInitialized) {
                _gx = fx;
                _gy = fy;
                _gz = fz;
                _gravityInitialized = true;
            } else {
                _gx += (fx - _gx) * alphaG;
                _gy += (fy - _gy) * alphaG;
                _gz += (fz - _gz) * alphaG;
            }

            // Dynamic 3D acceleration norm (m/s^2) - orientation-independent
            var dx = (fx - _gx) * MG_TO_MS2;
            var dy = (fy - _gy) * MG_TO_MS2;
            var dz = (fz - _gz) * MG_TO_MS2;
            var dynNorm = Math.sqrt((dx * dx) + (dy * dy) + (dz * dz)).toFloat();

            // 2. Low-pass EMA filter (alpha = 0.30) to suppress wrist catch/finish shocks
            if (!_accelFilterInitialized) {
                _accelFiltered = dynNorm;
                _accelFilterInitialized = true;
            } else {
                _accelFiltered = (ACCEL_EMA_ALPHA * dynNorm) + ((1.0f - ACCEL_EMA_ALPHA) * _accelFiltered);
            }
            var aSmooth = _accelFiltered;

            // 3. Drive vs Recovery segmentation
            if (!_inDrive) {
                if (aSmooth >= DRIVE_START_THRESH_MS2) {
                    // Enter Drive phase
                    _inDrive = true;
                    _driveStartSample = _sampleCounter;
                    _driveSamples = 1;
                    _driveImpulse = aSmooth * dt;
                    _drivePeakMs2 = aSmooth;
                    _belowEndCount = 0;
                } else {
                    if (_hasCompletedFirstDrive) {
                        _recoverySamples += 1;
                        _recoveryAccelSum += aSmooth;
                    }
                }
            } else {
                _driveSamples += 1;
                _driveImpulse += aSmooth * dt;
                if (aSmooth > _drivePeakMs2) {
                    _drivePeakMs2 = aSmooth;
                }

                var endThresh = _drivePeakMs2 * DRIVE_END_PEAK_FRAC;
                if (endThresh < DRIVE_END_THRESH_MS2) {
                    endThresh = DRIVE_END_THRESH_MS2;
                }
                if (aSmooth < endThresh) {
                    _belowEndCount += 1;
                    if (_belowEndCount >= endHoldSamples) {
                        // Exclude the trailing low-accel hold samples from drive duration
                        var effDriveSamples = _driveSamples - _belowEndCount;
                        if (effDriveSamples < 1) { effDriveSamples = 1; }
                        finalizeDrive(effDriveSamples, _driveStartSample, dt, rate);
                        _inDrive = false;
                        _recoverySamples = _belowEndCount;
                        _recoveryAccelSum = aSmooth * _belowEndCount.toFloat();
                    }
                } else {
                    _belowEndCount = 0;
                    if (_driveSamples > maxDriveSamples) {
                        // Continuous shaking / non-rowing motion -> abort without scoring
                        _inDrive = false;
                        _driveSamples = 0;
                        _driveImpulse = 0.0f;
                        _drivePeakMs2 = 0.0f;
                        _recoverySamples = 0;
                        _recoveryAccelSum = 0.0f;
                    }
                }
            }
        }

        if (_strokeDetectedThisBatch && _delegate != null) {
            (_delegate as BleDelegate).onWristStrokeDetected();
        }
    }

    //! Compatibility helper for tests passing optional gyro arrays (gyro is ignored in 25 Hz mode).
    public function processSensorArrays(
        x as Array<Number>,
        y as Array<Number>,
        z as Array<Number>,
        gx as Array<Float>?,
        gy as Array<Float>?,
        gz as Array<Float>?
    ) as Void {
        processAccelSamples(x, y, z);
    }

    // =========================================================================
    // Drive Validation, Anti-Cheat & Non-Linear Power Model
    // =========================================================================

    private function finalizeDrive(driveSamples as Number, startSample as Number, dt as Float, rate as Float) as Void {
        var driveSec = driveSamples.toFloat() * dt;
        if (driveSec < MIN_DRIVE_SEC || driveSec > MAX_DRIVE_SEC) {
            return;
        }
        if (_drivePeakMs2 < MIN_DRIVE_PEAK_MS2) {
            return;
        }

        var driveMeanAccel = _driveImpulse / driveSec;
        var isFirstOrBroken = false;
        var periodSec = _lastStrokePeriodSec;

        if (_lastDriveStartSample == 0) {
            isFirstOrBroken = true;
        } else {
            var cycleSec = (startSample - _lastDriveStartSample).toFloat() / rate;
            if (cycleSec < MIN_CYCLE_SEC) {
                // Too fast (> 48 SPM) -> bounce or high-frequency wrist shake: ignore
                return;
            }
            if (cycleSec > MAX_CYCLE_SEC) {
                isFirstOrBroken = true;
            } else {
                periodSec = cycleSec;

                // Anti-cheat: Drive / Recovery asymmetry & ratio checks
                var recSec = _recoverySamples.toFloat() * dt;
                if (recSec < MIN_RECOVERY_SEC) {
                    return;
                }
                if ((driveSec / periodSec) > MAX_DRIVE_RATIO) {
                    return;
                }
                if (_recoverySamples > 0) {
                    var recMeanAccel = _recoveryAccelSum / _recoverySamples.toFloat();
                    if (recMeanAccel > 0.1f && driveMeanAccel < (recMeanAccel * MIN_ASYMMETRY_RATIO)) {
                        // Symmetric shaking (recovery nearly as intense as drive) -> reject
                        return;
                    }
                }
            }
        }

        _hasCompletedFirstDrive = true;
        _lastDriveStartSample = startSample;
        _secondsSinceStroke = 0;

        var canResumeSingleStroke = (_model.workoutStarted && _model.hasStartedRowing && _model.strokeCount > 0);
        var allowFirstStroke = (!_raceLocked) || canResumeSingleStroke;

        var spm = 22.0f;
        if (isFirstOrBroken) {
            _consecutiveStrokes = 1;
            if (_smoothedSpm > 0.0f) {
                spm = _smoothedSpm;
            } else {
                _smoothedSpm = spm;
            }
            if (!allowFirstStroke) {
                return;
            }
        } else {
            _consecutiveStrokes += 1;
            _lastStrokePeriodSec = periodSec;
            spm = 60.0f / periodSec;
            if (spm < MIN_SPM) { spm = MIN_SPM; }
            if (spm > MAX_SPM) { spm = MAX_SPM; }
            if (_smoothedSpm <= 0.0f) {
                _smoothedSpm = spm;
            } else {
                var spmAlpha = (spm > _smoothedSpm) ? 0.65f : 0.45f;
                _smoothedSpm = (_smoothedSpm * (1.0f - spmAlpha)) + (spm * spmAlpha);
            }
            if (!allowFirstStroke && _consecutiveStrokes < 2) {
                return;
            }
        }

        // Hybrid power model: P_base(SPM) * bounded M_drive(filtered mean drive accel)
        var pBase = K_SPM * Math.pow(_smoothedSpm, SPM_EXPONENT).toFloat();
        var mDrive = driveMeanAccel / REF_DRIVE_ACCEL;
        if (mDrive < MIN_MOD) { mDrive = MIN_MOD; }
        if (mDrive > MAX_MOD) { mDrive = MAX_MOD; }

        var dragScale = getEffectiveDragFactor().toFloat() / DEFAULT_DRAG_FACTOR.toFloat();
        var pStroke = pBase * mDrive * dragScale;
        if (pStroke < MIN_POWER_W) { pStroke = MIN_POWER_W; }
        if (pStroke > MAX_POWER_W) { pStroke = MAX_POWER_W; }

        // Double anti-variation filter:
        // 1. 3-stroke median filter (eliminates isolated outlier strokes)
        _medianBuf[_medianIdx] = pStroke;
        _medianIdx = (_medianIdx + 1) % MEDIAN_WINDOW;
        if (_medianCount < MEDIAN_WINDOW) {
            _medianCount += 1;
        }
        var pMed = pStroke;
        if (_medianCount == 2) {
            pMed = (_medianBuf[0] + _medianBuf[1]) * 0.5f;
        } else if (_medianCount >= 3) {
            pMed = median3(_medianBuf[0], _medianBuf[1], _medianBuf[2]);
        }

        // 2. Exponential smoothing (EMA) + Slew Rate Limiter (+/-15 W/stroke after startup)
        if (_consecutiveStrokes <= 1 || _smoothedWatts <= 0.0f) {
            _smoothedWatts = pStroke;
        } else {
            var pPrev = _smoothedWatts;
            var pEma = (EMA_ALPHA * pMed) + ((1.0f - EMA_ALPHA) * pPrev);
            if (_consecutiveStrokes > STARTUP_UNLIMITED_STROKES) {
                var delta = pEma - pPrev;
                if (delta > MAX_DELTA_W_PER_STROKE) {
                    pEma = pPrev + MAX_DELTA_W_PER_STROKE;
                } else if (delta < -MAX_DELTA_W_PER_STROKE) {
                    pEma = pPrev - MAX_DELTA_W_PER_STROKE;
                }
            }
            _smoothedWatts = pEma;
        }

        var guardedWatts = applyHeartRateGuard(_smoothedWatts);
        var wattsN = (guardedWatts + 0.5f).toNumber();
        if (wattsN < MIN_WATTS) { wattsN = MIN_WATTS; }
        if (wattsN > MAX_WATTS) { wattsN = MAX_WATTS; }

        if (!_publishEnabled) {
            recordShadow(_smoothedWatts);
            return;
        }

        var strokeWorkJ = (wattsN.toFloat() * 60.0f) / _smoothedSpm;
        var estLenM = 1.36f - (0.012f * _smoothedSpm);
        if (estLenM < 0.85f) { estLenM = 0.85f; }
        if (estLenM > 1.45f) { estLenM = 1.45f; }
        var estForceN = (estLenM > 0.0f) ? (strokeWorkJ / estLenM) : 0.0f;

        _model.updateFromWristEstimation(wattsN, _smoothedSpm, estForceN, estLenM, strokeWorkJ);
        _strokeDetectedThisBatch = true;
    }

    // =========================================================================
    // Guards & 1 Hz Boat-Inertia Coasting
    // =========================================================================

    //! Light sustained-effort HR guard:
    //! Never penalizes short sprints (< 45s) or normal endurance (<= 140W).
    //! Only attenuates sustained high power (> 140W) if HR remains abnormally low (< 105 bpm) after 45s.
    private function applyHeartRateGuard(baseWatts as Float) as Float {
        var hr = _model.heartRate;
        if (hr <= 0 || !_model.workoutStarted || hr >= HR_LOW_THRESH_BPM || baseWatts <= HR_SUSTAINED_CAP_W) {
            return baseWatts;
        }

        var elapsed = _model.elapsedTime;
        var sessionSec = _model.getSessionTimerSec();
        if (sessionSec > elapsed) {
            elapsed = sessionSec;
        }

        if (elapsed < HR_GUARD_START_SEC) {
            return baseWatts;
        }

        var ramp = (elapsed - HR_GUARD_START_SEC).toFloat() / HR_GUARD_RAMP_SEC.toFloat();
        if (ramp < 0.0f) { ramp = 0.0f; }
        if (ramp > 1.0f) { ramp = 1.0f; }

        return baseWatts - (ramp * (baseWatts - HR_SUSTAINED_CAP_W) * 0.85f);
    }

    private function median3(a as Float, b as Float, c as Float) as Float {
        if (a > b) {
            if (b > c) { return b; }
            return (a > c) ? c : a;
        }
        if (a > c) { return a; }
        return (b > c) ? c : b;
    }

    //! Realistic boat-inertia coasting between strokes and return to 0 W after > 4 s without stroke.
    public function onOneSecondTick() as Void {
        if (!_isRunning) {
            return;
        }
        _secondsSinceStroke += 1;

        if (_secondsSinceStroke >= IDLE_TIMEOUT_SEC) {
            _consecutiveStrokes = 0;
            _lastDriveStartSample = 0;
            _hasCompletedFirstDrive = false;
            _smoothedWatts = 0.0f;
            _medianIdx = 0;
            _medianCount = 0;
            if (_publishEnabled) {
                _model.onWristIdleTick();
            }
            return;
        }

        var coastStartSec = ((_lastStrokePeriodSec * 1.25f) + 0.99f).toNumber();
        if (coastStartSec < 2) { coastStartSec = 2; }
        if (coastStartSec > 4) { coastStartSec = 4; }

        if (_secondsSinceStroke >= coastStartSec && _smoothedWatts > 0.0f && _publishEnabled) {
            var dtCoast = (_secondsSinceStroke - coastStartSec + 1).toFloat();
            var decay = 1.0f + (COAST_DRAG_COEFF * dtCoast);
            var coastW = _smoothedWatts / (decay * decay);
            if (coastW < 15.0f) {
                _consecutiveStrokes = 0;
                _lastDriveStartSample = 0;
                _hasCompletedFirstDrive = false;
                _smoothedWatts = 0.0f;
                _medianIdx = 0;
                _medianCount = 0;
                _model.onWristIdleTick();
            } else {
                _model.updateWristCoastingWatts((coastW + 0.5f).toNumber());
            }
        }
    }

    public function getConsecutiveStrokes() as Number {
        return _consecutiveStrokes;
    }

    // =========================================================================
    // Shadow Mode (wrist vs BLE rower calibration)
    // =========================================================================

    private function recordShadow(wristWatts as Float) as Void {
        var ref = _model.instantPower;
        if (ref <= 0) {
            return;
        }
        var band = 0;
        if (ref >= 200) { band = 2; } else if (ref >= 100) { band = 1; }
        var diff = wristWatts - ref.toFloat();
        _shadowN[band] = _shadowN[band] + 1;
        _shadowDiff[band] = _shadowDiff[band] + diff;
        _shadowAbs[band] = _shadowAbs[band] + ((diff < 0.0f) ? -diff : diff);
    }

    public function getShadowSummary() as Dictionary {
        var names = ["lt100", "100to200", "gt200"];
        var out = {} as Dictionary;
        for (var b = 0; b < 3; b++) {
            var cnt = _shadowN[b];
            out.put("n_" + names[b], cnt);
            if (cnt > 0) {
                out.put("bias_" + names[b], _shadowDiff[b] / cnt.toFloat());
                out.put("mae_" + names[b], _shadowAbs[b] / cnt.toFloat());
            }
        }
        return out;
    }

    private function logShadowSummary() as Void {
        var names = ["<100W", "100-200W", ">200W"];
        for (var b = 0; b < 3; b++) {
            var cnt = _shadowN[b];
            if (cnt > 0) {
                System.println("WristShadow " + names[b] + " n=" + cnt
                    + " bias=" + (_shadowDiff[b] / cnt.toFloat()).format("%.1f")
                    + "W mae=" + (_shadowAbs[b] / cnt.toFloat()).format("%.1f") + "W");
            }
        }
    }
}

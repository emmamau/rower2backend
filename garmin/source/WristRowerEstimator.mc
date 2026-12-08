import Toybox.Application;
import Toybox.Lang;
import Toybox.Math;
import Toybox.Sensor;
import Toybox.System;

//! Estimates rowing cadence (SPM) and power (Watts) from the 3-axis wrist accelerometer
//! at 25 Hz for players using a non-connected ergometer ("Rameur non connecte").
//!
//! Stabilized 3D biomechanical pipeline (zero heap allocation inside the 25 Hz callback):
//!   1. Adaptive 3D gravity tracking -> slows during pulls to avoid absorbing linear drive accel,
//!      accelerates during quasi-static wrist reorientation (90 deg drop onto handle).
//!   2. Online 3D signed pull-axis tracking (ux, uy, uz) separating propulsive catch/leg-drive
//!      impulse from finish deceleration and recovery bounce, invariant to watch orientation.
//!   3. 4-sample FIR moving-average filter (160 ms, zero exponential tail) + kinematic drive
//!      integration (propulsive handle velocity & measured stroke length).
//!   4. Squared-acceleration energy-centroid stroke timing + 3-stroke period median + missed-stroke (2x T)
//!      harmonic recovery to eliminate 25 Hz sample quantization jitter and mid-piece dropouts.
//!   5. SPM-driven softened curve (~84W@20, ~120W@24, ~164W@28, ~188W@30, ~239W@34, 310W cap),
//!      balanced multi-criteria effort modulation (+/-22% from impulse + peak + stroke length),
//!      anti-moulinage short-stroke attenuation, and smooth bilinear HR anti-cheat guard.
//!   6. 3-stroke flywheel spin-up ramp + Adaptive Steady-State Lock (+/-2 W and +/-0.65 SPM hysteresis
//!      deadbands when regular; automatic fast unlock on >= 2 consecutive cadence or force breakout strokes).
//!   7. Strict inter-stroke power hold during active rowing; flywheel coasting only on real stop.
class WristRowerEstimator {

    // =========================================================================
    // Calibration & Anti-cheat Constants (grouped at top for field tuning)
    // =========================================================================

    // Sensor & 25 Hz 4-sample FIR moving-average filtering (zero IIR tail ringing)
    private static const TARGET_SAMPLE_RATE_HZ     = 25;
    private static const SMOOTH_WINDOW             = 4;        // 4-sample FIR moving average (160 ms @ 25 Hz)
    private static const GRAVITY_TAU_SEC           = 1.20f;    // Nominal gravity tracking time constant (s)
    private static const GRAVITY_TAU_DRIVE_SEC     = 3.20f;    // Slow gravity tracking during pulls (prevents accel absorption)
    private static const GRAVITY_TAU_REORIENT_SEC  = 0.35f;    // Fast gravity tracking on quasi-static >25 deg wrist turn
    private static const GRAVITY_REORIENT_COS      = 0.90f;    // cos(~25.8 deg) threshold for fast gravity reorientation
    private static const MG_TO_MS2                 = 0.00980665f;

    // Drive / Recovery segmentation thresholds (m/s^2)
    private static const DRIVE_START_THRESH_MS2    = 2.00f;    // Dynamic accel to enter Drive phase
    private static const DRIVE_END_THRESH_MS2      = 0.95f;    // Minimum floor to exit Drive phase
    private static const DRIVE_END_PEAK_FRAC       = 0.20f;    // Adaptive exit: 20% of drive peak accel (never clips mid-drive zero-crossing)
    private static const DRIVE_END_HOLD_SAMPLES    = 2;        // 80 ms @ 25 Hz below exit threshold
    private static const MIN_DRIVE_PEAK_MS2        = 2.60f;    // Minimum peak dynamic accel for a real pull
    private static const ACTIVE_MOTION_THRESH_MS2  = 0.95f;    // Motion floor distinguishing slow rowing from immobile wrist

    // Anti-cheat & biomechanical bounds
    public static const MIN_SPM                    = 12.0f;    // Max single-stroke cycle period = 5.00 s
    public static const MAX_SPM                    = 48.0f;    // Min cycle period = 1.25 s
    private static const MIN_CYCLE_SEC             = 1.25f;    // 60 / 48 SPM
    private static const MAX_CYCLE_SEC             = 5.00f;    // 60 / 12 SPM
    private static const MIN_DRIVE_SEC             = 0.21f;    // Reject brief shocks / flicks (<= 200 ms)
    private static const MAX_DRIVE_SEC             = 1.80f;    // Reject continuous shaking / non-rowing
    private static const MIN_RECOVERY_SEC          = 0.20f;    // Minimum recovery gap between drives (supports up to 48 SPM)
    private static const MAX_DRIVE_RATIO           = 0.74f;    // Max T_lobe / T_cycle (accounts for approach+catch merge at high SPM)
    private static const MIN_ASYMMETRY_RATIO       = 1.20f;    // Drive mean accel must exceed recovery mean accel

    // Missed-stroke harmonic recovery window (1 missed stroke -> cycleSec ~ 2 * steadyPeriod)
    private static const HARMONIC_MIN_MULT         = 1.68f;
    private static const HARMONIC_MAX_MULT         = 2.38f;

    // SPM-driven softened power model:
    // ~84W@20, ~120W@24, ~164W@28, ~188W@30, ~239W@34, capped at 310W
    private static const K_SPM                     = 0.218f;
    private static const SPM_EXPONENT              = 1.985f;
    private static const MOD_DEADBAND_HALF         = 0.045f;   // Neutral zone around nominal pull -> exact 1.00x
    private static const MOD_GAIN                  = 0.95f;    // Effort sensitivity slope outside neutral zone
    private static const MIN_MOD                   = 0.78f;    // -22% lower bound of pull force trim (Fair-Play balanced)
    private static const MAX_MOD                   = 1.22f;    // +22% upper bound of pull force trim (Fair-Play balanced)
    private static const MIN_STROKE_LEN_M          = 0.85f;    // Minimum published biomechanical stroke length (m)
    private static const MAX_STROKE_LEN_M          = 1.55f;    // Maximum published biomechanical stroke length (m)
    private static const REF_STROKE_LEN_M          = 1.25f;    // Nominal handle travel (m)
    private static const MIN_POWER_W               = 30.0f;    // Minimum stroke power (W)
    private static const MAX_POWER_W               = 310.0f;   // Fair-play high-cadence ceiling (W)

    // High-cadence anti-moulinage guard (> 26 SPM with abnormally weak/low-amplitude pulls)
    private static const ANTI_SPIN_START_SPM       = 26.0f;
    private static const ANTI_SPIN_MIN_IMPULSE     = 3.80f;    // Minimum FIR-4 drive impulse (m/s) for full stroke length
    private static const ANTI_SPIN_MIN_PEAK_MS2    = 9.50f;    // Minimum FIR-4 peak catch accel (m/s^2) at high cadence
    private static const ANTI_SPIN_FLOOR_FACTOR    = 0.55f;    // Maximum attenuation on short rapid spinning

    // Period & Power stabilization (Median-3 + Adaptive Steady-State Lock + Slew Rate Limiter)
    private static const MEDIAN_WINDOW             = 3;
    private static const PERIOD_EMA_STEADY         = 0.26f;    // Symmetric period EMA in steady rhythm
    private static const PERIOD_EMA_FAST           = 0.58f;    // Fast symmetric period EMA during pace transitions
    private static const WATTS_EMA_STEADY          = 0.12f;    // Ultra-calm power EMA when rhythm is regular
    private static const WATTS_EMA_TRANSITION      = 0.46f;    // Responsive power EMA on confirmed sprint / slowdown
    private static const MAX_DELTA_W_STEADY        = 3.5f;     // Max internal drift per stroke while locked (W)
    private static const MAX_DELTA_W_PER_STROKE    = 15.0f;    // Max power jump per stroke during transitions (W)
    private static const STEADY_SPM_TOL            = 1.45f;    // +/- SPM tunnel for steady-state detection
    private static const STEADY_WATTS_REL_TOL      = 0.115f;   // +/- 11.5% power tunnel for steady-state detection
    private static const STEADY_WATTS_MIN_TOL      = 10.0f;    // Minimum +/- W tunnel at low power
    private static const LOCK_HYSTERESIS_WATTS     = 2;        // +/- 2 W display deadband when steady-locked
    private static const LOCK_HYSTERESIS_SPM       = 0.65f;    // +/- 0.65 SPM display deadband against %.0f flicker

    // Fair-play power bounds & drag factor
    public static const MIN_WATTS                  = 30;
    public static const MAX_WATTS                  = 310;
    public static const DEFAULT_DRAG_FACTOR        = 120;
    public static const MIN_DRAG_FACTOR            = 60;
    public static const MAX_DRAG_FACTOR            = 250;

    // Inertia coasting & idle timeout (immobile wrist vs active low-cadence rowing)
    private static const IMMOBILE_COAST_START_SEC  = 3;        // Start flywheel coasting at 3s if wrist stopped moving
    private static const IMMOBILE_IDLE_TIMEOUT_SEC = 5;        // Halt to 0 W at 5s when wrist is immobile
    private static const ACTIVE_IDLE_TIMEOUT_SEC   = 7;        // Extended grace when wrist is still moving slowly
    private static const COAST_DRAG_COEFF          = 0.32f;    // Boat drag decay rate during true stop

    // Smooth bilinear sustained-effort HR guard (no cliff at 105 bpm, applied before smoothing)
    private static const HR_GUARD_START_SEC        = 45;
    private static const HR_GUARD_RAMP_SEC         = 25;
    private static const HR_FULL_PENALTY_BPM       = 95;       // Full sustained guard at or below 95 bpm
    private static const HR_NO_PENALTY_BPM         = 110;      // Zero guard at or above 110 bpm (smooth 15 bpm ramp)
    private static const HR_SUSTAINED_CAP_W        = 140.0f;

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

    // Online 3D signed pull-axis unit vector & confidence (zero-allocation)
    private var _axisInitialized as Boolean = false;
    private var _ux as Float = 1.0f;
    private var _uy as Float = 0.0f;
    private var _uz as Float = 0.0f;
    private var _axisConfidence as Float = 0.0f;

    // Pre-allocated 4-sample FIR moving-average ring buffer for dynamic acceleration norm (m/s^2)
    private var _smoothBuf as Array<Float>;
    private var _smoothIdx as Number = 0;
    private var _smoothCount as Number = 0;
    private var _smoothSum as Float = 0.0f;

    // Pre-allocated 3-stroke median circular buffers (zero allocation per stroke)
    private var _medianBuf as Array<Float>;
    private var _medianIdx as Number = 0;
    private var _medianCount as Number = 0;

    private var _periodBuf as Array<Float>;
    private var _periodIdx as Number = 0;
    private var _periodCount as Number = 0;

    // Segmentation state (Drive vs Recovery + sub-sample energy centroid + 3D catch kinematics)
    private var _inDrive as Boolean = false;
    private var _driveSamples as Number = 0;
    private var _rawActiveDriveSamples as Number = 0;
    private var _driveStartSample as Number = 0;
    private var _driveImpulse as Float = 0.0f;
    private var _drivePosImpulse as Float = 0.0f;
    private var _driveNegImpulse as Float = 0.0f;
    private var _catchVecX as Float = 0.0f;
    private var _catchVecY as Float = 0.0f;
    private var _catchVecZ as Float = 0.0f;
    private var _drivePeakMs2 as Float = 0.0f;
    private var _driveWeightedSampleSum as Float = 0.0f;
    private var _driveWeightSum as Float = 0.0f;
    private var _belowEndCount as Number = 0;
    private var _belowEndImpulse as Float = 0.0f;
    private var _smoothedLenM as Float = 1.25f;
    private var _smoothedEffortRatio as Float = 1.0f;

    private var _recoverySamples as Number = 0;
    private var _recoveryAccelSum as Float = 0.0f;
    private var _hasCompletedFirstDrive as Boolean = false;

    // Stroke timing, steady-state lock & smoothing
    private var _sampleCounter as Number = 0;
    private var _lastDriveCenterSample as Float = 0.0f;
    private var _lastStrokePeriodSec as Float = 2.4f;
    private var _consecutiveStrokes as Number = 0;
    private var _steadyStrokeCount as Number = 0;
    private var _breakoutCount as Number = 0;
    private var _smoothedSpm as Float = 0.0f;
    private var _smoothedMod as Float = 1.0f;
    private var _smoothedWatts as Float = 0.0f;
    private var _publishedWatts as Number = 0;
    private var _publishedSpm as Float = 0.0f;
    private var _secondsSinceStroke as Number = 0;
    private var _activeMotionBudgetSec as Number = 0;
    private var _strokeDetectedThisBatch as Boolean = false;

    // Shadow mode statistics (BLE rower connected): 3 power bands (<100, 100-200, >200 W)
    private var _shadowN as Array<Number> = [0, 0, 0] as Array<Number>;
    private var _shadowDiff as Array<Float> = [0.0f, 0.0f, 0.0f] as Array<Float>;
    private var _shadowAbs as Array<Float> = [0.0f, 0.0f, 0.0f] as Array<Float>;

    public function initialize(model as RowerDataModel, delegate as BleDelegate?) {
        _model = model;
        _delegate = delegate;
        _smoothBuf = new [SMOOTH_WINDOW] as Array<Float>;
        for (var s = 0; s < SMOOTH_WINDOW; s++) {
            _smoothBuf[s] = 0.0f;
        }
        _medianBuf = new [MEDIAN_WINDOW] as Array<Float>;
        _periodBuf = new [MEDIAN_WINDOW] as Array<Float>;
        for (var i = 0; i < MEDIAN_WINDOW; i++) {
            _medianBuf[i] = 0.0f;
            _periodBuf[i] = 0.0f;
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

        _axisInitialized = false;
        _ux = 1.0f;
        _uy = 0.0f;
        _uz = 0.0f;
        _axisConfidence = 0.0f;

        for (var s = 0; s < SMOOTH_WINDOW; s++) {
            _smoothBuf[s] = 0.0f;
        }
        _smoothIdx = 0;
        _smoothCount = 0;
        _smoothSum = 0.0f;

        for (var i = 0; i < MEDIAN_WINDOW; i++) {
            _medianBuf[i] = 0.0f;
            _periodBuf[i] = 0.0f;
        }
        _medianIdx = 0;
        _medianCount = 0;
        _periodIdx = 0;
        _periodCount = 0;

        _inDrive = false;
        _driveSamples = 0;
        _rawActiveDriveSamples = 0;
        _driveStartSample = 0;
        _driveImpulse = 0.0f;
        _drivePosImpulse = 0.0f;
        _driveNegImpulse = 0.0f;
        _catchVecX = 0.0f;
        _catchVecY = 0.0f;
        _catchVecZ = 0.0f;
        _drivePeakMs2 = 0.0f;
        _driveWeightedSampleSum = 0.0f;
        _driveWeightSum = 0.0f;
        _belowEndCount = 0;
        _belowEndImpulse = 0.0f;
        _smoothedLenM = REF_STROKE_LEN_M;
        _smoothedEffortRatio = 1.0f;

        _recoverySamples = 0;
        _recoveryAccelSum = 0.0f;
        _hasCompletedFirstDrive = false;

        _sampleCounter = 0;
        _lastDriveCenterSample = 0.0f;
        _lastStrokePeriodSec = 2.4f;
        _consecutiveStrokes = 0;
        _steadyStrokeCount = 0;
        _breakoutCount = 0;
        _smoothedSpm = 0.0f;
        _smoothedMod = 1.0f;
        _smoothedWatts = 0.0f;
        _smoothedLenM = REF_STROKE_LEN_M;
        _smoothedEffortRatio = 1.0f;
        _axisInitialized = false;
        _axisConfidence = 0.0f;
        _publishedWatts = 0;
        _publishedSpm = 0.0f;
        _secondsSinceStroke = 0;
        _activeMotionBudgetSec = 0;
        _strokeDetectedThisBatch = false;
    }

    private function clearRhythmState() as Void {
        _consecutiveStrokes = 0;
        _steadyStrokeCount = 0;
        _breakoutCount = 0;
        _lastDriveCenterSample = 0.0f;
        _hasCompletedFirstDrive = false;
        _smoothedMod = 1.0f;
        _smoothedWatts = 0.0f;
        _smoothedLenM = REF_STROKE_LEN_M;
        _smoothedEffortRatio = 1.0f;
        _axisInitialized = false;
        _axisConfidence = 0.0f;
        _publishedWatts = 0;
        _publishedSpm = 0.0f;
        _medianIdx = 0;
        _medianCount = 0;
        _periodIdx = 0;
        _periodCount = 0;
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

        var maxDriveSamples = ((MAX_DRIVE_SEC * rate) + 0.5f).toNumber();
        var endHoldSamples = ((DRIVE_END_HOLD_SAMPLES * _sampleRateHz) / TARGET_SAMPLE_RATE_HZ);
        if (endHoldSamples < 2) { endHoldSamples = 2; }

        _strokeDetectedThisBatch = false;
        var motionSamplesInBatch = 0;

        for (var i = 0; i < count; i++) {
            _sampleCounter += 1;
            var fx = x[i].toFloat();
            var fy = y[i].toFloat();
            var fz = z[i].toFloat();

            // 1. Adaptive 3D gravity vector tracking (mG):
            //    - Slow down during pulls / linear accel so drive force is not absorbed into gravity
            //    - Speed up during quasi-static >25 deg wrist reorientation (e.g. gripping handle)
            if (!_gravityInitialized) {
                _gx = fx;
                _gy = fy;
                _gz = fz;
                _gravityInitialized = true;
            } else {
                var rawMagMg = Math.sqrt((fx * fx) + (fy * fy) + (fz * fz)).toFloat();
                var magErrMg = absFloat(rawMagMg - 1000.0f);
                var tauG = GRAVITY_TAU_SEC;
                if (_inDrive || magErrMg > 180.0f) {
                    tauG = GRAVITY_TAU_DRIVE_SEC;
                } else if (magErrMg <= 140.0f && rawMagMg > 200.0f) {
                    var gNorm = Math.sqrt((_gx * _gx) + (_gy * _gy) + (_gz * _gz)).toFloat();
                    if (gNorm > 200.0f) {
                        var cosAngle = ((fx * _gx) + (fy * _gy) + (fz * _gz)) / (rawMagMg * gNorm);
                        if (cosAngle < GRAVITY_REORIENT_COS) {
                            tauG = GRAVITY_TAU_REORIENT_SEC;
                        }
                    }
                }
                var alphaG = dt / tauG;
                if (alphaG > 0.45f) { alphaG = 0.45f; }
                _gx += (fx - _gx) * alphaG;
                _gy += (fy - _gy) * alphaG;
                _gz += (fz - _gz) * alphaG;
            }

            // Dynamic 3D acceleration vector & norm (m/s^2) - orientation-independent
            var dx = (fx - _gx) * MG_TO_MS2;
            var dy = (fy - _gy) * MG_TO_MS2;
            var dz = (fz - _gz) * MG_TO_MS2;
            var dynNorm = Math.sqrt((dx * dx) + (dy * dy) + (dz * dz)).toFloat();

            // 2. 4-sample FIR moving-average filter (zero exponential tail ringing)
            _smoothSum -= _smoothBuf[_smoothIdx];
            _smoothBuf[_smoothIdx] = dynNorm;
            _smoothSum += dynNorm;
            _smoothIdx = (_smoothIdx + 1) % SMOOTH_WINDOW;
            if (_smoothCount < SMOOTH_WINDOW) {
                _smoothCount += 1;
            }
            var aSmooth = _smoothSum / _smoothCount.toFloat();
            if (aSmooth >= ACTIVE_MOTION_THRESH_MS2) {
                motionSamplesInBatch += 1;
            }

            // Signed projection along the learned 3D pull axis (used for propulsive impulse)
            var aProj = _axisInitialized ? ((dx * _ux) + (dy * _uy) + (dz * _uz)) : dynNorm;

            // 3. Drive vs Recovery segmentation (with squared-accel catch centroid & 3D catch vector)
            if (!_inDrive) {
                if (aSmooth >= DRIVE_START_THRESH_MS2) {
                    _inDrive = true;
                    _driveStartSample = _sampleCounter;
                    _driveSamples = 1;
                    _rawActiveDriveSamples = (dynNorm >= 1.80f) ? 1 : 0;
                    _driveImpulse = aSmooth * dt;
                    _drivePosImpulse = (aProj > 0.0f) ? (aProj * dt) : 0.0f;
                    _driveNegImpulse = (aProj < 0.0f) ? ((-aProj) * dt) : 0.0f;
                    _catchVecX = dx * dynNorm;
                    _catchVecY = dy * dynNorm;
                    _catchVecZ = dz * dynNorm;
                    _drivePeakMs2 = aSmooth;
                    var w0 = aSmooth * aSmooth;
                    _driveWeightedSampleSum = _sampleCounter.toFloat() * w0;
                    _driveWeightSum = w0;
                    _belowEndCount = 0;
                    _belowEndImpulse = 0.0f;
                } else {
                    if (_hasCompletedFirstDrive) {
                        _recoverySamples += 1;
                        _recoveryAccelSum += aSmooth;
                    }
                }
            } else {
                _driveSamples += 1;
                if (dynNorm >= 1.80f) {
                    _rawActiveDriveSamples += 1;
                }
                _driveImpulse += aSmooth * dt;
                if (aProj > 0.0f) {
                    _drivePosImpulse += aProj * dt;
                } else {
                    _driveNegImpulse += (-aProj) * dt;
                }
                // Accumulate 3D catch direction vector while aligned with initial catch lobe
                if (((_catchVecX * dx) + (_catchVecY * dy) + (_catchVecZ * dz)) >= 0.0f) {
                    _catchVecX += dx * dynNorm;
                    _catchVecY += dy * dynNorm;
                    _catchVecZ += dz * dynNorm;
                }
                if (aSmooth > _drivePeakMs2) {
                    _drivePeakMs2 = aSmooth;
                }

                var endThresh = _drivePeakMs2 * DRIVE_END_PEAK_FRAC;
                if (endThresh < DRIVE_END_THRESH_MS2) {
                    endThresh = DRIVE_END_THRESH_MS2;
                }
                var sprintExit = (_drivePeakMs2 > 14.0f && _driveSamples >= 10 && dynNorm < (endThresh * 0.85f));
                if (aSmooth < endThresh || sprintExit) {
                    _belowEndCount += 1;
                    _belowEndImpulse += aSmooth * dt;
                    if (_belowEndCount >= endHoldSamples) {
                        // Exclude trailing low-accel hold samples from effective drive duration & impulse
                        var effDriveSamples = _driveSamples - _belowEndCount;
                        if (effDriveSamples < 1) { effDriveSamples = 1; }
                        var effImpulse = _driveImpulse - _belowEndImpulse;
                        if (effImpulse < 0.05f) { effImpulse = _driveImpulse; }
                        var centerSample = (_driveWeightSum > 0.0f)
                            ? (_driveWeightedSampleSum / _driveWeightSum)
                            : (_driveStartSample.toFloat() + (effDriveSamples.toFloat() * 0.5f));
                        var accepted = finalizeDrive(effDriveSamples, _rawActiveDriveSamples, centerSample, effImpulse, dt, rate);
                        _inDrive = false;
                        if (accepted) {
                            _recoverySamples = _belowEndCount;
                            _recoveryAccelSum = _belowEndImpulse / dt;
                        } else if (_hasCompletedFirstDrive) {
                            // Rejected intra-cycle finish/recoil lobe belongs to the ongoing recovery interval!
                            _recoverySamples += _driveSamples;
                            _recoveryAccelSum += (_belowEndImpulse / dt);
                        }
                    }
                } else {
                    _belowEndCount = 0;
                    _belowEndImpulse = 0.0f;
                    var w = aSmooth * aSmooth;
                    _driveWeightedSampleSum += _sampleCounter.toFloat() * w;
                    _driveWeightSum += w;
                    if (_driveSamples > maxDriveSamples) {
                        // Continuous shaking / static reorientation -> abort without scoring
                        _inDrive = false;
                        _driveSamples = 0;
                        _rawActiveDriveSamples = 0;
                        _driveImpulse = 0.0f;
                        _drivePeakMs2 = 0.0f;
                        _driveWeightedSampleSum = 0.0f;
                        _driveWeightSum = 0.0f;
                        _recoverySamples = 0;
                        _recoveryAccelSum = 0.0f;
                    }
                }
            }
        }

        // Update motion budget ONLY when non-stroke movement occurred (or extend by sample duration):
        // note that finalizeDrive resets _secondsSinceStroke = 0, so after the last stroke ends,
        // trailing recovery motion gives at most 2s of motion budget before wristImmobile triggers at t=3s.
        if (motionSamplesInBatch >= 4) {
            var motionSec = (motionSamplesInBatch / _sampleRateHz) + 1;
            if (_strokeDetectedThisBatch) {
                // Normal stroke batch: allow 2s post-stroke motion budget so complete stop coasts at t=3s
                if (motionSec > 2) { motionSec = 2; }
            } else {
                // Pure gentle motion without drive trigger: protect slow/missed stroke for batch duration + 2s
                motionSec += 1;
                if (motionSec > 4) { motionSec = 4; }
            }
            if (motionSec > _activeMotionBudgetSec) {
                _activeMotionBudgetSec = motionSec;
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
    // Drive Validation, Sub-Sample Timing, Anti-Cheat & Stabilized Power Model
    // =========================================================================

    private function finalizeDrive(
        driveSamples as Number,
        rawActiveSamples as Number,
        centerSample as Float,
        effImpulse as Float,
        dt as Float,
        rate as Float
    ) as Boolean {
        var driveSec = driveSamples.toFloat() * dt;
        var rawActiveSec = rawActiveSamples.toFloat() * dt;
        if (driveSec < MIN_DRIVE_SEC || driveSec > MAX_DRIVE_SEC || rawActiveSec < 0.16f) {
            return false;
        }
        if (_drivePeakMs2 < MIN_DRIVE_PEAK_MS2) {
            return false;
        }

        var driveMeanAccel = effImpulse / driveSec;
        var isFirstOrBroken = false;
        var isMissedStrokeHarmonic = false;
        var periodSec = _lastStrokePeriodSec;

        if (_lastDriveCenterSample <= 0.0f) {
            isFirstOrBroken = true;
        } else {
            var cycleSec = (centerSample - _lastDriveCenterSample) / rate;
            if (cycleSec < MIN_CYCLE_SEC) {
                // Too fast (> 48 SPM) -> recovery bounce or intra-stroke finish lobe: ignore
                return false;
            }

            // Missed-stroke harmonic check: if 1 isolated stroke was missed (~2x established period),
            // recover the true period (cycleSec / 2) instead of crashing SPM in half or resetting rhythm!
            if (_consecutiveStrokes >= 2 && _lastStrokePeriodSec > 0.0f &&
                cycleSec >= (_lastStrokePeriodSec * HARMONIC_MIN_MULT) &&
                cycleSec <= (_lastStrokePeriodSec * HARMONIC_MAX_MULT)) {
                var halfCycle = cycleSec * 0.5f;
                if (halfCycle >= MIN_CYCLE_SEC && halfCycle <= MAX_CYCLE_SEC) {
                    periodSec = halfCycle;
                    isMissedStrokeHarmonic = true;
                }
            }

            if (!isMissedStrokeHarmonic) {
                if (cycleSec > MAX_CYCLE_SEC) {
                    isFirstOrBroken = true;
                } else {
                    periodSec = cycleSec;

                    // Anti-cheat: Drive / Recovery asymmetry & ratio checks
                    var recSec = _recoverySamples.toFloat() * dt;
                    if (recSec < MIN_RECOVERY_SEC) {
                        return false;
                    }
                    if ((driveSec / periodSec) > MAX_DRIVE_RATIO) {
                        return false;
                    }
                    if (_recoverySamples > 0) {
                        var recMeanAccel = _recoveryAccelSum / _recoverySamples.toFloat();
                        if (recMeanAccel > 0.1f && driveMeanAccel < (recMeanAccel * MIN_ASYMMETRY_RATIO)) {
                            // Symmetric shaking (recovery nearly as intense as drive) -> reject
                            return false;
                        }
                    }
                }
            }
        }

        _hasCompletedFirstDrive = true;
        _lastDriveCenterSample = centerSample;
        _secondsSinceStroke = 0;

        var canResumeSingleStroke = (_model.workoutStarted && _model.hasStartedRowing && _model.strokeCount > 0);
        var allowFirstStroke = (!_raceLocked) || canResumeSingleStroke;

        var spmCandidate = 20.5f;
        if (isFirstOrBroken) {
            _consecutiveStrokes = 1;
            _steadyStrokeCount = 0;
            _breakoutCount = 0;
            _periodIdx = 0;
            _periodCount = 0;
            if (_smoothedSpm > 0.0f) {
                spmCandidate = _smoothedSpm;
            } else {
                _smoothedSpm = spmCandidate;
            }
            if (!allowFirstStroke) {
                return true;
            }
        } else {
            _consecutiveStrokes += 1;
            _lastStrokePeriodSec = periodSec;

            // 3-stroke median filter on sub-sample period to suppress residual catch/finish timing jitter
            _periodBuf[_periodIdx] = periodSec;
            _periodIdx = (_periodIdx + 1) % MEDIAN_WINDOW;
            if (_periodCount < MEDIAN_WINDOW) {
                _periodCount += 1;
            }
            var periodMed = periodSec;
            if (_periodCount == 2) {
                periodMed = (_periodBuf[0] + _periodBuf[1]) * 0.5f;
            } else if (_periodCount >= 3) {
                periodMed = median3(_periodBuf[0], _periodBuf[1], _periodBuf[2]);
            }

            spmCandidate = 60.0f / periodMed;
            if (spmCandidate < MIN_SPM) { spmCandidate = MIN_SPM; }
            if (spmCandidate > MAX_SPM) { spmCandidate = MAX_SPM; }

            if (_consecutiveStrokes == 2 || _smoothedSpm <= 0.0f) {
                // First real measured period: initialize symmetrically without upward bias
                var rawSpm = 60.0f / periodSec;
                if (rawSpm < MIN_SPM) { rawSpm = MIN_SPM; }
                if (rawSpm > MAX_SPM) { rawSpm = MAX_SPM; }
                _smoothedSpm = rawSpm;
                spmCandidate = rawSpm;
            } else {
                // Symmetric period/SPM tracking (no upward jitter bias)
                var spmGap = absFloat(spmCandidate - _smoothedSpm);
                var spmAlpha = (spmGap > STEADY_SPM_TOL) ? PERIOD_EMA_FAST : PERIOD_EMA_STEADY;
                _smoothedSpm = (_smoothedSpm * (1.0f - spmAlpha)) + (spmCandidate * spmAlpha);
            }

            if (!allowFirstStroke && _consecutiveStrokes < 2) {
                return true;
            }
        }

        // Update online 3D pull axis (ux, uy, uz) from validated drive catch vector
        var catchNorm = Math.sqrt((_catchVecX * _catchVecX) + (_catchVecY * _catchVecY) + (_catchVecZ * _catchVecZ)).toFloat();
        if (catchNorm > 0.10f) {
            var nx = _catchVecX / catchNorm;
            var ny = _catchVecY / catchNorm;
            var nz = _catchVecZ / catchNorm;
            if (!_axisInitialized) {
                _ux = nx;
                _uy = ny;
                _uz = nz;
                _axisInitialized = true;
                _axisConfidence = 0.45f;
            } else {
                var axisDot = (_ux * nx) + (_uy * ny) + (_uz * nz);
                if (axisDot < 0.0f) {
                    nx = -nx;
                    ny = -ny;
                    nz = -nz;
                }
                _ux = (0.65f * _ux) + (0.35f * nx);
                _uy = (0.65f * _uy) + (0.35f * ny);
                _uz = (0.65f * _uz) + (0.35f * nz);
                var uLen = Math.sqrt((_ux * _ux) + (_uy * _uy) + (_uz * _uz)).toFloat();
                if (uLen > 0.001f) {
                    _ux /= uLen;
                    _uy /= uLen;
                    _uz /= uLen;
                }
                _axisConfidence += (1.0f - _axisConfidence) * 0.35f;
            }
        }

        // Kinematic drive velocity & measured stroke length from 3D signed propulsion
        // (1.08x compensates the ~80 ms FIR-4 entry lag at the catch)
        var vSigned = ((_drivePosImpulse > _driveNegImpulse) ? _drivePosImpulse : _driveNegImpulse) * 1.08f;
        var vFallback = effImpulse * 0.50f;
        var vKin = (vSigned > vFallback) ? vSigned : vFallback;
        var rawLenM = 0.72f * vKin * driveSec;
        var clampedLenM = rawLenM;
        if (clampedLenM < MIN_STROKE_LEN_M) { clampedLenM = MIN_STROKE_LEN_M; }
        if (clampedLenM > MAX_STROKE_LEN_M) { clampedLenM = MAX_STROKE_LEN_M; }
        _smoothedLenM = (_consecutiveStrokes <= 2) ? clampedLenM : ((0.45f * clampedLenM) + (0.55f * _smoothedLenM));

        // 1. Base power from softened SPM curve (~84W@20, ~164W@28, ~188W@30, ~239W@34)
        var pBase = K_SPM * Math.pow(_smoothedSpm, SPM_EXPONENT).toFloat();

        // 2. Balanced multi-criteria effort modulator (+/-22% max) at current cadence:
        //    50% propulsive velocity impulse + 30% catch peak accel + 20% measured stroke length
        var refV = 0.15f + (0.095f * _smoothedSpm);
        if (refV < 1.50f) { refV = 1.50f; }
        var refA = -3.60f + (0.540f * _smoothedSpm);
        if (refA < 4.80f) { refA = 4.80f; }
        var lenForEffort = rawLenM;
        if (lenForEffort < 0.60f) { lenForEffort = 0.60f; }
        if (lenForEffort > MAX_STROKE_LEN_M) { lenForEffort = MAX_STROKE_LEN_M; }
        var effortRatio = (0.50f * (vKin / refV)) + (0.30f * (_drivePeakMs2 / refA)) + (0.20f * (lenForEffort / REF_STROKE_LEN_M));
        _smoothedEffortRatio = (_consecutiveStrokes <= 2) ? effortRatio : ((0.55f * effortRatio) + (0.45f * _smoothedEffortRatio));

        var mTarget = 1.0f;
        var diffRatio = effortRatio - 1.0f;
        if (diffRatio > MOD_DEADBAND_HALF) {
            mTarget = 1.0f + ((diffRatio - MOD_DEADBAND_HALF) * MOD_GAIN);
        } else if (diffRatio < -MOD_DEADBAND_HALF) {
            mTarget = 1.0f + ((diffRatio + MOD_DEADBAND_HALF) * MOD_GAIN);
        }
        if (mTarget < MIN_MOD) { mTarget = MIN_MOD; }
        if (mTarget > MAX_MOD) { mTarget = MAX_MOD; }
        _smoothedMod = (_consecutiveStrokes <= 2) ? mTarget : ((0.60f * mTarget) + (0.40f * _smoothedMod));

        // 3. Anti-moulinage penalty: attenuate high-SPM strokes that lack real pull amplitude/impulse
        var spinFactor = computeAntiSpinFactor(_smoothedSpm, _drivePeakMs2, effImpulse);

        var dragScale = getEffectiveDragFactor().toFloat() / DEFAULT_DRAG_FACTOR.toFloat();
        var pStroke = pBase * _smoothedMod * spinFactor * dragScale;
        if (pStroke < MIN_POWER_W) { pStroke = MIN_POWER_W; }
        if (pStroke > MAX_POWER_W) { pStroke = MAX_POWER_W; }

        // 4. Smooth bilinear HR anti-cheat guard applied BEFORE steady-state smoothing
        var pGuarded = applyHeartRateGuard(pStroke);

        // Single-stage outlier rejection via period Median-3 + 2-stroke breakout confirmation
        // (avoids double-median cascade lag so real 2-3 stroke sprints or Power-10s respond crisp and fast)
        var pMed = pGuarded;
        if (_consecutiveStrokes >= 2) {
            _medianBuf[_medianIdx] = pGuarded;
            _medianIdx = (_medianIdx + 1) % MEDIAN_WINDOW;
            if (_medianCount < MEDIAN_WINDOW) {
                _medianCount += 1;
            }
            // Reject single-stroke spikes with Median-3; once 2 consecutive breakout strokes or SPM shift occur, pass through
            if (_medianCount >= 3 && absFloat(spmCandidate - _smoothedSpm) <= STEADY_SPM_TOL && _breakoutCount < 1) {
                pMed = median3(_medianBuf[0], _medianBuf[1], _medianBuf[2]);
            }
        }

        // 6. Flywheel Startup Spin-Up Ramp (first 3 strokes) + Adaptive Steady-State Lock
        var isLocked = false;
        if (_consecutiveStrokes == 1) {
            // Stroke 1 (Solo immediate start): conservative flywheel spin-up without overshoot
            _smoothedWatts = pGuarded * 0.85f;
        } else if (_consecutiveStrokes == 2) {
            // Stroke 2 (first real cadence measurement): progressive 80% flywheel spin-up
            var spinTarget = pGuarded * 0.80f;
            if (_smoothedWatts > 0.0f) {
                _smoothedWatts = (0.65f * spinTarget) + (0.35f * _smoothedWatts);
            } else {
                _smoothedWatts = spinTarget;
            }
        } else if (_consecutiveStrokes == 3) {
            // Stroke 3: 92% flywheel convergence before entering steady/slew regime
            var ramp3 = pMed * 0.92f;
            _smoothedWatts = (0.65f * ramp3) + (0.35f * _smoothedWatts);
            _steadyStrokeCount = 1;
        } else {
            var pPrev = _smoothedWatts;
            var wattsTol = pPrev * STEADY_WATTS_REL_TOL;
            if (wattsTol < STEADY_WATTS_MIN_TOL) { wattsTol = STEADY_WATTS_MIN_TOL; }

            var rawDiff = absFloat(pMed - pPrev);
            var spmDiff = absFloat(spmCandidate - _smoothedSpm);
            var withinTunnel = (spmDiff <= STEADY_SPM_TOL) && (rawDiff <= wattsTol);

            if (withinTunnel) {
                _breakoutCount = 0;
                if (_steadyStrokeCount < 20) {
                    _steadyStrokeCount += 1;
                }
            } else {
                _breakoutCount += 1;
                if (_breakoutCount >= 2) {
                    // 2 consecutive breakout strokes confirm a real pace/effort change -> unlock!
                    _steadyStrokeCount = 0;
                }
            }

            // Lock only once _smoothedWatts has converged close to pMed (prevents locking mid-spinup!)
            var convergedToPlateau = (absFloat(pMed - pPrev) <= wattsTol);
            isLocked = (_steadyStrokeCount >= 2 && _breakoutCount < 2 && convergedToPlateau);
            var alphaW = isLocked ? WATTS_EMA_STEADY : WATTS_EMA_TRANSITION;
            var maxDelta = isLocked ? MAX_DELTA_W_STEADY : MAX_DELTA_W_PER_STROKE;

            var pEma = (alphaW * pMed) + ((1.0f - alphaW) * pPrev);
            var delta = pEma - pPrev;
            if (delta > maxDelta) {
                pEma = pPrev + maxDelta;
            } else if (delta < -maxDelta) {
                pEma = pPrev - maxDelta;
            }
            _smoothedWatts = pEma;
        }

        var wattsN = (_smoothedWatts + 0.5f).toNumber();
        if (wattsN < MIN_WATTS) { wattsN = MIN_WATTS; }
        if (wattsN > MAX_WATTS) { wattsN = MAX_WATTS; }

        // Output hysteresis deadbands in steady-locked regime (+/-2 W and +/-0.65 SPM)
        if (isLocked && _publishedWatts > 0) {
            var wGap = wattsN - _publishedWatts;
            if (wGap > LOCK_HYSTERESIS_WATTS) {
                _publishedWatts += 1;
            } else if (wGap < -LOCK_HYSTERESIS_WATTS) {
                _publishedWatts -= 1;
            }
        } else {
            if (_consecutiveStrokes > 3 && _publishedWatts > 0) {
                var pubDiff = wattsN - _publishedWatts;
                var maxStep = MAX_DELTA_W_PER_STROKE.toNumber();
                if (pubDiff > maxStep) { wattsN = _publishedWatts + maxStep; }
                else if (pubDiff < -maxStep) { wattsN = _publishedWatts - maxStep; }
            }
            _publishedWatts = wattsN;
        }
        if (_publishedWatts < MIN_WATTS) { _publishedWatts = MIN_WATTS; }
        if (_publishedWatts > MAX_WATTS) { _publishedWatts = MAX_WATTS; }

        if (isLocked && _publishedSpm > 0.0f) {
            if (absFloat(_smoothedSpm - _publishedSpm) >= LOCK_HYSTERESIS_SPM) {
                _publishedSpm = (_smoothedSpm + 0.5f).toNumber().toFloat();
            }
        } else {
            _publishedSpm = (_smoothedSpm + 0.5f).toNumber().toFloat();
        }
        if (_publishedSpm < MIN_SPM) { _publishedSpm = MIN_SPM; }
        if (_publishedSpm > MAX_SPM) { _publishedSpm = MAX_SPM; }

        if (!_publishEnabled) {
            recordShadow(_publishedWatts.toFloat());
            return true;
        }

        var outWatts = _publishedWatts;
        var outSpm = _publishedSpm;
        var strokeWorkJ = (outWatts.toFloat() * 60.0f) / outSpm;
        var estLenM = _smoothedLenM;
        if (estLenM < MIN_STROKE_LEN_M) { estLenM = MIN_STROKE_LEN_M; }
        if (estLenM > MAX_STROKE_LEN_M) { estLenM = MAX_STROKE_LEN_M; }
        var estForceN = (estLenM > 0.0f) ? (strokeWorkJ / estLenM) : 0.0f;

        _model.updateFromWristEstimation(outWatts, outSpm, estForceN, estLenM, strokeWorkJ);
        _strokeDetectedThisBatch = true;
        return true;
    }

    // =========================================================================
    // Guards & 1 Hz Boat-Inertia Coasting
    // =========================================================================

    //! Penalizes short, low-amplitude rapid "spinning" ("moulinage") above 26 SPM
    //! while keeping full power (1.0x) on genuine full-length sprint strokes.
    private function computeAntiSpinFactor(spm as Float, drivePeakMs2 as Float, effImpulse as Float) as Float {
        if (spm <= ANTI_SPIN_START_SPM) {
            return 1.0f;
        }
        var spmWeight = (spm - ANTI_SPIN_START_SPM) / 7.0f;
        if (spmWeight > 1.0f) { spmWeight = 1.0f; }

        var impRatio = effImpulse / ANTI_SPIN_MIN_IMPULSE;
        if (impRatio > 1.0f) { impRatio = 1.0f; }

        var peakRatio = drivePeakMs2 / ANTI_SPIN_MIN_PEAK_MS2;
        if (peakRatio > 1.0f) { peakRatio = 1.0f; }

        var quality = (impRatio < peakRatio) ? impRatio : peakRatio;
        if (quality >= 1.0f) {
            return 1.0f;
        }
        var rawPenalty = ANTI_SPIN_FLOOR_FACTOR + ((1.0f - ANTI_SPIN_FLOOR_FACTOR) * quality);
        return 1.0f - (spmWeight * (1.0f - rawPenalty));
    }

    //! Smooth bilinear sustained-effort HR guard:
    //! - Never penalizes short efforts (< 45s) or normal endurance (<= 140W) or missing HR (<= 0).
    //! - Transitions smoothly across BOTH time (45..70s) AND heart rate (95..110 bpm),
    //!   eliminating sudden power cliffs when optical wrist HR crosses 105 bpm under grip tension.
    private function applyHeartRateGuard(baseWatts as Float) as Float {
        var hr = _model.heartRate;
        if (hr <= 0 || !_model.workoutStarted || hr >= HR_NO_PENALTY_BPM || baseWatts <= HR_SUSTAINED_CAP_W) {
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

        var timeRamp = (elapsed - HR_GUARD_START_SEC).toFloat() / HR_GUARD_RAMP_SEC.toFloat();
        if (timeRamp < 0.0f) { timeRamp = 0.0f; }
        if (timeRamp > 1.0f) { timeRamp = 1.0f; }

        var hrSpan = (HR_NO_PENALTY_BPM - HR_FULL_PENALTY_BPM).toFloat();
        var hrRamp = (HR_NO_PENALTY_BPM - hr).toFloat() / hrSpan;
        if (hrRamp < 0.0f) { hrRamp = 0.0f; }
        if (hrRamp > 1.0f) { hrRamp = 1.0f; }

        return baseWatts - (timeRamp * hrRamp * (baseWatts - HR_SUSTAINED_CAP_W) * 0.85f);
    }

    private function absFloat(v as Float) as Float {
        return (v < 0.0f) ? -v : v;
    }

    private function median3(a as Float, b as Float, c as Float) as Float {
        if (a > b) {
            if (b > c) { return b; }
            return (a > c) ? c : a;
        }
        if (a > c) { return a; }
        return (b > c) ? c : b;
    }

    //! Strict power hold between normal strokes; realistic boat-inertia coasting only when
    //! the rower genuinely stops (fast halt at 5s when wrist is immobile, 7s grace when moving).
    public function onOneSecondTick() as Void {
        if (!_isRunning) {
            return;
        }
        _secondsSinceStroke += 1;
        if (_activeMotionBudgetSec > 0) {
            _activeMotionBudgetSec -= 1;
        }

        var wristImmobile = (_activeMotionBudgetSec <= 0);
        var idleTimeoutSec = wristImmobile ? IMMOBILE_IDLE_TIMEOUT_SEC : ACTIVE_IDLE_TIMEOUT_SEC;

        if (_secondsSinceStroke >= idleTimeoutSec) {
            clearRhythmState();
            if (_publishEnabled) {
                _model.onWristIdleTick();
            }
            return;
        }

        var coastStartSec = IMMOBILE_COAST_START_SEC;
        if (!wristImmobile) {
            // While wrist is still moving (e.g. slow 16-20 SPM recovery or 1 missed stroke),
            // strictly hold published power across the full expected cycle + margin!
            coastStartSec = ((_lastStrokePeriodSec * 1.80f) + 0.99f).toNumber();
            if (coastStartSec < 4) { coastStartSec = 4; }
            if (coastStartSec > 6) { coastStartSec = 6; }
        }

        var refWatts = (_publishedWatts > 0) ? _publishedWatts.toFloat() : _smoothedWatts;
        if (_secondsSinceStroke >= coastStartSec && refWatts > 0.0f && _publishEnabled) {
            var dtCoast = (_secondsSinceStroke - coastStartSec + 1).toFloat();
            var decay = 1.0f + (COAST_DRAG_COEFF * dtCoast);
            var coastW = refWatts / (decay * decay);
            if (coastW < 15.0f) {
                clearRhythmState();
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

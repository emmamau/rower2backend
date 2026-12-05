import Toybox.Application;
import Toybox.Lang;
import Toybox.Math;
import Toybox.Sensor;
import Toybox.System;

//! Estimates rowing cadence (SPM) and power (Watts) from the wrist accelerometer
//! (+ gyroscope when available) for players using a non-connected ergometer.
//!
//! Pipeline:
//!   1. Gravity removal (gated low-pass, frozen + gyro-rotated during the drive)
//!   2. Projection on the main pull axis (running PCA, 1 power iteration / sample)
//!   3. Velocity integration with ZUPT at every sign change (catch / finish)
//!      => alternating velocity lobes: drive (fast, +) and recovery (slow, -)
//!   4. Drive lobe -> linear drift correction -> plausibility bounds
//!   5. Virtual Concept2 flywheel (inertia + drag, free-wheel clutch) driven by the
//!      reconstructed handle speed. Stroke power = energy dissipated by the flywheel
//!      over the stroke cycle / cycle duration. Coasting between strokes follows
//!      the flywheel drag law (no ad-hoc decay factors).
class WristRowerEstimator {

    // Stroke timing bounds in seconds (12..42.3 SPM, clamped 14..45 SPM)
    private static const MIN_STROKE_SEC      = 1.42f;
    private static const MAX_STROKE_SEC      = 5.00f;
    private static const MIN_DRIVE_SEC       = 0.30f;
    private static const MAX_DRIVE_SEC       = 1.80f;
    private static const MAX_LOBE_SEC        = 4.00f;
    private static const IDLE_TIMEOUT_SEC    = 6;

    // Velocity-lobe thresholds (m/s)
    private static const LOBE_MIN_PEAK       = 0.25f;
    private static const MIN_LOBE_SEC        = 0.20f;
    private static const SIGN_DOMINANCE      = 1.12f;  // drive peak/dur must exceed recovery by 12%
    private static const FREEZE_SPEED        = 0.25f;  // gravity frozen above this speed (before sign is known)

    // Handle plausibility (stroke length in m, peak handle speed in m/s)
    private static const LEN_MIN_GYRO        = 0.90f;
    private static const LEN_MAX_GYRO        = 1.90f;
    private static const LEN_MIN_NOGYRO      = 1.00f;
    private static const LEN_MAX_NOGYRO      = 1.80f;
    private static const LEN_HARD_MIN        = 0.25f;  // below/above: stroke rejected instead of rescaled
    private static const LEN_HARD_MAX        = 3.50f;
    private static const VMAX_HANDLE         = 3.20f;

    // Gravity handling
    private static const GRAVITY_TAU_SNAP    = 0.10f;  // rapid convergence (~0.25s) when |acc| ~ 1g and wrist rotated > 23 deg
    private static const GRAVITY_TAU_SEC     = 2.0f;   // gentle tracking during normal rowing
    private static const GRAVITY_GATE_MS2    = 1.0f;   // normal-mode gate (m/s^2)
    private static const STATIC_MAG_TOL_MG   = 120.0f; // |accMag - 1000 mG| window for orientation re-lock
    private static const REORIENT_PROJ_MG    = 920.0f; // dot(acc, g_hat) < 920 mG (~23 deg) with |acc|~1g => rotated
    private static const MAJOR_REORIENT_MG   = 800.0f; // > ~37 deg rotation also clears stale PCA/velocity
    private static const COV_TAU_SEC         = 3.5f;   // PCA memory (~1.5 strokes, adapts fast after wrist rotation)
    private static const BIAS_TAU_SEC        = 20.0f;
    private static const VEL_LEAK_TAU_SEC    = 8.0f;
    private static const MG_TO_MS2           = 0.00980665f;
    private static const DEG_TO_RAD          = 0.0174533f;

    // Virtual Concept2 flywheel
    private static const FLYWHEEL_INERTIA    = 0.1001f;  // kg.m^2
    private static const HANDLE_RADIUS_M     = 0.0200f;  // effective sprocket radius (m)
    public static const DEFAULT_DRAG_FACTOR  = 120;
    public static const MIN_DRAG_FACTOR      = 60;
    public static const MAX_DRAG_FACTOR      = 250;

    // Fair-play power bounds (Concept2 equivalent: 35W..340W => ~3:30..1:41/500m)
    public static const MIN_WATTS            = 35;
    public static const MAX_WATTS            = 340;

    // Gyro coherence anti-cheat: wrist rotation (deg) per meter of handle travel
    private static const ROT_PER_M_START     = 40.0f;
    private static const ROT_PER_M_FULL      = 120.0f;
    private static const ROT_MAX_PENALTY     = 0.50f;

    // Light sustained-effort HR guard (no penalty on short sprints or normal endurance)
    private static const HR_GUARD_START_SEC  = 45;
    private static const HR_GUARD_RAMP_SEC   = 25;
    private static const HR_LOW_THRESH_BPM   = 105;
    private static const HR_SUSTAINED_CAP_W  = 140.0f;

    private var _model as RowerDataModel;
    private var _delegate as BleDelegate?;
    private var _isRunning as Boolean = false;
    private var _publishEnabled as Boolean = true;
    private var _sampleRateHz as Number = 25;
    private var _gyroEnabled as Boolean = false;

    // Drag factor (user setting, forced to default during races for fairness)
    private var _userDragFactor as Number = 120;
    private var _raceLocked as Boolean = false;

    // Gravity (mG) and PCA axis
    private var _gravityInitialized as Boolean = false;
    private var _gx as Float = 0.0f;
    private var _gy as Float = 0.0f;
    private var _gz as Float = 1000.0f;
    private var _cxx as Float = 0.0f;
    private var _cxy as Float = 0.0f;
    private var _cxz as Float = 0.0f;
    private var _cyy as Float = 0.0f;
    private var _cyz as Float = 0.0f;
    private var _czz as Float = 0.0f;
    private var _hasAxis as Boolean = false;
    private var _ax as Float = 1.0f;
    private var _ay as Float = 0.0f;
    private var _az as Float = 0.0f;
    private var _pBias as Float = 0.0f;

    // Velocity lobe state
    private var _v as Float = 0.0f;
    private var _lobeSign as Number = 0;
    private var _lobeN as Number = 0;
    private var _lobeStartSample as Number = 0;
    private var _lobePeak as Float = 0.0f;
    private var _lobeGyroSum as Float = 0.0f;
    private var _lobeGyroN as Number = 0;
    private var _lobeP as Array<Float> = [] as Array<Float>;
    private var _evV as Array<Float> = [] as Array<Float>;
    private var _bufCap as Number = 0;

    // Drive/recovery orientation resolution
    private var _signConfirmed as Boolean = false;
    private var _pendN as Number = 0;
    private var _pendSign as Number = 0;
    private var _pendStart as Number = 0;
    private var _pendEnd as Number = 0;
    private var _pendPeak as Float = 0.0f;
    private var _pendGyroSum as Float = 0.0f;
    private var _pendGyroN as Number = 0;
    private var _pendP as Array<Float> = [] as Array<Float>;

    // Evaluated drive
    private var _evLen as Float = 0.0f;

    // Virtual flywheel
    private var _omega as Float = 0.0f;           // rad/s, value at the last finish
    private var _lastFinishSample as Number = 0;
    private var _lastCatchSample as Number = 0;
    private var _stPowerW as Float = 0.0f;
    private var _stForceN as Float = 0.0f;
    private var _stWorkJ as Float = 0.0f;

    private var _sampleCounter as Number = 0;
    private var _lastStrokePeriodSec as Float = 2.4f;
    private var _consecutiveStrokes as Number = 0;
    private var _smoothedSpm as Float = 0.0f;
    private var _secondsSinceStroke as Number = 0;
    private var _strokeDetectedThisBatch as Boolean = false;

    // Shadow mode statistics (BLE rower connected): 3 power bands (<100, 100-200, >200 W)
    private var _shadowN as Array<Number> = [0, 0, 0] as Array<Number>;
    private var _shadowDiff as Array<Float> = [0.0f, 0.0f, 0.0f] as Array<Float>;
    private var _shadowAbs as Array<Float> = [0.0f, 0.0f, 0.0f] as Array<Float>;

    public function initialize(model as RowerDataModel, delegate as BleDelegate?) {
        _model = model;
        _delegate = delegate;
        allocateBuffers();
    }

    private function allocateBuffers() as Void {
        var cap = ((MAX_LOBE_SEC * _sampleRateHz.toFloat()) + 0.5f).toNumber() + 2;
        if (cap == _bufCap) {
            return;
        }
        _bufCap = cap;
        _lobeP = new [cap] as Array<Float>;
        _evV = new [cap] as Array<Float>;
        _pendP = new [cap] as Array<Float>;
        for (var i = 0; i < cap; i++) {
            _lobeP[i] = 0.0f;
            _evV[i] = 0.0f;
            _pendP[i] = 0.0f;
        }
    }

    // =========================================================================
    // Lifecycle / sensors
    // =========================================================================

    public function start() as Void {
        startInternal(true);
    }

    //! Shadow mode: runs in parallel with a BLE rower, never publishes to the model,
    //! only accumulates the wrist-vs-BLE power gap for remote calibration.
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
        _isRunning = true;

        var targetRate = resolveBestSampleRate();
        _sampleRateHz = targetRate;
        allocateBuffers();
        _gyroEnabled = false;

        if (!(Sensor has :registerSensorDataListener)) {
            return;
        }

        // 1. Connect IQ System 8 / SDK 9.2+: synchronized accel + gyro + timestamps up to 50 Hz
        var optsSync = {
            :period => 1,
            :synchronous => true,
            :accelerometer => {
                :enabled => true,
                :sampleRate => targetRate,
                :includeTimestamps => true
            } as Dictionary<Symbol, Object>,
            :gyroscope => {
                :enabled => true,
                :sampleRate => targetRate,
                :includeTimestamps => true
            } as Dictionary<Symbol, Object>
        } as Dictionary<Symbol, Object>;
        if (tryRegisterListener(optsSync)) {
            _gyroEnabled = true;
            return;
        }

        // 2. Fallback API 3.3+: async accel + gyro
        var optsGyro = {
            :period => 1,
            :accelerometer => {
                :enabled => true,
                :sampleRate => targetRate
            } as Dictionary<Symbol, Object>,
            :gyroscope => {
                :enabled => true,
                :sampleRate => targetRate
            } as Dictionary<Symbol, Object>
        } as Dictionary<Symbol, Object>;
        if (tryRegisterListener(optsGyro)) {
            _gyroEnabled = true;
            return;
        }

        // 3. Fallback API 3.2+: accelerometer only at targetRate, then 25 Hz safe baseline
        var optsAccel = {
            :period => 1,
            :accelerometer => {
                :enabled => true,
                :sampleRate => targetRate
            } as Dictionary<Symbol, Object>
        } as Dictionary<Symbol, Object>;
        if (tryRegisterListener(optsAccel)) {
            return;
        }

        _sampleRateHz = 25;
        allocateBuffers();
        var optsSafe = {
            :period => 1,
            :accelerometer => {
                :enabled => true,
                :sampleRate => 25
            } as Dictionary<Symbol, Object>
        } as Dictionary<Symbol, Object>;
        tryRegisterListener(optsSafe);
    }

    private function resolveBestSampleRate() as Number {
        var maxRate = 25;
        try {
            if (Sensor has :getMaxSampleRateForSensorType) {
                var accelMax = Sensor.getMaxSampleRateForSensorType(:accelerometer);
                if (accelMax != null && accelMax > 0) {
                    maxRate = accelMax;
                }
                var gyroMax = Sensor.getMaxSampleRateForSensorType(:gyroscope);
                if (gyroMax != null && gyroMax > 0 && gyroMax < maxRate) {
                    maxRate = gyroMax;
                }
            } else if (Sensor has :getMaxSampleRate) {
                var genMax = Sensor.getMaxSampleRate();
                if (genMax != null && genMax > 0) {
                    maxRate = genMax;
                }
            }
        } catch (e) {
            maxRate = 25;
        }
        if (maxRate >= 50) {
            return 50;
        }
        if (maxRate >= 25) {
            return maxRate;
        }
        return 25;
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
        return _gyroEnabled;
    }

    //! Allows deterministic unit tests at 25 Hz or 50 Hz
    public function setSampleRateHz(hz as Number) as Void {
        if (hz >= 10 && hz <= 100) {
            _sampleRateHz = hz;
            allocateBuffers();
        }
    }

    //! Drag factor chosen by the player (Concept2 scale, typically 90..160)
    public function setDragFactor(drag as Number) as Void {
        if (drag < MIN_DRAG_FACTOR) { drag = MIN_DRAG_FACTOR; }
        if (drag > MAX_DRAG_FACTOR) { drag = MAX_DRAG_FACTOR; }
        _userDragFactor = drag;
    }

    //! In race mode the drag factor is forced to the default value so every player
    //! converts the same wrist motion into the same power.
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
        _cxx = 0.0f; _cxy = 0.0f; _cxz = 0.0f;
        _cyy = 0.0f; _cyz = 0.0f; _czz = 0.0f;
        _hasAxis = false;
        _ax = 1.0f; _ay = 0.0f; _az = 0.0f;
        _pBias = 0.0f;
        _v = 0.0f;
        _lobeSign = 0;
        _lobeN = 0;
        _lobeStartSample = 0;
        _lobePeak = 0.0f;
        _lobeGyroSum = 0.0f;
        _lobeGyroN = 0;
        _signConfirmed = false;
        _pendN = 0;
        _pendSign = 0;
        _omega = 0.0f;
        _lastFinishSample = 0;
        _lastCatchSample = 0;
        _sampleCounter = 0;
        _lastStrokePeriodSec = 2.4f;
        _consecutiveStrokes = 0;
        _smoothedSpm = 0.0f;
        _secondsSinceStroke = 0;
        _strokeDetectedThisBatch = false;
    }

    public function onSensorData(sensorData as Sensor.SensorData) as Void {
        if (!_isRunning || sensorData == null) {
            return;
        }
        var accel = sensorData.accelerometerData;
        if (accel == null) {
            return;
        }

        var gyroX = null as Array<Float>?;
        var gyroY = null as Array<Float>?;
        var gyroZ = null as Array<Float>?;
        if (sensorData has :gyroscopeData) {
            var gyro = sensorData.gyroscopeData;
            if (gyro != null) {
                gyroX = gyro.x;
                gyroY = gyro.y;
                gyroZ = gyro.z;
            }
        }

        processSensorArrays(accel.x, accel.y, accel.z, gyroX, gyroY, gyroZ);
    }

    //! Deterministic accelerometer processing (callable directly by unit tests)
    public function processAccelSamples(x as Array<Number>, y as Array<Number>, z as Array<Number>) as Void {
        processSensorArrays(x, y, z, null, null, null);
    }

    // =========================================================================
    // Signal processing
    // =========================================================================

    //! Deterministic accelerometer (mG) + optional gyroscope (deg/s) processing
    public function processSensorArrays(
        x as Array<Number>,
        y as Array<Number>,
        z as Array<Number>,
        gx as Array<Float>?,
        gy as Array<Float>?,
        gz as Array<Float>?
    ) as Void {
        var count = x.size();
        if (y.size() < count) { count = y.size(); }
        if (z.size() < count) { count = z.size(); }
        if (count <= 0) {
            return;
        }

        var hasGyro = false;
        var gyroCount = 0;
        if (gx != null && gy != null && gz != null) {
            gyroCount = gx.size();
            if (gy.size() < gyroCount) { gyroCount = gy.size(); }
            if (gz.size() < gyroCount) { gyroCount = gz.size(); }
            if (gyroCount > 0) {
                hasGyro = true;
            }
        }

        var rate = _sampleRateHz.toFloat();
        var dt = 1.0f / rate;
        var alphaGSnap = dt / GRAVITY_TAU_SNAP;
        if (alphaGSnap > 0.45f) { alphaGSnap = 0.45f; }
        var alphaG = dt / GRAVITY_TAU_SEC;
        var covDecay = 1.0f - (dt / COV_TAU_SEC);
        var biasAlpha = dt / BIAS_TAU_SEC;
        var vLeak = 1.0f - (dt / VEL_LEAK_TAU_SEC);
        var maxFreezeSamples = ((MAX_DRIVE_SEC * rate) + 0.5f).toNumber();

        _strokeDetectedThisBatch = false;

        for (var i = 0; i < count; i++) {
            _sampleCounter += 1;
            var fx = x[i].toFloat();
            var fy = y[i].toFloat();
            var fz = z[i].toFloat();

            var gyroMag = 0.0f;
            var rwx = 0.0f;
            var rwy = 0.0f;
            var rwz = 0.0f;
            if (hasGyro) {
                var gi = (i * gyroCount) / count;
                if (gi >= gyroCount) { gi = gyroCount - 1; }
                var rgx = (gx as Array<Float>)[gi];
                var rgy = (gy as Array<Float>)[gi];
                var rgz = (gz as Array<Float>)[gi];
                gyroMag = Math.sqrt((rgx * rgx) + (rgy * rgy) + (rgz * rgz)).toFloat();
                rwx = rgx * DEG_TO_RAD;
                rwy = rgy * DEG_TO_RAD;
                rwz = rgz * DEG_TO_RAD;
            }

            if (!_gravityInitialized) {
                _gx = fx;
                _gy = fy;
                _gz = fz;
                _gravityInitialized = true;
            }

            // --- 1. Gravity: never deadlocks after wrist rotation, and never absorbs horizontal drives.
            var errX = fx - _gx;
            var errY = fy - _gy;
            var errZ = fz - _gz;
            var errMg = Math.sqrt((errX * errX) + (errY * errY) + (errZ * errZ)).toFloat();
            var accMag = Math.sqrt((fx * fx) + (fy * fy) + (fz * fz)).toFloat();
            var magDiff = accMag - 1000.0f;
            if (magDiff < 0.0f) { magDiff = -magDiff; }
            var gNorm = Math.sqrt((_gx * _gx) + (_gy * _gy) + (_gz * _gz)).toFloat();
            var gProj = (gNorm > 100.0f) ? (((fx * _gx) + (fy * _gy) + (fz * _gz)) / gNorm) : 1000.0f;

            // Pure wrist rotation has |acc| ~ 1000 mG AND projection onto _g drops below 920 mG (cos 23 deg),
            // whereas a horizontal rowing pull keeps gProj ~ 1000 mG and never triggers reorientation.
            var reorienting = (magDiff < STATIC_MAG_TOL_MG) && (gProj < REORIENT_PROJ_MG);
            var frozen = isDriveFrozen() && (_lobeN < maxFreezeSamples) && !reorienting;
            if (reorienting) {
                _gx += errX * alphaGSnap;
                _gy += errY * alphaGSnap;
                _gz += errZ * alphaGSnap;
                var snapMag = Math.sqrt((_gx * _gx) + (_gy * _gy) + (_gz * _gz)).toFloat();
                if (snapMag > 100.0f) {
                    var snapScale = 1000.0f / snapMag;
                    _gx *= snapScale;
                    _gy *= snapScale;
                    _gz *= snapScale;
                }
                if (gProj < MAJOR_REORIENT_MG) {
                    _cxx *= 0.5f; _cxy *= 0.5f; _cxz *= 0.5f;
                    _cyy *= 0.5f; _cyz *= 0.5f; _czz *= 0.5f;
                    _v = 0.0f;
                    _lobeSign = 0;
                    _lobeN = 0;
                    _lobePeak = 0.0f;
                    _pBias = 0.0f;
                }
                continue;
            } else if (frozen) {
                if (hasGyro) {
                    // dg/dt = -w x g (body frame)
                    var ndx = _gx - (((rwy * _gz) - (rwz * _gy)) * dt);
                    var ndy = _gy - (((rwz * _gx) - (rwx * _gz)) * dt);
                    var ndz = _gz - (((rwx * _gy) - (rwy * _gx)) * dt);
                    _gx = ndx;
                    _gy = ndy;
                    _gz = ndz;
                    var gMag = Math.sqrt((_gx * _gx) + (_gy * _gy) + (_gz * _gz)).toFloat();
                    if (gMag > 100.0f) {
                        var gScale = 1000.0f / gMag;
                        _gx *= gScale;
                        _gy *= gScale;
                        _gz *= gScale;
                    }
                }
            } else {
                var em = errMg * MG_TO_MS2;
                if (em < GRAVITY_GATE_MS2) {
                    _gx += errX * alphaG;
                    _gy += errY * alphaG;
                    _gz += errZ * alphaG;
                } else if (gProj < REORIENT_PROJ_MG) {
                    // Persistent orientation mismatch during active motion: track gently so it always converges
                    _gx += errX * alphaG;
                    _gy += errY * alphaG;
                    _gz += errZ * alphaG;
                }
            }

            // Dynamic acceleration in m/s^2
            var dx = (fx - _gx) * MG_TO_MS2;
            var dy = (fy - _gy) * MG_TO_MS2;
            var dz = (fz - _gz) * MG_TO_MS2;

            // --- 2. Main pull axis (running PCA)
            _cxx = (_cxx * covDecay) + (dx * dx);
            _cxy = (_cxy * covDecay) + (dx * dy);
            _cxz = (_cxz * covDecay) + (dx * dz);
            _cyy = (_cyy * covDecay) + (dy * dy);
            _cyz = (_cyz * covDecay) + (dy * dz);
            _czz = (_czz * covDecay) + (dz * dz);
            updateAxis(dx, dy, dz);
            if (!_hasAxis) {
                continue;
            }

            var p = (dx * _ax) + (dy * _ay) + (dz * _az);
            _pBias += (p - _pBias) * biasAlpha;
            p -= _pBias;

            // --- 3. Velocity integration with ZUPT at each sign change
            var vNew = (_v * vLeak) + (p * dt);
            var s = 0;
            if (vNew > 0.0f) { s = 1; } else if (vNew < 0.0f) { s = -1; }

            if (_lobeSign == 0 && s == 0) {
                // Still: nothing to integrate yet
                _lobeN = 0;
                _lobeStartSample = _sampleCounter + 1;
                continue;
            }

            if (_lobeSign != 0 && s != 0 && s != _lobeSign) {
                var flipped = finalizeLobe();
                if (flipped) {
                    p = -p;
                }
                _lobeN = 0;
                _lobePeak = 0.0f;
                _lobeGyroSum = 0.0f;
                _lobeGyroN = 0;
                _lobeStartSample = _sampleCounter;
                vNew = p * dt;
                s = 0;
                if (vNew > 0.0f) { s = 1; } else if (vNew < 0.0f) { s = -1; }
                _lobeSign = s;
            } else if (_lobeSign == 0) {
                _lobeSign = s;
                _lobeStartSample = _sampleCounter;
            }

            _v = vNew;
            if (_lobeN >= _bufCap) {
                // Lobe far too long: not a rowing motion, restart cleanly
                _v = 0.0f;
                _lobeSign = 0;
                _lobeN = 0;
                _lobePeak = 0.0f;
                _lobeGyroSum = 0.0f;
                _lobeGyroN = 0;
                continue;
            }
            _lobeP[_lobeN] = p;
            _lobeN += 1;
            var av = (_v < 0.0f) ? -_v : _v;
            if (av > _lobePeak) {
                _lobePeak = av;
            }
            if (hasGyro) {
                _lobeGyroSum += gyroMag;
                _lobeGyroN += 1;
            }
        }

        if (_strokeDetectedThisBatch && _delegate != null) {
            (_delegate as BleDelegate).onWristStrokeDetected();
        }
    }

    private function isDriveFrozen() as Boolean {
        if (_signConfirmed) {
            return _lobeSign == 1;
        }
        var av = (_v < 0.0f) ? -_v : _v;
        return av > FREEZE_SPEED;
    }

    //! One power-iteration per sample on the decayed covariance (cheap, tracks slow axis changes)
    private function updateAxis(dx as Float, dy as Float, dz as Float) as Void {
        if (!_hasAxis) {
            var m = Math.sqrt((dx * dx) + (dy * dy) + (dz * dz)).toFloat();
            if (m > 1.0f) {
                _ax = dx / m;
                _ay = dy / m;
                _az = dz / m;
                _hasAxis = true;
            }
            return;
        }
        var wx = (_cxx * _ax) + (_cxy * _ay) + (_cxz * _az);
        var wy = (_cxy * _ax) + (_cyy * _ay) + (_cyz * _az);
        var wz = (_cxz * _ax) + (_cyz * _ay) + (_czz * _az);
        var n = Math.sqrt((wx * wx) + (wy * wy) + (wz * wz)).toFloat();
        if (n > 1.0f) {
            _ax = wx / n;
            _ay = wy / n;
            _az = wz / n;
        }
    }

    // =========================================================================
    // Lobe handling (drive / recovery)
    // =========================================================================

    //! Called at each velocity sign change (ZUPT). Returns true when the pull axis was flipped.
    private function finalizeLobe() as Boolean {
        var n = _lobeN;
        var s = _lobeSign;
        var minLobeSamples = ((MIN_LOBE_SEC * _sampleRateHz.toFloat()) + 0.5f).toNumber();
        if (minLobeSamples < 3) { minLobeSamples = 3; }
        if (n < minLobeSamples || _lobePeak < LOBE_MIN_PEAK) {
            return false;
        }
        var startS = _lobeStartSample;
        var endS = _sampleCounter - 1;
        var gyroN = _lobeGyroN;
        var gyroSum = _lobeGyroSum;

        if (_signConfirmed) {
            if (s == 1) {
                registerDrive(_lobeP, n, 1, startS, endS, gyroSum, gyroN);
            }
            return false;
        }

        // Orientation not yet known: the drive has higher peak speed / duration than the recovery
        if (_pendN > 0 && _pendSign != s) {
            var pendScore = _pendPeak / _pendN.toFloat();
            var curScore = _lobePeak / n.toFloat();
            if (pendScore >= curScore * SIGN_DOMINANCE) {
                _signConfirmed = true;
                var flipP = (_pendSign == -1);
                registerDrive(_pendP, _pendN, _pendSign, _pendStart, _pendEnd, _pendGyroSum, _pendGyroN);
                _pendN = 0;
                if (flipP) {
                    flipAxis();
                }
                return flipP;
            }
            if (curScore >= pendScore * SIGN_DOMINANCE) {
                _signConfirmed = true;
                var flipC = (s == -1);
                registerDrive(_lobeP, n, s, startS, endS, gyroSum, gyroN);
                _pendN = 0;
                if (flipC) {
                    flipAxis();
                }
                return flipC;
            }
        }

        // Ambiguous or first lobe: keep it as pending
        for (var i = 0; i < n; i++) {
            _pendP[i] = _lobeP[i];
        }
        _pendN = n;
        _pendSign = s;
        _pendStart = startS;
        _pendEnd = endS;
        _pendPeak = _lobePeak;
        _pendGyroSum = gyroSum;
        _pendGyroN = gyroN;
        return false;
    }

    private function flipAxis() as Void {
        _ax = -_ax;
        _ay = -_ay;
        _az = -_az;
        _pBias = -_pBias;
    }

    //! Rebuilds the velocity profile of a lobe (orientation sgn), removes the linear drift
    //! (v must be 0 at both ends), enforces plausibility bounds. Fills _evV/_evLen/_evPeak.
    private function evaluateDrive(buf as Array<Float>, n as Number, sgn as Number) as Boolean {
        var dt = 1.0f / _sampleRateHz.toFloat();
        var durSec = n.toFloat() * dt;
        if (durSec < MIN_DRIVE_SEC || durSec > MAX_DRIVE_SEC) {
            return false;
        }
        var sgnF = sgn.toFloat();
        var v = 0.0f;
        for (var i = 0; i < n; i++) {
            v += sgnF * buf[i] * dt;
            _evV[i] = v;
        }
        var nF = n.toFloat();
        var len = 0.0f;
        var peak = 0.0f;
        for (var j = 0; j < n; j++) {
            var vc = _evV[j] - (v * (j + 1).toFloat() / nF);
            if (vc < 0.0f) { vc = 0.0f; }
            _evV[j] = vc;
            len += vc * dt;
            if (vc > peak) { peak = vc; }
        }
        if (len < LEN_HARD_MIN || len > LEN_HARD_MAX || peak < LOBE_MIN_PEAK) {
            return false;
        }

        var lenMin = _gyroEnabled ? LEN_MIN_GYRO : LEN_MIN_NOGYRO;
        var lenMax = _gyroEnabled ? LEN_MAX_GYRO : LEN_MAX_NOGYRO;
        var scale = 1.0f;
        if (len < lenMin) {
            scale = lenMin / len;
        } else if (len > lenMax) {
            scale = lenMax / len;
        }
        if ((peak * scale) > VMAX_HANDLE) {
            scale = VMAX_HANDLE / peak;
        }
        if (scale != 1.0f) {
            for (var k = 0; k < n; k++) {
                _evV[k] = _evV[k] * scale;
            }
            len *= scale;
            peak *= scale;
        }
        _evLen = len;
        return true;
    }

    //! Feeds one validated drive into the virtual flywheel and publishes the stroke.
    private function registerDrive(
        buf as Array<Float>,
        n as Number,
        sgn as Number,
        startS as Number,
        finishS as Number,
        gyroSum as Float,
        gyroN as Number
    ) as Void {
        var rate = _sampleRateHz.toFloat();
        var canResumeSingleStroke = (_model.workoutStarted && _model.hasStartedRowing && _model.strokeCount > 0);
        var minStrokeSamples = ((MIN_STROKE_SEC * rate) + 0.5f).toNumber();
        var maxStrokeSamples = ((MAX_STROKE_SEC * rate) + 0.5f).toNumber();

        var firstOrBroken = false;
        var periodSec = _lastStrokePeriodSec;
        if (_lastCatchSample == 0) {
            firstOrBroken = true;
        } else {
            var dtSamples = startS - _lastCatchSample;
            if (dtSamples < minStrokeSamples) {
                // Too fast (< 1.42s): double-bounce / recovery jolt
                return;
            }
            if (dtSamples > maxStrokeSamples) {
                firstOrBroken = true;
            } else {
                periodSec = dtSamples.toFloat() / rate;
            }
        }

        if (!evaluateDrive(buf, n, sgn)) {
            return;
        }

        var dt = 1.0f / rate;
        var driveSec = n.toFloat() * dt;
        runFlywheel(n, startS, finishS, driveSec, periodSec);

        _lastCatchSample = startS;
        _lastFinishSample = finishS;
        _secondsSinceStroke = 0;

        // Wrist rotation coherence (needs gyro): flicks rotate a lot for a short handle travel
        var flickFactor = 1.0f;
        if (gyroN > 0 && _evLen > 0.0f) {
            var meanGyro = gyroSum / gyroN.toFloat();
            var rotPerM = (meanGyro * driveSec) / _evLen;
            if (rotPerM > ROT_PER_M_START) {
                var excess = (rotPerM - ROT_PER_M_START) / (ROT_PER_M_FULL - ROT_PER_M_START);
                if (excess > 1.0f) { excess = 1.0f; }
                flickFactor = 1.0f - (ROT_MAX_PENALTY * excess);
            }
        }

        var allowFirstStroke = (!_raceLocked) || canResumeSingleStroke;

        if (firstOrBroken) {
            _consecutiveStrokes = 1;
            if (!allowFirstStroke) {
                return;
            }
            // Solo mode (instant feedback) or active race resuming after a pause: publish right away
            if (_smoothedSpm <= 0.0f) {
                _smoothedSpm = 22.0f;
            }
        } else {
            _consecutiveStrokes += 1;
            _lastStrokePeriodSec = periodSec;
            var spm = 60.0f / periodSec;
            if (spm < 14.0f) { spm = 14.0f; }
            if (spm > 45.0f) { spm = 45.0f; }
            if (_smoothedSpm <= 0.0f) {
                _smoothedSpm = spm;
            } else {
                // Fast cadence tracking so sprint accelerations register right away
                var spmAlpha = (spm > _smoothedSpm) ? 0.65f : 0.45f;
                _smoothedSpm = (_smoothedSpm * (1.0f - spmAlpha)) + (spm * spmAlpha);
            }
            // In Race mode, require 2 consecutive rhythmic strokes to start rowing (anti-false-start)
            if (!allowFirstStroke && _consecutiveStrokes < 2) {
                return;
            }
        }

        var watts = applyHeartRateGuard(_stPowerW * flickFactor);
        var wattsN = (watts + 0.5f).toNumber();
        if (wattsN < MIN_WATTS) { wattsN = MIN_WATTS; }
        if (wattsN > MAX_WATTS) { wattsN = MAX_WATTS; }

        if (!_publishEnabled) {
            recordShadow(_stPowerW * flickFactor);
            return;
        }
        _model.updateFromWristEstimation(wattsN, _smoothedSpm, _stForceN, _evLen, _stWorkJ);
        _strokeDetectedThisBatch = true;
    }

    // =========================================================================
    // Virtual Concept2 flywheel
    // =========================================================================

    private function dragK() as Float {
        return getEffectiveDragFactor().toFloat() * 0.000001f;
    }

    //! Free-wheel deceleration: d(omega)/dt = -k.omega^2 / I  =>  omega(t) = w0 / (1 + k.w0.t/I)
    private function coast(omega as Float, sec as Float) as Float {
        if (omega <= 0.0f || sec <= 0.0f) {
            return omega;
        }
        return omega / (1.0f + (dragK() * omega * sec / FLYWHEEL_INERTIA));
    }

    //! Drives the flywheel through the drive profile (_evV), measures dissipated energy,
    //! peak handle force and stroke power (cycle dissipation / cycle duration).
    private function runFlywheel(n as Number, startS as Number, finishS as Number, driveSec as Float, periodSec as Float) as Void {
        var rate = _sampleRateHz.toFloat();
        var dt = 1.0f / rate;
        var k = dragK();
        var inertia = FLYWHEEL_INERTIA;

        // Coast between the previous finish and this catch
        var omega = _omega;
        if (_lastFinishSample > 0 && startS > _lastFinishSample) {
            omega = coast(omega, (startS - _lastFinishSample).toFloat() / rate);
        } else if (_lastFinishSample == 0) {
            omega = 0.0f;
        }

        var dissipated = 0.0f;
        var peakForce = 0.0f;
        for (var i = 0; i < n; i++) {
            var wc = _evV[i] / HANDLE_RADIUS_M;
            if (wc > omega) {
                // Clutch engaged: handle speed drives the flywheel
                var alpha = (wc - omega) / dt;
                var torque = (inertia * alpha) + (k * wc * wc);
                var force = torque / HANDLE_RADIUS_M;
                if (force > peakForce) { peakForce = force; }
                dissipated += k * wc * wc * wc * dt;
                omega = wc;
            } else {
                // Free-wheel: drag only
                var nextOmega = coast(omega, dt);
                dissipated += 0.5f * inertia * ((omega * omega) - (nextOmega * nextOmega));
                omega = nextOmega;
            }
        }
        _omega = omega;

        // Energy the flywheel will dissipate during the following recovery
        var recSec = periodSec - driveSec;
        if (recSec < 0.4f) { recSec = 0.4f; }
        var ke = 0.5f * inertia * omega * omega;
        var denom = 1.0f + (k * omega * recSec / inertia);
        var recDissipated = ke * (1.0f - (1.0f / (denom * denom)));

        var cycleEnergy = dissipated + recDissipated;
        _stWorkJ = cycleEnergy;
        _stForceN = peakForce;
        _stPowerW = cycleEnergy / (driveSec + recSec);
    }

    // =========================================================================
    // Guards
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

    // =========================================================================
    // 1 Hz tick: flywheel coasting
    // =========================================================================

    //! When a stroke is overdue the flywheel is simply free-wheeling: power = k.omega^3 with
    //! omega following the drag law. After IDLE_TIMEOUT_SEC without a stroke rowing is halted.
    public function onOneSecondTick() as Void {
        if (!_isRunning) {
            return;
        }
        _secondsSinceStroke += 1;

        if (_secondsSinceStroke >= IDLE_TIMEOUT_SEC) {
            _consecutiveStrokes = 0;
            _lastCatchSample = 0;
            _lastFinishSample = 0;
            _omega = 0.0f;
            _signConfirmed = false;
            _pendN = 0;
            if (_publishEnabled) {
                _model.onWristIdleTick();
            }
            return;
        }

        var coastStartSec = ((_lastStrokePeriodSec * 1.25f) + 0.99f).toNumber();
        if (coastStartSec < 2) { coastStartSec = 2; }
        if (coastStartSec > 4) { coastStartSec = 4; }

        if (_secondsSinceStroke >= coastStartSec && _omega > 0.0f && _publishEnabled) {
            var w = coast(_omega, _secondsSinceStroke.toFloat());
            var coastW = dragK() * w * w * w;
            if (coastW < 15.0f) {
                _consecutiveStrokes = 0;
                _lastCatchSample = 0;
                _lastFinishSample = 0;
                _omega = 0.0f;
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
    // Shadow mode (wrist vs BLE rower calibration)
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

    //! Bias and mean absolute error (W) of the wrist estimate against the BLE rower, per band.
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

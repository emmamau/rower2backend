import Toybox.Lang;
import Toybox.Math;
import Toybox.Sensor;

//! Estimates rowing cadence (SPM) and power (Watts) from adaptive high-frequency
//! wrist accelerometer (+ gyroscope when supported by Connect IQ SDK / hardware)
//! for players using a non-connected (non-BLE) ergometer.
class WristRowerEstimator {

    // Stroke timing bounds in seconds (sample-rate independent: 12..42.3 SPM, clamped 14..42 SPM)
    private static const MIN_STROKE_SEC      = 1.42f;
    private static const MAX_STROKE_SEC      = 5.00f;
    private static const MIN_PULL_SEC        = 0.14f;  // >= 140ms pull rejects sharp wrist taps & catch jolts
    private static const MAX_PULL_SEC        = 1.80f;  // <= 1.80s pull cap
    private static const PULL_START_THRESH   = 140.0f; // 3D dynamic acceleration (mG)
    private static const PULL_END_THRESH     = 90.0f;  // mG hysteresis
    private static const IDLE_TIMEOUT_SEC    = 6;      // Hard stop timeout after coasting

    // Gravity low-pass time constant (~2.5s so drive impulses are NOT absorbed)
    private static const GRAVITY_TAU_SEC     = 2.5f;

    // Realistic & fair power bounds (Concept2 equivalent: 35W..340W => ~3:30..1:41/500m)
    public static const MIN_WATTS            = 35;
    public static const MAX_WATTS            = 340;

    // Gyroscope anti-cheat threshold (deg/s) for rapid wrist-flick detection
    private static const GYRO_FLICK_THRESH   = 280.0f;

    // Light sustained-effort HR guard (no penalty on short sprints or normal endurance)
    private static const HR_GUARD_START_SEC  = 45;
    private static const HR_GUARD_RAMP_SEC   = 25;
    private static const HR_LOW_THRESH_BPM   = 105;
    private static const HR_SUSTAINED_CAP_W  = 140.0f;

    private var _model as RowerDataModel;
    private var _delegate as BleDelegate?;
    private var _isRunning as Boolean = false;
    private var _sampleRateHz as Number = 25;
    private var _gyroEnabled as Boolean = false;

    // 3-axis gravity baseline & 3D dynamic acceleration filtering
    private var _gravityInitialized as Boolean = false;
    private var _gx as Float = 0.0f;
    private var _gy as Float = 0.0f;
    private var _gz as Float = 1000.0f;
    private var _smoothDyn as Float = 0.0f;

    // Active pull state (impulse + peak + gyro coherence)
    private var _inPull as Boolean = false;
    private var _pullStartSample as Number = 0;
    private var _pullDynSum as Float = 0.0f;
    private var _pullImpulseMgSec as Float = 0.0f;
    private var _pullPeakDyn as Float = 0.0f;
    private var _pullGyroSum as Float = 0.0f;
    private var _pullGyroSamples as Number = 0;
    private var _pullSamples as Number = 0;

    private var _sampleCounter as Number = 0;
    private var _lastStrokeSample as Number = 0;
    private var _lastStrokePeriodSec as Float = 2.4f;
    private var _consecutiveStrokes as Number = 0;
    private var _smoothedSpm as Float = 0.0f;
    private var _smoothedWatts as Float = 0.0f;
    private var _secondsSinceStroke as Number = 0;

    public function initialize(model as RowerDataModel, delegate as BleDelegate?) {
        _model = model;
        _delegate = delegate;
    }

    public function start() as Void {
        if (_isRunning) {
            return;
        }
        resetState();
        _isRunning = true;

        var targetRate = resolveBestSampleRate();
        _sampleRateHz = targetRate;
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
        resetState();
    }

    public function isRunning() as Boolean {
        return _isRunning;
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
        }
    }

    public function resetState() as Void {
        _gravityInitialized = false;
        _gx = 0.0f;
        _gy = 0.0f;
        _gz = 1000.0f;
        _smoothDyn = 0.0f;
        _inPull = false;
        _pullStartSample = 0;
        _pullDynSum = 0.0f;
        _pullImpulseMgSec = 0.0f;
        _pullPeakDyn = 0.0f;
        _pullGyroSum = 0.0f;
        _pullGyroSamples = 0;
        _pullSamples = 0;
        _sampleCounter = 0;
        _lastStrokeSample = 0;
        _lastStrokePeriodSec = 2.4f;
        _consecutiveStrokes = 0;
        _smoothedSpm = 0.0f;
        _smoothedWatts = 0.0f;
        _secondsSinceStroke = 0;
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

    //! Deterministic accelerometer + optional gyroscope processing (25 Hz / 50 Hz)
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

        var dt = 1.0f / _sampleRateHz.toFloat();
        // Slow gravity tracking (~2.5s time constant) so drive impulses are preserved
        var alphaG = dt / GRAVITY_TAU_SEC;
        if (alphaG > 0.05f) { alphaG = 0.05f; }
        if (alphaG < 0.004f) { alphaG = 0.004f; }
        var oneMinusAlphaG = 1.0f - alphaG;

        // Fast dynamic smoothing (~25-35ms effective lag) to capture sharp sprint peaks
        var smoothDecay = Math.pow(0.35f, 25.0f / _sampleRateHz.toFloat()).toFloat();
        var smoothGain = 1.0f - smoothDecay;

        var minPullSamples = ((MIN_PULL_SEC * _sampleRateHz.toFloat()) + 0.5f).toNumber();
        if (minPullSamples < 2) { minPullSamples = 2; }
        var maxPullSamples = ((MAX_PULL_SEC * _sampleRateHz.toFloat()) + 0.5f).toNumber();

        var strokeDetectedThisBatch = false;

        for (var i = 0; i < count; i++) {
            _sampleCounter += 1;
            var fx = x[i].toFloat();
            var fy = y[i].toFloat();
            var fz = z[i].toFloat();

            if (!_gravityInitialized) {
                _gx = fx;
                _gy = fy;
                _gz = fz;
                _gravityInitialized = true;
            } else if (!_inPull) {
                _gx = (_gx * oneMinusAlphaG) + (fx * alphaG);
                _gy = (_gy * oneMinusAlphaG) + (fy * alphaG);
                _gz = (_gz * oneMinusAlphaG) + (fz * alphaG);
            }

            var dx = fx - _gx;
            var dy = fy - _gy;
            var dz = fz - _gz;
            var dyn3d = Math.sqrt((dx * dx) + (dy * dy) + (dz * dz)).toFloat();
            _smoothDyn = (_smoothDyn * smoothDecay) + (dyn3d * smoothGain);

            var gyroMag = 0.0f;
            var sampleHasGyro = false;
            if (hasGyro) {
                var gi = (i * gyroCount) / count;
                if (gi >= gyroCount) { gi = gyroCount - 1; }
                var rgx = (gx as Array<Float>)[gi];
                var rgy = (gy as Array<Float>)[gi];
                var rgz = (gz as Array<Float>)[gi];
                gyroMag = Math.sqrt((rgx * rgx) + (rgy * rgy) + (rgz * rgz)).toFloat();
                sampleHasGyro = true;
            }

            if (!_inPull) {
                if (_smoothDyn > PULL_START_THRESH) {
                    _inPull = true;
                    _pullStartSample = _sampleCounter;
                    _pullDynSum = _smoothDyn;
                    var netDyn0 = dyn3d - PULL_END_THRESH;
                    _pullImpulseMgSec = (netDyn0 > 0.0f) ? (netDyn0 * dt) : 0.0f;
                    _pullPeakDyn = dyn3d;
                    _pullGyroSum = sampleHasGyro ? gyroMag : 0.0f;
                    _pullGyroSamples = sampleHasGyro ? 1 : 0;
                    _pullSamples = 1;
                }
            } else {
                _pullSamples += 1;
                _pullDynSum += _smoothDyn;
                var netDyn = dyn3d - PULL_END_THRESH;
                if (netDyn > 0.0f) {
                    _pullImpulseMgSec += netDyn * dt;
                }
                if (dyn3d > _pullPeakDyn) {
                    _pullPeakDyn = dyn3d;
                }
                if (sampleHasGyro) {
                    _pullGyroSum += gyroMag;
                    _pullGyroSamples += 1;
                }

                if (_smoothDyn < PULL_END_THRESH || _pullSamples >= maxPullSamples) {
                    _inPull = false;
                    if (_pullSamples >= minPullSamples) {
                        var meanDyn = _pullDynSum / _pullSamples.toFloat();
                        var meanGyro = (_pullGyroSamples > 0) ? (_pullGyroSum / _pullGyroSamples.toFloat()) : 0.0f;
                        if (onPullCompleted(_pullStartSample, meanDyn, _pullImpulseMgSec, _pullPeakDyn, meanGyro, _pullGyroSamples > 0)) {
                            strokeDetectedThisBatch = true;
                        }
                    }
                }
            }
        }

        if (strokeDetectedThisBatch && _delegate != null) {
            (_delegate as BleDelegate).onWristStrokeDetected();
        }
    }

    private function onPullCompleted(
        pullStartSample as Number,
        meanDyn as Float,
        impulseMgSec as Float,
        peakDyn as Float,
        meanGyroDegS as Float,
        hasGyroData as Boolean
    ) as Boolean {
        var canResumeSingleStroke = (_model.workoutStarted && _model.hasStartedRowing && _model.strokeCount > 0);
        var minStrokeSamples = ((MIN_STROKE_SEC * _sampleRateHz.toFloat()) + 0.5f).toNumber();
        var maxStrokeSamples = ((MAX_STROKE_SEC * _sampleRateHz.toFloat()) + 0.5f).toNumber();

        if (_lastStrokeSample == 0) {
            _lastStrokeSample = pullStartSample;
            _consecutiveStrokes = 1;
            _secondsSinceStroke = 0;
            if (!canResumeSingleStroke) {
                return false;
            }
            // During active race after at least 1 stroke, resume immediately on 1st detected stroke
            var resumeSpm = (_smoothedSpm > 0.0f) ? _smoothedSpm : 22.0f;
            _smoothedSpm = resumeSpm;
            var watts0 = estimateWatts(resumeSpm, impulseMgSec, peakDyn, meanGyroDegS, hasGyroData);
            _model.updateFromWristEstimation(watts0, resumeSpm);
            return true;
        }

        var dtSamples = pullStartSample - _lastStrokeSample;
        if (dtSamples < minStrokeSamples) {
            // Too fast (< 1.42s): ignore double-bounce/recovery deceleration
            return false;
        }

        if (dtSamples > maxStrokeSamples) {
            // Rhythm broken (> 5.0s): restart 2-stroke confirmation before first stroke,
            // or resume immediately if rowing is already underway
            _lastStrokeSample = pullStartSample;
            _consecutiveStrokes = 1;
            _secondsSinceStroke = 0;
            if (!canResumeSingleStroke) {
                return false;
            }
            var resumeSpm2 = (_smoothedSpm > 0.0f) ? _smoothedSpm : 20.0f;
            _smoothedSpm = resumeSpm2;
            var watts1 = estimateWatts(resumeSpm2, impulseMgSec, peakDyn, meanGyroDegS, hasGyroData);
            _model.updateFromWristEstimation(watts1, resumeSpm2);
            return true;
        }

        _lastStrokeSample = pullStartSample;
        _consecutiveStrokes += 1;
        _secondsSinceStroke = 0;

        var periodSec = dtSamples.toFloat() / _sampleRateHz.toFloat();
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

        // Require 2 consecutive rhythmic strokes to start rowing (anti-false-start)
        if (!canResumeSingleStroke && _consecutiveStrokes < 2) {
            return false;
        }

        var watts = estimateWatts(_smoothedSpm, impulseMgSec, peakDyn, meanGyroDegS, hasGyroData);
        _model.updateFromWristEstimation(watts, _smoothedSpm);
        return true;
    }

    //! Physics-based power model:
    //! Stroke Work (J) is driven by integrated pull impulse + peak acceleration,
    //! multiplied by cadence (SPM/60) for mechanical Watts.
    private function estimateWatts(
        spm as Float,
        impulseMgSec as Float,
        peakDyn as Float,
        meanGyroDegS as Float,
        hasGyroData as Boolean
    ) as Number {
        var impNorm = (impulseMgSec - 60.0f) / 700.0f;
        if (impNorm < 0.0f) { impNorm = 0.0f; }
        if (impNorm > 1.35f) { impNorm = 1.35f; }

        var peakNorm = (peakDyn - 150.0f) / 1650.0f;
        if (peakNorm < 0.0f) { peakNorm = 0.0f; }
        if (peakNorm > 1.35f) { peakNorm = 1.35f; }

        var forceIdx = (0.60f * impNorm) + (0.40f * peakNorm);

        // Mechanical work per stroke (Joules): ~160J light -> ~240J endurance -> ~390-570J hard drive/sprint
        var strokeWorkJ = 140.0f + (forceIdx * 340.0f) + (forceIdx * forceIdx * 70.0f);
        var baseWatts = (strokeWorkJ * spm) / 60.0f;

        // Kinematic coherence anti-cheat when gyroscope is active:
        // Penalizes rapid wrist flicks (> 280 deg/s) that mimic high acceleration without real rowing
        if (hasGyroData && meanGyroDegS > GYRO_FLICK_THRESH) {
            var excessGyro = (meanGyroDegS - GYRO_FLICK_THRESH) / 320.0f;
            if (excessGyro > 1.0f) { excessGyro = 1.0f; }
            baseWatts = baseWatts * (1.0f - (0.45f * excessGyro));
        }

        var modulated = applyHeartRateGuard(baseWatts);

        // Asymmetric EMA: ~80% immediate jump on harder strokes, smoother ~45% descent between strokes
        if (_smoothedWatts <= 0.0f) {
            _smoothedWatts = modulated;
        } else if (modulated > _smoothedWatts) {
            _smoothedWatts = (_smoothedWatts * 0.20f) + (modulated * 0.80f);
        } else {
            _smoothedWatts = (_smoothedWatts * 0.55f) + (modulated * 0.45f);
        }

        var watts = (_smoothedWatts + 0.5f).toNumber();
        if (watts < MIN_WATTS) { watts = MIN_WATTS; }
        if (watts > MAX_WATTS) { watts = MAX_WATTS; }
        return watts;
    }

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

    //! 1Hz tick: starts flywheel coasting decay ~2.5-3s after last stroke and reaches 0W in ~4-5s
    public function onOneSecondTick() as Void {
        if (!_isRunning) {
            return;
        }
        _secondsSinceStroke += 1;

        var coastStartSec = ((_lastStrokePeriodSec * 1.25f) + 0.99f).toNumber();
        if (coastStartSec < 2) { coastStartSec = 2; }
        if (coastStartSec > 4) { coastStartSec = 4; }

        if (_secondsSinceStroke >= IDLE_TIMEOUT_SEC) {
            _consecutiveStrokes = 0;
            _lastStrokeSample = 0;
            _smoothedWatts = 0.0f;
            _model.onWristIdleTick();
            return;
        }

        if (_secondsSinceStroke >= coastStartSec && _smoothedWatts > 0.0f) {
            _smoothedWatts *= 0.50f;
            if (_smoothedWatts < 15.0f) {
                _consecutiveStrokes = 0;
                _lastStrokeSample = 0;
                _smoothedWatts = 0.0f;
                _model.onWristIdleTick();
            } else {
                var coastWatts = (_smoothedWatts + 0.5f).toNumber();
                _model.updateWristCoastingWatts(coastWatts);
            }
        }
    }

    public function getConsecutiveStrokes() as Number {
        return _consecutiveStrokes;
    }
}

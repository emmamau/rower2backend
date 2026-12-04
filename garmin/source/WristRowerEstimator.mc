import Toybox.Lang;
import Toybox.Math;
import Toybox.Sensor;

//! Estimates rowing cadence (SPM) and power (Watts) from 25 Hz wrist accelerometer data
//! for players using a non-connected (non-BLE) ergometer.
class WristRowerEstimator {

    // 25 Hz sampling: 1.28s..5.00s between strokes => 12.0..46.8 SPM (clamped 14..42 SPM)
    private static const MIN_STROKE_SAMPLES = 32;
    private static const MAX_STROKE_SAMPLES = 125;
    private static const MIN_PULL_SAMPLES   = 3;     // >= 120ms pull rejects sharp wrist taps
    private static const MAX_PULL_SAMPLES   = 45;    // <= 1.80s pull cap
    private static const PULL_START_THRESH  = 140.0f; // 3D dynamic acceleration (mG)
    private static const PULL_END_THRESH    = 65.0f;  // mG hysteresis
    private static const IDLE_TIMEOUT_SEC   = 8;

    private var _model as RowerDataModel;
    private var _delegate as BleDelegate?;
    private var _isRunning as Boolean = false;

    // 3-axis gravity baseline & 3D dynamic acceleration filtering
    private var _gravityInitialized as Boolean = false;
    private var _gx as Float = 0.0f;
    private var _gy as Float = 0.0f;
    private var _gz as Float = 1000.0f;
    private var _smoothDyn as Float = 0.0f;
    private var _inPull as Boolean = false;
    private var _pullStartSample as Number = 0;
    private var _pullPeakDyn as Float = 0.0f;
    private var _pullSamples as Number = 0;

    private var _sampleCounter as Number = 0;
    private var _lastStrokeSample as Number = 0;
    private var _consecutiveStrokes as Number = 0;
    private var _smoothedSpm as Float = 0.0f;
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
        try {
            if (Sensor has :registerSensorDataListener) {
                var options = {
                    :period => 1,
                    :accelerometer => {
                        :enabled => true,
                        :sampleRate => 25
                    }
                };
                Sensor.registerSensorDataListener(method(:onSensorData), options);
            }
        } catch (e) {
            // Simulator or device without accelerometer listener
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

    public function resetState() as Void {
        _gravityInitialized = false;
        _gx = 0.0f;
        _gy = 0.0f;
        _gz = 1000.0f;
        _smoothDyn = 0.0f;
        _inPull = false;
        _pullStartSample = 0;
        _pullPeakDyn = 0.0f;
        _pullSamples = 0;
        _sampleCounter = 0;
        _lastStrokeSample = 0;
        _consecutiveStrokes = 0;
        _smoothedSpm = 0.0f;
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
        processAccelSamples(accel.x, accel.y, accel.z);
    }

    //! Deterministic 25 Hz 3D accelerometer processing (also callable directly by unit tests)
    public function processAccelSamples(x as Array<Number>, y as Array<Number>, z as Array<Number>) as Void {
        var count = x.size();
        if (y.size() < count) { count = y.size(); }
        if (z.size() < count) { count = z.size(); }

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
            } else {
                _gx = (_gx * 0.94f) + (fx * 0.06f);
                _gy = (_gy * 0.94f) + (fy * 0.06f);
                _gz = (_gz * 0.94f) + (fz * 0.06f);
            }

            var dx = fx - _gx;
            var dy = fy - _gy;
            var dz = fz - _gz;
            var dyn3d = Math.sqrt((dx * dx) + (dy * dy) + (dz * dz)).toFloat();
            _smoothDyn = (_smoothDyn * 0.50f) + (dyn3d * 0.50f);

            if (!_inPull) {
                if (_smoothDyn > PULL_START_THRESH) {
                    _inPull = true;
                    _pullStartSample = _sampleCounter;
                    _pullPeakDyn = _smoothDyn;
                    _pullSamples = 1;
                }
            } else {
                _pullSamples += 1;
                if (_smoothDyn > _pullPeakDyn) {
                    _pullPeakDyn = _smoothDyn;
                }
                if (_smoothDyn < PULL_END_THRESH || _pullSamples >= MAX_PULL_SAMPLES) {
                    _inPull = false;
                    if (_pullSamples >= MIN_PULL_SAMPLES) {
                        if (onPullCompleted(_pullStartSample, _pullPeakDyn)) {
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

    private function onPullCompleted(pullStartSample as Number, peakDyn as Float) as Boolean {
        var isActiveRace = (_model.workoutStarted && _model.hasStartedRowing);

        if (_lastStrokeSample == 0) {
            _lastStrokeSample = pullStartSample;
            _consecutiveStrokes = 1;
            _secondsSinceStroke = 0;
            if (!isActiveRace) {
                return false;
            }
            // During active race, resume immediately on 1st detected stroke
            var resumeSpm = (_smoothedSpm > 0.0f) ? _smoothedSpm : 22.0f;
            _smoothedSpm = resumeSpm;
            var watts0 = estimateWatts(resumeSpm, peakDyn);
            _model.updateFromWristEstimation(watts0, resumeSpm);
            return true;
        }

        var dtSamples = pullStartSample - _lastStrokeSample;
        if (dtSamples < MIN_STROKE_SAMPLES) {
            // Too fast (< 1.28s): ignore double-bounce/recovery deceleration
            return false;
        }

        if (dtSamples > MAX_STROKE_SAMPLES) {
            // Rhythm broken (> 5.0s): restart 2-stroke confirmation before race start,
            // or resume immediately if race is already active
            _lastStrokeSample = pullStartSample;
            _consecutiveStrokes = 1;
            _secondsSinceStroke = 0;
            if (!isActiveRace) {
                return false;
            }
            var resumeSpm2 = (_smoothedSpm > 0.0f) ? _smoothedSpm : 20.0f;
            _smoothedSpm = resumeSpm2;
            var watts1 = estimateWatts(resumeSpm2, peakDyn);
            _model.updateFromWristEstimation(watts1, resumeSpm2);
            return true;
        }

        _lastStrokeSample = pullStartSample;
        _consecutiveStrokes += 1;
        _secondsSinceStroke = 0;

        var spm = 1500.0f / dtSamples.toFloat();
        if (spm < 14.0f) { spm = 14.0f; }
        if (spm > 42.0f) { spm = 42.0f; }

        if (_smoothedSpm <= 0.0f) {
            _smoothedSpm = spm;
        } else {
            _smoothedSpm = (_smoothedSpm * 0.55f) + (spm * 0.45f);
        }

        // Before race start, require 2 consecutive rhythmic strokes to avoid false starts
        if (!isActiveRace && _consecutiveStrokes < 2) {
            return false;
        }

        var watts = estimateWatts(_smoothedSpm, peakDyn);
        _model.updateFromWristEstimation(watts, _smoothedSpm);
        return true;
    }

    private function estimateWatts(spm as Float, peakDyn as Float) as Number {
        var intensity = (peakDyn - PULL_START_THRESH) / 900.0f;
        if (intensity < 0.0f) { intensity = 0.0f; }
        if (intensity > 1.0f) { intensity = 1.0f; }

        var cadenceNorm = (spm - 14.0f) / 28.0f;
        if (cadenceNorm < 0.0f) { cadenceNorm = 0.0f; }
        if (cadenceNorm > 1.0f) { cadenceNorm = 1.0f; }

        var wattsFloat = 45.0f + (cadenceNorm * 135.0f) + (intensity * 110.0f);
        var watts = (wattsFloat + 0.5f).toNumber();
        if (watts < 40) { watts = 40; }
        if (watts > 290) { watts = 290; }
        return watts;
    }

    public function onOneSecondTick() as Void {
        if (!_isRunning) {
            return;
        }
        _secondsSinceStroke += 1;
        if (_secondsSinceStroke >= IDLE_TIMEOUT_SEC) {
            _consecutiveStrokes = 0;
            _lastStrokeSample = 0;
            _model.onWristIdleTick();
        }
    }

    public function getConsecutiveStrokes() as Number {
        return _consecutiveStrokes;
    }
}

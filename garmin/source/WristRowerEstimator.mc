import Toybox.Lang;
import Toybox.Math;
import Toybox.Sensor;
import Toybox.System;

//! Estimates rowing cadence (SPM), stroke length (ZUPT periodic double
//! integration), and dynamic kinetic power (Watts) from the 3-axis wrist
//! accelerometer at 25 Hz for players using a non-connected ergometer
//! ("Rameur non connecte").
//!
//! Full-cycle ZUPT validation rejects wrist shakes, short arm pumps, and pure
//! wrist rotations before estimating power via the Concept2 cubic ergometer law
//! P = 2.80 * v_boat^3, smoothed with a 3-stroke median + EMA.
//!
//! Strict activation rule:
//!   - Publishes to RowerDataModel ONLY when started in standalone wrist mode
//!     (_publishEnabled == true). Never overwrites a connected BLE/FTMS/SmartRow rower.
class WristRowerEstimator {

    // =========================================================================
    // Calibration & Physics Constants (grouped at top for easy tuning)
    // =========================================================================

    // Sensor & 25 Hz 4-sample FIR moving-average filtering
    private static const TARGET_SAMPLE_RATE_HZ     = 25;
    private static const SMOOTH_WINDOW             = 4;        // 4-sample FIR moving average (160 ms @ 25 Hz)
    private static const GRAVITY_TAU_SEC           = 0.65f;    // Nominal gravity tracking time constant (s)
    private static const GRAVITY_TAU_DRIVE_SEC     = 2.00f;    // Slower gravity tracking during pulls
    private static const GRAVITY_TAU_REORIENT_SEC  = 0.35f;    // Fast gravity tracking on >20 deg wrist turn
    private static const GRAVITY_REORIENT_COS2     = 0.8836f;  // cos^2(~20.0 deg) = 0.94^2 (squared-norm test)
    private static const PULL_AXIS_EMA_ALPHA       = 0.08f;    // O(1) EMA tracking horizontal pull axis
    private static const PULL_AXIS_UPDATE_MIN      = 2.00f;    // Min horizontal accel (m/s^2) to lock/update pull axis cleanly on Drive 1
    private static const MAX_RAW_ACCEL_AXIS_MG     = 4000.0f;  // 4 g per-axis hardware glitch clamp (mG)
    private static const MIN_EFFECTIVE_RATE_HZ     = 20.0f;    // Bounds for System.getTimer() sample-rate calibration
    private static const MAX_EFFECTIVE_RATE_HZ     = 32.0f;
    private static const RATE_CAL_EMA_ALPHA        = 0.05f;    // Slow EMA tracking real hardware sample rate
    private static const MG_TO_MS2                 = 0.00980665f;
    private static const PI_F                      = 3.14159265f;

    // Drive / Recovery segmentation thresholds (m/s^2)
    private static const DRIVE_START_THRESH_MS2    = 1.85f;    // Dynamic accel to enter Drive phase (responsive cold start; ZUPT gates shakes)
    private static const DRIVE_START_STEADY_MS2    = 1.55f;    // Relaxed entry once rhythm locked (>= 3 strokes) for soft pulls
    private static const DRIVE_END_THRESH_MS2      = 1.15f;    // Minimum floor to exit Drive phase
    private static const DRIVE_END_PEAK_FRAC       = 0.38f;    // Adaptive exit: 38% of drive peak accel (handles wrist rotation)
    private static const DRIVE_END_HOLD_SAMPLES    = 2;        // 80 ms @ 25 Hz below exit threshold
    private static const MIN_DRIVE_PEAK_MS2        = 2.75f;    // Minimum peak dynamic accel for a real pull (responsive dead-stop start)
    private static const MIN_DRIVE_PEAK_STEADY_MS2 = 2.30f;    // Relaxed peak floor once rhythm locked (<95 W soft strokes)
    private static const RAW_ACTIVE_THRESH_INIT_MS2   = 1.65f;
    private static const RAW_ACTIVE_THRESH_STEADY_MS2 = 1.40f;
    private static const MIN_DRIVE_IMPULSE_MS      = 0.50f;    // Minimum drive velocity impulse (m/s) for a real stroke
    private static const ACTIVE_MOTION_THRESH_MS2  = 0.95f;    // Motion floor distinguishing slow rowing from immobile wrist

    // Cadence bounds & stroke validation (anti-bounce cooldown supporting sprint cadences up to 44 SPM)
    public static const MIN_STROKE_INTERVAL_MS     = 1350;     // Refractory cooldown between valid strokes (~44.44 SPM max)
    public static const MIN_SPM                    = 10.0f;    // Below 10 SPM -> 0 W (stop / pause)
    public static const MAX_SPM                    = 44.0f;    // Realistic sprint cadence ceiling (60 / 1.35s)
    private static const MIN_CYCLE_SEC             = MIN_STROKE_INTERVAL_MS.toFloat() / 1000.0f; // 1.35 s
    private static const MAX_CYCLE_SEC             = 6.00f;    // 60 / 10 SPM
    private static const MIN_DRIVE_SEC             = 0.26f;    // Reject brief wrist shocks & 2 Hz shakes (<= 0.24 s)
    private static const MAX_DRIVE_SEC             = 1.80f;    // Reject continuous shaking / non-rowing
    private static const MIN_RECOVERY_SEC          = 0.15f;    // Minimum recovery gap between drives
    private static const MAX_DRIVE_RATIO           = 0.78f;    // Max T_lobe / T_cycle
    private static const MIN_PEAK_ASYMMETRY_RATIO  = 1.35f;    // Drive peak accel must exceed recovery mean accel

    // Missed-stroke harmonic recovery window
    private static const HARMONIC_MAX_N            = 3;        // Recover up to 2 consecutive missed strokes (cycle = 2x or 3x period)
    private static const HARMONIC_RATIO_TOL        = 0.30f;    // |cycle/ref - n| tolerance to accept an n-multiple gap
    private static const REF_PERIOD_EMA_ALPHA      = 0.10f;    // Slow long-term reference period (anti period-spiral)
    private static const REF_PERIOD_TOL            = 0.35f;    // Non-harmonic cycles > ref*(1+tol) are outliers (period not updated)
    private static const REF_OUTLIER_RUN_ACCEPT    = 3;        // After 3 consecutive outliers the cadence change is considered real
    public static const MISSED_STROKE_IMPUTE       = true;     // Add missed (harmonic) strokes to the stroke counter
    private static const DEBUG_STROKE_LOG          = false;    // Per-stroke println disabled in release to avoid heap allocations

    // Period smoothing (3-stroke median + EMA) & fast startup convergence + launch boost
    private static const MEDIAN_WINDOW             = 3;
    private static const PERIOD_EMA_STEADY         = 0.38f;    // Responsive steady tracking up to 44 SPM
    private static const PERIOD_EMA_FAST           = 0.58f;
    private static const STEADY_SPM_TOL            = 1.45f;
    private static const STARTUP_STROKES           = 5;        // Fast convergence window on first 5 strokes
    private static const STARTUP_SPM_EMA_ALPHA     = 0.65f;    // Reactive SPM smoothing during strokes 3..5
    public static const STARTUP_LAUNCH_BOOST_S1    = 1.25f;    // +25% launch boost on 1st published stroke (compensates 1-cycle ZUPT lag & inertia)
    private static const STARTUP_LAUNCH_BOOST_S2   = 1.15f;    // +15% launch boost on 2nd published stroke
    private static const STARTUP_LAUNCH_BOOST_S3   = 1.07f;    // +7% launch boost on 3rd published stroke (1.00x steady from stroke 4+)

    // -------------------------------------------------------------------------
    // Dynamic Kinetic Ergometer Power Calibration (edit here to tune)
    // -------------------------------------------------------------------------
    // v_boat = CAL_REF_BOAT_SPEED_MS * (spm / CAL_REF_SPM)^CAL_SPM_EXP
    //                                * clamp(L_p2p / CAL_REF_STROKE_LEN_M)^CAL_STROKE_LEN_EXP
    //                                * clamp(vPull / CAL_REF_VPULL_MS)^CAL_VPULL_EXP
    // P = 2.80 * v_boat^3 * POWER_CALIBRATION_FACTOR * _userPowerGain
    public static const POWER_CALIBRATION_FACTOR   = 0.665f;   // Empirical WaterRower SmartRow alignment factor (8 25Hz sessions, ZUPT L_p2p+vPull)
    private static const CAL_REF_BOAT_SPEED_MS     = 3.815f;   // Reference boat speed at CAL_REF_SPM
    private static const CAL_REF_SPM               = 24.0f;    // Reference endurance cadence (SPM)
    private static const CAL_REF_ACCEL_MS2         = 5.60f;    // Legacy reference drive kinetic intensity (telemetry/compat)
    private static const CAL_SPM_EXP               = 0.550f;   // Boat-speed cadence exponent
    private static const CAL_ACCEL_EXP             = 0.062f;   // Legacy damped kinetic exponent (used by estimateDynamicPower)
    private static const CAL_REF_IMPULSE_MS        = 5.48f;    // Legacy reference horizontal drive impulse (m/s, telemetry/compat)
    private static const CAL_IMPULSE_EXP           = 0.253f;   // Legacy impulse exponent (used by estimateDynamicPowerFromImpulse)
    private static const DRIVE_MEAN_ACCEL_WEIGHT   = 0.166f;   // Weight on (effImpulse / driveSec) in aEff telemetry
    private static const ERG_DRAG_CONST            = 2.80f;    // Concept2 standard P = 2.80 * v^3
    private static const MIN_DRIVE_ACCEL_MS2       = 1.50f;
    private static const MAX_DRIVE_ACCEL_MS2       = 18.00f;

    // Periodic ZUPT stroke-length (L_p2p) & full-cycle anti-shake / anti-twist gate
    private static const ZUPT_BUF_SIZE             = 240;      // 9.6s @ 25 Hz (7.5s @ 32 Hz) cycle ring buffer (~1.4 KB)
    private static const ZUPT_MIN_CYCLE_SAMPLES    = 20;       // Minimum samples in a complete stroke cycle
    public static const ZUPT_MIN_STROKE_LEN_M      = 0.45f;    // Min ZUPT peak-to-peak displacement (rejects wrist flicks/shakes <0.30m)
    public static const ZUPT_MIN_PULL_VEL_MS       = 0.65f;    // Min ZUPT peak pull velocity (rejects low-energy arm pumps)
    private static const ZUPT_LIN_MAG_THRESH_MG    = 30.0f;    // | ||a|| - 1000 mG | threshold for true linear translation
    private static const ZUPT_MAG_BYTE_SCALE       = 5.0f;     // ByteArray quantization step (5 mG/LSB -> 0..1275 mG)
    public static const ZUPT_MIN_LIN_ACCEL_FRAC    = 0.10f;    // >=10% of normal cycle with | ||a||-1g | >= 30 mG
    public static const ZUPT_MIN_LIN_RATIO         = 0.60f;    // sum(| ||a||-1g |) / sum(sqrt(g^2+a_h^2)-g) >= 0.60 (blocks wrist twists)
    private static const ZUPT_LEN_TO_HANDLE_RATIO  = 1.38f;    // Wrist arc L_p2p / SmartRow handle travel ratio (8 real sessions)
    private static const CAL_REF_STROKE_LEN_M      = 1.55f;    // Reference ZUPT L_p2p (m, ~= 1.12m SmartRow handle length)
    private static const CAL_STROKE_LEN_EXP        = 0.355f;   // Boat-speed exponent on ZUPT stroke length L_p2p (P ~ L^1.06)
    private static const STROKE_LEN_RATIO_MIN      = 0.65f;    // Lower clamp on (L_p2p / CAL_REF_STROKE_LEN_M)
    private static const STROKE_LEN_RATIO_MAX      = 1.55f;    // Upper clamp on (L_p2p / CAL_REF_STROKE_LEN_M)
    private static const CAL_REF_VPULL_MS          = 2.20f;    // Reference ZUPT peak pull velocity (m/s)
    private static const CAL_VPULL_EXP             = 0.095f;   // Boat-speed exponent on ZUPT peak pull velocity
    private static const VPULL_RATIO_MIN           = 0.65f;
    private static const VPULL_RATIO_MAX           = 1.70f;
    private static const ZUPT_MEDIAN_WINDOW        = 3;
    private static const ZUPT_EMA_ALPHA            = 0.25f;
    private static const ZUPT_STARTUP_EMA_ALPHA    = 0.50f;
    private static const MAX_ZUPT_LEN_STEP_M       = 0.18f;
    private static const MAX_ZUPT_VPULL_STEP_MS    = 0.45f;

    // Absolute drive impulse (m/s) 3-stroke median + EMA + step cap
    private static const IMPULSE_MEDIAN_WINDOW     = 3;
    private static const IMPULSE_EMA_ALPHA         = 0.25f;
    private static const IMPULSE_STARTUP_EMA_ALPHA = 0.55f;
    private static const MAX_IMPULSE_STEP_MS       = 0.55f;
    private static const IMPULSE_RATIO_MIN         = 0.75f;    // Guard against truncated-drive impulse collapses (< 4.14 m/s)
    private static const IMPULSE_RATIO_MAX         = 1.50f;

    // Drive intensity (a_eff) median + smoothing (retained for FIT calibration telemetry)
    private static const AEFF_MEDIAN_WINDOW        = 3;        // 3-stroke median filter rejecting isolated accel spikes
    private static const AEFF_EMA_ALPHA            = 0.20f;    // Steady EMA for drive intensity (damps wrist-tilt humps)
    private static const AEFF_STARTUP_EMA_ALPHA    = 0.55f;    // Faster tracking during first 5 strokes
    private static const MAX_AEFF_STEP_MS2         = 0.60f;    // Max +/-0.60 m/s^2 jump per stroke
    private static const AEFF_SESSION_BASE_ALPHA   = 0.0381f;  // Legacy telemetry baseline EMA
    private static const AEFF_SESSION_BASE_MIN     = 2.00f;    // Floor preventing division instability

    // Handle length (cm -> m) physiological bounds & ZUPT EMA stabilization (55..125 cm)
    public static const MIN_HANDLE_LENGTH_M        = 0.55f;    // Covers short/arm-only strokes (~60 cm)
    public static const MAX_HANDLE_LENGTH_M        = 1.25f;    // Physiological upper bound (125 cm)
    private static const HANDLE_LEN_EMA_ALPHA      = 0.10f;    // Slow EMA when cadence is steady (anti-drift)
    private static const HANDLE_LEN_EMA_FAST_ALPHA = 0.20f;    // More responsive EMA when cadence changes
    private static const MAX_HANDLE_LEN_STEP_M     = 0.03f;    // Max +/-3 cm change per stroke

    // Force-curve form factor & peak force calibration (SmartRow empirical curve ~0.614)
    public static const FORCE_FORM_FACTOR          = 0.611f;   // Work = 0.613 * PeakForce * HandleLength_m
    private static const FORCE_CALIBRATION_GAIN    = 1.00f;

    public static const MIN_WATTS                  = 0;
    public static const MAX_WATTS                  = 250;      // Realistic sprint ceiling (200-250 W max)
    private static const WATTS_EMA_ALPHA           = 0.50f;    // 3-stroke EMA smoothing: alpha = 2 / (3 + 1)
    private static const STARTUP_WATTS_EMA_ALPHA   = 0.75f;    // Reactive startup smoothing (strokes 3..5)
    private static const MAX_WATTS_STEP_DELTA      = 25.0f;    // Max +/-25 W variation between consecutive strokes
    private static const WATTS_DROP_REJECT_RATIO   = 0.70f;    // Isolated single-stroke drop > 30% is damped
    private static const WATTS_DROP_CLAMP_RATIO    = 0.90f;    // Fallback ratio for a single isolated drop
    private static const WATTS_DROP_MIN_REF        = 40.0f;    // Only guard above 40 W steady rowing

    // Inertia coasting & idle timeout (fast 3s immobile coast, 5s+ grace while wrist still moves)
    private static const IMMOBILE_COAST_START_SEC  = 3;        // Start decelerating at 3s when wrist is immobile
    private static const IMMOBILE_IDLE_TIMEOUT_SEC = 5;        // Halt to 0 W at 5s when wrist is immobile
    private static const ACTIVE_IDLE_TIMEOUT_SEC   = 9;        // Extended grace when wrist is still moving slowly
    private static const COAST_GRACE_TICKS_ACTIVE  = 2;        // Extra 2s hold while wrist moves to avoid 1-tick cliffs
    private static const COAST_DRAG_COEFF          = 0.08f;    // Gentle decay (1st tick -14%)
    private static const SENSOR_STALL_RESTART_SEC  = 4;        // Auto re-arm 25 Hz listener if firmware stalls callbacks

    // Shadow BLE auto-calibration constants
    private static const SHADOW_AUTOCAL_MIN_STROKES = 30;
    private static const SHADOW_AUTOCAL_EMA_ALPHA   = 0.30f;
    private static const SHADOW_AUTOCAL_MIN_REF_W   = 50;
    private static const SHADOW_AUTOCAL_MAX_REF_W   = 250;

    // =========================================================================
    // Instance State (pre-allocated primitives & fixed buffers)
    // =========================================================================

    private var _model as RowerDataModel;
    private var _delegate as BleDelegate?;
    private var _isRunning as Boolean = false;
    private var _publishEnabled as Boolean = true;
    private var _sampleRateHz as Number = TARGET_SAMPLE_RATE_HZ;
    private var _effectiveRateHz as Float = TARGET_SAMPLE_RATE_HZ.toFloat();
    private var _lastBatchTimerMs as Number = 0;
    private var _raceLocked as Boolean = false;

    // Gravity low-pass filter state (mG)
    private var _gravityInitialized as Boolean = false;
    private var _gx as Float = 0.0f;
    private var _gy as Float = 0.0f;
    private var _gz as Float = 1000.0f;

    // Adaptive horizontal pull-axis unit vector (O(1))
    private var _ux as Float = 0.0f;
    private var _uy as Float = 0.0f;
    private var _uz as Float = 0.0f;
    private var _pullAxisInit as Boolean = false;
    private var _prevNegBraking as Boolean = false;

    // Pre-allocated 4-sample FIR moving-average ring buffer for dynamic acceleration norm (m/s^2)
    private var _smoothBuf as Array<Float>;
    private var _smoothIdx as Number = 0;
    private var _smoothCount as Number = 0;
    private var _smoothSum as Float = 0.0f;

    // Pre-allocated 3-stroke period median circular buffer
    private var _periodBuf as Array<Float>;
    private var _periodIdx as Number = 0;
    private var _periodCount as Number = 0;

    // Pre-allocated 3-stroke drive intensity (aEff) median circular buffer
    private var _aEffBuf as Array<Float>;
    private var _aEffIdx as Number = 0;
    private var _aEffCount as Number = 0;

    // Pre-allocated 3-stroke drive impulse (m/s) median circular buffer
    private var _impBuf as Array<Float>;
    private var _impIdx as Number = 0;
    private var _impCount as Number = 0;

    // Pre-allocated ZUPT full-cycle ring buffers (signed horizontal accel + quantized linear-accel norms)
    private var _cycleProjBuf as Array<Float>;
    private var _cycleMagErrBuf as ByteArray;
    private var _cycleExpErrBuf as ByteArray;
    private var _cycleWriteIdx as Number = 0;
    private var _cycleTotalSamples as Number = 0;
    private var _prevDriveStartSample as Number = 0;

    // Pre-allocated 3-stroke ZUPT stroke-length (m) and peak pull velocity (m/s) median buffers
    private var _zuptLenBuf as Array<Float>;
    private var _zuptLenIdx as Number = 0;
    private var _zuptLenCount as Number = 0;
    private var _zuptVPullBuf as Array<Float>;
    private var _zuptVPullIdx as Number = 0;
    private var _zuptVPullCount as Number = 0;

    // Segmentation state (Drive vs Recovery + sub-sample energy centroid)
    private var _inDrive as Boolean = false;
    private var _driveSamples as Number = 0;
    private var _rawActiveDriveSamples as Number = 0;
    private var _driveStartSample as Number = 0;
    private var _driveImpulse as Float = 0.0f;
    private var _drivePeakMs2 as Float = 0.0f;
    private var _driveWeightedSampleSum as Float = 0.0f;
    private var _driveWeightSum as Float = 0.0f;
    private var _belowEndCount as Number = 0;
    private var _belowEndImpulse as Float = 0.0f;

    private var _recoverySamples as Number = 0;
    private var _recoveryAccelSum as Float = 0.0f;
    private var _hasCompletedFirstDrive as Boolean = false;

    // Stroke timing & smoothing
    private var _sampleCounter as Number = 0;
    private var _lastDriveCenterSample as Float = 0.0f;
    private var _lastStrokePeriodSec as Float = 2.4f;
    private var _refPeriodSec as Float = 0.0f;
    private var _outlierRun as Number = 0;
    private var _rejectCount as Number = 0;
    private var _consecutiveStrokes as Number = 0;
    private var _smoothedSpm as Float = 0.0f;
    private var _smoothedWatts as Float = 0.0f;
    private var _smoothedAEff as Float = 0.0f;
    private var _smoothedImpulseMs as Float = 0.0f;
    private var _smoothedZuptLenM as Float = 0.0f;
    private var _smoothedZuptVPullMs as Float = 0.0f;
    private var _aEffSessionBase as Float = 0.0f;
    private var _smoothedLenM as Float = 0.0f;
    private var _userPowerGain as Float = 1.0f;
    private var _lastSpmGap as Float = 0.0f;
    private var _singleDropPending as Boolean = false;
    private var _publishedWatts as Number = 0;
    private var _publishedSpm as Float = 0.0f;
    private var _secondsSinceStroke as Number = 0;
    private var _secondsWithoutSensorBatch as Number = 0;
    private var _activeMotionBudgetSec as Number = 0;
    private var _strokeDetectedThisBatch as Boolean = false;

    // Last validated stroke telemetry (pre-allocated primitives for optional FIT calibration trace)
    private var _lastRawAEff as Float = 0.0f;
    private var _lastDrivePeakMs2 as Float = 0.0f;
    private var _lastDriveImpulseMs as Float = 0.0f;
    private var _lastZuptLenM as Float = 0.0f;
    private var _lastZuptVPullMs as Float = 0.0f;
    private var _lastZuptLinRatio as Float = 0.0f;
    private var _lastDriveMs as Number = 0;
    private var _lastTiltDeg as Float = 0.0f;

    // Shadow mode statistics (BLE rower connected): 3 power bands (<100, 100-200, >200 W) + auto-cal accumulators
    private var _shadowN as Array<Number> = [0, 0, 0] as Array<Number>;
    private var _shadowDiff as Array<Float> = [0.0f, 0.0f, 0.0f] as Array<Float>;
    private var _shadowAbs as Array<Float> = [0.0f, 0.0f, 0.0f] as Array<Float>;
    private var _shadowTotalN as Number = 0;
    private var _shadowRefSum as Float = 0.0f;
    private var _shadowBaseEstSum as Float = 0.0f;

    public function initialize(model as RowerDataModel, delegate as BleDelegate?) {
        _model = model;
        _delegate = delegate;
        _userPowerGain = UserManager.getWristUserPowerGain();
        _smoothBuf = new [SMOOTH_WINDOW] as Array<Float>;
        for (var s = 0; s < SMOOTH_WINDOW; s++) {
            _smoothBuf[s] = 0.0f;
        }
        _periodBuf = new [MEDIAN_WINDOW] as Array<Float>;
        for (var i = 0; i < MEDIAN_WINDOW; i++) {
            _periodBuf[i] = 0.0f;
        }
        _aEffBuf = new [AEFF_MEDIAN_WINDOW] as Array<Float>;
        for (var k = 0; k < AEFF_MEDIAN_WINDOW; k++) {
            _aEffBuf[k] = 0.0f;
        }
        _impBuf = new [IMPULSE_MEDIAN_WINDOW] as Array<Float>;
        for (var m = 0; m < IMPULSE_MEDIAN_WINDOW; m++) {
            _impBuf[m] = 0.0f;
        }
        _cycleProjBuf = new [ZUPT_BUF_SIZE] as Array<Float>;
        _cycleMagErrBuf = new [ZUPT_BUF_SIZE]b;
        _cycleExpErrBuf = new [ZUPT_BUF_SIZE]b;
        for (var c = 0; c < ZUPT_BUF_SIZE; c++) {
            _cycleProjBuf[c] = 0.0f;
            _cycleMagErrBuf[c] = 0;
            _cycleExpErrBuf[c] = 0;
        }
        _zuptLenBuf = new [ZUPT_MEDIAN_WINDOW] as Array<Float>;
        _zuptVPullBuf = new [ZUPT_MEDIAN_WINDOW] as Array<Float>;
        for (var z = 0; z < ZUPT_MEDIAN_WINDOW; z++) {
            _zuptLenBuf[z] = 0.0f;
            _zuptVPullBuf[z] = 0.0f;
        }
    }

    // =========================================================================
    // Dynamic Kinetic Ergometer Power Model (isolated for easy calibration)
    // =========================================================================

    //! Computes lobe-invariant drive kinetic intensity (m/s^2) combining
    //! mean drive acceleration (effImpulse / driveSec) and peak dynamic acceleration.
    //! Invariant whether the drive segments as a single catch lobe or merged catch+finish.
    public static function computeDriveIntensityMs2(
        drivePeakMs2 as Float,
        effImpulse as Float,
        driveSec as Float
    ) as Float {
        if (drivePeakMs2 <= 0.0f || effImpulse <= 0.0f || driveSec <= 0.0f) {
            return 0.0f;
        }
        var meanAccel = effImpulse / driveSec;
        var aEff = (DRIVE_MEAN_ACCEL_WEIGHT * meanAccel) + ((1.0f - DRIVE_MEAN_ACCEL_WEIGHT) * drivePeakMs2);
        if (aEff < MIN_DRIVE_ACCEL_MS2) { aEff = MIN_DRIVE_ACCEL_MS2; }
        if (aEff > MAX_DRIVE_ACCEL_MS2) { aEff = MAX_DRIVE_ACCEL_MS2; }
        return aEff;
    }

    //! Estimates rowing power (Watts) from both cadence (SPM) and drive kinetic
    //! intensity (peak accel, impulse, duration) using the cubic ergometer law
    //! scaled by POWER_CALIBRATION_FACTOR.
    //! - Below MIN_SPM (10 SPM): 0 W
    //! - Capped at MAX_WATTS (250 W)
    public static function estimateDynamicPower(
        spm as Float,
        drivePeakMs2 as Float,
        effImpulse as Float,
        driveSec as Float
    ) as Float {
        if (spm < MIN_SPM) {
            return 0.0f;
        }
        var aEff = computeDriveIntensityMs2(drivePeakMs2, effImpulse, driveSec);
        return estimateDynamicPowerFromIntensity(spm, aEff);
    }

    //! Estimates rowing power (Watts) directly from cadence (SPM) and pre-smoothed drive intensity (aEff).
    public static function estimateDynamicPowerFromIntensity(
        spm as Float,
        aEff as Float
    ) as Float {
        if (spm < MIN_SPM || aEff <= 0.0f) {
            return 0.0f;
        }
        var effSpm = spm;
        if (effSpm > MAX_SPM) { effSpm = MAX_SPM; }

        var spmFactor = Math.pow(effSpm / CAL_REF_SPM, CAL_SPM_EXP).toFloat();
        var driveFactor = Math.pow(aEff / CAL_REF_ACCEL_MS2, CAL_ACCEL_EXP).toFloat();
        var vBoat = CAL_REF_BOAT_SPEED_MS * spmFactor * driveFactor;
        var watts = ERG_DRAG_CONST * vBoat * vBoat * vBoat * POWER_CALIBRATION_FACTOR;

        if (watts < 0.0f) { watts = 0.0f; }
        var maxW = MAX_WATTS.toFloat();
        if (watts > maxW) { watts = maxW; }
        return watts;
    }

    //! Estimates rowing power (Watts) directly from cadence (SPM) and absolute smoothed drive impulse (m/s).
    //! Retained for backward compatibility with existing calibration tests.
    public static function estimateDynamicPowerFromImpulse(
        spm as Float,
        impulseMs as Float
    ) as Float {
        if (spm < MIN_SPM || impulseMs <= 0.0f) {
            return 0.0f;
        }
        var effSpm = (spm > MAX_SPM) ? MAX_SPM : spm;
        var impRatio = impulseMs / CAL_REF_IMPULSE_MS;
        if (impRatio < IMPULSE_RATIO_MIN) { impRatio = IMPULSE_RATIO_MIN; }
        if (impRatio > IMPULSE_RATIO_MAX) { impRatio = IMPULSE_RATIO_MAX; }

        var spmFactor = Math.pow(effSpm / CAL_REF_SPM, CAL_SPM_EXP).toFloat();
        var impFactor = Math.pow(impRatio, CAL_IMPULSE_EXP).toFloat();
        var vBoat = CAL_REF_BOAT_SPEED_MS * spmFactor * impFactor;
        var watts = ERG_DRAG_CONST * vBoat * vBoat * vBoat * POWER_CALIBRATION_FACTOR;

        if (watts < 0.0f) { watts = 0.0f; }
        var maxW = MAX_WATTS.toFloat();
        if (watts > maxW) { watts = maxW; }
        return watts;
    }

    //! Estimates rowing power (Watts) from cadence (SPM), ZUPT cycle stroke length
    //! L_p2p (m), and ZUPT peak forward velocity vPull (m/s) via the Concept2 cubic law.
    //! Rejects sub-threshold stroke lengths / pull velocities with 0 W.
    public static function estimateDynamicPowerFromZupt(
        spm as Float,
        zuptLenM as Float,
        zuptVPullMs as Float
    ) as Float {
        if (spm < MIN_SPM || zuptLenM < ZUPT_MIN_STROKE_LEN_M || zuptVPullMs < ZUPT_MIN_PULL_VEL_MS) {
            return 0.0f;
        }
        var effSpm = (spm > MAX_SPM) ? MAX_SPM : spm;
        var lenRatio = zuptLenM / CAL_REF_STROKE_LEN_M;
        if (lenRatio < STROKE_LEN_RATIO_MIN) { lenRatio = STROKE_LEN_RATIO_MIN; }
        if (lenRatio > STROKE_LEN_RATIO_MAX) { lenRatio = STROKE_LEN_RATIO_MAX; }

        var vpRatio = zuptVPullMs / CAL_REF_VPULL_MS;
        if (vpRatio < VPULL_RATIO_MIN) { vpRatio = VPULL_RATIO_MIN; }
        if (vpRatio > VPULL_RATIO_MAX) { vpRatio = VPULL_RATIO_MAX; }

        var spmFactor = Math.pow(effSpm / CAL_REF_SPM, CAL_SPM_EXP).toFloat();
        var lenFactor = Math.pow(lenRatio, CAL_STROKE_LEN_EXP).toFloat();
        var vpFactor = Math.pow(vpRatio, CAL_VPULL_EXP).toFloat();
        var vBoat = CAL_REF_BOAT_SPEED_MS * spmFactor * lenFactor * vpFactor;
        var watts = ERG_DRAG_CONST * vBoat * vBoat * vBoat * POWER_CALIBRATION_FACTOR;

        if (watts < 0.0f) { watts = 0.0f; }
        var maxW = MAX_WATTS.toFloat();
        if (watts > maxW) { watts = maxW; }
        return watts;
    }

    // =========================================================================
    // Lifecycle & Sensor Registration (25 Hz Accelerometer)
    // =========================================================================

    public function start() as Void {
        startInternal(true);
    }

    //! Cleanly unregisters any existing listener, resets all estimator state, and re-arms 25 Hz accelerometer.
    public function restart() as Void {
        if (_isRunning) {
            stop();
        }
        startInternal(true);
    }

    //! Ensures standalone wrist estimation is running (upgrades from shadow mode if needed).
    public function ensureStarted() as Void {
        if (_isRunning && _publishEnabled) {
            return;
        }
        if (_isRunning) {
            stop();
        }
        startInternal(true);
    }

    //! Shadow mode: runs in parallel with a BLE rower, never publishes to the model.
    public function startShadow() as Void {
        startInternal(false);
    }

    private function startInternal(publish as Boolean) as Void {
        if (_isRunning) {
            return;
        }
        _publishEnabled = publish;
        resetState();
        _userPowerGain = UserManager.getWristUserPowerGain();
        resetShadowStats();
        _sampleRateHz = TARGET_SAMPLE_RATE_HZ;
        _effectiveRateHz = TARGET_SAMPLE_RATE_HZ.toFloat();
        _lastBatchTimerMs = 0;
        _secondsWithoutSensorBatch = 0;
        _isRunning = true;

        registerAccelListener();
    }

    private function registerAccelListener() as Void {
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
            persistShadowAutoCalibration();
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

    public function getEffectiveSampleRateHz() as Float {
        return _effectiveRateHz;
    }

    public function isGyroEnabled() as Boolean {
        return false;
    }

    //! Allows deterministic unit tests at 25 Hz or 50 Hz
    public function setSampleRateHz(hz as Number) as Void {
        if (hz >= 10 && hz <= 100) {
            _sampleRateHz = hz;
            _effectiveRateHz = hz.toFloat();
        }
    }

    //! In race mode, requires a full verified stroke cycle before triggering active rowing (anti-false-start).
    public function setRaceLocked(locked as Boolean) as Void {
        _raceLocked = locked;
    }

    public function isRaceLocked() as Boolean {
        return _raceLocked;
    }

    public function resetState() as Void {
        _gravityInitialized = false;
        _gx = 0.0f;
        _gy = 0.0f;
        _gz = 1000.0f;
        _ux = 0.0f;
        _uy = 0.0f;
        _uz = 0.0f;
        _pullAxisInit = false;
        _prevNegBraking = false;

        for (var s = 0; s < SMOOTH_WINDOW; s++) {
            _smoothBuf[s] = 0.0f;
        }
        _smoothIdx = 0;
        _smoothCount = 0;
        _smoothSum = 0.0f;

        for (var i = 0; i < MEDIAN_WINDOW; i++) {
            _periodBuf[i] = 0.0f;
        }
        _periodIdx = 0;
        _periodCount = 0;

        for (var k = 0; k < AEFF_MEDIAN_WINDOW; k++) {
            _aEffBuf[k] = 0.0f;
        }
        _aEffIdx = 0;
        _aEffCount = 0;

        for (var m = 0; m < IMPULSE_MEDIAN_WINDOW; m++) {
            _impBuf[m] = 0.0f;
        }
        _impIdx = 0;
        _impCount = 0;

        for (var c = 0; c < ZUPT_BUF_SIZE; c++) {
            _cycleProjBuf[c] = 0.0f;
            _cycleMagErrBuf[c] = 0;
            _cycleExpErrBuf[c] = 0;
        }
        _cycleWriteIdx = 0;
        _cycleTotalSamples = 0;
        _prevDriveStartSample = 0;

        for (var z = 0; z < ZUPT_MEDIAN_WINDOW; z++) {
            _zuptLenBuf[z] = 0.0f;
            _zuptVPullBuf[z] = 0.0f;
        }
        _zuptLenIdx = 0;
        _zuptLenCount = 0;
        _zuptVPullIdx = 0;
        _zuptVPullCount = 0;

        _inDrive = false;
        _driveSamples = 0;
        _rawActiveDriveSamples = 0;
        _driveStartSample = 0;
        _driveImpulse = 0.0f;
        _drivePeakMs2 = 0.0f;
        _driveWeightedSampleSum = 0.0f;
        _driveWeightSum = 0.0f;
        _belowEndCount = 0;
        _belowEndImpulse = 0.0f;

        _recoverySamples = 0;
        _recoveryAccelSum = 0.0f;
        _hasCompletedFirstDrive = false;

        _sampleCounter = 0;
        _lastDriveCenterSample = 0.0f;
        _lastStrokePeriodSec = 2.4f;
        _refPeriodSec = 0.0f;
        _outlierRun = 0;
        _rejectCount = 0;
        _consecutiveStrokes = 0;
        _smoothedSpm = 0.0f;
        _smoothedWatts = 0.0f;
        _smoothedAEff = 0.0f;
        _smoothedImpulseMs = 0.0f;
        _smoothedZuptLenM = 0.0f;
        _smoothedZuptVPullMs = 0.0f;
        _aEffSessionBase = 0.0f;
        _smoothedLenM = 0.0f;
        _lastSpmGap = 0.0f;
        _singleDropPending = false;
        _publishedWatts = 0;
        _publishedSpm = 0.0f;
        _secondsSinceStroke = 0;
        _secondsWithoutSensorBatch = 0;
        _activeMotionBudgetSec = 0;
        _strokeDetectedThisBatch = false;
        _lastBatchTimerMs = 0;
        _lastRawAEff = 0.0f;
        _lastDrivePeakMs2 = 0.0f;
        _lastDriveImpulseMs = 0.0f;
        _lastZuptLenM = 0.0f;
        _lastZuptVPullMs = 0.0f;
        _lastZuptLinRatio = 0.0f;
        _lastDriveMs = 0;
        _lastTiltDeg = 0.0f;
    }

    private function clearRhythmState() as Void {
        _ux = 0.0f;
        _uy = 0.0f;
        _uz = 0.0f;
        _pullAxisInit = false;
        _prevNegBraking = false;
        _consecutiveStrokes = 0;
        _refPeriodSec = 0.0f;
        _outlierRun = 0;
        _lastDriveCenterSample = 0.0f;
        _prevDriveStartSample = 0;
        _hasCompletedFirstDrive = false;
        _smoothedSpm = 0.0f;
        _smoothedWatts = 0.0f;
        _smoothedAEff = 0.0f;
        _smoothedImpulseMs = 0.0f;
        _smoothedZuptLenM = 0.0f;
        _smoothedZuptVPullMs = 0.0f;
        _aEffSessionBase = 0.0f;
        _smoothedLenM = 0.0f;
        _lastSpmGap = 0.0f;
        _singleDropPending = false;
        _publishedWatts = 0;
        _publishedSpm = 0.0f;
        _periodIdx = 0;
        _periodCount = 0;
        _aEffIdx = 0;
        _aEffCount = 0;
        _impIdx = 0;
        _impCount = 0;
        _zuptLenIdx = 0;
        _zuptLenCount = 0;
        _zuptVPullIdx = 0;
        _zuptVPullCount = 0;
        _lastRawAEff = 0.0f;
        _lastDrivePeakMs2 = 0.0f;
        _lastDriveImpulseMs = 0.0f;
        _lastZuptLenM = 0.0f;
        _lastZuptVPullMs = 0.0f;
        _lastZuptLinRatio = 0.0f;
        _lastDriveMs = 0;
        _lastTiltDeg = 0.0f;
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
        _secondsWithoutSensorBatch = 0;
        // Calibrate effective hardware sample rate using wall-clock timer (fixes -2.5% SPM drift)
        var nowMs = System.getTimer();
        if (_lastBatchTimerMs > 0) {
            var elapsedMs = nowMs - _lastBatchTimerMs;
            if (elapsedMs >= 500 && elapsedMs <= 2500) {
                var batchCount = accel.x.size();
                if (accel.y.size() < batchCount) { batchCount = accel.y.size(); }
                if (accel.z.size() < batchCount) { batchCount = accel.z.size(); }
                if (batchCount > 0) {
                    var batchRate = (batchCount.toFloat() * 1000.0f) / elapsedMs.toFloat();
                    if (batchRate >= MIN_EFFECTIVE_RATE_HZ && batchRate <= MAX_EFFECTIVE_RATE_HZ) {
                        _effectiveRateHz += (batchRate - _effectiveRateHz) * RATE_CAL_EMA_ALPHA;
                    }
                }
            }
        }
        _lastBatchTimerMs = nowMs;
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

        var rate = _effectiveRateHz;
        var dt = 1.0f / rate;

        var maxDriveSamples = ((MAX_DRIVE_SEC * rate) + 0.5f).toNumber();
        var endHoldSamples = (((DRIVE_END_HOLD_SAMPLES.toFloat() * rate) / TARGET_SAMPLE_RATE_HZ.toFloat()) + 0.5f).toNumber();
        if (endHoldSamples < 2) { endHoldSamples = 2; }

        _strokeDetectedThisBatch = false;
        var motionSamplesInBatch = 0;

        for (var i = 0; i < count; i++) {
            _sampleCounter += 1;
            var fx = x[i].toFloat();
            var fy = y[i].toFloat();
            var fz = z[i].toFloat();
            var isRawSpike = (fx > MAX_RAW_ACCEL_AXIS_MG || fx < -MAX_RAW_ACCEL_AXIS_MG
                || fy > MAX_RAW_ACCEL_AXIS_MG || fy < -MAX_RAW_ACCEL_AXIS_MG
                || fz > MAX_RAW_ACCEL_AXIS_MG || fz < -MAX_RAW_ACCEL_AXIS_MG);
            if (fx > MAX_RAW_ACCEL_AXIS_MG) { fx = MAX_RAW_ACCEL_AXIS_MG; }
            else if (fx < -MAX_RAW_ACCEL_AXIS_MG) { fx = -MAX_RAW_ACCEL_AXIS_MG; }
            if (fy > MAX_RAW_ACCEL_AXIS_MG) { fy = MAX_RAW_ACCEL_AXIS_MG; }
            else if (fy < -MAX_RAW_ACCEL_AXIS_MG) { fy = -MAX_RAW_ACCEL_AXIS_MG; }
            if (fz > MAX_RAW_ACCEL_AXIS_MG) { fz = MAX_RAW_ACCEL_AXIS_MG; }
            else if (fz < -MAX_RAW_ACCEL_AXIS_MG) { fz = -MAX_RAW_ACCEL_AXIS_MG; }

            // 1. Adaptive 3D gravity vector tracking (mG); skip corrupted >4g spikes
            var rawMag2 = (fx * fx) + (fy * fy) + (fz * fz);
            var rawMagMg = Math.sqrt(rawMag2).toFloat();
            var magErrMg = absFloat(rawMagMg - 1000.0f);
            if (!_gravityInitialized) {
                _gx = fx;
                _gy = fy;
                _gz = fz;
                _gravityInitialized = true;
            } else if (!isRawSpike) {
                var tauG = GRAVITY_TAU_SEC;
                if (_inDrive || _prevNegBraking || magErrMg > 180.0f) {
                    tauG = GRAVITY_TAU_DRIVE_SEC;
                } else if (magErrMg <= 140.0f && rawMag2 > 40000.0f) {
                    var gNorm2Check = (_gx * _gx) + (_gy * _gy) + (_gz * _gz);
                    if (gNorm2Check > 40000.0f) {
                        var dotG = (fx * _gx) + (fy * _gy) + (fz * _gz);
                        if (dotG <= 0.0f || (dotG * dotG) < (GRAVITY_REORIENT_COS2 * rawMag2 * gNorm2Check)) {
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

            // Dynamic acceleration projected onto horizontal plane perpendicular to gravity (m/s^2)
            var dx = (fx - _gx) * MG_TO_MS2;
            var dy = (fy - _gy) * MG_TO_MS2;
            var dz = (fz - _gz) * MG_TO_MS2;
            var gNorm2 = (_gx * _gx) + (_gy * _gy) + (_gz * _gz);
            var gxU = 0.0f;
            var gyU = 0.0f;
            var gzU = 0.0f;
            var hasGUnit = false;
            var hx = dx;
            var hy = dy;
            var hz = dz;
            if (gNorm2 > 40000.0f) {
                var invG = 1.0f / Math.sqrt(gNorm2).toFloat();
                gxU = _gx * invG;
                gyU = _gy * invG;
                gzU = _gz * invG;
                hasGUnit = true;
                var aDotG = (dx * gxU) + (dy * gyU) + (dz * gzU);
                hx = dx - (aDotG * gxU);
                hy = dy - (aDotG * gyU);
                hz = dz - (aDotG * gzU);
            }
            var hNorm = Math.sqrt((hx * hx) + (hy * hy) + (hz * hz)).toFloat();
            var proj = 0.0f;

            // O(1) adaptive signed horizontal pull-axis tracking
            if (!_pullAxisInit) {
                if (!isRawSpike && hNorm >= PULL_AXIS_UPDATE_MIN) {
                    _ux = hx / hNorm;
                    _uy = hy / hNorm;
                    _uz = hz / hNorm;
                    _pullAxisInit = true;
                    proj = hNorm;
                }
            } else {
                proj = (hx * _ux) + (hy * _uy) + (hz * _uz);
                if (!isRawSpike && hNorm >= PULL_AXIS_UPDATE_MIN) {
                    var hux = hx / hNorm;
                    var huy = hy / hNorm;
                    var huz = hz / hNorm;
                    var elapsedSinceStrokeSec = (_lastDriveCenterSample > 0.0f)
                        ? ((_sampleCounter.toFloat() - _lastDriveCenterSample) / rate)
                        : 0.0f;
                    var canReanchor = (!_inDrive && (_secondsSinceStroke >= 3 || elapsedSinceStrokeSec >= 3.0f));
                    var reanchored = false;
                    if (canReanchor && (proj < -PULL_AXIS_UPDATE_MIN || absFloat(proj) < (0.35f * hNorm))) {
                        _ux = hux;
                        _uy = huy;
                        _uz = huz;
                        proj = hNorm;
                        reanchored = true;
                    } else if (proj > 0.0f) {
                        var keep = 1.0f - PULL_AXIS_EMA_ALPHA;
                        _ux = (keep * _ux) + (PULL_AXIS_EMA_ALPHA * hux);
                        _uy = (keep * _uy) + (PULL_AXIS_EMA_ALPHA * huy);
                        _uz = (keep * _uz) + (PULL_AXIS_EMA_ALPHA * huz);
                    }
                    if (reanchored || proj > 0.0f) {
                        if (hasGUnit) {
                            var uDotG = (_ux * gxU) + (_uy * gyU) + (_uz * gzU);
                            _ux -= uDotG * gxU;
                            _uy -= uDotG * gyU;
                            _uz -= uDotG * gzU;
                        }
                        var uNorm2 = (_ux * _ux) + (_uy * _uy) + (_uz * _uz);
                        if (uNorm2 > 0.000001f) {
                            var invU = 1.0f / Math.sqrt(uNorm2).toFloat();
                            _ux *= invU;
                            _uy *= invU;
                            _uz *= invU;
                            proj = (hx * _ux) + (hy * _uy) + (hz * _uz);
                        } else {
                            _pullAxisInit = false;
                            _prevNegBraking = false;
                            proj = 0.0f;
                        }
                    }
                }
            }
            if (!isRawSpike) {
                _prevNegBraking = (_pullAxisInit && proj < -1.80f);
            }

            // Record sample into fixed ZUPT cycle ring buffer (signed horizontal accel + quantized linear-accel evidence)
            _cycleProjBuf[_cycleWriteIdx] = isRawSpike ? 0.0f : proj;
            if (isRawSpike) {
                _cycleMagErrBuf[_cycleWriteIdx] = 0;
                _cycleExpErrBuf[_cycleWriteIdx] = 0;
            } else {
                var qMag = ((magErrMg / ZUPT_MAG_BYTE_SCALE) + 0.5f).toNumber();
                if (qMag < 0) { qMag = 0; }
                if (qMag > 255) { qMag = 255; }
                _cycleMagErrBuf[_cycleWriteIdx] = qMag;

                var hMg = hNorm / MG_TO_MS2;
                var expMagErrMg = Math.sqrt(1000000.0f + (hMg * hMg)).toFloat() - 1000.0f;
                var qExp = ((expMagErrMg / ZUPT_MAG_BYTE_SCALE) + 0.5f).toNumber();
                if (qExp < 0) { qExp = 0; }
                if (qExp > 255) { qExp = 255; }
                _cycleExpErrBuf[_cycleWriteIdx] = qExp;
            }
            _cycleWriteIdx = (_cycleWriteIdx + 1) % ZUPT_BUF_SIZE;
            if (_cycleTotalSamples < ZUPT_BUF_SIZE) {
                _cycleTotalSamples += 1;
            }

            var aPull = _pullAxisInit ? ((proj > 0.0f) ? proj : 0.0f) : hNorm;

            // 2. 4-sample FIR moving-average filter
            _smoothSum -= _smoothBuf[_smoothIdx];
            _smoothBuf[_smoothIdx] = aPull;
            _smoothSum += aPull;
            _smoothIdx = (_smoothIdx + 1) % SMOOTH_WINDOW;
            if (_smoothCount < SMOOTH_WINDOW) {
                _smoothCount += 1;
            }
            var aSmooth = _smoothSum / _smoothCount.toFloat();
            if (aSmooth >= ACTIVE_MOTION_THRESH_MS2 || (!isRawSpike && hNorm >= ACTIVE_MOTION_THRESH_MS2)) {
                motionSamplesInBatch += 1;
            }

            // 3. Drive vs Recovery segmentation (relaxed thresholds once rhythm locked >= 3 strokes)
            var startThresh = (_consecutiveStrokes >= 3) ? DRIVE_START_STEADY_MS2 : DRIVE_START_THRESH_MS2;
            var rawActThresh = (_consecutiveStrokes >= 3) ? RAW_ACTIVE_THRESH_STEADY_MS2 : RAW_ACTIVE_THRESH_INIT_MS2;
            if (!_inDrive) {
                if (aSmooth >= startThresh) {
                    _inDrive = true;
                    _driveStartSample = _sampleCounter;
                    _driveSamples = 1;
                    _rawActiveDriveSamples = (aPull >= rawActThresh) ? 1 : 0;
                    _driveImpulse = aSmooth * dt;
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
                if (aPull >= rawActThresh) {
                    _rawActiveDriveSamples += 1;
                }
                _driveImpulse += aSmooth * dt;
                if (aSmooth > _drivePeakMs2) {
                    _drivePeakMs2 = aSmooth;
                }

                var endThresh = _drivePeakMs2 * DRIVE_END_PEAK_FRAC;
                if (endThresh < DRIVE_END_THRESH_MS2) {
                    endThresh = DRIVE_END_THRESH_MS2;
                }
                var sprintExit = (_drivePeakMs2 > 14.0f && _driveSamples >= 10 && aPull < (endThresh * 0.85f));
                if (aSmooth < endThresh || sprintExit) {
                    _belowEndCount += 1;
                    _belowEndImpulse += aSmooth * dt;
                    if (_belowEndCount >= endHoldSamples) {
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
                        var minPeakFallback = (_consecutiveStrokes >= 3) ? MIN_DRIVE_PEAK_STEADY_MS2 : MIN_DRIVE_PEAK_MS2;
                        var finalizedAtMax = false;
                        if (_drivePeakMs2 >= minPeakFallback && aSmooth < (_drivePeakMs2 * 0.55f)) {
                            var centerFallback = (_driveWeightSum > 0.0f)
                                ? (_driveWeightedSampleSum / _driveWeightSum)
                                : (_driveStartSample.toFloat() + (_driveSamples.toFloat() * 0.5f));
                            var effSamplesFallback = maxDriveSamples;
                            finalizedAtMax = finalizeDrive(effSamplesFallback, _rawActiveDriveSamples, centerFallback, _driveImpulse, dt, rate);
                        }
                        _inDrive = false;
                        _driveSamples = 0;
                        _rawActiveDriveSamples = 0;
                        _driveImpulse = 0.0f;
                        _drivePeakMs2 = 0.0f;
                        _driveWeightedSampleSum = 0.0f;
                        _driveWeightSum = 0.0f;
                        if (finalizedAtMax) {
                            _recoverySamples = 1;
                            _recoveryAccelSum = aSmooth;
                        } else {
                            _recoverySamples = 0;
                            _recoveryAccelSum = 0.0f;
                        }
                    }
                }
            }
        }

        if (motionSamplesInBatch >= 4) {
            var motionSec = ((motionSamplesInBatch.toFloat() / rate) + 0.5f).toNumber() + 1;
            if (_strokeDetectedThisBatch) {
                if (motionSec > 2) { motionSec = 2; }
                _activeMotionBudgetSec = motionSec;
            } else {
                motionSec += 1;
                if (motionSec > 4) { motionSec = 4; }
                if (motionSec > _activeMotionBudgetSec) {
                    _activeMotionBudgetSec = motionSec;
                }
            }
        }

        if (_strokeDetectedThisBatch && _delegate != null) {
            (_delegate as BleDelegate).onWristStrokeDetected();
        }
    }

    //! Compatibility helper for tests passing optional gyro arrays (gyro is ignored).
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
    // Drive Validation, Cadence Calculation & SPM-Based Power Estimation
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
            logReject("duration", driveSec);
            return false;
        }
        var minPeak = (_consecutiveStrokes >= 3) ? MIN_DRIVE_PEAK_STEADY_MS2 : MIN_DRIVE_PEAK_MS2;
        if (_drivePeakMs2 < minPeak || effImpulse < MIN_DRIVE_IMPULSE_MS) {
            logReject("peak/impulse", _drivePeakMs2);
            return false;
        }

        var isFirstOrBroken = false;
        var isMissedStrokeHarmonic = false;
        var missedStrokes = 0;
        var isOutlierCycle = false;
        var periodSec = _lastStrokePeriodSec;

        if (_lastDriveCenterSample <= 0.0f) {
            isFirstOrBroken = true;
        } else {
            var cycleSec = (centerSample - _lastDriveCenterSample) / rate;
            if (cycleSec < MIN_CYCLE_SEC) {
                logReject("cooldown", cycleSec);
                return false;
            }

            // Harmonic test against the slow reference period (not only the last cycle),
            // so a drifted last period can never lock the cadence on a multiple of the real one.
            var harmRef = (_refPeriodSec > 0.0f) ? _refPeriodSec : _lastStrokePeriodSec;
            if (_consecutiveStrokes >= 2 && harmRef > 0.0f) {
                var ratio = cycleSec / harmRef;
                var nMult = (ratio + 0.5f).toNumber();
                if (nMult >= 2 && nMult <= HARMONIC_MAX_N &&
                    absFloat(ratio - nMult.toFloat()) <= HARMONIC_RATIO_TOL) {
                    var subCycle = cycleSec / nMult.toFloat();
                    if (subCycle >= MIN_CYCLE_SEC && subCycle <= MAX_CYCLE_SEC) {
                        periodSec = subCycle;
                        isMissedStrokeHarmonic = true;
                        missedStrokes = nMult - 1;
                    }
                }
            }

            if (!isMissedStrokeHarmonic) {
                if (cycleSec > MAX_CYCLE_SEC) {
                    isFirstOrBroken = true;
                } else {
                    periodSec = cycleSec;

                    var recSec = _recoverySamples.toFloat() * dt;
                    if (recSec < MIN_RECOVERY_SEC) {
                        logReject("recovery", recSec);
                        return false;
                    }
                    if ((driveSec / periodSec) > MAX_DRIVE_RATIO) {
                        logReject("driveRatio", driveSec / periodSec);
                        return false;
                    }
                    if (_recoverySamples > 0) {
                        var recMeanAccel = _recoveryAccelSum / _recoverySamples.toFloat();
                        if (recMeanAccel > 0.1f && _drivePeakMs2 < (recMeanAccel * MIN_PEAK_ASYMMETRY_RATIO)) {
                            logReject("asymmetry", _drivePeakMs2 / recMeanAccel);
                            return false;
                        }
                    }

                    // Outlier gap (e.g. 1.5x the real period, not a clean multiple): keep the
                    // reference cadence instead of letting it spiral down to 15 SPM / 0 W.
                    if (_consecutiveStrokes >= 3 && _refPeriodSec > 0.0f &&
                        cycleSec > (_refPeriodSec * (1.0f + REF_PERIOD_TOL))) {
                        _outlierRun += 1;
                        if (_outlierRun < REF_OUTLIER_RUN_ACCEPT) {
                            isOutlierCycle = true;
                            periodSec = _refPeriodSec;
                        }
                    }
                }
            }
        }
        if (isFirstOrBroken) {
            // Require a full verified cycle (drive + recovery + next drive) before publishing
            // watts or counting a stroke: blocks isolated wrist jolts, flicks, and false starts.
            _hasCompletedFirstDrive = true;
            _lastDriveCenterSample = centerSample;
            _prevDriveStartSample = _driveStartSample;
            _secondsSinceStroke = 0;
            _consecutiveStrokes = 1;
            _periodIdx = 0;
            _periodCount = 0;
            return true;
        }

        // Periodic ZUPT stroke-length integration over the completed cycle [_prevDriveStartSample .. _driveStartSample)
        var zuptLenM = 0.0f;
        var zuptVPullMs = 0.0f;
        var zuptLinRatio = 0.0f;
        var nCyc = _driveStartSample - _prevDriveStartSample;
        var agePrev = _sampleCounter - _prevDriveStartSample;
        if (nCyc < ZUPT_MIN_CYCLE_SAMPLES || agePrev >= ZUPT_BUF_SIZE || agePrev >= _cycleTotalSamples) {
            // Cycle buffer wrapped (> 7.5s gap) or too short: re-anchor cleanly without publishing
            _prevDriveStartSample = _driveStartSample;
            _lastDriveCenterSample = centerSample;
            logReject("zupt_window", nCyc.toFloat());
            return false;
        }

        var startSlot = (_cycleWriteIdx - agePrev + (ZUPT_BUF_SIZE * 2)) % ZUPT_BUF_SIZE;
        var linThreshByte = ((ZUPT_LIN_MAG_THRESH_MG / ZUPT_MAG_BYTE_SCALE) + 0.5f).toNumber();

        // Pass 1: cycle mean acceleration + Pythagorean linear-translation verification
        var aSum = 0.0f;
        var magErrSum = 0;
        var expErrSum = 0;
        var linSamples = 0;
        var slot = startSlot;
        for (var ci = 0; ci < nCyc; ci++) {
            aSum += _cycleProjBuf[slot];
            var mb = _cycleMagErrBuf[slot];
            var eb = _cycleExpErrBuf[slot];
            magErrSum += mb;
            expErrSum += eb;
            if (mb >= linThreshByte) {
                linSamples += 1;
            }
            slot += 1;
            if (slot >= ZUPT_BUF_SIZE) { slot = 0; }
        }
        var nCycF = nCyc.toFloat();
        var aMean = aSum / nCycF;
        var linFrac = linSamples.toFloat() / nCycF;
        zuptLinRatio = (expErrSum > 0) ? (magErrSum.toFloat() / expErrSum.toFloat()) : 0.0f;

        // Pass 2: mean velocity removal (periodic ZUPT: v(0) = v(T), x(0) = x(T))
        var vCur = 0.0f;
        var vSum = 0.0f;
        slot = startSlot;
        for (var ci2 = 0; ci2 < nCyc; ci2++) {
            vCur += (_cycleProjBuf[slot] - aMean) * dt;
            vSum += vCur;
            slot += 1;
            if (slot >= ZUPT_BUF_SIZE) { slot = 0; }
        }
        var vMean = vSum / nCycF;

        // Pass 3: peak-to-peak displacement L_p2p and peak forward pull velocity vPull (O(1) memory)
        vCur = 0.0f;
        var xCur = 0.0f;
        var xMin = 0.0f;
        var xMax = 0.0f;
        slot = startSlot;
        for (var ci3 = 0; ci3 < nCyc; ci3++) {
            vCur += (_cycleProjBuf[slot] - aMean) * dt;
            var vZero = vCur - vMean;
            if (vZero > zuptVPullMs) {
                zuptVPullMs = vZero;
            }
            xCur += vZero * dt;
            if (xCur < xMin) { xMin = xCur; }
            if (xCur > xMax) { xMax = xCur; }
            slot += 1;
            if (slot >= ZUPT_BUF_SIZE) { slot = 0; }
        }
        zuptLenM = xMax - xMin;

        // Full-cycle anti-shake & anti-wrist-twist gate:
        //  1) Real stroke displacement L_p2p >= 0.45 m (rejects wrist flicks & short arm pumps < 0.30 m)
        //  2) Real forward pull speed vPull >= 0.65 m/s
        //  3) Real linear acceleration evidence (rejects pure/noisy wrist rotations where ||a|| ~= 1g)
        var linOk = isMissedStrokeHarmonic
            ? (linSamples >= 4 && zuptLinRatio >= ZUPT_MIN_LIN_RATIO)
            : (linFrac >= ZUPT_MIN_LIN_ACCEL_FRAC && zuptLinRatio >= ZUPT_MIN_LIN_RATIO);
        if (zuptLenM < ZUPT_MIN_STROKE_LEN_M || zuptVPullMs < ZUPT_MIN_PULL_VEL_MS || !linOk) {
            if (_consecutiveStrokes <= 1) {
                _prevDriveStartSample = _driveStartSample;
                _lastDriveCenterSample = centerSample;
            }
            logReject("zupt_gate", zuptLenM);
            return false;
        }

        if (!isOutlierCycle) {
            if (!isMissedStrokeHarmonic && _outlierRun < REF_OUTLIER_RUN_ACCEPT) { _outlierRun = 0; }
            // Reference period tracks clean cycles slowly; after a real cadence change it is re-seeded.
            if (_refPeriodSec <= 0.0f || _outlierRun >= REF_OUTLIER_RUN_ACCEPT) {
                _refPeriodSec = periodSec;
                _outlierRun = 0;
            } else {
                _refPeriodSec += (periodSec - _refPeriodSec) * REF_PERIOD_EMA_ALPHA;
            }
        }

        _hasCompletedFirstDrive = true;
        _lastDriveCenterSample = centerSample;
        _prevDriveStartSample = _driveStartSample;
        _secondsSinceStroke = 0;

        _consecutiveStrokes += 1;
        _lastStrokePeriodSec = periodSec;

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

        var spmCandidate = 60.0f / periodMed;
        if (spmCandidate < MIN_SPM) { spmCandidate = MIN_SPM; }
        if (spmCandidate > MAX_SPM) { spmCandidate = MAX_SPM; }

        if (_consecutiveStrokes == 2 || _smoothedSpm <= 0.0f) {
            var rawSpm = 60.0f / periodSec;
            if (rawSpm < MIN_SPM) { rawSpm = MIN_SPM; }
            if (rawSpm > MAX_SPM) { rawSpm = MAX_SPM; }
            _lastSpmGap = 0.0f;
            _smoothedSpm = rawSpm;
        } else {
            var spmGap = absFloat(spmCandidate - _smoothedSpm);
            _lastSpmGap = spmGap;
            var spmAlpha = (_consecutiveStrokes <= STARTUP_STROKES)
                ? STARTUP_SPM_EMA_ALPHA
                : ((spmGap > STEADY_SPM_TOL) ? PERIOD_EMA_FAST : PERIOD_EMA_STEADY);
            _smoothedSpm = (_smoothedSpm * (1.0f - spmAlpha)) + (spmCandidate * spmAlpha);
        }

        // 3-stroke median filter + EMA on drive kinetic intensity (aEff) to prevent spikes/step jumps
        var rawAEff = computeDriveIntensityMs2(_drivePeakMs2, effImpulse, driveSec);
        _aEffBuf[_aEffIdx] = rawAEff;
        _aEffIdx = (_aEffIdx + 1) % AEFF_MEDIAN_WINDOW;
        if (_aEffCount < AEFF_MEDIAN_WINDOW) {
            _aEffCount += 1;
        }
        var aEffMed = rawAEff;
        if (_aEffCount == 2) {
            aEffMed = (_aEffBuf[0] + _aEffBuf[1]) * 0.5f;
        } else if (_aEffCount >= 3) {
            aEffMed = median3(_aEffBuf[0], _aEffBuf[1], _aEffBuf[2]);
        }
        if (_consecutiveStrokes <= 2 || _smoothedAEff <= 0.0f) {
            _smoothedAEff = aEffMed;
        } else if (_consecutiveStrokes <= STARTUP_STROKES) {
            _smoothedAEff = (AEFF_STARTUP_EMA_ALPHA * aEffMed) + ((1.0f - AEFF_STARTUP_EMA_ALPHA) * _smoothedAEff);
        } else {
            var emaAEff = (AEFF_EMA_ALPHA * aEffMed) + ((1.0f - AEFF_EMA_ALPHA) * _smoothedAEff);
            var aDelta = emaAEff - _smoothedAEff;
            if (aDelta > MAX_AEFF_STEP_MS2) {
                emaAEff = _smoothedAEff + MAX_AEFF_STEP_MS2;
            } else if (aDelta < -MAX_AEFF_STEP_MS2) {
                emaAEff = _smoothedAEff - MAX_AEFF_STEP_MS2;
            }
            _smoothedAEff = emaAEff;
        }

        // Capture last validated stroke sensor telemetry (both standalone and Shadow BLE modes)
        _lastRawAEff = rawAEff;
        _lastDrivePeakMs2 = _drivePeakMs2;
        _lastDriveImpulseMs = effImpulse;
        _lastZuptLenM = zuptLenM;
        _lastZuptVPullMs = zuptVPullMs;
        _lastZuptLinRatio = zuptLinRatio;
        _lastDriveMs = ((driveSec * 1000.0f) + 0.5f).toNumber();
        var gNormTilt = Math.sqrt((_gx * _gx) + (_gy * _gy) + (_gz * _gz)).toFloat();
        if (gNormTilt > 200.0f) {
            var cosTilt = _gz / gNormTilt;
            if (cosTilt > 1.0f) { cosTilt = 1.0f; }
            if (cosTilt < -1.0f) { cosTilt = -1.0f; }
            _lastTiltDeg = Math.acos(cosTilt).toFloat() * (180.0f / PI_F);
        }

        // 3-stroke median filter + EMA on ZUPT stroke length L_p2p (m)
        _zuptLenBuf[_zuptLenIdx] = zuptLenM;
        _zuptLenIdx = (_zuptLenIdx + 1) % ZUPT_MEDIAN_WINDOW;
        if (_zuptLenCount < ZUPT_MEDIAN_WINDOW) {
            _zuptLenCount += 1;
        }
        var zLenMed = zuptLenM;
        if (_zuptLenCount == 2) {
            zLenMed = (_zuptLenBuf[0] + _zuptLenBuf[1]) * 0.5f;
        } else if (_zuptLenCount >= 3) {
            zLenMed = median3(_zuptLenBuf[0], _zuptLenBuf[1], _zuptLenBuf[2]);
        }
        if (_consecutiveStrokes <= 2 || _smoothedZuptLenM <= 0.0f) {
            _smoothedZuptLenM = zLenMed;
        } else if (_consecutiveStrokes <= STARTUP_STROKES) {
            _smoothedZuptLenM = (ZUPT_STARTUP_EMA_ALPHA * zLenMed) + ((1.0f - ZUPT_STARTUP_EMA_ALPHA) * _smoothedZuptLenM);
        } else {
            var emaZLen = (ZUPT_EMA_ALPHA * zLenMed) + ((1.0f - ZUPT_EMA_ALPHA) * _smoothedZuptLenM);
            var zLenDelta = emaZLen - _smoothedZuptLenM;
            if (zLenDelta > MAX_ZUPT_LEN_STEP_M) {
                emaZLen = _smoothedZuptLenM + MAX_ZUPT_LEN_STEP_M;
            } else if (zLenDelta < -MAX_ZUPT_LEN_STEP_M) {
                emaZLen = _smoothedZuptLenM - MAX_ZUPT_LEN_STEP_M;
            }
            _smoothedZuptLenM = emaZLen;
        }

        // 3-stroke median filter + EMA on ZUPT peak pull velocity vPull (m/s)
        _zuptVPullBuf[_zuptVPullIdx] = zuptVPullMs;
        _zuptVPullIdx = (_zuptVPullIdx + 1) % ZUPT_MEDIAN_WINDOW;
        if (_zuptVPullCount < ZUPT_MEDIAN_WINDOW) {
            _zuptVPullCount += 1;
        }
        var zVpMed = zuptVPullMs;
        if (_zuptVPullCount == 2) {
            zVpMed = (_zuptVPullBuf[0] + _zuptVPullBuf[1]) * 0.5f;
        } else if (_zuptVPullCount >= 3) {
            zVpMed = median3(_zuptVPullBuf[0], _zuptVPullBuf[1], _zuptVPullBuf[2]);
        }
        if (_consecutiveStrokes <= 2 || _smoothedZuptVPullMs <= 0.0f) {
            _smoothedZuptVPullMs = zVpMed;
        } else if (_consecutiveStrokes <= STARTUP_STROKES) {
            _smoothedZuptVPullMs = (ZUPT_STARTUP_EMA_ALPHA * zVpMed) + ((1.0f - ZUPT_STARTUP_EMA_ALPHA) * _smoothedZuptVPullMs);
        } else {
            var emaZVp = (ZUPT_EMA_ALPHA * zVpMed) + ((1.0f - ZUPT_EMA_ALPHA) * _smoothedZuptVPullMs);
            var zVpDelta = emaZVp - _smoothedZuptVPullMs;
            if (zVpDelta > MAX_ZUPT_VPULL_STEP_MS) {
                emaZVp = _smoothedZuptVPullMs + MAX_ZUPT_VPULL_STEP_MS;
            } else if (zVpDelta < -MAX_ZUPT_VPULL_STEP_MS) {
                emaZVp = _smoothedZuptVPullMs - MAX_ZUPT_VPULL_STEP_MS;
            }
            _smoothedZuptVPullMs = emaZVp;
        }

        // 3-stroke median filter + EMA on absolute drive impulse (m/s, retained for FIT telemetry)
        _impBuf[_impIdx] = effImpulse;
        _impIdx = (_impIdx + 1) % IMPULSE_MEDIAN_WINDOW;
        if (_impCount < IMPULSE_MEDIAN_WINDOW) {
            _impCount += 1;
        }
        var impMed = effImpulse;
        if (_impCount == 2) {
            impMed = (_impBuf[0] + _impBuf[1]) * 0.5f;
        } else if (_impCount >= 3) {
            impMed = median3(_impBuf[0], _impBuf[1], _impBuf[2]);
        }
        if (_consecutiveStrokes <= 2 || _smoothedImpulseMs <= 0.0f) {
            _smoothedImpulseMs = impMed;
        } else if (_consecutiveStrokes <= STARTUP_STROKES) {
            _smoothedImpulseMs = (IMPULSE_STARTUP_EMA_ALPHA * impMed) + ((1.0f - IMPULSE_STARTUP_EMA_ALPHA) * _smoothedImpulseMs);
        } else {
            var emaImp = (IMPULSE_EMA_ALPHA * impMed) + ((1.0f - IMPULSE_EMA_ALPHA) * _smoothedImpulseMs);
            var impDelta = emaImp - _smoothedImpulseMs;
            if (impDelta > MAX_IMPULSE_STEP_MS) {
                emaImp = _smoothedImpulseMs + MAX_IMPULSE_STEP_MS;
            } else if (impDelta < -MAX_IMPULSE_STEP_MS) {
                emaImp = _smoothedImpulseMs - MAX_IMPULSE_STEP_MS;
            }
            _smoothedImpulseMs = emaImp;
        }

        // Legacy session baseline EMA on _smoothedAEff (retained for telemetry continuity)
        if (_consecutiveStrokes <= 2 || _aEffSessionBase <= 0.0f) {
            _aEffSessionBase = _smoothedAEff;
        } else {
            _aEffSessionBase = (AEFF_SESSION_BASE_ALPHA * _smoothedAEff)
                + ((1.0f - AEFF_SESSION_BASE_ALPHA) * _aEffSessionBase);
        }
        if (_aEffSessionBase < AEFF_SESSION_BASE_MIN) {
            _aEffSessionBase = AEFF_SESSION_BASE_MIN;
        }

        // Compute dynamic power from smoothed cadence (Float SPM) + ZUPT stroke length + peak pull velocity.
        // Apply a tapering Startup Launch Boost over the first 3 published strokes (_consecutiveStrokes 2..4)
        // to compensate for the 1-cycle ZUPT verification delay & cold flywheel inertia without altering steady-state accuracy.
        var baseWatts = estimateDynamicPowerFromZupt(_smoothedSpm, _smoothedZuptLenM, _smoothedZuptVPullMs);
        var rawWatts = baseWatts * _userPowerGain;
        if (_consecutiveStrokes == 2) {
            rawWatts *= STARTUP_LAUNCH_BOOST_S1;
        } else if (_consecutiveStrokes == 3) {
            rawWatts *= STARTUP_LAUNCH_BOOST_S2;
        } else if (_consecutiveStrokes == 4) {
            rawWatts *= STARTUP_LAUNCH_BOOST_S3;
        }
        var maxWCap = MAX_WATTS.toFloat();
        if (rawWatts > maxWCap) { rawWatts = maxWCap; }
        if (rawWatts <= 0.0f) {
            _smoothedWatts = 0.0f;
            _publishedWatts = 0;
            _publishedSpm = 0.0f;
            _singleDropPending = false;
            if (_publishEnabled) {
                _model.onWristIdleTick();
            }
            return true;
        }

        // Isolated single-stroke drop protection (> 30% drop on a single stroke is damped once)
        if (_consecutiveStrokes > STARTUP_STROKES && _smoothedWatts > WATTS_DROP_MIN_REF &&
            rawWatts < (_smoothedWatts * WATTS_DROP_REJECT_RATIO)) {
            if (!_singleDropPending) {
                _singleDropPending = true;
                rawWatts = _smoothedWatts * WATTS_DROP_CLAMP_RATIO;
            } else {
                _singleDropPending = false;
            }
        } else {
            _singleDropPending = false;
        }

        if (_consecutiveStrokes <= 2 || _smoothedWatts <= 0.0f) {
            // Direct initialization on stroke 1 & 2 for fast startup convergence (avoids 10s ramp-up)
            _smoothedWatts = rawWatts;
        } else if (_consecutiveStrokes <= STARTUP_STROKES) {
            _smoothedWatts = (STARTUP_WATTS_EMA_ALPHA * rawWatts) + ((1.0f - STARTUP_WATTS_EMA_ALPHA) * _smoothedWatts);
        } else {
            var emaWatts = (WATTS_EMA_ALPHA * rawWatts) + ((1.0f - WATTS_EMA_ALPHA) * _smoothedWatts);
            var delta = emaWatts - _smoothedWatts;
            if (delta > MAX_WATTS_STEP_DELTA) {
                emaWatts = _smoothedWatts + MAX_WATTS_STEP_DELTA;
            } else if (delta < -MAX_WATTS_STEP_DELTA) {
                emaWatts = _smoothedWatts - MAX_WATTS_STEP_DELTA;
            }
            _smoothedWatts = emaWatts;
        }

        var outWatts = (_smoothedWatts + 0.5f).toNumber();
        if (outWatts < MIN_WATTS) { outWatts = MIN_WATTS; }
        if (outWatts > MAX_WATTS) { outWatts = MAX_WATTS; }
        _publishedWatts = outWatts;

        // Keep cadence in Float (no integer truncation before Work/Power calculations)
        var outSpm = _smoothedSpm;
        if (outSpm < MIN_SPM) { outSpm = MIN_SPM; }
        if (outSpm > MAX_SPM) { outSpm = MAX_SPM; }
        _publishedSpm = outSpm;

        if (!_publishEnabled) {
            recordShadow(baseWatts, _publishedWatts.toFloat());
            return true;
        }

        // Real handle_length (55..125 cm) derived from ZUPT cycle displacement L_p2p / 1.38 + EMA + +/-3 cm step cap
        var rawLenM = _smoothedZuptLenM / ZUPT_LEN_TO_HANDLE_RATIO;
        if (rawLenM < MIN_HANDLE_LENGTH_M) { rawLenM = MIN_HANDLE_LENGTH_M; }
        if (rawLenM > MAX_HANDLE_LENGTH_M) { rawLenM = MAX_HANDLE_LENGTH_M; }
        if (_consecutiveStrokes <= 2 || _smoothedLenM <= 0.0f) {
            _smoothedLenM = rawLenM;
        } else {
            var lenAlpha = (_lastSpmGap > STEADY_SPM_TOL) ? HANDLE_LEN_EMA_FAST_ALPHA : HANDLE_LEN_EMA_ALPHA;
            var emaLenM = (lenAlpha * rawLenM) + ((1.0f - lenAlpha) * _smoothedLenM);
            var lenDelta = emaLenM - _smoothedLenM;
            if (lenDelta > MAX_HANDLE_LEN_STEP_M) {
                emaLenM = _smoothedLenM + MAX_HANDLE_LEN_STEP_M;
            } else if (lenDelta < -MAX_HANDLE_LEN_STEP_M) {
                emaLenM = _smoothedLenM - MAX_HANDLE_LEN_STEP_M;
            }
            if (emaLenM < MIN_HANDLE_LENGTH_M) { emaLenM = MIN_HANDLE_LENGTH_M; }
            if (emaLenM > MAX_HANDLE_LENGTH_M) { emaLenM = MAX_HANDLE_LENGTH_M; }
            _smoothedLenM = emaLenM;
        }
        var estLenM = _smoothedLenM;

        // Work = Power * 60 / SPM_float; PeakForce = Work / (Length * 0.61) * gain
        var strokeWorkJ = (_publishedWatts.toFloat() * 60.0f) / _publishedSpm;
        var peakForceN = (strokeWorkJ / (estLenM * FORCE_FORM_FACTOR)) * FORCE_CALIBRATION_GAIN;
        _model.updateFromWristEstimation(_publishedWatts, _publishedSpm, peakForceN, estLenM, strokeWorkJ);
        if (MISSED_STROKE_IMPUTE && missedStrokes > 0) {
            _model.addImputedStrokes(missedStrokes);
        }
        if (DEBUG_STROKE_LOG) {
            System.println("[WRIST] n=" + _consecutiveStrokes + " aRaw=" + rawAEff.format("%.2f")
                + " aSm=" + _smoothedAEff.format("%.2f") + " aBase=" + _aEffSessionBase.format("%.2f")
                + " peak=" + _drivePeakMs2.format("%.2f")
                + " imp=" + effImpulse.format("%.2f") + " drv=" + driveSec.format("%.2f")
                + " spm=" + _publishedSpm.format("%.1f") + " W=" + _publishedWatts
                + " len=" + (estLenM * 100.0f).format("%.0f") + " F=" + peakForceN.format("%.0f")
                + " miss=" + missedStrokes + " rej=" + _rejectCount);
        }
        _strokeDetectedThisBatch = true;
        return true;
    }

    private function logReject(reason as String, value as Float) as Void {
        _rejectCount += 1;
        if (DEBUG_STROKE_LOG) {
            System.println("[WRIST] reject " + reason + " v=" + value.format("%.2f"));
        }
    }

    // =========================================================================
    // Helpers & 1 Hz Boat-Inertia Coasting
    // =========================================================================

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

    //! Short coasting on stop, then clean reset to 0 W after idle timeout.
    //! Also acts as a 4s sensor-liveness watchdog to re-arm the 25 Hz accelerometer
    //! if Garmin firmware drops callbacks after ActivityRecording.save()/discard().
    public function onOneSecondTick() as Void {
        if (!_isRunning) {
            return;
        }
        if (_publishEnabled) {
            _secondsWithoutSensorBatch += 1;
            if (_secondsWithoutSensorBatch >= SENSOR_STALL_RESTART_SEC) {
                _secondsWithoutSensorBatch = 0;
                _lastBatchTimerMs = 0;
                registerAccelListener();
            }
        }
        _secondsSinceStroke += 1;
        var wristImmobile = (_activeMotionBudgetSec <= 0);
        if (_activeMotionBudgetSec > 0) {
            _activeMotionBudgetSec -= 1;
        }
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
            coastStartSec = ((_lastStrokePeriodSec * 1.80f) + 0.99f).toNumber() + COAST_GRACE_TICKS_ACTIVE;
            if (coastStartSec < 5) { coastStartSec = 5; }
            if (coastStartSec > 8) { coastStartSec = 8; }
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

    // Lightweight calibration telemetry getters (accessible in standalone & Shadow modes)
    public function getSmoothedSpm() as Float {
        return _smoothedSpm;
    }

    public function getSmoothedSpmX10() as Number {
        return ((_smoothedSpm * 10.0f) + 0.5f).toNumber();
    }

    public function getLastRawAEff() as Float {
        return _lastRawAEff;
    }

    public function getSmoothedAEff() as Float {
        return _smoothedAEff;
    }

    public function getLastDrivePeakMs2() as Float {
        return _lastDrivePeakMs2;
    }

    public function getLastDriveImpulseMs() as Float {
        return _lastDriveImpulseMs;
    }

    public function getSmoothedImpulseMs() as Float {
        return _smoothedImpulseMs;
    }

    public function getLastZuptStrokeLenM() as Float {
        return _lastZuptLenM;
    }

    public function getSmoothedZuptStrokeLenM() as Float {
        return _smoothedZuptLenM;
    }

    public function getLastZuptPullVelMs() as Float {
        return _lastZuptVPullMs;
    }

    public function getSmoothedZuptPullVelMs() as Float {
        return _smoothedZuptVPullMs;
    }

    public function getLastZuptLinRatio() as Float {
        return _lastZuptLinRatio;
    }

    public function getUserPowerGain() as Float {
        return _userPowerGain;
    }

    //! Adjusts and persists user power gain from rower-vs-watch session distance via exact cubic law:
    //! gain_new = gain_old * (actualDistM / estimatedDistM)^3, clamped to [0.70, 1.35].
    public function applyPostSessionDistanceCalibration(
        actualDistM as Number,
        estimatedDistM as Number
    ) as Float {
        var curGain = UserManager.getWristUserPowerGain();
        if (actualDistM < 250 || estimatedDistM < 250) {
            _userPowerGain = curGain;
            return curGain;
        }
        var ratio = actualDistM.toFloat() / estimatedDistM.toFloat();
        var newGain = curGain * ratio * ratio * ratio;
        UserManager.setWristUserPowerGain(newGain);
        _userPowerGain = UserManager.getWristUserPowerGain();
        return _userPowerGain;
    }

    public function getLastDriveMs() as Number {
        return _lastDriveMs;
    }

    public function getLastTiltDeg() as Float {
        return _lastTiltDeg;
    }

    // =========================================================================
    // Shadow Mode (wrist vs BLE rower calibration)
    // =========================================================================

    private function resetShadowStats() as Void {
        for (var b = 0; b < 3; b++) {
            _shadowN[b] = 0;
            _shadowDiff[b] = 0.0f;
            _shadowAbs[b] = 0.0f;
        }
        _shadowTotalN = 0;
        _shadowRefSum = 0.0f;
        _shadowBaseEstSum = 0.0f;
    }

    private function recordShadow(baseWristWatts as Float, publishedWristWatts as Float) as Void {
        var ref = _model.instantPower;
        if (ref <= 0) {
            return;
        }
        var band = 0;
        if (ref >= 200) { band = 2; } else if (ref >= 100) { band = 1; }
        var diff = publishedWristWatts - ref.toFloat();
        _shadowN[band] = _shadowN[band] + 1;
        _shadowDiff[band] = _shadowDiff[band] + diff;
        _shadowAbs[band] = _shadowAbs[band] + ((diff < 0.0f) ? -diff : diff);

        if (ref >= SHADOW_AUTOCAL_MIN_REF_W && ref <= SHADOW_AUTOCAL_MAX_REF_W && baseWristWatts >= 20.0f) {
            _shadowTotalN += 1;
            _shadowRefSum += ref.toFloat();
            _shadowBaseEstSum += baseWristWatts;
        }
    }

    private function persistShadowAutoCalibration() as Void {
        if (_shadowTotalN < SHADOW_AUTOCAL_MIN_STROKES || _shadowBaseEstSum <= 0.0f) {
            return;
        }
        var sessionGain = _shadowRefSum / _shadowBaseEstSum;
        var oldGain = UserManager.getWristUserPowerGain();
        var blendedGain = ((1.0f - SHADOW_AUTOCAL_EMA_ALPHA) * oldGain) + (SHADOW_AUTOCAL_EMA_ALPHA * sessionGain);
        UserManager.setWristUserPowerGain(blendedGain);
        _userPowerGain = UserManager.getWristUserPowerGain();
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

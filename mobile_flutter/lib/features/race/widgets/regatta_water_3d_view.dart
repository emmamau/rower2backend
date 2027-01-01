import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import '../models/live_racer_metric.dart';
import '../models/regatta_preferences.dart';
import 'boat_progression_physics.dart';
import 'race_camera.dart';
import 'regatta_3d_boat_renderer.dart';
import 'regatta_3d_scenery_renderer.dart';
import 'regatta_3d_ultra_details.dart';
import 'regatta_3d_ultra_pipeline.dart';
import 'regatta_3d_water_branding.dart';
import 'regatta_3d_water_ultra_renderer.dart';
import 'stroke_animation_controller.dart';

/// Vue 3D immersive du plan d'eau rendue nativement en Flutter (CustomPainter 60 FPS)
/// avec projection perspective 3D, sans WebView ni SurfaceView.
class RegattaWater3DView extends StatefulWidget {
  final List<LiveRacerMetric> racers;
  final int targetDistance;
  final String myUserId;
  final int myAssignedLane;
  final String? followedUserId;
  final bool hasManualCameraSelection;
  final bool isRaceActive;
  final KayakCustomization myKayakCustomization;
  final RegattaPreferences regattaPreferences;
  final Regatta3DScenery scenery;
  final int myStrokeCount;
  final double myInstantForce;
  final String finishLabel;
  final String dnfLabel;
  final bool allowFinishCelebration;
  final bool waterBrandingEnabled;
  final double zoomLevel;
  final ValueChanged<double>? onZoomChanged;
  final VoidCallback onWebGlUnsupported;

  const RegattaWater3DView({
    super.key,
    required this.racers,
    required this.targetDistance,
    required this.myUserId,
    this.myAssignedLane = 0,
    this.followedUserId,
    this.hasManualCameraSelection = false,
    required this.isRaceActive,
    required this.myKayakCustomization,
    required this.regattaPreferences,
    this.scenery = Regatta3DScenery.nature,
    this.myStrokeCount = 0,
    this.myInstantForce = 0.0,
    this.finishLabel = 'FINISH',
    this.dnfLabel = 'DNF',
    this.allowFinishCelebration = true,
    this.waterBrandingEnabled = true,
    this.zoomLevel = 1.0,
    this.onZoomChanged,
    required this.onWebGlUnsupported,
  });

  @override
  State<RegattaWater3DView> createState() => _RegattaWater3DViewState();
}

class _BoatAnimState {
  String userId;
  String name;
  int lane;
  double targetDist;
  double displayDist;
  double speedMs;
  double targetSpeedMs;
  double lastPacketTimeSec;
  int watts;
  int splitSec;
  double spm;
  double strokePhase;
  StrokeCycleState strokeCycle;
  double driveSurge;
  double surgeOffsetX;
  double bobY;
  double pitchRad;
  double rollRad;
  double prevSpeedMs;
  bool prevRightInWater;
  bool prevLeftInWater;
  bool isMe;
  bool isBot;
  String status;
  double? inactivityRemainingSec;
  double? inactivityUpdatedAtSec;
  KayakCustomization kayak;

  _BoatAnimState({
    required this.userId,
    required this.name,
    required this.lane,
    required this.targetDist,
    required this.displayDist,
    required this.speedMs,
    required this.targetSpeedMs,
    required this.lastPacketTimeSec,
    this.watts = 0,
    this.splitSec = 120,
    required this.spm,
    required this.strokePhase,
    StrokeCycleState? strokeCycle,
    this.driveSurge = 0.0,
    this.surgeOffsetX = 0.0,
    this.bobY = 0.0,
    this.pitchRad = 0.0,
    this.rollRad = 0.0,
    this.prevSpeedMs = 0.0,
    this.prevRightInWater = false,
    this.prevLeftInWater = false,
    required this.isMe,
    this.isBot = false,
    this.status = 'waiting',
    this.inactivityRemainingSec,
    this.inactivityUpdatedAtSec,
    required this.kayak,
  }) : strokeCycle = strokeCycle ??
            StrokeCycleState(
              progress: ((resolvedLaneOrDefault(lane) * 0.23) % 1.0),
              sideIndex: lane & 1,
              strokePhaseRad: lane * 0.7,
            );

  static int resolvedLaneOrDefault(int lane) => lane > 0 ? lane : 1;
}

class _RegattaWater3DViewState extends State<RegattaWater3DView>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  Duration _lastTick = Duration.zero;
  double _elapsed = 0.0;

  final Map<String, _BoatAnimState> _boats = {};
  int _maxLanes = 8;
  late double _zoomLevel;
  double _scaleStartZoom = 1.0;
  double _camX = -10.0;
  double _camY = 3.6;
  double _camZ = 1.6;
  double _lookX = 16.0;
  double _lookY = 0.9;
  double _lookZ = 0.0;
  bool _camInitialized = false;
  bool _hadFollowedBoat = false;
  double _finishFxRemaining = 0.0;
  bool _finishFxTriggered = false;
  double _prevFollowedDist = 0.0;

  // Object pools pré-alloués pour zéro allocation par frame (ondes + gouttelettes)
  final List<WaterRippleParticle> _ripplePool =
      List<WaterRippleParticle>.generate(32, (_) => WaterRippleParticle(), growable: false);
  final List<SplashDropParticle> _splashPool =
      List<SplashDropParticle>.generate(64, (_) => SplashDropParticle(), growable: false);
  int _rippleCursor = 0;
  int _splashCursor = 0;

  // Garde-fou performances automatique (ECO/BALANCED) + pipeline ULTRA dédié (DRS 55/58 FPS + shaders lazy)
  double _avgFrameMs = 16.7;
  bool _autoPerfThrottled = false;
  final Ultra3DDrsController _ultraDrs = Ultra3DDrsController();
  final Ultra3DResourceController _ultraResources = Ultra3DResourceController();
  final SubmergedWaterBrandingCache _waterBrandingCache =
      SubmergedWaterBrandingCache();

  void _spawnRipple({
    required double x,
    required double z,
    required double strength,
    required double maxAge,
    required double startRadius,
    required double endRadius,
  }) {
    final p = _ripplePool[_rippleCursor];
    _rippleCursor = (_rippleCursor + 1) % _ripplePool.length;
    p.reset(
      x: x,
      z: z,
      maxAge: maxAge,
      startRadius: startRadius,
      endRadius: endRadius,
      strength: strength,
    );
  }

  void _spawnBladeImpact({
    required double x,
    required double z,
    required double sideSign,
    required double intensity,
    required int seed,
  }) {
    final quality = widget.regattaPreferences.quality3D;
    final clampedIntensity = intensity.clamp(0.35, 1.2);

    _spawnRipple(
      x: x,
      z: z,
      strength: clampedIntensity,
      maxAge: 0.72 + clampedIntensity * 0.28,
      startRadius: 0.14,
      endRadius: 0.85 + clampedIntensity * 0.45,
    );

    if (quality == Regatta3DQuality.ultra && !_autoPerfThrottled) {
      _spawnRipple(
        x: x - 0.08,
        z: z,
        strength: clampedIntensity * 0.72,
        maxAge: 0.96 + clampedIntensity * 0.25,
        startRadius: 0.24,
        endRadius: 1.22 + clampedIntensity * 0.48,
      );
    }

    if (quality == Regatta3DQuality.eco || _autoPerfThrottled) return;
    final dropCount = quality == Regatta3DQuality.ultra
        ? _ultraDrs.maxSplashDropsPerStroke
        : 3;
    for (int i = 0; i < dropCount; i++) {
      final drop = _splashPool[_splashCursor];
      _splashCursor = (_splashCursor + 1) % _splashPool.length;
      final hash = ((seed * 31 + i * 17) % 100) / 100.0;
      final spreadX = (hash - 0.5) * 1.35 - 0.28;
      final spreadZ = sideSign * (0.45 + (i % 3) * 0.28);
      final upVel = 1.45 + (i % 2) * 0.55 + clampedIntensity * 0.75;
      drop.reset(
        x: x + (hash - 0.5) * 0.12,
        y: 0.04,
        z: z + sideSign * 0.04,
        vx: spreadX,
        vy: upVel,
        vz: spreadZ,
        maxAge: 0.32 + hash * 0.18,
        size: 0.048 + (i % 2) * 0.018,
      );
    }
  }

  @override
  void initState() {
    super.initState();
    _zoomLevel = widget.zoomLevel.clamp(1.0, 3.0);
    _syncBoatsFromWidget();
    if (widget.waterBrandingEnabled) {
      _waterBrandingCache.ensureLoaded(onReady: () {
        if (mounted) setState(() {});
      });
    }
    _ticker = createTicker(_onTick)..start();
  }

  @override
  void didUpdateWidget(covariant RegattaWater3DView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.waterBrandingEnabled && !_waterBrandingCache.isReady) {
      _waterBrandingCache.ensureLoaded(onReady: () {
        if (mounted) setState(() {});
      });
    }
    if (oldWidget.regattaPreferences.quality3D !=
        widget.regattaPreferences.quality3D) {
      if (widget.regattaPreferences.quality3D != Regatta3DQuality.ultra) {
        _ultraDrs.reset();
        _ultraResources.release();
      }
    }
    if (!_isSameUserId(oldWidget.myUserId, widget.myUserId) ||
        oldWidget.targetDistance != widget.targetDistance) {
      _finishFxTriggered = false;
      _finishFxRemaining = 0.0;
      _prevFollowedDist = 0.0;
    }
    if (widget.zoomLevel != oldWidget.zoomLevel) {
      _zoomLevel = widget.zoomLevel.clamp(1.0, 3.0);
    }
    _syncBoatsFromWidget();
  }

  bool _isSameUserId(String a, String b) => isSameRaceUserId(a, b);

  String _normId(String id) => normalizeRaceUserId(id);

  String _resolveFollowedId() {
    _BoatAnimState? leader;
    for (final b in _boats.values) {
      if (leader == null || b.displayDist > leader.displayDist) {
        leader = b;
      }
    }
    return resolveFollowedBoatKey(
      availableKeys: _boats.keys,
      followedUserId: widget.followedUserId,
      myUserId: widget.myUserId,
      myAssignedLane: widget.myAssignedLane,
      boatLanesByKey: {
        for (final entry in _boats.entries) entry.key: entry.value.lane,
      },
      fallbackLeaderKey: leader?.userId,
      hasManualSelection: widget.hasManualCameraSelection,
    );
  }

  @override
  void dispose() {
    _waterBrandingCache.dispose();
    _ultraResources.release();
    _ticker.dispose();
    super.dispose();
  }

  void _syncBoatsFromWidget() {
    final activeIds = <String>{};
    final usedLanes = <int>{};
    var maxAssigned = 8;

    for (final r in widget.racers) {
      final boatKey = _normId(r.userId);
      if (boatKey.isEmpty) continue;
      if (!activeIds.add(boatKey)) continue;
      final isMe = _isSameUserId(r.userId, widget.myUserId);
      final kayak = isMe
          ? widget.myKayakCustomization
          : KayakCustomization.fromMap(r.kayak);
      final existing = _boats[boatKey];

      // Garantir une ligne d'eau unique par kayak même si des joueurs
      // arrivent progressivement avec une ligne par défaut (ex: 1 ou 0).
      var resolvedLane = r.lane > 0 ? r.lane : (existing?.lane ?? 0);
      if (resolvedLane <= 0 || usedLanes.contains(resolvedLane)) {
        resolvedLane = 1;
        while (usedLanes.contains(resolvedLane)) {
          resolvedLane++;
        }
      }
      usedLanes.add(resolvedLane);
      if (resolvedLane > maxAssigned) {
        maxAssigned = resolvedLane;
      }

      final nowSec = DateTime.now().millisecondsSinceEpoch / 1000.0;
      final raceDist = widget.targetDistance > 0 ? widget.targetDistance.toDouble() : 0.0;
      final safeRawDist = r.exactDist.isFinite ? math.max(0.0, r.exactDist) : 0.0;
      final clampedDist = raceDist > 0 ? math.min(raceDist, safeRawDist) : safeRawDist;
      final isFinished = r.status == 'finished' ||
          r.status == 'completed' ||
          (raceDist > 0 && clampedDist >= raceDist);
      final effectiveDist = isFinished && raceDist > 0 ? raceDist : clampedDist;
      final effectiveStatus = isFinished ? 'finished' : r.status;
      final targetSpeedMs = isFinished
          ? 0.0
          : computeFtmsTargetSpeedMs(
              watts: r.watts,
              split: r.split,
              spm: r.spm,
              speedMs: r.speedMs,
              status: effectiveStatus,
              isBot: r.isBot,
            );

      if (existing == null) {
        _boats[boatKey] = _BoatAnimState(
          userId: r.userId,
          name: r.name,
          lane: resolvedLane,
          targetDist: effectiveDist,
          displayDist: effectiveDist,
          speedMs: targetSpeedMs,
          targetSpeedMs: targetSpeedMs,
          lastPacketTimeSec: nowSec,
          watts: r.watts,
          splitSec: r.split > 0 ? r.split : 120,
          spm: effectiveStatus == 'abandoned' ? 0.0 : r.spm,
          strokePhase: resolvedLane * 0.7,
          strokeCycle: StrokeCycleState(
            progress: (resolvedLane * 0.23) % 1.0,
            sideIndex: resolvedLane & 1,
            strokePhaseRad: resolvedLane * 0.7,
            lastStrokeCount: isMe ? widget.myStrokeCount : 0,
          ),
          isMe: isMe,
          isBot: r.isBot,
          status: effectiveStatus,
          inactivityRemainingSec: r.inactivityRemainingSec,
          inactivityUpdatedAtSec: r.inactivityRemainingSec != null ? nowSec : null,
          kayak: kayak,
        );
      } else {
        final prevTargetDist = existing.targetDist;
        final dtPacketSec = math.max(0.05, nowSec - existing.lastPacketTimeSec);

        // Protection anti-recul sauf réinitialisation de course (ex. enchaînement de 2 courses de même distance)
        if ((safeRawDist == 0.0 && existing.targetDist > 50.0 && !isFinished) ||
            (!widget.isRaceActive && safeRawDist == 0.0 && !isFinished && existing.displayDist > 0.0)) {
          existing.targetDist = 0.0;
          existing.displayDist = 0.0;
          existing.speedMs = 0.0;
          existing.targetSpeedMs = 0.0;
          if (isMe) {
            _finishFxTriggered = false;
            _finishFxRemaining = 0.0;
            _prevFollowedDist = 0.0;
          }
        } else if (isFinished && raceDist > 0) {
          existing.targetDist = raceDist;
          existing.displayDist = raceDist;
          existing.speedMs = 0.0;
          existing.targetSpeedMs = 0.0;
        } else {
          existing.targetDist = raceDist > 0
              ? math.min(raceDist, effectiveDist)
              : effectiveDist;
        }

        final packetDeltaM = math.max(0.0, existing.targetDist - prevTargetDist);
        final hasProgress = packetDeltaM > 0.01;
        final hasEffort = r.watts > 0 || r.spm > 0 || (r.speedMs != null && r.speedMs! > 0);

        if (isFinished) {
          existing.targetSpeedMs = 0.0;
          existing.speedMs = 0.0;
        } else if (targetSpeedMs > 0) {
          existing.targetSpeedMs = targetSpeedMs;
        } else if (hasProgress && dtPacketSec <= 4.0) {
          existing.targetSpeedMs = math.min(8.33, packetDeltaM / dtPacketSec);
        } else if (!hasEffort) {
          existing.targetSpeedMs = 0.0;
        }

        existing.name = r.name;
        existing.lane = resolvedLane;
        existing.watts = r.watts;
        existing.splitSec = r.split > 0 ? r.split : existing.splitSec;
        existing.spm = effectiveStatus == 'abandoned' ? 0.0 : r.spm;
        existing.isMe = isMe;
        existing.isBot = r.isBot;
        existing.status = effectiveStatus;
        if (r.inactivityRemainingSec != null) {
          existing.inactivityRemainingSec = r.inactivityRemainingSec;
          existing.inactivityUpdatedAtSec = nowSec;
        } else if (hasProgress || hasEffort || !widget.isRaceActive || effectiveStatus == 'abandoned' || isFinished) {
          existing.inactivityRemainingSec = null;
          existing.inactivityUpdatedAtSec = null;
        }
        if (hasProgress || hasEffort || !widget.isRaceActive) {
          existing.lastPacketTimeSec = nowSec;
        }
        existing.kayak = kayak;
      }
    }
    _boats.removeWhere((id, boat) {
      if (activeIds.contains(_normId(id))) return false;
      if (widget.isRaceActive &&
          (_isSameUserId(id, widget.myUserId) || boat.status == 'abandoned')) {
        return false;
      }
      return true;
    });

    // Garantir qu'aucun kayak conservé (ex. joueur local ou abandonné absent du dernier paquet)
    // ne partage la même ligne d'eau qu'un autre kayak actif.
    for (final entry in _boats.entries) {
      if (activeIds.contains(_normId(entry.key))) continue;
      final retained = entry.value;
      var safeLane = retained.lane > 0 ? retained.lane : 1;
      if (usedLanes.contains(safeLane)) {
        safeLane = 1;
        while (usedLanes.contains(safeLane)) {
          safeLane++;
        }
        retained.lane = safeLane;
      }
      usedLanes.add(safeLane);
      if (safeLane > maxAssigned) {
        maxAssigned = safeLane;
      }
    }
    _maxLanes = maxAssigned;
  }

  void _onTick(Duration elapsed) {
    final dtRaw = _lastTick == Duration.zero
        ? 0.016
        : (elapsed - _lastTick).inMicroseconds / 1e6;
    _lastTick = elapsed;
    final dt = dtRaw.clamp(0.001, 0.05);
    _elapsed += dt;

    // Surveillance douce du temps de frame + Dynamic Resolution Scaling (DRS 55/58 FPS en mode ULTRA)
    final isUltra = widget.regattaPreferences.quality3D == Regatta3DQuality.ultra;
    _ultraDrs.update(dtRawSec: dtRaw, isUltraActive: isUltra);
    final frameMs = (dtRaw * 1000.0).clamp(4.0, 120.0);
    _avgFrameMs = smoothExp(_avgFrameMs, frameMs, dt, 1.5);
    if (!_autoPerfThrottled && _avgFrameMs > 28.0) {
      _autoPerfThrottled = true;
    } else if (_autoPerfThrottled && _avgFrameMs < 21.0) {
      _autoPerfThrottled = false;
    }

    // Mise à jour en place des pools de particules d'eau
    for (int i = 0; i < _ripplePool.length; i++) {
      _ripplePool[i].step(dt);
    }
    for (int i = 0; i < _splashPool.length; i++) {
      _splashPool[i].step(dt);
    }

    final nowSec = DateTime.now().millisecondsSinceEpoch / 1000.0;
    final raceDist = widget.targetDistance > 0 ? widget.targetDistance.toDouble() : 0.0;

    for (final b in _boats.values) {
      final prevDisplayDist = b.displayDist;
      final step = stepBoatProgression(
        currentDisplayDist: b.displayDist,
        targetPacketDist: b.targetDist,
        currentSpeedMs: b.speedMs,
        targetSpeedMs: b.targetSpeedMs,
        watts: b.watts,
        splitSec: b.splitSec,
        spm: b.spm,
        status: b.status,
        isBot: b.isBot,
        isRaceActive: widget.isRaceActive,
        targetRaceDistance: raceDist,
        timeSincePacketSec: math.max(0.0, nowSec - b.lastPacketTimeSec),
        dt: dt,
      );
      b.displayDist = step.displayDist;
      final accelMs2 = ((step.currentSpeedMs - b.prevSpeedMs) / dt).clamp(-4.0, 4.0);
      b.prevSpeedMs = step.currentSpeedMs;
      b.speedMs = step.currentSpeedMs;

      final launchBoost = computeLaunchBoostFactor(
        currentDisplayDist: b.displayDist,
        targetSpeedMs: b.targetSpeedMs > 0 ? b.targetSpeedMs : b.speedMs,
        isRaceActive: widget.isRaceActive,
        status: b.status,
      );

      final timeSincePacketSec = math.max(0.0, nowSec - b.lastPacketTimeSec);
      final isStrokeActive = b.status != 'abandoned' &&
          b.status != 'finished' &&
          b.status != 'completed' &&
          (b.spm > 1.0 ||
              b.watts > 0 ||
              (b.isMe && widget.myStrokeCount > b.strokeCycle.lastStrokeCount) ||
              (widget.isRaceActive && b.speedMs > 0.35 && timeSincePacketSec < 2.2));

      b.strokeCycle = stepStrokeCycle(
        current: b.strokeCycle,
        spm: b.spm,
        watts: b.watts,
        isActive: isStrokeActive,
        dt: dt,
        strokeCount: b.isMe ? widget.myStrokeCount : null,
        instantForce: b.isMe ? widget.myInstantForce : 0.0,
      );
      b.strokePhase = b.strokeCycle.strokePhaseRad;
      // Effet visuel boost au démarrage : amplifie la poussée et le sillage sur les 18 premiers mètres
      b.driveSurge = (b.strokeCycle.driveSurge + launchBoost * 0.55).clamp(0.0, 1.35);

      // Poussée visuelle immédiate au moment du drive / décollage (s'amortit doucement au recovery)
      final targetSurgeOffset = isStrokeActive
          ? (b.driveSurge * 0.34 + launchBoost * 0.22)
          : 0.0;
      final surgeRate = targetSurgeOffset > b.surgeOffsetX ? 14.0 : 4.2;
      b.surgeOffsetX = smoothExp(b.surgeOffsetX, targetSurgeOffset, dt, surgeRate);
      if (b.surgeOffsetX < 0.002 && targetSurgeOffset == 0.0) {
        b.surgeOffsetX = 0.0;
      }

      // Micro-dynamique naturelle amortie : flottement, tangage (pitch) et roulis (roll)
      final isAbandoned = b.status == 'abandoned';
      final speedRatio = isAbandoned ? 0.0 : (b.speedMs / 5.5).clamp(0.0, 1.0);
      final targetBob = math.sin(_elapsed * 2.1 + b.lane * 1.1) * 0.030 +
          math.sin(_elapsed * 3.6 + b.lane * 0.6) * 0.011 +
          (isStrokeActive ? math.sin(b.strokePhase * 2.0) * 0.020 + b.driveSurge * 0.016 : 0.0);
      final targetPitch = isAbandoned
          ? 0.0
          : (isStrokeActive
              ? (b.driveSurge * 0.048 + accelMs2.clamp(-0.6, 1.2) * 0.015).clamp(-0.025, 0.068)
              : math.sin(_elapsed * 1.45 + b.lane * 0.9) * 0.009);
      final targetRoll = isAbandoned
          ? 0.0
          : (isStrokeActive
              ? math.sin(b.strokePhase) * 0.056 * (0.45 + 0.55 * speedRatio)
              : math.sin(_elapsed * 1.7 + b.lane * 2.1) * 0.015);

      b.bobY = smoothExp(b.bobY, targetBob, dt, 8.0);
      b.pitchRad = smoothExp(b.pitchRad, targetPitch, dt, 6.5);
      b.rollRad = smoothExp(b.rollRad, targetRoll, dt, 7.5);

      // Détection exacte de l'entrée de chaque pale dans l'eau -> onde + éclaboussures poolées
      final tips = computePaddleTips(
        strokePhase: b.strokePhase,
        bobY: b.bobY,
        isAbandoned: isAbandoned,
      );
      final rightInWater = !isAbandoned && isStrokeActive && tips.rightSubmerged;
      final leftInWater = !isAbandoned && isStrokeActive && tips.leftSubmerged;
      final boatX = b.displayDist + b.surgeOffsetX;
      final boatZ = _laneToZ(b.lane, _maxLanes);

      // Gerbe d'écume boost dès que le kayak décolle de la ligne de départ
      if (!isAbandoned && prevDisplayDist < 0.2 && b.displayDist >= 0.2 && launchBoost > 0.5) {
        _spawnBladeImpact(
          x: boatX - 1.4,
          z: boatZ + 0.55,
          sideSign: 1.0,
          intensity: 1.15,
          seed: (b.lane * 23 + 7) & 0xFF,
        );
        _spawnBladeImpact(
          x: boatX - 1.4,
          z: boatZ - 0.55,
          sideSign: -1.0,
          intensity: 1.15,
          seed: (b.lane * 29 + 11) & 0xFF,
        );
      }

      if (rightInWater && !b.prevRightInWater) {
        final intensity = (0.42 + speedRatio * 0.58 + b.driveSurge * 0.25).clamp(0.35, 1.2);
        _spawnBladeImpact(
          x: boatX + tips.tipXRight,
          z: boatZ + tips.tipZRight,
          sideSign: 1.0,
          intensity: intensity,
          seed: (b.lane * 13 + (_elapsed * 100).round()) & 0xFF,
        );
      }
      if (leftInWater && !b.prevLeftInWater) {
        final intensity = (0.42 + speedRatio * 0.58 + b.driveSurge * 0.25).clamp(0.35, 1.2);
        _spawnBladeImpact(
          x: boatX + tips.tipXLeft,
          z: boatZ + tips.tipZLeft,
          sideSign: -1.0,
          intensity: intensity,
          seed: (b.lane * 17 + (_elapsed * 100).round()) & 0xFF,
        );
      }
      b.prevRightInWater = rightInWater;
      b.prevLeftInWater = leftInWater;
    }

    final followId = _resolveFollowedId();
    final followBoat = _boats[followId];

    final currFollowDist = followBoat?.displayDist ?? 0.0;
    if (raceDist > 0 && followBoat != null) {
      if (currFollowDist < raceDist * 0.5 && _finishFxTriggered) {
        _finishFxTriggered = false;
      }
      final followStatus = followBoat.status.trim().toLowerCase();
      final isFollowAbandoned = followStatus == 'abandoned' ||
          followStatus == 'dnf' ||
          followStatus == 'quit' ||
          followStatus == 'cancelled';
      if (widget.allowFinishCelebration &&
          !isFollowAbandoned &&
          !_finishFxTriggered &&
          _prevFollowedDist > 0 &&
          _prevFollowedDist < raceDist &&
          currFollowDist >= raceDist) {
        _finishFxTriggered = true;
        _finishFxRemaining = 3.2;
      }
      _prevFollowedDist = currFollowDist;
    }
    if (_finishFxRemaining > 0) {
      _finishFxRemaining = math.max(0.0, _finishFxRemaining - dt);
    }

    final hasFollowBoat = followBoat != null;
    final justResolvedFollowBoat = hasFollowBoat && !_hadFollowedBoat;
    _hadFollowedBoat = hasFollowBoat;

    final targetX = followBoat?.displayDist ?? 0.0;
    final targetZ = followBoat != null
        ? _laneToZ(followBoat.lane, _maxLanes)
        : (widget.myAssignedLane > 0
            ? _laneToZ(widget.myAssignedLane, _maxLanes)
            : 0.0);

    late double desiredCamX, desiredCamY, desiredCamZ;
    late double desiredLookX, desiredLookY, desiredLookZ;

    switch (widget.regattaPreferences.cameraMode3D) {
      case Regatta3DCameraMode.firstPerson:
        desiredCamX = targetX + 1.05;
        desiredCamY = 1.15;
        desiredCamZ = targetZ;
        desiredLookX = targetX + 35.0;
        desiredLookY = 0.9;
        desiredLookZ = targetZ;
        break;
      case Regatta3DCameraMode.broadcast:
        desiredCamX = targetX - 18.0;
        desiredCamY = 16.5;
        desiredCamZ = targetZ + 30.0;
        desiredLookX = targetX + 16.0;
        desiredLookY = 0.6;
        desiredLookZ = 0.0;
        break;
      case Regatta3DCameraMode.chase:
        desiredCamX = targetX - 11.0;
        desiredCamY = 3.6;
        desiredCamZ = targetZ + 1.6;
        desiredLookX = targetX + 16.0;
        desiredLookY = 0.9;
        desiredLookZ = targetZ;
        break;
    }

    if (!_camInitialized || justResolvedFollowBoat) {
      _camX = desiredCamX;
      _camY = desiredCamY;
      _camZ = desiredCamZ;
      _lookX = desiredLookX;
      _lookY = desiredLookY;
      _lookZ = desiredLookZ;
      _camInitialized = true;
    } else {
      switch (widget.regattaPreferences.cameraMode3D) {
        case Regatta3DCameraMode.firstPerson:
          // Quasi-instantané sur X en 1ère personne pour éviter l'effet élastique,
          // lissage doux sur les axes latéraux/verticaux.
          _camX = smoothExp(_camX, desiredCamX, dt, 35.0);
          _camY = smoothExp(_camY, desiredCamY, dt, 10.0);
          _camZ = smoothExp(_camZ, desiredCamZ, dt, 10.0);
          _lookX = smoothExp(_lookX, desiredLookX, dt, 35.0);
          _lookY = smoothExp(_lookY, desiredLookY, dt, 12.0);
          _lookZ = smoothExp(_lookZ, desiredLookZ, dt, 10.0);
          break;
        case Regatta3DCameraMode.broadcast:
          _camX = smoothExp(_camX, desiredCamX, dt, 5.5);
          _camY = smoothExp(_camY, desiredCamY, dt, 5.5);
          _camZ = smoothExp(_camZ, desiredCamZ, dt, 5.5);
          _lookX = smoothExp(_lookX, desiredLookX, dt, 7.5);
          _lookY = smoothExp(_lookY, desiredLookY, dt, 7.5);
          _lookZ = smoothExp(_lookZ, desiredLookZ, dt, 7.5);
          break;
        case Regatta3DCameraMode.chase:
          _camX = smoothExp(_camX, desiredCamX, dt, 8.5);
          _camY = smoothExp(_camY, desiredCamY, dt, 8.5);
          _camZ = smoothExp(_camZ, desiredCamZ, dt, 8.5);
          _lookX = smoothExp(_lookX, desiredLookX, dt, 11.0);
          _lookY = smoothExp(_lookY, desiredLookY, dt, 11.0);
          _lookZ = smoothExp(_lookZ, desiredLookZ, dt, 11.0);
          break;
      }
    }

    if (mounted) {
      setState(() {});
    }
  }

  static double _laneToZ(int lane, int maxLanes) {
    const laneWidth = 6.5;
    return (lane - 1 - (maxLanes - 1) * 0.5) * laneWidth;
  }

  @override
  Widget build(BuildContext context) {
    final resolvedFollow = _resolveFollowedId();
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onScaleStart: (_) {
        _scaleStartZoom = _zoomLevel;
      },
      onScaleUpdate: (details) {
        if (details.pointerCount >= 2 || (details.scale - 1.0).abs() > 0.01) {
          final nextZoom = (_scaleStartZoom * details.scale).clamp(1.0, 3.0);
          if ((nextZoom - _zoomLevel).abs() > 0.01) {
            setState(() => _zoomLevel = nextZoom);
            widget.onZoomChanged?.call(_zoomLevel);
          }
        }
      },
      child: RepaintBoundary(
        child: CustomPaint(
          size: Size.infinite,
          painter: _Regatta3DPainter(
            boats: _boats.values.toList(growable: false),
            maxLanes: _maxLanes,
            myUserId: widget.myUserId,
            myAssignedLane: widget.myAssignedLane,
            followedUserId: resolvedFollow,
            targetDistance:
                widget.targetDistance > 0 ? widget.targetDistance : 2000,
            prefs: widget.regattaPreferences,
            scenery: widget.scenery,
            finishLabel: widget.finishLabel,
            dnfLabel: widget.dnfLabel,
            finishFxRemaining: _finishFxRemaining,
            zoomLevel: _zoomLevel,
            elapsed: _elapsed,
            camPos: _Vec3(_camX, _camY, _camZ),
            camLook: _Vec3(_lookX, _lookY, _lookZ),
            ripples: _ripplePool,
            droplets: _splashPool,
            perfThrottled: _autoPerfThrottled,
            ultraResources: widget.regattaPreferences.quality3D == Regatta3DQuality.ultra
                ? _ultraResources
                : null,
            waterBrandingCache:
                widget.waterBrandingEnabled ? _waterBrandingCache : null,
            ultraDrsScale: widget.regattaPreferences.quality3D == Regatta3DQuality.ultra
                ? _ultraDrs.resolutionScale
                : 1.0,
            ultraAllowSecondaryFoam: widget.regattaPreferences.quality3D == Regatta3DQuality.ultra
                ? _ultraDrs.allowSecondaryFoamPass
                : false,
          ),
        ),
      ),
    );
  }
}

typedef _Vec3 = Vec3;
typedef _Proj = Proj3D;
typedef _LightingTheme = LightingTheme3D;
typedef _RenderItem = RenderItem3D;

/// Résout la ligne d'eau (1..maxLanes) du joueur connecté pour la mise en évidence 3D.
/// Retourne `null` en mode spectateur pur (aucun bateau joueur ni couloir assigné).
int? resolveHighlightedPlayerLane({
  required int? myBoatLane,
  required int myAssignedLane,
  required int maxLanes,
}) {
  if (maxLanes <= 0) return null;
  if (myBoatLane != null && myBoatLane >= 1) {
    return myBoatLane.clamp(1, maxLanes);
  }
  if (myAssignedLane >= 1) {
    return myAssignedLane.clamp(1, maxLanes);
  }
  return null;
}

class _Regatta3DPainter extends CustomPainter {
  final List<_BoatAnimState> boats;
  final int maxLanes;
  final String myUserId;
  final int myAssignedLane;
  final String followedUserId;
  final int targetDistance;
  final RegattaPreferences prefs;
  final Regatta3DScenery scenery;
  final String finishLabel;
  final String dnfLabel;
  final double finishFxRemaining;
  final double zoomLevel;
  final double elapsed;
  final _Vec3 camPos;
  final _Vec3 camLook;
  final List<WaterRippleParticle> ripples;
  final List<SplashDropParticle> droplets;
  final bool perfThrottled;
  final Ultra3DResourceController? ultraResources;
  final SubmergedWaterBrandingCache? waterBrandingCache;
  final double ultraDrsScale;
  final bool ultraAllowSecondaryFoam;

  late final _Vec3 _forward;
  late final _Vec3 _right;
  late final _Vec3 _up;
  late final double _focal;
  late final Size _size;

  // Pinceaux réutilisés par frame (anti-aliasing explicite, zéro allocation lourde)
  final Paint _fillPaint = Paint()
    ..isAntiAlias = true
    ..style = PaintingStyle.fill;
  final Paint _strokePaint = Paint()
    ..isAntiAlias = true
    ..style = PaintingStyle.stroke;

  _Regatta3DPainter({
    required this.boats,
    required this.maxLanes,
    required this.myUserId,
    this.myAssignedLane = 0,
    required this.followedUserId,
    required this.targetDistance,
    required this.prefs,
    this.scenery = Regatta3DScenery.nature,
    required this.finishLabel,
    this.dnfLabel = 'DNF',
    required this.finishFxRemaining,
    this.zoomLevel = 1.0,
    required this.elapsed,
    required this.camPos,
    required this.camLook,
    required this.ripples,
    required this.droplets,
    this.perfThrottled = false,
    this.ultraResources,
    this.waterBrandingCache,
    this.ultraDrsScale = 1.0,
    this.ultraAllowSecondaryFoam = false,
  });

  _Proj? _project(_Vec3 p) {
    final d = p - camPos;
    final cz = d.dot(_forward);
    if (cz <= 0.35) return null;
    final cx = d.dot(_right);
    final cy = d.dot(_up);
    final scale = _focal / cz;
    final sx = _size.width * 0.5 + cx * scale;
    // En poursuite, le centre optique est remonté pour que le kayak ne passe
    // pas sous le HUD du bas.
    final centerY = prefs.cameraMode3D == Regatta3DCameraMode.chase ? 0.43 : 0.5;
    final sy = _size.height * centerY - cy * scale;
    return _Proj(Offset(sx, sy), cz, scale);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 1 || size.height <= 1) return;
    _size = size;
    _forward = (camLook - camPos).normalized();
    _right = _forward.cross(const _Vec3(0, 1, 0)).normalized();
    _up = _right.cross(_forward).normalized();
    const fovRad = 58.0 * math.pi / 180.0;
    _focal = ((size.height * 0.5) / math.tan(fovRad * 0.5)) * (1.0 + (zoomLevel - 1.0) * 0.6);

    final theme = _LightingTheme.from(prefs.lighting3D, scenery);
    final sceneryRenderer = Regatta3DSceneryRenderer(
      scenery: scenery,
      quality: prefs.quality3D,
      theme: theme,
      project: _project,
      camPos: camPos,
      maxLanes: maxLanes,
      elapsed: elapsed,
      targetDistance: targetDistance.toDouble(),
      perfThrottled: perfThrottled,
    );
    final horizonProj = _project(
      _Vec3(camPos.x + _forward.x * 1200, 0, camPos.z + _forward.z * 1200),
    );
    final horizonY = (horizonProj?.pt.dy ?? size.height * 0.42)
        .clamp(size.height * 0.12, size.height * 0.68);

    // 1. Ciel riche multi-stops, Nuages légers, Étoiles (nuit) & Soleil / Lune
    final skyRect = Rect.fromLTWH(0, 0, size.width, horizonY + 3);
    final skyLower = Color.lerp(theme.skyMid, theme.skyHorizon, 0.58)!;
    _fillPaint.shader = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      stops: const [0.0, 0.42, 0.78, 1.0],
      colors: [theme.skyTop, theme.skyMid, skyLower, theme.skyHorizon],
    ).createShader(skyRect);
    canvas.drawRect(skyRect, _fillPaint);
    _fillPaint.shader = null;

    sceneryRenderer.drawNightSkyExtras(canvas, size, horizonY);
    if (!theme.isNight) {
      _drawSkyClouds(canvas, size, horizonY, theme);
    }

    final sunProj = _project(camPos + theme.sunDir * 800);
    if (sunProj != null && sunProj.pt.dy < horizonY + 48) {
      // Halo atmosphérique large
      final outerHalo = Paint()
        ..isAntiAlias = true
        ..color = theme.sunColor.withOpacity(theme.isNight ? 0.10 : 0.16)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 44);
      canvas.drawCircle(sunProj.pt, theme.isNight ? 54 : 76, outerHalo);

      final sunPaint = Paint()
        ..isAntiAlias = true
        ..color = theme.sunColor.withOpacity(theme.isNight ? 0.24 : 0.34)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 22);
      canvas.drawCircle(sunProj.pt, theme.isNight ? 30 : 42, sunPaint);

      _fillPaint.color = theme.sunColor.withOpacity(0.94);
      canvas.drawCircle(sunProj.pt, theme.isNight ? 13 : 17, _fillPaint);
      if (prefs.quality3D == Regatta3DQuality.ultra && !perfThrottled && !theme.isNight) {
        Ultra3DDetails.sunRays(canvas, size, sunProj.pt, horizonY, theme.sunColor, elapsed);
      }
    }

    // 2. Horizon & Skyline (Montagnes, Paris, New York, Venise, Le Caire, Londres, Istanbul)
    sceneryRenderer.drawHorizonBackdrop(canvas, size, horizonY);

    // 2b. Brume atmosphérique douce à l'horizon (fond les silhouettes lointaines)
    final hazeH = (size.height * 0.11).clamp(24.0, 68.0);
    final hazeRect = Rect.fromLTWH(0, horizonY - hazeH * 0.72, size.width, hazeH);
    _fillPaint.shader = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      stops: const [0.0, 0.62, 1.0],
      colors: [
        theme.fogColor.withOpacity(0.0),
        theme.fogColor.withOpacity(theme.isNight ? 0.34 : 0.52),
        theme.fogColor.withOpacity(0.0),
      ],
    ).createShader(hazeRect);
    canvas.drawRect(hazeRect, _fillPaint);
    _fillPaint.shader = null;

    // 3. Plan d'eau riche (mode ULTRA : rendu optique stable par ville sans shader fragment instable)
    final useUltraWater =
        prefs.quality3D == Regatta3DQuality.ultra && !perfThrottled;
    if (useUltraWater) {
      final ultraWater = Regatta3DWaterUltraRenderer(
        scenery: scenery,
        theme: theme,
        project: _project,
        camPos: camPos,
        maxLanes: maxLanes,
        elapsed: elapsed,
        gpuWaterShader: null,
        drsScale: ultraDrsScale,
      );
      ultraWater.drawUltraWaterSurface(canvas, size, horizonY, sunProj);
    } else {
      final waterRect = Rect.fromLTWH(0, horizonY, size.width, size.height - horizonY);
      final waterHorizonTint = Color.lerp(theme.waterShallow, theme.skyHorizon, theme.isNight ? 0.28 : 0.42)!;
      final waterMid = Color.lerp(theme.waterShallow, theme.waterDeep, 0.52)!;
      _fillPaint.shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        stops: const [0.0, 0.14, 0.48, 1.0],
        colors: [waterHorizonTint, theme.waterShallow, waterMid, theme.waterDeep],
      ).createShader(waterRect);
      canvas.drawRect(waterRect, _fillPaint);
      _fillPaint.shader = null;
    }

    // 3b. Marquage immergé `rowerrace.com` + logo circulaire en filigrane (Option A)
    // Dessiné AVANT `_drawWaterDetails()` pour que vagues, reflets, couloirs et kayaks passent par-dessus.
    if (waterBrandingCache != null && waterBrandingCache!.isReady) {
      drawSubmergedWaterBranding(
        canvas: canvas,
        cache: waterBrandingCache!,
        project: _project,
        camPos: camPos,
        targetDistance: targetDistance,
        maxLanes: maxLanes,
        scenery: scenery,
        theme: theme,
        cameraMode: prefs.cameraMode3D,
        elapsed: elapsed,
        enableRipple:
            prefs.quality3D != Regatta3DQuality.eco && !perfThrottled,
      );
    }

    // 4. Reflets des berges/soleil, lignes de couloirs & ondulations/courants animés
    _drawWaterDetails(
      canvas,
      size,
      horizonY,
      theme,
      sunProj,
      ultraWaterActive: useUltraWater,
    );

    // 4b. Sol continu, berges naturelles (Nature) / quais continus (Delft) et champs de tulipes
    // pour délimiter strictement le plan d'eau sans débordement sous les arbres ou spectateurs.
    sceneryRenderer.drawGroundAndBanks(canvas, size, horizonY);

    // 5. Éléments 3D triés par profondeur (Painter's Algorithm + Frustum Culling strict)
    final boatRenderer = Regatta3DBoatRenderer(
      project: _project,
      theme: theme,
      quality: prefs.quality3D,
      elapsed: elapsed,
      perfThrottled: perfThrottled,
      drsScale: ultraDrsScale,
      allowSecondaryFoam: ultraAllowSecondaryFoam,
    );
    // Effets d'impact des pales (ondes concentriques + gouttelettes poolées) à la surface
    boatRenderer.drawWaterEffects(
      canvas,
      ripples: ripples,
      droplets: droplets,
    );
    final frustum = FrustumCuller3D(
      viewportWidth: size.width,
      viewportHeight: size.height,
    );
    final items = <_RenderItem>[];
    _collectCourseItems(items, theme, frustum: frustum, canvas: canvas);
    sceneryRenderer.collectSceneryItems(items);
    _collectBoatItems(items, boatRenderer, frustum: frustum);

    items.sort((a, b) => b.depth.compareTo(a.depth));
    for (final item in items) {
      item.draw(canvas);
    }

    // 5b. Voile de brouillard exponentiel en altitude (Height Fog ULTRA, sans ray marching)
    if (useUltraWater) {
      final fogBandH = (size.height * 0.14).clamp(28.0, 86.0);
      final fogRect = Rect.fromLTWH(0, horizonY - fogBandH * 0.35, size.width, fogBandH);
      _fillPaint.shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        stops: const [0.0, 0.38, 1.0],
        colors: [
          theme.fogColor.withOpacity(0.0),
          theme.fogColor.withOpacity(theme.isNight ? 0.30 : 0.38),
          theme.fogColor.withOpacity(0.0),
        ],
      ).createShader(fogRect);
      canvas.drawRect(fogRect, _fillPaint);
      _fillPaint.shader = null;
    }

    if (useUltraWater) {
      Ultra3DDetails.vignette(canvas, size, isNight: theme.isNight);
    }

    if (finishFxRemaining > 0) {
      _drawFinishCrossingFx(canvas, size);
    }
  }

  void _drawFinishCrossingFx(Canvas canvas, Size size) {
    // Flash lumineux doré rapide au moment du franchissement (première 0.7s)
    if (finishFxRemaining > 2.5) {
      final flashT = ((finishFxRemaining - 2.5) / 0.7).clamp(0.0, 1.0);
      _fillPaint.color = const Color(0xFFFFD54F).withOpacity(0.28 * flashT);
      canvas.drawRect(Offset.zero & size, _fillPaint);
    }

    // Confettis légers répartis déterministement sans allocations par frame
    const colors = [
      Color(0xFFFFD600),
      Color(0xFF00E5FF),
      Color(0xFFFF4081),
      Color(0xFF69F0AE),
      Color(0xFFFFFFFF),
    ];
    final progress = (3.2 - finishFxRemaining).clamp(0.0, 3.2);
    final fadeOut = (finishFxRemaining / 0.8).clamp(0.0, 1.0);
    const count = 42;
    for (int i = 0; i < count; i++) {
      final seedX = ((i * 73 + 19) % 100) / 100.0;
      final speedY = 0.28 + ((i * 37) % 45) / 100.0;
      final sway = math.sin(progress * 4.2 + i * 1.3) * 16.0;
      final x = seedX * size.width + sway;
      final y = (-0.08 + progress * speedY) * size.height;
      if (y < -12 || y > size.height + 12) continue;

      final w = 5.5 + (i % 3) * 2.0;
      final h = 3.5 + ((i + 1) % 3) * 1.5;
      _fillPaint.color = colors[i % colors.length].withOpacity(0.88 * fadeOut);
      canvas.save();
      canvas.translate(x, y);
      canvas.rotate(progress * (2.5 + (i % 4)) + i);
      canvas.drawRect(Rect.fromCenter(center: Offset.zero, width: w, height: h), _fillPaint);
      canvas.restore();
    }
  }

  void _drawSkyClouds(
    Canvas canvas,
    Size size,
    double horizonY,
    _LightingTheme theme,
  ) {
    final cloudCount = prefs.quality3D == Regatta3DQuality.eco
        ? 3
        : (prefs.quality3D == Regatta3DQuality.ultra ? 8 : 5);
    final baseCloud = theme.isSunset
        ? Color.lerp(const Color(0xFFFFB088), theme.skyHorizon, 0.35)!
        : Colors.white;
    final drift = elapsed * 2.4 + camPos.x * 0.08;

    for (int i = 0; i < cloudCount; i++) {
      final spanW = size.width + 240.0;
      final cx = (((i * 211.0 + drift * (0.4 + (i % 3) * 0.2)) % spanW) - 120.0);
      final cy = horizonY * (0.16 + ((i * 29) % 48) / 100.0);
      final w = 78.0 + (i % 4) * 36.0;
      final h = 11.0 + (i % 3) * 5.0;
      final alpha = (theme.isSunset ? 0.16 : 0.13) + (i % 2) * 0.05;
      _fillPaint.color = baseCloud.withOpacity(alpha);
      canvas.drawOval(Rect.fromCenter(center: Offset(cx, cy), width: w, height: h), _fillPaint);
      canvas.drawOval(
        Rect.fromCenter(center: Offset(cx + w * 0.24, cy - h * 0.18), width: w * 0.65, height: h * 0.85),
        _fillPaint,
      );
      canvas.drawOval(
        Rect.fromCenter(center: Offset(cx - w * 0.22, cy + h * 0.12), width: w * 0.55, height: h * 0.7),
        _fillPaint,
      );
    }
  }

  int? _resolveMyLane() {
    int? myBoatLane;
    for (final b in boats) {
      if (b.isMe || isSameRaceUserId(b.userId, myUserId)) {
        myBoatLane = b.lane;
        break;
      }
    }
    return resolveHighlightedPlayerLane(
      myBoatLane: myBoatLane,
      myAssignedLane: myAssignedLane,
      maxLanes: maxLanes,
    );
  }

  void _drawHighlightedPlayerLane(
    Canvas canvas,
    double horizonY,
    _LightingTheme theme, {
    required int myLane,
    required double startX,
    required double endX,
  }) {
    const laneWidth = 6.5;
    final zLeft = ((myLane - 1) - maxLanes * 0.5) * laneWidth;
    final zRight = (myLane - maxLanes * 0.5) * laneWidth;
    final zCenter = (zLeft + zRight) * 0.5;
    final accent = prefs.myLaneHighlightColor3D;

    final corridorMinX = math.max(0.0, camPos.x - 6.0);
    final corridorMaxX = targetDistance > 0
        ? math.min(targetDistance.toDouble(), endX)
        : endX;
    if (corridorMaxX <= corridorMinX + 0.5) return;

    // 1. Tapis d'eau teinté translucide + bordures lumineuses par tranches de profondeur
    // (garantit un rendu continu sans disparition derrière le near-plane dans tous les modes caméra).
    final sliceCount = prefs.quality3D == Regatta3DQuality.eco
        ? 10
        : (prefs.quality3D == Regatta3DQuality.ultra ? 20 : 14);
    final baseFillOpacity = theme.isNight ? 0.20 : 0.16;
    final glowColor = Color.lerp(accent, Colors.white, 0.35)!;
    final path = Path();
    _strokePaint
      ..shader = null
      ..strokeCap = StrokeCap.round;

    for (int s = 0; s < sliceCount; s++) {
      final t0 = s / sliceCount;
      final t1 = (s + 1) / sliceCount;
      // Répartition quadratique : tranches fines devant la caméra, plus longues vers l'horizon
      final x0 = corridorMinX + (corridorMaxX - corridorMinX) * (t0 * t0);
      final x1 = corridorMinX + (corridorMaxX - corridorMinX) * (t1 * t1);

      final pL0 = _project(_Vec3(x0, 0.015, zLeft));
      final pR0 = _project(_Vec3(x0, 0.015, zRight));
      final pL1 = _project(_Vec3(x1, 0.015, zLeft));
      final pR1 = _project(_Vec3(x1, 0.015, zRight));
      if (pL0 == null || pR0 == null || pL1 == null || pR1 == null) continue;
      if (pL1.pt.dy < horizonY - 2 && pR1.pt.dy < horizonY - 2) continue;

      final midDepth = (pL0.depth + pL1.depth) * 0.5;
      final fade = (1.0 - (midDepth / 220.0)).clamp(0.0, 1.0);
      if (fade <= 0.03) continue;

      path
        ..reset()
        ..moveTo(pL0.pt.dx, pL0.pt.dy)
        ..lineTo(pR0.pt.dx, pR0.pt.dy)
        ..lineTo(pR1.pt.dx, pR1.pt.dy)
        ..lineTo(pL1.pt.dx, pL1.pt.dy)
        ..close();

      _fillPaint
        ..shader = null
        ..color = theme.applyFog(accent, midDepth).withOpacity(baseFillOpacity * fade);
      canvas.drawPath(path, _fillPaint);

      // Halo externe coloré sur les deux lignes latérales du couloir
      final borderFade = (1.0 - (midDepth / 230.0)).clamp(0.0, 1.0);
      _strokePaint
        ..strokeWidth = (pL0.scale * 0.14).clamp(2.2, 5.2)
        ..color = accent.withOpacity((theme.isNight ? 0.36 : 0.28) * borderFade);
      canvas.drawLine(pL0.pt, pL1.pt, _strokePaint);
      canvas.drawLine(pR0.pt, pR1.pt, _strokePaint);

      // Cœur lumineux net sur les deux lignes latérales du couloir
      _strokePaint
        ..strokeWidth = (pL0.scale * 0.055).clamp(1.1, 2.3)
        ..color = glowColor.withOpacity(0.88 * borderFade);
      canvas.drawLine(pL0.pt, pL1.pt, _strokePaint);
      canvas.drawLine(pR0.pt, pR1.pt, _strokePaint);
    }

    // 3. Chevrons directionnels discrets au centre du couloir (Balanced & Ultra)
    if (prefs.quality3D != Regatta3DQuality.eco) {
      const chevronSpacing = 16.0;
      final phaseShift = (elapsed * 3.8) % chevronSpacing;
      final firstChevX =
          (corridorMinX / chevronSpacing).floor() * chevronSpacing + phaseShift;
      _strokePaint.strokeCap = StrokeCap.round;

      for (double cx = firstChevX; cx < corridorMaxX - 2.0; cx += chevronSpacing) {
        if (cx < corridorMinX + 1.5) continue;
        final pTip = _project(_Vec3(cx + 1.65, 0.02, zCenter));
        final pWingL = _project(_Vec3(cx, 0.02, zCenter - 1.45));
        final pWingR = _project(_Vec3(cx, 0.02, zCenter + 1.45));
        if (pTip == null || pWingL == null || pWingR == null) continue;
        if (pTip.pt.dy <= horizonY + 2) continue;

        final fade = (1.0 - (pTip.depth / 150.0)).clamp(0.0, 1.0);
        if (fade <= 0.06) continue;

        _strokePaint
          ..color = Color.lerp(accent, Colors.white, 0.28)!
              .withOpacity((theme.isNight ? 0.34 : 0.26) * fade)
          ..strokeWidth = (pTip.scale * 0.06).clamp(1.0, 2.6);
        canvas.drawLine(pWingL.pt, pTip.pt, _strokePaint);
        canvas.drawLine(pWingR.pt, pTip.pt, _strokePaint);
      }
    }
  }

  void _drawWaterDetails(
    Canvas canvas,
    Size size,
    double horizonY,
    _LightingTheme theme,
    _Proj? sunProj, {
    bool ultraWaterActive = false,
  }) {
    final startX = (camPos.x - 30).floorToDouble();
    final endX = camPos.x + 260;
    final waterH = math.max(1.0, size.height - horizonY);
    final shoreZ = maxLanes * 6.5 * 0.5 + 5.5;

    // 1. Subtils reflets des berges & monuments le long des deux rives (standard / balanced ; Ultra les dessine en haute fidélité)
    if (!ultraWaterActive && prefs.quality3D != Regatta3DQuality.eco) {
      final reflSteps = prefs.quality3D == Regatta3DQuality.ultra ? 16 : 10;
      final baseReflX = (camPos.x / 18.0).floor() * 18.0;
      final bankTone = theme.isNight
          ? (scenery == Regatta3DScenery.london ||
                  scenery == Regatta3DScenery.delft
              ? const Color(0xFFFFD180)
              : const Color(0xFF80D8FF))
          : Color.lerp(theme.waterDeep, theme.mountainColor, 0.55)!;

      for (final side in const [-1.0, 1.0]) {
        for (int i = 0; i < reflSteps; i++) {
          final rx = baseReflX + i * 18.0;
          final rz = side * (shoreZ - 1.8);
          final shimmer = math.sin(elapsed * 2.6 + i * 1.3 + side) * 0.35;
          final pRefl = _project(_Vec3(rx, 0.0, rz + shimmer));
          if (pRefl == null || pRefl.pt.dy <= horizonY + 2) continue;
          final fogFade = (1.0 - (pRefl.depth / 220.0)).clamp(0.0, 1.0);
          final rw = (pRefl.scale * 4.8).clamp(8.0, 62.0);
          final rh = (pRefl.scale * 0.65).clamp(2.0, 11.0);
          _fillPaint.color = bankTone.withOpacity((theme.isNight ? 0.14 : 0.18) * fogFade);
          canvas.drawOval(
            Rect.fromCenter(center: pRefl.pt, width: rw, height: rh),
            _fillPaint,
          );
        }
      }
    }

    // 2. Chemin spéculaire scintillant du soleil / de la lune sur l'eau (remplacé par la version HD en Ultra)
    if (!ultraWaterActive && sunProj != null) {
      final glintRows = prefs.quality3D == Regatta3DQuality.eco
          ? 8
          : (prefs.quality3D == Regatta3DQuality.ultra ? 22 : 14);
      final sunX = sunProj.pt.dx.clamp(size.width * 0.05, size.width * 0.95);
      for (int i = 0; i < glintRows; i++) {
        final t = (i + 0.5) / glintRows;
        final perspectiveT = t * t; // Plus dense vers l'horizon
        final gy = horizonY + 4.0 + perspectiveT * (waterH * 0.72);
        final jitter = math.sin(elapsed * 3.1 + i * 2.17) * (6.0 + perspectiveT * 26.0);
        final gw = (10.0 + perspectiveT * 58.0) * (0.7 + 0.3 * math.sin(elapsed * 4.2 + i));
        final gh = (1.2 + perspectiveT * 2.6).clamp(1.2, 4.0);
        final alpha = ((theme.isNight ? 0.14 : 0.24) * (1.0 - perspectiveT * 0.55)).clamp(0.04, 0.28);
        _fillPaint.color = theme.sunColor.withOpacity(alpha);
        canvas.drawOval(
          Rect.fromCenter(center: Offset(sunX + jitter, gy), width: gw, height: gh),
          _fillPaint,
        );
      }
    }

    // 2b. Vagues légères & filets de vitesse sur l'eau (remplacés par les facettes 3D ombrées en mode Ultra)
    if (!ultraWaterActive) {
      final rippleCount = prefs.quality3D == Regatta3DQuality.eco
          ? 8
          : (prefs.quality3D == Regatta3DQuality.ultra ? 24 : 15);
      final baseWaveX = (camPos.x / 12.0).floor() * 12.0;
      _strokePaint
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 1.1;
      for (int i = 0; i < rippleCount; i++) {
        final wx = baseWaveX + i * 12.0 + ((i % 3) * 3.5);
        final wz = -shoreZ * 0.78 + (((i * 29) % 100) / 100.0) * (shoreZ * 1.56);
        final pW = _project(_Vec3(wx, 0.0, wz));
        if (pW == null || pW.pt.dy <= horizonY + 3) continue;
        final fogFade = (1.0 - (pW.depth / 180.0)).clamp(0.0, 1.0);
        if (fogFade <= 0.05) continue;
        final rippleW = (pW.scale * (0.7 + 0.25 * math.sin(elapsed * 3.0 + i)))
            .clamp(4.0, 26.0);
        final dy = math.sin(elapsed * 2.4 + i * 1.7) * 1.2;
        _strokePaint.color =
            Color.lerp(theme.waterShallow, Colors.white, 0.32)!
                .withOpacity((theme.isNight ? 0.10 : 0.16) * fogFade);
        canvas.drawLine(
          Offset(pW.pt.dx - rippleW, pW.pt.dy + dy),
          Offset(pW.pt.dx + rippleW, pW.pt.dy - dy),
          _strokePaint,
        );
      }
    }

    // 3. Lignes de couloirs avec fondu progressif à l'horizon
    const laneWidth = 6.5;
    final highlightedLane = prefs.highlightMyLane3D ? _resolveMyLane() : null;
    if (highlightedLane != null) {
      _drawHighlightedPlayerLane(
        canvas,
        horizonY,
        theme,
        myLane: highlightedLane,
        startX: startX,
        endX: endX,
      );
    }

    _strokePaint
      ..strokeWidth = 1.15
      ..strokeCap = StrokeCap.butt;

    for (int i = 0; i <= maxLanes; i++) {
      if (highlightedLane != null &&
          (i == highlightedLane - 1 || i == highlightedLane)) {
        // Déjà soulignées avec halo coloré par _drawHighlightedPlayerLane
        continue;
      }
      final z = (i - maxLanes * 0.5) * laneWidth;
      final p1 = _project(_Vec3(math.max(-20.0, startX), 0, z));
      final p2 = _project(_Vec3(endX, 0, z));
      if (p1 != null && p2 != null) {
        final isBorder = i == 0 || i == maxLanes;
        _strokePaint.shader = LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [
            Colors.white.withOpacity(isBorder ? 0.22 : 0.14),
            Colors.white.withOpacity(0.02),
          ],
        ).createShader(Rect.fromPoints(p1.pt, p2.pt));
        canvas.drawLine(p1.pt, p2.pt, _strokePaint);
      }
    }
    _strokePaint.shader = null;

    // 4. Lignes de courant / vitesse longitudinales animées (renforcent l'impression de glisse)
    final streakCount = prefs.quality3D == Regatta3DQuality.eco
        ? 10
        : (prefs.quality3D == Regatta3DQuality.ultra ? 28 : 18);
    final baseStreakX = (camPos.x / 12.0).floor() * 12.0;
    _strokePaint.strokeCap = StrokeCap.round;

    for (int i = 0; i < streakCount; i++) {
      final sx = baseStreakX + i * 11.5 - ((elapsed * 2.2 + i * 3.1) % 11.5);
      final sz = (((i * 23 + 7) % 48) - 24).toDouble();
      final pA = _project(_Vec3(sx, 0.01, sz));
      final pB = _project(_Vec3(sx + 5.2, 0.01, sz));
      if (pA != null && pB != null && pA.pt.dy > horizonY + 2 && pB.pt.dy > horizonY + 2) {
        final fade = (1.0 - (pA.depth / 170.0)).clamp(0.0, 1.0);
        if (fade <= 0.05) continue;
        _strokePaint
          ..color = Colors.white.withOpacity(0.09 * fade)
          ..strokeWidth = (pA.scale * 0.045).clamp(0.7, 1.8);
        canvas.drawLine(pA.pt, pB.pt, _strokePaint);
      }
    }

    // 5. Ondulations transversales & reflets spéculaires animés (remplacés par les facettes 3D en mode Ultra)
    if (!ultraWaterActive) {
      final waveCount = prefs.quality3D == Regatta3DQuality.eco
          ? 16
          : (prefs.quality3D == Regatta3DQuality.ultra ? 40 : 28);

      final baseStep = (camPos.x / 9.0).floor() * 9.0;
      for (int i = 0; i < waveCount; i++) {
        final wx = baseStep + i * 8.5 + math.sin(elapsed * 1.5 + i) * 1.4;
        final wz = ((i * 19 % 52) - 26).toDouble();
        final wy = math.sin(wx * 0.32 + elapsed * 2.1) * 0.035;
        final left = _project(_Vec3(wx, wy, wz - 2.3));
        final right = _project(_Vec3(wx, wy, wz + 2.3));
        if (left != null &&
            right != null &&
            left.pt.dy > horizonY + 1 &&
            right.pt.dy > horizonY + 1) {
          final fade = (1.0 - (left.depth / 210.0)).clamp(0.0, 1.0);
          if (fade <= 0.04) continue;
          _strokePaint
            ..color = Colors.white.withOpacity(0.13 * fade)
            ..strokeWidth = (left.scale * 0.075).clamp(0.8, 2.4);
          canvas.drawLine(left.pt, right.pt, _strokePaint);
          if (i % 3 == 0) {
            _fillPaint.color = theme.sunColor.withOpacity(0.22 * fade);
            canvas.drawOval(
              Rect.fromCenter(
                center: Offset((left.pt.dx + right.pt.dx) * 0.5, left.pt.dy),
                width: (left.scale * 0.62).clamp(3.0, 22.0),
                height: (left.scale * 0.13).clamp(1.2, 3.8),
              ),
              _fillPaint,
            );
          }
        }
      }
    }
  }

  void _collectCourseItems(
    List<_RenderItem> items,
    _LightingTheme theme, {
    required FrustumCuller3D frustum,
    required Canvas canvas,
  }) {
    final minX = math.max(0.0, camPos.x - 20);
    final maxX = math.min(targetDistance.toDouble(), camPos.x + 240);

    // Bouées de couloir tous les 50m (Frustum Culling strict + GPU Instancing par batch en mode ULTRA pour bouées lointaines)
    const laneWidth = 6.5;
    final highlightedLane = prefs.highlightMyLane3D ? _resolveMyLane() : null;
    final useInstancedBuoys =
        prefs.quality3D == Regatta3DQuality.ultra && !perfThrottled;
    final Ultra3DInstancedBatcher? distantBuoyBatch =
        useInstancedBuoys ? Ultra3DInstancedBatcher() : null;

    final firstBuoy = (minX / 50.0).ceil() * 50;
    for (int bx = firstBuoy; bx <= maxX.floor(); bx += 50) {
      final isMajor = bx % 250 == 0;
      for (int i = 0; i <= maxLanes; i += 1) {
        final isMyLaneBorder = highlightedLane != null &&
            (i == highlightedLane - 1 || i == highlightedLane);
        if (!isMajor && !isMyLaneBorder && i.isOdd) continue;
        final bz = (i - maxLanes * 0.5) * laneWidth;
        final proj = _project(_Vec3(bx.toDouble(), 0.12, bz));
        if (!frustum.isProjectedVisible(proj, marginPx: 24.0)) continue;
        final p = proj!;
        final r = (p.scale *
                (isMajor ? 0.24 : (isMyLaneBorder ? 0.20 : 0.16)))
            .clamp(1.8, 10.0);
        final buoyColor = isMyLaneBorder && !isMajor
            ? prefs.myLaneHighlightColor3D
            : (isMajor
                ? const Color(0xFFFFD600)
                : (i == 0 || i == maxLanes
                    ? const Color(0xFFFF5252)
                    : const Color(0xFF00E5FF)));
        // En mode ULTRA, les bouées lointaines (> 75 m) sont regroupées en un seul draw call GPU `drawVertices`
        if (distantBuoyBatch != null && p.depth > 75.0) {
          final fogBuoy = applyExponentialHeightFog(
            baseColor: buoyColor,
            fogColor: theme.fogColor,
            depthM: p.depth,
            heightY: 0.12,
            isNight: theme.isNight,
            maxFog: theme.fogMax,
          );
          distantBuoyBatch.addQuad(
            center: p.pt,
            halfW: r,
            halfH: r,
            color: fogBuoy,
          );
          continue;
        }
        items.add(_RenderItem(p.depth, (canvas) {
          final fogBuoy = useInstancedBuoys
              ? applyExponentialHeightFog(
                  baseColor: buoyColor,
                  fogColor: theme.fogColor,
                  depthM: p.depth,
                  heightY: 0.12,
                  isNight: theme.isNight,
                  maxFog: theme.fogMax,
                )
              : theme.applyFog(buoyColor, p.depth);
          // Subtil reflet de la bouée dans l'eau
          if (p.depth < 120) {
            _fillPaint.color = fogBuoy.withOpacity(isMyLaneBorder ? 0.34 : 0.24);
            canvas.drawOval(
              Rect.fromCenter(
                center: p.pt.translate(0, r * 1.15),
                width: r * (isMyLaneBorder ? 2.1 : 1.8),
                height: r * 0.65,
              ),
              _fillPaint,
            );
          }
          if (isMyLaneBorder && p.depth < 140) {
            _fillPaint.color =
                theme.applyFog(prefs.myLaneHighlightColor3D, p.depth)
                    .withOpacity(0.28);
            canvas.drawCircle(p.pt, r * 1.65, _fillPaint);
          }
          _fillPaint.color = fogBuoy;
          canvas.drawCircle(p.pt, r, _fillPaint);
          _fillPaint.color = Colors.white.withOpacity(0.55);
          canvas.drawCircle(
            p.pt.translate(-r * 0.25, -r * 0.25),
            r * 0.35,
            _fillPaint,
          );
        }));
      }
    }
    if (distantBuoyBatch != null && !distantBuoyBatch.isEmpty) {
      distantBuoyBatch.flush(canvas);
    }

    // Arche Départ (0m) & Arche Arrivée (targetDistance)
    for (final archX in [0.0, targetDistance.toDouble()]) {
      if (archX < camPos.x - 15 || archX > camPos.x + 260) continue;
      final isFinish = archX > 0;
      final halfW = maxLanes * laneWidth * 0.5 + (isFinish ? 4.2 : 3.0);
      final ultraLine =
          prefs.quality3D == Regatta3DQuality.ultra && !perfThrottled;
      if (ultraLine) {
        final mid = _project(_Vec3(archX, 0.05, 0));
        if (mid != null) {
          // Damier sur l'eau, dessiné juste avant les kayaks alignés dessus
          items.add(_RenderItem(mid.depth + 3.0, (canvas) {
            Ultra3DDetails.checkered(
              canvas,
              at: (u, v) => _project(
                _Vec3(archX - 0.7 + 1.4 * v, 0.05, -halfW + 2 * halfW * u),
              )?.pt,
              columns: (halfW * 2 / 0.7).round().clamp(12, 80),
              rows: 2,
              light: theme.applyFog(Colors.white, mid.depth).withOpacity(0.72),
              dark: theme
                  .applyFog(const Color(0xFF111827), mid.depth)
                  .withOpacity(0.62),
            );
          }));
        }
      }
      if (!isFinish) {
        final pBL = _project(_Vec3(archX, 0, -halfW));
        final pBR = _project(_Vec3(archX, 0, halfW));
        final pTL = _project(_Vec3(archX, 6.2, -halfW));
        final pTR = _project(_Vec3(archX, 6.2, halfW));
        if (pBL != null && pBR != null && pTL != null && pTR != null) {
          final avgDepth = (pBL.depth + pBR.depth) * 0.5;
          items.add(_RenderItem(avgDepth, (canvas) {
            _strokePaint
              ..color = theme.applyFog(Colors.white, avgDepth).withOpacity(0.92)
              ..strokeWidth = (pBL.scale * 0.35).clamp(2.0, 9.0)
              ..strokeCap = StrokeCap.round;
            canvas.drawLine(pBL.pt, pTL.pt, _strokePaint);
            canvas.drawLine(pBR.pt, pTR.pt, _strokePaint);

            _strokePaint
              ..color = theme
                  .applyFog(const Color(0xFF00E5FF), avgDepth)
                  .withOpacity(0.90)
              ..strokeWidth = (pBL.scale * 0.9).clamp(4.0, 18.0)
              ..strokeCap = StrokeCap.butt;
            canvas.drawLine(pTL.pt, pTR.pt, _strokePaint);

            if (ultraLine) {
              Ultra3DDetails.checkered(
                canvas,
                at: (u, v) => _project(
                  _Vec3(archX, 5.75 - 0.75 * v, -halfW + 2 * halfW * u),
                )?.pt,
                columns: (halfW * 2 / 0.8).round().clamp(12, 60),
                rows: 2,
                light: theme.applyFog(Colors.white, avgDepth),
                dark: theme.applyFog(const Color(0xFF111827), avgDepth),
              );
              final width = (pBL.scale * 0.35).clamp(2.0, 9.0);
              const cap = Color(0xFF00E5FF);
              Ultra3DDetails.pylonFinish(canvas, pBL.pt, pTL.pt, width, cap);
              Ultra3DDetails.pylonFinish(canvas, pBR.pt, pTR.pt, width, cap);
            }
          }));
        }
      } else {
        // Ligne flottante d'arrivée sur l'eau (bouées rouge/blanc + corde)
        final pWaterL = _project(_Vec3(archX, 0.06, -halfW));
        final pWaterR = _project(_Vec3(archX, 0.06, halfW));
        if (pWaterL != null && pWaterR != null) {
          final waterDepth = (pWaterL.depth + pWaterR.depth) * 0.5;
          items.add(_RenderItem(waterDepth + 0.1, (canvas) {
            _strokePaint
              ..color = theme
                  .applyFog(const Color(0xFFFFFFFF), waterDepth)
                  .withOpacity(0.85)
              ..strokeWidth = (pWaterL.scale * 0.10).clamp(1.2, 3.5)
              ..strokeCap = StrokeCap.round;
            canvas.drawLine(pWaterL.pt, pWaterR.pt, _strokePaint);

            final buoyCount = ((halfW * 2) / 3.2).round().clamp(6, 20);
            for (int i = 0; i <= buoyCount; i++) {
              final bz = -halfW + (halfW * 2) * (i / buoyCount);
              final bp = _project(_Vec3(archX, 0.10, bz));
              if (bp == null) continue;
              final br = (bp.scale * 0.22).clamp(1.8, 6.5);
              final bCol = i.isEven
                  ? const Color(0xFFEF4444)
                  : const Color(0xFFFFFFFF);
              _fillPaint.color = theme.applyFog(bCol, bp.depth);
              canvas.drawCircle(bp.pt, br, _fillPaint);
            }
          }));
        }

        // Grande arche d'arrivée + bandeau suspendu internationalisé + drapeaux
        final pBL = _project(_Vec3(archX, 0, -halfW));
        final pBR = _project(_Vec3(archX, 0, halfW));
        final pTL = _project(_Vec3(archX, 8.2, -halfW));
        final pTR = _project(_Vec3(archX, 8.2, halfW));
        final pBanBL = _project(_Vec3(archX, 5.7, -halfW * 0.94));
        final pBanBR = _project(_Vec3(archX, 5.7, halfW * 0.94));
        final pBanTL = _project(_Vec3(archX, 7.8, -halfW * 0.94));
        final pBanTR = _project(_Vec3(archX, 7.8, halfW * 0.94));

        if (pBL != null &&
            pBR != null &&
            pTL != null &&
            pTR != null &&
            pBanBL != null &&
            pBanBR != null &&
            pBanTL != null &&
            pBanTR != null) {
          final avgDepth = (pBL.depth + pBR.depth) * 0.5;
          items.add(_RenderItem(avgDepth, (canvas) {
            final pillarW = (pBL.scale * 0.52).clamp(3.0, 14.0);
            _strokePaint
              ..color = theme
                  .applyFog(const Color(0xFF0F172A), avgDepth)
                  .withOpacity(0.95)
              ..strokeWidth = pillarW
              ..strokeCap = StrokeCap.butt;
            canvas.drawLine(pBL.pt, pTL.pt, _strokePaint);
            canvas.drawLine(pBR.pt, pTR.pt, _strokePaint);

            // Bandes dorées sur les pylônes
            _strokePaint
              ..color = theme
                  .applyFog(const Color(0xFFFFD600), avgDepth)
                  .withOpacity(0.92)
              ..strokeWidth = (pillarW * 0.55).clamp(1.5, 8.0);
            canvas.drawLine(
              Offset.lerp(pBL.pt, pTL.pt, 0.22)!,
              Offset.lerp(pBL.pt, pTL.pt, 0.36)!,
              _strokePaint,
            );
            canvas.drawLine(
              Offset.lerp(pBR.pt, pTR.pt, 0.22)!,
              Offset.lerp(pBR.pt, pTR.pt, 0.36)!,
              _strokePaint,
            );

            // Drapeaux ondulants au sommet des pylônes
            final wave = math.sin(elapsed * 4.8) * (pTL.scale * 0.25);
            final flagW = (pTL.scale * 1.5).clamp(6.0, 26.0);
            final flagH = (pTL.scale * 0.85).clamp(3.5, 14.0);
            for (final topPt in [pTL.pt, pTR.pt]) {
              final flagPath = Path()
                ..moveTo(topPt.dx, topPt.dy - flagH)
                ..lineTo(topPt.dx + flagW, topPt.dy - flagH * 0.75 + wave)
                ..lineTo(topPt.dx + flagW * 0.85, topPt.dy + wave * 0.6)
                ..lineTo(topPt.dx, topPt.dy)
                ..close();
              _fillPaint.color =
                  theme.applyFog(const Color(0xFFFF3D00), avgDepth);
              canvas.drawPath(flagPath, _fillPaint);
            }

            if (ultraLine) {
              const cap = Color(0xFFFFD600);
              Ultra3DDetails.pylonFinish(canvas, pBL.pt, pTL.pt, pillarW, cap);
              Ultra3DDetails.pylonFinish(canvas, pBR.pt, pTR.pt, pillarW, cap);
              // Frise à damier sous le bandeau d'arrivée
              Ultra3DDetails.checkered(
                canvas,
                at: (u, v) => _project(
                  _Vec3(archX, 5.7 - 0.7 * v, -halfW * 0.94 + 1.88 * halfW * u),
                )?.pt,
                columns: (halfW * 2 / 0.75).round().clamp(12, 64),
                rows: 2,
                light: theme.applyFog(Colors.white, avgDepth),
                dark: theme.applyFog(const Color(0xFF111827), avgDepth),
              );
            }

            // Bandeau suspendu
            final bannerPath = Path()
              ..moveTo(pBanTL.pt.dx, pBanTL.pt.dy)
              ..lineTo(pBanTR.pt.dx, pBanTR.pt.dy)
              ..lineTo(pBanBR.pt.dx, pBanBR.pt.dy)
              ..lineTo(pBanBL.pt.dx, pBanBL.pt.dy)
              ..close();
            _fillPaint.color =
                theme.applyFog(const Color(0xFF0B1933), avgDepth).withOpacity(0.95);
            canvas.drawPath(bannerPath, _fillPaint);

            _strokePaint
              ..color = theme.applyFog(const Color(0xFFFFD600), avgDepth)
              ..style = PaintingStyle.stroke
              ..strokeWidth = (pBanTL.scale * 0.14).clamp(1.2, 4.0);
            canvas.drawPath(bannerPath, _strokePaint);

            // Texte ARRIVÉE / FINISH centré sur le bandeau
            final bannerCenter = Offset(
              (pBanTL.pt.dx + pBanTR.pt.dx + pBanBL.pt.dx + pBanBR.pt.dx) * 0.25,
              (pBanTL.pt.dy + pBanTR.pt.dy + pBanBL.pt.dy + pBanBR.pt.dy) * 0.25,
            );
            final bannerPxH = (pBanBL.pt.dy - pBanTL.pt.dy).abs();
            final fontSize = (bannerPxH * 0.68).clamp(8.0, 32.0);
            if (fontSize >= 8.0) {
              final tp = TextPainter(
                text: TextSpan(
                  text: finishLabel.toUpperCase(),
                  style: TextStyle(
                    color: theme.applyFog(const Color(0xFFFFD600), avgDepth),
                    fontSize: fontSize,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1.8,
                    shadows: const [
                      Shadow(color: Colors.black, blurRadius: 4),
                    ],
                  ),
                ),
                textDirection: TextDirection.ltr,
                maxLines: 1,
              )..layout();
              tp.paint(
                canvas,
                Offset(
                  bannerCenter.dx - tp.width * 0.5,
                  bannerCenter.dy - tp.height * 0.5,
                ),
              );
            }
          }));
        }
      }
    }
  }

  void _collectBoatItems(
    List<_RenderItem> items,
    Regatta3DBoatRenderer boatRenderer, {
    required FrustumCuller3D frustum,
  }) {
    _BoatAnimState? myBoat;
    for (final b in boats) {
      if (b.isMe || isSameRaceUserId(b.userId, myUserId)) {
        myBoat = b;
        break;
      }
    }
    final myDist = myBoat?.displayDist ?? 0.0;
    final nowSec = DateTime.now().millisecondsSinceEpoch / 1000.0;

    // Alignement régate réel : l'étrave du kayak (+2.86m devant le centre géométrique) affleure x = 0.0 au départ
    const double kKayakBowOffsetM = 2.86;
    for (final b in boats) {
      final bz = _RegattaWater3DViewState._laneToZ(b.lane, maxLanes);
      final bx = b.displayDist + b.surgeOffsetX - kKayakBowOffsetM;
      final bob = b.bobY;
      final center = _project(_Vec3(bx, 0.25 + bob, bz));
      if (!frustum.isProjectedVisible(center, marginPx: 140.0)) continue;
      final depth = center!.depth;

      items.add(_RenderItem(depth, (canvas) {
        _drawBoat3D(canvas, boatRenderer, b, bx, bz, bob, myDist, depth, nowSec);
      }));
    }
  }

  void _drawBoat3D(
    Canvas canvas,
    Regatta3DBoatRenderer boatRenderer,
    _BoatAnimState b,
    double bx,
    double bz,
    double bob,
    double myDist,
    double depth,
    double nowSec,
  ) {
    final isAbandoned = b.status == 'abandoned';
    var isBlinking = false;
    var blinkAlpha = 1.0;
    if (!isAbandoned &&
        b.status != 'finished' &&
        b.status != 'completed' &&
        b.inactivityRemainingSec != null) {
      final elapsedSync = b.inactivityUpdatedAtSec != null
          ? math.max(0.0, nowSec - b.inactivityUpdatedAtSec!)
          : 0.0;
      final remSec = math.max(0.0, b.inactivityRemainingSec! - elapsedSync);
      if (remSec <= 10.0) {
        isBlinking = true;
        final urgency = ((10.0 - remSec) / 10.0).clamp(0.0, 1.0);
        final freqHz = 1.2 + urgency * 5.3;
        final pulse = 0.5 + 0.5 * math.sin(nowSec * freqHz * math.pi * 2);
        blinkAlpha = 0.22 + 0.78 * pulse;
      }
    }

    final boatOpacity = isAbandoned ? 0.55 : blinkAlpha;
    final head = boatRenderer.drawKayak3D(
      canvas,
      x: bx,
      z: bz,
      bob: bob,
      attitude: BoatAttitude3D(
        bobY: b.bobY,
        pitchRad: b.pitchRad,
        rollRad: b.rollRad,
      ),
      speedMs: b.speedMs,
      watts: b.watts,
      strokePhase: b.strokePhase,
      driveSurge: b.driveSurge,
      isMe: b.isMe,
      isAbandoned: isAbandoned,
      isBlinking: isBlinking,
      opacity: boatOpacity,
      kayak: b.kayak,
      depth: depth,
    );
    if (head == null) return;

    // Badge flottant au-dessus du kayak (toujours visible si abandonné)
    final hideBadge = !isAbandoned &&
        ((b.isMe && prefs.myNamePosition == KayakNamePosition.none) ||
            (!b.isMe && prefs.opponentNamePosition == KayakNamePosition.none) ||
            (prefs.cameraMode3D == Regatta3DCameraMode.firstPerson &&
                isSameRaceUserId(b.userId, followedUserId)));
    if (!hideBadge) {
      _drawBoatBadge(canvas, b, head, myDist, isAbandoned: isAbandoned);
    }
  }

  void _drawBoatBadge(
    Canvas canvas,
    _BoatAnimState b,
    Offset anchor,
    double myDist, {
    bool isAbandoned = false,
  }) {
    final delta = (b.displayDist - myDist).round();
    final gapStr = b.isMe
        ? ''
        : ' ${delta > 0 ? '+' : ''}${delta}m';
    final label = isAbandoned
        ? '⛔ L${b.lane} ${b.name} · $dnfLabel'
        : 'L${b.lane} ${b.name}$gapStr';

    final tp = TextPainter(
      text: TextSpan(
        text: label,
        style: TextStyle(
          color: isAbandoned ? const Color(0xFFFECACA) : Colors.white,
          fontSize: 10.5,
          fontWeight: FontWeight.w800,
          shadows: const [Shadow(color: Colors.black, blurRadius: 4)],
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout(maxWidth: 220);

    final badgePos = Offset(
      anchor.dx - tp.width * 0.5,
      anchor.dy - tp.height - 10,
    );
    if (badgePos.dx < -80 ||
        badgePos.dx > _size.width + 80 ||
        badgePos.dy < 16 ||
        badgePos.dy > _size.height - 20) {
      return;
    }

    final bgRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(
        badgePos.dx - 7,
        badgePos.dy - 3,
        tp.width + 14,
        tp.height + 6,
      ),
      const Radius.circular(9),
    );
    canvas.drawRRect(
      bgRect,
      Paint()
        ..color = isAbandoned
            ? const Color(0xEB7F1D1D)
            : (b.isMe
                ? const Color(0xD2002036)
                : const Color(0xB808101E)),
    );
    canvas.drawRRect(
      bgRect,
      Paint()
        ..color = isAbandoned
            ? const Color(0xFFEF4444)
            : (b.isMe
                ? const Color(0xFF00E5FF)
                : Colors.white.withOpacity(0.28))
        ..style = PaintingStyle.stroke
        ..strokeWidth = isAbandoned ? 1.4 : 1.0,
    );
    tp.paint(canvas, badgePos);
  }

  @override
  bool shouldRepaint(covariant _Regatta3DPainter oldDelegate) => true;
}

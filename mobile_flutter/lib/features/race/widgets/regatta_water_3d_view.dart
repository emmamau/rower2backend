import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import '../models/live_racer_metric.dart';
import '../models/regatta_preferences.dart';
import 'boat_progression_physics.dart';

/// Vue 3D immersive du plan d'eau rendue nativement en Flutter (CustomPainter 60 FPS)
/// avec projection perspective 3D, sans WebView ni SurfaceView.
class RegattaWater3DView extends StatefulWidget {
  final List<LiveRacerMetric> racers;
  final int targetDistance;
  final String myUserId;
  final String? followedUserId;
  final bool isRaceActive;
  final KayakCustomization myKayakCustomization;
  final RegattaPreferences regattaPreferences;
  final double zoomLevel;
  final ValueChanged<double>? onZoomChanged;
  final VoidCallback onWebGlUnsupported;

  const RegattaWater3DView({
    super.key,
    required this.racers,
    required this.targetDistance,
    required this.myUserId,
    this.followedUserId,
    required this.isRaceActive,
    required this.myKayakCustomization,
    required this.regattaPreferences,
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
    required this.isMe,
    this.isBot = false,
    this.status = 'waiting',
    this.inactivityRemainingSec,
    this.inactivityUpdatedAtSec,
    required this.kayak,
  });
}

class _RegattaWater3DViewState extends State<RegattaWater3DView>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  Duration _lastTick = Duration.zero;
  double _elapsed = 0.0;

  final Map<String, _BoatAnimState> _boats = {};
  int _maxLanes = 8;
  bool _wasParticipantInRace = false;
  late double _zoomLevel;
  double _scaleStartZoom = 1.0;
  double _camX = -10.0;
  double _camY = 3.6;
  double _camZ = 1.6;
  double _lookX = 16.0;
  double _lookY = 0.9;
  double _lookZ = 0.0;
  bool _camInitialized = false;

  @override
  void initState() {
    super.initState();
    _zoomLevel = widget.zoomLevel.clamp(1.0, 3.0);
    _syncBoatsFromWidget();
    _ticker = createTicker(_onTick)..start();
  }

  @override
  void didUpdateWidget(covariant RegattaWater3DView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_isSameUserId(oldWidget.myUserId, widget.myUserId)) {
      _wasParticipantInRace = false;
    }
    if (widget.zoomLevel != oldWidget.zoomLevel) {
      _zoomLevel = widget.zoomLevel.clamp(1.0, 3.0);
    }
    _syncBoatsFromWidget();
  }

  bool _isSameUserId(String a, String b) {
    final ca = a.trim().toLowerCase();
    final cb = b.trim().toLowerCase();
    return ca.isNotEmpty && ca == cb;
  }

  String? _findBoatKey(String? id) {
    if (id == null || id.trim().isEmpty) return null;
    if (_boats.containsKey(id)) return id;
    for (final k in _boats.keys) {
      if (_isSameUserId(k, id)) return k;
    }
    return null;
  }

  String _resolveFollowedId() {
    final selectedKey = _findBoatKey(widget.followedUserId);
    if (selectedKey != null) return selectedKey;
    final activeKey = _findBoatKey(widget.myUserId);
    if (activeKey != null) {
      _wasParticipantInRace = true;
      return activeKey;
    }
    if (_wasParticipantInRace && widget.myUserId.isNotEmpty) {
      return widget.myUserId;
    }
    _BoatAnimState? leader;
    for (final b in _boats.values) {
      if (leader == null || b.displayDist > leader.displayDist) {
        leader = b;
      }
    }
    return leader?.userId ?? widget.myUserId;
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  void _syncBoatsFromWidget() {
    final activeIds = <String>{};
    final usedLanes = <int>{};
    var maxAssigned = 8;

    for (final r in widget.racers) {
      activeIds.add(r.userId);
      final isMe = _isSameUserId(r.userId, widget.myUserId);
      final kayak = isMe
          ? widget.myKayakCustomization
          : KayakCustomization.fromMap(r.kayak);
      final existing = _boats[r.userId];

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
        _boats[r.userId] = _BoatAnimState(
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

        // Protection anti-recul sauf réinitialisation de course
        if (safeRawDist == 0.0 && existing.targetDist > 50.0 && !isFinished) {
          existing.targetDist = 0.0;
          existing.displayDist = 0.0;
          existing.speedMs = 0.0;
          existing.targetSpeedMs = 0.0;
        } else if (isFinished && raceDist > 0) {
          existing.targetDist = raceDist;
          existing.displayDist = raceDist;
          existing.speedMs = 0.0;
          existing.targetSpeedMs = 0.0;
        } else {
          existing.targetDist = raceDist > 0
              ? math.min(raceDist, math.max(existing.targetDist, effectiveDist))
              : math.max(existing.targetDist, effectiveDist);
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
      if (activeIds.contains(id)) return false;
      if (widget.isRaceActive &&
          (_isSameUserId(id, widget.myUserId) || boat.status == 'abandoned')) {
        return false;
      }
      return true;
    });
    if (_findBoatKey(widget.myUserId) != null) {
      _wasParticipantInRace = true;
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

    final nowSec = DateTime.now().millisecondsSinceEpoch / 1000.0;
    final raceDist = widget.targetDistance > 0 ? widget.targetDistance.toDouble() : 0.0;

    for (final b in _boats.values) {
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
      b.speedMs = step.currentSpeedMs;

      if (b.status != 'abandoned' &&
          b.status != 'finished' &&
          b.status != 'completed' &&
          b.spm > 1.0) {
        b.strokePhase += (b.spm / 60.0) * math.pi * 2.0 * dt;
      }
    }

    final followId = _resolveFollowedId();
    final followBoat = _boats[followId];

    final targetX = followBoat?.displayDist ?? 0.0;
    final targetZ = followBoat != null ? _laneToZ(followBoat.lane, _maxLanes) : 0.0;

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
        desiredCamX = targetX - 9.5;
        desiredCamY = 3.6;
        desiredCamZ = targetZ + 1.6;
        desiredLookX = targetX + 16.0;
        desiredLookY = 0.9;
        desiredLookZ = targetZ;
        break;
    }

    if (!_camInitialized) {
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
            followedUserId: resolvedFollow,
            targetDistance:
                widget.targetDistance > 0 ? widget.targetDistance : 2000,
            prefs: widget.regattaPreferences,
            zoomLevel: _zoomLevel,
            elapsed: _elapsed,
            camPos: _Vec3(_camX, _camY, _camZ),
            camLook: _Vec3(_lookX, _lookY, _lookZ),
          ),
        ),
      ),
    );
  }
}

class _Vec3 {
  final double x;
  final double y;
  final double z;
  const _Vec3(this.x, this.y, this.z);

  _Vec3 operator +(_Vec3 o) => _Vec3(x + o.x, y + o.y, z + o.z);
  _Vec3 operator -(_Vec3 o) => _Vec3(x - o.x, y - o.y, z - o.z);
  _Vec3 operator *(double s) => _Vec3(x * s, y * s, z * s);

  double dot(_Vec3 o) => x * o.x + y * o.y + z * o.z;

  _Vec3 cross(_Vec3 o) => _Vec3(
        y * o.z - z * o.y,
        z * o.x - x * o.z,
        x * o.y - y * o.x,
      );

  double get length => math.sqrt(x * x + y * y + z * z);

  _Vec3 normalized() {
    final len = length;
    if (len < 1e-6) return const _Vec3(1, 0, 0);
    return _Vec3(x / len, y / len, z / len);
  }
}

class _Proj {
  final Offset pt;
  final double depth;
  final double scale;
  const _Proj(this.pt, this.depth, this.scale);
}

class _LightingTheme {
  final Color skyTop;
  final Color skyHorizon;
  final Color sunColor;
  final _Vec3 sunDir;
  final Color waterDeep;
  final Color waterShallow;
  final Color mountainColor;
  final Color treeDark;
  final Color treeLight;

  const _LightingTheme({
    required this.skyTop,
    required this.skyHorizon,
    required this.sunColor,
    required this.sunDir,
    required this.waterDeep,
    required this.waterShallow,
    required this.mountainColor,
    required this.treeDark,
    required this.treeLight,
  });

  factory _LightingTheme.from(Regatta3DLighting lighting) {
    switch (lighting) {
      case Regatta3DLighting.morning:
        return _LightingTheme(
          skyTop: const Color(0xFF1B4B7A),
          skyHorizon: const Color(0xFFFFCFA0),
          sunColor: const Color(0xFFFFD59E),
          sunDir: const _Vec3(0.65, 0.24, 0.72).normalized(),
          waterDeep: const Color(0xFF072C44),
          waterShallow: const Color(0xFF17627A),
          mountainColor: const Color(0xFF3E4C63),
          treeDark: const Color(0xFF1A3A2A),
          treeLight: const Color(0xFF2E6342),
        );
      case Regatta3DLighting.sunset:
        return _LightingTheme(
          skyTop: const Color(0xFF1C1438),
          skyHorizon: const Color(0xFFFF7B54),
          sunColor: const Color(0xFFFF8C42),
          sunDir: const _Vec3(0.75, 0.14, -0.64).normalized(),
          waterDeep: const Color(0xFF091A30),
          waterShallow: const Color(0xFF264863),
          mountainColor: const Color(0xFF2D223D),
          treeDark: const Color(0xFF152421),
          treeLight: const Color(0xFF274036),
        );
      case Regatta3DLighting.day:
        return _LightingTheme(
          skyTop: const Color(0xFF0F5EA8),
          skyHorizon: const Color(0xFF9BD4F5),
          sunColor: const Color(0xFFFFF8E7),
          sunDir: const _Vec3(0.55, 0.65, 0.52).normalized(),
          waterDeep: const Color(0xFF053352),
          waterShallow: const Color(0xFF0E7490),
          mountainColor: const Color(0xFF476985),
          treeDark: const Color(0xFF164A2B),
          treeLight: const Color(0xFF287344),
        );
    }
  }
}

class _RenderItem {
  final double depth;
  final void Function(Canvas canvas) draw;
  const _RenderItem(this.depth, this.draw);
}

class _Regatta3DPainter extends CustomPainter {
  final List<_BoatAnimState> boats;
  final int maxLanes;
  final String myUserId;
  final String followedUserId;
  final int targetDistance;
  final RegattaPreferences prefs;
  final double zoomLevel;
  final double elapsed;
  final _Vec3 camPos;
  final _Vec3 camLook;

  late final _Vec3 _forward;
  late final _Vec3 _right;
  late final _Vec3 _up;
  late final double _focal;
  late final Size _size;

  _Regatta3DPainter({
    required this.boats,
    required this.maxLanes,
    required this.myUserId,
    required this.followedUserId,
    required this.targetDistance,
    required this.prefs,
    this.zoomLevel = 1.0,
    required this.elapsed,
    required this.camPos,
    required this.camLook,
  });

  _Proj? _project(_Vec3 p) {
    final d = p - camPos;
    final cz = d.dot(_forward);
    if (cz <= 0.35) return null;
    final cx = d.dot(_right);
    final cy = d.dot(_up);
    final scale = _focal / cz;
    final sx = _size.width * 0.5 + cx * scale;
    final sy = _size.height * 0.5 - cy * scale;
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

    final theme = _LightingTheme.from(prefs.lighting3D);
    final horizonProj = _project(
      _Vec3(camPos.x + _forward.x * 1200, 0, camPos.z + _forward.z * 1200),
    );
    final horizonY = (horizonProj?.pt.dy ?? size.height * 0.42)
        .clamp(size.height * 0.12, size.height * 0.68);

    // 1. Ciel & Soleil
    final skyRect = Rect.fromLTWH(0, 0, size.width, horizonY + 2);
    canvas.drawRect(
      skyRect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [theme.skyTop, theme.skyHorizon],
        ).createShader(skyRect),
    );

    final sunProj = _project(camPos + theme.sunDir * 800);
    if (sunProj != null && sunProj.pt.dy < horizonY + 40) {
      final sunPaint = Paint()
        ..color = theme.sunColor.withOpacity(0.28)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 26);
      canvas.drawCircle(sunProj.pt, 46, sunPaint);
      canvas.drawCircle(
        sunProj.pt,
        18,
        Paint()..color = theme.sunColor.withOpacity(0.92),
      );
    }

    // 2. Montagnes lointaines en silhouette
    _drawDistantMountains(canvas, size, horizonY, theme);

    // 3. Plan d'eau
    final waterRect = Rect.fromLTWH(0, horizonY, size.width, size.height - horizonY);
    canvas.drawRect(
      waterRect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [theme.waterShallow, theme.waterDeep],
        ).createShader(waterRect),
    );

    // 4. Lignes de couloirs & reflets d'eau
    _drawWaterDetails(canvas, size, horizonY, theme);

    // 5. Éléments 3D triés par profondeur (Painter's Algorithm)
    final items = <_RenderItem>[];
    _collectCourseItems(items, theme);
    _collectSceneryItems(items, theme);
    _collectBoatItems(items);

    items.sort((a, b) => b.depth.compareTo(a.depth));
    for (final item in items) {
      item.draw(canvas);
    }
  }

  void _drawDistantMountains(
    Canvas canvas,
    Size size,
    double horizonY,
    _LightingTheme theme,
  ) {
    final path = Path()..moveTo(0, horizonY + 1);
    const steps = 16;
    for (int i = 0; i <= steps; i++) {
      final t = i / steps;
      final x = t * size.width;
      final phase = t * 8.0 + camPos.x * 0.002;
      final h = (math.sin(phase) * 0.5 + 0.5) * 26.0 +
          (math.cos(phase * 2.3) * 0.5 + 0.5) * 14.0;
      path.lineTo(x, horizonY - h);
    }
    path.lineTo(size.width, horizonY + 1);
    path.close();
    canvas.drawPath(
      path,
      Paint()..color = theme.mountainColor.withOpacity(0.65),
    );
  }

  void _drawWaterDetails(
    Canvas canvas,
    Size size,
    double horizonY,
    _LightingTheme theme,
  ) {
    final startX = (camPos.x - 30).floorToDouble();
    final endX = camPos.x + 260;

    // Lignes de couloirs
    const laneWidth = 6.5;
    final lanePaint = Paint()
      ..color = Colors.white.withOpacity(0.14)
      ..strokeWidth = 1.1;

    for (int i = 0; i <= maxLanes; i++) {
      final z = (i - maxLanes * 0.5) * laneWidth;
      final p1 = _project(_Vec3(math.max(-20.0, startX), 0, z));
      final p2 = _project(_Vec3(endX, 0, z));
      if (p1 != null && p2 != null) {
        canvas.drawLine(p1.pt, p2.pt, lanePaint);
      }
    }

    // Vagues & reflets spéculaires animés
    final waveCount = prefs.quality3D == Regatta3DQuality.eco
        ? 14
        : (prefs.quality3D == Regatta3DQuality.ultra ? 36 : 24);
    final wavePaint = Paint()
      ..color = Colors.white.withOpacity(0.12)
      ..strokeCap = StrokeCap.round;
    final glintPaint = Paint()..color = theme.sunColor.withOpacity(0.22);

    final baseStep = (camPos.x / 10.0).floor() * 10.0;
    for (int i = 0; i < waveCount; i++) {
      final wx = baseStep + i * 9.0 + math.sin(elapsed * 1.4 + i) * 1.5;
      final wz = ((i * 19 % 52) - 26).toDouble();
      final wy = math.sin(wx * 0.3 + elapsed * 2.0) * 0.04;
      final left = _project(_Vec3(wx, wy, wz - 2.2));
      final right = _project(_Vec3(wx, wy, wz + 2.2));
      if (left != null &&
          right != null &&
          left.pt.dy > horizonY &&
          right.pt.dy > horizonY) {
        wavePaint.strokeWidth = (left.scale * 0.08).clamp(0.8, 2.5);
        canvas.drawLine(left.pt, right.pt, wavePaint);
        if (i % 3 == 0) {
          canvas.drawOval(
            Rect.fromCenter(
              center: Offset((left.pt.dx + right.pt.dx) * 0.5, left.pt.dy),
              width: (left.scale * 0.6).clamp(3.0, 22.0),
              height: (left.scale * 0.14).clamp(1.2, 4.0),
            ),
            glintPaint,
          );
        }
      }
    }
  }

  void _collectCourseItems(List<_RenderItem> items, _LightingTheme theme) {
    final minX = math.max(0.0, camPos.x - 20);
    final maxX = math.min(targetDistance.toDouble(), camPos.x + 240);

    // Bouées de couloir tous les 50m
    const laneWidth = 6.5;
    final firstBuoy = (minX / 50.0).ceil() * 50;
    for (int bx = firstBuoy; bx <= maxX.floor(); bx += 50) {
      final isMajor = bx % 250 == 0;
      for (int i = 0; i <= maxLanes; i += (isMajor ? 1 : 2)) {
        final bz = (i - maxLanes * 0.5) * laneWidth;
        final proj = _project(_Vec3(bx.toDouble(), 0.12, bz));
        if (proj == null) continue;
        final r = (proj.scale * (isMajor ? 0.24 : 0.16)).clamp(1.8, 10.0);
        final buoyColor = isMajor
            ? const Color(0xFFFFD600)
            : (i == 0 || i == maxLanes
                ? const Color(0xFFFF5252)
                : const Color(0xFF00E5FF));
        items.add(_RenderItem(proj.depth, (canvas) {
          canvas.drawCircle(proj.pt, r, Paint()..color = buoyColor);
          canvas.drawCircle(
            proj.pt.translate(-r * 0.25, -r * 0.25),
            r * 0.35,
            Paint()..color = Colors.white.withOpacity(0.55),
          );
        }));
      }
    }

    // Arche Départ (0m) & Arche Arrivée (targetDistance)
    for (final archX in [0.0, targetDistance.toDouble()]) {
      if (archX < camPos.x - 15 || archX > camPos.x + 260) continue;
      final isFinish = archX > 0;
      final halfW = maxLanes * laneWidth * 0.5 + 3.0;
      final pBL = _project(_Vec3(archX, 0, -halfW));
      final pBR = _project(_Vec3(archX, 0, halfW));
      final pTL = _project(_Vec3(archX, 6.2, -halfW));
      final pTR = _project(_Vec3(archX, 6.2, halfW));
      if (pBL != null && pBR != null && pTL != null && pTR != null) {
        final avgDepth = (pBL.depth + pBR.depth) * 0.5;
        final archColor =
            isFinish ? const Color(0xFFFFD600) : const Color(0xFF00E5FF);
        items.add(_RenderItem(avgDepth, (canvas) {
          final pillarPaint = Paint()
            ..color = Colors.white.withOpacity(0.9)
            ..strokeWidth = (pBL.scale * 0.35).clamp(2.0, 9.0)
            ..strokeCap = StrokeCap.round;
          canvas.drawLine(pBL.pt, pTL.pt, pillarPaint);
          canvas.drawLine(pBR.pt, pTR.pt, pillarPaint);

          final bannerPaint = Paint()
            ..color = archColor.withOpacity(0.88)
            ..strokeWidth = (pBL.scale * 0.9).clamp(4.0, 18.0);
          canvas.drawLine(pTL.pt, pTR.pt, bannerPaint);
        }));
      }
    }
  }

  void _collectSceneryItems(List<_RenderItem> items, _LightingTheme theme) {
    final step = prefs.quality3D == Regatta3DQuality.eco
        ? 36.0
        : (prefs.quality3D == Regatta3DQuality.ultra ? 16.0 : 24.0);
    final startX = ((camPos.x - 20) / step).floor() * step;
    final endX = camPos.x + 220;

    // Arbres sur les berges gauche et droite
    final shoreBaseZ = maxLanes * 6.5 * 0.5 + 8.0;
    for (double tx = startX; tx <= endX; tx += step) {
      for (final side in [-1.0, 1.0]) {
        final tz = side * (shoreBaseZ + ((tx.abs() * 7) % 14));
        final base = _project(_Vec3(tx, 0, tz));
        final top = _project(_Vec3(tx, 7.5 + ((tx.abs() * 3) % 4), tz));
        if (base == null || top == null) continue;
        final h = (base.pt.dy - top.pt.dy).abs();
        if (h < 3) continue;
        items.add(_RenderItem(base.depth, (canvas) {
          final trunkW = (h * 0.11).clamp(1.2, 6.0);
          canvas.drawLine(
            base.pt,
            Offset(base.pt.dx, base.pt.dy - h * 0.32),
            Paint()
              ..color = const Color(0xFF4E342E)
              ..strokeWidth = trunkW,
          );
          final foliage = Path()
            ..moveTo(top.pt.dx, top.pt.dy)
            ..lineTo(base.pt.dx - h * 0.34, base.pt.dy - h * 0.25)
            ..lineTo(base.pt.dx + h * 0.34, base.pt.dy - h * 0.25)
            ..close();
          canvas.drawPath(
            foliage,
            Paint()..color = side > 0 ? theme.treeLight : theme.treeDark,
          );
        }));
      }
    }

    // Oiseaux animés dans le ciel
    if (prefs.quality3D != Regatta3DQuality.eco) {
      final birdCount = prefs.quality3D == Regatta3DQuality.ultra ? 8 : 4;
      for (int i = 0; i < birdCount; i++) {
        final bx = camPos.x + 40 + ((i * 37 + elapsed * 7.5) % 160);
        final by = 11.0 + (i % 3) * 3.0 + math.sin(elapsed * 1.8 + i) * 0.9;
        final bz = -22.0 + (i * 13) % 44;
        final proj = _project(_Vec3(bx, by, bz));
        if (proj == null) continue;
        final span = (proj.scale * 0.7).clamp(4.0, 14.0);
        final flap = math.sin(elapsed * 7.5 + i) * span * 0.45;
        items.add(_RenderItem(proj.depth, (canvas) {
          final p = Path()
            ..moveTo(proj.pt.dx - span, proj.pt.dy - flap)
            ..quadraticBezierTo(
                proj.pt.dx - span * 0.4, proj.pt.dy - span * 0.35, proj.pt.dx, proj.pt.dy)
            ..quadraticBezierTo(
                proj.pt.dx + span * 0.4, proj.pt.dy - span * 0.35, proj.pt.dx + span, proj.pt.dy - flap);
          canvas.drawPath(
            p,
            Paint()
              ..color = Colors.white.withOpacity(0.8)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.6,
          );
        }));
      }
    }
  }

  void _collectBoatItems(List<_RenderItem> items) {
    _BoatAnimState? myBoat;
    for (final b in boats) {
      if (b.userId == myUserId) {
        myBoat = b;
        break;
      }
    }
    final myDist = myBoat?.displayDist ?? 0.0;

    for (final b in boats) {
      final bz = _RegattaWater3DViewState._laneToZ(b.lane, maxLanes);
      final bob = math.sin(elapsed * 2.2 + b.lane) * 0.03 +
          math.sin(b.strokePhase * 2.0) * 0.025;
      final center = _project(_Vec3(b.displayDist, 0.25 + bob, bz));
      if (center == null) continue;

      items.add(_RenderItem(center.depth, (canvas) {
        _drawBoat3D(canvas, b, bz, bob, myDist);
      }));
    }
  }

  void _drawBoat3D(
    Canvas canvas,
    _BoatAnimState b,
    double bz,
    double bob,
    double myDist,
  ) {
    final isAbandoned = b.status == 'abandoned';
    var isBlinking = false;
    var blinkAlpha = 1.0;
    if (!isAbandoned &&
        b.status != 'finished' &&
        b.status != 'completed' &&
        b.inactivityRemainingSec != null) {
      final nowSec = DateTime.now().millisecondsSinceEpoch / 1000.0;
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

    // Sillage V sur l'eau (masqué si abandonné)
    final speedRatio = isAbandoned ? 0.0 : (b.speedMs / 5.5).clamp(0.0, 1.0);
    final stern = _project(_Vec3(b.displayDist - 2.3, 0.03, bz));
    final wakeL = _project(_Vec3(b.displayDist - 6.5 - speedRatio * 5.0, 0.02, bz - 1.2 - speedRatio * 0.9));
    final wakeR = _project(_Vec3(b.displayDist - 6.5 - speedRatio * 5.0, 0.02, bz + 1.2 + speedRatio * 0.9));
    if (!isAbandoned && stern != null && wakeL != null && wakeR != null) {
      final wakePaint = Paint()
        ..color = Colors.white.withOpacity(0.10 + speedRatio * 0.35)
        ..strokeWidth = (stern.scale * 0.14).clamp(1.2, 4.0)
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(stern.pt, wakeL.pt, wakePaint);
      canvas.drawLine(stern.pt, wakeR.pt, wakePaint);
    }

    // Coque du kayak projetée en 3D (proue, flancs, poupe)
    final pBow = _project(_Vec3(b.displayDist + 2.6, 0.22 + bob, bz));
    final pStern = _project(_Vec3(b.displayDist - 2.5, 0.20 + bob, bz));
    final pLeft = _project(_Vec3(b.displayDist + 0.1, 0.24 + bob, bz - 0.36));
    final pRight = _project(_Vec3(b.displayDist + 0.1, 0.24 + bob, bz + 0.36));
    final pDeck = _project(_Vec3(b.displayDist + 0.1, 0.36 + bob, bz));

    if (pBow == null || pStern == null || pLeft == null || pRight == null) {
      return;
    }

    final boatOpacity = isAbandoned ? 0.55 : blinkAlpha;
    final hullPath = Path()
      ..moveTo(pBow.pt.dx, pBow.pt.dy)
      ..lineTo(pLeft.pt.dx, pLeft.pt.dy)
      ..lineTo(pStern.pt.dx, pStern.pt.dy)
      ..lineTo(pRight.pt.dx, pRight.pt.dy)
      ..close();

    final hullColor = isAbandoned ? const Color(0xFFEF4444) : b.kayak.hullColor;
    canvas.drawPath(hullPath, Paint()..color = hullColor.withOpacity(boatOpacity));

    if (!isAbandoned &&
        (b.kayak.pattern == KayakPattern.racingStripe ||
            b.kayak.pattern == KayakPattern.dualTone)) {
      canvas.drawLine(
        pBow.pt,
        pStern.pt,
        Paint()
          ..color = b.kayak.glowColor.withOpacity(0.85 * boatOpacity)
          ..strokeWidth = (pBow.scale * 0.09).clamp(1.2, 4.0),
      );
    }

    canvas.drawPath(
      hullPath,
      Paint()
        ..color = isAbandoned
            ? const Color(0xFFFCA5A5)
            : (isBlinking
                ? const Color(0xFFEF4444)
                : (b.isMe
                    ? const Color(0xFF00E5FF)
                    : Colors.white.withOpacity(0.45)))
        ..style = PaintingStyle.stroke
        ..strokeWidth = (b.isMe || isAbandoned || isBlinking) ? 1.8 : 1.0,
    );

    // Kayakiste (buste + tête)
    final seat = pDeck ??
        _project(_Vec3(b.displayDist, 0.35 + bob, bz)) ??
        pBow;
    final torsoH = (seat.scale * 0.72).clamp(6.0, 42.0);
    final leanX = isAbandoned ? 0.0 : math.sin(b.strokePhase) * torsoH * 0.16;
    final shoulder = Offset(seat.pt.dx + leanX, seat.pt.dy - torsoH * 0.65);
    final head = Offset(shoulder.dx + leanX * 0.3, shoulder.dy - torsoH * 0.28);

    canvas.drawLine(
      seat.pt,
      shoulder,
      Paint()
        ..color = (isAbandoned
                ? const Color(0xFFFCA5A5)
                : (b.isMe ? const Color(0xFF00E5FF) : const Color(0xFFE2E8F0)))
            .withOpacity(boatOpacity)
        ..strokeWidth = (torsoH * 0.34).clamp(3.0, 14.0)
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(
      head,
      (torsoH * 0.20).clamp(2.2, 9.0),
      Paint()..color = (isAbandoned ? const Color(0xFFEF4444) : b.kayak.bladeColor).withOpacity(boatOpacity),
    );

    // Pagaie animée selon la cadence SPM (figée si abandonné)
    final paddleAngle = isAbandoned ? 0.0 : math.sin(b.strokePhase) * 0.75;
    final paddleLen = (torsoH * 1.15).clamp(8.0, 56.0);
    final pEnd1 = Offset(
      shoulder.dx + math.cos(paddleAngle) * paddleLen,
      shoulder.dy + math.sin(paddleAngle) * paddleLen * 0.55,
    );
    final pEnd2 = Offset(
      shoulder.dx - math.cos(paddleAngle) * paddleLen,
      shoulder.dy - math.sin(paddleAngle) * paddleLen * 0.55,
    );
    canvas.drawLine(
      pEnd1,
      pEnd2,
      Paint()
        ..color = Colors.white70.withOpacity(boatOpacity)
        ..strokeWidth = (torsoH * 0.08).clamp(1.0, 3.0),
    );
    final bladeR = (torsoH * 0.14).clamp(1.8, 6.0);
    final bladePaint = Paint()..color = (isAbandoned ? const Color(0xFFEF4444) : b.kayak.bladeColor).withOpacity(boatOpacity);
    canvas.drawCircle(pEnd1, bladeR, bladePaint);
    canvas.drawCircle(pEnd2, bladeR, bladePaint);

    // Badge flottant au-dessus du kayak (toujours visible si abandonné)
    final hideBadge = !isAbandoned &&
        ((b.isMe && prefs.myNamePosition == KayakNamePosition.none) ||
            (!b.isMe && prefs.opponentNamePosition == KayakNamePosition.none) ||
            (prefs.cameraMode3D == Regatta3DCameraMode.firstPerson &&
                b.userId == followedUserId));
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
        ? '⛔ L${b.lane} ${b.name} · Abandonné (DNF)'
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

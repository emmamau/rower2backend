import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../../core/theme/app_theme.dart';
import '../models/live_racer_metric.dart';
import '../models/regatta_preferences.dart';
import 'race_camera.dart';
import 'race_minimap.dart';

enum RaceCanvasMode { followCamera, globalFit }

class RegattaWaterView extends StatefulWidget {
  final List<LiveRacerMetric> racers;
  final int targetDistance;
  final String myUserId;
  final bool isRaceActive;
  final int overtakeThresholdM;
  final bool dynamicLaneMode;
  final double zoomLevel; // 1.0 à 3.0
  final RaceCanvasMode initialCameraMode;
  final KayakCustomization myKayakCustomization;
  final RegattaPreferences regattaPreferences;
  final String? followedUserId;
  final ValueChanged<String>? onFollowedUserChanged;
  final ValueChanged<double>? onZoomChanged;

  const RegattaWaterView({
    super.key,
    required this.racers,
    required this.targetDistance,
    required this.myUserId,
    this.isRaceActive = false,
    this.overtakeThresholdM = 5,
    this.dynamicLaneMode = true,
    this.zoomLevel = 1.0,
    this.initialCameraMode = RaceCanvasMode.followCamera,
    this.myKayakCustomization = const KayakCustomization(),
    this.regattaPreferences = const RegattaPreferences(),
    this.followedUserId,
    this.onFollowedUserChanged,
    this.onZoomChanged,
  });

  @override
  State<RegattaWaterView> createState() => _RegattaWaterViewState();
}

class _RegattaWaterViewState extends State<RegattaWaterView> with SingleTickerProviderStateMixin {
  late final AnimationController _ticker;
  final Map<String, BoatRenderState> _boatsMap = {};
  double _lastTimestamp = 0.0;

  late RaceCanvasMode _cameraMode;
  late bool _dynamicLaneMode;
  late double _zoomLevel;

  String? _followedUserId;
  bool _wasParticipantInRace = false;
  bool _isManualPan = false;
  double _cameraX = -kStartLineOffsetPx;
  double _globalPanOffsetPx = 0.0;
  double _scaleStartZoom = 1.0;
  double _lastCanvasWidth = 360.0;
  double _lastCanvasHeight = 320.0;
  final Map<String, double> _visibleLanePos = {};

  ({List<OffscreenBadge> left, List<OffscreenBadge> right, int hiddenLeft, int hiddenRight})
      _cachedOffscreen = (left: const [], right: const [], hiddenLeft: 0, hiddenRight: 0);
  ({List<OffscreenBadge> top, List<OffscreenBadge> bottom, int hiddenTop, int hiddenBottom})
      _cachedVerticalOffscreen = (top: const [], bottom: const [], hiddenTop: 0, hiddenBottom: 0);
  double _lastOffscreenUpdateSec = 0.0;
  String _lastOffscreenFollowedId = '';
  int _lastOffscreenBoatCount = -1;
  Set<String> _prevLeftIds = const {};
  Set<String> _prevRightIds = const {};

  double _scrollX = 0.0;
  double _maxScrollX = 0.0;
  int _lastUserScrollMs = 0;

  MinimapFrame? _cachedMinimapFrame;
  double _lastMinimapUpdateSec = 0.0;

  static const double _minimapHeight = 40.0;
  static const double _minimapWidth = 38.0;
  static const double _minLaneHeightPx = 46.0;

  final List<Color> _defaultBoatColors = const [
    Color(0xFFFF0055),
    Color(0xFF00F0FF),
    Color(0xFF39FF14),
    Color(0xFFFFE600),
    Color(0xFFFF6600),
    Color(0xFFB026FF),
    Color(0xFF00FF9D),
    Color(0xFFFF3366),
  ];

  @override
  void initState() {
    super.initState();
    _cameraMode = widget.initialCameraMode;
    _dynamicLaneMode = widget.dynamicLaneMode;
    _zoomLevel = widget.zoomLevel.clamp(1.0, 3.0);
    _followedUserId = (widget.followedUserId != null && widget.followedUserId!.isNotEmpty)
        ? widget.followedUserId
        : widget.myUserId;
    _ticker = AnimationController(vsync: this, duration: const Duration(seconds: 1))
      ..repeat();
  }

  @override
  void didUpdateWidget(covariant RegattaWaterView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_isSameUserId(oldWidget.myUserId, widget.myUserId)) {
      _wasParticipantInRace = false;
      if (_isSameUserId(_followedUserId ?? '', oldWidget.myUserId)) {
        _followedUserId = widget.myUserId;
      }
    }
    if (widget.followedUserId != oldWidget.followedUserId) {
      _followedUserId = (widget.followedUserId != null && widget.followedUserId!.isNotEmpty)
          ? widget.followedUserId
          : widget.myUserId;
      _isManualPan = false;
      _globalPanOffsetPx = 0.0;
    }
    if (widget.zoomLevel != oldWidget.zoomLevel) {
      _zoomLevel = widget.zoomLevel.clamp(1.0, 3.0);
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  int get _effectiveTargetDistance => widget.targetDistance > 0 ? widget.targetDistance : 2000;

  double get _effectivePxPerMeter {
    // En mode caméra suiveuse, le zoom ajuste l'échelle métrique (x1 = 10 px/m mobile-friendly, x3 = 30 px/m)
    return 10.0 * _zoomLevel;
  }

  String? _findBoatKey(String? id) {
    if (id == null || id.trim().isEmpty) return null;
    if (_boatsMap.containsKey(id)) return id;
    for (final k in _boatsMap.keys) {
      if (_isSameUserId(k, id)) return k;
    }
    return null;
  }

  /// Cible par défaut (parité front web) : kayak choisi, sinon mon kayak (participant),
  /// sinon le leader (spectateur uniquement). Ne jamais basculer sur le leader si participant.
  String get _effectiveFollowedId {
    final selectedKey = _findBoatKey(_followedUserId);
    if (selectedKey != null) return selectedKey;
    final activeKey = _findBoatKey(widget.myUserId);
    if (activeKey != null) {
      _wasParticipantInRace = true;
      return activeKey;
    }
    if (_wasParticipantInRace && widget.myUserId.isNotEmpty) {
      return widget.myUserId;
    }
    BoatRenderState? leader;
    for (final b in _boatsMap.values) {
      if (leader == null || b.currentDisplayDist > leader.currentDisplayDist) {
        leader = b;
      }
    }
    return leader?.userId ?? widget.myUserId;
  }

  void _recenterOnMyBoat() {
    setState(() {
      _followedUserId = widget.myUserId;
      _isManualPan = false;
      _globalPanOffsetPx = 0.0;
    });
    widget.onFollowedUserChanged?.call('');
  }

  void _selectFollowedRacer(String userId) {
    setState(() {
      _followedUserId = userId;
      _isManualPan = false;
      _globalPanOffsetPx = 0.0;
    });
    widget.onFollowedUserChanged?.call(_isSameUserId(userId, widget.myUserId) ? '' : userId);
  }

  void _stepZoom(double delta) {
    setState(() {
      _zoomLevel = (_zoomLevel + delta).clamp(1.0, 3.0);
      if (_zoomLevel <= 1.0) {
        _globalPanOffsetPx = 0.0;
      }
    });
    widget.onZoomChanged?.call(_zoomLevel);
  }

  bool _isSameUserId(String a, String b) {
    final ca = a.trim().toLowerCase();
    final cb = b.trim().toLowerCase();
    return ca.isNotEmpty && ca == cb;
  }

  double _computeFtmsTargetSpeedMs({
    required int watts,
    required int split,
    required double spm,
    double? speedMs,
    required String status,
    required bool isBot,
  }) {
    if (status == 'finished' || status == 'completed' || status == 'abandoned') {
      return 0.0;
    }
    if (speedMs != null && speedMs.isFinite && speedMs > 0) {
      return speedMs.clamp(0.0, 8.33);
    }
    if (watts > 0) {
      return math.min(8.33, math.pow(math.min(1200, watts) / 2.80, 1.0 / 3.0).toDouble());
    }
    if ((isBot || spm > 0) && split >= 60 && split <= 360) {
      return math.min(8.33, 500.0 / split);
    }
    return 0.0;
  }

  void _syncRacers() {
    final activeIds = <String>{};
    final nowSec = DateTime.now().millisecondsSinceEpoch / 1000.0;
    final targetDist = widget.targetDistance.toDouble();

    for (int i = 0; i < widget.racers.length; i++) {
      final r = widget.racers[i];
      activeIds.add(r.userId);

      final safeRawDist = r.exactDist.isFinite ? math.max(0.0, r.exactDist) : 0.0;
      final clamped = targetDist > 0 ? math.min(targetDist, safeRawDist) : safeRawDist;
      final isFinished = r.status == 'finished' ||
          r.status == 'completed' ||
          (targetDist > 0 && clamped >= targetDist);
      final effectiveDist = isFinished && targetDist > 0 ? targetDist : clamped;
      final assigned = r.lane > 0 ? r.lane : (i + 1);
      final targetSpeedMs = isFinished
          ? 0.0
          : _computeFtmsTargetSpeedMs(
              watts: r.watts,
              split: r.split,
              spm: r.spm,
              speedMs: r.speedMs,
              status: r.status,
              isBot: r.isBot,
            );

      if (!_boatsMap.containsKey(r.userId)) {
        _boatsMap[r.userId] = BoatRenderState(
          userId: r.userId,
          name: r.name,
          lane: assigned,
          assignedLane: assigned,
          dynamicLaneIndex: math.max(0, assigned - 1),
          currentLaneIndex: (assigned - 1).toDouble(),
          currentDisplayDist: effectiveDist,
          targetPacketDist: effectiveDist,
          currentSpeedMs: targetSpeedMs,
          targetSpeedMs: targetSpeedMs,
          lastPacketTimeSec: nowSec,
          splitSec: r.split > 0 ? r.split : 120,
          watts: r.watts,
          spm: r.spm,
          status: isFinished ? 'finished' : r.status,
          ready: r.ready,
          connectionState: r.connectionState,
          isBot: r.isBot,
          isPaired: r.isPaired,
          inactivityRemainingSec: r.inactivityRemainingSec,
          inactivityUpdatedAtSec: r.inactivityRemainingSec != null ? nowSec : null,
          kayak: r.kayak,
        );
      } else {
        final b = _boatsMap[r.userId]!;
        b.name = r.name;
        b.lane = assigned;
        b.assignedLane = assigned;
        b.status = isFinished ? 'finished' : r.status;
        b.ready = r.ready;
        b.connectionState = r.connectionState;
        b.isBot = r.isBot;
        b.isPaired = r.isPaired;
        b.kayak = r.kayak;

        final prevTargetDist = b.targetPacketDist;
        final dtPacketSec = math.max(0.05, nowSec - b.lastPacketTimeSec);

        // Protection anti-recul sauf réinitialisation de course
        if (safeRawDist == 0.0 && b.targetPacketDist > 50.0 && !isFinished) {
          b.targetPacketDist = 0.0;
          b.currentDisplayDist = 0.0;
          b.currentSpeedMs = 0.0;
          b.targetSpeedMs = 0.0;
        } else if (isFinished && targetDist > 0) {
          b.targetPacketDist = targetDist;
          b.currentDisplayDist = targetDist;
          b.currentSpeedMs = 0.0;
          b.targetSpeedMs = 0.0;
        } else {
          b.targetPacketDist = targetDist > 0
              ? math.min(targetDist, math.max(b.targetPacketDist, effectiveDist))
              : math.max(b.targetPacketDist, effectiveDist);
        }

        final packetDeltaM = math.max(0.0, b.targetPacketDist - prevTargetDist);
        final packetHasProgress = packetDeltaM > 0.01;
        final packetHasFtmsEffort =
            r.watts > 0 || r.spm > 0 || (r.speedMs != null && r.speedMs! > 0);

        if (isFinished) {
          b.targetSpeedMs = 0.0;
          b.currentSpeedMs = 0.0;
        } else if (targetSpeedMs > 0) {
          b.targetSpeedMs = targetSpeedMs;
        } else if (packetHasProgress && dtPacketSec <= 4.0) {
          b.targetSpeedMs = math.min(8.33, packetDeltaM / dtPacketSec);
        } else if (!packetHasFtmsEffort) {
          b.targetSpeedMs = 0.0;
        }

        b.splitSec = r.split > 0 ? r.split : b.splitSec;
        b.watts = r.watts;
        b.spm = r.spm;
        if (r.inactivityRemainingSec != null) {
          b.inactivityRemainingSec = r.inactivityRemainingSec;
          b.inactivityUpdatedAtSec = nowSec;
        } else if (packetHasProgress ||
            packetHasFtmsEffort ||
            !widget.isRaceActive ||
            isFinished ||
            r.status == 'abandoned') {
          b.inactivityRemainingSec = null;
          b.inactivityUpdatedAtSec = null;
        }
        if (packetHasProgress || packetHasFtmsEffort || !widget.isRaceActive) {
          b.lastPacketTimeSec = nowSec;
        }
      }
    }

    // Parité front web : ne jamais supprimer le kayak du joueur actif ni un kayak abandonné pendant une course active
    _boatsMap.removeWhere((id, boat) {
      if (activeIds.contains(id)) return false;
      if (widget.isRaceActive &&
          (_isSameUserId(id, widget.myUserId) || boat.status == 'abandoned')) {
        return false;
      }
      return true;
    });
    _visibleLanePos.removeWhere((id, _) => !_boatsMap.containsKey(id));
    if (_findBoatKey(widget.myUserId) != null) {
      _wasParticipantInRace = true;
    }
  }

  ({List<BoatRenderState> visible, int hiddenAbove, int hiddenBelow}) _computeVisibleWindow(
    List<BoatRenderState> allBoats,
    String followedId,
    double availableH,
  ) {
    if (allBoats.isEmpty) {
      return (visible: const [], hiddenAbove: 0, hiddenBelow: 0);
    }

    final bool raceStarted = widget.isRaceActive ||
        allBoats.any(
          (b) =>
              b.status == 'racing' ||
              b.status == 'in_progress' ||
              b.status == 'completed' ||
              b.status == 'finished' ||
              b.currentDisplayDist > 0 ||
              b.targetPacketDist > 0,
        );

    final List<BoatRenderState> candidates;
    if (widget.regattaPreferences.showAllLanes || !raceStarted) {
      candidates = List<BoatRenderState>.from(allBoats);
    } else {
      candidates = allBoats.where((b) {
        if (_isSameUserId(b.userId, widget.myUserId) || _isSameUserId(b.userId, followedId)) {
          return true;
        }
        final isDisconnected =
            b.connectionState.toUpperCase() == 'DISCONNECTED' || b.status == 'disconnected';
        if (isDisconnected) return false;
        final isActive =
            b.currentDisplayDist > 0 ||
            b.targetPacketDist > 0 ||
            b.watts > 0 ||
            b.spm > 0 ||
            b.status == 'racing' ||
            b.status == 'in_progress' ||
            b.status == 'completed' ||
            b.status == 'finished' ||
            b.status == 'abandoned';
        return isActive;
      }).toList();
    }

    if (_dynamicLaneMode) {
      candidates.sort((a, b) {
        final cmp = a.dynamicLaneIndex.compareTo(b.dynamicLaneIndex);
        if (cmp != 0) return cmp;
        final distCmp = b.currentDisplayDist.compareTo(a.currentDisplayDist);
        if (distCmp != 0) return distCmp;
        return a.assignedLane.compareTo(b.assignedLane);
      });
    } else {
      candidates.sort((a, b) {
        final cmp = a.assignedLane.compareTo(b.assignedLane);
        if (cmp != 0) return cmp;
        return a.userId.compareTo(b.userId);
      });
    }

    if (widget.regattaPreferences.showAllLanes) {
      return (visible: candidates, hiddenAbove: 0, hiddenBelow: 0);
    }

    final maxVisible = (availableH / _minLaneHeightPx).floor().clamp(3, 7);
    if (candidates.length <= maxVisible) {
      return (visible: candidates, hiddenAbove: 0, hiddenBelow: 0);
    }

    int anchorIdx = candidates.indexWhere((b) => _isSameUserId(b.userId, followedId));
    if (anchorIdx < 0) {
      anchorIdx = candidates.indexWhere((b) => _isSameUserId(b.userId, widget.myUserId));
    }
    if (anchorIdx < 0) anchorIdx = 0;

    final half = maxVisible ~/ 2;
    final start = (anchorIdx - half).clamp(0, candidates.length - maxVisible);
    final end = start + maxVisible;
    return (
      visible: candidates.sublist(start, end),
      hiddenAbove: start,
      hiddenBelow: candidates.length - end,
    );
  }

  void _updateDynamicLanes() {
    if (_boatsMap.length <= 1) return;

    final boatsList = _boatsMap.values.toList();
    final laneIndexSet = boatsList.map((b) => b.dynamicLaneIndex).toSet();

    if (laneIndexSet.length != boatsList.length) {
      boatsList.sort((a, b) {
        final isFinA = (a.status == 'finished' || a.status == 'completed') ? 1 : 0;
        final isFinB = (b.status == 'finished' || b.status == 'completed') ? 1 : 0;
        if (isFinA != isFinB) return isFinB - isFinA;
        if ((b.currentDisplayDist - a.currentDisplayDist).abs() > 0.1) {
          return b.currentDisplayDist.compareTo(a.currentDisplayDist);
        }
        return a.assignedLane.compareTo(b.assignedLane);
      });
      for (int i = 0; i < boatsList.length; i++) {
        boatsList[i].dynamicLaneIndex = i;
      }
      return;
    }

    boatsList.sort((a, b) => a.dynamicLaneIndex.compareTo(b.dynamicLaneIndex));
    final overtakeThresholdM = math.max(1, widget.overtakeThresholdM).toDouble();

    for (int i = boatsList.length - 2; i >= 0; i--) {
      final topBoat = boatsList[i];
      final botBoat = boatsList[i + 1];

      final topFinished = topBoat.status == 'finished' || topBoat.status == 'completed';
      final botFinished = botBoat.status == 'finished' || botBoat.status == 'completed';

      bool shouldSwap = false;
      if (botFinished && !topFinished) {
        shouldSwap = true;
      } else if (!topFinished || !botFinished) {
        if (botBoat.currentDisplayDist >= topBoat.currentDisplayDist + overtakeThresholdM) {
          shouldSwap = true;
        }
      }

      if (shouldSwap) {
        final tempLane = topBoat.dynamicLaneIndex;
        topBoat.dynamicLaneIndex = botBoat.dynamicLaneIndex;
        botBoat.dynamicLaneIndex = tempLane;
        boatsList[i] = botBoat;
        boatsList[i + 1] = topBoat;
      }
    }
  }

  void _updatePhysics(double deltaT) {
    if (_dynamicLaneMode && _boatsMap.length > 1) {
      _updateDynamicLanes();
    }

    final nowSec = DateTime.now().millisecondsSinceEpoch / 1000.0;
    final targetDist = widget.targetDistance.toDouble();

    for (final b in _boatsMap.values) {
      final targetLaneIdx = _dynamicLaneMode
          ? b.dynamicLaneIndex.toDouble()
          : (b.assignedLane - 1).toDouble();

      final diffY = targetLaneIdx - b.currentLaneIndex;
      if (diffY.abs() < 0.005) {
        b.currentLaneIndex = targetLaneIdx;
      } else {
        b.currentLaneIndex += diffY * math.min(1.0, deltaT * 3.5);
      }

      final isFinished = b.status == 'finished' ||
          b.status == 'completed' ||
          (targetDist > 0 && b.targetPacketDist >= targetDist);
      if (isFinished) {
        if (targetDist > 0) {
          b.targetPacketDist = targetDist;
          b.currentDisplayDist = targetDist;
          b.currentSpeedMs = 0.0;
          b.targetSpeedMs = 0.0;
        }
        continue;
      }

      if (deltaT <= 0) continue;

      final prevDisplay = b.currentDisplayDist;
      final diff = b.targetPacketDist - b.currentDisplayDist;
      final timeSincePacketSec = math.max(0.0, nowSec - b.lastPacketTimeSec);

      double desiredSpeedMs = b.targetSpeedMs > 0
          ? b.targetSpeedMs
          : _computeFtmsTargetSpeedMs(
              watts: b.watts,
              split: b.splitSec,
              spm: b.spm,
              status: b.status,
              isBot: b.isBot,
            );

      // Si la course n'a pas encore démarré et la distance cible est 0, rester immobile sur la ligne
      if (!widget.isRaceActive && b.targetPacketDist <= 0) {
        b.currentSpeedMs = 0.0;
        b.currentDisplayDist = 0.0;
        continue;
      }

      // Décélération hydrodynamique douce après 4.0s de silence paquet
      if (!b.isBot && timeSincePacketSec > 4.0) {
        final silenceOverSec = timeSincePacketSec - 4.0;
        desiredSpeedMs *= math.exp(-silenceOverSec * 0.75);
      }

      // Projection cinématique FTMS entre paquets (dead-reckoning)
      final maxProjectionSec = b.isBot ? 10.0 : 4.5;
      final projectedElapsedSec = math.min(maxProjectionSec, timeSincePacketSec);
      final projectedTargetDist = targetDist > 0
          ? math.min(targetDist, b.targetPacketDist + desiredSpeedMs * projectedElapsedSec)
          : b.targetPacketDist + desiredSpeedMs * projectedElapsedSec;
      final trackingErrorM = projectedTargetDist - b.currentDisplayDist;

      final maxLeadOverProjectedM = math.max(2.0, desiredSpeedMs * 0.8);
      double effectiveTargetSpeedMs = desiredSpeedMs;

      if (trackingErrorM > 0) {
        if (effectiveTargetSpeedMs > 0) {
          final catchupBoost =
              math.min(effectiveTargetSpeedMs * 0.85 + 2.5, trackingErrorM * 1.35);
          effectiveTargetSpeedMs += catchupBoost;
        } else if (diff > 0) {
          effectiveTargetSpeedMs = math.max(0.35, math.min(8.0, diff * 2.2));
        }
      } else if (trackingErrorM < 0) {
        final leadM = -trackingErrorM;
        if (leadM >= maxLeadOverProjectedM) {
          effectiveTargetSpeedMs = 0.0;
        } else {
          final leadRatio = leadM / maxLeadOverProjectedM;
          effectiveTargetSpeedMs *= math.max(0.15, 1.0 - leadRatio * 0.85);
        }
      }

      // Inertie hydrodynamique sur la vitesse (filtre passe-bas continu)
      final currentSpeed = b.currentSpeedMs.isFinite ? b.currentSpeedMs : effectiveTargetSpeedMs;
      final speedResponseRate = effectiveTargetSpeedMs >= currentSpeed ? 6.5 : 4.5;
      final alphaSpeed = 1.0 - math.exp(-speedResponseRate * deltaT);
      b.currentSpeedMs =
          math.max(0.0, currentSpeed + (effectiveTargetSpeedMs - currentSpeed) * alphaSpeed);

      double nextDist = b.currentDisplayDist + b.currentSpeedMs * deltaT;

      if (diff > 0 && diff <= 0.02 && desiredSpeedMs <= 0.05) {
        nextDist = b.targetPacketDist;
        b.currentSpeedMs = 0.0;
      }

      if (targetDist > 0 && b.targetPacketDist < targetDist) {
        final preFinishCap = math.max(b.targetPacketDist, targetDist - 0.2);
        nextDist = math.min(nextDist, preFinishCap);
      }

      // Règle d'or : le kayak ne recule jamais sur l'eau
      b.currentDisplayDist = math.max(prevDisplay, nextDist);

      if (targetDist > 0 && b.currentDisplayDist > targetDist) {
        b.currentDisplayDist = targetDist;
      }
    }

    // Mise à jour fluide de la caméra suiveuse
    if (_cameraMode == RaceCanvasMode.followCamera && !_isManualPan) {
      final followed = _boatsMap[_effectiveFollowedId];
      final followedDist = followed?.currentDisplayDist ?? 0.0;
      final isVertical = _lastCanvasHeight > _lastCanvasWidth;
      final targetCam = computeFollowCameraTarget(
        followedDist,
        _effectiveTargetDistance.toDouble(),
        isVertical ? _lastCanvasHeight : _lastCanvasWidth,
        pxPerMeter: _effectivePxPerMeter,
      );
      _cameraX = smoothCameraX(_cameraX, targetCam, deltaT);
    }
  }

  void _updateVisibleLanePositions(List<BoatRenderState> visibleBoats, double deltaT) {
    final visibleIds = <String>{};
    for (int i = 0; i < visibleBoats.length; i++) {
      final b = visibleBoats[i];
      visibleIds.add(b.userId);
      final target = i.toDouble();
      final current = _visibleLanePos[b.userId];
      if (current == null || (target - current).abs() < 0.005) {
        _visibleLanePos[b.userId] = target;
      } else {
        _visibleLanePos[b.userId] = current + (target - current) * math.min(1.0, deltaT * 3.5);
      }
    }
    _visibleLanePos.removeWhere((id, _) => !visibleIds.contains(id));
  }

  @override
  Widget build(BuildContext context) {
    _syncRacers();

    final isFollow = _cameraMode == RaceCanvasMode.followCamera;
    final showRecenter = (isFollow || _zoomLevel > 1.0) &&
        (_isManualPan || (_followedUserId != null && _followedUserId!.isNotEmpty && !_isSameUserId(_followedUserId!, widget.myUserId)));

    return LayoutBuilder(
      builder: (context, constraints) {
        _lastCanvasWidth = math.max(120.0, constraints.maxWidth);
        _lastCanvasHeight = math.max(120.0, constraints.maxHeight);

        return AnimatedBuilder(
          animation: _ticker,
          builder: (context, _) {
            final now = DateTime.now().millisecondsSinceEpoch / 1000.0;
            final deltaT = _lastTimestamp == 0.0 ? 0.016 : math.min(0.1, now - _lastTimestamp);
            _lastTimestamp = now;

            _updatePhysics(deltaT);

            final allBoats = _boatsMap.values.toList();
            final targetDist = _effectiveTargetDistance;
            final pxPerM = _effectivePxPerMeter;
            final followedId = _effectiveFollowedId;
            final followedBoat = _boatsMap[followedId];
            final followedDist = followedBoat?.currentDisplayDist ?? 0.0;

            final isVertical = _lastCanvasHeight > _lastCanvasWidth;
            final topExtra = (isFollow && !isVertical) ? _minimapHeight : 0.0;
            final topMargin = topExtra + 52.0;
            const bottomMargin = 20.0;
            final availableH = math.max(40.0, _lastCanvasHeight - topMargin - bottomMargin);
            final window = isVertical
                ? (visible: List<BoatRenderState>.from(allBoats)
                    ..sort((a, b) => _dynamicLaneMode
                        ? a.dynamicLaneIndex.compareTo(b.dynamicLaneIndex)
                        : a.assignedLane.compareTo(b.assignedLane)),
                    hiddenAbove: 0,
                    hiddenBelow: 0)
                : _computeVisibleWindow(allBoats, followedId, availableH);
            final visibleBoats = window.visible;
            _updateVisibleLanePositions(visibleBoats, deltaT);

            final waterW = math.max(60.0, _lastCanvasWidth - (isVertical && isFollow ? _minimapWidth : 0.0));
            final verticalLaneW = math.max(_minLaneHeightPx, (waterW - 24.0) / math.max(1, visibleBoats.length));
            if (isVertical) {
              final totalTrackW = 24.0 + visibleBoats.length * verticalLaneW;
              _maxScrollX = math.max(0.0, totalTrackW - waterW);
              _scrollX = _scrollX.clamp(0.0, _maxScrollX);
              final nowMs = DateTime.now().millisecondsSinceEpoch;
              if (_maxScrollX > 0 && nowMs - _lastUserScrollMs > 3500) {
                final targetIdx = visibleBoats.indexWhere((b) => b.userId == followedId);
                if (targetIdx >= 0) {
                  final lanePos = _visibleLanePos[visibleBoats[targetIdx].userId] ?? targetIdx.toDouble();
                  final targetCenterX = 12.0 + (lanePos + 0.5) * verticalLaneW;
                  final desired = (targetCenterX - waterW / 2.0).clamp(0.0, _maxScrollX);
                  _scrollX += (desired - _scrollX) * 0.08;
                }
              }
            } else {
              _maxScrollX = 0.0;
              _scrollX = 0.0;
            }

            // Calcul fluide du décalage en mode Globale zoomée (> x1)
            if (!isFollow) {
              if (_zoomLevel <= 1.0) {
                _globalPanOffsetPx = 0.0;
              } else {
                final baseSpan = isVertical
                    ? math.max(120.0, _lastCanvasHeight - 86.0)
                    : math.max(80.0, _lastCanvasWidth - 86.0);
                final maxGlobalOffset = math.max(0.0, baseSpan * (_zoomLevel - 1.0));
                if (!_isManualPan) {
                  final progress = (followedDist / targetDist).clamp(0.0, 1.0);
                  final boatPosInZoomed = progress * baseSpan * _zoomLevel;
                  final desired = (boatPosInZoomed - baseSpan * 0.5).clamp(0.0, maxGlobalOffset);
                  _globalPanOffsetPx += (desired - _globalPanOffsetPx) * math.min(1.0, deltaT * 7.0);
                }
                _globalPanOffsetPx = _globalPanOffsetPx.clamp(0.0, maxGlobalOffset);
              }
            }

            final visRange = visibleRangeM(
              _cameraX,
              isVertical ? _lastCanvasHeight : _lastCanvasWidth,
              pxPerMeter: pxPerM,
            );
            if (_cachedMinimapFrame == null ||
                (now - _lastMinimapUpdateSec) >= 0.16 ||
                followedId != _lastOffscreenFollowedId ||
                allBoats.length != _lastOffscreenBoatCount) {
              _lastMinimapUpdateSec = now;
              _cachedMinimapFrame = MinimapFrame(
                racers: [
                  for (int i = 0; i < allBoats.length; i++)
                    MinimapRacer(
                      userId: allBoats[i].userId,
                      name: allBoats[i].name,
                      dist: allBoats[i].currentDisplayDist,
                      color: _defaultBoatColors[math.max(0, allBoats[i].assignedLane - 1) % _defaultBoatColors.length],
                      isSelf: allBoats[i].userId == widget.myUserId,
                    ),
                ],
                targetDistance: targetDist,
                followedId: followedId,
                viewStartM: visRange.startM,
                viewEndM: visRange.endM,
              );
            }
            final minimapFrame = _cachedMinimapFrame!;

            if (!isFollow) {
              _cachedOffscreen = (left: const [], right: const [], hiddenLeft: 0, hiddenRight: 0);
              _cachedVerticalOffscreen = (top: const [], bottom: const [], hiddenTop: 0, hiddenBottom: 0);
              _prevLeftIds = const {};
              _prevRightIds = const {};
            } else if ((now - _lastOffscreenUpdateSec) >= 0.30 ||
                followedId != _lastOffscreenFollowedId ||
                allBoats.length != _lastOffscreenBoatCount) {
              _lastOffscreenUpdateSec = now;
              _lastOffscreenFollowedId = followedId;
              _lastOffscreenBoatCount = allBoats.length;
              final candidates = [
                for (final b in allBoats)
                  OffscreenCandidate(userId: b.userId, name: b.name, dist: b.currentDisplayDist),
              ];
              if (isVertical) {
                _cachedVerticalOffscreen = computeVerticalOffscreenBadges(
                  candidates,
                  followedId,
                  followedDist,
                  _cameraX,
                  _lastCanvasHeight,
                  pxPerMeter: pxPerM,
                );
              } else {
                _cachedOffscreen = computeOffscreenBadges(
                  candidates,
                  followedId,
                  followedDist,
                  _cameraX,
                  _lastCanvasWidth,
                  pxPerMeter: pxPerM,
                  previouslyLeftIds: _prevLeftIds,
                  previouslyRightIds: _prevRightIds,
                );
                _prevLeftIds = _cachedOffscreen.left.map((b) => b.userId).toSet();
                _prevRightIds = _cachedOffscreen.right.map((b) => b.userId).toSet();
              }
            }
            final offscreen = _cachedOffscreen;
            final verticalOffscreen = _cachedVerticalOffscreen;

            return Stack(
              children: [
                // 1. Plan d'eau 2D avec panoramique tactile en mode follow_camera & tap-to-follow
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (details) {
                    final localPos = details.localPosition;
                    final boatCount = math.max(1, visibleBoats.length);
                    BoatRenderState? hitBoat;
                    double bestDist = 44.0;
                    if (isVertical) {
                      for (int i = 0; i < visibleBoats.length; i++) {
                        final b = visibleBoats[i];
                        final lanePos = _visibleLanePos[b.userId] ?? i.toDouble();
                        final bx = 12.0 + (lanePos + 0.5) * verticalLaneW - _scrollX;
                        final baseTrackH = math.max(120.0, _lastCanvasHeight - 86.0);
                        final zoomedTrackH = baseTrackH * _zoomLevel;
                        final by = isFollow
                            ? boatScreenY(b.currentDisplayDist, _cameraX, _lastCanvasHeight, pxPerMeter: pxPerM) + 22.0
                            : (_lastCanvasHeight - 44.0) +
                                _globalPanOffsetPx -
                                zoomedTrackH *
                                    math.min(1.0, math.max(0.0, b.currentDisplayDist / targetDist)) +
                                22.0;
                        final d = (Offset(bx, by) - localPos).distance;
                        if (d < bestDist) {
                          bestDist = d;
                          hitBoat = b;
                        }
                      }
                    } else {
                      final laneH = availableH / boatCount;
                      final baseTrackW = math.max(80.0, _lastCanvasWidth - 86.0);
                      final zoomedTrackW = baseTrackW * _zoomLevel;
                      for (int i = 0; i < visibleBoats.length; i++) {
                        final b = visibleBoats[i];
                        final lanePos = _visibleLanePos[b.userId] ?? i.toDouble();
                        final by = topMargin + (lanePos + 0.5) * laneH;
                        final bx = isFollow
                            ? boatScreenX(b.currentDisplayDist, _cameraX, pxPerMeter: pxPerM)
                            : (54.0 - _globalPanOffsetPx + zoomedTrackW * math.min(1.0, math.max(0.0, b.currentDisplayDist / targetDist)));
                        final d = (Offset(bx, by) - localPos).distance;
                        if (d < bestDist) {
                          bestDist = d;
                          hitBoat = b;
                        }
                      }
                    }
                    if (hitBoat != null) {
                      _selectFollowedRacer(hitBoat.userId);
                    }
                  },
                  onScaleStart: (details) {
                    _scaleStartZoom = _zoomLevel;
                    if (details.pointerCount == 1) {
                      if (isVertical && !isFollow && _maxScrollX > 0) {
                        _lastUserScrollMs = DateTime.now().millisecondsSinceEpoch;
                      } else if ((isFollow || _zoomLevel > 1.0) && !_isManualPan) {
                        setState(() => _isManualPan = true);
                      }
                    }
                  },
                  onScaleUpdate: (details) {
                    if (details.pointerCount >= 2 || (details.scale - 1.0).abs() > 0.01) {
                      final nextZoom = (_scaleStartZoom * details.scale).clamp(1.0, 3.0);
                      if ((nextZoom - _zoomLevel).abs() > 0.01) {
                        setState(() {
                          _zoomLevel = nextZoom;
                          if (_zoomLevel <= 1.0) _globalPanOffsetPx = 0.0;
                        });
                        widget.onZoomChanged?.call(_zoomLevel);
                      }
                    }
                    final delta = details.focalPointDelta;
                    if (delta == Offset.zero) return;
                    if (isFollow) {
                      if (isVertical) {
                        final minCam = minCameraX();
                        final maxCam = maxCameraX(
                          targetDist.toDouble(),
                          _lastCanvasHeight,
                          pxPerMeter: pxPerM,
                        );
                        _cameraX = clampDouble(_cameraX + delta.dy, minCam, maxCam);
                        if (_maxScrollX > 0) {
                          _lastUserScrollMs = DateTime.now().millisecondsSinceEpoch;
                          _scrollX = (_scrollX - delta.dx).clamp(0.0, _maxScrollX);
                        }
                      } else {
                        final minCam = minCameraX();
                        final maxCam = maxCameraX(
                          targetDist.toDouble(),
                          _lastCanvasWidth,
                          pxPerMeter: pxPerM,
                        );
                        _cameraX = clampDouble(_cameraX - delta.dx, minCam, maxCam);
                      }
                    } else if (_zoomLevel > 1.0) {
                      if (!_isManualPan) {
                        setState(() => _isManualPan = true);
                      }
                      if (isVertical) {
                        final baseTrackH = math.max(120.0, _lastCanvasHeight - 86.0);
                        final maxGlobalOffset = math.max(0.0, baseTrackH * (_zoomLevel - 1.0));
                        _globalPanOffsetPx = (_globalPanOffsetPx + delta.dy).clamp(0.0, maxGlobalOffset);
                        if (_maxScrollX > 0) {
                          _lastUserScrollMs = DateTime.now().millisecondsSinceEpoch;
                          _scrollX = (_scrollX - delta.dx).clamp(0.0, _maxScrollX);
                        }
                      } else {
                        final baseTrackW = math.max(80.0, _lastCanvasWidth - 86.0);
                        final maxGlobalOffset = math.max(0.0, baseTrackW * (_zoomLevel - 1.0));
                        _globalPanOffsetPx = (_globalPanOffsetPx - delta.dx).clamp(0.0, maxGlobalOffset);
                      }
                    } else if (isVertical && _maxScrollX > 0) {
                      _lastUserScrollMs = DateTime.now().millisecondsSinceEpoch;
                      _scrollX = (_scrollX - delta.dx).clamp(0.0, _maxScrollX);
                    }
                  },
                  child: RepaintBoundary(
                    child: CustomPaint(
                      size: Size.infinite,
                      painter: _RegattaCustomPainter(
                      boats: visibleBoats,
                      visibleLanePositions: Map<String, double>.from(_visibleLanePos),
                      targetDistance: targetDist,
                      myUserId: widget.myUserId,
                      followedUserId: followedId,
                      cameraMode: _cameraMode,
                      cameraX: _cameraX,
                      globalPanOffsetPx: _globalPanOffsetPx,
                      pxPerMeter: pxPerM,
                      zoomLevel: _zoomLevel,
                      topExtraPadding: (isFollow && !isVertical) ? _minimapHeight : 0.0,
                      isVertical: isVertical,
                      scrollX: _scrollX,
                      nowSec: now,
                      defaultColors: _defaultBoatColors,
                      myKayakCustomization: widget.myKayakCustomization,
                      regattaPreferences: widget.regattaPreferences,
                    ),
                  ),
                  ),
                ),

                // 2. Mini-map tactique (en haut en paysage, sur le bord droit en portrait)
                if (isFollow && !isVertical)
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: RaceMinimap(
                      frame: minimapFrame,
                      heightPx: _minimapHeight,
                      onRacerSelect: _selectFollowedRacer,
                    ),
                  ),
                if (isFollow && isVertical)
                  Positioned(
                    top: 0,
                    bottom: 0,
                    right: 0,
                    child: RaceMinimap(
                      frame: minimapFrame,
                      vertical: true,
                      widthPx: _minimapWidth,
                      onRacerSelect: _selectFollowedRacer,
                    ),
                  ),

                // 3. Barre d'outils compacte en haut à gauche (Mode Caméra, Couloirs, Zoom)
                Positioned(
                  top: (isFollow && !isVertical ? _minimapHeight : 0.0) + 8,
                  left: 8,
                  right: (isFollow && isVertical ? _minimapWidth : 0.0) + 8,
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          _OverlayPillButton(
                            icon: isFollow ? '📹' : '🗺️',
                            label: isFollow ? 'Caméra' : 'Globale',
                            active: isFollow,
                            onTap: () {
                              setState(() {
                                _cameraMode = isFollow ? RaceCanvasMode.globalFit : RaceCanvasMode.followCamera;
                                _isManualPan = false;
                              });
                            },
                          ),
                          _OverlayPillButton(
                            icon: _dynamicLaneMode ? '⚡' : '⚓',
                            label: _dynamicLaneMode ? 'Dynamique' : 'Fixe',
                            active: _dynamicLaneMode,
                            onTap: () => setState(() => _dynamicLaneMode = !_dynamicLaneMode),
                          ),
                          _ZoomPillControl(
                            zoomLevel: _zoomLevel,
                            onZoomOut: _zoomLevel > 1.0 ? () => _stepZoom(-0.5) : null,
                            onZoomIn: _zoomLevel < 3.0 ? () => _stepZoom(0.5) : null,
                          ),
                        ],
                      ),
                      if (showRecenter)
                        _OverlayPillButton(
                          icon: '🎯',
                          label: 'Recentrer',
                          active: true,
                          highlightBorder: true,
                          onTap: _recenterOnMyBoat,
                        ),
                    ],
                  ),
                ),

                // 4. Badges hors-champ à gauche (mode follow_camera paysage)
                if (isFollow && !isVertical && offscreen.left.isNotEmpty)
                  Positioned(
                    left: 8,
                    bottom: 12,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final b in offscreen.left)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: _OffscreenBadgeChip(
                              label: b.label,
                              onTap: () => _selectFollowedRacer(b.userId),
                            ),
                          ),
                        if (offscreen.hiddenLeft > 0)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: _OffscreenBadgeChip(label: '+${offscreen.hiddenLeft} autres'),
                          ),
                      ],
                    ),
                  ),

                // 5. Badges hors-champ à droite (mode follow_camera paysage)
                if (isFollow && !isVertical && offscreen.right.isNotEmpty)
                  Positioned(
                    right: 8,
                    bottom: 12,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final b in offscreen.right)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: _OffscreenBadgeChip(
                              label: b.label,
                              onTap: () => _selectFollowedRacer(b.userId),
                            ),
                          ),
                        if (offscreen.hiddenRight > 0)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: _OffscreenBadgeChip(label: '+${offscreen.hiddenRight} autres'),
                          ),
                      ],
                    ),
                  ),

                // 4b. Badges hors-champ haut/bas (mode follow_camera portrait vertical)
                if (isFollow && isVertical && verticalOffscreen.top.isNotEmpty)
                  Positioned(
                    top: 52,
                    left: 8,
                    right: _minimapWidth + 8,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final b in verticalOffscreen.top)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: _OffscreenBadgeChip(
                              label: b.label,
                              onTap: () => _selectFollowedRacer(b.userId),
                            ),
                          ),
                      ],
                    ),
                  ),
                if (isFollow && isVertical && verticalOffscreen.bottom.isNotEmpty)
                  Positioned(
                    bottom: 28,
                    left: 8,
                    right: _minimapWidth + 8,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final b in verticalOffscreen.bottom)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: _OffscreenBadgeChip(
                              label: b.label,
                              onTap: () => _selectFollowedRacer(b.userId),
                            ),
                          ),
                      ],
                    ),
                  ),

                // 6. Indicateurs discrets des lignes masquées (haut / bas)
                if (window.hiddenAbove > 0)
                  Positioned(
                    top: topMargin - 20,
                    right: 10,
                    child: IgnorePointer(
                      child: _OffscreenBadgeChip(
                        label: '▲ +${window.hiddenAbove} ${window.hiddenAbove > 1 ? 'autres' : 'autre'}',
                      ),
                    ),
                  ),
                if (window.hiddenBelow > 0)
                  Positioned(
                    bottom: 6,
                    left: 0,
                    right: 0,
                    child: IgnorePointer(
                      child: Center(
                        child: _OffscreenBadgeChip(
                          label: '▼ +${window.hiddenBelow} ${window.hiddenBelow > 1 ? 'autres' : 'autre'}',
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        );
      },
    );
  }
}

class _OverlayPillButton extends StatelessWidget {
  final String icon;
  final String label;
  final bool active;
  final bool highlightBorder;
  final VoidCallback onTap;

  const _OverlayPillButton({
    required this.icon,
    required this.label,
    required this.active,
    this.highlightBorder = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xCC060D1D),
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: highlightBorder
                  ? AppColors.yellow
                  : (active ? AppColors.cyan.withOpacity(0.7) : Colors.white24),
              width: highlightBorder ? 1.4 : 1.0,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(icon, style: const TextStyle(fontSize: 12)),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  color: highlightBorder ? AppColors.yellow : (active ? AppColors.cyan : Colors.white70),
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ZoomPillControl extends StatelessWidget {
  final double zoomLevel;
  final VoidCallback? onZoomOut;
  final VoidCallback? onZoomIn;

  const _ZoomPillControl({
    required this.zoomLevel,
    required this.onZoomOut,
    required this.onZoomIn,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xCC060D1D),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white24),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: onZoomOut,
            borderRadius: const BorderRadius.horizontal(left: Radius.circular(18)),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
              child: Text(
                '−',
                style: TextStyle(
                  color: onZoomOut != null ? Colors.white : Colors.white24,
                  fontSize: 12,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
          ),
          Text(
            'x${zoomLevel.toStringAsFixed(zoomLevel % 1 == 0 ? 0 : 1)}',
            style: TextStyle(
              color: zoomLevel > 1.0 ? AppColors.cyan : Colors.white70,
              fontSize: 11,
              fontWeight: FontWeight.w800,
              fontFamily: 'monospace',
            ),
          ),
          InkWell(
            onTap: onZoomIn,
            borderRadius: const BorderRadius.horizontal(right: Radius.circular(18)),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
              child: Text(
                '+',
                style: TextStyle(
                  color: onZoomIn != null ? Colors.white : Colors.white24,
                  fontSize: 12,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _OffscreenBadgeChip extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;

  const _OffscreenBadgeChip({required this.label, this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xD9060D1D),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.cyan.withOpacity(0.5)),
          ),
          child: Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 10,
              fontWeight: FontWeight.w700,
              fontFamily: 'monospace',
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ),
    );
  }
}

class _RegattaCustomPainter extends CustomPainter {
  static final Map<String, TextPainter> _textCache = {};

  static TextPainter _cachedText(String key, String text, TextStyle style) {
    final existing = _textCache[key];
    if (existing != null) return existing;
    if (_textCache.length > 160) {
      for (final old in _textCache.values) {
        old.dispose();
      }
      _textCache.clear();
    }
    final tp = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
    )..layout();
    _textCache[key] = tp;
    return tp;
  }

  final List<BoatRenderState> boats;
  final Map<String, double> visibleLanePositions;
  final int targetDistance;
  final String myUserId;
  final String followedUserId;
  final RaceCanvasMode cameraMode;
  final double cameraX;
  final double globalPanOffsetPx;
  final double pxPerMeter;
  final double zoomLevel;
  final double topExtraPadding;
  final bool isVertical;
  final double scrollX;
  final double nowSec;
  final List<Color> defaultColors;
  final KayakCustomization myKayakCustomization;
  final RegattaPreferences regattaPreferences;

  _RegattaCustomPainter({
    required this.boats,
    required this.visibleLanePositions,
    required this.targetDistance,
    required this.myUserId,
    required this.followedUserId,
    required this.cameraMode,
    required this.cameraX,
    this.globalPanOffsetPx = 0.0,
    required this.pxPerMeter,
    required this.zoomLevel,
    required this.topExtraPadding,
    this.isVertical = false,
    this.scrollX = 0.0,
    required this.nowSec,
    required this.defaultColors,
    required this.myKayakCustomization,
    required this.regattaPreferences,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // 1. Fond plan d'eau dégradé sombre
    final bgPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0xFF0D1E3D), Color(0xFF060D1D)],
      ).createShader(Rect.fromLTWH(0, 0, w, h));
    canvas.drawRect(Rect.fromLTWH(0, 0, w, h), bgPaint);

    if (isVertical) {
      _paintVerticalPortrait(canvas, size);
      return;
    }

    final boatCount = math.max(1, boats.length);
    final topMargin = topExtraPadding + 52.0;
    const bottomMargin = 20.0;
    final availableH = math.max(40.0, h - topMargin - bottomMargin);
    final laneH = availableH / boatCount;

    if (cameraMode == RaceCanvasMode.followCamera) {
      _paintFollowCamera(canvas, size, boatCount, topMargin, laneH);
    } else {
      _paintGlobalFit(canvas, size, boatCount, topMargin, laneH);
    }
  }

  void _paintFollowCamera(Canvas canvas, Size size, int boatCount, double topMargin, double laneH) {
    final w = size.width;
    final vis = visibleRangeM(cameraX, w, marginPx: 80, pxPerMeter: pxPerMeter);

    final startScreenX = boatScreenX(0, cameraX, pxPerMeter: pxPerMeter);
    final finishScreenX = boatScreenX(targetDistance.toDouble(), cameraX, pxPerMeter: pxPerMeter);
    final waterLeft = math.max(0.0, startScreenX);
    final waterRight = math.min(w, finishScreenX);

    // Fond de couloir du coureur connecté / actif (Or/Ambre) ou suivi
    _drawLandscapeLaneHighlights(canvas, boatCount, topMargin, laneH, 0.0, w);

    // Repères de distance tous les 100 m & panneaux marquants tous les 500 m
    final markerPaint = Paint()
      ..color = const Color(0x2800F0FF)
      ..strokeWidth = 1.0;

    final marks100 = multiplesInRange(kDistanceMarkM, vis.startM, vis.endM, targetDistance);
    for (final m in marks100) {
      final sx = boatScreenX(m.toDouble(), cameraX, pxPerMeter: pxPerMeter);
      if (sx < -20 || sx > w + 20) continue;

      final isSign = m % kSignMarkM == 0 && m > 0 && m < targetDistance;
      canvas.drawLine(
        Offset(sx, topMargin),
        Offset(sx, topMargin + boatCount * laneH),
        isSign ? (Paint()..color = const Color(0x5500F0FF)..strokeWidth = 1.5) : markerPaint,
      );

      final tp = _cachedText(
        'm100_${m}_$isSign',
        '${m}m',
        TextStyle(
          color: isSign ? AppColors.yellow : const Color(0xBB00F0FF),
          fontSize: isSign ? 11 : 10,
          fontWeight: FontWeight.w800,
          fontFamily: 'monospace',
        ),
      );
      tp.paint(canvas, Offset(sx - tp.width / 2, topMargin - 18));
    }

    // Ligne de départ (0 m)
    if (startScreenX >= -10 && startScreenX <= w + 10) {
      canvas.drawLine(
        Offset(startScreenX, topMargin),
        Offset(startScreenX, topMargin + boatCount * laneH),
        Paint()
          ..color = const Color(0xAAFFFFFF)
          ..strokeWidth = 2.0,
      );
    }

    // Ligne d'arrivée dorée
    if (finishScreenX >= -10 && finishScreenX <= w + 10) {
      canvas.drawLine(
        Offset(finishScreenX, topMargin),
        Offset(finishScreenX, topMargin + boatCount * laneH),
        Paint()
          ..color = AppColors.yellow
          ..strokeWidth = 3.0,
      );
    }

    // Séparateurs de couloirs et bouées tous les 25 m
    final separatorPaint = Paint()
      ..color = const Color(0x1FFFFFFF)
      ..strokeWidth = 1.0;
    final buoys = multiplesInRange(kBuoySpacingM, vis.startM, vis.endM, targetDistance);

    for (int l = 0; l <= boatCount; l++) {
      final y = topMargin + l * laneH;
      if (waterRight > waterLeft) {
        canvas.drawLine(Offset(waterLeft, y), Offset(waterRight, y), separatorPaint);
      }
      for (final bm in buoys) {
        final bx = boatScreenX(bm.toDouble(), cameraX, pxPerMeter: pxPerMeter);
        if (bx < -10 || bx > w + 10) continue;
        final colorType = buoyColorAt(bm, targetDistance);
        final color = switch (colorType) {
          BuoyColor.red => AppColors.red,
          BuoyColor.yellow => AppColors.yellow,
          BuoyColor.white => Colors.white,
        };
        canvas.drawCircle(Offset(bx, y), bm == targetDistance ? 3.2 : 2.3, Paint()..color = color);
      }
    }

    // Embarcations
    for (int i = 0; i < boats.length; i++) {
      final boat = boats[i];
      final lanePos = visibleLanePositions[boat.userId] ?? i.toDouble();
      final y = topMargin + (lanePos + 0.5) * laneH;
      final isMe = boat.userId == myUserId;
      final isFollowed = boat.userId == followedUserId;

      _drawLaneBadgeAndLed(canvas, y, boat, isMe, isFollowed);

      final x = boatScreenX(boat.currentDisplayDist, cameraX, pxPerMeter: pxPerMeter);
      if (x >= -120 && x <= w + 120) {
        _drawKayak(
          canvas: canvas,
          x: x,
          y: y,
          boat: boat,
          isMe: isMe,
          isFollowed: isFollowed,
          defaultColor: defaultColors[math.max(0, boat.assignedLane - 1) % defaultColors.length],
          minXBound: 48.0,
          maxXBound: w - 6.0,
        );
      }
    }
  }

  ({bool isBlinking, double alpha, double haloAlpha}) _getPreAbandonBlinkState(BoatRenderState boat) {
    if (boat.status == 'abandoned' ||
        boat.status == 'finished' ||
        boat.status == 'completed' ||
        boat.inactivityRemainingSec == null) {
      return (isBlinking: false, alpha: 1.0, haloAlpha: 0.0);
    }
    final elapsedSinceSync = boat.inactivityUpdatedAtSec != null
        ? math.max(0.0, nowSec - boat.inactivityUpdatedAtSec!)
        : 0.0;
    final remSec = math.max(0.0, boat.inactivityRemainingSec! - elapsedSinceSync);
    if (remSec > 10.0) {
      return (isBlinking: false, alpha: 1.0, haloAlpha: 0.0);
    }
    final urgency = ((10.0 - remSec) / 10.0).clamp(0.0, 1.0);
    final freqHz = 1.2 + urgency * 5.3;
    final pulse = 0.5 + 0.5 * math.sin(nowSec * freqHz * math.pi * 2);
    return (
      isBlinking: true,
      alpha: 0.22 + 0.78 * pulse,
      haloAlpha: 0.35 + 0.65 * (1.0 - pulse),
    );
  }

  void _paintGlobalFit(Canvas canvas, Size size, int boatCount, double topMargin, double laneH) {
    final w = size.width;
    const leftMargin = 54.0;
    const rightMargin = 32.0;
    final baseTrackW = math.max(80.0, w - leftMargin - rightMargin);
    final zoomedTrackW = baseTrackW * zoomLevel;
    final trackStartX = leftMargin - globalPanOffsetPx;

    _drawLandscapeLaneHighlights(canvas, boatCount, topMargin, laneH, leftMargin, leftMargin + baseTrackW);

    canvas.save();
    canvas.clipRect(Rect.fromLTWH(leftMargin - 8, 0, baseTrackW + rightMargin + 8, size.height));

    final markerPaint = Paint()
      ..color = const Color(0x2800F0FF)
      ..strokeWidth = 1.0;

    final markerPcts = [0.0, 0.25, 0.5, 0.75, 1.0];
    for (final pct in markerPcts) {
      final x = trackStartX + zoomedTrackW * pct;
      if (x < leftMargin - 16 || x > leftMargin + baseTrackW + 16) continue;
      canvas.drawLine(Offset(x, topMargin), Offset(x, topMargin + boatCount * laneH), markerPaint);

      final markerM = (pct * targetDistance).round();
      final tp = _cachedText(
        'mg_$markerM',
        '${markerM}m',
        const TextStyle(
          color: Color(0xBB00F0FF),
          fontSize: 10,
          fontWeight: FontWeight.w700,
          fontFamily: 'monospace',
        ),
      );
      tp.paint(canvas, Offset(x - tp.width / 2, topMargin - 18));
    }

    final finishX = trackStartX + zoomedTrackW;
    canvas.drawLine(
      Offset(finishX, topMargin),
      Offset(finishX, topMargin + boatCount * laneH),
      Paint()
        ..color = AppColors.yellow
        ..strokeWidth = 2.5,
    );

    final separatorPaint = Paint()
      ..color = const Color(0x1FFFFFFF)
      ..strokeWidth = 1.0;

    for (int l = 0; l <= boatCount; l++) {
      final y = topMargin + l * laneH;
      canvas.drawLine(Offset(math.max(leftMargin, trackStartX), y), Offset(finishX, y), separatorPaint);

      for (final pct in markerPcts) {
        final bx = trackStartX + zoomedTrackW * pct;
        if (bx < leftMargin - 6 || bx > leftMargin + baseTrackW + 6) continue;
        final buoyPaint = Paint()..color = (pct == 1.0 ? AppColors.yellow : AppColors.red);
        canvas.drawCircle(Offset(bx, y), pct == 1.0 ? 3.0 : 2.0, buoyPaint);
      }
    }

    canvas.restore();

    for (int i = 0; i < boats.length; i++) {
      final boat = boats[i];
      final lanePos = visibleLanePositions[boat.userId] ?? i.toDouble();
      final y = topMargin + (lanePos + 0.5) * laneH;
      final isMe = boat.userId == myUserId;
      final isFollowed = boat.userId == followedUserId;

      _drawLaneBadgeAndLed(canvas, y, boat, isMe, isFollowed);

      final progress = math.min(1.0, math.max(0.0, boat.currentDisplayDist / targetDistance));
      final x = trackStartX + zoomedTrackW * progress;
      if (x < leftMargin - 40 || x > w + 40) continue;

      _drawKayak(
        canvas: canvas,
        x: x,
        y: y,
        boat: boat,
        isMe: isMe,
        isFollowed: isMe,
        defaultColor: defaultColors[math.max(0, boat.assignedLane - 1) % defaultColors.length],
        minXBound: leftMargin,
        maxXBound: w - 6,
      );
    }
  }

  static const Color _goldColor = Color(0xFFFFB800);
  static const Color _goldText = Color(0xFFFFD166);

  /// 0 = normal, 1 = gold (coureur connecté ou suivi si spectateur), 2 = cyan (coureur suivi alors que le joueur a son couloir)
  int _laneHighlightLevel(BoatRenderState? boat, bool hasMyBoat) {
    if (boat == null) return 0;
    if (boat.userId == myUserId) return 1;
    if (boat.userId == followedUserId) return hasMyBoat ? 2 : 1;
    return 0;
  }

  void _drawLandscapeLaneHighlights(
    Canvas canvas,
    int boatCount,
    double topMargin,
    double laneH,
    double leftX,
    double rightX,
  ) {
    final hasMyBoat = boats.any((b) => b.userId == myUserId);
    final width = rightX - leftX;
    if (width <= 0) return;

    for (int i = 0; i < boats.length; i++) {
      final boat = boats[i];
      final level = _laneHighlightLevel(boat, hasMyBoat);
      if (level == 0) continue;

      final lanePos = visibleLanePositions[boat.userId] ?? i.toDouble();
      final topY = topMargin + lanePos * laneH;
      final rect = Rect.fromLTWH(leftX, topY, width, laneH);
      final baseColor = level == 1 ? _goldColor : AppColors.cyan;

      final grad = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          baseColor.withOpacity(level == 1 ? 0.24 : 0.16),
          baseColor.withOpacity(level == 1 ? 0.10 : 0.06),
          baseColor.withOpacity(level == 1 ? 0.24 : 0.16),
        ],
      ).createShader(rect);
      canvas.drawRect(rect, Paint()..shader = grad);

      final borderPaint = Paint()
        ..color = baseColor.withOpacity(level == 1 ? 0.78 : 0.65)
        ..strokeWidth = level == 1 ? 1.8 : 1.4;
      canvas.drawLine(Offset(leftX, topY), Offset(rightX, topY), borderPaint);
      canvas.drawLine(Offset(leftX, topY + laneH), Offset(rightX, topY + laneH), borderPaint);
    }
  }

  void _drawLaneBadgeAndLed(Canvas canvas, double y, BoatRenderState boat, bool isMe, bool isFollowed) {
    final hasMyBoat = boats.any((b) => b.userId == myUserId);
    final level = _laneHighlightLevel(boat, hasMyBoat);
    final laneLabel = 'L${boat.assignedLane}';
    final Color labelColor = level == 1
        ? _goldText
        : (level == 2 ? AppColors.cyan : AppColors.textMuted);
    final laneTp = _cachedText(
      'lane_${laneLabel}_$level',
      laneLabel,
      TextStyle(
        color: labelColor,
        fontSize: 11,
        fontWeight: FontWeight.w800,
        fontFamily: 'monospace',
      ),
    );

    final badgeRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(4, y - 9, 38, 18),
      const Radius.circular(6),
    );
    // Fond discret (ou teinté Or/Cyan si actif/suivi) pour lisibilité lors du défilement
    canvas.drawRRect(
      badgeRect,
      Paint()
        ..color = level == 1
            ? const Color(0x40FFB800)
            : (level == 2 ? const Color(0x3000F0FF) : const Color(0xAA060D1D)),
    );
    if (level > 0) {
      canvas.drawRRect(
        badgeRect,
        Paint()
          ..color = level == 1 ? _goldColor : AppColors.cyan
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2,
      );
    }

    final isReady = boat.ready && boat.connectionState != 'CONNECTED';
    canvas.drawCircle(
      Offset(11, y),
      3.5,
      Paint()..color = isReady ? AppColors.green : AppColors.orange,
    );
    laneTp.paint(canvas, Offset(18, y - laneTp.height / 2));
  }

  void _drawKayak({
    required Canvas canvas,
    required double x,
    required double y,
    required BoatRenderState boat,
    required bool isMe,
    required bool isFollowed,
    required Color defaultColor,
    required double minXBound,
    required double maxXBound,
  }) {
    final isAbandoned = boat.status == 'abandoned';
    final blink = _getPreAbandonBlinkState(boat);
    final scale = 1.0 + (zoomLevel - 1.0) * 0.25;
    final hullRx = 16.0 * scale;
    final hullRy = 4.5 * scale;

    final custom = boat.kayak != null
        ? KayakCustomization.fromMap(boat.kayak)
        : (isMe ? myKayakCustomization : null);
    final hullColor = isAbandoned
        ? const Color(0xFFEF4444)
        : (custom?.hullColor ?? (isMe ? AppColors.cyan : defaultColor));
    final bladeColor = isAbandoned
        ? const Color(0xFFFCA5A5)
        : (custom?.bladeColor ?? (isMe ? AppColors.cyan : Colors.white70));
    final glowColor = isAbandoned
        ? const Color(0xFFEF4444)
        : (custom?.glowColor ?? (isMe ? AppColors.cyan : AppColors.yellow));
    final pattern = custom?.pattern ?? KayakPattern.racingStripe;

    if (isAbandoned || blink.isBlinking) {
      canvas.saveLayer(
        Rect.fromCenter(center: Offset(x, y), width: hullRx * 4, height: hullRy * 8),
        Paint()..color = Color.fromRGBO(255, 255, 255, isAbandoned ? 0.52 : blink.alpha),
      );
    }

    // Sillage d'eau (masqué si abandonné)
    if (!isAbandoned) {
      final wakePaint = Paint()..color = glowColor.withOpacity(isMe ? 0.30 : 0.16);
      canvas.drawOval(
        Rect.fromCenter(center: Offset(x - hullRx - 6 * scale, y), width: 22 * scale, height: 8 * scale),
        wakePaint,
      );
    }

    // Halo alerte pré-abandon
    if (blink.isBlinking) {
      final alertRect = Rect.fromCenter(center: Offset(x, y), width: hullRx * 2 + 11, height: hullRy * 2 + 9);
      canvas.drawOval(
        alertRect,
        Paint()
          ..color = const Color(0xFFEF4444).withOpacity(blink.haloAlpha * 0.75)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.6,
      );
    }

    // Halo lumineux léger (sans MaskFilter.blur coûteux à 60 fps)
    if (!isAbandoned && (isMe || isFollowed)) {
      final haloRect = Rect.fromCenter(center: Offset(x, y), width: hullRx * 2 + 7, height: hullRy * 2 + 5);
      canvas.drawOval(
        haloRect,
        Paint()
          ..color = glowColor.withOpacity(0.24)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4.5,
      );
      canvas.drawOval(
        haloRect,
        Paint()
          ..color = glowColor.withOpacity(0.65)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4,
      );
    }

    // Animation des rames (figée si abandonné)
    final spm = isAbandoned ? 0.0 : (boat.spm > 0 ? boat.spm : (boat.currentDisplayDist > 0 ? 26.0 : 0.0));
    final freq = spm > 0 ? spm / 60.0 : 0.0;
    final strokeAngle = freq > 0 ? math.sin(nowSec * freq * math.pi * 2 + boat.lane) * 0.55 : 0.0;

    final oarLen = 8.5 * scale;
    final dxOar = math.sin(strokeAngle) * oarLen;
    final dyOar = math.cos(strokeAngle) * oarLen;

    final oarPaint = Paint()
      ..color = bladeColor
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(x - dxOar, y - dyOar), Offset(x + dxOar, y + dyOar), oarPaint);

    // Coque du kayak avec motif personnalisé
    final hullRect = Rect.fromCenter(center: Offset(x, y), width: hullRx * 2, height: hullRy * 2);
    if (pattern == KayakPattern.gradient) {
      canvas.drawOval(
        hullRect,
        Paint()
          ..shader = LinearGradient(
            colors: [hullColor, glowColor],
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
          ).createShader(hullRect),
      );
    } else if (pattern == KayakPattern.dualTone) {
      canvas.drawOval(hullRect, Paint()..color = hullColor);
      canvas.save();
      canvas.clipRect(Rect.fromLTWH(x - hullRx, y, hullRx * 2, hullRy));
      canvas.drawOval(hullRect, Paint()..color = bladeColor.withOpacity(0.85));
      canvas.restore();
    } else {
      canvas.drawOval(hullRect, Paint()..color = hullColor);
      if (pattern == KayakPattern.racingStripe) {
        canvas.drawLine(
          Offset(x - hullRx * 0.75, y),
          Offset(x + hullRx * 0.75, y),
          Paint()
            ..color = Colors.white.withOpacity(0.85)
            ..strokeWidth = 1.3 * scale,
        );
      }
    }
    canvas.drawOval(
      hullRect,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = isMe ? 1.4 : 1.0,
    );

    // Cockpit & Rameur
    canvas.drawOval(
      Rect.fromCenter(center: Offset(x - 1, y), width: 10 * scale, height: 4 * scale),
      Paint()..color = const Color(0xFF060913),
    );
    canvas.drawCircle(
      Offset(x - 2, y),
      2.5 * scale,
      Paint()..color = isMe ? AppColors.yellow : const Color(0xFFFCD34D),
    );

    if (isAbandoned || blink.isBlinking) {
      canvas.restore();
    }

    // Bannière pseudo selon préférence (toujours visible si abandonné)
    final namePos = isMe ? regattaPreferences.myNamePosition : regattaPreferences.opponentNamePosition;
    if (!isAbandoned && namePos == KayakNamePosition.none) return;

    final shortName = boat.name.length > 12 ? '${boat.name.substring(0, 11)}…' : boat.name;
    final botPrefix = boat.isBot ? '🤖 ' : '';
    final roundedDist = boat.currentDisplayDist.round();
    final bannerText = isAbandoned
        ? '⛔ $shortName · Abandonné (DNF)'
        : (isMe
            ? '★ VOUS : $shortName · ${roundedDist}m'
            : '$botPrefix$shortName · ${roundedDist}m');

    final tp = _cachedText(
      'boat_${boat.userId}_${isMe}_${isAbandoned}_$roundedDist',
      bannerText,
      TextStyle(
        color: isAbandoned ? const Color(0xFFFECACA) : (isMe ? AppColors.cyan : Colors.white),
        fontSize: isMe || isAbandoned ? 11 : 10,
        fontWeight: isMe || isAbandoned ? FontWeight.w900 : FontWeight.w700,
      ),
    );

    const gap = 8.0;
    final boxW = tp.width + 8;
    double bx;
    double by;

    switch (namePos) {
      case KayakNamePosition.above:
        bx = clampDouble(x - tp.width / 2, minXBound + 4, maxXBound - tp.width - 4);
        by = y - hullRy - tp.height - 6;
        break;
      case KayakNamePosition.below:
        bx = clampDouble(x - tp.width / 2, minXBound + 4, maxXBound - tp.width - 4);
        by = y + hullRy + 4;
        break;
      case KayakNamePosition.back:
        bx = math.max(minXBound + 4, x - hullRx - gap - tp.width - 4);
        by = y - tp.height / 2;
        break;
      case KayakNamePosition.front:
        bx = math.min(maxXBound - tp.width - 4, x + hullRx + gap + 4);
        by = y - tp.height / 2;
        break;
      case KayakNamePosition.auto:
      case KayakNamePosition.none:
        final placeBack = (x + hullRx + gap + boxW > maxXBound) && (x - hullRx - gap - boxW >= minXBound);
        bx = placeBack
            ? math.max(minXBound + 4, x - hullRx - gap - tp.width - 4)
            : math.min(maxXBound - tp.width - 4, x + hullRx + gap + 4);
        by = y - tp.height / 2;
        break;
    }

    final rect = RRect.fromRectAndRadius(
      Rect.fromLTWH(bx - 4, by - 2, tp.width + 8, tp.height + 4),
      const Radius.circular(4),
    );
    canvas.drawRRect(
      rect,
      Paint()
        ..color = isAbandoned
            ? const Color(0xEB7F1D1D)
            : (isMe ? const Color(0xEE060F21) : const Color(0xD6060F21)),
    );
    canvas.drawRRect(
      rect,
      Paint()
        ..color = isAbandoned
            ? const Color(0xFFEF4444)
            : (isMe ? AppColors.cyan : const Color(0x73FFFFFF))
        ..style = PaintingStyle.stroke
        ..strokeWidth = (isMe || isAbandoned) ? 1.3 : 0.9,
    );

    tp.paint(canvas, Offset(bx, by));
  }

  void _paintVerticalPortrait(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final isFollow = cameraMode == RaceCanvasMode.followCamera;
    final rightOffset = isFollow ? 38.0 : 0.0;
    final waterW = math.max(60.0, w - rightOffset);
    final boatCount = math.max(1, boats.length);
    const leftPad = 12.0;
    const rightPad = 12.0;
    final laneW = math.max(46.0, (waterW - leftPad - rightPad) / boatCount);
    final raceDist = targetDistance > 0 ? targetDistance : 2000;
    final topPad = isFollow ? 0.0 : 42.0;
    final bottomPad = isFollow ? 0.0 : 44.0;
    final baseTrackH = math.max(120.0, h - topPad - bottomPad);
    final trackH = isFollow ? raceDist * pxPerMeter : baseTrackH * zoomLevel;
    final bottomY = isFollow ? (h - bottomPad) : (h - bottomPad + globalPanOffsetPx);

    double toScreenY(double distM) {
      if (isFollow) {
        return boatScreenY(distM, cameraX, h, pxPerMeter: pxPerMeter);
      }
      final p = (distM / raceDist).clamp(0.0, 1.0);
      return bottomY - trackH * p;
    }

    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, 0, waterW, h));

    final hasMyBoat = boats.any((b) => b.userId == myUserId);

    // 1. Couloirs verticaux (gauche → droite)
    for (int l = 0; l < boatCount; l++) {
      final lx = leftPad + l * laneW - scrollX;
      if (lx + laneW < -10 || lx > waterW + 10) continue;
      final boatInLane = l < boats.length ? boats[l] : null;
      final level = _laneHighlightLevel(boatInLane, hasMyBoat);
      final laneRect = Rect.fromLTWH(lx, 0, laneW, h);
      if (level > 0) {
        final baseColor = level == 1 ? _goldColor : AppColors.cyan;
        final shader = LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [
            baseColor.withOpacity(level == 1 ? 0.25 : 0.16),
            baseColor.withOpacity(level == 1 ? 0.11 : 0.06),
            baseColor.withOpacity(level == 1 ? 0.25 : 0.16),
          ],
        ).createShader(laneRect);
        canvas.drawRect(laneRect, Paint()..shader = shader);
      } else {
        final Color c = l.isEven ? const Color(0x400F2244) : const Color(0x40071022);
        canvas.drawRect(laneRect, Paint()..color = c);
      }
    }

    final xTrackLeft = leftPad - scrollX;
    final xTrackRight = leftPad + boatCount * laneW - scrollX;
    final startY = toScreenY(0);
    final finishY = toScreenY(raceDist.toDouble());

    final visibleCenterX = (math.max(0.0, xTrackLeft) + math.min(waterW, xTrackRight)) / 2;

    // 2. Repères de distance & bouées
    if (isFollow) {
      final range = visibleRangeM(cameraX, h, marginPx: 30.0, pxPerMeter: pxPerMeter);
      for (final m in multiplesInRange(kDistanceMarkM, range.startM, range.endM, raceDist)) {
        final y = toScreenY(m.toDouble());
        if (y < -20 || y > h + 20) continue;
        final isMajor = m % kSignMarkM == 0;
        canvas.drawLine(
          Offset(xTrackLeft, y),
          Offset(xTrackRight, y),
          Paint()
            ..color = m == 0
                ? const Color(0xD900F0FF)
                : (isMajor ? const Color(0x66FFE600) : const Color(0x2E00F0FF))
            ..strokeWidth = m == 0 ? 2.2 : (isMajor ? 1.8 : 1.0),
        );
        if (m > 0 && m < raceDist) {
          final tp = _cachedText(
            'vmark_bg_${m}_$isMajor',
            '${m}m',
            TextStyle(
              color: isMajor ? const Color(0x58FFE600) : const Color(0x3D00F0FF),
              fontSize: isMajor ? 27 : 19,
              fontWeight: FontWeight.w900,
              fontFamily: 'monospace',
              letterSpacing: 1.5,
            ),
          );
          tp.paint(canvas, Offset(visibleCenterX - tp.width / 2, y - tp.height - 2));
        }
      }

      final buoyMs = multiplesInRange(kBuoySpacingM, range.startM, range.endM, raceDist);
      for (int l = 0; l <= boatCount; l++) {
        final bx = leftPad + l * laneW - scrollX;
        if (bx < -12 || bx > waterW + 12) continue;
        final leftLevel = l > 0 && l - 1 < boats.length ? _laneHighlightLevel(boats[l - 1], hasMyBoat) : 0;
        final rightLevel = l < boats.length ? _laneHighlightLevel(boats[l], hasMyBoat) : 0;
        final edgeLevel = (leftLevel == 1 || rightLevel == 1) ? 1 : ((leftLevel == 2 || rightLevel == 2) ? 2 : 0);
        canvas.drawLine(
          Offset(bx, math.max(0.0, finishY)),
          Offset(bx, math.min(h, startY)),
          Paint()
            ..color = edgeLevel == 1
                ? _goldColor.withOpacity(0.82)
                : (edgeLevel == 2 ? AppColors.cyan.withOpacity(0.70) : const Color(0x3800F0FF))
            ..strokeWidth = edgeLevel > 0 ? 2.0 : 1.1,
        );
        for (final m in buoyMs) {
          final by = toScreenY(m.toDouble());
          if (by < -6 || by > h + 6) continue;
          final bc = buoyColorAt(m, raceDist);
          final color = bc == BuoyColor.red
              ? const Color(0xFFFF0055)
              : (bc == BuoyColor.yellow ? const Color(0xFFFFE600) : const Color(0xFFF8FAFC));
          canvas.drawCircle(Offset(bx, by), m % kSignMarkM == 0 ? 3.0 : 2.0, Paint()..color = color);
        }
      }
    } else {
      for (final pct in const [0.0, 0.25, 0.5, 0.75, 1.0]) {
        final y = bottomY - trackH * pct;
        canvas.drawLine(
          Offset(xTrackLeft, y),
          Offset(xTrackRight, y),
          Paint()
            ..color = pct == 0 ? const Color(0xBF00F0FF) : const Color(0x2900F0FF)
            ..strokeWidth = pct == 0 ? 2.0 : 1.0,
        );
        if (pct > 0 && pct < 1.0) {
          final m = (pct * raceDist).round();
          final tp = _cachedText(
            'vg_bg_$m',
            '${m}m',
            const TextStyle(
              color: Color(0x4000F0FF),
              fontSize: 20,
              fontWeight: FontWeight.w900,
              fontFamily: 'monospace',
              letterSpacing: 1.2,
            ),
          );
          tp.paint(canvas, Offset(visibleCenterX - tp.width / 2, y - tp.height - 2));
        }
      }
      for (int l = 0; l <= boatCount; l++) {
        final bx = leftPad + l * laneW - scrollX;
        if (bx < -12 || bx > waterW + 12) continue;
        final leftLevel = l > 0 && l - 1 < boats.length ? _laneHighlightLevel(boats[l - 1], hasMyBoat) : 0;
        final rightLevel = l < boats.length ? _laneHighlightLevel(boats[l], hasMyBoat) : 0;
        final edgeLevel = (leftLevel == 1 || rightLevel == 1) ? 1 : ((leftLevel == 2 || rightLevel == 2) ? 2 : 0);
        canvas.drawLine(
          Offset(bx, finishY),
          Offset(bx, startY),
          Paint()
            ..color = edgeLevel == 1
                ? _goldColor.withOpacity(0.82)
                : (edgeLevel == 2 ? AppColors.cyan.withOpacity(0.70) : const Color(0x3800F0FF))
            ..strokeWidth = edgeLevel > 0 ? 1.8 : 1.0,
        );
      }
    }

    // Ligne d'arrivée dorée
    if (finishY >= -20 && finishY <= h + 20) {
      canvas.drawLine(
        Offset(xTrackLeft, finishY),
        Offset(xTrackRight, finishY),
        Paint()
          ..color = const Color(0xFFFFE600)
          ..strokeWidth = 2.6,
      );
    }

    // 3. Badges L1..Ln en bas
    for (int l = 0; l < boatCount; l++) {
      final cx = leftPad + (l + 0.5) * laneW - scrollX;
      if (cx < -30 || cx > waterW + 30) continue;
      final boatInLane = l < boats.length ? boats[l] : null;
      final level = _laneHighlightLevel(boatInLane, hasMyBoat);
      final pillW = math.min(laneW - 6, 30.0);
      const pillH = 16.0;
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(cx - pillW / 2, h - pillH - 6, pillW, pillH),
        const Radius.circular(4),
      );
      canvas.drawRRect(
        rect,
        Paint()
          ..color = level == 1
              ? const Color(0x45FFB800)
              : (level == 2 ? const Color(0x3300F0FF) : const Color(0xD6060F21)),
      );
      canvas.drawRRect(
        rect,
        Paint()
          ..color = level == 1 ? _goldColor : (level == 2 ? AppColors.cyan : const Color(0x6100F0FF))
          ..style = PaintingStyle.stroke
          ..strokeWidth = level > 0 ? 1.5 : 1.0,
      );
      final tp = _cachedText(
        'vlane_${l}_$level',
        'L${l + 1}',
        TextStyle(
          color: level == 1 ? _goldText : (level == 2 ? AppColors.cyan : const Color(0xE0E2E8F0)),
          fontSize: 9.5,
          fontWeight: FontWeight.w800,
          fontFamily: 'monospace',
        ),
      );
      tp.paint(canvas, Offset(cx - tp.width / 2, h - pillH - 6 + (pillH - tp.height) / 2));
    }

    // 4. Kayaks orientés vers le haut (-90°)
    final kScale = (isFollow ? 1.32 : 1.05) * (1.0 + (zoomLevel - 1.0) * 0.18);
    final hullRx = 18.0 * kScale;
    final hullRy = math.min(laneW * 0.26, math.max(4.5, hullRx * 0.26));
    double followedDist = 0.0;
    for (final b in boats) {
      if (b.userId == followedUserId) {
        followedDist = b.currentDisplayDist;
        break;
      }
    }

    for (int i = 0; i < boats.length; i++) {
      final boat = boats[i];
      final lanePos = visibleLanePositions[boat.userId] ?? i.toDouble();
      final x = leftPad + (lanePos + 0.5) * laneW - scrollX;
      if (x < -laneW || x > waterW + laneW) continue;

      final bowY = toScreenY(boat.currentDisplayDist);
      final y = bowY + hullRx;
      if (y < -hullRx * 2.5 || y > h + hullRx * 2.5) continue;

      final isMe = _isSameUserId(boat.userId, myUserId);
      final isFollowed = _isSameUserId(boat.userId, followedUserId);
      final isAbandoned = boat.status == 'abandoned';
      final blink = _getPreAbandonBlinkState(boat);
      final hullColor = isAbandoned
          ? const Color(0xFFEF4444)
          : (isMe
              ? myKayakCustomization.hullColor
              : defaultColors[math.max(0, boat.assignedLane - 1) % defaultColors.length]);
      final bladeColor = isAbandoned ? const Color(0xFFFCA5A5) : (isMe ? myKayakCustomization.bladeColor : hullColor);
      final glowColor = isAbandoned ? const Color(0xFFEF4444) : (isMe ? myKayakCustomization.glowColor : AppColors.yellow);

      final isMoving = !isAbandoned &&
          (boat.spm > 0 || (boat.splitSec > 0 && boat.currentDisplayDist > 0)) &&
          boat.currentDisplayDist < raceDist;
      final effSpm = isAbandoned ? 0.0 : (boat.spm > 0 ? boat.spm : (isMoving ? 26.0 : 0.0));
      final strokeAngle = effSpm > 0
          ? math.sin(nowSec * (effSpm / 60.0) * math.pi * 2 + (boat.lane) * 1.1) * 0.54
          : 0.0;

      if (isAbandoned || blink.isBlinking) {
        canvas.saveLayer(
          Rect.fromCenter(center: Offset(x, y), width: laneW * 1.4, height: hullRx * 4),
          Paint()..color = Color.fromRGBO(255, 255, 255, isAbandoned ? 0.52 : blink.alpha),
        );
      }

      canvas.save();
      canvas.translate(x, y);
      canvas.rotate(-math.pi / 2);

      if (blink.isBlinking) {
        canvas.drawOval(
          Rect.fromCenter(center: Offset.zero, width: hullRx * 2 + 10, height: hullRy * 2 + 10),
          Paint()
            ..color = const Color(0xFFEF4444).withValues(alpha: blink.haloAlpha * 0.75)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.4,
        );
      }

      if (!isAbandoned && (isMe || isFollowed)) {
        canvas.drawOval(
          Rect.fromCenter(center: Offset(-hullRx - 5 * kScale, 0), width: hullRx * 1.3, height: hullRy * 1.56),
          Paint()..color = glowColor.withValues(alpha: 0.34),
        );
      }

      final oarPivotX = -hullRx * 0.04;
      final oarLen = math.min(laneW * 0.44, math.max(hullRy * 1.95, 10.5 * kScale));
      final dxOar = math.sin(strokeAngle) * oarLen * 0.85;
      final dyOar = math.cos(strokeAngle) * oarLen;
      canvas.drawLine(
        Offset(oarPivotX - dxOar, -dyOar),
        Offset(oarPivotX + dxOar, dyOar),
        Paint()
          ..color = const Color(0xD1E2E8F0)
          ..strokeWidth = 1.6,
      );
      canvas.drawCircle(Offset(oarPivotX - dxOar, -dyOar), 2.8, Paint()..color = bladeColor);
      canvas.drawCircle(Offset(oarPivotX + dxOar, dyOar), 2.8, Paint()..color = bladeColor);

      final hullPath = Path()
        ..moveTo(hullRx, 0)
        ..quadraticBezierTo(hullRx * 0.35, -hullRy, -hullRx * 0.85, -hullRy * 0.65)
        ..lineTo(-hullRx, 0)
        ..lineTo(-hullRx * 0.85, hullRy * 0.65)
        ..quadraticBezierTo(hullRx * 0.35, hullRy, hullRx, 0)
        ..close();
      canvas.drawPath(hullPath, Paint()..color = hullColor);
      canvas.drawPath(
        hullPath,
        Paint()
          ..color = isMe ? Colors.white : const Color(0x73FFFFFF)
          ..style = PaintingStyle.stroke
          ..strokeWidth = isMe ? 1.4 : 0.9,
      );
      canvas.drawOval(
        Rect.fromCenter(center: Offset(-hullRx * 0.08, 0), width: hullRx * 0.44, height: hullRy * 1.04),
        Paint()..color = const Color(0xFF060D1D),
      );
      canvas.restore();
      if (isAbandoned || blink.isBlinking) {
        canvas.restore();
      }

      // Nom court à la pointe du kayak
      final rawName = boat.name.trim().isEmpty ? 'Rameur' : boat.name.trim();
      final shortName = rawName.length > 7 ? '${rawName.substring(0, 6)}…' : rawName;
      final tpName = _cachedText(
        'vname_${boat.userId}_${isMe}_${isAbandoned}_$shortName',
        isAbandoned ? '⛔ $shortName' : shortName,
        TextStyle(
          color: isAbandoned ? const Color(0xFFFECACA) : (isMe ? AppColors.cyan : Colors.white),
          fontSize: 9.5,
          fontWeight: (isMe || isAbandoned) ? FontWeight.w800 : FontWeight.w700,
        ),
      );
      final labelY = math.max(10.0, bowY - tpName.height - 4);
      final nameRect = RRect.fromRectAndRadius(
        Rect.fromLTWH(x - tpName.width / 2 - 3, labelY - 1, tpName.width + 6, tpName.height + 2),
        const Radius.circular(3),
      );
      canvas.drawRRect(
        nameRect,
        Paint()..color = isAbandoned ? const Color(0xEB7F1D1D) : const Color(0xC8060D1D),
      );
      tpName.paint(canvas, Offset(x - tpName.width / 2, labelY));

      // Métriques uniquement pour mon kayak et les concurrents proches (±50 m), ou badge Abandonné (DNF)
      final isNearby = (boat.currentDisplayDist - followedDist).abs() <= 50.0;
      if (isAbandoned || isMe || isFollowed || isNearby) {
        final distM = boat.currentDisplayDist.round();
        final metricText = isAbandoned
            ? 'Abandonné (DNF)'
            : ((isMe || isFollowed) ? '${distM}m · ${boat.watts}W' : '${boat.watts}W');
        final tpMetric = _cachedText(
          'vm_${boat.userId}_${isAbandoned}_${distM}_${boat.watts}_${isMe || isFollowed}',
          metricText,
          TextStyle(
            color: isAbandoned
                ? const Color(0xFFFECACA)
                : (isMe ? _goldText : (isFollowed ? AppColors.cyan : const Color(0xD9E2E8F0))),
            fontSize: (isMe || isFollowed || isAbandoned) ? 10.0 : 9.0,
            fontWeight: FontWeight.w800,
            fontFamily: isAbandoned ? null : 'monospace',
          ),
        );
        final metricY = math.min(h - 32.0, y + hullRx + 4);
        if (isAbandoned) {
          final mRect = RRect.fromRectAndRadius(
            Rect.fromLTWH(x - tpMetric.width / 2 - 4, metricY - 1, tpMetric.width + 8, tpMetric.height + 2),
            const Radius.circular(3),
          );
          canvas.drawRRect(mRect, Paint()..color = const Color(0xEB7F1D1D));
        }
        tpMetric.paint(canvas, Offset(x - tpMetric.width / 2, metricY));
      }
    }

    // 4. Badge compteur de distance parcourue bien visible en vue portrait
    final targetBoat = boats.cast<BoatRenderState?>().firstWhere(
          (b) => b?.userId == myUserId,
          orElse: () => boats.cast<BoatRenderState?>().firstWhere(
                (b) => b?.userId == followedUserId,
                orElse: () => null,
              ),
        );
    if (targetBoat != null) {
      final level = _laneHighlightLevel(targetBoat, hasMyBoat);
      final accent = level == 1 ? _goldColor : AppColors.cyan;
      final accentText = level == 1 ? _goldText : AppColors.cyan;
      final distM = targetBoat.currentDisplayDist.round();
      final tpVal = _cachedText(
        'vdist_val_$distM',
        '${distM}m',
        TextStyle(
          color: accentText,
          fontSize: 17,
          fontWeight: FontWeight.w900,
          fontFamily: 'monospace',
        ),
      );
      final tpGoal = _cachedText(
        'vdist_goal_$raceDist',
        ' / ${raceDist}m',
        const TextStyle(
          color: Color(0xFF94A3B8),
          fontSize: 11,
          fontWeight: FontWeight.w700,
          fontFamily: 'monospace',
        ),
      );
      const padX = 10.0;
      const padY = 6.0;
      final pillW = tpVal.width + tpGoal.width + padX * 2;
      final pillH = math.max(tpVal.height, tpGoal.height) + padY * 2;
      final pillRect = RRect.fromRectAndRadius(
        Rect.fromLTWH(8, 46, pillW, pillH),
        const Radius.circular(8),
      );
      canvas.drawRRect(pillRect, Paint()..color = const Color(0xD9060D1D));
      canvas.drawRRect(
        pillRect,
        Paint()
          ..color = accent.withOpacity(0.85)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4,
      );
      tpVal.paint(canvas, Offset(8 + padX, 46 + (pillH - tpVal.height) / 2));
      tpGoal.paint(canvas, Offset(8 + padX + tpVal.width, 46 + (pillH - tpGoal.height) / 2 + 1.5));
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _RegattaCustomPainter oldDelegate) => true;
}

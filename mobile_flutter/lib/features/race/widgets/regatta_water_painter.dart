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
  bool _isManualPan = false;
  double _cameraX = -kStartLineOffsetPx;
  double _lastCanvasWidth = 360.0;
  double _lastCanvasHeight = 320.0;
  final Map<String, double> _visibleLanePos = {};

  ({List<OffscreenBadge> left, List<OffscreenBadge> right, int hiddenLeft, int hiddenRight})
      _cachedOffscreen = (left: const [], right: const [], hiddenLeft: 0, hiddenRight: 0);
  double _lastOffscreenUpdateSec = 0.0;
  String _lastOffscreenFollowedId = '';
  int _lastOffscreenBoatCount = -1;
  Set<String> _prevLeftIds = const {};
  Set<String> _prevRightIds = const {};

  MinimapFrame? _cachedMinimapFrame;
  double _lastMinimapUpdateSec = 0.0;

  static const double _minimapHeight = 40.0;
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
    if (oldWidget.myUserId != widget.myUserId && _followedUserId == oldWidget.myUserId) {
      _followedUserId = widget.myUserId;
    }
    if (widget.followedUserId != oldWidget.followedUserId) {
      _followedUserId = (widget.followedUserId != null && widget.followedUserId!.isNotEmpty)
          ? widget.followedUserId
          : widget.myUserId;
      _isManualPan = false;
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

  String get _effectiveFollowedId {
    if (_followedUserId != null && _boatsMap.containsKey(_followedUserId)) {
      return _followedUserId!;
    }
    if (_boatsMap.containsKey(widget.myUserId)) {
      return widget.myUserId;
    }
    return _boatsMap.keys.firstOrNull ?? widget.myUserId;
  }

  void _recenterOnMyBoat() {
    setState(() {
      _followedUserId = widget.myUserId;
      _isManualPan = false;
    });
    widget.onFollowedUserChanged?.call('');
  }

  void _selectFollowedRacer(String userId) {
    setState(() {
      _followedUserId = userId;
      _isManualPan = false;
    });
    widget.onFollowedUserChanged?.call(userId == widget.myUserId ? '' : userId);
  }

  void _stepZoom(double delta) {
    setState(() {
      _zoomLevel = (_zoomLevel + delta).clamp(1.0, 3.0);
    });
    widget.onZoomChanged?.call(_zoomLevel);
  }

  void _syncRacers() {
    final activeIds = <String>{};

    for (int i = 0; i < widget.racers.length; i++) {
      final r = widget.racers[i];
      activeIds.add(r.userId);

      final clamped = widget.targetDistance > 0
          ? math.min(widget.targetDistance, r.dist)
          : r.dist;
      final assigned = r.lane > 0 ? r.lane : (i + 1);

      if (!_boatsMap.containsKey(r.userId)) {
        _boatsMap[r.userId] = BoatRenderState(
          userId: r.userId,
          name: r.name,
          lane: assigned,
          assignedLane: assigned,
          dynamicLaneIndex: math.max(0, assigned - 1),
          currentLaneIndex: (assigned - 1).toDouble(),
          currentDisplayDist: clamped.toDouble(),
          targetPacketDist: clamped.toDouble(),
          splitSec: r.split > 0 ? r.split : 120,
          watts: r.watts,
          spm: r.spm,
          status: r.status,
          ready: r.ready,
          connectionState: r.connectionState,
          isBot: r.isBot,
          isPaired: r.isPaired,
          kayak: r.kayak,
        );
      } else {
        final b = _boatsMap[r.userId]!;
        b.name = r.name;
        b.assignedLane = assigned;
        b.targetPacketDist = widget.targetDistance > 0
            ? math.min(widget.targetDistance.toDouble(), math.max(b.targetPacketDist, clamped.toDouble()))
            : math.max(b.targetPacketDist, clamped.toDouble());
        b.splitSec = r.split > 0 ? r.split : b.splitSec;
        b.watts = r.watts;
        b.spm = r.spm;
        b.status = r.status;
        b.ready = r.ready;
        b.connectionState = r.connectionState;
        b.isBot = r.isBot;
        b.isPaired = r.isPaired;
        b.kayak = r.kayak;
      }
    }

    _boatsMap.removeWhere((id, _) => !activeIds.contains(id));
    _visibleLanePos.removeWhere((id, _) => !activeIds.contains(id));
  }

  ({List<BoatRenderState> visible, int hiddenAbove, int hiddenBelow}) _computeVisibleWindow(
    List<BoatRenderState> allBoats,
    String followedId,
    double availableH,
  ) {
    if (allBoats.isEmpty) {
      return (visible: const [], hiddenAbove: 0, hiddenBelow: 0);
    }

    final bool raceStarted = allBoats.any(
      (b) =>
          b.status == 'racing' ||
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
        if (b.userId == widget.myUserId || b.userId == followedId) return true;
        final isDisconnected =
            b.connectionState.toUpperCase() == 'DISCONNECTED' || b.status == 'disconnected';
        if (isDisconnected) return false;
        final isActive =
            b.currentDisplayDist > 0 ||
            b.targetPacketDist > 0 ||
            b.watts > 0 ||
            b.spm > 0 ||
            b.status == 'racing' ||
            b.status == 'completed' ||
            b.status == 'finished';
        return isActive;
      }).toList();
    }

    if (_dynamicLaneMode) {
      candidates.sort((a, b) {
        final cmp = b.currentDisplayDist.compareTo(a.currentDisplayDist);
        if (cmp != 0) return cmp;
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

    int anchorIdx = candidates.indexWhere((b) => b.userId == followedId);
    if (anchorIdx < 0) {
      anchorIdx = candidates.indexWhere((b) => b.userId == widget.myUserId);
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

  void _updatePhysics(double deltaT) {
    if (_dynamicLaneMode && _boatsMap.length > 1) {
      final list = _boatsMap.values.toList();
      list.sort((a, b) => b.currentDisplayDist.compareTo(a.currentDisplayDist));
      for (int i = 0; i < list.length; i++) {
        list[i].dynamicLaneIndex = i;
      }
    }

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

      // Règle d'or : le kayak ne recule jamais sur l'eau
      final prevDisplay = b.currentDisplayDist;
      final diffX = b.targetPacketDist - b.currentDisplayDist;
      if (diffX > 0) {
        if (diffX < 0.8) {
          b.currentDisplayDist = b.targetPacketDist;
        } else {
          b.currentDisplayDist = math.min(
            b.targetPacketDist,
            b.currentDisplayDist + math.max(0.15, diffX * 0.30),
          );
        }
      }
      b.currentDisplayDist = math.max(prevDisplay, b.currentDisplayDist);
    }

      // Mise à jour fluide de la caméra suiveuse
    if (_cameraMode == RaceCanvasMode.followCamera && !_isManualPan) {
      final followed = _boatsMap[_effectiveFollowedId];
      final followedDist = followed?.currentDisplayDist ?? 0.0;
      final targetCam = computeFollowCameraTarget(
        followedDist,
        _effectiveTargetDistance.toDouble(),
        _lastCanvasWidth,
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
    final showRecenter = isFollow && (_isManualPan || (_followedUserId != null && _followedUserId != widget.myUserId));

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

            final topExtra = isFollow ? _minimapHeight : 0.0;
            final topMargin = topExtra + 52.0;
            const bottomMargin = 20.0;
            final availableH = math.max(40.0, _lastCanvasHeight - topMargin - bottomMargin);
            final window = _computeVisibleWindow(allBoats, followedId, availableH);
            final visibleBoats = window.visible;
            _updateVisibleLanePositions(visibleBoats, deltaT);

            final visRange = visibleRangeM(_cameraX, _lastCanvasWidth, pxPerMeter: pxPerM);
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
              _prevLeftIds = const {};
              _prevRightIds = const {};
            } else if ((now - _lastOffscreenUpdateSec) >= 0.30 ||
                followedId != _lastOffscreenFollowedId ||
                allBoats.length != _lastOffscreenBoatCount) {
              _lastOffscreenUpdateSec = now;
              _lastOffscreenFollowedId = followedId;
              _lastOffscreenBoatCount = allBoats.length;
              _cachedOffscreen = computeOffscreenBadges(
                [
                  for (final b in allBoats)
                    OffscreenCandidate(userId: b.userId, name: b.name, dist: b.currentDisplayDist),
                ],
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
            final offscreen = _cachedOffscreen;

            return Stack(
              children: [
                // 1. Plan d'eau 2D avec panoramique tactile en mode follow_camera & tap-to-follow
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (details) {
                    final localPos = details.localPosition;
                    final boatCount = math.max(1, visibleBoats.length);
                    final laneH = availableH / boatCount;

                    BoatRenderState? hitBoat;
                    double bestDist = 42.0;
                    for (int i = 0; i < visibleBoats.length; i++) {
                      final b = visibleBoats[i];
                      final lanePos = _visibleLanePos[b.userId] ?? i.toDouble();
                      final by = topMargin + (lanePos + 0.5) * laneH;
                      final bx = isFollow
                          ? boatScreenX(b.currentDisplayDist, _cameraX, pxPerMeter: pxPerM)
                          : (54.0 + math.max(80.0, _lastCanvasWidth - 86.0) * math.min(1.0, math.max(0.0, b.currentDisplayDist / targetDist)));
                      final d = (Offset(bx, by) - localPos).distance;
                      if (d < bestDist) {
                        bestDist = d;
                        hitBoat = b;
                      }
                    }
                    if (hitBoat != null) {
                      _selectFollowedRacer(hitBoat.userId);
                    }
                  },
                  onHorizontalDragStart: isFollow
                      ? (_) {
                          if (!_isManualPan) {
                            setState(() => _isManualPan = true);
                          }
                        }
                      : null,
                  onHorizontalDragUpdate: isFollow
                      ? (details) {
                          final minCam = minCameraX();
                          final maxCam = maxCameraX(
                            targetDist.toDouble(),
                            _lastCanvasWidth,
                            pxPerMeter: pxPerM,
                          );
                          _cameraX = clampDouble(_cameraX - details.delta.dx, minCam, maxCam);
                        }
                      : null,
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
                      pxPerMeter: pxPerM,
                      zoomLevel: _zoomLevel,
                      topExtraPadding: isFollow ? _minimapHeight : 0.0,
                      nowSec: now,
                      defaultColors: _defaultBoatColors,
                      myKayakCustomization: widget.myKayakCustomization,
                      regattaPreferences: widget.regattaPreferences,
                    ),
                  ),
                  ),
                ),

                // 2. Mini-map tactique en haut (mode follow_camera)
                if (isFollow)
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

                // 3. Barre d'outils compacte en haut à gauche (Mode Caméra, Couloirs, Zoom)
                Positioned(
                  top: (isFollow ? _minimapHeight : 0.0) + 8,
                  left: 8,
                  right: 8,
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

                // 4. Badges hors-champ à gauche (mode follow_camera)
                if (isFollow && offscreen.left.isNotEmpty)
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

                // 5. Badges hors-champ à droite (mode follow_camera)
                if (isFollow && offscreen.right.isNotEmpty)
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
  final double pxPerMeter;
  final double zoomLevel;
  final double topExtraPadding;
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
    required this.pxPerMeter,
    required this.zoomLevel,
    required this.topExtraPadding,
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

      _drawLaneBadgeAndLed(canvas, y, boat, isMe);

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

  void _paintGlobalFit(Canvas canvas, Size size, int boatCount, double topMargin, double laneH) {
    final w = size.width;
    const leftMargin = 54.0;
    const rightMargin = 32.0;
    final trackW = math.max(80.0, w - leftMargin - rightMargin);

    final markerPaint = Paint()
      ..color = const Color(0x2800F0FF)
      ..strokeWidth = 1.0;

    final markerPcts = [0.0, 0.25, 0.5, 0.75, 1.0];
    for (final pct in markerPcts) {
      final x = leftMargin + trackW * pct;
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

    final finishX = leftMargin + trackW;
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
      canvas.drawLine(Offset(leftMargin, y), Offset(finishX, y), separatorPaint);

      for (final pct in markerPcts) {
        final bx = leftMargin + trackW * pct;
        final buoyPaint = Paint()..color = (pct == 1.0 ? AppColors.yellow : AppColors.red);
        canvas.drawCircle(Offset(bx, y), pct == 1.0 ? 3.0 : 2.0, buoyPaint);
      }
    }

    for (int i = 0; i < boats.length; i++) {
      final boat = boats[i];
      final lanePos = visibleLanePositions[boat.userId] ?? i.toDouble();
      final y = topMargin + (lanePos + 0.5) * laneH;
      final isMe = boat.userId == myUserId;

      _drawLaneBadgeAndLed(canvas, y, boat, isMe);

      final progress = math.min(1.0, math.max(0.0, boat.currentDisplayDist / targetDistance));
      final x = leftMargin + trackW * progress;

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

  void _drawLaneBadgeAndLed(Canvas canvas, double y, BoatRenderState boat, bool isMe) {
    final laneLabel = 'L${boat.assignedLane}';
    final laneTp = _cachedText(
      'lane_${laneLabel}_$isMe',
      laneLabel,
      TextStyle(
        color: isMe ? AppColors.cyan : AppColors.textMuted,
        fontSize: 11,
        fontWeight: FontWeight.w800,
        fontFamily: 'monospace',
      ),
    );

    // Fond discret pour lisibilité lors du défilement
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(4, y - 9, 38, 18),
        const Radius.circular(6),
      ),
      Paint()..color = const Color(0xAA060D1D),
    );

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
    final scale = cameraMode == RaceCanvasMode.followCamera ? (1.0 + (zoomLevel - 1.0) * 0.25) : 1.0;
    final hullRx = 16.0 * scale;
    final hullRy = 4.5 * scale;

    final custom = boat.kayak != null
        ? KayakCustomization.fromMap(boat.kayak)
        : (isMe ? myKayakCustomization : null);
    final hullColor = custom?.hullColor ?? (isMe ? AppColors.cyan : defaultColor);
    final bladeColor = custom?.bladeColor ?? (isMe ? AppColors.cyan : Colors.white70);
    final glowColor = custom?.glowColor ?? (isMe ? AppColors.cyan : AppColors.yellow);
    final pattern = custom?.pattern ?? KayakPattern.racingStripe;

    // Sillage d'eau
    final wakePaint = Paint()..color = glowColor.withOpacity(isMe ? 0.30 : 0.16);
    canvas.drawOval(
      Rect.fromCenter(center: Offset(x - hullRx - 6 * scale, y), width: 22 * scale, height: 8 * scale),
      wakePaint,
    );

    // Halo lumineux léger (sans MaskFilter.blur coûteux à 60 fps)
    if (isMe || isFollowed) {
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

    // Animation des rames
    final spm = boat.spm > 0 ? boat.spm : (boat.currentDisplayDist > 0 ? 26.0 : 0.0);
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

    // Bannière pseudo selon préférence
    final namePos = isMe ? regattaPreferences.myNamePosition : regattaPreferences.opponentNamePosition;
    if (namePos == KayakNamePosition.none) return;

    final shortName = boat.name.length > 12 ? '${boat.name.substring(0, 11)}…' : boat.name;
    final botPrefix = boat.isBot ? '🤖 ' : '';
    final roundedDist = boat.currentDisplayDist.round();
    final bannerText = isMe
        ? '★ VOUS : $shortName · ${roundedDist}m'
        : '$botPrefix$shortName · ${roundedDist}m';

    final tp = _cachedText(
      'boat_${boat.userId}_${isMe}_$roundedDist',
      bannerText,
      TextStyle(
        color: isMe ? AppColors.cyan : Colors.white,
        fontSize: isMe ? 11 : 10,
        fontWeight: isMe ? FontWeight.w900 : FontWeight.w700,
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
      Paint()..color = isMe ? const Color(0xEE060F21) : const Color(0xD6060F21),
    );
    canvas.drawRRect(
      rect,
      Paint()
        ..color = isMe ? AppColors.cyan : const Color(0x73FFFFFF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = isMe ? 1.2 : 0.9,
    );

    tp.paint(canvas, Offset(bx, by));
  }

  @override
  bool shouldRepaint(covariant _RegattaCustomPainter oldDelegate) => true;
}

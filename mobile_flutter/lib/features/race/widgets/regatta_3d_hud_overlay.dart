import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/i18n_service.dart';
import '../../../core/utils/system_ui_helper.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/tactile_hud_button.dart';
import '../../ble/models/rowing_metrics.dart';
import '../../ble/services/ble_ftms_service.dart';
import '../../ble/widgets/ble_status_button.dart';
import '../controllers/race_controller.dart';
import '../models/live_racer_metric.dart';
import '../models/metric_trend_tracker.dart';
import '../models/race_session_state.dart';
import '../models/regatta_preferences.dart';
import '../models/stroke_power_tracker.dart';
import 'power_chart_3d_overlay.dart';
import 'virtual_rower_control_bar.dart';

/// HUD transparent façon jeu vidéo superposé à la vue 3D en mode paysage.
class Regatta3DHudOverlay extends ConsumerStatefulWidget {
  final RaceSessionState sessionState;
  final RowingMetrics metrics;
  final RegattaPreferences prefs;
  final String myUserId;
  final bool isLeaderboardOpen;
  final VoidCallback? onOpenDrawer;
  final VoidCallback onExit3D;
  final VoidCallback onToggleCockpit;
  final VoidCallback onCycleCamera;
  final ValueChanged<double>? onZoomChanged;
  final VoidCallback onToggleLeaderboard;
  final VoidCallback onSelectFollow;
  final VoidCallback onOpenSettings;
  final VoidCallback onLeaveRace;
  final VoidCallback? onTogglePowerChart;
  final ValueChanged<RegattaMetricKey>? onToggleChartMetric;
  final VoidCallback? onCyclePowerChartScale;
  final VoidCallback? onCyclePowerChartType;

  const Regatta3DHudOverlay({
    super.key,
    required this.sessionState,
    required this.metrics,
    required this.prefs,
    required this.myUserId,
    required this.isLeaderboardOpen,
    this.onOpenDrawer,
    required this.onExit3D,
    required this.onToggleCockpit,
    required this.onCycleCamera,
    this.onZoomChanged,
    required this.onToggleLeaderboard,
    required this.onSelectFollow,
    required this.onOpenSettings,
    required this.onLeaveRace,
    this.onTogglePowerChart,
    this.onToggleChartMetric,
    this.onCyclePowerChartScale,
    this.onCyclePowerChartType,
  });

  @override
  ConsumerState<Regatta3DHudOverlay> createState() => _Regatta3DHudOverlayState();
}

class _Regatta3DHudOverlayState extends ConsumerState<Regatta3DHudOverlay> {
  final MetricTrendTracker _tracker = MetricTrendTracker();
  final StrokePowerHistoryTracker _powerTracker = StrokePowerHistoryTracker();

  RaceSessionState get sessionState => widget.sessionState;
  RowingMetrics get metrics => widget.metrics;
  RegattaPreferences get prefs => widget.prefs;
  String get myUserId => widget.myUserId;

  @override
  void initState() {
    super.initState();
    _powerTracker.syncRaceContext(
      raceId: widget.sessionState.raceId,
      phase: widget.sessionState.phase,
    );
    if (widget.metrics.instantPower > 0 ||
        widget.metrics.instantPace > 0 ||
        widget.metrics.strokeRate > 0 ||
        widget.metrics.heartRate > 0 ||
        widget.metrics.strokeCount > 0) {
      _powerTracker.recordMetrics(
        instantPower: widget.metrics.instantPower,
        instantPace: widget.metrics.instantPace,
        strokeCount: widget.metrics.strokeCount,
        strokeRate: widget.metrics.strokeRate,
        heartRate: widget.metrics.heartRate,
        elapsedSeconds: widget.sessionState.elapsedTimeSeconds,
      );
    }
  }

  @override
  void didUpdateWidget(covariant Regatta3DHudOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    _powerTracker.syncRaceContext(
      raceId: widget.sessionState.raceId,
      phase: widget.sessionState.phase,
    );
    if (widget.metrics.instantPower != oldWidget.metrics.instantPower ||
        widget.metrics.strokeRate != oldWidget.metrics.strokeRate ||
        widget.metrics.instantPace != oldWidget.metrics.instantPace) {
      _tracker.addSample(
        watts: widget.metrics.instantPower,
        spm: widget.metrics.strokeRate,
        paceSec: widget.metrics.instantPace,
      );
    }
    if (widget.metrics.instantPower != oldWidget.metrics.instantPower ||
        widget.metrics.instantPace != oldWidget.metrics.instantPace ||
        widget.metrics.strokeCount != oldWidget.metrics.strokeCount ||
        widget.metrics.strokeRate != oldWidget.metrics.strokeRate ||
        widget.metrics.heartRate != oldWidget.metrics.heartRate ||
        widget.metrics.elapsedTime != oldWidget.metrics.elapsedTime) {
      _powerTracker.recordMetrics(
        instantPower: widget.metrics.instantPower,
        instantPace: widget.metrics.instantPace,
        strokeCount: widget.metrics.strokeCount,
        strokeRate: widget.metrics.strokeRate,
        heartRate: widget.metrics.heartRate,
        elapsedSeconds: widget.sessionState.elapsedTimeSeconds,
      );
    }
  }

  void _handleClosePowerChart() {
    if (widget.onTogglePowerChart != null) {
      widget.onTogglePowerChart!();
    } else {
      ref.read(regattaPreferencesProvider.notifier).setShowPowerChart3D(false);
    }
  }

  void _handleToggleChartMetric(RegattaMetricKey metric) {
    if (widget.onToggleChartMetric != null) {
      widget.onToggleChartMetric!(metric);
    } else {
      ref.read(regattaPreferencesProvider.notifier).toggleChart3DMetric(metric);
    }
  }

  void _handleCyclePowerChartScale() {
    if (widget.onCyclePowerChartScale != null) {
      widget.onCyclePowerChartScale!();
    } else {
      ref.read(regattaPreferencesProvider.notifier).cyclePowerChartStrokes3D();
    }
  }

  void _handleCyclePowerChartType() {
    if (widget.onCyclePowerChartType != null) {
      widget.onCyclePowerChartType!();
    } else {
      ref.read(regattaPreferencesProvider.notifier).cyclePowerChartType3D();
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);
    final isVirtualRower = ref.watch(bleFtmsServiceProvider).isVirtualRower;
    final rankInfo = _computeMyRank();

    final leftMetrics =
        RegattaPreferences.normalizeHud3DLeftMetrics(prefs.hud3DLeftMetrics);
    final rightConfigured =
        RegattaPreferences.normalizeHud3DRightMetrics(prefs.hud3DRightMetrics);
    final showAutoHr = metrics.heartRate > 0 &&
        !leftMetrics.contains(RegattaMetricKey.heartRate) &&
        !rightConfigured.contains(RegattaMetricKey.heartRate);
    final rightMetrics = <RegattaMetricKey>[
      ...rightConfigured,
      if (showAutoHr) RegattaMetricKey.heartRate,
    ];

    final leftFlex = 2 +
        leftMetrics.fold<int>(0, (sum, k) => sum + _metricFlexWeight(k));
    final rightFlex =
        rightMetrics.fold<int>(0, (sum, k) => sum + _metricFlexWeight(k));

    final eval = _tracker.evaluate(
      currentWatts: metrics.instantPower,
      currentSpm: metrics.strokeRate,
      currentPaceSec: metrics.instantPace,
    );

    final screenSize = MediaQuery.sizeOf(context);
    final cutoutPadding = SystemUiHelper.cutoutOnlyPaddingOf(context);
    final availableWidth = math.max(
      180.0,
      screenSize.width - cutoutPadding.left - cutoutPadding.right - 24.0,
    );
    // Largeur réduite d'au moins 1/4 par rapport à la demi-largeur (50% -> 36%)
    // afin de laisser le rameur central parfaitement visible dans la vue 3D.
    final powerChartWidth = math.min(
      availableWidth,
      math.max(180.0, screenSize.width * 0.36),
    );
    final powerChartHeight = math.max(76.0, screenSize.height * 0.20);
    final activeChartMetrics =
        RegattaPreferences.normalizeChart3DMetrics(prefs.chart3DMetrics);
    final powerChartSamples =
        _powerTracker.recentStrokes(prefs.powerChartStrokes3D);
    final chartWindowAverages = <RegattaMetricKey, double?>{
      for (final m in activeChartMetrics)
        m: _powerTracker.windowAverageForMetric(m, prefs.powerChartStrokes3D),
    };

    return Padding(
      padding: EdgeInsets.fromLTRB(
        cutoutPadding.left + 12,
        cutoutPadding.top + 8,
        cutoutPadding.right + 12,
        cutoutPadding.bottom + 8,
      ),
      child: Column(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            // Barre supérieure : Menu discret + Position/Chrono à gauche, Contrôles tactiles agrandis + Croix à droite
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                if (widget.onOpenDrawer != null) ...[
                  TactileHudButton(
                    iconData: Icons.menu_rounded,
                    opacity: sessionState.isRacing ? 0.50 : 0.95,
                    tooltip: i18n.t('menu_open_tooltip'),
                    onTap: widget.onOpenDrawer,
                  ),
                  const SizedBox(width: 8),
                ],
                _buildTopLeftBadge(rankInfo),
                const SizedBox(width: 8),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: _buildTopRightActions(i18n),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                BleStatusButton(
                  variant: BleStatusButtonVariant.hud,
                  isInActiveSession: sessionState.phase != RacePhase.idle,
                  opacity: sessionState.isRacing ? 0.85 : 1.0,
                ),
                if (sessionState.phase != RacePhase.idle) ...[
                  const SizedBox(width: 8),
                  TactileHudButton(
                    iconData: Icons.close_rounded,
                    accentColor: AppColors.red,
                    tooltip: i18n.t('race_screen_leave_race'),
                    onTap: widget.onLeaveRace,
                  ),
                ],
              ],
            ),

            // Zone inférieure : Mode Test (si actif) + Popup puissance + Barre HUD 3D configurable (gauche + droite)
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (isVirtualRower) ...[
                  const Align(
                    alignment: Alignment.centerRight,
                    child: VirtualRower3DOverlay(),
                  ),
                  const SizedBox(height: 6),
                ],
                if (prefs.showPowerChart3D) ...[
                  Align(
                    alignment: Alignment.centerRight,
                    child: PowerChart3DOverlay(
                      samples: powerChartSamples,
                      liveMetrics: metrics,
                      activeMetrics: activeChartMetrics,
                      windowAverages: chartWindowAverages,
                      strokesWindow: prefs.powerChartStrokes3D,
                      chartType: prefs.powerChartType3D,
                      width: powerChartWidth,
                      height: powerChartHeight,
                      onToggleMetric: _handleToggleChartMetric,
                      onCycleScale: _handleCyclePowerChartScale,
                      onCycleChartType: _handleCyclePowerChartType,
                      onClose: _handleClosePowerChart,
                    ),
                  ),
                  const SizedBox(height: 6),
                ],
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      flex: leftFlex,
                      child: _buildLeftHudCard(leftMetrics, eval, rankInfo, i18n),
                    ),
                    if (rightMetrics.isNotEmpty) ...[
                      const SizedBox(width: 10),
                      Expanded(
                        flex: rightFlex,
                        child: _buildRightHudCard(rightMetrics, rankInfo, i18n),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ],
        ),
    );
  }

  Widget _buildLeftHudCard(
    List<RegattaMetricKey> leftMetrics,
    EffortEvaluation eval,
    ({int rank, int total}) rankInfo,
    I18nNotifier i18n,
  ) {
    final zoneColor = effortZoneColor(eval.zone);
    final zoneLabel = effortZoneCode(eval.zone);

    return Container(
      key: const Key('hud_3d_left_card'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: const Color(0xFF070F1F).withOpacity(0.78),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: zoneColor.withOpacity(0.65),
          width: 1.5,
        ),
        boxShadow: [
          BoxShadow(
            color: zoneColor.withOpacity(0.18),
            blurRadius: 14,
          ),
          BoxShadow(
            color: Colors.black.withOpacity(0.45),
            blurRadius: 12,
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
            decoration: BoxDecoration(
              color: zoneColor.withOpacity(0.18),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: zoneColor.withOpacity(0.7)),
            ),
            child: Text(
              zoneLabel,
              style: TextStyle(
                color: zoneColor,
                fontSize: 11,
                fontWeight: FontWeight.w900,
                letterSpacing: 0.5,
              ),
            ),
          ),
          const SizedBox(width: 8),
          for (int i = 0; i < leftMetrics.length; i++) ...[
            if (i > 0) _buildMetricDivider(height: 28),
            Expanded(
              flex: _metricFlexWeight(leftMetrics[i]),
              child: _buildHudMetricCell(
                leftMetrics[i],
                rankInfo,
                i18n,
                isPrimary: true,
                trend: _trendForMetric(leftMetrics[i], eval),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildRightHudCard(
    List<RegattaMetricKey> rightMetrics,
    ({int rank, int total}) rankInfo,
    I18nNotifier i18n,
  ) {
    return Container(
      key: const Key('hud_3d_right_card'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF060D1D).withOpacity(0.68),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: AppColors.cyan.withOpacity(0.28),
          width: 1,
        ),
      ),
      child: Row(
        children: [
          for (int i = 0; i < rightMetrics.length; i++) ...[
            if (i > 0) _buildMetricDivider(height: 24),
            Expanded(
              flex: _metricFlexWeight(rightMetrics[i]),
              child: _buildHudMetricCell(
                rightMetrics[i],
                rankInfo,
                i18n,
                isPrimary: false,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildMetricDivider({required double height}) {
    return Container(
      width: 1,
      height: height,
      color: Colors.white12,
      margin: const EdgeInsets.symmetric(horizontal: 6),
    );
  }

  int _metricFlexWeight(RegattaMetricKey key) {
    switch (key) {
      case RegattaMetricKey.spm:
      case RegattaMetricKey.heartRate:
      case RegattaMetricKey.position:
        return 2;
      case RegattaMetricKey.speed:
      case RegattaMetricKey.avgSpeed:
        return 4;
      default:
        return 3;
    }
  }

  MetricTrend? _trendForMetric(RegattaMetricKey key, EffortEvaluation eval) {
    switch (key) {
      case RegattaMetricKey.spm:
        return eval.spmTrend;
      case RegattaMetricKey.power:
        return eval.wattsTrend;
      case RegattaMetricKey.pace:
        return eval.paceTrend;
      default:
        return null;
    }
  }

  Widget _buildTopLeftBadge(({int rank, int total}) rankInfo) {
    final isChronoVisible =
        sessionState.isRacing || sessionState.isFinished || sessionState.isDnf;
    final isCountdown15sVisible =
        !sessionState.isFirstStrokeMode &&
        sessionState.phase == RacePhase.countdown15s &&
        sessionState.countdownSeconds > 0 &&
        sessionState.countdownSeconds <= 15;
    final isPublicLobbyCountdownVisible =
        !sessionState.isPrivateSalon &&
        sessionState.phase == RacePhase.lobbyWaiting &&
        sessionState.countdownSeconds > 0;
    final showTimer =
        isChronoVisible || isCountdown15sVisible || isPublicLobbyCountdownVisible;

    if (!showTimer && rankInfo.rank <= 0) {
      return const SizedBox.shrink();
    }

    final timerSec = isChronoVisible
        ? sessionState.elapsedTimeSeconds
        : sessionState.countdownSeconds;
    final m = (timerSec < 0 ? 0 : timerSec) ~/ 60;
    final s = (timerSec < 0 ? 0 : timerSec) % 60;
    final timeStr = '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFF060D1D).withOpacity(0.65),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white24),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (rankInfo.rank > 0) ...[
            Text(
              '${rankInfo.rank}/${rankInfo.total}',
              style: const TextStyle(
                color: AppColors.yellow,
                fontSize: 16,
                fontWeight: FontWeight.w900,
              ),
            ),
            if (showTimer) ...[
              const SizedBox(width: 10),
              Container(width: 1, height: 18, color: Colors.white24),
              const SizedBox(width: 10),
            ],
          ],
          if (showTimer)
            Text(
              key: const Key('hud_3d_top_left_timer'),
              '⏱ $timeStr',
              style: TextStyle(
                color: sessionState.isRacing ? AppColors.cyan : Colors.white,
                fontSize: 15,
                fontWeight: FontWeight.w900,
                fontFamily: 'monospace',
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildTopRightActions(I18nNotifier i18n) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        TactileHudButton(
          iconText: _cameraIcon(prefs.cameraMode3D),
          label: _cameraLabel(prefs.cameraMode3D, i18n),
          active: true,
          onTap: widget.onCycleCamera,
        ),
        const SizedBox(width: 8),
        TactileHudButton(
          iconText: '🏆',
          label: '${sessionState.racers.length}',
          active: widget.isLeaderboardOpen,
          onTap: widget.onToggleLeaderboard,
        ),
        const SizedBox(width: 8),
        TactileHudButton(
          iconText: '🎯',
          label: i18n.t('race_3d_follow'),
          onTap: widget.onSelectFollow,
        ),
        TactileHudButton(
          iconData: Icons.speed_rounded,
          label: 'HUD',
          onTap: widget.onToggleCockpit,
        ),
        const SizedBox(width: 8),
        TactileHudButton(
          key: const Key('home_3d_toggle_to_2d'),
          iconText: '🎮',
          label: '2D',
          tooltip: i18n.t('view_mode_switch_to_2d'),
          onTap: widget.onExit3D,
        ),
        if (widget.onZoomChanged != null) ...[
          const SizedBox(width: 8),
          TactileHudButton(
            iconText: '−',
            label: 'x${prefs.zoomLevel.toStringAsFixed(prefs.zoomLevel % 1 == 0 ? 0 : 1)}',
            onTap: prefs.zoomLevel > 1.0
                ? () => widget.onZoomChanged!((prefs.zoomLevel - 0.5).clamp(1.0, 3.0))
                : null,
          ),
          const SizedBox(width: 6),
          TactileHudButton(
            iconText: '+',
            onTap: prefs.zoomLevel < 3.0
                ? () => widget.onZoomChanged!((prefs.zoomLevel + 0.5).clamp(1.0, 3.0))
                : null,
          ),
        ],
        const SizedBox(width: 8),
        TactileHudButton(
          iconData: Icons.tune_rounded,
          onTap: widget.onOpenSettings,
        ),
      ],
    );
  }

  List<LiveRacerMetric> _dedupedSortedRacers() {
    final dedupMap = <String, LiveRacerMetric>{};
    for (final r in sessionState.racers) {
      final key = r.userId.trim().toLowerCase();
      if (key.isEmpty) continue;
      final existing = dedupMap[key];
      if (existing == null || compareRacersForRanking(r, existing) < 0) {
        dedupMap[key] = r;
      }
    }
    return dedupMap.values.toList()..sort(compareRacersForRanking);
  }

  ({int rank, int total}) _computeMyRank() {
    if (sessionState.isFinished && sessionState.totalRacers > 0 && sessionState.myRank > 0) {
      return (rank: sessionState.myRank, total: sessionState.totalRacers);
    }
    if (sessionState.racers.isEmpty) return (rank: 0, total: 0);
    final sorted = _dedupedSortedRacers();
    final normalizedMyId = myUserId.trim().toLowerCase();
    final idx = sorted.indexWhere((r) => r.userId.trim().toLowerCase() == normalizedMyId);
    return (rank: idx >= 0 ? idx + 1 : 0, total: sorted.length);
  }

  Widget _buildHudMetricCell(
    RegattaMetricKey key,
    ({int rank, int total}) rankInfo,
    I18nNotifier i18n, {
    required bool isPrimary,
    MetricTrend? trend,
  }) {
    final target = sessionState.targetDistance > 0 ? sessionState.targetDistance : 2000;
    final isOnlineRace =
        sessionState.raceId.isNotEmpty && sessionState.raceId != 'offline_solo';
    LiveRacerMetric? myRacer;
    if (isOnlineRace && myUserId.trim().isNotEmpty && sessionState.racers.isNotEmpty) {
      final normId = myUserId.trim().toLowerCase();
      for (final r in sessionState.racers) {
        if (r.userId.trim().toLowerCase() == normId) {
          myRacer = r;
          break;
        }
      }
    }
    final int covered;
    final int remaining;
    if (isOnlineRace && sessionState.phase == RacePhase.finished) {
      covered = target;
      remaining = 0;
    } else if (isOnlineRace && sessionState.phase == RacePhase.racing && myRacer != null) {
      // Distance officielle serveur alignée avec la position du kayak 3D :
      // évite d'afficher 0m restant avant le franchissement officiel de la ligne.
      final officialDist = myRacer.dist > 0 ? myRacer.dist : metrics.totalDistance;
      final clampedCovered = myRacer.isFinished
          ? target
          : officialDist.clamp(0, math.max(0, target - 1)).toInt();
      covered = clampedCovered;
      remaining = myRacer.isFinished ? 0 : math.max(1, target - clampedCovered);
    } else {
      covered = metrics.totalDistance;
      final rawRem = math.max(0, target - covered);
      remaining = (isOnlineRace && sessionState.phase == RacePhase.racing && rawRem == 0)
          ? 1
          : rawRem;
    }
    String label = '';
    String value = '--';
    Color color = Colors.white;

    switch (key) {
      case RegattaMetricKey.chrono:
        label = i18n.t('race_metric_chrono');
        final sec = sessionState.localElapsedSeconds;
        value = '${(sec ~/ 60).toString().padLeft(2, '0')}:${(sec % 60).toString().padLeft(2, '0')}';
        color = AppColors.cyan;
        break;
      case RegattaMetricKey.power:
        label = i18n.t('race_3d_metric_power');
        value = metrics.instantPower > 0 ? '${metrics.instantPower}W' : '--';
        color = AppColors.cyan;
        break;
      case RegattaMetricKey.avgPower:
        label = i18n.t('race_3d_metric_avg_power');
        value = metrics.avgPower > 0 ? '${metrics.avgPower}W' : '--';
        color = AppColors.orange;
        break;
      case RegattaMetricKey.spm:
        label = 'SPM';
        value = metrics.strokeRate > 0 ? metrics.strokeRate.toStringAsFixed(0) : '--';
        break;
      case RegattaMetricKey.speed:
        label = i18n.t('race_3d_metric_speed');
        value = metrics.speedKmh > 0 ? '${metrics.speedKmh.toStringAsFixed(1)} km/h' : '--';
        color = AppColors.green;
        break;
      case RegattaMetricKey.avgSpeed:
        label = i18n.t('race_3d_metric_avg_speed');
        final avgSpd = (metrics.avgPace > 0 && metrics.avgPace < 600) ? (500.0 / metrics.avgPace) * 3.6 : 0.0;
        value = avgSpd > 0 ? '${avgSpd.toStringAsFixed(1)} km/h' : '--';
        color = AppColors.green;
        break;
      case RegattaMetricKey.pace:
        label = '/500M';
        value = _formatPace(metrics.instantPace);
        color = AppColors.yellow;
        break;
      case RegattaMetricKey.avgPace:
        label = i18n.t('race_3d_metric_avg_pace');
        value = _formatPace(metrics.avgPace);
        color = AppColors.yellow;
        break;
      case RegattaMetricKey.position:
        label = i18n.t('race_3d_metric_pos');
        value = rankInfo.rank > 0 ? '${rankInfo.rank}/${rankInfo.total}' : '--';
        color = AppColors.yellow;
        break;
      case RegattaMetricKey.distCovered:
        label = i18n.t('race_3d_metric_dist');
        value = '${covered}m';
        break;
      case RegattaMetricKey.distRemaining:
        label = i18n.t('race_3d_metric_left');
        value = '${remaining}m';
        color = AppColors.cyan;
        break;
      case RegattaMetricKey.distToLeader:
      case RegattaMetricKey.distToPrev:
      case RegattaMetricKey.distToNext:
        label = key == RegattaMetricKey.distToLeader
            ? i18n.t('race_3d_metric_lead')
            : (key == RegattaMetricKey.distToPrev ? i18n.t('race_3d_metric_ahead') : i18n.t('race_3d_metric_behind'));
        value = _computeGap(key);
        break;
      case RegattaMetricKey.heartRate:
        label = '❤️ BPM';
        value = metrics.heartRate > 0 ? '${metrics.heartRate}' : '--';
        color = Colors.pinkAccent;
        break;
      default:
        label = key.name.toUpperCase();
        value = '--';
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            label,
            maxLines: 1,
            style: TextStyle(
              color: isPrimary ? Colors.white60 : Colors.white54,
              fontSize: isPrimary ? 10 : 9,
              fontWeight: FontWeight.w800,
              letterSpacing: isPrimary ? 0.7 : 0.6,
            ),
          ),
        ),
        const SizedBox(height: 1),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Text(
                value,
                maxLines: 1,
                style: TextStyle(
                  color: color,
                  fontSize: isPrimary ? 20.0 : 14.0,
                  fontWeight: FontWeight.w900,
                  fontFamily: 'monospace',
                  height: isPrimary ? 1.05 : 1.1,
                ),
              ),
              if (trend != null) ...[
                const SizedBox(width: 3),
                _buildTrendIcon(trend),
              ],
              if (chart3DSupportedMetrics.contains(key)) ...[
                const SizedBox(width: 4),
                _buildMetricChartToggleButton(key, i18n, isPrimary: isPrimary),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildMetricChartToggleButton(
    RegattaMetricKey metric,
    I18nNotifier i18n, {
    required bool isPrimary,
  }) {
    final activeMetrics =
        RegattaPreferences.normalizeChart3DMetrics(prefs.chart3DMetrics);
    final active = prefs.showPowerChart3D && activeMetrics.contains(metric);
    final accent = chart3DMetricColor(metric);
    final buttonKey = metric == RegattaMetricKey.power
        ? const Key('hud_3d_power_chart_toggle')
        : Key('hud_3d_chart_toggle_${metric.name}');
    final String tooltip;
    switch (metric) {
      case RegattaMetricKey.pace:
        tooltip = i18n.t('race_3d_chart_toggle_pace');
        break;
      case RegattaMetricKey.spm:
        tooltip = i18n.t('race_3d_chart_toggle_spm');
        break;
      case RegattaMetricKey.heartRate:
        tooltip = i18n.t('race_3d_chart_toggle_hr');
        break;
      case RegattaMetricKey.power:
      default:
        tooltip = i18n.t('race_3d_power_chart_toggle');
        break;
    }

    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: buttonKey,
          onTap: () => _handleToggleChartMetric(metric),
          borderRadius: BorderRadius.circular(6),
          child: Container(
            padding: EdgeInsets.all(isPrimary ? 3.5 : 2.5),
            decoration: BoxDecoration(
              color: active
                  ? accent.withOpacity(0.24)
                  : Colors.white.withOpacity(0.08),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: active
                    ? accent.withOpacity(0.90)
                    : Colors.white24,
                width: 1,
              ),
            ),
            child: Icon(
              Icons.show_chart_rounded,
              size: isPrimary ? 14 : 12,
              color: active ? accent : Colors.white70,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTrendIcon(MetricTrend trend) {
    switch (trend) {
      case MetricTrend.up:
        return const Icon(Icons.arrow_upward_rounded, color: Color(0xFF22C55E), size: 14);
      case MetricTrend.down:
        return const Icon(Icons.arrow_downward_rounded, color: Color(0xFFF97316), size: 14);
      case MetricTrend.stable:
        return const Icon(Icons.remove_rounded, color: Colors.white30, size: 12);
    }
  }

  String _formatPace(int sec) {
    if (sec <= 0 || sec >= 600) return '--:--';
    return '${sec ~/ 60}:${(sec % 60).toString().padLeft(2, '0')}';
  }

  String _computeGap(RegattaMetricKey key) {
    if (sessionState.racers.isEmpty) return '--';
    final sorted = _dedupedSortedRacers();
    final normalizedMyId = myUserId.trim().toLowerCase();
    final idx = sorted.indexWhere(
      (r) => r.userId.trim().toLowerCase() == normalizedMyId,
    );
    if (idx < 0) return '--';
    final me = sorted[idx];
    if (key == RegattaMetricKey.distToLeader) {
      if (idx == 0) return '0m';
      final d = (sorted.first.exactDist - me.exactDist).round();
      return d <= 0 ? '0m' : '-${d}m';
    }
    if (key == RegattaMetricKey.distToPrev) {
      if (idx == 0) return '0m';
      final d = (sorted[idx - 1].exactDist - me.exactDist).round();
      return d <= 0 ? '0m' : '-${d}m';
    }
    if (idx >= sorted.length - 1) return '--';
    final d = (me.exactDist - sorted[idx + 1].exactDist).round();
    return '+${math.max(0, d)}m';
  }

  String _cameraIcon(Regatta3DCameraMode mode) {
    switch (mode) {
      case Regatta3DCameraMode.chase:
        return '🎥';
      case Regatta3DCameraMode.firstPerson:
        return '👁️';
      case Regatta3DCameraMode.broadcast:
        return '🚁';
    }
  }

  String _cameraLabel(Regatta3DCameraMode mode, I18nNotifier i18n) {
    switch (mode) {
      case Regatta3DCameraMode.chase:
        return i18n.t('race_3d_cam_chase');
      case Regatta3DCameraMode.firstPerson:
        return i18n.t('race_3d_cam_first_person');
      case Regatta3DCameraMode.broadcast:
        return i18n.t('race_3d_cam_broadcast');
    }
  }
}

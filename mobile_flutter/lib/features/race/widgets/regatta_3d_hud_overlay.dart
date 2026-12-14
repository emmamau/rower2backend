import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/i18n_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/orientation_lock_button.dart';
import '../../../core/widgets/tactile_hud_button.dart';
import '../../ble/models/rowing_metrics.dart';
import '../../ble/services/ble_ftms_service.dart';
import '../../ble/widgets/ble_status_button.dart';
import '../controllers/race_controller.dart';
import '../models/live_racer_metric.dart';
import '../models/race_session_state.dart';
import '../models/regatta_preferences.dart';
import 'live_effort_trio_card.dart';
import 'virtual_rower_control_bar.dart';

/// HUD transparent façon jeu vidéo superposé à la vue 3D en mode paysage.
class Regatta3DHudOverlay extends ConsumerWidget {
  final RaceSessionState sessionState;
  final RowingMetrics metrics;
  final RegattaPreferences prefs;
  final String myUserId;
  final bool isLeaderboardOpen;
  final VoidCallback? onOpenDrawer;
  final VoidCallback onExit3D;
  final VoidCallback onToggleCockpit;
  final VoidCallback onCycleCamera;
  final VoidCallback onCycleScenery;
  final ValueChanged<double>? onZoomChanged;
  final VoidCallback onToggleLeaderboard;
  final VoidCallback onSelectFollow;
  final VoidCallback onOpenSettings;
  final VoidCallback onLeaveRace;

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
    required this.onCycleScenery,
    this.onZoomChanged,
    required this.onToggleLeaderboard,
    required this.onSelectFollow,
    required this.onOpenSettings,
    required this.onLeaveRace,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);
    final isVirtualRower = ref.watch(bleFtmsServiceProvider).isVirtualRower;
    final rankInfo = _computeMyRank();
    final selectedMetrics = prefs.selectedMetrics.isNotEmpty
        ? prefs.selectedMetrics
        : defaultRegattaMetrics;

    final secondaryMetrics = selectedMetrics
        .where((k) =>
            k != RegattaMetricKey.spm &&
            k != RegattaMetricKey.power &&
            k != RegattaMetricKey.pace)
        .toList();

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            // Barre supérieure : Menu discret + Position/Chrono à gauche, Contrôles tactiles agrandis + Croix à droite
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                if (onOpenDrawer != null) ...[
                  TactileHudButton(
                    iconData: Icons.menu_rounded,
                    opacity: sessionState.isRacing ? 0.50 : 0.95,
                    tooltip: i18n.t('menu_open_tooltip'),
                    onTap: onOpenDrawer,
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
                const SizedBox(width: 8),
                OrientationLockButton(
                  variant: OrientationLockButtonVariant.hud,
                  opacity: sessionState.isRacing ? 0.85 : 1.0,
                ),
                if (sessionState.phase != RacePhase.idle) ...[
                  const SizedBox(width: 8),
                  TactileHudButton(
                    iconData: Icons.close_rounded,
                    accentColor: AppColors.red,
                    tooltip: i18n.t('race_screen_leave_race'),
                    onTap: onLeaveRace,
                  ),
                ],
              ],
            ),

            // Zone inférieure : Mode Test (si actif) + Carte Trio (Cadence/Watts/Allure) + Métriques secondaires
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (isVirtualRower) ...[
                  const Align(
                    alignment: Alignment.centerRight,
                    child: VirtualRower3DOverlay(),
                  ),
                  const SizedBox(height: 8),
                ],
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      flex: 3,
                      child: LiveEffortTrioCard(
                        metrics: metrics,
                        compact: true,
                      ),
                    ),
                    if (secondaryMetrics.isNotEmpty || metrics.heartRate > 0) ...[
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 2,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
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
                              for (int i = 0; i < secondaryMetrics.length; i++) ...[
                                if (i > 0)
                                  Container(
                                    width: 1,
                                    height: 24,
                                    color: Colors.white12,
                                    margin: const EdgeInsets.symmetric(horizontal: 6),
                                  ),
                                Expanded(
                                  child: _buildCompactMetric(secondaryMetrics[i], rankInfo, i18n),
                                ),
                              ],
                              if (metrics.heartRate > 0 &&
                                  !secondaryMetrics.contains(RegattaMetricKey.heartRate)) ...[
                                if (secondaryMetrics.isNotEmpty)
                                  Container(
                                    width: 1,
                                    height: 24,
                                    color: Colors.white12,
                                    margin: const EdgeInsets.symmetric(horizontal: 6),
                                  ),
                                Expanded(
                                  child: _buildCompactMetric(RegattaMetricKey.heartRate, rankInfo, i18n),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopLeftBadge(({int rank, int total}) rankInfo) {
    final timerSec = (sessionState.isRacing || sessionState.isFinished || sessionState.isDnf)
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
            const SizedBox(width: 10),
            Container(width: 1, height: 18, color: Colors.white24),
            const SizedBox(width: 10),
          ],
          Text(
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
          onTap: onCycleCamera,
        ),
        const SizedBox(width: 8),
        TactileHudButton(
          iconText: _sceneryIcon(prefs.scenery3D),
          label: _sceneryShortLabel(prefs.scenery3D, i18n),
          active: prefs.scenery3D != Regatta3DScenery.nature,
          onTap: onCycleScenery,
        ),
        const SizedBox(width: 8),
        TactileHudButton(
          iconText: '🏆',
          label: '${sessionState.racers.length}',
          active: isLeaderboardOpen,
          onTap: onToggleLeaderboard,
        ),
        const SizedBox(width: 8),
        TactileHudButton(
          iconText: '🎯',
          label: i18n.t('race_3d_follow'),
          onTap: onSelectFollow,
        ),
        TactileHudButton(
          iconData: Icons.speed_rounded,
          label: 'HUD',
          onTap: onToggleCockpit,
        ),
        if (sessionState.phase != RacePhase.idle) ...[
          const SizedBox(width: 8),
          TactileHudButton(
            iconText: '🎮',
            label: '2D',
            onTap: onExit3D,
          ),
        ],
        if (onZoomChanged != null) ...[
          const SizedBox(width: 8),
          TactileHudButton(
            iconText: '−',
            label: 'x${prefs.zoomLevel.toStringAsFixed(prefs.zoomLevel % 1 == 0 ? 0 : 1)}',
            onTap: prefs.zoomLevel > 1.0
                ? () => onZoomChanged!((prefs.zoomLevel - 0.5).clamp(1.0, 3.0))
                : null,
          ),
          const SizedBox(width: 6),
          TactileHudButton(
            iconText: '+',
            onTap: prefs.zoomLevel < 3.0
                ? () => onZoomChanged!((prefs.zoomLevel + 0.5).clamp(1.0, 3.0))
                : null,
          ),
        ],
        const SizedBox(width: 8),
        TactileHudButton(
          iconData: Icons.tune_rounded,
          onTap: onOpenSettings,
        ),
      ],
    );
  }

  ({int rank, int total}) _computeMyRank() {
    if (sessionState.isFinished && sessionState.totalRacers > 0 && sessionState.myRank > 0) {
      return (rank: sessionState.myRank, total: sessionState.totalRacers);
    }
    if (sessionState.racers.isEmpty) return (rank: 0, total: 0);
    final sorted = List<LiveRacerMetric>.from(sessionState.racers)
      ..sort(compareRacersForRanking);
    final normalizedMyId = myUserId.trim().toLowerCase();
    final idx = sorted.indexWhere((r) => r.userId.trim().toLowerCase() == normalizedMyId);
    return (rank: idx >= 0 ? idx + 1 : 0, total: sorted.length);
  }

  Widget _buildCompactMetric(RegattaMetricKey key, ({int rank, int total}) rankInfo, I18nNotifier i18n) {
    final target = sessionState.targetDistance > 0 ? sessionState.targetDistance : 2000;
    final covered = metrics.totalDistance;
    final remaining = math.max(0, target - covered);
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
        value = '${metrics.instantPower}W';
        color = AppColors.cyan;
        break;
      case RegattaMetricKey.avgPower:
        label = i18n.t('race_3d_metric_avg_power');
        value = '${metrics.avgPower}W';
        color = AppColors.orange;
        break;
      case RegattaMetricKey.spm:
        label = 'SPM';
        value = metrics.strokeRate.toStringAsFixed(0);
        break;
      case RegattaMetricKey.speed:
        label = i18n.t('race_3d_metric_speed');
        value = '${metrics.speedKmh.toStringAsFixed(1)} km/h';
        color = AppColors.green;
        break;
      case RegattaMetricKey.avgSpeed:
        label = i18n.t('race_3d_metric_avg_speed');
        final avgSpd = (metrics.avgPace > 0 && metrics.avgPace < 600) ? (500.0 / metrics.avgPace) * 3.6 : 0.0;
        value = '${avgSpd.toStringAsFixed(1)} km/h';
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
        Text(
          label,
          style: const TextStyle(color: Colors.white54, fontSize: 9, fontWeight: FontWeight.w800, letterSpacing: 0.6),
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 1),
        Text(
          value,
          style: TextStyle(color: color, fontSize: 13.5, fontWeight: FontWeight.w900, fontFamily: 'monospace'),
          overflow: TextOverflow.ellipsis,
        ),
      ],
    );
  }

  String _formatPace(int sec) {
    if (sec <= 0 || sec >= 600) return '--:--';
    return '${sec ~/ 60}:${(sec % 60).toString().padLeft(2, '0')}';
  }

  String _computeGap(RegattaMetricKey key) {
    if (sessionState.racers.isEmpty) return '--';
    final sorted = List<LiveRacerMetric>.from(sessionState.racers)
      ..sort((a, b) => b.exactDist.compareTo(a.exactDist));
    final idx = sorted.indexWhere((r) => r.userId == myUserId);
    if (idx < 0) return '--';
    final me = sorted[idx];
    if (key == RegattaMetricKey.distToLeader) {
      final d = (sorted.first.exactDist - me.exactDist).round();
      return d <= 0 ? '0m' : '-${d}m';
    }
    if (key == RegattaMetricKey.distToPrev) {
      if (idx == 0) return '0m';
      final d = (sorted[idx - 1].exactDist - me.exactDist).round();
      return '-${d}m';
    }
    if (idx >= sorted.length - 1) return '--';
    final d = (me.exactDist - sorted[idx + 1].exactDist).round();
    return '+${d}m';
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

  String _sceneryIcon(Regatta3DScenery scenery) {
    switch (scenery) {
      case Regatta3DScenery.nature:
        return '🌲';
      case Regatta3DScenery.paris:
        return '🗼';
      case Regatta3DScenery.newYork:
        return '🗽';
      case Regatta3DScenery.venice:
        return '🏛️';
      case Regatta3DScenery.cairo:
        return '🏜️';
      case Regatta3DScenery.london:
        return '🎡';
      case Regatta3DScenery.istanbul:
        return '🕌';
      case Regatta3DScenery.budapest:
        return '🌉';
      case Regatta3DScenery.phnomPenh:
        return '🛕';
      case Regatta3DScenery.delft:
        return '🌷';
    }
  }

  String _sceneryShortLabel(Regatta3DScenery scenery, I18nNotifier i18n) {
    switch (scenery) {
      case Regatta3DScenery.nature:
        return i18n.t('race_3d_scenery_nature');
      case Regatta3DScenery.paris:
        return i18n.t('race_3d_scenery_paris');
      case Regatta3DScenery.newYork:
        return i18n.t('race_3d_scenery_new_york');
      case Regatta3DScenery.venice:
        return i18n.t('race_3d_scenery_venice');
      case Regatta3DScenery.cairo:
        return i18n.t('race_3d_scenery_cairo');
      case Regatta3DScenery.london:
        return i18n.t('race_3d_scenery_london');
      case Regatta3DScenery.istanbul:
        return i18n.t('race_3d_scenery_istanbul');
      case Regatta3DScenery.budapest:
        return i18n.t('race_3d_scenery_budapest');
      case Regatta3DScenery.phnomPenh:
        return i18n.t('race_3d_scenery_phnom_penh');
      case Regatta3DScenery.delft:
        return i18n.t('race_3d_scenery_delft');
    }
  }
}

import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/i18n_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../ble/models/rowing_metrics.dart';
import '../../ble/services/ble_ftms_service.dart';
import '../models/live_racer_metric.dart';
import '../models/race_session_state.dart';
import '../models/regatta_preferences.dart';
import 'virtual_rower_control_bar.dart';

/// HUD transparent façon jeu vidéo superposé à la vue 3D en mode paysage.
class Regatta3DHudOverlay extends ConsumerWidget {
  final RaceSessionState sessionState;
  final RowingMetrics metrics;
  final RegattaPreferences prefs;
  final String myUserId;
  final bool isLeaderboardOpen;
  final VoidCallback onExit3D;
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
    required this.onExit3D,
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

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            // Barre supérieure : Position + Chrono à gauche, Contrôles scrollables + Croix épinglée à droite
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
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
                const SizedBox(width: 6),
                _HudPillButton(
                  icon: '✕',
                  label: '',
                  onTap: onLeaveRace,
                ),
              ],
            ),

            // Zone inférieure : Mode Test en sur-impression (si actif) + Bandeau métriques translucide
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
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                  decoration: BoxDecoration(
                    color: const Color(0xFF060D1D).withOpacity(0.62),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppColors.cyan.withOpacity(0.32), width: 1),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.35),
                        blurRadius: 12,
                      ),
                    ],
                  ),
                  child: Row(
                    children: [
                      for (int i = 0; i < selectedMetrics.length; i++) ...[
                        if (i > 0)
                          Container(
                            width: 1,
                            height: 24,
                            color: Colors.white12,
                            margin: const EdgeInsets.symmetric(horizontal: 6),
                          ),
                        Expanded(
                          child: _buildCompactMetric(selectedMetrics[i], rankInfo, i18n),
                        ),
                      ],
                      if (metrics.heartRate > 0 &&
                          !selectedMetrics.contains(RegattaMetricKey.heartRate)) ...[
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
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopLeftBadge(({int rank, int total}) rankInfo) {
    final timerSec = sessionState.isRacing
        ? sessionState.localElapsedSeconds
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
        _HudPillButton(
          icon: _cameraIcon(prefs.cameraMode3D),
          label: _cameraLabel(prefs.cameraMode3D, i18n),
          active: true,
          onTap: onCycleCamera,
        ),
        const SizedBox(width: 6),
        _HudPillButton(
          icon: _sceneryIcon(prefs.scenery3D),
          label: _sceneryShortLabel(prefs.scenery3D, i18n),
          active: prefs.scenery3D != Regatta3DScenery.nature,
          onTap: onCycleScenery,
        ),
        const SizedBox(width: 6),
        _HudPillButton(
          icon: '🏆',
          label: '${sessionState.racers.length}',
          active: isLeaderboardOpen,
          onTap: onToggleLeaderboard,
        ),
        const SizedBox(width: 6),
        _HudPillButton(
          icon: '🎯',
          label: i18n.t('race_3d_follow'),
          onTap: onSelectFollow,
        ),
        const SizedBox(width: 6),
        _HudPillButton(
          icon: '🎮',
          label: '2D',
          onTap: onExit3D,
        ),
        if (onZoomChanged != null) ...[
          const SizedBox(width: 6),
          _HudPillButton(
            icon: '−',
            label: 'x${prefs.zoomLevel.toStringAsFixed(prefs.zoomLevel % 1 == 0 ? 0 : 1)}',
            onTap: prefs.zoomLevel > 1.0
                ? () => onZoomChanged!((prefs.zoomLevel - 0.5).clamp(1.0, 3.0))
                : null,
          ),
          const SizedBox(width: 6),
          _HudPillButton(
            icon: '+',
            label: '',
            onTap: prefs.zoomLevel < 3.0
                ? () => onZoomChanged!((prefs.zoomLevel + 0.5).clamp(1.0, 3.0))
                : null,
          ),
        ],
        const SizedBox(width: 6),
        _HudPillButton(
          icon: '⚙️',
          label: '',
          onTap: onOpenSettings,
        ),
      ],
    );
  }

  ({int rank, int total}) _computeMyRank() {
    if (sessionState.racers.isEmpty) return (rank: 0, total: 0);
    final sorted = List<LiveRacerMetric>.from(sessionState.racers)
      ..sort((a, b) => b.exactDist.compareTo(a.exactDist));
    final idx = sorted.indexWhere((r) => r.userId == myUserId);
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
        label = 'CHRONO';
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
        label = 'POS';
        value = rankInfo.rank > 0 ? '${rankInfo.rank}/${rankInfo.total}' : '--';
        color = AppColors.yellow;
        break;
      case RegattaMetricKey.distCovered:
        label = 'DIST.';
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
        return 'TV';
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
    }
  }
}

class _HudPillButton extends StatelessWidget {
  final String icon;
  final String label;
  final bool active;
  final VoidCallback? onTap;

  const _HudPillButton({
    required this.icon,
    required this.label,
    this.active = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: label.isEmpty ? 10 : 11, vertical: 6),
          decoration: BoxDecoration(
            color: active
                ? AppColors.cyan.withOpacity(0.22)
                : const Color(0xFF060D1D).withOpacity(0.65),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: active ? AppColors.cyan : Colors.white24,
              width: 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(icon, style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w800)),
              if (label.isNotEmpty) ...[
                const SizedBox(width: 5),
                Text(
                  label,
                  style: TextStyle(
                    color: active ? AppColors.cyan : Colors.white,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

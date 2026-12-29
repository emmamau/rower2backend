import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/i18n_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/tactile_hud_button.dart';
import '../../ble/models/rowing_metrics.dart';
import '../models/race_session_state.dart';
import '../models/regatta_preferences.dart';
import 'live_effort_trio_card.dart';

class TelemetryHudBar extends ConsumerWidget {
  final RowingMetrics metrics;
  final RaceSessionState raceState;
  final VoidCallback onToggleCockpit;
  final VoidCallback? onOpenSettings;

  const TelemetryHudBar({
    super.key,
    required this.metrics,
    required this.raceState,
    required this.onToggleCockpit,
    this.onOpenSettings,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);
    final prefs = ref.watch(regattaPreferencesProvider);
    final selected = prefs.selectedMetrics.isNotEmpty
        ? prefs.selectedMetrics
        : defaultRegattaMetrics;
    final isPortrait =
        MediaQuery.orientationOf(context) == Orientation.portrait;

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: 10,
        vertical: isPortrait ? 6 : 8,
      ),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: const Border(
          top: BorderSide(color: AppColors.cardBorder, width: 1.2),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.5),
            blurRadius: 10,
            offset: const Offset(0, -3),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: isPortrait
            ? _buildPortraitLayout(selected, i18n)
            : _buildLandscapeLayout(selected, i18n),
      ),
    );
  }

  Widget _buildLandscapeLayout(List<RegattaMetricKey> selected, I18nNotifier i18n) {
    final secondary = selected
        .where((k) =>
            k != RegattaMetricKey.spm &&
            k != RegattaMetricKey.power &&
            k != RegattaMetricKey.pace)
        .toList();

    return Row(
      children: [
        Expanded(
          flex: 3,
          child: LiveEffortTrioCard(metrics: metrics, compact: true),
        ),
        if (secondary.isNotEmpty) ...[
          const SizedBox(width: 8),
          Expanded(
            flex: 2,
            child: Row(
              children: [
                for (int i = 0; i < secondary.length; i++) ...[
                  if (i > 0) _buildDivider(),
                  Expanded(
                    child: _buildMetricCell(secondary[i], i18n),
                  ),
                ],
              ],
            ),
          ),
        ],
        if (metrics.heartRate > 0 && !selected.contains(RegattaMetricKey.heartRate)) ...[
          _buildDivider(),
          _buildAutoHeartRateBadge(),
        ],
        if (onOpenSettings != null) ...[
          const SizedBox(width: 6),
          TactileHudButton(
            iconData: Icons.tune_rounded,
            tooltip: i18n.t('race_hud_settings'),
            onTap: onOpenSettings,
          ),
        ],
        const SizedBox(width: 6),
        TactileHudButton(
          iconData: Icons.fullscreen_rounded,
          accentColor: AppColors.cyan,
          tooltip: i18n.t('race_hud_fullscreen_cockpit'),
          onTap: onToggleCockpit,
        ),
      ],
    );
  }

  Widget _buildPortraitLayout(List<RegattaMetricKey> selected, I18nNotifier i18n) {
    final secondary = selected
        .where((k) =>
            k != RegattaMetricKey.spm &&
            k != RegattaMetricKey.power &&
            k != RegattaMetricKey.pace)
        .take(3)
        .toList();

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        LiveEffortTrioCard(metrics: metrics, compact: true),
        if (secondary.isNotEmpty) ...[
          const SizedBox(height: 6),
          _buildPortraitMetricRow(secondary, i18n),
        ],
        const SizedBox(height: 6),
        _buildPortraitBottomTimerBar(i18n, selected),
      ],
    );
  }

  Widget _buildPortraitMetricRow(List<RegattaMetricKey> rowMetrics, I18nNotifier i18n) {
    return Row(
      children: [
        for (int i = 0; i < 3; i++) ...[
          if (i > 0) _buildDivider(),
          Expanded(
            child: i < rowMetrics.length
                ? _buildMetricCell(rowMetrics[i], i18n)
                : const SizedBox.shrink(),
          ),
        ],
      ],
    );
  }

  Widget _buildPortraitBottomTimerBar(I18nNotifier i18n, List<RegattaMetricKey> selected) {
    final timer = _resolvePortraitTimer(i18n);
    final showAutoHr = metrics.heartRate > 0 && !selected.contains(RegattaMetricKey.heartRate);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: timer.bgColor,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: timer.borderColor, width: 1),
      ),
      child: Row(
        children: [
          const Text('⏱️', style: TextStyle(fontSize: 13)),
          const SizedBox(width: 6),
          Text(
            timer.label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.7,
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              timer.sub,
              style: const TextStyle(
                color: Colors.white54,
                fontSize: 10,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.4,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (showAutoHr) ...[
            _buildAutoHeartRateBadge(),
            const SizedBox(width: 8),
          ],
          Text(
            timer.value,
            style: TextStyle(
              color: timer.valueColor,
              fontSize: 16,
              fontWeight: FontWeight.w900,
              fontFamily: 'monospace',
              letterSpacing: 0.5,
            ),
          ),
          const SizedBox(width: 6),
          if (metrics.heartRate > 0 && !selected.contains(RegattaMetricKey.heartRate)) ...[
          _buildDivider(),
          _buildAutoHeartRateBadge(),
        ],
        if (onOpenSettings != null)
            IconButton(
              icon: const Icon(Icons.tune, color: Colors.white70, size: 19),
              tooltip: i18n.t('race_hud_settings'),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
              visualDensity: VisualDensity.compact,
              onPressed: onOpenSettings,
            ),
          IconButton(
            icon: const Icon(Icons.fullscreen, color: AppColors.cyan, size: 22),
            tooltip: i18n.t('race_hud_fullscreen_cockpit'),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
            visualDensity: VisualDensity.compact,
            onPressed: onToggleCockpit,
          ),
        ],
      ),
    );
  }

  ({
    String label,
    String sub,
    String value,
    Color valueColor,
    Color borderColor,
    Color bgColor,
  }) _resolvePortraitTimer(I18nNotifier i18n) {
    if (raceState.isFinished || raceState.isDnf) {
      return (
        label: i18n.t('race_metric_chrono'),
        sub: i18n.t('race_hud_timer_finished'),
        value: _formatMinSec(raceState.elapsedTimeSeconds),
        valueColor: AppColors.green,
        borderColor: AppColors.green.withOpacity(0.65),
        bgColor: AppColors.green.withOpacity(0.08),
      );
    }
    if (raceState.isRacing) {
      return (
        label: i18n.t('race_metric_chrono'),
        sub: i18n.t('race_hud_timer_racing'),
        value: _formatMinSec(raceState.elapsedTimeSeconds),
        valueColor: AppColors.cyan,
        borderColor: AppColors.cyan.withOpacity(0.65),
        bgColor: AppColors.cyan.withOpacity(0.07),
      );
    }
    if (raceState.phase == RacePhase.countdown15s ||
        raceState.countdownSeconds > 0) {
      final isImminent = raceState.countdownSeconds <= 15;
      return (
        label: i18n.t('race_hud_timer_start'),
        sub: isImminent
            ? i18n.t('race_hud_timer_imminent')
            : i18n.t('race_hud_timer_before_start'),
        value: _formatMinSec(raceState.countdownSeconds),
        valueColor: AppColors.yellow,
        borderColor: AppColors.yellow.withOpacity(0.75),
        bgColor: AppColors.yellow.withOpacity(0.08),
      );
    }
    return (
      label: i18n.t('race_hud_timer_waiting'),
      sub: raceState.isBleRowerReady
          ? i18n.t('race_hud_timer_ready')
          : i18n.t('race_hud_timer_standby'),
      value: '--:--',
      valueColor: Colors.white70,
      borderColor: Colors.white.withOpacity(0.16),
      bgColor: const Color(0xFF060D1D).withOpacity(0.88),
    );
  }

  String _formatMinSec(int totalSeconds) {
    final safe = totalSeconds < 0 ? 0 : totalSeconds;
    final m = safe ~/ 60;
    final s = safe % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  Widget _buildMetricCell(RegattaMetricKey key, I18nNotifier i18n) {
    final resolved = _resolveMetric(key, i18n);
    return _buildMetricItem(
      label: resolved.label,
      value: resolved.value,
      unit: resolved.unit,
      sub: resolved.sub,
      valueColor: resolved.color,
    );
  }

  ({String label, String value, String unit, String sub, Color color}) _resolveMetric(
    RegattaMetricKey key,
    I18nNotifier i18n,
  ) {
    final target = raceState.targetDistance > 0 ? raceState.targetDistance : 2000;
    final isOnlineRace =
        raceState.raceId.isNotEmpty && raceState.raceId != 'offline_solo';
    final normMyId = raceState.myUserId.trim().toLowerCase();
    int? officialMyDist;
    bool officialMyFinished = false;
    if (isOnlineRace && normMyId.isNotEmpty && raceState.racers.isNotEmpty) {
      for (final r in raceState.racers) {
        if (r.userId.trim().toLowerCase() == normMyId) {
          officialMyDist = r.dist;
          officialMyFinished = r.isFinished;
          break;
        }
      }
    }
    final int distCovered;
    final int distRemaining;
    if (isOnlineRace && raceState.phase == RacePhase.finished) {
      distCovered = target;
      distRemaining = 0;
    } else if (isOnlineRace && raceState.phase == RacePhase.racing && officialMyDist != null) {
      final resolvedDist = officialMyDist > 0 ? officialMyDist : metrics.totalDistance;
      distCovered = officialMyFinished
          ? target
          : resolvedDist.clamp(0, math.max(0, target - 1)).toInt();
      distRemaining = officialMyFinished ? 0 : math.max(1, target - distCovered);
    } else {
      distCovered = metrics.totalDistance;
      final rawRem = math.max(0, target - distCovered);
      distRemaining = (isOnlineRace && raceState.phase == RacePhase.racing && rawRem == 0)
          ? 1
          : rawRem;
    }
    final avgSpeedKmh = (metrics.avgPace > 0 && metrics.avgPace < 600)
        ? (500.0 / metrics.avgPace) * 3.6
        : 0.0;

    switch (key) {
      case RegattaMetricKey.chrono:
        final sec = raceState.localElapsedSeconds;
        final m = sec ~/ 60;
        final s = sec % 60;
        return (
          label: i18n.t('race_metric_chrono'),
          value: '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}',
          unit: '',
          sub: i18n.t('race_hud_elapsed'),
          color: AppColors.cyan,
        );
      case RegattaMetricKey.power:
        return (
          label: i18n.t('race_hud_power'),
          value: '${metrics.instantPower}',
          unit: 'W',
          sub: i18n.t('race_hud_sub_avg', {'val': '${metrics.avgPower}W'}),
          color: AppColors.cyan,
        );
      case RegattaMetricKey.avgPower:
        return (
          label: i18n.t('race_hud_avg_power'),
          value: '${metrics.avgPower}',
          unit: 'W',
          sub: i18n.t('race_hud_sub_now', {'val': '${metrics.instantPower}W'}),
          color: AppColors.orange,
        );
      case RegattaMetricKey.spm:
        return (
          label: 'SPM',
          value: metrics.strokeRate.toStringAsFixed(0),
          unit: 'spm',
          sub: i18n.t('race_hud_sub_strokes', {'count': metrics.strokeCount}),
          color: Colors.white,
        );
      case RegattaMetricKey.speed:
        return (
          label: i18n.t('race_hud_speed'),
          value: metrics.speedKmh.toStringAsFixed(1),
          unit: 'km/h',
          sub: i18n.t('race_hud_sub_avg', {'val': avgSpeedKmh.toStringAsFixed(1)}),
          color: AppColors.cyan,
        );
      case RegattaMetricKey.avgSpeed:
        return (
          label: i18n.t('race_hud_avg_speed'),
          value: avgSpeedKmh.toStringAsFixed(1),
          unit: 'km/h',
          sub: i18n.t('race_hud_sub_now', {'val': metrics.speedKmh.toStringAsFixed(1)}),
          color: AppColors.cyan,
        );
      case RegattaMetricKey.pace:
        return (
          label: i18n.t('race_hud_pace'),
          value: metrics.formattedPace.replaceAll('/500m', ''),
          unit: '/500m',
          sub: i18n.t('race_hud_sub_avg', {'val': metrics.formattedAvgPace.replaceAll('/500m', '')}),
          color: Colors.white,
        );
      case RegattaMetricKey.avgPace:
        return (
          label: i18n.t('race_hud_avg_pace'),
          value: metrics.formattedAvgPace.replaceAll('/500m', ''),
          unit: '/500m',
          sub: i18n.t('race_hud_sub_now', {'val': metrics.formattedPace.replaceAll('/500m', '')}),
          color: Colors.white,
        );
      case RegattaMetricKey.position:
        final hasRank = raceState.myRank > 0;
        final isTrueLeader = raceState.myRank == 1 && (distCovered > 0 || raceState.isFinished);
        return (
          label: i18n.t('race_hud_rank'),
          value: hasRank ? i18n.t('race_hud_rank_value', {'rank': raceState.myRank}) : '--',
          unit: hasRank ? '/${raceState.totalRacers}' : '',
          sub: raceState.distToLeader > 0
              ? '-${raceState.distToLeader}m'
              : (isTrueLeader ? i18n.t('race_hud_leader_badge') : '--'),
          color: isTrueLeader ? AppColors.green : AppColors.yellow,
        );
      case RegattaMetricKey.distCovered:
        return (
          label: i18n.t('race_hud_covered'),
          value: '$distCovered',
          unit: 'm',
          sub: i18n.t('race_hud_sub_goal', {'goal': '${target}m'}),
          color: AppColors.yellow,
        );
      case RegattaMetricKey.distRemaining:
        return (
          label: i18n.t('race_hud_left'),
          value: '$distRemaining',
          unit: 'm',
          sub: '${((distCovered / target) * 100).clamp(0, 100).round()}%',
          color: AppColors.yellow,
        );
      case RegattaMetricKey.distToPrev:
        return (
          label: i18n.t('race_hud_ahead'),
          value: '${raceState.distToPrev}',
          unit: 'm',
          sub: i18n.t('race_hud_prev_boat'),
          color: AppColors.orange,
        );
      case RegattaMetricKey.distToLeader:
        final isLeaderHere = raceState.myRank == 1 && (distCovered > 0 || raceState.isFinished);
        return (
          label: i18n.t('race_hud_leader'),
          value: '${raceState.distToLeader}',
          unit: 'm',
          sub: isLeaderHere ? i18n.t('race_hud_leader_badge') : '#1',
          color: AppColors.yellow,
        );
      case RegattaMetricKey.distToNext:
        return (
          label: i18n.t('race_hud_behind'),
          value: '${raceState.distToNext}',
          unit: 'm',
          sub: i18n.t('race_hud_next_boat'),
          color: AppColors.green,
        );
      case RegattaMetricKey.heartRate:
        return (
          label: '❤️ ${i18n.t('race_cockpit_metric_heart_rate').toUpperCase()}',
          value: metrics.heartRate > 0 ? '${metrics.heartRate}' : '--',
          unit: 'bpm',
          sub: i18n.t('race_hud_hr_short'),
          color: Colors.pinkAccent,
        );
      case RegattaMetricKey.force:
      case RegattaMetricKey.work:
      case RegattaMetricKey.none:
        return (
          label: 'SPM',
          value: metrics.strokeRate.toStringAsFixed(0),
          unit: 'spm',
          sub: '${metrics.strokeCount}',
          color: Colors.white,
        );
    }
  }

  Widget _buildAutoHeartRateBadge() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.pinkAccent.withOpacity(0.16),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.pinkAccent.withOpacity(0.5)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.favorite, color: Colors.pinkAccent, size: 12),
          const SizedBox(width: 4),
          Text(
            '${metrics.heartRate}',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w900,
              fontFamily: 'monospace',
            ),
          ),
          const SizedBox(width: 2),
          const Text(
            'bpm',
            style: TextStyle(
              color: Colors.pinkAccent,
              fontSize: 9,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMetricItem({
    required String label,
    required String value,
    required String unit,
    required String sub,
    required Color valueColor,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(
          label,
          style: const TextStyle(
            color: AppColors.textMuted,
            fontSize: 9,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.4,
          ),
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 1),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                value,
                style: TextStyle(
                  color: valueColor,
                  fontSize: 16,
                  fontWeight: FontWeight.w900,
                  fontFamily: 'monospace',
                ),
              ),
              if (unit.isNotEmpty) ...[
                const SizedBox(width: 2),
                Text(
                  unit,
                  style: const TextStyle(
                    color: Colors.white54,
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ],
          ),
        ),
        Text(
          sub,
          style: const TextStyle(
            color: Colors.white38,
            fontSize: 9,
          ),
          overflow: TextOverflow.ellipsis,
        ),
      ],
    );
  }

  Widget _buildDivider() {
    return Container(
      width: 1,
      height: 28,
      margin: const EdgeInsets.symmetric(horizontal: 3),
      color: AppColors.cardBorder,
    );
  }
}

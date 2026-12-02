import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/i18n_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../ble/models/rowing_metrics.dart';
import '../models/race_session_state.dart';
import '../models/regatta_preferences.dart';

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
    final isFr = ref.watch(i18nProvider) == 'fr';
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
            ? _buildPortraitLayout(selected, isFr)
            : _buildLandscapeLayout(selected, isFr),
      ),
    );
  }

  Widget _buildLandscapeLayout(List<RegattaMetricKey> selected, bool isFr) {
    return Row(
      children: [
        Expanded(
          child: Row(
            children: [
              for (int i = 0; i < selected.length; i++) ...[
                if (i > 0) _buildDivider(),
                Expanded(
                  child: _buildMetricCell(selected[i], isFr),
                ),
              ],
            ],
          ),
        ),
        if (onOpenSettings != null)
          IconButton(
            icon: const Icon(Icons.tune, color: Colors.white70, size: 22),
            tooltip: isFr ? 'Paramètres HUD' : 'HUD Settings',
            visualDensity: VisualDensity.compact,
            onPressed: onOpenSettings,
          ),
        IconButton(
          icon: const Icon(Icons.fullscreen, color: AppColors.cyan, size: 26),
          tooltip: isFr ? 'Vue Cockpit Plein Écran' : 'Fullscreen Cockpit View',
          visualDensity: VisualDensity.compact,
          onPressed: onToggleCockpit,
        ),
      ],
    );
  }

  Widget _buildPortraitLayout(List<RegattaMetricKey> selected, bool isFr) {
    final capped = selected.take(6).toList();
    final row1 = capped.take(3).toList();
    final row2 = capped.skip(3).take(3).toList();

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildPortraitMetricRow(row1, isFr),
        if (row2.isNotEmpty) ...[
          const Divider(
            height: 10,
            thickness: 0.8,
            color: AppColors.cardBorder,
          ),
          _buildPortraitMetricRow(row2, isFr),
        ],
        const SizedBox(height: 6),
        _buildPortraitBottomTimerBar(isFr),
      ],
    );
  }

  Widget _buildPortraitMetricRow(List<RegattaMetricKey> rowMetrics, bool isFr) {
    return Row(
      children: [
        for (int i = 0; i < 3; i++) ...[
          if (i > 0) _buildDivider(),
          Expanded(
            child: i < rowMetrics.length
                ? _buildMetricCell(rowMetrics[i], isFr)
                : const SizedBox.shrink(),
          ),
        ],
      ],
    );
  }

  Widget _buildPortraitBottomTimerBar(bool isFr) {
    final timer = _resolvePortraitTimer(isFr);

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
          if (onOpenSettings != null)
            IconButton(
              icon: const Icon(Icons.tune, color: Colors.white70, size: 19),
              tooltip: isFr ? 'Paramètres HUD' : 'HUD Settings',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
              visualDensity: VisualDensity.compact,
              onPressed: onOpenSettings,
            ),
          IconButton(
            icon: const Icon(Icons.fullscreen, color: AppColors.cyan, size: 22),
            tooltip: isFr ? 'Vue Cockpit Plein Écran' : 'Fullscreen Cockpit View',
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
  }) _resolvePortraitTimer(bool isFr) {
    if (raceState.isFinished || raceState.isDnf) {
      return (
        label: 'CHRONO',
        sub: isFr ? 'ARRIVÉE' : 'FINISHED',
        value: _formatMinSec(raceState.elapsedTimeSeconds),
        valueColor: AppColors.green,
        borderColor: AppColors.green.withOpacity(0.65),
        bgColor: AppColors.green.withOpacity(0.08),
      );
    }
    if (raceState.isRacing) {
      return (
        label: 'CHRONO',
        sub: isFr ? 'EN COURSE' : 'RACING',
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
        label: isFr ? 'DÉPART' : 'START',
        sub: isImminent
            ? 'IMMINENT'
            : (isFr ? 'AVANT DÉPART' : 'BEFORE START'),
        value: _formatMinSec(raceState.countdownSeconds),
        valueColor: AppColors.yellow,
        borderColor: AppColors.yellow.withOpacity(0.75),
        bgColor: AppColors.yellow.withOpacity(0.08),
      );
    }
    return (
      label: isFr ? 'ATTENTE' : 'WAITING',
      sub: raceState.isBleRowerReady
          ? (isFr ? 'PRÊT' : 'READY')
          : (isFr ? 'EN ATTENTE' : 'STANDBY'),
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

  Widget _buildMetricCell(RegattaMetricKey key, bool isFr) {
    final resolved = _resolveMetric(key, isFr);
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
    bool isFr,
  ) {
    final distCovered = metrics.totalDistance;
    final target = raceState.targetDistance > 0 ? raceState.targetDistance : 2000;
    final distRemaining = math.max(0, target - distCovered);
    final avgSpeedKmh = (metrics.avgPace > 0 && metrics.avgPace < 600)
        ? (500.0 / metrics.avgPace) * 3.6
        : 0.0;

    switch (key) {
      case RegattaMetricKey.chrono:
        final sec = raceState.localElapsedSeconds;
        final m = sec ~/ 60;
        final s = sec % 60;
        return (
          label: 'CHRONO',
          value: '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}',
          unit: '',
          sub: isFr ? 'Temps' : 'Elapsed',
          color: AppColors.cyan,
        );
      case RegattaMetricKey.power:
        return (
          label: isFr ? 'PUISSANCE' : 'POWER',
          value: '${metrics.instantPower}',
          unit: 'W',
          sub: '${isFr ? "Moy" : "Avg"}: ${metrics.avgPower}W',
          color: AppColors.cyan,
        );
      case RegattaMetricKey.avgPower:
        return (
          label: isFr ? 'PUISS. MOY' : 'AVG PWR',
          value: '${metrics.avgPower}',
          unit: 'W',
          sub: '${isFr ? "Inst" : "Now"}: ${metrics.instantPower}W',
          color: AppColors.orange,
        );
      case RegattaMetricKey.spm:
        return (
          label: 'SPM',
          value: metrics.strokeRate.toStringAsFixed(0),
          unit: 'spm',
          sub: '${metrics.strokeCount} ${isFr ? "coups" : "strk"}',
          color: Colors.white,
        );
      case RegattaMetricKey.speed:
        return (
          label: isFr ? 'VITESSE' : 'SPEED',
          value: metrics.speedKmh.toStringAsFixed(1),
          unit: 'km/h',
          sub: '${isFr ? "Moy" : "Avg"}: ${avgSpeedKmh.toStringAsFixed(1)}',
          color: AppColors.cyan,
        );
      case RegattaMetricKey.avgSpeed:
        return (
          label: isFr ? 'VIT. MOY' : 'AVG SPD',
          value: avgSpeedKmh.toStringAsFixed(1),
          unit: 'km/h',
          sub: '${isFr ? "Inst" : "Now"}: ${metrics.speedKmh.toStringAsFixed(1)}',
          color: AppColors.cyan,
        );
      case RegattaMetricKey.pace:
        return (
          label: isFr ? 'ALLURE' : 'PACE',
          value: metrics.formattedPace.replaceAll('/500m', ''),
          unit: '/500m',
          sub: '${isFr ? "Moy" : "Avg"}: ${metrics.formattedAvgPace.replaceAll('/500m', '')}',
          color: Colors.white,
        );
      case RegattaMetricKey.avgPace:
        return (
          label: isFr ? 'ALLURE MOY' : 'AVG PACE',
          value: metrics.formattedAvgPace.replaceAll('/500m', ''),
          unit: '/500m',
          sub: '${isFr ? "Inst" : "Now"}: ${metrics.formattedPace.replaceAll('/500m', '')}',
          color: Colors.white,
        );
      case RegattaMetricKey.position:
        return (
          label: isFr ? 'RANG' : 'RANK',
          value: '${raceState.myRank}${isFr ? "e" : ""}',
          unit: '/${raceState.totalRacers}',
          sub: raceState.distToLeader > 0 ? '-${raceState.distToLeader}m' : 'Leader',
          color: raceState.myRank == 1 ? AppColors.green : AppColors.yellow,
        );
      case RegattaMetricKey.distCovered:
        return (
          label: isFr ? 'EFFECTUÉE' : 'COVERED',
          value: '$distCovered',
          unit: 'm',
          sub: '${isFr ? "Obj" : "Goal"}: ${target}m',
          color: AppColors.yellow,
        );
      case RegattaMetricKey.distRemaining:
        return (
          label: isFr ? 'RESTANTE' : 'LEFT',
          value: '$distRemaining',
          unit: 'm',
          sub: '${((distCovered / target) * 100).clamp(0, 100).round()}%',
          color: AppColors.yellow,
        );
      case RegattaMetricKey.distToPrev:
        return (
          label: isFr ? 'DEVANT' : 'AHEAD',
          value: '${raceState.distToPrev}',
          unit: 'm',
          sub: isFr ? 'Précédent' : 'Prev boat',
          color: AppColors.orange,
        );
      case RegattaMetricKey.distToLeader:
        return (
          label: isFr ? 'ÉCART 1ER' : 'LEADER',
          value: '${raceState.distToLeader}',
          unit: 'm',
          sub: raceState.myRank == 1 ? 'Leader' : '#1',
          color: AppColors.yellow,
        );
      case RegattaMetricKey.distToNext:
        return (
          label: isFr ? 'DERRIÈRE' : 'BEHIND',
          value: '${raceState.distToNext}',
          unit: 'm',
          sub: isFr ? 'Suivant' : 'Next boat',
          color: AppColors.green,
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

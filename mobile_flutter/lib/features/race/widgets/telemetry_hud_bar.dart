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

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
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
        child: Row(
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
        ),
      ),
    );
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

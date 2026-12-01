import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/i18n_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../ble/models/rowing_metrics.dart';
import '../models/cockpit_config.dart';
import '../models/race_session_state.dart';
import 'cockpit_config_sheet.dart';

class FullscreenCockpitView extends ConsumerWidget {
  final RowingMetrics metrics;
  final RaceSessionState raceState;
  final VoidCallback onToggleRegatta;
  final VoidCallback? onResetOffline;
  final VoidCallback? onStopOffline;

  const FullscreenCockpitView({
    super.key,
    required this.metrics,
    required this.raceState,
    required this.onToggleRegatta,
    this.onResetOffline,
    this.onStopOffline,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isFr = ref.watch(i18nProvider) == 'fr';
    final isOffline = raceState.phase == RacePhase.solo;
    final configuredMetrics = ref.watch(cockpitConfigProvider);
    final visibleMetrics = resolveVisibleCockpitMetrics(
      configuredMetrics,
      isOffline: isOffline,
    );
    final chronoSeconds = raceState.elapsedTimeSeconds > 0
        ? raceState.elapsedTimeSeconds
        : metrics.elapsedTime;

    return Container(
      color: AppColors.background,
      padding: const EdgeInsets.all(12),
      child: SafeArea(
        child: Column(
          children: [
            // Barre supérieure avec titre et actions
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: AppColors.surfaceLight,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: (isOffline ? AppColors.yellow : AppColors.cyan).withOpacity(0.5),
                            ),
                          ),
                          child: Text(
                            isOffline
                                ? (isFr ? 'MODE HORS-LIGNE' : 'OFFLINE MODE')
                                : (raceState.isPrivateSalon
                                    ? (isFr ? 'SALON PRIVÉ' : 'PRIVATE ROOM')
                                    : (isFr ? 'RÉGATE OFFICIELLE' : 'OFFICIAL REGATTA')),
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: isOffline ? AppColors.yellow : AppColors.cyan,
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.8,
                            ),
                          ),
                        ),
                      ),
                      if (!isOffline) ...[
                        const SizedBox(width: 8),
                        Text(
                          '${isFr ? "Ligne" : "Lane"} ${raceState.myAssignedLane}',
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            color: AppColors.textMuted,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      onPressed: () => showCockpitConfigSheet(context),
                      tooltip: isFr ? 'Configurer le cockpit' : 'Configure cockpit',
                      style: IconButton.styleFrom(
                        backgroundColor: AppColors.surfaceLight,
                        foregroundColor: AppColors.cyan,
                        side: BorderSide(color: AppColors.cyan.withOpacity(0.4)),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        padding: const EdgeInsets.all(8),
                        minimumSize: const Size(38, 38),
                      ),
                      icon: const Icon(Icons.tune, size: 18),
                    ),
                    const SizedBox(width: 8),
                    if (isOffline) ...[
                      if (onResetOffline != null)
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppColors.yellow,
                            side: const BorderSide(color: AppColors.yellow),
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          ),
                          icon: const Icon(Icons.refresh, size: 18),
                          label: const Text('Reset', style: TextStyle(fontSize: 12)),
                          onPressed: onResetOffline,
                        ),
                      if (onResetOffline != null && onStopOffline != null)
                        const SizedBox(width: 8),
                      if (onStopOffline != null)
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.red,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          ),
                          icon: const Icon(Icons.stop, size: 18),
                          label: Text(isFr ? 'Arrêter' : 'Stop', style: const TextStyle(fontSize: 12)),
                          onPressed: onStopOffline,
                        ),
                    ] else
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.surfaceLight,
                          foregroundColor: AppColors.cyan,
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        ),
                        icon: const Icon(Icons.waves, size: 18),
                        label: Text(
                          isFr ? 'Plan d’eau 2D' : '2D Course',
                          style: const TextStyle(fontSize: 12),
                        ),
                        onPressed: onToggleRegatta,
                      ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 12),

            // Grille adaptative plein écran sans débordement
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final isLandscape = constraints.maxWidth > constraints.maxHeight;
                  final columns = _computeColumns(visibleMetrics.length, isLandscape);
                  final rows = (visibleMetrics.length / columns).ceil();
                  const spacing = 10.0;

                  return Column(
                    children: List.generate(rows, (rowIndex) {
                      final start = rowIndex * columns;
                      final end = (start + columns).clamp(0, visibleMetrics.length);
                      final rowItems = visibleMetrics.sublist(start, end);

                      return Expanded(
                        child: Padding(
                          padding: EdgeInsets.only(bottom: rowIndex < rows - 1 ? spacing : 0),
                          child: Row(
                            children: List.generate(rowItems.length, (colIndex) {
                              final metric = rowItems[colIndex];
                              return Expanded(
                                child: Padding(
                                  padding: EdgeInsets.only(
                                    right: colIndex < rowItems.length - 1 ? spacing : 0,
                                  ),
                                  child: _buildMetricTile(
                                    metric: metric,
                                    isFr: isFr,
                                    isOffline: isOffline,
                                    chronoSeconds: chronoSeconds,
                                  ),
                                ),
                              );
                            }),
                          ),
                        ),
                      );
                    }),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  int _computeColumns(int count, bool isLandscape) {
    if (count <= 1) return 1;
    if (isLandscape) {
      if (count <= 3) return count;
      if (count == 4) return 2;
      return 3;
    } else {
      if (count <= 3) return 1;
      return 2;
    }
  }

  Widget _buildMetricTile({
    required CockpitMetricType metric,
    required bool isFr,
    required bool isOffline,
    required int chronoSeconds,
  }) {
    switch (metric) {
      case CockpitMetricType.instantPower:
        return _buildBigMeter(
          label: isFr ? 'PUISSANCE INSTANTANÉE' : 'INSTANT POWER',
          value: '${metrics.instantPower}',
          unit: 'WATTS',
          sub: '${isFr ? "Moyenne" : "Average"} : ${metrics.avgPower} W',
          color: AppColors.cyan,
        );

      case CockpitMetricType.pace500m:
        return _buildBigMeter(
          label: isFr ? 'ALLURE / 500M' : 'PACE / 500M',
          value: _formatPaceValue(metrics.instantPace),
          unit: '/500M',
          sub: '${isFr ? "Moyenne" : "Average"} : ${metrics.formattedAvgPace}',
          color: Colors.white,
        );

      case CockpitMetricType.strokeRate:
        return _buildBigMeter(
          label: isFr ? 'CADENCE' : 'RATE',
          value: metrics.strokeRate.toStringAsFixed(0),
          unit: 'SPM',
          sub: 'Total : ${metrics.strokeCount} ${isFr ? "coups" : "strk"}',
          color: Colors.white,
        );

      case CockpitMetricType.distance:
        return _buildBigMeter(
          label: isOffline
              ? (isFr ? 'DISTANCE LIBRE' : 'OPEN DISTANCE')
              : (isFr ? 'DISTANCE PARCOURUE' : 'DISTANCE COVERED'),
          value: '${metrics.totalDistance}',
          unit: isFr ? 'MÈTRES' : 'METERS',
          sub: isOffline
              ? (isFr ? 'Session locale' : 'Local session')
              : '${isFr ? "Objectif" : "Goal"} : ${raceState.targetDistance} m',
          color: AppColors.yellow,
        );

      case CockpitMetricType.heartRate:
        return _buildBigMeter(
          label: isFr ? 'FRÉQUENCE CARDIAQUE' : 'HEART RATE',
          value: metrics.heartRate > 0 ? '${metrics.heartRate}' : '--',
          unit: 'BPM',
          sub: isFr ? 'Capteur BLE' : 'BLE Sensor',
          color: AppColors.green,
        );

      case CockpitMetricType.strokeCount:
        return _buildBigMeter(
          label: isFr ? 'COUPS DE RAME' : 'TOTAL STROKES',
          value: '${metrics.strokeCount}',
          unit: isFr ? 'COUPS' : 'STRK',
          sub: '${isFr ? "Cadence" : "Rate"} : ${metrics.strokeRate.toStringAsFixed(0)} SPM',
          color: Colors.white,
        );

      case CockpitMetricType.chrono:
        return _buildBigMeter(
          label: isOffline
              ? (isFr ? 'CHRONO SÉANCE' : 'SESSION CHRONO')
              : (isFr ? 'CHRONO DE COURSE' : 'RACE CHRONO'),
          value: _formatChrono(chronoSeconds),
          unit: isFr ? 'TEMPS' : 'TIME',
          sub: isOffline
              ? (isFr ? '100% Hors-ligne' : '100% Offline')
              : (isFr
                  ? 'Restant max : ${(raceState.gameRemainingSeconds ~/ 60)} min'
                  : 'Max remaining : ${(raceState.gameRemainingSeconds ~/ 60)} min'),
          color: AppColors.cyan,
        );

      case CockpitMetricType.calories:
        return _buildBigMeter(
          label: 'CALORIES',
          value: '${metrics.calories}',
          unit: 'KCAL',
          sub: isFr ? 'Dépense estimée' : 'Estimated burn',
          color: AppColors.orange,
        );

      case CockpitMetricType.speedKmh:
        return _buildBigMeter(
          label: isFr ? 'VITESSE' : 'SPEED',
          value: metrics.speedKmh > 0 ? metrics.speedKmh.toStringAsFixed(1) : '0.0',
          unit: 'KM/H',
          sub: '${isFr ? "Allure" : "Pace"} : ${metrics.formattedPace}',
          color: AppColors.cyan,
        );

      case CockpitMetricType.liveRanking:
        return _buildBigMeter(
          label: isFr ? 'CLASSEMENT EN DIRECT' : 'LIVE RANKING',
          value: '#${raceState.myRank}',
          unit: '/ ${raceState.totalRacers}',
          sub: raceState.distToLeader > 0
              ? (isFr ? '-${raceState.distToLeader}m du 1er' : '-${raceState.distToLeader}m from leader')
              : (isFr ? 'En tête de course' : 'Leading race'),
          color: raceState.myRank == 1 ? AppColors.green : AppColors.yellow,
        );
    }
  }

  Widget _buildBigMeter({
    required String label,
    required String value,
    required String unit,
    required String sub,
    required Color color,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.cardBorder, width: 1.2),
        boxShadow: const [
          BoxShadow(
            color: Color(0x1800F0FF),
            blurRadius: 8,
            offset: Offset(0, 2),
          ),
        ],
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Flexible(
            flex: 1,
            child: Align(
              alignment: Alignment.centerLeft,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  label,
                  maxLines: 1,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textMuted,
                    letterSpacing: 0.6,
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            flex: 4,
            child: Align(
              alignment: Alignment.centerLeft,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(
                      value,
                      style: TextStyle(
                        fontSize: 72,
                        fontWeight: FontWeight.w900,
                        fontFamily: 'monospace',
                        height: 1.0,
                        color: color,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      unit,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Flexible(
            flex: 1,
            child: Align(
              alignment: Alignment.centerLeft,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  sub,
                  maxLines: 1,
                  style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _formatPaceValue(int paceSec) {
    if (paceSec <= 0 || paceSec >= 1800) return '--:--';
    final m = paceSec ~/ 60;
    final s = paceSec % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  String _formatChrono(int sec) {
    final m = sec ~/ 60;
    final s = sec % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }
}

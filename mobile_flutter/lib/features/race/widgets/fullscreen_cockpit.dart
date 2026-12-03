import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/i18n_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../ble/models/rowing_metrics.dart';
import '../models/cockpit_config.dart';
import '../models/race_session_state.dart';
import 'cockpit_config_sheet.dart';
import 'stroke_wave_background.dart';

class FullscreenCockpitView extends ConsumerStatefulWidget {
  final RowingMetrics metrics;
  final RaceSessionState raceState;
  final VoidCallback onToggleRegatta;
  final VoidCallback? onStartOffline;
  final VoidCallback? onPauseOffline;
  final VoidCallback? onResumeOffline;
  final VoidCallback? onStopOffline;
  final VoidCallback? onOpenHistory;

  const FullscreenCockpitView({
    super.key,
    required this.metrics,
    required this.raceState,
    required this.onToggleRegatta,
    this.onStartOffline,
    this.onPauseOffline,
    this.onResumeOffline,
    this.onStopOffline,
    this.onOpenHistory,
  });

  @override
  ConsumerState<FullscreenCockpitView> createState() => _FullscreenCockpitViewState();
}

class _FullscreenCockpitViewState extends ConsumerState<FullscreenCockpitView> {
  static const int _maxStoredStrokeRates = 10;
  final List<double> _offlineStrokeRates = [];
  int _lastTrackedStrokeCount = 0;

  RowingMetrics get metrics => widget.metrics;
  RaceSessionState get raceState => widget.raceState;
  VoidCallback get onToggleRegatta => widget.onToggleRegatta;
  VoidCallback? get onStartOffline => widget.onStartOffline;
  VoidCallback? get onPauseOffline => widget.onPauseOffline;
  VoidCallback? get onResumeOffline => widget.onResumeOffline;
  VoidCallback? get onStopOffline => widget.onStopOffline;
  VoidCallback? get onOpenHistory => widget.onOpenHistory;

  @override
  void initState() {
    super.initState();
    _updateOfflineStrokeRates();
  }

  @override
  void didUpdateWidget(covariant FullscreenCockpitView oldWidget) {
    super.didUpdateWidget(oldWidget);
    _updateOfflineStrokeRates();
  }

  void _updateOfflineStrokeRates() {
    final isOffline = widget.raceState.phase == RacePhase.solo;
    final isRunning = widget.raceState.offlineStatus == OfflineSessionStatus.running;
    if (!isOffline || !isRunning || widget.metrics.strokeRate <= 0.0) {
      _offlineStrokeRates.clear();
      _lastTrackedStrokeCount = widget.metrics.strokeCount;
      return;
    }

    final currentCount = widget.metrics.strokeCount;
    if (currentCount < _lastTrackedStrokeCount) {
      _offlineStrokeRates.clear();
    }

    if (currentCount > _lastTrackedStrokeCount || _offlineStrokeRates.isEmpty) {
      _offlineStrokeRates.add(widget.metrics.strokeRate);
      if (_offlineStrokeRates.length > _maxStoredStrokeRates) {
        _offlineStrokeRates.removeAt(0);
      }
      _lastTrackedStrokeCount = currentCount;
    }
  }

  double _resolveDisplayedSpm(bool isOffline, int spmWindow) {
    if (!isOffline || spmWindow <= 1 || _offlineStrokeRates.isEmpty) {
      return widget.metrics.strokeRate;
    }
    final count = math.min(spmWindow, _offlineStrokeRates.length);
    final start = _offlineStrokeRates.length - count;
    double sum = 0.0;
    for (int i = start; i < _offlineStrokeRates.length; i++) {
      sum += _offlineStrokeRates[i];
    }
    return sum / count;
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);
    final isOffline = raceState.phase == RacePhase.solo;
    final configuredMetrics = ref.watch(cockpitConfigProvider);
    final spmWindow = ref.watch(cockpitSpmWindowProvider);
    final displayedSpm = _resolveDisplayedSpm(isOffline, spmWindow);
    final visibleMetrics = resolveVisibleCockpitMetrics(
      configuredMetrics,
      isOffline: isOffline,
    );
    final chronoSeconds = isOffline
        ? raceState.localElapsedSeconds
        : (raceState.elapsedTimeSeconds > 0
            ? raceState.elapsedTimeSeconds
            : metrics.elapsedTime);

    final offlineStatus = raceState.offlineStatus;
    final bool isWaveActive = !isOffline || offlineStatus == OfflineSessionStatus.running;

    return Container(
      color: AppColors.background,
      child: Stack(
        children: [
          // Graphique de fond léger : force instantanée (hauteur) & travail (largeur)
          Positioned.fill(
            child: StrokeWaveBackground(
              instantForce: metrics.instantForce,
              strokeWork: metrics.strokeWork,
              strokeCount: metrics.strokeCount,
              isActive: isWaveActive,
            ),
          ),

          // Contenu principal du cockpit
          Padding(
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
                                  color: AppColors.surfaceLight.withOpacity(0.75),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: (isOffline ? AppColors.yellow : AppColors.cyan)
                                        .withOpacity(0.5),
                                  ),
                                ),
                                child: Text(
                                  isOffline
                                      ? i18n.t('race_cockpit_mode_offline')
                                      : (raceState.isPrivateSalon
                                          ? i18n.t('race_cockpit_mode_private_room')
                                          : i18n.t('race_cockpit_mode_official_regatta')),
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
                                i18n.t('race_cockpit_lane', {'lane': raceState.myAssignedLane}),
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
                      Flexible(
                        flex: 2,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerRight,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (isOffline && onOpenHistory != null) ...[
                                _buildWaveIconButton(
                                  icon: Icons.history,
                                  color: AppColors.yellow,
                                  tooltip: i18n.t('race_cockpit_history'),
                                  onPressed: onOpenHistory!,
                                ),
                                const SizedBox(width: 6),
                              ],
                              _buildWaveIconButton(
                                icon: Icons.tune,
                                color: AppColors.cyan,
                                tooltip: i18n.t('race_cockpit_configure'),
                                onPressed: () => showCockpitConfigSheet(context),
                              ),
                              const SizedBox(width: 6),
                              if (isOffline) ...[
                                if (offlineStatus == OfflineSessionStatus.running &&
                                    onPauseOffline != null) ...[
                                  _buildWaveActionButton(
                                    icon: Icons.pause,
                                    label: i18n.t('race_cockpit_pause'),
                                    color: AppColors.cyan,
                                    onPressed: onPauseOffline!,
                                  ),
                                  const SizedBox(width: 6),
                                ],
                                if (onStopOffline != null)
                                  _buildWaveActionButton(
                                    icon: Icons.stop,
                                    label: i18n.t('race_cockpit_stop'),
                                    color: AppColors.red,
                                    filled: true,
                                    onPressed: onStopOffline!,
                                  ),
                              ] else
                                _buildWaveActionButton(
                                  icon: Icons.waves,
                                  label: i18n.t('race_cockpit_2d_course'),
                                  color: AppColors.cyan,
                                  onPressed: onToggleRegatta,
                                ),
                            ],
                          ),
                        ),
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
                                          i18n: i18n,
                                          isOffline: isOffline,
                                          chronoSeconds: chronoSeconds,
                                          displayedSpm: displayedSpm,
                                          spmWindow: spmWindow,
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
          ),

          // Overlays centraux du mode hors-ligne : Start, Compte à rebours 3-2-1, Pause
          if (isOffline && offlineStatus == OfflineSessionStatus.ready)
            _buildOfflineStartOverlay(i18n),
          if (isOffline && offlineStatus == OfflineSessionStatus.countdown)
            _buildOfflineCountdownOverlay(raceState.offlineCountdown),
          if (isOffline && offlineStatus == OfflineSessionStatus.paused)
            _buildOfflinePauseOverlay(i18n),
        ],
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
    required double displayedSpm,
    required int spmWindow,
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
        final bool isAveraged = isOffline && spmWindow > 1;
        return _buildBigMeter(
          label: isAveraged
              ? (isFr ? 'CADENCE (MOY. $spmWindow)' : 'RATE (AVG $spmWindow)')
              : (isFr ? 'CADENCE' : 'RATE'),
          value: displayedSpm.toStringAsFixed(0),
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
          sub: '${isFr ? "Cadence" : "Rate"} : ${displayedSpm.toStringAsFixed(0)} SPM',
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
        color: AppColors.surface.withOpacity(0.68),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.cardBorder.withOpacity(0.8), width: 1.2),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            AppColors.surfaceLight.withOpacity(0.55),
            AppColors.surface.withOpacity(0.68),
          ],
        ),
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

  Widget _buildWaveIconButton({
    required IconData icon,
    required Color color,
    required String tooltip,
    required VoidCallback onPressed,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                AppColors.surfaceLight.withOpacity(0.75),
                color.withOpacity(0.14),
              ],
            ),
            border: Border.all(color: color.withOpacity(0.45)),
            boxShadow: [
              BoxShadow(
                color: color.withOpacity(0.18),
                blurRadius: 10,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Icon(icon, size: 18, color: color),
        ),
      ),
    );
  }

  Widget _buildWaveActionButton({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onPressed,
    bool filled = false,
  }) {
    return InkWell(
      onTap: onPressed,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: filled
                ? [color.withOpacity(0.88), color.withOpacity(0.62)]
                : [AppColors.surfaceLight.withOpacity(0.75), color.withOpacity(0.16)],
          ),
          border: Border.all(color: color.withOpacity(filled ? 0.9 : 0.55)),
          boxShadow: [
            BoxShadow(
              color: color.withOpacity(0.22),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: filled ? Colors.white : color),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: filled ? Colors.white : color,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOfflineStartOverlay(bool isFr) {
    return Positioned.fill(
      child: Container(
        color: AppColors.background.withOpacity(0.56),
        child: Center(
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 28),
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 22),
            decoration: BoxDecoration(
              color: AppColors.surface.withOpacity(0.9),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: AppColors.cyan.withOpacity(0.55), width: 1.5),
              boxShadow: [
                BoxShadow(
                  color: AppColors.cyan.withOpacity(0.24),
                  blurRadius: 28,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('🚣', style: TextStyle(fontSize: 44)),
                const SizedBox(height: 12),
                Text(
                  isFr
                      ? 'Donnez votre 1er coup de rame\npour démarrer'
                      : 'Take your 1st stroke\nto start',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 19,
                    fontWeight: FontWeight.w900,
                    height: 1.25,
                    letterSpacing: 0.4,
                  ),
                ),
                const SizedBox(height: 18),
                TextButton.icon(
                  onPressed: onStartOffline,
                  icon: const Icon(Icons.timer_outlined, size: 16, color: AppColors.cyan),
                  label: Text(
                    isFr ? 'Décompte 3-2-1' : '3-2-1 Countdown',
                    style: const TextStyle(
                      color: AppColors.cyan,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    backgroundColor: AppColors.cyan.withOpacity(0.12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                      side: BorderSide(color: AppColors.cyan.withOpacity(0.35)),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildOfflineCountdownOverlay(int count) {
    final display = count > 0 ? '$count' : 'GO!';
    return Positioned.fill(
      child: Container(
        color: AppColors.background.withOpacity(0.62),
        child: Center(
          child: TweenAnimationBuilder<double>(
            key: ValueKey<int>(count),
            tween: Tween(begin: 1.35, end: 1.0),
            duration: const Duration(milliseconds: 350),
            curve: Curves.easeOutBack,
            builder: (context, scale, child) {
              return Transform.scale(scale: scale, child: child);
            },
            child: Container(
              width: 190,
              height: 190,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    AppColors.cyan.withOpacity(0.32),
                    AppColors.surface.withOpacity(0.72),
                  ],
                ),
                border: Border.all(color: AppColors.cyan.withOpacity(0.8), width: 3),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.cyan.withOpacity(0.4),
                    blurRadius: 32,
                    spreadRadius: 4,
                  ),
                ],
              ),
              alignment: Alignment.center,
              child: Text(
                display,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 84,
                  fontWeight: FontWeight.w900,
                  fontFamily: 'monospace',
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildOfflinePauseOverlay(bool isFr) {
    return Positioned.fill(
      child: Container(
        color: AppColors.background.withOpacity(0.68),
        child: Center(
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 28),
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: AppColors.surface.withOpacity(0.88),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: AppColors.cyan.withOpacity(0.4)),
              boxShadow: [
                BoxShadow(
                  color: AppColors.cyan.withOpacity(0.2),
                  blurRadius: 24,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.pause_circle_outline, color: AppColors.yellow, size: 48),
                const SizedBox(height: 10),
                Text(
                  isFr ? 'SÉANCE EN PAUSE' : 'WORKOUT PAUSED',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1.2,
                  ),
                ),
                const SizedBox(height: 22),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: onResumeOffline,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.cyan.withOpacity(0.88),
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    icon: const Icon(Icons.play_arrow_rounded, size: 26),
                    label: Text(
                      isFr ? 'REPRENDRE' : 'RESUME',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 1.0,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: onStopOffline,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.red,
                      side: BorderSide(color: AppColors.red.withOpacity(0.75)),
                      backgroundColor: AppColors.red.withOpacity(0.1),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    icon: const Icon(Icons.stop_rounded, size: 22),
                    label: Text(
                      isFr ? 'TERMINER & ENREGISTRER' : 'FINISH & SAVE',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.6,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

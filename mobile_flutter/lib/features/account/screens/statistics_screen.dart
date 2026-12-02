import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/app_strings.dart';
import '../../../core/localization/i18n_service.dart';
import '../../../core/network/api_client.dart';
import '../../../core/theme/app_theme.dart';
import '../../auth/controllers/auth_controller.dart';
import 'subscription_screen.dart';

class StatisticsScreen extends ConsumerStatefulWidget {
  const StatisticsScreen({super.key});

  @override
  ConsumerState<StatisticsScreen> createState() => _StatisticsScreenState();
}

class _StatisticsScreenState extends ConsumerState<StatisticsScreen> {
  bool _loading = true;
  String? _error;
  Map<String, dynamic>? _statsData;
  bool _filterDemographic = false;

  @override
  void initState() {
    super.initState();
    _fetchStats();
  }

  Future<void> _fetchStats() async {
    final user = ref.read(authControllerProvider).valueOrNull;
    if (user == null) {
      setState(() {
        _error = 'Utilisateur non connecté.';
        _loading = false;
      });
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final res = await ref.read(apiClientProvider).getUserStatistics(
            user.id,
            filterDemographic: _filterDemographic,
          );
      if (res.statusCode == 200 && res.data is Map) {
        if (mounted) {
          setState(() {
            _statsData = Map<String, dynamic>.from(res.data as Map);
            _loading = false;
          });
        }
        return;
      }
      throw Exception('Erreur ${res.statusCode}');
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString().replaceFirst('Exception: ', '');
          _loading = false;
        });
      }
    }
  }

  String _formatDuration(num? seconds) {
    final s = (seconds ?? 0).round();
    if (s <= 0) return '0m 00s';
    final h = s ~/ 3600;
    final m = (s % 3600) ~/ 60;
    final sec = s % 60;
    if (h > 0) return '${h}h ${m.toString().padLeft(2, '0')}m';
    return '${m}m ${sec.toString().padLeft(2, '0')}s';
  }

  String _formatPace(num? paceSec) {
    if (paceSec == null || paceSec <= 0) return '—';
    final total = paceSec.round();
    final m = total ~/ 60;
    final s = total % 60;
    return '$m:${s.toString().padLeft(2, '0')} /500m';
  }

  Map<String, dynamic> _asMap(dynamic value) {
    if (value is Map) return Map<String, dynamic>.from(value);
    return <String, dynamic>{};
  }

  double _asDouble(dynamic value) {
    if (value is num) return value.toDouble();
    return double.tryParse(value?.toString() ?? '') ?? 0.0;
  }

  int _asInt(dynamic value) {
    if (value is num) return value.round();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  void _openSubscription() {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const SubscriptionScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final lang = ref.watch(i18nProvider);
    final isFr = lang == 'fr';

    return DefaultTabController(
      length: 3,
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          backgroundColor: AppColors.background,
          elevation: 0,
          title: Text(
            isFr ? 'Mes Statistiques' : 'My Statistics',
            style: const TextStyle(fontWeight: FontWeight.w900),
          ),
          actions: [
            IconButton(
              onPressed: _fetchStats,
              icon: const Icon(Icons.refresh, color: AppColors.cyan),
            ),
          ],
          bottom: TabBar(
            indicatorColor: AppColors.cyan,
            labelColor: AppColors.cyan,
            unselectedLabelColor: Colors.white60,
            labelStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
            tabs: [
              Tab(text: isFr ? 'Aperçu' : 'Overview'),
              Tab(text: isFr ? 'Catégorie' : 'Category'),
              Tab(text: isFr ? 'Coaching' : 'Coaching'),
            ],
          ),
        ),
        body: _buildBody(lang, isFr),
      ),
    );
  }

  Widget _buildBody(String lang, bool isFr) {
    if (_loading && _statsData == null) {
      return const Center(child: CircularProgressIndicator(color: AppColors.cyan));
    }
    if (_error != null && _statsData == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!, style: const TextStyle(color: Colors.redAccent)),
            const SizedBox(height: 10),
            OutlinedButton(
              onPressed: _fetchStats,
              child: Text(isFr ? 'Réessayer' : 'Retry'),
            ),
          ],
        ),
      );
    }

    final data = _statsData ?? {};
    return Column(
      children: [
        if (_loading)
          const LinearProgressIndicator(
            color: AppColors.cyan,
            backgroundColor: Colors.white10,
            minHeight: 2,
          ),
        Expanded(
          child: TabBarView(
            children: [
              _buildOverviewTab(data, isFr),
              _buildCategoryTab(data, isFr),
              _buildCoachingTab(data, lang, isFr),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildOverviewTab(Map<String, dynamic> data, bool isFr) {
    final isSubscriber = data['isSubscriber'] == true;
    final olderLocked = _asInt(data['olderRacesLocked']);
    final historyDaysLimit = data['historyDaysLimit'];
    final summary = _asMap(data['summary']);
    final activities = data['activities'] is List ? List<dynamic>.from(data['activities'] as List) : <dynamic>[];
    final totalDistKm = _asDouble(summary['totalDistanceMeters']) / 1000.0;

    return RefreshIndicator(
      onRefresh: _fetchStats,
      color: AppColors.cyan,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          if (!isSubscriber && (historyDaysLimit != null || olderLocked > 0))
            Container(
              margin: const EdgeInsets.only(bottom: 14),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.amberAccent.withOpacity(0.12),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.amberAccent.withOpacity(0.4)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.lock_clock, color: Colors.amberAccent, size: 22),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      isFr
                          ? 'Compte gratuit : historique limité aux $historyDaysLimit derniers jours${olderLocked > 0 ? ' ($olderLocked courses plus anciennes verrouillées)' : ''}.'
                          : 'Free account: history limited to the last $historyDaysLimit days${olderLocked > 0 ? ' ($olderLocked older races locked)' : ''}.',
                      style: const TextStyle(color: Colors.amberAccent, fontSize: 12, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
          Text(
            isFr ? 'RÉSUMÉ GLOBAL' : 'OVERALL SUMMARY',
            style: const TextStyle(
              color: Colors.white54,
              fontSize: 12,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.4,
            ),
          ),
          const SizedBox(height: 10),
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisSpacing: 10,
            mainAxisSpacing: 10,
            childAspectRatio: 1.85,
            children: [
              _KpiCard(
                label: isFr ? 'Courses' : 'Races',
                value: '${summary['totalRaces'] ?? 0}',
                icon: Icons.flag,
                color: AppColors.cyan,
              ),
              _KpiCard(
                label: isFr ? 'Victoires / Podiums' : 'Wins / Podiums',
                value: '${summary['totalWins'] ?? 0} / ${summary['podiums'] ?? 0}',
                icon: Icons.emoji_events,
                color: Colors.amberAccent,
              ),
              _KpiCard(
                label: isFr ? 'Distance totale' : 'Total distance',
                value: '${totalDistKm.toStringAsFixed(1)} km',
                icon: Icons.straighten,
                color: Colors.lightBlueAccent,
              ),
              _KpiCard(
                label: isFr ? 'Temps total' : 'Total time',
                value: _formatDuration(summary['totalDurationSeconds'] as num?),
                icon: Icons.timer,
                color: Colors.purpleAccent,
              ),
              _KpiCard(
                label: isFr ? 'Puissance moy.' : 'Avg power',
                value: '${summary['avgPowerWatts'] ?? 0} W',
                icon: Icons.bolt,
                color: Colors.orangeAccent,
              ),
              _KpiCard(
                label: isFr ? 'Meilleure allure' : 'Best pace',
                value: _formatPace(summary['bestPaceSec'] as num?),
                icon: Icons.speed,
                color: Colors.greenAccent,
              ),
            ],
          ),
          const SizedBox(height: 22),
          Text(
            isFr ? 'HISTORIQUE RÉCENT' : 'RECENT RACES',
            style: const TextStyle(
              color: Colors.white54,
              fontSize: 12,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.4,
            ),
          ),
          const SizedBox(height: 10),
          if (activities.isEmpty)
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.white10),
              ),
              child: Center(
                child: Text(
                  isFr ? 'Aucune course enregistrée sur cette période.' : 'No races recorded in this period.',
                  style: const TextStyle(color: Colors.white54),
                ),
              ),
            )
          else
            for (final rawAct in activities.take(30))
              if (rawAct is Map) _buildActivityTile(Map<String, dynamic>.from(rawAct), isFr),
        ],
      ),
    );
  }

  Widget _buildCategoryTab(Map<String, dynamic> data, bool isFr) {
    final isSubscriber = data['isSubscriber'] == true;
    if (!isSubscriber) {
      return _buildLockedPanel(
        isFr: isFr,
        icon: Icons.groups,
        title: isFr ? 'Comparaison catégorie réservée aux abonnés' : 'Category Comparison for Subscribers',
        description: isFr
            ? 'Passez à un abonnement pour comparer votre puissance, votre allure et votre volume hebdomadaire avec votre ligue et votre tranche d\'âge.'
            : 'Upgrade your plan to benchmark your power, pace, and weekly volume against your league and demographic.',
      );
    }

    final comp = data['categoryComparison'] is Map ? _asMap(data['categoryComparison']) : null;
    if (comp == null || comp.isEmpty) {
      return _buildEmptyAnalyticsPanel(
        isFr: isFr,
        icon: Icons.groups,
        message: isFr
            ? 'Aucune donnée de comparaison disponible pour le moment. Terminez une course pour débloquer l\'analyse.'
            : 'No category benchmark data available yet. Finish a race to unlock this comparison.',
      );
    }

    final league = comp['league']?.toString() ?? 'Open';
    final sampleSize = _asInt(comp['sampleSizePlayers']);
    final percentiles = _asMap(comp['percentiles']);
    final userMetrics = _asMap(comp['userMetrics']);
    final categoryAvg = _asMap(comp['categoryAvg']);
    final categoryTop10 = _asMap(comp['categoryTop10']);

    final topPower = (100 - _asInt(percentiles['power'])).clamp(1, 100);
    final topPace = (100 - _asInt(percentiles['pace'])).clamp(1, 100);
    final topDist = (100 - _asInt(percentiles['distance'])).clamp(1, 100);

    return RefreshIndicator(
      onRefresh: _fetchStats,
      color: AppColors.cyan,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.lightBlueAccent.withOpacity(0.35)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.groups, color: Colors.lightBlueAccent, size: 22),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isFr ? 'Ligue : $league' : 'League: $league',
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 15),
                          ),
                          Text(
                            isFr ? '$sampleSize rameurs dans l\'échantillon' : '$sampleSize players in sample',
                            style: const TextStyle(color: Colors.white54, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const Divider(color: Colors.white12, height: 20),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        isFr ? 'Filtrer par âge / sexe' : 'Filter by age / gender',
                        style: const TextStyle(color: Colors.white70, fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                    ),
                    Switch(
                      value: _filterDemographic,
                      activeColor: AppColors.cyan,
                      onChanged: (val) {
                        setState(() => _filterDemographic = val);
                        _fetchStats();
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _PercentileCard(
                  value: 'Top $topPower%',
                  label: isFr ? 'Puissance' : 'Power',
                  color: Colors.orangeAccent,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _PercentileCard(
                  value: 'Top $topPace%',
                  label: isFr ? 'Allure /500m' : 'Pace /500m',
                  color: AppColors.cyan,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _PercentileCard(
                  value: 'Top $topDist%',
                  label: isFr ? 'Vol. hebdo' : 'Weekly vol.',
                  color: Colors.greenAccent,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          _CategoryMetricBar(
            title: isFr ? 'Puissance moyenne' : 'Average Power',
            userValue: _asDouble(userMetrics['avgPowerWatts']),
            avgValue: _asDouble(categoryAvg['avgPowerWatts']),
            top10Value: _asDouble(categoryTop10['avgPowerWatts']),
            formatValue: (v) => '${v.round()} W',
            isFr: isFr,
          ),
          _CategoryMetricBar(
            title: isFr ? 'Allure moyenne (/500m)' : 'Average Pace (/500m)',
            userValue: _asDouble(userMetrics['avgPaceSec']),
            avgValue: _asDouble(categoryAvg['avgPaceSec']),
            top10Value: _asDouble(categoryTop10['avgPaceSec']),
            formatValue: (v) => _formatPace(v),
            isFr: isFr,
          ),
          _CategoryMetricBar(
            title: isFr ? 'Vitesse moyenne' : 'Average Speed',
            userValue: _asDouble(userMetrics['avgSpeedKmh']),
            avgValue: _asDouble(categoryAvg['avgSpeedKmh']),
            top10Value: _asDouble(categoryTop10['avgSpeedKmh']),
            formatValue: (v) => '${v.toStringAsFixed(1)} km/h',
            isFr: isFr,
          ),
          _CategoryMetricBar(
            title: isFr ? 'Cadence moyenne' : 'Average Stroke Rate',
            userValue: _asDouble(userMetrics['avgStrokeRate']),
            avgValue: _asDouble(categoryAvg['avgStrokeRate']),
            formatValue: (v) => '${v.round()} SPM',
            isFr: isFr,
          ),
          _CategoryMetricBar(
            title: isFr ? 'Fréquence cardiaque moy.' : 'Average Heart Rate',
            userValue: _asDouble(userMetrics['avgHeartRateBpm']),
            avgValue: _asDouble(categoryAvg['avgHeartRateBpm']),
            formatValue: (v) => v > 0 ? '${v.round()} bpm' : '—',
            isFr: isFr,
          ),
          _CategoryMetricBar(
            title: isFr ? 'Volume hebdomadaire' : 'Weekly Volume',
            userValue: _asDouble(userMetrics['weeklyDistanceMeters']) / 1000.0,
            avgValue: _asDouble(categoryAvg['weeklyDistanceMeters']) / 1000.0,
            formatValue: (v) => '${v.toStringAsFixed(1)} km',
            isFr: isFr,
          ),
        ],
      ),
    );
  }

  Widget _buildCoachingTab(Map<String, dynamic> data, String lang, bool isFr) {
    final isSubscriber = data['isSubscriber'] == true;
    if (!isSubscriber) {
      return _buildLockedPanel(
        isFr: isFr,
        icon: Icons.psychology,
        title: isFr ? 'Analyse & Coaching réservé aux abonnés' : 'Analysis & Coaching for Subscribers',
        description: isFr
            ? 'Débloquez votre indice de forme, l\'analyse de gestion d\'allure, vos points forts et votre prochaine séance sur mesure.'
            : 'Unlock your readiness score, pacing strategy analysis, strengths & improvements, and tailored next session targets.',
      );
    }

    final coaching = data['coaching'] is Map ? _asMap(data['coaching']) : null;
    if (coaching == null || coaching.isEmpty) {
      return _buildEmptyAnalyticsPanel(
        isFr: isFr,
        icon: Icons.psychology,
        message: isFr
            ? 'Aucune analyse de coaching disponible pour le moment. Terminez au moins une course.'
            : 'No coaching analysis available yet. Complete at least one race first.',
      );
    }

    final readiness = _asInt(coaching['readinessScore']);
    final loadTrend = (coaching['loadTrend']?.toString() ?? 'steady').toUpperCase();
    final weeklyRatio = coaching['weeklyLoadRatio'] ?? 1;
    final lastRace = coaching['lastRaceAnalysis'] is Map ? _asMap(coaching['lastRaceAnalysis']) : null;
    final strengths = coaching['strengths'] is List ? List<dynamic>.from(coaching['strengths'] as List) : <dynamic>[];
    final improvements = coaching['improvements'] is List ? List<dynamic>.from(coaching['improvements'] as List) : <dynamic>[];
    final nextSession = coaching['nextSession'] is Map ? _asMap(coaching['nextSession']) : null;

    final readinessColor = readiness >= 75
        ? Colors.greenAccent
        : readiness >= 50
            ? Colors.amberAccent
            : Colors.redAccent;

    return RefreshIndicator(
      onRefresh: _fetchStats,
      color: AppColors.cyan,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          // 1. Indice de forme & charge
          _CoachingCard(
            icon: Icons.battery_charging_full,
            iconColor: readinessColor,
            title: AppStrings.get('COACH_READINESS_TITLE', lang),
            child: Row(
              children: [
                Container(
                  width: 56,
                  height: 56,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: readinessColor.withOpacity(0.15),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: readinessColor.withOpacity(0.5)),
                  ),
                  child: Text(
                    '$readiness',
                    style: TextStyle(color: readinessColor, fontSize: 22, fontWeight: FontWeight.w900),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        AppStrings.get('COACH_LOAD_TREND_$loadTrend', lang),
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 14),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        AppStrings.get('COACH_WEEKLY_RATIO', lang, {'ratio': weeklyRatio}),
                        style: const TextStyle(color: Colors.white54, fontSize: 12.5),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // 2. Analyse dernière course
          if (lastRace != null) ...[
            const SizedBox(height: 12),
            _CoachingCard(
              icon: Icons.flag,
              iconColor: AppColors.cyan,
              title: AppStrings.get('COACH_LAST_RACE_TITLE', lang),
              child: Column(
                children: [
                  _CoachingMetricRow(
                    label: AppStrings.get('COACH_PACING_STRATEGY', lang),
                    value:
                        '${AppStrings.get('COACH_SPLIT_${(lastRace['pacingStrategy']?.toString() ?? 'even_split').toUpperCase()}', lang)} (${lastRace['splitDeltaSec'] ?? 0}s)',
                  ),
                  _CoachingMetricRow(
                    label: AppStrings.get('COACH_POWER_STABILITY', lang),
                    value: '${lastRace['powerStabilityPct'] ?? 0}%',
                  ),
                  if (lastRace['cardiacDriftPct'] != null)
                    _CoachingMetricRow(
                      label: AppStrings.get('COACH_CARDIAC_DRIFT', lang),
                      value: '${lastRace['cardiacDriftPct']}%',
                    ),
                  _CoachingMetricRow(
                    label: AppStrings.get('COACH_DOMINANT_ZONE', lang),
                    value: AppStrings.get('COACH_ZONE_${lastRace['dominantZone'] ?? 'Z3_TEMPO'}', lang),
                    isLast: true,
                  ),
                ],
              ),
            ),
          ],

          // 3. Points forts
          const SizedBox(height: 12),
          _CoachingCard(
            icon: Icons.fitness_center,
            iconColor: Colors.greenAccent,
            title: AppStrings.get('COACH_STRENGTHS_TITLE', lang),
            child: strengths.isEmpty
                ? Text(
                    AppStrings.get('COACH_EMPTY_STRENGTHS', lang),
                    style: const TextStyle(color: Colors.white54, fontSize: 12.5),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final raw in strengths)
                        if (raw is Map)
                          _CoachingBullet(
                            text: AppStrings.get(
                              raw['code']?.toString() ?? '',
                              lang,
                              raw['params'] is Map ? Map<String, dynamic>.from(raw['params'] as Map) : null,
                            ),
                            color: Colors.greenAccent,
                          ),
                    ],
                  ),
          ),

          // 4. Axes de progression
          const SizedBox(height: 12),
          _CoachingCard(
            icon: Icons.track_changes,
            iconColor: Colors.orangeAccent,
            title: AppStrings.get('COACH_IMPROVEMENTS_TITLE', lang),
            child: improvements.isEmpty
                ? Text(
                    AppStrings.get('COACH_EMPTY_IMPROVEMENTS', lang),
                    style: const TextStyle(color: Colors.white54, fontSize: 12.5),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final raw in improvements)
                        if (raw is Map)
                          _CoachingBullet(
                            text: AppStrings.get(
                              raw['code']?.toString() ?? '',
                              lang,
                              raw['params'] is Map ? Map<String, dynamic>.from(raw['params'] as Map) : null,
                            ),
                            color: Colors.orangeAccent,
                          ),
                    ],
                  ),
          ),

          // 5. Prochaine séance recommandée
          if (nextSession != null) ...[
            const SizedBox(height: 12),
            _CoachingCard(
              icon: Icons.rowing,
              iconColor: AppColors.cyan,
              title: AppStrings.get('COACH_NEXT_SESSION_TITLE', lang),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: AppColors.cyan.withOpacity(0.14),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      AppStrings.get(nextSession['focusCode']?.toString() ?? 'COACH_FOCUS_THRESHOLD', lang),
                      style: const TextStyle(color: AppColors.cyan, fontWeight: FontWeight.w800, fontSize: 12.5),
                    ),
                  ),
                  const SizedBox(height: 12),
                  GridView.count(
                    crossAxisCount: 2,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    crossAxisSpacing: 8,
                    mainAxisSpacing: 8,
                    childAspectRatio: 2.35,
                    children: [
                      _TargetPill(
                        label: isFr ? 'Distance' : 'Distance',
                        value: '${nextSession['recommendedDistanceM'] ?? 0} m',
                      ),
                      _TargetPill(
                        label: isFr ? 'Durée' : 'Duration',
                        value: '~${nextSession['durationMin'] ?? 0} min',
                      ),
                      _TargetPill(
                        label: isFr ? 'Puissance' : 'Power',
                        value: '${nextSession['targetPowerWatts'] ?? 0} W',
                      ),
                      _TargetPill(
                        label: isFr ? 'Allure cible' : 'Target pace',
                        value: _formatPace(nextSession['targetPaceSec'] as num?),
                      ),
                      _TargetPill(
                        label: isFr ? 'Cadence' : 'Stroke rate',
                        value: '${nextSession['targetSpm'] ?? 0} SPM',
                      ),
                      _TargetPill(
                        label: isFr ? 'Zone cardio' : 'HR target',
                        value: '${nextSession['targetHrMin'] ?? '--'}-${nextSession['targetHrMax'] ?? '--'} bpm',
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildLockedPanel({
    required bool isFr,
    required IconData icon,
    required String title,
    required String description,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Container(
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.amberAccent.withOpacity(0.4)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: Colors.amberAccent, size: 40),
              const SizedBox(height: 12),
              Text(
                title,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 8),
              Text(
                description,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white60, fontSize: 13, height: 1.4),
              ),
              const SizedBox(height: 18),
              ElevatedButton.icon(
                onPressed: _openSubscription,
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.amberAccent,
                  foregroundColor: Colors.black,
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                icon: const Icon(Icons.star, size: 18),
                label: Text(
                  isFr ? 'Découvrir les abonnements' : 'Explore Subscriptions',
                  style: const TextStyle(fontWeight: FontWeight.w900),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyAnalyticsPanel({
    required bool isFr,
    required IconData icon,
    required String message,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Colors.white10),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: Colors.white38, size: 36),
              const SizedBox(height: 10),
              Text(
                message,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white60, fontSize: 13),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildActivityTile(Map<String, dynamic> act, bool isFr) {
    final title = act['raceName']?.toString() ?? act['title']?.toString() ?? (isFr ? 'Course' : 'Race');
    final dist = act['distanceMeters'] ?? act['distance'] ?? 0;
    final dur = act['durationSeconds'] ?? act['duration'] ?? 0;
    final avgPower = act['avgPower'] ?? act['avgPowerWatts'];
    final rank = act['rank'] ?? act['position'];
    final rawDate = act['date']?.toString() ?? act['createdAt']?.toString() ?? '';
    final dateShort = rawDate.length >= 10 ? rawDate.substring(0, 10) : rawDate;

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white10),
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: AppColors.cyan.withOpacity(0.15),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              rank != null ? '#$rank' : '🚣',
              style: const TextStyle(color: AppColors.cyan, fontWeight: FontWeight.w900, fontSize: 13),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13),
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 3),
                Text(
                  '$dateShort • ${dist}m • ${_formatDuration(dur is num ? dur : null)}',
                  style: const TextStyle(color: Colors.white54, fontSize: 11.5),
                ),
              ],
            ),
          ),
          if (avgPower != null)
            Text(
              '${avgPower}W',
              style: const TextStyle(color: Colors.orangeAccent, fontWeight: FontWeight.w900, fontSize: 13),
            ),
        ],
      ),
    );
  }
}

class _KpiCard extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;
  final Color color;

  const _KpiCard({
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Icon(icon, color: color, size: 16),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(color: Colors.white54, fontSize: 11, fontWeight: FontWeight.w600),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          Text(
            value,
            style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w900),
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

class _PercentileCard extends StatelessWidget {
  final String value;
  final String label;
  final Color color;

  const _PercentileCard({
    required this.value,
    required this.label,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withOpacity(0.35)),
      ),
      child: Column(
        children: [
          Text(
            value,
            style: TextStyle(color: color, fontSize: 16, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white60, fontSize: 11, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

class _CategoryMetricBar extends StatelessWidget {
  final String title;
  final double userValue;
  final double avgValue;
  final double? top10Value;
  final String Function(double) formatValue;
  final bool isFr;

  const _CategoryMetricBar({
    required this.title,
    required this.userValue,
    required this.avgValue,
    this.top10Value,
    required this.formatValue,
    required this.isFr,
  });

  @override
  Widget build(BuildContext context) {
    final maxVal = math.max(
      1.0,
      math.max(userValue, math.max(avgValue, top10Value ?? 0.0)),
    );

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13.5),
          ),
          const SizedBox(height: 10),
          _BarLine(
            label: isFr ? 'Vous' : 'You',
            valueText: formatValue(userValue),
            ratio: (userValue / maxVal).clamp(0.0, 1.0),
            color: AppColors.cyan,
          ),
          const SizedBox(height: 6),
          _BarLine(
            label: isFr ? 'Moy. ligue' : 'League avg',
            valueText: formatValue(avgValue),
            ratio: (avgValue / maxVal).clamp(0.0, 1.0),
            color: Colors.white38,
          ),
          if (top10Value != null && top10Value! > 0) ...[
            const SizedBox(height: 6),
            _BarLine(
              label: 'Top 10%',
              valueText: formatValue(top10Value!),
              ratio: (top10Value! / maxVal).clamp(0.0, 1.0),
              color: Colors.amberAccent,
            ),
          ],
        ],
      ),
    );
  }
}

class _BarLine extends StatelessWidget {
  final String label;
  final String valueText;
  final double ratio;
  final Color color;

  const _BarLine({
    required this.label,
    required this.valueText,
    required this.ratio,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 72,
          child: Text(label, style: const TextStyle(color: Colors.white60, fontSize: 11.5)),
        ),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: ratio,
              minHeight: 8,
              backgroundColor: Colors.white10,
              valueColor: AlwaysStoppedAnimation<Color>(color),
            ),
          ),
        ),
        const SizedBox(width: 10),
        SizedBox(
          width: 76,
          child: Text(
            valueText,
            textAlign: TextAlign.right,
            style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 12),
          ),
        ),
      ],
    );
  }
}

class _CoachingCard extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final Widget child;

  const _CoachingCard({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: iconColor.withOpacity(0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: iconColor, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 14),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }
}

class _CoachingMetricRow extends StatelessWidget {
  final String label;
  final String value;
  final bool isLast;

  const _CoachingMetricRow({
    required this.label,
    required this.value,
    this.isLast = false,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: isLast ? 0 : 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(label, style: const TextStyle(color: Colors.white60, fontSize: 12.5)),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 12.5),
            ),
          ),
        ],
      ),
    );
  }
}

class _CoachingBullet extends StatelessWidget {
  final String text;
  final Color color;

  const _CoachingBullet({
    required this.text,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('• ', style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 14)),
          Expanded(
            child: Text(text, style: const TextStyle(color: Colors.white70, fontSize: 12.5, height: 1.35)),
          ),
        ],
      ),
    );
  }
}

class _TargetPill extends StatelessWidget {
  final String label;
  final String value;

  const _TargetPill({
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.04),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(label, style: const TextStyle(color: Colors.white54, fontSize: 10.5)),
          const SizedBox(height: 2),
          Text(
            value,
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 13.5),
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

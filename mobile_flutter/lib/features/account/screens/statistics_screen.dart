import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/app_strings.dart';
import '../../../core/localization/i18n_service.dart';
import '../../../core/network/api_client.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/orientation_helper.dart';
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
    OrientationHelper.enterFlexibleModal();
    _fetchStats();
  }

  @override
  void dispose() {
    OrientationHelper.exitFlexibleModal();
    super.dispose();
  }

  Future<void> _fetchStats() async {
    final user = ref.read(authControllerProvider).valueOrNull;
    if (user == null) {
      setState(() {
        _error = ref.read(i18nProvider.notifier).t('acct_err_not_logged_in');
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
      throw Exception(ref.read(i18nProvider.notifier).t('acct_err_http', {'code': res.statusCode}));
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
    final i18n = ref.read(i18nProvider.notifier);

    return DefaultTabController(
      length: 3,
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          backgroundColor: AppColors.background,
          elevation: 0,
          title: Text(
            i18n.t('acct_stats_title'),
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
              Tab(text: i18n.t('acct_stats_tab_overview')),
              Tab(text: i18n.t('acct_stats_tab_category')),
              Tab(text: i18n.t('acct_stats_tab_coaching')),
            ],
          ),
        ),
        body: _buildBody(lang, i18n),
      ),
    );
  }

  Widget _buildBody(String lang, I18nNotifier i18n) {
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
              child: Text(i18n.t('acct_stats_retry')),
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
              _buildOverviewTab(data, i18n),
              _buildCategoryTab(data, lang, i18n),
              _buildCoachingTab(data, lang, i18n),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildOverviewTab(Map<String, dynamic> data, I18nNotifier i18n) {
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
        padding: EdgeInsets.fromLTRB(
          16,
          12,
          16,
          32 + MediaQuery.paddingOf(context).bottom,
        ),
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
                      olderLocked > 0
                          ? i18n.t('acct_stats_free_limit_locked', {
                              'days': historyDaysLimit ?? 0,
                              'locked': olderLocked,
                            })
                          : i18n.t('acct_stats_free_limit', {
                              'days': historyDaysLimit ?? 0,
                            }),
                      style: const TextStyle(color: Colors.amberAccent, fontSize: 12, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
          Text(
            i18n.t('acct_stats_overall_summary'),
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
                label: i18n.t('acct_stats_races'),
                value: '${summary['totalRaces'] ?? 0}',
                icon: Icons.flag,
                color: AppColors.cyan,
              ),
              _KpiCard(
                label: i18n.t('acct_stats_wins_podiums'),
                value: '${summary['totalWins'] ?? 0} / ${summary['podiums'] ?? 0}',
                icon: Icons.emoji_events,
                color: Colors.amberAccent,
              ),
              _KpiCard(
                label: i18n.t('acct_stats_total_distance'),
                value: '${totalDistKm.toStringAsFixed(1)} km',
                icon: Icons.straighten,
                color: Colors.lightBlueAccent,
              ),
              _KpiCard(
                label: i18n.t('acct_stats_total_time'),
                value: _formatDuration(summary['totalDurationSeconds'] as num?),
                icon: Icons.timer,
                color: Colors.purpleAccent,
              ),
              _KpiCard(
                label: i18n.t('acct_stats_avg_power'),
                value: '${summary['avgPowerWatts'] ?? 0} W',
                icon: Icons.bolt,
                color: Colors.orangeAccent,
              ),
              _KpiCard(
                label: i18n.t('acct_stats_best_pace'),
                value: _formatPace(summary['bestPaceSec'] as num?),
                icon: Icons.speed,
                color: Colors.greenAccent,
              ),
            ],
          ),
          const SizedBox(height: 22),
          Text(
            i18n.t('acct_stats_recent_races'),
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
                  i18n.t('acct_stats_no_races'),
                  style: const TextStyle(color: Colors.white54),
                ),
              ),
            )
          else
            for (final rawAct in activities)
              if (rawAct is Map) _buildActivityTile(Map<String, dynamic>.from(rawAct), i18n),
        ],
      ),
    );
  }

  Widget _buildCategoryTab(Map<String, dynamic> data, String lang, I18nNotifier i18n) {
    final isSubscriber = data['isSubscriber'] == true;
    if (!isSubscriber) {
      return _buildLockedPanel(
        i18n: i18n,
        icon: Icons.groups,
        title: i18n.t('acct_stats_cat_locked_title'),
        description: i18n.t('acct_stats_cat_locked_desc'),
      );
    }

    final comp = data['categoryComparison'] is Map ? _asMap(data['categoryComparison']) : null;
    if (comp == null || comp.isEmpty) {
      return _buildEmptyAnalyticsPanel(
        icon: Icons.groups,
        message: i18n.t('acct_stats_cat_empty'),
      );
    }

    final league = comp['league']?.toString() ?? i18n.t('acct_stats_league_open');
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
        padding: EdgeInsets.fromLTRB(
          16,
          12,
          16,
          32 + MediaQuery.paddingOf(context).bottom,
        ),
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
                            i18n.t('acct_stats_league', {'league': league}),
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 15),
                          ),
                          Text(
                            i18n.t('acct_stats_sample_size', {'count': sampleSize}),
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
                        i18n.t('acct_stats_filter_demographic'),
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
                  value: i18n.t('acct_stats_top_pct', {'pct': topPower}),
                  label: i18n.t('acct_stats_power'),
                  color: Colors.orangeAccent,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _PercentileCard(
                  value: i18n.t('acct_stats_top_pct', {'pct': topPace}),
                  label: i18n.t('acct_stats_pace_500m'),
                  color: AppColors.cyan,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _PercentileCard(
                  value: i18n.t('acct_stats_top_pct', {'pct': topDist}),
                  label: i18n.t('acct_stats_weekly_vol'),
                  color: Colors.greenAccent,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          _CategoryMetricBar(
            title: i18n.t('acct_stats_avg_power_title'),
            userValue: _asDouble(userMetrics['avgPowerWatts']),
            avgValue: _asDouble(categoryAvg['avgPowerWatts']),
            top10Value: _asDouble(categoryTop10['avgPowerWatts']),
            formatValue: (v) => '${v.round()} W',
            lang: lang,
          ),
          _CategoryMetricBar(
            title: i18n.t('acct_stats_avg_pace_title'),
            userValue: _asDouble(userMetrics['avgPaceSec']),
            avgValue: _asDouble(categoryAvg['avgPaceSec']),
            top10Value: _asDouble(categoryTop10['avgPaceSec']),
            formatValue: (v) => _formatPace(v),
            lang: lang,
          ),
          _CategoryMetricBar(
            title: i18n.t('acct_stats_avg_speed_title'),
            userValue: _asDouble(userMetrics['avgSpeedKmh']),
            avgValue: _asDouble(categoryAvg['avgSpeedKmh']),
            top10Value: _asDouble(categoryTop10['avgSpeedKmh']),
            formatValue: (v) => '${v.toStringAsFixed(1)} km/h',
            lang: lang,
          ),
          _CategoryMetricBar(
            title: i18n.t('acct_stats_avg_spm_title'),
            userValue: _asDouble(userMetrics['avgStrokeRate']),
            avgValue: _asDouble(categoryAvg['avgStrokeRate']),
            formatValue: (v) => '${v.round()} SPM',
            lang: lang,
          ),
          _CategoryMetricBar(
            title: i18n.t('acct_stats_avg_hr_title'),
            userValue: _asDouble(userMetrics['avgHeartRateBpm']),
            avgValue: _asDouble(categoryAvg['avgHeartRateBpm']),
            formatValue: (v) => v > 0 ? '${v.round()} bpm' : '—',
            lang: lang,
          ),
          _CategoryMetricBar(
            title: i18n.t('acct_stats_weekly_vol_title'),
            userValue: _asDouble(userMetrics['weeklyDistanceMeters']) / 1000.0,
            avgValue: _asDouble(categoryAvg['weeklyDistanceMeters']) / 1000.0,
            formatValue: (v) => '${v.toStringAsFixed(1)} km',
            lang: lang,
          ),
        ],
      ),
    );
  }

  Widget _buildCoachingTab(Map<String, dynamic> data, String lang, I18nNotifier i18n) {
    final isSubscriber = data['isSubscriber'] == true;
    if (!isSubscriber) {
      return _buildLockedPanel(
        i18n: i18n,
        icon: Icons.psychology,
        title: i18n.t('acct_stats_coach_locked_title'),
        description: i18n.t('acct_stats_coach_locked_desc'),
      );
    }

    final coaching = data['coaching'] is Map ? _asMap(data['coaching']) : null;
    if (coaching == null || coaching.isEmpty) {
      return _buildEmptyAnalyticsPanel(
        icon: Icons.psychology,
        message: i18n.t('acct_stats_coach_empty'),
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
        padding: EdgeInsets.fromLTRB(
          16,
          12,
          16,
          32 + MediaQuery.paddingOf(context).bottom,
        ),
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
                        label: i18n.t('acct_stats_distance'),
                        value: '${nextSession['recommendedDistanceM'] ?? 0} m',
                      ),
                      _TargetPill(
                        label: i18n.t('acct_stats_duration'),
                        value: '~${nextSession['durationMin'] ?? 0} min',
                      ),
                      _TargetPill(
                        label: i18n.t('acct_stats_power'),
                        value: '${nextSession['targetPowerWatts'] ?? 0} W',
                      ),
                      _TargetPill(
                        label: i18n.t('acct_stats_target_pace'),
                        value: _formatPace(nextSession['targetPaceSec'] as num?),
                      ),
                      _TargetPill(
                        label: i18n.t('acct_stats_stroke_rate'),
                        value: '${nextSession['targetSpm'] ?? 0} SPM',
                      ),
                      _TargetPill(
                        label: i18n.t('acct_stats_hr_target'),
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
    required I18nNotifier i18n,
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
                  i18n.t('acct_stats_explore_subs'),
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

  Widget _buildActivityTile(Map<String, dynamic> act, I18nNotifier i18n) {
    return StatisticsActivityTile(
      activity: act,
      fallbackTitle: i18n.t('acct_stats_race_fallback'),
      formatDuration: _formatDuration,
      formatPace: _formatPace,
    );
  }
}

/// Tuile d'historique d'une course récente (compatible avec les clés canoniques backend
/// `netDistance`, `elapsedTime`, `finalRank`, `avgPower`, `avgPace`, `createdAt`
/// ainsi que les alias rétrocompatibles `distanceMeters`, `durationSeconds`, `rank`).
class StatisticsActivityTile extends StatelessWidget {
  final Map<String, dynamic> activity;
  final String fallbackTitle;
  final String Function(num? seconds) formatDuration;
  final String Function(num? paceSec) formatPace;

  const StatisticsActivityTile({
    super.key,
    required this.activity,
    required this.fallbackTitle,
    required this.formatDuration,
    required this.formatPace,
  });

  static double _parseDouble(dynamic value) {
    if (value is num && value.isFinite) return value.toDouble();
    return double.tryParse(value?.toString() ?? '') ?? 0.0;
  }

  static int _parseInt(dynamic value) {
    if (value is num && value.isFinite) return value.round();
    return int.tryParse(value?.toString() ?? '') ??
        (double.tryParse(value?.toString() ?? '')?.round() ?? 0);
  }

  @override
  Widget build(BuildContext context) {
    final rawTitle = (activity['raceName'] ?? activity['title'])?.toString().trim() ?? '';
    final targetDist = _parseInt(activity['targetDistance']);
    final title = rawTitle.isNotEmpty
        ? rawTitle
        : (targetDist > 0 ? '$fallbackTitle • ${targetDist}m' : fallbackTitle);

    final dist = _parseInt(
      activity['netDistance'] ?? activity['distanceMeters'] ?? activity['distance'],
    );
    final durSec = _parseDouble(
      activity['elapsedTime'] ?? activity['durationSeconds'] ?? activity['duration'],
    ).round();
    final avgPower = _parseInt(activity['avgPower'] ?? activity['avgPowerWatts']);
    final rawPace = _parseDouble(activity['avgPace'] ?? activity['avgPaceSec']);
    final avgPace = rawPace > 0
        ? rawPace
        : (dist > 0 && durSec > 0 ? (durSec * 500.0) / dist : 0.0);
    final rank = _parseInt(
      activity['finalRank'] ?? activity['rank'] ?? activity['position'],
    );
    final rawDate = (activity['date'] ?? activity['createdAt'])?.toString() ?? '';
    final dateShort = rawDate.length >= 10 ? rawDate.substring(0, 10) : rawDate;

    final distLabel = dist > 0 ? '${dist}m' : '—';
    final durLabel = durSec > 0 ? formatDuration(durSec) : '—';
    final subtitleParts = <String>[
      if (dateShort.isNotEmpty) dateShort,
      distLabel,
      durLabel,
    ];

    Color rankColor = AppColors.cyan;
    if (rank == 1) {
      rankColor = Colors.amberAccent;
    } else if (rank == 2) {
      rankColor = const Color(0xFFC0C0C0);
    } else if (rank == 3) {
      rankColor = const Color(0xFFCD7F32);
    }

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
              color: rankColor.withOpacity(0.15),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              rank > 0 ? '#$rank' : '🚣',
              style: TextStyle(
                color: rankColor,
                fontWeight: FontWeight.w900,
                fontSize: 13,
              ),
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
                  subtitleParts.join(' • '),
                  style: const TextStyle(color: Colors.white54, fontSize: 11.5),
                ),
              ],
            ),
          ),
          if (avgPower > 0 || avgPace > 0) ...[
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (avgPower > 0)
                  Text(
                    '${avgPower}W',
                    style: const TextStyle(
                      color: Colors.orangeAccent,
                      fontWeight: FontWeight.w900,
                      fontSize: 13,
                    ),
                  ),
                if (avgPace > 0)
                  Text(
                    formatPace(avgPace),
                    style: const TextStyle(
                      color: Colors.white70,
                      fontWeight: FontWeight.w600,
                      fontSize: 11,
                    ),
                  ),
              ],
            ),
          ],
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
  final String lang;

  const _CategoryMetricBar({
    required this.title,
    required this.userValue,
    required this.avgValue,
    this.top10Value,
    required this.formatValue,
    required this.lang,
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
            label: AppStrings.get('acct_stats_you', lang),
            valueText: formatValue(userValue),
            ratio: (userValue / maxVal).clamp(0.0, 1.0),
            color: AppColors.cyan,
          ),
          const SizedBox(height: 6),
          _BarLine(
            label: AppStrings.get('acct_stats_league_avg', lang),
            valueText: formatValue(avgValue),
            ratio: (avgValue / maxVal).clamp(0.0, 1.0),
            color: Colors.white38,
          ),
          if (top10Value != null && top10Value! > 0) ...[
            const SizedBox(height: 6),
            _BarLine(
              label: AppStrings.get('acct_stats_top_10', lang),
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

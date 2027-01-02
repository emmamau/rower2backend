import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/app_strings.dart';
import '../../../core/localization/i18n_service.dart';
import '../../../core/network/api_client.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/orientation_helper.dart';
import '../../../core/widgets/rower_race_logo.dart';
import '../../auth/controllers/auth_controller.dart';
import '../../race/services/race_charts_archive.dart';
import '../../race/widgets/race_charts_screen.dart';
import '../models/coaching_analytics.dart';
import '../services/strava_service.dart';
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
  String _historyFilter = 'all';
  Map<String, SavedRaceCharts> _chartsByRaceId = const {};

  @override
  void initState() {
    super.initState();
    OrientationHelper.enterFlexibleModal();
    _fetchStats();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(stravaStatusProvider.notifier).refresh();
    });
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

    _loadCharts();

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

  Future<void> _loadCharts() async {
    final user = ref.read(authControllerProvider).valueOrNull;
    final charts = await ref.read(raceChartsArchiveProvider).loadByRaceId(user);
    if (mounted) setState(() => _chartsByRaceId = charts);
  }

  SavedRaceCharts? _chartsFor(Map<String, dynamic> act) =>
      _chartsByRaceId[(act['activityId'] ?? '').toString().toLowerCase()];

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
    if (paceSec == null || !paceSec.isFinite || paceSec <= 0) return '—';
    final total = paceSec.round();
    final m = total ~/ 60;
    final s = total % 60;
    return '$m:${s.toString().padLeft(2, '0')} /500m';
  }

  String _formatDistanceKm(double km) {
    if (!km.isFinite || km <= 0) return '0.0 km';
    if (km >= 100) return '${km.toStringAsFixed(0)} km';
    return '${km.toStringAsFixed(1)} km';
  }

  String _modeLabel(String mode, I18nNotifier i18n) {
    switch (mode.toLowerCase()) {
      case 'duel':
        return i18n.t('acct_stats_mode_duel');
      case 'private':
        return i18n.t('acct_stats_mode_private');
      case 'permanent':
        return i18n.t('acct_stats_mode_permanent');
      default:
        return i18n.t('acct_stats_mode_race');
    }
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
              tooltip: i18n.t('race_charts_saved_list'),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => const SavedRaceChartsScreen(),
                ),
              ),
              icon: const Icon(Icons.show_chart, color: AppColors.cyan),
            ),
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
    final rawActivities = data['activities'] is List
        ? List<dynamic>.from(data['activities'] as List)
        : <dynamic>[];
    final metrics = StatisticsSummaryMetrics.fromApiData(
      summary: summary,
      rawActivities: rawActivities,
    );

    final activeFilter = _isFilterValid(_historyFilter, metrics) ? _historyFilter : 'all';
    final filteredActivities = _applyHistoryFilter(metrics.sortedActivities, activeFilter);

    final racesSubParts = <String>[];
    if (metrics.duelCount > 0) {
      racesSubParts.add('${metrics.duelCount} ${i18n.t('acct_stats_mode_duel').toLowerCase()}');
    }
    if (metrics.privateCount > 0) {
      racesSubParts.add('${metrics.privateCount} ${i18n.t('acct_stats_mode_private').toLowerCase()}');
    }
    if (metrics.dnfCount > 0) {
      racesSubParts.add('${metrics.dnfCount} DNF');
    }
    if (racesSubParts.isEmpty && olderLocked > 0) {
      racesSubParts.add('+$olderLocked');
    }
    final racesSub = racesSubParts.join(' • ');

    final winsPodSub = metrics.totalRaces > 0
        ? '${metrics.winRatePct ?? 0}% ${i18n.t('acct_stats_wins_short')} • ${metrics.podiumRatePct ?? 0}% ${i18n.t('acct_stats_podiums_short')}'
        : null;

    final distSubParts = <String>[];
    if (metrics.avgDistanceMeters != null && metrics.avgDistanceMeters! > 0) {
      distSubParts.add('${i18n.t('acct_stats_avg_short')} ${metrics.avgDistanceMeters}m');
    }
    if (metrics.totalWorkKj != null && metrics.totalWorkKj! > 0) {
      distSubParts.add('${metrics.totalWorkKj!.round()} kJ');
    } else if (metrics.totalCaloriesKcal != null && metrics.totalCaloriesKcal! > 0) {
      distSubParts.add('${metrics.totalCaloriesKcal} kcal');
    }
    final distSub = distSubParts.join(' • ');

    final timeSub = metrics.avgPaceSec != null && metrics.avgPaceSec! > 0
        ? '${i18n.t('acct_stats_avg_short')} ${_formatPace(metrics.avgPaceSec)}'
        : null;

    final powerSubParts = <String>[];
    if (metrics.avgStrokeRate != null && metrics.avgStrokeRate! > 0) {
      powerSubParts.add('${metrics.avgStrokeRate} SPM');
    }
    if (metrics.avgHeartRateBpm != null && metrics.avgHeartRateBpm! > 0) {
      powerSubParts.add('${metrics.avgHeartRateBpm} bpm');
    }
    final powerSub = powerSubParts.join(' • ');

    final paceSubParts = <String>[];
    if (metrics.currentPodiumStreak > 0) {
      paceSubParts.add('${i18n.t('acct_stats_streak_short')} ${metrics.currentPodiumStreak}');
    }
    if (metrics.bestPodiumStreak > 0) {
      paceSubParts.add('${i18n.t('acct_stats_best_short')} ${metrics.bestPodiumStreak}');
    } else if (metrics.avgSpeedKmh != null && metrics.avgSpeedKmh! > 0) {
      paceSubParts.add('${metrics.avgSpeedKmh!.toStringAsFixed(1)} km/h');
    }
    final paceSub = paceSubParts.join(' • ');

    final kpiItems = <StatisticsKpiItem>[
      StatisticsKpiItem(
        label: i18n.t('acct_stats_races'),
        value: '${metrics.totalRaces}',
        subtitle: racesSub.isNotEmpty ? racesSub : null,
        icon: Icons.flag,
        color: AppColors.cyan,
      ),
      StatisticsKpiItem(
        label: i18n.t('acct_stats_wins_podiums'),
        value: '${metrics.totalWins} / ${metrics.podiums}',
        subtitle: winsPodSub,
        icon: Icons.emoji_events,
        color: Colors.amberAccent,
      ),
      StatisticsKpiItem(
        label: i18n.t('acct_stats_total_distance'),
        value: _formatDistanceKm(metrics.totalDistanceKm),
        subtitle: distSub.isNotEmpty ? distSub : null,
        icon: Icons.straighten,
        color: Colors.lightBlueAccent,
      ),
      StatisticsKpiItem(
        label: i18n.t('acct_stats_total_time'),
        value: _formatDuration(metrics.totalDurationSeconds),
        subtitle: timeSub,
        icon: Icons.timer,
        color: Colors.purpleAccent,
      ),
      StatisticsKpiItem(
        label: i18n.t('acct_stats_avg_power'),
        value: metrics.avgPowerWatts != null && metrics.avgPowerWatts! > 0
            ? '${metrics.avgPowerWatts} W'
            : '—',
        subtitle: powerSub.isNotEmpty ? powerSub : null,
        icon: Icons.bolt,
        color: Colors.orangeAccent,
      ),
      StatisticsKpiItem(
        label: i18n.t('acct_stats_best_pace'),
        value: _formatPace(metrics.bestPaceSec),
        subtitle: paceSub.isNotEmpty ? paceSub : null,
        icon: Icons.speed,
        color: Colors.greenAccent,
      ),
    ];

    return RefreshIndicator(
      onRefresh: _fetchStats,
      color: AppColors.cyan,
      child: ListView(
        padding: EdgeInsets.fromLTRB(
          16,
          10,
          16,
          24 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          if (!isSubscriber && (historyDaysLimit != null || olderLocked > 0))
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.amberAccent.withOpacity(0.12),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.amberAccent.withOpacity(0.4)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.lock_clock, color: Colors.amberAccent, size: 18),
                  const SizedBox(width: 8),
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
                      style: const TextStyle(color: Colors.amberAccent, fontSize: 11.5, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
          Text(
            i18n.t('acct_stats_overall_summary'),
            style: const TextStyle(
              color: Colors.white54,
              fontSize: 11.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.3,
            ),
          ),
          const SizedBox(height: 8),
          StatisticsKpiGrid(items: kpiItems),
          const SizedBox(height: 16),
          Row(
            children: [
              Text(
                i18n.t('acct_stats_recent_races'),
                style: const TextStyle(
                  color: Colors.white54,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.3,
                ),
              ),
              const SizedBox(width: 8),
              if (metrics.sortedActivities.isNotEmpty)
                Text(
                  i18n.t('acct_stats_races_count', {'count': filteredActivities.length}),
                  style: const TextStyle(
                    color: Colors.white38,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
            ],
          ),
          if (metrics.sortedActivities.isNotEmpty) ...[
            const SizedBox(height: 8),
            _buildHistoryFilterBar(metrics, activeFilter, i18n),
          ],
          const SizedBox(height: 8),
          if (metrics.sortedActivities.isEmpty)
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.white10),
              ),
              child: Center(
                child: Text(
                  i18n.t('acct_stats_no_races'),
                  style: const TextStyle(color: Colors.white54, fontSize: 12.5),
                ),
              ),
            )
          else if (filteredActivities.isEmpty)
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.white10),
              ),
              child: Center(
                child: Text(
                  i18n.t('acct_stats_no_filtered_races'),
                  style: const TextStyle(color: Colors.white54, fontSize: 12.5),
                ),
              ),
            )
          else
            for (final act in filteredActivities)
              _buildActivityTile(act, i18n),
        ],
      ),
    );
  }

  bool _isFilterValid(String filter, StatisticsSummaryMetrics metrics) {
    if (filter == 'all' || filter == 'podiums') return true;
    if (filter.startsWith('mode:')) {
      return metrics.availableModes.contains(filter.substring(5));
    }
    if (filter.startsWith('dist:')) {
      final d = int.tryParse(filter.substring(5));
      return d != null && metrics.availableDistances.contains(d);
    }
    return false;
  }

  List<Map<String, dynamic>> _applyHistoryFilter(
    List<Map<String, dynamic>> activities,
    String filter,
  ) {
    if (filter == 'all') return activities;
    if (filter == 'podiums') {
      return activities.where((act) {
        final rank = StatisticsActivityTile._parseInt(
          act['finalRank'] ?? act['rank'] ?? act['position'],
        );
        return rank >= 1 && rank <= 3;
      }).toList();
    }
    if (filter.startsWith('mode:')) {
      final mode = filter.substring(5).toLowerCase();
      return activities.where((act) {
        final rawMode = (act['raceMode'] ?? 'race').toString().toLowerCase();
        return rawMode == mode;
      }).toList();
    }
    if (filter.startsWith('dist:')) {
      final target = int.tryParse(filter.substring(5)) ?? 0;
      return activities.where((act) {
        final d = StatisticsActivityTile._parseInt(act['targetDistance']);
        return d == target;
      }).toList();
    }
    return activities;
  }

  Widget _buildHistoryFilterBar(
    StatisticsSummaryMetrics metrics,
    String activeFilter,
    I18nNotifier i18n,
  ) {
    final chips = <Widget>[
      _FilterChipPill(
        label: i18n.t('acct_stats_filter_all'),
        selected: activeFilter == 'all',
        onTap: () => setState(() => _historyFilter = 'all'),
      ),
      if (metrics.podiums > 0)
        _FilterChipPill(
          label: i18n.t('acct_stats_filter_podiums'),
          selected: activeFilter == 'podiums',
          onTap: () => setState(() => _historyFilter = 'podiums'),
        ),
    ];

    if (metrics.availableModes.length > 1) {
      for (final mode in metrics.availableModes) {
        chips.add(
          _FilterChipPill(
            label: _modeLabel(mode, i18n),
            selected: activeFilter == 'mode:$mode',
            onTap: () => setState(() => _historyFilter = 'mode:$mode'),
          ),
        );
      }
    }

    for (final dist in metrics.availableDistances) {
      chips.add(
        _FilterChipPill(
          label: '${dist}m',
          selected: activeFilter == 'dist:$dist',
          onTap: () => setState(() => _historyFilter = 'dist:$dist'),
        ),
      );
    }

    return SizedBox(
      height: 30,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: chips.length,
        separatorBuilder: (_, __) => const SizedBox(width: 6),
        itemBuilder: (_, index) => chips[index],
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
          10,
          16,
          24 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.lightBlueAccent.withOpacity(0.35)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.groups, color: Colors.lightBlueAccent, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            i18n.t('acct_stats_league', {'league': league}),
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 14),
                          ),
                          Text(
                            i18n.t('acct_stats_sample_size', {'count': sampleSize}),
                            style: const TextStyle(color: Colors.white54, fontSize: 11.5),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const Divider(color: Colors.white12, height: 14),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        i18n.t('acct_stats_filter_demographic'),
                        style: const TextStyle(color: Colors.white70, fontSize: 12.5, fontWeight: FontWeight.w600),
                      ),
                    ),
                    Switch(
                      value: _filterDemographic,
                      activeColor: AppColors.cyan,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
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
          const SizedBox(height: 10),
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
          const SizedBox(height: 10),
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

    final summary = _asMap(data['summary']);
    final rawActivities = data['activities'] is List
        ? List<dynamic>.from(data['activities'] as List)
        : <dynamic>[];
    final insights = CoachingAnalyticsResult.compute(
      summary: summary,
      rawActivities: rawActivities,
    );

    final coaching = data['coaching'] is Map ? _asMap(data['coaching']) : null;
    if ((coaching == null || coaching.isEmpty) && insights.validRacesCount == 0) {
      return _buildEmptyAnalyticsPanel(
        icon: Icons.psychology,
        message: AppStrings.get('COACH_LOW_DATA_NOTICE', lang),
      );
    }

    final readiness = coaching != null ? _asInt(coaching['readinessScore']) : null;
    final loadTrend = (coaching?['loadTrend']?.toString() ?? 'steady').toUpperCase();
    final weeklyRatio = coaching?['weeklyLoadRatio'] ?? 1;
    final lastRace = coaching?['lastRaceAnalysis'] is Map
        ? _asMap(coaching!['lastRaceAnalysis'])
        : null;

    // Merge backend + client-side strengths/improvements without duplicating codes
    final backendStrengths = coaching?['strengths'] is List
        ? List<dynamic>.from(coaching!['strengths'] as List)
        : <dynamic>[];
    final backendImprovements = coaching?['improvements'] is List
        ? List<dynamic>.from(coaching!['improvements'] as List)
        : <dynamic>[];

    final strengthCodes = <String>{
      for (final raw in backendStrengths)
        if (raw is Map && raw['code'] != null) raw['code'].toString(),
    };
    final mergedStrengths = <CoachingInsightItem>[
      for (final raw in backendStrengths)
        if (raw is Map)
          CoachingInsightItem(
            code: raw['code']?.toString() ?? '',
            params: raw['params'] is Map
                ? Map<String, dynamic>.from(raw['params'] as Map)
                : null,
          ),
      for (final item in insights.strengths)
        if (!strengthCodes.contains(item.code)) item,
    ];

    final improvementCodes = <String>{
      for (final raw in backendImprovements)
        if (raw is Map && raw['code'] != null) raw['code'].toString(),
    };
    final mergedImprovements = <CoachingInsightItem>[
      for (final raw in backendImprovements)
        if (raw is Map)
          CoachingInsightItem(
            code: raw['code']?.toString() ?? '',
            params: raw['params'] is Map
                ? Map<String, dynamic>.from(raw['params'] as Map)
                : null,
          ),
      for (final item in insights.improvements)
        if (!improvementCodes.contains(item.code)) item,
    ];

    final backendNext = coaching?['nextSession'] is Map
        ? _asMap(coaching!['nextSession'])
        : null;
    final hasBackendNext = backendNext != null &&
        (backendNext['focusCode']?.toString().isNotEmpty ?? false);
    final effectiveNext = hasBackendNext
        ? backendNext
        : (insights.fallbackSession != null
            ? <String, dynamic>{
                'focusCode': insights.fallbackSession!.focusCode,
                'recommendedDistanceM': insights.fallbackSession!.recommendedDistanceM,
                'durationMin': insights.fallbackSession!.durationMin,
                'targetPowerWatts': insights.fallbackSession!.targetPowerWatts,
                'targetPaceSec': insights.fallbackSession!.targetPaceSec,
                'targetSpm': insights.fallbackSession!.targetSpm,
              }
            : null);

    final signedDelta = insights.trendDeltaPct != null
        ? '${insights.trendDeltaPct! > 0 ? '+' : ''}${insights.trendDeltaPct!.toStringAsFixed(1)}'
        : null;

    return RefreshIndicator(
      onRefresh: _fetchStats,
      color: AppColors.cyan,
      child: ListView(
        padding: EdgeInsets.fromLTRB(
          16,
          10,
          16,
          24 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          if (!insights.hasEnoughDataForTrend)
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: AppColors.cyan.withOpacity(0.1),
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: AppColors.cyan.withOpacity(0.35)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.info_outline, color: AppColors.cyan, size: 16),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      AppStrings.get('COACH_LOW_DATA_NOTICE', lang),
                      style: const TextStyle(color: Colors.white70, fontSize: 11.5),
                    ),
                  ),
                ],
              ),
            ),

          // 1. Bandeau Profil & Forme (compact paysage)
          StatisticsCoachingProfileBanner(
            title: AppStrings.get('COACH_PROFILE_TITLE', lang),
            trend: insights.trend,
            trendLabel: AppStrings.get('COACH_TREND_${insights.trendKey}', lang),
            trendDeltaLabel: signedDelta != null
                ? AppStrings.get('COACH_TREND_DELTA', lang, {'pct': signedDelta})
                : null,
            readinessScore: readiness,
            readinessSubtitle: readiness != null
                ? '${AppStrings.get('COACH_LOAD_TREND_$loadTrend', lang)} • ${AppStrings.get('COACH_WEEKLY_RATIO', lang, {'ratio': weeklyRatio})}'
                : null,
            conversionLabel: AppStrings.get('COACH_CONVERSION_LABEL', lang),
            conversionValue:
                '${insights.winRatePct != null ? '${insights.winRatePct}%' : '—'} / ${insights.podiumRatePct != null ? '${insights.podiumRatePct}%' : '—'}',
            regularityLabel: AppStrings.get('COACH_REGULARITY_LABEL', lang),
            regularityValue: insights.paceCvPct != null
                ? 'CV ${insights.paceCvPct!.toStringAsFixed(1)}%'
                : '—',
            finishLabel: AppStrings.get('COACH_FINISH_RATE_LABEL', lang),
            finishValue: insights.finishRatePct != null
                ? '${insights.finishRatePct}%'
                : '—',
          ),

          // 2. Points forts & Axes de progression (2 colonnes en paysage)
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (context, constraints) {
              final strengthsCard = _CoachingCard(
                icon: Icons.fitness_center,
                iconColor: Colors.greenAccent,
                title: AppStrings.get('COACH_STRENGTHS_TITLE', lang),
                child: mergedStrengths.isEmpty
                    ? Text(
                        AppStrings.get('COACH_EMPTY_STRENGTHS', lang),
                        style: const TextStyle(color: Colors.white54, fontSize: 12),
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final item in mergedStrengths)
                            _CoachingBullet(
                              text: AppStrings.get(item.code, lang, item.params),
                              color: Colors.greenAccent,
                            ),
                        ],
                      ),
              );

              final improvementsCard = _CoachingCard(
                icon: Icons.track_changes,
                iconColor: Colors.amberAccent,
                title: AppStrings.get('COACH_IMPROVEMENTS_TITLE', lang),
                child: mergedImprovements.isEmpty
                    ? Text(
                        AppStrings.get('COACH_EMPTY_IMPROVEMENTS', lang),
                        style: const TextStyle(color: Colors.white54, fontSize: 12),
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final item in mergedImprovements)
                            _CoachingBullet(
                              text: AppStrings.get(item.code, lang, item.params),
                              color: Colors.amberAccent,
                            ),
                        ],
                      ),
              );

              if (constraints.maxWidth >= 560) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: strengthsCard),
                    const SizedBox(width: 10),
                    Expanded(child: improvementsCard),
                  ],
                );
              }
              return Column(
                children: [
                  strengthsCard,
                  const SizedBox(height: 10),
                  improvementsCard,
                ],
              );
            },
          ),

          // 3. Records & moyennes par distance
          if (insights.distanceRecords.isNotEmpty) ...[
            const SizedBox(height: 10),
            StatisticsDistanceRecordsCard(
              title: AppStrings.get('COACH_DIST_TITLE', lang),
              records: insights.distanceRecords,
              formatPace: _formatPace,
              formatDuration: _formatDuration,
              distColLabel: AppStrings.get('COACH_DIST_COL_DIST', lang),
              racesColLabel: AppStrings.get('COACH_DIST_COL_RACES', lang),
              bestColLabel: AppStrings.get('COACH_DIST_COL_BEST', lang),
              avgColLabel: AppStrings.get('COACH_DIST_COL_AVG', lang),
              gapColLabel: AppStrings.get('COACH_DIST_COL_GAP', lang),
              timeColLabel: AppStrings.get('COACH_DIST_COL_TIME', lang),
            ),
          ],

          // 4. Analyse dernière course (si fournie par le backend)
          if (lastRace != null) ...[
            const SizedBox(height: 10),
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

          // 5. Prochaine séance recommandée (backend ou repli calculé)
          if (effectiveNext != null) ...[
            const SizedBox(height: 10),
            _CoachingCard(
              icon: Icons.rowing,
              iconColor: AppColors.cyan,
              title: AppStrings.get('COACH_NEXT_SESSION_TITLE', lang),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: AppColors.cyan.withOpacity(0.14),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      AppStrings.get(effectiveNext['focusCode']?.toString() ?? 'COACH_FOCUS_THRESHOLD', lang),
                      style: const TextStyle(color: AppColors.cyan, fontWeight: FontWeight.w800, fontSize: 12),
                    ),
                  ),
                  const SizedBox(height: 10),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final cols = constraints.maxWidth >= 560 ? 3 : 2;
                      final hasHr = effectiveNext['targetHrMin'] != null ||
                          effectiveNext['targetHrMax'] != null;
                      final powerVal = effectiveNext['targetPowerWatts'];
                      final spmVal = effectiveNext['targetSpm'];
                      return GridView(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: cols,
                          crossAxisSpacing: 8,
                          mainAxisSpacing: 8,
                          mainAxisExtent: 56,
                        ),
                        children: [
                          _TargetPill(
                            label: i18n.t('acct_stats_distance'),
                            value: '${effectiveNext['recommendedDistanceM'] ?? 0} m',
                          ),
                          _TargetPill(
                            label: i18n.t('acct_stats_duration'),
                            value: '~${effectiveNext['durationMin'] ?? 0} min',
                          ),
                          _TargetPill(
                            label: i18n.t('acct_stats_power'),
                            value: powerVal != null ? '$powerVal W' : '—',
                          ),
                          _TargetPill(
                            label: i18n.t('acct_stats_target_pace'),
                            value: _formatPace(effectiveNext['targetPaceSec'] as num?),
                          ),
                          _TargetPill(
                            label: i18n.t('acct_stats_stroke_rate'),
                            value: spmVal != null ? '$spmVal SPM' : '—',
                          ),
                          if (hasHr)
                            _TargetPill(
                              label: i18n.t('acct_stats_hr_target'),
                              value: '${effectiveNext['targetHrMin'] ?? '--'}-${effectiveNext['targetHrMax'] ?? '--'} bpm',
                            ),
                        ],
                      );
                    },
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
    final rawMode = (act['raceMode'] ?? '').toString().toLowerCase().trim();
    final modeLabel = (rawMode.isNotEmpty && rawMode != 'race')
        ? _modeLabel(rawMode, i18n)
        : null;

    return StatisticsActivityTile(
      activity: act,
      fallbackTitle: i18n.t('acct_stats_race_fallback'),
      formatDuration: _formatDuration,
      formatPace: _formatPace,
      modeLabel: modeLabel,
      hasCharts: _chartsFor(act) != null,
      onTap: () => _openActivityDetail(act, i18n),
    );
  }

  void _openActivityDetail(Map<String, dynamic> act, I18nNotifier i18n) {
    final charts = _chartsFor(act);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatisticsActivityDetailSheet(
        activity: act,
        fallbackTitle: i18n.t('acct_stats_race_fallback'),
        modeLabel: _modeLabel((act['raceMode'] ?? 'race').toString(), i18n),
        formatDuration: _formatDuration,
        formatPace: _formatPace,
        onShowCharts: charts == null
            ? null
            : () => Navigator.of(ctx).push(
                  MaterialPageRoute(
                    builder: (_) => RaceChartsScreen(race: charts),
                  ),
                ),
        labels: {
          'charts': i18n.t('race_charts_button'),
          'title': i18n.t('acct_stats_detail_title'),
          'distance': i18n.t('acct_stats_distance'),
          'duration': i18n.t('acct_stats_duration'),
          'pace': i18n.t('acct_stats_detail_pace'),
          'speed': i18n.t('acct_stats_detail_speed'),
          'power': i18n.t('acct_stats_power'),
          'spm': i18n.t('acct_stats_stroke_rate'),
          'strokes': i18n.t('acct_stats_detail_strokes'),
          'hr': i18n.t('acct_stats_detail_hr_avg_max'),
          'work': i18n.t('acct_stats_detail_work'),
          'calories': i18n.t('acct_stats_detail_calories'),
          'points': i18n.t('race_metric_points'),
          'device': i18n.t('acct_stats_detail_device'),
          'status': i18n.t('acct_stats_detail_status'),
          'finished': i18n.t('acct_stats_status_finished'),
          'dnf': i18n.t('acct_stats_status_dnf'),
        },
      ),
    );
  }
}

/// Agrégats calculés côté client à partir du payload `/api/user/statistics/:userId`.
/// Protège contre les `NaN`, valeurs nulles ou entrées corrompues.
class StatisticsSummaryMetrics {
  final int totalRaces;
  final int totalWins;
  final int podiums;
  final int? winRatePct;
  final int? podiumRatePct;
  final double totalDistanceKm;
  final int? avgDistanceMeters;
  final int totalDurationSeconds;
  final double? avgPaceSec;
  final int? avgPowerWatts;
  final int? avgStrokeRate;
  final int? avgHeartRateBpm;
  final double? avgSpeedKmh;
  final double? bestPaceSec;
  final int? totalCaloriesKcal;
  final double? totalWorkKj;
  final int dnfCount;
  final int duelCount;
  final int privateCount;
  final int permanentCount;
  final int currentPodiumStreak;
  final int bestPodiumStreak;
  final List<Map<String, dynamic>> sortedActivities;
  final Set<String> availableModes;
  final List<int> availableDistances;

  const StatisticsSummaryMetrics({
    required this.totalRaces,
    required this.totalWins,
    required this.podiums,
    required this.winRatePct,
    required this.podiumRatePct,
    required this.totalDistanceKm,
    required this.avgDistanceMeters,
    required this.totalDurationSeconds,
    required this.avgPaceSec,
    required this.avgPowerWatts,
    required this.avgStrokeRate,
    required this.avgHeartRateBpm,
    required this.avgSpeedKmh,
    required this.bestPaceSec,
    required this.totalCaloriesKcal,
    required this.totalWorkKj,
    required this.dnfCount,
    required this.duelCount,
    required this.privateCount,
    required this.permanentCount,
    required this.currentPodiumStreak,
    required this.bestPodiumStreak,
    required this.sortedActivities,
    required this.availableModes,
    required this.availableDistances,
  });

  static double _d(dynamic value) {
    if (value is num && value.isFinite) return value.toDouble();
    final parsed = double.tryParse(value?.toString() ?? '');
    return (parsed != null && parsed.isFinite) ? parsed : 0.0;
  }

  static int _i(dynamic value) {
    if (value is num && value.isFinite) return value.round();
    final parsed = int.tryParse(value?.toString() ?? '');
    if (parsed != null) return parsed;
    final parsedD = double.tryParse(value?.toString() ?? '');
    return (parsedD != null && parsedD.isFinite) ? parsedD.round() : 0;
  }

  static bool isDnfStatus(dynamic status) {
    final s = (status ?? '').toString().toLowerCase().trim();
    return s == 'dnf' || s == 'abandoned' || s == 'cancelled' || s == 'quit';
  }

  static DateTime? _parseDate(Map<String, dynamic> act) {
    final raw = (act['createdAt'] ?? act['date'] ?? act['updatedAt'])?.toString();
    if (raw == null || raw.isEmpty) return null;
    return DateTime.tryParse(raw);
  }

  factory StatisticsSummaryMetrics.fromApiData({
    required Map<String, dynamic> summary,
    required List<dynamic> rawActivities,
  }) {
    final activities = <Map<String, dynamic>>[
      for (final item in rawActivities)
        if (item is Map) Map<String, dynamic>.from(item),
    ];

    activities.sort((a, b) {
      final da = _parseDate(a);
      final db = _parseDate(b);
      if (da == null && db == null) return 0;
      if (da == null) return 1;
      if (db == null) return -1;
      return db.compareTo(da);
    });

    final totalRaces = _i(summary['totalRaces']) > 0
        ? _i(summary['totalRaces'])
        : activities.length;
    final totalWins = _i(summary['totalWins']);
    final podiums = _i(summary['podiums']);
    final totalDistMeters = _d(summary['totalDistanceMeters']);
    final totalDurSec = _i(summary['totalDurationSeconds']);
    final summaryAvgPower = _i(summary['avgPowerWatts']);
    final summaryAvgHr = _i(summary['avgHeartRateBpm']);
    final summaryAvgSpeed = _d(summary['avgSpeedKmh']);
    final summaryBestPace = _d(summary['bestPaceSec']);
    final totalCalories = _i(summary['totalCaloriesKcal']);
    final totalWork = _d(summary['totalWorkKj']);

    double sumSpm = 0;
    int spmCount = 0;
    double sumHr = 0;
    int hrCount = 0;
    double sumPwr = 0;
    int pwrCount = 0;
    double minPace = summaryBestPace > 0 ? summaryBestPace : 0;

    int dnfCount = 0;
    int duelCount = 0;
    int privateCount = 0;
    int permanentCount = 0;

    final availableModes = <String>{};
    final distanceSet = <int>{};

    int currentStreak = 0;
    bool streakOpen = true;
    int runningStreak = 0;
    int bestStreak = 0;

    for (final act in activities) {
      final spm = _d(act['avgStrokeRate'] ?? act['strokeRate']);
      if (spm > 0) {
        sumSpm += spm;
        spmCount++;
      }
      final hr = _d(act['avgHeartRate'] ?? act['heartRate']);
      if (hr > 0) {
        sumHr += hr;
        hrCount++;
      }
      final pwr = _d(act['avgPower'] ?? act['avgPowerWatts']);
      if (pwr > 0) {
        sumPwr += pwr;
        pwrCount++;
      }
      final dist = _i(act['netDistance'] ?? act['distanceMeters'] ?? act['distance']);
      final dur = _d(act['elapsedTime'] ?? act['durationSeconds'] ?? act['duration']);
      final rawPace = _d(act['avgPace'] ?? act['avgPaceSec']);
      final pace = rawPace > 0
          ? rawPace
          : (dist > 0 && dur > 0 ? (dur * 500.0) / dist : 0.0);
      if (pace > 0 && (minPace == 0 || pace < minPace)) {
        minPace = pace;
      }

      if (isDnfStatus(act['status'])) {
        dnfCount++;
      }

      final mode = (act['raceMode'] ?? 'race').toString().toLowerCase().trim();
      if (mode.isNotEmpty) {
        availableModes.add(mode);
        if (mode == 'duel') duelCount++;
        if (mode == 'private') privateCount++;
        if (mode == 'permanent') permanentCount++;
      }

      final targetDist = _i(act['targetDistance']);
      if (targetDist > 0) {
        distanceSet.add(targetDist);
      }

      final rank = _i(act['finalRank'] ?? act['rank'] ?? act['position']);
      final isPodium = rank >= 1 && rank <= 3 && !isDnfStatus(act['status']);
      if (isPodium) {
        runningStreak++;
        if (runningStreak > bestStreak) bestStreak = runningStreak;
        if (streakOpen) currentStreak++;
      } else {
        runningStreak = 0;
        streakOpen = false;
      }
    }

    final availableDistances = distanceSet.toList()..sort();

    final winRatePct = totalRaces > 0
        ? ((totalWins * 100.0) / totalRaces).round().clamp(0, 100)
        : null;
    final podiumRatePct = totalRaces > 0
        ? ((podiums * 100.0) / totalRaces).round().clamp(0, 100)
        : null;
    final avgDist = totalRaces > 0 && totalDistMeters > 0
        ? (totalDistMeters / totalRaces).round()
        : null;
    final avgPace = totalDistMeters > 0 && totalDurSec > 0
        ? (totalDurSec * 500.0) / totalDistMeters
        : null;
    final avgPower = summaryAvgPower > 0
        ? summaryAvgPower
        : (pwrCount > 0 ? (sumPwr / pwrCount).round() : null);
    final avgSpm = spmCount > 0 ? (sumSpm / spmCount).round() : null;
    final avgHr = summaryAvgHr > 0
        ? summaryAvgHr
        : (hrCount > 0 ? (sumHr / hrCount).round() : null);

    return StatisticsSummaryMetrics(
      totalRaces: totalRaces,
      totalWins: totalWins,
      podiums: podiums,
      winRatePct: winRatePct,
      podiumRatePct: podiumRatePct,
      totalDistanceKm: totalDistMeters / 1000.0,
      avgDistanceMeters: avgDist,
      totalDurationSeconds: totalDurSec,
      avgPaceSec: avgPace,
      avgPowerWatts: avgPower,
      avgStrokeRate: avgSpm,
      avgHeartRateBpm: avgHr,
      avgSpeedKmh: summaryAvgSpeed > 0 ? summaryAvgSpeed : null,
      bestPaceSec: minPace > 0 ? minPace : null,
      totalCaloriesKcal: totalCalories > 0 ? totalCalories : null,
      totalWorkKj: totalWork > 0 ? totalWork : null,
      dnfCount: dnfCount,
      duelCount: duelCount,
      privateCount: privateCount,
      permanentCount: permanentCount,
      currentPodiumStreak: currentStreak,
      bestPodiumStreak: bestStreak,
      sortedActivities: activities,
      availableModes: availableModes,
      availableDistances: availableDistances,
    );
  }
}

class StatisticsKpiItem {
  final String label;
  final String value;
  final String? subtitle;
  final IconData icon;
  final Color color;

  const StatisticsKpiItem({
    required this.label,
    required this.value,
    this.subtitle,
    required this.icon,
    required this.color,
  });
}

/// Grille KPI responsive pensée pour le paysage :
/// 3 colonnes × 2 lignes en paysage (`>= 560 px`), 2 colonnes × 3 lignes en portrait,
/// avec hauteur fixe `mainAxisExtent: 74` pour éviter tout vide vertical.
class StatisticsKpiGrid extends StatelessWidget {
  final List<StatisticsKpiItem> items;

  const StatisticsKpiGrid({
    super.key,
    required this.items,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = constraints.maxWidth >= 560 ? 3 : 2;
        return GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: items.length,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: cols,
            crossAxisSpacing: 8,
            mainAxisSpacing: 8,
            mainAxisExtent: 74,
          ),
          itemBuilder: (_, index) {
            final item = items[index];
            return _KpiCard(
              label: item.label,
              value: item.value,
              subtitle: item.subtitle,
              icon: item.icon,
              color: item.color,
            );
          },
        );
      },
    );
  }
}

class _FilterChipPill extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _FilterChipPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? AppColors.cyan.withOpacity(0.18) : AppColors.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected ? AppColors.cyan : Colors.white12,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? AppColors.cyan : Colors.white70,
            fontSize: 11,
            fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
          ),
        ),
      ),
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
  final String? modeLabel;
  final VoidCallback? onTap;
  final bool hasCharts;

  const StatisticsActivityTile({
    super.key,
    required this.activity,
    required this.fallbackTitle,
    required this.formatDuration,
    required this.formatPace,
    this.modeLabel,
    this.onTap,
    this.hasCharts = false,
  });

  static double _parseDouble(dynamic value) {
    if (value is num && value.isFinite) return value.toDouble();
    final parsed = double.tryParse(value?.toString() ?? '');
    return (parsed != null && parsed.isFinite) ? parsed : 0.0;
  }

  static int _parseInt(dynamic value) {
    if (value is num && value.isFinite) return value.round();
    final parsed = int.tryParse(value?.toString() ?? '');
    if (parsed != null) return parsed;
    final parsedD = double.tryParse(value?.toString() ?? '');
    return (parsedD != null && parsedD.isFinite) ? parsedD.round() : 0;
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
    final avgSpm = _parseInt(activity['avgStrokeRate'] ?? activity['strokeRate']);
    final avgHr = _parseInt(activity['avgHeartRate'] ?? activity['heartRate']);
    final rawPace = _parseDouble(activity['avgPace'] ?? activity['avgPaceSec']);
    final avgPace = rawPace > 0
        ? rawPace
        : (dist > 0 && durSec > 0 ? (durSec * 500.0) / dist : 0.0);
    final rank = _parseInt(
      activity['finalRank'] ?? activity['rank'] ?? activity['position'],
    );
    final isDnf = StatisticsSummaryMetrics.isDnfStatus(activity['status']);
    final isSimulated =
        activity['isSimulated'] == true || activity['is_simulated'] == true;
    final pointsEarned = (isSimulated || isDnf)
        ? 0
        : _parseInt(activity['pointsEarned'] ?? activity['points']);
    final watchModel = (activity['watchModel'] ?? '').toString().trim();
    final rowerModel = (activity['rowerModel'] ?? '').toString().trim();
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
    if (isDnf) {
      rankColor = Colors.redAccent;
    } else if (rank == 1) {
      rankColor = Colors.amberAccent;
    } else if (rank == 2) {
      rankColor = const Color(0xFFC0C0C0);
    } else if (rank == 3) {
      rankColor = const Color(0xFFCD7F32);
    }

    final extraTelemetry = <String>[
      if (avgSpm > 0) '$avgSpm SPM',
      if (avgHr > 0) '$avgHr bpm',
    ];

    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white10),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: rankColor.withOpacity(0.15),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: (!isDnf && rank <= 0)
                      ? const RowerRaceBrandIcon(size: 20)
                      : Text(
                          isDnf ? 'DNF' : '#$rank',
                          style: TextStyle(
                            color: rankColor,
                            fontWeight: FontWeight.w900,
                            fontSize: isDnf ? 10 : 12.5,
                          ),
                        ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              title,
                              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 12.5),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (modeLabel != null && modeLabel!.isNotEmpty) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                              decoration: BoxDecoration(
                                color: AppColors.cyan.withOpacity(0.14),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                modeLabel!,
                                style: const TextStyle(
                                  color: AppColors.cyan,
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ],
                          if (isSimulated) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                              decoration: BoxDecoration(
                                color: Colors.orangeAccent.withOpacity(0.18),
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(
                                  color: Colors.orangeAccent.withOpacity(0.65),
                                  width: 0.7,
                                ),
                              ),
                              child: const Text(
                                'TEST',
                                style: TextStyle(
                                  color: Colors.orangeAccent,
                                  fontSize: 9,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ],
                          if (pointsEarned > 0 || isSimulated) ...[
                            const SizedBox(width: 6),
                            Text(
                              pointsEarned > 0 ? '+${pointsEarned}p' : '0p',
                              style: TextStyle(
                                color: pointsEarned > 0 ? Colors.amberAccent : Colors.white38,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
                          if (watchModel.isNotEmpty || rowerModel.isNotEmpty) ...[
                            const SizedBox(width: 5),
                            Icon(
                              watchModel.isNotEmpty ? Icons.watch : Icons.rowing,
                              size: 12,
                              color: Colors.white38,
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitleParts.join(' • '),
                        style: const TextStyle(color: Colors.white54, fontSize: 11),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                if (avgPower > 0 || avgPace > 0 || extraTelemetry.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (avgPower > 0)
                            Text(
                              '${avgPower}W',
                              style: const TextStyle(
                                color: Colors.orangeAccent,
                                fontWeight: FontWeight.w900,
                                fontSize: 12.5,
                              ),
                            ),
                          if (avgPower > 0 && extraTelemetry.isNotEmpty)
                            const SizedBox(width: 6),
                          if (extraTelemetry.isNotEmpty)
                            Text(
                              extraTelemetry.join(' • '),
                              style: const TextStyle(
                                color: Colors.white54,
                                fontWeight: FontWeight.w600,
                                fontSize: 10.5,
                              ),
                            ),
                        ],
                      ),
                      if (avgPace > 0)
                        Text(
                          formatPace(avgPace),
                          style: const TextStyle(
                            color: Colors.white70,
                            fontWeight: FontWeight.w600,
                            fontSize: 10.5,
                          ),
                        ),
                    ],
                  ),
                ],
                if (hasCharts) ...[
                  const SizedBox(width: 6),
                  const Icon(Icons.show_chart, size: 16, color: AppColors.cyan),
                ],
                if (onTap != null) ...[
                  const SizedBox(width: 4),
                  const Icon(Icons.chevron_right, size: 16, color: Colors.white24),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Bottom sheet compacte affichant toutes les métriques disponibles pour une régate.
class StatisticsActivityDetailSheet extends StatelessWidget {
  final Map<String, dynamic> activity;
  final String fallbackTitle;
  final String modeLabel;
  final String Function(num? seconds) formatDuration;
  final String Function(num? paceSec) formatPace;
  final Map<String, String> labels;
  final VoidCallback? onShowCharts;

  const StatisticsActivityDetailSheet({
    super.key,
    required this.activity,
    required this.fallbackTitle,
    required this.modeLabel,
    required this.formatDuration,
    required this.formatPace,
    required this.labels,
    this.onShowCharts,
  });

  @override
  Widget build(BuildContext context) {
    final targetDist = StatisticsActivityTile._parseInt(activity['targetDistance']);
    final dist = StatisticsActivityTile._parseInt(
      activity['netDistance'] ?? activity['distanceMeters'] ?? activity['distance'],
    );
    final durSec = StatisticsActivityTile._parseDouble(
      activity['elapsedTime'] ?? activity['durationSeconds'] ?? activity['duration'],
    ).round();
    final avgPower = StatisticsActivityTile._parseInt(activity['avgPower'] ?? activity['avgPowerWatts']);
    final rawPace = StatisticsActivityTile._parseDouble(activity['avgPace'] ?? activity['avgPaceSec']);
    final avgPace = rawPace > 0
        ? rawPace
        : (dist > 0 && durSec > 0 ? (durSec * 500.0) / dist : 0.0);
    final avgSpeed = StatisticsActivityTile._parseDouble(activity['avgSpeedKmh']);
    final avgSpm = StatisticsActivityTile._parseInt(activity['avgStrokeRate'] ?? activity['strokeRate']);
    final totalStrokes = StatisticsActivityTile._parseInt(activity['totalStrokes']);
    final avgHr = StatisticsActivityTile._parseInt(activity['avgHeartRate'] ?? activity['heartRate']);
    final maxHr = StatisticsActivityTile._parseInt(activity['maxHeartRate']);
    final workKj = StatisticsActivityTile._parseDouble(activity['totalWorkKj']);
    final calories = StatisticsActivityTile._parseInt(activity['totalEnergy']);
    final rank = StatisticsActivityTile._parseInt(
      activity['finalRank'] ?? activity['rank'] ?? activity['position'],
    );
    final isDnf = StatisticsSummaryMetrics.isDnfStatus(activity['status']);
    final isSimulated =
        activity['isSimulated'] == true || activity['is_simulated'] == true;
    final pointsEarned = (isSimulated || isDnf)
        ? 0
        : StatisticsActivityTile._parseInt(
            activity['pointsEarned'] ?? activity['points'],
          );
    final pointsBreakdown = (activity['pointsBreakdown'] ?? '').toString().trim();
    final pointsValue = isSimulated
        ? '0 pt (TEST)'
        : (pointsEarned > 0 ? '+$pointsEarned pts' : (isDnf ? '0 pt' : '—'));
    final watchModel = (activity['watchModel'] ?? '').toString().trim();
    final rowerModel = (activity['rowerModel'] ?? '').toString().trim();
    final rawDate = (activity['date'] ?? activity['createdAt'])?.toString() ?? '';
    final dateDisplay = rawDate.length >= 16
        ? '${rawDate.substring(0, 10)} ${rawDate.substring(11, 16)}'
        : (rawDate.length >= 10 ? rawDate.substring(0, 10) : rawDate);

    final rawTitle = (activity['raceName'] ?? activity['title'])?.toString().trim() ?? '';
    final title = rawTitle.isNotEmpty
        ? rawTitle
        : (targetDist > 0 ? '$fallbackTitle • ${targetDist}m' : fallbackTitle);

    final rankColor = isDnf
        ? Colors.redAccent
        : rank == 1
            ? Colors.amberAccent
            : rank == 2
                ? const Color(0xFFC0C0C0)
                : rank == 3
                    ? const Color(0xFFCD7F32)
                    : AppColors.cyan;

    final hrText = avgHr > 0
        ? (maxHr > avgHr ? '$avgHr / $maxHr bpm' : '$avgHr bpm')
        : '—';

    final pills = <MapEntry<String, String>>[
      MapEntry(
        labels['distance'] ?? 'Distance',
        dist > 0
            ? (targetDist > 0 && dist != targetDist ? '${dist}m / ${targetDist}m' : '${dist}m')
            : '—',
      ),
      MapEntry(labels['duration'] ?? 'Duration', durSec > 0 ? formatDuration(durSec) : '—'),
      MapEntry(labels['pace'] ?? 'Pace /500m', avgPace > 0 ? formatPace(avgPace) : '—'),
      MapEntry(labels['speed'] ?? 'Avg speed', avgSpeed > 0 ? '${avgSpeed.toStringAsFixed(1)} km/h' : '—'),
      MapEntry(labels['power'] ?? 'Power', avgPower > 0 ? '$avgPower W' : '—'),
      MapEntry(labels['spm'] ?? 'Stroke rate', avgSpm > 0 ? '$avgSpm SPM' : '—'),
      MapEntry(labels['strokes'] ?? 'Strokes', totalStrokes > 0 ? '$totalStrokes' : '—'),
      MapEntry(labels['hr'] ?? 'HR avg / max', hrText),
      MapEntry(labels['work'] ?? 'Work', workKj > 0 ? '${workKj.toStringAsFixed(1)} kJ' : '—'),
      MapEntry(labels['calories'] ?? 'Calories', calories > 0 ? '$calories kcal' : '—'),
      MapEntry(labels['points'] ?? 'Points', pointsValue),
      MapEntry(
        labels['status'] ?? 'Status',
        isDnf ? (labels['dnf'] ?? 'DNF') : (labels['finished'] ?? 'Finished'),
      ),
    ];

    final deviceParts = <String>[
      if (watchModel.isNotEmpty) watchModel,
      if (rowerModel.isNotEmpty) rowerModel,
    ];

    final maxHeight = MediaQuery.sizeOf(context).height * 0.88;

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Container(
          decoration: const BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
            border: Border(top: BorderSide(color: Colors.white12)),
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 10),
                    decoration: BoxDecoration(
                      color: Colors.white24,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: rankColor.withOpacity(0.15),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: (!isDnf && rank <= 0)
                          ? const RowerRaceBrandIcon(size: 22)
                          : Text(
                              isDnf ? 'DNF' : '#$rank',
                              style: TextStyle(
                                color: rankColor,
                                fontWeight: FontWeight.w900,
                                fontSize: isDnf ? 11 : 14,
                              ),
                            ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 15),
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            [if (dateDisplay.isNotEmpty) dateDisplay, modeLabel].join(' • '),
                            style: const TextStyle(color: Colors.white54, fontSize: 11.5),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close, color: Colors.white54, size: 20),
                      visualDensity: VisualDensity.compact,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final cols = constraints.maxWidth >= 520 ? 3 : 2;
                    return GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: pills.length,
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: cols,
                        crossAxisSpacing: 8,
                        mainAxisSpacing: 8,
                        mainAxisExtent: 54,
                      ),
                      itemBuilder: (_, i) => _TargetPill(
                        label: pills[i].key,
                        value: pills[i].value,
                      ),
                    );
                  },
                ),
                if (pointsBreakdown.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      const Icon(Icons.emoji_events_outlined, color: Colors.amberAccent, size: 15),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          pointsBreakdown,
                          style: const TextStyle(color: Colors.amberAccent, fontSize: 11.5, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ],
                if (deviceParts.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      const Icon(Icons.sensors, color: Colors.white38, size: 15),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '${labels['device'] ?? 'Device'}: ${deviceParts.join(' • ')}',
                          style: const TextStyle(color: Colors.white54, fontSize: 11.5),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ],
                if (onShowCharts != null) ...[
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: onShowCharts,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.cyan,
                        side: const BorderSide(color: AppColors.cyan),
                      ),
                      icon: const Icon(Icons.show_chart, size: 18),
                      label: Text(
                        labels['charts'] ?? 'Charts',
                        style: const TextStyle(fontWeight: FontWeight.w900),
                      ),
                    ),
                  ),
                ],
                StravaActivityUploadRow(activity: activity),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _KpiCard extends StatelessWidget {
  final String label;
  final String value;
  final String? subtitle;
  final IconData icon;
  final Color color;

  const _KpiCard({
    required this.label,
    required this.value,
    this.subtitle,
    required this.icon,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: Colors.white10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Row(
            children: [
              Icon(icon, color: color, size: 14),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(color: Colors.white54, fontSize: 10.5, fontWeight: FontWeight.w600),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w900, height: 1.05),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          if (subtitle != null && subtitle!.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              subtitle!,
              style: TextStyle(color: color.withOpacity(0.85), fontSize: 9.5, fontWeight: FontWeight.w700),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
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
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withOpacity(0.35)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            value,
            style: TextStyle(color: color, fontSize: 15, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white60, fontSize: 10.5, fontWeight: FontWeight.w600),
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
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 12.5),
          ),
          const SizedBox(height: 6),
          _BarLine(
            label: AppStrings.get('acct_stats_you', lang),
            valueText: formatValue(userValue),
            ratio: (userValue / maxVal).clamp(0.0, 1.0),
            color: AppColors.cyan,
          ),
          const SizedBox(height: 4),
          _BarLine(
            label: AppStrings.get('acct_stats_league_avg', lang),
            valueText: formatValue(avgValue),
            ratio: (avgValue / maxVal).clamp(0.0, 1.0),
            color: Colors.white38,
          ),
          if (top10Value != null && top10Value! > 0) ...[
            const SizedBox(height: 4),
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
          child: Text(label, style: const TextStyle(color: Colors.white60, fontSize: 11)),
        ),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: ratio,
              minHeight: 7,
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
            style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 11.5),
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
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: iconColor.withOpacity(0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: iconColor, size: 18),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13.5),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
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
      padding: EdgeInsets.only(bottom: isLast ? 0 : 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(label, style: const TextStyle(color: Colors.white60, fontSize: 12)),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 12),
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
      padding: const EdgeInsets.only(bottom: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('• ', style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 13)),
          Expanded(
            child: Text(text, style: const TextStyle(color: Colors.white70, fontSize: 12, height: 1.3)),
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
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.04),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: Colors.white10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            label,
            style: const TextStyle(color: Colors.white54, fontSize: 10),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 13),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

/// Bandeau supérieur compact de l'onglet Coaching :
/// affiche la tendance récente, le score de forme (si backend présent)
/// et les 3 mini-KPIs (Victoires/Podiums, Régularité CV%, Fiabilité finish).
class StatisticsCoachingProfileBanner extends StatelessWidget {
  final String title;
  final CoachingTrend trend;
  final String trendLabel;
  final String? trendDeltaLabel;
  final int? readinessScore;
  final String? readinessSubtitle;
  final String conversionLabel;
  final String conversionValue;
  final String regularityLabel;
  final String regularityValue;
  final String finishLabel;
  final String finishValue;

  const StatisticsCoachingProfileBanner({
    super.key,
    required this.title,
    required this.trend,
    required this.trendLabel,
    this.trendDeltaLabel,
    this.readinessScore,
    this.readinessSubtitle,
    required this.conversionLabel,
    required this.conversionValue,
    required this.regularityLabel,
    required this.regularityValue,
    required this.finishLabel,
    required this.finishValue,
  });

  Color _trendColor() {
    switch (trend) {
      case CoachingTrend.improving:
        return Colors.greenAccent;
      case CoachingTrend.steady:
        return AppColors.cyan;
      case CoachingTrend.declining:
        return Colors.amberAccent;
      case CoachingTrend.insufficient:
        return Colors.white60;
    }
  }

  @override
  Widget build(BuildContext context) {
    final tColor = _trendColor();
    final rScore = readinessScore;
    final rColor = rScore == null
        ? AppColors.cyan
        : (rScore >= 75
            ? Colors.greenAccent
            : (rScore >= 50 ? Colors.amberAccent : Colors.redAccent));

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: tColor.withOpacity(0.32)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (rScore != null) ...[
                Container(
                  width: 44,
                  height: 44,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: rColor.withOpacity(0.15),
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(color: rColor.withOpacity(0.5)),
                  ),
                  child: Text(
                    '$rScore',
                    style: TextStyle(color: rColor, fontSize: 18, fontWeight: FontWeight.w900),
                  ),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            title,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w800,
                              fontSize: 13.5,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: tColor.withOpacity(0.16),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: tColor.withOpacity(0.45)),
                          ),
                          child: Text(
                            trendLabel,
                            style: TextStyle(
                              color: tColor,
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (trendDeltaLabel != null || readinessSubtitle != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        [
                          if (trendDeltaLabel != null) trendDeltaLabel!,
                          if (readinessSubtitle != null) readinessSubtitle!,
                        ].join(' • '),
                        style: const TextStyle(color: Colors.white54, fontSize: 11),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(child: _TargetPill(label: conversionLabel, value: conversionValue)),
              const SizedBox(width: 8),
              Expanded(child: _TargetPill(label: regularityLabel, value: regularityValue)),
              const SizedBox(width: 8),
              Expanded(child: _TargetPill(label: finishLabel, value: finishValue)),
            ],
          ),
        ],
      ),
    );
  }
}

/// Carte compacte listant les records personnels et moyennes par distance courue.
class StatisticsDistanceRecordsCard extends StatelessWidget {
  final String title;
  final List<DistanceRecord> records;
  final String Function(num? paceSec) formatPace;
  final String Function(num? seconds) formatDuration;
  final String distColLabel;
  final String racesColLabel;
  final String bestColLabel;
  final String avgColLabel;
  final String gapColLabel;
  final String timeColLabel;

  const StatisticsDistanceRecordsCard({
    super.key,
    required this.title,
    required this.records,
    required this.formatPace,
    required this.formatDuration,
    required this.distColLabel,
    required this.racesColLabel,
    required this.bestColLabel,
    required this.avgColLabel,
    required this.gapColLabel,
    required this.timeColLabel,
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
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.straighten, color: Colors.amberAccent, size: 17),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                    fontSize: 13,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              headingRowHeight: 28,
              dataRowMinHeight: 30,
              dataRowMaxHeight: 34,
              columnSpacing: 14,
              horizontalMargin: 4,
              columns: [
                DataColumn(label: Text(distColLabel, style: const TextStyle(color: Colors.white54, fontSize: 10.5, fontWeight: FontWeight.w700))),
                DataColumn(label: Text(racesColLabel, style: const TextStyle(color: Colors.white54, fontSize: 10.5, fontWeight: FontWeight.w700))),
                DataColumn(label: Text(bestColLabel, style: const TextStyle(color: Colors.white54, fontSize: 10.5, fontWeight: FontWeight.w700))),
                DataColumn(label: Text(avgColLabel, style: const TextStyle(color: Colors.white54, fontSize: 10.5, fontWeight: FontWeight.w700))),
                DataColumn(label: Text(gapColLabel, style: const TextStyle(color: Colors.white54, fontSize: 10.5, fontWeight: FontWeight.w700))),
                DataColumn(label: Text(timeColLabel, style: const TextStyle(color: Colors.white54, fontSize: 10.5, fontWeight: FontWeight.w700))),
              ],
              rows: [
                for (final rec in records)
                  DataRow(
                    cells: [
                      DataCell(Text('${rec.distanceM} m', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 11.5))),
                      DataCell(Text('${rec.count}', style: const TextStyle(color: Colors.white70, fontSize: 11.5))),
                      DataCell(Text(formatPace(rec.bestPaceSec), style: const TextStyle(color: Colors.amberAccent, fontWeight: FontWeight.w800, fontSize: 11.5))),
                      DataCell(Text(formatPace(rec.avgPaceSec), style: const TextStyle(color: Colors.white70, fontSize: 11.5))),
                      DataCell(Text(rec.gapToBestSec > 0 ? '+${rec.gapToBestSec}s' : 'PB', style: TextStyle(color: rec.gapToBestSec > 0 ? Colors.white60 : Colors.greenAccent, fontWeight: FontWeight.w700, fontSize: 11))),
                      DataCell(Text(rec.bestTimeSec > 0 ? formatDuration(rec.bestTimeSec) : '—', style: const TextStyle(color: Colors.white70, fontSize: 11.5))),
                    ],
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

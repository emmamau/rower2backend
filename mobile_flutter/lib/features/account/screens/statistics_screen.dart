import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/i18n_service.dart';
import '../../../core/network/api_client.dart';
import '../../../core/theme/app_theme.dart';
import '../../auth/controllers/auth_controller.dart';

class StatisticsScreen extends ConsumerStatefulWidget {
  const StatisticsScreen({super.key});

  @override
  ConsumerState<StatisticsScreen> createState() => _StatisticsScreenState();
}

class _StatisticsScreenState extends ConsumerState<StatisticsScreen> {
  bool _loading = true;
  String? _error;
  Map<String, dynamic>? _statsData;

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
      final res = await ref.read(apiClientProvider).getUserStatistics(user.id);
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

  @override
  Widget build(BuildContext context) {
    final isFr = ref.watch(i18nProvider) == 'fr';

    return Scaffold(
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
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: AppColors.cyan))
          : _error != null
              ? Center(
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
                )
              : _buildBody(isFr),
    );
  }

  Widget _buildBody(bool isFr) {
    final data = _statsData ?? {};
    final isSubscriber = data['isSubscriber'] == true;
    final olderLocked = (data['olderRacesLocked'] is num) ? (data['olderRacesLocked'] as num).toInt() : 0;
    final historyDaysLimit = data['historyDaysLimit'];
    final summary = data['summary'] is Map ? Map<String, dynamic>.from(data['summary'] as Map) : <String, dynamic>{};
    final activities = data['activities'] is List ? List<dynamic>.from(data['activities'] as List) : <dynamic>[];
    final coaching = data['coaching'] is Map ? Map<String, dynamic>.from(data['coaching'] as Map) : null;
    final categoryComparison =
        data['categoryComparison'] is Map ? Map<String, dynamic>.from(data['categoryComparison'] as Map) : null;

    final totalDistKm = ((summary['totalDistanceMeters'] is num ? (summary['totalDistanceMeters'] as num).toDouble() : 0.0) / 1000.0);

    return RefreshIndicator(
      onRefresh: _fetchStats,
      color: AppColors.cyan,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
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

          if (categoryComparison != null) ...[
            const SizedBox(height: 20),
            _buildCategoryComparisonCard(categoryComparison, isFr),
          ],

          if (coaching != null) ...[
            const SizedBox(height: 16),
            _buildCoachingCard(coaching, isFr),
          ],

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

  Widget _buildCategoryComparisonCard(Map<String, dynamic> comp, bool isFr) {
    final categoryLabel = comp['categoryLabel']?.toString() ?? comp['label']?.toString() ?? '';
    final percentile = comp['percentile'];
    final summaryText = comp['summary']?.toString() ?? comp['message']?.toString() ?? '';

    return Container(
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
              const Icon(Icons.groups, color: Colors.lightBlueAccent, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isFr ? 'Comparaison catégorie' : 'Category comparison',
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 14),
                ),
              ),
              if (percentile != null)
                Text(
                  'Top $percentile%',
                  style: const TextStyle(color: Colors.lightBlueAccent, fontWeight: FontWeight.w900),
                ),
            ],
          ),
          if (categoryLabel.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(categoryLabel, style: const TextStyle(color: Colors.white70, fontSize: 12)),
          ],
          if (summaryText.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(summaryText, style: const TextStyle(color: Colors.white54, fontSize: 12)),
          ],
        ],
      ),
    );
  }

  Widget _buildCoachingCard(Map<String, dynamic> coaching, bool isFr) {
    final headline = coaching['headline']?.toString() ?? coaching['summary']?.toString() ?? '';
    final tips = coaching['tips'] is List
        ? (coaching['tips'] as List).map((e) => e.toString()).toList()
        : coaching['recommendations'] is List
            ? (coaching['recommendations'] as List).map((e) => e.toString()).toList()
            : <String>[];

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.greenAccent.withOpacity(0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.psychology, color: Colors.greenAccent, size: 20),
              const SizedBox(width: 8),
              Text(
                isFr ? 'Analyse & Coaching' : 'Analysis & Coaching',
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 14),
              ),
            ],
          ),
          if (headline.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(headline, style: const TextStyle(color: Colors.white70, fontSize: 13)),
          ],
          for (final tip in tips.take(3)) ...[
            const SizedBox(height: 6),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('• ', style: TextStyle(color: Colors.greenAccent, fontWeight: FontWeight.bold)),
                Expanded(child: Text(tip, style: const TextStyle(color: Colors.white54, fontSize: 12))),
              ],
            ),
          ],
        ],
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

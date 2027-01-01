import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/localization/i18n_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../account/screens/subscription_screen.dart';
import '../../auth/controllers/auth_controller.dart';
import '../models/regatta_preferences.dart';
import '../models/stroke_power_tracker.dart';
import '../services/race_charts_archive.dart';
import 'power_chart_3d_overlay.dart';

const Map<RegattaMetricKey, String> _metricLabelKeys = {
  RegattaMetricKey.power: 'race_charts_metric_power',
  RegattaMetricKey.pace: 'race_charts_metric_pace',
  RegattaMetricKey.spm: 'race_charts_metric_spm',
  RegattaMetricKey.heartRate: 'race_charts_metric_hr',
};

/// Graphiques d'une course en plein écran, avec proposition d'abonnement
/// pour les conserver.
class RaceChartsScreen extends ConsumerStatefulWidget {
  final SavedRaceCharts race;

  const RaceChartsScreen({super.key, required this.race});

  @override
  ConsumerState<RaceChartsScreen> createState() => _RaceChartsScreenState();
}

class _RaceChartsScreenState extends ConsumerState<RaceChartsScreen> {
  bool _persisted = false;

  void _openSubscription() {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const SubscriptionScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);
    final user = ref.watch(authControllerProvider).valueOrNull;
    final canKeep = canKeepRaceCharts(user);

    // Le joueur vient peut-être de s'abonner depuis cet écran
    if (canKeep && !_persisted) {
      _persisted = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          ref.read(raceChartsArchiveProvider).save(user, widget.race);
        }
      });
    }

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        title: Text(i18n.t('race_charts_title')),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            if (canKeep)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  i18n.t('race_charts_saved'),
                  style: const TextStyle(color: AppColors.green),
                ),
              )
            else
              _SubscribeCard(
                message: i18n.t('race_charts_subscribe_text'),
                buttonLabel: i18n.t('race_charts_subscribe_btn'),
                onPressed: _openSubscription,
              ),
            for (final entry in _metricLabelKeys.entries)
              _buildChart(entry.key, i18n.t(entry.value), i18n),
          ],
        ),
      ),
    );
  }

  Widget _buildChart(
    RegattaMetricKey metric,
    String label,
    I18nNotifier i18n,
  ) {
    final List<StrokePowerSample> samples = widget.race.samples;
    final values = [
      for (final s in samples)
        if (s.valueForMetric(metric) != null) s.valueForMetric(metric)!,
    ];
    if (values.isEmpty) return const SizedBox.shrink();

    final avg = values.reduce((a, b) => a + b) / values.length;
    // Pour l'allure, la meilleure valeur est la plus petite
    final best = values.reduce(
      (a, b) => isChart3DMetricInverted(metric) == (a < b) ? a : b,
    );

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF141A28),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              color: chart3DMetricColor(metric),
              fontWeight: FontWeight.w900,
              fontSize: 15,
            ),
          ),
          Text(
            '${i18n.t('race_charts_avg')} ${formatChart3DMetricValue(metric, avg)}'
            '   ${i18n.t('race_charts_best')} ${formatChart3DMetricValue(metric, best)}',
            style: const TextStyle(color: Colors.white60, fontSize: 12),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 220,
            width: double.infinity,
            child: CustomPaint(
              painter: PowerChart3DPainter(
                samples: samples,
                activeMetrics: [metric],
                strokesWindow: samples.length,
                chartType: PowerChartType3D.area,
                windowAverages: {metric: avg},
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Liste des courses dont les graphiques ont été conservés.
class SavedRaceChartsScreen extends ConsumerWidget {
  const SavedRaceChartsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);
    final user = ref.watch(authControllerProvider).valueOrNull;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        title: Text(i18n.t('race_charts_saved_list')),
      ),
      body: !canKeepRaceCharts(user)
          ? Padding(
              padding: const EdgeInsets.all(12),
              child: _SubscribeCard(
                message: i18n.t('race_charts_subscribe_text'),
                buttonLabel: i18n.t('race_charts_subscribe_btn'),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const SubscriptionScreen()),
                ),
              ),
            )
          : FutureBuilder<List<SavedRaceCharts>>(
              future: ref.read(raceChartsArchiveProvider).load(user),
              builder: (context, snapshot) {
                final races = snapshot.data;
                if (races == null) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (races.isEmpty) {
                  return Center(
                    child: Text(
                      i18n.t('race_charts_empty'),
                      style: const TextStyle(color: Colors.white60),
                    ),
                  );
                }
                return ListView(
                  children: [
                    for (final race in races)
                      ListTile(
                        leading: const Icon(Icons.show_chart, color: AppColors.cyan),
                        title: Text(_formatDate(race.savedAtMs)),
                        subtitle: race.targetDistance > 0
                            ? Text('${race.targetDistance} m')
                            : null,
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => RaceChartsScreen(race: race),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
    );
  }

  static String _formatDate(int ms) {
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(d.day)}/${two(d.month)}/${d.year}  ${two(d.hour)}:${two(d.minute)}';
  }
}

class _SubscribeCard extends StatelessWidget {
  final String message;
  final String buttonLabel;
  final VoidCallback onPressed;

  const _SubscribeCard({
    required this.message,
    required this.buttonLabel,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF141A28),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.amberAccent.withOpacity(0.6)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(message, style: const TextStyle(color: Colors.white)),
          const SizedBox(height: 10),
          ElevatedButton(
            onPressed: onPressed,
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.amberAccent,
              foregroundColor: Colors.black,
            ),
            child: Text(buttonLabel),
          ),
        ],
      ),
    );
  }
}

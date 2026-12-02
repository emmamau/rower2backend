import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/i18n_service.dart';
import '../../../core/theme/app_theme.dart';
import '../models/offline_activity.dart';
import '../services/offline_history_service.dart';

Future<void> showOfflineHistorySheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => const OfflineHistorySheet(),
  );
}

class OfflineHistorySheet extends ConsumerWidget {
  const OfflineHistorySheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isFr = ref.watch(i18nProvider) == 'fr';
    final history = ref.watch(offlineHistoryProvider);

    return DraggableScrollableSheet(
      initialChildSize: 0.72,
      minChildSize: 0.45,
      maxChildSize: 0.92,
      expand: false,
      builder: (ctx, scrollController) {
        return Container(
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
            border: Border.all(color: AppColors.cyan.withOpacity(0.25)),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              children: [
                const SizedBox(height: 10),
                Container(
                  width: 42,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 12, 10),
                  child: Row(
                    children: [
                      const Icon(Icons.history, color: AppColors.yellow, size: 22),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          isFr ? 'Historique Hors-Ligne' : 'Offline History',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      if (history.isNotEmpty)
                        IconButton(
                          tooltip: isFr ? 'Tout effacer' : 'Clear all',
                          icon: const Icon(Icons.delete_sweep, color: Colors.white54),
                          onPressed: () async {
                            final confirm = await showDialog<bool>(
                              context: context,
                              builder: (dCtx) => AlertDialog(
                                backgroundColor: AppColors.surfaceLight,
                                title: Text(
                                  isFr ? 'Effacer l\'historique ?' : 'Clear history?',
                                  style: const TextStyle(color: Colors.white),
                                ),
                                content: Text(
                                  isFr
                                      ? 'Toutes les séances hors-ligne enregistrées seront supprimées.'
                                      : 'All saved offline workouts will be deleted.',
                                  style: const TextStyle(color: Colors.white70),
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () => Navigator.of(dCtx).pop(false),
                                    child: Text(isFr ? 'Annuler' : 'Cancel'),
                                  ),
                                  ElevatedButton(
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: AppColors.red,
                                      foregroundColor: Colors.white,
                                    ),
                                    onPressed: () => Navigator.of(dCtx).pop(true),
                                    child: Text(isFr ? 'Effacer' : 'Clear'),
                                  ),
                                ],
                              ),
                            );
                            if (confirm == true) {
                              ref.read(offlineHistoryProvider.notifier).clearAll();
                            }
                          },
                        ),
                      IconButton(
                        icon: const Icon(Icons.close, color: Colors.white60),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1, color: Colors.white10),
                Expanded(
                  child: history.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.rowing,
                                  size: 48,
                                  color: Colors.white.withOpacity(0.2),
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  isFr
                                      ? 'Aucune séance hors-ligne enregistrée.\nLancez une session et cliquez sur Arrêter pour la sauvegarder.'
                                      : 'No offline workouts saved yet.\nStart a session and stop it to save your stats.',
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: Colors.white54,
                                    fontSize: 13,
                                    height: 1.4,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                      : ListView.separated(
                          controller: scrollController,
                          padding: const EdgeInsets.all(16),
                          itemCount: history.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 10),
                          itemBuilder: (_, idx) {
                            final item = history[idx];
                            return _HistoryCard(
                              activity: item,
                              isFr: isFr,
                              onDelete: () => ref
                                  .read(offlineHistoryProvider.notifier)
                                  .deleteActivity(item.id),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _HistoryCard extends StatelessWidget {
  final OfflineActivity activity;
  final bool isFr;
  final VoidCallback onDelete;

  const _HistoryCard({
    required this.activity,
    required this.isFr,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surfaceLight.withOpacity(0.85),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.calendar_today, size: 14, color: AppColors.cyan),
              const SizedBox(width: 6),
              Text(
                '${activity.formattedDate} • ${activity.formattedTime}',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              InkWell(
                onTap: onDelete,
                borderRadius: BorderRadius.circular(8),
                child: const Padding(
                  padding: EdgeInsets.all(4),
                  child: Icon(Icons.delete_outline, size: 18, color: Colors.white38),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              _StatPill(
                label: isFr ? 'DURÉE' : 'DURATION',
                value: activity.formattedDuration,
                color: AppColors.cyan,
              ),
              const SizedBox(width: 8),
              _StatPill(
                label: isFr ? 'DISTANCE' : 'DISTANCE',
                value: activity.formattedKm,
                color: AppColors.yellow,
              ),
              const SizedBox(width: 8),
              _StatPill(
                label: isFr ? 'PUISS. MOY.' : 'AVG POWER',
                value: '${activity.avgPowerWatts} W',
                color: AppColors.green,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _StatPill extends StatelessWidget {
  final String label;
  final String value;
  final Color color;

  const _StatPill({
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
        decoration: BoxDecoration(
          color: AppColors.background.withOpacity(0.65),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: color.withOpacity(0.25)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: const TextStyle(
                color: Colors.white54,
                fontSize: 9,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.6,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              value,
              style: TextStyle(
                color: color,
                fontSize: 14,
                fontWeight: FontWeight.w900,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/i18n_service.dart';
import '../../../core/theme/app_theme.dart';
import '../models/cockpit_config.dart';

Future<void> showCockpitConfigSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (context) => const CockpitConfigSheet(),
  );
}

class CockpitConfigSheet extends ConsumerWidget {
  const CockpitConfigSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isFr = ref.watch(i18nProvider) == 'fr';
    final activeMetrics = ref.watch(cockpitConfigProvider);
    final notifier = ref.read(cockpitConfigProvider.notifier);
    final spmWindow = ref.watch(cockpitSpmWindowProvider);
    final spmWindowNotifier = ref.read(cockpitSpmWindowProvider.notifier);
    final inactiveMetrics = CockpitMetricType.values
        .where((m) => !activeMetrics.contains(m))
        .toList();
    final isMaxReached = activeMetrics.length >= maxCockpitMetrics;
    final isMinReached = activeMetrics.length <= minCockpitMetrics;

    return DraggableScrollableSheet(
      initialChildSize: 0.78,
      minChildSize: 0.45,
      maxChildSize: 0.92,
      expand: false,
      builder: (context, scrollController) {
        return Container(
          decoration: const BoxDecoration(
            color: AppColors.background,
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
            border: Border(
              top: BorderSide(color: AppColors.cardBorder, width: 1.5),
            ),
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
                    color: AppColors.textMuted.withOpacity(0.4),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
                  child: Row(
                    children: [
                      const Icon(Icons.tune, color: AppColors.cyan, size: 22),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              isFr ? 'Configuration du cockpit' : 'Cockpit Configuration',
                              style: const TextStyle(
                                color: AppColors.textPrimary,
                                fontSize: 17,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            Text(
                              isFr
                                  ? '${activeMetrics.length} / $maxCockpitMetrics cases actives'
                                  : '${activeMetrics.length} / $maxCockpitMetrics active tiles',
                              style: TextStyle(
                                color: isMaxReached ? AppColors.yellow : AppColors.textMuted,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () {
                          notifier.resetToDefault();
                          spmWindowNotifier.resetToDefault();
                        },
                        icon: const Icon(Icons.restart_alt, size: 18, color: AppColors.cyan),
                        label: Text(
                          isFr ? 'Défaut' : 'Reset',
                          style: const TextStyle(
                            color: AppColors.cyan,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close, color: AppColors.textMuted),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                ),
                const Divider(color: AppColors.cardBorder, height: 1),
                Expanded(
                  child: ListView(
                    controller: scrollController,
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                    children: [
                      _buildSpmAveragingSection(
                        isFr: isFr,
                        spmWindow: spmWindow,
                        onSelect: spmWindowNotifier.setWindow,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        isFr
                            ? 'CASES AFFICHÉES (GLISSER POUR RÉORGANISER)'
                            : 'ACTIVE TILES (DRAG TO REORDER)',
                        style: const TextStyle(
                          color: AppColors.textMuted,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.7,
                        ),
                      ),
                      const SizedBox(height: 8),
                      ReorderableListView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        buildDefaultDragHandles: false,
                        itemCount: activeMetrics.length,
                        onReorder: notifier.reorder,
                        proxyDecorator: (child, index, animation) {
                          return Material(
                            color: Colors.transparent,
                            elevation: 6,
                            child: child,
                          );
                        },
                        itemBuilder: (context, index) {
                          final metric = activeMetrics[index];
                          return Container(
                            key: ValueKey(metric),
                            margin: const EdgeInsets.only(bottom: 8),
                            decoration: BoxDecoration(
                              color: AppColors.surface,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: AppColors.cardBorder),
                            ),
                            child: ListTile(
                              dense: true,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                              leading: ReorderableDragStartListener(
                                index: index,
                                child: const Icon(
                                  Icons.drag_handle,
                                  color: AppColors.textMuted,
                                ),
                              ),
                              title: Row(
                                children: [
                                  Icon(metric.icon, size: 18, color: metric.accentColor),
                                  const SizedBox(width: 10),
                                  Flexible(
                                    child: Text(
                                      metric.label(isFr),
                                      style: const TextStyle(
                                        color: AppColors.textPrimary,
                                        fontWeight: FontWeight.w700,
                                        fontSize: 14,
                                      ),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                              subtitle: metric == CockpitMetricType.liveRanking
                                  ? Text(
                                      isFr
                                          ? 'Régate uniquement (remplacé par Cardio hors-ligne)'
                                          : 'Regatta only (replaced by HR offline)',
                                      style: const TextStyle(
                                        color: AppColors.textMuted,
                                        fontSize: 11,
                                      ),
                                    )
                                  : null,
                              trailing: IconButton(
                                icon: Icon(
                                  Icons.remove_circle_outline,
                                  color: isMinReached
                                      ? AppColors.textMuted.withOpacity(0.3)
                                      : AppColors.red,
                                ),
                                onPressed: isMinReached ? null : () => notifier.toggleMetric(metric),
                                tooltip: isFr ? 'Retirer' : 'Remove',
                              ),
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: 16),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            isFr ? 'MÉTRIQUES DISPONIBLES' : 'AVAILABLE METRICS',
                            style: const TextStyle(
                              color: AppColors.textMuted,
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.7,
                            ),
                          ),
                          if (isMaxReached)
                            Text(
                              isFr ? 'Max $maxCockpitMetrics atteint' : 'Max $maxCockpitMetrics reached',
                              style: const TextStyle(
                                color: AppColors.yellow,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      if (inactiveMetrics.isEmpty)
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: AppColors.surface.withOpacity(0.5),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: AppColors.cardBorder.withOpacity(0.5)),
                          ),
                          child: Text(
                            isFr
                                ? 'Toutes les métriques disponibles sont déjà affichées.'
                                : 'All available metrics are already displayed.',
                            style: const TextStyle(color: AppColors.textMuted, fontSize: 13),
                          ),
                        )
                      else
                        ...inactiveMetrics.map((metric) {
                          return Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            decoration: BoxDecoration(
                              color: AppColors.surface.withOpacity(0.6),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: AppColors.cardBorder.withOpacity(0.6)),
                            ),
                            child: ListTile(
                              dense: true,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                              leading: Icon(
                                metric.icon,
                                size: 20,
                                color: metric.accentColor.withOpacity(isMaxReached ? 0.4 : 1.0),
                              ),
                              title: Text(
                                metric.label(isFr),
                                style: TextStyle(
                                  color: isMaxReached
                                      ? AppColors.textMuted
                                      : AppColors.textPrimary,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 14,
                                ),
                              ),
                              subtitle: metric == CockpitMetricType.liveRanking
                                  ? Text(
                                      isFr ? 'Régate uniquement' : 'Regatta only',
                                      style: const TextStyle(
                                        color: AppColors.textMuted,
                                        fontSize: 11,
                                      ),
                                    )
                                  : null,
                              trailing: IconButton(
                                icon: Icon(
                                  Icons.add_circle_outline,
                                  color: isMaxReached
                                      ? AppColors.textMuted.withOpacity(0.3)
                                      : AppColors.cyan,
                                ),
                                onPressed: isMaxReached ? null : () => notifier.toggleMetric(metric),
                                tooltip: isFr ? 'Ajouter' : 'Add',
                              ),
                            ),
                          );
                        }),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildSpmAveragingSection({
    required bool isFr,
    required int spmWindow,
    required ValueChanged<int> onSelect,
  }) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.waves, size: 17, color: AppColors.yellow),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isFr
                      ? 'LISSAGE CADENCE (VUE HORS-LIGNE)'
                      : 'STROKE RATE SMOOTHING (OFFLINE VIEW)',
                  style: const TextStyle(
                    color: AppColors.textMuted,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.7,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            spmWindow == 1
                ? (isFr
                    ? 'Affichage instantané (dernier coup de rame)'
                    : 'Instant display (latest stroke)')
                : (isFr
                    ? 'Moyenne glissante sur les $spmWindow derniers coups de rame'
                    : 'Rolling average over the last $spmWindow strokes'),
            style: const TextStyle(
              color: AppColors.textPrimary,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: cockpitSpmWindowOptions.map((option) {
              final selected = option == spmWindow;
              final label = option == 1
                  ? (isFr ? '1 (Inst.)' : '1 (Inst.)')
                  : '$option ${isFr ? 'coups' : 'strk'}';
              return ChoiceChip(
                label: Text(
                  label,
                  style: TextStyle(
                    color: selected ? Colors.black : AppColors.textPrimary,
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                  ),
                ),
                selected: selected,
                selectedColor: AppColors.yellow,
                backgroundColor: AppColors.background,
                side: BorderSide(
                  color: selected ? AppColors.yellow : AppColors.cardBorder,
                ),
                onSelected: (_) => onSelect(option),
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
              );
            }).toList(),
          ),
        ],
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/i18n_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../auth/controllers/auth_controller.dart';
import '../../auth/widgets/kayak_customizer_modal.dart';
import '../models/regatta_preferences.dart';

class RegattaSettingsSheet extends ConsumerWidget {
  const RegattaSettingsSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(regattaPreferencesProvider);
    final notifier = ref.read(regattaPreferencesProvider.notifier);
    final isFr = ref.watch(i18nProvider) == 'fr';

    return Container(
      decoration: const BoxDecoration(
        color: Color(0xFF141A28),
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        border: Border(top: BorderSide(color: AppColors.cyan, width: 1.5)),
      ),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    isFr ? '⚙️ Paramètres Régate' : '⚙️ Regatta Settings',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  TextButton(
                    onPressed: notifier.resetDefaults,
                    child: Text(
                      isFr ? 'Réinitialiser' : 'Reset',
                      style: const TextStyle(color: AppColors.cyan, fontSize: 12),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                isFr
                    ? 'Métriques sous le plan d\'eau (3 par ligne, max 2 lignes en portrait) :'
                    : 'HUD metrics under the water view (3 per row, max 2 rows in portrait):',
                style: const TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  ChoiceChip(
                    selected: prefs.selectedMetrics.length <= 3,
                    label: Text(isFr ? '1 ligne (3 données)' : '1 row (3 metrics)'),
                    labelStyle: TextStyle(
                      color: prefs.selectedMetrics.length <= 3
                          ? const Color(0xFF060D1D)
                          : Colors.white70,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                    ),
                    selectedColor: AppColors.cyan,
                    backgroundColor: const Color(0xFF1E2638),
                    onSelected: (_) => notifier.setMetricCountPreset(3),
                  ),
                  ChoiceChip(
                    selected: prefs.selectedMetrics.length > 3,
                    label: Text(isFr ? '2 lignes (6 données)' : '2 rows (6 metrics)'),
                    labelStyle: TextStyle(
                      color: prefs.selectedMetrics.length > 3
                          ? const Color(0xFF060D1D)
                          : Colors.white70,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                    ),
                    selectedColor: AppColors.cyan,
                    backgroundColor: const Color(0xFF1E2638),
                    onSelected: (_) => notifier.setMetricCountPreset(6),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final opt in regattaMetricsCatalog)
                    FilterChip(
                      selected: prefs.selectedMetrics.contains(opt.key),
                      label: Text('${opt.icon} ${isFr ? opt.labelFr : opt.labelEn}'),
                      labelStyle: TextStyle(
                        color: prefs.selectedMetrics.contains(opt.key)
                            ? const Color(0xFF060D1D)
                            : Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                      selectedColor: AppColors.cyan,
                      backgroundColor: const Color(0xFF1E2638),
                      checkmarkColor: const Color(0xFF060D1D),
                      side: BorderSide(
                        color: prefs.selectedMetrics.contains(opt.key)
                            ? AppColors.cyan
                            : Colors.white24,
                      ),
                      onSelected: (_) => notifier.toggleMetric(opt.key),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                isFr ? 'Position du nom sur mon kayak :' : 'My kayak label position:',
                style: const TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                children: [
                  for (final pos in KayakNamePosition.values)
                    ChoiceChip(
                      selected: prefs.myNamePosition == pos,
                      label: Text(_posLabel(pos, isFr)),
                      labelStyle: TextStyle(
                        color: prefs.myNamePosition == pos ? const Color(0xFF060D1D) : Colors.white70,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                      selectedColor: AppColors.cyan,
                      backgroundColor: const Color(0xFF1E2638),
                      onSelected: (_) => notifier.setNamePositions(mine: pos),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                isFr ? 'Position du nom des concurrents :' : 'Opponents label position:',
                style: const TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                children: [
                  for (final pos in KayakNamePosition.values)
                    ChoiceChip(
                      selected: prefs.opponentNamePosition == pos,
                      label: Text(_posLabel(pos, isFr)),
                      labelStyle: TextStyle(
                        color: prefs.opponentNamePosition == pos ? const Color(0xFF060D1D) : Colors.white70,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                      selectedColor: AppColors.cyan,
                      backgroundColor: const Color(0xFF1E2638),
                      onSelected: (_) => notifier.setNamePositions(opponent: pos),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                isFr ? 'Lignes d\'eau affichées :' : 'Water lanes display:',
                style: const TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                children: [
                  ChoiceChip(
                    selected: !prefs.showAllLanes,
                    label: Text(isFr ? '🎯 Autour de moi (actifs)' : '🎯 Around me (active)'),
                    labelStyle: TextStyle(
                      color: !prefs.showAllLanes ? const Color(0xFF060D1D) : Colors.white70,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                    selectedColor: AppColors.cyan,
                    backgroundColor: const Color(0xFF1E2638),
                    onSelected: (_) => notifier.setShowAllLanes(false),
                  ),
                  ChoiceChip(
                    selected: prefs.showAllLanes,
                    label: Text(isFr ? '📋 Toutes les lignes' : '📋 All lanes'),
                    labelStyle: TextStyle(
                      color: prefs.showAllLanes ? const Color(0xFF060D1D) : Colors.white70,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                    selectedColor: AppColors.cyan,
                    backgroundColor: const Color(0xFF1E2638),
                    onSelected: (_) => notifier.setShowAllLanes(true),
                  ),
                ],
              ),
              if (ref.watch(authControllerProvider).valueOrNull != null) ...[
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Navigator.of(context).pop();
                      KayakCustomizerModal.show(context);
                    },
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.cyan,
                      side: const BorderSide(color: AppColors.cyan),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    icon: const Icon(Icons.kayaking, size: 18),
                    label: Text(
                      isFr ? '🎨 Personnaliser mon kayak' : '🎨 Customize my kayak',
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  String _posLabel(KayakNamePosition pos, bool isFr) {
    switch (pos) {
      case KayakNamePosition.auto:
        return 'Auto';
      case KayakNamePosition.above:
        return isFr ? 'Dessus' : 'Above';
      case KayakNamePosition.below:
        return isFr ? 'Dessous' : 'Below';
      case KayakNamePosition.front:
        return isFr ? 'Devant' : 'Front';
      case KayakNamePosition.back:
        return isFr ? 'Derrière' : 'Back';
      case KayakNamePosition.none:
        return isFr ? 'Masqué' : 'Hidden';
    }
  }
}

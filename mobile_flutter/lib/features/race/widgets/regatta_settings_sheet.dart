import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/i18n_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/orientation_helper.dart';
import '../../auth/controllers/auth_controller.dart';
import '../../auth/widgets/kayak_customizer_modal.dart';
import '../models/regatta_preferences.dart';

class RegattaSettingsSheet extends ConsumerWidget {
  const RegattaSettingsSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(regattaPreferencesProvider);
    final notifier = ref.read(regattaPreferencesProvider.notifier);
    final authUser = ref.watch(authControllerProvider).valueOrNull;
    final canAccess3D = authUser?.canAccess3DView ?? true;
    ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);

    return FlexibleOrientationWrapper(
      child: Container(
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
                    i18n.t('race_settings_title'),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  TextButton(
                    onPressed: notifier.resetDefaults,
                    child: Text(
                      i18n.t('race_settings_reset'),
                      style: const TextStyle(color: AppColors.cyan, fontSize: 12),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                i18n.t('race_settings_hud_metrics_desc'),
                style: const TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  ChoiceChip(
                    selected: prefs.selectedMetrics.length <= 3,
                    label: Text(i18n.t('race_settings_1_row')),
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
                    label: Text(i18n.t('race_settings_2_rows')),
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
                      label: Text('${opt.icon} ${_metricCatalogLabel(opt, i18n)}'),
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
                i18n.t('race_settings_my_kayak_label_pos'),
                style: const TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                children: [
                  for (final pos in KayakNamePosition.values)
                    ChoiceChip(
                      selected: prefs.myNamePosition == pos,
                      label: Text(_posLabel(pos, i18n)),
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
                i18n.t('race_settings_opponents_label_pos'),
                style: const TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                children: [
                  for (final pos in KayakNamePosition.values)
                    ChoiceChip(
                      selected: prefs.opponentNamePosition == pos,
                      label: Text(_posLabel(pos, i18n)),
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
                i18n.t('race_settings_water_lanes_display'),
                style: const TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                children: [
                  ChoiceChip(
                    selected: !prefs.showAllLanes,
                    label: Text(i18n.t('race_settings_around_me')),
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
                    label: Text(i18n.t('race_settings_all_lanes')),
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
              if (canAccess3D) ...[
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1A2235),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: prefs.enable3DView ? AppColors.cyan.withOpacity(0.7) : Colors.white12,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Text('🎮', style: TextStyle(fontSize: 16)),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  i18n.t('race_settings_3d_view_title'),
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                                Text(
                                  i18n.t('race_settings_3d_view_desc'),
                                  style: const TextStyle(color: Colors.white54, fontSize: 10.5),
                                ),
                              ],
                            ),
                          ),
                          Switch.adaptive(
                            value: prefs.enable3DView,
                            activeColor: AppColors.cyan,
                            onChanged: notifier.setEnable3DView,
                          ),
                        ],
                      ),
                      if (prefs.enable3DView) ...[
                        const SizedBox(height: 10),
                        Text(
                          i18n.t('race_settings_3d_scenery'),
                          style: const TextStyle(color: Colors.white70, fontSize: 11.5, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final scenery in Regatta3DScenery.values)
                              ChoiceChip(
                                selected: prefs.scenery3D == scenery,
                                label: Text(_sceneryLabel(scenery, i18n)),
                                labelStyle: TextStyle(
                                  color: prefs.scenery3D == scenery ? const Color(0xFF060D1D) : Colors.white70,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                ),
                                selectedColor: AppColors.cyan,
                                backgroundColor: const Color(0xFF141A28),
                                onSelected: (_) => notifier.setScenery3D(scenery),
                              ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Text(
                          i18n.t('race_settings_3d_camera'),
                          style: const TextStyle(color: Colors.white70, fontSize: 11.5, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          children: [
                            for (final cam in Regatta3DCameraMode.values)
                              ChoiceChip(
                                selected: prefs.cameraMode3D == cam,
                                label: Text(_camLabel(cam, i18n)),
                                labelStyle: TextStyle(
                                  color: prefs.cameraMode3D == cam ? const Color(0xFF060D1D) : Colors.white70,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                ),
                                selectedColor: AppColors.cyan,
                                backgroundColor: const Color(0xFF141A28),
                                onSelected: (_) => notifier.setCameraMode3D(cam),
                              ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Text(
                          i18n.t('race_settings_3d_lighting'),
                          style: const TextStyle(color: Colors.white70, fontSize: 11.5, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final light in Regatta3DLighting.values)
                              ChoiceChip(
                                selected: prefs.lighting3D == light,
                                label: Text(_lightingLabel(light, i18n)),
                                labelStyle: TextStyle(
                                  color: prefs.lighting3D == light ? const Color(0xFF060D1D) : Colors.white70,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                ),
                                selectedColor: AppColors.cyan,
                                backgroundColor: const Color(0xFF141A28),
                                onSelected: (_) => notifier.setLighting3D(light),
                              ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Text(
                          i18n.t('race_settings_3d_quality'),
                          style: const TextStyle(color: Colors.white70, fontSize: 11.5, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          children: [
                            for (final q in Regatta3DQuality.values)
                              ChoiceChip(
                                selected: prefs.quality3D == q,
                                label: Text(_qualityLabel(q, i18n)),
                                labelStyle: TextStyle(
                                  color: prefs.quality3D == q ? const Color(0xFF060D1D) : Colors.white70,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                ),
                                selectedColor: AppColors.cyan,
                                backgroundColor: const Color(0xFF141A28),
                                onSelected: (_) => notifier.setQuality3D(q),
                              ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            const Text('📡', style: TextStyle(fontSize: 15)),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    i18n.t('race_settings_3d_radar'),
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  Text(
                                    i18n.t('race_settings_3d_radar_desc'),
                                    style: const TextStyle(
                                      color: Colors.white54,
                                      fontSize: 10,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Switch.adaptive(
                              value: prefs.showRadar3D,
                              activeColor: AppColors.cyan,
                              onChanged: notifier.setShowRadar3D,
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ],
              if (authUser != null) ...[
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
                      i18n.t('race_settings_customize_kayak'),
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    ),
    );
  }

  String _metricCatalogLabel(RegattaMetricOption opt, I18nNotifier i18n) {
    return i18n.t('race_settings_metric_${opt.key.name}');
  }

  String _posLabel(KayakNamePosition pos, I18nNotifier i18n) {
    switch (pos) {
      case KayakNamePosition.auto:
        return i18n.t('race_settings_auto');
      case KayakNamePosition.above:
        return i18n.t('race_settings_pos_above');
      case KayakNamePosition.below:
        return i18n.t('race_settings_pos_below');
      case KayakNamePosition.front:
        return i18n.t('race_settings_pos_front');
      case KayakNamePosition.back:
        return i18n.t('race_settings_pos_back');
      case KayakNamePosition.none:
        return i18n.t('race_settings_pos_hidden');
    }
  }

  String _camLabel(Regatta3DCameraMode cam, I18nNotifier i18n) {
    switch (cam) {
      case Regatta3DCameraMode.chase:
        return i18n.t('race_settings_cam_chase');
      case Regatta3DCameraMode.firstPerson:
        return i18n.t('race_settings_cam_first_person');
      case Regatta3DCameraMode.broadcast:
        return i18n.t('race_settings_cam_broadcast');
    }
  }

  String _sceneryLabel(Regatta3DScenery scenery, I18nNotifier i18n) {
    switch (scenery) {
      case Regatta3DScenery.nature:
        return i18n.t('race_settings_scenery_nature');
      case Regatta3DScenery.paris:
        return i18n.t('race_settings_scenery_paris');
      case Regatta3DScenery.newYork:
        return i18n.t('race_settings_scenery_new_york');
      case Regatta3DScenery.venice:
        return i18n.t('race_settings_scenery_venice');
      case Regatta3DScenery.cairo:
        return i18n.t('race_settings_scenery_cairo');
      case Regatta3DScenery.london:
        return i18n.t('race_settings_scenery_london');
      case Regatta3DScenery.istanbul:
        return i18n.t('race_settings_scenery_istanbul');
      case Regatta3DScenery.budapest:
        return i18n.t('race_settings_scenery_budapest');
      case Regatta3DScenery.phnomPenh:
        return i18n.t('race_settings_scenery_phnom_penh');
      case Regatta3DScenery.delft:
        return i18n.t('race_settings_scenery_delft');
    }
  }

  String _lightingLabel(Regatta3DLighting light, I18nNotifier i18n) {
    switch (light) {
      case Regatta3DLighting.auto:
        return i18n.t('race_settings_light_auto');
      case Regatta3DLighting.morning:
        return i18n.t('race_settings_light_morning');
      case Regatta3DLighting.day:
        return i18n.t('race_settings_light_day');
      case Regatta3DLighting.sunset:
        return i18n.t('race_settings_light_sunset');
      case Regatta3DLighting.night:
        return i18n.t('race_settings_light_night');
    }
  }

  String _qualityLabel(Regatta3DQuality q, I18nNotifier i18n) {
    switch (q) {
      case Regatta3DQuality.eco:
        return i18n.t('race_settings_quality_eco');
      case Regatta3DQuality.balanced:
        return i18n.t('race_settings_quality_balanced');
      case Regatta3DQuality.ultra:
        return i18n.t('race_settings_quality_ultra');
    }
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/i18n_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/orientation_helper.dart';
import '../../auth/controllers/auth_controller.dart';
import '../../auth/widgets/kayak_customizer_modal.dart';
import '../models/regatta_preferences.dart';

class RegattaSettingsSheet extends ConsumerStatefulWidget {
  const RegattaSettingsSheet({super.key});

  @override
  ConsumerState<RegattaSettingsSheet> createState() =>
      _RegattaSettingsSheetState();
}

class _RegattaSettingsSheetState extends ConsumerState<RegattaSettingsSheet> {
  late bool _configuring3DHud;
  int _selected3DLeftSlot = 0;

  @override
  void initState() {
    super.initState();
    _configuring3DHud = ref.read(regattaPreferencesProvider).enable3DView;
  }

  @override
  Widget build(BuildContext context) {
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
              if (canAccess3D) ...[
                const SizedBox(height: 8),
                _buildHudModeSelector(i18n),
              ],
              const SizedBox(height: 10),
              if (!canAccess3D || !_configuring3DHud)
                _buildHud2DSection(prefs, notifier, i18n)
              else
                _buildHud3DSection(prefs, notifier, i18n),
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
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            const Text('✨', style: TextStyle(fontSize: 15)),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    i18n.t('race_settings_3d_highlight_lane'),
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  Text(
                                    i18n.t('race_settings_3d_highlight_lane_desc'),
                                    style: const TextStyle(
                                      color: Colors.white54,
                                      fontSize: 10,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Switch.adaptive(
                              key: const Key('settings_3d_highlight_lane_switch'),
                              value: prefs.highlightMyLane3D,
                              activeColor: prefs.myLaneHighlightColor3D,
                              onChanged: notifier.setHighlightMyLane3D,
                            ),
                          ],
                        ),
                        if (prefs.highlightMyLane3D) ...[
                          const SizedBox(height: 8),
                          Text(
                            i18n.t('race_settings_3d_highlight_lane_color'),
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 10,
                            runSpacing: 8,
                            children: [
                              for (final swatch in myLaneHighlightColors3D)
                                GestureDetector(
                                  key: Key(
                                    'settings_3d_highlight_lane_color_${KayakCustomization.colorToHex(swatch)}',
                                  ),
                                  onTap: () => notifier.setMyLaneHighlightColor3D(swatch),
                                  child: Container(
                                    width: 30,
                                    height: 30,
                                    decoration: BoxDecoration(
                                      color: swatch,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: prefs.myLaneHighlightColor3D.value == swatch.value
                                            ? Colors.white
                                            : Colors.white24,
                                        width: prefs.myLaneHighlightColor3D.value == swatch.value
                                            ? 2.6
                                            : 1.2,
                                      ),
                                      boxShadow: prefs.myLaneHighlightColor3D.value == swatch.value
                                          ? [
                                              BoxShadow(
                                                color: swatch.withOpacity(0.65),
                                                blurRadius: 8,
                                                spreadRadius: 1,
                                              ),
                                            ]
                                          : null,
                                    ),
                                    child: prefs.myLaneHighlightColor3D.value == swatch.value
                                        ? const Icon(
                                            Icons.check,
                                            size: 16,
                                            color: Color(0xFF060D1D),
                                          )
                                        : null,
                                  ),
                                ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            const Text('🎙️', style: TextStyle(fontSize: 15)),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    i18n.t('race_settings_3d_speaker'),
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  Text(
                                    i18n.t('race_settings_3d_speaker_desc'),
                                    style: const TextStyle(
                                      color: Colors.white54,
                                      fontSize: 10,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Switch.adaptive(
                              key: const Key('settings_3d_speaker_switch'),
                              value: prefs.enableSpeaker3D,
                              activeColor: AppColors.cyan,
                              onChanged: notifier.setEnableSpeaker3D,
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            const Text('🌍', style: TextStyle(fontSize: 15)),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    i18n.t('race_settings_3d_lb_meta'),
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  Text(
                                    i18n.t('race_settings_3d_lb_meta_desc'),
                                    style: const TextStyle(
                                      color: Colors.white54,
                                      fontSize: 10,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Switch.adaptive(
                              key: const Key('settings_3d_lb_meta_switch'),
                              value: prefs.showLeaderboardPlayerMeta3D,
                              activeColor: AppColors.cyan,
                              onChanged: notifier.setShowLeaderboardPlayerMeta3D,
                            ),
                          ],
                        ),
                      ],
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    i18n.t('net_indicator_toggle_label'),
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  Text(
                                    i18n.t('net_indicator_toggle_desc'),
                                    style: const TextStyle(
                                      color: Colors.white54,
                                      fontSize: 10,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Switch.adaptive(
                              value: prefs.showNetworkIndicator,
                              activeColor: AppColors.cyan,
                              onChanged: notifier.setShowNetworkIndicator,
                            ),
                          ],
                        ),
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

  Widget _buildHudModeSelector(I18nNotifier i18n) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: const Color(0xFF0D1320),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white12),
      ),
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              key: const Key('settings_tab_hud_2d'),
              onTap: () => setState(() => _configuring3DHud = false),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 8),
                decoration: BoxDecoration(
                  color: !_configuring3DHud ? AppColors.cyan : Colors.transparent,
                  borderRadius: BorderRadius.circular(9),
                ),
                alignment: Alignment.center,
                child: Text(
                  i18n.t('race_settings_hud_tab_2d'),
                  style: TextStyle(
                    color: !_configuring3DHud
                        ? const Color(0xFF060D1D)
                        : Colors.white70,
                    fontSize: 12,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: GestureDetector(
              key: const Key('settings_tab_hud_3d'),
              onTap: () => setState(() => _configuring3DHud = true),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 8),
                decoration: BoxDecoration(
                  color: _configuring3DHud ? AppColors.cyan : Colors.transparent,
                  borderRadius: BorderRadius.circular(9),
                ),
                alignment: Alignment.center,
                child: Text(
                  i18n.t('race_settings_hud_tab_3d'),
                  style: TextStyle(
                    color: _configuring3DHud
                        ? const Color(0xFF060D1D)
                        : Colors.white70,
                    fontSize: 12,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHud2DSection(
    RegattaPreferences prefs,
    RegattaPreferencesNotifier notifier,
    I18nNotifier i18n,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          i18n.t('race_settings_hud_metrics_desc'),
          style: const TextStyle(
            color: Colors.white70,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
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
      ],
    );
  }

  Widget _buildHud3DSection(
    RegattaPreferences prefs,
    RegattaPreferencesNotifier notifier,
    I18nNotifier i18n,
  ) {
    final leftMetrics =
        RegattaPreferences.normalizeHud3DLeftMetrics(prefs.hud3DLeftMetrics);
    final rightMetrics = RegattaPreferences.normalizeHud3DRightMetrics(
      prefs.hud3DRightMetrics,
      exclude: leftMetrics,
    );
    final activeSlotKey = leftMetrics[_selected3DLeftSlot];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          i18n.t('race_settings_hud_3d_left_desc'),
          style: const TextStyle(
            color: Colors.white70,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            for (int i = 0; i < 3; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              Expanded(
                child: _buildLeftSlotButton(
                  index: i,
                  metricKey: leftMetrics[i],
                  isSelected: _selected3DLeftSlot == i,
                  i18n: i18n,
                  onTap: () => setState(() => _selected3DLeftSlot = i),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final opt in regattaMetricsCatalog)
              ChoiceChip(
                key: Key('hud_3d_left_pick_${opt.key.name}'),
                selected: activeSlotKey == opt.key,
                label: Text('${opt.icon} ${_metricCatalogLabel(opt, i18n)}'),
                labelStyle: TextStyle(
                  color: activeSlotKey == opt.key
                      ? const Color(0xFF060D1D)
                      : Colors.white,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                ),
                selectedColor: AppColors.cyan,
                backgroundColor: const Color(0xFF1E2638),
                side: BorderSide(
                  color: activeSlotKey == opt.key
                      ? AppColors.cyan
                      : Colors.white24,
                ),
                onSelected: (_) =>
                    notifier.setHud3DLeftSlot(_selected3DLeftSlot, opt.key),
              ),
          ],
        ),
        const SizedBox(height: 14),
        Text(
          i18n.t('race_settings_hud_3d_right_desc'),
          style: const TextStyle(
            color: Colors.white70,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final opt in regattaMetricsCatalog)
              FilterChip(
                key: Key('hud_3d_right_pick_${opt.key.name}'),
                selected: rightMetrics.contains(opt.key),
                label: Text('${opt.icon} ${_metricCatalogLabel(opt, i18n)}'),
                labelStyle: TextStyle(
                  color: rightMetrics.contains(opt.key)
                      ? const Color(0xFF060D1D)
                      : (leftMetrics.contains(opt.key)
                          ? Colors.white38
                          : Colors.white),
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
                selectedColor: AppColors.cyan,
                backgroundColor: const Color(0xFF1E2638),
                disabledColor: const Color(0xFF151C2B),
                checkmarkColor: const Color(0xFF060D1D),
                side: BorderSide(
                  color: rightMetrics.contains(opt.key)
                      ? AppColors.cyan
                      : (leftMetrics.contains(opt.key)
                          ? Colors.white10
                          : Colors.white24),
                ),
                onSelected: leftMetrics.contains(opt.key)
                    ? null
                    : (_) => notifier.toggleHud3DRightMetric(opt.key),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildLeftSlotButton({
    required int index,
    required RegattaMetricKey metricKey,
    required bool isSelected,
    required I18nNotifier i18n,
    required VoidCallback onTap,
  }) {
    final opt = regattaMetricsCatalog.firstWhere(
      (m) => m.key == metricKey,
      orElse: () => regattaMetricsCatalog.first,
    );
    return GestureDetector(
      key: Key('hud_3d_left_slot_$index'),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected
              ? AppColors.cyan.withOpacity(0.18)
              : const Color(0xFF1E2638),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isSelected ? AppColors.cyan : Colors.white24,
            width: isSelected ? 1.5 : 1,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'SLOT ${index + 1}',
              style: TextStyle(
                color: isSelected ? AppColors.cyan : Colors.white54,
                fontSize: 9.5,
                fontWeight: FontWeight.w900,
                letterSpacing: 0.6,
              ),
            ),
            const SizedBox(height: 2),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                '${opt.icon} ${_metricCatalogLabel(opt, i18n)}',
                maxLines: 1,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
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

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/localization/i18n_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../auth/controllers/auth_controller.dart';
import '../models/regatta_preferences.dart';

/// Bouton compact de bascule rapide entre la vue 2D et la vue 3D,
/// synchronisé avec [regattaPreferencesProvider] et respectant [canAccess3DView].
class ViewModeToggleButton extends ConsumerWidget {
  const ViewModeToggleButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canAccess3D =
        ref.watch(authControllerProvider).valueOrNull?.canAccess3DView ?? true;
    if (!canAccess3D) {
      return const SizedBox.shrink();
    }

    ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);
    final is3D = ref.watch(regattaPreferencesProvider).enable3DView;

    final tooltip = is3D
        ? i18n.t('view_mode_switch_to_2d')
        : i18n.t('view_mode_switch_to_3d');
    final accentColor = is3D ? AppColors.cyan : Colors.white70;

    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        toggled: is3D,
        label: tooltip,
        child: InkWell(
          key: const Key('hotstart_view_mode_toggle'),
          onTap: () {
            HapticFeedback.lightImpact();
            ref.read(regattaPreferencesProvider.notifier).setEnable3DView(!is3D);
          },
          borderRadius: BorderRadius.circular(10),
          child: Container(
            width: 32,
            height: 32,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: is3D
                  ? AppColors.cyan.withOpacity(0.18)
                  : Colors.white.withOpacity(0.08),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: is3D
                    ? AppColors.cyan.withOpacity(0.65)
                    : Colors.white24,
              ),
            ),
            child: Text(
              is3D ? '3D' : '2D',
              style: TextStyle(
                color: accentColor,
                fontSize: 11,
                fontWeight: FontWeight.w900,
                letterSpacing: 0.3,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../localization/i18n_service.dart';
import '../theme/app_theme.dart';
import '../utils/orientation_helper.dart';
import 'tactile_hud_button.dart';

enum OrientationLockButtonVariant {
  /// Bouton HUD 48×48 dp pour la barre supérieure 3D.
  hud,

  /// Bouton compact pour l'en-tête 2D de la course.
  compactBar,

  /// Icône carrée compacte pour l'overlay d'accueil Hot Start.
  overlayIcon,
}

/// Bouton partagé permettant de verrouiller / déverrouiller l'orientation de l'écran.
/// Verrouillé par défaut (`locked == true`) afin d'éviter les rotations accidentelles.
class OrientationLockButton extends ConsumerWidget {
  final OrientationLockButtonVariant variant;
  final double opacity;

  const OrientationLockButton({
    super.key,
    this.variant = OrientationLockButtonVariant.compactBar,
    this.opacity = 1.0,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);
    final isLocked = ref.watch(orientationLockProvider);

    final iconData = isLocked
        ? Icons.screen_lock_rotation_rounded
        : Icons.screen_rotation_rounded;
    final tooltip = isLocked
        ? i18n.t('orientation_unlock_tooltip')
        : i18n.t('orientation_lock_tooltip');
    final accentColor = isLocked ? AppColors.cyan : Colors.amberAccent;

    Future<void> onTap() async {
      HapticFeedback.lightImpact();
      await ref.read(orientationLockProvider.notifier).toggle(context);
    }

    switch (variant) {
      case OrientationLockButtonVariant.hud:
        return TactileHudButton(
          iconData: iconData,
          active: isLocked,
          accentColor: accentColor,
          opacity: opacity,
          tooltip: tooltip,
          onTap: onTap,
        );

      case OrientationLockButtonVariant.overlayIcon:
        return Tooltip(
          message: tooltip,
          child: Semantics(
            button: true,
            label: tooltip,
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(10),
              child: Container(
                width: 32,
                height: 32,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: isLocked
                      ? AppColors.cyan.withOpacity(0.16)
                      : Colors.amberAccent.withOpacity(0.14),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: isLocked
                        ? AppColors.cyan.withOpacity(0.55)
                        : Colors.amberAccent.withOpacity(0.45),
                  ),
                ),
                child: Icon(
                  iconData,
                  color: isLocked ? AppColors.cyan : Colors.amberAccent,
                  size: 18,
                ),
              ),
            ),
          ),
        );

      case OrientationLockButtonVariant.compactBar:
        return IconButton(
          icon: Icon(
            iconData,
            color: isLocked ? AppColors.cyan : Colors.amberAccent,
            size: 20,
          ),
          tooltip: tooltip,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
          visualDensity: VisualDensity.compact,
          onPressed: onTap,
        );
    }
  }
}

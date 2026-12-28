import 'package:flutter/material.dart';

import '../localization/i18n_service.dart';
import '../theme/app_theme.dart';

/// Affiche une boîte de dialogue de confirmation avant de quitter l'application.
/// Retourne `true` si l'utilisateur confirme la sortie, `false` sinon.
Future<bool> showExitAppConfirmationDialog(
  BuildContext context,
  I18nNotifier i18n,
) async {
  final shouldExit = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      backgroundColor: const Color(0xFF1E2638),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: AppColors.cyan.withOpacity(0.28),
                  blurRadius: 10,
                ),
              ],
            ),
            child: ClipOval(
              child: Image.asset(
                'assets/images/rowerrace-logo.png',
                key: const Key('exit_app_brand_logo'),
                width: 36,
                height: 36,
                fit: BoxFit.cover,
                filterQuality: FilterQuality.medium,
                semanticLabel: 'RowerRace',
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              i18n.t('exit_app_title'),
              style: const TextStyle(
                color: Colors.amberAccent,
                fontWeight: FontWeight.w900,
                letterSpacing: 0.6,
              ),
            ),
          ),
        ],
      ),
      content: Text(
        i18n.t('exit_app_message'),
        style: const TextStyle(color: Colors.white70, fontSize: 14),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(
            i18n.t('exit_app_cancel'),
            style: const TextStyle(color: Colors.white70),
          ),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: Colors.redAccent,
            foregroundColor: Colors.white,
          ),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(i18n.t('exit_app_confirm')),
        ),
      ],
    ),
  );

  return shouldExit ?? false;
}

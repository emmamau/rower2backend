import 'package:flutter/material.dart';

import '../localization/i18n_service.dart';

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
      title: Text(
        i18n.t('exit_app_title'),
        style: const TextStyle(
          color: Colors.amberAccent,
          fontWeight: FontWeight.w900,
          letterSpacing: 0.6,
        ),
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

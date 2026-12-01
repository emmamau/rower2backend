import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config/app_config.dart';

/// Ouvre la plateforme web RowerRace dans le navigateur externe du téléphone.
Future<void> openWebPlatform(
  BuildContext context, {
  required String lang,
  String path = '',
}) async {
  final uri = AppConfig.buildWebUri(path: path, lang: lang);
  try {
    final launched = await launchUrl(
      uri,
      mode: LaunchMode.externalApplication,
    );
    if (!launched && context.mounted) {
      _showLaunchError(context, lang);
    }
  } catch (_) {
    if (context.mounted) {
      _showLaunchError(context, lang);
    }
  }
}

void _showLaunchError(BuildContext context, String lang) {
  final isFr = lang == 'fr';
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(
        isFr
            ? 'Impossible d\'ouvrir le navigateur (${AppConfig.webBaseUrl}).'
            : 'Unable to open browser (${AppConfig.webBaseUrl}).',
      ),
      backgroundColor: Colors.redAccent,
    ),
  );
}

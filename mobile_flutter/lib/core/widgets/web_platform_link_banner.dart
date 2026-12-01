import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../utils/web_launcher.dart';

/// Bannière cliquable ouvrant la plateforme web RowerRace dans le navigateur externe.
class WebPlatformLinkBanner extends StatelessWidget {
  final String text;
  final String lang;
  final String path;

  const WebPlatformLinkBanner({
    super.key,
    required this.text,
    required this.lang,
    this.path = '',
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => openWebPlatform(context, lang: lang, path: path),
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: AppColors.surfaceLight,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.cyan.withOpacity(0.35)),
        ),
        child: Row(
          children: [
            const Icon(Icons.language, color: AppColors.cyan, size: 16),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                text,
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.cyan,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 6),
            const Icon(Icons.open_in_new, color: AppColors.cyan, size: 15),
          ],
        ),
      ),
    );
  }
}

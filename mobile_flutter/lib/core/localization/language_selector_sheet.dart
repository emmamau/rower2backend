import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../notifications/notification_service.dart';
import '../theme/app_theme.dart';
import 'i18n_service.dart';

/// Bouton compact d'AppBar affichant le drapeau et le code de langue actif,
/// ouvrant le sélecteur des 7 langues supportées (plus le mode Auto / Système).
class LanguageAppBarButton extends ConsumerWidget {
  const LanguageAppBarButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currentLang = ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);
    final option = I18nNotifier.optionFor(currentLang);

    return IconButton(
      tooltip: i18n.t('language'),
      icon: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(0.05),
          border: Border.all(color: Colors.white24),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(option.flag, style: const TextStyle(fontSize: 13)),
            const SizedBox(width: 4),
            Text(
              option.code.toUpperCase(),
              style: const TextStyle(
                color: Colors.cyanAccent,
                fontWeight: FontWeight.bold,
                fontSize: 11,
              ),
            ),
          ],
        ),
      ),
      onPressed: () => showLanguagePickerSheet(context, ref),
    );
  }
}

/// Affiche un bottom sheet permettant de choisir le mode Auto (Système) ou
/// l'une des 7 langues supportées (FR, EN, DE, ES, IT, PT, NL).
Future<void> showLanguagePickerSheet(BuildContext context, WidgetRef ref) {
  final currentLang = ref.read(i18nProvider);
  final i18n = ref.read(i18nProvider.notifier);
  final isAuto = i18n.isAutoMode;
  final detectedSystemOption = I18nNotifier.optionFor(i18n.resolvedSystemLanguage);

  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF141A28),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) {
      return SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(ctx).height * 0.85,
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 14),
                    decoration: BoxDecoration(
                      color: Colors.white24,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Row(
                  children: [
                    const Icon(Icons.language, color: AppColors.cyan, size: 20),
                    const SizedBox(width: 8),
                    Text(
                      i18n.t('language'),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Option Auto (langue du système)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: () {
                              final notifier = ref.read(i18nProvider.notifier);
                              notifier.setAutoLanguage();
                              final resolved = ref.read(i18nProvider);
                              ref
                                  .read(notificationServiceProvider)
                                  .syncLanguagePreference(resolved);
                              Navigator.of(ctx).pop();
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 12,
                              ),
                              decoration: BoxDecoration(
                                color: isAuto
                                    ? AppColors.cyan.withOpacity(0.14)
                                    : const Color(0xFF1A2234),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: isAuto ? AppColors.cyan : Colors.white12,
                                  width: isAuto ? 1.4 : 1.0,
                                ),
                              ),
                              child: Row(
                                children: [
                                  const Text('🌐', style: TextStyle(fontSize: 20)),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          i18n.t('language_auto'),
                                          style: TextStyle(
                                            color: isAuto ? Colors.white : Colors.white70,
                                            fontSize: 15,
                                            fontWeight: isAuto
                                                ? FontWeight.w700
                                                : FontWeight.w500,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          i18n.t('language_auto_subtitle', {
                                            'lang':
                                                '${detectedSystemOption.flag} ${detectedSystemOption.label}',
                                          }),
                                          style: const TextStyle(
                                            color: Colors.white54,
                                            fontSize: 12,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Text(
                                    'AUTO',
                                    style: TextStyle(
                                      color: isAuto ? AppColors.cyan : Colors.white38,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  if (isAuto) ...[
                                    const SizedBox(width: 8),
                                    const Icon(
                                      Icons.check_circle,
                                      color: AppColors.cyan,
                                      size: 18,
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ),
                        ...kSupportedLanguages.map((opt) {
                          final isSelected = !isAuto && opt.code == currentLang;
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(12),
                              onTap: () {
                                ref.read(i18nProvider.notifier).setLanguage(opt.code);
                                ref
                                    .read(notificationServiceProvider)
                                    .syncLanguagePreference(opt.code);
                                Navigator.of(ctx).pop();
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 12,
                                ),
                                decoration: BoxDecoration(
                                  color: isSelected
                                      ? AppColors.cyan.withOpacity(0.14)
                                      : const Color(0xFF1A2234),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: isSelected ? AppColors.cyan : Colors.white12,
                                    width: isSelected ? 1.4 : 1.0,
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Text(opt.flag, style: const TextStyle(fontSize: 20)),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Text(
                                        opt.label,
                                        style: TextStyle(
                                          color: isSelected
                                              ? Colors.white
                                              : Colors.white70,
                                          fontSize: 15,
                                          fontWeight: isSelected
                                              ? FontWeight.w700
                                              : FontWeight.w500,
                                        ),
                                      ),
                                    ),
                                    Text(
                                      opt.code.toUpperCase(),
                                      style: TextStyle(
                                        color: isSelected
                                            ? AppColors.cyan
                                            : Colors.white38,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    if (isSelected) ...[
                                      const SizedBox(width: 8),
                                      const Icon(
                                        Icons.check_circle,
                                        color: AppColors.cyan,
                                        size: 18,
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          );
                        }),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/config/app_config.dart';
import '../../../core/localization/i18n_service.dart';
import '../../../core/notifications/notification_service.dart';
import '../../../core/theme/app_theme.dart';

/// Écran natif affichant les Conditions Générales d'Utilisation & Conformité RGPD
/// à l'identique de la modale/page /cgu du frontend (7 sections, 6 langues).
class LegalTermsScreen extends ConsumerWidget {
  const LegalTermsScreen({super.key});

  Future<void> _openWebLegalPage(String lang) async {
    final uri = AppConfig.buildWebUri(path: 'cgu', lang: lang);
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<void> _launchSupportEmail() async {
    final uri = Uri(scheme: 'mailto', path: 'contact@rowerrace.com');
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currentLang = ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: const Color(0xFF141A28),
        elevation: 0,
        title: Text(
          i18n.t('MODAL_LEGAL_TITLE'),
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
        ),
        actions: [
          IconButton(
            tooltip: i18n.t('LEGAL_DIRECT_LINK_LABEL'),
            onPressed: () => _openWebLegalPage(currentLang),
            icon: const Icon(Icons.open_in_new, color: Colors.cyanAccent),
          ),
        ],
      ),
      body: Column(
        children: [
          // Barre de sélection de langue du document (identique à .legal-lang-bar)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: const BoxDecoration(
              color: Color(0xFF141A28),
              border: Border(bottom: BorderSide(color: Colors.white12)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '🌐 ${i18n.t('LEGAL_PAGE_LANG_LABEL')}',
                  style: const TextStyle(
                    color: Colors.white60,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.6,
                  ),
                ),
                const SizedBox(height: 8),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: kSupportedLanguages.map((opt) {
                      final active = opt.code == currentLang;
                      return Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text('${opt.flag} ${opt.label}'),
                          selected: active,
                          onSelected: (_) {
                            i18n.setLanguage(opt.code);
                            ref.read(notificationServiceProvider).syncLanguagePreference(opt.code);
                          },
                          selectedColor: AppColors.cyan.withOpacity(0.22),
                          backgroundColor: const Color(0xFF1A2234),
                          labelStyle: TextStyle(
                            color: active ? Colors.cyanAccent : Colors.white70,
                            fontSize: 12,
                            fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                          ),
                          side: BorderSide(
                            color: active ? Colors.cyanAccent : Colors.white12,
                          ),
                          visualDensity: VisualDensity.compact,
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ],
            ),
          ),

          // Contenu des 7 sections
          Expanded(
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                16,
                16,
                16,
                28 + MediaQuery.paddingOf(context).bottom,
              ),
              children: [
                _LegalSectionCard(
                  title: i18n.t('LEGAL_S1_TITLE'),
                  intro: i18n.t('LEGAL_S1_INTRO'),
                  bullets: [
                    i18n.t('LEGAL_S1_WEB'),
                    i18n.t('LEGAL_S1_FLUTTER'),
                    i18n.t('LEGAL_S1_GARMIN'),
                  ],
                  footer: i18n.t('LEGAL_S1_CONTACT'),
                ),
                const SizedBox(height: 12),

                _LegalSectionCard(
                  title: i18n.t('LEGAL_S2_TITLE'),
                  intro: i18n.t('LEGAL_S2_INTRO'),
                  bullets: [
                    i18n.t('LEGAL_S2_FREE'),
                    i18n.t('LEGAL_S2_CLUB'),
                    i18n.t('LEGAL_S2_PRO'),
                  ],
                  subsections: [
                    _LegalSubSection(
                      title: i18n.t('LEGAL_S2_STRIPE_TITLE'),
                      body: i18n.t('LEGAL_S2_STRIPE_DESC'),
                    ),
                    _LegalSubSection(
                      title: i18n.t('LEGAL_S2_BILLING_TITLE'),
                      body: i18n.t('LEGAL_S2_BILLING_DESC'),
                    ),
                    _LegalSubSection(
                      title: i18n.t('LEGAL_S2_GDPR_TITLE'),
                      body: i18n.t('LEGAL_S2_GDPR_DESC'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                _LegalSectionCard(
                  title: i18n.t('LEGAL_S3_TITLE'),
                  intro: i18n.t('LEGAL_S3_INTRO'),
                  bullets: [
                    i18n.t('LEGAL_S3_PUBLIC'),
                    i18n.t('LEGAL_S3_PRIVATE'),
                    i18n.t('LEGAL_S3_SOLO'),
                  ],
                ),
                const SizedBox(height: 12),

                _LegalSectionCard(
                  title: i18n.t('LEGAL_S4_TITLE'),
                  intro: i18n.t('LEGAL_S4_INTRO'),
                  bullets: [
                    i18n.t('LEGAL_S4_TELEMETRY'),
                    i18n.t('LEGAL_S4_FALSE_START'),
                    i18n.t('LEGAL_S4_SANCTIONS'),
                  ],
                ),
                const SizedBox(height: 12),

                _LegalSectionCard(
                  title: i18n.t('LEGAL_S5_TITLE'),
                  intro: i18n.t('LEGAL_S5_DESC'),
                ),
                const SizedBox(height: 12),

                _LegalSectionCard(
                  title: i18n.t('LEGAL_S6_TITLE'),
                  intro: i18n.t('LEGAL_S6_INTRO'),
                  bullets: [
                    i18n.t('LEGAL_S6_COLLECTED'),
                    i18n.t('LEGAL_S6_NO_SALE'),
                    i18n.t('LEGAL_S6_RETENTION'),
                    i18n.t('LEGAL_S6_ERASURE'),
                  ],
                ),
                const SizedBox(height: 12),

                _LegalSectionCard(
                  title: i18n.t('LEGAL_S7_TITLE'),
                  intro: i18n.t('LEGAL_S7_DESC'),
                ),
                const SizedBox(height: 18),

                // Actions pied de page : contact email & page web complète
                OutlinedButton.icon(
                  onPressed: _launchSupportEmail,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.cyanAccent,
                    side: BorderSide(color: Colors.cyanAccent.withOpacity(0.45)),
                    backgroundColor: const Color(0xFF141A28),
                    padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 16),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  icon: const Icon(Icons.email_outlined, size: 18),
                  label: Text(
                    i18n.t('legal_contact_cta'),
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                  ),
                ),
                const SizedBox(height: 10),
                TextButton.icon(
                  onPressed: () => _openWebLegalPage(currentLang),
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.white70,
                    padding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                  icon: const Icon(Icons.open_in_new, size: 16),
                  label: Text(
                    i18n.t('LEGAL_DIRECT_LINK_LABEL'),
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _LegalSubSection {
  final String title;
  final String body;

  const _LegalSubSection({required this.title, required this.body});
}

class _LegalSectionCard extends StatelessWidget {
  final String title;
  final String intro;
  final List<String> bullets;
  final List<_LegalSubSection> subsections;
  final String? footer;

  const _LegalSectionCard({
    required this.title,
    required this.intro,
    this.bullets = const [],
    this.subsections = const [],
    this.footer,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF141A28),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              color: Colors.cyanAccent,
              fontSize: 15,
              fontWeight: FontWeight.w800,
              height: 1.3,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            intro,
            style: TextStyle(
              color: Colors.white.withOpacity(0.88),
              fontSize: 13.5,
              height: 1.45,
            ),
          ),
          if (bullets.isNotEmpty) ...[
            const SizedBox(height: 10),
            ...bullets.map(
              (b) => Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(top: 6, right: 8),
                      child: Icon(Icons.circle, size: 6, color: Colors.cyanAccent),
                    ),
                    Expanded(
                      child: Text(
                        b,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 13,
                          height: 1.45,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (subsections.isNotEmpty) ...[
            const SizedBox(height: 8),
            ...subsections.map(
              (sub) => Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      sub.title,
                      style: const TextStyle(
                        color: Colors.lightBlueAccent,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      sub.body,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 13,
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (footer != null) ...[
            const SizedBox(height: 10),
            Text(
              footer!,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

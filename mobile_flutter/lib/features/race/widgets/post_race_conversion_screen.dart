import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/localization/i18n_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../account/screens/subscription_screen.dart';
import '../../auth/widgets/login_modal.dart';
import '../models/race_session_state.dart';

enum PostRaceConversionType {
  guestRegister,
  freemiumSubscribe,
}

/// Détermine si un tunnel de conversion post-course doit être déclenché.
PostRaceConversionType? resolvePostRaceConversionType({
  required bool isAuthenticatedMember,
  required bool isSubscriber,
  required bool isAdmin,
  required bool isDnf,
  required bool hasSeenGuestPrompt,
  required bool hasSeenFreemiumPrompt,
}) {
  if (isDnf) return null;

  if (!isAuthenticatedMember) {
    return hasSeenGuestPrompt ? null : PostRaceConversionType.guestRegister;
  }

  if (!isSubscriber && !isAdmin) {
    return hasSeenFreemiumPrompt ? null : PostRaceConversionType.freemiumSubscribe;
  }

  return null;
}

/// Écran / modale de conversion post-course :
/// - Invité : incitation à créer un compte pour sauvegarder sa progression.
/// - Freemium : incitation à s'abonner en mettant en avant la valeur ajoutée.
class PostRaceConversionModal extends ConsumerWidget {
  final PostRaceConversionType type;
  final RaceSessionState sessionState;
  final VoidCallback onDismiss;
  final VoidCallback? onConverted;

  const PostRaceConversionModal({
    super.key,
    required this.type,
    required this.sessionState,
    required this.onDismiss,
    this.onConverted,
  });

  String _formatDuration(int sec) {
    if (sec <= 0) return '--:--';
    return '${(sec ~/ 60).toString().padLeft(2, '0')}:${(sec % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);
    final isGuest = type == PostRaceConversionType.guestRegister;
    final accent = isGuest ? AppColors.cyan : AppColors.yellow;

    return Container(
      color: Colors.black.withOpacity(0.76),
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Container(
              padding: const EdgeInsets.all(22),
              decoration: BoxDecoration(
                color: const Color(0xFF0E1628),
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: accent.withOpacity(0.65), width: 1.6),
                boxShadow: [
                  BoxShadow(
                    color: accent.withOpacity(0.18),
                    blurRadius: 28,
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Icône & Titre
                  Row(
                    children: [
                      Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          color: accent.withOpacity(0.16),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: accent.withOpacity(0.5)),
                        ),
                        child: Icon(
                          isGuest
                              ? Icons.person_add_alt_1_rounded
                              : Icons.workspace_premium_rounded,
                          color: accent,
                          size: 26,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              isGuest
                                  ? i18n.t('conversion_guest_title')
                                  : i18n.t('conversion_freemium_title'),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 18,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              isGuest
                                  ? i18n.t('conversion_guest_subtitle')
                                  : i18n.t('conversion_freemium_subtitle'),
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 12.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 16),

                  // Rappel du résultat de la course terminée
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF141E34),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.white12),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        _StatMini(
                          label: i18n.t('race_podium_rank_label'),
                          value: '#${sessionState.myRank}',
                          color: accent,
                        ),
                        _StatMini(
                          label: i18n.t('race_metric_chrono'),
                          value: _formatDuration(sessionState.elapsedTimeSeconds),
                          color: Colors.white,
                        ),
                        _StatMini(
                          label: i18n.t('race_metric_dist_short'),
                          value: '${sessionState.targetDistance}m',
                          color: AppColors.cyan,
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 16),

                  // Liste des bénéfices
                  _BenefitRow(
                    icon: isGuest ? Icons.save_rounded : Icons.landscape_rounded,
                    color: accent,
                    text: isGuest
                        ? i18n.t('conversion_guest_benefit_1')
                        : i18n.t('conversion_freemium_benefit_1'),
                  ),
                  const SizedBox(height: 8),
                  _BenefitRow(
                    icon: isGuest ? Icons.emoji_events_rounded : Icons.analytics_rounded,
                    color: accent,
                    text: isGuest
                        ? i18n.t('conversion_guest_benefit_2')
                        : i18n.t('conversion_freemium_benefit_2'),
                  ),
                  const SizedBox(height: 8),
                  _BenefitRow(
                    icon: isGuest ? Icons.palette_rounded : Icons.groups_rounded,
                    color: accent,
                    text: isGuest
                        ? i18n.t('conversion_guest_benefit_3')
                        : i18n.t('conversion_freemium_benefit_3'),
                  ),

                  const SizedBox(height: 20),

                  // CTA Principal (>= 56dp)
                  SizedBox(
                    height: 56,
                    child: ElevatedButton(
                      onPressed: () async {
                        HapticFeedback.mediumImpact();
                        if (isGuest) {
                          final ok = await LoginModal.show(
                            context,
                            initialTab: AuthModalTab.register,
                          );
                          if (ok == true) {
                            onConverted?.call();
                          }
                          onDismiss();
                        } else {
                          await Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => const SubscriptionScreen(),
                            ),
                          );
                          onConverted?.call();
                          onDismiss();
                        }
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: accent,
                        foregroundColor: Colors.black,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        elevation: 6,
                      ),
                      child: Text(
                        isGuest
                            ? i18n.t('conversion_guest_cta')
                            : i18n.t('conversion_freemium_cta'),
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.6,
                        ),
                      ),
                    ),
                  ),

                  const SizedBox(height: 8),

                  // Action secondaire (>= 48dp)
                  SizedBox(
                    height: 48,
                    child: TextButton(
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        onDismiss();
                      },
                      child: Text(
                        isGuest
                            ? i18n.t('conversion_guest_skip')
                            : i18n.t('conversion_freemium_skip'),
                        style: const TextStyle(
                          color: Colors.white60,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StatMini extends StatelessWidget {
  final String label;
  final String value;
  final Color color;

  const _StatMini({
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: const TextStyle(
            color: Colors.white54,
            fontSize: 10,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: TextStyle(
            color: color,
            fontSize: 16,
            fontWeight: FontWeight.w900,
            fontFamily: 'monospace',
          ),
        ),
      ],
    );
  }
}

class _BenefitRow extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String text;

  const _BenefitRow({
    required this.icon,
    required this.color,
    required this.text,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, color: color, size: 19),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}

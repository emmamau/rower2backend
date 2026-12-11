import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/localization/i18n_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../splash/controllers/startup_bootstrap_service.dart';

/// Overlay léger et immersif superposé à la vue 3D au démarrage (Hot Start).
/// - Cas 1 (Invité) : "Rejoindre la prochaine course publique ?"
/// - Cas 3 (Connu sans salon privé) : Rejoindre la course publique OU Créer un salon privé.
class HotStartContextOverlay extends ConsumerWidget {
  final StartupContext startupContext;
  final bool isJoiningPublic;
  final VoidCallback onJoinPublicRace;
  final VoidCallback onOpenPrivateRooms;
  final VoidCallback onOpenLogin;
  final VoidCallback? onOpenAccount;
  final VoidCallback? onOpenLeaderboard;
  final VoidCallback? onOpenLeagues;
  final VoidCallback? onOpenHistory;

  const HotStartContextOverlay({
    super.key,
    required this.startupContext,
    required this.isJoiningPublic,
    required this.onJoinPublicRace,
    required this.onOpenPrivateRooms,
    required this.onOpenLogin,
    this.onOpenAccount,
    this.onOpenLeaderboard,
    this.onOpenLeagues,
    this.onOpenHistory,
  });

  String _formatCountdown(int? sec) {
    if (sec == null || sec <= 0) return '--:--';
    final m = sec ~/ 60;
    final s = sec % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);
    final isGuest = startupContext.scenario == HotStartScenario.guest;
    final user = startupContext.user;
    final pseudo = user?.displayPseudo ?? '';
    final countdownStr = _formatCountdown(startupContext.nextPublicCountdownSec);
    final dist = startupContext.nextPublicTargetDistance;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Container(
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              color: const Color(0xFF0A1120).withOpacity(0.86),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(
                color: AppColors.cyan.withOpacity(0.55),
                width: 1.5,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.65),
                  blurRadius: 30,
                  offset: const Offset(0, 12),
                ),
                BoxShadow(
                  color: AppColors.cyan.withOpacity(0.14),
                  blurRadius: 24,
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // En-tête contextuel + bouton fermer l'application (X)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: AppColors.cyan.withOpacity(0.16),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppColors.cyan.withOpacity(0.45)),
                      ),
                      child: const Center(
                        child: Text('🚣', style: TextStyle(fontSize: 20)),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isGuest
                                ? i18n.t('hotstart_guest_title')
                                : i18n.t('hotstart_member_welcome', {'name': pseudo}),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 17,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 0.4,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            isGuest
                                ? i18n.t('hotstart_guest_subtitle')
                                : i18n.t('hotstart_member_subtitle'),
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    Tooltip(
                      message: i18n.t('hotstart_quit_app_tooltip'),
                      child: InkWell(
                        onTap: () {
                          HapticFeedback.lightImpact();
                          SystemNavigator.pop();
                        },
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: Colors.white.withOpacity(0.08),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: Colors.white24),
                          ),
                          child: const Icon(
                            Icons.close_rounded,
                            color: Colors.white70,
                            size: 19,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 12),

                // Barre d'actions rapides en haut de l'overlay
                if (isGuest)
                  SizedBox(
                    height: 38,
                    child: OutlinedButton.icon(
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        onOpenLogin();
                      },
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.cyan,
                        side: BorderSide(color: AppColors.cyan.withOpacity(0.55)),
                        backgroundColor: AppColors.cyan.withOpacity(0.10),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                      ),
                      icon: const Icon(Icons.person_add_alt_1_rounded, size: 17),
                      label: Text(
                        i18n.t('hotstart_create_account_cta'),
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  )
                else
                  Row(
                    children: [
                      Expanded(
                        child: _QuickOverlayAction(
                          icon: Icons.person_rounded,
                          label: i18n.t('hotstart_quick_account'),
                          color: AppColors.cyan,
                          onTap: onOpenAccount,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: _QuickOverlayAction(
                          icon: Icons.leaderboard_rounded,
                          label: i18n.t('hotstart_quick_leaderboard'),
                          color: AppColors.yellow,
                          onTap: onOpenLeaderboard,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: _QuickOverlayAction(
                          icon: Icons.emoji_events_rounded,
                          label: i18n.t('hotstart_quick_leagues'),
                          color: Colors.amberAccent,
                          onTap: onOpenLeagues,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: _QuickOverlayAction(
                          icon: Icons.history_rounded,
                          label: i18n.t('hotstart_quick_history'),
                          color: Colors.purpleAccent,
                          onTap: onOpenHistory,
                        ),
                      ),
                    ],
                  ),

                const SizedBox(height: 12),

                // Info prochaine course publique
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF131D33),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.white12),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.public, color: AppColors.cyan, size: 18),
                          const SizedBox(width: 8),
                          Text(
                            '${i18n.t('hotstart_public_race_label')} · ${dist}m',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: AppColors.cyan.withOpacity(0.15),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          '⏱ $countdownStr',
                          style: const TextStyle(
                            color: AppColors.cyan,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w900,
                            fontFamily: 'monospace',
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 18),

                // Action principale (Bouton >= 56dp avec feedback haptique)
                SizedBox(
                  height: 56,
                  child: ElevatedButton.icon(
                    onPressed: isJoiningPublic
                        ? null
                        : () {
                            HapticFeedback.mediumImpact();
                            onJoinPublicRace();
                          },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.cyan,
                      foregroundColor: Colors.black,
                      disabledBackgroundColor: AppColors.cyan.withOpacity(0.5),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      elevation: 6,
                    ),
                    icon: isJoiningPublic
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.5,
                              color: Colors.black,
                            ),
                          )
                        : const Icon(Icons.play_arrow_rounded, size: 28),
                    label: Text(
                      isGuest
                          ? i18n.t('hotstart_join_public_cta')
                          : i18n.t('hotstart_join_public_cta'),
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 0.8,
                      ),
                    ),
                  ),
                ),

                // Cas 3 : Option Salon Privé pour joueur connu sans salon actif
                if (!isGuest) ...[
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 52,
                    child: OutlinedButton.icon(
                      onPressed: isJoiningPublic
                          ? null
                          : () {
                              HapticFeedback.lightImpact();
                              onOpenPrivateRooms();
                            },
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: BorderSide(
                          color: AppColors.yellow.withOpacity(0.75),
                          width: 1.4,
                        ),
                        backgroundColor: AppColors.yellow.withOpacity(0.08),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      icon: const Icon(Icons.lock_open_rounded,
                          color: AppColors.yellow, size: 20),
                      label: Text(
                        i18n.t('hotstart_create_or_join_private_cta'),
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.4,
                        ),
                      ),
                    ),
                  ),
                ],

                // Cas 1 : Lien discret de connexion pour un invité qui a déjà un compte
                if (isGuest) ...[
                  const SizedBox(height: 10),
                  SizedBox(
                    height: 48,
                    child: TextButton(
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        onOpenLogin();
                      },
                      child: Text(
                        i18n.t('hotstart_already_have_account'),
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          decoration: TextDecoration.underline,
                        ),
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
}

class _QuickOverlayAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback? onTap;

  const _QuickOverlayAction({
    required this.icon,
    required this.label,
    required this.color,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap == null
          ? null
          : () {
              HapticFeedback.selectionClick();
              onTap!();
            },
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 4),
        decoration: BoxDecoration(
          color: color.withOpacity(0.10),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: color.withOpacity(0.35)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: color, size: 17),
            const SizedBox(height: 3),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 10,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

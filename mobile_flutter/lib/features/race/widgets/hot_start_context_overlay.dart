import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/localization/i18n_service.dart';
import '../../../core/network/api_client.dart';
import '../../../core/storage/secure_storage_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/exit_app_dialog.dart';
import '../../../core/widgets/orientation_lock_button.dart';
import '../../auth/controllers/auth_controller.dart';
import '../../ble/widgets/ble_status_button.dart';
import '../../splash/controllers/startup_bootstrap_service.dart';

/// Overlay léger et immersif superposé à la vue 3D au démarrage (Hot Start).
/// - Cas 1 (Invité) : "Rejoindre la prochaine course publique ?" + pseudo invité éditable
/// - Cas 3 (Connu sans salon privé) : Rejoindre la course publique OU Créer un salon privé.
class HotStartContextOverlay extends ConsumerStatefulWidget {
  final StartupContext startupContext;
  final bool isJoiningPublic;
  final ValueChanged<String?> onJoinPublicRace;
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

  @override
  ConsumerState<HotStartContextOverlay> createState() =>
      _HotStartContextOverlayState();
}

class _HotStartContextOverlayState extends ConsumerState<HotStartContextOverlay> {
  Timer? _countdownTimer;
  int? _remainingSeconds;
  late int _targetDistance;
  bool _isResyncingPublic = false;
  DateTime? _lastResyncAttemptAt;
  late final TextEditingController _guestPseudoController;

  @override
  void initState() {
    super.initState();
    _remainingSeconds = widget.startupContext.nextPublicCountdownSec;
    _targetDistance = widget.startupContext.nextPublicTargetDistance;
    _guestPseudoController = TextEditingController(
      text: widget.startupContext.guestPseudo ?? '',
    );

    if (widget.startupContext.scenario == HotStartScenario.guest &&
        _guestPseudoController.text.trim().isEmpty) {
      _loadGuestPseudoFallback();
    }

    _startCountdownTimer();
    if (_remainingSeconds == null || _remainingSeconds! <= 0) {
      _resyncPublicRaceSchedule();
    }
  }

  @override
  void didUpdateWidget(covariant HotStartContextOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.startupContext.nextPublicCountdownSec !=
        oldWidget.startupContext.nextPublicCountdownSec) {
      _remainingSeconds = widget.startupContext.nextPublicCountdownSec;
    }
    if (widget.startupContext.nextPublicTargetDistance !=
        oldWidget.startupContext.nextPublicTargetDistance) {
      _targetDistance = widget.startupContext.nextPublicTargetDistance;
    }
    if (widget.startupContext.scenario == HotStartScenario.guest &&
        oldWidget.startupContext.scenario != HotStartScenario.guest) {
      final incoming = widget.startupContext.guestPseudo?.trim() ?? '';
      if (incoming.isNotEmpty) {
        _guestPseudoController.text = incoming;
      } else if (_guestPseudoController.text.trim().isEmpty) {
        _loadGuestPseudoFallback();
      }
    } else if (widget.startupContext.guestPseudo != oldWidget.startupContext.guestPseudo &&
        _guestPseudoController.text.trim().isEmpty &&
        (widget.startupContext.guestPseudo?.trim().isNotEmpty ?? false)) {
      _guestPseudoController.text = widget.startupContext.guestPseudo!;
    }
    if (widget.isJoiningPublic && !oldWidget.isJoiningPublic) {
      _countdownTimer?.cancel();
      _countdownTimer = null;
    } else if (!widget.isJoiningPublic && oldWidget.isJoiningPublic) {
      _startCountdownTimer();
    }
  }

  Future<void> _loadGuestPseudoFallback() async {
    try {
      final pseudo =
          await ref.read(secureStorageServiceProvider).getOrCreateGuestPseudo();
      if (mounted && _guestPseudoController.text.trim().isEmpty) {
        _guestPseudoController.text = pseudo;
      }
    } catch (_) {}
  }

  void _startCountdownTimer() {
    _countdownTimer?.cancel();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || widget.isJoiningPublic) return;

      final current = _remainingSeconds;
      if (current != null && current > 0) {
        final next = current - 1;
        setState(() => _remainingSeconds = next);
        if (next == 0) {
          _resyncPublicRaceSchedule();
        }
      } else {
        final now = DateTime.now();
        if (!_isResyncingPublic &&
            (_lastResyncAttemptAt == null ||
                now.difference(_lastResyncAttemptAt!).inSeconds >= 3)) {
          _resyncPublicRaceSchedule();
        }
      }
    });
  }

  Future<void> _resyncPublicRaceSchedule() async {
    if (_isResyncingPublic || !mounted) return;
    _isResyncingPublic = true;
    _lastResyncAttemptAt = DateTime.now();
    try {
      final res = await ref
          .read(apiClientProvider)
          .getNextPublicRace()
          .timeout(const Duration(seconds: 5));
      if (!mounted) return;
      if (res.statusCode == 200 && res.data is Map) {
        final data = Map<String, dynamic>.from(res.data as Map);
        final raceObj = data['race'] is Map
            ? Map<String, dynamic>.from(data['race'] as Map)
            : null;
        final rawCd = data['secondsRemaining'] ?? raceObj?['secondsRemaining'];
        final rawDist = data['targetDistance'] ?? raceObj?['targetDistance'];
        setState(() {
          if (rawCd is num) {
            _remainingSeconds = rawCd.toInt().clamp(0, 86400);
          }
          if (rawDist is num && rawDist > 0) {
            _targetDistance = rawDist.toInt();
          }
        });
      }
    } catch (_) {
      // Silencieux si hors-ligne : réessai automatique au prochain cycle
    } finally {
      _isResyncingPublic = false;
    }
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    _countdownTimer = null;
    _guestPseudoController.dispose();
    super.dispose();
  }

  String _formatCountdown(int? sec) {
    if (sec == null || sec < 0) return '--:--';
    final m = sec ~/ 60;
    final s = sec % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  bool _resolveIsGuest() {
    final authUser = ref.read(authControllerProvider).valueOrNull;
    final isAuthenticated =
        ref.read(authControllerProvider.notifier).isAuthenticatedMember &&
            authUser != null;
    return !isAuthenticated ||
        widget.startupContext.scenario == HotStartScenario.guest;
  }

  void _triggerJoinPublic() {
    final isGuest = _resolveIsGuest();
    final rawPseudo = _guestPseudoController.text.trim();
    widget.onJoinPublicRace(isGuest ? (rawPseudo.isEmpty ? null : rawPseudo) : null);
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);
    final authUser = ref.watch(authControllerProvider).valueOrNull;
    final isAuthenticated =
        ref.read(authControllerProvider.notifier).isAuthenticatedMember &&
            authUser != null;
    final isGuest =
        !isAuthenticated || widget.startupContext.scenario == HotStartScenario.guest;
    final user = isGuest ? null : authUser;
    final pseudo = user?.displayPseudo ?? '';
    final countdownStr = _formatCountdown(_remainingSeconds);
    final dist = _targetDistance;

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
                // En-tête contextuel + bouton Bluetooth + bouton fermer l'application (X)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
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
                    const SizedBox(width: 8),
                    const BleStatusButton(
                      variant: BleStatusButtonVariant.overlayIcon,
                    ),
                    const SizedBox(width: 8),
                    const OrientationLockButton(
                      variant: OrientationLockButtonVariant.overlayIcon,
                    ),
                    const SizedBox(width: 8),
                    Tooltip(
                      message: i18n.t('hotstart_quit_app_tooltip'),
                      child: InkWell(
                        onTap: () async {
                          HapticFeedback.lightImpact();
                          final confirmed = await showExitAppConfirmationDialog(
                            context,
                            i18n,
                          );
                          if (!confirmed || !mounted) return;
                          _countdownTimer?.cancel();
                          _countdownTimer = null;
                          SystemNavigator.pop();
                        },
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          width: 32,
                          height: 32,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: Colors.white.withOpacity(0.08),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: Colors.white24),
                          ),
                          child: const Icon(
                            Icons.close_rounded,
                            color: Colors.white70,
                            size: 18,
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
                        widget.onOpenLogin();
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
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: _QuickOverlayAction(
                          icon: Icons.person_rounded,
                          label: i18n.t('hotstart_quick_account'),
                          color: AppColors.cyan,
                          onTap: widget.onOpenAccount,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _QuickOverlayAction(
                          icon: Icons.leaderboard_rounded,
                          label: i18n.t('hotstart_quick_leaderboard'),
                          color: AppColors.yellow,
                          onTap: widget.onOpenLeaderboard,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _QuickOverlayAction(
                          icon: Icons.emoji_events_rounded,
                          label: i18n.t('hotstart_quick_leagues'),
                          color: Colors.amberAccent,
                          onTap: widget.onOpenLeagues,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _QuickOverlayAction(
                          icon: Icons.history_rounded,
                          label: i18n.t('hotstart_quick_history'),
                          color: Colors.purpleAccent,
                          onTap: widget.onOpenHistory,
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

                // Champ pseudo invité pré-rempli et éditable (sans bloquer le 1-clic)
                if (isGuest) ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: _guestPseudoController,
                    enabled: !widget.isJoiningPublic,
                    maxLength: 24,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) {
                      if (!widget.isJoiningPublic) {
                        HapticFeedback.mediumImpact();
                        _triggerJoinPublic();
                      }
                    },
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                    decoration: InputDecoration(
                      counterText: '',
                      isDense: true,
                      filled: true,
                      fillColor: const Color(0xFF131D33),
                      prefixIcon: const Icon(
                        Icons.badge_outlined,
                        color: AppColors.cyan,
                        size: 18,
                      ),
                      labelText: i18n.t('hotstart_guest_pseudo_label'),
                      labelStyle: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                      hintText: i18n.t('hotstart_guest_pseudo_hint'),
                      hintStyle: const TextStyle(color: Colors.white38, fontSize: 12.5),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 11,
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(
                          color: AppColors.cyan.withOpacity(0.35),
                        ),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(
                          color: AppColors.cyan,
                          width: 1.5,
                        ),
                      ),
                    ),
                  ),
                ],

                const SizedBox(height: 16),

                // Action principale (Bouton >= 56dp avec feedback haptique)
                SizedBox(
                  height: 56,
                  child: ElevatedButton.icon(
                    onPressed: widget.isJoiningPublic
                        ? null
                        : () {
                            HapticFeedback.mediumImpact();
                            _triggerJoinPublic();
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
                    icon: widget.isJoiningPublic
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
                      onPressed: widget.isJoiningPublic
                          ? null
                          : () {
                              HapticFeedback.lightImpact();
                              widget.onOpenPrivateRooms();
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
                        widget.onOpenLogin();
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
            SizedBox(
              width: 32,
              height: 32,
              child: Center(
                child: Icon(icon, color: color, size: 18),
              ),
            ),
            const SizedBox(height: 2),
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

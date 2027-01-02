import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'rower_race_logo.dart';
import '../../features/account/screens/account_screen.dart';
import '../../features/account/screens/leaderboard_screen.dart';
import '../../features/account/screens/statistics_screen.dart';
import '../../features/account/screens/subscription_screen.dart';
import '../../features/friends/screens/friends_screen.dart';
import '../../features/friends/services/friends_service.dart';
import '../../features/auth/controllers/auth_controller.dart';
import '../../features/auth/widgets/claim_code_modal.dart';
import '../../features/auth/widgets/kayak_customizer_modal.dart';
import '../../features/auth/widgets/login_modal.dart';
import '../../features/ble/models/rowing_metrics.dart';
import '../../features/ble/services/ble_ftms_service.dart';
import '../../features/ble/widgets/ble_scanner_sheet.dart';
import '../../features/private_rooms/screens/private_room_manager_screen.dart';
import '../../features/race/controllers/race_controller.dart';
import '../../features/race/screens/race_screen.dart';
import '../../features/race/widgets/offline_history_sheet.dart';
import '../../features/race/widgets/regatta_settings_sheet.dart';
import '../config/app_config.dart';
import '../localization/i18n_service.dart';
import '../theme/app_theme.dart';

/// Menu latéral discret donnant accès en permanence aux espaces secondaires
/// (Compte, Kayak, Classement, Statistiques/Historique, Salons Privés, BLE, Abonnement)
/// sans jamais bloquer le démarrage direct ni le flux de course.
class RowerNavigationDrawer extends ConsumerWidget {
  final VoidCallback? onStartOfflineSolo;

  const RowerNavigationDrawer({
    super.key,
    this.onStartOfflineSolo,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lang = ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);
    final authState = ref.watch(authControllerProvider);
    final user = authState.valueOrNull;
    final isMember = ref.read(authControllerProvider.notifier).isAuthenticatedMember;
    final bleStatus = ref.watch(bleConnectionStatusProvider).valueOrNull ??
        BleConnectionStatus.disconnected;
    final isBleConnected = bleStatus == BleConnectionStatus.connected;
    final pendingFriendsCount = ref.watch(pendingFriendsCountProvider);

    return Drawer(
      backgroundColor: const Color(0xFF0D1424),
      width: 300,
      child: SafeArea(
        child: Column(
          children: [
            // En-tête profil compact
            Container(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
              decoration: const BoxDecoration(
                color: Color(0xFF121C30),
                border: Border(bottom: BorderSide(color: Colors.white12)),
              ),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: AppColors.cyan.withOpacity(0.16),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppColors.cyan.withOpacity(0.5)),
                    ),
                    child: Center(
                      child: isMember && user != null
                          ? Text(
                              user.league.badgeEmoji,
                              style: const TextStyle(fontSize: 22),
                            )
                          : const RowerRaceBrandIcon(size: 28),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isMember && user != null
                              ? user.displayPseudo
                              : i18n.t('menu_guest_label'),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.w900,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          isMember && user != null
                              ? '${i18n.t(user.league.i18nKey)} · ${user.isSubscriber ? i18n.t('menu_sub_active') : i18n.t('menu_sub_freemium')}'
                              : i18n.t('menu_guest_hint'),
                          style: TextStyle(
                            color: isMember ? AppColors.cyan : Colors.white60,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // Liste des passerelles secondaires
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(vertical: 8),
                children: [
                  _DrawerItem(
                    icon: Icons.bluetooth_connected_rounded,
                    iconColor: isBleConnected ? AppColors.green : AppColors.orange,
                    title: i18n.t('menu_ble_rower'),
                    subtitle: isBleConnected
                        ? i18n.t('menu_ble_connected')
                        : i18n.t('menu_ble_disconnected'),
                    onTap: () {
                      Navigator.of(context).pop();
                      BleScannerSheet.show(context);
                    },
                  ),
                  const Divider(color: Colors.white10, height: 12),
                  _DrawerItem(
                    icon: isMember ? Icons.person_rounded : Icons.login_rounded,
                    iconColor: AppColors.cyan,
                    title: isMember
                        ? i18n.t('menu_account')
                        : i18n.t('menu_login_register'),
                    onTap: () {
                      Navigator.of(context).pop();
                      if (isMember) {
                        Navigator.of(context).push(
                          MaterialPageRoute(builder: (_) => const AccountScreen()),
                        );
                      } else {
                        LoginModal.show(context);
                      }
                    },
                  ),
                  _DrawerItem(
                    icon: Icons.kayaking_rounded,
                    iconColor: Colors.tealAccent,
                    title: i18n.t('menu_kayak_customizer'),
                    onTap: () {
                      Navigator.of(context).pop();
                      KayakCustomizerModal.show(context);
                    },
                  ),
                  _DrawerItem(
                    icon: Icons.people_rounded,
                    iconColor: AppColors.cyan,
                    title: lang == 'fr'
                        ? 'Amis'
                        : (lang == 'nl' ? 'Vrienden' : 'Friends'),
                    subtitle: pendingFriendsCount > 0
                        ? (lang == 'fr'
                            ? '$pendingFriendsCount invitation(s) en attente'
                            : (lang == 'nl'
                                ? '$pendingFriendsCount openstaand(e) verzoek(en)'
                                : '$pendingFriendsCount pending request(s)'))
                        : (lang == 'fr'
                            ? 'Liste, défis & invitations'
                            : (lang == 'nl'
                                ? 'Lijst, duels & verzoeken'
                                : 'List, duels & requests')),
                    onTap: () {
                      Navigator.of(context).pop();
                      if (isMember) {
                        Navigator.of(context).push(
                          MaterialPageRoute(builder: (_) => const FriendsScreen()),
                        );
                      } else {
                        LoginModal.show(context);
                      }
                    },
                  ),
                  _DrawerItem(
                    icon: Icons.leaderboard_rounded,
                    iconColor: AppColors.yellow,
                    title: i18n.t('menu_leaderboard'),
                    onTap: () {
                      Navigator.of(context).pop();
                      Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const LeaderboardScreen()),
                      );
                    },
                  ),
                  _DrawerItem(
                    icon: Icons.bar_chart_rounded,
                    iconColor: Colors.purpleAccent,
                    title: i18n.t('menu_stats_history'),
                    onTap: () {
                      Navigator.of(context).pop();
                      if (isMember) {
                        Navigator.of(context).push(
                          MaterialPageRoute(builder: (_) => const StatisticsScreen()),
                        );
                      } else {
                        showOfflineHistorySheet(context);
                      }
                    },
                  ),
                  _DrawerItem(
                    icon: Icons.history_rounded,
                    iconColor: Colors.white70,
                    title: i18n.t('menu_offline_history'),
                    onTap: () {
                      Navigator.of(context).pop();
                      showOfflineHistorySheet(context);
                    },
                  ),
                  _DrawerItem(
                    icon: Icons.pin_rounded,
                    iconColor: AppColors.cyan,
                    title: i18n.t('menu_join_with_pin'),
                    onTap: () async {
                      final navigator = Navigator.of(context);
                      final scaffoldMessenger = ScaffoldMessenger.of(context);
                      navigator.pop();
                      if (!isMember) {
                        await LoginModal.show(navigator.context);
                        if (!ref.read(authControllerProvider.notifier).isAuthenticatedMember) {
                          return;
                        }
                      }
                      if (!navigator.context.mounted) return;
                      final result = await ClaimCodeModal.showWithResult(navigator.context);
                      if (result == null || !navigator.context.mounted) return;
                      if (!result.isImmediate || result.openWaitingList) {
                        scaffoldMessenger.showSnackBar(
                          SnackBar(
                            content: Text(i18n.t('auth_claim_scheduled_added_title')),
                            backgroundColor: AppColors.cyan,
                          ),
                        );
                        navigator.push(
                          MaterialPageRoute(
                            builder: (_) => const PrivateRoomManagerScreen(
                              initialTabIndex: 2,
                            ),
                          ),
                        );
                        return;
                      }
                      ref.read(raceControllerProvider.notifier).setupFromPrivateRoom(result.payload);
                      final target = result.targetDistance > 0 ? result.targetDistance.toDouble() : 2000.0;
                      navigator.push(
                        MaterialPageRoute(
                          builder: (_) => RaceScreen(
                            mode: RaceEntryMode.privateRoom,
                            roomId: result.roomId.isNotEmpty ? result.roomId : 'salon',
                            targetDistance: target,
                          ),
                        ),
                      );
                    },
                  ),
                  _DrawerItem(
                    icon: Icons.groups_rounded,
                    iconColor: Colors.amberAccent,
                    title: i18n.t('menu_private_rooms'),
                    onTap: () async {
                      Navigator.of(context).pop();
                      if (!isMember) {
                        await LoginModal.show(context);
                        return;
                      }
                      if (context.mounted) {
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => const PrivateRoomManagerScreen(
                              initialTabIndex: 0,
                            ),
                          ),
                        );
                      }
                    },
                  ),
                  _DrawerItem(
                    icon: Icons.workspace_premium_rounded,
                    iconColor: AppColors.yellow,
                    title: i18n.t('menu_subscription'),
                    onTap: () {
                      Navigator.of(context).pop();
                      Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const SubscriptionScreen()),
                      );
                    },
                  ),
                  const Divider(color: Colors.white10, height: 12),
                  if (onStartOfflineSolo != null)
                    _DrawerItem(
                      icon: Icons.timer_outlined,
                      iconColor: Colors.white70,
                      title: i18n.t('menu_offline_solo'),
                      onTap: () {
                        Navigator.of(context).pop();
                        onStartOfflineSolo!();
                      },
                    ),
                  _DrawerItem(
                    icon: Icons.tune_rounded,
                    iconColor: Colors.white70,
                    title: i18n.t('menu_regatta_settings'),
                    onTap: () {
                      Navigator.of(context).pop();
                      showModalBottomSheet(
                        context: context,
                        isScrollControlled: true,
                        backgroundColor: Colors.transparent,
                        builder: (_) => const RegattaSettingsSheet(),
                      );
                    },
                  ),
                ],
              ),
            ),

            // Pied de menu : Déconnexion si connecté + version discrète
            if (isMember)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
                child: SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      HapticFeedback.lightImpact();
                      await ref.read(authControllerProvider.notifier).logout();
                      ref.read(raceControllerProvider.notifier).reset();
                      if (context.mounted) {
                        Navigator.of(context).pop();
                      }
                    },
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.red,
                      side: BorderSide(color: AppColors.red.withOpacity(0.5)),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: const Icon(Icons.logout_rounded, size: 18),
                    label: Text(
                      i18n.t('menu_logout'),
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
              child: Text(
                AppConfig.appVersion,
                style: const TextStyle(
                  color: Colors.white30,
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                  letterSpacing: 0.5,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DrawerItem extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;

  const _DrawerItem({
    required this.icon,
    required this.iconColor,
    required this.title,
    this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      minVerticalPadding: 12,
      leading: Icon(icon, color: iconColor, size: 22),
      title: Text(
        title,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 14,
          fontWeight: FontWeight.w700,
        ),
      ),
      subtitle: subtitle != null
          ? Text(
              subtitle!,
              style: TextStyle(color: iconColor, fontSize: 11.5),
            )
          : null,
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
    );
  }
}

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/localization/i18n_service.dart';
import '../../../core/network/api_client.dart';
import '../../../core/widgets/rower_race_logo.dart';
import '../../account/screens/account_screen.dart';
import '../../account/screens/leaderboard_screen.dart';
import '../../account/screens/subscription_screen.dart';
import '../../legal/screens/legal_terms_screen.dart';
import '../../auth/controllers/auth_controller.dart';
import '../../auth/models/user_profile.dart';
import '../../auth/widgets/kayak_customizer_modal.dart';
import '../../auth/widgets/login_modal.dart';
import '../../auth/widgets/claim_code_modal.dart';
import '../../ble/models/rowing_metrics.dart';
import '../../ble/services/ble_ftms_service.dart';
import '../../ble/widgets/ble_scanner_sheet.dart';
import '../../race/controllers/race_controller.dart';
import '../../race/screens/race_screen.dart';
import '../../race/services/offline_history_service.dart';
import '../../race/widgets/offline_history_sheet.dart';
import '../../private_rooms/screens/private_room_manager_screen.dart';

class _HomeLastRaceInfo {
  final DateTime date;
  final int? rank;
  final double distanceMeters;

  const _HomeLastRaceInfo({
    required this.date,
    required this.rank,
    required this.distanceMeters,
  });

  int get daysSince {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final raceDay = DateTime(date.year, date.month, date.day);
    final diff = today.difference(raceDay).inDays;
    return diff < 0 ? 0 : diff;
  }
}

class _HomeSummaryData {
  final int? generalRank;
  final int totalRankedPlayers;
  final _HomeLastRaceInfo? lastRace;

  const _HomeSummaryData({
    this.generalRank,
    this.totalRankedPlayers = 0,
    this.lastRace,
  });
}

final _homeSummaryProvider = FutureProvider.autoDispose<_HomeSummaryData>((ref) async {
  final user = ref.watch(authControllerProvider).valueOrNull;
  final api = ref.read(apiClientProvider);

  int? generalRank;
  int totalRankedPlayers = 0;
  _HomeLastRaceInfo? lastRace;

  try {
    final lbFuture = api.getGeneralLeaderboard();
    final Future<Response?> statsFuture = user != null
        ? api.getUserStatistics(user.id)
        : Future<Response?>.value(null);

    final lbRes = await lbFuture;
    if (lbRes.statusCode == 200 && lbRes.data is Map) {
      final rawList = lbRes.data['players'] ?? lbRes.data['leaderboard'] ?? [];
      if (rawList is List) {
        totalRankedPlayers = rawList.length;
        if (user != null) {
          final uid = user.id.toLowerCase();
          final ulogin = user.login.toLowerCase();
          final upseudo = user.displayPseudo.toLowerCase();
          for (var i = 0; i < rawList.length; i++) {
            final item = rawList[i];
            if (item is Map) {
              final pid = item['id']?.toString().toLowerCase() ?? '';
              final plogin = item['login']?.toString().toLowerCase() ?? '';
              if (pid == uid || plogin == ulogin || plogin == upseudo) {
                generalRank = i + 1;
                break;
              }
            }
          }
        }
      }
    }

    final statsRes = await statsFuture;
    if (statsRes != null && statsRes.statusCode == 200 && statsRes.data is Map) {
      final rawActivities = statsRes.data['activities'];
      if (rawActivities is List && rawActivities.isNotEmpty) {
        DateTime? latestDate;
        Map? latestAct;
        for (final item in rawActivities) {
          if (item is Map) {
            final dt = DateTime.tryParse(item['createdAt']?.toString() ?? '')?.toLocal();
            if (dt != null && (latestDate == null || dt.isAfter(latestDate))) {
              latestDate = dt;
              latestAct = item;
            }
          }
        }
        if (latestAct != null && latestDate != null) {
          final rawRank = latestAct['finalRank'];
          final rank = rawRank is num ? rawRank.toInt() : int.tryParse(rawRank?.toString() ?? '');
          final rawNet = latestAct['netDistance'] ?? latestAct['targetDistance'];
          final dist = rawNet is num
              ? rawNet.toDouble()
              : (double.tryParse(rawNet?.toString() ?? '') ?? 0.0);
          lastRace = _HomeLastRaceInfo(
            date: latestDate,
            rank: (rank != null && rank > 0) ? rank : null,
            distanceMeters: dist,
          );
        }
      }
    }
  } catch (_) {
    // Non-blocking on home screen
  }

  return _HomeSummaryData(
    generalRank: generalRank,
    totalRankedPlayers: totalRankedPlayers,
    lastRace: lastRace,
  );
});

/// Écran d'accueil mobile épuré offrant 3 accès directs et l'état en direct du rameur BLE.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  bool _isJoiningPublic = false;

  void _showBleScanner() {
    BleScannerSheet.show(context);
  }

  Future<bool> _ensureAuthenticated() async {
    final user = ref.read(authControllerProvider).valueOrNull;
    if (user != null) return true;
    await LoginModal.show(context);
    if (!mounted) return false;
    return ref.read(authControllerProvider).valueOrNull != null;
  }

  Future<bool> _ensureBleConnected() async {
    final bleService = ref.read(bleFtmsServiceProvider);
    if (bleService.currentStatus == BleConnectionStatus.connected) return true;
    await BleScannerSheet.show(context);
    if (!mounted) return false;
    return bleService.currentStatus == BleConnectionStatus.connected;
  }

  Future<void> _openCreatePrivateRoom() async {
    if (!await _ensureAuthenticated()) return;
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const PrivateRoomManagerScreen(initialTabIndex: 0),
      ),
    );
  }

  Future<void> _showPrivateRoomPin() async {
    if (!await _ensureAuthenticated()) return;
    if (!await _ensureBleConnected()) return;
    if (!mounted) return;

    final result = await ClaimCodeModal.show(context);
    if (result != null && mounted) {
      ref.read(raceControllerProvider.notifier).setupFromPrivateRoom(result);
      final roomId = result['raceId']?.toString() ?? result['id']?.toString() ?? 'salon';
      final target = result['targetDistance'] is num
          ? (result['targetDistance'] as num).toDouble()
          : 2000.0;
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (context) => RaceScreen(
            mode: RaceEntryMode.privateRoom,
            roomId: roomId,
            targetDistance: target,
          ),
        ),
      );
    }
  }

  Future<void> _joinPublicRace() async {
    if (_isJoiningPublic) return;
    if (!await _ensureAuthenticated()) return;
    if (!mounted) return;

    setState(() => _isJoiningPublic = true);
    try {
      await ref.read(raceControllerProvider.notifier).joinPublicRace();
      if (!mounted) return;
      final raceState = ref.read(raceControllerProvider);
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (context) => RaceScreen(
            mode: RaceEntryMode.publicRace,
            roomId: raceState.raceId,
            targetDistance: raceState.targetDistance.toDouble(),
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      String msg = e.toString().replaceAll('Exception:', '').trim();
      if (e is DioException) {
        final data = e.response?.data;
        if (data is Map && (data['message'] ?? data['error']) != null) {
          msg = (data['message'] ?? data['error']).toString();
        } else {
          msg = ref.read(i18nProvider.notifier).t('home_err_join_public');
        }
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(msg),
          backgroundColor: Colors.redAccent,
        ),
      );
    } finally {
      if (mounted) setState(() => _isJoiningPublic = false);
    }
  }

  Future<void> _joinOfflineCockpit() async {
    if (!await _ensureBleConnected()) return;
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => const RaceScreen(
          mode: RaceEntryMode.offlineSolo,
          roomId: 'offline_solo',
          targetDistance: 0.0,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authControllerProvider);
    final summaryAsync = ref.watch(_homeSummaryProvider);
    final bleStatusAsync = ref.watch(bleConnectionStatusProvider);
    final bleDeviceName = ref.watch(connectedDeviceNameProvider);
    final currentLang = ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);

    final isBleConnected = bleStatusAsync.valueOrNull == BleConnectionStatus.connected;

    return Scaffold(
      backgroundColor: const Color(0xFF0F141E),
      appBar: AppBar(
        backgroundColor: const Color(0xFF141A28),
        elevation: 0,
        title: const RowerRaceLogo(size: 32, fontSize: 18),
        actions: [
          // Bouton BLE Status
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: InkWell(
              onTap: _showBleScanner,
              borderRadius: BorderRadius.circular(20),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: isBleConnected
                      ? Colors.greenAccent.withOpacity(0.15)
                      : Colors.redAccent.withOpacity(0.15),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: isBleConnected ? Colors.greenAccent : Colors.redAccent,
                    width: 1.2,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isBleConnected ? Icons.bluetooth_connected : Icons.bluetooth_disabled,
                      color: isBleConnected ? Colors.greenAccent : Colors.redAccent,
                      size: 16,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      isBleConnected
                          ? (bleDeviceName ?? i18n.t('home_ble_default_name'))
                          : i18n.t('ble_disconnected'),
                      style: TextStyle(
                        color: isBleConnected ? Colors.greenAccent : Colors.redAccent,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: () async {
            await ref.read(authControllerProvider.notifier).refreshProfile();
            ref.invalidate(_homeSummaryProvider);
          },
          color: Colors.cyanAccent,
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Carte Compte (Pseudo + dernière course + rappel d'activité)
                _buildUserBanner(context, authState, summaryAsync, currentLang),
                const SizedBox(height: 8),

                // Carte Classement général sous la carte compte
                _buildLeaderboardCard(context, authState, summaryAsync),
                const SizedBox(height: 14),

                // Avertissement BLE si non connecté
                if (!isBleConnected) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: Colors.amber.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.amberAccent.withOpacity(0.4)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.info_outline, color: Colors.amberAccent, size: 20),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            i18n.t('home_ble_prompt'),
                            style: TextStyle(color: Colors.amber.shade100, fontSize: 12),
                          ),
                        ),
                        TextButton(
                          onPressed: _showBleScanner,
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          child: Text(
                            i18n.t('home_btn_scan'),
                            style: const TextStyle(
                              color: Colors.cyanAccent,
                              fontWeight: FontWeight.bold,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                ],

                Text(
                  i18n.t('home_section_race'),
                  style: const TextStyle(
                    color: Colors.white54,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.4,
                  ),
                ),
                const SizedBox(height: 8),

                // Carte 1 : Course Publique
                _ActionCard(
                  title: i18n.t('home_card_public_title'),
                  subtitle: i18n.t('home_card_public_sub'),
                  icon: Icons.flash_on,
                  accentColor: Colors.cyanAccent,
                  isLoading: _isJoiningPublic,
                  onTap: _joinPublicRace,
                ),
                const SizedBox(height: 8),

                // Carte 2 : Rejoindre un Salon Privé (Code PIN)
                _ActionCard(
                  title: i18n.t('home_card_join_pin_title'),
                  subtitle: i18n.t('home_card_join_pin_sub'),
                  icon: Icons.vpn_key,
                  accentColor: Colors.purpleAccent,
                  onTap: _showPrivateRoomPin,
                ),
                const SizedBox(height: 8),

                // Carte 3 : Créer un Salon Privé (Solo, Duel Bot, Duel 1v1, Multi)
                _ActionCard(
                  title: i18n.t('home_card_create_room_title'),
                  subtitle: i18n.t('home_card_create_room_sub'),
                  icon: Icons.add_circle_outline,
                  accentColor: Colors.tealAccent,
                  onTap: _openCreatePrivateRoom,
                ),
                const SizedBox(height: 8),

                // Carte 4 : Mode Hors-Ligne (Cockpit)
                _ActionCard(
                  title: i18n.t('home_card_offline_title'),
                  subtitle: i18n.t('home_card_offline_sub'),
                  icon: Icons.speed,
                  accentColor: Colors.amberAccent,
                  onTap: _joinOfflineCockpit,
                ),
                const SizedBox(height: 8),
                // Accès rapide à l'historique des séances hors-ligne
                Consumer(
                  builder: (ctx, ref, _) {
                    final count = ref.watch(offlineHistoryProvider).length;
                    return OutlinedButton.icon(
                      onPressed: () => showOfflineHistorySheet(context),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.amberAccent,
                        side: BorderSide(color: Colors.amberAccent.withOpacity(0.4)),
                        backgroundColor: const Color(0xFF141A28),
                        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      icon: const Icon(Icons.history, size: 16),
                      label: Text(
                        i18n.t('home_btn_offline_history', {'count': count}),
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.7,
                        ),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 14),

                Text(
                  i18n.t('home_section_account'),
                  style: const TextStyle(
                    color: Colors.white54,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.4,
                  ),
                ),
                const SizedBox(height: 8),

                // Carte 5 : Abonnement & Offres (3 offres identiques au frontweb)
                _ActionCard(
                  title: i18n.t('home_card_subscription_title'),
                  subtitle: _subscriptionCardSubtitle(
                    authState.valueOrNull,
                    i18n,
                  ),
                  icon: Icons.workspace_premium,
                  accentColor: Colors.amberAccent,
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const SubscriptionScreen()),
                  ),
                ),
                const SizedBox(height: 8),

                // Carte 6 : Conditions d'utilisation & RGPD
                _ActionCard(
                  title: i18n.t('legal_card_title'),
                  subtitle: i18n.t('legal_card_sub'),
                  icon: Icons.gavel_rounded,
                  accentColor: Colors.lightBlueAccent,
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const LegalTermsScreen()),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _subscriptionCardSubtitle(UserProfile? user, I18nNotifier i18n) {
    if (user == null) {
      return i18n.t('home_sub_tier_guest');
    }
    final tier = user.subscriptionTier.toLowerCase().trim();
    if (tier == 'club_elite' || tier == 'premium' || tier == 'pro' || tier == 'elite_pro') {
      return i18n.t('home_sub_tier_elite');
    }
    if (tier == 'competitor' || tier == 'intermediate' || tier == 'standard' || tier == 'club') {
      return i18n.t('home_sub_tier_competitor');
    }
    return i18n.t('home_sub_tier_free');
  }

  String _formatDateShort(DateTime dt) {
    final d = dt.day.toString().padLeft(2, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final y = dt.year.toString();
    return '$d/$m/$y';
  }

  String _formatRank(int? rank, String lang) {
    if (rank == null || rank <= 0) return '—';
    if (lang == 'fr') {
      return rank == 1 ? '1er' : '${rank}e';
    }
    return '#$rank';
  }

  Widget _buildUserBanner(
    BuildContext context,
    AsyncValue<UserProfile?> authAsync,
    AsyncValue<_HomeSummaryData> summaryAsync,
    String currentLang,
  ) {
    final i18n = ref.read(i18nProvider.notifier);
    final user = authAsync.valueOrNull;
    final isLoggedIn = user != null;
    final displayName = user?.displayPseudo ?? i18n.t('home_not_logged_in');
    final lastRace = summaryAsync.valueOrNull?.lastRace;
    final isSummaryLoading = summaryAsync.isLoading;

    String? lastRaceLine;
    int daysInactive = 0;
    if (isLoggedIn) {
      if (lastRace != null) {
        final dateStr = _formatDateShort(lastRace.date);
        final rankStr = _formatRank(lastRace.rank, currentLang);
        final distStr = '${lastRace.distanceMeters.round()} m';
        lastRaceLine = i18n.t('home_last_race', {
          'date': dateStr,
          'rank': rankStr,
          'distance': distStr,
        });
        daysInactive = lastRace.daysSince;
      } else if (!isSummaryLoading) {
        lastRaceLine = i18n.t('home_no_race_yet');
      }
    }

    return Material(
      color: const Color(0xFF141A28),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: isLoggedIn
            ? () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const AccountScreen()),
                )
            : () => LoginModal.show(context),
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isLoggedIn ? Colors.cyanAccent.withOpacity(0.25) : Colors.white10,
            ),
          ),
          child: Row(
            children: [
              CircleAvatar(
                radius: 20,
                backgroundColor: (isLoggedIn ? Colors.cyanAccent : Colors.grey).withOpacity(0.2),
                child: Icon(
                  isLoggedIn ? Icons.person : Icons.person_outline,
                  color: isLoggedIn ? Colors.cyanAccent : Colors.white54,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      displayName,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 2),
                    if (!isLoggedIn)
                      Text(
                        i18n.t('home_banner_guest_sub'),
                        style: const TextStyle(
                          color: Colors.white54,
                          fontSize: 11.5,
                        ),
                      )
                    else ...[
                      Text(
                        lastRaceLine ?? i18n.t('home_banner_logged_in_sub'),
                        style: TextStyle(
                          color: lastRace != null
                              ? Colors.cyanAccent.withOpacity(0.9)
                              : Colors.white54,
                          fontSize: 11.5,
                          fontWeight: lastRace != null ? FontWeight.w600 : FontWeight.normal,
                        ),
                      ),
                      if (lastRace != null && daysInactive >= 3) ...[
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            const Icon(
                              Icons.notifications_active_outlined,
                              color: Colors.amberAccent,
                              size: 13,
                            ),
                            const SizedBox(width: 5),
                            Expanded(
                              child: Text(
                                i18n.t('home_inactivity_reminder', {'days': daysInactive}),
                                style: const TextStyle(
                                  color: Colors.amberAccent,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ],
                ),
              ),
              if (isLoggedIn) ...[
                IconButton(
                  tooltip: i18n.t('home_tooltip_customize_kayak'),
                  onPressed: () => KayakCustomizerModal.show(context),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                  icon: const Icon(Icons.kayaking, color: Colors.cyanAccent, size: 20),
                ),
                const Icon(Icons.chevron_right, color: Colors.white54, size: 18),
              ] else
                OutlinedButton(
                  onPressed: () => LoginModal.show(context),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Colors.cyanAccent),
                    foregroundColor: Colors.cyanAccent,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  child: Text(
                    i18n.t('login').toUpperCase(),
                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLeaderboardCard(
    BuildContext context,
    AsyncValue<UserProfile?> authAsync,
    AsyncValue<_HomeSummaryData> summaryAsync,
  ) {
    final i18n = ref.read(i18nProvider.notifier);
    final user = authAsync.valueOrNull;
    final summary = summaryAsync.valueOrNull;
    final rank = summary?.generalRank;
    final total = summary?.totalRankedPlayers ?? 0;

    final String subtitle;
    if (user == null) {
      subtitle = i18n.t('home_leaderboard_guest');
    } else if (summaryAsync.isLoading && summary == null) {
      subtitle = '...';
    } else if (rank != null && total > 0) {
      subtitle = i18n.t('home_leaderboard_rank', {'rank': rank, 'total': total});
    } else {
      subtitle = i18n.t('home_leaderboard_unranked');
    }

    return InkWell(
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const LeaderboardScreen()),
      ),
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: const Color(0xFF141A28),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.amberAccent.withOpacity(0.32), width: 1.1),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.amberAccent.withOpacity(0.12),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(Icons.emoji_events, color: Colors.amberAccent, size: 22),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          i18n.t('home_leaderboard_title'),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 0.7,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (user != null) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.amberAccent.withOpacity(0.15),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: Colors.amberAccent.withOpacity(0.35)),
                          ),
                          child: Text(
                            '${user.league.badgeEmoji} ${user.league.displayName} • ${i18n.t('home_leaderboard_points', {'points': user.leaguePoints})}',
                            style: const TextStyle(
                              color: Colors.amberAccent,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 11.5,
                      height: 1.2,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            const Icon(Icons.arrow_forward_ios, color: Colors.white38, size: 14),
          ],
        ),
      ),
    );
  }
}

class _ActionCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final Color accentColor;
  final VoidCallback onTap;
  final bool isLoading;
  final IconData trailingIcon;

  const _ActionCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.accentColor,
    required this.onTap,
    this.isLoading = false,
    this.trailingIcon = Icons.arrow_forward_ios,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: isLoading ? null : onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: const Color(0xFF141A28),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: accentColor.withOpacity(0.3), width: 1.1),
          boxShadow: [
            BoxShadow(
              color: accentColor.withOpacity(0.04),
              blurRadius: 8,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: accentColor.withOpacity(0.12),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, color: accentColor, size: 22),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.7,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white60,
                      fontSize: 11.5,
                      height: 1.2,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (isLoading)
              SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2, color: accentColor),
              )
            else
              Icon(trailingIcon, color: Colors.white38, size: 14),
          ],
        ),
      ),
    );
  }
}

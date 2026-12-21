import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/localization/i18n_service.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/realtime_socket_service.dart';
import '../../../core/storage/secure_storage_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/rower_race_logo.dart';
import '../../account/screens/account_screen.dart';
import '../../account/screens/leaderboard_screen.dart';
import '../../account/screens/statistics_screen.dart';
import '../../account/screens/subscription_screen.dart';
import '../../auth/controllers/auth_controller.dart';
import '../../auth/models/user_profile.dart';
import '../../auth/widgets/claim_code_modal.dart';
import '../../auth/widgets/login_modal.dart';
import '../../ble/models/rowing_metrics.dart';
import '../../ble/services/ble_ftms_service.dart';
import '../../ble/widgets/ble_scanner_sheet.dart';
import '../../private_rooms/screens/private_room_manager_screen.dart';
import '../../race/controllers/race_controller.dart';
import '../../race/models/race_session_state.dart';
import '../../race/screens/race_screen.dart';
import '../../race/services/offline_history_service.dart';
import '../../race/widgets/offline_history_sheet.dart';

class _HomeRaceSummaryItem {
  final DateTime date;
  final int? rank;
  final double distanceMeters;

  const _HomeRaceSummaryItem({
    required this.date,
    required this.rank,
    required this.distanceMeters,
  });
}

class _HomeLeaderboardEntry {
  final int rank;
  final String id;
  final String login;
  final LeagueTier league;
  final int points;

  const _HomeLeaderboardEntry({
    required this.rank,
    required this.id,
    required this.login,
    required this.league,
    required this.points,
  });
}

class _HomeSummaryData {
  final int? generalRank;
  final int totalRankedPlayers;
  final _HomeLeaderboardEntry? currentUserEntry;
  final List<_HomeLeaderboardEntry> top10Players;
  final List<_HomeRaceSummaryItem> recentRaces;

  const _HomeSummaryData({
    this.generalRank,
    this.totalRankedPlayers = 0,
    this.currentUserEntry,
    this.top10Players = const [],
    this.recentRaces = const [],
  });
}

final _homeSummaryProvider = FutureProvider.autoDispose<_HomeSummaryData>((ref) async {
  final user = ref.watch(authControllerProvider).valueOrNull;
  final api = ref.read(apiClientProvider);

  int? generalRank;
  int totalRankedPlayers = 0;
  _HomeLeaderboardEntry? currentUserEntry;
  final top10Players = <_HomeLeaderboardEntry>[];
  final recentRaces = <_HomeRaceSummaryItem>[];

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
        final uid = user?.id.toLowerCase() ?? '';
        final ulogin = user?.login.toLowerCase() ?? '';
        final upseudo = user?.displayPseudo.toLowerCase() ?? '';

        for (var i = 0; i < rawList.length; i++) {
          final item = rawList[i];
          if (item is! Map) continue;

          final pid = item['id']?.toString() ?? '';
          final plogin = item['login']?.toString() ?? item['name']?.toString() ?? ref.read(i18nProvider.notifier).t('room_default_rower');
          final rawPts = item['points'] ?? item['leaguePoints'] ?? 0;
          final pts = rawPts is num ? rawPts.toInt() : (int.tryParse(rawPts.toString()) ?? 0);
          final league = LeagueTier.fromString(
            item['currentLeague']?.toString() ?? item['league']?.toString(),
          );
          final entry = _HomeLeaderboardEntry(
            rank: i + 1,
            id: pid,
            login: plogin,
            league: league,
            points: pts,
          );

          if (i < 10) {
            top10Players.add(entry);
          }

          if (user != null && currentUserEntry == null) {
            final pidLow = pid.toLowerCase();
            final ploginLow = plogin.toLowerCase();
            if (pidLow == uid || ploginLow == ulogin || ploginLow == upseudo) {
              generalRank = i + 1;
              currentUserEntry = entry;
            }
          }
        }
      }
    }

    final statsRes = await statsFuture;
    if (statsRes != null && statsRes.statusCode == 200 && statsRes.data is Map) {
      final rawActivities = statsRes.data['activities'];
      if (rawActivities is List && rawActivities.isNotEmpty) {
        for (final item in rawActivities) {
          if (item is Map) {
            final dt = DateTime.tryParse(item['createdAt']?.toString() ?? '')?.toLocal();
            if (dt == null) continue;
            final rawRank = item['finalRank'];
            final rank = rawRank is num ? rawRank.toInt() : int.tryParse(rawRank?.toString() ?? '');
            final rawNet = item['netDistance'] ?? item['targetDistance'];
            final dist = rawNet is num
                ? rawNet.toDouble()
                : (double.tryParse(rawNet?.toString() ?? '') ?? 0.0);
            recentRaces.add(
              _HomeRaceSummaryItem(
                date: dt,
                rank: (rank != null && rank > 0) ? rank : null,
                distanceMeters: dist,
              ),
            );
          }
        }
        recentRaces.sort((a, b) => b.date.compareTo(a.date));
        if (recentRaces.length > 10) {
          recentRaces.removeRange(10, recentRaces.length);
        }
      }
    }
  } catch (_) {
    // Non-blocking on home screen
  }

  return _HomeSummaryData(
    generalRank: generalRank,
    totalRankedPlayers: totalRankedPlayers,
    currentUserEntry: currentUserEntry,
    top10Players: top10Players,
    recentRaces: recentRaces,
  );
});

/// Écran d'accueil mobile structuré en 3 onglets : Courses, Ligue, Profil.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  int _currentTab = 0;
  bool _isJoiningPublic = false;
  bool _isAutoRedirectingPublic = false;
  StreamSubscription<Map<String, dynamic>>? _publicJoinSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final socket = ref.read(realtimeSocketServiceProvider);
      socket.connect();
      _publicJoinSub = socket.publicParticipantJoinedStream.listen(_onGlobalPublicParticipantJoined);
    });
  }

  @override
  void dispose() {
    _publicJoinSub?.cancel();
    super.dispose();
  }

  Future<void> _onGlobalPublicParticipantJoined(Map<String, dynamic> data) async {
    if (!mounted || _isAutoRedirectingPublic) return;
    final user = ref.read(authControllerProvider).valueOrNull;
    final storage = ref.read(secureStorageServiceProvider);
    final storedToken = (await storage.getDeviceToken()) ?? '';
    final storedUserId = (await storage.getUserId()) ?? '';
    final evToken = data['deviceToken']?.toString() ?? '';
    final evUserId = data['userId']?.toString() ?? '';
    final evRaceId = data['raceId']?.toString() ?? '';

    final isDeviceMatch = storedToken.isNotEmpty && evToken.isNotEmpty && storedToken == evToken;
    final isUserMatch = (user != null &&
            evUserId.isNotEmpty &&
            (evUserId.toLowerCase() == user.id.toLowerCase() ||
                evUserId.toLowerCase() == user.login.toLowerCase())) ||
        (storedUserId.isNotEmpty && evUserId.toLowerCase() == storedUserId.toLowerCase());

    if (!isDeviceMatch && !isUserMatch) return;
    if (evRaceId.isEmpty) return;
    if (!mounted) return;

    // Éviter une double redirection si l'utilisateur est déjà sur cette course
    final currentRaceState = ref.read(raceControllerProvider);
    if (currentRaceState.raceId == evRaceId && currentRaceState.phase != RacePhase.idle) {
      return;
    }

    _isAutoRedirectingPublic = true;
    try {
      await ref.read(raceControllerProvider.notifier).joinPublicRace();
      if (!mounted) return;
      final raceState = ref.read(raceControllerProvider);
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (context) => RaceScreen(
            mode: RaceEntryMode.publicRace,
            roomId: raceState.raceId.isNotEmpty ? raceState.raceId : evRaceId,
            targetDistance: raceState.targetDistance.toDouble(),
          ),
        ),
      );
    } catch (_) {
      // Silencieux : l'utilisateur peut toujours rejoindre manuellement depuis l'accueil
    } finally {
      _isAutoRedirectingPublic = false;
    }
  }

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
    if (!mounted) return;

    final result = await ClaimCodeModal.showWithResult(context);
    if (result == null || !mounted) return;

    if (!result.isImmediate || result.openWaitingList) {
      final i18n = ref.read(i18nProvider.notifier);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(i18n.t('auth_claim_scheduled_added_title')),
          backgroundColor: AppColors.cyan,
        ),
      );
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => const PrivateRoomManagerScreen(initialTabIndex: 2),
        ),
      );
      return;
    }

    if (!await _ensureBleConnected()) return;
    if (!mounted) return;

    ref.read(raceControllerProvider.notifier).setupFromPrivateRoom(result.payload);
    final target = result.targetDistance > 0 ? result.targetDistance.toDouble() : 2000.0;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => RaceScreen(
          mode: RaceEntryMode.privateRoom,
          roomId: result.roomId.isNotEmpty ? result.roomId : 'salon',
          targetDistance: target,
        ),
      ),
    );
  }

  Future<void> _joinPublicRace() async {
    if (_isJoiningPublic) return;
    if (!await _ensureAuthenticated()) return;
    if (!await _ensureBleConnected()) return;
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

  Future<void> _refreshHome() async {
    await ref.read(authControllerProvider.notifier).refreshProfile();
    ref.invalidate(_homeSummaryProvider);
  }

  @override
  Widget build(BuildContext context) {
    final currentLang = ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);

    return Scaffold(
      backgroundColor: const Color(0xFF0F141E),
      body: IndexedStack(
        index: _currentTab,
        children: [
          _buildRacesTab(context, currentLang, i18n),
          _buildLeagueTab(context, i18n),
          const AccountScreen(embedded: true),
        ],
      ),
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: _currentTab,
        onTap: (index) => setState(() => _currentTab = index),
        backgroundColor: const Color(0xFF141A28),
        selectedItemColor: AppColors.cyan,
        unselectedItemColor: Colors.white54,
        type: BottomNavigationBarType.fixed,
        selectedLabelStyle: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800),
        unselectedLabelStyle: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
        items: [
          BottomNavigationBarItem(
            icon: const Icon(Icons.directions_boat_outlined),
            activeIcon: const Icon(Icons.directions_boat),
            label: i18n.t('nav_races'),
          ),
          BottomNavigationBarItem(
            icon: const Icon(Icons.emoji_events_outlined),
            activeIcon: const Icon(Icons.emoji_events),
            label: i18n.t('nav_league'),
          ),
          BottomNavigationBarItem(
            icon: const Icon(Icons.person_outline),
            activeIcon: const Icon(Icons.person),
            label: i18n.t('nav_profile'),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // ONGLET 1 : COURSES (Cockpit d'action rapide sans empilement)
  // ---------------------------------------------------------------------------
  Widget _buildRacesTab(BuildContext context, String currentLang, I18nNotifier i18n) {
    final authState = ref.watch(authControllerProvider);
    final summaryAsync = ref.watch(_homeSummaryProvider);
    final bleStatusAsync = ref.watch(bleConnectionStatusProvider);
    final bleDeviceName = ref.watch(connectedDeviceNameProvider);

    final isBleConnected = bleStatusAsync.valueOrNull == BleConnectionStatus.connected;
    final user = authState.valueOrNull;

    return Scaffold(
      backgroundColor: const Color(0xFF0F141E),
      appBar: AppBar(
        backgroundColor: const Color(0xFF141A28),
        elevation: 0,
        centerTitle: false,
        title: const RowerRaceLogo(size: 30, fontSize: 17),
        actions: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: InkWell(
              onTap: _showBleScanner,
              borderRadius: BorderRadius.circular(20),
              child: Container(
                constraints: const BoxConstraints(maxWidth: 165),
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
                      size: 15,
                    ),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        isBleConnected
                            ? (bleDeviceName ?? i18n.t('home_ble_default_name'))
                            : i18n.t('ble_disconnected'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: isBleConnected ? Colors.greenAccent : Colors.redAccent,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                        ),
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
        top: false,
        child: RefreshIndicator(
          onRefresh: _refreshHome,
          color: AppColors.cyan,
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 1. Bandeau utilisateur & forfait (1 ligne compacte)
                _buildCompactUserBanner(context, user, i18n),
                const SizedBox(height: 14),

                // 2. Carte Héros : Course Publique
                _buildPublicRaceHeroCard(i18n),
                const SizedBox(height: 10),

                // 3. Grille 2 colonnes : Rejoindre (PIN) | Créer un salon
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: _CompactGridCard(
                          title: i18n.t('home_pin_short_title'),
                          subtitle: i18n.t('home_pin_short_sub'),
                          icon: Icons.vpn_key,
                          accentColor: Colors.purpleAccent,
                          onTap: _showPrivateRoomPin,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _CompactGridCard(
                          title: i18n.t('home_create_short_title'),
                          subtitle: i18n.t('home_create_short_sub'),
                          icon: Icons.add_circle_outline,
                          accentColor: Colors.tealAccent,
                          onTap: _openCreatePrivateRoom,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),

                // 4. Tuile Hors-Ligne fusionnée (1 ligne)
                _buildMergedOfflineTile(context, i18n),

                // 5. Carrousel horizontal « Dernières courses »
                if (user != null) ...[
                  const SizedBox(height: 18),
                  _buildRecentRacesSection(context, summaryAsync, currentLang, i18n),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _tierPillLabel(UserProfile? user, I18nNotifier i18n) {
    if (user == null) return i18n.t('home_tier_pill_free');
    final tier = user.subscriptionTier.toLowerCase().trim();
    if (tier == 'club_elite' || tier == 'premium' || tier == 'pro' || tier == 'elite_pro') {
      return i18n.t('home_tier_pill_elite');
    }
    if (tier == 'competitor' || tier == 'intermediate' || tier == 'standard' || tier == 'club') {
      return i18n.t('home_tier_pill_competitor');
    }
    return i18n.t('home_tier_pill_free');
  }

  Widget _buildCompactUserBanner(
    BuildContext context,
    UserProfile? user,
    I18nNotifier i18n,
  ) {
    final isLoggedIn = user != null;
    final displayName = user?.displayPseudo ?? i18n.t('home_not_logged_in');
    final tierLabel = _tierPillLabel(user, i18n);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF141A28),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isLoggedIn ? AppColors.cyan.withOpacity(0.25) : Colors.white12,
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: () {
                if (isLoggedIn) {
                  setState(() => _currentTab = 2);
                } else {
                  LoginModal.show(context);
                }
              },
              borderRadius: BorderRadius.circular(10),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 16,
                    backgroundColor:
                        (isLoggedIn ? AppColors.cyan : Colors.grey).withOpacity(0.18),
                    child: Icon(
                      isLoggedIn ? Icons.person : Icons.person_outline,
                      color: isLoggedIn ? AppColors.cyan : Colors.white60,
                      size: 18,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          InkWell(
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const SubscriptionScreen()),
            ),
            borderRadius: BorderRadius.circular(20),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: Colors.amberAccent.withOpacity(0.15),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: Colors.amberAccent.withOpacity(0.55)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('★', style: TextStyle(color: Colors.amberAccent, fontSize: 12)),
                  const SizedBox(width: 4),
                  Text(
                    tierLabel,
                    style: const TextStyle(
                      color: Colors.amberAccent,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPublicRaceHeroCard(I18nNotifier i18n) {
    return InkWell(
      onTap: _isJoiningPublic ? null : _joinPublicRace,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF0E2E3E), Color(0xFF141A28)],
          ),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.cyan.withOpacity(0.45), width: 1.3),
          boxShadow: [
            BoxShadow(
              color: AppColors.cyan.withOpacity(0.08),
              blurRadius: 14,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: AppColors.cyan.withOpacity(0.16),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: AppColors.cyan.withOpacity(0.5)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: const BoxDecoration(
                          color: Colors.greenAccent,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        i18n.t('home_live_badge'),
                        style: const TextStyle(
                          color: AppColors.cyan,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.8,
                        ),
                      ),
                    ],
                  ),
                ),
                const Spacer(),
                const Icon(Icons.flash_on, color: AppColors.cyan, size: 22),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              i18n.t('home_card_public_title'),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 17,
                fontWeight: FontWeight.w900,
                letterSpacing: 0.6,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              i18n.t('home_card_public_sub'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 12.5,
                height: 1.3,
              ),
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: _isJoiningPublic ? null : _joinPublicRace,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.cyan,
                  foregroundColor: AppColors.background,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: _isJoiningPublic
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AppColors.background,
                        ),
                      )
                    : const Icon(Icons.play_arrow_rounded, size: 20),
                label: Text(
                  i18n.t('home_btn_join_regatta'),
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.4,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMergedOfflineTile(BuildContext context, I18nNotifier i18n) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF141A28),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.amberAccent.withOpacity(0.32)),
      ),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: InkWell(
                onTap: _joinOfflineCockpit,
                borderRadius: const BorderRadius.horizontal(left: Radius.circular(14)),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(7),
                        decoration: BoxDecoration(
                          color: Colors.amberAccent.withOpacity(0.14),
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: const Icon(Icons.speed, color: Colors.amberAccent, size: 18),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          i18n.t('home_offline_merged_title'),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Container(width: 1, color: Colors.white12),
            Consumer(
              builder: (ctx, ref, _) {
                final count = ref.watch(offlineHistoryProvider).length;
                return InkWell(
                  onTap: () => showOfflineHistorySheet(context),
                  borderRadius: const BorderRadius.horizontal(right: Radius.circular(14)),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 11),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.history, color: Colors.amberAccent, size: 15),
                        const SizedBox(width: 5),
                        Text(
                          i18n.t('home_offline_history_badge', {'count': count}),
                          style: const TextStyle(
                            color: Colors.amberAccent,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(width: 2),
                        const Icon(Icons.chevron_right, color: Colors.amberAccent, size: 16),
                      ],
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRecentRacesSection(
    BuildContext context,
    AsyncValue<_HomeSummaryData> summaryAsync,
    String currentLang,
    I18nNotifier i18n,
  ) {
    final races = summaryAsync.valueOrNull?.recentRaces ?? const <_HomeRaceSummaryItem>[];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          i18n.t('home_recent_races_title'),
          style: const TextStyle(
            color: Colors.white70,
            fontSize: 13,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.4,
          ),
        ),
        const SizedBox(height: 8),
        if (summaryAsync.isLoading && summaryAsync.valueOrNull == null)
          const SizedBox(
            height: 82,
            child: Center(
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.cyan),
              ),
            ),
          )
        else if (races.isEmpty)
          InkWell(
            onTap: _joinPublicRace,
            borderRadius: BorderRadius.circular(12),
            child: Container(
              height: 62,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: const Color(0xFF141A28),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.white10),
              ),
              child: Row(
                children: [
                  const Icon(Icons.rowing, color: Colors.white38, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      i18n.t('home_recent_races_empty'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white54, fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          )
        else
          SizedBox(
            height: 82,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              itemCount: races.length,
              itemBuilder: (context, index) {
                final item = races[index];
                final rankStr = _formatRank(item.rank, currentLang);
                final distStr = '${item.distanceMeters.round()} m';
                final dateStr = _formatDateShort(item.date);

                return Container(
                  width: 142,
                  margin: EdgeInsets.only(right: index == races.length - 1 ? 0 : 10),
                  child: Material(
                    color: const Color(0xFF141A28),
                    borderRadius: BorderRadius.circular(12),
                    child: InkWell(
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const StatisticsScreen()),
                      ),
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppColors.cyan.withOpacity(0.22)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  rankStr,
                                  style: TextStyle(
                                    color: item.rank == 1 ? Colors.amberAccent : AppColors.cyan,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                                Text(
                                  distStr,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                            Text(
                              dateStr,
                              style: const TextStyle(
                                color: Colors.white54,
                                fontSize: 11.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // ONGLET 2 : LIGUE (Top 10 + Ellipse '• • •' + Position du joueur)
  // ---------------------------------------------------------------------------
  Widget _buildLeagueTab(BuildContext context, I18nNotifier i18n) {
    final user = ref.watch(authControllerProvider).valueOrNull;
    final summaryAsync = ref.watch(_homeSummaryProvider);
    final summary = summaryAsync.valueOrNull;

    return Scaffold(
      backgroundColor: const Color(0xFF0F141E),
      appBar: AppBar(
        backgroundColor: const Color(0xFF141A28),
        elevation: 0,
        centerTitle: false,
        title: Text(
          i18n.t('league_tab_title'),
          style: const TextStyle(
            color: Colors.white,
            fontSize: 17,
            fontWeight: FontWeight.w900,
          ),
        ),
        actions: [
          TextButton.icon(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const LeaderboardScreen()),
            ),
            icon: const Icon(Icons.open_in_new, size: 15, color: AppColors.cyan),
            label: Text(
              i18n.t('league_tab_full_btn'),
              style: const TextStyle(
                color: AppColors.cyan,
                fontSize: 12,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: RefreshIndicator(
          onRefresh: _refreshHome,
          color: AppColors.cyan,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
            children: [
              // En-tête de la ligue actuelle
              if (user != null)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    color: const Color(0xFF141A28),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: Colors.amberAccent.withOpacity(0.38)),
                  ),
                  child: Row(
                    children: [
                      Text(
                        user.league.badgeEmoji,
                        style: const TextStyle(fontSize: 24),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          i18n.t('account_league_summary', {
                            'emoji': '',
                            'league': i18n.t(user.league.i18nKey),
                            'points': user.leaguePoints,
                          }).trim(),
                          style: const TextStyle(
                            color: Colors.amberAccent,
                            fontSize: 14.5,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              else
                InkWell(
                  onTap: () => LoginModal.show(context),
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF141A28),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppColors.cyan.withOpacity(0.35)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.login, color: AppColors.cyan, size: 20),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            i18n.t('league_tab_guest_cta'),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const Icon(Icons.chevron_right, color: Colors.white54, size: 18),
                      ],
                    ),
                  ),
                ),

              const SizedBox(height: 16),
              Text(
                i18n.t('league_tab_top10'),
                style: const TextStyle(
                  color: Colors.white54,
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.2,
                ),
              ),
              const SizedBox(height: 8),

              if (summaryAsync.isLoading && summary == null)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 40),
                  child: Center(
                    child: CircularProgressIndicator(color: AppColors.cyan),
                  ),
                )
              else if (summary == null || summary.top10Players.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 32),
                  child: Center(
                    child: Text(
                      i18n.t('acct_lb_empty'),
                      style: const TextStyle(color: Colors.white54),
                    ),
                  ),
                )
              else ...[
                for (final entry in summary.top10Players)
                  _LeaguePlayerRow(
                    entry: entry,
                    isCurrentUser: summary.currentUserEntry?.rank == entry.rank,
                  ),
                if (user != null && summary.currentUserEntry != null && summary.currentUserEntry!.rank > 10) ...[
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Center(
                      child: Text(
                        '•  •  •',
                        style: TextStyle(
                          color: Colors.white54,
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 3,
                        ),
                      ),
                    ),
                  ),
                  _LeaguePlayerRow(
                    entry: summary.currentUserEntry!,
                    isCurrentUser: true,
                  ),
                ] else if (user != null && summary.currentUserEntry == null) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF141A28),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.white12),
                    ),
                    child: Text(
                      i18n.t('league_tab_unranked'),
                      style: const TextStyle(color: Colors.white60, fontSize: 12),
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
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
}

class _CompactGridCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final Color accentColor;
  final VoidCallback onTap;

  const _CompactGridCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.accentColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFF141A28),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: accentColor.withOpacity(0.32), width: 1.1),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: accentColor.withOpacity(0.14),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: accentColor, size: 20),
              ),
              const SizedBox(height: 10),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                subtitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white60,
                  fontSize: 11.5,
                  height: 1.25,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LeaguePlayerRow extends StatelessWidget {
  final _HomeLeaderboardEntry entry;
  final bool isCurrentUser;

  const _LeaguePlayerRow({
    required this.entry,
    required this.isCurrentUser,
  });

  @override
  Widget build(BuildContext context) {
    final rankColor = entry.rank == 1
        ? Colors.amberAccent
        : entry.rank == 2
            ? Colors.grey.shade300
            : entry.rank == 3
                ? Colors.orange.shade300
                : Colors.white54;

    return Container(
      margin: const EdgeInsets.only(bottom: 7),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: isCurrentUser ? AppColors.cyan.withOpacity(0.12) : const Color(0xFF141A28),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isCurrentUser ? AppColors.cyan : Colors.white10,
          width: isCurrentUser ? 1.4 : 1,
        ),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 36,
            child: Text(
              '#${entry.rank}',
              style: TextStyle(
                color: isCurrentUser ? AppColors.cyan : rankColor,
                fontWeight: FontWeight.w900,
                fontSize: 13.5,
              ),
            ),
          ),
          Text(entry.league.badgeEmoji, style: const TextStyle(fontSize: 16)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              entry.login,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: isCurrentUser ? AppColors.cyan : Colors.white,
                fontWeight: FontWeight.w800,
                fontSize: 13.5,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '${entry.points} pts',
            style: TextStyle(
              color: isCurrentUser ? AppColors.cyan : Colors.white,
              fontWeight: FontWeight.w900,
              fontSize: 13.5,
            ),
          ),
        ],
      ),
    );
  }
}

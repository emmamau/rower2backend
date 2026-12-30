import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/i18n_service.dart';
import '../../../core/network/api_client.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/orientation_helper.dart';
import '../../auth/controllers/auth_controller.dart';
import '../../auth/models/user_profile.dart';
import '../../friends/models/friend_models.dart';
import '../../friends/services/friends_service.dart';
import '../../friends/widgets/friends_leaderboard_tab.dart';

class LeaderboardScreen extends ConsumerStatefulWidget {
  const LeaderboardScreen({super.key});

  @override
  ConsumerState<LeaderboardScreen> createState() => _LeaderboardScreenState();
}

class _LeaderboardScreenState extends ConsumerState<LeaderboardScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  String _selectedGender = 'all';
  String _selectedCategory = 'all';
  LeagueTier _activeGeneralLeague = LeagueTier.gold;

  bool _loadingGeneral = true;
  bool _loadingDuels = true;
  String? _errorGeneral;
  String? _errorDuels;

  List<Map<String, dynamic>> _generalPlayers = [];
  List<Map<String, dynamic>> _duelPlayers = [];
  final Map<String, RelationshipStatusItem> _friendStatuses = {};
  final Set<String> _busyFriendIds = {};

  @override
  void initState() {
    super.initState();
    OrientationHelper.enterFlexibleModal();
    _tabController = TabController(length: 3, vsync: this);
    _tabController.addListener(() {
      if (mounted) setState(() {});
    });
    _fetchAll();
  }

  @override
  void dispose() {
    _tabController.dispose();
    OrientationHelper.exitFlexibleModal();
    super.dispose();
  }

  Future<void> _fetchAll() async {
    await Future.wait([_fetchGeneral(), _fetchDuels()]);
  }

  Future<void> _fetchGeneral() async {
    final user = ref.read(authControllerProvider).valueOrNull;
    final targetLeague = user?.league ?? LeagueTier.gold;
    setState(() {
      _activeGeneralLeague = targetLeague;
      _loadingGeneral = true;
      _errorGeneral = null;
    });
    try {
      final res = await ref.read(apiClientProvider).getGeneralLeaderboard(
            gender: _selectedGender,
            ageCategory: _selectedCategory,
            league: targetLeague.name.toUpperCase(),
          );
      if (res.statusCode == 200 && res.data is Map) {
        final rawActive = res.data['activeLeague']?.toString();
        final rawList = res.data['players'] ?? res.data['leaderboard'] ?? [];
        final list = <Map<String, dynamic>>[];
        if (rawList is List) {
          for (final item in rawList) {
            if (item is Map) list.add(Map<String, dynamic>.from(item));
          }
        }
        if (mounted) {
          setState(() {
            if (rawActive != null && rawActive.isNotEmpty) {
              _activeGeneralLeague = LeagueTier.fromString(rawActive);
            } else {
              _activeGeneralLeague = targetLeague;
            }
            _generalPlayers = list;
            _loadingGeneral = false;
          });
          _refreshFriendStatuses(list);
        }
        return;
      }
      throw Exception(ref.read(i18nProvider.notifier).t('acct_err_http', {'code': res.statusCode}));
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorGeneral = e.toString().replaceFirst('Exception: ', '');
          _loadingGeneral = false;
        });
      }
    }
  }

  Future<void> _fetchDuels() async {
    setState(() {
      _loadingDuels = true;
      _errorDuels = null;
    });
    try {
      final res = await ref.read(apiClientProvider).getDuelLeaderboard(
            gender: _selectedGender,
            category: _selectedCategory,
          );
      if (res.statusCode == 200 && res.data is Map) {
        final rawList = res.data['players'] ?? [];
        final list = <Map<String, dynamic>>[];
        if (rawList is List) {
          for (final item in rawList) {
            if (item is Map) list.add(Map<String, dynamic>.from(item));
          }
        }
        if (mounted) {
          setState(() {
            _duelPlayers = list;
            _loadingDuels = false;
          });
          _refreshFriendStatuses(list);
        }
        return;
      }
      throw Exception(ref.read(i18nProvider.notifier).t('acct_err_http', {'code': res.statusCode}));
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorDuels = e.toString().replaceFirst('Exception: ', '');
          _loadingDuels = false;
        });
      }
    }
  }

  Future<void> _refreshFriendStatuses(List<Map<String, dynamic>> list) async {
    final isMember =
        ref.read(authControllerProvider.notifier).isAuthenticatedMember;
    if (!isMember || list.isEmpty) return;
    final ids = list
        .map((p) => (p['id'] ?? '').toString())
        .where((id) => id.isNotEmpty)
        .toSet()
        .take(100)
        .toList();
    if (ids.isEmpty) return;
    try {
      final map = await ref.read(friendsServiceProvider).getStatuses(ids);
      if (!mounted) return;
      setState(() => _friendStatuses.addAll(map));
    } catch (_) {}
  }

  Future<void> _sendFriendInvite(String userId) async {
    if (_busyFriendIds.contains(userId)) return;
    setState(() => _busyFriendIds.add(userId));
    try {
      final res = await ref.read(friendsServiceProvider).sendRequest(userId);
      if (!mounted) return;
      setState(() {
        _friendStatuses[userId] = RelationshipStatusItem(
          userId: userId,
          status: res.autoAccepted
              ? FriendRelationState.accepted
              : FriendRelationState.pendingSent,
          requestId: res.friendshipId,
          allowFriendRequests: true,
        );
      });
    } catch (e) {
      if (e.toString().contains('403') ||
          e.toString().contains('FRIEND_REQUESTS_DISABLED')) {
        if (mounted) {
          setState(() {
            _friendStatuses[userId] = RelationshipStatusItem(
              userId: userId,
              status: FriendRelationState.none,
              allowFriendRequests: false,
            );
          });
        }
      }
    } finally {
      if (mounted) setState(() => _busyFriendIds.remove(userId));
    }
  }

  Future<void> _acceptFriendInvite(String userId, String requestId) async {
    if (_busyFriendIds.contains(userId)) return;
    setState(() => _busyFriendIds.add(userId));
    try {
      await ref.read(friendsServiceProvider).acceptRequest(requestId);
      if (!mounted) return;
      setState(() {
        _friendStatuses[userId] = RelationshipStatusItem(
          userId: userId,
          status: FriendRelationState.accepted,
          requestId: requestId,
        );
      });
    } catch (_) {
    } finally {
      if (mounted) setState(() => _busyFriendIds.remove(userId));
    }
  }

  Widget _buildLeaderboardFriendAction(Map<String, dynamic> p, bool isMe) {
    final isMember =
        ref.read(authControllerProvider.notifier).isAuthenticatedMember;
    if (!isMember || isMe) return const SizedBox.shrink();
    final uid = (p['id'] ?? '').toString();
    if (uid.isEmpty) return const SizedBox.shrink();
    final info = _friendStatuses[uid];
    final state = info?.status ?? FriendRelationState.none;
    final allow = info?.allowFriendRequests ?? (p['allowFriendRequests'] != false);
    final busy = _busyFriendIds.contains(uid);

    if (state == FriendRelationState.accepted) {
      return const Padding(
        padding: EdgeInsets.only(right: 6),
        child: Icon(Icons.how_to_reg, size: 16, color: Colors.greenAccent),
      );
    }
    if (state == FriendRelationState.pendingSent) {
      return const Padding(
        padding: EdgeInsets.only(right: 6),
        child: Icon(Icons.hourglass_top, size: 16, color: Colors.white54),
      );
    }
    if (state == FriendRelationState.pendingReceived && info?.requestId != null) {
      return IconButton(
        padding: const EdgeInsets.only(right: 4),
        constraints: const BoxConstraints(),
        icon: const Icon(Icons.check_circle_outline,
            size: 18, color: Colors.greenAccent),
        onPressed: busy ? null : () => _acceptFriendInvite(uid, info!.requestId!),
      );
    }
    if (!allow) return const SizedBox.shrink();
    return IconButton(
      padding: const EdgeInsets.only(right: 4),
      constraints: const BoxConstraints(),
      icon: const Icon(Icons.person_add_alt_1, size: 18, color: AppColors.cyan),
      onPressed: busy ? null : () => _sendFriendInvite(uid),
    );
  }

  bool _isCurrentUser(Map<String, dynamic> player, UserProfile? user) {
    if (user == null) return false;
    final pid = player['id']?.toString().toLowerCase() ?? '';
    final plogin = player['login']?.toString().toLowerCase() ?? '';
    return pid == user.id.toLowerCase() ||
        plogin == user.login.toLowerCase() ||
        plogin == user.displayPseudo.toLowerCase();
  }

  @override
  Widget build(BuildContext context) {
    final lang = ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);
    final user = ref.watch(authControllerProvider).valueOrNull;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        elevation: 0,
        title: Text(
          i18n.t('acct_lb_title'),
          style: const TextStyle(fontWeight: FontWeight.w900),
        ),
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: AppColors.cyan,
          labelColor: AppColors.cyan,
          unselectedLabelColor: Colors.white54,
          labelStyle: const TextStyle(fontWeight: FontWeight.w800),
          tabs: [
            Tab(text: i18n.t('acct_lb_tab_general')),
            Tab(text: i18n.t('acct_lb_tab_duels')),
            Tab(
              text: lang == 'fr'
                  ? 'Amis'
                  : (lang == 'nl' ? 'Vrienden' : 'Friends'),
            ),
          ],
        ),
      ),
      body: Column(
        children: [
          _buildFiltersBar(i18n),
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                _buildList(
                  players: _generalPlayers,
                  loading: _loadingGeneral,
                  error: _errorGeneral,
                  isDuel: false,
                  user: user,
                  i18n: i18n,
                  onRefresh: _fetchGeneral,
                ),
                _buildList(
                  players: _duelPlayers,
                  loading: _loadingDuels,
                  error: _errorDuels,
                  isDuel: true,
                  user: user,
                  i18n: i18n,
                  onRefresh: _fetchDuels,
                ),
                const FriendsLeaderboardTab(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Color _leagueColor(LeagueTier tier) {
    switch (tier) {
      case LeagueTier.gold:
        return AppColors.leagueGold;
      case LeagueTier.silver:
        return AppColors.leagueSilver;
      case LeagueTier.bronze:
        return AppColors.leagueBronze;
    }
  }

  Widget _buildFiltersBar(I18nNotifier i18n) {
    final isDuelTab = _tabController.index == 1;
    final activeTier = _activeGeneralLeague;
    final tierColor = _leagueColor(activeTier);
    final genders = [
      ('all', i18n.t('acct_lb_all_genders')),
      ('M', i18n.t('acct_lb_men')),
      ('F', i18n.t('acct_lb_women')),
    ];
    final categories = [
      ('all', i18n.t('acct_lb_all_leagues')),
      ('U19', 'U19'),
      ('19-29', 'Senior'),
      ('30-39', 'Master A'),
      ('40-49', 'Master B'),
      ('50-59', 'Master C'),
      ('60+', 'Master D+'),
    ];

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: const BoxDecoration(
        color: Color(0xFF101624),
        border: Border(bottom: BorderSide(color: Colors.white10)),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            // Badge en lecture seule uniquement sur l'onglet Général (connecté = sa ligue, invité = Or).
            // L'onglet Duels affiche tous les duels indépendamment de la ligue.
            if (!isDuelTab)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                margin: const EdgeInsets.only(right: 10),
                decoration: BoxDecoration(
                  color: tierColor.withOpacity(0.18),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: tierColor.withOpacity(0.7)),
                ),
                child: Text(
                  '${activeTier.badgeEmoji} ${i18n.t(activeTier.i18nKey)}',
                  style: TextStyle(
                    color: tierColor,
                    fontSize: 12,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            for (final g in genders)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(
                  selected: _selectedGender == g.$1,
                  label: Text(g.$2),
                  labelStyle: TextStyle(
                    color: _selectedGender == g.$1 ? const Color(0xFF060D1D) : Colors.white70,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                  selectedColor: Colors.amberAccent,
                  backgroundColor: AppColors.surface,
                  onSelected: (_) {
                    setState(() => _selectedGender = g.$1);
                    _fetchAll();
                  },
                ),
              ),
            const SizedBox(width: 8),
            for (final c in categories)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(
                  selected: _selectedCategory == c.$1,
                  label: Text(c.$2),
                  labelStyle: TextStyle(
                    color: _selectedCategory == c.$1 ? const Color(0xFF060D1D) : Colors.white70,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                  selectedColor: AppColors.cyan,
                  backgroundColor: AppColors.surface,
                  onSelected: (_) {
                    setState(() => _selectedCategory = c.$1);
                    _fetchAll();
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildList({
    required List<Map<String, dynamic>> players,
    required bool loading,
    required String? error,
    required bool isDuel,
    required UserProfile? user,
    required I18nNotifier i18n,
    required Future<void> Function() onRefresh,
  }) {
    if (loading) {
      return const Center(child: CircularProgressIndicator(color: AppColors.cyan));
    }
    if (error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(error, style: const TextStyle(color: Colors.redAccent)),
            const SizedBox(height: 10),
            OutlinedButton(
              onPressed: onRefresh,
              child: Text(i18n.t('acct_lb_retry')),
            ),
          ],
        ),
      );
    }
    if (players.isEmpty) {
      return RefreshIndicator(
        onRefresh: onRefresh,
        child: ListView(
          children: [
            const SizedBox(height: 80),
            Center(
              child: Text(
                i18n.t('acct_lb_empty'),
                style: const TextStyle(color: Colors.white54),
              ),
            ),
          ],
        ),
      );
    }

    final myIndex = players.indexWhere((p) => _isCurrentUser(p, user));

    return RefreshIndicator(
      onRefresh: onRefresh,
      color: AppColors.cyan,
      child: ListView.builder(
        padding: EdgeInsets.fromLTRB(
          14,
          12,
          14,
          24 + MediaQuery.paddingOf(context).bottom,
        ),
        itemCount: players.length + (myIndex >= 0 ? 1 : 0),
        itemBuilder: (context, index) {
          if (myIndex >= 0 && index == 0) {
            final me = players[myIndex];
            return Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.cyan.withOpacity(0.12),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.cyan.withOpacity(0.5)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.my_location, color: AppColors.cyan, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      i18n.t('acct_lb_my_rank', {
                        'rank': myIndex + 1,
                        'total': players.length,
                      }),
                      style: const TextStyle(
                        color: AppColors.cyan,
                        fontWeight: FontWeight.w900,
                        fontSize: 13,
                      ),
                    ),
                  ),
                  Text(
                    isDuel
                        ? '${me['duelPoints'] ?? 0} pts'
                        : '${me['points'] ?? 0} pts',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ],
              ),
            );
          }

          final playerIndex = myIndex >= 0 ? index - 1 : index;
          final p = players[playerIndex];
          final rank = playerIndex + 1;
          final isMe = _isCurrentUser(p, user);
          final name = p['login']?.toString() ?? p['name']?.toString() ?? i18n.t('room_default_rower');
          final leagueTier = LeagueTier.fromString(p['currentLeague']?.toString() ?? p['league']?.toString());

          final rankColor = rank == 1
              ? Colors.amberAccent
              : rank == 2
                  ? Colors.grey.shade300
                  : rank == 3
                      ? Colors.orange.shade300
                      : Colors.white54;

          return Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: isMe ? AppColors.cyan.withOpacity(0.10) : AppColors.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: isMe ? AppColors.cyan : Colors.white10,
                width: isMe ? 1.5 : 1,
              ),
            ),
            child: Row(
              children: [
                SizedBox(
                  width: 34,
                  child: Text(
                    '#$rank',
                    style: TextStyle(
                      color: rankColor,
                      fontWeight: FontWeight.w900,
                      fontSize: 14,
                    ),
                  ),
                ),
                Text(leagueTier.badgeEmoji, style: const TextStyle(fontSize: 18)),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name + (isMe ? i18n.t('acct_lb_me_suffix') : ''),
                        style: TextStyle(
                          color: isMe ? AppColors.cyan : Colors.white,
                          fontWeight: FontWeight.w800,
                          fontSize: 14,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        isDuel
                            ? i18n.t('acct_duel_record_full', {
                          'won': p['duelsWon'] ?? 0,
                          'lost': p['duelsLost'] ?? 0,
                          'drawn': p['duelsDrawn'] ?? 0,
                        })
                            : i18n.t('acct_lb_races_wins', {
                                'races': p['totalRaces'] ?? 0,
                                'wins': p['totalWins'] ?? 0,
                              }),
                        style: const TextStyle(color: Colors.white54, fontSize: 11),
                      ),
                    ],
                  ),
                ),
                _buildLeaderboardFriendAction(p, isMe),
                Text(
                  isDuel ? '${p['duelPoints'] ?? 0} pts' : '${p['points'] ?? 0} pts',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w900,
                    fontSize: 14,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

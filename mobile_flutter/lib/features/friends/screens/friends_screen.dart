import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/i18n_service.dart';
import '../../../core/network/api_client.dart';
import '../../../core/theme/app_theme.dart';
import '../../private_rooms/screens/private_room_manager_screen.dart';
import '../models/friend_models.dart';
import '../services/friends_service.dart';

class FriendsScreen extends ConsumerStatefulWidget {
  final int initialTabIndex;

  const FriendsScreen({super.key, this.initialTabIndex = 0});

  @override
  ConsumerState<FriendsScreen> createState() => _FriendsScreenState();
}

class _FriendsScreenState extends ConsumerState<FriendsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final TextEditingController _searchController = TextEditingController();
  Timer? _searchDebounce;

  List<FriendListEntry> _friends = [];
  List<FriendRequestEntry> _received = [];
  List<FriendRequestEntry> _sent = [];
  List<FriendSearchResult> _searchResults = [];
  bool _isSearching = false;
  bool _hasSearched = false;
  bool _isLoading = true;
  String? _feedback;
  bool _isError = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 3,
      vsync: this,
      initialIndex: widget.initialTabIndex.clamp(0, 2),
    );
    _loadAll();
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _tabController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  bool get _isFr => ref.read(i18nProvider) == 'fr';

  String _tr(String fr, String en) => _isFr ? fr : en;

  Future<void> _loadAll() async {
    setState(() => _isLoading = true);
    try {
      final service = ref.read(friendsServiceProvider);
      final results = await Future.wait([
        service.getFriends(),
        service.getRequests(),
      ]);
      if (!mounted) return;
      final friends = results[0] as List<FriendListEntry>;
      final reqs = results[1]
          as ({List<FriendRequestEntry> received, List<FriendRequestEntry> sent});
      setState(() {
        _friends = friends;
        _received = reqs.received;
        _sent = reqs.sent;
        _isLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _onSearchChanged(String raw) {
    _searchDebounce?.cancel();
    final clean = raw.trim();
    if (clean.length < 2) {
      setState(() {
        _searchResults = [];
        _isSearching = false;
        _hasSearched = false;
      });
      return;
    }
    setState(() {
      _isSearching = true;
      _hasSearched = false;
    });
    _searchDebounce = Timer(const Duration(milliseconds: 300), () async {
      try {
        final results = await ref.read(friendsServiceProvider).searchUsers(clean);
        if (!mounted || _searchController.text.trim() != clean) return;
        setState(() {
          _searchResults = results;
          _isSearching = false;
          _hasSearched = true;
        });
      } catch (_) {
        if (!mounted) return;
        setState(() {
          _searchResults = [];
          _isSearching = false;
          _hasSearched = true;
        });
      }
    });
  }

  Future<void> _sendFromSearch(FriendSearchResult target) async {
    if (target.busy || !target.allowFriendRequests || target.relationshipStatus != FriendRelationState.none) {
      return;
    }
    setState(() {
      target.busy = true;
      _feedback = null;
      _isError = false;
    });
    try {
      final res = await ref.read(friendsServiceProvider).sendRequest(target.userId);
      if (!mounted) return;
      setState(() {
        target.busy = false;
        target.relationshipStatus = res.autoAccepted
            ? FriendRelationState.accepted
            : FriendRelationState.pendingSent;
        target.requestId = res.friendshipId;
        _isError = false;
        _feedback = res.autoAccepted
            ? _tr('Demande réciproque : vous êtes maintenant amis !',
                'Mutual request: you are now friends!')
            : _tr('Demande envoyée à ${target.name}.',
                'Friend request sent to ${target.name}.');
      });
      await _loadAll();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        target.busy = false;
        _isError = true;
        _feedback = ApiClient.extractUserFriendlyError(
          e,
          tr: (k) => ref.read(i18nProvider.notifier).t(k),
        );
      });
    }
  }

  Future<void> _acceptFromSearch(FriendSearchResult target) async {
    if (target.busy || target.requestId == null) return;
    setState(() => target.busy = true);
    try {
      await ref.read(friendsServiceProvider).acceptRequest(target.requestId!);
      if (!mounted) return;
      setState(() {
        target.busy = false;
        target.relationshipStatus = FriendRelationState.accepted;
        _isError = false;
        _feedback = _tr('${target.name} fait partie de vos amis.',
            '${target.name} is now your friend.');
      });
      await _loadAll();
    } catch (_) {
      if (mounted) setState(() => target.busy = false);
    }
  }

  Future<void> _accept(FriendRequestEntry req) async {
    try {
      await ref.read(friendsServiceProvider).acceptRequest(req.id);
      if (!mounted) return;
      setState(() {
        _isError = false;
        _feedback = _tr('${req.user.name} fait partie de vos amis.',
            '${req.user.name} is now your friend.');
      });
      await _loadAll();
    } catch (_) {}
  }

  Future<void> _decline(FriendRequestEntry req) async {
    try {
      await ref.read(friendsServiceProvider).declineRequest(req.id);
      await _loadAll();
    } catch (_) {}
  }

  Future<void> _remove(FriendListEntry friend) async {
    try {
      await ref.read(friendsServiceProvider).removeFriend(friend.userId);
      if (!mounted) return;
      setState(() {
        _isError = false;
        _feedback = _tr('${friend.name} retiré de vos amis.',
            '${friend.name} removed from your friends.');
      });
      await _loadAll();
    } catch (_) {}
  }

  void _challenge(FriendListEntry friend) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PrivateRoomManagerScreen(
          initialTabIndex: 0,
          prefilledDuelLogin: friend.login.isNotEmpty ? friend.login : friend.userId,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(i18nProvider);
    final pendingCount = _received.length;

    return Scaffold(
      backgroundColor: const Color(0xFF070C18),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0D1424),
        title: Text(_tr('Mes amis', 'Friends')),
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: AppColors.cyan,
          labelColor: AppColors.cyan,
          unselectedLabelColor: Colors.white60,
          tabs: [
            Tab(text: '${_tr('Amis', 'Friends')} (${_friends.length})'),
            Tab(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(_tr('Reçues', 'Received')),
                  if (pendingCount > 0) ...[
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 1),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFF0055),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        '$pendingCount',
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Tab(text: '${_tr('Envoyées', 'Sent')} (${_sent.length})'),
          ],
        ),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
            child: Column(
              children: [
                TextField(
                  controller: _searchController,
                  onChanged: _onSearchChanged,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search, color: Colors.white54),
                    suffixIcon: _searchController.text.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear, color: Colors.white54),
                            onPressed: () {
                              _searchController.clear();
                              _onSearchChanged('');
                            },
                          )
                        : null,
                    hintText: _tr('Rechercher par pseudo ou login…',
                        'Search by username or login…'),
                    hintStyle: const TextStyle(color: Colors.white38),
                    filled: true,
                    fillColor: const Color(0xFF121C30),
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide:
                          BorderSide(color: AppColors.cyan.withOpacity(0.35)),
                    ),
                  ),
                ),
                if (_searchController.text.trim().length >= 2) ...[
                  const SizedBox(height: 6),
                  Container(
                    constraints: const BoxConstraints(maxHeight: 220),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0D1424),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppColors.cyan.withOpacity(0.25)),
                    ),
                    child: _isSearching
                        ? const Padding(
                            padding: EdgeInsets.all(12),
                            child: Center(
                              child: SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              ),
                            ),
                          )
                        : (_hasSearched && _searchResults.isEmpty)
                            ? Padding(
                                padding: const EdgeInsets.all(12),
                                child: Text(
                                  _tr('Aucun joueur trouvé.', 'No players found.'),
                                  style: const TextStyle(color: Colors.white54, fontSize: 12),
                                ),
                              )
                            : ListView.separated(
                                shrinkWrap: true,
                                padding: const EdgeInsets.symmetric(vertical: 4),
                                itemCount: _searchResults.length,
                                separatorBuilder: (_, __) =>
                                    const Divider(height: 1, color: Colors.white10),
                                itemBuilder: (context, idx) {
                                  final r = _searchResults[idx];
                                  return ListTile(
                                    dense: true,
                                    title: Text(
                                      r.name,
                                      style: const TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.w700,
                                          fontSize: 13),
                                    ),
                                    subtitle: Text(
                                      '@${r.login} · ${r.currentLeague}',
                                      style: const TextStyle(
                                          color: Colors.white54, fontSize: 11),
                                    ),
                                    trailing: _buildSearchTrailing(r),
                                  );
                                },
                              ),
                  ),
                ],
              ],
            ),
          ),
          if (_feedback != null && _feedback!.isNotEmpty)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: _isError
                    ? const Color(0xFFFF0055).withOpacity(0.15)
                    : AppColors.cyan.withOpacity(0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                _feedback!,
                style: TextStyle(
                    color: _isError ? Colors.redAccent[100] : AppColors.cyan,
                    fontSize: 12),
              ),
            ),
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : TabBarView(
                    controller: _tabController,
                    children: [
                      _buildFriendsList(),
                      _buildRequestsList(_received, isReceived: true),
                      _buildRequestsList(_sent, isReceived: false),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchTrailing(FriendSearchResult r) {
    if (r.relationshipStatus == FriendRelationState.accepted) {
      return Text(
        _tr('Déjà ami', 'Already friends'),
        style: const TextStyle(
            color: Colors.greenAccent, fontSize: 11, fontWeight: FontWeight.w700),
      );
    }
    if (r.relationshipStatus == FriendRelationState.pendingSent) {
      return Text(
        _tr('Demande envoyée', 'Request sent'),
        style: const TextStyle(
            color: AppColors.cyan, fontSize: 11, fontWeight: FontWeight.w600),
      );
    }
    if (r.relationshipStatus == FriendRelationState.pendingReceived) {
      return ElevatedButton(
        onPressed: r.busy ? null : () => _acceptFromSearch(r),
        style: ElevatedButton.styleFrom(
          backgroundColor: Colors.greenAccent,
          foregroundColor: const Color(0xFF060913),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          minimumSize: Size.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        child: Text(
          _tr('Accepter', 'Accept'),
          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
        ),
      );
    }
    if (!r.allowFriendRequests) {
      return Text(
        _tr('N\'accepte pas\nles demandes', 'Not accepting\nrequests'),
        textAlign: TextAlign.right,
        style: const TextStyle(color: Colors.white38, fontSize: 10),
      );
    }
    return ElevatedButton(
      onPressed: r.busy ? null : () => _sendFromSearch(r),
      style: ElevatedButton.styleFrom(
        backgroundColor: AppColors.cyan,
        foregroundColor: const Color(0xFF060913),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        minimumSize: Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: Text(
        _tr('+ Ajouter', '+ Add'),
        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
      ),
    );
  }

  Widget _buildFriendsList() {
    if (_friends.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            _tr(
              'Aucun ami pour le moment. Ajoutez un concurrent en fin de course ou par son pseudo.',
              'No friends yet. Add opponents after a race or by username.',
            ),
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white54),
          ),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _loadAll,
      child: ListView.builder(
        padding: const EdgeInsets.all(12),
        itemCount: _friends.length,
        itemBuilder: (context, index) {
          final f = _friends[index];
          return Card(
            color: const Color(0xFF121C30),
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              title: Text(
                f.name,
                style: const TextStyle(
                    color: Colors.white, fontWeight: FontWeight.bold),
              ),
              subtitle: Text(
                '@${f.login} · ${f.currentLeague} · ${f.totalCareerPoints} pts',
                style: const TextStyle(color: Colors.white60, fontSize: 12),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: _tr('Défier en duel', 'Challenge to a duel'),
                    icon: const Icon(Icons.sports_mma, color: Colors.orangeAccent),
                    onPressed: () => _challenge(f),
                  ),
                  IconButton(
                    tooltip: _tr('Retirer cet ami', 'Remove friend'),
                    icon: const Icon(Icons.person_remove, color: Colors.redAccent),
                    onPressed: () => _remove(f),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildRequestsList(
    List<FriendRequestEntry> items, {
    required bool isReceived,
  }) {
    if (items.isEmpty) {
      return Center(
        child: Text(
          isReceived
              ? _tr('Aucune invitation reçue en attente.',
                  'No pending friend requests.')
              : _tr('Aucune invitation envoyée en attente.',
                  'No pending sent requests.'),
          style: const TextStyle(color: Colors.white54),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _loadAll,
      child: ListView.builder(
        padding: const EdgeInsets.all(12),
        itemCount: items.length,
        itemBuilder: (context, index) {
          final req = items[index];
          return Card(
            color: const Color(0xFF121C30),
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              title: Text(
                req.user.name,
                style: const TextStyle(
                    color: Colors.white, fontWeight: FontWeight.bold),
              ),
              subtitle: Text(
                '@${req.user.login} · ${req.user.currentLeague}',
                style: const TextStyle(color: Colors.white60, fontSize: 12),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (isReceived)
                    IconButton(
                      tooltip: _tr('Accepter', 'Accept'),
                      icon: const Icon(Icons.check_circle, color: Colors.greenAccent),
                      onPressed: () => _accept(req),
                    ),
                  IconButton(
                    tooltip: isReceived
                        ? _tr('Refuser', 'Decline')
                        : _tr('Annuler', 'Cancel'),
                    icon: const Icon(Icons.cancel, color: Colors.redAccent),
                    onPressed: () => _decline(req),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

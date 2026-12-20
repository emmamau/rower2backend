import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/i18n_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../private_rooms/screens/private_room_manager_screen.dart';
import '../models/friend_models.dart';
import '../services/friends_service.dart';

class FriendsLeaderboardTab extends ConsumerStatefulWidget {
  const FriendsLeaderboardTab({super.key});

  @override
  ConsumerState<FriendsLeaderboardTab> createState() =>
      _FriendsLeaderboardTabState();
}

class _FriendsLeaderboardTabState extends ConsumerState<FriendsLeaderboardTab> {
  String _sortBy = 'points';
  bool _loading = true;
  List<FriendsLeaderboardEntry> _entries = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  bool get _isFr =>
      ref.read(i18nProvider.notifier).currentLocale.languageCode == 'fr';

  String _tr(String fr, String en) => _isFr ? fr : en;

  Future<void> _load([String? sortBy]) async {
    if (sortBy != null) _sortBy = sortBy;
    setState(() => _loading = true);
    try {
      final list = await ref
          .read(friendsServiceProvider)
          .getLeaderboard(sortBy: _sortBy);
      if (!mounted) return;
      setState(() {
        _entries = list;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              Text(
                _tr('Trier par :', 'Sort by:'),
                style: const TextStyle(color: Colors.white60, fontSize: 12),
              ),
              const SizedBox(width: 8),
              DropdownButton<String>(
                value: _sortBy,
                dropdownColor: const Color(0xFF121C30),
                style: const TextStyle(color: AppColors.cyan, fontSize: 13),
                underline: const SizedBox.shrink(),
                items: [
                  DropdownMenuItem(
                    value: 'points',
                    child: Text(_tr('Points carrière', 'Career points')),
                  ),
                  DropdownMenuItem(
                    value: 'winRate',
                    child: Text(_tr('% victoires H2H', 'H2H win rate')),
                  ),
                  DropdownMenuItem(
                    value: 'wins',
                    child: Text(_tr('Victoires H2H', 'H2H wins')),
                  ),
                ],
                onChanged: (v) {
                  if (v != null) _load(v);
                },
              ),
            ],
          ),
        ),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _entries.length <= 1
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          _tr(
                            'Ajoutez des amis pour comparer vos résultats et vos face-à-face.',
                            'Add friends to compare your rankings and head-to-head stats.',
                          ),
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.white54),
                        ),
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: () => _load(),
                      child: ListView.builder(
                        padding: const EdgeInsets.all(12),
                        itemCount: _entries.length,
                        itemBuilder: (context, index) {
                          final e = _entries[index];
                          final h2h = e.headToHead;
                          return Card(
                            color: e.isMe
                                ? AppColors.cyan.withOpacity(0.12)
                                : const Color(0xFF121C30),
                            margin: const EdgeInsets.only(bottom: 8),
                            child: ListTile(
                              leading: CircleAvatar(
                                backgroundColor: Colors.white10,
                                child: Text(
                                  '#${e.rank}',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                              title: Text(
                                e.isMe ? '${e.name} (${_tr('Moi', 'You')})' : e.name,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              subtitle: Text(
                                e.isMe || h2h == null
                                    ? '${e.totalCareerPoints} pts · ${e.currentLeague}'
                                    : '${e.totalCareerPoints} pts · ${h2h.racesTogether} ${_tr('courses', 'races')} · ${h2h.wins}V / ${h2h.losses}D (${h2h.winRate}%)',
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 12,
                                ),
                              ),
                              trailing: e.isMe
                                  ? null
                                  : IconButton(
                                      tooltip: _tr('Défier en duel', 'Duel'),
                                      icon: const Icon(
                                        Icons.sports_mma,
                                        color: Colors.orangeAccent,
                                      ),
                                      onPressed: () {
                                        Navigator.of(context).push(
                                          MaterialPageRoute(
                                            builder: (_) =>
                                                PrivateRoomManagerScreen(
                                              initialTabIndex: 0,
                                              prefilledDuelLogin:
                                                  e.login.isNotEmpty
                                                      ? e.login
                                                      : e.userId,
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                            ),
                          );
                        },
                      ),
                    ),
        ),
      ],
    );
  }
}

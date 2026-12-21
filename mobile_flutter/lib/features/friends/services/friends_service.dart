import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/network/api_client.dart';
import '../models/friend_models.dart';

final pendingFriendsCountProvider = StateProvider<int>((ref) => 0);

final friendsServiceProvider = Provider<FriendsService>((ref) {
  final apiClient = ref.watch(apiClientProvider);
  return FriendsService(apiClient, ref);
});

class FriendsService {
  final ApiClient _apiClient;
  final Ref _ref;

  FriendsService(this._apiClient, this._ref);

  Future<List<FriendListEntry>> getFriends() async {
    final res = await _apiClient.rawDio.get('/api/friends');
    final data = res.data as Map<String, dynamic>? ?? const {};
    final pending = (data['pendingReceivedCount'] as num?)?.toInt() ?? 0;
    _ref.read(pendingFriendsCountProvider.notifier).state = pending;
    final list = data['friends'] as List<dynamic>? ?? const [];
    return list
        .whereType<Map>()
        .map((e) => FriendListEntry.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<({List<FriendRequestEntry> received, List<FriendRequestEntry> sent})>
      getRequests() async {
    final res = await _apiClient.rawDio.get('/api/friends/requests');
    final data = res.data as Map<String, dynamic>? ?? const {};
    final pending = (data['pendingReceivedCount'] as num?)?.toInt() ?? 0;
    _ref.read(pendingFriendsCountProvider.notifier).state = pending;

    final received = (data['received'] as List<dynamic>? ?? const [])
        .whereType<Map>()
        .map((e) => FriendRequestEntry.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    final sent = (data['sent'] as List<dynamic>? ?? const [])
        .whereType<Map>()
        .map((e) => FriendRequestEntry.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    return (received: received, sent: sent);
  }

  Future<int> refreshPendingCount() async {
    try {
      final res = await _apiClient.rawDio.get('/api/friends/pending-count');
      final data = res.data as Map<String, dynamic>? ?? const {};
      final pending = (data['pendingReceivedCount'] as num?)?.toInt() ?? 0;
      _ref.read(pendingFriendsCountProvider.notifier).state = pending;
      return pending;
    } catch (_) {
      return _ref.read(pendingFriendsCountProvider);
    }
  }

  Future<({bool autoAccepted, String message, String? friendshipId})> sendRequest(
    String targetIdentifier,
  ) async {
    final clean = targetIdentifier.trim();
    final res = await _apiClient.rawDio.post(
      '/api/friends/request',
      data: {'targetUserId': clean, 'login': clean},
    );
    final data = res.data as Map<String, dynamic>? ?? const {};
    final fr = data['friendship'] as Map?;
    return (
      autoAccepted: data['autoAccepted'] == true,
      message: (data['message'] ?? '').toString(),
      friendshipId: fr?['id']?.toString(),
    );
  }

  Future<void> acceptRequest(String requestId) async {
    await _apiClient.rawDio.post(
      '/api/friends/requests/${Uri.encodeComponent(requestId)}/accept',
    );
  }

  Future<void> declineRequest(String requestId) async {
    await _apiClient.rawDio.post(
      '/api/friends/requests/${Uri.encodeComponent(requestId)}/decline',
    );
  }

  Future<void> removeFriend(String friendUserId) async {
    await _apiClient.rawDio.delete(
      '/api/friends/${Uri.encodeComponent(friendUserId)}',
    );
  }

  Future<Map<String, RelationshipStatusItem>> getStatuses(
    List<String> userIds,
  ) async {
    if (userIds.isEmpty) return {};
    final res = await _apiClient.rawDio.post(
      '/api/friends/status',
      data: {'userIds': userIds},
    );
    final data = res.data as Map<String, dynamic>? ?? const {};
    final list = data['statuses'] as List<dynamic>? ?? const [];
    final map = <String, RelationshipStatusItem>{};
    for (final raw in list) {
      if (raw is Map) {
        final item =
            RelationshipStatusItem.fromJson(Map<String, dynamic>.from(raw));
        map[item.userId] = item;
      }
    }
    return map;
  }

  Future<List<FriendsLeaderboardEntry>> getLeaderboard({
    String sortBy = 'points',
  }) async {
    final res = await _apiClient.rawDio.get(
      '/api/friends/leaderboard',
      queryParameters: {'sortBy': sortBy},
    );
    final data = res.data as Map<String, dynamic>? ?? const {};
    final list = data['entries'] as List<dynamic>? ?? const [];
    return list
        .whereType<Map>()
        .map((e) => FriendsLeaderboardEntry.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<List<FriendSearchResult>> searchUsers(
    String query, {
    int limit = 10,
  }) async {
    final clean = query.trim();
    if (clean.length < 2) return [];
    final res = await _apiClient.rawDio.get(
      '/api/friends/search',
      queryParameters: {'q': clean, 'limit': limit},
    );
    final data = res.data as Map<String, dynamic>? ?? const {};
    final list =
        (data['results'] ?? data['users']) as List<dynamic>? ?? const [];
    return list
        .whereType<Map>()
        .map((e) => FriendSearchResult.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<bool> updateFriendPreferences(bool allowFriendRequests) async {
    final res = await _apiClient.rawDio.put(
      '/api/user/friend-preferences',
      data: {'allowFriendRequests': allowFriendRequests},
    );
    final data = res.data as Map<String, dynamic>? ?? const {};
    return data['allowFriendRequests'] != false;
  }
}

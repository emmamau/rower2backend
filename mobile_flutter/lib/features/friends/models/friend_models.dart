enum FriendRelationState {
  self,
  none,
  pendingSent,
  pendingReceived,
  accepted;

  static FriendRelationState fromApi(String? raw) {
    switch (raw) {
      case 'self':
        return FriendRelationState.self;
      case 'pending_sent':
        return FriendRelationState.pendingSent;
      case 'pending_received':
        return FriendRelationState.pendingReceived;
      case 'accepted':
        return FriendRelationState.accepted;
      default:
        return FriendRelationState.none;
    }
  }
}

class FriendUserSummary {
  final String userId;
  final String name;
  final String login;
  final String? country;
  final String currentLeague;
  final int totalCareerPoints;
  final int totalRaces;
  final int totalWins;
  final bool acceptsDuels;
  final bool isAbsent;
  final bool allowFriendRequests;

  const FriendUserSummary({
    required this.userId,
    required this.name,
    required this.login,
    this.country,
    required this.currentLeague,
    required this.totalCareerPoints,
    required this.totalRaces,
    required this.totalWins,
    this.acceptsDuels = true,
    this.isAbsent = false,
    this.allowFriendRequests = true,
  });

  factory FriendUserSummary.fromJson(Map<String, dynamic> json) {
    return FriendUserSummary(
      userId: (json['userId'] ?? json['id'] ?? '').toString(),
      name: (json['name'] ?? json['login'] ?? json['userId'] ?? 'Rower').toString(),
      login: (json['login'] ?? json['userId'] ?? '').toString(),
      country: json['country']?.toString(),
      currentLeague: (json['currentLeague'] ?? 'BRONZE').toString().toUpperCase(),
      totalCareerPoints: (json['totalCareerPoints'] as num?)?.toInt() ??
          (json['points'] as num?)?.toInt() ??
          0,
      totalRaces: (json['totalRaces'] as num?)?.toInt() ?? 0,
      totalWins: (json['totalWins'] as num?)?.toInt() ?? 0,
      acceptsDuels: json['acceptsDuels'] != false,
      isAbsent: json['isAbsent'] == true,
      allowFriendRequests: json['allowFriendRequests'] != false &&
          json['allow_friend_requests'] != false,
    );
  }
}

class FriendListEntry extends FriendUserSummary {
  final String friendshipId;
  final String since;

  const FriendListEntry({
    required super.userId,
    required super.name,
    required super.login,
    super.country,
    required super.currentLeague,
    required super.totalCareerPoints,
    required super.totalRaces,
    required super.totalWins,
    super.acceptsDuels,
    super.isAbsent,
    required this.friendshipId,
    required this.since,
  });

  factory FriendListEntry.fromJson(Map<String, dynamic> json) {
    final base = FriendUserSummary.fromJson(json);
    return FriendListEntry(
      userId: base.userId,
      name: base.name,
      login: base.login,
      country: base.country,
      currentLeague: base.currentLeague,
      totalCareerPoints: base.totalCareerPoints,
      totalRaces: base.totalRaces,
      totalWins: base.totalWins,
      acceptsDuels: base.acceptsDuels,
      isAbsent: base.isAbsent,
      friendshipId: (json['friendshipId'] ?? '').toString(),
      since: (json['since'] ?? '').toString(),
    );
  }
}

class FriendRequestEntry {
  final String id;
  final String direction;
  final FriendUserSummary user;
  final String createdAt;

  const FriendRequestEntry({
    required this.id,
    required this.direction,
    required this.user,
    required this.createdAt,
  });

  factory FriendRequestEntry.fromJson(Map<String, dynamic> json) {
    return FriendRequestEntry(
      id: (json['id'] ?? '').toString(),
      direction: (json['direction'] ?? 'received').toString(),
      user: FriendUserSummary.fromJson(
        Map<String, dynamic>.from(json['user'] as Map? ?? const {}),
      ),
      createdAt: (json['createdAt'] ?? '').toString(),
    );
  }
}

class HeadToHeadStats {
  final int racesTogether;
  final int wins;
  final int losses;
  final int draws;
  final double winRate;

  const HeadToHeadStats({
    required this.racesTogether,
    required this.wins,
    required this.losses,
    required this.draws,
    required this.winRate,
  });

  factory HeadToHeadStats.fromJson(Map<String, dynamic> json) {
    return HeadToHeadStats(
      racesTogether: (json['racesTogether'] as num?)?.toInt() ?? 0,
      wins: (json['wins'] as num?)?.toInt() ?? 0,
      losses: (json['losses'] as num?)?.toInt() ?? 0,
      draws: (json['draws'] as num?)?.toInt() ?? 0,
      winRate: (json['winRate'] as num?)?.toDouble() ?? 0,
    );
  }
}

class FriendsLeaderboardEntry extends FriendUserSummary {
  final int rank;
  final bool isMe;
  final HeadToHeadStats? headToHead;

  const FriendsLeaderboardEntry({
    required super.userId,
    required super.name,
    required super.login,
    super.country,
    required super.currentLeague,
    required super.totalCareerPoints,
    required super.totalRaces,
    required super.totalWins,
    super.acceptsDuels,
    super.isAbsent,
    required this.rank,
    required this.isMe,
    this.headToHead,
  });

  factory FriendsLeaderboardEntry.fromJson(Map<String, dynamic> json) {
    final base = FriendUserSummary.fromJson(json);
    final h2h = json['headToHead'];
    return FriendsLeaderboardEntry(
      userId: base.userId,
      name: base.name,
      login: base.login,
      country: base.country,
      currentLeague: base.currentLeague,
      totalCareerPoints: base.totalCareerPoints,
      totalRaces: base.totalRaces,
      totalWins: base.totalWins,
      acceptsDuels: base.acceptsDuels,
      isAbsent: base.isAbsent,
      rank: (json['rank'] as num?)?.toInt() ?? 0,
      isMe: json['isMe'] == true,
      headToHead: h2h is Map
          ? HeadToHeadStats.fromJson(Map<String, dynamic>.from(h2h))
          : null,
    );
  }
}

class RelationshipStatusItem {
  final String userId;
  final FriendRelationState status;
  final String? requestId;
  final bool allowFriendRequests;

  const RelationshipStatusItem({
    required this.userId,
    required this.status,
    this.requestId,
    this.allowFriendRequests = true,
  });

  factory RelationshipStatusItem.fromJson(Map<String, dynamic> json) {
    return RelationshipStatusItem(
      userId: (json['userId'] ?? '').toString(),
      status: FriendRelationState.fromApi(json['status']?.toString()),
      requestId: json['requestId']?.toString(),
      allowFriendRequests: json['allowFriendRequests'] != false &&
          json['allow_friend_requests'] != false,
    );
  }
}

class FriendSearchResult {
  final String userId;
  final String login;
  final String name;
  final String currentLeague;
  final String? country;
  final bool allowFriendRequests;
  FriendRelationState relationshipStatus;
  String? requestId;
  bool busy;

  FriendSearchResult({
    required this.userId,
    required this.login,
    required this.name,
    required this.currentLeague,
    this.country,
    this.allowFriendRequests = true,
    this.relationshipStatus = FriendRelationState.none,
    this.requestId,
    this.busy = false,
  });

  factory FriendSearchResult.fromJson(Map<String, dynamic> json) {
    return FriendSearchResult(
      userId: (json['userId'] ?? json['id'] ?? '').toString(),
      login: (json['login'] ?? json['userId'] ?? '').toString(),
      name: (json['name'] ?? json['login'] ?? json['userId'] ?? 'Rower').toString(),
      currentLeague: (json['currentLeague'] ?? 'BRONZE').toString().toUpperCase(),
      country: json['country']?.toString(),
      allowFriendRequests: json['allowFriendRequests'] != false &&
          json['allow_friend_requests'] != false,
      relationshipStatus: FriendRelationState.fromApi(json['relationshipStatus']?.toString()),
      requestId: json['requestId']?.toString(),
    );
  }
}

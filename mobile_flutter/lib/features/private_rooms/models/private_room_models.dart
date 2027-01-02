import '../../../core/config/app_config.dart';

enum PrivateGameMode {
  solo,
  botDuel,
  duel1v1,
  multi;

  String get apiValue {
    switch (this) {
      case PrivateGameMode.solo:
        return 'solo';
      case PrivateGameMode.botDuel:
        return 'bot_duel';
      case PrivateGameMode.duel1v1:
        return 'duel_1v1';
      case PrivateGameMode.multi:
        return 'multi';
    }
  }

  static PrivateGameMode fromString(String? raw) {
    switch ((raw ?? '').toLowerCase().trim()) {
      case 'bot_duel':
        return PrivateGameMode.botDuel;
      case 'duel_1v1':
        return PrivateGameMode.duel1v1;
      case 'multi':
        return PrivateGameMode.multi;
      case 'solo':
      default:
        return PrivateGameMode.solo;
    }
  }
}

class BotPacePreset {
  final String labelFr;
  final String labelEn;
  final String i18nKey;
  final int paceSeconds;
  final String timeLabel;

  const BotPacePreset({
    required this.labelFr,
    required this.labelEn,
    required this.i18nKey,
    required this.paceSeconds,
    required this.timeLabel,
  });
}

const int kBotPaceMinSeconds = 105; // 1:45 / 500m
const int kBotPaceMaxSeconds = 165; // 2:45 / 500m

const List<BotPacePreset> kBotPacePresets = [
  BotPacePreset(labelFr: 'Loisir', labelEn: 'Casual', i18nKey: 'room_bot_preset_casual', paceSeconds: 165, timeLabel: '2:45/500m'),
  BotPacePreset(labelFr: 'Régulier', labelEn: 'Regular', i18nKey: 'room_bot_preset_regular', paceSeconds: 145, timeLabel: '2:25/500m'),
  BotPacePreset(labelFr: 'Intermédiaire', labelEn: 'Intermediate', i18nKey: 'room_bot_preset_intermediate', paceSeconds: 130, timeLabel: '2:10/500m'),
  BotPacePreset(labelFr: 'Avancé', labelEn: 'Advanced', i18nKey: 'room_bot_preset_advanced', paceSeconds: 115, timeLabel: '1:55/500m'),
  BotPacePreset(labelFr: 'Expert', labelEn: 'Expert', i18nKey: 'room_bot_preset_expert', paceSeconds: 105, timeLabel: '1:45/500m'),
];

class SupportedTimezone {
  final String id;
  final String label;
  final String i18nKey;

  const SupportedTimezone(this.id, this.label, this.i18nKey);
}

const List<SupportedTimezone> kSupportedTimezones = [
  SupportedTimezone('Europe/Paris', 'Paris, Brussels, Madrid (CET / UTC+1)', 'tz_europe_paris'),
  SupportedTimezone('Europe/London', 'London, Dublin, Lisbon (GMT / UTC+0)', 'tz_europe_london'),
  SupportedTimezone('UTC', 'Coordinated Universal Time (UTC)', 'tz_utc'),
  SupportedTimezone('America/New_York', 'New York, Montreal, Toronto (EST / UTC-5)', 'tz_america_new_york'),
  SupportedTimezone('America/Chicago', 'Chicago, Mexico City (CST / UTC-6)', 'tz_america_chicago'),
  SupportedTimezone('America/Denver', 'Denver, Edmonton (MST / UTC-7)', 'tz_america_denver'),
  SupportedTimezone('America/Los_Angeles', 'Los Angeles, Vancouver (PST / UTC-8)', 'tz_america_los_angeles'),
  SupportedTimezone('America/Sao_Paulo', 'São Paulo, Buenos Aires (BRT / UTC-3)', 'tz_america_sao_paulo'),
  SupportedTimezone('Asia/Dubai', 'Dubai, Abu Dhabi (GST / UTC+4)', 'tz_asia_dubai'),
  SupportedTimezone('Asia/Singapore', 'Singapore, Beijing, Hong Kong (SGT / UTC+8)', 'tz_asia_singapore'),
  SupportedTimezone('Asia/Tokyo', 'Tokyo, Seoul (JST / UTC+9)', 'tz_asia_tokyo'),
  SupportedTimezone('Australia/Sydney', 'Sydney, Melbourne (AEDT / UTC+11)', 'tz_australia_sydney'),
  SupportedTimezone('Pacific/Auckland', 'Auckland, Wellington (NZDT / UTC+13)', 'tz_pacific_auckland'),
];

String formatPaceSeconds(int seconds) {
  final s = seconds.clamp(1, 3600);
  final min = s ~/ 60;
  final rem = s % 60;
  return '$min:${rem.toString().padLeft(2, '0')}';
}

int? parsePaceText(String text) {
  final clean = text.trim();
  if (clean.isEmpty) return null;
  final m = RegExp(r'^(\d{1,2}):([0-5]\d)$').firstMatch(clean);
  if (m != null) {
    final mins = int.tryParse(m.group(1)!);
    final secs = int.tryParse(m.group(2)!);
    if (mins != null && secs != null) {
      return mins * 60 + secs;
    }
  }
  final direct = int.tryParse(clean);
  if (direct != null && direct > 0) return direct;
  return null;
}

class QuotaCounter {
  final int current;
  final int max;
  final int remaining;

  const QuotaCounter({
    required this.current,
    required this.max,
    required this.remaining,
  });

  factory QuotaCounter.fromJson(Map<String, dynamic>? json, {int defaultMax = 1}) {
    if (json == null) {
      return QuotaCounter(current: 0, max: defaultMax, remaining: defaultMax);
    }
    final cur = (json['current'] as num?)?.toInt() ?? 0;
    final mx = (json['max'] as num?)?.toInt() ?? defaultMax;
    final rem = (json['remaining'] as num?)?.toInt() ?? (mx - cur).clamp(0, mx);
    return QuotaCounter(current: cur, max: mx, remaining: rem);
  }
}

class RoomCreationQuotaInfo {
  final bool isWatchConnected;
  final bool isUserAdmin;
  final String tier;
  final String tierName;
  final int maxBots;
  final int maxParticipants;
  final int maxDistance;
  final bool canCreateDuel1v1;
  final QuotaCounter concurrent;
  final QuotaCounter weekly;

  const RoomCreationQuotaInfo({
    this.isWatchConnected = false,
    this.isUserAdmin = false,
    this.tier = 'free',
    this.tierName = 'Free',
    this.maxBots = 1,
    this.maxParticipants = 2,
    this.maxDistance = 2000,
    this.canCreateDuel1v1 = true,
    this.concurrent = const QuotaCounter(current: 0, max: 1, remaining: 1),
    this.weekly = const QuotaCounter(current: 0, max: 2, remaining: 2),
  });

  bool get hasSubscriberRights {
    if (isUserAdmin) return true;
    final t = tier.toLowerCase().trim();
    return t == 'club' ||
        t == 'standard' ||
        t == 'intermediate' ||
        t == 'competitor' ||
        t == 'pro' ||
        t == 'elite_pro' ||
        t == 'premium' ||
        t == 'club_elite';
  }

  bool get isClubElite {
    if (isUserAdmin) return true;
    final t = tier.toLowerCase().trim();
    return t == 'pro' || t == 'elite_pro' || t == 'premium' || t == 'club_elite';
  }

  /// Vrai si l'offre (Compète / Club Elite) ou le statut admin autorise le choix de la ville / du décor 3D.
  bool get canSelectCity => hasSubscriberRights;

  bool get canUpgrade => !isUserAdmin && !isClubElite;

  bool get isConcurrentReached => !isUserAdmin && concurrent.max > 0 && concurrent.remaining <= 0;
  bool get isWeeklyReached => !isUserAdmin && weekly.max > 0 && weekly.remaining <= 0;

  String localizedTierName(String Function(String key) t) {
    if (isUserAdmin) return t('tier_name_admin');
    final raw = tier.toLowerCase().trim();
    final nameLower = tierName.toLowerCase().trim();
    if (raw == 'pro' || raw == 'elite_pro' || raw == 'premium' || raw == 'club_elite' || nameLower == 'club / elite') {
      return t('tier_name_club_elite');
    }
    if (raw == 'club' || raw == 'standard' || raw == 'intermediate' || raw == 'competitor' || nameLower == 'competitor') {
      return t('tier_name_competitor');
    }
    if (nameLower == 'discovery') return t('tier_name_discovery');
    if (raw == 'free' || nameLower == 'free') return t('tier_name_free');
    return tierName.isNotEmpty ? tierName : t('tier_name_free');
  }

  factory RoomCreationQuotaInfo.fromJson(Map<String, dynamic> json) {
    final tier = (json['tier'] ?? 'free').toString();
    final isAdmin = json['isUserAdmin'] == true;
    final rawTier = tier.toLowerCase().trim();

    int fallbackDist = 2000;
    int fallbackMaxP = 2;
    int fallbackMaxBots = 1;
    int fallbackConcurrent = 1;
    int fallbackWeekly = 2;
    String fallbackTierName = 'Discovery';
    if (isAdmin) {
      fallbackDist = 100000;
      fallbackMaxP = 30;
      fallbackMaxBots = 10;
      fallbackConcurrent = 999;
      fallbackWeekly = 999;
      fallbackTierName = 'Admin';
    } else if (rawTier == 'pro' || rawTier == 'elite_pro' || rawTier == 'premium' || rawTier == 'club_elite') {
      fallbackDist = 10000;
      fallbackMaxP = 10;
      fallbackMaxBots = 5;
      fallbackConcurrent = 5;
      fallbackWeekly = 10;
      fallbackTierName = 'Club / Elite';
    } else if (rawTier == 'club' || rawTier == 'standard' || rawTier == 'intermediate' || rawTier == 'competitor') {
      fallbackDist = 5000;
      fallbackMaxP = 5;
      fallbackMaxBots = 3;
      fallbackConcurrent = 3;
      fallbackWeekly = 5;
      fallbackTierName = 'Competitor';
    }

    final rawTierName = (json['tierName'] ?? '').toString().trim();
    final resolvedTierName = rawTierName.isNotEmpty && rawTierName.toLowerCase() != rawTier
        ? rawTierName
        : fallbackTierName;

    return RoomCreationQuotaInfo(
      isWatchConnected: json['isWatchConnected'] == true,
      isUserAdmin: isAdmin,
      tier: tier,
      tierName: resolvedTierName,
      maxBots: isAdmin
          ? ((json['maxBots'] as num?)?.toInt() ?? 10).clamp(10, 20)
          : ((json['maxBots'] as num?)?.toInt() ?? fallbackMaxBots),
      maxParticipants: (json['maxParticipants'] as num?)?.toInt() ?? fallbackMaxP,
      maxDistance: (json['maxDistance'] as num?)?.toInt() ?? fallbackDist,
      canCreateDuel1v1: json['canCreateDuel1v1'] != false,
      concurrent: QuotaCounter.fromJson(
        json['concurrent'] is Map ? Map<String, dynamic>.from(json['concurrent'] as Map) : null,
        defaultMax: fallbackConcurrent,
      ),
      weekly: QuotaCounter.fromJson(
        json['weekly'] is Map ? Map<String, dynamic>.from(json['weekly'] as Map) : null,
        defaultMax: fallbackWeekly,
      ),
    );
  }
}

class PendingParticipant {
  final String userId;
  final String userName;
  final String requestedAt;

  const PendingParticipant({
    required this.userId,
    required this.userName,
    this.requestedAt = '',
  });

  factory PendingParticipant.fromJson(Map<String, dynamic> json) {
    return PendingParticipant(
      userId: (json['userId'] ?? json['id'] ?? '').toString(),
      userName: (json['userName'] ?? json['name'] ?? json['login'] ?? '').toString(),
      requestedAt: (json['requestedAt'] ?? '').toString(),
    );
  }
}

class PrivateRoomSummary {
  final String id;
  final String code;
  final String pinCode;
  final String title;
  final int targetDistance;
  final int maxParticipants;
  final int activeParticipantsCount;
  final int botCount;
  final String status;
  final String startMode;
  final String? scheduledStartTime;
  final String? timezone;
  final bool requireApproval;
  final String hostUserId;
  final String gameMode;
  final bool isSolo;
  final bool isBotDuel;
  final bool isDuel1v1;
  final String scenery;
  final String myRole;
  final bool isInvited;
  final String? invitationStatus;
  final bool isPendingDuelInvite;
  final String? duelChallengeId;
  final bool isPermanent;
  final String? permanentRoomId;
  final int openBeforeStartMinutes;
  final DateTime? opensAt;
  final DateTime? lockedAt;
  final List<PendingParticipant> pendingParticipants;
  final Map<String, dynamic> rawJson;

  static const int defaultOpenBeforeStartMinutes = 30;
  static const int minOpenBeforeStartMinutes = 5;
  static const int maxOpenBeforeStartMinutes = 1440;

  static const Duration scheduledRoomGracePeriod = Duration(hours: 2);
  static const Set<String> _terminalRoomStatuses = {
    'FINISHED',
    'COMPLETED',
    'CLOSED',
    'CANCELLED',
    'ABANDONED',
    'STOPPED',
    'EXPIRED',
    'ARCHIVED',
    'DELETED',
  };

  const PrivateRoomSummary({
    required this.id,
    required this.code,
    required this.pinCode,
    required this.title,
    required this.targetDistance,
    required this.maxParticipants,
    required this.activeParticipantsCount,
    this.botCount = 0,
    required this.status,
    required this.startMode,
    this.scheduledStartTime,
    this.timezone,
    required this.requireApproval,
    required this.hostUserId,
    required this.gameMode,
    required this.isSolo,
    required this.isBotDuel,
    required this.isDuel1v1,
    this.scenery = 'nature',
    this.myRole = '',
    this.isInvited = false,
    this.invitationStatus,
    this.isPendingDuelInvite = false,
    this.duelChallengeId,
    this.isPermanent = false,
    this.permanentRoomId,
    this.openBeforeStartMinutes = defaultOpenBeforeStartMinutes,
    this.opensAt,
    this.lockedAt,
    this.pendingParticipants = const [],
    required this.rawJson,
  });

  String get identifier => code.isNotEmpty ? code : id;

  String get shareUrl {
    final seg = code.isNotEmpty ? code : id;
    return AppConfig.buildWebUri(path: 'r/$seg').toString();
  }

  bool get isCompleted => status == 'completed' || status == 'finished';

  bool get isInvitedRoom {
    if (isDuel1v1) return false;
    final roleNorm = myRole.toLowerCase().trim();
    if (roleNorm == 'host') return false;
    return isInvited ||
        roleNorm == 'invited' ||
        (invitationStatus ?? '').toUpperCase().trim() == 'INVITED';
  }

  /// Retourne true si le salon est terminal ou dépassé au-delà de la grâce de 2h.
  /// Ne purge jamais un salon permanent ni une course en cours.
  bool isObsolete({DateTime? now}) {
    if (isPermanent || (permanentRoomId != null && permanentRoomId!.trim().isNotEmpty)) {
      return false;
    }
    final norm = status.trim().toUpperCase();
    if (norm == 'RUNNING' || norm == 'IN_PROGRESS' || norm == 'COUNTDOWN') {
      return false;
    }
    if (_terminalRoomStatuses.contains(norm)) {
      return true;
    }
    if (norm == 'LOBBY' || norm == 'WAITING' || norm == 'SCHEDULED' || norm.isEmpty) {
      final rawScheduled = scheduledStartTime?.trim();
      if (rawScheduled != null && rawScheduled.isNotEmpty) {
        final parsed = DateTime.tryParse(rawScheduled)?.toUtc();
        if (parsed != null) {
          final refNow = (now ?? DateTime.now()).toUtc();
          if (refNow.isAfter(parsed.add(scheduledRoomGracePeriod))) {
            return true;
          }
        }
      }
    }
    return false;
  }

  static List<PrivateRoomSummary> filterActive(
    Iterable<PrivateRoomSummary> rooms, {
    DateTime? now,
  }) =>
      rooms.where((r) => !r.isObsolete(now: now)).toList(growable: false);

  factory PrivateRoomSummary.fromJson(Map<String, dynamic> json) {
    final race = json['race'] is Map ? Map<String, dynamic>.from(json['race'] as Map) : json;
    final id = (json['raceId'] ?? race['id'] ?? json['id'] ?? '').toString();
    final code = (json['code'] ?? race['code'] ?? '').toString();
    final pin = (json['pinCode'] ?? race['pinCode'] ?? '').toString();
    final title = (race['title'] ?? json['title'] ?? '').toString();
    final dist = (race['targetDistance'] as num?)?.toInt() ??
        (json['targetDistance'] as num?)?.toInt() ??
        2000;
    final maxP = (race['maxParticipants'] as num?)?.toInt() ??
        (json['maxParticipants'] as num?)?.toInt() ??
        8;

    int activeCount = 0;
    if (json['participants'] is List) {
      activeCount = (json['participants'] as List).length;
    } else if (race['totalParticipants'] is num) {
      activeCount = (race['totalParticipants'] as num).toInt();
    }

    final pending = <PendingParticipant>[];
    final rawPending = json['pendingParticipants'] ?? race['pendingParticipants'];
    if (rawPending is List) {
      for (final item in rawPending) {
        if (item is Map) {
          pending.add(PendingParticipant.fromJson(Map<String, dynamic>.from(item)));
        }
      }
    }

    final gMode = (json['gameMode'] ?? race['gameMode'] ?? '').toString();
    final isSolo = json['isSolo'] == true || race['isSolo'] == true || gMode == 'solo';
    final isBotDuel = json['isBotDuel'] == true || race['isBotDuel'] == true || gMode == 'bot_duel';
    final isDuel1v1 = json['isDuel1v1'] == true || race['isDuel1v1'] == true || gMode == 'duel_1v1';

    final rawOpenWindow = race['openBeforeStartMinutes'] ?? json['openBeforeStartMinutes'];
    final parsedOpenWindow = rawOpenWindow is num
        ? rawOpenWindow.toInt()
        : int.tryParse(rawOpenWindow?.toString() ?? '');
    final safeOpenWindow = (parsedOpenWindow != null &&
            parsedOpenWindow >= minOpenBeforeStartMinutes &&
            parsedOpenWindow <= maxOpenBeforeStartMinutes)
        ? parsedOpenWindow
        : defaultOpenBeforeStartMinutes;
    final rawOpensAt = (race['opensAt'] ?? json['opensAt'])?.toString().trim() ?? '';
    final rawLockedAt = (race['lockedAt'] ?? json['lockedAt'])?.toString().trim() ?? '';
    final parsedOpensAt = rawOpensAt.isNotEmpty ? DateTime.tryParse(rawOpensAt)?.toLocal() : null;
    final parsedLockedAt = rawLockedAt.isNotEmpty ? DateTime.tryParse(rawLockedAt)?.toLocal() : null;

    return PrivateRoomSummary(
      id: id,
      code: code,
      pinCode: pin,
      title: title,
      targetDistance: dist,
      maxParticipants: maxP,
      activeParticipantsCount: activeCount,
      botCount: (race['botCount'] as num?)?.toInt() ??
          (json['botCount'] as num?)?.toInt() ??
          0,
      status: (json['status'] ?? race['status'] ?? 'waiting').toString(),
      startMode: (race['startMode'] ?? json['startMode'] ?? 'manual').toString(),
      scheduledStartTime: (race['scheduledStartTime'] ?? json['scheduledStartTime'])?.toString(),
      timezone: (race['timezone'] ?? json['timezone'])?.toString(),
      requireApproval: json['requireApproval'] == true || race['requireApproval'] == true,
      hostUserId: (race['hostUserId'] ?? json['hostUserId'] ?? '').toString(),
      gameMode: gMode.isNotEmpty
          ? gMode
          : (isSolo
              ? 'solo'
              : isBotDuel
                  ? 'bot_duel'
                  : isDuel1v1
                      ? 'duel_1v1'
                      : 'multi'),
      isSolo: isSolo,
      isBotDuel: isBotDuel,
      isDuel1v1: isDuel1v1,
      scenery: (json['scenery'] ?? race['scenery'] ?? 'nature').toString(),
      myRole: (json['myRole'] ?? '').toString(),
      isInvited: json['isInvited'] == true ||
          (json['myRole'] ?? '').toString().toLowerCase().trim() == 'invited' ||
          json['isPendingDuelInvite'] == true,
      invitationStatus: json['invitationStatus']?.toString(),
      isPendingDuelInvite: json['isPendingDuelInvite'] == true,
      duelChallengeId: json['duelChallengeId']?.toString(),
      isPermanent: json['isPermanent'] == true || race['isPermanent'] == true,
      permanentRoomId: (race['permanentRoomId'] ?? json['permanentRoomId'])?.toString(),
      openBeforeStartMinutes: safeOpenWindow,
      opensAt: parsedOpensAt,
      lockedAt: parsedLockedAt,
      pendingParticipants: pending,
      rawJson: json,
    );
  }
}

class AvailableDuelPlayerModel {
  final String userId;
  final String login;
  final String name;
  final String league;
  final String country;
  final int duelPoints;
  final bool isFriend;

  const AvailableDuelPlayerModel({
    required this.userId,
    required this.login,
    required this.name,
    this.league = 'BRONZE',
    this.country = '',
    this.duelPoints = 0,
    this.isFriend = false,
  });

  factory AvailableDuelPlayerModel.fromJson(Map<String, dynamic> json) {
    return AvailableDuelPlayerModel(
      userId: (json['userId'] ?? json['id'] ?? '').toString(),
      login: (json['login'] ?? '').toString(),
      name: (json['name'] ?? json['login'] ?? 'Rameur').toString(),
      league: (json['currentLeague'] ?? json['league'] ?? 'BRONZE').toString(),
      country: (json['country'] ?? '').toString(),
      duelPoints: (json['duelPoints'] as num?)?.toInt() ?? 0,
      isFriend: json['isFriend'] == true,
    );
  }
}

class DuelChallengeModel {
  final String id;
  final String challengerId;
  final String challengerLogin;
  final String challengerName;
  final String challengedUserId;
  final String challengedLogin;
  final String challengedName;
  final String? challengedEmail;
  final String status;
  final String slotStart;
  final String? slotEnd;
  final String? expiresAt;
  final int targetDistance;
  final String? title;
  final String scenery;
  final String? raceId;
  final String? roomCode;
  final String? pinCode;

  const DuelChallengeModel({
    required this.id,
    required this.challengerId,
    required this.challengerLogin,
    required this.challengerName,
    required this.challengedUserId,
    required this.challengedLogin,
    required this.challengedName,
    this.challengedEmail,
    required this.status,
    required this.slotStart,
    this.slotEnd,
    this.expiresAt,
    required this.targetDistance,
    this.title,
    this.scenery = 'nature',
    this.raceId,
    this.roomCode,
    this.pinCode,
  });

  String get normalizedStatus => status.toUpperCase().trim();

  /// Aligné avec le frontend web : seul un défi au statut PENDING est en attente de réponse.
  bool get isPending => normalizedStatus == 'PENDING' || normalizedStatus == 'WAITING';

  /// Aligné avec le frontend web : un défi actif a le statut PENDING ou ACCEPTED.
  bool get isActiveDuel => isPending || normalizedStatus == 'ACCEPTED';

  static const Duration acceptedDuelGracePeriod = Duration(minutes: 30);
  static const Set<String> _terminalDuelStatuses = {
    'FINISHED',
    'COMPLETED',
    'CANCELLED',
    'DECLINED',
    'REFUSED',
    'EXPIRED',
    'FORFEIT',
  };

  /// Retourne true si le duel est terminal, expiré (slotStart/expiresAt dépassé)
  /// ou accepté mais dépassé de plus de 30 min après slotEnd.
  bool isObsolete({DateTime? now}) {
    if (_terminalDuelStatuses.contains(normalizedStatus)) {
      return true;
    }
    final refNow = (now ?? DateTime.now()).toUtc();
    if (isPending) {
      final start = DateTime.tryParse(slotStart)?.toUtc();
      if (start != null && !refNow.isBefore(start)) {
        return true;
      }
      final exp = expiresAt != null ? DateTime.tryParse(expiresAt!)?.toUtc() : null;
      if (exp != null && !refNow.isBefore(exp)) {
        return true;
      }
      return false;
    }
    if (normalizedStatus == 'ACCEPTED') {
      final end = slotEnd != null ? DateTime.tryParse(slotEnd!)?.toUtc() : null;
      if (end != null && refNow.isAfter(end.add(acceptedDuelGracePeriod))) {
        return true;
      }
    }
    return false;
  }

  bool isActiveAndValid({DateTime? now}) => isActiveDuel && !isObsolete(now: now);

  static List<DuelChallengeModel> filterPending(Iterable<DuelChallengeModel> duels) =>
      duels.where((d) => d.isPending).toList(growable: false);

  static List<DuelChallengeModel> filterActive(Iterable<DuelChallengeModel> duels) =>
      duels.where((d) => d.isActiveDuel).toList(growable: false);

  static List<DuelChallengeModel> filterPendingValid(
    Iterable<DuelChallengeModel> duels, {
    DateTime? now,
  }) =>
      duels.where((d) => d.isPending && !d.isObsolete(now: now)).toList(growable: false);

  static List<DuelChallengeModel> filterActiveValid(
    Iterable<DuelChallengeModel> duels, {
    DateTime? now,
  }) =>
      duels.where((d) => d.isActiveAndValid(now: now)).toList(growable: false);

  factory DuelChallengeModel.fromJson(Map<String, dynamic> json) {
    return DuelChallengeModel(
      id: (json['id'] ?? '').toString(),
      challengerId: (json['challengerUserId'] ?? json['challengerId'] ?? '').toString(),
      challengerLogin: (json['challengerLogin'] ?? '').toString(),
      challengerName: (json['challengerName'] ?? json['challengerLogin'] ?? '').toString(),
      challengedUserId: (json['challengedUserId'] ?? '').toString(),
      challengedLogin: (json['challengedLogin'] ?? '').toString(),
      challengedName: (json['challengedName'] ?? json['challengedLogin'] ?? '').toString(),
      challengedEmail: json['challengedEmail']?.toString(),
      status: (json['status'] ?? 'PENDING').toString().toUpperCase(),
      slotStart: (json['slotStart'] ?? '').toString(),
      slotEnd: json['slotEnd']?.toString(),
      expiresAt: json['expiresAt']?.toString(),
      targetDistance: (json['targetDistance'] as num?)?.toInt() ?? 2000,
      title: json['title']?.toString(),
      scenery: (json['scenery'] ?? 'nature').toString(),
      raceId: (json['raceId'] ?? json['roomId'])?.toString(),
      roomCode: json['roomCode']?.toString(),
      pinCode: (json['roomPin'] ?? json['pinCode'])?.toString(),
    );
  }
}

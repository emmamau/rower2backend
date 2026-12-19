/// Helper et modèle de résultat pour le flux de saisie de code PIN.
class PinJoinResult {
  final Map<String, dynamic> payload;
  final bool isImmediate;
  final bool alreadyJoined;
  final bool openWaitingList;
  final DateTime? scheduledStartTime;
  final String roomTitle;
  final int targetDistance;

  const PinJoinResult({
    required this.payload,
    required this.isImmediate,
    required this.alreadyJoined,
    this.openWaitingList = false,
    this.scheduledStartTime,
    this.roomTitle = '',
    this.targetDistance = 2000,
  });

  String get roomId =>
      payload['raceId']?.toString() ??
      payload['id']?.toString() ??
      payload['roomId']?.toString() ??
      '';

  PinJoinResult copyWith({
    bool? openWaitingList,
    bool? isImmediate,
  }) {
    return PinJoinResult(
      payload: payload,
      isImmediate: isImmediate ?? this.isImmediate,
      alreadyJoined: alreadyJoined,
      openWaitingList: openWaitingList ?? this.openWaitingList,
      scheduledStartTime: scheduledStartTime,
      roomTitle: roomTitle,
      targetDistance: targetDistance,
    );
  }
}

/// Fenêtre d'embarquement avant le départ programmé (en minutes).
const int kImmediateStartThresholdMinutes = 15;

/// Normalise un code PIN saisi ou collé (majuscules, uniquement alphanumérique).
String normalizePinCode(String raw) {
  return raw.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '').toUpperCase().trim();
}

/// Détermine si la course est immédiate / proche (orientation ligne d'eau)
/// ou programmée ultérieurement (ajout dans la liste des salons en attente).
bool isRoomStartImminent(
  Map<String, dynamic> data, {
  DateTime? now,
  Duration threshold = const Duration(minutes: kImmediateStartThresholdMinutes),
}) {
  final internalStatus =
      (data['internalStatus'] ?? data['status'] ?? '').toString().toUpperCase().trim();
  if (internalStatus == 'RUNNING' ||
      internalStatus == 'IN_PROGRESS' ||
      internalStatus == 'ACTIVE' ||
      internalStatus == 'COUNTDOWN') {
    return true;
  }

  final startMode = (data['startMode'] ?? 'manual').toString().toLowerCase().trim();
  if (startMode != 'scheduled') {
    return true;
  }

  final rawScheduled = data['scheduledStartTime']?.toString().trim() ?? '';
  if (rawScheduled.isEmpty) {
    return true;
  }

  final scheduled = DateTime.tryParse(rawScheduled);
  if (scheduled == null) {
    return true;
  }

  final refNow = (now ?? DateTime.now()).toUtc();
  final diff = scheduled.toUtc().difference(refNow);
  return diff <= threshold;
}

/// Construit un [PinJoinResult] à partir de la réponse JSON de POST /api/rooms/join.
PinJoinResult parsePinJoinResult(
  Map<String, dynamic> data, {
  DateTime? now,
}) {
  final rawScheduled = data['scheduledStartTime']?.toString().trim() ?? '';
  final scheduled = rawScheduled.isNotEmpty ? DateTime.tryParse(rawScheduled)?.toLocal() : null;
  final rawTarget = data['targetDistance'];
  final target = rawTarget is num
      ? rawTarget.toInt()
      : (int.tryParse(rawTarget?.toString() ?? '') ?? 2000);
  return PinJoinResult(
    payload: data,
    isImmediate: isRoomStartImminent(data, now: now),
    alreadyJoined: data['alreadyJoined'] == true,
    scheduledStartTime: scheduled,
    roomTitle: (data['title'] ?? '').toString().trim(),
    targetDistance: target,
  );
}

/// Formate un compte à rebours lisible (ex: "2j 4h", "3h 15min", "24 min").
String formatPinCountdown(Duration diff) {
  if (diff.isNegative || diff.inMinutes < 1) {
    return '< 1 min';
  }
  final days = diff.inDays;
  final hours = diff.inHours % 24;
  final minutes = diff.inMinutes % 60;
  if (days > 0) {
    return hours > 0 ? '${days}d ${hours}h' : '${days}d';
  }
  if (hours > 0) {
    return minutes > 0 ? '${hours}h ${minutes}m' : '${hours}h';
  }
  return '${diff.inMinutes} min';
}

/// Associe un `errorCode` serveur (ou un code HTTP) à sa clé de traduction.
String? pinErrorCodeToI18nKey(String? errorCode, {int? statusCode}) {
  final code = (errorCode ?? '').toUpperCase().trim();
  switch (code) {
    case 'DUEL_NOT_AUTHORIZED':
      return 'auth_claim_err_duel_not_authorized';
    case 'BOT_DUEL_HOST_ONLY':
      return 'auth_claim_err_bot_duel_only_host';
    case 'SOLO_HOST_ONLY':
      return 'auth_claim_err_solo_only_host';
    case 'ROOM_FULL':
      return 'auth_claim_err_room_full';
    case 'ROOM_NOT_OPEN_YET':
    case 'PERMANENT_ROOM_LOCKED':
      return 'perm_room_locked';
    case 'ROOM_LOCKED_STARTED':
      return 'perm_room_locked_started';
    case 'PERMANENT_ROOM_FULL':
      return 'perm_room_full';
    case 'PERMANENT_ROOM_DISABLED':
      return 'perm_room_disabled';
    case 'PERMANENT_ROOM_IN_PROGRESS':
      return 'perm_room_in_progress';
    case 'ADMIN_ONLY_START':
      return 'perm_room_wait_admin';
    case 'ROOM_CLOSED':
      return 'auth_claim_err_room_closed';
    case 'RACE_ALREADY_STARTED':
      return 'auth_claim_err_race_started';
    case 'SUBSCRIPTION_REQUIRED':
      return 'auth_claim_err_subscription_required';
    case 'LEAGUE_REQUIRED':
      return 'auth_claim_err_league_required';
    case 'REJECTED_BY_HOST':
      return 'auth_claim_err_rejected';
    case 'ROOM_NOT_FOUND':
      return 'auth_claim_err_invalid_pin';
  }

  if (statusCode == 404) return 'auth_claim_err_invalid_pin';
  if (statusCode == 409) return 'auth_claim_err_room_full';
  if (statusCode == 410) return 'auth_claim_err_room_closed';
  return null;
}

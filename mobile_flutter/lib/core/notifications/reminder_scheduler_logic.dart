import 'dart:convert';

/// Type d'entité ciblée par un rappel local ou une notification push.
enum NotificationEntityType {
  room,
  duel,
}

/// Type standardisé de notification push émise par le backend.
enum PushNotificationEventType {
  invitationRoom,
  invitationDuel,
  roomCancelled,
  duelCancelled,
  reminderRoom,
  reminderDuel,
  unknown,
}

/// Entrée normalisée utilisée pour planifier et réconcilier les rappels locaux (-30 min).
class ScheduledReminderItem {
  final NotificationEntityType type;
  final String id;
  final String? code;
  final String? pin;
  final String title;
  final DateTime scheduledAt;

  const ScheduledReminderItem({
    required this.type,
    required this.id,
    this.code,
    this.pin,
    required this.title,
    required this.scheduledAt,
  });

  int get notificationId => computeReminderNotificationId(type, id);

  Map<String, String> toPayloadMap() {
    return {
      'type': type == NotificationEntityType.duel
          ? 'REMINDER_DUEL'
          : 'REMINDER_ROOM',
      if (type == NotificationEntityType.room) 'roomId': id,
      if (type == NotificationEntityType.duel) 'duelId': id,
      if (code != null && code!.isNotEmpty) 'roomCode': code!,
      if (pin != null && pin!.isNotEmpty) 'pin': pin!,
      'title': title,
      'scheduledAt': scheduledAt.toUtc().toIso8601String(),
    };
  }

  String toPayloadJson() => jsonEncode(toPayloadMap());
}

/// Résultat du diff entre les rappels souhaités et les rappels actuellement programmés.
class ReminderReconciliation {
  final List<ScheduledReminderItem> toSchedule;
  final List<int> toCancel;

  const ReminderReconciliation({
    required this.toSchedule,
    required this.toCancel,
  });
}

/// Payload normalisé d'une notification push ou locale.
class NotificationPayload {
  final PushNotificationEventType eventType;
  final String rawType;
  final String? roomId;
  final String? roomCode;
  final String? duelId;
  final String? pin;
  final DateTime? scheduledAt;
  final String? title;
  final String? hostName;

  const NotificationPayload({
    required this.eventType,
    required this.rawType,
    this.roomId,
    this.roomCode,
    this.duelId,
    this.pin,
    this.scheduledAt,
    this.title,
    this.hostName,
  });

  bool get isCancellation =>
      eventType == PushNotificationEventType.roomCancelled ||
      eventType == PushNotificationEventType.duelCancelled;

  bool get isDuel =>
      eventType == PushNotificationEventType.invitationDuel ||
      eventType == PushNotificationEventType.duelCancelled ||
      eventType == PushNotificationEventType.reminderDuel;

  static PushNotificationEventType parseType(String? raw) {
    switch ((raw ?? '').trim().toUpperCase()) {
      case 'INVITATION_ROOM':
        return PushNotificationEventType.invitationRoom;
      case 'INVITATION_DUEL':
        return PushNotificationEventType.invitationDuel;
      case 'ROOM_CANCELLED':
        return PushNotificationEventType.roomCancelled;
      case 'DUEL_CANCELLED':
        return PushNotificationEventType.duelCancelled;
      case 'REMINDER_ROOM':
        return PushNotificationEventType.reminderRoom;
      case 'REMINDER_DUEL':
        return PushNotificationEventType.reminderDuel;
      default:
        return PushNotificationEventType.unknown;
    }
  }

  factory NotificationPayload.fromMap(Map<String, dynamic> map) {
    final rawType = (map['type'] ?? '').toString();
    final rawSched = map['scheduledAt']?.toString();
    final parsedSched =
        (rawSched != null && rawSched.isNotEmpty) ? DateTime.tryParse(rawSched) : null;

    String? cleanOpt(dynamic v) {
      if (v == null) return null;
      final s = v.toString().trim();
      return s.isEmpty ? null : s;
    }

    return NotificationPayload(
      eventType: parseType(rawType),
      rawType: rawType,
      roomId: cleanOpt(map['roomId']),
      roomCode: cleanOpt(map['roomCode']),
      duelId: cleanOpt(map['duelId']),
      pin: cleanOpt(map['pin']),
      scheduledAt: parsedSched,
      title: cleanOpt(map['title']),
      hostName: cleanOpt(map['hostName']),
    );
  }

  static NotificationPayload? tryParseJson(String? rawJson) {
    if (rawJson == null || rawJson.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is Map<String, dynamic>) {
        return NotificationPayload.fromMap(decoded);
      }
      if (decoded is Map) {
        return NotificationPayload.fromMap(
          decoded.map((k, v) => MapEntry(k.toString(), v)),
        );
      }
    } catch (_) {
      return null;
    }
    return null;
  }
}

/// Délai par défaut du rappel local avant le départ.
const Duration kDefaultReminderLeadTime = Duration(minutes: 30);

/// Hash FNV-1a 32-bit masqué sur 31 bits positifs pour générer un ID entier stable
/// compatible avec `flutter_local_notifications` (Android/iOS).
int computeReminderNotificationId(NotificationEntityType type, String id) {
  final key = '${type.name}:${id.trim().toLowerCase()}';
  int hash = 0x811c9dc5;
  for (final codeUnit in key.codeUnits) {
    hash ^= codeUnit;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  final positive = hash & 0x7fffffff;
  return positive == 0 ? 1 : positive;
}

/// Calcule l'instant de déclenchement du rappel (exactement [leadTime] avant [scheduledAt]).
/// Retourne `null` si le départ est déjà passé ou dans moins de [leadTime]
/// (évite un rappel incohérent "commence dans 30 minutes").
DateTime? computeReminderTriggerTime(
  DateTime scheduledAt,
  DateTime now, {
  Duration leadTime = kDefaultReminderLeadTime,
}) {
  final triggerAt = scheduledAt.toUtc().subtract(leadTime);
  if (!triggerAt.isAfter(now.toUtc())) {
    return null;
  }
  return triggerAt;
}

/// Réconcilie les rappels souhaités avec les IDs actuellement programmés côté OS.
ReminderReconciliation computeReminderReconciliation({
  required List<ScheduledReminderItem> activeItems,
  required Set<int> currentlyScheduledIds,
  required DateTime now,
  Duration leadTime = kDefaultReminderLeadTime,
}) {
  final desiredById = <int, ScheduledReminderItem>{};
  for (final item in activeItems) {
    if (item.id.trim().isEmpty) continue;
    final trigger = computeReminderTriggerTime(
      item.scheduledAt,
      now,
      leadTime: leadTime,
    );
    if (trigger == null) continue;
    desiredById[item.notificationId] = item;
  }

  final toCancel = currentlyScheduledIds
      .where((id) => !desiredById.containsKey(id))
      .toList();

  final toSchedule = desiredById.values.toList();

  return ReminderReconciliation(
    toSchedule: toSchedule,
    toCancel: toCancel,
  );
}

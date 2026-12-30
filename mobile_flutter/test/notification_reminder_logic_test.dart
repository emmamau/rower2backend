import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/core/localization/locales/strings_de.dart';
import 'package:rower_race_mobile/core/localization/locales/strings_en.dart';
import 'package:rower_race_mobile/core/localization/locales/strings_es.dart';
import 'package:rower_race_mobile/core/localization/locales/strings_fr.dart';
import 'package:rower_race_mobile/core/localization/locales/strings_it.dart';
import 'package:rower_race_mobile/core/localization/locales/strings_nl.dart';
import 'package:rower_race_mobile/core/localization/locales/strings_pt.dart';
import 'package:rower_race_mobile/core/notifications/reminder_scheduler_logic.dart';
import 'package:rower_race_mobile/features/private_rooms/models/private_room_models.dart';

void main() {
  group('computeReminderNotificationId', () {
    test('returns stable positive 31-bit integer and separates rooms vs duels', () {
      final r1 = computeReminderNotificationId(NotificationEntityType.room, 'PRIV_123');
      final r2 = computeReminderNotificationId(NotificationEntityType.room, 'priv_123');
      final d1 = computeReminderNotificationId(NotificationEntityType.duel, 'PRIV_123');

      expect(r1, greaterThan(0));
      expect(r1, lessThanOrEqualTo(0x7fffffff));
      expect(r1, equals(r2));
      expect(r1, isNot(equals(d1)));
    });
  });

  group('computeReminderTriggerTime', () {
    test('schedules exactly 30 minutes before future departure', () {
      final now = DateTime.utc(2026, 12, 15, 10, 0);
      final departure = DateTime.utc(2026, 12, 15, 12, 0);
      final trigger = computeReminderTriggerTime(departure, now);

      expect(trigger, equals(DateTime.utc(2026, 12, 15, 11, 30)));
    });

    test('returns null when departure is less than 30 minutes away or in the past', () {
      final now = DateTime.utc(2026, 12, 15, 10, 0);

      expect(computeReminderTriggerTime(DateTime.utc(2026, 12, 15, 10, 29), now), isNull);
      expect(computeReminderTriggerTime(DateTime.utc(2026, 12, 15, 10, 30), now), isNull);
      expect(computeReminderTriggerTime(DateTime.utc(2026, 12, 15, 9, 45), now), isNull);
    });
  });

  group('computeReminderReconciliation', () {
    test('cancels orphan reminders and schedules only valid future ones', () {
      final now = DateTime.utc(2026, 12, 15, 10, 0);
      final validRoom = ScheduledReminderItem(
        type: NotificationEntityType.room,
        id: 'room_ok',
        code: 'abc-def-ghi',
        pin: '12345',
        title: 'Morning Row',
        scheduledAt: DateTime.utc(2026, 12, 15, 11, 0),
      );
      final tooSoonDuel = ScheduledReminderItem(
        type: NotificationEntityType.duel,
        id: 'duel_soon',
        title: 'Quick Duel',
        scheduledAt: DateTime.utc(2026, 12, 15, 10, 10),
      );

      final orphanId = computeReminderNotificationId(NotificationEntityType.room, 'room_deleted');
      final recon = computeReminderReconciliation(
        activeItems: [validRoom, tooSoonDuel],
        currentlyScheduledIds: {orphanId, validRoom.notificationId},
        now: now,
      );

      expect(recon.toCancel, equals([orphanId]));
      expect(recon.toSchedule.map((e) => e.id).toList(), equals(['room_ok']));
    });
  });

  group('NotificationPayload parsing', () {
    test('parses invitation and cancellation payloads accurately', () {
      final invite = NotificationPayload.fromMap({
        'type': 'INVITATION_ROOM',
        'roomId': 'PRIV_1',
        'roomCode': 'aaa-bbb-ccc',
        'pin': '99999',
        'scheduledAt': '2026-12-15T15:00:00.000Z',
        'title': 'Club Session',
        'hostName': 'Alice',
      });
      expect(invite.eventType, PushNotificationEventType.invitationRoom);
      expect(invite.isCancellation, isFalse);
      expect(invite.isDuel, isFalse);
      expect(invite.pin, '99999');

      final cancel = NotificationPayload.fromMap({
        'type': 'DUEL_CANCELLED',
        'duelId': 'duel_42',
        'hostName': 'Bob',
      });
      expect(cancel.eventType, PushNotificationEventType.duelCancelled);
      expect(cancel.isCancellation, isTrue);
      expect(cancel.isDuel, isTrue);
    });
  });

  group('Notification i18n keys parity', () {
    const requiredKeys = [
      'account_notifications_title',
      'account_notifications_enabled',
      'account_notifications_disabled',
      'notif_room_invite_title',
      'notif_room_invite_body',
      'notif_duel_invite_title',
      'notif_duel_invite_body',
      'notif_room_cancelled_title',
      'notif_room_cancelled_body',
      'notif_duel_cancelled_title',
      'notif_duel_cancelled_body',
      'notif_reminder_room_title',
      'notif_reminder_room_body',
      'notif_reminder_duel_title',
      'notif_reminder_duel_body',
    ];

    test('all 7 Flutter locales define non-empty notification keys', () {
      final locales = {
        'fr': stringsFr,
        'en': stringsEn,
        'de': stringsDe,
        'es': stringsEs,
        'it': stringsIt,
        'pt': stringsPt,
        'nl': stringsNl,
      };
      for (final entry in locales.entries) {
        for (final key in requiredKeys) {
          expect(
            entry.value[key]?.trim().isNotEmpty,
            isTrue,
            reason: 'Missing or empty key "$key" in ${entry.key}',
          );
        }
      }
    });
  });

  group('Reminder reconciliation with purged rooms & duels', () {
    test('cancels orphan reminders for purged rooms and duels while keeping active ones', () {
      final now = DateTime.utc(2026, 6, 1, 12, 0, 0);
      final futureStart = now.add(const Duration(hours: 2));

      final purgedRoom = PrivateRoomSummary(
        id: 'room-finished',
        code: 'code-fin',
        pinCode: '1111',
        title: 'Finished Room',
        targetDistance: 2000,
        maxParticipants: 4,
        activeParticipantsCount: 1,
        status: 'finished',
        startMode: 'scheduled',
        scheduledStartTime: futureStart.toIso8601String(),
        requireApproval: false,
        hostUserId: 'u1',
        gameMode: 'multi',
        isSolo: false,
        isBotDuel: false,
        isDuel1v1: false,
        rawJson: const {},
      );
      final activeRoom = PrivateRoomSummary(
        id: 'room-active',
        code: 'code-act',
        pinCode: '2222',
        title: 'Active Room',
        targetDistance: 2000,
        maxParticipants: 4,
        activeParticipantsCount: 1,
        status: 'waiting',
        startMode: 'scheduled',
        scheduledStartTime: futureStart.toIso8601String(),
        requireApproval: false,
        hostUserId: 'u1',
        gameMode: 'multi',
        isSolo: false,
        isBotDuel: false,
        isDuel1v1: false,
        rawJson: const {},
      );

      final purgedDuel = DuelChallengeModel(
        id: 'duel-cancelled',
        challengerId: 'u1',
        challengerLogin: 'alice',
        challengerName: 'Alice',
        challengedUserId: 'u2',
        challengedLogin: 'bob',
        challengedName: 'Bob',
        status: 'CANCELLED',
        slotStart: futureStart.toIso8601String(),
        targetDistance: 2000,
      );

      final activeRooms = PrivateRoomSummary.filterActive([purgedRoom, activeRoom], now: now);
      final activeDuels = DuelChallengeModel.filterActiveValid([purgedDuel], now: now);

      final activeItems = [
        for (final r in activeRooms)
          if (r.scheduledStartTime != null)
            ScheduledReminderItem(
              type: NotificationEntityType.room,
              id: r.id,
              code: r.code,
              pin: r.pinCode,
              title: r.title,
              scheduledAt: DateTime.parse(r.scheduledStartTime!),
            ),
        for (final d in activeDuels)
          ScheduledReminderItem(
            type: NotificationEntityType.duel,
            id: d.id,
            title: d.title ?? 'Duel',
            scheduledAt: DateTime.parse(d.slotStart),
          ),
      ];

      final purgedRoomNotifId = computeReminderNotificationId(NotificationEntityType.room, purgedRoom.id);
      final purgedDuelNotifId = computeReminderNotificationId(NotificationEntityType.duel, purgedDuel.id);
      final activeRoomNotifId = computeReminderNotificationId(NotificationEntityType.room, activeRoom.id);

      final reconciliation = computeReminderReconciliation(
        activeItems: activeItems,
        currentlyScheduledIds: {purgedRoomNotifId, purgedDuelNotifId, activeRoomNotifId},
        now: now,
      );

      expect(reconciliation.toCancel, containsAll([purgedRoomNotifId, purgedDuelNotifId]));
      expect(reconciliation.toCancel, isNot(contains(activeRoomNotifId)));
      expect(reconciliation.toSchedule.map((i) => i.notificationId), [activeRoomNotifId]);
    });
  });
}

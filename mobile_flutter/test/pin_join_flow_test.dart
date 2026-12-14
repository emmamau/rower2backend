import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/features/private_rooms/models/pin_join_helper.dart';

void main() {
  group('normalizePinCode', () {
    test('strips spaces and special chars and uppercases', () {
      expect(normalizePinCode('  ab 12-cd  '), 'AB12CD');
      expect(normalizePinCode('xy9z'), 'XY9Z');
      expect(normalizePinCode(''), '');
    });
  });

  group('isRoomStartImminent', () {
    final now = DateTime.utc(2026, 12, 14, 10, 0, 0);

    test('returns true for manual / immediate rooms', () {
      expect(
        isRoomStartImminent({'startMode': 'manual', 'internalStatus': 'LOBBY'}, now: now),
        isTrue,
      );
      expect(
        isRoomStartImminent({'internalStatus': 'RUNNING'}, now: now),
        isTrue,
      );
      expect(
        isRoomStartImminent({'internalStatus': 'COUNTDOWN'}, now: now),
        isTrue,
      );
    });

    test('returns true for scheduled room starting within 15 minutes', () {
      final soon = now.add(const Duration(minutes: 12)).toIso8601String();
      expect(
        isRoomStartImminent({
          'startMode': 'scheduled',
          'internalStatus': 'LOBBY',
          'scheduledStartTime': soon,
        }, now: now),
        isTrue,
      );
    });

    test('returns false for scheduled room starting in more than 15 minutes', () {
      final later = now.add(const Duration(hours: 2)).toIso8601String();
      expect(
        isRoomStartImminent({
          'startMode': 'scheduled',
          'internalStatus': 'LOBBY',
          'scheduledStartTime': later,
        }, now: now),
        isFalse,
      );
    });
  });

  group('parsePinJoinResult', () {
    test('captures alreadyJoined, title, targetDistance, and scheduledStartTime', () {
      final now = DateTime.utc(2026, 12, 14, 10, 0, 0);
      final later = now.add(const Duration(days: 1, hours: 2)).toIso8601String();
      final result = parsePinJoinResult({
        'raceId': 'race_123',
        'title': 'Regate du club',
        'targetDistance': 2000,
        'startMode': 'scheduled',
        'internalStatus': 'LOBBY',
        'scheduledStartTime': later,
        'alreadyJoined': true,
      }, now: now);

      expect(result.roomId, 'race_123');
      expect(result.roomTitle, 'Regate du club');
      expect(result.targetDistance, 2000);
      expect(result.alreadyJoined, isTrue);
      expect(result.isImmediate, isFalse);
      expect(result.scheduledStartTime, isNotNull);
    });
  });

  group('formatPinCountdown', () {
    test('formats days, hours, minutes cleanly', () {
      expect(formatPinCountdown(const Duration(days: 2, hours: 5)), '2d 5h');
      expect(formatPinCountdown(const Duration(hours: 3, minutes: 20)), '3h 20m');
      expect(formatPinCountdown(const Duration(minutes: 42)), '42 min');
      expect(formatPinCountdown(const Duration(seconds: 30)), '< 1 min');
    });
  });

  group('pinErrorCodeToI18nKey', () {
    test('maps backend errorCodes to localized keys', () {
      expect(pinErrorCodeToI18nKey('DUEL_NOT_AUTHORIZED'), 'auth_claim_err_duel_not_authorized');
      expect(pinErrorCodeToI18nKey('BOT_DUEL_HOST_ONLY'), 'auth_claim_err_bot_duel_only_host');
      expect(pinErrorCodeToI18nKey('ROOM_FULL'), 'auth_claim_err_room_full');
      expect(pinErrorCodeToI18nKey('ROOM_CLOSED'), 'auth_claim_err_room_closed');
      expect(pinErrorCodeToI18nKey('RACE_ALREADY_STARTED'), 'auth_claim_err_race_started');
      expect(pinErrorCodeToI18nKey('ROOM_NOT_FOUND'), 'auth_claim_err_invalid_pin');
    });

    test('falls back to HTTP status codes when errorCode is absent', () {
      expect(pinErrorCodeToI18nKey(null, statusCode: 404), 'auth_claim_err_invalid_pin');
      expect(pinErrorCodeToI18nKey(null, statusCode: 409), 'auth_claim_err_room_full');
      expect(pinErrorCodeToI18nKey(null, statusCode: 410), 'auth_claim_err_room_closed');
    });
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/features/private_rooms/models/private_room_models.dart';

void main() {
  group('PrivateRoomSummary invitation parsing', () {
    test('parses explicit isInvited and invitationStatus from API', () {
      final summary = PrivateRoomSummary.fromJson({
        'code': 'ROOM-INV1',
        'pinCode': '4321',
        'myRole': 'invited',
        'isInvited': true,
        'invitationStatus': 'INVITED',
        'race': {
          'id': 'race-inv-1',
          'title': 'Regatta Test',
          'targetDistance': 2000,
          'maxParticipants': 6,
          'hostUserId': 'host-1',
          'status': 'LOBBY',
        },
      });

      expect(summary.myRole, 'invited');
      expect(summary.isInvited, isTrue);
      expect(summary.invitationStatus, 'INVITED');
      expect(summary.isInvitedRoom, isTrue);
    });

    test('falls back to myRole == invited when isInvited is omitted', () {
      final summary = PrivateRoomSummary.fromJson({
        'code': 'ROOM-INV2',
        'myRole': 'invited',
        'race': {
          'id': 'race-inv-2',
          'title': 'Fallback Invite',
          'targetDistance': 1000,
          'hostUserId': 'host-2',
          'status': 'LOBBY',
        },
      });

      expect(summary.isInvited, isTrue);
      expect(summary.isInvitedRoom, isTrue);
    });

    test('host room is never marked as isInvitedRoom', () {
      final summary = PrivateRoomSummary.fromJson({
        'code': 'ROOM-HOST',
        'myRole': 'host',
        'isInvited': false,
        'race': {
          'id': 'race-host-1',
          'title': 'My Organized Room',
          'targetDistance': 2000,
          'hostUserId': 'host-1',
          'status': 'LOBBY',
        },
      });

      expect(summary.isInvited, isFalse);
      expect(summary.isInvitedRoom, isFalse);
    });

    test('duel 1v1 room is excluded from multi-room isInvitedRoom badge', () {
      final summary = PrivateRoomSummary.fromJson({
        'code': 'DUEL-1',
        'myRole': 'duel_challenged',
        'isDuel1v1': true,
        'isInvited': true,
        'invitationStatus': 'INVITED',
        'race': {
          'id': 'race-duel-1',
          'title': 'Duel 1v1',
          'targetDistance': 2000,
          'hostUserId': 'host-1',
          'isDuel1v1': true,
          'status': 'LOBBY',
        },
      });

      expect(summary.isInvitedRoom, isFalse);
    });
  });
}

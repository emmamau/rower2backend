import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/features/splash/controllers/startup_bootstrap_service.dart';

void main() {
  group('resolveHotStartScenario', () {
    test('returns guest when user is not an authenticated member', () {
      expect(
        resolveHotStartScenario(
          isAuthenticatedMember: false,
          activePrivateRoomId: 'room_123',
        ),
        HotStartScenario.guest,
      );
    });

    test('returns knownWithPrivateRoom when authenticated and room exists', () {
      expect(
        resolveHotStartScenario(
          isAuthenticatedMember: true,
          activePrivateRoomId: 'room_123',
        ),
        HotStartScenario.knownWithPrivateRoom,
      );
    });

    test('returns knownNoPrivateRoom when authenticated and no active room', () {
      expect(
        resolveHotStartScenario(
          isAuthenticatedMember: true,
          activePrivateRoomId: null,
        ),
        HotStartScenario.knownNoPrivateRoom,
      );
      expect(
        resolveHotStartScenario(
          isAuthenticatedMember: true,
          activePrivateRoomId: '   ',
        ),
        HotStartScenario.knownNoPrivateRoom,
      );
    });
  });

  group('extractFirstActivePrivateRoom', () {
    test('skips finished/closed rooms and picks the first active room', () {
      final payload = {
        'rooms': [
          {'id': 'r1', 'status': 'finished', 'title': 'Old Race', 'code': 'OLD11'},
          {'id': 'r2', 'status': 'closed', 'title': 'Closed', 'code': 'CLS22'},
          {'id': 'r3', 'status': 'waiting', 'title': 'Club Sprint', 'roomCode': 'SP999'},
          {'id': 'r4', 'status': 'in_progress', 'title': 'Second', 'code': 'SEC00'},
        ],
      };

      final room = extractFirstActivePrivateRoom(payload);
      expect(room, isNotNull);
      expect(room!.id, 'r3');
      expect(room.title, 'Club Sprint');
      expect(room.code, 'SP999');
    });

    test('returns null when no active room is present', () {
      expect(extractFirstActivePrivateRoom(null), isNull);
      expect(
        extractFirstActivePrivateRoom({
          'rooms': [
            {'id': 'r1', 'status': 'completed'},
          ],
        }),
        isNull,
      );
    });
  });
}

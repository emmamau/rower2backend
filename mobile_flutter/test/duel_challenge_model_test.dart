import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/features/private_rooms/models/private_room_models.dart';

void main() {
  group('DuelChallengeModel', () {
    DuelChallengeModel buildDuel(String id, String status) {
      return DuelChallengeModel(
        id: id,
        challengerId: 'u1',
        challengerLogin: 'alice',
        challengerName: 'Alice',
        challengedUserId: 'u2',
        challengedLogin: 'bob',
        challengedName: 'Bob',
        status: status,
        slotStart: '2026-12-20T18:00:00Z',
        targetDistance: 2000,
      );
    }

    test('filterPending keeps only PENDING/WAITING duels', () {
      final duels = [
        buildDuel('1', 'PENDING'),
        buildDuel('2', 'waiting'),
        buildDuel('3', 'ACCEPTED'),
        buildDuel('4', 'CANCELLED'),
        buildDuel('5', 'EXPIRED'),
        buildDuel('6', 'REFUSED'),
        buildDuel('7', 'DECLINED'),
        buildDuel('8', 'COMPLETED'),
        buildDuel('9', 'FINISHED'),
        buildDuel('10', 'FORFEIT'),
      ];

      final pending = DuelChallengeModel.filterPending(duels);
      expect(pending.map((d) => d.id).toList(), ['1', '2']);
    });

    test('filterActive keeps only PENDING/WAITING/ACCEPTED duels', () {
      final duels = [
        buildDuel('1', 'PENDING'),
        buildDuel('2', 'waiting'),
        buildDuel('3', 'ACCEPTED'),
        buildDuel('4', 'CANCELLED'),
        buildDuel('5', 'EXPIRED'),
        buildDuel('6', 'REFUSED'),
        buildDuel('7', 'DECLINED'),
        buildDuel('8', 'COMPLETED'),
        buildDuel('9', 'FINISHED'),
        buildDuel('10', 'FORFEIT'),
      ];

      final active = DuelChallengeModel.filterActive(duels);
      expect(active.map((d) => d.id).toList(), ['1', '2', '3']);
    });

    test('fromJson supports backend and legacy field names', () {
      final backendModel = DuelChallengeModel.fromJson({
        'id': 'ch-1',
        'challengerUserId': 'user-a',
        'challengerLogin': 'alice',
        'challengerName': 'Alice',
        'challengedUserId': 'user-b',
        'challengedLogin': 'bob',
        'challengedName': 'Bob',
        'status': 'pending',
        'slotStart': '2026-12-20T18:00:00Z',
        'slotEnd': '2026-12-20T19:00:00Z',
        'expiresAt': '2026-12-19T18:00:00Z',
        'targetDistance': 2000,
        'roomId': 'race-42',
        'roomCode': 'DUEL42',
        'roomPin': '1234',
      });

      expect(backendModel.challengerId, 'user-a');
      expect(backendModel.raceId, 'race-42');
      expect(backendModel.pinCode, '1234');
      expect(backendModel.expiresAt, '2026-12-19T18:00:00Z');
      expect(backendModel.status, 'PENDING');
      expect(backendModel.isPending, isTrue);
      expect(backendModel.isActiveDuel, isTrue);

      final legacyModel = DuelChallengeModel.fromJson({
        'id': 'ch-2',
        'challengerId': 'user-legacy',
        'raceId': 'race-legacy',
        'pinCode': '5678',
        'status': 'expired',
        'slotStart': '2026-12-20T18:00:00Z',
      });

      expect(legacyModel.challengerId, 'user-legacy');
      expect(legacyModel.raceId, 'race-legacy');
      expect(legacyModel.pinCode, '5678');
      expect(legacyModel.isPending, isFalse);
      expect(legacyModel.isActiveDuel, isFalse);
    });
  });
}

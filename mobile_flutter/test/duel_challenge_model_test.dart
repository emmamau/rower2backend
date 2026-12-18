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

    test('isObsolete, filterPendingValid and filterActiveValid enforce date & terminal rules', () {
      final now = DateTime.utc(2026, 6, 1, 12, 0, 0);

      DuelChallengeModel duel({
        required String id,
        required String status,
        required DateTime slotStart,
        DateTime? slotEnd,
        DateTime? expiresAt,
      }) {
        return DuelChallengeModel(
          id: id,
          challengerId: 'u1',
          challengerLogin: 'alice',
          challengerName: 'Alice',
          challengedUserId: 'u2',
          challengedLogin: 'bob',
          challengedName: 'Bob',
          status: status,
          slotStart: slotStart.toIso8601String(),
          slotEnd: slotEnd?.toIso8601String(),
          expiresAt: expiresAt?.toIso8601String(),
          targetDistance: 2000,
        );
      }

      final validPending = duel(
        id: 'pending-future',
        status: 'PENDING',
        slotStart: now.add(const Duration(hours: 2)),
        expiresAt: now.add(const Duration(hours: 24)),
      );
      final expiredPending = duel(
        id: 'pending-past',
        status: 'PENDING',
        slotStart: now.subtract(const Duration(minutes: 5)),
      );
      final validAccepted = duel(
        id: 'accepted-grace',
        status: 'ACCEPTED',
        slotStart: now.subtract(const Duration(minutes: 20)),
        slotEnd: now.subtract(const Duration(minutes: 10)),
      );
      final expiredAccepted = duel(
        id: 'accepted-overdue',
        status: 'ACCEPTED',
        slotStart: now.subtract(const Duration(hours: 2)),
        slotEnd: now.subtract(const Duration(minutes: 45)),
      );
      final completed = duel(
        id: 'completed',
        status: 'COMPLETED',
        slotStart: now.add(const Duration(hours: 2)),
      );

      expect(validPending.isObsolete(now: now), isFalse);
      expect(expiredPending.isObsolete(now: now), isTrue);
      expect(validAccepted.isObsolete(now: now), isFalse);
      expect(expiredAccepted.isObsolete(now: now), isTrue);
      expect(completed.isObsolete(now: now), isTrue);

      final list = [validPending, expiredPending, validAccepted, expiredAccepted, completed];
      expect(DuelChallengeModel.filterPendingValid(list, now: now).map((d) => d.id), ['pending-future']);
      expect(
        DuelChallengeModel.filterActiveValid(list, now: now).map((d) => d.id),
        ['pending-future', 'accepted-grace'],
      );
    });
  });

  group('PrivateRoomSummary obsolescence', () {
    PrivateRoomSummary buildRoom({
      required String id,
      required String status,
      String startMode = 'scheduled',
      String? scheduledStartTime,
      bool isPermanent = false,
      String? permanentRoomId,
    }) {
      return PrivateRoomSummary(
        id: id,
        code: 'code-$id',
        pinCode: '1234',
        title: 'Room $id',
        targetDistance: 2000,
        maxParticipants: 8,
        activeParticipantsCount: 1,
        status: status,
        startMode: startMode,
        scheduledStartTime: scheduledStartTime,
        requireApproval: false,
        hostUserId: 'u1',
        gameMode: 'multi',
        isSolo: false,
        isBotDuel: false,
        isDuel1v1: false,
        isPermanent: isPermanent,
        permanentRoomId: permanentRoomId,
        rawJson: const {},
      );
    }

    test('filterActive purges terminal & overdue rooms while keeping permanent, running & valid waiting rooms', () {
      final now = DateTime.utc(2026, 6, 1, 12, 0, 0);

      final rooms = [
        buildRoom(id: 'finished', status: 'finished'),
        buildRoom(id: 'cancelled', status: 'CANCELLED'),
        buildRoom(id: 'closed', status: 'closed'),
        buildRoom(
          id: 'overdue',
          status: 'waiting',
          scheduledStartTime: now.subtract(const Duration(hours: 3)).toIso8601String(),
        ),
        buildRoom(
          id: 'permanent',
          status: 'completed',
          isPermanent: true,
          scheduledStartTime: now.subtract(const Duration(hours: 5)).toIso8601String(),
        ),
        buildRoom(
          id: 'running',
          status: 'RUNNING',
          scheduledStartTime: now.subtract(const Duration(hours: 5)).toIso8601String(),
        ),
        buildRoom(
          id: 'future-waiting',
          status: 'waiting',
          scheduledStartTime: now.add(const Duration(hours: 1)).toIso8601String(),
        ),
        buildRoom(
          id: 'manual-waiting',
          status: 'waiting',
          startMode: 'manual',
        ),
      ];

      final active = PrivateRoomSummary.filterActive(rooms, now: now);
      expect(
        active.map((r) => r.id).toList(),
        ['permanent', 'running', 'future-waiting', 'manual-waiting'],
      );
    });
  });
}

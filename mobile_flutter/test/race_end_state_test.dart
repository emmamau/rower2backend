import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/core/storage/secure_storage_service.dart';
import 'package:rower_race_mobile/features/race/models/race_session_state.dart';
import 'package:rower_race_mobile/features/race/services/race_end_state_store.dart';

class _InMemorySecureStorage extends SecureStorageService {
  final Map<String, String> _data = {};

  @override
  Future<String?> readValue(String key) async => _data[key];

  @override
  Future<void> writeValue(String key, String value) async {
    _data[key] = value;
  }
}

void main() {
  group('RaceEndStateStore & end-of-race guards', () {
    test('abandoned (DNF) player never triggers podium modal or finish FX', () {
      const dnfState = RaceSessionState(
        phase: RacePhase.abandoned,
        raceId: 'race_dnf_1',
        myUserId: 'usr_1',
        isAbandoned: true,
      );

      expect(dnfState.isDnf, isTrue);
      expect(dnfState.isFinished, isFalse);

      expect(
        shouldAutoTriggerPodiumModal(
          sessionState: dnfState,
          isOffline: false,
          isCurrentRoute: true,
          showPodiumModal: false,
          podiumTriggerScheduled: false,
          wasHydratedAsEnded: false,
          hasDismissedLeaderboard: false,
        ),
        isFalse,
      );

      expect(isParticipantEligibleForFinishFx('abandoned', 2000, 2000), isFalse);
      expect(isParticipantEligibleForFinishFx('dnf', 2000, 2000), isFalse);
      expect(isParticipantEligibleForFinishFx('finished', 2000, 2000), isTrue);
    });

    test('RaceSessionState.isFinished is false if isAbandoned is true even if phase were finished', () {
      const contradictory = RaceSessionState(
        phase: RacePhase.finished,
        raceId: 'race_x',
        isAbandoned: true,
      );
      expect(contradictory.isFinished, isFalse);
      expect(contradictory.isDnf, isTrue);
    });

    test('hydrated-as-ended race never auto-triggers podium modal', () {
      const hydratedFinished = RaceSessionState(
        phase: RacePhase.finished,
        raceId: 'race_old_1',
        myUserId: 'usr_1',
        wasHydratedAsEnded: true,
      );

      expect(
        shouldAutoTriggerPodiumModal(
          sessionState: hydratedFinished,
          isOffline: false,
          isCurrentRoute: true,
          showPodiumModal: false,
          podiumTriggerScheduled: false,
          wasHydratedAsEnded: true,
          hasDismissedLeaderboard: false,
        ),
        isFalse,
      );
    });

    test('dismissed leaderboard & celebrated race are persisted per user and pruned', () async {
      final storage = _InMemorySecureStorage();
      final store = RaceEndStateStore(storage);
      final now = DateTime.utc(2026, 12, 16, 12, 0, 0);

      expect(await store.hasLeaderboardDismissed('race_1', 'usr_1', now: now), isFalse);
      expect(await store.hasRaceCelebrated('race_1', 'usr_1', now: now), isFalse);

      await store.markLeaderboardDismissed('race_1', 'usr_1', now: now);
      await store.markRaceCelebrated('race_1', 'usr_1', now: now);

      expect(await store.hasLeaderboardDismissed('race_1', 'usr_1', now: now), isTrue);
      expect(await store.hasRaceCelebrated('race_1', 'usr_1', now: now), isTrue);

      // Different user is isolated
      expect(await store.hasLeaderboardDismissed('race_1', 'usr_2', now: now), isFalse);

      // Expired > 7 days ago is pruned
      final eightDaysLater = now.add(const Duration(days: 8));
      expect(
        await store.hasLeaderboardDismissed('race_1', 'usr_1', now: eightDaysLater),
        isFalse,
      );

      // Live finish triggers once before dismissal, never after
      const liveFinished = RaceSessionState(
        phase: RacePhase.finished,
        raceId: 'race_1',
        myUserId: 'usr_1',
      );
      expect(
        shouldAutoTriggerPodiumModal(
          sessionState: liveFinished,
          isOffline: false,
          isCurrentRoute: true,
          showPodiumModal: false,
          podiumTriggerScheduled: false,
          wasHydratedAsEnded: false,
          hasDismissedLeaderboard: true,
        ),
        isFalse,
      );
    });
  });
}

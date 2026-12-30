import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/core/localization/app_strings.dart';
import 'package:rower_race_mobile/core/localization/i18n_service.dart';
import 'package:rower_race_mobile/features/race/models/live_racer_metric.dart';
import 'package:rower_race_mobile/features/race/models/race_session_state.dart';
import 'package:rower_race_mobile/features/race/widgets/leave_room_dialog.dart';

void main() {
  group('resolvePrivateRoomExitMode', () {
    test('returns waitingLobby when race has not started yet', () {
      const state = RaceSessionState(
        phase: RacePhase.lobbyWaiting,
        isPrivateSalon: true,
        myUserId: 'emma',
      );
      expect(resolvePrivateRoomExitMode(state), PrivateRoomExitMode.waitingLobby);
      expect(isPlayerAbandonedInState(state), isFalse);
      expect(isPlayerFinishedCleanlyInState(state), isFalse);
    });

    test('returns raceStarted during 15s countdown', () {
      const state = RaceSessionState(
        phase: RacePhase.countdown15s,
        isPrivateSalon: true,
        myUserId: 'emma',
      );
      expect(resolvePrivateRoomExitMode(state), PrivateRoomExitMode.raceStarted);
    });

    test('returns raceStarted when race is running (EN COURS)', () {
      const state = RaceSessionState(
        phase: RacePhase.racing,
        isPrivateSalon: true,
        myUserId: 'emma',
      );
      expect(resolvePrivateRoomExitMode(state), PrivateRoomExitMode.raceStarted);
    });

    test('returns abandonedDnf when phase is abandoned', () {
      const state = RaceSessionState(
        phase: RacePhase.abandoned,
        isPrivateSalon: true,
        myUserId: 'emma',
      );
      expect(resolvePrivateRoomExitMode(state), PrivateRoomExitMode.abandonedDnf);
      expect(isPlayerAbandonedInState(state), isTrue);
      expect(isPlayerFinishedCleanlyInState(state), isFalse);
    });

    test('returns abandonedDnf when isAbandoned flag is true during racing', () {
      const state = RaceSessionState(
        phase: RacePhase.racing,
        isPrivateSalon: true,
        isAbandoned: true,
        myUserId: 'emma',
      );
      expect(resolvePrivateRoomExitMode(state), PrivateRoomExitMode.abandonedDnf);
    });

    test('returns abandonedDnf when my racer entry is marked abandoned', () {
      const state = RaceSessionState(
        phase: RacePhase.racing,
        isPrivateSalon: true,
        myUserId: 'emma',
        racers: [
          LiveRacerMetric(
            userId: 'emma',
            name: 'Emma',
            lane: 1,
            dist: 66,
            split: 150,
            watts: 120,
            spm: 27,
            status: 'abandoned',
          ),
        ],
      );
      expect(resolvePrivateRoomExitMode(state), PrivateRoomExitMode.abandonedDnf);
      expect(isPlayerAbandonedInState(state), isTrue);
    });

    test('identifies cleanly finished race separately from DNF', () {
      const state = RaceSessionState(
        phase: RacePhase.finished,
        isPrivateSalon: true,
        isAbandoned: false,
        myUserId: 'emma',
      );
      expect(isPlayerFinishedCleanlyInState(state), isTrue);
      expect(isPlayerAbandonedInState(state), isFalse);
    });
  });

  group('showPrivateRoomExitDialog widget tests', () {
    Future<void> pumpHost(
      WidgetTester tester, {
      required PrivateRoomExitMode mode,
      required void Function(PrivateRoomExitAction?) onResult,
    }) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () async {
                      final res = await showPrivateRoomExitDialog(
                        context: context,
                        i18n: ref.read(i18nProvider.notifier),
                        mode: mode,
                      );
                      onResult(res);
                    },
                    child: const Text('OPEN_MODAL'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('OPEN_MODAL'));
      await tester.pumpAndSettle();
    }

    testWidgets('State 1 (waitingLobby): shows Stay, Temporary Exit, and Leave & Delete',
        (tester) async {
      PrivateRoomExitAction? action;
      await pumpHost(
        tester,
        mode: PrivateRoomExitMode.waitingLobby,
        onResult: (a) => action = a,
      );

      expect(find.byKey(const Key('room_exit_stay_btn')), findsOneWidget);
      expect(find.byKey(const Key('room_exit_temp_btn')), findsOneWidget);
      expect(find.byKey(const Key('room_exit_abandon_delete_btn')), findsOneWidget);

      await tester.tap(find.byKey(const Key('room_exit_temp_btn')));
      await tester.pumpAndSettle();
      expect(action, PrivateRoomExitAction.temporaryExit);
    });

    testWidgets('State 2 (raceStarted): hides Temporary Exit and shows Stay + Leave & Delete',
        (tester) async {
      PrivateRoomExitAction? action;
      await pumpHost(
        tester,
        mode: PrivateRoomExitMode.raceStarted,
        onResult: (a) => action = a,
      );

      expect(find.byKey(const Key('room_exit_stay_btn')), findsOneWidget);
      expect(find.byKey(const Key('room_exit_temp_btn')), findsNothing);
      expect(find.byKey(const Key('room_exit_abandon_delete_btn')), findsOneWidget);

      await tester.tap(find.byKey(const Key('room_exit_abandon_delete_btn')));
      await tester.pumpAndSettle();
      expect(action, PrivateRoomExitAction.abandonAndDelete);
    });

    testWidgets('State 3 (abandonedDnf): hides Temporary Exit and shows Stay + Quit Permanently',
        (tester) async {
      PrivateRoomExitAction? action;
      await pumpHost(
        tester,
        mode: PrivateRoomExitMode.abandonedDnf,
        onResult: (a) => action = a,
      );

      expect(find.byKey(const Key('room_exit_stay_btn')), findsOneWidget);
      expect(find.byKey(const Key('room_exit_temp_btn')), findsNothing);
      expect(find.byKey(const Key('room_exit_abandon_delete_btn')), findsNothing);
      expect(find.byKey(const Key('room_exit_quit_permanently_btn')), findsOneWidget);

      await tester.tap(find.byKey(const Key('room_exit_quit_permanently_btn')));
      await tester.pumpAndSettle();
      expect(action, PrivateRoomExitAction.quitDnf);
    });
  });

  group('i18n leave room strings across all 6 locales', () {
    test('all locales provide required keys and running message does not mention temporary exit', () {
      const keys = [
        'room_exit_choice_title',
        'room_exit_choice_msg',
        'room_exit_choice_running_msg',
        'room_exit_choice_dnf_msg',
        'room_exit_stay_btn',
        'room_exit_temp_btn',
        'room_exit_abandon_delete_btn',
        'room_exit_quit_permanently_btn',
      ];
      final forbiddenTempWords = RegExp(
        r'temporairement|temporarily|vorübergehend|temporalmente|temporaneamente|temporariamente|tijdelijk',
        caseSensitive: false,
      );

      for (final lang in ['fr', 'en', 'de', 'es', 'it', 'pt', 'nl']) {
        for (final key in keys) {
          final value = AppStrings.get(key, lang);
          expect(value, isNotEmpty, reason: 'Missing $key for $lang');
          expect(value, isNot(equals(key)), reason: 'Untranslated $key for $lang');
        }
        final runningMsg = AppStrings.get('room_exit_choice_running_msg', lang);
        expect(
          forbiddenTempWords.hasMatch(runningMsg),
          isFalse,
          reason: 'Running message for $lang must not mention temporary exit: "$runningMsg"',
        );
      }
    });
  });
}

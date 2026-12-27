import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/features/race/models/race_session_state.dart';
import 'package:rower_race_mobile/features/race/widgets/pre_start_countdown_overlay.dart';

void main() {
  group('shouldShowCenteredPreStartCountdown & Phase 2 handoff', () {
    final countdownModes = <({String label, RaceSessionState baseState})>[
      (
        label: 'duel_1v1 (duel entre joueurs)',
        baseState: const RaceSessionState(
          phase: RacePhase.countdown15s,
          isPrivateSalon: true,
          gameMode: 'duel_1v1',
          botStartMode: 'countdown',
        ),
      ),
      (
        label: 'multi (salon privé multijoueur)',
        baseState: const RaceSessionState(
          phase: RacePhase.countdown15s,
          isPrivateSalon: true,
          gameMode: 'multi',
          botStartMode: 'countdown',
        ),
      ),
      (
        label: 'permanent admin room',
        baseState: const RaceSessionState(
          phase: RacePhase.countdown15s,
          isPrivateSalon: true,
          privateRoomPin: '9999',
          gameMode: 'multi',
          botStartMode: 'countdown',
        ),
      ),
      (
        label: 'public race (participant)',
        baseState: const RaceSessionState(
          phase: RacePhase.countdown15s,
          isPrivateSalon: false,
          isSpectatorOnly: false,
          gameMode: 'multi',
        ),
      ),
      (
        label: 'public race (spectateur pré-inscrit)',
        baseState: const RaceSessionState(
          phase: RacePhase.countdown15s,
          isPrivateSalon: false,
          isSpectatorOnly: true,
          gameMode: 'multi',
        ),
      ),
    ];

    for (final mode in countdownModes) {
      test('${mode.label}: shows 15->4 then hands off seamlessly to 3->2->1->GO!', () {
        // Hidden above 15s
        final at16 = mode.baseState.copyWith(countdownSeconds: 16);
        expect(shouldShowCenteredPreStartCountdown(at16), isFalse);
        expect(shouldShowThreeSecFinalCountdown(at16), isFalse);

        // Phase 1: 15s down to 4s
        for (int sec = 15; sec >= 4; sec--) {
          final st = mode.baseState.copyWith(countdownSeconds: sec);
          expect(
            shouldShowCenteredPreStartCountdown(st),
            isTrue,
            reason: '${mode.label}: Phase 1 must be visible at ${sec}s',
          );
          expect(
            shouldShowThreeSecFinalCountdown(st),
            isFalse,
            reason: '${mode.label}: Phase 2 must NOT overlap at ${sec}s',
          );
        }

        // Phase 2: 3s down to 1s
        for (int sec = 3; sec >= 1; sec--) {
          final st = mode.baseState.copyWith(countdownSeconds: sec);
          expect(
            shouldShowCenteredPreStartCountdown(st),
            isFalse,
            reason: '${mode.label}: Phase 1 must yield at ${sec}s',
          );
          expect(
            shouldShowThreeSecFinalCountdown(st),
            isTrue,
            reason: '${mode.label}: Phase 2 must be active at ${sec}s',
          );
        }

        // GO! flash
        final atGo = mode.baseState.copyWith(
          phase: RacePhase.racing,
          countdownSeconds: 0,
        );
        expect(shouldShowCenteredPreStartCountdown(atGo), isFalse);
        expect(
          shouldShowThreeSecFinalCountdown(atGo, showGoFlash: true),
          isTrue,
        );
      });
    }

    test('Solo and bot duel (first-stroke) NEVER show 15->4 or 3->1 countdown', () {
      const soloState = RaceSessionState(
        phase: RacePhase.countdown15s,
        countdownSeconds: 10,
        isPrivateSalon: true,
        gameMode: 'solo',
        botStartMode: 'first_stroke',
      );
      const botDuelState = RaceSessionState(
        phase: RacePhase.countdown15s,
        countdownSeconds: 10,
        isPrivateSalon: true,
        gameMode: 'bot_duel',
        botStartMode: 'first_stroke',
      );

      for (final st in [soloState, botDuelState]) {
        expect(st.isFirstStrokeMode, isTrue);
        expect(shouldShowCenteredPreStartCountdown(st), isFalse);
        expect(shouldShowThreeSecFinalCountdown(st), isFalse);
      }
    });

    test('Hidden when podium modal or false-start warning/penalty is active', () {
      const base = RaceSessionState(
        phase: RacePhase.countdown15s,
        countdownSeconds: 12,
        isPrivateSalon: true,
        gameMode: 'duel_1v1',
      );
      expect(shouldShowCenteredPreStartCountdown(base, showPodiumModal: true), isFalse);
      expect(
        shouldShowCenteredPreStartCountdown(
          base.copyWith(isFalseStartWarningActive: true),
        ),
        isFalse,
      );
      expect(
        shouldShowCenteredPreStartCountdown(
          base.copyWith(isFalseStartPenaltyLocked: true),
        ),
        isFalse,
      );
    });
  });

  group('PreStartCountdownOverlay widget layout & non-blocking behavior', () {
    testWidgets('Renders centered numeral in portrait and stays non-blocking (IgnorePointer)', (tester) async {
      bool underlyingTapped = false;

      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(size: Size(390, 844)),
            child: Scaffold(
              body: Stack(
                children: [
                  Center(
                    child: ElevatedButton(
                      onPressed: () => underlyingTapped = true,
                      child: const Text('Kayak lane action'),
                    ),
                  ),
                  const PreStartCountdownOverlay(
                    seconds: 15,
                    title: 'DÉPART DANS',
                    subtitle: 'Préparez vos rames !',
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('centered_prestart_countdown_15_4')), findsOneWidget);
      expect(find.text('15'), findsOneWidget);
      expect(find.text('DÉPART DANS'), findsOneWidget);
      expect(find.text('PRÉPAREZ VOS RAMES !'), findsOneWidget);

      // Underlying tap still passes through (IgnorePointer)
      await tester.tap(find.text('Kayak lane action'));
      await tester.pump();
      expect(underlyingTapped, isTrue);
    });

    testWidgets('Adapts cleanly in compact landscape (800x360) without overflow', (tester) async {
      tester.view.physicalSize = const Size(800, 360);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(size: Size(800, 360)),
            child: Scaffold(
              body: PreStartCountdownOverlay(
                seconds: 4,
                title: 'START IN',
                subtitle: 'Get ready to row!',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('4'), findsOneWidget);
      expect(find.text('START IN'), findsOneWidget);
    });
  });
}

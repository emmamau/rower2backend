import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/core/localization/i18n_service.dart';
import 'package:rower_race_mobile/core/storage/secure_storage_service.dart';
import 'package:rower_race_mobile/features/ble/models/rowing_metrics.dart';
import 'package:rower_race_mobile/features/race/models/live_racer_metric.dart';
import 'package:rower_race_mobile/features/race/models/race_session_state.dart';
import 'package:rower_race_mobile/features/race/widgets/podium_finish_modal.dart';

class _FakeSecureStorageService extends SecureStorageService {
  @override
  Future<String?> getLanguage() async => 'fr';

  @override
  Future<void> saveLanguage(String lang) async {}
}

class _FixedFrI18nNotifier extends I18nNotifier {
  _FixedFrI18nNotifier() : super(_FakeSecureStorageService()) {
    state = 'fr';
  }
}

Widget _wrap(Widget child) {
  return ProviderScope(
    overrides: [
      secureStorageServiceProvider.overrideWithValue(_FakeSecureStorageService()),
      i18nProvider.overrideWith((ref) => _FixedFrI18nNotifier()),
    ],
    child: MaterialApp(
      home: Scaffold(
        body: child,
      ),
    ),
  );
}

void main() {
  testWidgets('PodiumFinishModal aligns rank, chrono, avg pace with official leaderboard and does not truncate title on 360px width', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = RaceSessionState(
      phase: RacePhase.finished,
      raceId: 'race_bot_duel',
      targetDistance: 2000,
      myUserId: 'usr_manu',
      // Intentionally stale local values to verify authoritative reconciliation from finalLeaderboard
      myRank: 1,
      totalRacers: 1,
      localElapsedSeconds: 0,
      myMetrics: const RowingMetrics(totalDistance: 2000, avgPace: 0),
      finalLeaderboard: const [
        {
          'position': 1,
          'userId': 'bot_regulier',
          'userName': 'Bot Régulier',
          'isBot': true,
          'formattedDuration': '09:40',
          'elapsedTime': 580,
          'netDistance': 2000,
          'gap': '--',
          'points': 0,
        },
        {
          'position': 2,
          'userId': 'usr_manu',
          'userName': 'Manu',
          'isBot': false,
          'formattedDuration': '09:44',
          'elapsedTime': 584,
          'netDistance': 2000,
          'gap': '+04s',
          'points': 15,
        },
      ],
    );

    await tester.pumpWidget(
      _wrap(
        PodiumFinishModal(
          sessionState: state,
          onQuit: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    // Title is rendered in full (no ellipsis truncation)
    expect(find.text('COURSE TERMINÉE'), findsOneWidget);
    // Player summary aligns with official leaderboard
    expect(find.text('2 / 2'), findsOneWidget);
    expect(find.text('09:44'), findsAtLeastNWidgets(2)); // leaderboard row + player summary
    expect(find.text('02:26/500m'), findsOneWidget);
    expect(find.text('+15'), findsOneWidget);
  });

  testWidgets('PodiumFinishModal handles solo finish and computes avg pace when hardware avgPace is 0', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = RaceSessionState(
      phase: RacePhase.finished,
      raceId: 'race_solo',
      gameMode: 'solo',
      targetDistance: 2000,
      myUserId: 'usr_manu',
      myRank: 1,
      totalRacers: 1,
      localElapsedSeconds: 480, // 08:00 -> 02:00/500m
      myMetrics: const RowingMetrics(totalDistance: 2000, avgPace: 0),
      racers: const [
        LiveRacerMetric(
          lane: 1,
          userId: 'usr_manu',
          name: 'Manu',
          dist: 2000,
          exactDist: 2000.0,
          split: 120,
          watts: 200,
          spm: 26,
          status: 'finished',
          elapsedTime: 480,
          isPaired: true,
        ),
      ],
    );

    await tester.pumpWidget(
      _wrap(
        PodiumFinishModal(
          sessionState: state,
          onQuit: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('1 / 1'), findsOneWidget);
    expect(find.text('08:00'), findsAtLeastNWidgets(2));
    expect(find.text('02:00/500m'), findsOneWidget);
  });

  testWidgets('PodiumFinishModal renders DNF title without overflow on narrow screen', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const state = RaceSessionState(
      phase: RacePhase.abandoned,
      isAbandoned: true,
      raceId: 'race_multi',
      targetDistance: 2000,
      myUserId: 'usr_manu',
      localElapsedSeconds: 120,
      myMetrics: RowingMetrics(totalDistance: 500, avgPace: 0),
    );

    await tester.pumpWidget(
      _wrap(
        PodiumFinishModal(
          sessionState: state,
          onQuit: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('COURSE ABANDONNÉE (DNF)'), findsOneWidget);
    expect(find.text('DNF'), findsOneWidget);
    expect(find.text('02:00'), findsOneWidget);
    expect(find.text('02:00/500m'), findsOneWidget);
  });

  testWidgets('Scenario 1: victory with only bots behind finishes immediately with frozen final ranking', (tester) async {
    tester.view.physicalSize = const Size(844, 390);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = RaceSessionState(
      phase: RacePhase.finished,
      raceId: 'race_vs_bots',
      gameMode: 'bot_duel',
      targetDistance: 2000,
      myUserId: 'usr_manu',
      myRank: 1,
      totalRacers: 2,
      localElapsedSeconds: 460,
      myMetrics: const RowingMetrics(totalDistance: 2000, avgPace: 115),
      finalLeaderboard: const [
        {
          'position': 1,
          'userId': 'usr_manu',
          'userName': 'Manu',
          'isBot': false,
          'status': 'finished',
          'formattedDuration': '07:40',
          'elapsedTime': 460,
          'netDistance': 2000,
          'gap': 'Vainqueur',
          'points': 30,
        },
        {
          'position': 2,
          'userId': 'bot_salon_1',
          'userName': 'Bot Rapide',
          'isBot': true,
          'isEstimated': true,
          'status': 'finished',
          'formattedDuration': '07:58',
          'elapsedTime': 478,
          'netDistance': 2000,
          'gap': '+18s',
          'points': 0,
        },
      ],
      racers: const [
        LiveRacerMetric(
          lane: 1,
          userId: 'usr_manu',
          name: 'Manu',
          dist: 2000,
          exactDist: 2000,
          split: 115,
          watts: 220,
          spm: 28,
          status: 'finished',
          elapsedTime: 460,
          isPaired: true,
        ),
        LiveRacerMetric(
          lane: 2,
          userId: 'bot_salon_1',
          name: 'Bot Rapide',
          dist: 1920,
          exactDist: 1920,
          split: 120,
          watts: 200,
          spm: 26,
          status: 'in_progress',
          isBot: true,
        ),
      ],
    );

    final entries = buildDynamicPodiumEntries(state);
    expect(hasRemainingHumanCompetitors(entries), isFalse);

    await tester.pumpWidget(
      _wrap(
        PodiumFinishModal(
          sessionState: state,
          onQuit: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('En cours'), findsNothing);
    expect(find.text('07:40'), findsAtLeastNWidgets(2));
    expect(find.text('Vainqueur'), findsOneWidget);
    expect(find.text('07:58'), findsOneWidget);
    expect(find.text('+18s'), findsOneWidget);
    expect(find.text('+30p'), findsOneWidget);
    // Single-line verification in landscape
    expect(tester.getSize(find.text('Vainqueur')).height, lessThan(22));
    expect(tester.getSize(find.text('+18s')).height, lessThan(22));
  });

  testWidgets('Scenario 2: victory with human still rowing shows live distance (no time), updates dynamically, then switches to final time on arrival', (tester) async {
    tester.view.physicalSize = const Size(844, 390);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // Phase A: Manu finishes #1 (46:58), Manu67 still rowing at 2182m (-2818m).
    // Even though backend snapshot includes Manu67's in-progress chrono 36:49, it MUST NOT be shown.
    final stateRacing = RaceSessionState(
      phase: RacePhase.finished,
      raceId: 'race_duel_human',
      gameMode: 'duel_1v1',
      targetDistance: 5000,
      myUserId: 'usr_manu',
      myRank: 1,
      totalRacers: 2,
      localElapsedSeconds: 2818,
      myMetrics: const RowingMetrics(totalDistance: 5000, avgPace: 282),
      finalLeaderboard: const [
        {
          'position': 1,
          'userId': 'usr_manu',
          'userName': 'Manu',
          'isBot': false,
          'status': 'finished',
          'formattedDuration': '46:58',
          'elapsedTime': 2818,
          'netDistance': 5000,
          'gap': 'Vainqueur',
          'points': 40,
        },
        {
          'position': 2,
          'userId': 'usr_manu67',
          'userName': 'Manu67',
          'isBot': false,
          'status': 'in_progress',
          'formattedDuration': '36:49',
          'elapsedTime': 2209,
          'netDistance': 2182,
          'gap': '-2818m',
          'points': 0,
        },
      ],
      racers: const [
        LiveRacerMetric(
          lane: 1,
          userId: 'usr_manu',
          name: 'Manu',
          dist: 5000,
          exactDist: 5000,
          split: 282,
          watts: 150,
          spm: 24,
          status: 'finished',
          elapsedTime: 2818,
          isPaired: true,
        ),
        LiveRacerMetric(
          lane: 2,
          userId: 'usr_manu67',
          name: 'Manu67',
          dist: 2182,
          exactDist: 2182,
          split: 300,
          watts: 120,
          spm: 22,
          status: 'in_progress',
          elapsedTime: 2209,
        ),
      ],
    );

    await tester.pumpWidget(
      _wrap(
        PodiumFinishModal(
          sessionState: stateRacing,
          onQuit: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('En cours'), findsOneWidget);
    expect(find.text('46:58'), findsAtLeastNWidgets(2));
    expect(find.text('Vainqueur'), findsOneWidget);
    // Manu67 must NOT display in-progress time 36:49; must display live distance & gap
    expect(find.text('36:49'), findsNothing);
    expect(find.text('2182m'), findsOneWidget);
    expect(find.text('-2818m'), findsOneWidget);
    // Single-line check on right columns (no wrapping like "Vainq\nueur" or "-2818\nm")
    expect(tester.getSize(find.text('Vainqueur')).height, lessThan(22));
    expect(tester.getSize(find.text('-2818m')).height, lessThan(22));
    expect(tester.getSize(find.text('2182m')).height, lessThan(22));

    // Phase B: WebSocket live update moves Manu67 forward to 3500m (-1500m)
    final stateProgressing = stateRacing.copyWith(
      racers: const [
        LiveRacerMetric(
          lane: 1,
          userId: 'usr_manu',
          name: 'Manu',
          dist: 5000,
          exactDist: 5000,
          split: 282,
          watts: 150,
          spm: 24,
          status: 'finished',
          elapsedTime: 2818,
          isPaired: true,
        ),
        LiveRacerMetric(
          lane: 2,
          userId: 'usr_manu67',
          name: 'Manu67',
          dist: 3500,
          exactDist: 3500,
          split: 290,
          watts: 130,
          spm: 23,
          status: 'in_progress',
          elapsedTime: 2950,
        ),
      ],
    );

    await tester.pumpWidget(
      _wrap(
        PodiumFinishModal(
          sessionState: stateProgressing,
          onQuit: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('3500m'), findsOneWidget);
    expect(find.text('-1500m'), findsOneWidget);
    expect(find.text('2182m'), findsNothing);

    // Phase C: Manu67 crosses the finish line at 54:12 (3252s -> +7:14 behind Manu)
    final stateAllFinished = stateProgressing.copyWith(
      racers: const [
        LiveRacerMetric(
          lane: 1,
          userId: 'usr_manu',
          name: 'Manu',
          dist: 5000,
          exactDist: 5000,
          split: 282,
          watts: 150,
          spm: 24,
          status: 'finished',
          elapsedTime: 2818,
          isPaired: true,
        ),
        LiveRacerMetric(
          lane: 2,
          userId: 'usr_manu67',
          name: 'Manu67',
          dist: 5000,
          exactDist: 5000,
          split: 295,
          watts: 0,
          spm: 0,
          status: 'finished',
          elapsedTime: 3252,
        ),
      ],
    );

    await tester.pumpWidget(
      _wrap(
        PodiumFinishModal(
          sessionState: stateAllFinished,
          onQuit: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('En cours'), findsNothing);
    expect(find.text('54:12'), findsOneWidget);
    expect(find.text('+7:14'), findsOneWidget);
    expect(find.text('3500m'), findsNothing);
    expect(tester.getSize(find.text('+7:14')).height, lessThan(22));
  });

  testWidgets('Scenario 3: abandoned (DNF) competitor shows DNF and Abandonné with no time and no wrap on portrait 360px', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = RaceSessionState(
      phase: RacePhase.finished,
      raceId: 'race_with_dnf',
      gameMode: 'multi',
      targetDistance: 2000,
      myUserId: 'usr_manu',
      myRank: 1,
      totalRacers: 3,
      localElapsedSeconds: 450,
      myMetrics: const RowingMetrics(totalDistance: 2000, avgPace: 112),
      finalLeaderboard: const [
        {
          'position': 1,
          'userId': 'usr_manu',
          'userName': 'Manu',
          'isBot': false,
          'status': 'finished',
          'formattedDuration': '07:30',
          'elapsedTime': 450,
          'netDistance': 2000,
          'gap': 'Vainqueur',
          'points': 50,
        },
        {
          'position': 2,
          'userId': 'usr_alex',
          'userName': 'AlexRameurTrèsLongNom',
          'isBot': false,
          'status': 'abandoned',
          'formattedDuration': '03:15',
          'elapsedTime': 195,
          'netDistance': 850,
          'gap': 'Abandon',
          'points': 0,
        },
      ],
      racers: const [
        LiveRacerMetric(
          lane: 1,
          userId: 'usr_manu',
          name: 'Manu',
          dist: 2000,
          exactDist: 2000,
          split: 112,
          watts: 230,
          spm: 28,
          status: 'finished',
          elapsedTime: 450,
          isPaired: true,
        ),
        LiveRacerMetric(
          lane: 2,
          userId: 'usr_alex',
          name: 'AlexRameurTrèsLongNom',
          dist: 850,
          exactDist: 850,
          split: 130,
          watts: 0,
          spm: 0,
          status: 'abandoned',
          elapsedTime: 195,
        ),
      ],
    );

    await tester.pumpWidget(
      _wrap(
        PodiumFinishModal(
          sessionState: state,
          onQuit: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('En cours'), findsNothing);
    expect(find.text('03:15'), findsNothing);
    expect(find.text('—'), findsOneWidget);
    expect(find.text('DNF'), findsOneWidget);
    expect(find.text('Abandonné'), findsOneWidget);
    expect(find.text('Vainqueur'), findsOneWidget);
    // Single-line check in 360px portrait mode
    expect(tester.getSize(find.text('Vainqueur')).height, lessThan(22));
    expect(tester.getSize(find.text('Abandonné')).height, lessThan(22));
    expect(tester.getSize(find.text('DNF')).height, lessThan(22));
  });

  testWidgets('Duel 1v1: winner displays points from pointsEarned/local fallback, and Mode Test winner displays TEST badge + 0p while 2nd displays +10p', (tester) async {
    // 1. Real winner whose leaderboard snapshot only has pointsEarned (or lags behind local pointsEarned)
    const realWinnerState = RaceSessionState(
      phase: RacePhase.finished,
      raceId: 'race_duel_pts_real',
      gameMode: 'duel_1v1',
      targetDistance: 2000,
      myUserId: 'usr_win',
      myRank: 1,
      totalRacers: 2,
      pointsEarned: 40,
      localElapsedSeconds: 450,
      myMetrics: RowingMetrics(totalDistance: 2000, avgPace: 112),
      finalLeaderboard: [
        {
          'position': 1,
          'userId': 'usr_win',
          'userName': 'Manu',
          'isBot': false,
          'isSimulated': false,
          'status': 'finished',
          'elapsedTime': 450,
          'netDistance': 2000,
          'pointsEarned': 40,
        },
        {
          'position': 2,
          'userId': 'usr_2nd',
          'userName': 'Alex',
          'isBot': false,
          'isSimulated': false,
          'status': 'finished',
          'elapsedTime': 470,
          'netDistance': 2000,
          'points': 10,
        },
      ],
    );

    final realEntries = buildDynamicPodiumEntries(realWinnerState);
    expect(realEntries.first.points, 40);
    expect(realEntries.first.isSimulated, isFalse);
    expect(realEntries.last.points, 10);

    await tester.pumpWidget(
      _wrap(
        PodiumFinishModal(
          sessionState: realWinnerState,
          onQuit: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('+40p'), findsOneWidget);
    expect(find.text('+10p'), findsOneWidget);
    expect(find.text('TEST'), findsNothing);

    // 2. Mode Test winner (isSimulated: true) -> displays TEST badge + 0p, 2nd place displays +10p
    const simWinnerState = RaceSessionState(
      phase: RacePhase.finished,
      raceId: 'race_duel_pts_sim',
      gameMode: 'duel_1v1',
      targetDistance: 2000,
      myUserId: 'usr_2nd',
      myRank: 2,
      totalRacers: 2,
      pointsEarned: 10,
      localElapsedSeconds: 470,
      myMetrics: RowingMetrics(totalDistance: 2000, avgPace: 117),
      finalLeaderboard: [
        {
          'position': 1,
          'userId': 'usr_sim',
          'userName': 'Tester',
          'isBot': false,
          'isSimulated': true,
          'status': 'finished',
          'elapsedTime': 430,
          'netDistance': 2000,
          'points': 0,
        },
        {
          'position': 2,
          'userId': 'usr_2nd',
          'userName': 'Alex',
          'isBot': false,
          'isSimulated': false,
          'status': 'finished',
          'elapsedTime': 470,
          'netDistance': 2000,
          'points': 10,
        },
      ],
    );

    await tester.pumpWidget(
      _wrap(
        PodiumFinishModal(
          sessionState: simWinnerState,
          onQuit: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('TEST'), findsOneWidget);
    expect(find.text('0p'), findsOneWidget);
    expect(find.text('+10p'), findsOneWidget);
  });
}

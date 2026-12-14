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
}

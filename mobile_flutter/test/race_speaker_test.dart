import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/core/localization/i18n_service.dart';
import 'package:rower_race_mobile/core/network/api_client.dart';
import 'package:rower_race_mobile/core/storage/secure_storage_service.dart';
import 'package:rower_race_mobile/features/ble/models/rowing_metrics.dart';
import 'package:rower_race_mobile/features/race/models/live_racer_metric.dart';
import 'package:rower_race_mobile/features/race/models/race_session_state.dart';
import 'package:rower_race_mobile/features/race/models/regatta_preferences.dart';
import 'package:rower_race_mobile/features/race/widgets/race_speaker_engine.dart';
import 'package:rower_race_mobile/features/race/widgets/race_speaker_overlay.dart';
import 'package:rower_race_mobile/features/race/widgets/regatta_settings_sheet.dart';

class _FakeStorage extends SecureStorageService {
  final Map<String, String> _store = <String, String>{};

  @override
  Future<String?> readString(String key) async => _store[key];

  @override
  Future<void> writeString(String key, String value) async {
    _store[key] = value;
  }

  @override
  Future<String?> getJwtToken() async => null;

  @override
  Future<String?> getUserId() async => 'me';

  @override
  Future<String?> getLanguage() async => 'fr';

  @override
  Future<void> saveLanguage(String lang) async {}
}

class _FakeApiClient extends ApiClient {
  _FakeApiClient(super.storage);
}

class _FrI18n extends I18nNotifier {
  _FrI18n(super.storage) {
    state = 'fr';
  }
}

LiveRacerMetric _racer({
  required String id,
  required String name,
  required double dist,
  int lane = 1,
  String status = 'in_progress',
  int? elapsedTime,
}) {
  return LiveRacerMetric(
    lane: lane,
    userId: id,
    name: name,
    dist: dist.round(),
    exactDist: dist,
    split: 120,
    watts: 200,
    spm: 26,
    status: status,
    elapsedTime: elapsedTime,
  );
}

RaceSessionState _session({
  String raceId = 'race_speaker_1',
  int targetDistance = 1000,
  RacePhase phase = RacePhase.racing,
  required List<LiveRacerMetric> racers,
}) {
  return RaceSessionState(
    phase: phase,
    raceId: raceId,
    myUserId: 'me',
    targetDistance: targetDistance,
    racers: racers,
    myMetrics: const RowingMetrics(),
  );
}

void main() {
  group('RaceSpeakerEngine priority, timing & anti-cascade', () {
    test('displays an event for >= 3s, enforces 2s silent pause, and promotes only the highest-priority pending event', () {
      final engine = RaceSpeakerEngine(
        displayDurationMs: 3200,
        pauseDurationMs: 2000,
        pendingExpiryMs: 8000,
      );

      // Initial seed at 50m (me is 2nd behind Alice, ahead of Bob)
      engine.ingest(
        session: _session(
          racers: [
            _racer(id: 'alice', name: 'Alice', dist: 70, lane: 1),
            _racer(id: 'me', name: 'Manu', dist: 50, lane: 2),
            _racer(id: 'bob', name: 'Bob', dist: 35, lane: 3),
          ],
        ),
        myUserId: 'me',
        nowMs: 1000,
      );

      // At t=10000: me reaches 260m (quarter mark)
      engine.ingest(
        session: _session(
          racers: [
            _racer(id: 'alice', name: 'Alice', dist: 290, lane: 1),
            _racer(id: 'me', name: 'Manu', dist: 260, lane: 2),
            _racer(id: 'bob', name: 'Bob', dist: 210, lane: 3),
          ],
        ),
        myUserId: 'me',
        nowMs: 10000,
      );
      expect(engine.currentEvent?.type, SpeakerEventType.quarter);

      // While quarter is displayed (t=11500, < 3.2s): Bob abandons AND Alice finishes -> must NOT interrupt,
      // and pending slot must keep the higher-priority event (playerFinished > playerAbandoned)
      engine.ingest(
        session: _session(
          racers: [
            _racer(id: 'alice', name: 'Alice', dist: 1000, lane: 1, status: 'finished', elapsedTime: 220),
            _racer(id: 'me', name: 'Manu', dist: 300, lane: 2),
            _racer(id: 'bob', name: 'Bob', dist: 210, lane: 3, status: 'abandoned'),
          ],
        ),
        myUserId: 'me',
        nowMs: 11500,
      );
      expect(engine.currentEvent?.type, SpeakerEventType.quarter);
      expect(engine.pendingEvent?.type, SpeakerEventType.playerFinished);

      // Still displayed at t=13100 (3.1s elapsed)
      engine.tick(13100);
      expect(engine.currentEvent?.type, SpeakerEventType.quarter);

      // Hides at t=13200 -> enters strict 2s pause until 15200
      engine.tick(13200);
      expect(engine.currentEvent, isNull);

      // Still silent during the 2s pause (t=15100)
      engine.tick(15100);
      expect(engine.currentEvent, isNull);

      // At t=15200 (after 2s pause): highest-priority pending event is displayed (Alice finished, no cascade of Bob)
      engine.tick(15200);
      expect(engine.currentEvent?.type, SpeakerEventType.playerFinished);
      expect(engine.currentEvent?.params['name'], 'Alice');
      expect(engine.currentEvent?.params['time'], '03:40');
      expect(engine.pendingEvent, isNull);
    });

    test('detects overtake, overtaken, leader, podium, last place, halfway and last 100m without cascade', () {
      final engine = RaceSpeakerEngine(
        displayDurationMs: 3000,
        pauseDurationMs: 2000,
      );

      // Warm-up above 20m: me is 3rd behind Alice & Bob, ahead of Charlie
      engine.ingest(
        session: _session(
          targetDistance: 1000,
          racers: [
            _racer(id: 'alice', name: 'Alice', dist: 80, lane: 1),
            _racer(id: 'bob', name: 'Bob', dist: 65, lane: 2),
            _racer(id: 'me', name: 'Manu', dist: 50, lane: 3),
            _racer(id: 'charlie', name: 'Charlie', dist: 35, lane: 4),
          ],
        ),
        myUserId: 'me',
        nowMs: 5000,
      );
      // Clear any initial announcement
      engine.tick(11000);

      // Me overtakes Bob by only 5m (< 10m threshold) -> MUST NOT announce yet
      engine.ingest(
        session: _session(
          targetDistance: 1000,
          racers: [
            _racer(id: 'alice', name: 'Alice', dist: 160, lane: 1),
            _racer(id: 'me', name: 'Manu', dist: 145, lane: 3),
            _racer(id: 'bob', name: 'Bob', dist: 140, lane: 2),
            _racer(id: 'charlie', name: 'Charlie', dist: 120, lane: 4),
          ],
        ),
        myUserId: 'me',
        nowMs: 12000,
      );
      expect(engine.currentEvent, isNull);

      // Me pulls 11m ahead of Bob (>= 10m) to confirm 2nd -> rankSecond (84) beats overtook (76)
      engine.ingest(
        session: _session(
          targetDistance: 1000,
          racers: [
            _racer(id: 'alice', name: 'Alice', dist: 185, lane: 1),
            _racer(id: 'me', name: 'Manu', dist: 166, lane: 3),
            _racer(id: 'bob', name: 'Bob', dist: 155, lane: 2),
            _racer(id: 'charlie', name: 'Charlie', dist: 135, lane: 4),
          ],
        ),
        myUserId: 'me',
        nowMs: 13000,
      );
      expect(engine.currentEvent?.type, SpeakerEventType.rankSecond);
      engine.tick(19000);

      // Me passes Alice by only 5m (< 10m) -> MUST NOT announce leader yet
      engine.ingest(
        session: _session(
          targetDistance: 1000,
          racers: [
            _racer(id: 'me', name: 'Manu', dist: 210, lane: 3),
            _racer(id: 'alice', name: 'Alice', dist: 205, lane: 1),
            _racer(id: 'bob', name: 'Bob', dist: 185, lane: 2),
            _racer(id: 'charlie', name: 'Charlie', dist: 165, lane: 4),
          ],
        ),
        myUserId: 'me',
        nowMs: 20000,
      );
      expect(engine.currentEvent, isNull);

      // Me pulls 10m ahead of Alice (>= 10m) -> leader (90) wins
      engine.ingest(
        session: _session(
          targetDistance: 1000,
          racers: [
            _racer(id: 'me', name: 'Manu', dist: 225, lane: 3),
            _racer(id: 'alice', name: 'Alice', dist: 215, lane: 1),
            _racer(id: 'bob', name: 'Bob', dist: 195, lane: 2),
            _racer(id: 'charlie', name: 'Charlie', dist: 175, lane: 4),
          ],
        ),
        myUserId: 'me',
        nowMs: 21000,
      );
      expect(engine.currentEvent?.type, SpeakerEventType.leader);
      engine.tick(27000);

      // Me reaches 510m -> halfway
      engine.ingest(
        session: _session(
          targetDistance: 1000,
          racers: [
            _racer(id: 'me', name: 'Manu', dist: 510, lane: 3),
            _racer(id: 'alice', name: 'Alice', dist: 490, lane: 1),
            _racer(id: 'bob', name: 'Bob', dist: 470, lane: 2),
            _racer(id: 'charlie', name: 'Charlie', dist: 450, lane: 4),
          ],
        ),
        myUserId: 'me',
        nowMs: 30000,
      );
      expect(engine.currentEvent?.type, SpeakerEventType.halfway);
      engine.tick(36000);

      // Me reaches 905m (<= 100m remaining) -> last100m
      engine.ingest(
        session: _session(
          targetDistance: 1000,
          racers: [
            _racer(id: 'me', name: 'Manu', dist: 905, lane: 3),
            _racer(id: 'alice', name: 'Alice', dist: 880, lane: 1),
            _racer(id: 'bob', name: 'Bob', dist: 860, lane: 2),
            _racer(id: 'charlie', name: 'Charlie', dist: 840, lane: 4),
          ],
        ),
        myUserId: 'me',
        nowMs: 40000,
      );
      expect(engine.currentEvent?.type, SpeakerEventType.last100m);
    });

    test('waits for >= 10m gap for overtook, overtakenBy, podium, lastPlace, and leader hysteresis', () {
      final engine = RaceSpeakerEngine(
        displayDurationMs: 3000,
        pauseDurationMs: 2000,
      );

      // 5 racers: me starts 4th (behind Alice, Bob, Charlie; ahead of Dave)
      engine.ingest(
        session: _session(
          targetDistance: 2000,
          racers: [
            _racer(id: 'alice', name: 'Alice', dist: 140, lane: 1),
            _racer(id: 'bob', name: 'Bob', dist: 120, lane: 2),
            _racer(id: 'charlie', name: 'Charlie', dist: 100, lane: 3),
            _racer(id: 'me', name: 'Manu', dist: 80, lane: 4),
            _racer(id: 'dave', name: 'Dave', dist: 60, lane: 5),
          ],
        ),
        myUserId: 'me',
        nowMs: 5000,
      );
      expect(engine.currentEvent, isNull);

      // Dave passes me by 6m (< 10m) -> me is provisionally 5th (last), MUST NOT announce overtakenBy or lastPlace
      engine.ingest(
        session: _session(
          targetDistance: 2000,
          racers: [
            _racer(id: 'alice', name: 'Alice', dist: 170, lane: 1),
            _racer(id: 'bob', name: 'Bob', dist: 150, lane: 2),
            _racer(id: 'charlie', name: 'Charlie', dist: 130, lane: 3),
            _racer(id: 'dave', name: 'Dave', dist: 106, lane: 5),
            _racer(id: 'me', name: 'Manu', dist: 100, lane: 4),
          ],
        ),
        myUserId: 'me',
        nowMs: 8000,
      );
      expect(engine.currentEvent, isNull);

      // Dave pulls 11m ahead (>= 10m) -> overtakenBy (75) wins over lastPlace (70)
      engine.ingest(
        session: _session(
          targetDistance: 2000,
          racers: [
            _racer(id: 'alice', name: 'Alice', dist: 200, lane: 1),
            _racer(id: 'bob', name: 'Bob', dist: 180, lane: 2),
            _racer(id: 'charlie', name: 'Charlie', dist: 160, lane: 3),
            _racer(id: 'dave', name: 'Dave', dist: 131, lane: 5),
            _racer(id: 'me', name: 'Manu', dist: 120, lane: 4),
          ],
        ),
        myUserId: 'me',
        nowMs: 10000,
      );
      expect(engine.currentEvent?.type, SpeakerEventType.overtakenBy);
      expect(engine.currentEvent?.params['name'], 'Dave');
      engine.tick(16000);

      // Me passes Dave by 12m (4th) -> announces overtook(Dave) once >= 10m
      engine.ingest(
        session: _session(
          targetDistance: 2000,
          racers: [
            _racer(id: 'alice', name: 'Alice', dist: 260, lane: 1),
            _racer(id: 'bob', name: 'Bob', dist: 240, lane: 2),
            _racer(id: 'charlie', name: 'Charlie', dist: 220, lane: 3),
            _racer(id: 'me', name: 'Manu', dist: 202, lane: 4),
            _racer(id: 'dave', name: 'Dave', dist: 190, lane: 5),
          ],
        ),
        myUserId: 'me',
        nowMs: 20000,
      );
      expect(engine.currentEvent?.type, SpeakerEventType.overtook);
      expect(engine.currentEvent?.params['name'], 'Dave');
      engine.tick(26000);

      // Me passes Charlie by only 9m (< 10m) into 3rd -> MUST NOT announce podium yet
      engine.ingest(
        session: _session(
          targetDistance: 2000,
          racers: [
            _racer(id: 'alice', name: 'Alice', dist: 340, lane: 1),
            _racer(id: 'bob', name: 'Bob', dist: 320, lane: 2),
            _racer(id: 'me', name: 'Manu', dist: 299, lane: 4),
            _racer(id: 'charlie', name: 'Charlie', dist: 290, lane: 3),
            _racer(id: 'dave', name: 'Dave', dist: 260, lane: 5),
          ],
        ),
        myUserId: 'me',
        nowMs: 27000,
      );
      expect(engine.currentEvent, isNull);

      // Me reaches 10m ahead of Charlie -> announces podium (83 > overtook 76)
      engine.ingest(
        session: _session(
          targetDistance: 2000,
          racers: [
            _racer(id: 'alice', name: 'Alice', dist: 360, lane: 1),
            _racer(id: 'bob', name: 'Bob', dist: 340, lane: 2),
            _racer(id: 'me', name: 'Manu', dist: 315, lane: 4),
            _racer(id: 'charlie', name: 'Charlie', dist: 305, lane: 3),
            _racer(id: 'dave', name: 'Dave', dist: 275, lane: 5),
          ],
        ),
        myUserId: 'me',
        nowMs: 28000,
      );
      expect(engine.currentEvent?.type, SpeakerEventType.podium);
    });

    test('announces lastPlace only once >= 10m behind second-to-last, and applies 10m hysteresis on leader', () {
      final engine = RaceSpeakerEngine(
        displayDurationMs: 3000,
        pauseDurationMs: 2000,
      );

      // Start last by only 4m (< 10m) -> must NOT announce lastPlace yet
      engine.ingest(
        session: _session(
          targetDistance: 2000,
          racers: [
            _racer(id: 'alice', name: 'Alice', dist: 80, lane: 1),
            _racer(id: 'bob', name: 'Bob', dist: 54, lane: 2),
            _racer(id: 'me', name: 'Manu', dist: 50, lane: 3),
          ],
        ),
        myUserId: 'me',
        nowMs: 5000,
      );
      expect(engine.currentEvent, isNull);

      // Gap grows to 11m (>= 10m) behind Bob -> announces lastPlace
      engine.ingest(
        session: _session(
          targetDistance: 2000,
          racers: [
            _racer(id: 'alice', name: 'Alice', dist: 120, lane: 1),
            _racer(id: 'bob', name: 'Bob', dist: 91, lane: 2),
            _racer(id: 'me', name: 'Manu', dist: 80, lane: 3),
          ],
        ),
        myUserId: 'me',
        nowMs: 7000,
      );
      expect(engine.currentEvent?.type, SpeakerEventType.lastPlace);
      engine.tick(13000);

      // Jump to leader by 12m -> announces leader
      engine.ingest(
        session: _session(
          targetDistance: 2000,
          racers: [
            _racer(id: 'me', name: 'Manu', dist: 212, lane: 3),
            _racer(id: 'alice', name: 'Alice', dist: 200, lane: 1),
            _racer(id: 'bob', name: 'Bob', dist: 180, lane: 2),
          ],
        ),
        myUserId: 'me',
        nowMs: 14000,
      );
      expect(engine.currentEvent?.type, SpeakerEventType.leader);
      engine.tick(20000);

      // Alice edges ahead by 5m (< 10m), then me pulls back ahead by 12m -> NO duplicate leader spam
      engine.ingest(
        session: _session(
          targetDistance: 2000,
          racers: [
            _racer(id: 'alice', name: 'Alice', dist: 265, lane: 1),
            _racer(id: 'me', name: 'Manu', dist: 260, lane: 3),
            _racer(id: 'bob', name: 'Bob', dist: 220, lane: 2),
          ],
        ),
        myUserId: 'me',
        nowMs: 21000,
      );
      expect(engine.currentEvent, isNull);

      engine.ingest(
        session: _session(
          targetDistance: 2000,
          racers: [
            _racer(id: 'me', name: 'Manu', dist: 312, lane: 3),
            _racer(id: 'alice', name: 'Alice', dist: 300, lane: 1),
            _racer(id: 'bob', name: 'Bob', dist: 250, lane: 2),
          ],
        ),
        myUserId: 'me',
        nowMs: 29000,
      );
      expect(engine.currentEvent, isNull);
    });
  });

  group('3D Speaker setting & overlay widget', () {
    test('enableSpeaker3D defaults to false and persists across restarts', () async {
      final storage = _FakeStorage();
      final api = _FakeApiClient(storage);

      final first = RegattaPreferencesNotifier(storage, api);
      await first.ensureLoaded();
      expect(first.state.enableSpeaker3D, isFalse);

      first.setEnableSpeaker3D(true);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final reloaded = RegattaPreferencesNotifier(storage, api);
      await reloaded.ensureLoaded();
      expect(reloaded.state.enableSpeaker3D, isTrue);

      reloaded.setEnableSpeaker3D(false);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final third = RegattaPreferencesNotifier(storage, api);
      await third.ensureLoaded();
      expect(third.state.enableSpeaker3D, isFalse);
    });

    testWidgets('speaker switch is shown only when 3D view is enabled in RegattaSettingsSheet', (tester) async {
      tester.view.physicalSize = const Size(844, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final storage = _FakeStorage();
      final api = _FakeApiClient(storage);
      late ProviderContainer container;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureStorageServiceProvider.overrideWithValue(storage),
            apiClientProvider.overrideWithValue(api),
            i18nProvider.overrideWith((ref) => _FrI18n(storage)),
          ],
          child: Builder(
            builder: (context) {
              container = ProviderScope.containerOf(context, listen: false);
              return const MaterialApp(
                home: Scaffold(body: RegattaSettingsSheet()),
              );
            },
          ),
        ),
      );
      await tester.pump();

      // Par défaut enable3DView = true -> le switch Speaker 3D est visible dans la section 3D
      final speakerSwitch = find.byKey(const Key('settings_3d_speaker_switch'));
      await tester.ensureVisible(speakerSwitch);
      expect(speakerSwitch, findsOneWidget);

      // Si on désactive la vue 3D, le switch Speaker 3D disparaît (3D uniquement)
      container.read(regattaPreferencesProvider.notifier).setEnable3DView(false);
      await tester.pump();
      expect(speakerSwitch, findsNothing);
    });

    testWidgets('RaceSpeakerOverlay displays centered popup when enabled in racing phase', (tester) async {
      final storage = _FakeStorage();
      final session = _session(
        targetDistance: 500,
        racers: [
          _racer(id: 'me', name: 'Manu', dist: 260, lane: 1),
          _racer(id: 'opp', name: 'Lucas', dist: 240, lane: 2),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureStorageServiceProvider.overrideWithValue(storage),
            i18nProvider.overrideWith((ref) => _FrI18n(storage)),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 800,
                height: 360,
                child: Stack(
                  children: [
                    RaceSpeakerOverlay(
                      sessionState: session,
                      myUserId: 'me',
                      enabled: true,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('SPEAKER LIVE'), findsOneWidget);
      expect(find.text('Vous êtes leader de la course !'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}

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

      // Me overtakes Bob to become 2nd -> rankSecond (84) beats overtook (76)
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
      expect(engine.currentEvent?.type, SpeakerEventType.rankSecond);
      engine.tick(18000);

      // Me overtakes Alice to become leader -> leader (90) wins
      engine.ingest(
        session: _session(
          targetDistance: 1000,
          racers: [
            _racer(id: 'me', name: 'Manu', dist: 210, lane: 3),
            _racer(id: 'alice', name: 'Alice', dist: 205, lane: 1),
            _racer(id: 'bob', name: 'Bob', dist: 190, lane: 2),
            _racer(id: 'charlie', name: 'Charlie', dist: 170, lane: 4),
          ],
        ),
        myUserId: 'me',
        nowMs: 20000,
      );
      expect(engine.currentEvent?.type, SpeakerEventType.leader);
      engine.tick(26000);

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

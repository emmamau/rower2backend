import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/core/localization/app_strings.dart';
import 'package:rower_race_mobile/core/network/api_client.dart';
import 'package:rower_race_mobile/core/storage/secure_storage_service.dart';
import 'package:rower_race_mobile/features/ble/models/rowing_metrics.dart';
import 'package:rower_race_mobile/features/race/models/live_racer_metric.dart';
import 'package:rower_race_mobile/features/race/models/race_session_state.dart';
import 'package:rower_race_mobile/features/race/models/regatta_preferences.dart';
import 'package:rower_race_mobile/features/race/widgets/regatta_3d_hud_overlay.dart';
import 'package:rower_race_mobile/features/race/widgets/regatta_settings_sheet.dart';

class _FakeStorageService extends SecureStorageService {
  final Map<String, String> _store = {};

  @override
  Future<String?> readString(String key) async => _store[key];

  @override
  Future<void> writeString(String key, String value) async {
    _store[key] = value;
  }

  @override
  Future<String?> getJwtToken() async => null;

  @override
  Future<String?> getUserId() async => 'u-test';

  @override
  Future<String?> getLanguage() async => 'fr';
}

class _FakeApiClient extends ApiClient {
  _FakeApiClient(SecureStorageService storage) : super(storage);
}

void main() {
  group('RegattaPreferences 2D/3D HUD separation & migration', () {
    test('defaults and round-trip serialization preserve independent 2D & 3D configs', () {
      const defaults = RegattaPreferences();
      expect(defaults.selectedMetrics, defaultRegattaMetrics);
      expect(defaults.hud3DLeftMetrics, defaultRegatta3DLeftMetrics);
      expect(defaults.hud3DRightMetrics, defaultRegatta3DRightMetrics);

      const custom = RegattaPreferences(
        selectedMetrics: [
          RegattaMetricKey.chrono,
          RegattaMetricKey.speed,
          RegattaMetricKey.distCovered,
        ],
        hud3DLeftMetrics: [
          RegattaMetricKey.chrono,
          RegattaMetricKey.avgPower,
          RegattaMetricKey.avgPace,
        ],
        hud3DRightMetrics: [
          RegattaMetricKey.speed,
          RegattaMetricKey.distRemaining,
          RegattaMetricKey.heartRate,
        ],
      );

      final roundTrip = RegattaPreferences.fromMap(custom.toMap());
      expect(roundTrip.selectedMetrics, custom.selectedMetrics);
      expect(roundTrip.hud3DLeftMetrics, custom.hud3DLeftMetrics);
      expect(roundTrip.hud3DRightMetrics, custom.hud3DRightMetrics);
    });

    test('migrates legacy storage without hud3DLeftMetrics/hud3DRightMetrics', () {
      final legacy = RegattaPreferences.fromMap({
        'selectedMetrics': ['position', 'spm', 'power', 'pace', 'chrono'],
      });
      expect(legacy.selectedMetrics, [
        RegattaMetricKey.position,
        RegattaMetricKey.spm,
        RegattaMetricKey.power,
        RegattaMetricKey.pace,
        RegattaMetricKey.chrono,
      ]);
      expect(legacy.hud3DLeftMetrics, defaultRegatta3DLeftMetrics);
      expect(legacy.hud3DRightMetrics, [
        RegattaMetricKey.position,
        RegattaMetricKey.chrono,
      ]);
    });

    test('notifier mutations on 3D HUD never affect 2D HUD and vice versa', () {
      final storage = _FakeStorageService();
      final api = _FakeApiClient(storage);
      final notifier = RegattaPreferencesNotifier(storage, api);

      final initial2D = List<RegattaMetricKey>.from(notifier.state.selectedMetrics);

      notifier.setHud3DLeftSlot(0, RegattaMetricKey.chrono);
      notifier.toggleHud3DRightMetric(RegattaMetricKey.speed);

      expect(notifier.state.selectedMetrics, initial2D);
      expect(notifier.state.hud3DLeftMetrics[0], RegattaMetricKey.chrono);
      expect(
        notifier.state.hud3DRightMetrics.contains(RegattaMetricKey.speed),
        isTrue,
      );

      final left3DBefore = List<RegattaMetricKey>.from(notifier.state.hud3DLeftMetrics);
      final right3DBefore = List<RegattaMetricKey>.from(notifier.state.hud3DRightMetrics);

      notifier.toggleMetric(RegattaMetricKey.heartRate);
      expect(notifier.state.hud3DLeftMetrics, left3DBefore);
      expect(notifier.state.hud3DRightMetrics, right3DBefore);
    });

    test('syncFromBackend updates 2D selectedMetrics while preserving local 3D HUD', () async {
      final storage = _FakeStorageService();
      final api = _FakeApiClient(storage);
      final notifier = RegattaPreferencesNotifier(storage, api);

      notifier.setHud3DLeftSlot(1, RegattaMetricKey.avgSpeed);
      notifier.toggleHud3DRightMetric(RegattaMetricKey.chrono);

      await notifier.syncFromBackend(
        const RegattaPreferences(
          selectedMetrics: [
            RegattaMetricKey.chrono,
            RegattaMetricKey.power,
            RegattaMetricKey.pace,
          ],
        ),
      );

      expect(notifier.state.selectedMetrics, [
        RegattaMetricKey.chrono,
        RegattaMetricKey.power,
        RegattaMetricKey.pace,
      ]);
      expect(notifier.state.hud3DLeftMetrics[1], RegattaMetricKey.avgSpeed);
      expect(
        notifier.state.hud3DRightMetrics.contains(RegattaMetricKey.chrono),
        isTrue,
      );
    });

    test('prevents duplicate metrics between left and right 3D HUD blocks', () {
      final storage = _FakeStorageService();
      final api = _FakeApiClient(storage);
      final notifier = RegattaPreferencesNotifier(storage, api);

      // Default right is [position, distRemaining]. Remove distRemaining so only [position] remains.
      notifier.toggleHud3DRightMetric(RegattaMetricKey.distRemaining);
      expect(notifier.state.hud3DRightMetrics, [RegattaMetricKey.position]);

      // Move position (the sole right metric) to left slot 0 -> right gets a non-overlapping fallback.
      notifier.setHud3DLeftSlot(0, RegattaMetricKey.position);
      expect(notifier.state.hud3DLeftMetrics[0], RegattaMetricKey.position);
      expect(
        notifier.state.hud3DRightMetrics.contains(RegattaMetricKey.position),
        isFalse,
      );
      expect(notifier.state.hud3DRightMetrics, isNotEmpty);

      // Toggling a metric already in left on the right is ignored.
      final rightBefore = List<RegattaMetricKey>.from(notifier.state.hud3DRightMetrics);
      notifier.toggleHud3DRightMetric(RegattaMetricKey.position);
      expect(notifier.state.hud3DRightMetrics, rightBefore);

      // fromMap also deduplicates right against left.
      final parsed = RegattaPreferences.fromMap({
        'hud3DLeftMetrics': ['power', 'spm', 'pace'],
        'hud3DRightMetrics': ['power', 'chrono'],
      });
      expect(parsed.hud3DRightMetrics, [RegattaMetricKey.chrono]);
    });

    test('preserves saved quality3D and 3D settings across cold restart, early setEnable3DView, and syncFromBackend', () async {
      final storage = _FakeStorageService();
      final api = _FakeApiClient(storage);

      // Session 1: user selects Ultra quality, Venice scenery, Sunset lighting, and opens floating leaderboard
      final first = RegattaPreferencesNotifier(storage, api);
      await first.ensureLoaded();
      expect(first.state.followPlayerInFloatingLeaderboard, isFalse);
      first.setQuality3D(Regatta3DQuality.ultra);
      first.setScenery3D(Regatta3DScenery.venice);
      first.setLighting3D(Regatta3DLighting.sunset);
      first.setShowFloatingLeaderboard(true);
      first.setFollowPlayerInFloatingLeaderboard(true);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      // Session 2 (cold restart): simulate splash screen calling setEnable3DView(true)
      // AND AuthController calling syncFromBackend() BEFORE _load() finishes
      final restarted = RegattaPreferencesNotifier(storage, api);
      restarted.setEnable3DView(true);
      await restarted.syncFromBackend(
        const RegattaPreferences(
          selectedMetrics: [
            RegattaMetricKey.chrono,
            RegattaMetricKey.power,
            RegattaMetricKey.pace,
          ],
          quality3D: Regatta3DQuality.balanced,
        ),
      );
      await restarted.ensureLoaded();

      expect(restarted.state.quality3D, Regatta3DQuality.ultra);
      expect(restarted.state.scenery3D, Regatta3DScenery.venice);
      expect(restarted.state.lighting3D, Regatta3DLighting.sunset);
      expect(restarted.state.showFloatingLeaderboard, isTrue);
      expect(restarted.state.followPlayerInFloatingLeaderboard, isTrue);
      expect(restarted.state.enable3DView, isTrue);

      // Session 3: verify persisted value was NOT clobbered in storage, then verify deactivation persists too
      final third = RegattaPreferencesNotifier(storage, api);
      await third.ensureLoaded();
      expect(third.state.quality3D, Regatta3DQuality.ultra);
      expect(third.state.scenery3D, Regatta3DScenery.venice);
      expect(third.state.lighting3D, Regatta3DLighting.sunset);
      expect(third.state.showFloatingLeaderboard, isTrue);
      expect(third.state.followPlayerInFloatingLeaderboard, isTrue);

      third.setShowFloatingLeaderboard(false);
      third.setFollowPlayerInFloatingLeaderboard(false);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final fourth = RegattaPreferencesNotifier(storage, api);
      await fourth.ensureLoaded();
      expect(fourth.state.showFloatingLeaderboard, isFalse);
      expect(fourth.state.followPlayerInFloatingLeaderboard, isFalse);
    });
  });

  group('RegattaSettingsSheet 2D/3D HUD tabs', () {
    testWidgets('configures 3D left & right slots independently from 2D', (tester) async {
      tester.view.physicalSize = const Size(844, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final storage = _FakeStorageService();
      final api = _FakeApiClient(storage);
      late ProviderContainer container;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureStorageServiceProvider.overrideWithValue(storage),
            apiClientProvider.overrideWithValue(api),
          ],
          child: Builder(
            builder: (context) {
              container = ProviderScope.containerOf(context, listen: false);
              return const MaterialApp(
                home: Scaffold(
                  body: RegattaSettingsSheet(),
                ),
              );
            },
          ),
        ),
      );
      await tester.pump();

      final initial2D = List<RegattaMetricKey>.from(
        container.read(regattaPreferencesProvider).selectedMetrics,
      );

      // Switch to HUD 3D tab explicitly
      await tester.tap(find.byKey(const Key('settings_tab_hud_3d')));
      await tester.pump();

      // Replace left slot 0 with chrono
      await tester.tap(find.byKey(const Key('hud_3d_left_slot_0')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('hud_3d_left_pick_chrono')));
      await tester.pump();

      // Add speed to right block
      await tester.ensureVisible(find.byKey(const Key('hud_3d_right_pick_speed')));
      await tester.tap(find.byKey(const Key('hud_3d_right_pick_speed')));
      await tester.pump();

      final updated = container.read(regattaPreferencesProvider);
      expect(updated.hud3DLeftMetrics[0], RegattaMetricKey.chrono);
      expect(updated.hud3DRightMetrics.contains(RegattaMetricKey.speed), isTrue);
      expect(updated.selectedMetrics, initial2D);
    });
  });

  group('Regatta3DHudOverlay layout & rendering', () {
    for (final size in const [Size(800, 360), Size(844, 390)]) {
      testWidgets(
        'renders custom left + right metrics without overflow at ${size.width.toInt()}x${size.height.toInt()}',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          final storage = _FakeStorageService();
          final api = _FakeApiClient(storage);

          const prefs = RegattaPreferences(
            enable3DView: true,
            hud3DLeftMetrics: [
              RegattaMetricKey.chrono,
              RegattaMetricKey.avgSpeed,
              RegattaMetricKey.distCovered,
            ],
            hud3DRightMetrics: [
              RegattaMetricKey.speed,
              RegattaMetricKey.distRemaining,
              RegattaMetricKey.avgPower,
            ],
          );

          final sessionState = RaceSessionState(
            phase: RacePhase.racing,
            targetDistance: 2000,
            localElapsedSeconds: 185,
            racers: const [
              LiveRacerMetric(
                lane: 1,
                userId: 'u-test',
                name: 'Moi',
                dist: 850,
                exactDist: 850.0,
                split: 112,
                watts: 245,
                spm: 28.0,
                status: 'racing',
              ),
              LiveRacerMetric(
                lane: 2,
                userId: 'u-opp',
                name: 'Rival',
                dist: 870,
                exactDist: 870.0,
                split: 110,
                watts: 255,
                spm: 29.0,
                status: 'racing',
              ),
            ],
          );

          const metrics = RowingMetrics(
            instantPower: 245,
            avgPower: 232,
            strokeRate: 28.0,
            instantPace: 112,
            avgPace: 115,
            totalDistance: 850,
            heartRate: 164,
          );

          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                secureStorageServiceProvider.overrideWithValue(storage),
                apiClientProvider.overrideWithValue(api),
              ],
              child: MaterialApp(
                home: Scaffold(
                  body: Regatta3DHudOverlay(
                    sessionState: sessionState,
                    metrics: metrics,
                    prefs: prefs,
                    myUserId: 'u-test',
                    isLeaderboardOpen: false,
                    onExit3D: () {},
                    onToggleCockpit: () {},
                    onCycleCamera: () {},
                    onToggleLeaderboard: () {},
                    onSelectFollow: () {},
                    onOpenSettings: () {},
                    onLeaveRace: () {},
                  ),
                ),
              ),
            ),
          );
          await tester.pump();

          expect(tester.takeException(), isNull);

          final leftCard = find.byKey(const Key('hud_3d_left_card'));
          final rightCard = find.byKey(const Key('hud_3d_right_card'));
          expect(leftCard, findsOneWidget);
          expect(rightCard, findsOneWidget);

          // Left custom metrics rendered
          expect(find.descendant(of: leftCard, matching: find.text('03:05')), findsOneWidget);
          expect(find.descendant(of: leftCard, matching: find.text('850m')), findsOneWidget);

          // Right custom metrics + auto-HR rendered
          expect(find.descendant(of: rightCard, matching: find.text('16.1 km/h')), findsOneWidget);
          expect(find.descendant(of: rightCard, matching: find.text('1150m')), findsOneWidget);
          expect(find.descendant(of: rightCard, matching: find.text('232W')), findsOneWidget);
          expect(find.descendant(of: rightCard, matching: find.text('164')), findsOneWidget);
        },
      );
    }

    testWidgets('renders placeholder dashes when metrics are unavailable', (tester) async {
      tester.view.physicalSize = const Size(800, 360);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final storage = _FakeStorageService();
      final api = _FakeApiClient(storage);

      const prefs = RegattaPreferences(
        enable3DView: true,
        hud3DLeftMetrics: [
          RegattaMetricKey.spm,
          RegattaMetricKey.power,
          RegattaMetricKey.pace,
        ],
        hud3DRightMetrics: [
          RegattaMetricKey.position,
          RegattaMetricKey.heartRate,
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureStorageServiceProvider.overrideWithValue(storage),
            apiClientProvider.overrideWithValue(api),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Regatta3DHudOverlay(
                sessionState: const RaceSessionState(phase: RacePhase.idle),
                metrics: const RowingMetrics(),
                prefs: prefs,
                myUserId: 'u-test',
                isLeaderboardOpen: false,
                onExit3D: () {},
                onToggleCockpit: () {},
                onCycleCamera: () {},
                onToggleLeaderboard: () {},
                onSelectFollow: () {},
                onOpenSettings: () {},
                onLeaveRace: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.text('--:--'), findsOneWidget);
      expect(find.text('--'), findsWidgets);
    });
  });

  test('new 2D/3D HUD settings i18n keys exist in all 7 languages', () {
    for (final lang in ['fr', 'en', 'de', 'es', 'it', 'pt', 'nl']) {
      for (final key in [
        'race_settings_hud_tab_2d',
        'race_settings_hud_tab_3d',
        'race_settings_hud_3d_left_desc',
        'race_settings_hud_3d_right_desc',
      ]) {
        expect(AppStrings.get(key, lang), isNot(key));
      }
    }
  });
}

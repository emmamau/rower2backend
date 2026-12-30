import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/core/network/api_client.dart';
import 'package:rower_race_mobile/core/storage/secure_storage_service.dart';
import 'package:rower_race_mobile/features/ble/models/rowing_metrics.dart';
import 'package:rower_race_mobile/features/race/models/live_racer_metric.dart';
import 'package:rower_race_mobile/features/race/models/race_session_state.dart';
import 'package:rower_race_mobile/features/race/models/regatta_preferences.dart';
import 'package:rower_race_mobile/features/race/models/stroke_power_tracker.dart';
import 'package:rower_race_mobile/features/race/widgets/regatta_3d_hud_overlay.dart';

class _FakeStorageService extends SecureStorageService {
  final Map<String, String> _values = {};

  @override
  Future<String?> readString(String key) async => _values[key];

  @override
  Future<void> writeString(String key, String value) async {
    _values[key] = value;
  }

  @override
  Future<String?> getJwtToken() async => null;

  @override
  Future<String?> getUserId() async => null;
}

class _FakeApiClient extends ApiClient {
  _FakeApiClient(super.storage);
}

void main() {
  group('StrokePowerHistoryTracker', () {
    test('records peak watts per stroke and slices only the last X strokes', () {
      final tracker = StrokePowerHistoryTracker();
      tracker.syncRaceContext(raceId: 'RACE_1', phase: RacePhase.racing);

      for (int stroke = 1; stroke <= 35; stroke++) {
        // Intra-stroke drive peak then recovery dip before next stroke count
        tracker.recordMetrics(
          instantPower: 180 + stroke * 3,
          strokeCount: stroke,
          strokeRate: 26.0,
          elapsedSeconds: stroke * 2,
          timestampMs: stroke * 2000,
        );
      }

      expect(tracker.totalStrokesRecorded, 35);
      final last10 = tracker.recentStrokes(10);
      expect(last10.length, 10);
      expect(last10.first.strokeNumber, 26);
      expect(last10.last.strokeNumber, 35);
      expect(last10.last.watts, 180 + 35 * 3);

      final last20 = tracker.recentStrokes(20);
      expect(last20.length, 20);
      expect(last20.first.strokeNumber, 16);

      final last50 = tracker.recentStrokes(50);
      expect(last50.length, 35);

      expect(tracker.windowPeakWatts(10), 180 + 35 * 3);
      expect(tracker.windowAverageWatts(10), greaterThan(250));
    });

    test('synthesizes strokes by SPM cadence when strokeCount stays 0', () {
      final tracker = StrokePowerHistoryTracker();
      tracker.syncRaceContext(raceId: 'RACE_FALLBACK', phase: RacePhase.racing);

      // 30 SPM -> 2000ms cadence interval
      expect(
        tracker.recordMetrics(
          instantPower: 210,
          strokeCount: 0,
          strokeRate: 30.0,
          elapsedSeconds: 2,
          timestampMs: 1000,
        ),
        isTrue,
      );
      // Too early (< 2000ms) -> ignored as new stroke, but captures peak (240W)
      expect(
        tracker.recordMetrics(
          instantPower: 240,
          strokeCount: 0,
          strokeRate: 30.0,
          elapsedSeconds: 3,
          timestampMs: 2000,
        ),
        isFalse,
      );
      // After 2000ms -> records synthetic stroke #2 with captured peak 240W
      expect(
        tracker.recordMetrics(
          instantPower: 225,
          strokeCount: 0,
          strokeRate: 30.0,
          elapsedSeconds: 4,
          timestampMs: 3100,
        ),
        isTrue,
      );

      expect(tracker.totalStrokesRecorded, 2);
      expect(tracker.allSamples[0].watts, 210);
      expect(tracker.allSamples[1].watts, 240);
    });

    test('resets cleanly on new raceId or return to lobbyWaiting', () {
      final tracker = StrokePowerHistoryTracker();
      tracker.syncRaceContext(raceId: 'RACE_A', phase: RacePhase.racing);
      tracker.recordMetrics(
        instantPower: 250,
        strokeCount: 1,
        strokeRate: 28.0,
        elapsedSeconds: 2,
      );
      expect(tracker.totalStrokesRecorded, 1);

      tracker.syncRaceContext(raceId: 'RACE_B', phase: RacePhase.racing);
      expect(tracker.totalStrokesRecorded, 0);

      tracker.recordMetrics(
        instantPower: 260,
        strokeCount: 1,
        strokeRate: 28.0,
        elapsedSeconds: 2,
      );
      expect(tracker.totalStrokesRecorded, 1);

      tracker.syncRaceContext(raceId: 'RACE_B', phase: RacePhase.lobbyWaiting);
      expect(tracker.totalStrokesRecorded, 0);
    });
  });

  group('RegattaPreferences power chart persistence', () {
    test('serializes, deserializes and normalizes power chart settings', () {
      const prefs = RegattaPreferences(
        showPowerChart3D: true,
        powerChartStrokes3D: 30,
        powerChartType3D: PowerChartType3D.bars,
      );
      final roundtrip = RegattaPreferences.fromMap(prefs.toMap());
      expect(roundtrip.showPowerChart3D, isTrue);
      expect(roundtrip.powerChartStrokes3D, 30);
      expect(roundtrip.powerChartType3D, PowerChartType3D.bars);

      final invalid = RegattaPreferences.fromMap({
        'showPowerChart3D': 'invalid',
        'powerChartStrokes3D': 999,
        'powerChartType3D': 'unknown',
      });
      expect(invalid.showPowerChart3D, isFalse);
      expect(invalid.powerChartStrokes3D, 20);
      expect(invalid.powerChartType3D, PowerChartType3D.area);
    });

    test('notifier toggles visibility and cycles scale & chart type', () async {
      final storage = _FakeStorageService();
      final api = _FakeApiClient(storage);
      final notifier = RegattaPreferencesNotifier(storage, api);
      await notifier.ensureLoaded();

      expect(notifier.state.showPowerChart3D, isFalse);
      expect(notifier.state.powerChartStrokes3D, 20);
      expect(notifier.state.powerChartType3D, PowerChartType3D.area);

      notifier.toggleShowPowerChart3D();
      expect(notifier.state.showPowerChart3D, isTrue);

      notifier.cyclePowerChartStrokes3D();
      expect(notifier.state.powerChartStrokes3D, 30);
      notifier.cyclePowerChartStrokes3D();
      expect(notifier.state.powerChartStrokes3D, 50);
      notifier.cyclePowerChartStrokes3D();
      expect(notifier.state.powerChartStrokes3D, 10);
      notifier.cyclePowerChartStrokes3D();
      expect(notifier.state.powerChartStrokes3D, 20);

      notifier.cyclePowerChartType3D();
      expect(notifier.state.powerChartType3D, PowerChartType3D.bars);
      notifier.cyclePowerChartType3D();
      expect(notifier.state.powerChartType3D, PowerChartType3D.line);
      notifier.cyclePowerChartType3D();
      expect(notifier.state.powerChartType3D, PowerChartType3D.area);
    });
  });

  group('Regatta3DHudOverlay instant power chart popup', () {
    testWidgets(
      'shows toggle icon right of power, opens right-half 1/5-height popup above HUD and switches scale/type without overflow',
      (tester) async {
        const viewport = Size(844, 390);
        tester.view.physicalSize = viewport;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final storage = _FakeStorageService();
        final api = _FakeApiClient(storage);

        const sessionState = RaceSessionState(
          raceId: 'RACE_POWER_3D',
          phase: RacePhase.racing,
          targetDistance: 2000,
          localElapsedSeconds: 45,
          racers: [
            LiveRacerMetric(
              lane: 1,
              userId: 'u-me',
              name: 'Moi',
              dist: 240,
              exactDist: 240.0,
              split: 115,
              watts: 245,
              spm: 28.0,
              status: 'racing',
            ),
          ],
        );

        const initialMetrics = RowingMetrics(
          instantPower: 245,
          avgPower: 230,
          strokeRate: 28.0,
          instantPace: 115,
          strokeCount: 1,
          totalDistance: 240,
        );
        final metricsNotifier = ValueNotifier<RowingMetrics>(initialMetrics);
        addTearDown(metricsNotifier.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              secureStorageServiceProvider.overrideWithValue(storage),
              apiClientProvider.overrideWithValue(api),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: ValueListenableBuilder<RowingMetrics>(
                  valueListenable: metricsNotifier,
                  builder: (context, currentMetrics, _) {
                    return Consumer(
                      builder: (context, ref, _) {
                        final prefs = ref.watch(regattaPreferencesProvider);
                        return Regatta3DHudOverlay(
                          sessionState: sessionState,
                          metrics: currentMetrics,
                          prefs: prefs,
                          myUserId: 'u-me',
                          isLeaderboardOpen: false,
                          onExit3D: () {},
                          onToggleCockpit: () {},
                          onCycleCamera: () {},
                          onToggleLeaderboard: () {},
                          onSelectFollow: () {},
                          onOpenSettings: () {},
                          onLeaveRace: () {},
                        );
                      },
                    );
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);

        // Toggle icon sits to the right of the power value text
        final powerTextFinder = find.text('245W');
        final toggleFinder = find.byKey(const Key('hud_3d_power_chart_toggle'));
        expect(powerTextFinder, findsOneWidget);
        expect(toggleFinder, findsOneWidget);
        expect(
          tester.getRect(toggleFinder).left,
          greaterThan(tester.getRect(powerTextFinder).left),
        );

        // Popup hidden by default
        expect(find.byKey(const Key('power_chart_3d_popup')), findsNothing);

        // Feed several strokes before opening to verify history capture while closed
        for (int s = 2; s <= 15; s++) {
          metricsNotifier.value = initialMetrics.copyWith(
            instantPower: 200 + (s % 5) * 25,
            strokeCount: s,
            totalDistance: 240 + s * 10,
          );
          await tester.pump();
        }

        // Open popup by tapping icon right of power
        await tester.tap(toggleFinder);
        await tester.pump();
        expect(tester.takeException(), isNull);

        final popupFinder = find.byKey(const Key('power_chart_3d_popup'));
        final leftHudFinder = find.byKey(const Key('hud_3d_left_card'));
        final rightHudFinder = find.byKey(const Key('hud_3d_right_card'));
        expect(popupFinder, findsOneWidget);
        expect(find.byKey(const Key('power_chart_3d_canvas')), findsOneWidget);

        final popupRect = tester.getRect(popupFinder);
        final hudTop = tester.getRect(leftHudFinder).top <
                tester.getRect(rightHudFinder).top
            ? tester.getRect(leftHudFinder).top
            : tester.getRect(rightHudFinder).top;

        // Positioned on right half of screen, 1/5 height, strictly above HUD
        expect(popupRect.width, closeTo(viewport.width * 0.50, 2.0));
        expect(popupRect.height, closeTo(viewport.height * 0.20, 2.0));
        expect(popupRect.left, greaterThanOrEqualTo(viewport.width * 0.45));
        expect(popupRect.bottom, lessThanOrEqualTo(hudTop));

        // Cycle scale (20 -> 30 -> 50 -> 10) directly inside popup
        final scaleBtn = find.byKey(const Key('power_chart_3d_scale_btn'));
        expect(scaleBtn, findsOneWidget);
        expect(find.descendant(of: scaleBtn, matching: find.textContaining('20')), findsOneWidget);

        await tester.tap(scaleBtn);
        await tester.pump();
        expect(find.descendant(of: scaleBtn, matching: find.textContaining('30')), findsOneWidget);

        await tester.tap(scaleBtn);
        await tester.pump();
        expect(find.descendant(of: scaleBtn, matching: find.textContaining('50')), findsOneWidget);

        await tester.tap(scaleBtn);
        await tester.pump();
        expect(find.descendant(of: scaleBtn, matching: find.textContaining('10')), findsOneWidget);

        // Cycle chart type (area -> bars -> line) directly inside popup without exceptions
        final typeBtn = find.byKey(const Key('power_chart_3d_type_btn'));
        expect(typeBtn, findsOneWidget);
        await tester.tap(typeBtn);
        await tester.pump();
        expect(tester.takeException(), isNull);

        await tester.tap(typeBtn);
        await tester.pump();
        expect(tester.takeException(), isNull);

        // Close popup via close button
        await tester.tap(find.byKey(const Key('power_chart_3d_close_btn')));
        await tester.pump();
        expect(find.byKey(const Key('power_chart_3d_popup')), findsNothing);
      },
    );
  });
}

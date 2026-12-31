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
import 'package:rower_race_mobile/features/race/widgets/power_chart_3d_overlay.dart';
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
    test('records synchronized power, pace, spm and heartRate per stroke and slices last X strokes', () {
      final tracker = StrokePowerHistoryTracker();
      tracker.syncRaceContext(raceId: 'RACE_1', phase: RacePhase.racing);

      for (int stroke = 1; stroke <= 35; stroke++) {
        tracker.recordMetrics(
          instantPower: 180 + stroke * 3,
          instantPace: 135 - stroke, // Plus rapide au fil des coups
          strokeCount: stroke,
          strokeRate: 22.0 + (stroke % 8),
          heartRate: 130 + stroke,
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
      expect(last10.last.paceSec, 100);
      expect(last10.last.heartRate, 165);
      expect(last10.last.valueForMetric(RegattaMetricKey.pace), 100.0);
      expect(last10.last.valueForMetric(RegattaMetricKey.heartRate), 165.0);

      final last20 = tracker.recentStrokes(20);
      expect(last20.length, 20);
      expect(last20.first.strokeNumber, 16);

      final last50 = tracker.recentStrokes(50);
      expect(last50.length, 35);

      expect(tracker.windowPeakWatts(10), 180 + 35 * 3);
      expect(tracker.windowAverageWatts(10), greaterThan(250));
      expect(
        tracker.windowAverageForMetric(RegattaMetricKey.pace, 10),
        closeTo(104.5, 0.01),
      );
      expect(
        tracker.windowAverageForMetric(RegattaMetricKey.heartRate, 10),
        closeTo(160.5, 0.01),
      );
    });

    test('synthesizes strokes by SPM cadence when strokeCount stays 0', () {
      final tracker = StrokePowerHistoryTracker();
      tracker.syncRaceContext(raceId: 'RACE_FALLBACK', phase: RacePhase.racing);

      // 30 SPM -> 2000ms cadence interval
      expect(
        tracker.recordMetrics(
          instantPower: 210,
          instantPace: 120,
          strokeCount: 0,
          strokeRate: 30.0,
          heartRate: 150,
          elapsedSeconds: 2,
          timestampMs: 1000,
        ),
        isTrue,
      );
      // Too early (< 2000ms) -> ignored as new stroke, but captures peak (240W) & fastest pace (114s)
      expect(
        tracker.recordMetrics(
          instantPower: 240,
          instantPace: 114,
          strokeCount: 0,
          strokeRate: 30.0,
          heartRate: 152,
          elapsedSeconds: 3,
          timestampMs: 2000,
        ),
        isFalse,
      );
      // After 2000ms -> records synthetic stroke #2 with captured peak 240W & fastest pace 114s
      expect(
        tracker.recordMetrics(
          instantPower: 225,
          instantPace: 118,
          strokeCount: 0,
          strokeRate: 30.0,
          heartRate: 155,
          elapsedSeconds: 4,
          timestampMs: 3100,
        ),
        isTrue,
      );

      expect(tracker.totalStrokesRecorded, 2);
      expect(tracker.allSamples[0].watts, 210);
      expect(tracker.allSamples[1].watts, 240);
      expect(tracker.allSamples[1].paceSec, 114);
      expect(tracker.allSamples[1].heartRate, 155);
    });

    test('resets cleanly on new raceId or return to lobbyWaiting', () {
      final tracker = StrokePowerHistoryTracker();
      tracker.syncRaceContext(raceId: 'RACE_A', phase: RacePhase.racing);
      tracker.recordMetrics(
        instantPower: 250,
        instantPace: 112,
        strokeCount: 1,
        strokeRate: 28.0,
        heartRate: 160,
        elapsedSeconds: 2,
      );
      expect(tracker.totalStrokesRecorded, 1);

      tracker.syncRaceContext(raceId: 'RACE_B', phase: RacePhase.racing);
      expect(tracker.totalStrokesRecorded, 0);

      tracker.recordMetrics(
        instantPower: 260,
        instantPace: 110,
        strokeCount: 1,
        strokeRate: 28.0,
        heartRate: 162,
        elapsedSeconds: 2,
      );
      expect(tracker.totalStrokesRecorded, 1);

      tracker.syncRaceContext(raceId: 'RACE_B', phase: RacePhase.lobbyWaiting);
      expect(tracker.totalStrokesRecorded, 0);
    });
  });

  group('PowerChart3DPainter inverted pace axis', () {
    test('faster pace (lower seconds/500m) maps higher on the chart', () {
      // bottomValue = slow (135s = 2:15), topValue = fast (105s = 1:45)
      final fastY = PowerChart3DPainter.normalizedHeightForValue(
        metric: RegattaMetricKey.pace,
        value: 108.0,
        bottomValue: 135.0,
        topValue: 105.0,
      );
      final slowY = PowerChart3DPainter.normalizedHeightForValue(
        metric: RegattaMetricKey.pace,
        value: 130.0,
        bottomValue: 135.0,
        topValue: 105.0,
      );
      expect(isChart3DMetricInverted(RegattaMetricKey.pace), isTrue);
      expect(isChart3DMetricInverted(RegattaMetricKey.power), isFalse);
      expect(fastY, greaterThan(slowY));
      expect(fastY, closeTo(0.9, 0.01));
      expect(slowY, closeTo(5.0 / 30.0, 0.01));
    });
  });

  group('RegattaPreferences multi-metric chart persistence & cumulation', () {
    test('serializes, deserializes and normalizes multi-metric chart settings', () {
      const prefs = RegattaPreferences(
        showPowerChart3D: true,
        powerChartStrokes3D: 30,
        powerChartType3D: PowerChartType3D.bars,
        chart3DMetrics: [
          RegattaMetricKey.pace,
          RegattaMetricKey.power,
          RegattaMetricKey.heartRate,
        ],
      );
      final roundtrip = RegattaPreferences.fromMap(prefs.toMap());
      expect(roundtrip.showPowerChart3D, isTrue);
      expect(roundtrip.powerChartStrokes3D, 30);
      expect(roundtrip.powerChartType3D, PowerChartType3D.bars);
      expect(roundtrip.chart3DMetrics, [
        RegattaMetricKey.pace,
        RegattaMetricKey.power,
        RegattaMetricKey.heartRate,
      ]);

      final invalid = RegattaPreferences.fromMap({
        'showPowerChart3D': 'invalid',
        'powerChartStrokes3D': 999,
        'powerChartType3D': 'unknown',
        'chart3DMetrics': ['chrono', 'invalid'],
      });
      expect(invalid.showPowerChart3D, isFalse);
      expect(invalid.powerChartStrokes3D, 20);
      expect(invalid.powerChartType3D, PowerChartType3D.area);
      expect(invalid.chart3DMetrics, [RegattaMetricKey.power]);
    });

    test('notifier cumulates metrics on open chart and closes when last metric is toggled off', () async {
      final storage = _FakeStorageService();
      final api = _FakeApiClient(storage);
      final notifier = RegattaPreferencesNotifier(storage, api);
      await notifier.ensureLoaded();

      expect(notifier.state.showPowerChart3D, isFalse);
      expect(notifier.state.chart3DMetrics, [RegattaMetricKey.power]);

      // Opening from pace starts with [pace]
      notifier.toggleChart3DMetric(RegattaMetricKey.pace);
      expect(notifier.state.showPowerChart3D, isTrue);
      expect(notifier.state.chart3DMetrics, [RegattaMetricKey.pace]);

      // Cumulating power, spm, heartRate on the same single chart
      notifier.toggleChart3DMetric(RegattaMetricKey.power);
      notifier.toggleChart3DMetric(RegattaMetricKey.spm);
      notifier.toggleChart3DMetric(RegattaMetricKey.heartRate);
      expect(notifier.state.showPowerChart3D, isTrue);
      expect(notifier.state.chart3DMetrics, [
        RegattaMetricKey.pace,
        RegattaMetricKey.power,
        RegattaMetricKey.spm,
        RegattaMetricKey.heartRate,
      ]);

      // Removing individual metrics keeps chart open until last metric
      notifier.toggleChart3DMetric(RegattaMetricKey.power);
      notifier.toggleChart3DMetric(RegattaMetricKey.spm);
      notifier.toggleChart3DMetric(RegattaMetricKey.heartRate);
      expect(notifier.state.showPowerChart3D, isTrue);
      expect(notifier.state.chart3DMetrics, [RegattaMetricKey.pace]);

      // Removing last remaining metric closes the popup
      notifier.toggleChart3DMetric(RegattaMetricKey.pace);
      expect(notifier.state.showPowerChart3D, isFalse);

      // Scale & chart type cycling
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

  group('Regatta3DHudOverlay single multi-metric chart popup', () {
    testWidgets(
      'displays toggle icons on power/pace/spm/hr, cumulates all 4 on one compact translucent popup (36% x 20% above HUD) and switches scale/type without overflow',
      (tester) async {
        const viewport = Size(844, 390);
        tester.view.physicalSize = viewport;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final storage = _FakeStorageService();
        final api = _FakeApiClient(storage);

        const sessionState = RaceSessionState(
          raceId: 'RACE_MULTI_CHART_3D',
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
          heartRate: 162,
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

        // Toggle icons present to the right of Power, Pace, SPM, and auto Heart Rate
        final powerToggle = find.byKey(const Key('hud_3d_power_chart_toggle'));
        final paceToggle = find.byKey(const Key('hud_3d_chart_toggle_pace'));
        final spmToggle = find.byKey(const Key('hud_3d_chart_toggle_spm'));
        final hrToggle = find.byKey(const Key('hud_3d_chart_toggle_heartRate'));

        expect(powerToggle, findsOneWidget);
        expect(paceToggle, findsOneWidget);
        expect(spmToggle, findsOneWidget);
        expect(hrToggle, findsOneWidget);

        expect(
          tester.getRect(powerToggle).left,
          greaterThan(tester.getRect(find.text('245W')).left),
        );
        expect(
          tester.getRect(paceToggle).left,
          greaterThan(tester.getRect(find.text('1:55')).left),
        );

        // Popup hidden by default
        expect(find.byKey(const Key('power_chart_3d_popup')), findsNothing);

        // Feed strokes across all 4 metrics while popup is closed
        for (int s = 2; s <= 15; s++) {
          metricsNotifier.value = initialMetrics.copyWith(
            instantPower: 200 + (s % 5) * 25,
            instantPace: 122 - (s % 5) * 3,
            strokeRate: 24.0 + (s % 6),
            heartRate: 155 + s,
            strokeCount: s,
            totalDistance: 240 + s * 10,
          );
          await tester.pump();
        }

        // Open via Pace icon -> single popup appears
        await tester.tap(paceToggle);
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('power_chart_3d_popup')), findsOneWidget);
        expect(find.byKey(const Key('power_chart_3d_canvas')), findsOneWidget);

        final popupFinder = find.byKey(const Key('power_chart_3d_popup'));
        final popupRect = tester.getRect(popupFinder);
        final popupContainer = tester.widget<Container>(popupFinder);
        final popupDecoration = popupContainer.decoration as BoxDecoration;
        final leftHudTop = tester.getRect(find.byKey(const Key('hud_3d_left_card'))).top;
        final rightHudTop = tester.getRect(find.byKey(const Key('hud_3d_right_card'))).top;
        final hudTop = leftHudTop < rightHudTop ? leftHudTop : rightHudTop;

        expect(popupRect.width, closeTo(viewport.width * 0.36, 2.0));
        expect(popupRect.height, closeTo(viewport.height * 0.20, 2.0));
        expect(popupRect.left, greaterThanOrEqualTo(viewport.width * 0.60));
        expect(popupRect.bottom, lessThanOrEqualTo(hudTop));
        expect(popupDecoration.color!.opacity, lessThan(0.70));
        expect(popupDecoration.color!.opacity, greaterThanOrEqualTo(0.45));

        // Cumulate Power, SPM and Heart Rate onto the same single popup
        await tester.tap(powerToggle);
        await tester.pump();
        expect(find.byKey(const Key('power_chart_3d_popup')), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.tap(spmToggle);
        await tester.pump();
        await tester.tap(hrToggle);
        await tester.pump();
        expect(find.byKey(const Key('power_chart_3d_popup')), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Cycle scale (20 -> 30 -> 50 -> 10) & chart type (area -> bars -> line) with 4 series cumulated
        final scaleBtn = find.byKey(const Key('power_chart_3d_scale_btn'));
        await tester.tap(scaleBtn);
        await tester.pump();
        expect(find.descendant(of: scaleBtn, matching: find.textContaining('30')), findsOneWidget);
        await tester.tap(scaleBtn);
        await tester.pump();
        expect(find.descendant(of: scaleBtn, matching: find.textContaining('50')), findsOneWidget);
        await tester.tap(scaleBtn);
        await tester.pump();
        expect(find.descendant(of: scaleBtn, matching: find.textContaining('10')), findsOneWidget);

        final typeBtn = find.byKey(const Key('power_chart_3d_type_btn'));
        await tester.tap(typeBtn); // bars + overlay lines
        await tester.pump();
        expect(tester.takeException(), isNull);
        await tester.tap(typeBtn); // multi-line
        await tester.pump();
        expect(tester.takeException(), isNull);

        // Toggle off a metric directly via popup header chip
        await tester.tap(find.byKey(const Key('power_chart_3d_metric_heartRate')));
        await tester.pump();
        expect(find.byKey(const Key('power_chart_3d_popup')), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Close popup cleanly via close button
        await tester.tap(find.byKey(const Key('power_chart_3d_close_btn')));
        await tester.pump();
        expect(find.byKey(const Key('power_chart_3d_popup')), findsNothing);
      },
    );
  });
}

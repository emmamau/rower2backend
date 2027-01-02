import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/core/localization/app_strings.dart';
import 'package:rower_race_mobile/core/localization/i18n_service.dart';
import 'package:rower_race_mobile/core/storage/secure_storage_service.dart';
import 'package:rower_race_mobile/features/ble/models/rowing_metrics.dart';
import 'package:rower_race_mobile/features/race/models/offline_activity.dart';
import 'package:rower_race_mobile/features/race/models/race_session_state.dart';
import 'package:rower_race_mobile/features/race/models/stroke_power_tracker.dart';
import 'package:rower_race_mobile/features/race/services/offline_history_service.dart';
import 'package:rower_race_mobile/features/race/widgets/fullscreen_cockpit.dart';
import 'package:rower_race_mobile/features/race/widgets/offline_history_sheet.dart';
import 'package:rower_race_mobile/features/race/widgets/race_charts_screen.dart';

class _MemoryStorage extends SecureStorageService {
  final Map<String, String> _store = {};

  @override
  Future<String?> readString(String key) async => _store[key];

  @override
  Future<void> writeString(String key, String value) async {
    _store[key] = value;
  }
}

class _FakeOfflineHistoryNotifier extends OfflineHistoryNotifier {
  _FakeOfflineHistoryNotifier(List<OfflineActivity> initial)
      : super(_MemoryStorage()) {
    state = initial;
  }

  @override
  Future<void> load() async {}
}

void main() {
  group('Offline solo mode', () {
    test('OfflineActivity serializes and restores chartSamples for RaceChartsScreen', () {
      final activity = OfflineActivity(
        id: 'off_123',
        startedAt: DateTime(2027, 1, 2, 7, 30),
        durationSeconds: 185,
        distanceMeters: 780,
        avgPowerWatts: 195,
        strokeCount: 62,
        chartSamples: const [
          StrokePowerSample(
            strokeNumber: 1,
            watts: 190,
            paceSec: 122,
            spm: 24.0,
            heartRate: 138,
            elapsedSeconds: 3,
            timestampMs: 1000,
          ),
          StrokePowerSample(
            strokeNumber: 2,
            watts: 205,
            paceSec: 118,
            spm: 25.0,
            heartRate: 142,
            elapsedSeconds: 5,
            timestampMs: 3400,
          ),
        ],
      );

      final json = activity.toJson();
      final restored = OfflineActivity.fromJson(json);

      expect(restored.id, 'off_123');
      expect(restored.chartSamples.length, 2);
      expect(restored.chartSamples.first.watts, 190);
      expect(restored.chartSamples.last.paceSec, 118);

      final charts = restored.toSavedRaceCharts();
      expect(charts, isNotNull);
      expect(charts!.raceId, 'off_123');
      expect(charts.samples.length, 2);
    });

    testWidgets('FullscreenCockpitView shows START button in ready state and Stop button instead of water toggle',
        (tester) async {
      var startCalled = 0;
      var stopCalled = 0;

      Widget buildCockpit(OfflineSessionStatus status) {
        return ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: FullscreenCockpitView(
                metrics: const RowingMetrics(),
                raceState: RaceSessionState(
                  phase: RacePhase.solo,
                  raceId: 'offline_solo',
                  offlineStatus: status,
                  offlineCountdown: 3,
                ),
                onToggleRegatta: () {},
                onStartOffline: () => startCalled++,
                onStopOffline: () => stopCalled++,
              ),
            ),
          ),
        );
      }

      await tester.pumpWidget(buildCockpit(OfflineSessionStatus.ready));
      await tester.pump();
      final lang = ProviderScope.containerOf(
        tester.element(find.byType(FullscreenCockpitView)),
      ).read(i18nProvider);

      expect(find.text(AppStrings.get('race_cockpit_start', lang)), findsOneWidget);
      expect(find.text(AppStrings.get('race_cockpit_first_stroke_to_start', lang)), findsNothing);
      expect(find.text(AppStrings.get('race_cockpit_2d_course', lang)), findsNothing);
      expect(find.text(AppStrings.get('race_cockpit_3d_view', lang)), findsNothing);
      expect(find.text(AppStrings.get('race_cockpit_stop', lang)), findsOneWidget);

      await tester.tap(find.text(AppStrings.get('race_cockpit_start', lang)));
      expect(startCalled, 1);

      await tester.pumpWidget(buildCockpit(OfflineSessionStatus.running));
      await tester.pump();
      await tester.tap(find.text(AppStrings.get('race_cockpit_stop', lang)));
      expect(stopCalled, 1);
    });

    testWidgets('OfflineHistorySheet provides a link to RaceChartsScreen for offline activities with samples',
        (tester) async {
      final activity = OfflineActivity(
        id: 'off_chart_1',
        startedAt: DateTime(2027, 1, 2, 8, 0),
        durationSeconds: 120,
        distanceMeters: 500,
        avgPowerWatts: 200,
        strokeCount: 40,
        chartSamples: const [
          StrokePowerSample(
            strokeNumber: 1,
            watts: 195,
            paceSec: 120,
            spm: 24.0,
            heartRate: 135,
            elapsedSeconds: 2,
            timestampMs: 1000,
          ),
          StrokePowerSample(
            strokeNumber: 2,
            watts: 210,
            paceSec: 117,
            spm: 25.0,
            heartRate: 140,
            elapsedSeconds: 5,
            timestampMs: 3500,
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            offlineHistoryProvider.overrideWith(
              (_) => _FakeOfflineHistoryNotifier([activity]),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: OfflineHistorySheet(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final lang = ProviderScope.containerOf(
        tester.element(find.byType(OfflineHistorySheet)),
      ).read(i18nProvider);

      final chartsBtn = find.text(AppStrings.get('race_offline_history_charts_btn', lang));
      expect(chartsBtn, findsOneWidget);

      await tester.tap(chartsBtn);
      await tester.pumpAndSettle();

      expect(find.byType(RaceChartsScreen), findsOneWidget);
    });
  });
}

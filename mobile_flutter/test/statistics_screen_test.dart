import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/core/widgets/rower_race_logo.dart';
import 'package:rower_race_mobile/features/account/models/coaching_analytics.dart';
import 'package:rower_race_mobile/features/account/screens/statistics_screen.dart';

String _testFormatDuration(num? seconds) {
  final s = (seconds ?? 0).round();
  if (s <= 0) return '0m 00s';
  final h = s ~/ 3600;
  final m = (s % 3600) ~/ 60;
  final sec = s % 60;
  if (h > 0) return '${h}h ${m.toString().padLeft(2, '0')}m';
  return '${m}m ${sec.toString().padLeft(2, '0')}s';
}

String _testFormatPace(num? paceSec) {
  if (paceSec == null || paceSec <= 0) return '—';
  final total = paceSec.round();
  final m = total ~/ 60;
  final s = total % 60;
  return '$m:${s.toString().padLeft(2, '0')} /500m';
}

Widget _wrap(Widget child) {
  return MaterialApp(
    home: Scaffold(body: child),
  );
}

void main() {
  testWidgets('displays canonical backend fields netDistance, elapsedTime, finalRank, avgPower, avgPace', (tester) async {
    await tester.pumpWidget(
      _wrap(
        StatisticsActivityTile(
          activity: const {
            'id': 'RACE_1_usr1',
            'activityId': 'RACE_1',
            'createdAt': '2026-12-13T18:30:00.000Z',
            'netDistance': 2000,
            'targetDistance': 2000,
            'elapsedTime': 584,
            'avgPower': 136,
            'avgPace': 146,
            'finalRank': 1,
          },
          fallbackTitle: 'Course',
          formatDuration: _testFormatDuration,
          formatPace: _testFormatPace,
        ),
      ),
    );

    expect(find.text('Course • 2000m'), findsOneWidget);
    expect(find.text('2026-12-13 • 2000m • 9m 44s'), findsOneWidget);
    expect(find.text('136W'), findsOneWidget);
    expect(find.text('2:26 /500m'), findsOneWidget);
    expect(find.text('#1'), findsOneWidget);
    expect(find.textContaining('• 0m •'), findsNothing);
    expect(find.textContaining('0m 00s'), findsNothing);
  });

  testWidgets('derives avgPace from netDistance and elapsedTime when avgPace is missing or zero', (tester) async {
    await tester.pumpWidget(
      _wrap(
        StatisticsActivityTile(
          activity: const {
            'createdAt': '2026-12-13T19:00:00.000Z',
            'netDistance': 1000,
            'elapsedTime': 250,
            'avgPower': 180,
            'avgPace': 0,
            'finalRank': 2,
          },
          fallbackTitle: 'Course',
          formatDuration: _testFormatDuration,
          formatPace: _testFormatPace,
        ),
      ),
    );

    expect(find.text('2026-12-13 • 1000m • 4m 10s'), findsOneWidget);
    expect(find.text('180W'), findsOneWidget);
    expect(find.text('2:05 /500m'), findsOneWidget);
    expect(find.text('#2'), findsOneWidget);
  });

  testWidgets('guards against corrupted zero distance/duration entries instead of showing 0m and 0m 00s', (tester) async {
    await tester.pumpWidget(
      _wrap(
        StatisticsActivityTile(
          activity: const {
            'createdAt': '2026-12-13T20:00:00.000Z',
            'netDistance': 0,
            'elapsedTime': 0,
            'avgPower': 112,
          },
          fallbackTitle: 'Course',
          formatDuration: _testFormatDuration,
          formatPace: _testFormatPace,
        ),
      ),
    );

    expect(find.text('2026-12-13 • — • —'), findsOneWidget);
    expect(find.text('112W'), findsOneWidget);
    expect(find.byType(RowerRaceBrandIcon), findsOneWidget);
    expect(find.textContaining('0m'), findsNothing);
  });

  testWidgets('supports backward-compatible aliases distanceMeters, durationSeconds, rank', (tester) async {
    await tester.pumpWidget(
      _wrap(
        StatisticsActivityTile(
          activity: const {
            'raceName': 'Sprint 500m',
            'date': '2026-12-14',
            'distanceMeters': 500,
            'durationSeconds': 115,
            'avgPowerWatts': 245,
            'rank': 3,
          },
          fallbackTitle: 'Course',
          formatDuration: _testFormatDuration,
          formatPace: _testFormatPace,
        ),
      ),
    );

    expect(find.text('Sprint 500m'), findsOneWidget);
    expect(find.text('2026-12-14 • 500m • 1m 55s'), findsOneWidget);
    expect(find.text('245W'), findsOneWidget);
    expect(find.text('1:55 /500m'), findsOneWidget);
    expect(find.text('#3'), findsOneWidget);
  });

  group('StatisticsSummaryMetrics', () {
    test('computes win/podium rates, avg pace, SPM, DNF, modes, and podium streaks', () {
      final metrics = StatisticsSummaryMetrics.fromApiData(
        summary: const {
          'totalRaces': 90,
          'totalWins': 27,
          'podiums': 45,
          'totalDistanceMeters': 180000,
          'totalDurationSeconds': 45000,
          'avgPowerWatts': 165,
          'avgSpeedKmh': 14.2,
          'bestPaceSec': 118,
          'totalWorkKj': 7425.0,
        },
        rawActivities: const [
          {
            'createdAt': '2026-12-10T10:00:00.000Z',
            'raceMode': 'race',
            'targetDistance': 2000,
            'netDistance': 2000,
            'elapsedTime': 500,
            'avgPower': 160,
            'avgStrokeRate': 24,
            'avgHeartRate': 148,
            'finalRank': 1,
            'status': 'finished',
          },
          {
            'createdAt': '2026-12-12T10:00:00.000Z',
            'raceMode': 'duel',
            'targetDistance': 1000,
            'netDistance': 1000,
            'elapsedTime': 240,
            'avgPower': 190,
            'avgStrokeRate': 28,
            'avgHeartRate': 162,
            'finalRank': 2,
            'status': 'finished',
          },
          {
            'createdAt': '2026-12-13T10:00:00.000Z',
            'raceMode': 'race',
            'targetDistance': 2000,
            'netDistance': 2000,
            'elapsedTime': 490,
            'avgPower': 175,
            'avgStrokeRate': 26,
            'avgHeartRate': 155,
            'finalRank': 1,
            'status': 'finished',
          },
          {
            'createdAt': '2026-12-11T10:00:00.000Z',
            'raceMode': 'private',
            'targetDistance': 500,
            'netDistance': 300,
            'elapsedTime': 80,
            'avgPower': 140,
            'avgStrokeRate': 0,
            'avgHeartRate': 0,
            'finalRank': 0,
            'status': 'dnf',
          },
        ],
      );

      expect(metrics.winRatePct, 30);
      expect(metrics.podiumRatePct, 50);
      expect(metrics.totalDistanceKm, 180.0);
      expect(metrics.avgDistanceMeters, 2000);
      expect(metrics.avgPaceSec, 125.0);
      expect(metrics.avgStrokeRate, 26);
      expect(metrics.avgHeartRateBpm, 155);
      expect(metrics.dnfCount, 1);
      expect(metrics.duelCount, 1);
      expect(metrics.privateCount, 1);
      // Sorted newest-first: Dec 13 (#1), Dec 12 (#2), Dec 11 (dnf), Dec 10 (#1)
      expect(metrics.sortedActivities.first['createdAt'], '2026-12-13T10:00:00.000Z');
      expect(metrics.currentPodiumStreak, 2);
      expect(metrics.bestPodiumStreak, 2);
      expect(metrics.availableDistances, [500, 1000, 2000]);
      expect(metrics.availableModes, {'race', 'duel', 'private'});
    });

    test('handles empty summary and empty activities safely without NaN', () {
      final metrics = StatisticsSummaryMetrics.fromApiData(
        summary: const {},
        rawActivities: const [],
      );

      expect(metrics.totalRaces, 0);
      expect(metrics.winRatePct, isNull);
      expect(metrics.podiumRatePct, isNull);
      expect(metrics.avgDistanceMeters, isNull);
      expect(metrics.avgPaceSec, isNull);
      expect(metrics.avgPowerWatts, isNull);
      expect(metrics.avgStrokeRate, isNull);
      expect(metrics.avgHeartRateBpm, isNull);
      expect(metrics.bestPaceSec, isNull);
      expect(metrics.currentPodiumStreak, 0);
      expect(metrics.bestPodiumStreak, 0);
      expect(metrics.availableDistances, isEmpty);
      expect(metrics.availableModes, isEmpty);
    });
  });

  testWidgets('StatisticsKpiGrid renders 6 compact cards in landscape 800x360 and 844x390 without overflow', (tester) async {
    final items = const [
      StatisticsKpiItem(label: 'Courses', value: '90', subtitle: '4 duel • 2 DNF', icon: Icons.flag, color: Colors.cyanAccent),
      StatisticsKpiItem(label: 'Victoires / Podiums', value: '27 / 45', subtitle: '30% vict. • 50% pod.', icon: Icons.emoji_events, color: Colors.amberAccent),
      StatisticsKpiItem(label: 'Distance totale', value: '180.0 km', subtitle: 'moy. 2000m • 7425 kJ', icon: Icons.straighten, color: Colors.lightBlueAccent),
      StatisticsKpiItem(label: 'Temps total', value: '12h 30m', subtitle: 'moy. 2:05 /500m', icon: Icons.timer, color: Colors.purpleAccent),
      StatisticsKpiItem(label: 'Puissance moy.', value: '165 W', subtitle: '26 SPM • 155 bpm', icon: Icons.bolt, color: Colors.orangeAccent),
      StatisticsKpiItem(label: 'Meilleure allure', value: '1:58 /500m', subtitle: 'série 3 • max 5', icon: Icons.speed, color: Colors.greenAccent),
    ];

    for (final size in const [Size(800, 360), Size(844, 390)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        _wrap(
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: StatisticsKpiGrid(items: items),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('90'), findsOneWidget);
      expect(find.text('27 / 45'), findsOneWidget);
      expect(find.text('30% vict. • 50% pod.'), findsOneWidget);
      expect(find.text('180.0 km'), findsOneWidget);
      expect(find.text('12h 30m'), findsOneWidget);
      expect(find.text('165 W'), findsOneWidget);
      expect(find.text('1:58 /500m'), findsOneWidget);

      final gridHeight = tester.getSize(find.byType(StatisticsKpiGrid)).height;
      // 2 rows × 74px + 8px spacing = 156px (much smaller than tall portrait cards)
      expect(gridHeight, lessThanOrEqualTo(160));
    }
  });

  testWidgets('StatisticsActivityTile shows DNF badge, mode badge, SPM/HR, watch icon, and handles tap', (tester) async {
    var tapped = false;
    await tester.pumpWidget(
      _wrap(
        StatisticsActivityTile(
          activity: const {
            'createdAt': '2026-12-15T14:20:00.000Z',
            'targetDistance': 2000,
            'netDistance': 1200,
            'elapsedTime': 310,
            'avgPower': 152,
            'avgStrokeRate': 27,
            'avgHeartRate': 161,
            'status': 'dnf',
            'watchModel': 'Garmin Forerunner 965',
          },
          fallbackTitle: 'Course',
          modeLabel: 'Duel',
          formatDuration: _testFormatDuration,
          formatPace: _testFormatPace,
          onTap: () => tapped = true,
        ),
      ),
    );

    expect(find.text('DNF'), findsOneWidget);
    expect(find.text('Duel'), findsOneWidget);
    expect(find.text('152W'), findsOneWidget);
    expect(find.text('27 SPM • 161 bpm'), findsOneWidget);
    expect(find.byIcon(Icons.watch), findsOneWidget);

    await tester.tap(find.byType(StatisticsActivityTile));
    expect(tapped, isTrue);
  });

  testWidgets('StatisticsActivityDetailSheet renders full metrics in 800x360 landscape without overflow', (tester) async {
    tester.view.physicalSize = const Size(800, 360);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      _wrap(
        StatisticsActivityDetailSheet(
          activity: const {
            'createdAt': '2026-12-15T18:45:00.000Z',
            'targetDistance': 2000,
            'netDistance': 2000,
            'elapsedTime': 480,
            'avgPower': 195,
            'avgPace': 120,
            'avgSpeedKmh': 15.0,
            'avgStrokeRate': 28,
            'totalStrokes': 224,
            'avgHeartRate': 162,
            'maxHeartRate': 178,
            'totalWorkKj': 93.6,
            'totalEnergy': 134,
            'finalRank': 1,
            'status': 'finished',
            'watchModel': 'Garmin Fenix 8',
          },
          fallbackTitle: 'Course',
          modeLabel: 'Duel',
          formatDuration: _testFormatDuration,
          formatPace: _testFormatPace,
          labels: const {
            'distance': 'Distance',
            'duration': 'Durée',
            'pace': 'Allure /500m',
            'speed': 'Vitesse moy.',
            'power': 'Puissance',
            'spm': 'Cadence',
            'strokes': 'Coups',
            'hr': 'FC moy. / max',
            'work': 'Travail',
            'calories': 'Calories',
            'device': 'Matériel',
            'status': 'Statut',
            'finished': 'Terminée',
            'dnf': 'DNF',
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Course • 2000m'), findsOneWidget);
    expect(find.text('2026-12-15 18:45 • Duel'), findsOneWidget);
    expect(find.text('162 / 178 bpm'), findsOneWidget);
    expect(find.text('93.6 kJ'), findsOneWidget);
    expect(find.text('134 kcal'), findsOneWidget);
    expect(find.text('Matériel: Garmin Fenix 8'), findsOneWidget);
  });

  testWidgets('StatisticsCoachingProfileBanner and DistanceRecordsCard render in landscape 800x360 and 844x390 without overflow', (tester) async {
    const records = [
      DistanceRecord(
        distanceM: 1000,
        count: 2,
        bestPaceSec: 126,
        avgPaceSec: 129.5,
        bestTimeSec: 252,
        avgPowerWatts: 195,
        gapToBestSec: 3.5,
      ),
      DistanceRecord(
        distanceM: 2000,
        count: 4,
        bestPaceSec: 125,
        avgPaceSec: 125,
        bestTimeSec: 500,
        avgPowerWatts: 188,
        gapToBestSec: 0,
      ),
    ];

    for (final size in const [Size(800, 360), Size(844, 390)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        _wrap(
          SingleChildScrollView(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                const StatisticsCoachingProfileBanner(
                  title: 'Profil & tendance récente',
                  trend: CoachingTrend.improving,
                  trendLabel: 'Progression',
                  trendDeltaLabel: '+2.9% vs moy. globale',
                  readinessScore: 82,
                  readinessSubtitle: 'Charge stable • 1.05',
                  conversionLabel: 'Victoires / Podiums',
                  conversionValue: '33% / 67%',
                  regularityLabel: 'Régularité',
                  regularityValue: 'CV 3.1%',
                  finishLabel: 'Fiabilité finish',
                  finishValue: '100%',
                ),
                const SizedBox(height: 10),
                StatisticsDistanceRecordsCard(
                  title: 'Records & moyennes par distance',
                  records: records,
                  formatPace: _testFormatPace,
                  formatDuration: _testFormatDuration,
                  distColLabel: 'Distance',
                  racesColLabel: 'Courses',
                  bestColLabel: 'Record /500m',
                  avgColLabel: 'Moy. /500m',
                  gapColLabel: 'Écart PB',
                  timeColLabel: 'Meilleur chrono',
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Progression'), findsOneWidget);
      expect(find.text('82'), findsOneWidget);
      expect(find.text('33% / 67%'), findsOneWidget);
      expect(find.text('CV 3.1%'), findsOneWidget);
      expect(find.text('100%'), findsOneWidget);
      expect(find.text('1000 m'), findsOneWidget);
      expect(find.text('2000 m'), findsOneWidget);
      expect(find.text('+3.5s'), findsOneWidget);
      expect(find.text('PB'), findsOneWidget);
    }
  });
}

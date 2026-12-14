import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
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
    expect(find.text('🚣'), findsOneWidget);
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
}

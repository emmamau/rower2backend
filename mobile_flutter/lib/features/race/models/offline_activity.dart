import '../services/race_charts_archive.dart';
import 'stroke_power_tracker.dart';

/// Représente une séance d'entraînement hors-ligne sauvegardée localement.
class OfflineActivity {
  final String id;
  final DateTime startedAt;
  final int durationSeconds;
  final int distanceMeters;
  final int avgPowerWatts;
  final int strokeCount;
  final List<StrokePowerSample> chartSamples;

  const OfflineActivity({
    required this.id,
    required this.startedAt,
    required this.durationSeconds,
    required this.distanceMeters,
    required this.avgPowerWatts,
    this.strokeCount = 0,
    this.chartSamples = const [],
  });

  SavedRaceCharts? toSavedRaceCharts() {
    if (chartSamples.length < 2) return null;
    return SavedRaceCharts(
      raceId: id,
      savedAtMs: startedAt.millisecondsSinceEpoch,
      targetDistance: 0,
      samples: chartSamples,
    );
  }

  double get distanceKm => distanceMeters / 1000.0;

  String get formattedDate {
    final d = startedAt.day.toString().padLeft(2, '0');
    final m = startedAt.month.toString().padLeft(2, '0');
    final y = startedAt.year.toString();
    return '$d/$m/$y';
  }

  String get formattedTime {
    final h = startedAt.hour.toString().padLeft(2, '0');
    final min = startedAt.minute.toString().padLeft(2, '0');
    return '$h:$min';
  }

  String get formattedDuration {
    final h = durationSeconds ~/ 3600;
    final m = (durationSeconds % 3600) ~/ 60;
    final s = durationSeconds % 60;
    if (h > 0) {
      return '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  String get formattedKm => '${distanceKm.toStringAsFixed(2)} km';

  Map<String, dynamic> toJson() {
        var kept = chartSamples;
        if (kept.length > SavedRaceCharts.maxStoredSamples) {
          final step = (kept.length - 1) / (SavedRaceCharts.maxStoredSamples - 1);
          kept = List.generate(
            SavedRaceCharts.maxStoredSamples,
            (i) => chartSamples[(i * step).round()],
          );
        }
        return {
          'id': id,
          'startedAt': startedAt.toIso8601String(),
          'durationSeconds': durationSeconds,
          'distanceMeters': distanceMeters,
          'avgPowerWatts': avgPowerWatts,
          'strokeCount': strokeCount,
          if (kept.isNotEmpty)
            'chartSamples': [
              for (final s in kept)
                [
                  s.strokeNumber,
                  s.watts,
                  s.paceSec,
                  s.spm,
                  s.heartRate,
                  s.elapsedSeconds,
                  s.timestampMs,
                ],
            ],
        };
      }

  factory OfflineActivity.fromJson(Map<String, dynamic> json) {
    final rawSamples = json['chartSamples'];
    final samples = <StrokePowerSample>[];
    if (rawSamples is List) {
      for (final row in rawSamples) {
        if (row is List && row.length >= 7) {
          samples.add(
            StrokePowerSample(
              strokeNumber: (row[0] as num).toInt(),
              watts: (row[1] as num).toInt(),
              paceSec: (row[2] as num).toInt(),
              spm: (row[3] as num).toDouble(),
              heartRate: (row[4] as num).toInt(),
              elapsedSeconds: (row[5] as num).toInt(),
              timestampMs: (row[6] as num).toInt(),
            ),
          );
        }
      }
    }
    return OfflineActivity(
      id: json['id']?.toString() ?? '',
      startedAt: DateTime.tryParse(json['startedAt']?.toString() ?? '') ??
          DateTime.now(),
      durationSeconds: (json['durationSeconds'] as num?)?.toInt() ?? 0,
      distanceMeters: (json['distanceMeters'] as num?)?.toInt() ?? 0,
      avgPowerWatts: (json['avgPowerWatts'] as num?)?.toInt() ?? 0,
      strokeCount: (json['strokeCount'] as num?)?.toInt() ?? 0,
      chartSamples: samples,
    );
  }
}

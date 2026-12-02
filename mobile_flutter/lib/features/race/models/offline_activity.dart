/// Représente une séance d'entraînement hors-ligne sauvegardée localement.
class OfflineActivity {
  final String id;
  final DateTime startedAt;
  final int durationSeconds;
  final int distanceMeters;
  final int avgPowerWatts;
  final int strokeCount;

  const OfflineActivity({
    required this.id,
    required this.startedAt,
    required this.durationSeconds,
    required this.distanceMeters,
    required this.avgPowerWatts,
    this.strokeCount = 0,
  });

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

  Map<String, dynamic> toJson() => {
        'id': id,
        'startedAt': startedAt.toIso8601String(),
        'durationSeconds': durationSeconds,
        'distanceMeters': distanceMeters,
        'avgPowerWatts': avgPowerWatts,
        'strokeCount': strokeCount,
      };

  factory OfflineActivity.fromJson(Map<String, dynamic> json) {
    return OfflineActivity(
      id: json['id']?.toString() ?? '',
      startedAt: DateTime.tryParse(json['startedAt']?.toString() ?? '') ??
          DateTime.now(),
      durationSeconds: (json['durationSeconds'] as num?)?.toInt() ?? 0,
      distanceMeters: (json['distanceMeters'] as num?)?.toInt() ?? 0,
      avgPowerWatts: (json['avgPowerWatts'] as num?)?.toInt() ?? 0,
      strokeCount: (json['strokeCount'] as num?)?.toInt() ?? 0,
    );
  }
}

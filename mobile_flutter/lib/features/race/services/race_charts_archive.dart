import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/secure_storage_service.dart';
import '../../auth/models/user_profile.dart';
import '../models/stroke_power_tracker.dart';

/// Les abonnés (essai et administrateurs compris) conservent leurs graphiques.
bool canKeepRaceCharts(UserProfile? user) =>
    user != null && (user.isSubscriber || user.isTrialActive || user.isAdmin);

/// Graphiques coup par coup d'une course terminée.
class SavedRaceCharts {
  static const int maxStoredSamples = 600;

  final String raceId;
  final int savedAtMs;
  final int targetDistance;
  final List<StrokePowerSample> samples;

  const SavedRaceCharts({
    required this.raceId,
    required this.savedAtMs,
    required this.targetDistance,
    required this.samples,
  });

  Map<String, dynamic> toJson() {
    // Allège le stockage des longues courses en gardant le début et la fin
    var kept = samples;
    if (kept.length > maxStoredSamples) {
      final step = (samples.length - 1) / (maxStoredSamples - 1);
      kept = List.generate(maxStoredSamples, (i) => samples[(i * step).round()]);
    }
    return {
      'raceId': raceId,
      'savedAtMs': savedAtMs,
      'targetDistance': targetDistance,
      'samples': [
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

  factory SavedRaceCharts.fromJson(Map<String, dynamic> json) {
    return SavedRaceCharts(
      raceId: json['raceId'] as String,
      savedAtMs: (json['savedAtMs'] as num).toInt(),
      targetDistance: (json['targetDistance'] as num).toInt(),
      samples: [
        for (final row in json['samples'] as List)
          StrokePowerSample(
            strokeNumber: (row[0] as num).toInt(),
            watts: (row[1] as num).toInt(),
            paceSec: (row[2] as num).toInt(),
            spm: (row[3] as num).toDouble(),
            heartRate: (row[4] as num).toInt(),
            elapsedSeconds: (row[5] as num).toInt(),
            timestampMs: (row[6] as num).toInt(),
          ),
      ],
    );
  }
}

final raceChartsArchiveProvider = Provider<RaceChartsArchive>(
  (ref) => RaceChartsArchive(ref.watch(secureStorageServiceProvider)),
);

/// Stockage local des graphiques. Sans abonnement, seule la dernière course est
/// mise en attente : elle est récupérée si le joueur s'abonne ensuite.
class RaceChartsArchive {
  static const int maxSavedRaces = 10;
  static const String _guest = 'guest';

  final SecureStorageService _storage;

  RaceChartsArchive(this._storage);

  String _savedKey(String owner) => 'race_charts_saved_$owner';
  String _pendingKey(String owner) => 'race_charts_pending_$owner';

  Future<List<SavedRaceCharts>> _read(String key) async {
    try {
      final raw = await _storage.readString(key);
      if (raw == null || raw.isEmpty) return [];
      return [
        for (final e in jsonDecode(raw) as List)
          SavedRaceCharts.fromJson(Map<String, dynamic>.from(e as Map)),
      ];
    } catch (_) {
      return [];
    }
  }

  Future<void> _write(String key, List<SavedRaceCharts> items) =>
      _storage.writeString(
        key,
        jsonEncode([for (final e in items) e.toJson()]),
      );

  Future<void> save(UserProfile? user, SavedRaceCharts race) async {
    final owner = user?.id ?? _guest;
    if (!canKeepRaceCharts(user)) {
      await _write(_pendingKey(owner), [race]);
      return;
    }
    final saved = await load(user);
    final next = [race, ...saved.where((e) => e.raceId != race.raceId)]
      ..sort((a, b) => b.savedAtMs.compareTo(a.savedAtMs));
    await _write(_savedKey(owner), next.take(maxSavedRaces).toList());
  }

  /// Graphiques disponibles sur l'appareil, indexés par identifiant de course en
  /// minuscules. Sans abonnement, seule la dernière course en attente y figure.
  Future<Map<String, SavedRaceCharts>> loadByRaceId(UserProfile? user) async {
    final races = canKeepRaceCharts(user)
        ? await load(user)
        : [
            if (user != null) ...await _read(_pendingKey(user.id)),
            ...await _read(_pendingKey(_guest)),
          ];
    return {for (final race in races) race.raceId.toLowerCase(): race};
  }

  /// Courses conservées, de la plus récente à la plus ancienne.
  Future<List<SavedRaceCharts>> load(UserProfile? user) async {
    if (user == null || !canKeepRaceCharts(user)) return [];
    var saved = await _read(_savedKey(user.id));
    final pending = [
      ...await _read(_pendingKey(user.id)),
      ...await _read(_pendingKey(_guest)),
    ];
    if (pending.isEmpty) return saved;

    final byId = {for (final e in [...pending, ...saved]) e.raceId: e};
    saved = (byId.values.toList()
          ..sort((a, b) => b.savedAtMs.compareTo(a.savedAtMs)))
        .take(maxSavedRaces)
        .toList();
    await _write(_savedKey(user.id), saved);
    await _write(_pendingKey(user.id), const []);
    await _write(_pendingKey(_guest), const []);
    return saved;
  }
}

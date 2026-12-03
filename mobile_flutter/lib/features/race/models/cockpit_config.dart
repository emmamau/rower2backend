import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/app_strings.dart';
import '../../../core/storage/secure_storage_service.dart';
import '../../../core/theme/app_theme.dart';

/// Métriques disponibles dans la vue cockpit plein écran.
enum CockpitMetricType {
  instantPower,
  pace500m,
  strokeRate,
  distance,
  heartRate,
  strokeCount,
  chrono,
  calories,
  speedKmh,
  liveRanking,
}

extension CockpitMetricTypeX on CockpitMetricType {
  String label(String lang) {
    switch (this) {
      case CockpitMetricType.instantPower:
        return AppStrings.get('race_cockpit_metric_instant_power', lang);
      case CockpitMetricType.pace500m:
        return AppStrings.get('race_cockpit_metric_pace_500m', lang);
      case CockpitMetricType.strokeRate:
        return AppStrings.get('race_cockpit_metric_stroke_rate', lang);
      case CockpitMetricType.distance:
        return AppStrings.get('race_cockpit_metric_distance', lang);
      case CockpitMetricType.heartRate:
        return AppStrings.get('race_cockpit_metric_heart_rate', lang);
      case CockpitMetricType.strokeCount:
        return AppStrings.get('race_cockpit_metric_stroke_count', lang);
      case CockpitMetricType.chrono:
        return AppStrings.get('race_cockpit_metric_chrono', lang);
      case CockpitMetricType.calories:
        return AppStrings.get('race_cockpit_metric_calories', lang);
      case CockpitMetricType.speedKmh:
        return AppStrings.get('race_cockpit_metric_speed_kmh', lang);
      case CockpitMetricType.liveRanking:
        return AppStrings.get('race_cockpit_metric_live_ranking', lang);
    }
  }

  IconData get icon {
    switch (this) {
      case CockpitMetricType.instantPower:
        return Icons.bolt;
      case CockpitMetricType.pace500m:
        return Icons.speed;
      case CockpitMetricType.strokeRate:
        return Icons.waves;
      case CockpitMetricType.distance:
        return Icons.straighten;
      case CockpitMetricType.heartRate:
        return Icons.favorite;
      case CockpitMetricType.strokeCount:
        return Icons.rowing;
      case CockpitMetricType.chrono:
        return Icons.timer;
      case CockpitMetricType.calories:
        return Icons.local_fire_department;
      case CockpitMetricType.speedKmh:
        return Icons.shutter_speed;
      case CockpitMetricType.liveRanking:
        return Icons.leaderboard;
    }
  }

  Color get accentColor {
    switch (this) {
      case CockpitMetricType.instantPower:
      case CockpitMetricType.chrono:
      case CockpitMetricType.speedKmh:
        return AppColors.cyan;
      case CockpitMetricType.distance:
      case CockpitMetricType.liveRanking:
        return AppColors.yellow;
      case CockpitMetricType.heartRate:
        return AppColors.green;
      case CockpitMetricType.calories:
        return AppColors.orange;
      case CockpitMetricType.pace500m:
      case CockpitMetricType.strokeRate:
      case CockpitMetricType.strokeCount:
        return Colors.white;
    }
  }
}

const int maxCockpitMetrics = 6;
const int minCockpitMetrics = 1;

const int defaultCockpitSpmWindow = 1;
const List<int> cockpitSpmWindowOptions = [1, 2, 3, 5, 10];

final cockpitSpmWindowProvider =
    StateNotifierProvider<CockpitSpmWindowNotifier, int>((ref) {
  final storage = ref.watch(secureStorageServiceProvider);
  return CockpitSpmWindowNotifier(storage);
});

class CockpitSpmWindowNotifier extends StateNotifier<int> {
  static const String _storageKey = 'cockpit_offline_spm_window';
  final SecureStorageService _storage;

  CockpitSpmWindowNotifier(this._storage) : super(defaultCockpitSpmWindow) {
    _load();
  }

  Future<void> _load() async {
    try {
      final raw = await _storage.readString(_storageKey);
      if (raw == null || raw.trim().isEmpty) return;
      final parsed = int.tryParse(raw.trim());
      if (parsed != null && cockpitSpmWindowOptions.contains(parsed)) {
        state = parsed;
      }
    } catch (_) {
      // Conserve la valeur par défaut en cas d'erreur de lecture
    }
  }

  Future<void> setWindow(int strokes) async {
    if (!cockpitSpmWindowOptions.contains(strokes) || state == strokes) return;
    state = strokes;
    try {
      await _storage.writeString(_storageKey, strokes.toString());
    } catch (_) {
      // Ignore les erreurs d'écriture silencieusement
    }
  }

  Future<void> resetToDefault() => setWindow(defaultCockpitSpmWindow);
}

const List<CockpitMetricType> defaultCockpitMetrics = [
  CockpitMetricType.instantPower,
  CockpitMetricType.pace500m,
  CockpitMetricType.strokeRate,
  CockpitMetricType.distance,
  CockpitMetricType.liveRanking,
  CockpitMetricType.chrono,
];

final cockpitConfigProvider =
    StateNotifierProvider<CockpitConfigNotifier, List<CockpitMetricType>>((ref) {
  final storage = ref.watch(secureStorageServiceProvider);
  return CockpitConfigNotifier(storage);
});

class CockpitConfigNotifier extends StateNotifier<List<CockpitMetricType>> {
  final SecureStorageService _storage;

  CockpitConfigNotifier(this._storage) : super(defaultCockpitMetrics) {
    _load();
  }

  Future<void> _load() async {
    try {
      final raw = await _storage.getCockpitMetrics();
      if (raw == null || raw.trim().isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      final parsed = <CockpitMetricType>[];
      for (final item in decoded) {
        if (item is String) {
          for (final type in CockpitMetricType.values) {
            if (type.name == item && !parsed.contains(type)) {
              parsed.add(type);
              break;
            }
          }
        }
      }
      if (parsed.isNotEmpty) {
        state = parsed.take(maxCockpitMetrics).toList();
      }
    } catch (_) {
      // Conserve la configuration par défaut en cas de données corrompues
    }
  }

  Future<void> _persist(List<CockpitMetricType> metrics) async {
    try {
      final encoded = jsonEncode(metrics.map((m) => m.name).toList());
      await _storage.saveCockpitMetrics(encoded);
    } catch (_) {
      // Ignore les erreurs d'écriture silencieusement
    }
  }

  Future<void> toggleMetric(CockpitMetricType metric) async {
    final current = List<CockpitMetricType>.from(state);
    if (current.contains(metric)) {
      if (current.length <= minCockpitMetrics) return;
      current.remove(metric);
    } else {
      if (current.length >= maxCockpitMetrics) return;
      current.add(metric);
    }
    state = current;
    await _persist(current);
  }

  Future<void> reorder(int oldIndex, int newIndex) async {
    final current = List<CockpitMetricType>.from(state);
    if (newIndex > oldIndex) newIndex -= 1;
    if (oldIndex < 0 ||
        oldIndex >= current.length ||
        newIndex < 0 ||
        newIndex >= current.length) {
      return;
    }
    final item = current.removeAt(oldIndex);
    current.insert(newIndex, item);
    state = current;
    await _persist(current);
  }

  Future<void> resetToDefault() async {
    state = List<CockpitMetricType>.from(defaultCockpitMetrics);
    await _persist(state);
  }
}

/// Résout la liste effective des métriques à afficher selon le mode (hors-ligne ou régate).
List<CockpitMetricType> resolveVisibleCockpitMetrics(
  List<CockpitMetricType> configured, {
  required bool isOffline,
}) {
  if (!isOffline) return configured;

  final result = <CockpitMetricType>[];
  for (final metric in configured) {
    if (metric == CockpitMetricType.liveRanking) {
      // En mode hors-ligne, remplace le classement par la FC si elle n'est pas déjà affichée
      if (!configured.contains(CockpitMetricType.heartRate) &&
          !result.contains(CockpitMetricType.heartRate)) {
        result.add(CockpitMetricType.heartRate);
      }
    } else {
      result.add(metric);
    }
  }
  return result.isEmpty ? [CockpitMetricType.instantPower] : result;
}

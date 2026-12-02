import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/network/api_client.dart';
import '../../../core/storage/secure_storage_service.dart';

enum KayakPattern {
  solid,
  racingStripe,
  dualTone,
  gradient;

  static KayakPattern fromString(String? value) {
    switch (value) {
      case 'solid':
        return KayakPattern.solid;
      case 'dual-tone':
      case 'dualTone':
        return KayakPattern.dualTone;
      case 'gradient':
        return KayakPattern.gradient;
      case 'racing-stripe':
      case 'racingStripe':
      default:
        return KayakPattern.racingStripe;
    }
  }

  String toApiString() {
    switch (this) {
      case KayakPattern.solid:
        return 'solid';
      case KayakPattern.racingStripe:
        return 'racing-stripe';
      case KayakPattern.dualTone:
        return 'dual-tone';
      case KayakPattern.gradient:
        return 'gradient';
    }
  }
}

class KayakCustomization {
  final Color hullColor;
  final Color bladeColor;
  final KayakPattern pattern;
  final Color glowColor;

  const KayakCustomization({
    this.hullColor = const Color(0xFF00E5FF),
    this.bladeColor = const Color(0xFF00F0FF),
    this.pattern = KayakPattern.racingStripe,
    this.glowColor = const Color(0xFF00F0FF),
  });

  factory KayakCustomization.fromMap(Map<String, dynamic>? map) {
    if (map == null) return const KayakCustomization();
    return KayakCustomization(
      hullColor: parseHexColor(map['hullColor']?.toString(), const Color(0xFF00E5FF)),
      bladeColor: parseHexColor(map['bladeColor']?.toString(), const Color(0xFF00F0FF)),
      pattern: KayakPattern.fromString(map['pattern']?.toString()),
      glowColor: parseHexColor(map['glowColor']?.toString(), const Color(0xFF00F0FF)),
    );
  }

  Map<String, dynamic> toMap() => {
        'hullColor': colorToHex(hullColor),
        'bladeColor': colorToHex(bladeColor),
        'pattern': pattern.toApiString(),
        'glowColor': colorToHex(glowColor),
      };

  static Color parseHexColor(String? hex, Color fallback) {
    if (hex == null) return fallback;
    var clean = hex.trim().replaceFirst('#', '');
    if (clean.length == 3) {
      clean = clean.split('').map((c) => '$c$c').join();
    }
    if (clean.length != 6) return fallback;
    final val = int.tryParse(clean, radix: 16);
    if (val == null) return fallback;
    return Color(0xFF000000 | val);
  }

  static String colorToHex(Color c) {
    final rgb = c.value & 0x00FFFFFF;
    return '#${rgb.toRadixString(16).padLeft(6, '0')}';
  }
}

enum RegattaMetricKey {
  chrono,
  power,
  spm,
  speed,
  pace,
  position,
  distToPrev,
  distToLeader,
  distToNext,
  distRemaining,
  distCovered,
  force,
  work,
  avgSpeed,
  avgPower,
  avgPace,
  none;

  static RegattaMetricKey fromString(String? value) {
    for (final k in RegattaMetricKey.values) {
      if (k.name == value) return k;
    }
    return RegattaMetricKey.none;
  }
}

enum KayakNamePosition {
  auto,
  above,
  below,
  front,
  back,
  none;

  static KayakNamePosition fromString(String? value) {
    for (final p in KayakNamePosition.values) {
      if (p.name == value) return p;
    }
    return KayakNamePosition.auto;
  }
}

class RegattaMetricOption {
  final RegattaMetricKey key;
  final String labelFr;
  final String labelEn;
  final String shortLabelFr;
  final String shortLabelEn;
  final String unit;
  final String icon;

  const RegattaMetricOption({
    required this.key,
    required this.labelFr,
    required this.labelEn,
    required this.shortLabelFr,
    required this.shortLabelEn,
    required this.unit,
    required this.icon,
  });
}

const List<RegattaMetricOption> regattaMetricsCatalog = [
  RegattaMetricOption(key: RegattaMetricKey.chrono, labelFr: 'Chrono', labelEn: 'Chrono', shortLabelFr: 'CHRONO', shortLabelEn: 'CHRONO', unit: '', icon: '⏱️'),
  RegattaMetricOption(key: RegattaMetricKey.power, labelFr: 'Puissance', labelEn: 'Power', shortLabelFr: 'PUISSANCE', shortLabelEn: 'POWER', unit: 'W', icon: '⚡'),
  RegattaMetricOption(key: RegattaMetricKey.spm, labelFr: 'Cadence', labelEn: 'Rate', shortLabelFr: 'SPM', shortLabelEn: 'SPM', unit: 'spm', icon: '🚣'),
  RegattaMetricOption(key: RegattaMetricKey.speed, labelFr: 'Vitesse', labelEn: 'Speed', shortLabelFr: 'VITESSE', shortLabelEn: 'SPEED', unit: 'km/h', icon: '🚀'),
  RegattaMetricOption(key: RegattaMetricKey.pace, labelFr: 'Allure', labelEn: 'Pace', shortLabelFr: 'ALLURE /500M', shortLabelEn: 'PACE /500M', unit: '/500m', icon: '⏱️'),
  RegattaMetricOption(key: RegattaMetricKey.position, labelFr: 'Position', labelEn: 'Position', shortLabelFr: 'POSITION', shortLabelEn: 'RANK', unit: '', icon: '🏆'),
  RegattaMetricOption(key: RegattaMetricKey.distToPrev, labelFr: 'Écart devant', labelEn: 'Gap ahead', shortLabelFr: 'ÉCART DEVANT', shortLabelEn: 'AHEAD', unit: 'm', icon: '⬆️'),
  RegattaMetricOption(key: RegattaMetricKey.distToLeader, labelFr: 'Écart 1er', labelEn: 'Gap leader', shortLabelFr: 'ÉCART 1ER', shortLabelEn: 'LEADER', unit: 'm', icon: '👑'),
  RegattaMetricOption(key: RegattaMetricKey.distToNext, labelFr: 'Écart derrière', labelEn: 'Gap behind', shortLabelFr: 'ÉCART DERRIÈRE', shortLabelEn: 'BEHIND', unit: 'm', icon: '⬇️'),
  RegattaMetricOption(key: RegattaMetricKey.distRemaining, labelFr: 'Dist. restante', labelEn: 'Dist. left', shortLabelFr: 'DIST. RESTANTE', shortLabelEn: 'REMAINING', unit: 'm', icon: '🎯'),
  RegattaMetricOption(key: RegattaMetricKey.distCovered, labelFr: 'Dist. effectuée', labelEn: 'Dist. rowed', shortLabelFr: 'DIST. EFFECTUÉE', shortLabelEn: 'DISTANCE', unit: 'm', icon: '🚣'),
  RegattaMetricOption(key: RegattaMetricKey.avgSpeed, labelFr: 'Vitesse moy.', labelEn: 'Avg speed', shortLabelFr: 'VITESSE MOY.', shortLabelEn: 'AVG SPEED', unit: 'km/h', icon: '📈'),
  RegattaMetricOption(key: RegattaMetricKey.avgPower, labelFr: 'Puissance moy.', labelEn: 'Avg power', shortLabelFr: 'PUISSANCE MOY.', shortLabelEn: 'AVG POWER', unit: 'W', icon: '🔥'),
  RegattaMetricOption(key: RegattaMetricKey.avgPace, labelFr: 'Allure moy.', labelEn: 'Avg pace', shortLabelFr: 'ALLURE MOY.', shortLabelEn: 'AVG PACE', unit: '/500m', icon: '⏳'),
];

const List<RegattaMetricKey> defaultRegattaMetrics = [
  RegattaMetricKey.position,
  RegattaMetricKey.power,
  RegattaMetricKey.pace,
  RegattaMetricKey.distCovered,
  RegattaMetricKey.distRemaining,
  RegattaMetricKey.distToPrev,
];

class RegattaPreferences {
  final double zoomLevel;
  final List<RegattaMetricKey> selectedMetrics;
  final KayakNamePosition myNamePosition;
  final KayakNamePosition opponentNamePosition;
  final bool showAllLanes;

  const RegattaPreferences({
    this.zoomLevel = 1.0,
    this.selectedMetrics = defaultRegattaMetrics,
    this.myNamePosition = KayakNamePosition.auto,
    this.opponentNamePosition = KayakNamePosition.auto,
    this.showAllLanes = false,
  });

  RegattaPreferences copyWith({
    double? zoomLevel,
    List<RegattaMetricKey>? selectedMetrics,
    KayakNamePosition? myNamePosition,
    KayakNamePosition? opponentNamePosition,
    bool? showAllLanes,
  }) {
    return RegattaPreferences(
      zoomLevel: zoomLevel ?? this.zoomLevel,
      selectedMetrics: selectedMetrics ?? this.selectedMetrics,
      myNamePosition: myNamePosition ?? this.myNamePosition,
      opponentNamePosition: opponentNamePosition ?? this.opponentNamePosition,
      showAllLanes: showAllLanes ?? this.showAllLanes,
    );
  }

  factory RegattaPreferences.fromMap(Map<String, dynamic>? map) {
    if (map == null) return const RegattaPreferences();
    final rawMetrics = map['selectedMetrics'];
    final metrics = <RegattaMetricKey>[];
    if (rawMetrics is List) {
      for (final item in rawMetrics) {
        final k = RegattaMetricKey.fromString(item?.toString());
        if (k != RegattaMetricKey.none && !metrics.contains(k)) {
          metrics.add(k);
        }
      }
    }
    return RegattaPreferences(
      zoomLevel: map['zoomLevel'] is num ? (map['zoomLevel'] as num).toDouble().clamp(1.0, 3.0) : 1.0,
      selectedMetrics: metrics.isNotEmpty ? metrics : defaultRegattaMetrics,
      myNamePosition: KayakNamePosition.fromString(map['myNamePosition']?.toString()),
      opponentNamePosition: KayakNamePosition.fromString(map['opponentNamePosition']?.toString()),
      showAllLanes: map['showAllLanes'] == true,
    );
  }

  Map<String, dynamic> toMap() => {
        'zoomLevel': zoomLevel,
        'selectedMetrics': selectedMetrics.map((m) => m.name).toList(),
        'myNamePosition': myNamePosition.name,
        'opponentNamePosition': opponentNamePosition.name,
        'showAllLanes': showAllLanes,
      };
}

final regattaPreferencesProvider =
    StateNotifierProvider<RegattaPreferencesNotifier, RegattaPreferences>((ref) {
  final storage = ref.watch(secureStorageServiceProvider);
  final apiClient = ref.watch(apiClientProvider);
  return RegattaPreferencesNotifier(storage, apiClient);
});

class RegattaPreferencesNotifier extends StateNotifier<RegattaPreferences> {
  static const String _storageKey = 'regatta_preferences_v1';
  final SecureStorageService _storage;
  final ApiClient _apiClient;

  RegattaPreferencesNotifier(this._storage, this._apiClient)
      : super(const RegattaPreferences()) {
    _load();
  }

  Future<void> _load() async {
    try {
      final raw = await _storage.readString(_storageKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          state = RegattaPreferences.fromMap(Map<String, dynamic>.from(decoded));
        }
      }
    } catch (_) {}
  }

  Future<void> syncFromBackend(RegattaPreferences? remote) async {
    if (remote == null) return;
    // Conserve le réglage local showAllLanes car il est spécifique au mobile
    state = remote.copyWith(showAllLanes: state.showAllLanes);
    try {
      await _storage.writeString(_storageKey, jsonEncode(state.toMap()));
    } catch (_) {}
  }

  Future<void> _save({bool syncBackend = true}) async {
    try {
      await _storage.writeString(_storageKey, jsonEncode(state.toMap()));
    } catch (_) {}
    if (!syncBackend) return;
    try {
      final jwt = await _storage.getJwtToken();
      final userId = await _storage.getUserId();
      if (jwt != null && jwt.isNotEmpty && userId != null && userId.isNotEmpty) {
        await _apiClient.updateRegattaPreferences(
          userId: userId,
          regattaPreferences: state.toMap(),
        );
      }
    } catch (_) {}
  }

  void setZoomLevel(double zoom) {
    state = state.copyWith(zoomLevel: zoom.clamp(1.0, 3.0));
    _save();
  }

  void toggleMetric(RegattaMetricKey key) {
    final current = List<RegattaMetricKey>.from(state.selectedMetrics);
    if (current.contains(key)) {
      if (current.length <= 3) return; // Min 3 comme sur le web
      current.remove(key);
    } else {
      if (current.length >= 6) return; // Max 6 (2 lignes de 3 en portrait)
      current.add(key);
    }
    state = state.copyWith(selectedMetrics: current);
    _save();
  }

  /// Applique un pré-réglage rapide : 3 données (1 ligne) ou 6 données (2 lignes).
  void setMetricCountPreset(int targetCount) {
    final clamped = targetCount <= 3 ? 3 : 6;
    final current = List<RegattaMetricKey>.from(state.selectedMetrics);
    if (current.length > clamped) {
      state = state.copyWith(selectedMetrics: current.take(clamped).toList());
    } else if (current.length < clamped) {
      for (final key in defaultRegattaMetrics) {
        if (!current.contains(key)) {
          current.add(key);
          if (current.length >= clamped) break;
        }
      }
      if (current.length < clamped) {
        for (final opt in regattaMetricsCatalog) {
          if (!current.contains(opt.key)) {
            current.add(opt.key);
            if (current.length >= clamped) break;
          }
        }
      }
      state = state.copyWith(selectedMetrics: current);
    }
    _save();
  }

  void setNamePositions({KayakNamePosition? mine, KayakNamePosition? opponent}) {
    state = state.copyWith(
      myNamePosition: mine,
      opponentNamePosition: opponent,
    );
    _save();
  }

  void setShowAllLanes(bool showAll) {
    state = state.copyWith(showAllLanes: showAll);
    _save();
  }

  void resetDefaults() {
    state = const RegattaPreferences();
    _save();
  }
}

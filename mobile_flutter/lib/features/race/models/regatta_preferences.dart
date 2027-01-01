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
  heartRate,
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

enum Regatta3DCameraMode {
  chase,
  firstPerson,
  broadcast;

  static Regatta3DCameraMode fromString(String? value) {
    for (final m in Regatta3DCameraMode.values) {
      if (m.name == value) return m;
    }
    return Regatta3DCameraMode.chase;
  }
}

enum Regatta3DQuality {
  eco,
  balanced,
  ultra;

  static Regatta3DQuality fromString(String? value) {
    for (final q in Regatta3DQuality.values) {
      if (q.name == value) return q;
    }
    return Regatta3DQuality.balanced;
  }
}

enum Regatta3DLighting {
  auto,
  morning,
  day,
  sunset,
  night;

  static Regatta3DLighting fromString(String? value) {
    for (final l in Regatta3DLighting.values) {
      if (l.name == value) return l;
    }
    return Regatta3DLighting.auto;
  }
}

enum PowerChartType3D {
  area,
  bars,
  line;

  static PowerChartType3D fromString(String? value) {
    for (final t in PowerChartType3D.values) {
      if (t.name == value) return t;
    }
    return PowerChartType3D.area;
  }
}

enum Regatta3DScenery {
  nature,
  paris,
  newYork,
  venice,
  cairo,
  london,
  istanbul,
  budapest,
  phnomPenh,
  delft;

  static Regatta3DScenery fromString(String? value) {
    final clean = (value ?? '').trim().toLowerCase();
    switch (clean) {
      case 'paris':
        return Regatta3DScenery.paris;
      case 'newyork':
      case 'new_york':
        return Regatta3DScenery.newYork;
      case 'venice':
      case 'venise':
        return Regatta3DScenery.venice;
      case 'cairo':
      case 'le_caire':
        return Regatta3DScenery.cairo;
      case 'london':
      case 'londres':
        return Regatta3DScenery.london;
      case 'istanbul':
        return Regatta3DScenery.istanbul;
      case 'budapest':
        return Regatta3DScenery.budapest;
      case 'phnompenh':
      case 'phnom_penh':
      case 'mekong':
        return Regatta3DScenery.phnomPenh;
      case 'delft':
      case 'delft_nl':
      case 'delft_netherlands':
      case 'pays-bas':
      case 'pays_bas':
        return Regatta3DScenery.delft;
      case 'nature':
      default:
        return Regatta3DScenery.nature;
    }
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
  RegattaMetricOption(key: RegattaMetricKey.heartRate, labelFr: 'Cardio', labelEn: 'Heart Rate', shortLabelFr: 'CARDIO', shortLabelEn: 'HR', unit: 'bpm', icon: '❤️'),
];

const List<RegattaMetricKey> defaultRegattaMetrics = [
  RegattaMetricKey.position,
  RegattaMetricKey.spm,
  RegattaMetricKey.power,
  RegattaMetricKey.pace,
  RegattaMetricKey.distRemaining,
];

const List<RegattaMetricKey> defaultRegatta3DLeftMetrics = [
  RegattaMetricKey.spm,
  RegattaMetricKey.power,
  RegattaMetricKey.pace,
];

const List<RegattaMetricKey> defaultRegatta3DRightMetrics = [
  RegattaMetricKey.position,
  RegattaMetricKey.distRemaining,
];

const List<int> radar3DRangeOptions = [50, 150, 300];

const List<int> powerChart3DStrokeOptions = [10, 20, 30, 50];

const List<RegattaMetricKey> chart3DSupportedMetrics = [
  RegattaMetricKey.power,
  RegattaMetricKey.pace,
  RegattaMetricKey.spm,
  RegattaMetricKey.heartRate,
];

const List<RegattaMetricKey> defaultChart3DMetrics = [
  RegattaMetricKey.power,
];

const List<Color> myLaneHighlightColors3D = [
  Color(0xFF00E5FF), // Cyan RowerRace
  Color(0xFFFFD600), // Or / Jaune
  Color(0xFF10B981), // Émeraude
  Color(0xFFFF6D00), // Orange vif
  Color(0xFFF43F5E), // Rose / Corail
  Color(0xFFA855F7), // Violet
];

class RegattaPreferences {
  final double zoomLevel;
  final List<RegattaMetricKey> selectedMetrics;
  final List<RegattaMetricKey> hud3DLeftMetrics;
  final List<RegattaMetricKey> hud3DRightMetrics;
  final KayakNamePosition myNamePosition;
  final KayakNamePosition opponentNamePosition;
  final bool showAllLanes;
  final bool enable3DView;
  final Regatta3DCameraMode cameraMode3D;
  final Regatta3DQuality quality3D;
  final Regatta3DLighting lighting3D;
  final Regatta3DScenery scenery3D;
  final bool showRadar3D;
  final int radarRangeMeters;
  final bool showNetworkIndicator;
  final bool showFloatingLeaderboard;
  final bool followPlayerInFloatingLeaderboard;
  final bool highlightMyLane3D;
  final Color myLaneHighlightColor3D;
  final bool enableSpeaker3D;
  final bool showLeaderboardPlayerMeta3D;
  final bool showPowerChart3D;
  final int powerChartStrokes3D;
  final PowerChartType3D powerChartType3D;
  final List<RegattaMetricKey> chart3DMetrics;

  const RegattaPreferences({
    this.zoomLevel = 1.0,
    this.selectedMetrics = defaultRegattaMetrics,
    this.hud3DLeftMetrics = defaultRegatta3DLeftMetrics,
    this.hud3DRightMetrics = defaultRegatta3DRightMetrics,
    this.myNamePosition = KayakNamePosition.auto,
    this.opponentNamePosition = KayakNamePosition.auto,
    this.showAllLanes = false,
    this.enable3DView = true,
    this.cameraMode3D = Regatta3DCameraMode.chase,
    this.quality3D = Regatta3DQuality.balanced,
    this.lighting3D = Regatta3DLighting.auto,
    this.scenery3D = Regatta3DScenery.nature,
    this.showRadar3D = true,
    this.radarRangeMeters = 150,
    this.showNetworkIndicator = true,
    this.showFloatingLeaderboard = false,
    this.followPlayerInFloatingLeaderboard = false,
    this.highlightMyLane3D = true,
    this.myLaneHighlightColor3D = const Color(0xFF00E5FF),
    this.enableSpeaker3D = true,
    this.showLeaderboardPlayerMeta3D = true,
    this.showPowerChart3D = false,
    this.powerChartStrokes3D = 20,
    this.powerChartType3D = PowerChartType3D.area,
    this.chart3DMetrics = defaultChart3DMetrics,
  });

  static List<RegattaMetricKey> normalizeHud3DLeftMetrics(
      List<RegattaMetricKey> raw) {
    final normalized = <RegattaMetricKey>[];
    for (final k in raw) {
      if (k != RegattaMetricKey.none && !normalized.contains(k)) {
        normalized.add(k);
        if (normalized.length == 3) return normalized;
      }
    }
    for (final fallback in defaultRegatta3DLeftMetrics) {
      if (!normalized.contains(fallback)) {
        normalized.add(fallback);
        if (normalized.length == 3) return normalized;
      }
    }
    for (final opt in regattaMetricsCatalog) {
      if (!normalized.contains(opt.key)) {
        normalized.add(opt.key);
        if (normalized.length == 3) return normalized;
      }
    }
    return normalized;
  }

  static List<RegattaMetricKey> normalizeHud3DRightMetrics(
    List<RegattaMetricKey> raw, {
    Iterable<RegattaMetricKey> exclude = const [],
  }) {
    final excluded = exclude.toSet();
    final normalized = <RegattaMetricKey>[];
    for (final k in raw) {
      if (k != RegattaMetricKey.none &&
          !excluded.contains(k) &&
          !normalized.contains(k)) {
        normalized.add(k);
        if (normalized.length == 3) break;
      }
    }
    if (normalized.isNotEmpty) return normalized;
    for (final k in defaultRegatta3DRightMetrics) {
      if (!excluded.contains(k)) return [k];
    }
    for (final opt in regattaMetricsCatalog) {
      if (!excluded.contains(opt.key)) return [opt.key];
    }
    return defaultRegatta3DRightMetrics;
  }

  static int normalizeRadarRange(dynamic raw) {
    final v = raw is num ? raw.toInt() : int.tryParse(raw?.toString() ?? '');
    if (v != null && radar3DRangeOptions.contains(v)) {
      return v;
    }
    return 150;
  }

  static int normalizePowerChartStrokes(dynamic raw) {
    final v = raw is num ? raw.toInt() : int.tryParse(raw?.toString() ?? '');
    if (v != null && powerChart3DStrokeOptions.contains(v)) {
      return v;
    }
    return 20;
  }

  static List<RegattaMetricKey> normalizeChart3DMetrics(
      Iterable<RegattaMetricKey> raw) {
    final normalized = <RegattaMetricKey>[];
    for (final k in raw) {
      if (chart3DSupportedMetrics.contains(k) && !normalized.contains(k)) {
        normalized.add(k);
      }
    }
    return normalized.isNotEmpty ? normalized : List<RegattaMetricKey>.from(defaultChart3DMetrics);
  }

  RegattaPreferences copyWith({
    double? zoomLevel,
    List<RegattaMetricKey>? selectedMetrics,
    List<RegattaMetricKey>? hud3DLeftMetrics,
    List<RegattaMetricKey>? hud3DRightMetrics,
    KayakNamePosition? myNamePosition,
    KayakNamePosition? opponentNamePosition,
    bool? showAllLanes,
    bool? enable3DView,
    Regatta3DCameraMode? cameraMode3D,
    Regatta3DQuality? quality3D,
    Regatta3DLighting? lighting3D,
    Regatta3DScenery? scenery3D,
    bool? showRadar3D,
    int? radarRangeMeters,
    bool? showNetworkIndicator,
    bool? showFloatingLeaderboard,
    bool? followPlayerInFloatingLeaderboard,
    bool? highlightMyLane3D,
    Color? myLaneHighlightColor3D,
    bool? enableSpeaker3D,
    bool? showLeaderboardPlayerMeta3D,
    bool? showPowerChart3D,
    int? powerChartStrokes3D,
    PowerChartType3D? powerChartType3D,
    List<RegattaMetricKey>? chart3DMetrics,
  }) {
    return RegattaPreferences(
      zoomLevel: zoomLevel ?? this.zoomLevel,
      selectedMetrics: selectedMetrics ?? this.selectedMetrics,
      hud3DLeftMetrics: hud3DLeftMetrics ?? this.hud3DLeftMetrics,
      hud3DRightMetrics: hud3DRightMetrics ?? this.hud3DRightMetrics,
      myNamePosition: myNamePosition ?? this.myNamePosition,
      opponentNamePosition: opponentNamePosition ?? this.opponentNamePosition,
      showAllLanes: showAllLanes ?? this.showAllLanes,
      enable3DView: enable3DView ?? this.enable3DView,
      cameraMode3D: cameraMode3D ?? this.cameraMode3D,
      quality3D: quality3D ?? this.quality3D,
      lighting3D: lighting3D ?? this.lighting3D,
      scenery3D: scenery3D ?? this.scenery3D,
      showRadar3D: showRadar3D ?? this.showRadar3D,
      radarRangeMeters: radarRangeMeters ?? this.radarRangeMeters,
      showNetworkIndicator: showNetworkIndicator ?? this.showNetworkIndicator,
      showFloatingLeaderboard: showFloatingLeaderboard ?? this.showFloatingLeaderboard,
      followPlayerInFloatingLeaderboard:
          followPlayerInFloatingLeaderboard ?? this.followPlayerInFloatingLeaderboard,
      highlightMyLane3D: highlightMyLane3D ?? this.highlightMyLane3D,
      myLaneHighlightColor3D: myLaneHighlightColor3D ?? this.myLaneHighlightColor3D,
      enableSpeaker3D: enableSpeaker3D ?? this.enableSpeaker3D,
      showLeaderboardPlayerMeta3D:
          showLeaderboardPlayerMeta3D ?? this.showLeaderboardPlayerMeta3D,
      showPowerChart3D: showPowerChart3D ?? this.showPowerChart3D,
      powerChartStrokes3D: powerChartStrokes3D ?? this.powerChartStrokes3D,
      powerChartType3D: powerChartType3D ?? this.powerChartType3D,
      chart3DMetrics: chart3DMetrics ?? this.chart3DMetrics,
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
    final resolved2DMetrics =
        metrics.isNotEmpty ? metrics : defaultRegattaMetrics;

    final rawLeft3D = map['hud3DLeftMetrics'];
    final parsedLeft3D = <RegattaMetricKey>[];
    if (rawLeft3D is List) {
      for (final item in rawLeft3D) {
        final k = RegattaMetricKey.fromString(item?.toString());
        if (k != RegattaMetricKey.none) {
          parsedLeft3D.add(k);
        }
      }
    }
    final resolvedLeft3D = rawLeft3D is List
        ? normalizeHud3DLeftMetrics(parsedLeft3D)
        : defaultRegatta3DLeftMetrics;

    final rawRight3D = map['hud3DRightMetrics'];
    List<RegattaMetricKey> resolvedRight3D;
    if (rawRight3D is List) {
      final parsedRight3D = <RegattaMetricKey>[];
      for (final item in rawRight3D) {
        final k = RegattaMetricKey.fromString(item?.toString());
        if (k != RegattaMetricKey.none) {
          parsedRight3D.add(k);
        }
      }
      resolvedRight3D = normalizeHud3DRightMetrics(
        parsedRight3D,
        exclude: resolvedLeft3D,
      );
    } else if (metrics.isNotEmpty) {
      // Rétrocompatibilité : migre les métriques secondaires de l'ancienne clé unique
      final legacySecondary = metrics
          .where((k) => !resolvedLeft3D.contains(k))
          .take(3)
          .toList();
      resolvedRight3D = normalizeHud3DRightMetrics(
        legacySecondary,
        exclude: resolvedLeft3D,
      );
    } else {
      resolvedRight3D = normalizeHud3DRightMetrics(
        defaultRegatta3DRightMetrics,
        exclude: resolvedLeft3D,
      );
    }

    final rawChartMetrics = map['chart3DMetrics'];
    final parsedChartMetrics = <RegattaMetricKey>[];
    if (rawChartMetrics is List) {
      for (final item in rawChartMetrics) {
        final k = RegattaMetricKey.fromString(item?.toString());
        if (chart3DSupportedMetrics.contains(k) &&
            !parsedChartMetrics.contains(k)) {
          parsedChartMetrics.add(k);
        }
      }
    }
    final resolvedChartMetrics = parsedChartMetrics.isNotEmpty
        ? parsedChartMetrics
        : defaultChart3DMetrics;

    return RegattaPreferences(
      zoomLevel: map['zoomLevel'] is num ? (map['zoomLevel'] as num).toDouble().clamp(1.0, 3.0) : 1.0,
      selectedMetrics: resolved2DMetrics,
      hud3DLeftMetrics: resolvedLeft3D,
      hud3DRightMetrics: resolvedRight3D,
      myNamePosition: KayakNamePosition.fromString(map['myNamePosition']?.toString()),
      opponentNamePosition: KayakNamePosition.fromString(map['opponentNamePosition']?.toString()),
      showAllLanes: map['showAllLanes'] == true,
      enable3DView: map['enable3DView'] != false,
      cameraMode3D: Regatta3DCameraMode.fromString(map['cameraMode3D']?.toString()),
      quality3D: Regatta3DQuality.fromString(map['quality3D']?.toString()),
      lighting3D: Regatta3DLighting.fromString(map['lighting3D']?.toString()),
      scenery3D: Regatta3DScenery.fromString(map['scenery3D']?.toString()),
      showRadar3D: map['showRadar3D'] != false,
      radarRangeMeters: normalizeRadarRange(map['radarRangeMeters']),
      showNetworkIndicator: map['showNetworkIndicator'] != false,
      showFloatingLeaderboard: map['showFloatingLeaderboard'] == true,
      followPlayerInFloatingLeaderboard:
          map['followPlayerInFloatingLeaderboard'] == true,
      highlightMyLane3D: map['highlightMyLane3D'] != false,
      myLaneHighlightColor3D: KayakCustomization.parseHexColor(
        map['myLaneHighlightColor3D']?.toString(),
        const Color(0xFF00E5FF),
      ),
      enableSpeaker3D: map['enableSpeaker3D'] != false,
      showLeaderboardPlayerMeta3D: map['showLeaderboardPlayerMeta3D'] != false,
      showPowerChart3D: map['showPowerChart3D'] == true,
      powerChartStrokes3D: normalizePowerChartStrokes(map['powerChartStrokes3D']),
      powerChartType3D: PowerChartType3D.fromString(map['powerChartType3D']?.toString()),
      chart3DMetrics: resolvedChartMetrics,
    );
  }

  Map<String, dynamic> toMap() => {
        'zoomLevel': zoomLevel,
        'selectedMetrics': selectedMetrics.map((m) => m.name).toList(),
        'hud3DLeftMetrics': hud3DLeftMetrics.map((m) => m.name).toList(),
        'hud3DRightMetrics': hud3DRightMetrics.map((m) => m.name).toList(),
        'myNamePosition': myNamePosition.name,
        'opponentNamePosition': opponentNamePosition.name,
        'showAllLanes': showAllLanes,
        'enable3DView': enable3DView,
        'cameraMode3D': cameraMode3D.name,
        'quality3D': quality3D.name,
        'lighting3D': lighting3D.name,
        'scenery3D': scenery3D.name,
        'showRadar3D': showRadar3D,
        'radarRangeMeters': radarRangeMeters,
        'showNetworkIndicator': showNetworkIndicator,
        'showFloatingLeaderboard': showFloatingLeaderboard,
        'followPlayerInFloatingLeaderboard': followPlayerInFloatingLeaderboard,
        'highlightMyLane3D': highlightMyLane3D,
        'myLaneHighlightColor3D':
            KayakCustomization.colorToHex(myLaneHighlightColor3D),
        'enableSpeaker3D': enableSpeaker3D,
        'showLeaderboardPlayerMeta3D': showLeaderboardPlayerMeta3D,
        'showPowerChart3D': showPowerChart3D,
        'powerChartStrokes3D': powerChartStrokes3D,
        'powerChartType3D': powerChartType3D.name,
        'chart3DMetrics': chart3DMetrics.map((m) => m.name).toList(),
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

  late final Future<void> _loadFuture;
  bool _isLoaded = false;
  bool _pendingBackendSyncBeforeLoad = false;
  final Set<String> _dirtyBeforeLoad = <String>{};
  Future<void> _writeQueue = Future<void>.value();

  RegattaPreferencesNotifier(this._storage, this._apiClient)
      : super(const RegattaPreferences()) {
    _loadFuture = _load();
  }

  /// Attend la fin du chargement initial depuis le stockage sécurisé local.
  Future<void> ensureLoaded() => _loadFuture;

  void _markDirty(String field) {
    if (!_isLoaded) {
      _dirtyBeforeLoad.add(field);
    }
  }

  Future<void> _load() async {
    RegattaPreferences? stored;
    try {
      final raw = await _storage.readString(_storageKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          stored = RegattaPreferences.fromMap(Map<String, dynamic>.from(decoded));
        }
      }
    } catch (_) {}

    if (stored != null) {
      if (_dirtyBeforeLoad.isEmpty) {
        state = stored;
      } else if (!_dirtyBeforeLoad.contains('resetDefaults')) {
        // Fusionne les préférences persistées avec les seuls champs explicitement modifiés
        // avant la fin de la lecture asynchrone (empêche setEnable3DView(true) au démarrage
        // d'écraser quality3D / scenery3D / lighting3D sauvegardés !).
        state = stored.copyWith(
          zoomLevel: _dirtyBeforeLoad.contains('zoomLevel') ? state.zoomLevel : stored.zoomLevel,
          selectedMetrics: _dirtyBeforeLoad.contains('selectedMetrics') ? state.selectedMetrics : stored.selectedMetrics,
          hud3DLeftMetrics: _dirtyBeforeLoad.contains('hud3DLeftMetrics') ? state.hud3DLeftMetrics : stored.hud3DLeftMetrics,
          hud3DRightMetrics: _dirtyBeforeLoad.contains('hud3DRightMetrics') ? state.hud3DRightMetrics : stored.hud3DRightMetrics,
          myNamePosition: _dirtyBeforeLoad.contains('myNamePosition') ? state.myNamePosition : stored.myNamePosition,
          opponentNamePosition: _dirtyBeforeLoad.contains('opponentNamePosition') ? state.opponentNamePosition : stored.opponentNamePosition,
          showAllLanes: _dirtyBeforeLoad.contains('showAllLanes') ? state.showAllLanes : stored.showAllLanes,
          enable3DView: _dirtyBeforeLoad.contains('enable3DView') ? state.enable3DView : stored.enable3DView,
          cameraMode3D: _dirtyBeforeLoad.contains('cameraMode3D') ? state.cameraMode3D : stored.cameraMode3D,
          quality3D: _dirtyBeforeLoad.contains('quality3D') ? state.quality3D : stored.quality3D,
          lighting3D: _dirtyBeforeLoad.contains('lighting3D') ? state.lighting3D : stored.lighting3D,
          scenery3D: _dirtyBeforeLoad.contains('scenery3D') ? state.scenery3D : stored.scenery3D,
          showRadar3D: _dirtyBeforeLoad.contains('showRadar3D') ? state.showRadar3D : stored.showRadar3D,
          radarRangeMeters: _dirtyBeforeLoad.contains('radarRangeMeters') ? state.radarRangeMeters : stored.radarRangeMeters,
          showNetworkIndicator: _dirtyBeforeLoad.contains('showNetworkIndicator') ? state.showNetworkIndicator : stored.showNetworkIndicator,
          showFloatingLeaderboard: _dirtyBeforeLoad.contains('showFloatingLeaderboard') ? state.showFloatingLeaderboard : stored.showFloatingLeaderboard,
          followPlayerInFloatingLeaderboard: _dirtyBeforeLoad.contains('followPlayerInFloatingLeaderboard') ? state.followPlayerInFloatingLeaderboard : stored.followPlayerInFloatingLeaderboard,
          highlightMyLane3D: _dirtyBeforeLoad.contains('highlightMyLane3D') ? state.highlightMyLane3D : stored.highlightMyLane3D,
          myLaneHighlightColor3D: _dirtyBeforeLoad.contains('myLaneHighlightColor3D') ? state.myLaneHighlightColor3D : stored.myLaneHighlightColor3D,
          enableSpeaker3D: _dirtyBeforeLoad.contains('enableSpeaker3D') ? state.enableSpeaker3D : stored.enableSpeaker3D,
          showLeaderboardPlayerMeta3D: _dirtyBeforeLoad.contains('showLeaderboardPlayerMeta3D') ? state.showLeaderboardPlayerMeta3D : stored.showLeaderboardPlayerMeta3D,
          showPowerChart3D: _dirtyBeforeLoad.contains('showPowerChart3D') ? state.showPowerChart3D : stored.showPowerChart3D,
          powerChartStrokes3D: _dirtyBeforeLoad.contains('powerChartStrokes3D') ? state.powerChartStrokes3D : stored.powerChartStrokes3D,
          powerChartType3D: _dirtyBeforeLoad.contains('powerChartType3D') ? state.powerChartType3D : stored.powerChartType3D,
          chart3DMetrics: _dirtyBeforeLoad.contains('chart3DMetrics') ? state.chart3DMetrics : stored.chart3DMetrics,
        );
      }
    }

    final shouldFlush = _dirtyBeforeLoad.isNotEmpty;
    final syncBackend = _pendingBackendSyncBeforeLoad;
    _dirtyBeforeLoad.clear();
    _pendingBackendSyncBeforeLoad = false;
    _isLoaded = true;

    if (shouldFlush) {
      await _save(syncBackend: syncBackend);
    }
  }

  Future<void> syncFromBackend(RegattaPreferences? remote) async {
    if (remote == null) return;
    // Attendre la lecture locale pour ne jamais écraser quality3D / scenery3D / lighting3D
    // par les valeurs par défaut lors du bootstrap.
    await _loadFuture;
    // Conserve les réglages locaux spécifiques au mobile (lignes + vue 3D)
    state = remote.copyWith(
      showAllLanes: state.showAllLanes,
      enable3DView: state.enable3DView,
      hud3DLeftMetrics: state.hud3DLeftMetrics,
      hud3DRightMetrics: state.hud3DRightMetrics,
      cameraMode3D: state.cameraMode3D,
      quality3D: state.quality3D,
      lighting3D: state.lighting3D,
      scenery3D: state.scenery3D,
      showRadar3D: state.showRadar3D,
      radarRangeMeters: state.radarRangeMeters,
      showNetworkIndicator: state.showNetworkIndicator,
      showFloatingLeaderboard: state.showFloatingLeaderboard,
      followPlayerInFloatingLeaderboard: state.followPlayerInFloatingLeaderboard,
      highlightMyLane3D: state.highlightMyLane3D,
      myLaneHighlightColor3D: state.myLaneHighlightColor3D,
      enableSpeaker3D: state.enableSpeaker3D,
      showLeaderboardPlayerMeta3D: state.showLeaderboardPlayerMeta3D,
      showPowerChart3D: state.showPowerChart3D,
      powerChartStrokes3D: state.powerChartStrokes3D,
      powerChartType3D: state.powerChartType3D,
      chart3DMetrics: state.chart3DMetrics,
    );
    await _enqueueLocalWrite(state.toMap());
  }

  Future<void> _enqueueLocalWrite(Map<String, dynamic> snapshot) {
    final payload = jsonEncode(snapshot);
    _writeQueue = _writeQueue.then((_) async {
      try {
        await _storage.writeString(_storageKey, payload);
      } catch (_) {}
    });
    return _writeQueue;
  }

  Future<void> _save({bool syncBackend = true}) async {
    if (!_isLoaded) {
      if (syncBackend) {
        _pendingBackendSyncBeforeLoad = true;
      }
      return;
    }
    final snapshot = state.toMap();
    await _enqueueLocalWrite(snapshot);
    if (!syncBackend) return;
    try {
      final jwt = await _storage.getJwtToken();
      final userId = await _storage.getUserId();
      if (jwt != null && jwt.isNotEmpty && userId != null && userId.isNotEmpty) {
        await _apiClient.updateRegattaPreferences(
          userId: userId,
          regattaPreferences: snapshot,
        );
      }
    } catch (_) {}
  }

  void setZoomLevel(double zoom) {
    _markDirty('zoomLevel');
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
    _markDirty('selectedMetrics');
    state = state.copyWith(selectedMetrics: current);
    _save();
  }

  /// Applique un pré-réglage rapide : 3 données (1 ligne) ou 6 données (2 lignes).
  void setMetricCountPreset(int targetCount) {
    final clamped = targetCount <= 3 ? 3 : 6;
    final current = List<RegattaMetricKey>.from(state.selectedMetrics);
    if (current.length > clamped) {
      _markDirty('selectedMetrics');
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
      _markDirty('selectedMetrics');
      state = state.copyWith(selectedMetrics: current);
    }
    _save();
  }

  void setHud3DLeftSlot(int slotIndex, RegattaMetricKey key) {
    if (slotIndex < 0 || slotIndex > 2 || key == RegattaMetricKey.none) return;
    final current = RegattaPreferences.normalizeHud3DLeftMetrics(
      state.hud3DLeftMetrics,
    );
    if (current[slotIndex] == key) return;
    final existingIdx = current.indexOf(key);
    if (existingIdx >= 0) {
      current[existingIdx] = current[slotIndex];
    }
    current[slotIndex] = key;
    final nextRight = state.hud3DRightMetrics.contains(key)
        ? RegattaPreferences.normalizeHud3DRightMetrics(
            state.hud3DRightMetrics,
            exclude: current,
          )
        : state.hud3DRightMetrics;
    _markDirty('hud3DLeftMetrics');
    if (state.hud3DRightMetrics.contains(key)) {
      _markDirty('hud3DRightMetrics');
    }
    state = state.copyWith(
      hud3DLeftMetrics: current,
      hud3DRightMetrics: nextRight,
    );
    _save(syncBackend: false);
  }

  void toggleHud3DRightMetric(RegattaMetricKey key) {
    if (key == RegattaMetricKey.none) return;
    final left = RegattaPreferences.normalizeHud3DLeftMetrics(
      state.hud3DLeftMetrics,
    );
    if (left.contains(key)) return;
    final current = List<RegattaMetricKey>.from(
      RegattaPreferences.normalizeHud3DRightMetrics(
        state.hud3DRightMetrics,
        exclude: left,
      ),
    );
    if (current.contains(key)) {
      if (current.length <= 1) return;
      current.remove(key);
    } else {
      if (current.length >= 3) return;
      current.add(key);
    }
    _markDirty('hud3DRightMetrics');
    state = state.copyWith(hud3DRightMetrics: current);
    _save(syncBackend: false);
  }

  void setNamePositions({KayakNamePosition? mine, KayakNamePosition? opponent}) {
    if (mine != null) _markDirty('myNamePosition');
    if (opponent != null) _markDirty('opponentNamePosition');
    state = state.copyWith(
      myNamePosition: mine,
      opponentNamePosition: opponent,
    );
    _save();
  }

  void setShowAllLanes(bool showAll) {
    _markDirty('showAllLanes');
    state = state.copyWith(showAllLanes: showAll);
    _save();
  }

  void setEnable3DView(bool enabled) {
    _markDirty('enable3DView');
    state = state.copyWith(enable3DView: enabled);
    _save(syncBackend: false);
  }

  void setCameraMode3D(Regatta3DCameraMode mode) {
    _markDirty('cameraMode3D');
    state = state.copyWith(cameraMode3D: mode);
    _save(syncBackend: false);
  }

  void cycleCameraMode3D() {
    final values = Regatta3DCameraMode.values;
    final next = values[(state.cameraMode3D.index + 1) % values.length];
    setCameraMode3D(next);
  }

  void setQuality3D(Regatta3DQuality quality) {
    _markDirty('quality3D');
    state = state.copyWith(quality3D: quality);
    _save(syncBackend: false);
  }

  void setLighting3D(Regatta3DLighting lighting) {
    _markDirty('lighting3D');
    state = state.copyWith(lighting3D: lighting);
    _save(syncBackend: false);
  }

  void setScenery3D(Regatta3DScenery scenery) {
    _markDirty('scenery3D');
    state = state.copyWith(scenery3D: scenery);
    _save(syncBackend: false);
  }

  void cycleScenery3D() {
    final values = Regatta3DScenery.values;
    final next = values[(state.scenery3D.index + 1) % values.length];
    setScenery3D(next);
  }

  void setShowRadar3D(bool enabled) {
    _markDirty('showRadar3D');
    state = state.copyWith(showRadar3D: enabled);
    _save(syncBackend: false);
  }

  void setShowNetworkIndicator(bool enabled) {
    _markDirty('showNetworkIndicator');
    state = state.copyWith(showNetworkIndicator: enabled);
    _save(syncBackend: false);
  }

  void setShowFloatingLeaderboard(bool enabled) {
    _markDirty('showFloatingLeaderboard');
    state = state.copyWith(showFloatingLeaderboard: enabled);
    _save(syncBackend: false);
  }

  void toggleShowFloatingLeaderboard() {
    setShowFloatingLeaderboard(!state.showFloatingLeaderboard);
  }

  void setFollowPlayerInFloatingLeaderboard(bool enabled) {
    _markDirty('followPlayerInFloatingLeaderboard');
    state = state.copyWith(followPlayerInFloatingLeaderboard: enabled);
    _save(syncBackend: false);
  }

  void toggleFollowPlayerInFloatingLeaderboard() {
    setFollowPlayerInFloatingLeaderboard(
      !state.followPlayerInFloatingLeaderboard,
    );
  }

  void setHighlightMyLane3D(bool enabled) {
    _markDirty('highlightMyLane3D');
    state = state.copyWith(highlightMyLane3D: enabled);
    _save(syncBackend: false);
  }

  void setMyLaneHighlightColor3D(Color color) {
    _markDirty('myLaneHighlightColor3D');
    state = state.copyWith(myLaneHighlightColor3D: color);
    _save(syncBackend: false);
  }

  void setEnableSpeaker3D(bool enabled) {
    _markDirty('enableSpeaker3D');
    state = state.copyWith(enableSpeaker3D: enabled);
    _save(syncBackend: false);
  }

  void setShowLeaderboardPlayerMeta3D(bool enabled) {
    _markDirty('showLeaderboardPlayerMeta3D');
    state = state.copyWith(showLeaderboardPlayerMeta3D: enabled);
    _save(syncBackend: false);
  }

  void setShowPowerChart3D(bool enabled) {
    _markDirty('showPowerChart3D');
    state = state.copyWith(showPowerChart3D: enabled);
    _save(syncBackend: false);
  }

  void toggleShowPowerChart3D() {
    setShowPowerChart3D(!state.showPowerChart3D);
  }

  /// Active/désactive une métrique (Puissance, Allure, Cadence, Cardio) dans
  /// le graphique unique de la vue 3D en mode cumul :
  /// - si le popup est fermé : l'ouvre avec uniquement [metric] ;
  /// - si le popup est ouvert : ajoute [metric] si absente, la retire si déjà active
  ///   (et ferme le popup si c'était la dernière métrique active).
  void toggleChart3DMetric(RegattaMetricKey metric) {
    if (!chart3DSupportedMetrics.contains(metric)) return;
    _markDirty('showPowerChart3D');
    _markDirty('chart3DMetrics');

    if (!state.showPowerChart3D) {
      state = state.copyWith(
        showPowerChart3D: true,
        chart3DMetrics: [metric],
      );
      _save(syncBackend: false);
      return;
    }

    final current = RegattaPreferences.normalizeChart3DMetrics(
      state.chart3DMetrics,
    );
    if (current.contains(metric)) {
      if (current.length <= 1) {
        // Dernière série désactivée -> ferme le popup en mémorisant la métrique
        state = state.copyWith(showPowerChart3D: false);
      } else {
        current.remove(metric);
        state = state.copyWith(chart3DMetrics: current);
      }
    } else {
      current.add(metric);
      state = state.copyWith(chart3DMetrics: current);
    }
    _save(syncBackend: false);
  }

  void setChart3DMetrics(List<RegattaMetricKey> metrics) {
    _markDirty('chart3DMetrics');
    state = state.copyWith(
      chart3DMetrics: RegattaPreferences.normalizeChart3DMetrics(metrics),
    );
    _save(syncBackend: false);
  }

  void setPowerChartStrokes3D(int strokes) {
    _markDirty('powerChartStrokes3D');
    state = state.copyWith(
      powerChartStrokes3D: RegattaPreferences.normalizePowerChartStrokes(strokes),
    );
    _save(syncBackend: false);
  }

  void cyclePowerChartStrokes3D() {
    final idx = powerChart3DStrokeOptions.indexOf(state.powerChartStrokes3D);
    final next = powerChart3DStrokeOptions[(idx + 1) % powerChart3DStrokeOptions.length];
    setPowerChartStrokes3D(next);
  }

  void setPowerChartType3D(PowerChartType3D type) {
    _markDirty('powerChartType3D');
    state = state.copyWith(powerChartType3D: type);
    _save(syncBackend: false);
  }

  void cyclePowerChartType3D() {
    final values = PowerChartType3D.values;
    final next = values[(state.powerChartType3D.index + 1) % values.length];
    setPowerChartType3D(next);
  }

  void setRadarRangeMeters(int meters) {
    _markDirty('radarRangeMeters');
    state = state.copyWith(
      radarRangeMeters: RegattaPreferences.normalizeRadarRange(meters),
    );
    _save(syncBackend: false);
  }

  void cycleRadarRange3D() {
    final idx = radar3DRangeOptions.indexOf(state.radarRangeMeters);
    final next = radar3DRangeOptions[(idx + 1) % radar3DRangeOptions.length];
    setRadarRangeMeters(next);
  }

  void resetDefaults() {
    _markDirty('resetDefaults');
    state = const RegattaPreferences();
    _save();
  }

  /// Active par défaut les options d'immersion 3D clés lors de la création
  /// d'un nouveau compte sur l'application Flutter :
  /// - mise en évidence de la ligne d'eau (`highlightMyLane3D`)
  /// - Speaker Live 3D (`enableSpeaker3D`)
  /// - informations des joueurs au classement (`showLeaderboardPlayerMeta3D`)
  ///
  /// Ces options sont actives par défaut ; un nouveau compte les réactive même
  /// si elles avaient été coupées en tant qu'invité.
  Future<void> applyNewAccountDefaults() async {
    await _loadFuture;
    state = state.copyWith(
      highlightMyLane3D: true,
      enableSpeaker3D: true,
      showLeaderboardPlayerMeta3D: true,
    );
    await _enqueueLocalWrite(state.toMap());
  }
}

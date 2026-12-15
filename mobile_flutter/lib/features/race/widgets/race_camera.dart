import 'dart:math' as math;

/// Logique pure de la caméra suiveuse (mode `follow_camera`) du canevas de course,
/// alignée sur `frontend/src/app/components/regatta-canvas/race-camera.ts`.
const double kBasePixelsPerMeter = 16.0;
const double kStartLineOffsetPx = 104.0;
const double kFollowAnchorRatio = 0.25;
const double kFinishViewRatio = 0.85;
const double kCameraSmoothingRate = 7.0;
const int kBuoySpacingM = 25;
const int kDistanceMarkM = 100;
const int kSignMarkM = 500;
const int kBuoyRedStartM = 100;
const int kBuoyRedEndM = 250;

enum BuoyColor { red, white, yellow }

/// Normalise strictement un identifiant utilisateur / participant pour les clés de map et comparaisons.
String normalizeRaceUserId(String? id) => (id ?? '').trim().toLowerCase();

/// Compare deux identifiants de manière insensible à la casse et aux espaces.
bool isSameRaceUserId(String? a, String? b) {
  final ca = normalizeRaceUserId(a);
  final cb = normalizeRaceUserId(b);
  return ca.isNotEmpty && ca == cb;
}

/// Résout la clé normalisée du kayak que la caméra doit suivre.
///
/// Priorité stricte :
/// 1. Si `hasManualSelection` est `true`, le kayak explicitement choisi (`followedUserId`)
///    s'il est présent dans `availableKeys`
/// 2. Sinon, le kayak du joueur courant (`myUserId`) s'il est présent dans `availableKeys`
/// 3. Sinon, si `myAssignedLane` (> 0) et `boatLanesByKey` sont fournis et qu'un unique
///    kayak occupe ce couloir, retourne cette clé (fallback fiable en cas d'écart d'ID serveur)
/// 4. Si `myUserId` est connu (non vide), ne jamais verrouiller la caméra sur un autre joueur
///    (retourne `''` en attendant que le kayak `isMe` soit présent)
/// 5. Repli leader / première clé valide uniquement en mode spectateur pur (`myUserId` vide)
///    ou si `availableKeys` est vide (`''`).
String resolveFollowedBoatKey({
  required Iterable<String> availableKeys,
  String? followedUserId,
  String? myUserId,
  int? myAssignedLane,
  Map<String, int>? boatLanesByKey,
  String? fallbackLeaderKey,
  bool hasManualSelection = false,
}) {
  final normalizedMap = <String, String>{};
  String? firstKey;
  for (final key in availableKeys) {
    final norm = normalizeRaceUserId(key);
    if (norm.isEmpty) continue;
    normalizedMap.putIfAbsent(norm, () => key);
    firstKey ??= key;
  }
  if (normalizedMap.isEmpty) return '';

  if (hasManualSelection) {
    final selectedNorm = normalizeRaceUserId(followedUserId);
    if (selectedNorm.isNotEmpty && normalizedMap.containsKey(selectedNorm)) {
      return normalizedMap[selectedNorm]!;
    }
  }

  final myNorm = normalizeRaceUserId(myUserId);
  if (myNorm.isNotEmpty) {
    final exactMatch = normalizedMap[myNorm];
    if (exactMatch != null) return exactMatch;
  }

  if (myAssignedLane != null && myAssignedLane > 0 && boatLanesByKey != null) {
    final normalizedLaneMap = <String, int>{};
    for (final entry in boatLanesByKey.entries) {
      final norm = normalizeRaceUserId(entry.key);
      if (norm.isNotEmpty) {
        normalizedLaneMap[norm] = entry.value;
      }
    }
    String? laneMatchKey;
    var laneMatchCount = 0;
    for (final entry in normalizedMap.entries) {
      if (normalizedLaneMap[entry.key] == myAssignedLane) {
        laneMatchKey = entry.value;
        laneMatchCount++;
        if (laneMatchCount > 1) break;
      }
    }
    if (laneMatchCount == 1 && laneMatchKey != null) {
      return laneMatchKey;
    }
  }

  if (myNorm.isNotEmpty) {
    return '';
  }

  final leaderNorm = normalizeRaceUserId(fallbackLeaderKey);
  if (leaderNorm.isNotEmpty && normalizedMap.containsKey(leaderNorm)) {
    return normalizedMap[leaderNorm]!;
  }

  return firstKey ?? '';
}

double clampDouble(double value, double minVal, double maxVal) {
  return math.min(maxVal, math.max(minVal, value));
}

double minCameraX() => -kStartLineOffsetPx;

double maxCameraX(double raceDistanceM, double canvasWidth, {double pxPerMeter = kBasePixelsPerMeter}) {
  final minCam = minCameraX();
  return math.max(minCam, raceDistanceM * pxPerMeter - canvasWidth * kFinishViewRatio);
}

double computeFollowCameraTarget(
  double followedDistM,
  double raceDistanceM,
  double canvasWidth, {
  double pxPerMeter = kBasePixelsPerMeter,
}) {
  final desired = followedDistM * pxPerMeter - canvasWidth * kFollowAnchorRatio;
  return clampDouble(desired, minCameraX(), maxCameraX(raceDistanceM, canvasWidth, pxPerMeter: pxPerMeter));
}

double smoothCameraX(
  double current,
  double target,
  double dtSec, {
  double rate = kCameraSmoothingRate,
}) {
  final k = 1.0 - math.exp(-rate * math.max(0.0, dtSec));
  return current + (target - current) * k;
}

double boatScreenX(double distM, double cameraX, {double pxPerMeter = kBasePixelsPerMeter}) {
  return distM * pxPerMeter - cameraX;
}

/// Position Y à l'écran (px) en mode vertical bas → haut (0 m en bas, arrivée en haut).
double boatScreenY(
  double distM,
  double cameraDistPx,
  double canvasHeight, {
  double pxPerMeter = kBasePixelsPerMeter,
}) {
  return canvasHeight - (distM * pxPerMeter - cameraDistPx);
}

({double startM, double endM}) visibleRangeM(
  double cameraX,
  double canvasWidth, {
  double marginPx = 0.0,
  double pxPerMeter = kBasePixelsPerMeter,
}) {
  return (
    startM: (cameraX - marginPx) / pxPerMeter,
    endM: (cameraX + canvasWidth + marginPx) / pxPerMeter,
  );
}

List<int> multiplesInRange(int stepM, double startM, double endM, int maxM) {
  final out = <int>[];
  final first = math.max(0, (startM / stepM).ceil()) * stepM;
  final limit = math.min(endM.floor(), maxM);
  for (int m = first; m <= limit; m += stepM) {
    out.add(m);
  }
  return out;
}

BuoyColor buoyColorAt(int distM, int raceDistanceM) {
  if (distM <= kBuoyRedStartM || distM >= raceDistanceM - kBuoyRedEndM) {
    return BuoyColor.red;
  }
  return (distM / kBuoySpacingM).round() % 2 == 0 ? BuoyColor.yellow : BuoyColor.white;
}

String formatGapMeters(double gapM) {
  final rounded = gapM.round();
  final sign = rounded > 0 ? '+' : (rounded < 0 ? '-' : '');
  return '$sign${rounded.abs()} m';
}

class OffscreenCandidate {
  final String userId;
  final String name;
  final double dist;

  const OffscreenCandidate({
    required this.userId,
    required this.name,
    required this.dist,
  });
}

class OffscreenBadge {
  final String userId;
  final String name;
  final double gapM;
  final bool isLeft;
  final String label;

  const OffscreenBadge({
    required this.userId,
    required this.name,
    required this.gapM,
    required this.isLeft,
    required this.label,
  });
}

({List<OffscreenBadge> left, List<OffscreenBadge> right, int hiddenLeft, int hiddenRight}) computeOffscreenBadges(
  List<OffscreenCandidate> boats,
  String followedId,
  double followedDistM,
  double cameraX,
  double canvasWidth, {
  double pxPerMeter = kBasePixelsPerMeter,
  int maxPerSide = 3,
  Set<String> previouslyLeftIds = const {},
  Set<String> previouslyRightIds = const {},
  double edgeHysteresisPx = 28.0,
}) {
  final left = <OffscreenBadge>[];
  final right = <OffscreenBadge>[];

  for (final b in boats) {
    if (b.userId == followedId) continue;
    final sx = boatScreenX(b.dist, cameraX, pxPerMeter: pxPerMeter);
    final gapM = b.dist - followedDistM;
    final shortName = b.name.length > 10 ? '${b.name.substring(0, 9)}…' : b.name;
    final wasLeft = previouslyLeftIds.contains(b.userId);
    final wasRight = previouslyRightIds.contains(b.userId);

    if (sx < (wasLeft ? edgeHysteresisPx : -4.0)) {
      left.add(OffscreenBadge(
        userId: b.userId,
        name: b.name,
        gapM: gapM,
        isLeft: true,
        label: '◀ $shortName (${formatGapMeters(gapM)})',
      ));
    } else if (sx > (wasRight ? canvasWidth - edgeHysteresisPx : canvasWidth + 4.0)) {
      right.add(OffscreenBadge(
        userId: b.userId,
        name: b.name,
        gapM: gapM,
        isLeft: false,
        label: '$shortName (${formatGapMeters(gapM)}) ▶',
      ));
    }
  }

  left.sort((a, b) => a.gapM.abs().compareTo(b.gapM.abs()));
  right.sort((a, b) => a.gapM.abs().compareTo(b.gapM.abs()));

  return (
    left: left.take(maxPerSide).toList(),
    right: right.take(maxPerSide).toList(),
    hiddenLeft: math.max(0, left.length - maxPerSide),
    hiddenRight: math.max(0, right.length - maxPerSide),
  );
}

({List<OffscreenBadge> top, List<OffscreenBadge> bottom, int hiddenTop, int hiddenBottom}) computeVerticalOffscreenBadges(
  List<OffscreenCandidate> boats,
  String followedId,
  double followedDistM,
  double cameraDistPx,
  double canvasHeight, {
  double pxPerMeter = kBasePixelsPerMeter,
  int maxPerSide = 2,
}) {
  final top = <OffscreenBadge>[];
  final bottom = <OffscreenBadge>[];

  for (final b in boats) {
    if (b.userId == followedId) continue;
    final sy = boatScreenY(b.dist, cameraDistPx, canvasHeight, pxPerMeter: pxPerMeter);
    final gapM = b.dist - followedDistM;
    final shortName = b.name.length > 10 ? '${b.name.substring(0, 9)}…' : b.name;

    if (sy < -4.0) {
      top.add(OffscreenBadge(
        userId: b.userId,
        name: b.name,
        gapM: gapM,
        isLeft: true,
        label: '▲ $shortName (${formatGapMeters(gapM)})',
      ));
    } else if (sy > canvasHeight + 4.0) {
      bottom.add(OffscreenBadge(
        userId: b.userId,
        name: b.name,
        gapM: gapM,
        isLeft: false,
        label: '▼ $shortName (${formatGapMeters(gapM)})',
      ));
    }
  }

  top.sort((a, b) => a.gapM.abs().compareTo(b.gapM.abs()));
  bottom.sort((a, b) => a.gapM.abs().compareTo(b.gapM.abs()));

  return (
    top: top.take(maxPerSide).toList(),
    bottom: bottom.take(maxPerSide).toList(),
    hiddenTop: math.max(0, top.length - maxPerSide),
    hiddenBottom: math.max(0, bottom.length - maxPerSide),
  );
}

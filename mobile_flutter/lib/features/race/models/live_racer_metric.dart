class LiveRacerMetric {
  final int lane;
  final String userId;
  final String name;
  final int dist;
  final double exactDist;
  final double? speedMs;
  final int split;
  final int watts;
  final double spm;
  final int? heartRate;
  final String? country;
  final String? gender;
  final int? birthYear;
  final String? ageCategory;
  final String status;
  final int? elapsedTime;
  final int? finishedAtMs;
  final bool ready;
  final String connectionState; // 'CONNECTED' | 'READY'
  final bool isBot;
  final bool isSimulated;
  final bool isPaired;
  final double? inactivityRemainingSec;
  final Map<String, dynamic>? kayak;
  final String? telemetrySource;
  final String? activeTelemetryClientId;

  const LiveRacerMetric({
    required this.lane,
    required this.userId,
    required this.name,
    required this.dist,
    double? exactDist,
    this.speedMs,
    required this.split,
    required this.watts,
    required this.spm,
    this.heartRate,
    this.country,
    this.gender,
    this.birthYear,
    this.ageCategory,
    required this.status,
    this.elapsedTime,
    this.finishedAtMs,
    this.ready = true,
    this.connectionState = 'READY',
    this.isBot = false,
    this.isSimulated = false,
    this.isPaired = false,
    this.inactivityRemainingSec,
    this.kayak,
    this.telemetrySource,
    this.activeTelemetryClientId,
  }) : exactDist = exactDist ?? dist * 1.0;

  // Getters de compatibilité
  bool get isFinished {
    final s = status.trim().toLowerCase();
    return s == 'completed' || s == 'finished';
  }

  bool get isAbandoned {
    final s = status.trim().toLowerCase();
    return s == 'abandoned' ||
        s == 'dnf' ||
        s == 'out_of_time' ||
        s == 'quit' ||
        s == 'cancelled';
  }
  int get distance => dist;
  String get displayName => name;
  bool get isMe => isPaired;
  int? get finishTimeSeconds => elapsedTime;

  LiveRacerMetric copyWith({
    int? lane,
    String? userId,
    String? name,
    int? dist,
    double? exactDist,
    double? speedMs,
    int? split,
    int? watts,
    double? spm,
    int? heartRate,
    String? country,
    String? gender,
    int? birthYear,
    String? ageCategory,
    String? status,
    int? elapsedTime,
    int? finishedAtMs,
    bool? ready,
    String? connectionState,
    bool? isBot,
    bool? isSimulated,
    bool? isPaired,
    double? inactivityRemainingSec,
    bool clearInactivity = false,
    Map<String, dynamic>? kayak,
    String? telemetrySource,
    String? activeTelemetryClientId,
  }) {
    final nextExact = exactDist ?? (dist != null ? dist.toDouble() : this.exactDist);
    return LiveRacerMetric(
      lane: lane ?? this.lane,
      userId: userId ?? this.userId,
      name: name ?? this.name,
      dist: dist ?? nextExact.round(),
      exactDist: nextExact,
      speedMs: speedMs ?? this.speedMs,
      split: split ?? this.split,
      watts: watts ?? this.watts,
      spm: spm ?? this.spm,
      heartRate: heartRate ?? this.heartRate,
      country: country ?? this.country,
      gender: gender ?? this.gender,
      birthYear: birthYear ?? this.birthYear,
      ageCategory: ageCategory ?? this.ageCategory,
      status: status ?? this.status,
      elapsedTime: elapsedTime ?? this.elapsedTime,
      finishedAtMs: finishedAtMs ?? this.finishedAtMs,
      ready: ready ?? this.ready,
      connectionState: connectionState ?? this.connectionState,
      isBot: isBot ?? this.isBot,
      isSimulated: isSimulated ?? this.isSimulated,
      isPaired: isPaired ?? this.isPaired,
      inactivityRemainingSec: clearInactivity ? null : (inactivityRemainingSec ?? this.inactivityRemainingSec),
      kayak: kayak ?? this.kayak,
      telemetrySource: telemetrySource ?? this.telemetrySource,
      activeTelemetryClientId: activeTelemetryClientId ?? this.activeTelemetryClientId,
    );
  }

  factory LiveRacerMetric.fromMap(Map<String, dynamic> map) {
    final uid = (map['userId'] ?? map['user_id'] ?? '').toString().trim();
    final rawName = map['name']?.toString() ?? map['userName']?.toString() ?? uid;
    final rawDist = map['exactDist'] ?? map['dist'] ?? map['netDistance'] ?? map['currentDistance'] ?? 0;
    final parsedExactDist = rawDist is num && rawDist.isFinite ? rawDist.toDouble() : 0.0;
    final rawSpeedMs = map['speedMs'];
    final parsedSpeedMs = rawSpeedMs is num && rawSpeedMs.isFinite ? rawSpeedMs.toDouble() : null;
    final rawSplit = map['split'] ?? map['lastPace'] ?? map['avgPace'] ?? 120;
    final rawWatts = map['watts'] ?? map['lastPower'] ?? map['avgPower'] ?? 0;
    final rawSpm = map['spm'] ?? map['lastStrokeRate'] ?? map['strokeRate'] ?? 0.0;
    final rawKayak = map['kayak'] ?? map['kayakCustomization'];
    final botFlag = map['isBot'] == true ||
        uid.toLowerCase().startsWith('bot_') ||
        RegExp(r'\(bot\)', caseSensitive: false).hasMatch(rawName);
    final pairedFlag = !botFlag &&
        (map['isPaired'] == true ||
            (map['deviceToken'] != null && map['deviceToken'].toString().isNotEmpty));
    final connState = map['connectionState']?.toString() ??
        (map['ready'] == false ? 'CONNECTED' : 'READY');
    final isReady = botFlag ? true : (map['ready'] != false && connState != 'CONNECTED');

    final rawInactivity = map['inactivityRemainingSec'];
    final parsedInactivity = rawInactivity is num && rawInactivity.isFinite
        ? rawInactivity.toDouble()
        : null;

    final rawBirthYear = map['birthYear'] ?? map['anneeNaissance'];
    final parsedBirthYear = rawBirthYear is num
        ? rawBirthYear.toInt()
        : int.tryParse(rawBirthYear?.toString() ?? '');
    final rawGender = (map['gender'] ?? map['sexe'])?.toString().trim();
    final rawAgeCat = (map['ageCategory'] ?? map['category'])?.toString().trim();

    final rawHr = map['heartRate'] ?? map['lastHeartRate'];
    return LiveRacerMetric(
      lane: map['lane'] is num ? (map['lane'] as num).toInt() : 1,
      userId: uid,
      name: rawName,
      dist: parsedExactDist.round(),
      exactDist: parsedExactDist,
      speedMs: parsedSpeedMs,
      split: rawSplit is num ? rawSplit.round() : 120,
      watts: rawWatts is num ? rawWatts.round() : 0,
      spm: rawSpm is num ? rawSpm.toDouble() : 0.0,
      heartRate: rawHr is num ? rawHr.toInt() : null,
      country: map['country']?.toString(),
      gender: (rawGender != null && rawGender.isNotEmpty) ? rawGender : null,
      birthYear: (parsedBirthYear != null && parsedBirthYear >= 1900) ? parsedBirthYear : null,
      ageCategory: (rawAgeCat != null && rawAgeCat.isNotEmpty) ? rawAgeCat : null,
      status: map['status']?.toString() ?? 'waiting',
      elapsedTime: map['elapsedTime'] is num ? (map['elapsedTime'] as num).toInt() : null,
      finishedAtMs: map['finishedAtMs'] is num ? (map['finishedAtMs'] as num).toInt() : null,
      ready: isReady,
      connectionState: connState,
      isBot: botFlag,
      isSimulated: map['isSimulated'] == true || map['is_simulated'] == true,
      isPaired: pairedFlag,
      inactivityRemainingSec: parsedInactivity,
      kayak: rawKayak is Map ? Map<String, dynamic>.from(rawKayak) : null,
      telemetrySource: map['telemetrySource']?.toString(),
      activeTelemetryClientId: map['activeTelemetryClientId']?.toString(),
    );
  }
}

/// État interpolé pour le moteur de rendu 60 FPS CustomPainter
class BoatRenderState {
  final String userId;
  String name;
  int lane;
  int assignedLane;
  int dynamicLaneIndex;
  double currentLaneIndex;
  double currentDisplayDist;
  double targetPacketDist;
  double currentSpeedMs;
  double targetSpeedMs;
  double lastPacketTimeSec;
  int splitSec;
  int watts;
  double spm;
  String status;
  bool ready;
  String connectionState;
  bool isBot;
  bool isSimulated;
  bool isPaired;
  double? inactivityRemainingSec;
  double? inactivityUpdatedAtSec;
  Map<String, dynamic>? kayak;

  BoatRenderState({
    required this.userId,
    required this.name,
    required this.lane,
    required this.assignedLane,
    required this.dynamicLaneIndex,
    required this.currentLaneIndex,
    required this.currentDisplayDist,
    required this.targetPacketDist,
    this.currentSpeedMs = 0.0,
    this.targetSpeedMs = 0.0,
    double? lastPacketTimeSec,
    required this.splitSec,
    required this.watts,
    required this.spm,
    required this.status,
    required this.ready,
    required this.connectionState,
    this.isBot = false,
    this.isSimulated = false,
    this.isPaired = false,
    this.inactivityRemainingSec,
    this.inactivityUpdatedAtSec,
    this.kayak,
  }) : lastPacketTimeSec = lastPacketTimeSec ?? DateTime.now().millisecondsSinceEpoch / 1000.0;
}

class CoachTarget {
  final int? targetPowerW;
  final int? targetSpm;
  final int? targetHrBpm;
  final int? targetPaceSec;

  const CoachTarget({
    this.targetPowerW,
    this.targetSpm,
    this.targetHrBpm,
    this.targetPaceSec,
  });

  factory CoachTarget.fromJson(Map<String, dynamic> json) {
    return CoachTarget(
      targetPowerW: (json['targetPowerW'] as num?)?.toInt(),
      targetSpm: (json['targetSpm'] as num?)?.toInt(),
      targetHrBpm: (json['targetHrBpm'] as num?)?.toInt(),
      targetPaceSec: (json['targetPaceSec'] as num?)?.toInt(),
    );
  }

  Map<String, dynamic> toJson() => {
        if (targetPowerW != null && targetPowerW! > 0) 'targetPowerW': targetPowerW,
        if (targetSpm != null && targetSpm! > 0) 'targetSpm': targetSpm,
        if (targetHrBpm != null && targetHrBpm! > 0) 'targetHrBpm': targetHrBpm,
        if (targetPaceSec != null && targetPaceSec! > 0) 'targetPaceSec': targetPaceSec,
      };
}

class CoachBlock {
  String id;
  String effortType; // 'duration' | 'strokes'
  int effortValue;
  int restDurationSec;
  int repetitions;
  int? targetPowerW;
  int? targetSpm;
  int? targetHrBpm;
  int? targetPaceSec;

  CoachBlock({
    this.id = 'blk_1',
    this.effortType = 'duration',
    this.effortValue = 30,
    this.restDurationSec = 30,
    this.repetitions = 6,
    this.targetPowerW,
    this.targetSpm,
    this.targetHrBpm,
    this.targetPaceSec,
  });

  factory CoachBlock.fromJson(Map<String, dynamic> json) {
    return CoachBlock(
      id: (json['id'] ?? 'blk_1').toString(),
      effortType: (json['effortType'] ?? 'duration').toString(),
      effortValue: (json['effortValue'] as num?)?.toInt() ?? 30,
      restDurationSec: (json['restDurationSec'] as num?)?.toInt() ?? 0,
      repetitions: (json['repetitions'] as num?)?.toInt() ?? 1,
      targetPowerW: (json['targetPowerW'] as num?)?.toInt(),
      targetSpm: (json['targetSpm'] as num?)?.toInt(),
      targetHrBpm: (json['targetHrBpm'] as num?)?.toInt(),
      targetPaceSec: (json['targetPaceSec'] as num?)?.toInt(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'effortType': effortType,
        'effortValue': effortValue,
        'restDurationSec': restDurationSec,
        'repetitions': repetitions,
        if (targetPowerW != null && targetPowerW! > 0) 'targetPowerW': targetPowerW,
        if (targetSpm != null && targetSpm! > 0) 'targetSpm': targetSpm,
        if (targetHrBpm != null && targetHrBpm! > 0) 'targetHrBpm': targetHrBpm,
        if (targetPaceSec != null && targetPaceSec! > 0) 'targetPaceSec': targetPaceSec,
      };
}

class CoachPlan {
  String? id;
  String title;
  int warmupDurationSec;
  CoachTarget? warmupTarget;
  List<CoachBlock> blocks;
  int cooldownDurationSec;
  CoachTarget? cooldownTarget;
  int estimatedDurationSec;
  int estimatedDistanceM;

  CoachPlan({
    this.id,
    this.title = '',
    this.warmupDurationSec = 300,
    this.warmupTarget,
    List<CoachBlock>? blocks,
    this.cooldownDurationSec = 180,
    this.cooldownTarget,
    this.estimatedDurationSec = 0,
    this.estimatedDistanceM = 2000,
  }) : blocks = blocks ?? [CoachBlock(targetHrBpm: 160)];

  factory CoachPlan.fromJson(Map<String, dynamic> json) {
    final rawBlocks = json['blocks'];
    final blocksList = rawBlocks is List
        ? rawBlocks
            .whereType<Map>()
            .map((e) => CoachBlock.fromJson(Map<String, dynamic>.from(e)))
            .toList()
        : <CoachBlock>[];
    return CoachPlan(
      id: json['id']?.toString(),
      title: (json['title'] ?? '').toString(),
      warmupDurationSec: (json['warmupDurationSec'] as num?)?.toInt() ?? 0,
      warmupTarget: json['warmupTarget'] is Map
          ? CoachTarget.fromJson(Map<String, dynamic>.from(json['warmupTarget']))
          : null,
      blocks: blocksList,
      cooldownDurationSec: (json['cooldownDurationSec'] as num?)?.toInt() ?? 0,
      cooldownTarget: json['cooldownTarget'] is Map
          ? CoachTarget.fromJson(Map<String, dynamic>.from(json['cooldownTarget']))
          : null,
      estimatedDurationSec: (json['estimatedDurationSec'] as num?)?.toInt() ?? 0,
      estimatedDistanceM: (json['estimatedDistanceM'] as num?)?.toInt() ?? 2000,
    );
  }

  Map<String, dynamic> toJson() => {
        if (id != null) 'id': id,
        'title': title,
        'warmupDurationSec': warmupDurationSec,
        if (warmupTarget != null) 'warmupTarget': warmupTarget!.toJson(),
        'blocks': blocks.map((b) => b.toJson()).toList(),
        'cooldownDurationSec': cooldownDurationSec,
        if (cooldownTarget != null) 'cooldownTarget': cooldownTarget!.toJson(),
      };
}

class CoachNextPhase {
  final String phaseType;
  final String criterion;
  final int targetValue;
  final int repIndex;
  final int repTotal;

  const CoachNextPhase({
    required this.phaseType,
    required this.criterion,
    required this.targetValue,
    required this.repIndex,
    required this.repTotal,
  });

  factory CoachNextPhase.fromMap(Map<String, dynamic> map) {
    return CoachNextPhase(
      phaseType: (map['phaseType'] ?? '').toString(),
      criterion: (map['criterion'] ?? 'duration').toString(),
      targetValue: (map['targetValue'] as num?)?.toInt() ?? 0,
      repIndex: (map['repIndex'] as num?)?.toInt() ?? 1,
      repTotal: (map['repTotal'] as num?)?.toInt() ?? 1,
    );
  }
}

class CoachLiveState {
  final String mode; // 'ghost' | 'plan'
  final String? planTitle;
  final int stepIndex;
  final int totalSteps;
  final String phaseType; // 'warmup' | 'work' | 'rest' | 'cooldown' | 'finished'
  final int repIndex;
  final int repTotal;
  final String criterion; // 'duration' | 'strokes'
  final int targetValue;
  final int remainingValue;
  final int? targetPowerW;
  final int? targetSpm;
  final int? targetHrBpm;
  final int? targetPaceSec;
  final int botPaceSec;
  final CoachNextPhase? nextPhase;

  const CoachLiveState({
    required this.mode,
    this.planTitle,
    required this.stepIndex,
    required this.totalSteps,
    required this.phaseType,
    required this.repIndex,
    required this.repTotal,
    required this.criterion,
    required this.targetValue,
    required this.remainingValue,
    this.targetPowerW,
    this.targetSpm,
    this.targetHrBpm,
    this.targetPaceSec,
    required this.botPaceSec,
    this.nextPhase,
  });

  factory CoachLiveState.fromMap(Map<String, dynamic> map) {
    return CoachLiveState(
      mode: (map['mode'] ?? 'plan').toString(),
      planTitle: map['planTitle']?.toString(),
      stepIndex: (map['stepIndex'] as num?)?.toInt() ?? 0,
      totalSteps: (map['totalSteps'] as num?)?.toInt() ?? 1,
      phaseType: (map['phaseType'] ?? 'work').toString(),
      repIndex: (map['repIndex'] as num?)?.toInt() ?? 1,
      repTotal: (map['repTotal'] as num?)?.toInt() ?? 1,
      criterion: (map['criterion'] ?? 'duration').toString(),
      targetValue: (map['targetValue'] as num?)?.toInt() ?? 0,
      remainingValue: (map['remainingValue'] as num?)?.toInt() ?? 0,
      targetPowerW: (map['targetPowerW'] as num?)?.toInt(),
      targetSpm: (map['targetSpm'] as num?)?.toInt(),
      targetHrBpm: (map['targetHrBpm'] as num?)?.toInt(),
      targetPaceSec: (map['targetPaceSec'] as num?)?.toInt(),
      botPaceSec: (map['botPaceSec'] as num?)?.toInt() ?? 145,
      nextPhase: map['nextPhase'] is Map
          ? CoachNextPhase.fromMap(Map<String, dynamic>.from(map['nextPhase']))
          : null,
    );
  }
}

class GhostPrResult {
  final bool found;
  final int targetDistance;
  final int? bestPaceSec;
  final int? bestTimeSec;

  const GhostPrResult({
    required this.found,
    required this.targetDistance,
    this.bestPaceSec,
    this.bestTimeSec,
  });

  factory GhostPrResult.fromJson(Map<String, dynamic> json) {
    return GhostPrResult(
      found: json['found'] == true,
      targetDistance: (json['targetDistance'] as num?)?.toInt() ?? 2000,
      bestPaceSec: (json['bestPaceSec'] as num?)?.toInt(),
      bestTimeSec: (json['bestTimeSec'] as num?)?.toInt(),
    );
  }
}

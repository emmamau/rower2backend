import 'live_racer_metric.dart';
import 'regatta_preferences.dart';
import '../../ble/models/rowing_metrics.dart';
import '../../private_rooms/models/coach_models.dart';

enum OfflineSessionStatus {
  ready,
  countdown,
  running,
  paused,
}

enum RacePhase {
  idle,
  lobbyWaiting,
  countdown15s,
  racing,
  finished,
  abandoned,
  solo;

  // Alias de compatibilité
  static const RacePhase lobby = RacePhase.lobbyWaiting;
  static const RacePhase ready = RacePhase.lobbyWaiting;
  static const RacePhase countdown = RacePhase.countdown15s;
  static const RacePhase completed = RacePhase.finished;
}

class RaceSessionState {
  final RacePhase phase;
  final String raceId;
  final String title;
  final int targetDistance;
  final int myAssignedLane;
  final int countdownSeconds;
  final int? startAtServerMs;
  final int gameRemainingSeconds;
  final int localElapsedSeconds;
  final String waitingStatusMessage;
  final bool isPrivateSalon;
  final String gameMode; // 'multi' | 'solo' | 'bot_duel' | 'duel_1v1'
  final String botStartMode; // 'first_stroke' | 'countdown'
  final Regatta3DScenery scenery;
  final bool isBleRowerReady;
  final bool isFalseStartWarningActive; // Alerte rouge clignotante pendant cd <= 15s
  final bool isFalseStartPenaltyLocked; // Bloqué à 0m au départ T=0 tant que pas arrêté
  final int myRank;
  final int totalRacers;
  final int distToLeader;
  final int distToPrev;
  final int distToNext;
  final List<LiveRacerMetric> racers;
  final List<Map<String, dynamic>> podiumTop3;
  final int pointsEarned;
  final bool isAbandoned;
  final RowingMetrics myMetrics;
  final String myUserId;
  final bool isSpectatorOnly;
  final String privateRoomPin;
  final String privateRoomCode;
  final bool isWatchConnectedInRoom;
  final String startMode; // 'manual' | 'scheduled' | 'auto'
  final String? scheduledStartTime;
  final int maxParticipants;
  final bool isOrganizer;
  final bool isStartingPrivateRace;
  final bool isRaceStoppedByOrganizer;
  final List<Map<String, dynamic>> finalLeaderboard;
  final int overtakeThresholdM;
  final OfflineSessionStatus offlineStatus;
  final int offlineCountdown;
  final DateTime? offlineStartedAt;
  final CoachLiveState? coachState;
  final bool isReadOnlyViewer;
  final String? activeTelemetrySource;
  final bool wasHydratedAsEnded;

  const RaceSessionState({
    this.phase = RacePhase.idle,
    this.raceId = '',
    this.title = 'RowerRace',
    this.targetDistance = 2000,
    this.myAssignedLane = 1,
    this.countdownSeconds = 0,
    this.startAtServerMs,
    this.gameRemainingSeconds = 3300,
    this.localElapsedSeconds = 0,
    this.waitingStatusMessage = '',
    this.isPrivateSalon = false,
    this.gameMode = 'multi',
    this.botStartMode = 'countdown',
    this.scenery = Regatta3DScenery.nature,
    this.isBleRowerReady = false,
    this.isFalseStartWarningActive = false,
    this.isFalseStartPenaltyLocked = false,
    this.myRank = 1,
    this.totalRacers = 1,
    this.distToLeader = 0,
    this.distToPrev = 0,
    this.distToNext = 0,
    this.racers = const [],
    this.podiumTop3 = const [],
    this.pointsEarned = 0,
    this.isAbandoned = false,
    this.myMetrics = const RowingMetrics(),
    this.myUserId = '',
    this.isSpectatorOnly = false,
    this.privateRoomPin = '',
    this.privateRoomCode = '',
    this.isWatchConnectedInRoom = false,
    this.startMode = 'manual',
    this.scheduledStartTime,
    this.maxParticipants = 0,
    this.isOrganizer = false,
    this.isStartingPrivateRace = false,
    this.isRaceStoppedByOrganizer = false,
    this.finalLeaderboard = const [],
    this.overtakeThresholdM = 5,
    this.offlineStatus = OfflineSessionStatus.ready,
    this.offlineCountdown = 3,
    this.offlineStartedAt,
    this.coachState,
    this.isReadOnlyViewer = false,
    this.activeTelemetrySource,
    this.wasHydratedAsEnded = false,
  });

  // Getters de compatibilité
  bool get isFinished => phase == RacePhase.finished && !isAbandoned;
  bool get isDnf => isAbandoned || phase == RacePhase.abandoned;
  bool get isRacing => phase == RacePhase.racing || phase == RacePhase.solo;
  bool get isFirstStrokeMode =>
      isPrivateSalon &&
      (gameMode == 'solo' || gameMode == 'bot_duel') &&
      botStartMode == 'first_stroke';
  bool get isCountingDownWarning => isFalseStartWarningActive;
  bool get isStartBlockedWarning => isFalseStartPenaltyLocked;
  List<LiveRacerMetric> get leaderboard => racers;
  int get elapsedTimeSeconds {
    if (localElapsedSeconds > 0) return localElapsedSeconds;
    if (myMetrics.elapsedTime > 0) return myMetrics.elapsedTime;
    final derived = 3300 - gameRemainingSeconds;
    return derived > 0 ? derived : 0;
  }
  double get myDistance => myMetrics.distanceMeters;

  // Gaps calculés
  int get gapAheadSeconds {
    final pace = myMetrics.instantPace > 0 ? myMetrics.instantPace : 120;
    return ((distToPrev / 500.0) * pace).round();
  }

  int get gapBehindSeconds {
    final pace = myMetrics.instantPace > 0 ? myMetrics.instantPace : 120;
    return ((distToNext / 500.0) * pace).round();
  }

  RaceSessionState copyWith({
    RacePhase? phase,
    String? raceId,
    String? title,
    int? targetDistance,
    int? myAssignedLane,
    int? countdownSeconds,
    int? startAtServerMs,
    bool clearStartAtServerMs = false,
    int? gameRemainingSeconds,
    int? localElapsedSeconds,
    String? waitingStatusMessage,
    bool? isPrivateSalon,
    String? gameMode,
    String? botStartMode,
    Regatta3DScenery? scenery,
    bool? isBleRowerReady,
    bool? isFalseStartWarningActive,
    bool? isFalseStartPenaltyLocked,
    int? myRank,
    int? totalRacers,
    int? distToLeader,
    int? distToPrev,
    int? distToNext,
    List<LiveRacerMetric>? racers,
    List<Map<String, dynamic>>? podiumTop3,
    int? pointsEarned,
    bool? isAbandoned,
    RowingMetrics? myMetrics,
    String? myUserId,
    bool? isSpectatorOnly,
    String? privateRoomPin,
    String? privateRoomCode,
    bool? isWatchConnectedInRoom,
    String? startMode,
    String? scheduledStartTime,
    bool clearScheduledStartTime = false,
    int? maxParticipants,
    bool? isOrganizer,
    bool? isStartingPrivateRace,
    bool? isRaceStoppedByOrganizer,
    List<Map<String, dynamic>>? finalLeaderboard,
    int? overtakeThresholdM,
    OfflineSessionStatus? offlineStatus,
    int? offlineCountdown,
    DateTime? offlineStartedAt,
    CoachLiveState? coachState,
    bool clearCoachState = false,
    bool? isReadOnlyViewer,
    String? activeTelemetrySource,
    bool clearActiveTelemetrySource = false,
    bool? wasHydratedAsEnded,
  }) {
    return RaceSessionState(
      phase: phase ?? this.phase,
      raceId: raceId ?? this.raceId,
      title: title ?? this.title,
      targetDistance: targetDistance ?? this.targetDistance,
      myAssignedLane: myAssignedLane ?? this.myAssignedLane,
      countdownSeconds: countdownSeconds ?? this.countdownSeconds,
      startAtServerMs: clearStartAtServerMs ? null : (startAtServerMs ?? this.startAtServerMs),
      gameRemainingSeconds: gameRemainingSeconds ?? this.gameRemainingSeconds,
      localElapsedSeconds: localElapsedSeconds ?? this.localElapsedSeconds,
      waitingStatusMessage: waitingStatusMessage ?? this.waitingStatusMessage,
      isPrivateSalon: isPrivateSalon ?? this.isPrivateSalon,
      gameMode: gameMode ?? this.gameMode,
      botStartMode: botStartMode ?? this.botStartMode,
      scenery: scenery ?? this.scenery,
      isBleRowerReady: isBleRowerReady ?? this.isBleRowerReady,
      isFalseStartWarningActive: isFalseStartWarningActive ?? this.isFalseStartWarningActive,
      isFalseStartPenaltyLocked: isFalseStartPenaltyLocked ?? this.isFalseStartPenaltyLocked,
      myRank: myRank ?? this.myRank,
      totalRacers: totalRacers ?? this.totalRacers,
      distToLeader: distToLeader ?? this.distToLeader,
      distToPrev: distToPrev ?? this.distToPrev,
      distToNext: distToNext ?? this.distToNext,
      racers: racers ?? this.racers,
      podiumTop3: podiumTop3 ?? this.podiumTop3,
      pointsEarned: pointsEarned ?? this.pointsEarned,
      isAbandoned: isAbandoned ?? this.isAbandoned,
      myMetrics: myMetrics ?? this.myMetrics,
      myUserId: myUserId ?? this.myUserId,
      isSpectatorOnly: isSpectatorOnly ?? this.isSpectatorOnly,
      privateRoomPin: privateRoomPin ?? this.privateRoomPin,
      privateRoomCode: privateRoomCode ?? this.privateRoomCode,
      isWatchConnectedInRoom: isWatchConnectedInRoom ?? this.isWatchConnectedInRoom,
      startMode: startMode ?? this.startMode,
      scheduledStartTime: clearScheduledStartTime ? null : (scheduledStartTime ?? this.scheduledStartTime),
      maxParticipants: maxParticipants ?? this.maxParticipants,
      isOrganizer: isOrganizer ?? this.isOrganizer,
      isStartingPrivateRace: isStartingPrivateRace ?? this.isStartingPrivateRace,
      isRaceStoppedByOrganizer: isRaceStoppedByOrganizer ?? this.isRaceStoppedByOrganizer,
      finalLeaderboard: finalLeaderboard ?? this.finalLeaderboard,
      overtakeThresholdM: overtakeThresholdM ?? this.overtakeThresholdM,
      offlineStatus: offlineStatus ?? this.offlineStatus,
      offlineCountdown: offlineCountdown ?? this.offlineCountdown,
      offlineStartedAt: offlineStartedAt ?? this.offlineStartedAt,
      coachState: clearCoachState ? null : (coachState ?? this.coachState),
      isReadOnlyViewer: isReadOnlyViewer ?? this.isReadOnlyViewer,
      activeTelemetrySource: clearActiveTelemetrySource ? null : (activeTelemetrySource ?? this.activeTelemetrySource),
      wasHydratedAsEnded: wasHydratedAsEnded ?? this.wasHydratedAsEnded,
    );
  }
}

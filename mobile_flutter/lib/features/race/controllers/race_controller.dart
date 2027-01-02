import 'dart:async';
import 'dart:math' as math;
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/i18n_service.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/clock_sync_utils.dart';
import '../../../core/network/realtime_socket_service.dart';
import '../../../core/notifications/notification_service.dart';
import '../../../core/notifications/reminder_scheduler_logic.dart';
import '../../../core/storage/secure_storage_service.dart';
import '../../auth/controllers/auth_controller.dart';
import '../../ble/models/rowing_metrics.dart';
import '../../ble/services/ble_ftms_service.dart';
import '../../ble/services/garmin_pairing_service.dart';
import '../models/live_racer_metric.dart';
import '../models/offline_activity.dart';
import '../models/race_session_state.dart';
import '../models/regatta_preferences.dart';
import '../models/stroke_power_tracker.dart';

enum RaceEntryMode {
  hotStartLobby,
  offlineSolo,
  publicRace,
  privateRoom,
}

/// Comparateur canonique de classement :
/// 1. Non-abandonnés avant abandonnés (DNF)
/// 2. Arrivés avant en course
/// 3. Parmi les arrivés : horodatage d'arrivée (finishedAtMs) puis temps final (elapsedTime) croissant
/// 4. Sinon : distance exacte décroissante (puis couloir croissant pour un ordre stable)
int compareRacersForRanking(LiveRacerMetric a, LiveRacerMetric b) {
  if (a.isAbandoned != b.isAbandoned) {
    return a.isAbandoned ? 1 : -1;
  }
  if (a.isFinished != b.isFinished) {
    return a.isFinished ? -1 : 1;
  }
  if (a.isFinished && b.isFinished) {
    final fa = a.finishedAtMs;
    final fb = b.finishedAtMs;
    final hasFa = fa != null && fa > 0;
    final hasFb = fb != null && fb > 0;
    final ta = a.finishTimeSeconds;
    final tb = b.finishTimeSeconds;
    final hasTa = ta != null && ta > 0;
    final hasTb = tb != null && tb > 0;
    if (hasFa && hasFb && fa != fb) {
      return fa.compareTo(fb);
    }
    if (hasTa && hasTb && ta != tb) {
      return ta.compareTo(tb);
    }
    if (hasFa != hasFb) {
      return hasFa ? -1 : 1;
    }
    if (hasTa != hasTb) {
      return hasTa ? -1 : 1;
    }
  }
  final byDist = b.exactDist.compareTo(a.exactDist);
  if (byDist != 0) return byDist;
  return a.lane.compareTo(b.lane);
}

/// Garantit qu'aucun couple de kayaks dans la liste ne partage la même ligne d'eau (`lane >= 1`).
/// Préserve l'ordre et la ligne attribuée de chaque bateau tant qu'elle est libre,
/// et réalloue uniquement les collisions ou les lignes invalides (`<= 0`).
List<LiveRacerMetric> ensureUniqueRacerLanes(List<LiveRacerMetric> racers) {
  final usedLanes = <int>{};
  final result = <LiveRacerMetric>[];
  for (final r in racers) {
    var lane = r.lane;
    if (lane <= 0 || usedLanes.contains(lane)) {
      lane = 1;
      while (usedLanes.contains(lane)) {
        lane++;
      }
      result.add(r.copyWith(lane: lane));
    } else {
      result.add(r);
    }
    usedLanes.add(lane);
  }
  return result;
}

/// Calcule l'allure moyenne (/500m en secondes) depuis la distance réelle et le temps écoulé,
/// avec repli sur l'allure moyenne matérielle si disponible.
int computeEffectiveAvgPaceSeconds({
  required int elapsedSeconds,
  required int distanceMeters,
  int fallbackAvgPace = 0,
}) {
  if (distanceMeters > 0 && elapsedSeconds > 0) {
    return ((elapsedSeconds * 500) / distanceMeters).round().clamp(60, 1800);
  }
  if (fallbackAvgPace > 0 && fallbackAvgPace < 1800) {
    return fallbackAvgPace;
  }
  return 0;
}

/// Parse une durée formatée `mm:ss` ou `hh:mm:ss` en secondes (0 si invalide).
int parseDurationStringToSeconds(String? raw) {
  if (raw == null) return 0;
  final cleaned = raw.trim();
  if (cleaned.isEmpty || cleaned == '--' || cleaned == '--:--') return 0;
  final parts = cleaned.split(':');
  if (parts.length == 2) {
    final m = int.tryParse(parts[0]);
    final s = int.tryParse(parts[1].split('.').first);
    if (m != null && s != null && m >= 0 && s >= 0) {
      return m * 60 + s;
    }
  } else if (parts.length == 3) {
    final h = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    final s = int.tryParse(parts[2].split('.').first);
    if (h != null && m != null && s != null && h >= 0 && m >= 0 && s >= 0) {
      return h * 3600 + m * 60 + s;
    }
  }
  return 0;
}

/// Calcule le rang et les écarts (leader, bateau devant, bateau derrière) depuis la liste des coureurs.
({int myRank, int totalRacers, int distToLeader, int distToPrev, int distToNext})
computeLiveRankAndGaps(List<LiveRacerMetric> racers, String myUserId) {
  if (racers.isEmpty) {
    return (myRank: 1, totalRacers: 1, distToLeader: 0, distToPrev: 0, distToNext: 0);
  }
  final dedupMap = <String, LiveRacerMetric>{};
  for (final r in racers) {
    final k = r.userId.trim().toLowerCase();
    if (k.isEmpty) continue;
    final existing = dedupMap[k];
    if (existing == null || compareRacersForRanking(r, existing) < 0) {
      dedupMap[k] = r;
    }
  }
  final sorted = dedupMap.values.toList()..sort(compareRacersForRanking);
  if (sorted.isEmpty) {
    return (myRank: 1, totalRacers: 1, distToLeader: 0, distToPrev: 0, distToNext: 0);
  }
  final targetId = myUserId.trim().toLowerCase();
  final idx = targetId.isEmpty
      ? -1
      : sorted.indexWhere((r) => r.userId.trim().toLowerCase() == targetId);
  if (idx < 0) {
    return (
      myRank: 0,
      totalRacers: sorted.length,
      distToLeader: 0,
      distToPrev: 0,
      distToNext: 0,
    );
  }
  final me = sorted[idx];
  final distToLeader = math.max(0, (sorted.first.exactDist - me.exactDist).round());
  final distToPrev = idx > 0 ? math.max(0, (sorted[idx - 1].exactDist - me.exactDist).round()) : 0;
  final distToNext =
      idx < sorted.length - 1 ? math.max(0, (me.exactDist - sorted[idx + 1].exactDist).round()) : 0;
  return (
    myRank: idx + 1,
    totalRacers: sorted.length,
    distToLeader: distToLeader,
    distToPrev: distToPrev,
    distToNext: distToNext,
  );
}

final raceControllerProvider = StateNotifierProvider<RaceController, RaceSessionState>((ref) {
  final apiClient = ref.watch(apiClientProvider);
  final socketService = ref.watch(realtimeSocketServiceProvider);
  final bleService = ref.watch(bleFtmsServiceProvider);
  final storage = ref.watch(secureStorageServiceProvider);

  final controller = RaceController(
    apiClient,
    socketService,
    bleService,
    storage,
    ref.read(authControllerProvider).value?.displayPseudo ??
        ref.read(i18nProvider.notifier).t('race_guest_fallback'),
    isGarminPaired: () => ref.read(garminPairingProvider).isPaired,
    pushPinToWatch: ({
      required String roomIdentifier,
      String? userId,
      bool force = false,
    }) =>
        ref.read(garminPairingProvider.notifier).pushRoomPinToWatch(
              roomIdentifier: roomIdentifier,
              userId: userId,
              force: force,
            ),
    clearGarminPinPushCache: () =>
        ref.read(garminPairingProvider.notifier).clearPinPushCache(),
    translate: (key, [params]) => ref.read(i18nProvider.notifier).t(key, params),
    cancelReminder: (type, id) =>
        ref.read(notificationServiceProvider).cancelReminder(type, id),
  );

  // Ne recree plus le controleur (et son etat) a chaque changement d'auth
  ref.listen(authControllerProvider, (_, next) {
    final pseudo = next.value?.displayPseudo;
    if (pseudo != null) controller.updateUserDisplayName(pseudo);
  });

  // Si la montre Garmin finit de s'appairer (ou termine initFromStorageAndServer)
  // alors que l'utilisateur est déjà dans un salon privé, pousser le PIN automatiquement.
  ref.listen(garminPairingProvider, (prev, next) {
    if (prev?.isPaired != true && next.isPaired) {
      controller.onGarminWatchPaired();
    }
  });

  ref.onDispose(() => controller.dispose());
  return controller;
});

class RaceController extends StateNotifier<RaceSessionState> {
  final ApiClient _apiClient;
  final RealtimeSocketService _socketService;
  final BleFtmsService _bleService;
  final SecureStorageService _storage;
  final bool Function()? _isGarminPaired;
  final Future<GarminPinPushResult> Function({
    required String roomIdentifier,
    String? userId,
    bool force,
  })? _pushPinToWatch;
  final VoidCallback? _clearGarminPinPushCache;
  final String Function(String key, [Map<String, dynamic>? params])? _translate;
  final Future<void> Function(NotificationEntityType type, String id)?
      _cancelReminder;
  String _userDisplayName;

  StreamSubscription? _bleMetricsSub;
  StreamSubscription? _socketLeaderboardSub;
  StreamSubscription? _socketStatusSub;
  StreamSubscription? _socketPrivateSub;
  StreamSubscription? _socketPublicJoinedSub;
  StreamSubscription? _socketPublicLeftSub;
  StreamSubscription? _socketPlayerFinishedSub;
  StreamSubscription? _socketFalseStartSub;
  Timer? _falseStartClearTimer;

  Timer? _oneSecondTimer;
  Timer? _highFreqTimer;
  int _raceMaxDurationSeconds = 3300;
  int _lastSentDistance = -1;
  double _lastServerExactDistM = 0.0;
  int _lastSentStrokeCount = -1;
  int _lastSentPower = 0;
  int _lastSentBoostMs = 0;
  String? _lastSentClientId;
  String? _cachedDeviceId;
  int _telemetrySeq = 0;
  bool _isSendingBoost = false;
  bool _isHydratingLeaderboard = false;
  int _lastLeaderboardUpdateMs = 0;
  int _lastLeaderboardSeq = 0;
  int _lastLeaderboardServerTsMs = 0;
  int _sessionChronometerSec = 0;
  int _lobbyHydrateTick = 0;
  int _offlinePausedDistanceOffset = 0;
  int _offlinePausedStrokesOffset = 0;
  int _lastGarminMetricMs = 0;
  int _lastGarminNonZeroMs = 0;
  double _garminStrokeAccumulator = 0.0;
  int _garminSyntheticStrokeCount = 0;
  int _lastZeroDistDiagMs = 0;

  RaceController(
    this._apiClient,
    this._socketService,
    this._bleService,
    this._storage,
    this._userDisplayName, {
    bool Function()? isGarminPaired,
    Future<GarminPinPushResult> Function({
      required String roomIdentifier,
      String? userId,
      bool force,
    })? pushPinToWatch,
    VoidCallback? clearGarminPinPushCache,
    String Function(String key, [Map<String, dynamic>? params])? translate,
    Future<void> Function(NotificationEntityType type, String id)?
        cancelReminder,
  })  : _isGarminPaired = isGarminPaired,
        _pushPinToWatch = pushPinToWatch,
        _clearGarminPinPushCache = clearGarminPinPushCache,
        _translate = translate,
        _cancelReminder = cancelReminder,
        super(RaceSessionState(myMetrics: _bleService.currentMetrics)) {
    _initSubscriptions();
  }

  String _tr(String key, [Map<String, dynamic>? params]) {
    if (_translate != null) return _translate!(key, params);
    return key;
  }

  void updateUserDisplayName(String name) {
    _userDisplayName = name;
  }

  void _initSubscriptions() {
    // 1. Écoute continue de la télémétrie du rameur BLE
    _bleMetricsSub = _bleService.metricsStream.listen(_onBleMetricsReceived);

    // 2. Écoute du flux WebSocket de leaderboard
    _socketLeaderboardSub = _socketService.leaderboardStream.listen(_onLeaderboardReceived);

    // 3. Écoute des changements de statut de course
    _socketStatusSub = _socketService.statusChangeStream.listen(_onStatusChangeReceived);

    // 4. Écoute des mises à jour des salons privés
    _socketPrivateSub = _socketService.privateUpdateStream.listen(_onPrivateUpdateReceived);

    // 5. Écoute des arrivées de participants en course publique
    _socketPublicJoinedSub =
        _socketService.publicParticipantJoinedStream.listen(_onPublicParticipantJoined);

    // 5a. Écoute des départs de participants en course publique
    _socketPublicLeftSub =
        _socketService.publicParticipantLeftStream.listen(_onPublicParticipantLeft);

    // 5b. Écoute de l'événement explicite de franchissement de ligne d'arrivée
    _socketPlayerFinishedSub =
        _socketService.playerFinishedStream.listen(_onPlayerFinishedReceived);

    // 5c. Écoute de l'alerte anti-faux départ serveur (ex. rame depuis la montre avant le départ)
    _socketFalseStartSub =
        _socketService.falseStartStream.listen(_onFalseStartReceived);

    // 6. Cadenceur régulier 1 Hz (mode solo hors-ligne, hydratation lobby, fallback HTTP)
    _oneSecondTimer = Timer.periodic(const Duration(seconds: 1), (_) => _onOneSecondTick());

    // 7. Cadenceur haute fréquence 50 ms pour le compte à rebours déterministe et le chrono sans dérive
    _highFreqTimer = Timer.periodic(const Duration(milliseconds: 50), (_) => _onHighFreqTick());
  }

  /// Extrait le timestamp absolu autoritaire startAtServerMs (ms) d'un payload HTTP ou WebSocket
  /// et initialise l'offset d'horloge en fallback si serverNowMs est présent.
  int? _extractStartAtServerMs(Map<String, dynamic> data, {int? fallbackCountdownSec}) {
    final timing = extractTimingFromPayload(
      data,
      syncedServerNowMs: _socketService.getSyncedServerNowMs(),
      fallbackCountdownSec: fallbackCountdownSec,
    );
    if (timing.serverNowMs != null) {
      _socketService.seedClockOffsetFromServerNow(timing.serverNowMs);
    }
    return timing.startAtServerMs;
  }

  void _triggerSynchronizedRaceStart() {
    final m = _bleService.currentMetrics;
    final isStillMoving = m.instantPower > 0 || m.strokeRate > 0.0 || m.isMoving;

    final hasLocalRower =
        _bleService.currentStatus == BleConnectionStatus.connected ||
            _bleService.isVirtualRower;
    final clearReadOnlyOnStart = !state.isSpectatorOnly && hasLocalRower;
    if (isStillMoving && !state.isSpectatorOnly && !_bleService.isVirtualRower) {
      state = state.copyWith(
        phase: RacePhase.racing,
        countdownSeconds: 0,
        localElapsedSeconds: 0,
        isFalseStartPenaltyLocked: true,
        isFalseStartWarningActive: false,
        isReadOnlyViewer: clearReadOnlyOnStart ? false : state.isReadOnlyViewer,
      );
      _bleService.reTareToZero();
      HapticFeedback.heavyImpact();
    } else {
      state = state.copyWith(
        phase: RacePhase.racing,
        countdownSeconds: 0,
        localElapsedSeconds: 0,
        isFalseStartPenaltyLocked: false,
        isFalseStartWarningActive: false,
        isReadOnlyViewer: clearReadOnlyOnStart ? false : state.isReadOnlyViewer,
      );
      if (!state.isSpectatorOnly) {
        _bleService.reTareToZero();
        _bleService.resumeVirtualRowerSimulation();
      }
      HapticFeedback.heavyImpact();
      HapticFeedback.vibrate();
    }
    _lastSentDistance = -1;
    _lastServerExactDistM = 0.0;
    _lastSentStrokeCount = -1;
    _lastSentBoostMs = 0;
    _isSendingBoost = false;
    _sessionChronometerSec = 0;
  }

  /// Tick haute fréquence (50 ms) : compte à rebours déterministe et chrono de course sans dérive
  void _onHighFreqTick() {
    if (!mounted) return;
    if (state.isFirstStrokeMode &&
        (state.phase == RacePhase.lobbyWaiting || state.phase == RacePhase.countdown15s)) {
      if (state.countdownSeconds != 0 || state.startAtServerMs != null) {
        state = state.copyWith(
          phase: RacePhase.lobbyWaiting,
          countdownSeconds: 0,
          clearStartAtServerMs: true,
        );
      }
      return;
    }
    final startAtMs = state.startAtServerMs;
    if (startAtMs == null) return;

    final syncedNowMs = _socketService.getSyncedServerNowMs();

    if (state.phase == RacePhase.lobbyWaiting || state.phase == RacePhase.countdown15s) {
      final remainingMs = startAtMs - syncedNowMs;
      if (remainingMs <= 0) {
        _triggerSynchronizedRaceStart();
        return;
      }
      final newCd = computeDeterministicCountdownSeconds(startAtMs, syncedNowMs);
      if (newCd <= 15 && state.phase != RacePhase.countdown15s) {
        HapticFeedback.lightImpact();
        state = state.copyWith(
          phase: RacePhase.countdown15s,
          countdownSeconds: newCd,
        );
      } else if (newCd != state.countdownSeconds) {
        if (state.phase == RacePhase.countdown15s && newCd >= 1 && newCd <= 3) {
          HapticFeedback.lightImpact();
        }
        state = state.copyWith(countdownSeconds: newCd);
      }
    } else if (state.phase == RacePhase.racing) {
      final elapsedSec = computeDeterministicElapsedSeconds(startAtMs, syncedNowMs);
      final nextRemaining = (_raceMaxDurationSeconds - elapsedSec).clamp(0, _raceMaxDurationSeconds);
      if (elapsedSec != state.localElapsedSeconds || nextRemaining != state.gameRemainingSeconds) {
        _sessionChronometerSec = elapsedSec;
        state = state.copyWith(
          localElapsedSeconds: elapsedSec,
          gameRemainingSeconds: nextRemaining,
        );
      }
    }
  }

  // ==========================================
  // ACTIONS D'ENTRÉE EN COURSE
  // ==========================================

  List<LiveRacerMetric> _deduplicateRacers(List<LiveRacerMetric> list) {
    final dedupMap = <String, LiveRacerMetric>{};
    for (final metric in list) {
      final key = metric.userId.trim().toLowerCase();
      if (key.isEmpty) continue;
      final existing = dedupMap[key];
      if (existing == null) {
        dedupMap[key] = metric;
        continue;
      }
      final existingActive = existing.watts > 0 || existing.spm > 0 || (existing.speedMs ?? 0) > 0;
      final nextActive = metric.watts > 0 || metric.spm > 0 || (metric.speedMs ?? 0) > 0;
      final existingFin = existing.isFinished ? 1 : 0;
      final nextFin = metric.isFinished ? 1 : 0;
      final shouldReplace =
          nextFin > existingFin ||
          (nextFin == existingFin && metric.exactDist > existing.exactDist) ||
          (nextFin == existingFin && metric.exactDist == existing.exactDist && nextActive && !existingActive);
      final keptLane = existing.lane > 0 ? existing.lane : metric.lane;
      if (shouldReplace) {
        dedupMap[key] = metric.copyWith(lane: keptLane);
      } else if (existing.lane <= 0 && metric.lane > 0) {
        dedupMap[key] = existing.copyWith(lane: metric.lane);
      }
    }
    return dedupMap.values.toList();
  }

  List<LiveRacerMetric> _parseParticipantsList(dynamic rawList) {
    if (rawList is! List) return [];
    final result = <LiveRacerMetric>[];
    for (final item in rawList) {
      if (item is Map) {
        final m = LiveRacerMetric.fromMap(Map<String, dynamic>.from(item));
        if (m.userId.isNotEmpty) {
          result.add(m);
        }
      }
    }
    return ensureUniqueRacerLanes(_deduplicateRacers(result));
  }

  /// Rejoint la course publique (ou passe en spectateur pré-inscrit si une course est déjà RUNNING)
  Future<void> joinPublicRace({String action = 'join'}) async {
    final deviceId = await _storage.getOrCreateDeviceId();
    final deviceToken = await _storage.getDeviceToken();
    final userId = (await _storage.getUserId()) ?? 'guest_${deviceId.substring(0, 8)}';

    final res = await _apiClient.joinPublicRace(
      userId: userId,
      userName: _userDisplayName,
      deviceId: deviceId,
      deviceToken: deviceToken,
      action: action,
    );

    if (res.statusCode == 200 && res.data is Map) {
      final data = Map<String, dynamic>.from(res.data as Map);
      final canonicalUserId = data['userId']?.toString().trim().isNotEmpty == true
          ? data['userId'].toString().trim()
          : userId;

      if (data['action'] == 'wait_next') {
        // Course en cours ou pause : basculer en spectateur pré-inscrit sur le plan d'eau
        String runningRaceId = '';
        int target = 2000;
        int remSec = data['remainingSeconds'] is num ? (data['remainingSeconds'] as num).toInt() : 0;
        int cd = data['secondsRemaining'] is num ? (data['secondsRemaining'] as num).toInt() : 0;
        int overtakeM = 5;
        List<LiveRacerMetric> initialRacers = [];
        int? nextStartAtMs;
        bool isRunning = data['currentRaceRunning'] == true;

        try {
          final nextRes = await _apiClient.getNextPublicRace();
          if (nextRes.statusCode == 200 && nextRes.data is Map) {
            final nextData = Map<String, dynamic>.from(nextRes.data as Map);
            final raceObj = nextData['race'] is Map ? Map<String, dynamic>.from(nextData['race'] as Map) : null;
            runningRaceId = raceObj?['id']?.toString() ?? '';
            if (raceObj?['targetDistance'] is num) {
              target = (raceObj!['targetDistance'] as num).toInt();
            }
            if (nextData['overtakeThresholdM'] is num) {
              overtakeM = (nextData['overtakeThresholdM'] as num).toInt();
            }
            initialRacers = _parseParticipantsList(raceObj?['participants']);
            if (nextData['remainingSeconds'] is num) {
              remSec = (nextData['remainingSeconds'] as num).toInt();
            }
            if (nextData['secondsRemaining'] is num) {
              cd = (nextData['secondsRemaining'] as num).toInt();
            }
            final timing = extractTimingFromPayload(
              nextData,
              syncedServerNowMs: _socketService.getSyncedServerNowMs(),
              fallbackCountdownSec: (!isRunning && cd > 0) ? cd : null,
              preferCountdownWhenPostRacePause: true,
            );
            if (timing.serverNowMs != null) {
              _socketService.seedClockOffsetFromServerNow(timing.serverNowMs);
            }
            if (!isRunning) {
              nextStartAtMs = timing.startAtServerMs;
            }
          }
        } catch (_) {}

        final syncedWaitCd = (!isRunning && nextStartAtMs != null)
            ? computeDeterministicCountdownSeconds(
                nextStartAtMs,
                _socketService.getSyncedServerNowMs(),
              )
            : cd;

        _resetPerRaceTransientState(
          leavePreviousSocketRoom:
              state.raceId.isNotEmpty && state.raceId != runningRaceId,
        );

        state = state.copyWith(
          phase: isRunning
              ? RacePhase.racing
              : (syncedWaitCd > 0 && syncedWaitCd <= 15
                  ? RacePhase.countdown15s
                  : RacePhase.lobbyWaiting),
          raceId: runningRaceId,
          myUserId: canonicalUserId,
          myAssignedLane: 1,
          countdownSeconds: syncedWaitCd,
          startAtServerMs: !isRunning ? nextStartAtMs : null,
          clearStartAtServerMs: isRunning || nextStartAtMs == null,
          gameRemainingSeconds: remSec > 0 ? remSec : 3300,
          localElapsedSeconds: 0,
          targetDistance: target,
          isPrivateSalon: false,
          scenery: Regatta3DScenery.nature,
          privateRoomPin: '',
          privateRoomCode: '',
          isWatchConnectedInRoom: false,
          clearScheduledStartTime: true,
          isSpectatorOnly: true,
          gameMode: 'multi',
          isBleRowerReady: false,
          isFalseStartWarningActive: false,
          isFalseStartPenaltyLocked: false,
          isAbandoned: false,
          isRaceStoppedByOrganizer: false,
          isReadOnlyViewer: false,
          clearActiveTelemetrySource: true,
          clearCoachState: true,
          finalLeaderboard: const [],
          podiumTop3: const [],
          pointsEarned: 0,
          myMetrics: const RowingMetrics(),
          racers: initialRacers,
          myRank: computeLiveRankAndGaps(initialRacers, canonicalUserId).myRank,
          totalRacers: initialRacers.length,
          distToLeader: computeLiveRankAndGaps(initialRacers, canonicalUserId).distToLeader,
          distToPrev: computeLiveRankAndGaps(initialRacers, canonicalUserId).distToPrev,
          distToNext: computeLiveRankAndGaps(initialRacers, canonicalUserId).distToNext,
          overtakeThresholdM: overtakeM,
          waitingStatusMessage: data['message']?.toString() ??
              _tr('race_status_wait_next'),
        );

        _socketService.connect(userId: canonicalUserId);
        if (runningRaceId.isNotEmpty) {
          _socketService.joinRace(runningRaceId);
          _hydrateRacersFromLeaderboard(runningRaceId);
        }
        return;
      }

      final raceObj = data['race'] is Map ? Map<String, dynamic>.from(data['race'] as Map) : null;
      final raceId = data['raceId']?.toString() ?? data['id']?.toString() ?? raceObj?['id']?.toString() ?? '';
      final lane = data['lane'] is num ? (data['lane'] as num).toInt() : 1;
      final cd = data['secondsRemaining'] is num ? (data['secondsRemaining'] as num).toInt() : 0;
      final remSec = data['remainingSeconds'] is num ? (data['remainingSeconds'] as num).toInt() : 3300;
      final maxDurSec = data['maxDurationSeconds'] is num ? (data['maxDurationSeconds'] as num).toInt() : 3300;
      _raceMaxDurationSeconds = maxDurSec > 0 ? maxDurSec : 3300;
      final elapsedSec = data['elapsedSeconds'] is num ? (data['elapsedSeconds'] as num).toInt() : 0;
      final startAtMs = _extractStartAtServerMs(
        data,
        fallbackCountdownSec: (! (data['isRaceInProgress'] == true || raceObj?['status'] == 'in_progress') && cd > 0) ? cd : null,
      );
      final syncedCd = startAtMs != null && !(data['isRaceInProgress'] == true || raceObj?['status'] == 'in_progress')
          ? computeDeterministicCountdownSeconds(startAtMs, _socketService.getSyncedServerNowMs())
          : cd;
      final rawTarget = data['targetDistance'] ?? raceObj?['targetDistance'];
      final target = rawTarget is num ? rawTarget.toInt() : 2000;
      final overtakeM = raceObj?['overtakeThresholdM'] is num
          ? (raceObj!['overtakeThresholdM'] as num).toInt()
          : 5;
      final isInProgress = data['isRaceInProgress'] == true || raceObj?['status'] == 'in_progress';

      final isSwitchingPublicRace =
          state.raceId != raceId ||
          state.phase == RacePhase.finished ||
          state.phase == RacePhase.abandoned ||
          state.phase == RacePhase.idle;
      _resetPerRaceTransientState(
        leavePreviousSocketRoom: state.raceId.isNotEmpty && state.raceId != raceId,
      );
      _sessionChronometerSec = elapsedSec;

      final parsedPublicRacers = _parseParticipantsList(raceObj?['participants']);
      final initialRacers = _ensureMyRacerPresent(
        parsedPublicRacers,
        myUserId: canonicalUserId,
        myAssignedLane: lane,
        isRacing: isInProgress,
        forceNonSpectator: true,
        forceZeroMetrics: isSwitchingPublicRace && !isInProgress,
      );

      state = state.copyWith(
        phase: isInProgress
            ? RacePhase.racing
            : (syncedCd > 0 && syncedCd <= 15 ? RacePhase.countdown15s : RacePhase.lobbyWaiting),
        raceId: raceId,
        myUserId: canonicalUserId,
        myAssignedLane: lane,
        countdownSeconds: syncedCd,
        startAtServerMs: startAtMs,
        clearStartAtServerMs: startAtMs == null,
        gameRemainingSeconds: remSec,
        localElapsedSeconds: elapsedSec,
        targetDistance: target,
        isPrivateSalon: false,
        scenery: Regatta3DScenery.nature,
        privateRoomPin: '',
        privateRoomCode: '',
        isWatchConnectedInRoom: false,
        clearScheduledStartTime: true,
        isSpectatorOnly: false,
        gameMode: 'multi',
        isBleRowerReady: false,
        isFalseStartWarningActive: false,
        isFalseStartPenaltyLocked: false,
        isAbandoned: false,
        isRaceStoppedByOrganizer: false,
        isReadOnlyViewer: false,
        clearActiveTelemetrySource: true,
        clearCoachState: true,
        finalLeaderboard: const [],
        podiumTop3: const [],
        pointsEarned: 0,
        myMetrics: isSwitchingPublicRace ? const RowingMetrics() : state.myMetrics,
        racers: initialRacers,
        myRank: computeLiveRankAndGaps(initialRacers, canonicalUserId).myRank,
        totalRacers: initialRacers.length,
        distToLeader: computeLiveRankAndGaps(initialRacers, canonicalUserId).distToLeader,
        distToPrev: computeLiveRankAndGaps(initialRacers, canonicalUserId).distToPrev,
        distToNext: computeLiveRankAndGaps(initialRacers, canonicalUserId).distToNext,
        overtakeThresholdM: overtakeM,
      );

      if (!isInProgress) {
        _bleService.reTareToZero();
      }
      _socketService.connect(userId: canonicalUserId);
      _socketService.joinRace(raceId);
      _hydrateRacersFromLeaderboard(raceId);
    } else {
      throw Exception(_tr('race_err_join_public'));
    }
  }

  /// Ouvre la course publique courante ou à venir en mode spectateur pur
  /// (sans inscription ni vérification matérielle BLE/Garmin).
  Future<void> watchPublicRace() async {
    final res = await _apiClient.getNextPublicRace();
    if (res.statusCode == 200 && res.data is Map) {
      final data = Map<String, dynamic>.from(res.data as Map);
      final raceObj = data['race'] is Map
          ? Map<String, dynamic>.from(data['race'] as Map)
          : null;
      final raceId = raceObj?['id']?.toString() ??
          data['raceId']?.toString() ??
          data['id']?.toString() ??
          '';
      final rawTarget = data['targetDistance'] ?? raceObj?['targetDistance'];
      final target = rawTarget is num && rawTarget > 0 ? rawTarget.toInt() : 2000;
      final rawCd = data['secondsRemaining'] ?? raceObj?['secondsRemaining'];
      final cd = rawCd is num ? rawCd.toInt().clamp(0, 86400) : 0;
      final rawRem = data['remainingSeconds'] ?? raceObj?['remainingSeconds'];
      final remSec = rawRem is num && rawRem > 0 ? rawRem.toInt() : 3300;
      final rawOvertake =
          data['overtakeThresholdM'] ?? raceObj?['overtakeThresholdM'];
      final overtakeM = rawOvertake is num ? rawOvertake.toInt() : 5;
      final statusStr = raceObj?['status']?.toString().toLowerCase() ?? '';
      final isRunning = statusStr == 'in_progress' ||
          statusStr == 'running' ||
          data['isRaceInProgress'] == true ||
          data['currentRaceRunning'] == true;
      final startAtMs = _extractStartAtServerMs(
        data,
        fallbackCountdownSec: (!isRunning && cd > 0) ? cd : null,
      );
      final syncedCd = startAtMs != null && !isRunning
          ? computeDeterministicCountdownSeconds(
              startAtMs,
              _socketService.getSyncedServerNowMs(),
            )
          : cd;
      final initialRacers = _parseParticipantsList(raceObj?['participants']);

      _resetPerRaceTransientState(
        leavePreviousSocketRoom: state.raceId.isNotEmpty && state.raceId != raceId,
      );

      state = state.copyWith(
        phase: isRunning
            ? RacePhase.racing
            : (syncedCd > 0 && syncedCd <= 15
                ? RacePhase.countdown15s
                : RacePhase.lobbyWaiting),
        raceId: raceId,
        myUserId: '',
        myAssignedLane: 0,
        countdownSeconds: syncedCd,
        startAtServerMs: startAtMs,
        clearStartAtServerMs: startAtMs == null,
        gameRemainingSeconds: remSec,
        localElapsedSeconds: 0,
        targetDistance: target,
        isPrivateSalon: false,
        scenery: Regatta3DScenery.nature,
        privateRoomPin: '',
        privateRoomCode: '',
        isWatchConnectedInRoom: false,
        clearScheduledStartTime: true,
        isSpectatorOnly: true,
        gameMode: 'multi',
        isBleRowerReady: false,
        isFalseStartWarningActive: false,
        isFalseStartPenaltyLocked: false,
        isAbandoned: false,
        isRaceStoppedByOrganizer: false,
        isReadOnlyViewer: false,
        clearActiveTelemetrySource: true,
        clearCoachState: true,
        finalLeaderboard: const [],
        podiumTop3: const [],
        pointsEarned: 0,
        myMetrics: const RowingMetrics(),
        racers: initialRacers,
        myRank: 0,
        totalRacers: initialRacers.length,
        distToLeader: 0,
        distToPrev: 0,
        distToNext: 0,
        overtakeThresholdM: overtakeM,
        waitingStatusMessage: _tr('race_spectator_pure_banner'),
      );

      _socketService.connect();
      if (raceId.isNotEmpty) {
        _socketService.joinRace(raceId);
        _hydrateRacersFromLeaderboard(raceId);
      }
    } else {
      throw Exception(_tr('race_err_join_public'));
    }
  }

  /// Hydrate la liste des concurrents (bots + humains) via GET /api/races/:id/leaderboard
  Future<void> _hydrateRacersFromLeaderboard(String raceId) async {
    if (raceId.isEmpty || raceId == 'offline_solo' || _isHydratingLeaderboard) return;
    _isHydratingLeaderboard = true;
    try {
      final res = await _apiClient.getRaceLeaderboard(raceId);
      if (!mounted) return;
      if (res.statusCode == 200 && res.data is Map) {
        final d = Map<String, dynamic>.from(res.data as Map);
        final rawList = d['leaderboard'] ?? d['rankings'] ?? d['participants'];
        final parsed = _parseParticipantsList(rawList);
        if (parsed.isNotEmpty && (state.raceId == raceId || state.raceId.isEmpty)) {
          _lastLeaderboardUpdateMs = DateTime.now().millisecondsSinceEpoch;
          final merged = _mergeWithExistingRacers(parsed);
          final rankData = computeLiveRankAndGaps(merged, state.myUserId);
          RowingMetrics? nextMyMetrics;
          String? nextSource;
          bool? nextReadOnly;
          final localIdx = state.isSpectatorOnly ? -1 : _findLocalPlayerIndex(merged);
          if (localIdx >= 0) {
            final r = merged[localIdx];
            if (_isGarminTelemetrySource(r)) {
              final playerReachedFinish = !r.isAbandoned &&
                  (r.isFinished ||
                      (state.targetDistance > 0 && r.exactDist >= state.targetDistance));
              nextReadOnly = true;
              nextSource = (r.telemetrySource == 'garmin_wrist') ? 'garmin_wrist' : 'garmin';
              nextMyMetrics = _buildGarminMyMetrics(r, playerReachedFinish: playerReachedFinish);
            }
          }
          state = state.copyWith(
            racers: merged,
            myRank: rankData.myRank,
            totalRacers: rankData.totalRacers,
            distToLeader: rankData.distToLeader,
            distToPrev: rankData.distToPrev,
            distToNext: rankData.distToNext,
            isReadOnlyViewer: nextReadOnly ?? state.isReadOnlyViewer,
            activeTelemetrySource: nextSource ?? state.activeTelemetrySource,
            myMetrics: nextMyMetrics ?? state.myMetrics,
          );
        }
      }
    } catch (_) {
    } finally {
      _isHydratingLeaderboard = false;
    }
  }

  /// Initialise l'état à partir d'un salon privé validé (ex: retour de ClaimCodeModal)
  void setupFromPrivateRoom(Map<String, dynamic> data) {
    final raceObj = data['race'] is Map ? Map<String, dynamic>.from(data['race'] as Map) : null;
    final raceId = data['raceId']?.toString() ?? data['id']?.toString() ?? data['roomId']?.toString() ?? raceObj?['id']?.toString() ?? '';
    final lane = data['lane'] is num ? (data['lane'] as num).toInt() : 1;
    final cd = data['countdownSeconds'] is num
        ? (data['countdownSeconds'] as num).toInt()
        : (data['secondsRemaining'] is num ? (data['secondsRemaining'] as num).toInt() : 0);
    final target = data['targetDistance'] is num
        ? (data['targetDistance'] as num).toInt()
        : (raceObj?['targetDistance'] is num ? (raceObj!['targetDistance'] as num).toInt() : 2000);
    final mode = data['gameMode']?.toString() ??
        raceObj?['gameMode']?.toString() ??
        (data['isSolo'] == true || raceObj?['isSolo'] == true
            ? 'solo'
            : (data['isBotDuel'] == true || raceObj?['isBotDuel'] == true
                ? 'bot_duel'
                : (data['isDuel1v1'] == true || raceObj?['isDuel1v1'] == true
                    ? 'duel_1v1'
                    : 'multi')));
    final resolvedBotStartMode =
        (mode == 'solo' || mode == 'bot_duel') ? 'first_stroke' : 'countdown';
    final resolvedScenery = Regatta3DScenery.fromString(
      data['scenery']?.toString() ?? raceObj?['scenery']?.toString(),
    );
    final isFirstStroke = mode == 'solo' || mode == 'bot_duel';
    final waitMsg = data['waitingStatusMessage']?.toString() ??
        (isFirstStroke
            ? _tr('race_status_first_stroke')
            : _tr('race_status_lane_assigned', {'lane': lane}));
    final isInProgress =
        data['isRaceInProgress'] == true || raceObj?['status'] == 'in_progress';
    final participantObj = data['participant'] is Map
        ? Map<String, dynamic>.from(data['participant'] as Map)
        : null;
    final rawCanonicalUserId = (data['userId']?.toString() ??
            participantObj?['userId']?.toString() ??
            '')
        .trim();
    final canonicalUserId = rawCanonicalUserId.isNotEmpty
        ? rawCanonicalUserId
        : state.myUserId.trim();
    final pin = data['pinCode']?.toString() ?? raceObj?['pinCode']?.toString() ?? '';
    final code = data['code']?.toString() ?? raceObj?['code']?.toString() ?? '';
    final startMode = (data['startMode'] ?? raceObj?['startMode'] ?? 'manual').toString();
    final sched = data['scheduledStartTime']?.toString() ?? raceObj?['scheduledStartTime']?.toString();
    final maxP = (data['maxParticipants'] as num?)?.toInt() ??
        (raceObj?['maxParticipants'] as num?)?.toInt() ??
        0;
    final hostUid = (data['hostUserId'] ?? raceObj?['hostUserId'] ?? '').toString().trim();
    final origHostUid = (data['originalHostUserId'] ?? raceObj?['originalHostUserId'] ?? '').toString().trim();
    final isOrg = (hostUid.isNotEmpty || origHostUid.isNotEmpty)
        ? (canonicalUserId.isNotEmpty &&
            ((hostUid.isNotEmpty && _isSameUserId(hostUid, canonicalUserId)) ||
                (origHostUid.isNotEmpty && _isSameUserId(origHostUid, canonicalUserId))))
        : (data['isOrganizer'] == true || data['isHost'] == true);
    final overtakeM = raceObj?['overtakeThresholdM'] is num
        ? (raceObj!['overtakeThresholdM'] as num).toInt()
        : 5;
    final isSwitchingOrRestarting =
        state.raceId != raceId ||
        state.phase == RacePhase.finished ||
        state.phase == RacePhase.abandoned ||
        state.phase == RacePhase.idle;
    if (isSwitchingOrRestarting) {
      _resetPerRaceTransientState(
        leavePreviousSocketRoom: state.raceId.isNotEmpty && state.raceId != raceId,
      );
      _bleService.reTareToZero();
    } else if (!isInProgress) {
      _bleService.reTareToZero();
    }

    final parsedInitialRacers = _parseParticipantsList(
      raceObj?['participants'] ?? data['participants'],
    );
    final bool isServerAdminSpectator =
        !isFirstStroke &&
        lane == 0 &&
        (data['adminAsSpectator'] == true ||
            raceObj?['adminAsSpectator'] == true ||
            data['hostParticipates'] == false ||
            raceObj?['hostParticipates'] == false);
    final bool isExplicitSpectator =
        data['spectator'] == true || isServerAdminSpectator;
    final initialRacers = isExplicitSpectator
        ? parsedInitialRacers
        : _ensureMyRacerPresent(
            parsedInitialRacers,
            myUserId: canonicalUserId,
            myAssignedLane: lane,
            isRacing: isInProgress,
            forceNonSpectator: true,
            forceZeroMetrics: isSwitchingOrRestarting && !isInProgress,
          );
    final maxDurSec = data['maxDurationSeconds'] is num ? (data['maxDurationSeconds'] as num).toInt() : 3300;
    _raceMaxDurationSeconds = maxDurSec > 0 ? maxDurSec : 3300;
    final rawStatusUpper = (raceObj?['internalStatus'] ??
            data['internalStatus'] ??
            raceObj?['status'] ??
            data['status'] ??
            '')
        .toString()
        .toUpperCase();
    final isCountdownStatus = !isFirstStroke && rawStatusUpper == 'COUNTDOWN';
    final startAtMs = (isFirstStroke && !isInProgress)
        ? null
        : _extractStartAtServerMs(
            data,
            fallbackCountdownSec: (!isInProgress && isCountdownStatus && cd > 0 && cd <= 15) ? cd : null,
          );
    final computedCd = (!isInProgress && !isFirstStroke && startAtMs != null)
        ? computeDeterministicCountdownSeconds(startAtMs, _socketService.getSyncedServerNowMs())
        : (isCountdownStatus ? cd : 0);
    final isActiveCountdown15s = !isInProgress &&
        !isFirstStroke &&
        (isCountdownStatus || (startAtMs != null && computedCd > 0 && computedCd <= 15));
    final syncedCd = isActiveCountdown15s ? computedCd.clamp(1, 15).toInt() : 0;

    state = state.copyWith(
      phase: isInProgress
          ? RacePhase.racing
          : (isActiveCountdown15s ? RacePhase.countdown15s : RacePhase.lobbyWaiting),
      raceId: raceId,
      myUserId: canonicalUserId,
      myAssignedLane: lane,
      countdownSeconds: syncedCd,
      startAtServerMs: startAtMs,
      clearStartAtServerMs: startAtMs == null,
      gameRemainingSeconds: _raceMaxDurationSeconds,
      localElapsedSeconds: isSwitchingOrRestarting ? 0 : state.localElapsedSeconds,
      targetDistance: target,
      isPrivateSalon: true,
      isSpectatorOnly: isExplicitSpectator,
      gameMode: mode,
      botStartMode: resolvedBotStartMode,
      scenery: resolvedScenery,
      waitingStatusMessage: waitMsg,
      isBleRowerReady: false,
      isFalseStartWarningActive: false,
      isFalseStartPenaltyLocked: false,
      isAbandoned: false,
      isRaceStoppedByOrganizer: false,
      wasHydratedAsEnded: false,
      isReadOnlyViewer: isSwitchingOrRestarting ? false : state.isReadOnlyViewer,
      clearActiveTelemetrySource: isSwitchingOrRestarting,
      clearCoachState: isSwitchingOrRestarting,
      finalLeaderboard: isSwitchingOrRestarting ? const [] : state.finalLeaderboard,
      podiumTop3: isSwitchingOrRestarting ? const [] : state.podiumTop3,
      pointsEarned: isSwitchingOrRestarting ? 0 : state.pointsEarned,
      myMetrics: isSwitchingOrRestarting
          ? const RowingMetrics()
          : state.myMetrics,
      privateRoomPin: pin,
      privateRoomCode: code,
      isWatchConnectedInRoom: data['isPinValidatedOnWatch'] == true,
      startMode: startMode,
      scheduledStartTime: sched,
      clearScheduledStartTime: sched == null || sched.isEmpty,
      maxParticipants: maxP,
      isOrganizer: isOrg,
      isStartingPrivateRace: false,
      overtakeThresholdM: overtakeM,
      racers: initialRacers,
      myRank: computeLiveRankAndGaps(initialRacers, canonicalUserId).myRank,
      totalRacers: initialRacers.length,
      distToLeader: computeLiveRankAndGaps(initialRacers, canonicalUserId).distToLeader,
      distToPrev: computeLiveRankAndGaps(initialRacers, canonicalUserId).distToPrev,
      distToNext: computeLiveRankAndGaps(initialRacers, canonicalUserId).distToNext,
    );

    _socketService.connect(userId: canonicalUserId);
    _socketService.joinRace(raceId);
    _hydrateRacersFromLeaderboard(raceId);
    _hydratePrivateRoomDetails(raceId);
    if (!isInProgress) {
      unawaited(_scheduleAutoPinPushIfNeeded());
    }
  }

  /// Hydrate les métadonnées complètes du salon privé (organisateur, capacité, horaire)
  Future<void> _hydratePrivateRoomDetails(String raceId) async {
    if (raceId.isEmpty || raceId == 'offline_solo') return;
    try {
      final res = await _apiClient.getPrivateRace(raceId);
      if (!mounted || state.raceId != raceId) return;
      if (res.statusCode == 200 && res.data is Map) {
        final d = Map<String, dynamic>.from(res.data as Map);
        final raceObj = d['race'] is Map ? Map<String, dynamic>.from(d['race'] as Map) : d;
        final hostUid = (raceObj['hostUserId'] ?? d['hostUserId'] ?? '').toString();
        final myUid = state.myUserId.isNotEmpty ? state.myUserId : ((await _storage.getUserId()) ?? '');
        final isOrg = state.isOrganizer ||
            d['isOrganizer'] == true ||
            d['isHost'] == true ||
            (hostUid.isNotEmpty && myUid.isNotEmpty && _isSameUserId(hostUid, myUid));
        final maxP = (raceObj['maxParticipants'] as num?)?.toInt() ??
            (d['maxParticipants'] as num?)?.toInt() ??
            state.maxParticipants;
        final startMode = (raceObj['startMode'] ?? d['startMode'] ?? state.startMode).toString();
        final sched = (raceObj['scheduledStartTime'] ?? d['scheduledStartTime'])?.toString() ??
            state.scheduledStartTime;
        final pin = (raceObj['pinCode'] ?? d['pinCode'] ?? '').toString();
        final code = (raceObj['code'] ?? d['code'] ?? '').toString();
        final cd = (d['countdownSeconds'] as num?)?.toInt() ??
            (d['secondsRemaining'] as num?)?.toInt() ??
            state.countdownSeconds;
        final rawStatus = (raceObj['status'] ?? d['internalStatus'] ?? d['status'] ?? '').toString().toUpperCase();
        var nextPhase = state.phase;
        var hydratedEnded = state.wasHydratedAsEnded;
        final isFirstStrokeRoom =
            state.gameMode == 'solo' ||
            state.gameMode == 'bot_duel' ||
            raceObj['isSolo'] == true ||
            raceObj['isBotDuel'] == true;
        if (rawStatus == 'COUNTDOWN' &&
            !isFirstStrokeRoom &&
            state.phase != RacePhase.racing &&
            state.phase != RacePhase.finished) {
          nextPhase = RacePhase.countdown15s;
          hydratedEnded = false;
        } else if ((rawStatus == 'RUNNING' || rawStatus == 'IN_PROGRESS') &&
            state.phase != RacePhase.finished) {
          nextPhase = RacePhase.racing;
          hydratedEnded = false;
        } else if ((rawStatus == 'COMPLETED' ||
                rawStatus == 'FINISHED' ||
                rawStatus == 'STOPPED') &&
            state.phase != RacePhase.racing &&
            state.phase != RacePhase.finished) {
          hydratedEnded = true;
        }

        final startAtMs = (isFirstStrokeRoom && nextPhase != RacePhase.racing)
            ? null
            : _extractStartAtServerMs(
                d,
                fallbackCountdownSec: (nextPhase == RacePhase.countdown15s && cd > 0 && cd <= 15) ? cd : null,
              );
        final syncedCd = (nextPhase == RacePhase.countdown15s && !isFirstStrokeRoom && startAtMs != null)
            ? computeDeterministicCountdownSeconds(startAtMs, _socketService.getSyncedServerNowMs())
            : ((nextPhase == RacePhase.countdown15s && !isFirstStrokeRoom && cd > 0 && cd <= 15) ? cd : 0);

        final isWatchNowConnected = state.isWatchConnectedInRoom ||
            d['isPinValidatedOnWatch'] == true ||
            raceObj['isPinValidatedOnWatch'] == true;

        final hydratedParticipants = _parseParticipantsList(
          raceObj['participants'] ?? d['participants'],
        );
        final baseRacers = hydratedParticipants.isNotEmpty
            ? _mergeWithExistingRacers(hydratedParticipants)
            : state.racers;

        final ensuredRacers = (!state.isSpectatorOnly && myUid.isNotEmpty)
            ? _ensureMyRacerPresent(
                baseRacers,
                myUserId: myUid,
                myAssignedLane: state.myAssignedLane,
                isRacing: nextPhase == RacePhase.racing,
              )
            : baseRacers;

        final shouldClearStartAt =
            (isFirstStrokeRoom && nextPhase != RacePhase.racing) ||
            (nextPhase == RacePhase.lobbyWaiting && startAtMs == null);

        state = state.copyWith(
          phase: nextPhase,
          myUserId: state.myUserId.isEmpty && myUid.isNotEmpty ? myUid : state.myUserId,
          wasHydratedAsEnded: hydratedEnded,
          countdownSeconds: syncedCd,
          startAtServerMs: shouldClearStartAt
              ? null
              : (startAtMs ?? state.startAtServerMs),
          clearStartAtServerMs: shouldClearStartAt,
          isOrganizer: isOrg,
          maxParticipants: maxP,
          startMode: startMode,
          scheduledStartTime: sched,
          privateRoomPin: pin.isNotEmpty ? pin : state.privateRoomPin,
          privateRoomCode: code.isNotEmpty ? code : state.privateRoomCode,
          isWatchConnectedInRoom: isWatchNowConnected,
          racers: ensuredRacers,
          totalRacers: ensuredRacers.length,
        );
        if (nextPhase == RacePhase.lobbyWaiting && !isWatchNowConnected) {
          unawaited(_scheduleAutoPinPushIfNeeded());
        }
      }
    } catch (_) {}
  }

  String _resolvePrivateRoomIdentifier() {
    if (state.privateRoomCode.trim().isNotEmpty) {
      return state.privateRoomCode.trim();
    }
    if (state.privateRoomPin.trim().isNotEmpty) {
      return state.privateRoomPin.trim();
    }
    return state.raceId.trim();
  }

  Future<void> _scheduleAutoPinPushIfNeeded() async {
    if (!mounted ||
        !state.isPrivateSalon ||
        state.isSpectatorOnly ||
        state.isRacing ||
        state.isFinished ||
        state.isWatchConnectedInRoom) {
      return;
    }
    final identifier = _resolvePrivateRoomIdentifier();
    if (identifier.isEmpty || identifier == 'offline_solo') return;
    if (_pushPinToWatch == null) return;
    final res = await _pushPinToWatch!(
      roomIdentifier: identifier,
      userId: state.myUserId.isNotEmpty ? state.myUserId : null,
      force: false,
    );
    if (!res.success) {
      debugPrint(
        '[RaceController] Auto Garmin PIN push failed '
        '(room=$identifier, code=${res.errorCode}, msg=${res.message})',
      );
    }
  }

  /// Appelé quand la montre Garmin vient d'être appairée (ou initialisée) pendant qu'un salon privé est ouvert.
  void onGarminWatchPaired() {
    unawaited(_scheduleAutoPinPushIfNeeded());
  }

  /// Force manuellement le renvoi du code PIN du salon actif vers la montre Garmin (contourne la déduplication).
  Future<GarminPinPushResult> forcePushPinToWatch() async {
    final identifier = _resolvePrivateRoomIdentifier();
    if (!state.isPrivateSalon || identifier.isEmpty || identifier == 'offline_solo') {
      return const GarminPinPushResult(
        success: false,
        errorCode: 'ROOM_IDENTIFIER_REQUIRED',
        message: 'Aucun salon privé actif.',
      );
    }
    if (_pushPinToWatch == null) {
      return const GarminPinPushResult(
        success: false,
        errorCode: 'UNAVAILABLE',
        message: 'Service Garmin indisponible.',
      );
    }
    return _pushPinToWatch!(
      roomIdentifier: identifier,
      userId: state.myUserId.isNotEmpty ? state.myUserId : null,
      force: true,
    );
  }

  /// Initialise une session d'entraînement hors-ligne 100% locale en attente du bouton Start
  void startSoloSession({int targetDistance = 0}) {
    _bleService.resumeVirtualRowerSimulation(resetEngine: true);
    _bleService.reTareToZero();
    _sessionChronometerSec = 0;
    _offlinePausedDistanceOffset = 0;
    _offlinePausedStrokesOffset = 0;
    _lastSentDistance = -1;
    _lastServerExactDistM = 0.0;
    _lastSentStrokeCount = -1;
    state = state.copyWith(
      phase: RacePhase.solo,
      raceId: 'offline_solo',
      title: _tr('race_status_offline_title'),
      targetDistance: targetDistance,
      localElapsedSeconds: 0,
      myAssignedLane: 1,
      gameMode: 'solo',
      isPrivateSalon: false,
      scenery: Regatta3DScenery.nature,
      isBleRowerReady: true,
      isFalseStartWarningActive: false,
      isFalseStartPenaltyLocked: false,
      isAbandoned: false,
      myRank: 1,
      totalRacers: 1,
      offlineStatus: OfflineSessionStatus.ready,
      offlineCountdown: 3,
      offlineStartedAt: null,
      myMetrics: const RowingMetrics(),
    );
  }

  /// Lance le compte à rebours 3 -> 2 -> 1 avant de démarrer l'activité hors-ligne
  void startOfflineCountdown() {
    if (state.phase != RacePhase.solo) return;
    _bleService.reTareToZero();
    _sessionChronometerSec = 0;
    _offlinePausedDistanceOffset = 0;
    _offlinePausedStrokesOffset = 0;
    HapticFeedback.mediumImpact();
    state = state.copyWith(
      offlineStatus: OfflineSessionStatus.countdown,
      offlineCountdown: 3,
      localElapsedSeconds: 0,
      myMetrics: const RowingMetrics(),
    );
  }

  /// Met en pause la séance hors-ligne en figeant chrono, distance et coups
  void pauseOfflineSession() {
    if (state.phase != RacePhase.solo ||
        state.offlineStatus != OfflineSessionStatus.running) {
      return;
    }
    _offlinePausedDistanceOffset = state.myMetrics.totalDistance;
    _offlinePausedStrokesOffset = state.myMetrics.strokeCount;
    _bleService.pauseVirtualRowerSimulation();
    HapticFeedback.lightImpact();
    state = state.copyWith(
      offlineStatus: OfflineSessionStatus.paused,
      myMetrics: state.myMetrics.copyWith(
        instantPower: 0,
        instantPace: 0,
        strokeRate: 0.0,
        instantForce: 0.0,
        isMoving: false,
      ),
    );
  }

  /// Reprend la séance hors-ligne après une pause
  void resumeOfflineSession() {
    if (state.phase != RacePhase.solo ||
        state.offlineStatus != OfflineSessionStatus.paused) {
      return;
    }
    _bleService.resumeVirtualRowerSimulation();
    _bleService.reTareToZero();
    HapticFeedback.mediumImpact();
    state = state.copyWith(
      offlineStatus: OfflineSessionStatus.running,
    );
  }

  /// Remet à zéro les compteurs locaux en mode hors-ligne et revient à l'écran Start
  void resetOfflineSession() {
    _bleService.resumeVirtualRowerSimulation(resetEngine: true);
    _bleService.reTareToZero();
    _sessionChronometerSec = 0;
    _offlinePausedDistanceOffset = 0;
    _offlinePausedStrokesOffset = 0;
    state = state.copyWith(
      localElapsedSeconds: 0,
      offlineStatus: OfflineSessionStatus.ready,
      offlineCountdown: 3,
      offlineStartedAt: null,
      myMetrics: const RowingMetrics(),
    );
  }

  /// Construit l'entrée d'historique si la séance hors-ligne a une durée ou distance > 0
  OfflineActivity? buildCurrentOfflineActivity({
    List<StrokePowerSample> chartSamples = const [],
  }) {
    if (state.phase != RacePhase.solo) return null;
    final dur = _sessionChronometerSec;
    final dist = state.myMetrics.totalDistance;
    if (dur <= 0 && dist <= 0) return null;
    return OfflineActivity(
      id: 'off_${DateTime.now().millisecondsSinceEpoch}',
      startedAt: state.offlineStartedAt ?? DateTime.now(),
      durationSeconds: dur,
      distanceMeters: dist,
      avgPowerWatts: state.myMetrics.avgPower,
      strokeCount: state.myMetrics.strokeCount,
      chartSamples: chartSamples,
    );
  }

  // ==========================================
  // MACHINE À ÉTATS BLE & ANTI-TRICHE
  // ==========================================

  /// Rejoint automatiquement un salon privé par code/ID (Cas 2 Hot Start)
  Future<bool> joinPrivateRoomByCode(String codeOrId) async {
    final clean = codeOrId.trim();
    if (clean.isEmpty) return false;
    try {
      final deviceId = await _storage.getOrCreateDeviceId();
      final deviceToken = await _storage.getDeviceToken();
      final userId = (await _storage.getUserId()) ?? 'guest_${deviceId.substring(0, 8)}';

      final bleReady = _bleService.isHardwareReady(allowTestMode: true);
      final res = await _apiClient.joinRoom(
        code: clean,
        userId: userId,
        userName: _userDisplayName,
        deviceToken: bleReady ? deviceToken : null,
        openOnly: !bleReady,
      );
      if (res.statusCode == 200 && res.data is Map) {
        final payload = Map<String, dynamic>.from(res.data as Map);
        payload.putIfAbsent('userId', () => userId);
        setupFromPrivateRoom(payload);
        return true;
      }
    } catch (_) {
      try {
        final fallback = await _apiClient.getPrivateRace(clean);
        if (fallback.statusCode == 200 && fallback.data is Map) {
          final payload = Map<String, dynamic>.from(fallback.data as Map);
          final uid = await _storage.getUserId();
          if (uid != null && uid.isNotEmpty) {
            payload.putIfAbsent('userId', () => uid);
          }
          setupFromPrivateRoom(payload);
          return true;
        }
      } catch (_) {}
    }
    return false;
  }

  void startSession({
    required RaceEntryMode mode,
    String? roomId,
    double targetDistance = 2000.0,
  }) {
    switch (mode) {
      case RaceEntryMode.hotStartLobby:
        // Reste en RacePhase.idle pour afficher le bassin 3D + l'overlay Hot Start
        break;
      case RaceEntryMode.offlineSolo:
        startSoloSession(targetDistance: 0);
        break;
      case RaceEntryMode.privateRoom:
        if (state.raceId.isEmpty && roomId != null && roomId.isNotEmpty) {
          joinPrivateRoomByCode(roomId);
        }
        break;
      case RaceEntryMode.publicRace:
        if (state.raceId.isEmpty || state.phase == RacePhase.idle) {
          joinPublicRace();
        }
        break;
    }
  }

  void forfeitRace() {
    abandonRace();
  }

  void _resetPerRaceTransientState({bool leavePreviousSocketRoom = false}) {
    final prevRaceId = state.raceId;
    if (leavePreviousSocketRoom &&
        prevRaceId.isNotEmpty &&
        prevRaceId != 'offline_solo') {
      _socketService.leaveRace(prevRaceId);
    }
    _sessionChronometerSec = 0;
    _lobbyHydrateTick = 0;
    _offlinePausedDistanceOffset = 0;
    _offlinePausedStrokesOffset = 0;
    _lastSentDistance = -1;
    _lastServerExactDistM = 0.0;
    _lastSentStrokeCount = -1;
    _lastSentPower = 0;
    _lastSentBoostMs = 0;
    _lastSentClientId = null;
    _telemetrySeq = 0;
    _isSendingBoost = false;
    _isHydratingLeaderboard = false;
    _lastLeaderboardUpdateMs = 0;
    _lastLeaderboardSeq = 0;
    _lastLeaderboardServerTsMs = 0;
    _lastGarminMetricMs = 0;
    _lastGarminNonZeroMs = 0;
    _garminStrokeAccumulator = 0.0;
    _garminSyntheticStrokeCount = 0;
    _lastZeroDistDiagMs = 0;
    _clearGarminPinPushCache?.call();
    _bleService.resumeVirtualRowerSimulation(resetEngine: true);
    _bleService.reTareToZero();
  }

  void reset() {
    _resetPerRaceTransientState(leavePreviousSocketRoom: true);
    state = const RaceSessionState(myMetrics: RowingMetrics());
  }

  void _onBleMetricsReceived(RowingMetrics metrics) {
    if (!mounted) return;
    if (state.phase == RacePhase.finished ||
        state.phase == RacePhase.abandoned) {
      return;
    }
    if (state.isReadOnlyViewer &&
        state.activeTelemetrySource == 'garmin' &&
        _bleService.currentStatus != BleConnectionStatus.connected) {
      return;
    }
    final isRowingAwake = metrics.instantPower > 0 ||
        metrics.strokeRate > 0.0 ||
        (metrics.instantPace > 0 && metrics.instantPace < 600) ||
        metrics.isMoving;
    final hasStrokeActivity =
        isRowingAwake || metrics.totalDistance > 0 || metrics.strokeCount > 0;

    if (state.phase == RacePhase.solo) {
      if (state.offlineStatus == OfflineSessionStatus.ready) {
        if (hasStrokeActivity) {
          _sessionChronometerSec = 0;
          _offlinePausedDistanceOffset = 0;
          _offlinePausedStrokesOffset = 0;
          HapticFeedback.vibrate();
          state = state.copyWith(
            offlineStatus: OfflineSessionStatus.running,
            offlineCountdown: 0,
            offlineStartedAt: DateTime.now(),
            localElapsedSeconds: 0,
            myMetrics: metrics,
          );
        }
        return;
      }
      if (state.offlineStatus == OfflineSessionStatus.countdown) {
        if (metrics.totalDistance > 0 || metrics.strokeCount > 0) {
          _bleService.reTareToZero();
        }
        return;
      }
      if (state.offlineStatus == OfflineSessionStatus.paused) {
        return;
      }
      final adjusted = metrics.copyWith(
        totalDistance: _offlinePausedDistanceOffset + metrics.totalDistance,
        strokeCount: _offlinePausedStrokesOffset + metrics.strokeCount,
      );
      state = state.copyWith(myMetrics: adjusted);
      return;
    }

    state = state.copyWith(myMetrics: metrics);
    if (state.isSpectatorOnly) return;

    // 0. En ligne (public, privé, duel bot), aucun départ local optimiste avant le signal RUNNING du serveur.
    // On marque simplement le rameur READY côté serveur et on affiche l'alerte anti-faux départ.

    // 1. Passage automatique CONNECTED -> READY au premier coup de rame (public ou privé)
    if (hasStrokeActivity && !state.isBleRowerReady && state.raceId.isNotEmpty) {
      state = state.copyWith(
        isBleRowerReady: true,
        waitingStatusMessage: _tr('race_status_rower_ready'),
      );
      if (state.isPrivateSalon) {
        _notifyServerRowerReady(true);
      }
    }

    // 1b. En salle d'attente (WAITING / LOBBY) ou pendant le décompte (COUNTDOWN) :
    // - En mode départ « 1er coup de rame » (solo / duel bot), le premier coup de rame
    //   n'est PAS un faux départ : on envoie immédiatement la télémétrie (/boost) pour
    //   déclencher le départ serveur (chrono + bot), même si seule une métrique partielle
    //   (distance, coups, watts, allure ou cadence) est présente.
    // - Sinon, aucune avancée locale ni départ local : alerte anti-faux départ + re-tare à 0 m.
    if (state.phase == RacePhase.lobbyWaiting && state.isFirstStrokeMode) {
      if (state.isFalseStartWarningActive) {
        state = state.copyWith(isFalseStartWarningActive: false);
      }
      if (hasStrokeActivity) {
        _checkDistanceProgressAndSync(metrics, forceFirstStroke: true);
      }
      return;
    }

    if (state.phase == RacePhase.lobbyWaiting ||
        (state.phase == RacePhase.countdown15s && state.countdownSeconds > 0 && state.countdownSeconds <= 15)) {
      if (isRowingAwake) {
        if (!state.isFalseStartWarningActive) {
          state = state.copyWith(isFalseStartWarningActive: true);
        }
        HapticFeedback.heavyImpact();
      } else {
        if (state.isFalseStartWarningActive) {
          state = state.copyWith(isFalseStartWarningActive: false);
        }
      }
      if (metrics.totalDistance > 0 || metrics.strokeCount > 0) {
        _bleService.reTareToZero(); // Force la distance à rester à 0 m sans boucle infinie
      }
      return;
    }

    // 3. Anti-Triche au signal de départ (T = 0s)
    if (state.isFalseStartPenaltyLocked) {
      // Bloqué tant que le rameur n'est pas revenu à 0 W et 0 SPM
      final isCompletelyStopped = metrics.instantPower == 0 && metrics.strokeRate == 0.0;
      if (isCompletelyStopped) {
        state = state.copyWith(isFalseStartPenaltyLocked: false);
        if (metrics.totalDistance > 0 || metrics.strokeCount > 0) {
          _bleService.reTareToZero();
        }
        HapticFeedback.vibrate();
      } else {
        if (metrics.totalDistance > 0 || metrics.strokeCount > 0) {
          _bleService.reTareToZero(); // Bloque l'avancement de distance à 0 m
        }
        HapticFeedback.heavyImpact();
        return;
      }
    }

    // 4. Session de course active en ligne : mise à jour visuelle immédiate du kayak local
    //    et émission de télémétrie coup par coup vers /boost.
    //    En mode hors-ligne (RacePhase.solo), zéro appel réseau.
    if (state.phase == RacePhase.racing) {
      if (!state.isReadOnlyViewer) {
        _updateMyLocalRacerMetrics(metrics);
      } else {
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        if (metrics.totalDistance > 5 && nowMs - _lastZeroDistDiagMs >= 3000) {
          _lastZeroDistDiagMs = nowMs;
          debugPrint(
            '[RaceController][SYNC-DIAG] localBlockedByReadOnly race=${state.raceId} '
            'phase=${state.phase.name} hudDist=${metrics.totalDistance} '
            'src=${state.activeTelemetrySource} virtual=${_bleService.isVirtualRower}',
          );
        }
      }
      _checkDistanceProgressAndSync(metrics);
    }
  }

  /// Notifie le serveur du passage à READY (POST /api/rooms/:roomId/status)
  Future<void> _notifyServerRowerReady(bool ready) async {
    try {
      final userId = (await _storage.getUserId()) ?? _userDisplayName;
      final devToken = await _storage.getDeviceToken();
      await _apiClient.updateRoomReadyStatus(
        roomId: state.raceId,
        ready: ready,
        userId: userId,
        deviceToken: devToken,
      );
    } catch (_) {}
  }

  /// Tick 1 Hz pour le mode solo hors-ligne, l'hydratation lobby et le fallback si startAtServerMs est absent
  void _onOneSecondTick() {
    if (!mounted) return;
    if (state.phase == RacePhase.lobbyWaiting || state.phase == RacePhase.countdown15s) {
      if (state.startAtServerMs != null) {
        // Le compte à rebours déterministe est piloté par _onHighFreqTick() (50 ms)
        if (state.phase == RacePhase.lobbyWaiting && state.raceId.isNotEmpty) {
          _lobbyHydrateTick++;
          if (_lobbyHydrateTick % 5 == 0) {
            _hydrateRacersFromLeaderboard(state.raceId);
          }
        }
        return;
      }
      if (state.countdownSeconds > 0) {
        final newCd = state.countdownSeconds - 1;
        if (newCd <= 15 && state.phase != RacePhase.countdown15s) {
          HapticFeedback.lightImpact();
          state = state.copyWith(
            phase: RacePhase.countdown15s,
            countdownSeconds: newCd,
          );
        } else if (newCd == 0) {
          // Signal de départ T=0 !
          final m = _bleService.currentMetrics;
          final isStillMoving = m.instantPower > 0 || m.strokeRate > 0.0 || m.isMoving;

          if (isStillMoving) {
            // Faux départ détecté : la course part, mais le joueur est pénalisé à 0m
            state = state.copyWith(
              phase: RacePhase.racing,
              countdownSeconds: 0,
              isFalseStartPenaltyLocked: true,
              isFalseStartWarningActive: false,
            );
            _bleService.reTareToZero();
            HapticFeedback.heavyImpact();
          } else {
            // Départ arrêté parfait !
            state = state.copyWith(
              phase: RacePhase.racing,
              countdownSeconds: 0,
              isFalseStartPenaltyLocked: false,
              isFalseStartWarningActive: false,
            );
            _bleService.reTareToZero();
            HapticFeedback.heavyImpact();
            HapticFeedback.vibrate();
          }
          _sessionChronometerSec = 0;
        } else {
          if (state.phase == RacePhase.countdown15s && newCd >= 1 && newCd <= 3) {
            HapticFeedback.lightImpact();
          }
          state = state.copyWith(countdownSeconds: newCd);
          if (state.phase == RacePhase.lobbyWaiting && newCd % 5 == 0 && state.raceId.isNotEmpty) {
            _hydrateRacersFromLeaderboard(state.raceId);
          }
        }
      } else if (state.phase == RacePhase.lobbyWaiting &&
          state.isPrivateSalon &&
          state.raceId.isNotEmpty) {
        _lobbyHydrateTick++;
        if (_lobbyHydrateTick % 5 == 0) {
          _hydrateRacersFromLeaderboard(state.raceId);
        }
      }
    } else if (state.phase == RacePhase.solo) {
      if (state.offlineStatus == OfflineSessionStatus.countdown) {
        final nextCd = state.offlineCountdown - 1;
        if (nextCd <= 0) {
          _bleService.reTareToZero();
          _sessionChronometerSec = 0;
          _offlinePausedDistanceOffset = 0;
          _offlinePausedStrokesOffset = 0;
          HapticFeedback.vibrate();
          state = state.copyWith(
            offlineStatus: OfflineSessionStatus.running,
            offlineCountdown: 0,
            offlineStartedAt: DateTime.now(),
            localElapsedSeconds: 0,
            myMetrics: const RowingMetrics(),
          );
        } else {
          HapticFeedback.selectionClick();
          state = state.copyWith(offlineCountdown: nextCd);
        }
      } else if (state.offlineStatus == OfflineSessionStatus.running) {
        _sessionChronometerSec++;
        state = state.copyWith(localElapsedSeconds: _sessionChronometerSec);
      }
    } else if (state.phase == RacePhase.racing) {
      if (state.startAtServerMs == null) {
        _sessionChronometerSec++;
        final nextRemaining = state.gameRemainingSeconds > 0
            ? state.gameRemainingSeconds - 1
            : state.gameRemainingSeconds;
        state = state.copyWith(
          localElapsedSeconds: _sessionChronometerSec,
          gameRemainingSeconds: nextRemaining,
        );
      }

      // Si l'ergomètre local a déjà atteint targetDistance mais que le serveur n'a pas encore confirmé isFinished,
      // continuer à pousser la télémétrie à 1 Hz même si le rameur cesse d'émettre des notifications BLE.
      if (!state.isSpectatorOnly &&
          !state.isReadOnlyViewer &&
          state.raceId.isNotEmpty &&
          state.raceId != 'offline_solo' &&
          state.targetDistance > 0 &&
          state.myMetrics.totalDistance >= state.targetDistance) {
        unawaited(_checkDistanceProgressAndSync(state.myMetrics));
      }

      // Fallback HTTP automatique si la socket n'a pas envoyé de leaderboard depuis > 2.5s
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      if (state.raceId.isNotEmpty &&
          state.raceId != 'offline_solo' &&
          nowMs - _lastLeaderboardUpdateMs > 2500) {
        _hydrateRacersFromLeaderboard(state.raceId);
      }
    }
  }

  /// Synchronisation coup par coup vers /boost
  Future<void> _checkDistanceProgressAndSync(
    RowingMetrics m, {
    bool forceFirstStroke = false,
  }) async {
    final dist = m.totalDistance;
    final strokes = m.strokeCount;
    final bool localReachedTarget =
        state.targetDistance > 0 && dist >= state.targetDistance && state.phase == RacePhase.racing;

    // En mode hors-ligne pur (sans salon serveur), fin locale immédiate
    if (localReachedTarget && state.raceId.isEmpty) {
      _finishRace(m);
      return;
    }

    if (state.isSpectatorOnly || state.isReadOnlyViewer) return;
    if (state.raceId.isEmpty ||
        state.phase == RacePhase.idle ||
        state.phase == RacePhase.finished ||
        state.phase == RacePhase.abandoned) {
      return;
    }
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final hasProgressed = dist != _lastSentDistance || strokes != _lastSentStrokeCount;
    final isActivelyRowing = m.instantPower > 0 ||
        m.strokeRate > 0.0 ||
        (m.instantPace > 0 && m.instantPace < 600) ||
        m.isMoving;
    final stoppedTransition = !isActivelyRowing && _lastSentPower > 0;
    final elapsedSinceLastSendMs = nowMs - _lastSentBoostMs;
    final heartbeatDue = (isActivelyRowing || localReachedTarget) && (elapsedSinceLastSendMs >= 900);
    // Cadencement doux (500 ms min hors premier coup, transition d'arrêt et franchissement de la ligne)
    final canSendProgressed = hasProgressed && (elapsedSinceLastSendMs >= 500 || _lastSentBoostMs == 0);
    final firstFinishCrossing = localReachedTarget && _lastSentDistance < state.targetDistance;
    final forceFinishSync = localReachedTarget && (firstFinishCrossing || elapsedSinceLastSendMs >= 200);
    if ((!canSendProgressed && !heartbeatDue && !forceFirstStroke && !forceFinishSync && !stoppedTransition) ||
        _isSendingBoost) {
      return;
    }

    if (dist == 0 && (m.instantPower > 0 || m.strokeRate > 0.0 || strokes > 0)) {
      if (nowMs - _lastZeroDistDiagMs >= 3000) {
        _lastZeroDistDiagMs = nowMs;
        debugPrint(
          '[RaceController][ZERO-DIST-DIAG] race=${state.raceId} '
          'user=${state.myUserId} dist=$dist strokes=$strokes '
          'watts=${m.instantPower} spm=${m.strokeRate} '
          'falseStartLock=${state.isFalseStartPenaltyLocked} '
          'readOnly=${state.isReadOnlyViewer} '
          'smartRow=${_bleService.isSmartRowDirect} '
          'src=${state.activeTelemetrySource}',
        );
      }
    }

    final requestRaceId = state.raceId;
    _lastSentDistance = dist;
    _lastSentStrokeCount = strokes;
    _lastSentPower = m.instantPower;
    _lastSentBoostMs = nowMs;
    _telemetrySeq += 1;
    final outgoingSeq = _telemetrySeq;
    _isSendingBoost = true;

    try {
      final userId = state.myUserId.isNotEmpty
          ? state.myUserId
          : ((await _storage.getUserId()) ?? _userDisplayName);
      final devToken = await _storage.getDeviceToken();
      final deviceId = await _storage.getOrCreateDeviceId();
      _cachedDeviceId = deviceId;
      final effectiveClientId = _socketService.socketId ?? deviceId;
      _lastSentClientId = effectiveClientId;

      final syncedNowMs = _socketService.getSyncedServerNowMs();
      final elapsedTimeMs = state.startAtServerMs != null
          ? (syncedNowMs - state.startAtServerMs!).clamp(0, 86400000)
          : (_sessionChronometerSec * 1000);

      final payload = {
        'raceId': state.raceId,
        'userId': userId,
        'userName': _userDisplayName,
        'raceMode': state.gameMode == 'solo' ? 'solo' : 'race',
        'status': localReachedTarget ? 'completed' : 'in_progress',
        if (localReachedTarget) 'finished': true,
        'targetDistance': state.targetDistance,
        'seq': outgoingSeq,
        'timestamp': DateTime.now().millisecondsSinceEpoch,
        'elapsedTime': _sessionChronometerSec,
        'elapsedTimeMs': elapsedTimeMs,
        'currentDistance': dist,
        'instantPower': m.instantPower,
        'instantPace': m.instantPace,
        'strokeRate': m.strokeRate,
        'spm': m.strokeRate,
        'deviceToken': devToken,
        'deviceId': deviceId,
        'source': _bleService.isVirtualRower ? 'simulator' : 'ftms',
        'clientId': effectiveClientId,
        'deviceName': _bleService.deviceName ?? 'Rameur BLE',
        'rowerModel': _bleService.isVirtualRower
            ? 'Virtual Rower (TEST)'
            : (_bleService.deviceName ?? 'Rameur BLE'),
        'watchModel': 'RowerRace Mobile',
        if (_bleService.isVirtualRower) 'isSimulated': true,
        'metrics': {
          'distanceM': dist,
          'splitSec': m.instantPace,
          'powerWatts': m.instantPower,
          'strokeRate': m.strokeRate,
          'spm': m.strokeRate,
          'heartRate': m.heartRate,
        },
      };

      final res = await _apiClient.sendBoostTelemetry(payload);
      if (!mounted || state.raceId != requestRaceId) return;
      if (res.statusCode == 200 && res.data is Map) {
        final d = Map<String, dynamic>.from(res.data as Map);
        if (d['accepted'] == false) {
          debugPrint(
            '[RaceController][TELEMETRY-DIAG] rejected race=${state.raceId} '
            'user=$userId seq=$outgoingSeq dist=$dist '
            'readOnly=${d['isReadOnlyViewer']} stale=${d['stalePacket']} '
            'activeSrc=${d['activeTelemetrySource']}',
          );
        }
        _updateLiveRankFromBoost(d);
      }
    } catch (e) {
      debugPrint(
        '[RaceController][TELEMETRY-DIAG] error race=${state.raceId} '
        'user=${state.myUserId} seq=$outgoingSeq dist=$dist err=$e',
      );
    } finally {
      _isSendingBoost = false;
      // Si la ligne d'arrivée a été franchie localement pendant que la requête précédente était en vol
      // (ou que le serveur n'a pas encore confirmé isFinished), pousser rapidement le paquet suivant
      // sans attendre le tick 1 Hz.
      if (mounted &&
          state.raceId == requestRaceId &&
          state.phase == RacePhase.racing &&
          !state.isReadOnlyViewer &&
          state.targetDistance > 0 &&
          state.myMetrics.totalDistance >= state.targetDistance) {
        if (_lastSentDistance < state.targetDistance) {
          unawaited(_checkDistanceProgressAndSync(state.myMetrics));
        } else if (_lastServerExactDistM < state.targetDistance) {
          Future<void>.delayed(const Duration(milliseconds: 220), () {
            if (mounted &&
                state.raceId == requestRaceId &&
                state.phase == RacePhase.racing &&
                !state.isReadOnlyViewer &&
                state.targetDistance > 0 &&
                state.myMetrics.totalDistance >= state.targetDistance) {
              unawaited(_checkDistanceProgressAndSync(state.myMetrics));
            }
          });
        }
      }
    }
  }

  void _updateLiveRankFromBoost(Map<String, dynamic> data) {
    final serverCanonicalUid = data['userId']?.toString().trim() ?? '';
    final effectiveMyUid = (serverCanonicalUid.isNotEmpty &&
            !_isSameUserId(serverCanonicalUid, state.myUserId))
        ? serverCanonicalUid
        : state.myUserId;
    List<LiveRacerMetric> baseRacers = state.racers;
    if (effectiveMyUid.isNotEmpty &&
        !_isSameUserId(effectiveMyUid, state.myUserId) &&
        baseRacers.isNotEmpty) {
      final hasCanonical = baseRacers.any((r) => _isSameUserId(r.userId, effectiveMyUid));
      if (hasCanonical) {
        baseRacers = baseRacers
            .where((r) => !_isSameUserId(r.userId, state.myUserId))
            .toList();
      } else {
        baseRacers = baseRacers.map((r) {
          if (_isSameUserId(r.userId, state.myUserId)) {
            return r.copyWith(userId: effectiveMyUid);
          }
          return r;
        }).toList();
      }
    }

    if (data['isReadOnlyViewer'] == true) {
      state = state.copyWith(
        myUserId: effectiveMyUid.isNotEmpty ? effectiveMyUid : state.myUserId,
        racers: baseRacers,
        isReadOnlyViewer: true,
        activeTelemetrySource: data['activeTelemetrySource']?.toString() ?? 'garmin',
      );
      return;
    }
    final normDist = data['normDistM'] is num ? (data['normDistM'] as num).toInt() : 0;
    final exactDistVal = data['exactDistM'] is num
        ? (data['exactDistM'] as num).toDouble()
        : normDist.toDouble();
    if (exactDistVal > _lastServerExactDistM) {
      _lastServerExactDistM = exactDistVal;
    }
    if (normDist > 0) {
      if (normDist > _lastSentDistance) {
        _lastSentDistance = normDist;
      }
      _bleService.alignDistance(normDist);
    }

    // Synchroniser immédiatement state.racers avec la distance autoritaire renvoyée par /boost
    // afin que le kayak 3D/2D progresse même si le flux WebSocket est retardé ou filtré.
    List<LiveRacerMetric>? syncedRacersFromBoost =
        identical(baseRacers, state.racers) ? null : baseRacers;
    if (data['isFinished'] != true &&
        state.phase == RacePhase.racing &&
        effectiveMyUid.isNotEmpty &&
        baseRacers.isNotEmpty &&
        (normDist > 0 || state.myMetrics.instantPower > 0 || state.myMetrics.strokeRate > 0)) {
      final myIdx = _findLocalPlayerIndex(baseRacers, myUserId: effectiveMyUid);
      if (myIdx >= 0) {
        final cur = baseRacers[myIdx];
        final targetDistD = state.targetDistance > 0 ? state.targetDistance.toDouble() : 2000.0;
        final maxPreFinish = targetDistD > 1.0 ? targetDistD - 0.05 : targetDistD;
        final nextExact = exactDistVal > 0
            ? exactDistVal.clamp(0.0, maxPreFinish).toDouble()
            : cur.exactDist;
        final wattsVal = state.myMetrics.instantPower;
        final spmVal = state.myMetrics.strokeRate;
        final paceVal = state.myMetrics.instantPace;
        final double speedMs;
        if (wattsVal > 0) {
          speedMs = math.min(8.33, math.pow(math.min(1200, wattsVal) / 2.80, 1.0 / 3.0).toDouble());
        } else if (spmVal > 0 && paceVal >= 60 && paceVal <= 360) {
          speedMs = math.min(8.33, 500.0 / paceVal);
        } else {
          speedMs = 0.0;
        }
        syncedRacersFromBoost = List<LiveRacerMetric>.from(baseRacers);
        syncedRacersFromBoost[myIdx] = cur.copyWith(
          dist: nextExact.round(),
          exactDist: nextExact,
          speedMs: speedMs,
          watts: wattsVal,
          split: paceVal > 0 ? paceVal : (wattsVal == 0 && spmVal == 0 ? 0 : cur.split),
          spm: spmVal,
          status: cur.isFinished ? 'finished' : 'in_progress',
          clearInactivity: wattsVal > 0 || spmVal > 0,
        );
      }
    }

    // Fin de course autoritaire confirmée par le serveur dans la réponse /boost :
    // déclencher immédiatement l'état fini local synchronisé avec tous les concurrents.
    if (data['isFinished'] == true &&
        state.phase == RacePhase.racing &&
        !state.isAbandoned) {
      final serverElapsed = data['elapsedTime'] is num && (data['elapsedTime'] as num) > 0
          ? (data['elapsedTime'] as num).toInt()
          : (_sessionChronometerSec > 0 ? _sessionChronometerSec : state.elapsedTimeSeconds);
      final targetDist = state.targetDistance > 0
          ? state.targetDistance
          : (normDist > 0 ? normDist : state.myMetrics.totalDistance);
      final top3 = data['top3'] is List
          ? (data['top3'] as List)
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList()
          : state.podiumTop3;
      final rawPts = data['pointsEarned'];
      final pts = (rawPts is num && rawPts.isFinite && rawPts > 0)
          ? rawPts.toInt()
          : state.pointsEarned;
      final rawRank = data['finalRank'] ?? data['rk'];
      final finalRank = (rawRank is num && rawRank.isFinite && rawRank > 0)
          ? rawRank.toInt()
          : state.myRank;
      final computedAvgPace = computeEffectiveAvgPaceSeconds(
        elapsedSeconds: serverElapsed,
        distanceMeters: targetDist,
        fallbackAvgPace: state.myMetrics.avgPace,
      );
      final localIdx = _findLocalPlayerIndex(baseRacers, myUserId: effectiveMyUid);
      final updatedRacers = List<LiveRacerMetric>.from(baseRacers);
      if (localIdx >= 0) {
        final r = updatedRacers[localIdx];
        updatedRacers[localIdx] = r.copyWith(
          dist: targetDist,
          exactDist: targetDist.toDouble(),
          speedMs: 0.0,
          status: 'finished',
          elapsedTime: serverElapsed > 0 ? serverElapsed : r.elapsedTime,
          clearInactivity: true,
        );
      }
      final rankData = updatedRacers.isNotEmpty
          ? computeLiveRankAndGaps(updatedRacers, effectiveMyUid)
          : null;

      _bleService.pauseVirtualRowerSimulation();
      state = state.copyWith(
        phase: RacePhase.finished,
        myUserId: effectiveMyUid.isNotEmpty ? effectiveMyUid : state.myUserId,
        isAbandoned: false,
        localElapsedSeconds: serverElapsed > 0 ? serverElapsed : state.localElapsedSeconds,
        myRank: finalRank > 0 ? finalRank : (rankData?.myRank ?? state.myRank),
        totalRacers: rankData?.totalRacers ?? state.totalRacers,
        racers: updatedRacers,
        podiumTop3: top3,
        pointsEarned: pts,
        myMetrics: state.myMetrics.copyWith(
          totalDistance: targetDist,
          elapsedTime: serverElapsed,
          avgPace: computedAvgPace,
          isMoving: false,
        ),
      );
      try {
        HapticFeedback.vibrate();
      } catch (_) {}
      fetchFullLeaderboard();
      return;
    }

    final effectiveRacers = syncedRacersFromBoost ?? baseRacers;
    final hasRacers = effectiveRacers.isNotEmpty &&
        effectiveMyUid.isNotEmpty &&
        _findLocalPlayerIndex(effectiveRacers, myUserId: effectiveMyUid) >= 0;
    if (hasRacers) {
      final rankData = computeLiveRankAndGaps(effectiveRacers, effectiveMyUid);
      state = state.copyWith(
        myUserId: effectiveMyUid.isNotEmpty ? effectiveMyUid : state.myUserId,
        racers: syncedRacersFromBoost,
        myRank: rankData.myRank,
        totalRacers: rankData.totalRacers,
        distToLeader: rankData.distToLeader,
        distToPrev: rankData.distToPrev,
        distToNext: rankData.distToNext,
      );
      return;
    }

    final rk = data['rk'] is num
        ? (data['rk'] as num).toInt()
        : (data['rank'] is num ? (data['rank'] as num).toInt() : state.myRank);
    final tot = data['tot'] is num
        ? (data['tot'] as num).toInt()
        : (data['totalRacers'] is num ? (data['totalRacers'] as num).toInt() : state.totalRacers);
    final dLead = data['distToLeader'] is num
        ? (data['distToLeader'] as num).toInt()
        : (data['gapM'] is num ? (data['gapM'] as num).abs().toInt() : state.distToLeader);

    state = state.copyWith(
      myUserId: effectiveMyUid.isNotEmpty ? effectiveMyUid : state.myUserId,
      myRank: rk,
      totalRacers: tot,
      distToLeader: dLead,
      distToPrev: data['distToPrev'] is num ? (data['distToPrev'] as num).toInt() : state.distToPrev,
      distToNext: data['distToNext'] is num ? (data['distToNext'] as num).toInt() : state.distToNext,
    );
  }

  /// Finalise la course et envoie le paquet final
  Future<void> _finishRace(RowingMetrics m) async {
    if (!mounted) return;
    _bleService.pauseVirtualRowerSimulation();
    final targetDist = state.targetDistance > 0 ? state.targetDistance : m.totalDistance;
    final finalElapsed = _sessionChronometerSec > 0
        ? _sessionChronometerSec
        : (state.localElapsedSeconds > 0
            ? state.localElapsedSeconds
            : (m.elapsedTime > 0 ? m.elapsedTime : state.elapsedTimeSeconds));
    final computedAvgPace = computeEffectiveAvgPaceSeconds(
      elapsedSeconds: finalElapsed,
      distanceMeters: targetDist,
      fallbackAvgPace: m.avgPace > 0 ? m.avgPace : state.myMetrics.avgPace,
    );
    final updatedRacers = state.racers.map((r) {
      if (_isSameUserId(r.userId, state.myUserId)) {
        return r.copyWith(
          dist: targetDist,
          exactDist: targetDist.toDouble(),
          status: 'finished',
          elapsedTime: finalElapsed > 0 ? finalElapsed : r.elapsedTime,
          clearInactivity: true,
        );
      }
      return r;
    }).toList();
    final rankData = updatedRacers.isNotEmpty
        ? computeLiveRankAndGaps(updatedRacers, state.myUserId)
        : null;

    state = state.copyWith(
      phase: RacePhase.finished,
      isAbandoned: false,
      localElapsedSeconds: finalElapsed > 0 ? finalElapsed : state.localElapsedSeconds,
      racers: updatedRacers,
      myRank: rankData?.myRank ?? state.myRank,
      totalRacers: rankData?.totalRacers ?? state.totalRacers,
      myMetrics: m.copyWith(
        totalDistance: targetDist,
        elapsedTime: finalElapsed > 0 ? finalElapsed : m.elapsedTime,
        avgPace: computedAvgPace,
        isMoving: false,
      ),
    );
    try {
      HapticFeedback.vibrate();
    } catch (_) {}

    try {
      final userId = state.myUserId.isNotEmpty
          ? state.myUserId
          : ((await _storage.getUserId()) ?? _userDisplayName);
      final devToken = await _storage.getDeviceToken();
      final deviceId = await _storage.getOrCreateDeviceId();

      _telemetrySeq += 1;
      final outgoingSeq = _telemetrySeq;
      final syncedNowMs = _socketService.getSyncedServerNowMs();
      final elapsedTimeMs = state.startAtServerMs != null
          ? (syncedNowMs - state.startAtServerMs!).clamp(0, 86400000)
          : (finalElapsed * 1000);

      final payload = {
        'raceId': state.raceId,
        'userId': userId,
        'userName': _userDisplayName,
        'raceMode': state.gameMode == 'solo' ? 'solo' : 'race',
        'status': 'completed',
        'finished': true,
        'targetDistance': targetDist,
        'seq': outgoingSeq,
        'timestamp': DateTime.now().millisecondsSinceEpoch,
        'elapsedTime': finalElapsed,
        'elapsedTimeMs': elapsedTimeMs,
        'currentDistance': targetDist,
        'instantPower': m.instantPower,
        'instantPace': m.instantPace,
        'strokeRate': m.strokeRate,
        'deviceToken': devToken,
        'deviceId': deviceId,
        'source': _bleService.isVirtualRower ? 'simulator' : 'ftms',
        'clientId': _socketService.socketId ?? deviceId,
        if (_bleService.isVirtualRower) 'isSimulated': true,
        'metrics': {
          'distanceM': targetDist,
          'splitSec': m.instantPace,
          'powerWatts': m.instantPower,
          'strokeRate': m.strokeRate,
        },
      };

      final res = await _apiClient.sendBoostTelemetry(payload);
      if (!mounted) return;
      if (res.statusCode == 200 && res.data is Map) {
        final d = Map<String, dynamic>.from(res.data as Map);
        final top3 = d['top3'] is List
            ? (d['top3'] as List)
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList()
            : <Map<String, dynamic>>[];
        final rawPts = d['pointsEarned'];
        final pts = (rawPts is num && rawPts.isFinite) ? rawPts.toInt() : 0;
        final rawRank = d['finalRank'];
        final finalRank = (rawRank is num && rawRank.isFinite && rawRank > 0)
            ? rawRank.toInt()
            : state.myRank;

        state = state.copyWith(
          podiumTop3: top3,
          pointsEarned: pts > 0 ? pts : state.pointsEarned,
          myRank: finalRank,
        );
      }
    } catch (_) {}
    await fetchFullLeaderboard();
  }

  /// Abandon de la course (DNF - 0 point de ligue)
  Future<void> abandonRace() async {
    // Ne jamais rétrograder un joueur déjà arrivé en statut abandonné (DNF)
    final alreadyFinishedInBoard = state.myUserId.isNotEmpty &&
        state.racers.any((r) =>
            _isSameUserId(r.userId, state.myUserId) &&
            (r.isFinished ||
                (state.targetDistance > 0 &&
                    r.exactDist >= state.targetDistance &&
                    !r.isAbandoned)));
    if (state.phase == RacePhase.finished ||
        state.isFinished ||
        alreadyFinishedInBoard) {
      return;
    }

    final abandoningRaceId = state.raceId;
    final abandoningGameMode = state.gameMode;
    final abandoningTargetDistance = state.targetDistance;
    final abandoningElapsed = _sessionChronometerSec > 0
        ? _sessionChronometerSec
        : (state.localElapsedSeconds > 0
            ? state.localElapsedSeconds
            : state.elapsedTimeSeconds);
    final abandoningDistance = math.max(
      _bleService.currentMetrics.totalDistance,
      state.myMetrics.totalDistance,
    );
    final abandoningMyUserId = state.myUserId;

    _bleService.pauseVirtualRowerSimulation();
    state = state.copyWith(
      phase: RacePhase.abandoned,
      isAbandoned: true,
    );

    try {
      final userId = abandoningMyUserId.isNotEmpty
          ? abandoningMyUserId
          : ((await _storage.getUserId()) ?? _userDisplayName);
      final devToken = await _storage.getDeviceToken();
      final deviceId = await _storage.getOrCreateDeviceId();

      final payload = {
        'raceId': abandoningRaceId,
        'userId': userId,
        'userName': _userDisplayName,
        'raceMode': abandoningGameMode,
        'status': 'abandoned',
        'targetDistance': abandoningTargetDistance,
        'elapsedTime': abandoningElapsed,
        'currentDistance': abandoningDistance,
        'deviceToken': devToken,
        'deviceId': deviceId,
        'source': _bleService.isVirtualRower ? 'simulator' : 'ftms',
        'clientId': _socketService.socketId ?? deviceId,
        if (_bleService.isVirtualRower) 'isSimulated': true,
      };

      await _apiClient.sendBoostTelemetry(payload);
      if (abandoningRaceId.isNotEmpty) {
        await _apiClient.leaveRoom(
          roomId: abandoningRaceId,
          userId: userId,
          deviceToken: devToken,
          socketId: _socketService.socketId,
          forceAbandon: true,
        );
      }
    } catch (_) {}
  }

  /// Quitte volontairement une course publique avant le départ afin de libérer
  /// immédiatement la ligne/place côté serveur et pour les autres clients.
  Future<void> leavePublicRace() async {
    final leavingRaceId = state.raceId;
    final leavingMyUserId = state.myUserId;
    final wasPureSpectator = state.isSpectatorOnly && leavingMyUserId.isEmpty;
    reset();
    if (leavingRaceId.isEmpty || wasPureSpectator) return;
    try {
      final userId = leavingMyUserId.isNotEmpty
          ? leavingMyUserId
          : ((await _storage.getUserId()) ?? _userDisplayName);
      final devToken = await _storage.getDeviceToken();
      await _apiClient.leaveRoom(
        roomId: leavingRaceId,
        userId: userId,
        deviceToken: devToken,
        socketId: _socketService.socketId,
        forceAbandon: false,
      );
    } catch (_) {}
  }

  /// Sortie temporaire d'un salon privé/duel (détache le socket sans supprimer ni abandonner le salon).
  Future<void> leavePrivateRoomTemporary() async {
    if (state.isPrivateSalon && state.raceId.isNotEmpty) {
      try {
        final userId = (await _storage.getUserId()) ?? _userDisplayName;
        final devToken = await _storage.getDeviceToken();
        await _apiClient.leaveRoom(
          roomId: state.raceId,
          userId: userId,
          deviceToken: devToken,
          socketId: _socketService.socketId,
          detachOnly: true,
          forceAbandon: false,
        );
      } catch (_) {}
    }
    reset();
  }

  /// Quitte définitivement un salon privé/duel et, si demandé, le supprime côté serveur.
  Future<void> leavePrivateRoomPermanently({bool deleteOnServer = false}) async {
    final leavingRaceId = state.raceId;
    if (state.isPrivateSalon && leavingRaceId.isNotEmpty) {
      if (_cancelReminder != null) {
        unawaited(
          _cancelReminder!(
            NotificationEntityType.room,
            leavingRaceId,
          ),
        );
      }
      try {
        final userId = (await _storage.getUserId()) ?? _userDisplayName;
        final devToken = await _storage.getDeviceToken();
        if (deleteOnServer) {
          await _apiClient.closePrivateRace(
            state.raceId,
            hostUserId: userId,
          );
        } else {
          await _apiClient.leaveRoom(
            roomId: state.raceId,
            userId: userId,
            deviceToken: devToken,
            socketId: _socketService.socketId,
            detachOnly: false,
            forceAbandon: true,
          );
        }
      } catch (_) {
        // Fallback : tenter au moins leaveRoom(forceAbandon: true)
        if (deleteOnServer) {
          try {
            final userId = (await _storage.getUserId()) ?? _userDisplayName;
            final devToken = await _storage.getDeviceToken();
            await _apiClient.leaveRoom(
              roomId: state.raceId,
              userId: userId,
              deviceToken: devToken,
              socketId: _socketService.socketId,
              detachOnly: false,
              forceAbandon: true,
            );
          } catch (_) {}
        }
      }
    }
    reset();
  }

  // ==========================================
  // ÉCOUTE WEBSOCKET TEMPS RÉEL
  // ==========================================

  bool _isSameUserId(String a, String b) {
    final ca = a.trim().toLowerCase();
    final cb = b.trim().toLowerCase();
    return ca.isNotEmpty && ca == cb;
  }

  /// Garantit que le kayak du joueur connecté figure dans la liste active
  /// (sauf en mode spectateur pur) afin que la caméra et le classement ne perdent
  bool _containsLocalPlayerOrServerAlias(
    List<LiveRacerMetric> list, {
    required String myUserId,
    required int myAssignedLane,
  }) {
    return _findLocalPlayerIndex(
          list,
          myUserId: myUserId,
          myAssignedLane: myAssignedLane,
        ) >=
        0;
  }

  /// Trouve l'index du joueur connecté dans une liste de participants en gérant les alias serveur
  /// (ex: userId canonique vs login/pseudo sur la même ligne d'eau).
  int _findLocalPlayerIndex(
    List<LiveRacerMetric> list, {
    String? myUserId,
    int? myAssignedLane,
  }) {
    final trimmedUid = (myUserId ?? state.myUserId).trim();
    if (trimmedUid.isNotEmpty) {
      final directIdx = list.indexWhere((r) => _isSameUserId(r.userId, trimmedUid));
      if (directIdx >= 0) return directIdx;
    }
    final trimmedDisplayName = _userDisplayName.trim().toLowerCase();
    if (trimmedDisplayName.isEmpty) return -1;
    final lane = myAssignedLane ?? state.myAssignedLane;
    final laneIdx = list.indexWhere(
      (r) =>
          !r.isBot &&
          r.name.trim().toLowerCase() == trimmedDisplayName &&
          (lane <= 0 || r.lane == lane),
    );
    if (laneIdx >= 0) return laneIdx;
    final nameMatches = <int>[];
    for (var i = 0; i < list.length; i++) {
      final r = list[i];
      if (!r.isBot && r.name.trim().toLowerCase() == trimmedDisplayName) {
        nameMatches.add(i);
      }
    }
    return nameMatches.length == 1 ? nameMatches.first : -1;
  }

  /// jamais sa cible pendant le lobby, le compte à rebours ou le démarrage.
  List<LiveRacerMetric> _ensureMyRacerPresent(
    List<LiveRacerMetric> list, {
    required String myUserId,
    required int myAssignedLane,
    required bool isRacing,
    bool forceNonSpectator = false,
    bool forceZeroMetrics = false,
  }) {
    final normalizedList = ensureUniqueRacerLanes(list);
    final trimmedUid = myUserId.trim();
    if (trimmedUid.isEmpty || (!forceNonSpectator && state.isSpectatorOnly)) return normalizedList;
    if (_containsLocalPlayerOrServerAlias(
      normalizedList,
      myUserId: trimmedUid,
      myAssignedLane: myAssignedLane,
    )) {
      return normalizedList;
    }

    final usedLanes = <int>{
      for (final r in normalizedList)
        if (r.lane > 0) r.lane,
    };
    var resolvedLane = myAssignedLane > 0 ? myAssignedLane : 1;
    if (usedLanes.contains(resolvedLane)) {
      resolvedLane = 1;
      while (usedLanes.contains(resolvedLane)) {
        resolvedLane++;
      }
    }
    final localDist = forceZeroMetrics ? 0.0 : state.myMetrics.totalDistance.toDouble();
    final targetDist = state.targetDistance > 0 ? state.targetDistance.toDouble() : 0.0;
    final safeDist = targetDist > 0 ? math.min(targetDist, localDist) : localDist;

    return [
      ...normalizedList,
      LiveRacerMetric(
        lane: resolvedLane,
        userId: trimmedUid,
        name: _userDisplayName,
        dist: safeDist.round(),
        exactDist: safeDist,
        split: forceZeroMetrics ? 0 : (state.myMetrics.instantPace > 0 ? state.myMetrics.instantPace : 120),
        watts: forceZeroMetrics ? 0 : state.myMetrics.instantPower,
        spm: forceZeroMetrics ? 0.0 : state.myMetrics.strokeRate,
        status: isRacing ? 'in_progress' : 'waiting',
      ),
    ];
  }

  /// Normalise et fusionne les paquets leaderboard sur le modèle exact du front web (app.ts)
  List<LiveRacerMetric> _mergeWithExistingRacers(List<LiveRacerMetric> incoming) {
    final targetDist = state.targetDistance > 0 ? state.targetDistance.toDouble() : 2000.0;
    final dedupedIncoming = _deduplicateRacers(incoming);
    final existingById = <String, LiveRacerMetric>{
      for (final r in _deduplicateRacers(state.racers)) r.userId.trim().toLowerCase(): r,
    };

    final usedLanes = <int>{};
    final merged = dedupedIncoming.map((m) {
      final key = m.userId.trim().toLowerCase();
      final existing = existingById[key];
      final rawDist = m.exactDist;
      final prevDist = existing?.exactDist ?? 0.0;
      final wasAlreadyFin = existing != null && existing.isFinished;

      // État canonique basé sur la valeur serveur absolue (sans verrou math.max
      // qui figerait une dérive client).
      double safeDist = targetDist > 0 ? math.min(targetDist, rawDist) : rawDist;
      if (targetDist > 0 &&
          (safeDist >= targetDist ||
              m.status == 'finished' ||
              m.status == 'completed' ||
              wasAlreadyFin)) {
        safeDist = targetDist;
      }

      final safeStatus = (wasAlreadyFin || (targetDist > 0 && safeDist >= targetDist && m.status != 'abandoned'))
          ? 'finished'
          : m.status;
      final wattsVal = m.watts;
      final c2Split = wattsVal > 0
          ? (500.0 / math.pow(wattsVal / 2.80, 1.0 / 3.0)).round().clamp(60, 360)
          : (m.split > 0 ? m.split : 120);

      double computedSpeedMs = 0.0;
      if (safeStatus != 'finished' && safeStatus != 'abandoned') {
        if (m.speedMs != null && m.speedMs!.isFinite && m.speedMs! >= 0) {
          computedSpeedMs = m.speedMs!;
        } else if (wattsVal > 0) {
          computedSpeedMs = math.min(
            8.33,
            math.pow(math.min(1200, wattsVal) / 2.80, 1.0 / 3.0).toDouble(),
          );
        } else if ((m.isBot || m.spm > 0) && c2Split >= 60 && c2Split <= 360) {
          computedSpeedMs = 500.0 / c2Split;
        }
      }

      var assignedLane = _isSameUserId(m.userId, state.myUserId) && m.lane <= 0
          ? state.myAssignedLane
          : (m.lane > 0 ? m.lane : (existing?.lane ?? 0));
      if (assignedLane <= 0 || usedLanes.contains(assignedLane)) {
        assignedLane = 1;
        while (usedLanes.contains(assignedLane)) {
          assignedLane++;
        }
      }
      usedLanes.add(assignedLane);

      final hasProgress = safeDist - prevDist > 0.01;
      final hasFtmsEffort = wattsVal > 0 || m.spm > 0 || computedSpeedMs > 0;
      final nearFinishLine = targetDist > 0 && (targetDist - safeDist) <= 10.0;
      final clearInactivity = nearFinishLine ||
          (m.inactivityRemainingSec == null &&
              (hasProgress || hasFtmsEffort || !state.isRacing || safeStatus == 'finished' || safeStatus == 'abandoned'));

      return m.copyWith(
        lane: assignedLane,
        dist: safeDist.round(),
        exactDist: safeDist,
        speedMs: double.parse(computedSpeedMs.toStringAsFixed(3)),
        watts: wattsVal,
        split: c2Split,
        country: (m.country != null && m.country!.trim().isNotEmpty) ? m.country : existing?.country,
        gender: (m.gender != null && m.gender!.trim().isNotEmpty) ? m.gender : existing?.gender,
        birthYear: m.birthYear ?? existing?.birthYear,
        ageCategory: (m.ageCategory != null && m.ageCategory!.trim().isNotEmpty)
            ? m.ageCategory
            : existing?.ageCategory,
        status: safeStatus,
        elapsedTime: (m.elapsedTime != null && m.elapsedTime! > 0)
            ? m.elapsedTime
            : existing?.elapsedTime,
        finishedAtMs: existing?.finishedAtMs ?? m.finishedAtMs,
        inactivityRemainingSec: clearInactivity ? null : m.inactivityRemainingSec,
        clearInactivity: clearInactivity,
        telemetrySource: m.telemetrySource ?? existing?.telemetrySource,
        activeTelemetryClientId:
            m.activeTelemetryClientId ?? existing?.activeTelemetryClientId,
      );
    }).toList();

    // Invariant métier : ne jamais supprimer le kayak du joueur connecté (en attente, décompte ou course),
    // sauf s'il est déjà représenté dans le paquet serveur sous un alias (même pseudo humain sur sa ligne),
    // et préserver les kayaks abandonnés pendant une course active.
    final localPlayerPresentInIncoming = _containsLocalPlayerOrServerAlias(
      merged,
      myUserId: state.myUserId,
      myAssignedLane: state.myAssignedLane,
    );
    final mergedKeys = merged.map((r) => r.userId.trim().toLowerCase()).toSet();
    for (final existing in existingById.values) {
      final key = existing.userId.trim().toLowerCase();
      if (mergedKeys.contains(key)) continue;
      final isMe = !localPlayerPresentInIncoming &&
          !state.isSpectatorOnly &&
          state.myUserId.isNotEmpty &&
          _isSameUserId(existing.userId, state.myUserId);
      final keepAbandoned =
          (state.isRacing || state.phase == RacePhase.finished) &&
              existing.isAbandoned;
      if (isMe || keepAbandoned) {
        var lane = existing.lane;
        if (lane <= 0 || usedLanes.contains(lane)) {
          lane = 1;
          while (usedLanes.contains(lane)) {
            lane++;
          }
        }
        usedLanes.add(lane);
        merged.add(existing.copyWith(lane: lane));
        mergedKeys.add(key);
      }
    }
    if (!localPlayerPresentInIncoming &&
        !state.isSpectatorOnly &&
        state.myUserId.isNotEmpty &&
        state.phase != RacePhase.idle &&
        !mergedKeys.contains(state.myUserId.trim().toLowerCase())) {
      return _ensureMyRacerPresent(
        merged,
        myUserId: state.myUserId,
        myAssignedLane: state.myAssignedLane,
        isRacing: state.isRacing,
      );
    }

    return merged;
  }

  /// Met à jour immédiatement le kayak du joueur local dans `racers` dès réception BLE/mode test
  /// (plafonné sous la ligne d'arrivée tant que le serveur n'a pas confirmé `isFinished`).
  void _updateMyLocalRacerMetrics(RowingMetrics metrics) {
    if (state.racers.isEmpty) return;
    final idx = _findLocalPlayerIndex(state.racers);
    if (idx < 0) return;

    final current = state.racers[idx];
    if (current.isFinished || current.isAbandoned) return;
    final targetDist = state.targetDistance > 0 ? state.targetDistance.toDouble() : 2000.0;
    final preFinishCap = targetDist > 1.0 ? targetDist - 0.05 : targetDist;
    final localDist = metrics.totalDistance.toDouble();
    // Synchronisation stricte avec la distance autoritaire serveur (comme le front web Angular) :
    // empêche un rameur BLE ou virtuel plus rapide que l'intégration Concept2 serveur de foncer
    // vers 499.95 m et de rester visuellement bloqué plusieurs secondes derrière la ligne d'arrivée.
    // Au démarrage (avant le 1er accusé serveur), autorise jusqu'à 6 m de réactivité immédiate.
    final double boundedLocalDist;
    if (_lastServerExactDistM > 0.0) {
      final double maxLeadM =
          (targetDist > 0 && _lastServerExactDistM >= targetDist - 10.0) ? 0.8 : 1.5;
      boundedLocalDist = math.min(localDist, _lastServerExactDistM + maxLeadM);
    } else {
      boundedLocalDist = math.min(localDist, 6.0);
    }
    final anchorDist = _lastServerExactDistM > 0.0 ? _lastServerExactDistM : current.exactDist;
    final safeDist = math.min(preFinishCap, math.max(anchorDist, boundedLocalDist));
    final wattsVal = metrics.instantPower;
    final speedMs = wattsVal > 0
        ? math.min(8.33, math.pow(math.min(1200, wattsVal) / 2.80, 1.0 / 3.0).toDouble())
        : (metrics.instantPace >= 60 && metrics.instantPace <= 360 && metrics.strokeRate > 0
            ? 500.0 / metrics.instantPace
            : 0.0);

    final updatedList = List<LiveRacerMetric>.from(state.racers);
    updatedList[idx] = current.copyWith(
      dist: safeDist.round(),
      exactDist: safeDist,
      speedMs: speedMs,
      watts: wattsVal,
      split: metrics.instantPace > 0 ? metrics.instantPace : (wattsVal == 0 && metrics.strokeRate == 0 ? 0 : current.split),
      spm: metrics.strokeRate,
      isSimulated: _bleService.isVirtualRower || current.isSimulated,
      status: 'in_progress',
      clearInactivity: wattsVal > 0 || metrics.strokeRate > 0,
    );
    final rankData = computeLiveRankAndGaps(updatedList, state.myUserId);
    state = state.copyWith(
      racers: updatedList,
      myRank: rankData.myRank,
      totalRacers: rankData.totalRacers,
      distToLeader: rankData.distToLeader,
      distToPrev: rankData.distToPrev,
      distToNext: rankData.distToNext,
    );
  }

  bool _isGarminTelemetrySource(LiveRacerMetric r) {
    final localRowerActive =
        _bleService.isPhysicalRowerConnected || _bleService.isVirtualRower;
    if (localRowerActive) return false;
    final bleConnected =
        _bleService.currentStatus == BleConnectionStatus.connected ||
            _bleService.isVirtualRower;
    final garminPairedLocal = _isGarminPaired?.call() ?? false;
    final srcLower = (r.telemetrySource ?? '').trim().toLowerCase();
    final stateSrcLower = (state.activeTelemetrySource ?? '').trim().toLowerCase();
    return srcLower == 'garmin' ||
        srcLower == 'garmin_wrist' ||
        (srcLower.isEmpty &&
            !bleConnected &&
            (garminPairedLocal ||
                state.isWatchConnectedInRoom ||
                stateSrcLower == 'garmin' ||
                stateSrcLower == 'garmin_wrist'));
  }

  RowingMetrics _buildGarminMyMetrics(
    LiveRacerMetric r, {
    required bool playerReachedFinish,
  }) {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final hasActiveStrokeData = r.watts > 0 || r.spm > 0;
    if (hasActiveStrokeData) {
      _lastGarminNonZeroMs = nowMs;
    }

    // Maintient brièvement (< 3.5 s) les métriques instantanées si la montre
    // envoie un paquet transitoire à 0 entre deux trames FTMS en cours de course.
    final bool holdTransientZero = !playerReachedFinish &&
        !hasActiveStrokeData &&
        r.split <= 0 &&
        _lastGarminNonZeroMs > 0 &&
        (nowMs - _lastGarminNonZeroMs) < 3500 &&
        (state.myMetrics.instantPower > 0 || state.myMetrics.strokeRate > 0);

    final int effWatts = holdTransientZero ? state.myMetrics.instantPower : r.watts;
    final double effSpm = holdTransientZero ? state.myMetrics.strokeRate : r.spm;
    final int effSplit = (holdTransientZero && r.split <= 0)
        ? state.myMetrics.instantPace
        : r.split;

    if (effSpm > 0) {
      if (_lastGarminMetricMs > 0) {
        final dtSec = ((nowMs - _lastGarminMetricMs) / 1000.0).clamp(0.0, 5.0);
        _garminStrokeAccumulator += (effSpm / 60.0) * dtSec;
        if (_garminStrokeAccumulator >= 1.0) {
          final whole = _garminStrokeAccumulator.floor();
          _garminSyntheticStrokeCount += whole;
          _garminStrokeAccumulator -= whole;
        }
      }
      _lastGarminMetricMs = nowMs;
    } else {
      _lastGarminMetricMs = nowMs;
    }

    final effectiveElapsed = (r.elapsedTime != null && r.elapsedTime! > 0)
        ? r.elapsedTime!
        : state.elapsedTimeSeconds;
    final effectiveDist = (playerReachedFinish && state.targetDistance > 0)
        ? state.targetDistance
        : r.dist;
    final computedAvgPace = computeEffectiveAvgPaceSeconds(
      elapsedSeconds: effectiveElapsed,
      distanceMeters: effectiveDist,
      fallbackAvgPace: effSplit > 0 ? effSplit : state.myMetrics.avgPace,
    );

    return state.myMetrics.copyWith(
      instantPower: effWatts,
      strokeRate: effSpm,
      instantPace: effSplit,
      avgPace: computedAvgPace,
      totalDistance: effectiveDist,
      elapsedTime: effectiveElapsed,
      heartRate: r.heartRate ?? state.myMetrics.heartRate,
      strokeCount: math.max(state.myMetrics.strokeCount, _garminSyntheticStrokeCount),
      isMoving: !playerReachedFinish && (effWatts > 0 || effSpm > 0),
    );
  }

  void _onLeaderboardReceived(LeaderboardPayload payload) {
    if (!mounted) return;
    final incomingRaceId = payload.raceId.trim().toLowerCase();
    final currentRaceId = state.raceId.trim().toLowerCase();
    if (currentRaceId.isEmpty ||
        state.phase == RacePhase.idle ||
        (incomingRaceId.isNotEmpty && incomingRaceId != currentRaceId)) {
      return;
    }

    // Rejet des paquets obsolètes ou arrivés hors séquence
    if (payload.seq > 0 && _lastLeaderboardSeq > 0 && payload.seq < _lastLeaderboardSeq) {
      return;
    }
    if (payload.seq == 0 &&
        payload.timestamp > 0 &&
        _lastLeaderboardServerTsMs > 0 &&
        payload.timestamp < _lastLeaderboardServerTsMs) {
      return;
    }
    if (payload.seq > 0) {
      _lastLeaderboardSeq = payload.seq;
    }
    if (payload.timestamp > 0) {
      _lastLeaderboardServerTsMs = math.max(_lastLeaderboardServerTsMs, payload.timestamp);
    }

    _lastLeaderboardUpdateMs = DateTime.now().millisecondsSinceEpoch;
    final merged = _mergeWithExistingRacers(payload.leaderboard);
    final localIdx = state.isSpectatorOnly ? -1 : _findLocalPlayerIndex(merged);
    final resolvedMyUserId = state.isSpectatorOnly
        ? ''
        : ((localIdx >= 0 && merged[localIdx].userId.trim().isNotEmpty)
            ? merged[localIdx].userId.trim()
            : state.myUserId);
    final rankData = computeLiveRankAndGaps(merged, resolvedMyUserId);

    bool nextReadOnly = state.isReadOnlyViewer;
    String? nextSource = state.activeTelemetrySource;
    RowingMetrics? nextMyMetrics;
    RacePhase nextPhase = state.phase;
    int? frozenElapsed;
    bool newlyFinishedByServer = false;
    final myClientId = _socketService.socketId ?? '';
    final bleConnected =
        _bleService.currentStatus == BleConnectionStatus.connected ||
            _bleService.isVirtualRower;
    final localRowerActive =
        _bleService.isPhysicalRowerConnected || _bleService.isVirtualRower;

    if (localIdx >= 0) {
      final r = merged[localIdx];
      {
        if (r.exactDist > _lastServerExactDistM) {
          _lastServerExactDistM = r.exactDist;
        }
        final isGarminSource = _isGarminTelemetrySource(r);
        final playerReachedFinish = !r.isAbandoned &&
            (r.isFinished ||
                (state.targetDistance > 0 && r.exactDist >= state.targetDistance));

        if (isGarminSource) {
          nextReadOnly = true;
          nextSource = (r.telemetrySource == 'garmin_wrist') ? 'garmin_wrist' : 'garmin';
          nextMyMetrics = _buildGarminMyMetrics(r, playerReachedFinish: playerReachedFinish);
        } else if (!localRowerActive &&
            r.telemetrySource != null &&
            r.activeTelemetryClientId != null &&
            myClientId.isNotEmpty &&
            r.activeTelemetryClientId != myClientId &&
            r.activeTelemetryClientId != _lastSentClientId &&
            r.activeTelemetryClientId != _cachedDeviceId) {
          nextReadOnly = true;
          nextSource = r.telemetrySource;
        } else if (localRowerActive) {
          nextReadOnly = false;
          nextSource = _bleService.isVirtualRower ? 'simulator' : (r.telemetrySource ?? 'ftms');
        } else if (r.telemetrySource != null) {
          nextReadOnly = false;
          nextSource = r.telemetrySource;
        } else if (r.telemetrySource == null && bleConnected) {
          nextReadOnly = false;
        }

        if (playerReachedFinish &&
            state.phase == RacePhase.racing &&
            !state.isAbandoned) {
          _bleService.pauseVirtualRowerSimulation();
          nextPhase = RacePhase.finished;
          newlyFinishedByServer = true;
          final resolvedElapsed = (r.elapsedTime != null && r.elapsedTime! > 0)
              ? r.elapsedTime!
              : (_sessionChronometerSec > 0
                  ? _sessionChronometerSec
                  : state.elapsedTimeSeconds);
          final resolvedDist = state.targetDistance > 0
              ? state.targetDistance
              : (r.dist > 0 ? r.dist : state.myMetrics.totalDistance);
          final baseMetrics = nextMyMetrics ?? state.myMetrics;
          final resolvedAvgPace = computeEffectiveAvgPaceSeconds(
            elapsedSeconds: resolvedElapsed,
            distanceMeters: resolvedDist,
            fallbackAvgPace: baseMetrics.avgPace,
          );
          if (resolvedElapsed > 0) {
            frozenElapsed = resolvedElapsed;
          }
          nextMyMetrics = baseMetrics.copyWith(
            totalDistance: resolvedDist,
            elapsedTime: resolvedElapsed > 0 ? resolvedElapsed : baseMetrics.elapsedTime,
            avgPace: resolvedAvgPace,
            isMoving: false,
          );
        }
      }
    }

    final previousById = <String, LiveRacerMetric>{
      for (final r in state.racers) r.userId.trim().toLowerCase(): r,
    };
    final otherStatusChanged = state.phase == RacePhase.finished &&
        merged.any((r) {
          if (_isSameUserId(r.userId, resolvedMyUserId)) return false;
          final prev = previousById[r.userId.trim().toLowerCase()];
          if (prev == null) return r.isFinished || r.isAbandoned;
          return (r.isFinished && !prev.isFinished) ||
              (r.isAbandoned && !prev.isAbandoned);
        });

    final preserveOfficialRanking =
        state.phase == RacePhase.finished && state.finalLeaderboard.isNotEmpty;

    final resolvedMyLane = state.isSpectatorOnly
        ? 0
        : ((localIdx >= 0 && merged[localIdx].lane > 0)
            ? merged[localIdx].lane
            : state.myAssignedLane);

    state = state.copyWith(
      phase: nextPhase,
      myUserId: resolvedMyUserId,
      myAssignedLane: resolvedMyLane,
      isAbandoned: nextPhase == RacePhase.finished ? false : state.isAbandoned,
      localElapsedSeconds: frozenElapsed ?? state.localElapsedSeconds,
      racers: merged,
      myRank: preserveOfficialRanking ? state.myRank : rankData.myRank,
      totalRacers: preserveOfficialRanking ? state.totalRacers : rankData.totalRacers,
      distToLeader: rankData.distToLeader,
      distToPrev: rankData.distToPrev,
      distToNext: rankData.distToNext,
      coachState: payload.coachState,
      isReadOnlyViewer: nextReadOnly,
      activeTelemetrySource: nextSource,
      myMetrics: nextMyMetrics,
    );

    if (newlyFinishedByServer) {
      try {
        HapticFeedback.vibrate();
      } catch (_) {}
      fetchFullLeaderboard();
    } else if (otherStatusChanged) {
      fetchFullLeaderboard();
    }
  }

  void _onPublicParticipantJoined(Map<String, dynamic> data) {
    if (!mounted) return;
    final incomingRaceId = data['raceId']?.toString().trim().toLowerCase() ?? '';
    final currentRaceId = state.raceId.trim().toLowerCase();
    if (currentRaceId.isEmpty ||
        state.phase == RacePhase.idle ||
        (incomingRaceId.isNotEmpty && incomingRaceId != currentRaceId)) {
      return;
    }
    final uid = data['userId']?.toString() ?? '';
    if (uid.isEmpty) return;

    final parsed = LiveRacerMetric.fromMap({
      ...data,
      'name': data['userName'] ?? data['name'] ?? uid,
      'status': state.isRacing ? 'in_progress' : 'waiting',
    });

    final updated = List<LiveRacerMetric>.from(state.racers);
    final idx = updated.indexWhere((r) => _isSameUserId(r.userId, uid));
    final usedLanes = <int>{
      for (int i = 0; i < updated.length; i++)
        if (i != idx && updated[i].lane > 0) updated[i].lane,
    };
    var resolvedLane = parsed.lane > 0
        ? parsed.lane
        : (idx >= 0 ? updated[idx].lane : 0);
    if (resolvedLane <= 0 || usedLanes.contains(resolvedLane)) {
      resolvedLane = 1;
      while (usedLanes.contains(resolvedLane)) {
        resolvedLane++;
      }
    }

    if (idx >= 0) {
      updated[idx] = updated[idx].copyWith(
        lane: resolvedLane,
        name: parsed.name.isNotEmpty ? parsed.name : updated[idx].name,
        isPaired: parsed.isPaired || updated[idx].isPaired,
      );
    } else {
      updated.add(parsed.copyWith(lane: resolvedLane));
    }
    final rankData = computeLiveRankAndGaps(updated, state.myUserId);
    state = state.copyWith(
      racers: updated,
      myRank: rankData.myRank,
      totalRacers: rankData.totalRacers,
      distToLeader: rankData.distToLeader,
      distToPrev: rankData.distToPrev,
      distToNext: rankData.distToNext,
    );
  }

  void _onPublicParticipantLeft(Map<String, dynamic> data) {
    if (!mounted) return;
    final incomingRaceId = data['raceId']?.toString().trim().toLowerCase() ?? '';
    final currentRaceId = state.raceId.trim().toLowerCase();
    if (currentRaceId.isEmpty ||
        state.phase == RacePhase.idle ||
        (incomingRaceId.isNotEmpty && incomingRaceId != currentRaceId)) {
      return;
    }
    final uid = data['userId']?.toString().trim() ?? '';
    final rawUid = data['rawUserId']?.toString().trim() ?? '';
    if (uid.isEmpty && rawUid.isEmpty) return;

    final updated = state.racers
        .where((r) =>
            !(uid.isNotEmpty && _isSameUserId(r.userId, uid)) &&
            !(rawUid.isNotEmpty && _isSameUserId(r.userId, rawUid)))
        .toList();
    if (updated.length == state.racers.length) return;

    final rankData = computeLiveRankAndGaps(updated, state.myUserId);
    state = state.copyWith(
      racers: updated,
      myRank: rankData.myRank,
      totalRacers: rankData.totalRacers,
      distToLeader: rankData.distToLeader,
      distToPrev: rankData.distToPrev,
      distToNext: rankData.distToNext,
    );
  }

  void _onStatusChangeReceived(Map<String, dynamic> data) {
    if (!mounted) return;
    final incomingRaceId = data['raceId']?.toString().trim().toLowerCase() ?? '';
    final currentRaceId = state.raceId.trim().toLowerCase();
    if (currentRaceId.isEmpty ||
        state.phase == RacePhase.idle ||
        (incomingRaceId.isNotEmpty && incomingRaceId != currentRaceId)) {
      return;
    }
    final normalizedStatus = (data['status']?.toString() ?? '').trim().toLowerCase();
    if (normalizedStatus == 'countdown') {
      // Invariant métier : Solo et Duel Bot démarrent exclusivement au 1er coup de rame (jamais de décompte).
      if (state.gameMode == 'solo' || state.gameMode == 'bot_duel') {
        return;
      }
      if (state.phase != RacePhase.racing && state.phase != RacePhase.finished) {
        final details = data['details'] is Map ? Map<String, dynamic>.from(data['details'] as Map) : null;
        final incomingBotStartMode = (data['botStartMode'] ?? details?['botStartMode'])?.toString();
        final rawCd = data['countdownSeconds'] ??
            details?['countdownSeconds'] ??
            data['secondsUntilStart'] ??
            details?['secondsUntilStart'] ??
            data['secondsRemaining'];
        final fallbackCd = rawCd is num ? rawCd.toInt().clamp(1, 15) : 15;
        final startAtMs = _extractStartAtServerMs(data, fallbackCountdownSec: fallbackCd);
        final computedCd = startAtMs != null
            ? computeDeterministicCountdownSeconds(startAtMs, _socketService.getSyncedServerNowMs())
            : fallbackCd;
        if (state.phase != RacePhase.countdown15s) {
          HapticFeedback.lightImpact();
        }
        state = state.copyWith(
          phase: RacePhase.countdown15s,
          countdownSeconds: computedCd > 0 ? computedCd : 1,
          startAtServerMs: startAtMs,
          botStartMode: (incomingBotStartMode == 'countdown' || incomingBotStartMode == 'first_stroke')
              ? incomingBotStartMode
              : ((state.gameMode == 'solo' || state.gameMode == 'bot_duel') ? 'countdown' : state.botStartMode),
        );
      }
    } else if (normalizedStatus == 'in_progress' || normalizedStatus == 'running') {
      final startAtMs = _extractStartAtServerMs(data) ?? state.startAtServerMs ?? _socketService.getSyncedServerNowMs();
      final syncedNow = _socketService.getSyncedServerNowMs();
      final clearReadOnlyOnRun = !state.isSpectatorOnly &&
          (_bleService.currentStatus == BleConnectionStatus.connected ||
              _bleService.isVirtualRower);
      if (state.phase != RacePhase.racing && state.phase != RacePhase.finished) {
        try {
          HapticFeedback.heavyImpact().catchError((_) {});
        } catch (_) {}
        final elapsedSec = computeDeterministicElapsedSeconds(startAtMs, syncedNow);
        _sessionChronometerSec = elapsedSec;
        state = state.copyWith(
          phase: RacePhase.racing,
          countdownSeconds: 0,
          startAtServerMs: startAtMs,
          localElapsedSeconds: elapsedSec,
          isReadOnlyViewer: clearReadOnlyOnRun ? false : state.isReadOnlyViewer,
        );
        if (!state.isSpectatorOnly) {
          _bleService.reTareToZero();
          _bleService.resumeVirtualRowerSimulation();
        }
        _lastSentDistance = -1;
        _lastSentStrokeCount = -1;
        _isSendingBoost = false;
        if (state.raceId.isNotEmpty) {
          _hydrateRacersFromLeaderboard(state.raceId);
        }
      } else if (state.phase == RacePhase.racing &&
          (state.startAtServerMs == null || state.startAtServerMs! > syncedNow + 5000)) {
        state = state.copyWith(
          startAtServerMs: startAtMs,
          isReadOnlyViewer: clearReadOnlyOnRun ? false : state.isReadOnlyViewer,
        );
      }
    } else if (normalizedStatus == 'cancelled' || normalizedStatus == 'abandoned') {
      _bleService.pauseVirtualRowerSimulation();
      final details = data['details'] is Map
          ? Map<String, dynamic>.from(data['details'] as Map)
          : null;
      final cancelMsg = (details?['message'] ?? data['message'])?.toString().trim();
      state = state.copyWith(
        phase: RacePhase.abandoned,
        isAbandoned: true,
        statusMessage: (cancelMsg != null && cancelMsg.isNotEmpty)
            ? cancelMsg
            : state.statusMessage,
        myMetrics: state.myMetrics.copyWith(isMoving: false),
      );
    } else if (normalizedStatus == 'finished' ||
        normalizedStatus == 'completed' ||
        normalizedStatus == 'stopped') {
      // Ne jamais écraser un abandon (DNF) par un statut finished
      if (state.isAbandoned || state.phase == RacePhase.abandoned) {
        return;
      }
      _bleService.pauseVirtualRowerSimulation();
      final frozenElapsed = _sessionChronometerSec > 0
          ? _sessionChronometerSec
          : state.elapsedTimeSeconds;
      final frozenDist = state.myMetrics.totalDistance > 0
          ? state.myMetrics.totalDistance
          : state.targetDistance;
      final computedAvgPace = computeEffectiveAvgPaceSeconds(
        elapsedSeconds: frozenElapsed,
        distanceMeters: frozenDist,
        fallbackAvgPace: state.myMetrics.avgPace,
      );
      final details = data['details'] is Map
          ? Map<String, dynamic>.from(data['details'] as Map)
          : null;
      final rawRanking = details?['ranking'];
      final inlineRanking = rawRanking is List
          ? rawRanking
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList()
          : null;
      state = state.copyWith(
        phase: RacePhase.finished,
        isRaceStoppedByOrganizer:
            normalizedStatus == 'stopped' || state.isRaceStoppedByOrganizer,
        finalLeaderboard: (inlineRanking != null && inlineRanking.isNotEmpty)
            ? inlineRanking
            : state.finalLeaderboard,
        localElapsedSeconds: frozenElapsed > 0 ? frozenElapsed : state.localElapsedSeconds,
        myMetrics: state.myMetrics.copyWith(
          elapsedTime: frozenElapsed > 0 ? frozenElapsed : state.myMetrics.elapsedTime,
          avgPace: computedAvgPace,
          isMoving: false,
        ),
      );
      fetchFullLeaderboard();
    }
  }

  /// Démarre un salon privé (organisateur) et retourne un éventuel message d'erreur
  Future<String?> startPrivateRace() async {
    if (!state.isOrganizer) return null;
    if (state.raceId.isEmpty || state.isStartingPrivateRace) return null;
    // Invariant métier : Solo et Duel Bot démarrent exclusivement au 1er coup de rame (jamais de décompte).
    if (state.gameMode == 'solo' || state.gameMode == 'bot_duel') return null;
    state = state.copyWith(isStartingPrivateRace: true);
    try {
      final uid = state.myUserId.isNotEmpty ? state.myUserId : await _storage.getUserId();
      final res = await _apiClient.startPrivateRace(
        state.raceId,
        userId: uid,
        countdownSeconds: 15,
      );
      if (!mounted) return null;
      if (res.data is Map) {
        final d = Map<String, dynamic>.from(res.data as Map);
        final rawCd = d['countdownSeconds'] ?? d['secondsRemaining'];
        final cd = rawCd is num ? rawCd.toInt() : 0;
        final startAtMs = _extractStartAtServerMs(d, fallbackCountdownSec: (cd > 0 && cd <= 15) ? cd : null);
        if (cd > 0 && cd <= 15 && state.phase != RacePhase.racing && state.phase != RacePhase.finished) {
          final syncedCd = startAtMs != null
              ? computeDeterministicCountdownSeconds(startAtMs, _socketService.getSyncedServerNowMs())
              : cd;
          if (state.phase != RacePhase.countdown15s) {
            HapticFeedback.lightImpact();
          }
          state = state.copyWith(
            phase: RacePhase.countdown15s,
            countdownSeconds: syncedCd > 0 ? syncedCd : 1,
            startAtServerMs: startAtMs,
            botStartMode: (state.gameMode == 'solo' || state.gameMode == 'bot_duel') ? 'countdown' : state.botStartMode,
          );
        }
      }
      return null;
    } on DioException catch (e) {
      final data = e.response?.data;
      if (data is Map) {
        final msg = (data['error'] ?? data['message'])?.toString().trim();
        if (msg != null && msg.isNotEmpty) return msg;
      }
      return e.message ?? _tr('race_err_start_race');
    } catch (e) {
      return e.toString();
    } finally {
      if (mounted) {
        state = state.copyWith(isStartingPrivateRace: false);
      }
    }
  }

  /// Arrête la course en cours (organisateur / admin)
  Future<void> stopActiveRace() async {
    if (state.raceId.isEmpty) return;
    final uid = state.myUserId.isNotEmpty ? state.myUserId : await _storage.getUserId();
    _bleService.pauseVirtualRowerSimulation();
    await _apiClient.stopRace(raceId: state.raceId, userId: uid);
    state = state.copyWith(
      phase: RacePhase.finished,
      isRaceStoppedByOrganizer: true,
    );
    await fetchFullLeaderboard();
  }

  /// Récupère le classement général complet de la manche et synchronise les métriques finales officielles
  Future<void> fetchFullLeaderboard() async {
    if (!mounted || state.raceId.isEmpty || state.raceId == 'offline_solo') return;
    try {
      final res = await _apiClient.getRaceLeaderboard(state.raceId);
      if (!mounted) return;
      if (res.statusCode == 200 && res.data is Map) {
        final d = Map<String, dynamic>.from(res.data as Map);
        final rawList = d['leaderboard'] ?? d['rankings'] ?? d['participants'];
        if (rawList is List) {
          final parsed = rawList
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();

          int nextRank = state.myRank;
          int nextTotal = parsed.isNotEmpty ? parsed.length : state.totalRacers;
          int nextElapsed = state.localElapsedSeconds;
          int nextPoints = state.pointsEarned;
          RowingMetrics nextMetrics = state.myMetrics;

          if (parsed.isNotEmpty && (state.myUserId.isNotEmpty || _userDisplayName.trim().isNotEmpty)) {
            int myIdx = state.myUserId.isNotEmpty
                ? parsed.indexWhere(
                    (entry) => _isSameUserId(entry['userId']?.toString() ?? '', state.myUserId),
                  )
                : -1;
            if (myIdx < 0 && _userDisplayName.trim().isNotEmpty) {
              final normName = _userDisplayName.trim().toLowerCase();
              final matches = <int>[];
              for (var i = 0; i < parsed.length; i++) {
                final e = parsed[i];
                if (e['isBot'] == true) continue;
                final eName = (e['userName'] ?? e['name'] ?? '').toString().trim().toLowerCase();
                if (eName == normName) matches.add(i);
              }
              if (matches.length == 1) myIdx = matches.first;
            }
            if (myIdx >= 0) {
              final entry = parsed[myIdx];
              final rawPos = entry['position'];
              nextRank = (rawPos is num && rawPos.isFinite && rawPos > 0)
                  ? rawPos.toInt()
                  : myIdx + 1;

              final rawElapsed = entry['elapsedTime'];
              int officialElapsed = (rawElapsed is num && rawElapsed.isFinite && rawElapsed > 0)
                  ? rawElapsed.toInt()
                  : parseDurationStringToSeconds(
                      entry['formattedDuration']?.toString() ?? entry['chrono']?.toString(),
                    );
              if (officialElapsed > 0) {
                nextElapsed = officialElapsed;
              } else {
                officialElapsed = state.elapsedTimeSeconds;
              }

              final rawDist = entry['netDistance'] ?? entry['distance'];
              final officialDist = (rawDist is num && rawDist.isFinite && rawDist > 0)
                  ? rawDist.toInt()
                  : (state.targetDistance > 0
                      ? state.targetDistance
                      : state.myMetrics.totalDistance);

              final rawPaceSec = entry['avgPaceSec'];
              int officialAvgPace = (rawPaceSec is num && rawPaceSec.isFinite && rawPaceSec > 0)
                  ? rawPaceSec.round()
                  : parseDurationStringToSeconds(
                      entry['avgPace']?.toString().replaceAll('/500m', ''),
                    );
              if (officialAvgPace <= 0 || officialAvgPace >= 1800) {
                officialAvgPace = computeEffectiveAvgPaceSeconds(
                  elapsedSeconds: officialElapsed,
                  distanceMeters: officialDist,
                  fallbackAvgPace: state.myMetrics.avgPace,
                );
              }

              final isEntrySimulated =
                  entry['isSimulated'] == true || entry['is_simulated'] == true;
              final rawPts = entry['points'] ?? entry['pointsEarned'];
              if (isEntrySimulated) {
                nextPoints = 0;
              } else if (rawPts is num && rawPts.isFinite && rawPts > 0) {
                nextPoints = rawPts.toInt();
              }

              nextMetrics = state.myMetrics.copyWith(
                totalDistance: officialDist > 0 ? officialDist : state.myMetrics.totalDistance,
                elapsedTime: officialElapsed > 0 ? officialElapsed : state.myMetrics.elapsedTime,
                avgPace: officialAvgPace > 0 ? officialAvgPace : state.myMetrics.avgPace,
              );
            }
          }

          state = state.copyWith(
            finalLeaderboard: parsed,
            myRank: nextRank,
            totalRacers: nextTotal,
            localElapsedSeconds: nextElapsed,
            pointsEarned: nextPoints,
            myMetrics: nextMetrics,
          );
        }
      }
    } catch (_) {}
  }

  void _onPrivateUpdateReceived(Map<String, dynamic> data) {
    if (!mounted) return;
    final incomingRaceId =
        (data['raceId'] ?? data['roomId'] ?? '').toString().trim().toLowerCase();
    final currentRaceId = state.raceId.trim().toLowerCase();
    if (currentRaceId.isEmpty ||
        state.phase == RacePhase.idle ||
        (incomingRaceId.isNotEmpty && incomingRaceId != currentRaceId)) {
      return;
    }
    final isFirstStrokeRoom =
        state.gameMode == 'solo' || state.gameMode == 'bot_duel';
    final incomingBotStartMode = data['botStartMode']?.toString();
    if (!isFirstStrokeRoom &&
        (incomingBotStartMode == 'countdown' || incomingBotStartMode == 'first_stroke')) {
      state = state.copyWith(botStartMode: incomingBotStartMode);
    }
    final rawCd = data['countdownSeconds'] ?? data['secondsRemaining'];
    final hasStartTs = data['startAtServerMs'] is num;
    if (!isFirstStrokeRoom && (rawCd is num || hasStartTs)) {
      final cd = rawCd is num ? rawCd.toInt() : 15;
      final startAtMs = _extractStartAtServerMs(data, fallbackCountdownSec: (cd > 0 && cd <= 15) ? cd : null);
      final syncedCd = startAtMs != null
          ? computeDeterministicCountdownSeconds(startAtMs, _socketService.getSyncedServerNowMs())
          : cd;
      if (syncedCd > 0 && syncedCd <= 15 && state.phase != RacePhase.racing && state.phase != RacePhase.finished) {
        if (state.phase != RacePhase.countdown15s) {
          HapticFeedback.lightImpact();
        }
        state = state.copyWith(
          phase: RacePhase.countdown15s,
          countdownSeconds: syncedCd,
          startAtServerMs: startAtMs,
        );
      }
    }
    if (data['waitingStatusMessage'] != null) {
      state = state.copyWith(waitingStatusMessage: data['waitingStatusMessage'].toString());
    }
    final evType = data['type']?.toString() ?? '';
    final evUserId = data['userId']?.toString() ?? '';
    // `pinValidated` est aussi vrai quand seul le téléphone a rejoint
    final isWatchValidated =
        data['watchJoined'] == true || data['ticketClaimed'] == true;
    if (evType == 'PARTICIPANT_JOINED' && evUserId.isNotEmpty) {
      final isMe = state.myUserId.isNotEmpty && _isSameUserId(evUserId, state.myUserId);
      final parsed = LiveRacerMetric.fromMap({
        ...data,
        'userId': evUserId,
        'name': data['userName'] ?? data['guestName'] ?? data['name'] ?? evUserId,
        'status': state.isRacing ? 'in_progress' : 'waiting',
      });
      final updated = List<LiveRacerMetric>.from(state.racers);
      final idx = updated.indexWhere((r) => _isSameUserId(r.userId, evUserId));
      final usedLanes = <int>{
        for (int i = 0; i < updated.length; i++)
          if (i != idx && updated[i].lane > 0) updated[i].lane,
      };
      var resolvedLane = parsed.lane > 0
          ? parsed.lane
          : (idx >= 0 ? updated[idx].lane : 0);
      if (resolvedLane <= 0 || usedLanes.contains(resolvedLane)) {
        resolvedLane = 1;
        while (usedLanes.contains(resolvedLane)) {
          resolvedLane++;
        }
      }
      if (idx >= 0) {
        updated[idx] = updated[idx].copyWith(
          lane: resolvedLane,
          name: parsed.name.isNotEmpty ? parsed.name : updated[idx].name,
          isPaired: parsed.isPaired || updated[idx].isPaired,
        );
      } else {
        updated.add(parsed.copyWith(lane: resolvedLane));
      }
      final rankData = computeLiveRankAndGaps(updated, state.myUserId);
      final hasLocalBleSource = _bleService.currentStatus == BleConnectionStatus.connected;
      state = state.copyWith(
        racers: updated,
        myRank: rankData.myRank,
        totalRacers: rankData.totalRacers,
        distToLeader: rankData.distToLeader,
        distToPrev: rankData.distToPrev,
        distToNext: rankData.distToNext,
        isWatchConnectedInRoom:
            (isMe && isWatchValidated && !hasLocalBleSource) ? true : state.isWatchConnectedInRoom,
        activeTelemetrySource:
            (isMe && isWatchValidated && !hasLocalBleSource) ? 'garmin' : state.activeTelemetrySource,
      );
      unawaited(_hydrateRacersFromLeaderboard(state.raceId));
    } else if (evType == 'PARTICIPANT_LEFT' && evUserId.isNotEmpty) {
      final isMe = state.myUserId.isNotEmpty && _isSameUserId(evUserId, state.myUserId);
      if (!isMe && !state.isRacing) {
        final updated = state.racers
            .where((r) => !_isSameUserId(r.userId, evUserId))
            .toList();
        final rankData = computeLiveRankAndGaps(updated, state.myUserId);
        state = state.copyWith(
          racers: updated,
          myRank: rankData.myRank,
          totalRacers: rankData.totalRacers,
          distToLeader: rankData.distToLeader,
          distToPrev: rankData.distToPrev,
          distToNext: rankData.distToNext,
        );
      }
    }
  }

  void _onPlayerFinishedReceived(Map<String, dynamic> data) {
    if (!mounted) return;
    final evRaceId = data['raceId']?.toString().trim().toLowerCase() ?? '';
    final curRaceId = state.raceId.trim().toLowerCase();
    if (curRaceId.isEmpty ||
        state.phase == RacePhase.idle ||
        (evRaceId.isNotEmpty && evRaceId != curRaceId)) {
      return;
    }
    final evUserId = data['userId']?.toString().trim() ?? '';
    if (evUserId.isEmpty) {
      return;
    }
    final evUserName = (data['userName'] ?? data['name'] ?? '').toString().trim().toLowerCase();
    final localIdxInRacers = _findLocalPlayerIndex(state.racers);
    final isLocalByAlias = !state.isSpectatorOnly &&
        ((localIdxInRacers >= 0 &&
                _isSameUserId(state.racers[localIdxInRacers].userId, evUserId)) ||
            (evUserName.isNotEmpty &&
                _userDisplayName.trim().isNotEmpty &&
                evUserName == _userDisplayName.trim().toLowerCase() &&
                !state.racers.any((r) => _isSameUserId(r.userId, state.myUserId))));
    final isLocalPlayer =
        (state.myUserId.isNotEmpty && _isSameUserId(evUserId, state.myUserId)) ||
            isLocalByAlias;
    final resolvedLocalUid = isLocalPlayer ? evUserId : state.myUserId;
    final evFinishedAtMs =
        data['finishedAtMs'] is num ? (data['finishedAtMs'] as num).toInt() : null;
    final targetDist = state.targetDistance > 0
        ? state.targetDistance
        : ((data['distance'] is num)
            ? (data['distance'] as num).toInt()
            : (isLocalPlayer ? state.myMetrics.totalDistance : 0));
    final evElapsed = data['elapsedTime'] is num && (data['elapsedTime'] as num) > 0
        ? (data['elapsedTime'] as num).toInt()
        : (isLocalPlayer
            ? (_sessionChronometerSec > 0
                ? _sessionChronometerSec
                : (state.elapsedTimeSeconds > 0
                    ? state.elapsedTimeSeconds
                    : state.myMetrics.elapsedTime))
            : 0);

    var foundInRacers = false;
    final updatedRacers = state.racers.map((r) {
      final matchesEvent = _isSameUserId(r.userId, evUserId) ||
          (isLocalPlayer && _isSameUserId(r.userId, state.myUserId));
      if (matchesEvent) {
        foundInRacers = true;
        final resolvedDist = targetDist > 0 ? targetDist : r.dist;
        return r.copyWith(
          userId: isLocalPlayer ? evUserId : r.userId,
          dist: resolvedDist,
          exactDist: resolvedDist.toDouble(),
          speedMs: 0.0,
          status: 'finished',
          elapsedTime: evElapsed > 0 ? evElapsed : r.elapsedTime,
          finishedAtMs: r.finishedAtMs ?? evFinishedAtMs,
          clearInactivity: true,
        );
      }
      return r;
    }).toList();

    if (!foundInRacers && !isLocalPlayer && targetDist > 0) {
      final usedLanes = updatedRacers.map((r) => r.lane).toSet();
      int freeLane = 1;
      while (usedLanes.contains(freeLane)) {
        freeLane++;
      }
      updatedRacers.add(
        LiveRacerMetric(
          lane: freeLane,
          userId: evUserId,
          name: (data['userName']?.toString().trim().isNotEmpty == true)
              ? data['userName'].toString().trim()
              : evUserId,
          dist: targetDist,
          exactDist: targetDist.toDouble(),
          speedMs: 0.0,
          split: 0,
          watts: 0,
          spm: 0.0,
          status: 'finished',
          elapsedTime: evElapsed,
          finishedAtMs: evFinishedAtMs,
        ),
      );
      foundInRacers = true;
    }

    final rankData = updatedRacers.isNotEmpty
        ? computeLiveRankAndGaps(updatedRacers, resolvedLocalUid)
        : null;

    if (!isLocalPlayer) {
      if (foundInRacers) {
        state = state.copyWith(
          racers: updatedRacers,
          myRank: state.phase == RacePhase.finished && state.finalLeaderboard.isNotEmpty
              ? state.myRank
              : (rankData?.myRank ?? state.myRank),
          totalRacers: rankData?.totalRacers ?? state.totalRacers,
          distToLeader: rankData?.distToLeader ?? state.distToLeader,
          distToPrev: rankData?.distToPrev ?? state.distToPrev,
          distToNext: rankData?.distToNext ?? state.distToNext,
        );
      }
      if (state.phase == RacePhase.finished) {
        fetchFullLeaderboard();
      }
      return;
    }

    final evRank = data['rank'] is num ? (data['rank'] as num).toInt() : state.myRank;
    final evIsSimulated = data['isSimulated'] == true;
    final rawEvPts = data['pointsEarned'] ?? data['points'];
    final evPts = evIsSimulated
        ? 0
        : (rawEvPts is num && rawEvPts.isFinite && rawEvPts > 0
            ? rawEvPts.toInt()
            : state.pointsEarned);
    final computedAvgPace = computeEffectiveAvgPaceSeconds(
      elapsedSeconds: evElapsed,
      distanceMeters: targetDist,
      fallbackAvgPace: state.myMetrics.avgPace,
    );
    final resolvedRank = evRank > 0 ? evRank : (rankData?.myRank ?? state.myRank);

    final wasFinished = state.phase == RacePhase.finished;
    _bleService.pauseVirtualRowerSimulation();
    state = state.copyWith(
      phase: RacePhase.finished,
      myUserId: resolvedLocalUid.isNotEmpty ? resolvedLocalUid : state.myUserId,
      isAbandoned: false,
      localElapsedSeconds: evElapsed > 0 ? evElapsed : state.localElapsedSeconds,
      myRank: resolvedRank,
      totalRacers: rankData?.totalRacers ?? state.totalRacers,
      pointsEarned: evPts,
      racers: updatedRacers,
      myMetrics: state.myMetrics.copyWith(
        totalDistance: targetDist,
        elapsedTime: evElapsed,
        avgPace: computedAvgPace,
        isMoving: false,
      ),
    );
    if (!wasFinished) {
      try {
        HapticFeedback.vibrate();
      } catch (_) {}
      fetchFullLeaderboard();
    } else if (evPts > 0 || state.finalLeaderboard.isEmpty) {
      fetchFullLeaderboard();
    }
  }

  void _onFalseStartReceived(Map<String, dynamic> data) {
    if (state.phase != RacePhase.lobbyWaiting && state.phase != RacePhase.countdown15s) {
      return;
    }
    final evRaceId = data['raceId']?.toString() ?? '';
    if (evRaceId.isNotEmpty && state.raceId.isNotEmpty && evRaceId != state.raceId) {
      return;
    }
    if (!state.isFalseStartWarningActive) {
      state = state.copyWith(isFalseStartWarningActive: true);
    }
    try {
      HapticFeedback.heavyImpact();
    } catch (_) {}
    _falseStartClearTimer?.cancel();
    _falseStartClearTimer = Timer(const Duration(seconds: 3), () {
      if (mounted &&
          (state.phase == RacePhase.lobbyWaiting || state.phase == RacePhase.countdown15s) &&
          state.isFalseStartWarningActive) {
        state = state.copyWith(isFalseStartWarningActive: false);
      }
    });
  }

  void dispose() {
    _bleService.pauseVirtualRowerSimulation();
    _bleMetricsSub?.cancel();
    _socketLeaderboardSub?.cancel();
    _socketStatusSub?.cancel();
    _socketPrivateSub?.cancel();
    _socketPublicJoinedSub?.cancel();
    _socketPublicLeftSub?.cancel();
    _socketPlayerFinishedSub?.cancel();
    _socketFalseStartSub?.cancel();
    _falseStartClearTimer?.cancel();
    _oneSecondTimer?.cancel();
    _highFreqTimer?.cancel();
  }
}

import 'dart:math' as math;
import '../controllers/race_controller.dart';
import '../models/live_racer_metric.dart';
import '../models/race_session_state.dart';
import 'regatta_floating_leaderboard.dart';

enum SpeakerEventType {
  last100m,
  playerFinished,
  leader,
  rankSecond,
  podium,
  halfway,
  threeQuarters,
  quarter,
  overtook,
  overtakenBy,
  playerAbandoned,
  lastPlace,
}

enum SpeakerEventTone {
  gold,
  cyan,
  green,
  orange,
  red,
}

class SpeakerEvent {
  final SpeakerEventType type;
  final int priority;
  final SpeakerEventTone tone;
  final String icon;
  final String i18nKey;
  final Map<String, dynamic> params;
  final int createdAtMs;

  const SpeakerEvent({
    required this.type,
    required this.priority,
    required this.tone,
    required this.icon,
    required this.i18nKey,
    this.params = const {},
    required this.createdAtMs,
  });
}

/// Moteur d'analyse et d'ordonnancement des commentaires de course (Mode Speaker 3D).
///
/// Garantit :
/// - Affichage d'un événement pendant au moins [displayDurationMs] (3000 ms min).
/// - Pause silencieuse d'au moins [pauseDurationMs] (2000 ms) entre deux événements.
/// - Zéro cascade : sélectionne uniquement l'événement le plus prioritaire parmi ceux
///   déclenchés simultanément et conserve au plus 1 événement candidat (remplacé si plus
///   important, expiré s'il devient obsolète).
class RaceSpeakerEngine {
  static const int defaultDisplayDurationMs = 3200;
  static const int defaultPauseDurationMs = 2000;
  static const int defaultPendingExpiryMs = 6000;
  static const int defaultOpponentOvertakeCooldownMs = 8000;
  static const int defaultRankEventCooldownMs = 6000;
  static const double overtakeWarmupMeters = 20.0;
  static const double defaultPlacementGapMeters = 10.0;

  final int displayDurationMs;
  final int pauseDurationMs;
  final int pendingExpiryMs;
  final double placementGapMeters;

  String _activeRaceId = '';
  bool _wasRacing = false;

  // Milestones déjà annoncés sur cette course
  bool _announcedQuarter = false;
  bool _announcedHalf = false;
  bool _announcedThreeQuarters = false;
  bool _announcedLast100m = false;

  // Suivi d'état relatif des concurrents (confirmé uniquement avec >= 10m d'écart)
  int? _confirmedRank;
  bool _wasLeader = false;
  bool _wasLast = false;
  final Map<String, bool> _wasOpponentAhead = <String, bool>{};
  final Map<String, int> _opponentOvertakeCooldownUntilMs = <String, int>{};
  final Set<String> _announcedFinishedIds = <String>{};
  final Set<String> _announcedAbandonedIds = <String>{};
  int _lastRankAnnouncementMs = 0;

  // Machine à états d'affichage (Affichage >= 3s -> Pause 2s -> Idle)
  SpeakerEvent? _currentEvent;
  int _currentUntilMs = 0;
  int _pauseUntilMs = 0;
  SpeakerEvent? _pendingEvent;

  RaceSpeakerEngine({
    this.displayDurationMs = defaultDisplayDurationMs,
    this.pauseDurationMs = defaultPauseDurationMs,
    this.pendingExpiryMs = defaultPendingExpiryMs,
    this.placementGapMeters = defaultPlacementGapMeters,
  });

  SpeakerEvent? get currentEvent => _currentEvent;
  SpeakerEvent? get pendingEvent => _pendingEvent;
  int get currentUntilMs => _currentUntilMs;
  int get pauseUntilMs => _pauseUntilMs;

  void reset() {
    _activeRaceId = '';
    _wasRacing = false;
    _announcedQuarter = false;
    _announcedHalf = false;
    _announcedThreeQuarters = false;
    _announcedLast100m = false;
    _confirmedRank = null;
    _wasLeader = false;
    _wasLast = false;
    _wasOpponentAhead.clear();
    _opponentOvertakeCooldownUntilMs.clear();
    _announcedFinishedIds.clear();
    _announcedAbandonedIds.clear();
    _lastRankAnnouncementMs = 0;
    _currentEvent = null;
    _currentUntilMs = 0;
    _pauseUntilMs = 0;
    _pendingEvent = null;
  }

  /// Met à jour la machine à états temporelle (fin d'affichage / fin de pause / promotion du candidat).
  /// Retourne `true` si `currentEvent` a changé.
  bool tick(int nowMs) {
    final before = _currentEvent;

    if (_currentEvent != null && nowMs >= _currentUntilMs) {
      _currentEvent = null;
      _pauseUntilMs = math.max(_pauseUntilMs, _currentUntilMs + pauseDurationMs);
    }

    if (_pendingEvent != null && nowMs - _pendingEvent!.createdAtMs > pendingExpiryMs) {
      _pendingEvent = null;
    }

    if (_currentEvent == null && nowMs >= _pauseUntilMs && _pendingEvent != null) {
      _currentEvent = _pendingEvent;
      _pendingEvent = null;
      _currentUntilMs = nowMs + displayDurationMs;
    }

    return !identical(before, _currentEvent);
  }

  /// Évalue un nouvel instantané de course et génère / priorise les annonces pertinentes.
  /// Retourne `true` si `currentEvent` a changé.
  bool ingest({
    required RaceSessionState session,
    required String myUserId,
    required int nowMs,
  }) {
    final before = _currentEvent;

    // Réinitialiser sur changement de course ou sortie de phase active
    if (session.raceId.isEmpty || session.phase != RacePhase.racing) {
      if (_wasRacing || _currentEvent != null || _pendingEvent != null) {
        reset();
      }
      return !identical(before, _currentEvent);
    }

    if (_activeRaceId != session.raceId) {
      reset();
      _activeRaceId = session.raceId;
    }
    _wasRacing = true;

    // Avancer d'abord l'horloge d'affichage / pause
    tick(nowMs);

    final targetDist = session.targetDistance;
    final myNorm = myUserId.trim().toLowerCase();

    // Dédupliquer et trier exactement comme le classement officiel
    final dedup = <String, LiveRacerMetric>{};
    for (final r in session.racers) {
      final k = r.userId.trim().toLowerCase();
      if (k.isEmpty) continue;
      final existing = dedup[k];
      if (existing == null || compareRacersForRanking(r, existing) < 0) {
        dedup[k] = r;
      }
    }
    final sorted = dedup.values.toList()..sort(compareRacersForRanking);
    if (sorted.isEmpty) {
      return !identical(before, _currentEvent);
    }

    final myIndex = myNorm.isNotEmpty
        ? sorted.indexWhere((r) => r.userId.trim().toLowerCase() == myNorm)
        : -1;
    final myRacer = myIndex >= 0 ? sorted[myIndex] : null;
    final myDist = myRacer != null
        ? math.max(myRacer.exactDist, myRacer.dist.toDouble())
        : session.myMetrics.totalDistance.toDouble();

    final candidates = <SpeakerEvent>[];

    // 1. Jalons de distance du joueur (1/4, 1/2, 3/4, 100m restants)
    if (!session.isSpectatorOnly && targetDist > 0 && myDist > 0) {
      final remainingM = targetDist - myDist;
      final progress = myDist / targetDist;

      if (!_announcedLast100m && targetDist >= 250 && remainingM <= 100.0 && remainingM > 5.0) {
        _announcedLast100m = true;
        // Marquer aussi les jalons précédents pour éviter un rappel tardif
        _announcedQuarter = true;
        _announcedHalf = true;
        _announcedThreeQuarters = true;
        candidates.add(
          SpeakerEvent(
            type: SpeakerEventType.last100m,
            priority: 95,
            tone: SpeakerEventTone.cyan,
            icon: '🔥',
            i18nKey: 'race_speaker_last_100m',
            createdAtMs: nowMs,
          ),
        );
      } else if (!_announcedThreeQuarters && targetDist >= 600 && progress >= 0.75 && remainingM > 115.0) {
        _announcedThreeQuarters = true;
        _announcedQuarter = true;
        _announcedHalf = true;
        candidates.add(
          SpeakerEvent(
            type: SpeakerEventType.threeQuarters,
            priority: 78,
            tone: SpeakerEventTone.cyan,
            icon: '📍',
            i18nKey: 'race_speaker_three_quarters',
            createdAtMs: nowMs,
          ),
        );
      } else if (!_announcedHalf && targetDist >= 200 && progress >= 0.50) {
        _announcedHalf = true;
        _announcedQuarter = true;
        candidates.add(
          SpeakerEvent(
            type: SpeakerEventType.halfway,
            priority: 82,
            tone: SpeakerEventTone.cyan,
            icon: '🏁',
            i18nKey: 'race_speaker_half',
            createdAtMs: nowMs,
          ),
        );
      } else if (!_announcedQuarter && targetDist >= 300 && progress >= 0.25) {
        _announcedQuarter = true;
        candidates.add(
          SpeakerEvent(
            type: SpeakerEventType.quarter,
            priority: 74,
            tone: SpeakerEventTone.cyan,
            icon: '🚣',
            i18nKey: 'race_speaker_quarter',
            createdAtMs: nowMs,
          ),
        );
      }
    }

    // 2. Arrivées et abandons des autres concurrents
    LiveRacerMetric? bestNewFinisher;
    int bestNewFinisherIdx = 1 << 30;
    LiveRacerMetric? firstNewAbandoned;

    for (var i = 0; i < sorted.length; i++) {
      final r = sorted[i];
      final key = r.userId.trim().toLowerCase();
      if (key.isEmpty || key == myNorm) continue;

      if (r.isFinished && !_announcedFinishedIds.contains(key)) {
        _announcedFinishedIds.add(key);
        if (i < bestNewFinisherIdx) {
          bestNewFinisherIdx = i;
          bestNewFinisher = r;
        }
      } else if (r.isAbandoned && !_announcedAbandonedIds.contains(key)) {
        _announcedAbandonedIds.add(key);
        firstNewAbandoned ??= r;
      }
    }

    if (bestNewFinisher != null) {
      final finishTime = formatLeaderboardDuration(bestNewFinisher.finishTimeSeconds);
      candidates.add(
        SpeakerEvent(
          type: SpeakerEventType.playerFinished,
          priority: bestNewFinisherIdx == 0 ? 94 : 88,
          tone: SpeakerEventTone.gold,
          icon: '🏁',
          i18nKey: 'race_speaker_finished',
          params: {
            'name': bestNewFinisher.displayName,
            'time': finishTime,
          },
          createdAtMs: nowMs,
        ),
      );
    }

    if (firstNewAbandoned != null) {
      candidates.add(
        SpeakerEvent(
          type: SpeakerEventType.playerAbandoned,
          priority: 72,
          tone: SpeakerEventTone.red,
          icon: '⚠️',
          i18nKey: 'race_speaker_abandoned',
          params: {'name': firstNewAbandoned.displayName},
          createdAtMs: nowMs,
        ),
      );
    }

    // 3. Position au classement & dépassements (après zone de départ >= 20m,
    // avec un écart confirmé d'au moins [placementGapMeters] = 10m)
    if (!session.isSpectatorOnly && myRacer != null && !myRacer.isAbandoned) {
      final activeSorted = sorted.where((r) => !r.isAbandoned).toList();
      final myActiveIdx = activeSorted
          .indexWhere((r) => r.userId.trim().toLowerCase() == myNorm);
      final myRank = myActiveIdx >= 0 ? myActiveIdx + 1 : myIndex + 1;
      final pastWarmup = myDist >= overtakeWarmupMeters;

      double distOf(LiveRacerMetric r) =>
          math.max(r.exactDist, r.dist.toDouble());

      // Dépassements directs (uniquement si les deux bateaux sont actifs,
      // pastWarmup, et écart >= 10m pour éviter les annonces trop réactives)
      LiveRacerMetric? overtookOpp;
      LiveRacerMetric? overtakenByOpp;
      for (var i = 0; i < activeSorted.length; i++) {
        final r = activeSorted[i];
        final key = r.userId.trim().toLowerCase();
        if (key.isEmpty || key == myNorm) continue;

        final isNowAhead = myActiveIdx >= 0 ? i < myActiveIdx : i < myIndex;
        final prevAhead = _wasOpponentAhead[key];
        final distGap = (distOf(r) - myDist).abs();

        if (prevAhead == null) {
          _wasOpponentAhead[key] = isNowAhead;
        } else if (prevAhead != isNowAhead) {
          // Ne confirmer et n'annoncer un dépassement qu'à partir de >= 10m d'écart
          if (distGap >= placementGapMeters) {
            _wasOpponentAhead[key] = isNowAhead;
            final cooldownUntil = _opponentOvertakeCooldownUntilMs[key] ?? 0;
            if (pastWarmup && nowMs >= cooldownUntil) {
              _opponentOvertakeCooldownUntilMs[key] =
                  nowMs + defaultOpponentOvertakeCooldownMs;
              if (prevAhead && !isNowAhead) {
                overtookOpp ??= r;
              } else if (!prevAhead && isNowAhead) {
                overtakenByOpp ??= r;
              }
            }
          }
        }
      }

      if (overtookOpp != null) {
        candidates.add(
          SpeakerEvent(
            type: SpeakerEventType.overtook,
            priority: 76,
            tone: SpeakerEventTone.green,
            icon: '⬆️',
            i18nKey: 'race_speaker_overtook',
            params: {'name': overtookOpp.displayName},
            createdAtMs: nowMs,
          ),
        );
      } else if (overtakenByOpp != null) {
        candidates.add(
          SpeakerEvent(
            type: SpeakerEventType.overtakenBy,
            priority: 75,
            tone: SpeakerEventTone.orange,
            icon: '⬇️',
            i18nKey: 'race_speaker_overtaken',
            params: {'name': overtakenByOpp.displayName},
            createdAtMs: nowMs,
          ),
        );
      }

      // Changements clés de rang (Leader, 2e, Podium 3e, Dernier)
      // Tous soumis à un écart confirmé >= 10m avec le concurrent frontalier
      if (activeSorted.length >= 2 && myActiveIdx >= 0) {
        final activeTotal = activeSorted.length;
        final isNowLeader = myRank == 1;
        final isNowLast = activeTotal >= 3 && myRank == activeTotal;

        // Initialisation du rang de référence sans déclencher de fausse annonce
        if (_confirmedRank == null && !isNowLeader && !isNowLast) {
          _confirmedRank = myRank;
        }

        // Hystérésis >= 10m pour réinitialiser les états leader / dernier
        if (_wasLeader && !isNowLeader) {
          final gapBehindLeader = distOf(activeSorted.first) - myDist;
          if (gapBehindLeader >= placementGapMeters) {
            _wasLeader = false;
          }
        }
        if (_wasLast && !isNowLast) {
          final gapAheadOfLast = myDist - distOf(activeSorted.last);
          if (gapAheadOfLast >= placementGapMeters) {
            _wasLast = false;
          }
        }

        final isRankConfirmed = _isRankTransitionConfirmed(
          myRank: myRank,
          previousConfirmedRank: _confirmedRank,
          myDist: myDist,
          activeSorted: activeSorted,
        );

        if (pastWarmup && isRankConfirmed) {
          final canAnnounceRank = _lastRankAnnouncementMs == 0 ||
              (nowMs - _lastRankAnnouncementMs) >= defaultRankEventCooldownMs;
          final prevRank = _confirmedRank;

          if (isNowLeader && !_wasLeader && canAnnounceRank) {
            _lastRankAnnouncementMs = nowMs;
            _wasLeader = true;
            _confirmedRank = 1;
            candidates.add(
              SpeakerEvent(
                type: SpeakerEventType.leader,
                priority: 90,
                tone: SpeakerEventTone.gold,
                icon: '👑',
                i18nKey: 'race_speaker_leader',
                createdAtMs: nowMs,
              ),
            );
          } else if (myRank == 2 &&
              prevRank != null &&
              prevRank != 2 &&
              canAnnounceRank) {
            _lastRankAnnouncementMs = nowMs;
            _confirmedRank = 2;
            candidates.add(
              SpeakerEvent(
                type: SpeakerEventType.rankSecond,
                priority: 84,
                tone: SpeakerEventTone.gold,
                icon: '🥈',
                i18nKey: 'race_speaker_rank_2',
                createdAtMs: nowMs,
              ),
            );
          } else if (myRank == 3 &&
              activeTotal >= 4 &&
              prevRank != null &&
              prevRank > 3 &&
              canAnnounceRank) {
            _lastRankAnnouncementMs = nowMs;
            _confirmedRank = 3;
            candidates.add(
              SpeakerEvent(
                type: SpeakerEventType.podium,
                priority: 83,
                tone: SpeakerEventTone.gold,
                icon: '🏅',
                i18nKey: 'race_speaker_podium',
                params: {'rank': myRank},
                createdAtMs: nowMs,
              ),
            );
          } else if (isNowLast && !_wasLast && canAnnounceRank) {
            _lastRankAnnouncementMs = nowMs;
            _wasLast = true;
            _confirmedRank = myRank;
            candidates.add(
              SpeakerEvent(
                type: SpeakerEventType.lastPlace,
                priority: 70,
                tone: SpeakerEventTone.orange,
                icon: '💪',
                i18nKey: 'race_speaker_last',
                createdAtMs: nowMs,
              ),
            );
          } else if (prevRank == null || prevRank != myRank) {
            // Met à jour le rang confirmé même pour les rangs intermédiaires (ex. 5e -> 4e)
            // ou pendant le cooldown, uniquement lorsque l'écart >= 10m est atteint.
            _confirmedRank = myRank;
            if (isNowLeader) _wasLeader = true;
            if (isNowLast) _wasLast = true;
          }
        }
      }
    }

    // 4. Sélection stricte anti-cascade : un seul gagnant (priorité maximale)
    if (candidates.isNotEmpty) {
      candidates.sort((a, b) => b.priority.compareTo(a.priority));
      final best = candidates.first;
      _offer(best, nowMs);
    }

    return !identical(before, _currentEvent);
  }

  bool _isRankTransitionConfirmed({
    required int myRank,
    required int? previousConfirmedRank,
    required double myDist,
    required List<LiveRacerMetric> activeSorted,
  }) {
    final activeCount = activeSorted.length;
    if (activeCount < 2 || myRank < 1 || myRank > activeCount) return false;

    double distOf(LiveRacerMetric r) =>
        math.max(r.exactDist, r.dist.toDouble());

    if (myRank == 1) {
      // Leader confirmé uniquement avec >= 10m d'avance sur le 2e
      return (myDist - distOf(activeSorted[1])) >= placementGapMeters;
    }
    if (myRank == activeCount) {
      // Dernière place (ou 2e en duel 1v1) confirmée uniquement avec >= 10m de retard sur le bateau devant
      return (distOf(activeSorted[activeCount - 2]) - myDist) >=
          placementGapMeters;
    }

    if (previousConfirmedRank == null || previousConfirmedRank == myRank) {
      return false;
    }
    if (myRank < previousConfirmedRank) {
      // Gain de place (ex. 3e -> 2e, 4e -> 3e podium) : au moins 10m d'avance sur le bateau juste derrière
      return (myDist - distOf(activeSorted[myRank])) >= placementGapMeters;
    }
    // Perte de place (ex. 1er -> 2e, 2e -> 3e) : au moins 10m de retard sur le bateau juste devant
    return (distOf(activeSorted[myRank - 2]) - myDist) >= placementGapMeters;
  }

  void _offer(SpeakerEvent candidate, int nowMs) {
    // Si rien n'est affiché et qu'on n'est plus en pause de 2s : affichage immédiat pour >= 3s
    if (_currentEvent == null && nowMs >= _pauseUntilMs) {
      _currentEvent = candidate;
      _currentUntilMs = nowMs + displayDurationMs;
      _pendingEvent = null;
      return;
    }
    // Sinon, remplacer le candidat en attente uniquement si plus important (ou à priorité égale si plus récent)
    if (_pendingEvent == null || candidate.priority >= _pendingEvent!.priority) {
      _pendingEvent = candidate;
    }
  }
}

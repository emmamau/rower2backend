import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/i18n_service.dart';
import '../controllers/race_controller.dart';
import '../models/race_session_state.dart';
import '../models/live_racer_metric.dart';
import 'regatta_floating_leaderboard.dart';
import '../../friends/widgets/post_race_add_friend_button.dart';

const Set<String> _abandonedStatuses = {
  'abandoned',
  'dnf',
  'out_of_time',
  'quit',
  'cancelled',
};

const Set<String> _finishedStatuses = {
  'finished',
  'completed',
};

bool isPodiumStatusAbandoned(String? status) {
  return _abandonedStatuses.contains((status ?? '').trim().toLowerCase());
}

bool isPodiumStatusFinished({
  String? status,
  required num distance,
  required int targetDistance,
  bool isEstimated = false,
  int? elapsedTimeSeconds,
}) {
  if (isPodiumStatusAbandoned(status)) return false;
  final norm = (status ?? '').trim().toLowerCase();
  if (_finishedStatuses.contains(norm)) return true;
  if (isEstimated && (elapsedTimeSeconds ?? 0) > 0) return true;
  return targetDistance > 0 && distance.isFinite && distance >= targetDistance;
}

/// Entrée unifiée (officielle + flux live WebSocket) pour le classement de fin de course.
class PodiumLeaderboardEntry {
  final String userId;
  final String displayName;
  final bool isBot;
  final bool isSimulated;
  final bool isMe;
  final bool isFinished;
  final bool isAbandoned;
  final bool isEstimated;
  final int distance;
  final double exactDistance;
  final int? elapsedTimeSeconds;
  final int? finishedAtMs;
  final int points;
  final int? officialPosition;
  final int? avgPaceSeconds;

  const PodiumLeaderboardEntry({
    required this.userId,
    required this.displayName,
    required this.isBot,
    this.isSimulated = false,
    required this.isMe,
    required this.isFinished,
    required this.isAbandoned,
    this.isEstimated = false,
    required this.distance,
    required this.exactDistance,
    this.elapsedTimeSeconds,
    this.finishedAtMs,
    this.points = 0,
    this.officialPosition,
    this.avgPaceSeconds,
  });
}

int _safeIntVal(dynamic value, [int fallback = 0]) {
  if (value is num && value.isFinite) return value.toInt();
  return fallback;
}

double _safeDoubleVal(dynamic value, [double fallback = 0.0]) {
  if (value is num && value.isFinite) return value.toDouble();
  return fallback;
}

int? _extractOfficialElapsedSeconds(Map<String, dynamic> entry) {
  final raw = entry['elapsedTime'];
  if (raw is num && raw.isFinite && raw > 0) {
    return raw.toInt();
  }
  final parsed = parseDurationStringToSeconds(
    entry['formattedDuration']?.toString() ?? entry['chrono']?.toString(),
  );
  return parsed > 0 ? parsed : null;
}

int? _extractOfficialAvgPaceSeconds(Map<String, dynamic> entry) {
  final raw = entry['avgPaceSec'];
  if (raw is num && raw.isFinite && raw > 0 && raw < 1800) {
    return raw.round();
  }
  final parsed = parseDurationStringToSeconds(
    entry['avgPace']?.toString().replaceAll('/500m', ''),
  );
  return (parsed > 0 && parsed < 1800) ? parsed : null;
}

/// Comparateur canonique aligné sur `compareRacersForRanking` du front web :
/// 1. Non-abandonnés avant abandonnés (DNF)
/// 2. Arrivés avant en course
/// 3. Parmi les arrivés : temps final croissant (`elapsedTimeSeconds` puis `finishedAtMs` puis `officialPosition`)
/// 4. Sinon : distance décroissante
int comparePodiumEntries(PodiumLeaderboardEntry a, PodiumLeaderboardEntry b) {
  if (a.isAbandoned != b.isAbandoned) {
    return a.isAbandoned ? 1 : -1;
  }
  if (a.isFinished != b.isFinished) {
    return a.isFinished ? -1 : 1;
  }
  if (a.isFinished && b.isFinished) {
    final ta = (a.elapsedTimeSeconds ?? 0) > 0 ? a.elapsedTimeSeconds! : 0;
    final tb = (b.elapsedTimeSeconds ?? 0) > 0 ? b.elapsedTimeSeconds! : 0;
    final fa = (a.finishedAtMs ?? 0) > 0 ? a.finishedAtMs! : 0;
    final fb = (b.finishedAtMs ?? 0) > 0 ? b.finishedAtMs! : 0;

    if (ta > 0 && tb > 0 && ta != tb) return ta.compareTo(tb);
    if (fa > 0 && fb > 0 && fa != fb) return fa.compareTo(fb);
    if ((ta > 0) != (tb > 0)) return ta > 0 ? -1 : 1;
    if ((fa > 0) != (fb > 0)) return fa > 0 ? -1 : 1;

    final pa = a.officialPosition ?? 0;
    final pb = b.officialPosition ?? 0;
    if (pa > 0 && pb > 0 && pa != pb) return pa.compareTo(pb);
  }
  return b.exactDistance.compareTo(a.exactDistance);
}

/// Indique si au moins un concurrent humain est encore en course (non arrivé et non abandonné).
/// - S'il ne reste que des bots derrière : retourne `false` (course terminée immédiatement).
/// - S'il reste des humains en cours (et que l'organisateur n'a pas stoppé la course) : retourne `true`.
bool hasRemainingHumanCompetitors(
  List<PodiumLeaderboardEntry> entries, {
  bool isRaceStoppedByOrganizer = false,
}) {
  if (isRaceStoppedByOrganizer) return false;
  return entries.any((e) => !e.isBot && !e.isFinished && !e.isAbandoned);
}

/// Construit et trie la liste dynamique des concurrents en fusionnant :
/// - `sessionState.finalLeaderboard` (données officielles serveur : temps final, points, bots extrapolés)
/// - `sessionState.racers` (flux WebSocket temps réel : progression en direct, arrivées et abandons)
List<PodiumLeaderboardEntry> buildDynamicPodiumEntries(RaceSessionState sessionState) {
  final targetDist = sessionState.targetDistance > 0 ? sessionState.targetDistance : 0;
  final normalizedMyId = sessionState.myUserId.trim().toLowerCase();

  final officialById = <String, Map<String, dynamic>>{};
  final orderedKeys = <String>[];

  for (var i = 0; i < sessionState.finalLeaderboard.length; i++) {
    final entry = sessionState.finalLeaderboard[i];
    final rawUid = entry['userId']?.toString().trim() ?? '';
    final key = rawUid.isNotEmpty ? rawUid.toLowerCase() : '__official_$i';
    if (!officialById.containsKey(key)) {
      officialById[key] = entry;
      orderedKeys.add(key);
    }
  }

  final liveById = <String, LiveRacerMetric>{};
  for (var i = 0; i < sessionState.racers.length; i++) {
    final racer = sessionState.racers[i];
    final rawUid = racer.userId.trim();
    final key = rawUid.isNotEmpty ? rawUid.toLowerCase() : '__live_$i';
    final existing = liveById[key];
    if (existing == null || compareRacersForRanking(racer, existing) < 0) {
      liveById[key] = racer;
    }
    if (!orderedKeys.contains(key)) {
      orderedKeys.add(key);
    }
  }

  final entries = <PodiumLeaderboardEntry>[];

  for (final key in orderedKeys) {
    final official = officialById[key];
    final live = liveById[key];

    if (official == null && live == null) continue;

    final uid = (official?['userId']?.toString().trim().isNotEmpty == true)
        ? official!['userId'].toString().trim()
        : (live?.userId.trim() ?? '');
    final uidLower = uid.toLowerCase();

    final isMe = (normalizedMyId.isNotEmpty && uidLower == normalizedMyId) ||
        (live != null && live.isMe && normalizedMyId.isEmpty);
    final isBot = (official?['isBot'] == true) ||
        (live?.isBot == true) ||
        uidLower.startsWith('bot_');
    final isSimulated =
        (official?['isSimulated'] == true) ||
        (official?['is_simulated'] == true);
    final isEstimated = official?['isEstimated'] == true;

    final displayName = (official?['userName']?.toString().trim().isNotEmpty == true)
        ? official!['userName'].toString().trim()
        : ((official?['name']?.toString().trim().isNotEmpty == true)
            ? official!['name'].toString().trim()
            : ((live?.displayName.trim().isNotEmpty == true)
                ? live!.displayName.trim()
                : uid));

    final officialStatus = official?['status']?.toString();
    final officialDist = official != null
        ? _safeDoubleVal(official['netDistance'] ?? official['distance'])
        : 0.0;
    final officialElapsed = official != null ? _extractOfficialElapsedSeconds(official) : null;
    final officialPos = official != null ? _safeIntVal(official['position']) : 0;
    final officialPts = official != null
        ? _safeIntVal(official['points'] ?? official['pointsEarned'])
        : 0;
    final localFallbackPts =
        (isMe && !isSimulated && sessionState.pointsEarned > 0)
            ? sessionState.pointsEarned
            : 0;
    final officialAvgPace = official != null ? _extractOfficialAvgPaceSeconds(official) : null;

    final liveStatus = live?.status;
    final liveDist = live?.exactDist ?? 0.0;
    final liveElapsed = (live?.finishTimeSeconds ?? 0) > 0 ? live!.finishTimeSeconds : null;

    final officialAbandoned = official != null && isPodiumStatusAbandoned(officialStatus);
    final liveAbandoned = live != null && isPodiumStatusAbandoned(liveStatus);

    final officialFinished = official != null &&
        isPodiumStatusFinished(
          status: officialStatus,
          distance: officialDist,
          targetDistance: targetDist,
          isEstimated: isEstimated,
          elapsedTimeSeconds: officialElapsed,
        );
    final liveFinished = live != null &&
        isPodiumStatusFinished(
          status: liveStatus,
          distance: liveDist,
          targetDistance: targetDist,
          elapsedTimeSeconds: liveElapsed,
        );

    final bool resolvedFinished;
    final bool resolvedAbandoned;
    final int? resolvedElapsed;
    final double resolvedExactDist;
    final int resolvedPoints;

    if (officialFinished) {
      resolvedFinished = true;
      resolvedAbandoned = false;
      resolvedElapsed = officialElapsed ?? liveElapsed;
      final maxDist = math.max(officialDist, liveDist);
      resolvedExactDist = targetDist > 0 ? math.max(targetDist.toDouble(), maxDist) : maxDist;
      resolvedPoints = isSimulated
          ? 0
          : (officialPts > 0 ? officialPts : localFallbackPts);
    } else if (liveFinished) {
      resolvedFinished = true;
      resolvedAbandoned = false;
      resolvedElapsed = liveElapsed ?? officialElapsed;
      final maxDist = math.max(liveDist, officialDist);
      resolvedExactDist = targetDist > 0 ? math.max(targetDist.toDouble(), maxDist) : maxDist;
      resolvedPoints = isSimulated
          ? 0
          : (officialPts > 0 ? officialPts : localFallbackPts);
    } else if (liveAbandoned || officialAbandoned) {
      resolvedFinished = false;
      resolvedAbandoned = true;
      // Ne jamais afficher un chrono d'arrivée pour un abandon (DNF)
      resolvedElapsed = null;
      resolvedExactDist = math.max(liveDist, officialDist);
      resolvedPoints = 0;
    } else {
      // Encore en course : distance dynamique en temps réel, AUCUN temps final
      resolvedFinished = false;
      resolvedAbandoned = false;
      resolvedElapsed = null;
      resolvedExactDist = live != null ? liveDist : officialDist;
      resolvedPoints = 0;
    }

    entries.add(
      PodiumLeaderboardEntry(
        userId: uid,
        displayName: displayName,
        isBot: isBot,
        isSimulated: isSimulated,
        isMe: isMe,
        isFinished: resolvedFinished,
        isAbandoned: resolvedAbandoned,
        isEstimated: isEstimated,
        distance: resolvedExactDist.round(),
        exactDistance: resolvedExactDist,
        elapsedTimeSeconds: resolvedElapsed,
        finishedAtMs: live?.finishedAtMs,
        points: resolvedPoints,
        officialPosition: officialPos > 0 ? officialPos : null,
        avgPaceSeconds: officialAvgPace,
      ),
    );
  }

  entries.sort(comparePodiumEntries);
  return entries;
}

/// Valeur principale alignée sur `formatLeaderboardPrimaryValue` du front web :
/// - `DNF` si abandonné
/// - Temps final (`mm:ss` ou `hh:mm:ss`, sinon `--:--`) si arrivé
/// - Distance parcourue (`2182m`) si encore en course (jamais de temps final)
String formatPodiumPrimaryValue(PodiumLeaderboardEntry entry) {
  if (entry.isAbandoned) return 'DNF';
  if (entry.isFinished) {
    return formatLeaderboardDuration(entry.elapsedTimeSeconds);
  }
  return '${entry.distance}m';
}

/// Statut / écart affiché dans la colonne de droite, aligné sur le front web :
/// - Abandonné : libellé i18n `Abandonné` / `Abandoned`
/// - 1er arrivé : libellé i18n `Vainqueur` / `Winner`
/// - 1er non arrivé : libellé i18n `Leader`
/// - Arrivé (2e+) : écart de temps (`+4s`, `+1:15`, ou `--`)
/// - Encore en course : écart de distance (`-2818m`)
String formatPodiumGapOrStatus({
  required PodiumLeaderboardEntry entry,
  required PodiumLeaderboardEntry leader,
  required int index,
  required String winnerLabel,
  required String leaderLabel,
  required String abandonedLabel,
}) {
  if (entry.isAbandoned) return abandonedLabel;
  if (index == 0) {
    return entry.isFinished ? winnerLabel : leaderLabel;
  }
  if (entry.isFinished) {
    final leaderTime = leader.elapsedTimeSeconds;
    final entryTime = entry.elapsedTimeSeconds;
    if (leader.isFinished &&
        leaderTime != null &&
        leaderTime > 0 &&
        entryTime != null &&
        entryTime > 0) {
      return formatLeaderboardTimeGap(entryTime - leaderTime);
    }
    return '--';
  }
  final distDiff = (leader.distance - entry.distance).clamp(0, 1 << 30);
  if (distDiff <= 0) return leaderLabel;
  return '-${distDiff}m';
}

/// Modal de fin de course avec podium, classement dynamique aligné sur le front web,
/// statistiques sécurisées (aucun NaN) et gain de points de ligue (+XX pts).
class PodiumFinishModal extends ConsumerWidget {
  final RaceSessionState sessionState;
  final VoidCallback onQuit;

  /// `null` quand aucun coup de rame n'a été enregistré : le bouton est masqué.
  final VoidCallback? onShowCharts;

  const PodiumFinishModal({
    super.key,
    required this.sessionState,
    required this.onQuit,
    this.onShowCharts,
  });

  String _formatPace(int paceSeconds) {
    if (paceSeconds <= 0 || paceSeconds >= 3600) return '--:--';
    final m = paceSeconds ~/ 60;
    final s = paceSeconds % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}/500m';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);

    final entries = buildDynamicPodiumEntries(sessionState);
    final isDynamicLive = hasRemainingHumanCompetitors(
      entries,
      isRaceStoppedByOrganizer: sessionState.isRaceStoppedByOrganizer,
    );

    final isDnf = sessionState.isDnf;
    final normalizedMyId = sessionState.myUserId.trim().toLowerCase();

    int resolvedRank = sessionState.myRank > 0 ? sessionState.myRank : 1;
    int resolvedTotal = entries.isNotEmpty
        ? entries.length
        : (sessionState.totalRacers > 0 ? sessionState.totalRacers : 1);
    int resolvedElapsed = sessionState.elapsedTimeSeconds;
    int resolvedDist = (isDnf || sessionState.isRaceStoppedByOrganizer)
        ? (sessionState.myMetrics.totalDistance > 0
            ? sessionState.myMetrics.totalDistance
            : 0)
        : (sessionState.targetDistance > 0
            ? sessionState.targetDistance
            : sessionState.myMetrics.totalDistance);
    int resolvedAvgPace = sessionState.myMetrics.avgPace;
    int resolvedPoints = sessionState.pointsEarned;

    if (entries.isNotEmpty) {
      final myIdx = entries.indexWhere(
        (e) =>
            (normalizedMyId.isNotEmpty &&
                e.userId.trim().toLowerCase() == normalizedMyId) ||
            e.isMe,
      );
      if (myIdx >= 0) {
        final me = entries[myIdx];
        resolvedRank = myIdx + 1;
        if ((me.elapsedTimeSeconds ?? 0) > 0) {
          resolvedElapsed = me.elapsedTimeSeconds!;
        }
        if (me.distance > 0) {
          resolvedDist = me.distance;
        }
        if ((me.avgPaceSeconds ?? 0) > 0 && me.avgPaceSeconds! < 1800) {
          resolvedAvgPace = me.avgPaceSeconds!;
        }
        if (me.points > 0) {
          resolvedPoints = me.points;
        }
      }
    }

    resolvedAvgPace = computeEffectiveAvgPaceSeconds(
      elapsedSeconds: resolvedElapsed,
      distanceMeters: resolvedDist,
      fallbackAvgPace: resolvedAvgPace,
    );

    final titleText = isDnf
        ? i18n.t('race_podium_dnf')
        : (sessionState.isRaceStoppedByOrganizer
            ? i18n.t('race_podium_stopped')
            : i18n.t('race_podium_finished'));

    final winnerLabel = i18n.t('race_podium_winner');
    final leaderLabel = i18n.t('race_podium_leader');
    final abandonedLabel = i18n.t('race_podium_abandoned');
    final leader = entries.isNotEmpty ? entries.first : null;

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 520),
        decoration: BoxDecoration(
          color: const Color(0xFF1E2638),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.cyanAccent.withOpacity(0.4), width: 1.5),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.6),
              blurRadius: 25,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // En-tête fixe : Titre & Badge + Croix de fermeture (sans troncature)
            Row(
              children: [
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.center,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          isDnf ? Icons.flag_outlined : Icons.emoji_events,
                          color: isDnf ? Colors.redAccent : Colors.amberAccent,
                          size: 24,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          titleText,
                          maxLines: 1,
                          softWrap: false,
                          style: TextStyle(
                            color: isDnf ? Colors.redAccent : Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 0.8,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  onPressed: onQuit,
                  icon: const Icon(Icons.close, color: Colors.white70),
                  tooltip: i18n.t('race_podium_return_home'),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // Zone centrale scrollable : Classement + Bilan Joueur
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (entries.isNotEmpty) ...[
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            i18n.t('race_podium_leaderboard_title'),
                            maxLines: 1,
                            softWrap: false,
                            style: const TextStyle(
                              color: Colors.white54,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.5,
                            ),
                          ),
                          if (isDynamicLive) ...[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: Colors.cyanAccent.withOpacity(0.14),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: Colors.cyanAccent.withOpacity(0.45),
                                ),
                              ),
                              child: Text(
                                i18n.t('race_podium_in_progress'),
                                maxLines: 1,
                                softWrap: false,
                                style: const TextStyle(
                                  color: Colors.cyanAccent,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 10),
                      Container(
                        decoration: BoxDecoration(
                          color: const Color(0xFF141A28),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.white10),
                        ),
                        child: ListView.separated(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          itemCount: entries.length,
                          separatorBuilder: (_, __) =>
                              const Divider(color: Colors.white10, height: 1),
                          itemBuilder: (context, index) {
                            final entry = entries[index];
                            final rank = index + 1;
                            final primaryStr = formatPodiumPrimaryValue(entry);
                            final gapStr = leader != null
                                ? formatPodiumGapOrStatus(
                                    entry: entry,
                                    leader: leader,
                                    index: index,
                                    winnerLabel: winnerLabel,
                                    leaderLabel: leaderLabel,
                                    abandonedLabel: abandonedLabel,
                                  )
                                : '';

                            Color rankColor = Colors.white70;
                            if (entry.isAbandoned) {
                              rankColor = Colors.redAccent;
                            } else if (rank == 1) {
                              rankColor = Colors.amber;
                            } else if (rank == 2) {
                              rankColor = const Color(0xFFC0C0C0);
                            } else if (rank == 3) {
                              rankColor = const Color(0xFFCD7F32);
                            }

                            final Color primaryColor = entry.isAbandoned
                                ? Colors.redAccent
                                : (entry.isFinished ? Colors.white : Colors.cyanAccent);

                            final Color gapColor = entry.isAbandoned
                                ? Colors.redAccent.withOpacity(0.9)
                                : (index == 0 && entry.isFinished
                                    ? Colors.amberAccent
                                    : Colors.white60);

                            return Container(
                              color: entry.isMe
                                  ? Colors.cyanAccent.withOpacity(0.12)
                                  : Colors.transparent,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                              child: Row(
                                children: [
                                  ConstrainedBox(
                                    constraints: const BoxConstraints(minWidth: 26),
                                    child: Text(
                                      entry.isAbandoned ? '—' : '#$rank',
                                      maxLines: 1,
                                      softWrap: false,
                                      style: TextStyle(
                                        color: rankColor,
                                        fontWeight: FontWeight.w900,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  if (entry.isBot)
                                    const Padding(
                                      padding: EdgeInsets.only(right: 4),
                                      child: Text('🤖', style: TextStyle(fontSize: 12)),
                                    ),
                                  if (entry.isSimulated)
                                    Container(
                                      margin: const EdgeInsets.only(right: 4),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 4,
                                        vertical: 1,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.orangeAccent.withOpacity(0.18),
                                        borderRadius: BorderRadius.circular(4),
                                        border: Border.all(
                                          color: Colors.orangeAccent.withOpacity(0.7),
                                          width: 0.8,
                                        ),
                                      ),
                                      child: const Text(
                                        'TEST',
                                        maxLines: 1,
                                        softWrap: false,
                                        style: TextStyle(
                                          color: Colors.orangeAccent,
                                          fontWeight: FontWeight.w800,
                                          fontSize: 9,
                                          letterSpacing: 0.4,
                                        ),
                                      ),
                                    ),
                                  Expanded(
                                    child: Text(
                                      entry.displayName,
                                      maxLines: 1,
                                      softWrap: false,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: entry.isAbandoned
                                            ? Colors.white54
                                            : (entry.isMe
                                                ? Colors.cyanAccent
                                                : Colors.white),
                                        fontWeight: entry.isMe
                                            ? FontWeight.w900
                                            : FontWeight.w600,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    primaryStr,
                                    maxLines: 1,
                                    softWrap: false,
                                    style: TextStyle(
                                      color: primaryColor,
                                      fontFamily: 'monospace',
                                      fontWeight: FontWeight.w700,
                                      fontSize: 12,
                                    ),
                                  ),
                                  if (gapStr.isNotEmpty) ...[
                                    const SizedBox(width: 8),
                                    Text(
                                      gapStr,
                                      maxLines: 1,
                                      softWrap: false,
                                      textAlign: TextAlign.right,
                                      style: TextStyle(
                                        color: gapColor,
                                        fontFamily: 'monospace',
                                        fontWeight: (index == 0 && entry.isFinished) ||
                                                entry.isAbandoned
                                            ? FontWeight.w700
                                            : FontWeight.w500,
                                        fontSize: 11,
                                      ),
                                    ),
                                  ],
                                  if (entry.isFinished &&
                                      !entry.isAbandoned &&
                                      (entry.points > 0 || entry.isSimulated)) ...[
                                    const SizedBox(width: 6),
                                    Text(
                                      entry.points > 0 ? '+${entry.points}p' : '0p',
                                      maxLines: 1,
                                      softWrap: false,
                                      style: TextStyle(
                                        color: entry.points > 0
                                            ? Colors.amberAccent
                                            : Colors.white38,
                                        fontWeight: FontWeight.w800,
                                        fontSize: 11,
                                      ),
                                    ),
                                  ],
                                  if (!entry.isMe &&
                                      !entry.isBot &&
                                      entry.userId.isNotEmpty)
                                    PostRaceAddFriendButton(
                                      targetUserId: entry.userId,
                                    ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],

                    if (onShowCharts != null) ...[
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          onPressed: onShowCharts,
                          icon: const Icon(Icons.show_chart),
                          label: Text(i18n.t('race_charts_button')),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.cyanAccent,
                            side: const BorderSide(color: Colors.cyanAccent),
                            minimumSize: const Size(double.infinity, 44),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],

                    // Bilan Joueur Local
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFF141A28),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.white10),
                      ),
                      child: Wrap(
                        alignment: WrapAlignment.spaceEvenly,
                        runAlignment: WrapAlignment.center,
                        spacing: 12,
                        runSpacing: 10,
                        children: [
                          _MetricStat(
                            label: i18n.t('race_podium_rank_label'),
                            value: isDnf
                                ? 'DNF'
                                : (resolvedTotal > 0
                                    ? '$resolvedRank / $resolvedTotal'
                                    : '$resolvedRank'),
                            color: isDnf ? Colors.redAccent : Colors.cyanAccent,
                          ),
                          _MetricStat(
                            label: i18n.t('race_metric_chrono'),
                            value: formatLeaderboardDuration(resolvedElapsed),
                            color: Colors.white,
                          ),
                          _MetricStat(
                            label: i18n.t('race_podium_avg_pace_label'),
                            value: _formatPace(resolvedAvgPace),
                            color: Colors.white,
                          ),
                          if (resolvedPoints > 0)
                            _MetricStat(
                              label: i18n.t('race_metric_points'),
                              value: '+$resolvedPoints',
                              color: Colors.amberAccent,
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Bouton Quitter / Retour Salon (fixe en bas)
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: onQuit,
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.cyanAccent,
                  foregroundColor: Colors.black,
                  minimumSize: const Size(double.infinity, 48),
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  elevation: 4,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: Text(
                  i18n.t('race_podium_return_home'),
                  maxLines: 1,
                  softWrap: false,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1.0,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MetricStat extends StatelessWidget {
  final String label;
  final String value;
  final Color color;

  const _MetricStat({
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(
          label,
          maxLines: 1,
          softWrap: false,
          style: const TextStyle(
            color: Colors.white54,
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.0,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          value,
          maxLines: 1,
          softWrap: false,
          style: TextStyle(
            color: color,
            fontSize: 17,
            fontWeight: FontWeight.w900,
            fontFamily: 'monospace',
          ),
        ),
      ],
    );
  }
}

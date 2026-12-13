import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/i18n_service.dart';
import '../models/race_session_state.dart';
import '../models/live_racer_metric.dart';

/// Modal de fin de course avec podium, statistiques sécurisées (aucun NaN)
/// et gain de points de ligue (+XX pts).
class PodiumFinishModal extends ConsumerWidget {
  final RaceSessionState sessionState;
  final VoidCallback onQuit;

  const PodiumFinishModal({
    super.key,
    required this.sessionState,
    required this.onQuit,
  });

  int _safeInt(dynamic value, [int fallback = 0]) {
    if (value is num && value.isFinite) return value.toInt();
    return fallback;
  }

  String _formatDuration(int seconds) {
    if (seconds <= 0) return '--:--';
    final m = seconds ~/ 60;
    final s = seconds % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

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
    final racers = List<LiveRacerMetric>.from(sessionState.leaderboard);
    // Trier par rang croissant ou distance décroissante
    racers.sort((a, b) {
      if (a.isFinished && !b.isFinished) return -1;
      if (!a.isFinished && b.isFinished) return 1;
      return b.distance.compareTo(a.distance);
    });

    final myRank = sessionState.myRank;
    final totalRacers = sessionState.totalRacers;
    final isDnf = sessionState.isDnf;
    final hasOfficialBoard = sessionState.finalLeaderboard.isNotEmpty;

    final titleText = isDnf
        ? i18n.t('race_podium_dnf')
        : (sessionState.isRaceStoppedByOrganizer
            ? i18n.t('race_podium_stopped')
            : i18n.t('race_podium_finished'));

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 500),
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
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // En-tête fixe : Titre & Badge + Croix de fermeture
            Row(
              children: [
                const SizedBox(width: 36),
                Expanded(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        isDnf ? Icons.flag_outlined : Icons.emoji_events,
                        color: isDnf ? Colors.redAccent : Colors.amberAccent,
                        size: 28,
                      ),
                      const SizedBox(width: 10),
                      Flexible(
                        child: Text(
                          titleText,
                          style: TextStyle(
                            color: isDnf ? Colors.redAccent : Colors.white,
                            fontSize: 20,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 1.2,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: onQuit,
                  icon: const Icon(Icons.close, color: Colors.white70),
                  tooltip: i18n.t('race_podium_return_home'),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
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
                    // Classement complet (officiel si disponible, sinon temps réel)
                    if (hasOfficialBoard || racers.isNotEmpty) ...[
                      Text(
                        i18n.t('race_podium_leaderboard_title'),
                        style: const TextStyle(
                          color: Colors.white54,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.5,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Container(
                        decoration: BoxDecoration(
                          color: const Color(0xFF141A28),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.white10),
                        ),
                        child: hasOfficialBoard
                            ? ListView.separated(
                                shrinkWrap: true,
                                physics: const NeverScrollableScrollPhysics(),
                                padding: const EdgeInsets.symmetric(vertical: 6),
                        itemCount: sessionState.finalLeaderboard.length,
                        separatorBuilder: (_, __) => const Divider(color: Colors.white10, height: 1),
                        itemBuilder: (context, index) {
                          final entry = sessionState.finalLeaderboard[index];
                          final rank = _safeInt(entry['position'], index + 1);
                          final uid = entry['userId']?.toString() ?? '';
                          final isMe = uid.isNotEmpty &&
                              uid.trim().toLowerCase() ==
                                  sessionState.myUserId.trim().toLowerCase();
                          final isBot = entry['isBot'] == true || uid.toLowerCase().startsWith('bot_');
                          final name = entry['userName']?.toString() ?? entry['name']?.toString() ?? uid;
                          final timeStr = entry['formattedDuration']?.toString() ??
                              entry['chrono']?.toString() ??
                              (entry['elapsedTime'] is num && (entry['elapsedTime'] as num).isFinite
                                  ? _formatDuration((entry['elapsedTime'] as num).toInt())
                                  : '--');
                          final gapStr = entry['gap']?.toString() ?? '--';
                          final pts = _safeInt(entry['points']);

                          Color rankColor = Colors.white70;
                          if (rank == 1) rankColor = Colors.amber;
                          if (rank == 2) rankColor = const Color(0xFFC0C0C0);
                          if (rank == 3) rankColor = const Color(0xFFCD7F32);

                          return Container(
                            color: isMe ? Colors.cyanAccent.withOpacity(0.12) : Colors.transparent,
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            child: Row(
                              children: [
                                SizedBox(
                                  width: 26,
                                  child: Text(
                                    '#$rank',
                                    style: TextStyle(
                                      color: rankColor,
                                      fontWeight: FontWeight.w900,
                                      fontSize: 13,
                                    ),
                                  ),
                                ),
                                if (isBot)
                                  const Padding(
                                    padding: EdgeInsets.only(right: 4),
                                    child: Text('🤖', style: TextStyle(fontSize: 12)),
                                  ),
                                Expanded(
                                  child: Text(
                                    name,
                                    style: TextStyle(
                                      color: isMe ? Colors.cyanAccent : Colors.white,
                                      fontWeight: isMe ? FontWeight.w900 : FontWeight.w600,
                                      fontSize: 13,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                Text(
                                  timeStr,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontFamily: 'monospace',
                                    fontWeight: FontWeight.w700,
                                    fontSize: 12,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                SizedBox(
                                  width: 44,
                                  child: Text(
                                    gapStr,
                                    textAlign: TextAlign.right,
                                    style: const TextStyle(
                                      color: Colors.white54,
                                      fontFamily: 'monospace',
                                      fontSize: 11,
                                    ),
                                  ),
                                ),
                                if (pts > 0) ...[
                                  const SizedBox(width: 6),
                                  Text(
                                    '+${pts}p',
                                    style: const TextStyle(
                                      color: Colors.amberAccent,
                                      fontWeight: FontWeight.w800,
                                      fontSize: 11,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          );
                        },
                      )
                    : ListView.separated(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        itemCount: racers.length,
                        separatorBuilder: (_, __) => const Divider(color: Colors.white10, height: 1),
                        itemBuilder: (context, index) {
                          final r = racers[index];
                          final rank = index + 1;
                          final isMe = (r.userId.isNotEmpty &&
                                  r.userId.trim().toLowerCase() ==
                                      sessionState.myUserId.trim().toLowerCase()) ||
                              r.isMe;

                          Color rankColor = Colors.white70;
                          if (rank == 1) rankColor = Colors.amber;
                          if (rank == 2) rankColor = const Color(0xFFC0C0C0);
                          if (rank == 3) rankColor = const Color(0xFFCD7F32);

                          return Container(
                            color: isMe ? Colors.cyanAccent.withOpacity(0.08) : Colors.transparent,
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                            child: Row(
                              children: [
                                Container(
                                  width: 26,
                                  alignment: Alignment.center,
                                  child: Text(
                                    '$rank',
                                    style: TextStyle(
                                      color: rankColor,
                                      fontWeight: FontWeight.w900,
                                      fontSize: 16,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                if (r.isBot)
                                  const Padding(
                                    padding: EdgeInsets.only(right: 4),
                                    child: Text('🤖', style: TextStyle(fontSize: 12)),
                                  ),
                                Expanded(
                                  child: Text(
                                    r.displayName,
                                    style: TextStyle(
                                      color: isMe ? Colors.cyanAccent : Colors.white,
                                      fontWeight: isMe ? FontWeight.w900 : FontWeight.w600,
                                      fontSize: 14,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                Text(
                                  r.isFinished ? _formatDuration(r.finishTimeSeconds ?? 0) : '${r.distance}m',
                                  style: TextStyle(
                                    color: r.isFinished ? Colors.white : Colors.white54,
                                    fontFamily: 'monospace',
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13,
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
              ),
              const SizedBox(height: 16),
            ],

            // Bilan Joueur Local
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFF141A28),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.white10),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _MetricStat(
                    label: i18n.t('race_podium_rank_label'),
                    value: isDnf ? 'DNF' : (totalRacers > 0 ? '$myRank / $totalRacers' : '$myRank'),
                    color: isDnf ? Colors.redAccent : Colors.cyanAccent,
                  ),
                  _MetricStat(
                    label: i18n.t('race_metric_chrono'),
                    value: _formatDuration(sessionState.elapsedTimeSeconds),
                    color: Colors.white,
                  ),
                  _MetricStat(
                    label: i18n.t('race_podium_avg_pace_label'),
                    value: _formatPace(sessionState.myMetrics.avgPace),
                    color: Colors.white,
                  ),
                  if (sessionState.pointsEarned > 0)
                    _MetricStat(
                      label: i18n.t('race_metric_points'),
                      value: '+${sessionState.pointsEarned}',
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

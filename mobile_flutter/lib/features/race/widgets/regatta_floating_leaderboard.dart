import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/i18n_service.dart';
import '../../../core/theme/app_theme.dart';
import '../controllers/race_controller.dart';
import '../models/live_racer_metric.dart';
import '../models/regatta_preferences.dart';

/// Formate une durée finale en `mm:ss` (ou `hh:mm:ss` si >= 1 h).
/// Retourne `--:--` si la valeur est absente, nulle ou négative.
String formatLeaderboardDuration(int? seconds) {
  if (seconds == null || seconds <= 0) return '--:--';
  final h = seconds ~/ 3600;
  final m = (seconds % 3600) ~/ 60;
  final s = seconds % 60;
  final sStr = s.toString().padLeft(2, '0');
  if (h > 0) {
    return '$h:${m.toString().padLeft(2, '0')}:$sStr';
  }
  return '${m.toString().padLeft(2, '0')}:$sStr';
}

/// Formate l'écart temps par rapport au leader (`+Xs` ou `+m:ss` si >= 60 s).
String formatLeaderboardTimeGap(int diffSeconds) {
  final safe = diffSeconds < 0 ? 0 : diffSeconds;
  if (safe < 60) return '+${safe}s';
  final m = safe ~/ 60;
  final s = safe % 60;
  return '+$m:${s.toString().padLeft(2, '0')}';
}

/// Retourne la valeur principale affichée dans le classement instantané de la ligne d'eau :
/// - `DNF` si abandonné
/// - Temps final effectif (`mm:ss` / `hh:mm:ss`, sinon `--:--`) si arrivé
/// - Distance parcourue (`1245m`) si encore en course
String formatLeaderboardPrimaryValue(LiveRacerMetric racer) {
  if (racer.isAbandoned) return 'DNF';
  if (racer.isFinished) return formatLeaderboardDuration(racer.finishTimeSeconds);
  return '${racer.dist}m';
}

/// Retourne l'écart affiché dans la colonne de droite du classement instantané.
String formatLeaderboardGapValue({
  required LiveRacerMetric racer,
  required LiveRacerMetric leader,
  required int index,
  required String firstLabel,
}) {
  if (racer.isAbandoned) return '';
  if (index == 0) return firstLabel;
  if (racer.isFinished) {
    final leaderTime = leader.finishTimeSeconds;
    final racerTime = racer.finishTimeSeconds;
    if (leader.isFinished &&
        leaderTime != null &&
        leaderTime > 0 &&
        racerTime != null &&
        racerTime > 0) {
      return formatLeaderboardTimeGap(racerTime - leaderTime);
    }
    return '--';
  }
  final gap = (leader.dist - racer.dist).clamp(0, 1 << 30);
  return '-${gap}m';
}

class RegattaFloatingLeaderboard extends ConsumerStatefulWidget {
  final List<LiveRacerMetric> racers;
  final String myUserId;
  final String followedUserId;
  final ValueChanged<String> onSelectRacer;
  final VoidCallback onClose;

  const RegattaFloatingLeaderboard({
    super.key,
    required this.racers,
    required this.myUserId,
    required this.followedUserId,
    required this.onSelectRacer,
    required this.onClose,
  });

  @override
  ConsumerState<RegattaFloatingLeaderboard> createState() => _RegattaFloatingLeaderboardState();
}

/// Calcule l'offset de scroll permettant de centrer la ligne du joueur dans le tableau.
double computeFloatingLeaderboardFollowOffset({
  required int targetIndex,
  required double itemExtent,
  required double viewportExtent,
  required double maxScrollExtent,
  double topPadding = 4.0,
}) {
  if (targetIndex < 0 || maxScrollExtent <= 0) return 0.0;
  final itemCenter = topPadding + (targetIndex * itemExtent) + (itemExtent * 0.5);
  final desired = itemCenter - (viewportExtent * 0.5);
  return desired.clamp(0.0, maxScrollExtent).toDouble();
}

class _RegattaFloatingLeaderboardState extends ConsumerState<RegattaFloatingLeaderboard> {
  static const double _rowExtent = 30.0;
  static const double _listVerticalPadding = 4.0;

  final ScrollController _scrollController = ScrollController();
  double _left = 12.0;
  double _top = 56.0;
  int _lastScrolledIndex = -1;
  int _lastScrolledCount = -1;
  bool _wasFollowing = false;

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  int _findTrackedPlayerIndex(List<LiveRacerMetric> sorted) {
    final myNorm = widget.myUserId.trim().toLowerCase();
    if (myNorm.isNotEmpty) {
      final idx = sorted.indexWhere((r) => r.userId.trim().toLowerCase() == myNorm);
      if (idx >= 0) return idx;
    }
    final followedNorm = widget.followedUserId.trim().toLowerCase();
    if (followedNorm.isNotEmpty) {
      return sorted.indexWhere((r) => r.userId.trim().toLowerCase() == followedNorm);
    }
    return -1;
  }

  void _scheduleFollowScroll({
    required bool isFollowing,
    required int targetIndex,
    required int totalCount,
  }) {
    final justEnabled = isFollowing && !_wasFollowing;
    _wasFollowing = isFollowing;
    if (!isFollowing || targetIndex < 0) {
      if (!isFollowing) {
        _lastScrolledIndex = -1;
        _lastScrolledCount = -1;
      }
      return;
    }
    if (!justEnabled &&
        targetIndex == _lastScrolledIndex &&
        totalCount == _lastScrolledCount) {
      return;
    }
    _lastScrolledIndex = targetIndex;
    _lastScrolledCount = totalCount;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      final position = _scrollController.position;
      if (!position.hasViewportDimension || position.maxScrollExtent <= 0) return;
      final targetOffset = computeFloatingLeaderboardFollowOffset(
        targetIndex: targetIndex,
        itemExtent: _rowExtent,
        viewportExtent: position.viewportDimension,
        maxScrollExtent: position.maxScrollExtent,
        topPadding: _listVerticalPadding,
      );
      if ((targetOffset - position.pixels).abs() < 1.0) return;
      _scrollController.animateTo(
        targetOffset,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);
    final isFollowingPlayer = ref.watch(
      regattaPreferencesProvider.select((p) => p.followPlayerInFloatingLeaderboard),
    );
    final dedupMap = <String, LiveRacerMetric>{};
    for (final r in widget.racers) {
      final key = r.userId.trim().toLowerCase();
      if (key.isEmpty) continue;
      final existing = dedupMap[key];
      if (existing == null || compareRacersForRanking(r, existing) < 0) {
        dedupMap[key] = r;
      }
    }
    final sorted = dedupMap.values.toList()..sort(compareRacersForRanking);

    final leader = sorted.isNotEmpty ? sorted.first : null;
    final trackedIndex = _findTrackedPlayerIndex(sorted);
    _scheduleFollowScroll(
      isFollowing: isFollowingPlayer,
      targetIndex: trackedIndex,
      totalCount: sorted.length,
    );

    return Positioned(
      left: _left,
      top: _top,
      child: Material(
        color: Colors.transparent,
        child: Container(
          width: 272,
          constraints: const BoxConstraints(maxHeight: 260),
          decoration: BoxDecoration(
            color: const Color(0xEB0A1426),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.cyan.withOpacity(0.55), width: 1.2),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.65),
                blurRadius: 16,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // En-tête déplaçable
              GestureDetector(
                onPanUpdate: (details) {
                  setState(() {
                    _left = (_left + details.delta.dx).clamp(4.0, 260.0);
                    _top = (_top + details.delta.dy).clamp(4.0, 340.0);
                  });
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  decoration: BoxDecoration(
                    color: const Color(0xFF10203A),
                    borderRadius: const BorderRadius.vertical(top: Radius.circular(11)),
                    border: Border(
                      bottom: BorderSide(color: AppColors.cyan.withOpacity(0.25)),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.drag_indicator, color: Colors.white38, size: 15),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          i18n.t('race_leaderboard_title', {'count': sorted.length}),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Tooltip(
                        message: i18n.t(
                          isFollowingPlayer
                              ? 'race_leaderboard_follow_me_on'
                              : 'race_leaderboard_follow_me_off',
                        ),
                        child: InkWell(
                          key: const Key('floating_leaderboard_follow_toggle'),
                          borderRadius: BorderRadius.circular(6),
                          onTap: () {
                            ref
                                .read(regattaPreferencesProvider.notifier)
                                .toggleFollowPlayerInFloatingLeaderboard();
                          },
                          child: Container(
                            padding: const EdgeInsets.all(3),
                            decoration: BoxDecoration(
                              color: isFollowingPlayer
                                  ? AppColors.cyan.withOpacity(0.22)
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: isFollowingPlayer
                                    ? AppColors.cyan.withOpacity(0.75)
                                    : Colors.transparent,
                                width: 1,
                              ),
                            ),
                            child: Icon(
                              isFollowingPlayer
                                  ? Icons.my_location
                                  : Icons.location_searching,
                              color: isFollowingPlayer ? AppColors.cyan : Colors.white54,
                              size: 15,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      InkWell(
                        onTap: widget.onClose,
                        child: const Padding(
                          padding: EdgeInsets.all(2),
                          child: Icon(Icons.close, color: Colors.white70, size: 16),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (sorted.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Text(
                    i18n.t('race_leaderboard_waiting'),
                    style: const TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                )
              else
                Flexible(
                  child: ListView.builder(
                    controller: _scrollController,
                    shrinkWrap: true,
                    itemExtent: _rowExtent,
                    padding: const EdgeInsets.symmetric(vertical: _listVerticalPadding),
                    itemCount: sorted.length,
                    itemBuilder: (context, index) {
                      final r = sorted[index];
                      final rNorm = r.userId.trim().toLowerCase();
                      final isMe = rNorm.isNotEmpty && rNorm == widget.myUserId.trim().toLowerCase();
                      final isFollowed = rNorm.isNotEmpty && rNorm == widget.followedUserId.trim().toLowerCase();
                      final isReady = r.ready && r.connectionState != 'CONNECTED';
                      final primaryValue = formatLeaderboardPrimaryValue(r);
                      final gapValue = leader != null
                          ? formatLeaderboardGapValue(
                              racer: r,
                              leader: leader,
                              index: index,
                              firstLabel: i18n.t('race_leaderboard_first'),
                            )
                          : '';

                      return InkWell(
                        onTap: () => widget.onSelectRacer(r.userId),
                        child: Container(
                          alignment: Alignment.centerLeft,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          decoration: BoxDecoration(
                            color: isMe
                                ? AppColors.cyan.withOpacity(0.16)
                                : (isFollowed ? AppColors.yellow.withOpacity(0.12) : Colors.transparent),
                            border: Border(
                              left: BorderSide(
                                color: isMe
                                    ? AppColors.cyan
                                    : (isFollowed ? AppColors.yellow : Colors.transparent),
                                width: 3,
                              ),
                            ),
                          ),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 20,
                                child: Text(
                                  '${index + 1}',
                                  style: TextStyle(
                                    color: index == 0 ? AppColors.yellow : Colors.white70,
                                    fontWeight: FontWeight.w900,
                                    fontSize: 11,
                                    fontFamily: 'monospace',
                                  ),
                                ),
                              ),
                              Container(
                                width: 7,
                                height: 7,
                                margin: const EdgeInsets.only(right: 6),
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: isReady ? AppColors.green : AppColors.orange,
                                ),
                              ),
                              if (r.isBot)
                                const Padding(
                                  padding: EdgeInsets.only(right: 4),
                                  child: Text('🤖', style: TextStyle(fontSize: 11)),
                                ),
                              if (r.isSimulated)
                                Container(
                                  margin: const EdgeInsets.only(right: 4),
                                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF10B981).withOpacity(0.25),
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(color: const Color(0xFF34D399).withOpacity(0.6)),
                                  ),
                                  child: Text(
                                    i18n.t('race_badge_test'),
                                    style: const TextStyle(
                                      color: Color(0xFF34D399),
                                      fontSize: 8.5,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              Expanded(
                                child: Text(
                                  isMe ? i18n.t('race_leaderboard_you', {'name': r.name}) : r.name,
                                  style: TextStyle(
                                    color: isMe ? AppColors.cyan : Colors.white,
                                    fontSize: 11,
                                    fontWeight: isMe ? FontWeight.w900 : FontWeight.w600,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              Text(
                                primaryValue,
                                style: TextStyle(
                                  color: r.isAbandoned
                                      ? AppColors.orange
                                      : (r.isFinished ? AppColors.green : Colors.white),
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  fontFamily: 'monospace',
                                ),
                              ),
                              const SizedBox(width: 6),
                              SizedBox(
                                width: 46,
                                child: Text(
                                  gapValue,
                                  textAlign: TextAlign.right,
                                  style: TextStyle(
                                    color: index == 0 && !r.isAbandoned ? AppColors.yellow : Colors.white54,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    fontFamily: 'monospace',
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

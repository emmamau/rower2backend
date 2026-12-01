import 'package:flutter/material.dart';
import '../../../core/theme/app_theme.dart';
import '../models/live_racer_metric.dart';

class RegattaFloatingLeaderboard extends StatefulWidget {
  final List<LiveRacerMetric> racers;
  final String myUserId;
  final String followedUserId;
  final bool isFr;
  final ValueChanged<String> onSelectRacer;
  final VoidCallback onClose;

  const RegattaFloatingLeaderboard({
    super.key,
    required this.racers,
    required this.myUserId,
    required this.followedUserId,
    required this.isFr,
    required this.onSelectRacer,
    required this.onClose,
  });

  @override
  State<RegattaFloatingLeaderboard> createState() => _RegattaFloatingLeaderboardState();
}

class _RegattaFloatingLeaderboardState extends State<RegattaFloatingLeaderboard> {
  double _left = 12.0;
  double _top = 56.0;

  @override
  Widget build(BuildContext context) {
    final sorted = List<LiveRacerMetric>.from(widget.racers)
      ..sort((a, b) {
        if (a.isFinished && !b.isFinished) return -1;
        if (!a.isFinished && b.isFinished) return 1;
        return b.dist.compareTo(a.dist);
      });

    final leaderDist = sorted.isNotEmpty ? sorted.first.dist : 0;

    return Positioned(
      left: _left,
      top: _top,
      child: Material(
        color: Colors.transparent,
        child: Container(
          width: 260,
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
                          widget.isFr
                              ? '🏆 Classement (${sorted.length})'
                              : '🏆 Leaderboard (${sorted.length})',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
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
                    widget.isFr ? 'En attente des rameurs...' : 'Waiting for rowers...',
                    style: const TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                )
              else
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    itemCount: sorted.length,
                    itemBuilder: (context, index) {
                      final r = sorted[index];
                      final isMe = r.userId == widget.myUserId;
                      final isFollowed = r.userId == widget.followedUserId;
                      final isReady = r.ready && r.connectionState != 'CONNECTED';
                      final gap = index == 0 ? 0 : (leaderDist - r.dist);

                      return InkWell(
                        onTap: () => widget.onSelectRacer(r.userId),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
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
                              Expanded(
                                child: Text(
                                  isMe ? '${r.name} (Vous)' : r.name,
                                  style: TextStyle(
                                    color: isMe ? AppColors.cyan : Colors.white,
                                    fontSize: 11,
                                    fontWeight: isMe ? FontWeight.w900 : FontWeight.w600,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              Text(
                                '${r.dist}m',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  fontFamily: 'monospace',
                                ),
                              ),
                              const SizedBox(width: 6),
                              SizedBox(
                                width: 42,
                                child: Text(
                                  index == 0 ? '1er' : '-${gap}m',
                                  textAlign: TextAlign.right,
                                  style: TextStyle(
                                    color: index == 0 ? AppColors.yellow : Colors.white54,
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

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/localization/i18n_service.dart';
import '../../../core/network/api_client.dart';
import '../../../core/theme/app_theme.dart';
import '../../auth/models/user_profile.dart';
import '../models/private_room_models.dart';

class MyRoomsTab extends ConsumerWidget {
  final UserProfile user;
  final List<PrivateRoomSummary> rooms;
  final bool isLoading;
  final Future<void> Function() onRefresh;
  final void Function(PrivateRoomSummary room) onSelectRoom;
  final void Function(PrivateRoomSummary room) onEnterRoom;

  const MyRoomsTab({
    super.key,
    required this.user,
    required this.rooms,
    required this.isLoading,
    required this.onRefresh,
    required this.onSelectRoom,
    required this.onEnterRoom,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isFr = ref.watch(i18nProvider) == 'fr';

    if (isLoading && rooms.isEmpty) {
      return const Center(child: CircularProgressIndicator(color: AppColors.cyan));
    }

    if (rooms.isEmpty) {
      return RefreshIndicator(
        onRefresh: onRefresh,
        child: ListView(
          children: [
            const SizedBox(height: 80),
            Center(
              child: Text(
                isFr ? 'Aucun salon privé actif.' : 'No active private rooms.',
                style: const TextStyle(color: Colors.white54, fontSize: 14),
              ),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView.separated(
        padding: const EdgeInsets.all(16),
        itemCount: rooms.length,
        separatorBuilder: (_, __) => const SizedBox(height: 10),
        itemBuilder: (ctx, i) {
          final room = rooms[i];
          final pin = room.pinCode.isNotEmpty ? room.pinCode : room.code;
          return Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.cardBorder),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        room.title,
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 15),
                      ),
                    ),
                    Text(
                      '${room.targetDistance}m',
                      style: const TextStyle(color: AppColors.cyan, fontWeight: FontWeight.w800),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'PIN: $pin · ${room.gameMode} · ${room.status}',
                  style: const TextStyle(color: Colors.white60, fontSize: 12),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => onSelectRoom(room),
                        child: Text(isFr ? 'GÉRER / PARTAGER' : 'MANAGE / SHARE', style: const TextStyle(fontSize: 12)),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(backgroundColor: AppColors.green, foregroundColor: Colors.black),
                        onPressed: room.isCompleted ? null : () => onEnterRoom(room),
                        child: Text(isFr ? 'REJOINDRE' : 'JOIN', style: const TextStyle(fontSize: 12)),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class DuelsTab extends ConsumerStatefulWidget {
  final UserProfile user;
  final List<DuelChallengeModel> challenges;
  final bool isLoading;
  final Future<void> Function() onRefresh;
  final void Function(DuelChallengeModel challenge) onEnterDuel;

  const DuelsTab({
    super.key,
    required this.user,
    required this.challenges,
    required this.isLoading,
    required this.onRefresh,
    required this.onEnterDuel,
  });

  @override
  ConsumerState<DuelsTab> createState() => _DuelsTabState();
}

class _DuelsTabState extends ConsumerState<DuelsTab> {
  String? _busyId;

  Future<void> _respond(String challengeId, String action) async {
    setState(() => _busyId = challengeId);
    try {
      await ref.read(apiClientProvider).respondToDuelChallenge(
            challengeId,
            userId: widget.user.id,
            action: action,
          );
      await widget.onRefresh();
    } catch (_) {
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  Future<void> _cancel(String challengeId) async {
    setState(() => _busyId = challengeId);
    try {
      await ref.read(apiClientProvider).cancelDuelChallenge(
            challengeId,
            userId: widget.user.id,
          );
      await widget.onRefresh();
    } catch (_) {
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isFr = ref.watch(i18nProvider) == 'fr';
    final df = DateFormat('dd/MM HH:mm');

    if (widget.isLoading && widget.challenges.isEmpty) {
      return const Center(child: CircularProgressIndicator(color: AppColors.cyan));
    }

    if (widget.challenges.isEmpty) {
      return RefreshIndicator(
        onRefresh: widget.onRefresh,
        child: ListView(
          children: [
            const SizedBox(height: 80),
            Center(
              child: Text(
                isFr ? 'Aucun défi Duel 1v1 pour le moment.' : 'No 1v1 Duel challenges yet.',
                style: const TextStyle(color: Colors.white54, fontSize: 14),
              ),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: widget.onRefresh,
      child: ListView.separated(
        padding: const EdgeInsets.all(16),
        itemCount: widget.challenges.length,
        separatorBuilder: (_, __) => const SizedBox(height: 10),
        itemBuilder: (ctx, i) {
          final c = widget.challenges[i];
          final isChallenger = c.challengerId == widget.user.id;
          final opponent = isChallenger
              ? (c.challengedLogin.isNotEmpty ? '@${c.challengedLogin}' : (c.challengedEmail ?? c.challengedName))
              : '@${c.challengerLogin}';
          final dt = DateTime.tryParse(c.slotStart)?.toLocal();
          final slotLabel = dt != null ? df.format(dt) : c.slotStart;
          final isBusy = _busyId == c.id;

          return Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        isChallenger ? '⚔️ vs $opponent' : '⚔️ ${isFr ? 'Défi de' : 'From'} $opponent',
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 15),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: c.status == 'ACCEPTED'
                            ? AppColors.green.withOpacity(0.2)
                            : c.status == 'PENDING'
                                ? Colors.amber.withOpacity(0.2)
                                : Colors.white10,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        c.status,
                        style: TextStyle(
                          color: c.status == 'ACCEPTED'
                              ? AppColors.green
                              : c.status == 'PENDING'
                                  ? Colors.amberAccent
                                  : Colors.white54,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  '${c.targetDistance}m · 📅 $slotLabel',
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
                const SizedBox(height: 10),
                if (c.status == 'PENDING' && !isChallenger)
                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(backgroundColor: AppColors.green, foregroundColor: Colors.black),
                          onPressed: isBusy ? null : () => _respond(c.id, 'accept'),
                          child: Text(isFr ? 'ACCEPTER' : 'ACCEPT', style: const TextStyle(fontSize: 12)),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(foregroundColor: AppColors.red, side: const BorderSide(color: AppColors.red)),
                          onPressed: isBusy ? null : () => _respond(c.id, 'refuse'),
                          child: Text(isFr ? 'REFUSER' : 'REFUSE', style: const TextStyle(fontSize: 12)),
                        ),
                      ),
                    ],
                  )
                else if (c.status == 'PENDING' && isChallenger)
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(foregroundColor: AppColors.red, side: const BorderSide(color: AppColors.red)),
                    onPressed: isBusy ? null : () => _cancel(c.id),
                    child: Text(isFr ? 'ANNULER LE DÉFI' : 'CANCEL CHALLENGE', style: const TextStyle(fontSize: 12)),
                  )
                else if (c.status == 'ACCEPTED' && (c.raceId != null || c.roomCode != null))
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(backgroundColor: AppColors.cyan, foregroundColor: Colors.black),
                      onPressed: () => widget.onEnterDuel(c),
                      icon: const Icon(Icons.rowing, size: 16),
                      label: Text(isFr ? 'ENTRER DANS LE DUEL' : 'ENTER DUEL'),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

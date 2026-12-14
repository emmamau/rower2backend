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
  final VoidCallback? onJoinWithPin;

  const MyRoomsTab({
    super.key,
    required this.user,
    required this.rooms,
    required this.isLoading,
    required this.onRefresh,
    required this.onSelectRoom,
    required this.onEnterRoom,
    this.onJoinWithPin,
  });

  String _localizedGameMode(String mode, I18nNotifier i18n) {
    switch (mode.toLowerCase().trim()) {
      case 'solo':
        return i18n.t('room_mode_solo');
      case 'bot_duel':
        return i18n.t('auth_claim_mode_bot_duel');
      case 'duel_1v1':
        return i18n.t('room_mode_duel_1v1');
      case 'multi':
        return i18n.t('room_mode_multi');
      default:
        return mode;
    }
  }

  String _localizedRoomStatus(String status, I18nNotifier i18n) {
    switch (status.toLowerCase().trim()) {
      case 'waiting':
      case 'lobby':
      case 'scheduled':
      case 'open':
        return i18n.t('room_status_waiting');
      case 'countdown':
        return i18n.t('room_status_countdown');
      case 'running':
      case 'active':
      case 'in_progress':
        return i18n.t('room_status_running');
      case 'completed':
      case 'finished':
        return i18n.t('room_status_completed');
      case 'cancelled':
      case 'canceled':
        return i18n.t('room_status_cancelled');
      default:
        return status;
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);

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
                i18n.t('room_list_empty'),
                style: const TextStyle(color: Colors.white54, fontSize: 14),
              ),
            ),
            if (onJoinWithPin != null) ...[
              const SizedBox(height: 16),
              Center(
                child: OutlinedButton.icon(
                  onPressed: onJoinWithPin,
                  icon: const Icon(Icons.pin_rounded, size: 18, color: AppColors.cyan),
                  label: Text(
                    i18n.t('room_list_join_with_pin_btn'),
                    style: const TextStyle(color: AppColors.cyan),
                  ),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: AppColors.cyan),
                  ),
                ),
              ),
            ],
          ],
        ),
      );
    }

    final isCompactLandscape = MediaQuery.of(context).size.height < 520;

    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView.separated(
        padding: EdgeInsets.symmetric(horizontal: 16, vertical: isCompactLandscape ? 8 : 16),
        itemCount: rooms.length,
        separatorBuilder: (_, __) => SizedBox(height: isCompactLandscape ? 8 : 10),
        itemBuilder: (ctx, i) {
          final room = rooms[i];
          final pin = room.pinCode.isNotEmpty ? room.pinCode : room.code;
          return Container(
            padding: EdgeInsets.symmetric(horizontal: 14, vertical: isCompactLandscape ? 10 : 14),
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
                        room.title.isNotEmpty ? room.title : i18n.t('room_default_title'),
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
                  '${i18n.t('race_pin_label', {'pin': pin})} · ${_localizedGameMode(room.gameMode, i18n)} · ${_localizedRoomStatus(room.status, i18n)}',
                  style: const TextStyle(color: Colors.white60, fontSize: 12),
                ),
                if (room.scheduledStartTime != null && room.scheduledStartTime!.isNotEmpty) ...[
                  Builder(
                    builder: (_) {
                      final dt = DateTime.tryParse(room.scheduledStartTime!)?.toLocal();
                      if (dt == null) return const SizedBox.shrink();
                      final formatted = DateFormat('dd/MM/yyyy HH:mm').format(dt);
                      return Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          i18n.t('room_scheduled_label', {'date': formatted}),
                          style: const TextStyle(color: AppColors.cyan, fontSize: 11.5, fontWeight: FontWeight.w600),
                        ),
                      );
                    },
                  ),
                ],
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => onSelectRoom(room),
                        child: Text(i18n.t('room_list_manage_share'), style: const TextStyle(fontSize: 12)),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(backgroundColor: AppColors.green, foregroundColor: Colors.black),
                        onPressed: room.isCompleted ? null : () => onEnterRoom(room),
                        child: Text(i18n.t('room_list_join'), style: const TextStyle(fontSize: 12)),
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

  String _localizedDuelStatus(String status, I18nNotifier i18n) {
    switch (status.toUpperCase().trim()) {
      case 'PENDING':
        return i18n.t('duel_status_pending');
      case 'ACCEPTED':
        return i18n.t('duel_status_accepted');
      case 'DECLINED':
      case 'REFUSED':
        return i18n.t('duel_status_declined');
      case 'CANCELLED':
      case 'CANCELED':
        return i18n.t('duel_status_cancelled');
      case 'EXPIRED':
        return i18n.t('duel_status_expired');
      case 'COMPLETED':
      case 'FINISHED':
        return i18n.t('duel_status_completed');
      default:
        return status;
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);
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
                i18n.t('room_duel_empty'),
                style: const TextStyle(color: Colors.white54, fontSize: 14),
              ),
            ),
          ],
        ),
      );
    }

    final isCompactLandscape = MediaQuery.of(context).size.height < 520;

    return RefreshIndicator(
      onRefresh: widget.onRefresh,
      child: ListView.separated(
        padding: EdgeInsets.symmetric(horizontal: 16, vertical: isCompactLandscape ? 8 : 16),
        itemCount: widget.challenges.length,
        separatorBuilder: (_, __) => SizedBox(height: isCompactLandscape ? 8 : 10),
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
            padding: EdgeInsets.symmetric(horizontal: 14, vertical: isCompactLandscape ? 10 : 14),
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
                        isChallenger
                            ? i18n.t('room_duel_vs', {'opponent': opponent})
                            : '⚔️ ${i18n.t('room_duel_from', {'opponent': opponent})}',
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
                        _localizedDuelStatus(c.status, i18n),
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
                          child: Text(i18n.t('room_duel_accept'), style: const TextStyle(fontSize: 12)),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(foregroundColor: AppColors.red, side: const BorderSide(color: AppColors.red)),
                          onPressed: isBusy ? null : () => _respond(c.id, 'refuse'),
                          child: Text(i18n.t('room_duel_refuse'), style: const TextStyle(fontSize: 12)),
                        ),
                      ),
                    ],
                  )
                else if (c.status == 'PENDING' && isChallenger)
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(foregroundColor: AppColors.red, side: const BorderSide(color: AppColors.red)),
                    onPressed: isBusy ? null : () => _cancel(c.id),
                    child: Text(i18n.t('room_duel_cancel'), style: const TextStyle(fontSize: 12)),
                  )
                else if (c.status == 'ACCEPTED' && (c.raceId != null || c.roomCode != null))
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(backgroundColor: AppColors.cyan, foregroundColor: Colors.black),
                      onPressed: () => widget.onEnterDuel(c),
                      icon: const Icon(Icons.rowing, size: 16),
                      label: Text(i18n.t('room_duel_enter')),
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

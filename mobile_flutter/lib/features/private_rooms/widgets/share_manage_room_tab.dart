import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/localization/i18n_service.dart';
import '../../../core/network/api_client.dart';
import '../../../core/theme/app_theme.dart';
import '../../auth/models/user_profile.dart';
import '../models/private_room_models.dart';
import 'invitee_autocomplete_field.dart';

class ShareManageRoomTab extends ConsumerStatefulWidget {
  final UserProfile user;
  final PrivateRoomSummary? activeRoom;
  final int maxBots;
  final void Function(PrivateRoomSummary updated) onRoomUpdated;
  final void Function() onRoomClosed;
  final void Function(PrivateRoomSummary room) onJoinRegatta;

  const ShareManageRoomTab({
    super.key,
    required this.user,
    required this.activeRoom,
    this.maxBots = 1,
    required this.onRoomUpdated,
    required this.onRoomClosed,
    required this.onJoinRegatta,
  });

  @override
  ConsumerState<ShareManageRoomTab> createState() => _ShareManageRoomTabState();
}

class _ShareManageRoomTabState extends ConsumerState<ShareManageRoomTab> {
  List<SelectedInvitee> _invitees = [];
  bool _includeCalendar = true;
  bool _isBusy = false;
  String? _statusMessage;
  bool _isError = false;

  Future<void> _copy(String text, String feedback) async {
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(feedback),
        duration: const Duration(seconds: 2),
        backgroundColor: AppColors.surfaceLight,
      ),
    );
  }

  String _extractError(Object e, I18nNotifier i18n) {
    if (e is DioException && e.response?.data is Map) {
      final m = e.response!.data as Map;
      final msg = m['error'] ?? m['message'];
      if (msg != null && msg.toString().trim().isNotEmpty) return msg.toString().trim();
    }
    return i18n.t('room_share_op_failed');
  }

  Future<void> _sendInvites(PrivateRoomSummary room) async {
    final i18n = ref.read(i18nProvider.notifier);
    if (_invitees.isEmpty) {
      setState(() {
        _isError = true;
        _statusMessage = i18n.t('room_invite_err_empty');
      });
      return;
    }

    final payloadInvitees = _invitees.map((e) => e.value).toList();
    setState(() {
      _isBusy = true;
      _statusMessage = null;
      _isError = false;
    });

    try {
      final res = await ref.read(apiClientProvider).sendRoomInvitations(
            room.identifier,
            hostUserId: widget.user.id,
            invitees: payloadInvitees,
            includeCalendarInvite: _includeCalendar,
            lang: ref.read(i18nProvider),
          );
      if (!mounted) return;
      final sentCount = (res.data is Map && res.data['count'] is num)
          ? (res.data['count'] as num).toInt()
          : payloadInvitees.length;
      setState(() {
        _isBusy = false;
        _isError = false;
        _invitees = [];
        _statusMessage = i18n.t('room_share_invites_sent', {'count': sentCount});
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _isBusy = false;
          _isError = true;
          _statusMessage = _extractError(e, i18n);
        });
      }
    }
  }

  Future<void> _updateLobbyBots(PrivateRoomSummary room, int count) async {
    final i18n = ref.read(i18nProvider.notifier);
    setState(() {
      _isBusy = true;
      _statusMessage = null;
    });
    try {
      final api = ref.read(apiClientProvider);
      await api.toggleSalonBots(
        raceId: room.id.isNotEmpty ? room.id : room.identifier,
        userId: widget.user.id,
        botCount: count,
      );
      final details = await api.getPrivateRoomDetails(room.identifier, userId: widget.user.id);
      if (!mounted) return;
      setState(() => _isBusy = false);
      if (details.data is Map) {
        widget.onRoomUpdated(
          PrivateRoomSummary.fromJson(Map<String, dynamic>.from(details.data as Map)),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isBusy = false;
          _isError = true;
          _statusMessage = _extractError(e, i18n);
        });
      }
    }
  }

  Future<void> _toggleApproval(PrivateRoomSummary room, bool val) async {
    final i18n = ref.read(i18nProvider.notifier);
    setState(() {
      _isBusy = true;
      _statusMessage = null;
    });
    try {
      final res = await ref.read(apiClientProvider).toggleApprovalRequirement(
            room.identifier,
            hostUserId: widget.user.id,
            requireApproval: val,
          );
      if (!mounted) return;
      setState(() => _isBusy = false);
      if (res.data is Map) {
        widget.onRoomUpdated(PrivateRoomSummary.fromJson(Map<String, dynamic>.from(res.data as Map)));
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isBusy = false;
          _isError = true;
          _statusMessage = _extractError(e, i18n);
        });
      }
    }
  }

  Future<void> _handleParticipant(PrivateRoomSummary room, String targetUserId, bool approve) async {
    final i18n = ref.read(i18nProvider.notifier);
    setState(() => _isBusy = true);
    try {
      final res = await ref.read(apiClientProvider).approveParticipant(
            room.identifier,
            hostUserId: widget.user.id,
            targetUserId: targetUserId,
            approve: approve,
          );
      if (!mounted) return;
      setState(() => _isBusy = false);
      if (res.data is Map) {
        widget.onRoomUpdated(PrivateRoomSummary.fromJson(Map<String, dynamic>.from(res.data as Map)));
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isBusy = false;
          _isError = true;
          _statusMessage = _extractError(e, i18n);
        });
      }
    }
  }

  Future<void> _closeRoom(PrivateRoomSummary room) async {
    final i18n = ref.read(i18nProvider.notifier);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text(i18n.t('room_share_close_title')),
        content: Text(
          i18n.t('room_share_close_confirm', {'title': room.title}),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(i18n.t('room_share_cancel'))),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(i18n.t('room_share_close')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _isBusy = true);
    try {
      await ref.read(apiClientProvider).closePrivateRace(
            room.identifier,
            hostUserId: widget.user.id,
          );
      if (!mounted) return;
      setState(() => _isBusy = false);
      widget.onRoomClosed();
    } catch (e) {
      if (mounted) {
        setState(() {
          _isBusy = false;
          _isError = true;
          _statusMessage = _extractError(e, i18n);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);
    final room = widget.activeRoom;

    if (room == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            i18n.t('room_share_empty_hint'),
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white54, fontSize: 14),
          ),
        ),
      );
    }

    final isHost = room.hostUserId == widget.user.id || widget.user.isAdmin;
    final pin = room.pinCode.isNotEmpty ? room.pinCode : room.code;
    final inviteText = i18n.t('room_share_invite_text', {
      'title': room.title,
      'distance': room.targetDistance,
      'pin': pin,
      'url': room.shareUrl,
    });

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header card
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppColors.cardBorder),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.lock, color: AppColors.cyan, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        room.title,
                        style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w900),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: AppColors.cyan.withOpacity(0.15),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        '${room.targetDistance}m',
                        style: const TextStyle(color: AppColors.cyan, fontWeight: FontWeight.w800, fontSize: 12),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  i18n.t('room_share_mode_participants', {
                    'mode': room.gameMode,
                    'max': room.maxParticipants,
                  }),
                  style: const TextStyle(color: Colors.white60, fontSize: 12),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // Primary CTA to enter RaceScreen
          ElevatedButton.icon(
            onPressed: room.isCompleted ? null : () => widget.onJoinRegatta(room),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.green,
              foregroundColor: Colors.black,
              padding: const EdgeInsets.symmetric(vertical: 15),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            icon: const Icon(Icons.rowing),
            label: Text(
              i18n.t('room_share_enter_regatta'),
              style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15),
            ),
          ),
          const SizedBox(height: 16),

          // PIN & Share URL
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white10),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            i18n.t('room_share_pin_label'),
                            style: const TextStyle(color: Colors.white54, fontSize: 11, fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            pin.isNotEmpty ? pin : '----',
                            style: AppTheme.pinCodeStyle(
                              color: AppColors.cyan,
                              fontSize: 24,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 3.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                    ElevatedButton.icon(
                      onPressed: () => _copy(pin, i18n.t('room_share_pin_copied')),
                      icon: const Icon(Icons.copy, size: 16),
                      label: Text(i18n.t('room_share_copy')),
                    ),
                  ],
                ),
                const Divider(color: Colors.white12, height: 22),
                Text(
                  room.shareUrl,
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => _copy(room.shareUrl, i18n.t('room_share_link_copied')),
                        icon: const Icon(Icons.link, size: 16),
                        label: Text(i18n.t('room_share_copy_link')),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => _copy(inviteText, i18n.t('room_share_invite_copied')),
                        icon: const Icon(Icons.share, size: 16),
                        label: Text(i18n.t('room_share_copy_invite')),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // Email invitations (when multi or host)
          if (isHost && !room.isSolo) ...[
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.white10),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    i18n.t('room_share_invite_email_title'),
                    style: const TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 8),
                  InviteeAutocompleteField(
                    invitees: _invitees,
                    onChanged: (list) => setState(() => _invitees = list),
                    maxInvitees: room.isDuel1v1 ? 1 : 20,
                    enabled: !_isBusy,
                  ),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      i18n.t('room_share_include_ics'),
                      style: const TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                    value: _includeCalendar,
                    activeColor: AppColors.cyan,
                    onChanged: (v) => setState(() => _includeCalendar = v ?? true),
                  ),
                  ElevatedButton.icon(
                    onPressed: _isBusy ? null : () => _sendInvites(room),
                    icon: const Icon(Icons.email, size: 16),
                    label: Text(i18n.t('room_share_send_invites')),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
          ],

          // Host management (Approval + Close)
          if (isHost) ...[
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.white10),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    i18n.t('room_share_host_controls'),
                    style: const TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w800),
                  ),
                  if (!room.isSolo &&
                      !room.isBotDuel &&
                      !room.isDuel1v1 &&
                      widget.maxBots > 0 &&
                      room.status.toUpperCase() != 'RUNNING' &&
                      room.status.toUpperCase() != 'COUNTDOWN') ...[
                    const SizedBox(height: 4),
                    Text(
                      '${i18n.t('room_create_additional_bots')} (${room.botCount} / ${widget.maxBots})',
                      style: const TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (int count = 0; count <= widget.maxBots.clamp(0, 20); count++)
                          ChoiceChip(
                            label: Text('$count'),
                            selected: room.botCount == count,
                            selectedColor: AppColors.cyan,
                            backgroundColor: AppColors.background,
                            labelStyle: TextStyle(
                              color: room.botCount == count ? AppColors.background : Colors.white,
                              fontWeight: FontWeight.w800,
                              fontSize: 12,
                            ),
                            onSelected: _isBusy ? null : (_) => _updateLobbyBots(room, count),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                  ],
                  if (!room.isSolo && !room.isBotDuel)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        i18n.t('room_share_manual_approval'),
                        style: const TextStyle(color: Colors.white, fontSize: 13),
                      ),
                      value: room.requireApproval,
                      activeColor: AppColors.cyan,
                      onChanged: _isBusy ? null : (v) => _toggleApproval(room, v),
                    ),
                  if (room.pendingParticipants.isNotEmpty) ...[
                    const Divider(color: Colors.white12),
                    Text(
                      i18n.t('room_share_pending_requests'),
                      style: const TextStyle(color: Colors.amberAccent, fontSize: 12, fontWeight: FontWeight.w700),
                    ),
                    ...room.pendingParticipants.map((p) => ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            p.userName.isNotEmpty ? p.userName : i18n.t('room_default_rower'),
                            style: const TextStyle(color: Colors.white),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                icon: const Icon(Icons.check_circle, color: AppColors.green),
                                onPressed: _isBusy ? null : () => _handleParticipant(room, p.userId, true),
                              ),
                              IconButton(
                                icon: const Icon(Icons.cancel, color: AppColors.red),
                                onPressed: _isBusy ? null : () => _handleParticipant(room, p.userId, false),
                              ),
                            ],
                          ),
                        )),
                  ],
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: _isBusy ? null : () => _closeRoom(room),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.red,
                      side: const BorderSide(color: AppColors.red),
                    ),
                    icon: const Icon(Icons.delete_forever, size: 18),
                    label: Text(i18n.t('room_share_close_room_btn')),
                  ),
                ],
              ),
            ),
          ],

          if (_statusMessage != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: (_isError ? AppColors.red : AppColors.green).withOpacity(0.15),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(_statusMessage!, style: const TextStyle(color: Colors.white, fontSize: 12.5)),
            ),
          ],
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

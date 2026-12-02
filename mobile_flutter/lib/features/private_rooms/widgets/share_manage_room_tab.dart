import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/localization/i18n_service.dart';
import '../../../core/network/api_client.dart';
import '../../../core/theme/app_theme.dart';
import '../../auth/models/user_profile.dart';
import '../models/private_room_models.dart';

class ShareManageRoomTab extends ConsumerStatefulWidget {
  final UserProfile user;
  final PrivateRoomSummary? activeRoom;
  final void Function(PrivateRoomSummary updated) onRoomUpdated;
  final void Function() onRoomClosed;
  final void Function(PrivateRoomSummary room) onJoinRegatta;

  const ShareManageRoomTab({
    super.key,
    required this.user,
    required this.activeRoom,
    required this.onRoomUpdated,
    required this.onRoomClosed,
    required this.onJoinRegatta,
  });

  @override
  ConsumerState<ShareManageRoomTab> createState() => _ShareManageRoomTabState();
}

class _ShareManageRoomTabState extends ConsumerState<ShareManageRoomTab> {
  final _emailsController = TextEditingController();
  bool _includeCalendar = true;
  bool _isBusy = false;
  String? _statusMessage;
  bool _isError = false;

  @override
  void dispose() {
    _emailsController.dispose();
    super.dispose();
  }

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

  String _extractError(Object e, bool isFr) {
    if (e is DioException && e.response?.data is Map) {
      final m = e.response!.data as Map;
      final msg = m['error'] ?? m['message'];
      if (msg != null && msg.toString().trim().isNotEmpty) return msg.toString().trim();
    }
    return isFr ? 'Erreur lors de l\'opération.' : 'Operation failed.';
  }

  Future<void> _sendInvites(PrivateRoomSummary room) async {
    final isFr = ref.read(i18nProvider) == 'fr';
    final raw = _emailsController.text.trim();
    final emails = raw
        .split(RegExp(r'[\s,;]+'))
        .map((e) => e.trim())
        .where((e) => e.contains('@') && e.contains('.'))
        .toList();

    if (emails.isEmpty) {
      setState(() {
        _isError = true;
        _statusMessage = isFr
            ? 'Veuillez saisir au moins une adresse e-mail valide.'
            : 'Please enter at least one valid email address.';
      });
      return;
    }

    setState(() {
      _isBusy = true;
      _statusMessage = null;
      _isError = false;
    });

    try {
      await ref.read(apiClientProvider).sendRoomInvitations(
            room.identifier,
            hostUserId: widget.user.id,
            emails: emails,
            includeCalendarInvite: _includeCalendar,
            lang: ref.read(i18nProvider),
          );
      if (!mounted) return;
      _emailsController.clear();
      setState(() {
        _isBusy = false;
        _isError = false;
        _statusMessage = isFr
            ? 'Invitation(s) envoyée(s) à ${emails.length} destinataire(s).'
            : 'Invitation(s) sent to ${emails.length} recipient(s).';
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _isBusy = false;
          _isError = true;
          _statusMessage = _extractError(e, isFr);
        });
      }
    }
  }

  Future<void> _toggleApproval(PrivateRoomSummary room, bool val) async {
    final isFr = ref.read(i18nProvider) == 'fr';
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
          _statusMessage = _extractError(e, isFr);
        });
      }
    }
  }

  Future<void> _handleParticipant(PrivateRoomSummary room, String targetUserId, bool approve) async {
    final isFr = ref.read(i18nProvider) == 'fr';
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
          _statusMessage = _extractError(e, isFr);
        });
      }
    }
  }

  Future<void> _closeRoom(PrivateRoomSummary room) async {
    final isFr = ref.read(i18nProvider) == 'fr';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text(isFr ? 'Fermer le salon ?' : 'Close room?'),
        content: Text(
          isFr
              ? 'Cette action fermera définitivement le salon "${room.title}".'
              : 'This will permanently close the room "${room.title}".',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(isFr ? 'ANNULER' : 'CANCEL')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(isFr ? 'FERMER' : 'CLOSE'),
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
          _statusMessage = _extractError(e, isFr);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isFr = ref.watch(i18nProvider) == 'fr';
    final room = widget.activeRoom;

    if (room == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            isFr
                ? 'Créez un salon ou sélectionnez-en un dans "Mes Salons" pour le partager et le gérer.'
                : 'Create a room or select one from "My Rooms" to share and manage it.',
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white54, fontSize: 14),
          ),
        ),
      );
    }

    final isHost = room.hostUserId == widget.user.id || widget.user.isAdmin;
    final pin = room.pinCode.isNotEmpty ? room.pinCode : room.code;
    final inviteText = isFr
        ? 'Rejoins ma régate privée "${room.title}" (${room.targetDistance}m) sur RowerRace !\nCode PIN : $pin\nLien : ${room.shareUrl}'
        : 'Join my private regatta "${room.title}" (${room.targetDistance}m) on RowerRace!\nPIN Code: $pin\nLink: ${room.shareUrl}';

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
                  isFr
                      ? 'Mode : ${room.gameMode} · Participants max : ${room.maxParticipants}'
                      : 'Mode: ${room.gameMode} · Max participants: ${room.maxParticipants}',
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
              isFr ? 'REJOINDRE LA RÉGATE' : 'ENTER REGATTA',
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
                            isFr ? 'CODE PIN / GARMIN' : 'PIN CODE / GARMIN',
                            style: const TextStyle(color: Colors.white54, fontSize: 11, fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            pin.isNotEmpty ? pin : '----',
                            style: const TextStyle(
                              color: AppColors.cyan,
                              fontSize: 24,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 3,
                            ),
                          ),
                        ],
                      ),
                    ),
                    ElevatedButton.icon(
                      onPressed: () => _copy(pin, isFr ? 'Code PIN copié !' : 'PIN copied!'),
                      icon: const Icon(Icons.copy, size: 16),
                      label: Text(isFr ? 'COPIER' : 'COPY'),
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
                        onPressed: () => _copy(room.shareUrl, isFr ? 'Lien copié !' : 'Link copied!'),
                        icon: const Icon(Icons.link, size: 16),
                        label: Text(isFr ? 'Copier lien' : 'Copy link'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => _copy(inviteText, isFr ? 'Invitation copiée !' : 'Invite copied!'),
                        icon: const Icon(Icons.share, size: 16),
                        label: Text(isFr ? 'Copier invite' : 'Copy invite'),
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
                    isFr ? 'INVITER PAR E-MAIL' : 'INVITE BY EMAIL',
                    style: const TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _emailsController,
                    style: const TextStyle(color: Colors.white),
                    decoration: InputDecoration(
                      hintText: isFr ? 'ami1@mail.com, ami2@mail.com' : 'friend1@mail.com, friend2@mail.com',
                      hintStyle: const TextStyle(color: Colors.white30),
                      filled: true,
                      fillColor: AppColors.background,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      isFr ? 'Joindre une invitation calendrier (.ics)' : 'Include calendar invite (.ics)',
                      style: const TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                    value: _includeCalendar,
                    activeColor: AppColors.cyan,
                    onChanged: (v) => setState(() => _includeCalendar = v ?? true),
                  ),
                  ElevatedButton.icon(
                    onPressed: _isBusy ? null : () => _sendInvites(room),
                    icon: const Icon(Icons.email, size: 16),
                    label: Text(isFr ? 'ENVOYER LES INVITATIONS' : 'SEND INVITATIONS'),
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
                    isFr ? 'GESTION HÔTE' : 'HOST CONTROLS',
                    style: const TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w800),
                  ),
                  if (!room.isSolo && !room.isBotDuel)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        isFr ? 'Approbation manuelle requise' : 'Manual approval required',
                        style: const TextStyle(color: Colors.white, fontSize: 13),
                      ),
                      value: room.requireApproval,
                      activeColor: AppColors.cyan,
                      onChanged: _isBusy ? null : (v) => _toggleApproval(room, v),
                    ),
                  if (room.pendingParticipants.isNotEmpty) ...[
                    const Divider(color: Colors.white12),
                    Text(
                      isFr ? 'Demandes en attente' : 'Pending requests',
                      style: const TextStyle(color: Colors.amberAccent, fontSize: 12, fontWeight: FontWeight.w700),
                    ),
                    ...room.pendingParticipants.map((p) => ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(p.userName, style: const TextStyle(color: Colors.white)),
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
                    label: Text(isFr ? 'FERMER LE SALON' : 'CLOSE ROOM'),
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

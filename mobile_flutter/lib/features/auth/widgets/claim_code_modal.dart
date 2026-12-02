import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../../core/localization/i18n_service.dart';
import '../../../core/network/api_client.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/web_platform_link_banner.dart';
import '../../private_rooms/models/private_room_models.dart';
import '../controllers/auth_controller.dart';

class ClaimCodeModal extends ConsumerStatefulWidget {
  const ClaimCodeModal({super.key});

  static Future<Map<String, dynamic>?> show(BuildContext context) {
    return showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const ClaimCodeModal(),
    );
  }

  @override
  ConsumerState<ClaimCodeModal> createState() => _ClaimCodeModalState();
}

class _ClaimCodeModalState extends ConsumerState<ClaimCodeModal> {
  final _codeController = TextEditingController();

  bool _isLoading = false;
  bool _isLoadingRooms = false;
  String? _joiningRoomId;
  String? _errorMessage;
  List<PrivateRoomSummary> _associatedRooms = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadAssociatedRooms();
    });
  }

  @override
  void dispose() {
    _codeController.dispose();
    super.dispose();
  }

  Future<void> _loadAssociatedRooms() async {
    final user = ref.read(authControllerProvider).valueOrNull;
    if (user == null) return;
    if (mounted) setState(() => _isLoadingRooms = true);
    try {
      final res = await ref.read(apiClientProvider).listPrivateRaces(
            userId: user.id,
            activeOnly: true,
          );
      final list = <PrivateRoomSummary>[];
      if (res.data is Map && res.data['races'] is List) {
        for (final item in res.data['races'] as List) {
          if (item is Map) {
            list.add(PrivateRoomSummary.fromJson(Map<String, dynamic>.from(item)));
          }
        }
      }
      if (mounted) {
        setState(() => _associatedRooms = list);
      }
    } catch (_) {
      // Ne jamais bloquer la saisie manuelle du PIN si le chargement de la liste échoue
    } finally {
      if (mounted) setState(() => _isLoadingRooms = false);
    }
  }

  String _extractErrorMessage(Object e, bool isFr) {
    if (e is DioException) {
      final data = e.response?.data;
      if (data is Map) {
        final msg = data['message'] ?? data['error'];
        if (msg != null && msg.toString().trim().isNotEmpty) {
          return msg.toString().trim();
        }
      }
      return isFr
          ? 'Impossible de rejoindre le salon. Vérifiez le code PIN.'
          : 'Unable to join room. Check the PIN code.';
    }
    return e.toString().replaceAll('Exception:', '').trim();
  }

  Future<void> _joinWithCode(String code, {PrivateRoomSummary? room}) async {
    final isFr = ref.read(i18nProvider) == 'fr';
    final user = ref.read(authControllerProvider).valueOrNull;
    if (user == null) {
      setState(() => _errorMessage = isFr
          ? 'Vous devez être connecté pour rejoindre un salon privé.'
          : 'You must be logged in to join a private room.');
      return;
    }

    setState(() {
      _isLoading = true;
      _joiningRoomId = room?.id;
      _errorMessage = null;
    });

    try {
      if (room != null && room.isPendingDuelInvite && (room.duelChallengeId ?? '').isNotEmpty) {
        try {
          await ref.read(apiClientProvider).respondToDuelChallenge(
                room.duelChallengeId!,
                userId: user.id,
                action: 'accept',
              );
        } catch (_) {
          // Si déjà accepté ou géré côté serveur, poursuivre vers joinRoom
        }
      }

      final devToken = await ref.read(authControllerProvider.notifier).ensureDeviceToken(
            guestName: user.displayPseudo,
          );

      final res = await ref.read(apiClientProvider).joinRoom(
            code: code,
            userId: user.id,
            userName: user.displayPseudo,
            deviceToken: devToken.isNotEmpty ? devToken : user.deviceToken,
            ready: false,
          );

      if (res.statusCode == 200 && res.data is Map) {
        final data = Map<String, dynamic>.from(res.data as Map);
        data['userId'] = data['userId'] ?? user.id;
        if (mounted) Navigator.of(context).pop(data);
      } else {
        throw Exception(isFr ? 'Code PIN invalide ou salon expiré.' : 'Invalid PIN code or expired room.');
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = _extractErrorMessage(e, isFr);
          _isLoading = false;
          _joiningRoomId = null;
        });
      }
    }
  }

  Future<void> _submit() async {
    final code = _codeController.text.trim().toUpperCase();
    final isFr = ref.read(i18nProvider) == 'fr';

    if (code.length < 4) {
      setState(() => _errorMessage = isFr
          ? 'Veuillez saisir le code PIN du salon (au moins 4 caractères).'
          : 'Please enter the room PIN code (at least 4 characters).');
      return;
    }

    await _joinWithCode(code);
  }

  Future<void> _onTapRoom(PrivateRoomSummary room) async {
    if (_isLoading) return;
    final code = room.pinCode.isNotEmpty ? room.pinCode : room.identifier;
    if (code.isEmpty) return;
    await _joinWithCode(code, room: room);
  }

  String _roleLabel(PrivateRoomSummary room, bool isFr) {
    if (room.isPendingDuelInvite) {
      return isFr ? 'Duel reçu' : 'Duel invite';
    }
    switch (room.myRole) {
      case 'host':
        return isFr ? 'Hôte' : 'Host';
      case 'pending':
        return isFr ? 'En attente' : 'Pending';
      case 'duel_challenger':
        return isFr ? 'Duel envoyé' : 'Duel sent';
      case 'duel_challenged':
        return isFr ? 'Duel' : 'Duel';
      case 'participant':
      default:
        return isFr ? 'Participant' : 'Participant';
    }
  }

  Color _roleColor(PrivateRoomSummary room) {
    if (room.isPendingDuelInvite) return AppColors.yellow;
    switch (room.myRole) {
      case 'host':
        return AppColors.cyan;
      case 'pending':
        return AppColors.yellow;
      case 'duel_challenger':
      case 'duel_challenged':
        return Colors.orangeAccent;
      default:
        return AppColors.green;
    }
  }

  String _gameModeLabel(PrivateRoomSummary room, bool isFr) {
    switch (room.gameMode) {
      case 'solo':
        return 'Solo';
      case 'bot_duel':
        return isFr ? 'Duel Bot' : 'Bot Duel';
      case 'duel_1v1':
        return 'Duel 1v1';
      case 'multi':
      default:
        return 'Multi';
    }
  }

  String _statusLabel(PrivateRoomSummary room, bool isFr) {
    final s = room.status.toLowerCase();
    if (s == 'running' || s == 'active') {
      return isFr ? 'En cours' : 'Running';
    }
    if (s == 'countdown') {
      return isFr ? 'Décompte' : 'Countdown';
    }
    if (room.scheduledStartTime != null && room.scheduledStartTime!.isNotEmpty) {
      final parsed = DateTime.tryParse(room.scheduledStartTime!)?.toLocal();
      if (parsed != null) {
        return DateFormat('dd/MM HH:mm').format(parsed);
      }
    }
    return isFr ? 'En attente' : 'Lobby';
  }

  @override
  Widget build(BuildContext context) {
    final isFr = ref.watch(i18nProvider) == 'fr';

    return Container(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 20,
        bottom: MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      decoration: const BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
            Text(
              isFr ? 'Rejoindre un Salon Privé' : 'Join Private Room',
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: AppColors.cyan,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              isFr
                  ? 'Saisissez le code PIN du salon privé créé sur la plateforme web.'
                  : 'Enter the PIN code of the private room created on the web platform.',
              style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
            ),
            const SizedBox(height: 20),

            Center(
              child: SizedBox(
                width: 240,
                child: TextField(
                  controller: _codeController,
                  textAlign: TextAlign.center,
                  maxLength: 8,
                  textCapitalization: TextCapitalization.characters,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _isLoading ? null : _submit(),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[a-zA-Z0-9]')),
                  ],
                  style: const TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 6,
                    color: AppColors.yellow,
                  ),
                  decoration: InputDecoration(
                    counterText: '',
                    hintText: 'PIN',
                    hintStyle: TextStyle(color: AppColors.cyan.withOpacity(0.3), letterSpacing: 4),
                    filled: true,
                    fillColor: AppColors.surfaceLight,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: const BorderSide(color: AppColors.cyan, width: 2),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),

            if (_errorMessage != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  _errorMessage!,
                  style: const TextStyle(color: AppColors.red, fontSize: 13),
                ),
              ),

            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: _isLoading ? null : _submit,
                style: ElevatedButton.styleFrom(
                  minimumSize: const Size(double.infinity, 48),
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                ),
                child: _isLoading && _joiningRoomId == null
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2.2, color: AppColors.background),
                      )
                    : Text(isFr ? 'Rejoindre le salon' : 'Join Room'),
              ),
            ),

            const SizedBox(height: 20),
            const Divider(color: AppColors.cardBorder, height: 1),
            const SizedBox(height: 14),

            Row(
              children: [
                Expanded(
                  child: Text(
                    isFr ? 'Mes salons associés' : 'My associated rooms',
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                ),
                if (_associatedRooms.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppColors.cyan.withOpacity(0.15),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '${_associatedRooms.length}',
                      style: const TextStyle(
                        color: AppColors.cyan,
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                const SizedBox(width: 4),
                IconButton(
                  onPressed: _isLoadingRooms ? null : _loadAssociatedRooms,
                  icon: const Icon(Icons.refresh_rounded, size: 18, color: AppColors.textMuted),
                  visualDensity: VisualDensity.compact,
                  tooltip: isFr ? 'Actualiser' : 'Refresh',
                ),
              ],
            ),
            const SizedBox(height: 8),

            if (_isLoadingRooms && _associatedRooms.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Center(
                  child: SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.cyan),
                  ),
                ),
              )
            else if (_associatedRooms.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text(
                  isFr
                      ? 'Aucun salon privé associé pour le moment.'
                      : 'No associated private rooms yet.',
                  style: const TextStyle(color: AppColors.textMuted, fontSize: 12),
                ),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 240),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: _associatedRooms.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (ctx, i) {
                    final room = _associatedRooms[i];
                    final roleColor = _roleColor(room);
                    final isJoiningThis = _joiningRoomId == room.id;
                    return InkWell(
                      onTap: _isLoading ? null : () => _onTapRoom(room),
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: AppColors.surfaceLight,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: room.isPendingDuelInvite
                                ? AppColors.yellow.withOpacity(0.5)
                                : AppColors.cardBorder,
                          ),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          room.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontWeight: FontWeight.w800,
                                            fontSize: 14,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        '${room.targetDistance}m',
                                        style: const TextStyle(
                                          color: AppColors.cyan,
                                          fontWeight: FontWeight.w800,
                                          fontSize: 13,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 5),
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 4,
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: roleColor.withOpacity(0.16),
                                          borderRadius: BorderRadius.circular(6),
                                        ),
                                        child: Text(
                                          _roleLabel(room, isFr),
                                          style: TextStyle(
                                            color: roleColor,
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                      Text(
                                        '${_gameModeLabel(room, isFr)} · ${_statusLabel(room, isFr)} · ${room.activeParticipantsCount}/${room.maxParticipants}',
                                        style: const TextStyle(
                                          color: AppColors.textMuted,
                                          fontSize: 11,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 10),
                            if (isJoiningThis)
                              const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.green),
                              )
                            else
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                decoration: BoxDecoration(
                                  color: AppColors.green.withOpacity(0.18),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  isFr ? 'Rejoindre' : 'Join',
                                  style: const TextStyle(
                                    color: AppColors.green,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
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

            const SizedBox(height: 16),
            WebPlatformLinkBanner(
              text: isFr
                  ? 'Pas encore de code PIN ? Créer un salon privé sur la plateforme web.'
                  : 'No PIN code yet? Create a private room on the web platform.',
              lang: isFr ? 'fr' : 'en',
            ),
          ],
        ),
        ),
      ),
    );
  }
}

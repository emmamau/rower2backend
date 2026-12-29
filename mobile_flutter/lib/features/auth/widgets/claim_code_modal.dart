import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../../core/localization/i18n_service.dart';
import '../../../core/network/api_client.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/web_platform_link_banner.dart';
import '../../private_rooms/models/pin_join_helper.dart';
import '../../private_rooms/models/private_room_models.dart';
import '../controllers/auth_controller.dart';

class ClaimCodeModal extends ConsumerStatefulWidget {
  const ClaimCodeModal({super.key});

  /// Ouvre la modale et retourne un [PinJoinResult] complet (imminent vs programmé vs déjà rejoint).
  static Future<PinJoinResult?> showWithResult(BuildContext context) {
    return showModalBottomSheet<PinJoinResult>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const ClaimCodeModal(),
    );
  }

  /// Méthode rétrocompatible retournant uniquement les données JSON du salon rejoint.
  static Future<Map<String, dynamic>?> show(BuildContext context) async {
    final result = await showWithResult(context);
    return result?.payload;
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
  PinJoinResult? _pendingResult;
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
        setState(() => _associatedRooms = PrivateRoomSummary.filterActive(list));
      }
    } catch (_) {
      // Ne jamais bloquer la saisie manuelle du PIN si le chargement de la liste échoue
    } finally {
      if (mounted) setState(() => _isLoadingRooms = false);
    }
  }

  String _extractErrorMessage(Object e) {
    final i18n = ref.read(i18nProvider.notifier);
    if (e is DioException) {
      if (e.type == DioExceptionType.connectionTimeout ||
          e.type == DioExceptionType.receiveTimeout ||
          e.type == DioExceptionType.sendTimeout ||
          e.type == DioExceptionType.connectionError) {
        return i18n.t('auth_claim_err_network');
      }
      final statusCode = e.response?.statusCode;
      final data = e.response?.data;
      String? errorCode;
      String? serverMsg;
      if (data is Map) {
        errorCode = data['errorCode']?.toString();
        final msg = data['message'] ?? data['error'];
        if (msg != null && msg.toString().trim().isNotEmpty) {
          serverMsg = msg.toString().trim();
        }
      }
      final mappedKey = pinErrorCodeToI18nKey(errorCode, statusCode: statusCode);
      if (mappedKey != null) {
        return i18n.t(mappedKey);
      }
      if (serverMsg != null) {
        return serverMsg;
      }
      return i18n.t('auth_claim_err_join_failed');
    }
    return i18n.t('auth_claim_err_join_failed');
  }

  Future<void> _joinWithCode(String code, {PrivateRoomSummary? room}) async {
    final i18n = ref.read(i18nProvider.notifier);
    final user = ref.read(authControllerProvider).valueOrNull;
    if (user == null) {
      setState(() => _errorMessage = i18n.t('auth_claim_err_login_required'));
      return;
    }

    setState(() {
      _isLoading = true;
      _joiningRoomId = room?.id;
      _errorMessage = null;
      _pendingResult = null;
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
        final result = parsePinJoinResult(data);

        // Si le salon est programmé ultérieurement ou déjà rejoint, afficher une confirmation claire
        if (!result.isImmediate || result.alreadyJoined) {
          _loadAssociatedRooms();
          if (mounted) {
            setState(() {
              _isLoading = false;
              _joiningRoomId = null;
              _pendingResult = result;
            });
          }
          return;
        }

        if (mounted) Navigator.of(context).pop(result);
      } else {
        throw DioException(
          requestOptions: res.requestOptions,
          response: res,
          type: DioExceptionType.badResponse,
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = _extractErrorMessage(e);
          _isLoading = false;
          _joiningRoomId = null;
        });
      }
    }
  }

  Future<void> _submit() async {
    final code = normalizePinCode(_codeController.text);
    final i18n = ref.read(i18nProvider.notifier);

    if (code.length < 4) {
      setState(() => _errorMessage = i18n.t('auth_claim_err_pin_length'));
      return;
    }

    if (_codeController.text != code) {
      _codeController.value = TextEditingValue(
        text: code,
        selection: TextSelection.collapsed(offset: code.length),
      );
    }

    await _joinWithCode(code);
  }

  Future<void> _onTapRoom(PrivateRoomSummary room) async {
    if (_isLoading) return;
    final code = room.pinCode.isNotEmpty ? room.pinCode : room.identifier;
    if (code.isEmpty) return;
    await _joinWithCode(code, room: room);
  }

  String _roleLabel(PrivateRoomSummary room) {
    final i18n = ref.read(i18nProvider.notifier);
    if (room.isPendingDuelInvite) {
      return i18n.t('auth_claim_role_duel_invite');
    }
    switch (room.myRole) {
      case 'host':
        return i18n.t('auth_claim_role_host');
      case 'pending':
        return i18n.t('auth_claim_role_pending');
      case 'duel_challenger':
        return i18n.t('auth_claim_role_duel_sent');
      case 'duel_challenged':
        return i18n.t('auth_claim_role_duel');
      case 'participant':
      default:
        return i18n.t('auth_claim_role_participant');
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

  String _gameModeLabel(PrivateRoomSummary room) {
    final i18n = ref.read(i18nProvider.notifier);
    switch (room.gameMode) {
      case 'solo':
        return i18n.t('room_mode_solo');
      case 'bot_duel':
        return i18n.t('auth_claim_mode_bot_duel');
      case 'duel_1v1':
        return i18n.t('room_mode_duel_1v1');
      case 'multi':
      default:
        return i18n.t('room_mode_multi');
    }
  }

  Widget _buildPendingResultCard(PinJoinResult result, I18nNotifier i18n) {
    final isScheduledFuture = !result.isImmediate;
    final accentColor = isScheduledFuture ? AppColors.cyan : AppColors.green;
    final formattedDate = result.scheduledStartTime != null
        ? DateFormat('dd/MM/yyyy HH:mm').format(result.scheduledStartTime!)
        : '';
    final countdown = result.scheduledStartTime != null
        ? formatPinCountdown(result.scheduledStartTime!.difference(DateTime.now()))
        : '';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: accentColor.withOpacity(0.1),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: accentColor.withOpacity(0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isScheduledFuture ? Icons.schedule_rounded : Icons.check_circle_outline_rounded,
                color: accentColor,
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isScheduledFuture
                      ? i18n.t('auth_claim_scheduled_added_title')
                      : i18n.t('auth_claim_already_joined_banner'),
                  style: TextStyle(
                    color: accentColor,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          if (result.roomTitle.isNotEmpty || result.targetDistance > 0) ...[
            const SizedBox(height: 6),
            Text(
              '${result.roomTitle.isNotEmpty ? result.roomTitle : i18n.t('room_default_title')} · ${result.targetDistance}m',
              style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700),
            ),
          ],
          if (isScheduledFuture && formattedDate.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              i18n.t('auth_claim_scheduled_added_desc', {'date': formattedDate}),
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            ),
            if (countdown.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                i18n.t('auth_claim_countdown_label', {'time': countdown}),
                style: const TextStyle(color: AppColors.yellow, fontSize: 12, fontWeight: FontWeight.w700),
              ),
            ],
          ] else if (isScheduledFuture == false && result.alreadyJoined) ...[
            const SizedBox(height: 4),
            Text(
              i18n.t('auth_claim_already_joined_banner'),
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            ),
          ],
          const SizedBox(height: 12),
          if (isScheduledFuture)
            Row(
              children: [
                Expanded(
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.cyan,
                      foregroundColor: Colors.black,
                      minimumSize: const Size(0, 40),
                    ),
                    onPressed: () {
                      Navigator.of(context).pop(result.copyWith(openWaitingList: true));
                    },
                    child: Text(
                      i18n.t('auth_claim_btn_view_waiting_rooms'),
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white70,
                    side: const BorderSide(color: Colors.white24),
                    minimumSize: const Size(0, 40),
                  ),
                  onPressed: () {
                    Navigator.of(context).pop(result.copyWith(isImmediate: true, openWaitingList: false));
                  },
                  child: Text(
                    i18n.t('auth_claim_btn_enter_water_line'),
                    style: const TextStyle(fontSize: 11.5),
                  ),
                ),
              ],
            )
          else
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.green,
                  foregroundColor: Colors.black,
                  minimumSize: const Size(double.infinity, 40),
                ),
                onPressed: () {
                  Navigator.of(context).pop(result.copyWith(isImmediate: true, openWaitingList: false));
                },
                child: Text(
                  i18n.t('auth_claim_already_joined_open'),
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
                ),
              ),
            ),
        ],
      ),
    );
  }

  String _statusLabel(PrivateRoomSummary room) {
    final i18n = ref.read(i18nProvider.notifier);
    final s = room.status.toLowerCase();
    if (s == 'running' || s == 'active') {
      return i18n.t('auth_claim_status_running');
    }
    if (s == 'countdown') {
      return i18n.t('auth_claim_status_countdown');
    }
    if (room.scheduledStartTime != null && room.scheduledStartTime!.isNotEmpty) {
      final parsed = DateTime.tryParse(room.scheduledStartTime!)?.toLocal();
      if (parsed != null) {
        return DateFormat('dd/MM HH:mm').format(parsed);
      }
    }
    return i18n.t('auth_claim_status_lobby');
  }

  @override
  Widget build(BuildContext context) {
    final lang = ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);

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
              i18n.t('auth_claim_title'),
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: AppColors.cyan,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              i18n.t('auth_claim_subtitle'),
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
                  style: AppTheme.pinCodeStyle(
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
            const SizedBox(height: 6),
            Center(
              child: Text(
                i18n.t('auth_claim_pin_hint'),
                style: const TextStyle(fontSize: 11, color: AppColors.textMuted),
              ),
            ),
            const SizedBox(height: 16),

            if (_pendingResult != null) ...[
              _buildPendingResultCard(_pendingResult!, i18n),
              const SizedBox(height: 16),
            ],

            if (_errorMessage != null)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: AppColors.red.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.red.withOpacity(0.4)),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.error_outline_rounded, color: AppColors.red, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _errorMessage!,
                        style: const TextStyle(color: AppColors.red, fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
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
                    : Text(i18n.t('auth_claim_btn_join_room')),
              ),
            ),

            const SizedBox(height: 20),
            const Divider(color: AppColors.cardBorder, height: 1),
            const SizedBox(height: 14),

            Row(
              children: [
                Expanded(
                  child: Text(
                    i18n.t('auth_claim_associated_rooms'),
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
                  tooltip: i18n.t('auth_claim_refresh_tooltip'),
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
                  i18n.t('auth_claim_no_rooms'),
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
                                          _roleLabel(room),
                                          style: TextStyle(
                                            color: roleColor,
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                      Text(
                                        '${_gameModeLabel(room)} · ${_statusLabel(room)} · ${room.activeParticipantsCount}/${room.maxParticipants}',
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
                                  i18n.t('auth_claim_btn_join_short'),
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
              text: i18n.t('auth_claim_web_banner'),
              lang: lang,
            ),
          ],
        ),
        ),
      ),
    );
  }
}

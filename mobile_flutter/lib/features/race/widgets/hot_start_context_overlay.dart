import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/localization/i18n_service.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/clock_sync_utils.dart';
import '../../../core/network/realtime_socket_service.dart';
import '../../../core/storage/secure_storage_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/exit_app_dialog.dart';
import '../../../core/widgets/orientation_lock_button.dart';
import '../../auth/controllers/auth_controller.dart';
import '../../ble/widgets/ble_status_button.dart';
import '../../private_rooms/models/favorite_private_challenge.dart';
import '../../private_rooms/models/pin_join_helper.dart';
import '../../private_rooms/models/private_room_models.dart';
import '../../private_rooms/widgets/favorite_date_picker_dialog.dart';
import '../../splash/controllers/startup_bootstrap_service.dart';
import 'view_mode_toggle_button.dart';

/// Overlay léger et immersif superposé à la vue 3D au démarrage (Hot Start).
/// - Cas 1 (Invité) : "Rejoindre la prochaine course publique ?" + pseudo invité éditable
/// - Cas 3 (Connu sans salon privé) : Rejoindre la course publique OU Créer un salon privé.
class HotStartContextOverlay extends ConsumerStatefulWidget {
  final StartupContext startupContext;
  final bool isJoiningPublic;
  final bool isWatchingPublic;
  final ValueChanged<String?> onJoinPublicRace;
  final VoidCallback? onWatchPublicRace;
  final VoidCallback onOpenPrivateRooms;
  final VoidCallback? onOpenMyRooms;
  final ValueChanged<PinJoinResult>? onJoinRoomByPin;
  final void Function(PrivateRoomSummary room, Map<String, dynamic> rawPayload)?
      onFavoriteRoomCreated;
  final ValueChanged<String>? onFavoriteDuelCreated;
  final VoidCallback onOpenLogin;
  final VoidCallback? onOpenAccount;
  final VoidCallback? onOpenLeaderboard;
  final VoidCallback? onOpenHistory;

  const HotStartContextOverlay({
    super.key,
    required this.startupContext,
    required this.isJoiningPublic,
    this.isWatchingPublic = false,
    required this.onJoinPublicRace,
    this.onWatchPublicRace,
    required this.onOpenPrivateRooms,
    this.onOpenMyRooms,
    this.onJoinRoomByPin,
    this.onFavoriteRoomCreated,
    this.onFavoriteDuelCreated,
    required this.onOpenLogin,
    this.onOpenAccount,
    this.onOpenLeaderboard,
    this.onOpenHistory,
  });

  @override
  ConsumerState<HotStartContextOverlay> createState() =>
      _HotStartContextOverlayState();
}

class _HotStartContextOverlayState extends ConsumerState<HotStartContextOverlay>
    with WidgetsBindingObserver {
  Timer? _countdownTimer;
  int? _startAtServerMs;
  int? _remainingSeconds;
  late int _targetDistance;
  bool _isResyncingPublic = false;
  DateTime? _lastResyncAttemptAt;
  late final TextEditingController _guestPseudoController;
  final TextEditingController _pinController = TextEditingController();
  bool _isJoiningPin = false;
  bool _isLaunchingFavorite = false;
  String? _pinError;
  PinJoinResult? _pendingPinResult;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _syncTargetFromContext(widget.startupContext);
    _targetDistance = widget.startupContext.nextPublicTargetDistance;
    _guestPseudoController = TextEditingController(
      text: widget.startupContext.guestPseudo ?? '',
    );

    if (widget.startupContext.scenario == HotStartScenario.guest &&
        _guestPseudoController.text.trim().isEmpty) {
      _loadGuestPseudoFallback();
    }

    _startCountdownTimer();
    if (_startAtServerMs == null || (_remainingSeconds ?? 0) <= 0) {
      _resyncPublicRaceSchedule();
    }
  }

  void _syncTargetFromContext(StartupContext ctx) {
    final syncedNowMs = ref.read(realtimeSocketServiceProvider).getSyncedServerNowMs();
    if (ctx.nextPublicStartAtServerMs != null && ctx.nextPublicStartAtServerMs! > 0) {
      _startAtServerMs = ctx.nextPublicStartAtServerMs;
      _remainingSeconds = computeDeterministicCountdownSeconds(
        _startAtServerMs!,
        syncedNowMs,
      );
    } else if (ctx.nextPublicCountdownSec != null) {
      final sec = ctx.nextPublicCountdownSec!;
      _remainingSeconds = sec;
      _startAtServerMs = sec > 0 ? syncedNowMs + sec * 1000 : null;
    } else {
      _startAtServerMs = null;
      _remainingSeconds = null;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted && !widget.isJoiningPublic) {
      _recomputeRemainingFromClock();
      _resyncPublicRaceSchedule();
    }
  }

  void _recomputeRemainingFromClock() {
    final startAtMs = _startAtServerMs;
    if (startAtMs == null) return;
    final syncedNowMs = ref.read(realtimeSocketServiceProvider).getSyncedServerNowMs();
    final next = computeDeterministicCountdownSeconds(startAtMs, syncedNowMs);
    if (next != _remainingSeconds && mounted) {
      setState(() => _remainingSeconds = next);
    }
    if (next == 0) {
      _maybeResyncExpiredSchedule();
    }
  }

  void _maybeResyncExpiredSchedule() {
    final now = DateTime.now();
    if (!_isResyncingPublic &&
        (_lastResyncAttemptAt == null ||
            now.difference(_lastResyncAttemptAt!).inSeconds >= 3)) {
      _resyncPublicRaceSchedule();
    }
  }

  @override
  void didUpdateWidget(covariant HotStartContextOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.startupContext.nextPublicStartAtServerMs !=
            oldWidget.startupContext.nextPublicStartAtServerMs ||
        widget.startupContext.nextPublicCountdownSec !=
            oldWidget.startupContext.nextPublicCountdownSec) {
      _syncTargetFromContext(widget.startupContext);
    }
    if (widget.startupContext.nextPublicTargetDistance !=
        oldWidget.startupContext.nextPublicTargetDistance) {
      _targetDistance = widget.startupContext.nextPublicTargetDistance;
    }
    if (widget.startupContext.scenario == HotStartScenario.guest &&
        oldWidget.startupContext.scenario != HotStartScenario.guest) {
      final incoming = widget.startupContext.guestPseudo?.trim() ?? '';
      if (incoming.isNotEmpty) {
        _guestPseudoController.text = incoming;
      } else if (_guestPseudoController.text.trim().isEmpty) {
        _loadGuestPseudoFallback();
      }
    } else if (widget.startupContext.guestPseudo != oldWidget.startupContext.guestPseudo &&
        _guestPseudoController.text.trim().isEmpty &&
        (widget.startupContext.guestPseudo?.trim().isNotEmpty ?? false)) {
      _guestPseudoController.text = widget.startupContext.guestPseudo!;
    }
    if (widget.isJoiningPublic && !oldWidget.isJoiningPublic) {
      _countdownTimer?.cancel();
      _countdownTimer = null;
    } else if (!widget.isJoiningPublic && oldWidget.isJoiningPublic) {
      _recomputeRemainingFromClock();
      _startCountdownTimer();
      _resyncPublicRaceSchedule();
    }
  }

  Future<void> _loadGuestPseudoFallback() async {
    try {
      final pseudo =
          await ref.read(secureStorageServiceProvider).getOrCreateGuestPseudo();
      if (mounted && _guestPseudoController.text.trim().isEmpty) {
        _guestPseudoController.text = pseudo;
      }
    } catch (_) {}
  }

  void _startCountdownTimer() {
    _countdownTimer?.cancel();
    _countdownTimer = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (!mounted || widget.isJoiningPublic) return;

      if (_startAtServerMs != null) {
        _recomputeRemainingFromClock();
      } else {
        _maybeResyncExpiredSchedule();
      }
    });
  }

  Future<void> _resyncPublicRaceSchedule() async {
    if (_isResyncingPublic || !mounted) return;
    _isResyncingPublic = true;
    _lastResyncAttemptAt = DateTime.now();
    try {
      final res = await ref
          .read(apiClientProvider)
          .getNextPublicRace()
          .timeout(const Duration(seconds: 5));
      if (!mounted) return;
      if (res.statusCode == 200 && res.data is Map) {
        final data = Map<String, dynamic>.from(res.data as Map);
        final raceObj = data['race'] is Map
            ? Map<String, dynamic>.from(data['race'] as Map)
            : null;
        final rawCd = data['secondsRemaining'] ?? raceObj?['secondsRemaining'];
        final fallbackCd =
            rawCd is num ? rawCd.toInt().clamp(0, 86400) : null;
        final rawDist = data['targetDistance'] ?? raceObj?['targetDistance'];

        final socketService = ref.read(realtimeSocketServiceProvider);
        final timing = extractTimingFromPayload(
          data,
          syncedServerNowMs: socketService.getSyncedServerNowMs(),
          fallbackCountdownSec: fallbackCd,
          preferCountdownWhenPostRacePause: true,
        );
        if (timing.serverNowMs != null) {
          socketService.seedClockOffsetFromServerNow(timing.serverNowMs);
        }

        final syncedNowMs = socketService.getSyncedServerNowMs();
        final newStartAtMs = timing.startAtServerMs;
        final newRemaining = newStartAtMs != null
            ? computeDeterministicCountdownSeconds(newStartAtMs, syncedNowMs)
            : fallbackCd;

        setState(() {
          if (newStartAtMs != null) {
            _startAtServerMs = newStartAtMs;
          }
          if (newRemaining != null) {
            _remainingSeconds = newRemaining;
          }
          if (rawDist is num && rawDist > 0) {
            _targetDistance = rawDist.toInt();
          }
        });
      }
    } catch (_) {
      // Silencieux si hors-ligne : réessai automatique au prochain cycle
    } finally {
      _isResyncingPublic = false;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _countdownTimer?.cancel();
    _countdownTimer = null;
    _guestPseudoController.dispose();
    _pinController.dispose();
    super.dispose();
  }

  String _extractPinErrorMessage(Object e) {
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

  Future<void> _submitPinJoin() async {
    if (_isJoiningPin || widget.isJoiningPublic) return;
    final i18n = ref.read(i18nProvider.notifier);
    final code = normalizePinCode(_pinController.text);

    if (code.length < 4) {
      setState(() {
        _pinError = i18n.t('auth_claim_err_pin_length');
        _pendingPinResult = null;
      });
      return;
    }

    if (_pinController.text != code) {
      _pinController.value = TextEditingValue(
        text: code,
        selection: TextSelection.collapsed(offset: code.length),
      );
    }

    final user = ref.read(authControllerProvider).valueOrNull;
    if (user == null) {
      setState(() {
        _pinError = i18n.t('auth_claim_err_login_required');
        _pendingPinResult = null;
      });
      return;
    }

    setState(() {
      _isJoiningPin = true;
      _pinError = null;
      _pendingPinResult = null;
    });

    try {
      final devToken = await ref
          .read(authControllerProvider.notifier)
          .ensureDeviceToken(guestName: user.displayPseudo);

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

        if (!result.isImmediate || result.alreadyJoined) {
          if (mounted) {
            setState(() {
              _isJoiningPin = false;
              _pendingPinResult = result;
            });
          }
          return;
        }

        if (mounted) {
          setState(() => _isJoiningPin = false);
        }
        widget.onJoinRoomByPin?.call(result);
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
          _pinError = _extractPinErrorMessage(e);
          _isJoiningPin = false;
        });
      }
    }
  }

  String _formatCountdown(int? sec) {
    if (sec == null || sec < 0) return '--:--';
    final m = sec ~/ 60;
    final s = sec % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  bool _resolveIsGuest() {
    final authUser = ref.read(authControllerProvider).valueOrNull;
    final isAuthenticated =
        ref.read(authControllerProvider.notifier).isAuthenticatedMember &&
            authUser != null;
    return !isAuthenticated ||
        widget.startupContext.scenario == HotStartScenario.guest;
  }

  void _triggerJoinPublic() {
    final isGuest = _resolveIsGuest();
    final rawPseudo = _guestPseudoController.text.trim();
    widget.onJoinPublicRace(isGuest ? (rawPseudo.isEmpty ? null : rawPseudo) : null);
  }

  String _favoriteSummaryLabel(
    FavoritePrivateChallenge favorite,
    I18nNotifier i18n,
  ) {
    final dist = favorite.prefs.targetDistance ?? 2000;
    final title = (favorite.prefs.roomTitle ?? '').trim();
    if (title.isNotEmpty) {
      return '$title (${dist}m)';
    }
    switch (favorite.gameMode) {
      case PrivateGameMode.solo:
        return i18n.t('room_default_solo_dist', {'distance': dist});
      case PrivateGameMode.botDuel:
        return i18n.t('room_default_bot_duel_dist', {'distance': dist});
      case PrivateGameMode.duel1v1:
        final opp = (favorite.prefs.duelTargetLogin ?? '').trim();
        return opp.isNotEmpty
            ? '${i18n.t('room_favorite_mode_duel1v1')} vs $opp (${dist}m)'
            : '${i18n.t('room_favorite_mode_duel1v1')} (${dist}m)';
      case PrivateGameMode.multi:
        return i18n.t('room_default_name_dist', {'distance': dist});
    }
  }

  Future<void> _launchFavorite(FavoritePrivateChallenge favorite) async {
    if (_isLaunchingFavorite) return;
    final i18n = ref.read(i18nProvider.notifier);
    final user = ref.read(authControllerProvider).valueOrNull;
    if (user == null || user.id.trim().isEmpty) return;

    DateTime? pickedDateTime;
    if (favorite.requiresDateSelection) {
      pickedDateTime = await FavoriteDatePickerDialog.show(
        context,
        favorite: favorite,
        i18n: i18n,
      );
      if (pickedDateTime == null || !mounted) return;
    }

    setState(() => _isLaunchingFavorite = true);
    try {
      final api = ref.read(apiClientProvider);
      if (favorite.gameMode == PrivateGameMode.duel1v1) {
        final payload = favorite.buildCreateDuelPayload(
          user: user,
          slotStartLocal: pickedDateTime ?? favorite.defaultNextDateTime(),
        );
        final res = await api.createDuelChallenge(payload);
        if (!mounted) return;
        setState(() => _isLaunchingFavorite = false);
        final msg = (res.data is Map ? res.data['message'] : null)?.toString() ??
            i18n.t('room_create_duel_sent');
        if (widget.onFavoriteDuelCreated != null) {
          widget.onFavoriteDuelCreated!(msg);
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(msg), backgroundColor: AppColors.green),
          );
        }
        return;
      }

      final ensuredToken = await ref
          .read(authControllerProvider.notifier)
          .ensureDeviceToken(guestName: user.displayPseudo);
      final devToken = ensuredToken.isNotEmpty
          ? ensuredToken
          : (user.deviceToken ?? '');
      final dist = favorite.prefs.targetDistance ?? 2000;
      final defaultTitle = favorite.gameMode == PrivateGameMode.solo
          ? i18n.t('room_default_solo_dist', {'distance': dist})
          : favorite.gameMode == PrivateGameMode.botDuel
              ? i18n.t('room_default_bot_duel_dist', {'distance': dist})
              : i18n.t('room_default_name_dist', {'distance': dist});

      final payload = favorite.buildCreatePrivateRacePayload(
        user: user,
        deviceToken: devToken,
        defaultTitle: defaultTitle,
        scheduledStartLocal: pickedDateTime,
      );
      final res = await api.createPrivateRace(payload);
      if (!mounted) return;
      if (res.data is Map) {
        final rawMap = Map<String, dynamic>.from(res.data as Map);
        final created = PrivateRoomSummary.fromJson(rawMap);
        setState(() => _isLaunchingFavorite = false);
        widget.onFavoriteRoomCreated?.call(created, rawMap);
      } else {
        setState(() => _isLaunchingFavorite = false);
        throw Exception(i18n.t('room_create_invalid_response'));
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLaunchingFavorite = false);
      final errMsg = ApiClient.extractUserFriendlyError(e, tr: (k) => i18n.t(k));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(errMsg),
          backgroundColor: AppColors.red,
        ),
      );
    }
  }

  Widget _buildFavoriteStarButton(
    FavoritePrivateChallenge favorite,
    I18nNotifier i18n,
  ) {
    final summary = _favoriteSummaryLabel(favorite, i18n);
    return Tooltip(
      message: i18n.t('hotstart_favorite_tooltip', {'summary': summary}),
      child: InkWell(
        key: const Key('hotstart_favorite_btn'),
        onTap: _isLaunchingFavorite
            ? null
            : () {
                HapticFeedback.mediumImpact();
                _launchFavorite(favorite);
              },
        borderRadius: BorderRadius.circular(10),
        child: Container(
          width: 32,
          height: 32,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: AppColors.yellow.withOpacity(0.16),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: AppColors.yellow.withOpacity(0.65),
            ),
          ),
          child: _isLaunchingFavorite
              ? const SizedBox(
                  width: 15,
                  height: 15,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: AppColors.yellow,
                  ),
                )
              : const Icon(
                  Icons.star_rounded,
                  color: AppColors.yellow,
                  size: 18,
                ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);
    final favorite = ref.watch(favoritePrivateChallengeProvider);
    final authUser = ref.watch(authControllerProvider).valueOrNull;
    final isAuthenticated =
        ref.read(authControllerProvider.notifier).isAuthenticatedMember &&
            authUser != null;
    final isGuest =
        !isAuthenticated || widget.startupContext.scenario == HotStartScenario.guest;
    final user = isGuest ? null : authUser;
    final pseudo = user?.displayPseudo ?? '';
    final countdownStr = _formatCountdown(_remainingSeconds);
    final dist = _targetDistance;

    final mediaSize = MediaQuery.sizeOf(context);
    final isCompactLandscape =
        mediaSize.width > mediaSize.height && mediaSize.height <= 500;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final sectionGap = isCompactLandscape ? 10.0 : 12.0;

    return Center(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          isCompactLandscape ? 16 : 20,
          isCompactLandscape ? 10 : 16,
          isCompactLandscape ? 16 : 20,
          (isCompactLandscape ? 10 : 16) + bottomInset,
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: isCompactLandscape ? 680 : 460),
          child: Container(
            padding: EdgeInsets.symmetric(
              horizontal: isCompactLandscape ? 16 : 20,
              vertical: isCompactLandscape ? 14 : 18,
            ),
            decoration: BoxDecoration(
              color: const Color(0xFF0A1120).withOpacity(0.86),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(
                color: AppColors.cyan.withOpacity(0.55),
                width: 1.5,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.65),
                  blurRadius: 30,
                  offset: const Offset(0, 12),
                ),
                BoxShadow(
                  color: AppColors.cyan.withOpacity(0.14),
                  blurRadius: 24,
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // En-tête contextuel + bouton Bluetooth + bouton fermer l'application (X)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Container(
                      width: isCompactLandscape ? 36 : 42,
                      height: isCompactLandscape ? 36 : 42,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: AppColors.cyan.withOpacity(0.28),
                            blurRadius: 12,
                          ),
                        ],
                      ),
                      child: ClipOval(
                        child: Image.asset(
                          'assets/images/rowerrace-logo.png',
                          key: const Key('hotstart_brand_logo'),
                          width: isCompactLandscape ? 36 : 42,
                          height: isCompactLandscape ? 36 : 42,
                          fit: BoxFit.cover,
                          filterQuality: FilterQuality.medium,
                          semanticLabel: 'RowerRace',
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isGuest
                                ? i18n.t('hotstart_guest_title')
                                : i18n.t('hotstart_member_welcome', {'name': pseudo}),
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: isCompactLandscape ? 16 : 17,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 0.4,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 1),
                          Text(
                            isGuest
                                ? i18n.t('hotstart_guest_subtitle')
                                : i18n.t('hotstart_member_subtitle'),
                            style: TextStyle(
                              color: Colors.white70,
                              fontSize: isCompactLandscape ? 11.5 : 12,
                              fontWeight: FontWeight.w500,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    if (!isGuest && favorite != null) ...[
                      _buildFavoriteStarButton(favorite, i18n),
                      const SizedBox(width: 6),
                    ],
                    const ViewModeToggleButton(),
                    const SizedBox(width: 6),
                    const BleStatusButton(
                      variant: BleStatusButtonVariant.overlayIcon,
                    ),
                    const SizedBox(width: 6),
                    const OrientationLockButton(
                      variant: OrientationLockButtonVariant.overlayIcon,
                    ),
                    const SizedBox(width: 6),
                    Tooltip(
                      message: i18n.t('hotstart_quit_app_tooltip'),
                      child: InkWell(
                        onTap: () async {
                          HapticFeedback.lightImpact();
                          final confirmed = await showExitAppConfirmationDialog(
                            context,
                            i18n,
                          );
                          if (!confirmed || !mounted) return;
                          _countdownTimer?.cancel();
                          _countdownTimer = null;
                          SystemNavigator.pop();
                        },
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          width: 32,
                          height: 32,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: Colors.white.withOpacity(0.08),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: Colors.white24),
                          ),
                          child: const Icon(
                            Icons.exit_to_app_rounded,
                            color: Colors.white70,
                            size: 18,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),

                SizedBox(height: sectionGap),

                // Barre d'actions rapides (3 raccourcis équilibrés pour les membres)
                if (isGuest)
                  SizedBox(
                    height: isCompactLandscape ? 34 : 38,
                    child: OutlinedButton.icon(
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        widget.onOpenLogin();
                      },
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.cyan,
                        side: BorderSide(color: AppColors.cyan.withOpacity(0.55)),
                        backgroundColor: AppColors.cyan.withOpacity(0.10),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                      ),
                      icon: const Icon(Icons.person_add_alt_1_rounded, size: 17),
                      label: Text(
                        i18n.t('hotstart_create_account_cta'),
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  )
                else
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: _QuickOverlayAction(
                          icon: Icons.person_rounded,
                          label: i18n.t('hotstart_quick_account'),
                          color: AppColors.cyan,
                          compact: isCompactLandscape,
                          onTap: widget.onOpenAccount,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _QuickOverlayAction(
                          icon: Icons.leaderboard_rounded,
                          label: i18n.t('hotstart_quick_leaderboard'),
                          color: AppColors.yellow,
                          compact: isCompactLandscape,
                          onTap: widget.onOpenLeaderboard,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _QuickOverlayAction(
                          icon: Icons.history_rounded,
                          label: i18n.t('hotstart_quick_history'),
                          color: Colors.purpleAccent,
                          compact: isCompactLandscape,
                          onTap: widget.onOpenHistory,
                        ),
                      ),
                    ],
                  ),

                // Champ pseudo invité pré-rempli et éditable (sans bloquer le 1-clic)
                if (isGuest) ...[
                  SizedBox(height: sectionGap),
                  TextField(
                    controller: _guestPseudoController,
                    enabled: !widget.isJoiningPublic,
                    maxLength: 24,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) {
                      if (!widget.isJoiningPublic) {
                        HapticFeedback.mediumImpact();
                        _triggerJoinPublic();
                      }
                    },
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                    decoration: InputDecoration(
                      counterText: '',
                      isDense: true,
                      filled: true,
                      fillColor: const Color(0xFF131D33),
                      prefixIcon: const Icon(
                        Icons.badge_outlined,
                        color: AppColors.cyan,
                        size: 18,
                      ),
                      labelText: i18n.t('hotstart_guest_pseudo_label'),
                      labelStyle: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                      hintText: i18n.t('hotstart_guest_pseudo_hint'),
                      hintStyle: const TextStyle(color: Colors.white38, fontSize: 12.5),
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: isCompactLandscape ? 9 : 11,
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(
                          color: AppColors.cyan.withOpacity(0.35),
                        ),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(
                          color: AppColors.cyan,
                          width: 1.5,
                        ),
                      ),
                    ),
                  ),
                ],

                SizedBox(height: sectionGap),

                // CTA principal unifié (Course publique + distance + compte à rebours intégrés)
                _buildUnifiedPublicRaceButton(
                  i18n: i18n,
                  distance: dist,
                  countdownStr: countdownStr,
                  isCompactLandscape: isCompactLandscape,
                ),

                // Cas 3 : Salon privé + accès direct Code PIN (1 ligne en paysage compact)
                if (!isGuest) ...[
                  SizedBox(height: sectionGap),
                  if (isCompactLandscape)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          flex: 5,
                          child: _buildPrivateRoomButton(i18n, height: 44),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 6,
                          child: _buildPinJoinRow(i18n, height: 44),
                        ),
                      ],
                    )
                  else ...[
                    _buildPrivateRoomButton(i18n, height: 46),
                    const SizedBox(height: 8),
                    _buildPinJoinRow(i18n, height: 44),
                  ],
                  if (_pinError != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      _pinError!,
                      key: const Key('hotstart_pin_error'),
                      style: const TextStyle(
                        color: Colors.redAccent,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                  if (_pendingPinResult != null) ...[
                    const SizedBox(height: 8),
                    _buildPendingPinBanner(_pendingPinResult!, i18n),
                  ],
                ],

                // Cas 1 : Lien discret de connexion pour un invité qui a déjà un compte
                if (isGuest) ...[
                  SizedBox(height: isCompactLandscape ? 6 : 10),
                  SizedBox(
                    height: isCompactLandscape ? 36 : 44,
                    child: TextButton(
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        widget.onOpenLogin();
                      },
                      child: Text(
                        i18n.t('hotstart_already_have_account'),
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          decoration: TextDecoration.underline,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildUnifiedPublicRaceButton({
    required I18nNotifier i18n,
    required int distance,
    required String countdownStr,
    required bool isCompactLandscape,
  }) {
    final ctaLabel = i18n.t('hotstart_join_public_cta');
    final metaPill = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.black.withOpacity(0.16),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.public, size: 13, color: Colors.black87),
          const SizedBox(width: 4),
          Text(
            '${distance}m · ⏱ $countdownStr',
            style: const TextStyle(
              color: Colors.black,
              fontSize: 12,
              fontWeight: FontWeight.w900,
              fontFamily: 'monospace',
            ),
          ),
        ],
      ),
    );

    final buttonHeight = isCompactLandscape ? 54.0 : 62.0;
    final busy = widget.isJoiningPublic || widget.isWatchingPublic;

    final joinButton = SizedBox(
      height: buttonHeight,
      child: ElevatedButton(
        key: const Key('hotstart_join_public_btn'),
        onPressed: busy
            ? null
            : () {
                HapticFeedback.mediumImpact();
                _triggerJoinPublic();
              },
        style: ElevatedButton.styleFrom(
          backgroundColor: AppColors.cyan,
          foregroundColor: Colors.black,
          disabledBackgroundColor: AppColors.cyan.withOpacity(0.5),
          padding: EdgeInsets.symmetric(
            horizontal: isCompactLandscape ? 14 : 12,
            vertical: isCompactLandscape ? 8 : 6,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          elevation: 6,
        ),
        child: isCompactLandscape
            ? Row(
                children: [
                  widget.isJoiningPublic
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.5,
                            color: Colors.black,
                          ),
                        )
                      : const Icon(Icons.play_arrow_rounded, size: 26),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      ctaLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 0.5,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  metaPill,
                ],
              )
            : Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      widget.isJoiningPublic
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.3,
                                color: Colors.black,
                              ),
                            )
                          : const Icon(Icons.play_arrow_rounded, size: 24),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          ctaLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 0.4,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${i18n.t('hotstart_public_race_label')} · ${distance}m · ⏱ $countdownStr',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.black87,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      fontFamily: 'monospace',
                    ),
                  ),
                ],
              ),
      ),
    );

    if (widget.onWatchPublicRace == null) {
      return joinButton;
    }

    final watchButton = Tooltip(
      message: i18n.t('hotstart_watch_public_tooltip'),
      child: SizedBox(
        height: buttonHeight,
        child: OutlinedButton(
          key: const Key('hotstart_watch_public_btn'),
          onPressed: busy
              ? null
              : () {
                  HapticFeedback.lightImpact();
                  widget.onWatchPublicRace?.call();
                },
          style: OutlinedButton.styleFrom(
            foregroundColor: AppColors.cyan,
            side: BorderSide(
              color: AppColors.cyan.withOpacity(0.65),
              width: 1.4,
            ),
            backgroundColor: AppColors.cyan.withOpacity(0.10),
            disabledForegroundColor: Colors.white38,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
          child: widget.isWatchingPublic
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.2,
                    color: AppColors.cyan,
                  ),
                )
              : Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.visibility_rounded, size: 19),
                    const SizedBox(height: 2),
                    Text(
                      i18n.t('hotstart_watch_public_cta'),
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );

    return Row(
      children: [
        Expanded(child: joinButton),
        const SizedBox(width: 8),
        watchButton,
      ],
    );
  }

  Widget _buildPrivateRoomButton(I18nNotifier i18n, {required double height}) {
    return SizedBox(
      height: height,
      child: OutlinedButton.icon(
        onPressed: widget.isJoiningPublic
            ? null
            : () {
                HapticFeedback.lightImpact();
                widget.onOpenPrivateRooms();
              },
        style: OutlinedButton.styleFrom(
          foregroundColor: Colors.white,
          side: BorderSide(
            color: AppColors.yellow.withOpacity(0.75),
            width: 1.4,
          ),
          backgroundColor: AppColors.yellow.withOpacity(0.08),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        icon: const Icon(
          Icons.lock_open_rounded,
          color: AppColors.yellow,
          size: 18,
        ),
        label: Text(
          i18n.t('hotstart_create_or_join_private_cta'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.2,
          ),
        ),
      ),
    );
  }

  Widget _buildPinJoinRow(I18nNotifier i18n, {required double height}) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: SizedBox(
            height: height,
            child: TextField(
              key: const Key('hotstart_pin_input'),
              controller: _pinController,
              enabled: !_isJoiningPin && !widget.isJoiningPublic,
              maxLength: 12,
              textCapitalization: TextCapitalization.characters,
              textInputAction: TextInputAction.go,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[a-zA-Z0-9\-\s]')),
              ],
              onChanged: (_) {
                if (_pinError != null || _pendingPinResult != null) {
                  setState(() {
                    _pinError = null;
                    _pendingPinResult = null;
                  });
                }
              },
              onSubmitted: (_) {
                HapticFeedback.lightImpact();
                _submitPinJoin();
              },
              style: AppTheme.pinCodeStyle(
                color: Colors.white,
                fontSize: 13.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.6,
              ),
              decoration: InputDecoration(
                counterText: '',
                isDense: true,
                filled: true,
                fillColor: const Color(0xFF131D33),
                prefixIcon: const Icon(
                  Icons.pin_rounded,
                  color: AppColors.yellow,
                  size: 18,
                ),
                prefixIconConstraints: const BoxConstraints(
                  minWidth: 36,
                  minHeight: 36,
                ),
                hintText: i18n.t('hotstart_pin_hint'),
                hintStyle: const TextStyle(
                  color: Colors.white38,
                  fontSize: 12.5,
                  letterSpacing: 0.2,
                  fontFamily: 'sans-serif',
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 11,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(
                    color: AppColors.yellow.withOpacity(0.35),
                  ),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(
                    color: AppColors.yellow,
                    width: 1.4,
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 6),
        SizedBox(
          height: height,
          child: ElevatedButton(
            key: const Key('hotstart_pin_join_btn'),
            onPressed: (_isJoiningPin || widget.isJoiningPublic)
                ? null
                : () {
                    HapticFeedback.mediumImpact();
                    _submitPinJoin();
                  },
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.yellow,
              foregroundColor: Colors.black,
              disabledBackgroundColor: AppColors.yellow.withOpacity(0.45),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: _isJoiningPin
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: Colors.black,
                    ),
                  )
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        i18n.t('hotstart_pin_join_btn'),
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      const SizedBox(width: 3),
                      const Icon(Icons.arrow_forward_rounded, size: 15),
                    ],
                  ),
          ),
        ),
      ],
    );
  }
  Widget _buildPendingPinBanner(PinJoinResult result, I18nNotifier i18n) {
    final isScheduledFuture = !result.isImmediate;
    final accentColor = isScheduledFuture ? AppColors.cyan : AppColors.green;
    final countdown = result.scheduledStartTime != null
        ? formatPinCountdown(result.scheduledStartTime!.difference(DateTime.now()))
        : '';
    final title = isScheduledFuture
        ? i18n.t('auth_claim_scheduled_added_title')
        : i18n.t('auth_claim_already_joined_banner');
    final roomInfo = [
      if (result.roomTitle.isNotEmpty) result.roomTitle,
      if (result.targetDistance > 0) '${result.targetDistance}m',
      if (isScheduledFuture && countdown.isNotEmpty) countdown,
    ].join(' · ');

    return Container(
      key: const Key('hotstart_pin_pending_banner'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: accentColor.withOpacity(0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: accentColor.withOpacity(0.45)),
      ),
      child: Row(
        children: [
          Icon(
            isScheduledFuture ? Icons.schedule_rounded : Icons.check_circle_outline_rounded,
            color: accentColor,
            size: 18,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: accentColor,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                if (roomInfo.isNotEmpty)
                  Text(
                    roomInfo,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
              ],
            ),
          ),
          TextButton(
            key: const Key('hotstart_pin_view_rooms_btn'),
            onPressed: () {
              HapticFeedback.selectionClick();
              if (widget.onOpenMyRooms != null) {
                widget.onOpenMyRooms!();
              } else {
                widget.onOpenPrivateRooms();
              }
            },
            style: TextButton.styleFrom(
              foregroundColor: accentColor,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              minimumSize: const Size(0, 32),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text(
              i18n.t('hotstart_pin_view_rooms'),
              style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w900),
            ),
          ),
        ],
      ),
    );
  }
}

class _QuickOverlayAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final bool compact;
  final VoidCallback? onTap;

  const _QuickOverlayAction({
    required this.icon,
    required this.label,
    required this.color,
    this.compact = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap == null
          ? null
          : () {
              HapticFeedback.selectionClick();
              onTap!();
            },
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: EdgeInsets.symmetric(
          vertical: compact ? 6 : 7,
          horizontal: compact ? 10 : 4,
        ),
        decoration: BoxDecoration(
          color: color.withOpacity(0.10),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: color.withOpacity(0.35)),
        ),
        child: compact
            ? Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, color: color, size: 16),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 24,
                    height: 24,
                    child: Center(
                      child: Icon(icon, color: color, size: 18),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

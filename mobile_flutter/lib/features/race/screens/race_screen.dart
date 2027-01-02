import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/localization/i18n_service.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/realtime_socket_service.dart';
import '../../../core/storage/secure_storage_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/orientation_helper.dart';
import '../../../core/utils/system_ui_helper.dart';
import '../../../core/utils/wakelock_service.dart';
import '../../../core/widgets/exit_app_dialog.dart';
import '../../../core/widgets/rower_navigation_drawer.dart';
import '../../../core/widgets/rower_race_logo.dart';
import '../../account/screens/account_screen.dart';
import '../../account/screens/leaderboard_screen.dart';
import '../../account/screens/statistics_screen.dart';
import '../../auth/controllers/auth_controller.dart';
import '../../auth/models/user_profile.dart';
import '../../auth/widgets/login_modal.dart';
import '../../ble/models/rowing_metrics.dart';
import '../../ble/services/ble_ftms_service.dart';
import '../../ble/services/garmin_pairing_service.dart';
import '../../ble/widgets/ble_diagnostic_panel.dart';
import '../../ble/widgets/ble_scanner_sheet.dart';
import '../../ble/widgets/ble_status_button.dart';
import '../../buoy_hunt/screens/buoy_hunt_screen.dart';
import '../../private_rooms/models/private_room_models.dart';
import '../../private_rooms/screens/private_room_manager_screen.dart';
import '../../splash/controllers/startup_bootstrap_service.dart';
import '../controllers/race_controller.dart';
import '../models/live_racer_metric.dart';
import '../models/offline_activity.dart';
import '../models/race_session_state.dart';
import '../models/regatta_preferences.dart';
import '../services/garmin_public_race_auto_join_service.dart';
import '../services/offline_history_service.dart';
import '../services/race_end_state_store.dart';
import '../widgets/race_camera.dart';
import '../widgets/false_start_overlay.dart';
import '../widgets/fullscreen_cockpit.dart';
import '../widgets/hot_start_context_overlay.dart';
import '../widgets/network_quality_overlay.dart';
import '../widgets/offline_history_sheet.dart';
import '../widgets/podium_finish_modal.dart';
import '../widgets/race_charts_screen.dart';
import '../models/stroke_power_tracker.dart';
import '../services/race_charts_archive.dart';
import '../widgets/post_race_conversion_screen.dart';
import '../widgets/pre_start_countdown_overlay.dart';
import '../widgets/private_room_waiting_overlay.dart';
import '../widgets/race_radar_widget.dart';
import '../widgets/race_speaker_overlay.dart';
import '../widgets/regatta_floating_leaderboard.dart';
import '../widgets/regatta_settings_sheet.dart';
import '../widgets/regatta_3d_hud_overlay.dart';
import '../widgets/regatta_water_3d_view.dart';
import '../widgets/regatta_water_painter.dart';
import '../widgets/telemetry_hud_bar.dart';
import '../widgets/leave_room_dialog.dart';
import '../widgets/virtual_rower_control_bar.dart';
import '../widgets/coach_water_hud.dart';

/// Écran principal de la régate en temps réel.
/// Reflète la vue Régate Web : plan d'eau 2D, kayaks personnalisés, bots/concurrents,
/// classement flottant dépliable, suivi caméra, HUD paramétrable, bannière salon privé et podium.
class RaceScreen extends ConsumerStatefulWidget {
  final RaceEntryMode mode;
  final String roomId;
  final double targetDistance;
  final StartupContext? startupContext;

  const RaceScreen({
    super.key,
    this.mode = RaceEntryMode.publicRace,
    this.roomId = '',
    this.targetDistance = 2000.0,
    this.startupContext,
  });

  @override
  ConsumerState<RaceScreen> createState() => _RaceScreenState();
}

class _RaceScreenState extends ConsumerState<RaceScreen> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  late bool _isCockpitView;
  bool _showPodiumModal = false;
  bool _podiumTriggerScheduled = false;

  /// Coups de rame de toute la course, quelle que soit la vue affichée.
  final StrokePowerHistoryTracker _raceHistory =
      StrokePowerHistoryTracker(maxStoredStrokes: 3000);
  SavedRaceCharts? _raceCharts;
  final Set<String> _dismissedLeaderboardRaceIds = <String>{};
  Offset _coachHudOffset = Offset.zero;
  bool _isPrivateBannerCollapsed = false;
  bool _waitingOverlayDismissed = false;
  bool _isPinCopied = false;
  String? _followedUserId;
  bool _hasManualCameraSelection = false;
  String _lastCameraRaceId = '';
  bool _showGoFlash = false;
  Timer? _goFlashTimer;
  bool _webGl3DUnsupported = false;
  bool _waterBrandingEnabled = true;
  StreamSubscription<Map<String, dynamic>>? _platformSettingsSub;
  bool _isLandscapeLockedFor3D = false;
  bool _isJoiningPublic = false;
  bool _isWatchingPublic = false;
  bool _isConnectingPrivate = false;
  StartupContext? _effectiveStartupContext;
  PostRaceConversionType? _activeConversionType;
  WakelockService? _wakelockService;

  bool get _isOffline => widget.mode == RaceEntryMode.offlineSolo;

  void _syncOrientationFor3D(bool active3D) {
    if (active3D == _isLandscapeLockedFor3D) return;
    _isLandscapeLockedFor3D = active3D;
    OrientationHelper.set3DLandscapeDesired(active3D);
  }

  void _setFollowedCamera(String? uid, String myUserId) {
    final cleaned = (uid ?? '').trim();
    final isDefaultSelf = cleaned.isEmpty || isSameRaceUserId(cleaned, myUserId);
    setState(() {
      _followedUserId = isDefaultSelf ? null : cleaned;
      _hasManualCameraSelection = !isDefaultSelf;
    });
  }

  @override
  void initState() {
    super.initState();
    _isCockpitView = _isOffline;
    _effectiveStartupContext = widget.startupContext;
    _isConnectingPrivate = widget.mode == RaceEntryMode.privateRoom &&
        widget.roomId.isNotEmpty &&
        ref.read(raceControllerProvider).raceId.isEmpty;
    _wakelockService = ref.read(wakelockServiceProvider);
    unawaited(_wakelockService!.enterRaceScreen());
    unawaited(SystemUiHelper.applyImmersiveSticky());
    _loadWaterBrandingSetting();
    _platformSettingsSub = ref
        .read(realtimeSocketServiceProvider)
        .platformSettingsUpdatedStream
        .listen((data) {
      if (!mounted) return;
      if (data.containsKey('waterBrandingEnabled')) {
        final next = data['waterBrandingEnabled'] == true;
        if (next != _waterBrandingEnabled) {
          setState(() => _waterBrandingEnabled = next);
        }
      }
    });
    _syncOrientationFor3D(
      !_isOffline &&
          ref.read(regattaPreferencesProvider).enable3DView &&
          !_webGl3DUnsupported,
    );

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final notifier = ref.read(raceControllerProvider.notifier);
      if (_isConnectingPrivate) {
        final i18n = ref.read(i18nProvider.notifier);
        final ready = await _ensureHardwareReadyForRace(
          enterLabel: i18n.t('ble_enter_room_cta'),
        );
        if (!mounted) return;
        if (ready) {
          await notifier.joinPrivateRoomByCode(widget.roomId);
          if (mounted) {
            setState(() => _isConnectingPrivate = false);
          }
        } else {
          final cur = _effectiveStartupContext;
          setState(() {
            _isConnectingPrivate = false;
            if (cur == null || cur.scenario == HotStartScenario.knownWithPrivateRoom) {
              _effectiveStartupContext = StartupContext(
                scenario: HotStartScenario.knownNoPrivateRoom,
                user: cur?.user ?? ref.read(authControllerProvider).valueOrNull,
                isAuthenticatedMember:
                    cur?.isAuthenticatedMember ??
                        ref.read(authControllerProvider.notifier).isAuthenticatedMember,
                nextPublicCountdownSec: cur?.nextPublicCountdownSec,
                nextPublicStartAtServerMs: cur?.nextPublicStartAtServerMs,
                nextPublicTargetDistance: cur?.nextPublicTargetDistance ?? 2000,
                nextPublicParticipantsCount: cur?.nextPublicParticipantsCount ?? 0,
                guestPseudo: cur?.guestPseudo,
              );
            }
          });
        }
      } else {
        notifier.startSession(
          mode: widget.mode,
          roomId: widget.roomId,
          targetDistance: widget.targetDistance,
        );
      }
    });
  }

  Future<void> _loadWaterBrandingSetting() async {
    try {
      final res = await ref.read(apiClientProvider).getWaterBrandingSettings();
      if (!mounted) return;
      if (res.statusCode == 200 && res.data is Map) {
        final data = Map<String, dynamic>.from(res.data as Map);
        if (data.containsKey('waterBrandingEnabled')) {
          final next = data['waterBrandingEnabled'] == true;
          if (next != _waterBrandingEnabled) {
            setState(() => _waterBrandingEnabled = next);
          }
        }
      }
    } catch (_) {
      // Conserve l'affichage par défaut en cas d'indisponibilité réseau ponctuelle
    }
  }

  @override
  void dispose() {
    _platformSettingsSub?.cancel();
    _goFlashTimer?.cancel();
    if (_isLandscapeLockedFor3D) {
      OrientationHelper.set3DLandscapeDesired(false);
    }
    unawaited(_wakelockService?.exitRaceScreen());
    super.dispose();
  }

  Future<bool> _onWillPop() async {
    if (_isOffline) {
      ref.read(raceControllerProvider.notifier).reset();
      return true;
    }

    final state = ref.read(raceControllerProvider);
    final i18n = ref.read(i18nProvider.notifier);
    final isDnf = isPlayerAbandonedInState(state);
    final isFinishedClean = isPlayerFinishedCleanlyInState(state);
    final isDone = isFinishedClean || isDnf;

    // Salon privé ou duel terminé proprement (non DNF) : proposer de conserver ou supprimer de la liste
    if (state.isPrivateSalon && isFinishedClean && !state.isSpectatorOnly) {
      final choice = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: const Color(0xFF1E2638),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text(
            i18n.t('room_exit_finished_title'),
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
          ),
          content: Text(
            i18n.t('room_exit_finished_msg'),
            style: const TextStyle(color: Colors.white70, fontSize: 14),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop('keep'),
              child: Text(i18n.t('room_exit_keep_btn'), style: const TextStyle(color: Colors.white70)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.redAccent,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(ctx).pop('delete'),
              child: Text(i18n.t('room_exit_delete_btn')),
            ),
          ],
        ),
      );
      if (choice == null) return false;
      if (choice == 'delete') {
        await ref
            .read(raceControllerProvider.notifier)
            .leavePrivateRoomPermanently(deleteOnServer: state.isOrganizer);
      } else {
        await ref.read(raceControllerProvider.notifier).leavePrivateRoomTemporary();
      }
      return true;
    }

    // Salon privé ou duel (en attente, décompte 15s, en cours ou DNF) :
    // « Sortir temporairement » n'est proposé QUE si la course n'a pas démarré et que le joueur n'est pas DNF.
    if (state.isPrivateSalon && !state.isSpectatorOnly && state.phase != RacePhase.idle) {
      final exitMode = resolvePrivateRoomExitMode(state);
      final isRacing = exitMode == PrivateRoomExitMode.raceStarted;
      final choice = await showPrivateRoomExitDialog(
        context: context,
        i18n: i18n,
        mode: exitMode,
      );
      if (choice == null || choice == PrivateRoomExitAction.stay) return false;
      if (choice == PrivateRoomExitAction.temporaryExit) {
        if (exitMode != PrivateRoomExitMode.waitingLobby) return false;
        await ref.read(raceControllerProvider.notifier).leavePrivateRoomTemporary();
        return true;
      }
      if (choice == PrivateRoomExitAction.quitDnf) {
        await ref
            .read(raceControllerProvider.notifier)
            .leavePrivateRoomPermanently(deleteOnServer: false);
        return true;
      }
      if (isRacing) {
        await ref.read(raceControllerProvider.notifier).abandonRace();
      }
      await ref
          .read(raceControllerProvider.notifier)
          .leavePrivateRoomPermanently(deleteOnServer: state.isOrganizer && !isRacing);
      return true;
    }

    if (state.isSpectatorOnly || isDone || state.phase == RacePhase.lobbyWaiting || state.phase == RacePhase.idle) {
      if (!state.isPrivateSalon && state.raceId.isNotEmpty) {
        ref
            .read(garminPublicRaceAutoJoinProvider)
            .markPublicRaceManuallyLeft(state.raceId);
        if (!state.isSpectatorOnly && !isDone && state.phase != RacePhase.idle) {
          unawaited(ref.read(raceControllerProvider.notifier).leavePublicRace());
          return true;
        }
      }
      ref.read(raceControllerProvider.notifier).reset();
      return true;
    }

    final leavingPublicRaceId = (!state.isPrivateSalon && state.raceId.isNotEmpty)
        ? state.raceId
        : '';

    final shouldQuit = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF1E2638),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          i18n.t('race_quit_title'),
          style: const TextStyle(
            color: Colors.amberAccent,
            fontWeight: FontWeight.w900,
            letterSpacing: 1.0,
          ),
        ),
        content: Text(
          i18n.t('race_quit_msg'),
          style: const TextStyle(color: Colors.white70, fontSize: 14),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(i18n.t('race_quit_continue'), style: const TextStyle(color: Colors.white70)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.redAccent,
              foregroundColor: Colors.white,
            ),
            onPressed: () {
              if (leavingPublicRaceId.isNotEmpty) {
                ref
                    .read(garminPublicRaceAutoJoinProvider)
                    .markPublicRaceManuallyLeft(leavingPublicRaceId);
              }
              unawaited(ref.read(raceControllerProvider.notifier).abandonRace());
              Navigator.of(context).pop(true);
            },
            child: Text(i18n.t('race_quit_abandon')),
          ),
        ],
      ),
    );

    return shouldQuit ?? false;
  }

  void _openSettingsSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const RegattaSettingsSheet(),
    );
  }

  void _openCameraSelector(RaceSessionState state, String myUserId, I18nNotifier i18n) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF141A28),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: Row(
                children: [
                  const Text('🎥', style: TextStyle(fontSize: 18)),
                  const SizedBox(width: 8),
                  Text(
                    i18n.t('race_screen_follow_kayak'),
                    style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w900),
                  ),
                ],
              ),
            ),
            const Divider(color: Colors.white12, height: 1),
            ListTile(
              leading: const Icon(Icons.my_location, color: AppColors.cyan),
              title: Text(
                i18n.t('race_screen_my_kayak_focus'),
                style: const TextStyle(color: AppColors.cyan, fontWeight: FontWeight.w800),
              ),
              trailing: (!_hasManualCameraSelection || _followedUserId == null || _followedUserId!.isEmpty || isSameRaceUserId(_followedUserId, myUserId))
                  ? const Icon(Icons.check, color: AppColors.cyan)
                  : null,
              onTap: () {
                _setFollowedCamera(null, myUserId);
                Navigator.of(ctx).pop();
              },
            ),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: state.racers.length,
                itemBuilder: (_, idx) {
                  final r = state.racers[idx];
                  final isSelected = isSameRaceUserId(_followedUserId, r.userId);
                  return ListTile(
                    dense: true,
                    leading: r.isBot
                        ? const Text('🤖', style: TextStyle(fontSize: 16))
                        : const RowerRaceBrandIcon(size: 20),
                    title: Text(
                      'L${r.lane} · ${r.name}',
                      style: TextStyle(
                        color: isSameRaceUserId(r.userId, myUserId) ? AppColors.cyan : Colors.white,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    subtitle: Text(
                      '${r.dist}m · ${r.watts}W',
                      style: const TextStyle(color: Colors.white54, fontSize: 11),
                    ),
                    trailing: isSelected ? const Icon(Icons.check, color: AppColors.yellow) : null,
                    onTap: () {
                      _setFollowedCamera(r.userId, myUserId);
                      Navigator.of(ctx).pop();
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _copyPin(String pin) async {
    if (pin.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: pin));
    if (!mounted) return;
    setState(() => _isPinCopied = true);
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted) setState(() => _isPinCopied = false);
    });
  }

  Future<void> _handleStartPrivateRace() async {
    final err = await ref.read(raceControllerProvider.notifier).startPrivateRace();
    if (err != null && err.isNotEmpty && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(err),
          backgroundColor: AppColors.red,
        ),
      );
    }
  }

  String _formatMinSec(int seconds) {
    if (seconds <= 0) return '0m 00s';
    final m = seconds ~/ 60;
    final s = seconds % 60;
    return '${m}m ${s.toString().padLeft(2, '0')}s';
  }

  Future<bool> _ensureHardwareReadyForRace({required String enterLabel}) async {
    final authNotifier = ref.read(authControllerProvider.notifier);
    final user = ref.read(authControllerProvider).valueOrNull;
    final canUseTestMode =
        authNotifier.isAuthenticatedMember && (user?.canUseVirtualRower ?? false);
    final bleService = ref.read(bleFtmsServiceProvider);
    final garminPaired = ref.read(garminPairingProvider).isPaired;
    if (!canUseTestMode && bleService.isVirtualRower) {
      await bleService.disconnect();
    }
    if (bleService.isHardwareReady(allowTestMode: canUseTestMode) || garminPaired) {
      return true;
    }
    final confirmed = await BleScannerSheet.show(
      context,
      requireValidationToEnter: true,
      enterButtonLabel: enterLabel,
    );
    if (!mounted) return false;
    return confirmed == true &&
        (ref
                .read(bleFtmsServiceProvider)
                .isHardwareReady(allowTestMode: canUseTestMode) ||
            ref.read(garminPairingProvider).isPaired);
  }

  Future<void> _handleHotStartWatchPublic() async {
    if (_isWatchingPublic || _isJoiningPublic) return;
    setState(() => _isWatchingPublic = true);
    try {
      await ref.read(raceControllerProvider.notifier).watchPublicRace();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.toString().replaceFirst('Exception: ', '')),
            backgroundColor: AppColors.red,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isWatchingPublic = false);
      }
    }
  }

  Future<void> _handleHotStartFavoriteRoomCreated(
    PrivateRoomSummary room,
    Map<String, dynamic> rawPayload,
  ) async {
    if (!mounted) return;
    final i18n = ref.read(i18nProvider.notifier);
    final user = ref.read(authControllerProvider).valueOrNull;

    if (room.startMode == 'scheduled') {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(i18n.t('room_favorite_created_toast')),
          backgroundColor: AppColors.green,
        ),
      );
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => PrivateRoomManagerScreen(
            initialTabIndex: 1,
            initialActiveRoom: room,
          ),
        ),
      );
      return;
    }

    final ready = await _ensureHardwareReadyForRace(
      enterLabel: i18n.t('ble_enter_room_cta'),
    );
    if (!ready || !mounted) return;

    final payload = Map<String, dynamic>.from(rawPayload);
    if (user != null && user.id.isNotEmpty) {
      payload['userId'] = payload['userId'] ?? user.id;
      payload['hostUserId'] = payload['hostUserId'] ?? user.id;
      payload['isOrganizer'] = true;
    }
    payload['raceId'] = payload['raceId'] ?? room.id;
    payload['pinCode'] = payload['pinCode'] ?? room.pinCode;
    payload['code'] = payload['code'] ?? room.code;
    payload['targetDistance'] = payload['targetDistance'] ?? room.targetDistance;
    payload['maxParticipants'] = payload['maxParticipants'] ?? room.maxParticipants;
    payload['startMode'] = payload['startMode'] ?? room.startMode;
    payload['gameMode'] = payload['gameMode'] ?? room.gameMode;

    ref.read(raceControllerProvider.notifier).setupFromPrivateRoom(payload);
    final target = room.targetDistance > 0 ? room.targetDistance.toDouble() : 2000.0;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => RaceScreen(
          mode: RaceEntryMode.privateRoom,
          roomId: room.id.isNotEmpty ? room.id : 'salon',
          targetDistance: target,
        ),
      ),
    );
  }

  void _handleHotStartFavoriteDuelCreated(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), backgroundColor: AppColors.green),
    );
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const PrivateRoomManagerScreen(initialTabIndex: 3),
      ),
    );
  }

  Future<void> _handleHotStartJoinPublic([String? guestPseudo]) async {
    if (_isJoiningPublic) return;
    final i18n = ref.read(i18nProvider.notifier);
    final ready = await _ensureHardwareReadyForRace(
      enterLabel: i18n.t('ble_enter_race_cta'),
    );
    if (!ready || !mounted) return;
    setState(() => _isJoiningPublic = true);
    try {
      final authNotifier = ref.read(authControllerProvider.notifier);
      if (!authNotifier.isAuthenticatedMember) {
        final storage = ref.read(secureStorageServiceProvider);
        final trimmed = guestPseudo?.trim() ?? '';
        final effectivePseudo = trimmed.isNotEmpty
            ? trimmed
            : await storage.getOrCreateGuestPseudo();
        await storage.saveGuestPseudo(effectivePseudo);
        await storage.saveDisplayPseudo(effectivePseudo);
        ref
            .read(raceControllerProvider.notifier)
            .updateUserDisplayName(effectivePseudo);
        await authNotifier.ensureDeviceToken(guestName: effectivePseudo);
      }
      ref.read(garminPublicRaceAutoJoinProvider).clearManuallyLeftPublicRace();
      await ref.read(raceControllerProvider.notifier).joinPublicRace();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.toString().replaceFirst('Exception: ', '')),
            backgroundColor: AppColors.red,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isJoiningPublic = false);
      }
    }
  }

  Future<void> _handleHotStartLogin() async {
    final ok = await LoginModal.show(context);
    if (ok == true && mounted) {
      final user = ref.read(authControllerProvider).valueOrNull;
      final cur = _effectiveStartupContext;
      setState(() {
        _effectiveStartupContext = StartupContext(
          scenario: HotStartScenario.knownNoPrivateRoom,
          user: user,
          isAuthenticatedMember: true,
          nextPublicCountdownSec: cur?.nextPublicCountdownSec,
          nextPublicStartAtServerMs: cur?.nextPublicStartAtServerMs,
          nextPublicTargetDistance: cur?.nextPublicTargetDistance ?? 2000,
          nextPublicParticipantsCount: cur?.nextPublicParticipantsCount ?? 0,
        );
      });
    }
  }

  StartupContext _buildFallbackStartupContext() {
    final cur = _effectiveStartupContext;
    final authNotifier = ref.read(authControllerProvider.notifier);
    final user = cur?.user ?? ref.read(authControllerProvider).valueOrNull;
    final isMember =
        cur?.isAuthenticatedMember ?? authNotifier.isAuthenticatedMember;
    return StartupContext(
      scenario: isMember && user != null
          ? HotStartScenario.knownNoPrivateRoom
          : HotStartScenario.guest,
      user: isMember ? user : null,
      isAuthenticatedMember: isMember,
      nextPublicCountdownSec: cur?.nextPublicCountdownSec,
      nextPublicStartAtServerMs: cur?.nextPublicStartAtServerMs,
      nextPublicTargetDistance: cur?.nextPublicTargetDistance ?? 2000,
      nextPublicParticipantsCount: cur?.nextPublicParticipantsCount ?? 0,
      guestPseudo: cur?.guestPseudo,
    );
  }

  void _resetToLobbyOrPop({bool returnToHome = false}) {
    if (mounted) {
      setState(() {
        _showPodiumModal = false;
        _podiumTriggerScheduled = false;
        _activeConversionType = null;
      });
    }
    ref.read(raceControllerProvider.notifier).reset();
    final nav = Navigator.of(context);
    if (returnToHome && nav.canPop()) {
      nav.popUntil((route) => route.isFirst);
    } else if (nav.canPop()) {
      nav.pop();
    } else if (_effectiveStartupContext == null && mounted) {
      final fallbackContext = _buildFallbackStartupContext();
      nav.pushAndRemoveUntil(
        MaterialPageRoute<void>(
          builder: (_) => RaceScreen(
            mode: RaceEntryMode.hotStartLobby,
            startupContext: fallbackContext,
          ),
        ),
        (route) => false,
      );
    }
  }

  void _recordRaceCharts(RaceSessionState? prev, RaceSessionState next) {
    _raceHistory.syncRaceContext(raceId: next.raceId, phase: next.phase);
    final isActivelyRowing = !next.isDnf &&
        (next.phase == RacePhase.racing ||
            (next.phase == RacePhase.solo &&
                next.offlineStatus == OfflineSessionStatus.running));
    if (isActivelyRowing) {
      _raceCharts = null;
      final m = next.myMetrics;
      _raceHistory.recordMetrics(
        instantPower: m.instantPower,
        instantPace: m.instantPace,
        strokeCount: m.strokeCount,
        strokeRate: m.strokeRate,
        heartRate: m.heartRate,
        elapsedSeconds: next.elapsedTimeSeconds,
      );
      return;
    }
    final justEnded = (next.isFinished && !(prev?.isFinished ?? false)) ||
        (next.isDnf && !(prev?.isDnf ?? false));
    if (!justEnded || _raceHistory.totalStrokesRecorded < 2) return;

    final now = DateTime.now().millisecondsSinceEpoch;
    final charts = SavedRaceCharts(
      raceId: next.raceId.isNotEmpty ? next.raceId : 'local_$now',
      savedAtMs: now,
      targetDistance: next.targetDistance,
      samples: List.of(_raceHistory.allSamples),
    );
    _raceCharts = charts;
    ref
        .read(raceChartsArchiveProvider)
        .save(ref.read(authControllerProvider).valueOrNull, charts)
        .catchError((_) {});
  }

  Future<({OfflineActivity? activity, SavedRaceCharts? charts})>
      _saveCurrentOfflineActivityAndCharts() async {
    final notifier = ref.read(raceControllerProvider.notifier);
    final samples = List<StrokePowerSample>.of(_raceHistory.allSamples);
    final activity = notifier.buildCurrentOfflineActivity(chartSamples: samples);
    if (activity == null) {
      return (activity: null, charts: null);
    }
    await ref.read(offlineHistoryProvider.notifier).addActivity(activity);
    final charts = activity.toSavedRaceCharts();
    if (charts != null) {
      _raceCharts = charts;
      await ref
          .read(raceChartsArchiveProvider)
          .save(ref.read(authControllerProvider).valueOrNull, charts)
          .catchError((_) {});
    }
    return (activity: activity, charts: charts);
  }

  Future<void> _confirmAndStopOfflineSession() async {
    final i18n = ref.read(i18nProvider.notifier);
    final shouldStop = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1E2638),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          i18n.t('race_offline_stop_confirm_title'),
          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
        ),
        content: Text(
          i18n.t('race_offline_stop_confirm_body'),
          style: const TextStyle(color: Colors.white70, fontSize: 14),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(
              i18n.t('race_offline_stop_resume_btn'),
              style: const TextStyle(color: AppColors.cyan, fontWeight: FontWeight.w700),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.red,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(i18n.t('race_offline_stop_confirm_btn')),
          ),
        ],
      ),
    );
    if (shouldStop != true || !mounted) return;

    final saved = await _saveCurrentOfflineActivityAndCharts();
    if (!mounted) return;

    if (saved.activity != null && saved.charts != null) {
      await _showOfflineSummaryDialog(saved.activity!, saved.charts!);
      if (!mounted) return;
    }

    ref.read(raceControllerProvider.notifier).reset();
    if (_isOffline && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    } else {
      setState(() => _isCockpitView = false);
    }
  }

  Future<void> _showOfflineSummaryDialog(
    OfflineActivity activity,
    SavedRaceCharts charts,
  ) async {
    final i18n = ref.read(i18nProvider.notifier);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1E2638),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text(
          i18n.t('race_offline_summary_title'),
          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${activity.formattedDuration}  •  ${activity.formattedKm}  •  ${activity.avgPowerWatts} W',
              style: const TextStyle(
                color: AppColors.cyan,
                fontSize: 15,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: () {
                  Navigator.of(ctx).push(
                    MaterialPageRoute(
                      builder: (_) => RaceChartsScreen(race: charts),
                    ),
                  );
                },
                icon: const Icon(Icons.show_chart, size: 18),
                label: Text(i18n.t('race_charts_button')),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.cyan,
                  foregroundColor: Colors.black,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(
              i18n.t('race_offline_close_btn'),
              style: const TextStyle(color: Colors.white70),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _handlePodiumQuit(RaceSessionState sessionState) async {
    final storage = ref.read(secureStorageServiceProvider);
    final endStateStore = RaceEndStateStore(storage);
    if (sessionState.raceId.isNotEmpty) {
      _dismissedLeaderboardRaceIds.add(sessionState.raceId);
      await endStateStore.markLeaderboardDismissed(
        sessionState.raceId,
        sessionState.myUserId,
      );
    }
    if (!sessionState.isDnf) {
      await storage.incrementCompletedRacesCount();
    }
    final hasSeenGuest = await storage.hasSeenGuestConversionPrompt();
    final hasSeenFreemium = await storage.hasSeenFreemiumConversionPrompt();
    final authNotifier = ref.read(authControllerProvider.notifier);
    final user = ref.read(authControllerProvider).valueOrNull;

    final convType = resolvePostRaceConversionType(
      isAuthenticatedMember: authNotifier.isAuthenticatedMember,
      isSubscriber: user?.isSubscriber ?? false,
      isAdmin: user?.isAdmin ?? false,
      isDnf: sessionState.isDnf,
      hasSeenGuestPrompt: hasSeenGuest,
      hasSeenFreemiumPrompt: hasSeenFreemium,
    );

    if (convType == PostRaceConversionType.guestRegister) {
      await storage.markGuestConversionPromptShown();
      if (mounted) {
        setState(() {
          _showPodiumModal = false;
          _activeConversionType = convType;
        });
      }
      return;
    }

    if (convType == PostRaceConversionType.freemiumSubscribe) {
      await storage.markFreemiumConversionPromptShown();
      if (mounted) {
        setState(() {
          _showPodiumModal = false;
          _activeConversionType = convType;
        });
      }
      return;
    }

    _resetToLobbyOrPop(returnToHome: true);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<RaceSessionState>(raceControllerProvider, (prev, next) {
      _recordRaceCharts(prev, next);
      if (prev?.raceId != next.raceId ||
          (prev?.phase == RacePhase.lobbyWaiting &&
              next.phase != RacePhase.lobbyWaiting)) {
        if (_waitingOverlayDismissed) {
          if (mounted) {
            setState(() => _waitingOverlayDismissed = false);
          } else {
            _waitingOverlayDismissed = false;
          }
        }
      }
      if (!next.isFinished && !next.isDnf && (_showPodiumModal || _podiumTriggerScheduled)) {
        if (mounted) {
          setState(() {
            _showPodiumModal = false;
            _podiumTriggerScheduled = false;
          });
        } else {
          _showPodiumModal = false;
          _podiumTriggerScheduled = false;
        }
      }
      if (prev?.phase == RacePhase.countdown15s && next.phase == RacePhase.racing) {
        _goFlashTimer?.cancel();
        if (mounted) {
          setState(() => _showGoFlash = true);
          _goFlashTimer = Timer(const Duration(milliseconds: 1000), () {
            if (mounted) setState(() => _showGoFlash = false);
          });
        }
      } else if (next.phase != RacePhase.racing && _showGoFlash) {
        _goFlashTimer?.cancel();
        if (mounted) setState(() => _showGoFlash = false);
      }
      final shouldAutoHide = ref.read(bleFtmsServiceProvider).isVirtualRower &&
          (next.phase == RacePhase.racing ||
              (next.phase == RacePhase.solo &&
                  next.offlineStatus == OfflineSessionStatus.running));
      ref
          .read(virtualControlsVisibilityProvider.notifier)
          .syncAutoHideState(shouldAutoHide);
    });

    ref.listen<AsyncValue<UserProfile?>>(authControllerProvider, (prev, next) {
      if (next.isLoading) return;
      final isMember =
          ref.read(authControllerProvider.notifier).isAuthenticatedMember;
      final user = next.valueOrNull;
      final cur = _effectiveStartupContext;
      if (cur == null) return;

      if (!isMember || user == null) {
        if (cur.scenario != HotStartScenario.guest ||
            cur.user != null ||
            cur.isAuthenticatedMember) {
          setState(() {
            _effectiveStartupContext = StartupContext(
              scenario: HotStartScenario.guest,
              user: null,
              isAuthenticatedMember: false,
              nextPublicCountdownSec: cur.nextPublicCountdownSec,
              nextPublicStartAtServerMs: cur.nextPublicStartAtServerMs,
              nextPublicTargetDistance: cur.nextPublicTargetDistance,
              nextPublicParticipantsCount: cur.nextPublicParticipantsCount,
              guestPseudo: cur.guestPseudo,
            );
          });
          ref
              .read(secureStorageServiceProvider)
              .getOrCreateGuestPseudo()
              .then((guestPseudo) {
            if (!mounted) return;
            final stillGuest =
                !ref.read(authControllerProvider.notifier).isAuthenticatedMember;
            if (!stillGuest) return;
            final latest = _effectiveStartupContext;
            if (latest != null && latest.scenario == HotStartScenario.guest) {
              setState(() {
                _effectiveStartupContext = StartupContext(
                  scenario: HotStartScenario.guest,
                  user: null,
                  isAuthenticatedMember: false,
                  nextPublicCountdownSec: latest.nextPublicCountdownSec,
                  nextPublicStartAtServerMs: latest.nextPublicStartAtServerMs,
                  nextPublicTargetDistance: latest.nextPublicTargetDistance,
                  nextPublicParticipantsCount:
                      latest.nextPublicParticipantsCount,
                  guestPseudo: guestPseudo,
                );
              });
            }
          });
        }
      } else if (cur.scenario == HotStartScenario.guest ||
          cur.user?.id != user.id) {
        setState(() {
          _effectiveStartupContext = StartupContext(
            scenario: HotStartScenario.knownNoPrivateRoom,
            user: user,
            isAuthenticatedMember: true,
            nextPublicCountdownSec: cur.nextPublicCountdownSec,
            nextPublicStartAtServerMs: cur.nextPublicStartAtServerMs,
            nextPublicTargetDistance: cur.nextPublicTargetDistance,
            nextPublicParticipantsCount: cur.nextPublicParticipantsCount,
          );
        });
      }
    });

    final sessionState = ref.watch(raceControllerProvider);
    final authState = ref.watch(authControllerProvider);
    final regattaPrefs = ref.watch(regattaPreferencesProvider);
    final bleStatus = ref.watch(bleConnectionStatusProvider).valueOrNull ?? BleConnectionStatus.disconnected;
    ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);

    final myUserId = sessionState.isSpectatorOnly
        ? ''
        : (sessionState.myUserId.isNotEmpty
            ? sessionState.myUserId
            : (authState.value?.id ?? 'usr_me'));
    if (sessionState.raceId != _lastCameraRaceId) {
      final nextRaceId = sessionState.raceId;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _lastCameraRaceId == nextRaceId) return;
        setState(() {
          _lastCameraRaceId = nextRaceId;
          _followedUserId = null;
          _hasManualCameraSelection = false;
        });
      });
    } else if (_hasManualCameraSelection &&
        _followedUserId != null &&
        _followedUserId!.isNotEmpty &&
        sessionState.racers.isNotEmpty &&
        !sessionState.racers.any((r) => isSameRaceUserId(r.userId, _followedUserId))) {
      final staleFollowed = _followedUserId;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _followedUserId != staleFollowed) return;
        setState(() {
          _followedUserId = null;
          _hasManualCameraSelection = false;
        });
      });
    }
    final myKayak = authState.value?.kayakCustomization ?? const KayakCustomization();
    final canAccess3D = authState.valueOrNull?.canAccess3DView ?? true;
    final wantsLandscape3D = canAccess3D &&
        !_isOffline &&
        regattaPrefs.enable3DView &&
        !_webGl3DUnsupported;
    final is3DActive = wantsLandscape3D && !_isCockpitView;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncOrientationFor3D(wantsLandscape3D);
    });

    final isCurrentRoute = ModalRoute.of(context)?.isCurrent ?? true;
    final hasLocalDismiss = sessionState.raceId.isNotEmpty &&
        _dismissedLeaderboardRaceIds.contains(sessionState.raceId);
    if (shouldAutoTriggerPodiumModal(
      sessionState: sessionState,
      isOffline: _isOffline,
      isCurrentRoute: isCurrentRoute,
      showPodiumModal: _showPodiumModal,
      podiumTriggerScheduled: _podiumTriggerScheduled,
      wasHydratedAsEnded: sessionState.wasHydratedAsEnded,
      hasDismissedLeaderboard: hasLocalDismiss,
    )) {
      _podiumTriggerScheduled = true;
      final targetRaceId = sessionState.raceId;
      final targetUserId = sessionState.myUserId;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        final endStateStore = RaceEndStateStore(ref.read(secureStorageServiceProvider));
        final persistedDismissed = await endStateStore.hasLeaderboardDismissed(
          targetRaceId,
          targetUserId,
        );
        if (!mounted) return;
        if (persistedDismissed) {
          _dismissedLeaderboardRaceIds.add(targetRaceId);
          _podiumTriggerScheduled = false;
          return;
        }
        final stillCurrent = ModalRoute.of(context)?.isCurrent ?? true;
        final latest = ref.read(raceControllerProvider);
        if (!stillCurrent ||
            latest.isDnf ||
            !latest.isFinished ||
            latest.wasHydratedAsEnded) {
          _podiumTriggerScheduled = false;
          return;
        }
        ref.read(raceControllerProvider.notifier).fetchFullLeaderboard();
        setState(() => _showPodiumModal = true);
      });
    }

    if (_isOffline) {
      return PopScope(
        canPop: true,
        onPopInvokedWithResult: (didPop, _) async {
          if (didPop) {
            await _saveCurrentOfflineActivityAndCharts();
            ref.read(raceControllerProvider.notifier).reset();
          }
        },
        child: Scaffold(
          backgroundColor: const Color(0xFF0F141E),
          body: FullscreenCockpitView(
            metrics: sessionState.myMetrics,
            raceState: sessionState,
            onToggleRegatta: () {},
            onStartOffline: () {
              ref.read(raceControllerProvider.notifier).startOfflineCountdown();
            },
            onPauseOffline: () {
              ref.read(raceControllerProvider.notifier).pauseOfflineSession();
            },
            onResumeOffline: () {
              ref.read(raceControllerProvider.notifier).resumeOfflineSession();
            },
            onOpenHistory: () {
              showOfflineHistorySheet(context);
            },
            onStopOffline: _confirmAndStopOfflineSession,
          ),
        ),
      );
    }

    final showHotStartOverlay = !_showPodiumModal &&
        _activeConversionType == null &&
        !_isConnectingPrivate &&
        (sessionState.phase == RacePhase.idle || sessionState.raceId.isEmpty) &&
        _effectiveStartupContext != null;
    final cutoutPadding = SystemUiHelper.cutoutOnlyPaddingOf(context);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        final currentState = ref.read(raceControllerProvider);
        if (!Navigator.of(context).canPop() &&
            currentState.phase == RacePhase.idle) {
          final shouldExit = await showExitAppConfirmationDialog(
            context,
            ref.read(i18nProvider.notifier),
          );
          if (shouldExit && context.mounted) {
            SystemNavigator.pop();
          }
          return;
        }
        final allow = await _onWillPop();
        if (allow && context.mounted) {
          _resetToLobbyOrPop(returnToHome: true);
        }
      },
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) {
          final ble = ref.read(bleFtmsServiceProvider);
          if (!ble.isVirtualRower) return;
          final current = ref.read(raceControllerProvider);
          final shouldAutoHide = current.phase == RacePhase.racing ||
              (current.phase == RacePhase.solo &&
                  current.offlineStatus == OfflineSessionStatus.running);
          ref
              .read(virtualControlsVisibilityProvider.notifier)
              .onUserInteraction(shouldAutoHide: shouldAutoHide);
        },
        child: Scaffold(
        key: _scaffoldKey,
        resizeToAvoidBottomInset: false,
        backgroundColor: const Color(0xFF0F141E),
        drawer: RowerNavigationDrawer(
          onStartOfflineSolo: () {
            ref.read(raceControllerProvider.notifier).startSoloSession(targetDistance: 0);
            setState(() => _isCockpitView = true);
          },
        ),
        body: Stack(
          fit: StackFit.expand,
          children: [
            if (is3DActive)
              Positioned.fill(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    RegattaWater3DView(
                      racers: sessionState.racers.isNotEmpty
                          ? sessionState.racers
                          : (sessionState.phase == RacePhase.idle
                              ? [
                                  LiveRacerMetric(
                                    lane: 4,
                                    userId: myUserId,
                                    name: authState.value?.displayPseudo ??
                                        _effectiveStartupContext?.guestPseudo ??
                                        i18n.t('race_guest_fallback'),
                                    dist: 0,
                                    exactDist: 0,
                                    split: 0,
                                    watts: 0,
                                    spm: 0,
                                    status: 'waiting',
                                    kayak: myKayak.toMap(),
                                  ),
                                ]
                              : sessionState.racers),
                      targetDistance: sessionState.targetDistance,
                      myUserId: myUserId,
                      myAssignedLane: sessionState.myAssignedLane,
                      followedUserId: _followedUserId,
                      hasManualCameraSelection: _hasManualCameraSelection,
                      isRaceActive: sessionState.isRacing,
                      myKayakCustomization: myKayak,
                      regattaPreferences: regattaPrefs,
                      scenery: sessionState.isPrivateSalon
                          ? sessionState.scenery
                          : Regatta3DScenery.nature,
                      myStrokeCount: (sessionState.activeTelemetrySource == 'garmin' ||
                              sessionState.activeTelemetrySource == 'garmin_wrist')
                          ? 0
                          : sessionState.myMetrics.strokeCount,
                      myInstantForce: sessionState.myMetrics.instantForce,
                      finishLabel: i18n.t('race_3d_finish_banner'),
                      dnfLabel: i18n.t('water_dnf'),
                      allowFinishCelebration:
                          !sessionState.isDnf && !sessionState.wasHydratedAsEnded,
                      waterBrandingEnabled: _waterBrandingEnabled,
                      zoomLevel: regattaPrefs.zoomLevel,
                      onZoomChanged: (z) {
                        ref.read(regattaPreferencesProvider.notifier).setZoomLevel(z);
                      },
                      onWebGlUnsupported: () {
                        if (!mounted) return;
                        setState(() => _webGl3DUnsupported = true);
                        ref.read(regattaPreferencesProvider.notifier).setEnable3DView(false);
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              i18n.t('race_screen_webgl_fallback'),
                            ),
                          ),
                        );
                      },
                    ),
                    if (!showHotStartOverlay)
                      Regatta3DHudOverlay(
                      sessionState: sessionState,
                      metrics: sessionState.myMetrics,
                      prefs: regattaPrefs,
                      myUserId: myUserId,
                      isLeaderboardOpen: regattaPrefs.showFloatingLeaderboard,
                      onOpenDrawer: () => _scaffoldKey.currentState?.openDrawer(),
                      onExit3D: () => ref.read(regattaPreferencesProvider.notifier).setEnable3DView(false),
                      onToggleCockpit: () => setState(() => _isCockpitView = true),
                      onCycleCamera: () => ref.read(regattaPreferencesProvider.notifier).cycleCameraMode3D(),
                      onZoomChanged: (z) {
                        ref.read(regattaPreferencesProvider.notifier).setZoomLevel(z);
                      },
                      onToggleLeaderboard: () => ref
                          .read(regattaPreferencesProvider.notifier)
                          .toggleShowFloatingLeaderboard(),
                      onSelectFollow: () => _openCameraSelector(sessionState, myUserId, i18n),
                      onOpenSettings: _openSettingsSheet,
                      onTogglePowerChart: () => ref
                          .read(regattaPreferencesProvider.notifier)
                          .setShowPowerChart3D(false),
                      onToggleChartMetric: (metric) => ref
                          .read(regattaPreferencesProvider.notifier)
                          .toggleChart3DMetric(metric),
                      onCyclePowerChartScale: () => ref
                          .read(regattaPreferencesProvider.notifier)
                          .cyclePowerChartStrokes3D(),
                      onCyclePowerChartType: () => ref
                          .read(regattaPreferencesProvider.notifier)
                          .cyclePowerChartType3D(),
                      onLeaveRace: () async {
                        final allow = await _onWillPop();
                        if (allow && mounted) {
                          _resetToLobbyOrPop(returnToHome: true);
                        }
                      },
                    ),
                    if (!showHotStartOverlay && regattaPrefs.showNetworkIndicator)
                      Positioned(
                        top: cutoutPadding.top + 50,
                        left: cutoutPadding.left + 12,
                        child: const NetworkQualityBadge(),
                      ),
                    if (!showHotStartOverlay)
                      const NetworkQualityAlertBanner(),
                    if (!showHotStartOverlay && regattaPrefs.showRadar3D)
                      Positioned(
                        top: cutoutPadding.top + 50,
                        right: cutoutPadding.right + 12,
                        child: RaceRadarWidget(
                          racers: sessionState.racers,
                          myUserId: myUserId,
                          followedUserId: _followedUserId,
                          rangeMeters: regattaPrefs.radarRangeMeters,
                          targetDistanceM: sessionState.targetDistance.toDouble(),
                          onCycleRange: () {
                            ref
                                .read(regattaPreferencesProvider.notifier)
                                .cycleRadarRange3D();
                          },
                        ),
                      ),
                    if ((sessionState.phase == RacePhase.lobbyWaiting &&
                            sessionState.isFirstStrokeMode &&
                            !sessionState.isSpectatorOnly) ||
                        (sessionState.isPrivateSalon &&
                            !sessionState.isRacing &&
                            !sessionState.isFinished &&
                            (sessionState.isFirstStrokeMode ||
                                ref.watch(garminPairingProvider).isPaired) &&
                            (sessionState.privateRoomPin.isNotEmpty ||
                                sessionState.privateRoomCode.isNotEmpty)))
                      Positioned(
                        top: cutoutPadding.top + 56,
                        left: 16,
                        right: 16,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (sessionState.isPrivateSalon &&
                                !sessionState.isRacing &&
                                !sessionState.isFinished &&
                                (sessionState.isFirstStrokeMode ||
                                    ref.watch(garminPairingProvider).isPaired) &&
                                (sessionState.privateRoomPin.isNotEmpty ||
                                    sessionState.privateRoomCode.isNotEmpty))
                              _buildGarminPrivatePinPill(sessionState, i18n),
                            if (sessionState.isPrivateSalon &&
                                !sessionState.isRacing &&
                                !sessionState.isFinished &&
                                (sessionState.isFirstStrokeMode ||
                                    ref.watch(garminPairingProvider).isPaired) &&
                                (sessionState.privateRoomPin.isNotEmpty ||
                                    sessionState.privateRoomCode.isNotEmpty) &&
                                sessionState.phase == RacePhase.lobbyWaiting &&
                                sessionState.isFirstStrokeMode &&
                                !sessionState.isSpectatorOnly)
                              const SizedBox(height: 8),
                            if (sessionState.phase == RacePhase.lobbyWaiting &&
                                sessionState.isFirstStrokeMode &&
                                !sessionState.isSpectatorOnly)
                              _buildFirstStrokeWaitingPill(i18n),
                          ],
                        ),
                      ),
                    if (!showHotStartOverlay && sessionState.isSpectatorOnly)
                      Positioned(
                        top: cutoutPadding.top + 54,
                        left: 16,
                        right: 16,
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 460),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: _buildSpectatorBanner(sessionState),
                            ),
                          ),
                        ),
                      ),
                    if (!showHotStartOverlay && regattaPrefs.showFloatingLeaderboard)
                      RegattaFloatingLeaderboard(
                        racers: sessionState.racers,
                        myUserId: myUserId,
                        followedUserId: _followedUserId ?? myUserId,
                        showPlayerMeta: regattaPrefs.showLeaderboardPlayerMeta3D,
                        onSelectRacer: (uid) => _setFollowedCamera(uid, myUserId),
                        onClose: () => ref
                            .read(regattaPreferencesProvider.notifier)
                            .setShowFloatingLeaderboard(false),
                      ),
                    // Dernier de la pile : l'annonce reste au premier plan, sans bloquer les taps.
                    // La clé conserve l'état du speaker quand le classement s'ouvre ou se ferme.
                    if (!showHotStartOverlay && regattaPrefs.enableSpeaker3D)
                      RaceSpeakerOverlay(
                        key: const ValueKey('race_speaker_overlay'),
                        sessionState: sessionState,
                        myUserId: myUserId,
                        enabled: regattaPrefs.enableSpeaker3D,
                      ),
                  ],
                ),
              )
            else
              Column(
                children: [
                  // 1. Bandeau supérieur fusionné & ultra-compact (Statut + Actions rapides)
                  if (!showHotStartOverlay)
                    _buildCompactHeader(
                    sessionState,
                    myUserId,
                    regattaPrefs,
                    bleStatus,
                    i18n,
                  ),

                  // 2. Bannière Salon Privé (PIN copiable + compte à rebours, masquée dès le départ)
                  if (sessionState.isPrivateSalon &&
                      !sessionState.isRacing &&
                      !sessionState.isFinished)
                    _buildPrivateRoomBanner(sessionState, i18n),

                  // 4. Bannière Spectateur pré-inscrit (course publique déjà en cours)
                  if (!_isCockpitView && sessionState.isSpectatorOnly)
                    _buildSpectatorBanner(sessionState),

                  // 4b. Badge discret mode visualisation multi-terminaux / priorité Garmin
                  if (sessionState.isReadOnlyViewer)
                    Container(
                      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0E7490).withValues(alpha: 0.28),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: Colors.cyanAccent.withValues(alpha: 0.45)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.visibility_rounded, size: 14, color: Colors.cyanAccent),
                          const SizedBox(width: 6),
                          Text(
                            sessionState.activeTelemetrySource == 'garmin'
                                ? i18n.t('race_readonly_garmin')
                                : i18n.t('race_readonly_other'),
                            style: const TextStyle(
                              color: Colors.cyanAccent,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),

                  // 5. Zone centrale : Plan d'eau 2D ou Cockpit
                  Expanded(
                    child: _isCockpitView
                        ? FullscreenCockpitView(
                            metrics: sessionState.myMetrics,
                            raceState: sessionState,
                            onToggleRegatta: () {
                              setState(() => _isCockpitView = false);
                            },
                            onStartOffline: sessionState.phase == RacePhase.solo
                                ? () {
                                    ref
                                        .read(raceControllerProvider.notifier)
                                        .startOfflineCountdown();
                                  }
                                : null,
                            onPauseOffline: sessionState.phase == RacePhase.solo
                                ? () {
                                    ref
                                        .read(raceControllerProvider.notifier)
                                        .pauseOfflineSession();
                                  }
                                : null,
                            onResumeOffline: sessionState.phase == RacePhase.solo
                                ? () {
                                    ref
                                        .read(raceControllerProvider.notifier)
                                        .resumeOfflineSession();
                                  }
                                : null,
                            onOpenHistory: sessionState.phase == RacePhase.solo
                                ? () {
                                    showOfflineHistorySheet(context);
                                  }
                                : null,
                            onStopOffline: sessionState.phase == RacePhase.solo
                                ? _confirmAndStopOfflineSession
                                : null,
                          )
                        : Stack(
                            children: [
                              Container(
                                color: const Color(0xFF0B1422),
                                child: RegattaWaterView(
                                  racers: sessionState.racers,
                                  targetDistance: sessionState.targetDistance,
                                  myUserId: myUserId,
                                  myAssignedLane: sessionState.myAssignedLane,
                                  isRaceActive: sessionState.isRacing,
                                  overtakeThresholdM: sessionState.overtakeThresholdM,
                                  zoomLevel: regattaPrefs.zoomLevel,
                                  myKayakCustomization: myKayak,
                                  regattaPreferences: regattaPrefs,
                                  followedUserId: _followedUserId,
                                  hasManualCameraSelection: _hasManualCameraSelection,
                                  languageCode: ref.watch(i18nProvider),
                                  onFollowedUserChanged: (uid) {
                                    _setFollowedCamera(uid, myUserId);
                                  },
                                  onZoomChanged: (z) {
                                    ref.read(regattaPreferencesProvider.notifier).setZoomLevel(z);
                                  },
                                ),
                              ),
                              if (regattaPrefs.showNetworkIndicator)
                                const Positioned(
                                  top: 8,
                                  left: 10,
                                  child: NetworkQualityBadge(),
                                ),
                              const NetworkQualityAlertBanner(),
                              // Chasse aux balises : salon Solo uniquement, pour ne pas
                              // détourner une course contre d'autres joueurs.
                              if (sessionState.isPrivateSalon &&
                                  sessionState.gameMode == 'solo' &&
                                  !sessionState.isSpectatorOnly &&
                                  (sessionState.phase == RacePhase.lobbyWaiting ||
                                      sessionState.phase == RacePhase.racing))
                                Positioned(
                                  right: 10,
                                  bottom: 10,
                                  child: FloatingActionButton.extended(
                                    heroTag: 'buoy_hunt',
                                    backgroundColor: Colors.orange,
                                    icon: const Icon(Icons.sailing),
                                    label: Text(i18n.t('buoy_title')),
                                    onPressed: () => Navigator.of(context).push(
                                      MaterialPageRoute(
                                        builder: (_) => const BuoyHuntScreen(),
                                      ),
                                    ),
                                  ),
                                ),
                              if (sessionState.phase == RacePhase.lobbyWaiting &&
                                  sessionState.isFirstStrokeMode &&
                                  !sessionState.isSpectatorOnly)
                                _buildFirstStrokeWaitingBanner(i18n),
                              if (!showHotStartOverlay && regattaPrefs.showFloatingLeaderboard)
                                RegattaFloatingLeaderboard(
                                  racers: sessionState.racers,
                                  myUserId: myUserId,
                                  followedUserId: _followedUserId ?? myUserId,
                                  onSelectRacer: (uid) {
                                    _setFollowedCamera(uid, myUserId);
                                  },
                                  onClose: () {
                                    ref
                                        .read(regattaPreferencesProvider.notifier)
                                        .setShowFloatingLeaderboard(false);
                                  },
                                ),
                            ],
                          ),
                  ),

                  // 6. Bandeau HUD paramétrable sous le plan d'eau
                  TelemetryHudBar(
                    metrics: sessionState.myMetrics,
                    raceState: sessionState,
                    onToggleCockpit: () {
                      setState(() => _isCockpitView = !_isCockpitView);
                    },
                    onOpenSettings: _openSettingsSheet,
                  ),

                  // 7. Panneau tactile du Rameur Virtuel (Mode Test) si actif
                  const VirtualRowerControlBar(),
                ],
              ),

            // Encart central d'attente en salon privé (masqué dès le début du décompte 15s
            // pour laisser les kayaks et le décompte centré 15->4 pleinement visibles)
            if (!_showPodiumModal &&
                !sessionState.isFalseStartWarningActive &&
                !sessionState.isFalseStartPenaltyLocked &&
                sessionState.isPrivateSalon &&
                !sessionState.isSpectatorOnly &&
                !sessionState.isFirstStrokeMode &&
                sessionState.phase == RacePhase.lobbyWaiting &&
                !_waitingOverlayDismissed)
              PrivateRoomWaitingOverlay(
                sessionState: sessionState,
                onStartRace: _handleStartPrivateRace,
                onGoToWaterLine: () {
                  setState(() => _waitingOverlayDismissed = true);
                },
                onConnectHardware: () {
                  BleScannerSheet.show(
                    context,
                    requireValidationToEnter: false,
                  );
                },
                onForcePushPin: () => ref
                    .read(raceControllerProvider.notifier)
                    .forcePushPinToWatch(),
              ),

            // Phase 1 — Décompte centré discret (15s -> 4s) sur tous les salons à décompte
            // (duel 1v1, multijoueur, course publique, salon permanent administrateur)
            if (shouldShowCenteredPreStartCountdown(
              sessionState,
              showPodiumModal: _showPodiumModal,
            ))
              PreStartCountdownOverlay(
                seconds: sessionState.countdownSeconds,
                title: i18n.t('race_screen_starting_soon'),
                subtitle: i18n.t('race_screen_get_ready'),
              ),

            // Phase 2 — Décompte géant 3 - 2 - 1 - GO ! au centre de l'écran (strictement conservé)
            if (shouldShowThreeSecFinalCountdown(
              sessionState,
              showPodiumModal: _showPodiumModal,
              showGoFlash: _showGoFlash,
            ))
              _buildThreeSecCountdownOverlay(sessionState, i18n),

            if (sessionState.coachState != null &&
                (sessionState.isRacing || sessionState.phase == RacePhase.countdown15s))
              Positioned(
                top: (cutoutPadding.top + 60 + _coachHudOffset.dy)
                    .clamp(cutoutPadding.top + 8, MediaQuery.of(context).size.height - 140),
                left: 0,
                right: 0,
                child: Center(
                  child: Transform.translate(
                    offset: Offset(_coachHudOffset.dx, 0),
                    child: GestureDetector(
                      onPanUpdate: (details) {
                        final maxW = MediaQuery.of(context).size.width * 0.4;
                        final maxH = MediaQuery.of(context).size.height - 180;
                        setState(() {
                          _coachHudOffset = Offset(
                            (_coachHudOffset.dx + details.delta.dx).clamp(-maxW, maxW),
                            (_coachHudOffset.dy + details.delta.dy).clamp(-50.0, maxH),
                          );
                        });
                      },
                      child: CoachWaterHud(
                        coachState: sessionState.coachState!,
                        myMetrics: sessionState.myMetrics,
                      ),
                    ),
                  ),
                ),
              ),

            // Alerte Anti-triche (Faux départ)
            FalseStartOverlay(
              isCountingDownWarning: sessionState.isFalseStartWarningActive,
              isStartBlockedWarning: sessionState.isFalseStartPenaltyLocked,
              countdownSeconds: sessionState.countdownSeconds,
            ),

            // Bandeau compact de diagnostic BLE FTMS (si activé depuis la modale BLE)
            Positioned(
              left: cutoutPadding.left + 12,
              bottom: cutoutPadding.bottom + 12,
              child: const BleDiagnosticRaceOverlay(),
            ),

            // Hot Start Overlay (Cas 1 Invité / Cas 3 Connu sans salon privé)
            if (showHotStartOverlay)
              HotStartContextOverlay(
                startupContext: _effectiveStartupContext!,
                isJoiningPublic: _isJoiningPublic,
                isWatchingPublic: _isWatchingPublic,
                onJoinPublicRace: _handleHotStartJoinPublic,
                onWatchPublicRace: _handleHotStartWatchPublic,
                onOpenPrivateRooms: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const PrivateRoomManagerScreen(initialTabIndex: 0),
                    ),
                  );
                },
                onOpenMyRooms: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const PrivateRoomManagerScreen(initialTabIndex: 2),
                    ),
                  );
                },
                onJoinRoomByPin: (result) {
                  ref
                      .read(raceControllerProvider.notifier)
                      .setupFromPrivateRoom(result.payload);
                  final target = result.targetDistance > 0
                      ? result.targetDistance.toDouble()
                      : 2000.0;
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => RaceScreen(
                        mode: RaceEntryMode.privateRoom,
                        roomId: result.roomId.isNotEmpty ? result.roomId : 'salon',
                        targetDistance: target,
                      ),
                    ),
                  );
                },
                onFavoriteRoomCreated: _handleHotStartFavoriteRoomCreated,
                onFavoriteDuelCreated: _handleHotStartFavoriteDuelCreated,
                onOpenLogin: _handleHotStartLogin,
                onOpenAccount: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const AccountScreen()),
                  );
                },
                onOpenLeaderboard: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const LeaderboardScreen()),
                  );
                },
                onOpenHistory: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const StatisticsScreen()),
                  );
                },
              ),

            // Indicateur discret de connexion auto au salon privé (Cas 2)
            if (_isConnectingPrivate && sessionState.phase == RacePhase.idle)
              Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0A1120).withOpacity(0.88),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: AppColors.cyan.withOpacity(0.5)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: AppColors.cyan,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Text(
                        i18n.t('hotstart_connecting_private_room'),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ),

            // Modal Podium & Classement complet (uniquement sur arrivée valide, jamais sur DNF)
            if (_showPodiumModal && sessionState.isFinished && !sessionState.isDnf)
              Container(
                color: Colors.black54,
                child: PodiumFinishModal(
                  sessionState: sessionState,
                  onQuit: () => _handlePodiumQuit(sessionState),
                  onShowCharts: _raceCharts == null
                      ? null
                      : () => Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) =>
                                  RaceChartsScreen(race: _raceCharts!),
                            ),
                          ),
                ),
              ),

            // Tunnel de conversion post-course (Invité -> Inscription, Freemium -> Abonnement)
            if (_activeConversionType != null)
              PostRaceConversionModal(
                type: _activeConversionType!,
                sessionState: sessionState,
                onDismiss: () => _resetToLobbyOrPop(returnToHome: true),
                onConverted: () {
                  final user = ref.read(authControllerProvider).valueOrNull;
                  if (mounted && user != null) {
                    setState(() {
                      _effectiveStartupContext = StartupContext(
                        scenario: HotStartScenario.knownNoPrivateRoom,
                        user: user,
                        isAuthenticatedMember: true,
                        nextPublicCountdownSec: _effectiveStartupContext?.nextPublicCountdownSec,
                        nextPublicStartAtServerMs: _effectiveStartupContext?.nextPublicStartAtServerMs,
                        nextPublicTargetDistance: _effectiveStartupContext?.nextPublicTargetDistance ?? 2000,
                        nextPublicParticipantsCount: _effectiveStartupContext?.nextPublicParticipantsCount ?? 0,
                      );
                    });
                  }
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCompactHeader(
    RaceSessionState state,
    String myUserId,
    RegattaPreferences prefs,
    BleConnectionStatus bleStatus,
    I18nNotifier i18n,
  ) {
    String statusLabel = i18n.t('race_screen_status_waiting');
    Color statusColor = Colors.orangeAccent;

    switch (state.phase) {
      case RacePhase.idle:
      case RacePhase.lobbyWaiting:
        if (state.isSpectatorOnly) {
          statusLabel = i18n.t('race_screen_status_prereg');
          statusColor = Colors.amberAccent;
        } else {
          statusLabel = state.isBleRowerReady
              ? i18n.t('race_screen_status_ready')
              : i18n.t('race_screen_status_waiting');
          statusColor = state.isBleRowerReady ? Colors.greenAccent : Colors.orangeAccent;
        }
        break;
      case RacePhase.countdown15s:
        statusLabel = i18n.t('race_screen_status_start_countdown', {'time': _formatMinSec(state.countdownSeconds)});
        statusColor = Colors.redAccent;
        break;
      case RacePhase.racing:
      case RacePhase.solo:
        statusLabel = state.isSpectatorOnly
            ? i18n.t('race_screen_status_spectating')
            : i18n.t('race_screen_status_racing');
        statusColor = Colors.cyanAccent;
        break;
      case RacePhase.finished:
        statusLabel = state.isRaceStoppedByOrganizer
            ? i18n.t('race_screen_status_stopped')
            : i18n.t('race_screen_status_finished');
        statusColor = Colors.amberAccent;
        break;
      case RacePhase.abandoned:
        statusLabel = i18n.t('race_screen_status_dnf');
        statusColor = Colors.redAccent;
        break;
    }

    final goalDist = state.targetDistance > 0 ? state.targetDistance : widget.targetDistance.toInt();
    final roomLabel = widget.roomId.isNotEmpty
        ? '#${widget.roomId}'
        : (state.raceId.isNotEmpty ? '#${state.raceId}' : i18n.t('race_fallback_title'));

    final show2DCountdown = !state.isFirstStrokeMode &&
        state.phase == RacePhase.countdown15s &&
        state.countdownSeconds > 0 &&
        state.countdownSeconds <= 15;
    final timerText = state.isRacing
        ? _formatMinSec(state.gameRemainingSeconds)
        : (show2DCountdown ? _formatMinSec(state.countdownSeconds) : '');

    LiveRacerMetric? followedRacer;
    if (_followedUserId != null && _followedUserId!.isNotEmpty) {
      for (final r in state.racers) {
        if (isSameRaceUserId(r.userId, _followedUserId)) {
          followedRacer = r;
          break;
        }
      }
    }

    final cutoutPadding = SystemUiHelper.cutoutOnlyPaddingOf(context, bottom: false);
    return Container(
      color: const Color(0xFF101726),
      padding: EdgeInsets.fromLTRB(
        cutoutPadding.left + 4,
        cutoutPadding.top + 3,
        cutoutPadding.right + 4,
        3,
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Row(
            children: [
              IconButton(
                icon: const Icon(Icons.menu_rounded, color: Colors.white70, size: 22),
                tooltip: i18n.t('menu_open_tooltip'),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                onPressed: () => _scaffoldKey.currentState?.openDrawer(),
              ),
              if (state.phase != RacePhase.idle)
                IconButton(
                  icon: const Icon(Icons.close, color: Colors.white70, size: 19),
                  tooltip: i18n.t('race_screen_leave_race'),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                  visualDensity: VisualDensity.compact,
                  onPressed: () async {
                    final allow = await _onWillPop();
                    if (allow && mounted) {
                      _resetToLobbyOrPop(returnToHome: true);
                    }
                  },
                ),
              const SizedBox(width: 2),
              if ((ref.watch(authControllerProvider).valueOrNull?.canAccess3DView ?? true) &&
                  !_isCockpitView &&
                  !_webGl3DUnsupported) ...[
                _QuickActionChip(
                  icon: '🎮',
                  label: '3D',
                  active: prefs.enable3DView,
                  onTap: () => ref
                      .read(regattaPreferencesProvider.notifier)
                      .setEnable3DView(!prefs.enable3DView),
                ),
                const SizedBox(width: 6),
              ],
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      Text(
                        '$roomLabel · ${goalDist}m · L${state.myAssignedLane}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w800,
                          fontSize: 11.5,
                          letterSpacing: 0.3,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                        decoration: BoxDecoration(
                          color: statusColor.withOpacity(0.18),
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(color: statusColor, width: 0.8),
                        ),
                        child: Text(
                          statusLabel,
                          style: TextStyle(
                            color: statusColor,
                            fontWeight: FontWeight.w800,
                            fontSize: 9.5,
                          ),
                        ),
                      ),
                      if (timerText.isNotEmpty) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: const Color(0xFF14213B),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: state.isRacing ? AppColors.cyan.withOpacity(0.5) : Colors.white24,
                            ),
                          ),
                          child: Text(
                            '⏱ $timerText',
                            style: TextStyle(
                              color: state.isRacing ? AppColors.cyan : Colors.white70,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              fontFamily: 'monospace',
                            ),
                          ),
                        ),
                      ],
                      if (!_isCockpitView) ...[
                        const SizedBox(width: 8),
                        _QuickActionChip(
                          icon: '🏆',
                          label: i18n.t('race_screen_chip_rank', {'count': state.racers.length}),
                          active: prefs.showFloatingLeaderboard,
                          onTap: () => ref
                              .read(regattaPreferencesProvider.notifier)
                              .toggleShowFloatingLeaderboard(),
                        ),
                        const SizedBox(width: 5),
                        _QuickActionChip(
                          icon: '🎥',
                          label: followedRacer != null
                              ? followedRacer.name
                              : i18n.t('race_screen_chip_my_kayak'),
                          active: followedRacer != null && !isSameRaceUserId(followedRacer.userId, myUserId),
                          onTap: () => _openCameraSelector(state, myUserId, i18n),
                        ),
                        const SizedBox(width: 5),
                        _QuickActionChip(
                          icon: '⚙️',
                          label: i18n.t('race_screen_chip_data', {'count': prefs.selectedMetrics.length}),
                          active: false,
                          onTap: _openSettingsSheet,
                        ),
                        if (state.isPrivateSalon && state.isOrganizer) ...[
                          if (state.isRacing) ...[
                            const SizedBox(width: 5),
                            _QuickActionChip(
                              icon: '🛑',
                              label: i18n.t('race_screen_chip_stop'),
                              active: true,
                              accentColor: AppColors.red,
                              onTap: () => ref.read(raceControllerProvider.notifier).stopActiveRace(),
                            ),
                          ] else if (state.phase == RacePhase.lobbyWaiting && !state.isFirstStrokeMode) ...[
                            const SizedBox(width: 5),
                            Builder(
                              builder: (_) {
                                final engaged = state.racers
                                    .where((r) => r.status != 'abandoned')
                                    .length;
                                final canLaunch = engaged >= 2 && !state.isStartingPrivateRace;
                                return _QuickActionChip(
                                  icon: canLaunch ? '🚀' : '⏳',
                                  label: canLaunch
                                      ? i18n.t('race_screen_chip_start')
                                      : 'En attente ($engaged/2)',
                                  active: canLaunch,
                                  accentColor: canLaunch ? AppColors.green : Colors.white38,
                                  onTap: canLaunch ? _handleStartPrivateRace : () {},
                                );
                              },
                            ),
                          ],
                        ],
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 4),
              BleStatusButton(
                variant: BleStatusButtonVariant.compactBar,
                isInActiveSession: state.phase != RacePhase.idle,
              ),
              const SizedBox(width: 2),
              if (state.phase == RacePhase.solo)
                IconButton(
                  icon: const Icon(
                    Icons.stop_rounded,
                    color: AppColors.red,
                    size: 22,
                  ),
                  tooltip: i18n.t('race_cockpit_stop'),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                  visualDensity: VisualDensity.compact,
                  onPressed: _confirmAndStopOfflineSession,
                )
              else
                IconButton(
                  icon: Icon(
                    _isCockpitView ? Icons.water_outlined : Icons.speed,
                    color: Colors.cyanAccent,
                    size: 20,
                  ),
                  tooltip: _isCockpitView
                      ? i18n.t('race_tooltip_view_regatta')
                      : i18n.t('race_tooltip_view_cockpit'),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                  visualDensity: VisualDensity.compact,
                  onPressed: () {
                    setState(() => _isCockpitView = !_isCockpitView);
                  },
                ),
            ],
          ),
        ),
    );
  }

  Widget _buildFirstStrokeWaitingBanner(I18nNotifier i18n) {
    return Positioned(
      top: 14,
      left: 16,
      right: 16,
      child: Center(child: _buildFirstStrokeWaitingPill(i18n)),
    );
  }

  Widget _buildFirstStrokeWaitingPill(I18nNotifier i18n) {
    return IgnorePointer(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: const Color(0xFF0F1B2E).withOpacity(0.9),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.cyan.withOpacity(0.65), width: 1.5),
          boxShadow: [
            BoxShadow(
              color: AppColors.cyan.withOpacity(0.22),
              blurRadius: 16,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const RowerRaceBrandIcon(size: 22),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                i18n.t('race_screen_first_stroke_banner'),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.3,
                ),
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildThreeSecCountdownOverlay(RaceSessionState state, I18nNotifier i18n) {
    final isGo = _showGoFlash || state.countdownSeconds <= 0;
    final displayText = isGo ? i18n.t('race_countdown_go') : '${state.countdownSeconds}';
    final mainColor = isGo ? AppColors.green : AppColors.cyan;

    return IgnorePointer(
      child: Container(
        color: Colors.black.withOpacity(0.28),
        alignment: Alignment.center,
        child: TweenAnimationBuilder<double>(
          key: ValueKey(displayText),
          tween: Tween(begin: 1.25, end: 1.0),
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutBack,
          builder: (context, scale, child) => Transform.scale(scale: scale, child: child),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!isGo)
                Text(
                  i18n.t('race_screen_starting_soon'),
                  style: const TextStyle(
                    color: AppColors.yellow,
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 3.0,
                    shadows: [Shadow(color: Colors.black87, blurRadius: 8)],
                  ),
                ),
              Text(
                displayText,
                style: TextStyle(
                  color: mainColor,
                  fontSize: isGo ? 96 : 124,
                  fontWeight: FontWeight.w900,
                  height: 1.05,
                  letterSpacing: isGo ? 4.0 : 0.0,
                  shadows: [
                    Shadow(color: mainColor.withOpacity(0.85), blurRadius: 28),
                    const Shadow(color: Colors.black, blurRadius: 12),
                  ],
                ),
              ),
              if (!isGo)
                Text(
                  i18n.t('race_screen_get_ready'),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 2.2,
                    shadows: [Shadow(color: Colors.black87, blurRadius: 8)],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _handleForcePushPinToWatch(I18nNotifier i18n) async {
    final garminState = ref.read(garminPairingProvider);
    if (garminState.isPushingPin) return;
    HapticFeedback.lightImpact();
    final res =
        await ref.read(raceControllerProvider.notifier).forcePushPinToWatch();
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      SnackBar(
        content: Text(
          res.success
              ? i18n.t('garmin_pin_resend_success')
              : i18n.t('garmin_pin_resend_error', {
                  'reason': res.message ?? res.errorCode ?? 'Erreur',
                }),
        ),
        backgroundColor:
            res.success ? const Color(0xFF0E7490) : const Color(0xFFB91C1C),
        duration: const Duration(seconds: 3),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Widget _buildGarminPrivatePinPill(RaceSessionState state, I18nNotifier i18n) {
    final pin = state.privateRoomPin.isNotEmpty ? state.privateRoomPin : state.privateRoomCode;
    if (pin.isEmpty) return const SizedBox.shrink();
    final garminState = ref.watch(garminPairingProvider);
    final isGarmin = garminState.isPaired ||
        state.activeTelemetrySource == 'garmin';
    return InkWell(
      onTap: () => _copyPin(pin),
      borderRadius: BorderRadius.circular(14),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 420),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: const Color(0xFF0A1324).withValues(alpha: 0.9),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.cyan.withValues(alpha: 0.7)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.45),
              blurRadius: 12,
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isGarmin)
              Tooltip(
                message: i18n.t('garmin_pin_resend_tooltip'),
                child: InkWell(
                  key: const Key('header_garmin_resend_pin_pill_btn'),
                  onTap: garminState.isPushingPin
                      ? null
                      : () => _handleForcePushPinToWatch(i18n),
                  borderRadius: BorderRadius.circular(8),
                  child: Padding(
                    padding: const EdgeInsets.all(2),
                    child: garminState.isPushingPin
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppColors.cyan,
                            ),
                          )
                        : const Icon(
                            Icons.watch_rounded,
                            color: AppColors.cyan,
                            size: 18,
                          ),
                  ),
                ),
              )
            else
              const Icon(
                Icons.vpn_key_rounded,
                color: AppColors.cyan,
                size: 16,
              ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                isGarmin
                    ? i18n.t('race_private_garmin_pin_hint')
                    : i18n.t('race_pin_label', {'pin': pin}),
                style: isGarmin
                    ? const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      )
                    : AppTheme.pinCodeStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.0,
                      ),
                textAlign: TextAlign.center,
                softWrap: true,
                maxLines: 2,
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: AppColors.cyan.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: AppColors.cyan.withValues(alpha: 0.6)),
              ),
              child: Text(
                _isPinCopied ? '✓' : pin,
                style: AppTheme.pinCodeStyle(
                  color: AppColors.cyan,
                  fontSize: 13,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1.8,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPrivateRoomBanner(RaceSessionState state, I18nNotifier i18n) {
    final pin = state.privateRoomPin.isNotEmpty ? state.privateRoomPin : state.privateRoomCode;
    final autoCollapsed = _isPrivateBannerCollapsed || state.countdownSeconds > 0;
    final garminState = ref.watch(garminPairingProvider);
    final isGarmin = garminState.isPaired ||
        state.activeTelemetrySource == 'garmin';
    return Container(
      color: const Color(0xFF132038),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      child: Row(
        children: [
          if (isGarmin && pin.isNotEmpty)
            Tooltip(
              message: i18n.t('garmin_pin_resend_tooltip'),
              child: InkWell(
                key: const Key('header_garmin_resend_pin_banner_btn'),
                onTap: garminState.isPushingPin
                    ? null
                    : () => _handleForcePushPinToWatch(i18n),
                borderRadius: BorderRadius.circular(6),
                child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: garminState.isPushingPin
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: AppColors.cyan,
                          ),
                        )
                      : const Icon(
                          Icons.watch_rounded,
                          color: AppColors.cyan,
                          size: 16,
                        ),
                ),
              ),
            )
          else
            Icon(
              isGarmin ? Icons.watch_rounded : Icons.lock_rounded,
              color: AppColors.cyan,
              size: 14,
            ),
          const SizedBox(width: 5),
          if (pin.isNotEmpty)
            InkWell(
              onTap: () => _copyPin(pin),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xFF1B2E4E),
                  borderRadius: BorderRadius.circular(5),
                  border: Border.all(color: AppColors.cyan.withOpacity(0.55)),
                ),
                child: Text(
                  _isPinCopied ? i18n.t('race_pin_copied') : '🔑 $pin',
                  style: AppTheme.pinCodeStyle(
                    color: AppColors.cyan,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.2,
                  ),
                ),
              ),
            ),
          const SizedBox(width: 8),
          if (!autoCollapsed)
            Expanded(
              child: Text(
                isGarmin && pin.isNotEmpty
                    ? i18n.t('race_private_garmin_pin_hint')
                    : (state.waitingStatusMessage.isNotEmpty
                        ? state.waitingStatusMessage
                        : i18n.t('race_default_waiting_msg')),
                style: const TextStyle(color: Colors.white70, fontSize: 10.5),
                overflow: TextOverflow.ellipsis,
              ),
            )
          else
            const Spacer(),
          InkWell(
            onTap: () => setState(() => _isPrivateBannerCollapsed = !_isPrivateBannerCollapsed),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              child: Text(
                autoCollapsed ? '▼' : '▲',
                style: const TextStyle(color: Colors.white54, fontSize: 11),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSpectatorBanner(RaceSessionState state) {
    final i18n = ref.read(i18nProvider.notifier);
    final isPureSpectator = state.myUserId.isEmpty;
    return Container(
      width: double.infinity,
      color: const Color(0xFF281D0A),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(
        children: [
          const Icon(Icons.visibility, color: AppColors.yellow, size: 16),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              state.waitingStatusMessage.isNotEmpty
                  ? state.waitingStatusMessage
                  : i18n.t('race_default_waiting_msg'),
              style: const TextStyle(
                color: AppColors.yellow,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (isPureSpectator) ...[
            const SizedBox(width: 8),
            SizedBox(
              height: 28,
              child: ElevatedButton(
                key: const Key('spectator_join_public_btn'),
                onPressed: _isJoiningPublic ? null : _handleHotStartJoinPublic,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.cyan,
                  foregroundColor: Colors.black,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  minimumSize: const Size(0, 28),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                child: _isJoiningPublic
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.black,
                        ),
                      )
                    : Text(
                        i18n.t('race_spectator_join_cta'),
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _QuickActionChip extends StatelessWidget {
  final String icon;
  final String label;
  final bool active;
  final Color accentColor;
  final VoidCallback onTap;

  const _QuickActionChip({
    required this.icon,
    required this.label,
    required this.active,
    this.accentColor = AppColors.cyan,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: active ? accentColor.withOpacity(0.18) : const Color(0xFF141E33),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: active ? accentColor : Colors.white24,
            width: 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(icon, style: const TextStyle(fontSize: 11)),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                color: active ? accentColor : Colors.white,
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

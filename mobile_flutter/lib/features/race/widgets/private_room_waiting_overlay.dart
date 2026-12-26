import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/i18n_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../auth/controllers/auth_controller.dart';
import '../../ble/models/rowing_metrics.dart';
import '../../ble/services/ble_ftms_service.dart';
import '../../ble/services/garmin_pairing_service.dart';
import '../../ble/widgets/ble_scanner_sheet.dart';
import '../controllers/race_controller.dart';
import '../models/race_session_state.dart';

/// Encart central affiché dans un salon privé avant le départ (hors mode 1er coup de rame).
/// Affiche :
/// - le délai restant avant la course programmée ou un message « En attente du départ »
/// - le bloc Code PIN (replié automatiquement en pastille compacte dès que connecté/engagé)
/// - le nombre de joueurs engagés (et bots éventuels)
/// - le prérequis matériel (montre Garmin ou rameur BLE) si aucun matériel n'est connecté
/// - les boutons d'action (Démarrer / Ligne d'eau) sans scroll en mode paysage
class PrivateRoomWaitingOverlay extends ConsumerStatefulWidget {
  final RaceSessionState sessionState;
  final VoidCallback onStartRace;
  final VoidCallback? onGoToWaterLine;
  final VoidCallback? onConnectHardware;
  final Future<GarminPinPushResult> Function()? onForcePushPin;

  const PrivateRoomWaitingOverlay({
    super.key,
    required this.sessionState,
    required this.onStartRace,
    this.onGoToWaterLine,
    this.onConnectHardware,
    this.onForcePushPin,
  });

  @override
  ConsumerState<PrivateRoomWaitingOverlay> createState() =>
      _PrivateRoomWaitingOverlayState();
}

class _PrivateRoomWaitingOverlayState
    extends ConsumerState<PrivateRoomWaitingOverlay> {
  Timer? _ticker;
  DateTime _now = DateTime.now();
  bool _pinCopied = false;
  bool _pinExpandedManually = false;
  bool _isLocalPushingPin = false;

  Future<void> _copyPin(String pin) async {
    if (pin.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: pin));
    if (!mounted) return;
    setState(() => _pinCopied = true);
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted) setState(() => _pinCopied = false);
    });
  }

  Future<void> _handleForcePushPin(I18nNotifier i18n) async {
    if (_isLocalPushingPin) return;
    HapticFeedback.lightImpact();
    setState(() => _isLocalPushingPin = true);
    GarminPinPushResult res;
    try {
      if (widget.onForcePushPin != null) {
        res = await widget.onForcePushPin!();
      } else {
        res = await ref
            .read(raceControllerProvider.notifier)
            .forcePushPinToWatch();
      }
    } catch (e) {
      res = GarminPinPushResult(
        success: false,
        errorCode: 'EXCEPTION',
        message: e.toString(),
      );
    } finally {
      if (mounted) {
        setState(() => _isLocalPushingPin = false);
      }
    }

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

  void _openHardwareSelector() {
    HapticFeedback.lightImpact();
    if (widget.onConnectHardware != null) {
      widget.onConnectHardware!();
      return;
    }
    BleScannerSheet.show(
      context,
      requireValidationToEnter: false,
    );
  }

  @override
  void initState() {
    super.initState();
    _syncTicker();
  }

  @override
  void didUpdateWidget(covariant PrivateRoomWaitingOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sessionState.scheduledStartTime !=
            widget.sessionState.scheduledStartTime ||
        oldWidget.sessionState.phase != widget.sessionState.phase) {
      _now = DateTime.now();
      _syncTicker();
    }
  }

  void _syncTicker() {
    final hasSchedule =
        (widget.sessionState.scheduledStartTime ?? '').trim().isNotEmpty;
    final needsTicker =
        hasSchedule && widget.sessionState.phase == RacePhase.lobbyWaiting;
    if (needsTicker && _ticker == null) {
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) {
          setState(() => _now = DateTime.now());
        }
      });
    } else if (!needsTicker && _ticker != null) {
      _ticker?.cancel();
      _ticker = null;
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  DateTime? _parseScheduledTime() {
    final raw = widget.sessionState.scheduledStartTime?.trim();
    if (raw == null || raw.isEmpty) return null;
    return DateTime.tryParse(raw)?.toLocal();
  }

  String _formatCountdownDuration(Duration diff, String dayUnit) {
    final totalSec = diff.inSeconds;
    if (totalSec <= 0) return '00:00';
    final days = totalSec ~/ 86400;
    final hours = (totalSec % 86400) ~/ 3600;
    final mins = (totalSec % 3600) ~/ 60;
    final secs = totalSec % 60;
    if (days > 0) {
      return '$days$dayUnit ${hours.toString().padLeft(2, '0')}h ${mins.toString().padLeft(2, '0')}m';
    }
    if (hours > 0) {
      return '${hours.toString().padLeft(2, '0')}h ${mins.toString().padLeft(2, '0')}m ${secs.toString().padLeft(2, '0')}s';
    }
    return '${mins.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
  }

  String _formatScheduledDateTime(DateTime dt) {
    final d = dt.day.toString().padLeft(2, '0');
    final mo = dt.month.toString().padLeft(2, '0');
    final h = dt.hour.toString().padLeft(2, '0');
    final mi = dt.minute.toString().padLeft(2, '0');
    return '$d/$mo · $h:$mi';
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);
    final state = widget.sessionState;
    final garminState = ref.watch(garminPairingProvider);
    final bleService = ref.watch(bleFtmsServiceProvider);
    final bleStatus = ref.watch(bleConnectionStatusProvider).valueOrNull ??
        bleService.currentStatus;
    final authUser = ref.watch(authControllerProvider).valueOrNull;
    final isMember =
        ref.read(authControllerProvider.notifier).isAuthenticatedMember;
    final canUseTestMode = isMember && (authUser?.canUseVirtualRower ?? false);

    final isBleConnected = bleStatus == BleConnectionStatus.connected &&
        (!bleService.isVirtualRower || canUseTestMode);
    final isGarminMode = garminState.isPaired ||
        state.isWatchConnectedInRoom ||
        state.activeTelemetrySource == 'garmin';
    final hasHardwareReady = isBleConnected || isGarminMode;
    final isEngagedAndConnected =
        state.isWatchConnectedInRoom || isBleConnected;
    final isPinCollapsed = isEngagedAndConnected && !_pinExpandedManually;

    final pin = state.privateRoomPin.isNotEmpty
        ? state.privateRoomPin
        : state.privateRoomCode;

    final isPreCountdown =
        state.phase == RacePhase.countdown15s && state.countdownSeconds >= 4;
    final scheduledDt = _parseScheduledTime();
    final remaining = scheduledDt?.difference(_now);
    final hasFutureSchedule = remaining != null && remaining.inSeconds > 0;

    final racers = state.racers;
    final botsCount = racers.where((r) => r.isBot).length;
    final engagedCount = racers.isNotEmpty
        ? racers.length
        : (state.totalRacers > 0 ? state.totalRacers : 1);

    final isDuel1v1 = state.gameMode == 'duel_1v1';
    final isLockedBySchedule = !isDuel1v1 &&
        remaining != null &&
        remaining > const Duration(minutes: 5);

    final playersLabel = state.maxParticipants > 0
        ? i18n.t('race_wait_players_max', {
            'count': engagedCount,
            'max': state.maxParticipants,
          })
        : i18n.t('race_wait_players_count', {'count': engagedCount});

    final botsSuffix = botsCount > 0
        ? ' · ${i18n.t('race_wait_bots_included', {'count': botsCount})}'
        : '';

    final borderColor = isPreCountdown
        ? AppColors.orange.withOpacity(0.8)
        : AppColors.cyan.withOpacity(0.5);

    final viewport = MediaQuery.of(context).size;
    final isCompactLandscape = viewport.height <= 440;
    final isPushingPin = _isLocalPushingPin || garminState.isPushingPin;

    return Center(
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: isCompactLandscape ? 16 : 20,
          vertical: isCompactLandscape ? 6 : 16,
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: isCompactLandscape ? 520 : 380,
          ),
          child: Container(
            padding: EdgeInsets.symmetric(
              horizontal: isCompactLandscape ? 16 : 22,
              vertical: isCompactLandscape ? 10 : 18,
            ),
            decoration: BoxDecoration(
              color: const Color(0xFF0A1324).withOpacity(0.88),
              borderRadius: BorderRadius.circular(isCompactLandscape ? 16 : 20),
              border: Border.all(color: borderColor, width: 1.5),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.55),
                  blurRadius: 24,
                  offset: const Offset(0, 8),
                ),
                BoxShadow(
                  color: (isPreCountdown ? AppColors.orange : AppColors.cyan)
                      .withOpacity(0.16),
                  blurRadius: 20,
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // En-tête : badge statut + (en paysage) pastille joueurs + bouton renvoi PIN Garmin
                _buildHeaderRow(
                  i18n: i18n,
                  isPreCountdown: isPreCountdown,
                  hasFutureSchedule: hasFutureSchedule,
                  isCompactLandscape: isCompactLandscape,
                  isGarminMode: isGarminMode,
                  pin: pin,
                  isPushingPin: isPushingPin,
                  playersText: '$playersLabel$botsSuffix',
                ),
                SizedBox(height: isCompactLandscape ? 6 : 12),

                // Zone centrale : Décompte 15..4s OU Délai programmé OU En attente
                _buildCenterStatus(
                  i18n: i18n,
                  state: state,
                  isPreCountdown: isPreCountdown,
                  hasFutureSchedule: hasFutureSchedule,
                  remaining: remaining,
                  scheduledDt: scheduledDt,
                  isCompactLandscape: isCompactLandscape,
                ),

                SizedBox(height: isCompactLandscape ? 6 : 12),

                // Bloc Code PIN (replié automatiquement en pastille compacte si connecté/engagé)
                if (!isPreCountdown && pin.isNotEmpty) ...[
                  _buildPinSection(
                    i18n: i18n,
                    state: state,
                    garminState: garminState,
                    isGarminMode: isGarminMode,
                    isPinCollapsed: isPinCollapsed,
                    isCompactLandscape: isCompactLandscape,
                    pin: pin,
                  ),
                  SizedBox(height: isCompactLandscape ? 6 : 10),
                ],

                // En portrait : pastille joueurs dédiée sous le PIN
                if (!isCompactLandscape) ...[
                  _buildPlayersBadge('$playersLabel$botsSuffix'),
                ],

                // Zone d'actions : prérequis matériel OU boutons d'engagement
                if (!isPreCountdown)
                  _buildActionArea(
                    i18n: i18n,
                    state: state,
                    hasHardwareReady: hasHardwareReady,
                    isLockedBySchedule: isLockedBySchedule,
                    isCompactLandscape: isCompactLandscape,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeaderRow({
    required I18nNotifier i18n,
    required bool isPreCountdown,
    required bool hasFutureSchedule,
    required bool isCompactLandscape,
    required bool isGarminMode,
    required String pin,
    required bool isPushingPin,
    required String playersText,
  }) {
    final badge = Container(
      padding: EdgeInsets.symmetric(
        horizontal: isCompactLandscape ? 8 : 10,
        vertical: isCompactLandscape ? 3 : 4,
      ),
      decoration: BoxDecoration(
        color: (isPreCountdown ? AppColors.orange : AppColors.cyan)
            .withOpacity(0.16),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: (isPreCountdown ? AppColors.orange : AppColors.cyan)
              .withOpacity(0.5),
        ),
      ),
      child: Text(
        isPreCountdown
            ? '⏱️ ${i18n.t('race_screen_starting_soon')}'
            : (hasFutureSchedule
                ? '📅 ${i18n.t('race_wait_scheduled_badge')}'
                : '🔒 ${i18n.t('race_wait_private_badge')}'),
        style: TextStyle(
          color: isPreCountdown ? AppColors.orange : AppColors.cyan,
          fontSize: isCompactLandscape ? 10 : 11,
          fontWeight: FontWeight.w900,
          letterSpacing: 1.0,
        ),
      ),
    );

    final showWatchResend = isGarminMode && !isPreCountdown && pin.isNotEmpty;
    final watchButton = showWatchResend
        ? Tooltip(
            message: i18n.t('garmin_pin_resend_tooltip'),
            child: InkWell(
              key: const Key('overlay_garmin_resend_pin_btn'),
              onTap: isPushingPin ? null : () => _handleForcePushPin(i18n),
              borderRadius: BorderRadius.circular(14),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: AppColors.cyan.withOpacity(0.14),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppColors.cyan.withOpacity(0.5)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (isPushingPin)
                      const SizedBox(
                        width: 13,
                        height: 13,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AppColors.cyan,
                        ),
                      )
                    else
                      const Icon(
                        Icons.watch_rounded,
                        color: AppColors.cyan,
                        size: 15,
                      ),
                    const SizedBox(width: 4),
                    const Icon(
                      Icons.refresh_rounded,
                      color: AppColors.cyan,
                      size: 13,
                    ),
                  ],
                ),
              ),
            ),
          )
        : null;

    if (!isCompactLandscape && watchButton == null) {
      return badge;
    }

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Flexible(child: badge),
        if (isCompactLandscape) ...[
          const SizedBox(width: 8),
          Flexible(child: _buildPlayersBadge(playersText, compact: true)),
        ],
        if (watchButton != null) ...[
          const SizedBox(width: 8),
          watchButton,
        ],
      ],
    );
  }

  Widget _buildCenterStatus({
    required I18nNotifier i18n,
    required RaceSessionState state,
    required bool isPreCountdown,
    required bool hasFutureSchedule,
    required Duration? remaining,
    required DateTime? scheduledDt,
    required bool isCompactLandscape,
  }) {
    if (isPreCountdown) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '${state.countdownSeconds}',
            style: TextStyle(
              color: AppColors.yellow,
              fontSize: isCompactLandscape ? 40 : 56,
              fontWeight: FontWeight.w900,
              height: 1.0,
              fontFamily: 'monospace',
              shadows: const [
                Shadow(color: Colors.black87, blurRadius: 10),
              ],
            ),
          ),
          SizedBox(height: isCompactLandscape ? 4 : 6),
          Text(
            i18n.t('race_wait_dont_row'),
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white,
              fontSize: isCompactLandscape ? 12 : 13,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      );
    }

    if (hasFutureSchedule && remaining != null) {
      if (isCompactLandscape) {
        return Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                '${i18n.t('race_wait_starts_in')} · ',
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                _formatCountdownDuration(
                    remaining, i18n.t('race_unit_day_short')),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 28,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1.0,
                  fontFamily: 'monospace',
                ),
              ),
            ),
            if (scheduledDt != null) ...[
              const SizedBox(width: 8),
              Text(
                _formatScheduledDateTime(scheduledDt),
                style: const TextStyle(
                  color: AppColors.cyan,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ],
        );
      }

      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            i18n.t('race_wait_starts_in'),
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 12,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.8,
            ),
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              _formatCountdownDuration(
                  remaining, i18n.t('race_unit_day_short')),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 40,
                fontWeight: FontWeight.w900,
                letterSpacing: 1.2,
                fontFamily: 'monospace',
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            _formatScheduledDateTime(scheduledDt!),
            style: const TextStyle(
              color: AppColors.cyan,
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          i18n.t('race_wait_waiting_start'),
          textAlign: TextAlign.center,
          style: TextStyle(
            color: Colors.white,
            fontSize: isCompactLandscape ? 17 : 22,
            fontWeight: FontWeight.w900,
            letterSpacing: 0.4,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          state.isOrganizer
              ? i18n.t('race_wait_organizer_hint')
              : i18n.t('race_wait_host_soon'),
          textAlign: TextAlign.center,
          maxLines: isCompactLandscape ? 1 : 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: Colors.white70,
            fontSize: isCompactLandscape ? 11.5 : 12.5,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }

  Widget _buildPinSection({
    required I18nNotifier i18n,
    required RaceSessionState state,
    required GarminPairingState garminState,
    required bool isGarminMode,
    required bool isPinCollapsed,
    required bool isCompactLandscape,
    required String pin,
  }) {
    if (isPinCollapsed) {
      return InkWell(
        key: const Key('overlay_pin_collapsed_pill'),
        onTap: () => _copyPin(pin),
        onLongPress: () =>
            setState(() => _pinExpandedManually = !_pinExpandedManually),
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: const Color(0xFF4ADE80).withOpacity(0.10),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: const Color(0xFF4ADE80).withOpacity(0.45),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.check_circle_rounded,
                color: Color(0xFF4ADE80),
                size: 14,
              ),
              const SizedBox(width: 6),
              Text(
                _pinCopied
                    ? i18n.t('race_pin_copied_upper')
                    : i18n.t('race_pin_label_with_key', {'pin': pin}),
                style: const TextStyle(
                  color: AppColors.cyan,
                  fontFamily: 'monospace',
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.2,
                ),
              ),
              const SizedBox(width: 6),
              Icon(
                _pinCopied ? Icons.check : Icons.copy_rounded,
                color: AppColors.cyan.withOpacity(0.8),
                size: 13,
              ),
            ],
          ),
        ),
      );
    }

    return InkWell(
      key: const Key('overlay_pin_expanded_card'),
      onTap: () => _copyPin(pin),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        width: double.infinity,
        padding: EdgeInsets.symmetric(
          horizontal: 12,
          vertical: isCompactLandscape ? 6 : 8,
        ),
        decoration: BoxDecoration(
          color: isGarminMode
              ? AppColors.cyan.withOpacity(0.14)
              : Colors.white.withOpacity(0.06),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isGarminMode
                ? AppColors.cyan.withOpacity(0.65)
                : AppColors.cyan.withOpacity(0.35),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isGarminMode && state.isWatchConnectedInRoom) ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.check_circle_rounded,
                    color: Color(0xFF4ADE80),
                    size: 15,
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      i18n.t('garmin_pin_connected_label'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Color(0xFF4ADE80),
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
              SizedBox(height: isCompactLandscape ? 3 : 5),
            ] else if (isGarminMode) ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.watch_rounded,
                    color: AppColors.cyan,
                    size: 14,
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      garminState.isPaired
                          ? i18n
                              .t('race_private_garmin_auto_hint')
                              .replaceAll('{pin}', pin)
                          : i18n.t('race_private_garmin_pin_hint'),
                      textAlign: TextAlign.center,
                      maxLines: isCompactLandscape ? 1 : 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: isCompactLandscape ? 11 : 11.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              SizedBox(height: isCompactLandscape ? 3 : 5),
            ],
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _pinCopied
                      ? i18n.t('race_pin_copied_upper')
                      : i18n.t('race_pin_label_with_key', {'pin': pin}),
                  style: TextStyle(
                    color: AppColors.cyan,
                    fontFamily: 'monospace',
                    fontSize: isCompactLandscape ? 15 : 18,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 2.0,
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  _pinCopied ? Icons.check : Icons.copy_rounded,
                  color: AppColors.cyan.withOpacity(0.85),
                  size: 14,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPlayersBadge(String label, {bool compact = false}) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 8 : 12,
        vertical: compact ? 3 : 6,
      ),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('👥', style: TextStyle(fontSize: compact ? 11.5 : 14)),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              label,
              style: TextStyle(
                color: Colors.white,
                fontSize: compact ? 11 : 12.5,
                fontWeight: FontWeight.w700,
              ),
              textAlign: TextAlign.center,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActionArea({
    required I18nNotifier i18n,
    required RaceSessionState state,
    required bool hasHardwareReady,
    required bool isLockedBySchedule,
    required bool isCompactLandscape,
  }) {
    // Prérequis matériel : si ni montre Garmin ni rameur BLE connecté
    if (!hasHardwareReady) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(height: isCompactLandscape ? 4 : 12),
          Text(
            i18n.t('race_wait_connect_hardware_hint'),
            textAlign: TextAlign.center,
            maxLines: isCompactLandscape ? 1 : 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: Colors.amberAccent,
              fontSize: isCompactLandscape ? 11 : 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          SizedBox(height: isCompactLandscape ? 5 : 8),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              key: const Key('overlay_connect_hardware_btn'),
              onPressed: _openHardwareSelector,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.cyan,
                foregroundColor: Colors.black,
                padding: EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: isCompactLandscape ? 9 : 12,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              icon: const Icon(Icons.bluetooth_searching_rounded, size: 18),
              label: Text(
                i18n.t('race_wait_connect_hardware_btn'),
                style: TextStyle(
                  fontWeight: FontWeight.w900,
                  fontSize: isCompactLandscape ? 12.5 : 13.5,
                  letterSpacing: 0.4,
                ),
              ),
            ),
          ),
        ],
      );
    }

    final activeEngagedCount = state.racers.isNotEmpty
        ? state.racers.where((r) => r.status != 'abandoned').length
        : state.totalRacers;
    final hasEnoughKayaks = state.isFirstStrokeMode || activeEngagedCount >= 2;
    final isStartDisabled = state.isStartingPrivateRace || isLockedBySchedule || !hasEnoughKayaks;

    final startButton = state.isOrganizer
        ? ElevatedButton.icon(
            onPressed: isStartDisabled
                ? null
                : widget.onStartRace,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.green,
              disabledBackgroundColor: Colors.white12,
              foregroundColor: Colors.black,
              disabledForegroundColor: Colors.white38,
              padding: EdgeInsets.symmetric(
                horizontal: 14,
                vertical: isCompactLandscape ? 9 : 12,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            icon: state.isStartingPrivateRace
                ? const SizedBox(
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.black54,
                    ),
                  )
                : Icon(
                    hasEnoughKayaks
                        ? Icons.rocket_launch_rounded
                        : Icons.hourglass_top_rounded,
                    size: 17,
                  ),
            label: Text(
              hasEnoughKayaks
                  ? i18n.t('race_wait_start_now_btn')
                  : 'En attente du 2e joueur ($activeEngagedCount/2)',
              style: TextStyle(
                fontWeight: FontWeight.w900,
                fontSize: isCompactLandscape ? 12.5 : 13.5,
                letterSpacing: 0.5,
              ),
            ),
          )
        : null;

    final waterLineButton = widget.onGoToWaterLine != null
        ? Tooltip(
            message: i18n.t('race_wait_go_to_water_line_tip'),
            child: TextButton.icon(
              onPressed: widget.onGoToWaterLine,
              style: TextButton.styleFrom(
                foregroundColor: Colors.white,
                backgroundColor: state.isOrganizer
                    ? Colors.transparent
                    : AppColors.cyan.withOpacity(0.16),
                padding: EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: isCompactLandscape ? 8 : 10,
                ),
                minimumSize: Size(0, isCompactLandscape ? 34 : 38),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                  side: BorderSide(
                    color: state.isOrganizer
                        ? Colors.white.withOpacity(0.22)
                        : AppColors.cyan.withOpacity(0.6),
                  ),
                ),
              ),
              icon: const Icon(Icons.rowing_rounded, size: 15),
              label: Text(
                i18n.t('race_wait_go_to_water_line_btn'),
                style: TextStyle(
                  fontSize: isCompactLandscape ? 12 : 12.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.2,
                ),
              ),
            ),
          )
        : null;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(height: isCompactLandscape ? 6 : 14),
        if (isCompactLandscape &&
            startButton != null &&
            waterLineButton != null)
          Row(
            children: [
              Expanded(child: startButton),
              const SizedBox(width: 8),
              waterLineButton,
            ],
          )
        else ...[
          if (startButton != null)
            SizedBox(width: double.infinity, child: startButton),
          if (startButton != null && waterLineButton != null)
            const SizedBox(height: 8),
          if (waterLineButton != null)
            SizedBox(
              width: state.isOrganizer ? null : double.infinity,
              child: waterLineButton,
            ),
        ],
        if (state.isOrganizer && isLockedBySchedule) ...[
          SizedBox(height: isCompactLandscape ? 3 : 6),
          Text(
            '🔒 ${i18n.t('race_wait_locked_5min')}',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white54,
              fontSize: isCompactLandscape ? 10 : 11,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ],
    );
  }
}
